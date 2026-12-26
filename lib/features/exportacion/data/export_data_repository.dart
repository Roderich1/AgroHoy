import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../aplicaciones/domain/application_models.dart';
import '../../aplicaciones/domain/seed_treatment_models.dart';
import '../../compras/data/third_party_payments_repository.dart';
import '../../conciliacion/data/cash_bridge_repository.dart';
import '../../conciliacion/data/conciliacion_repository.dart';
import '../../ventas/data/ventas_repository.dart';
import '../domain/export_models.dart';

/// Aggregates consistent campaign and per-producer snapshots from local Drift
/// storage for Excel and PDF export.
class ExportDataRepository {
  ExportDataRepository(this._db);

  final AppDatabase _db;

  /// Loads a consistent [ProducerExportSnapshot] for [campaignId] and
  /// [producerId], separating foliar lines from seed-treatment inoculants and
  /// preserving multi-price lot provenance.
  Future<ProducerExportSnapshot> loadProducerSnapshot({
    required String campaignId,
    required String producerId,
    String? generatedDateIso,
  }) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    final normalizedProducerId = _requireNonBlank(
      producerId,
      fieldName: 'producerId',
    );
    final dateIso = generatedDateIso ?? _todayIso();

    return _db.transaction(() async {
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(normalizedCampaignId))).getSingleOrNull();
      if (campaign == null) {
        throw StateError('Campaign not found: $normalizedCampaignId');
      }

      final producer = await (_db.select(
        _db.productores,
      )..where((t) => t.id.equals(normalizedProducerId))).getSingleOrNull();
      if (producer == null) {
        throw StateError('Producer not found: $normalizedProducerId');
      }

      final plots =
          await (_db.select(_db.campanaLotes)
                ..where(
                  (t) =>
                      t.campanaId.equals(normalizedCampaignId) &
                      t.productorId.equals(normalizedProducerId),
                )
                ..orderBy([
                  (t) => OrderingTerm.asc(t.nombreLote),
                  (t) => OrderingTerm.asc(t.id),
                ]))
              .get();

      var totalHectareasScale2 = 0;
      for (final plot in plots) {
        totalHectareasScale2 = ScaledDecimal.safeAdd(
          totalHectareasScale2,
          plot.hectareas,
          minValue: 0,
          maxValue: ScaledDecimal.maxAreaScale2,
        );
      }
      final plotNames = plots.map((p) => p.nombreLote).toList(growable: false);

      const sql = '''
WITH item_reversed AS (
  SELECT DISTINCT mk.referencia_id AS item_id
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND mk.cantidad_signed = 0
    AND mk.observaciones = 'ANULACION_ITEM'
)
SELECT
  a.fecha_aplicacion AS app_date,
  a.orden_etapa AS stage_order,
  a.nombre_etapa AS stage_name,
  cl.nombre_lote AS plot_name,
  ai.id AS app_item_id,
  pr.nombre_canonico AS product_name,
  pr.unidad AS unit,
  ai.cantidad_aplicada AS applied_qty,
  st.id AS seed_treatment_id,
  st.bolsas_semilla AS bag_count,
  st.peso_bolsa_kg AS bag_weight_kg,
  sti.modo_calculo AS seed_mode,
  sti.dosis_tn_semilla AS seed_dose,
  aic.id AS consumption_id,
  aic.cantidad_consumida AS consumed_qty,
  aic.costo_unit_bs AS unit_cost_bs,
  aic.es_prepagado AS is_prepaid,
  aic.costo_bruto_bs AS gross_cents,
  aic.costo_neto_cobrar_bs AS net_cents,
  ls.id AS lot_id,
  ls.nota_compra_item_id AS invoice_item_id,
  ls.fecha_ingreso AS lot_entry_date,
  owner.nombre AS lot_owner_name,
  owner.id AS lot_owner_id,
  nc.nro_nota AS note_number,
  nc.fecha AS note_date,
  COALESCE(nci.moneda, nc.moneda) AS currency,
  CASE
    WHEN COALESCE(nci.moneda, nc.moneda) = 'USD' OR nc.moneda = 'USD'
      THEN nc.tipo_cambio
    ELSE 10000
  END AS exchange_rate,
  prov.nombre AS supplier_name
FROM aplicaciones a
INNER JOIN campana_lotes cl ON cl.id = a.campana_lote_id
INNER JOIN aplicacion_items ai ON ai.aplicacion_id = a.id
INNER JOIN productos pr ON pr.id = ai.producto_id
LEFT JOIN item_reversed ir ON ir.item_id = ai.id
LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = a.id
LEFT JOIN siembra_tratamiento_items sti ON sti.aplicacion_item_id = ai.id
LEFT JOIN aplicacion_item_consumos aic ON aic.aplicacion_item_id = ai.id
LEFT JOIN lotes_stock ls ON ls.id = aic.lote_stock_id
LEFT JOIN productores owner ON owner.id = ls.propietario_productor_id
LEFT JOIN nota_compra_items nci ON nci.id = ls.nota_compra_item_id
LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
WHERE a.campana_id = ?
  AND cl.campana_id = ?
  AND cl.productor_id = ?
  AND ai.estado = 'ACTIVO'
  AND ir.item_id IS NULL
  AND (nc.id IS NULL OR nc.anulado_at IS NULL)
ORDER BY
  CASE WHEN st.id IS NULL THEN 0 ELSE 1 END ASC,
  a.fecha_aplicacion ASC,
  a.orden_etapa ASC,
  LOWER(pr.nombre_canonico) ASC,
  ai.id ASC,
  ls.fecha_ingreso ASC,
  aic.id ASC
''';

      final rows = await _db
          .customSelect(
            sql,
            variables: [
              Variable.withString(normalizedCampaignId),
              Variable.withString(normalizedCampaignId),
              Variable.withString(normalizedCampaignId),
              Variable.withString(normalizedProducerId),
            ],
          )
          .get();

      final lineBuilders = <String, _ProducerLineBuilder>{};
      final annexBuilders = <String, _NoteAnnexBuilder>{};

      for (final row in rows) {
        final itemId = row.read<String>('app_item_id');
        final builder = lineBuilders.putIfAbsent(itemId, () {
          final seedTreatmentId = row.readNullable<String>('seed_treatment_id');
          String? seedBasisLabel;
          if (seedTreatmentId != null) {
            final bags = row.readNullable<int>('bag_count') ?? 0;
            final weightKg = row.readNullable<int>('bag_weight_kg') ?? 0;
            final seedMode = row.readNullable<String>('seed_mode');
            final doseScale6 = row.readNullable<int>('seed_dose');
            if (bags > 0 && weightKg > 0) {
              final basis = SeedTreatmentBasis(
                bagCount: bags,
                bagWeightKg: weightKg,
              );
              final weightText = ScaledDecimal.format(
                weightKg,
                scale: ScaledDecimal.quantityScale,
                trimTrailingZeros: true,
              );
              final tonnesText = formatSeedTonnesScale7(basis.tonnesScale7);
              if (seedMode == SeedTreatmentCalculationModes.cantidadFija ||
                  doseScale6 == null ||
                  doseScale6 <= 0) {
                seedBasisLabel =
                    '$bags bolsas x $weightText kg = $tonnesText TN · Cantidad fija';
              } else {
                final doseText = ScaledDecimal.format(
                  doseScale6,
                  scale: ScaledDecimal.doseScale,
                  trimTrailingZeros: true,
                );
                final unit = row.read<String>('unit');
                seedBasisLabel =
                    '$bags bolsas x $weightText kg = $tonnesText TN @ $doseText $unit/TN';
              }
            }
          }

          return _ProducerLineBuilder(
            date: row.read<String>('app_date'),
            stageOrder: row.read<int>('stage_order'),
            stageName: row.read<String>('stage_name'),
            plotName: row.read<String>('plot_name'),
            productName: row.read<String>('product_name'),
            unit: row.read<String>('unit'),
            appliedQtyScale4: row.read<int>('applied_qty'),
            isSeedTreatment: seedTreatmentId != null,
            seedBasisLabel: seedBasisLabel,
          );
        });

        final consumptionId = row.readNullable<String>('consumption_id');
        if (consumptionId == null ||
            !builder.seenConsumptionIds.add(consumptionId)) {
          continue;
        }

        final consumedQty = row.read<int>('consumed_qty');
        final unitCostBs = row.read<int>('unit_cost_bs');
        final isPrepaid = row.read<int>('is_prepaid') == 1;
        final grossCents = row.read<int>('gross_cents');
        final netCents = row.read<int>('net_cents');
        final noteNumber = row.readNullable<String>('note_number');
        final supplierName = row.readNullable<String>('supplier_name');
        final invoiceItemId = row.readNullable<String>('invoice_item_id');

        final originLabel = formatLotOriginLabel(
          noteNumber: noteNumber,
          supplierName: supplierName,
          isPrepaid: isPrepaid,
          ownerProducerName: row.readNullable<String>('lot_owner_name'),
          ownerProducerId: row.readNullable<String>('lot_owner_id'),
          hasInvoiceItemLink: invoiceItemId != null,
        );

        builder.addConsumption(
          consumedQty: consumedQty,
          unitCostBs: unitCostBs,
          isPrepaid: isPrepaid,
          grossCents: grossCents,
          netCents: netCents,
          originLabel: originLabel,
        );

        final lotId = row.read<String>('lot_id');
        final annexKey = invoiceItemId ?? 'lot:$lotId';
        final annex = annexBuilders.putIfAbsent(
          annexKey,
          () => _NoteAnnexBuilder(
            date:
                row.readNullable<String>('note_date') ??
                row.read<String>('lot_entry_date'),
            noteNumber: noteNumber ?? (isPrepaid ? 'SALDO INICIAL' : 'S/N'),
            supplierName:
                supplierName ??
                (isPrepaid ? 'Saldo inicial prepagado' : 'Bodega'),
            productName: builder.productName,
            unit: builder.unit,
            currency: row.readNullable<String>('currency') ?? 'BOB',
            exchangeRateScale4: row.readNullable<int>('exchange_rate') ?? 10000,
            unitPriceBsScale4: unitCostBs,
            isPrepaid: isPrepaid,
          ),
        );
        annex.addConsumption(consumedQty: consumedQty, grossCents: grossCents);
      }

      final foliarLines = <ProducerExportLine>[];
      final inoculantLines = <ProducerExportLine>[];
      var foliarGrossCents = 0;
      var foliarNetCents = 0;
      var inoculantGrossCents = 0;
      var inoculantNetCents = 0;

      for (final builder in lineBuilders.values) {
        final line = builder.build();
        if (line.isSeedTreatment) {
          inoculantLines.add(line);
          inoculantGrossCents = ScaledDecimal.safeAdd(
            inoculantGrossCents,
            line.grossCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          inoculantNetCents = ScaledDecimal.safeAdd(
            inoculantNetCents,
            line.netCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
        } else {
          foliarLines.add(line);
          foliarGrossCents = ScaledDecimal.safeAdd(
            foliarGrossCents,
            line.grossCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          foliarNetCents = ScaledDecimal.safeAdd(
            foliarNetCents,
            line.netCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
        }
      }

      final totalGrossCents = ScaledDecimal.safeAdd(
        foliarGrossCents,
        inoculantGrossCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final totalNetCents = ScaledDecimal.safeAdd(
        foliarNetCents,
        inoculantNetCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final prepaidDiscountCents = ScaledDecimal.safeSubtract(
        totalGrossCents,
        totalNetCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final netCostPerHaCents = netCostPerHaCentsFromTotal(
        netCents: totalNetCents,
        areaScale2: totalHectareasScale2,
      );

      final annexLines =
          annexBuilders.values.map((b) => b.build()).toList(growable: true)
            ..sort((a, b) {
              final dateCmp = a.date.compareTo(b.date);
              if (dateCmp != 0) {
                return dateCmp;
              }
              final noteCmp = a.noteNumber.compareTo(b.noteNumber);
              if (noteCmp != 0) {
                return noteCmp;
              }
              return a.productName.toLowerCase().compareTo(
                b.productName.toLowerCase(),
              );
            });

      final profitabilityReport = await VentasRepository(
        _db,
      ).getCampaignProfitability(normalizedCampaignId);
      ProducerProfitabilityRow? profitRow;
      for (final row in profitabilityReport.rows) {
        if (row.producerId == normalizedProducerId) {
          profitRow = row;
          break;
        }
      }

      return ProducerExportSnapshot(
        campaign: campaign,
        producer: producer,
        plotNames: List<String>.unmodifiable(plotNames),
        totalHectareasScale2: totalHectareasScale2,
        generatedDateIso: dateIso,
        foliarLines: List<ProducerExportLine>.unmodifiable(foliarLines),
        inoculantLines: List<ProducerExportLine>.unmodifiable(inoculantLines),
        noteAnnexLines: List<ProducerNoteAnnexLine>.unmodifiable(annexLines),
        foliarGrossCents: foliarGrossCents,
        foliarNetCents: foliarNetCents,
        inoculantGrossCents: inoculantGrossCents,
        inoculantNetCents: inoculantNetCents,
        totalGrossCents: totalGrossCents,
        prepaidDiscountCents: prepaidDiscountCents,
        totalNetCents: totalNetCents,
        netCostPerHaCents: netCostPerHaCents,
        profitabilityRow: profitRow,
      );
    });
  }

  /// Loads a consistent [CampaignExportSnapshot] for exporting the 4-sheet
  /// campaign general workbook.
  Future<CampaignExportSnapshot> loadCampaignSnapshot({
    required String campaignId,
    String? generatedDateIso,
  }) async {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    final dateIso = generatedDateIso ?? _todayIso();

    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(normalizedCampaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('Campaign not found: $normalizedCampaignId');
    }

    final physicalItems = await ConciliacionRepository(
      _db,
    ).watchPhysicalReconciliation(normalizedCampaignId).first;
    final cashBridge = await CashBridgeRepository(
      _db,
    ).getSummary(normalizedCampaignId);
    final settlements =
        await (_db.select(_db.vLiquidacionProductor)
              ..where((t) => t.campanaId.equals(normalizedCampaignId))
              ..orderBy([(t) => OrderingTerm.asc(t.productor)]))
            .get();
    final thirdPartyAccounts = await ThirdPartyPaymentsRepository(
      _db,
    ).watchAccounts(normalizedCampaignId).first;
    final profitabilityReport = await VentasRepository(
      _db,
    ).getCampaignProfitability(normalizedCampaignId);
    final saleLiquidations = await VentasRepository(
      _db,
    ).watchLiquidations(normalizedCampaignId).first;

    return CampaignExportSnapshot(
      campaign: campaign,
      generatedDateIso: dateIso,
      physicalItems: physicalItems,
      cashBridge: cashBridge,
      producerSettlements: settlements,
      thirdPartyAccounts: thirdPartyAccounts,
      profitabilityReport: profitabilityReport,
      saleLiquidations: saleLiquidations,
    );
  }

  static int netCostPerHaCentsFromTotal({
    required int netCents,
    required int areaScale2,
  }) {
    return netCostPerHaCents(netCents: netCents, areaScale2: areaScale2);
  }

  static String _todayIso() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  String _requireNonBlank(String value, {required String fieldName}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(value, fieldName, 'Must not be blank');
    }
    return trimmed;
  }
}

class _ProducerLineBuilder {
  _ProducerLineBuilder({
    required this.date,
    required this.stageOrder,
    required this.stageName,
    required this.plotName,
    required this.productName,
    required this.unit,
    required this.appliedQtyScale4,
    required this.isSeedTreatment,
    required this.seedBasisLabel,
  });

  final String date;
  final int stageOrder;
  final String stageName;
  final String plotName;
  final String productName;
  final String unit;
  final int appliedQtyScale4;
  final bool isSeedTreatment;
  final String? seedBasisLabel;

  final Set<String> seenConsumptionIds = <String>{};
  final List<String> _lotParts = <String>[];
  final Set<int> _chargeableUnitCosts = <int>{};
  final Set<int> _allUnitCosts = <int>{};

  int _prepaidQty = 0;
  int _chargeableQty = 0;
  int _grossCents = 0;
  int _netCents = 0;

  void addConsumption({
    required int consumedQty,
    required int unitCostBs,
    required bool isPrepaid,
    required int grossCents,
    required int netCents,
    required String originLabel,
  }) {
    _allUnitCosts.add(unitCostBs);
    if (isPrepaid) {
      _prepaidQty = ScaledDecimal.safeAdd(
        _prepaidQty,
        consumedQty,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    } else {
      _chargeableUnitCosts.add(unitCostBs);
      _chargeableQty = ScaledDecimal.safeAdd(
        _chargeableQty,
        consumedQty,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }
    _grossCents = ScaledDecimal.safeAdd(
      _grossCents,
      grossCents,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    _netCents = ScaledDecimal.safeAdd(
      _netCents,
      netCents,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );

    final qtyText = ScaledDecimal.format(
      consumedQty,
      scale: ScaledDecimal.quantityScale,
      trimTrailingZeros: true,
    );
    final priceText = ScaledDecimal.format(
      unitCostBs,
      scale: ScaledDecimal.priceScale,
      trimTrailingZeros: true,
    );
    final prepTag = isPrepaid ? ' [Prepagado]' : '';
    _lotParts.add('$qtyText $unit @ Bs $priceText ($originLabel)$prepTag');
  }

  ProducerExportLine build() {
    final int effectiveUnitCost;
    if (_chargeableQty > 0) {
      if (_chargeableUnitCosts.length == 1) {
        effectiveUnitCost = _chargeableUnitCosts.single;
      } else {
        effectiveUnitCost = _weightedUnitPrice(
          totalCents: _netCents,
          qtyScale4: _chargeableQty,
        );
      }
    } else if (_allUnitCosts.length == 1) {
      effectiveUnitCost = _allUnitCosts.single;
    } else if (appliedQtyScale4 > 0) {
      effectiveUnitCost = _weightedUnitPrice(
        totalCents: _grossCents,
        qtyScale4: appliedQtyScale4,
      );
    } else {
      effectiveUnitCost = 0;
    }

    return ProducerExportLine(
      date: date,
      stageOrder: stageOrder,
      stageName: stageName,
      plotName: plotName,
      productName: productName,
      unit: unit,
      appliedQtyScale4: appliedQtyScale4,
      prepaidQtyScale4: _prepaidQty,
      chargeableQtyScale4: _chargeableQty,
      effectiveUnitCostScale4: effectiveUnitCost,
      grossCents: _grossCents,
      netCents: _netCents,
      lotBreakdownLabel: _lotParts.isEmpty
          ? 'Pendiente de factura'
          : _lotParts.join(' + '),
      isSeedTreatment: isSeedTreatment,
      seedBasisLabel: seedBasisLabel,
    );
  }

  static int _weightedUnitPrice({
    required int totalCents,
    required int qtyScale4,
  }) {
    if (qtyScale4 <= 0 || totalCents == 0) {
      return 0;
    }
    // (totalCents / 100) / (qtyScale4 / 10000) * 10000 = totalCents * 10^6 / qtyScale4
    final numerator = BigInt.from(totalCents) * BigInt.from(1000000);
    final denominator = BigInt.from(qtyScale4);
    final half = denominator ~/ BigInt.two;
    final rounded = (numerator + half) ~/ denominator;
    return rounded.toInt();
  }
}

class _NoteAnnexBuilder {
  _NoteAnnexBuilder({
    required this.date,
    required this.noteNumber,
    required this.supplierName,
    required this.productName,
    required this.unit,
    required this.currency,
    required this.exchangeRateScale4,
    required this.unitPriceBsScale4,
    required this.isPrepaid,
  });

  final String date;
  final String noteNumber;
  final String supplierName;
  final String productName;
  final String unit;
  final String currency;
  final int exchangeRateScale4;
  final int unitPriceBsScale4;
  final bool isPrepaid;

  int _consumedQty = 0;
  int _grossCents = 0;

  void addConsumption({required int consumedQty, required int grossCents}) {
    _consumedQty = ScaledDecimal.safeAdd(
      _consumedQty,
      consumedQty,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    _grossCents = ScaledDecimal.safeAdd(
      _grossCents,
      grossCents,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
  }

  ProducerNoteAnnexLine build() {
    return ProducerNoteAnnexLine(
      date: date,
      noteNumber: noteNumber,
      supplierName: supplierName,
      productName: productName,
      unit: unit,
      currency: currency,
      exchangeRateScale4: exchangeRateScale4,
      unitPriceBsScale4: unitPriceBsScale4,
      consumedQtyScale4: _consumedQty,
      grossCents: _grossCents,
      isPrepaid: isPrepaid,
    );
  }
}
