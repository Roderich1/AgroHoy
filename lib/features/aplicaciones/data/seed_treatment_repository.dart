import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../../inventario/data/stock_allocation_service.dart';
import '../domain/seed_treatment_models.dart';
import 'aplicaciones_repository.dart';

export '../domain/seed_treatment_models.dart';

/// Drift repository for seed-treatment headers, `DOSIS_TN_SEMILLA` /
/// `CANTIDAD_FIJA` line overlays, FIFO/prepaid allocation previews, atomic
/// commits, and campaign reconciliation separating foliar vs inoculant/seed
/// subtotals.
class SeedTreatmentRepository {
  SeedTreatmentRepository(this._db)
    : _aplicacionesRepository = AplicacionesRepository(_db),
      _allocationService = StockAllocationService(_db);

  static const int _maxBagCount = 999999999;
  static const String _defaultStageName = 'Tratamiento de semilla';

  final AppDatabase _db;
  final AplicacionesRepository _aplicacionesRepository;
  final StockAllocationService _allocationService;

  /// Watches recorded seed treatments for [campaignId] with optional producer
  /// and plot filters, deriving exact scale-7 seed tonnage from stored bag
  /// counts and scale-4 bag weights.
  Stream<List<SeedTreatmentSummary>> watchTreatments(
    String campaignId, {
    String? producerId,
    String? plotId,
  }) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    final normalizedProducerId = _normalizeOptional(producerId);
    final normalizedPlotId = _normalizeOptional(plotId);

    return _buildTreatmentsQuery(
      normalizedCampaignId,
      producerId: normalizedProducerId,
      plotId: normalizedPlotId,
    ).watch().map(
      (rows) => rows.map(_mapTreatmentSummaryRow).toList(growable: false),
    );
  }

  /// Watches the full reactive detail of a single seed treatment ([treatmentId]),
  /// including active and annulled lines, `DOSIS_TN_SEMILLA` doses, derived
  /// physical quantities, and lot-level consumptions.
  Stream<SeedTreatmentDetail?> watchDetail(String treatmentId) {
    final normalizedId = _requireNonBlank(
      treatmentId,
      fieldName: 'treatmentId',
    );

    const sql = '''
WITH item_reversed AS (
  SELECT DISTINCT mk.referencia_id AS item_id
  FROM movimientos_kardex mk
  WHERE mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IN (
      SELECT sti.aplicacion_item_id
      FROM siembra_tratamiento_items sti
      WHERE sti.siembra_tratamiento_id = ?
    )
    AND mk.cantidad_signed = 0
    AND mk.observaciones = 'ANULACION_ITEM'
),
item_pending AS (
  SELECT
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS pending_qty
  FROM movimientos_kardex mk
  WHERE mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IN (
      SELECT sti.aplicacion_item_id
      FROM siembra_tratamiento_items sti
      WHERE sti.siembra_tratamiento_id = ?
    )
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
  GROUP BY mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
)
SELECT
  st.id AS treatment_id,
  st.aplicacion_id AS app_id,
  st.campana_lote_id AS plot_id,
  cl.nombre_lote AS plot_name,
  cl.productor_id AS producer_id,
  p.nombre AS producer_name,
  cl.hectareas AS plot_area,
  a.fecha_aplicacion AS date,
  st.bolsas_semilla AS bag_count,
  st.peso_bolsa_kg AS bag_weight_kg,
  st.observaciones AS treatment_notes,
  sti.id AS seed_item_id,
  sti.modo_calculo AS seed_item_mode,
  sti.dosis_tn_semilla AS seed_item_dose,
  ai.id AS app_item_id,
  ai.producto_id AS item_product_id,
  pr.nombre_canonico AS item_product_name,
  pr.unidad AS item_unit,
  ai.estado AS item_estado,
  CASE WHEN ir.item_id IS NOT NULL THEN 1 ELSE 0 END AS item_has_reversal_marker,
  ai.cantidad_aplicada AS item_quantity,
  ai.observaciones AS item_notes,
  COALESCE(ip.pending_qty, 0) AS item_pending_qty,
  aic.id AS consumption_id,
  aic.lote_stock_id AS consumption_lot_id,
  aic.cantidad_consumida AS consumption_qty,
  aic.costo_unit_bs AS consumption_unit_cost,
  aic.es_prepagado AS consumption_is_prepaid,
  aic.costo_bruto_bs AS consumption_gross_cents,
  aic.costo_neto_cobrar_bs AS consumption_net_cents,
  ls.nota_compra_item_id AS lot_invoice_item_id,
  ls.propietario_productor_id AS lot_owner_id,
  owner.nombre AS lot_owner_name,
  nc.nro_nota AS lot_note_number,
  prov.nombre AS lot_supplier_name
FROM siembra_tratamientos st
INNER JOIN aplicaciones a ON a.id = st.aplicacion_id
INNER JOIN campana_lotes cl ON cl.id = st.campana_lote_id
INNER JOIN productores p ON p.id = cl.productor_id
LEFT JOIN siembra_tratamiento_items sti ON sti.siembra_tratamiento_id = st.id
LEFT JOIN aplicacion_items ai ON ai.id = sti.aplicacion_item_id
LEFT JOIN productos pr ON pr.id = ai.producto_id
LEFT JOIN item_reversed ir ON ir.item_id = ai.id
LEFT JOIN item_pending ip ON ip.item_id = ai.id
LEFT JOIN aplicacion_item_consumos aic ON aic.aplicacion_item_id = ai.id
LEFT JOIN lotes_stock ls ON ls.id = aic.lote_stock_id
LEFT JOIN nota_compra_items nci ON nci.id = ls.nota_compra_item_id
LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
LEFT JOIN productores owner ON owner.id = ls.propietario_productor_id
WHERE st.id = ?
ORDER BY
  sti.created_at ASC,
  sti.id ASC,
  CASE
    WHEN aic.es_prepagado = 1
      AND ls.propietario_productor_id IS NOT NULL
      AND ls.propietario_productor_id = cl.productor_id THEN 0
    WHEN aic.es_prepagado = 1
      AND ls.propietario_productor_id IS NULL THEN 1
    WHEN aic.es_prepagado = 0 THEN 2
    ELSE 3
  END ASC,
  ls.fecha_ingreso ASC,
  ls.id ASC,
  aic.created_at ASC,
  aic.id ASC
''';

    return _db
        .customSelect(
          sql,
          variables: [
            Variable.withString(normalizedId),
            Variable.withString(normalizedId),
            Variable.withString(normalizedId),
          ],
          readsFrom: {
            _db.siembraTratamientos,
            _db.siembraTratamientoItems,
            _db.aplicaciones,
            _db.campanaLotes,
            _db.productores,
            _db.aplicacionItems,
            _db.productos,
            _db.movimientosKardex,
            _db.aplicacionItemConsumos,
            _db.lotesStock,
            _db.notaCompraItems,
            _db.notasCompra,
            _db.proveedores,
          },
        )
        .watch()
        .map((rows) {
          if (rows.isEmpty) {
            return null;
          }

          final first = rows.first;
          final bagCount = first.read<int>('bag_count');
          final bagWeightKg = first.read<int>('bag_weight_kg');
          final basis = SeedTreatmentBasis(
            bagCount: bagCount,
            bagWeightKg: bagWeightKg,
          );

          final itemBuilders = <String, _SeedDetailItemBuilder>{};
          for (final row in rows) {
            final seedItemId = row.readNullable<String>('seed_item_id');
            if (seedItemId == null) {
              continue;
            }

            final builder = itemBuilders.putIfAbsent(seedItemId, () {
              final rawEstado = row.read<String>('item_estado');
              final hasReversal =
                  row.read<int>('item_has_reversal_marker') == 1;
              final isActive = rawEstado == 'ACTIVO' && !hasReversal;
              return _SeedDetailItemBuilder(
                id: seedItemId,
                applicationItemId: row.read<String>('app_item_id'),
                productId: row.read<String>('item_product_id'),
                productName: row.read<String>('item_product_name'),
                unit: row.read<String>('item_unit'),
                isActive: isActive,
                state: isActive ? 'ACTIVO' : 'ANULADO',
                mode: row.read<String>('seed_item_mode'),
                dosePerTonneScale6: row.readNullable<int>('seed_item_dose'),
                quantityScale4: row.read<int>('item_quantity'),
                pendingQuantityScale4: isActive
                    ? row.read<int>('item_pending_qty')
                    : 0,
                notes: row.readNullable<String>('item_notes'),
              );
            });

            if (!builder.isActive) {
              continue;
            }

            final consumptionId = row.readNullable<String>('consumption_id');
            if (consumptionId == null ||
                !builder.seenConsumptionIds.add(consumptionId)) {
              continue;
            }

            final isPrepaid = row.read<int>('consumption_is_prepaid') == 1;
            final grossCents = row.read<int>('consumption_gross_cents');
            final netCents = row.read<int>('consumption_net_cents');
            final invoiceItemId = row.readNullable<String>(
              'lot_invoice_item_id',
            );
            final originLabel = formatLotOriginLabel(
              noteNumber: row.readNullable<String>('lot_note_number'),
              supplierName: row.readNullable<String>('lot_supplier_name'),
              isPrepaid: isPrepaid,
              ownerProducerName: row.readNullable<String>('lot_owner_name'),
              ownerProducerId: row.readNullable<String>('lot_owner_id'),
              hasInvoiceItemLink: invoiceItemId != null,
            );

            builder.consumptions.add(
              ApplicationConsumption(
                id: consumptionId,
                lotId: row.read<String>('consumption_lot_id'),
                quantity: row.read<int>('consumption_qty'),
                unitCost: row.read<int>('consumption_unit_cost'),
                grossCents: grossCents,
                netCents: netCents,
                originLabel: originLabel,
                isPrepaid: isPrepaid,
              ),
            );
            builder.grossCents = ScaledDecimal.safeAdd(
              builder.grossCents,
              grossCents,
              minValue: 0,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            builder.netCents = ScaledDecimal.safeAdd(
              builder.netCents,
              netCents,
              minValue: 0,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
          }

          var totalGrossCents = 0;
          var totalNetCents = 0;
          var activeItemCount = 0;
          var pendingItemCount = 0;
          final items = <SeedTreatmentItemDetail>[];

          for (final builder in itemBuilders.values) {
            final item = builder.build();
            items.add(item);
            if (builder.isActive) {
              activeItemCount += 1;
              if (item.pendingQuantityScale4 > 0) {
                pendingItemCount += 1;
              }
              totalGrossCents = ScaledDecimal.safeAdd(
                totalGrossCents,
                item.grossCents,
                minValue: 0,
                maxValue: ScaledDecimal.maxCentsScale2,
              );
              totalNetCents = ScaledDecimal.safeAdd(
                totalNetCents,
                item.netCents,
                minValue: 0,
                maxValue: ScaledDecimal.maxCentsScale2,
              );
            }
          }

          final prepaidDiscountCents = ScaledDecimal.safeSubtract(
            totalGrossCents,
            totalNetCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );

          return SeedTreatmentDetail(
            summary: SeedTreatmentSummary(
              id: first.read<String>('treatment_id'),
              applicationId: first.read<String>('app_id'),
              plotId: first.read<String>('plot_id'),
              plotName: first.read<String>('plot_name'),
              producerId: first.read<String>('producer_id'),
              producerName: first.read<String>('producer_name'),
              plotAreaScale2: first.read<int>('plot_area'),
              date: first.read<String>('date'),
              bagCount: bagCount,
              bagWeightKg: bagWeightKg,
              tonnesScale7: basis.tonnesScale7,
              grossCents: totalGrossCents,
              prepaidDiscountCents: prepaidDiscountCents,
              netCents: totalNetCents,
              activeItemCount: activeItemCount,
              pendingItemCount: pendingItemCount,
              notes: first.readNullable<String>('treatment_notes'),
            ),
            items: List<SeedTreatmentItemDetail>.unmodifiable(items),
          );
        });
  }

  /// Watches the campaign-level seed-treatment report: recorded treatments,
  /// per-product `SIEMBRA_INOCULANTE` retained purchases vs active seed
  /// consumption, and separate foliar vs inoculant monetary subtotals.
  Stream<SeedTreatmentCampaignReport> watchCampaignReport(String campaignId) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );

    return _db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            _db.siembraTratamientos,
            _db.siembraTratamientoItems,
            _db.aplicaciones,
            _db.aplicacionItems,
            _db.aplicacionItemConsumos,
            _db.movimientosKardex,
            _db.campanaLotes,
            _db.productores,
            _db.productos,
            _db.notasCompra,
            _db.notaCompraItems,
            _db.lotesStock,
          },
        )
        .watch()
        .asyncMap((_) => _loadCampaignReport(normalizedCampaignId));
  }

  /// Computes a non-persistent FIFO/prepaid allocation preview for [draft]
  /// without mutating the database.
  Future<List<SeedTreatmentItemPreview>> previewTreatment(
    SeedTreatmentDraft draft,
  ) async {
    final normalized = _validateDraft(draft);

    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(normalized.campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StockAllocationValidationException(
        'Campaign not found: ${normalized.campaignId}',
      );
    }
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StockAllocationValidationException(
        'Cannot record seed treatment in a closed campaign: '
        '${normalized.campaignId}.',
      );
    }

    final plot = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.equals(normalized.plotId))).getSingleOrNull();
    if (plot == null) {
      throw StockAllocationValidationException(
        'Campaign plot not found: ${normalized.plotId}',
      );
    }
    if (plot.campanaId != normalized.campaignId) {
      throw StockAllocationValidationException(
        'Plot ${plot.id} belongs to campaign ${plot.campanaId}, '
        'expected ${normalized.campaignId}.',
      );
    }
    if (plot.hectareas <= 0 || plot.hectareas > ScaledDecimal.maxAreaScale2) {
      throw StockAllocationValidationException(
        'Invalid plot area ${plot.hectareas} for plot ${plot.id}.',
      );
    }

    final appDraft = ApplicationDraft(
      campaignId: normalized.campaignId,
      plotId: normalized.plotId,
      stageOrder: 1,
      stageName: _defaultStageName,
      area: plot.hectareas,
      date: normalized.date,
      notes: normalized.notes,
      items: normalized.lines
          .map(
            (line) => ApplicationItemDraft(
              productId: line.productId,
              value: line.quantityScale4,
              mode: ApplicationCalculationModes.cantidadFija,
              allowCommonPrepaid: line.allowCommonPrepaid,
              shortagePolicy: line.shortagePolicy,
              manualAllocations: line.manualAllocations,
              notes: line.notes,
            ),
          )
          .toList(growable: false),
    );

    final previews = await _aplicacionesRepository.preview(appDraft);
    final result = <SeedTreatmentItemPreview>[];
    for (var i = 0; i < normalized.lines.length; i++) {
      final line = normalized.lines[i];
      final preview = previews[i];
      result.add(
        SeedTreatmentItemPreview(
          productId: line.productId,
          mode: line.mode,
          dosePerTonneScale6: line.dosePerTonneScale6,
          quantityScale4: preview.quantity,
          plan: preview.plan,
          consumptions: preview.consumptions,
          grossCents: preview.grossCents,
          netCents: preview.netCents,
          pendingQuantityScale4: preview.pendingQuantity,
        ),
      );
    }
    return List<SeedTreatmentItemPreview>.unmodifiable(result);
  }

  /// Atomically creates a seed-treatment header (`siembra_tratamientos`), its
  /// underlying fixed-quantity application and FIFO/prepaid allocations via
  /// [AplicacionesRepository.createApplication], and `DOSIS_TN_SEMILLA` line
  /// overlays (`siembra_tratamiento_items`).
  Future<String> createTreatment(SeedTreatmentDraft draft) async {
    final normalized = _validateDraft(draft);

    return _db.transaction(() async {
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(normalized.campaignId))).getSingleOrNull();
      if (campaign == null) {
        throw StockAllocationValidationException(
          'Campaign not found: ${normalized.campaignId}',
        );
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StockAllocationValidationException(
          'Cannot record seed treatment in a closed campaign: '
          '${normalized.campaignId}.',
        );
      }

      final plot = await (_db.select(
        _db.campanaLotes,
      )..where((t) => t.id.equals(normalized.plotId))).getSingleOrNull();
      if (plot == null) {
        throw StockAllocationValidationException(
          'Campaign plot not found: ${normalized.plotId}',
        );
      }
      if (plot.campanaId != normalized.campaignId) {
        throw StockAllocationValidationException(
          'Plot ${plot.id} belongs to campaign ${plot.campanaId}, '
          'expected ${normalized.campaignId}.',
        );
      }
      if (plot.hectareas <= 0 || plot.hectareas > ScaledDecimal.maxAreaScale2) {
        throw StockAllocationValidationException(
          'Invalid plot area ${plot.hectareas} for plot ${plot.id}.',
        );
      }

      final appDraft = ApplicationDraft(
        campaignId: normalized.campaignId,
        plotId: normalized.plotId,
        stageOrder: 1,
        stageName: _defaultStageName,
        area: plot.hectareas,
        date: normalized.date,
        notes: normalized.notes,
        items: normalized.lines
            .map(
              (line) => ApplicationItemDraft(
                productId: line.productId,
                value: line.quantityScale4,
                mode: ApplicationCalculationModes.cantidadFija,
                allowCommonPrepaid: line.allowCommonPrepaid,
                shortagePolicy: line.shortagePolicy,
                manualAllocations: line.manualAllocations,
                notes: line.notes,
              ),
            )
            .toList(growable: false),
      );

      final applicationId = await _aplicacionesRepository.createApplication(
        appDraft,
      );

      final insertedItems = await (_db.select(
        _db.aplicacionItems,
      )..where((t) => t.aplicacionId.equals(applicationId))).get();
      final itemByProductId = <String, AplicacionItem>{
        for (final item in insertedItems) item.productoId: item,
      };

      final now = AppDatabase.nowMicros();
      final treatmentId = AppDatabase.newId();
      await _db
          .into(_db.siembraTratamientos)
          .insert(
            SiembraTratamientosCompanion.insert(
              id: treatmentId,
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              campanaId: normalized.campaignId,
              campanaLoteId: normalized.plotId,
              aplicacionId: applicationId,
              bolsasSemilla: normalized.bagCount,
              pesoBolsaKg: normalized.bagWeightKg,
              observaciones: Value(normalized.notes),
              createdAt: Value(now),
            ),
          );

      for (final line in normalized.lines) {
        final appItem = itemByProductId[line.productId];
        if (appItem == null) {
          throw StateError(
            'Missing created application item for product ${line.productId} '
            'in application $applicationId.',
          );
        }
        await _db
            .into(_db.siembraTratamientoItems)
            .insert(
              SiembraTratamientoItemsCompanion.insert(
                id: AppDatabase.newId(),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
                siembraTratamientoId: treatmentId,
                aplicacionItemId: appItem.id,
                modoCalculo: Value(line.mode),
                dosisTnSemilla: Value(line.dosePerTonneScale6),
                createdAt: Value(now),
              ),
            );
      }

      return treatmentId;
    });
  }

  /// Updates a seed-treatment header (`siembra_tratamientos` and linked
  /// `aplicaciones`) inside an atomic transaction. When the seed tonnage basis
  /// changes, every active `DOSIS_TN_SEMILLA` line whose derived quantity
  /// changes is reversed (append-only Kardex) and re-recorded with a fresh
  /// overlay while leaving `CANTIDAD_FIJA` lines untouched.
  Future<void> updateTreatmentHeader(
    String treatmentId, {
    int? bagCount,
    int? bagWeightKg,
    String? date,
    String? notes,
    bool clearNotes = false,
    bool allowCommonPrepaid = false,
    StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
  }) async {
    final normalizedTreatmentId = _requireNonBlank(
      treatmentId,
      fieldName: 'treatmentId',
    );

    await _db.transaction(() async {
      final treatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.id.equals(normalizedTreatmentId)))
              .getSingleOrNull();
      if (treatment == null) {
        throw StockAllocationValidationException(
          'Seed treatment not found: $normalizedTreatmentId',
        );
      }
      await _assertCampaignOpen(treatment.campanaId);

      final application = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(treatment.aplicacionId))).getSingle();

      final nextBagCount = bagCount ?? treatment.bolsasSemilla;
      if (nextBagCount <= 0 || nextBagCount > _maxBagCount) {
        throw StockAllocationValidationException(
          'Bag count must be between 1 and $_maxBagCount, got $nextBagCount.',
        );
      }
      final nextBagWeightKg = bagWeightKg ?? treatment.pesoBolsaKg;
      if (nextBagWeightKg <= 0 ||
          nextBagWeightKg > ScaledDecimal.maxQuantityScale4) {
        throw StockAllocationValidationException(
          'Bag weight kg must be between 1 and '
          '${ScaledDecimal.maxQuantityScale4}, got $nextBagWeightKg.',
        );
      }
      final nextDate = date == null
          ? application.fechaAplicacion
          : normalizeCanonicalApplicationIsoDate(date, fieldName: 'date');
      final nextNotes = clearNotes
          ? null
          : (notes != null
                ? _normalizeOptional(notes)
                : treatment.observaciones);

      final SeedTreatmentBasis oldBasis;
      final SeedTreatmentBasis newBasis;
      try {
        oldBasis = SeedTreatmentBasis(
          bagCount: treatment.bolsasSemilla,
          bagWeightKg: treatment.pesoBolsaKg,
        );
        newBasis = SeedTreatmentBasis(
          bagCount: nextBagCount,
          bagWeightKg: nextBagWeightKg,
        );
      } on ArgumentError catch (error) {
        throw StockAllocationValidationException(error.message.toString());
      }

      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.siembraTratamientos,
      )..where((t) => t.id.equals(normalizedTreatmentId))).write(
        SiembraTratamientosCompanion(
          bolsasSemilla: Value(nextBagCount),
          pesoBolsaKg: Value(nextBagWeightKg),
          observaciones: Value(nextNotes),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );
      await (_db.update(
        _db.aplicaciones,
      )..where((t) => t.id.equals(treatment.aplicacionId))).write(
        AplicacionesCompanion(
          fechaAplicacion: Value(nextDate),
          observaciones: Value(nextNotes),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );

      if (newBasis.tonnesScale7 != oldBasis.tonnesScale7) {
        final overlays =
            await (_db.select(_db.siembraTratamientoItems)
                  ..where(
                    (t) => t.siembraTratamientoId.equals(normalizedTreatmentId),
                  )
                  ..orderBy([
                    (t) => OrderingTerm.asc(t.createdAt),
                    (t) => OrderingTerm.asc(t.id),
                  ]))
                .get();

        for (final overlay in overlays) {
          if (overlay.modoCalculo !=
                  SeedTreatmentCalculationModes.dosisTnSemilla ||
              overlay.dosisTnSemilla == null) {
            continue;
          }
          final oldItem =
              await (_db.select(_db.aplicacionItems)
                    ..where((t) => t.id.equals(overlay.aplicacionItemId)))
                  .getSingleOrNull();
          if (oldItem == null) {
            continue;
          }
          final isActive = await _isApplicationItemActive(oldItem);
          if (!isActive) {
            continue;
          }

          final int newQty;
          try {
            newQty = newBasis.quantityForDose(overlay.dosisTnSemilla!);
          } on ArgumentError catch (error) {
            throw StockAllocationValidationException(error.message.toString());
          }
          if (newQty == oldItem.cantidadAplicada) {
            continue;
          }

          final usedCommonPrepaid = await _itemUsedCommonPrepaid(oldItem.id);
          final hadPendingShortage = await _itemHasPendingShortage(oldItem.id);
          final effectiveAllowCommon = allowCommonPrepaid || usedCommonPrepaid;
          final effectiveShortagePolicy =
              (shortagePolicy == StockShortagePolicy.pendingInvoice ||
                  hadPendingShortage)
              ? StockShortagePolicy.pendingInvoice
              : StockShortagePolicy.block;

          await _allocationService.reverseItem(oldItem.id);
          final result = await _allocationService.recordItem(
            applicationId: treatment.aplicacionId,
            productId: oldItem.productoId,
            quantity: newQty,
            mode: ApplicationCalculationModes.cantidadFija,
            dose: null,
            notes: oldItem.observaciones,
            allowCommonPrepaid: effectiveAllowCommon,
            shortagePolicy: effectiveShortagePolicy,
          );
          final overlayNow = AppDatabase.nowMicros();
          await _db
              .into(_db.siembraTratamientoItems)
              .insert(
                SiembraTratamientoItemsCompanion.insert(
                  id: AppDatabase.newId(),
                  syncStatus: const Value('PENDING'),
                  updatedAt: Value(overlayNow),
                  siembraTratamientoId: normalizedTreatmentId,
                  aplicacionItemId: result.itemId,
                  modoCalculo: const Value(
                    SeedTreatmentCalculationModes.dosisTnSemilla,
                  ),
                  dosisTnSemilla: Value(overlay.dosisTnSemilla),
                  createdAt: Value(overlayNow),
                ),
              );
        }
      }
    });
  }

  /// Atomically appends and allocates one [SeedTreatmentLineDraft] onto an
  /// existing seed treatment, resolving `DOSIS_TN_SEMILLA` against the stored
  /// seed tonnage basis.
  Future<StockAllocationResult> addItem(
    String treatmentId,
    SeedTreatmentLineDraft draft,
  ) async {
    final normalizedTreatmentId = _requireNonBlank(
      treatmentId,
      fieldName: 'treatmentId',
    );
    return _db.transaction(() async {
      final treatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.id.equals(normalizedTreatmentId)))
              .getSingleOrNull();
      if (treatment == null) {
        throw StockAllocationValidationException(
          'Seed treatment not found: $normalizedTreatmentId',
        );
      }
      await _assertCampaignOpen(treatment.campanaId);

      final basis = SeedTreatmentBasis(
        bagCount: treatment.bolsasSemilla,
        bagWeightKg: treatment.pesoBolsaKg,
      );
      final line = _validateLine(draft, basis);
      final result = await _allocationService.recordItem(
        applicationId: treatment.aplicacionId,
        productId: line.productId,
        quantity: line.quantityScale4,
        mode: ApplicationCalculationModes.cantidadFija,
        dose: null,
        notes: line.notes,
        allowCommonPrepaid: line.allowCommonPrepaid,
        shortagePolicy: line.shortagePolicy,
        manualAllocations: line.manualAllocations.isEmpty
            ? null
            : line.manualAllocations,
      );
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.siembraTratamientoItems)
          .insert(
            SiembraTratamientoItemsCompanion.insert(
              id: AppDatabase.newId(),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              siembraTratamientoId: normalizedTreatmentId,
              aplicacionItemId: result.itemId,
              modoCalculo: Value(line.mode),
              dosisTnSemilla: Value(line.dosePerTonneScale6),
              createdAt: Value(now),
            ),
          );
      return result;
    });
  }

  /// Atomically reverses an active seed-treatment item (append-only Kardex)
  /// and replaces it with [updatedDraft] resolved against the stored basis.
  Future<StockAllocationResult> replaceItem(
    String applicationItemId,
    SeedTreatmentLineDraft updatedDraft,
  ) async {
    final normalizedItemId = _requireNonBlank(
      applicationItemId,
      fieldName: 'applicationItemId',
    );
    return _db.transaction(() async {
      final overlay =
          await (_db.select(_db.siembraTratamientoItems)
                ..where((t) => t.aplicacionItemId.equals(normalizedItemId)))
              .getSingleOrNull();
      if (overlay == null) {
        throw StockAllocationValidationException(
          'Application item $normalizedItemId is not linked to a seed treatment.',
        );
      }
      final treatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.id.equals(overlay.siembraTratamientoId)))
              .getSingle();
      await _assertCampaignOpen(treatment.campanaId);

      final oldItem = await (_db.select(
        _db.aplicacionItems,
      )..where((t) => t.id.equals(normalizedItemId))).getSingle();
      final isActive = await _isApplicationItemActive(oldItem);
      if (!isActive) {
        throw StockAllocationValidationException(
          'Cannot edit an already annulled seed treatment item: $normalizedItemId.',
        );
      }

      final basis = SeedTreatmentBasis(
        bagCount: treatment.bolsasSemilla,
        bagWeightKg: treatment.pesoBolsaKg,
      );
      final line = _validateLine(updatedDraft, basis);

      await _allocationService.reverseItem(normalizedItemId);
      final result = await _allocationService.recordItem(
        applicationId: treatment.aplicacionId,
        productId: line.productId,
        quantity: line.quantityScale4,
        mode: ApplicationCalculationModes.cantidadFija,
        dose: null,
        notes: line.notes,
        allowCommonPrepaid: line.allowCommonPrepaid,
        shortagePolicy: line.shortagePolicy,
        manualAllocations: line.manualAllocations.isEmpty
            ? null
            : line.manualAllocations,
      );
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.siembraTratamientoItems)
          .insert(
            SiembraTratamientoItemsCompanion.insert(
              id: AppDatabase.newId(),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              siembraTratamientoId: treatment.id,
              aplicacionItemId: result.itemId,
              modoCalculo: Value(line.mode),
              dosisTnSemilla: Value(line.dosePerTonneScale6),
              createdAt: Value(now),
            ),
          );
      return result;
    });
  }

  /// Idempotently reverses every active item of a seed treatment inside an
  /// atomic transaction (append-only Kardex).
  Future<void> voidTreatment(String treatmentId) async {
    final normalizedTreatmentId = _requireNonBlank(
      treatmentId,
      fieldName: 'treatmentId',
    );
    await _db.transaction(() async {
      final treatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.id.equals(normalizedTreatmentId)))
              .getSingleOrNull();
      if (treatment == null) {
        throw StockAllocationValidationException(
          'Seed treatment not found: $normalizedTreatmentId',
        );
      }
      await _assertCampaignOpen(treatment.campanaId);

      final overlays = await (_db.select(
        _db.siembraTratamientoItems,
      )..where((t) => t.siembraTratamientoId.equals(normalizedTreatmentId))).get();
      for (final overlay in overlays) {
        final item =
            await (_db.select(_db.aplicacionItems)
                  ..where((t) => t.id.equals(overlay.aplicacionItemId)))
                .getSingleOrNull();
        if (item != null && await _isApplicationItemActive(item)) {
          await _allocationService.reverseItem(item.id);
        }
      }
    });
  }

  Future<bool> _isApplicationItemActive(AplicacionItem item) async {
    if (item.estado != 'ACTIVO') {
      return false;
    }
    final marker = await _db
        .customSelect(
          '''
SELECT 1 AS hit
FROM movimientos_kardex mk
WHERE mk.tipo = 'APLICACION'
  AND mk.lote_stock_id IS NULL
  AND mk.referencia_tabla = 'aplicacion_items'
  AND mk.referencia_id = ?
  AND mk.cantidad_signed = 0
  AND mk.observaciones = 'ANULACION_ITEM'
LIMIT 1
''',
          variables: [Variable.withString(item.id)],
        )
        .getSingleOrNull();
    return marker == null;
  }

  Future<bool> _itemUsedCommonPrepaid(String itemId) async {
    final hit = await _db
        .customSelect(
          '''
SELECT 1 AS hit
FROM aplicacion_item_consumos aic
INNER JOIN lotes_stock ls ON ls.id = aic.lote_stock_id
WHERE aic.aplicacion_item_id = ?
  AND aic.es_prepagado = 1
  AND ls.propietario_productor_id IS NULL
LIMIT 1
''',
          variables: [Variable.withString(itemId)],
        )
        .getSingleOrNull();
    return hit != null;
  }

  Future<bool> _itemHasPendingShortage(String itemId) async {
    final row = await _db
        .customSelect(
          '''
SELECT -COALESCE(SUM(mk.cantidad_signed), 0) AS pending_qty
FROM movimientos_kardex mk
WHERE mk.tipo = 'APLICACION'
  AND mk.lote_stock_id IS NULL
  AND mk.referencia_tabla = 'aplicacion_items'
  AND mk.referencia_id = ?
  AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
''',
          variables: [Variable.withString(itemId)],
        )
        .getSingle();
    return row.read<int>('pending_qty') > 0;
  }

  _NormalizedSeedLineDraft _validateLine(
    SeedTreatmentLineDraft line,
    SeedTreatmentBasis basis,
  ) {
    final productId = _requireNonBlank(line.productId, fieldName: 'productId');
    final mode = line.mode.trim();
    if (!SeedTreatmentCalculationModes.values.contains(mode)) {
      throw StockAllocationValidationException(
        'Unsupported seed treatment calculation mode: $mode.',
      );
    }
    final int? normalizedDose;
    final int quantityScale4;
    if (mode == SeedTreatmentCalculationModes.dosisTnSemilla) {
      final dose = line.dosePerTonneScale6;
      if (dose == null || dose <= 0 || dose > ScaledDecimal.maxDoseScale6) {
        throw StockAllocationValidationException(
          'Dose per tonne must be between 1 and '
          '${ScaledDecimal.maxDoseScale6}, got $dose.',
        );
      }
      try {
        quantityScale4 = basis.quantityForDose(dose);
      } on ArgumentError catch (error) {
        throw StockAllocationValidationException(error.message.toString());
      }
      normalizedDose = dose;
    } else {
      final fixedQty = line.quantityScale4;
      if (fixedQty == null ||
          fixedQty <= 0 ||
          fixedQty > ScaledDecimal.maxQuantityScale4) {
        throw StockAllocationValidationException(
          'Fixed quantity must be between 1 and '
          '${ScaledDecimal.maxQuantityScale4}, got $fixedQty.',
        );
      }
      normalizedDose = null;
      quantityScale4 = fixedQty;
    }
    return _NormalizedSeedLineDraft(
      productId: productId,
      mode: mode,
      dosePerTonneScale6: normalizedDose,
      quantityScale4: quantityScale4,
      allowCommonPrepaid: line.allowCommonPrepaid,
      shortagePolicy: line.shortagePolicy,
      manualAllocations: List<ManualLotAllocation>.unmodifiable(
        line.manualAllocations,
      ),
      notes: _normalizeOptional(line.notes),
    );
  }

  /// Idempotently reverses a seed-treatment item via [StockAllocationService],
  /// rejecting closed campaigns.
  Future<void> reverseItem(String applicationItemId) async {
    final normalizedItemId = _requireNonBlank(
      applicationItemId,
      fieldName: 'applicationItemId',
    );
    await _db.transaction(() async {
      final seedOverlay =
          await (_db.select(_db.siembraTratamientoItems)
                ..where((t) => t.aplicacionItemId.equals(normalizedItemId)))
              .getSingleOrNull();
      if (seedOverlay == null) {
        throw StockAllocationValidationException(
          'Application item $normalizedItemId is not linked to a seed treatment.',
        );
      }
      final treatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.id.equals(seedOverlay.siembraTratamientoId)))
              .getSingle();
      await _assertCampaignOpen(treatment.campanaId);
      await _allocationService.reverseItem(normalizedItemId);
    });
  }

  /// Delegates manual lot reassignment for an existing seed-treatment consumption,
  /// rejecting closed campaigns.
  Future<void> reassignConsumption({
    required String consumptionId,
    required String targetLotId,
    bool allowCommonPrepaid = false,
  }) async {
    final normalizedConsumptionId = _requireNonBlank(
      consumptionId,
      fieldName: 'consumptionId',
    );
    await _db.transaction(() async {
      final consumption = await (_db.select(
        _db.aplicacionItemConsumos,
      )..where((t) => t.id.equals(normalizedConsumptionId))).getSingleOrNull();
      if (consumption == null) {
        throw StockAllocationValidationException(
          'Consumption not found: $normalizedConsumptionId',
        );
      }
      final item = await (_db.select(
        _db.aplicacionItems,
      )..where((t) => t.id.equals(consumption.aplicacionItemId))).getSingle();
      final app = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(item.aplicacionId))).getSingle();
      await _assertCampaignOpen(app.campanaId);
      await _allocationService.reassignConsumption(
        consumptionId: normalizedConsumptionId,
        targetLotId: targetLotId,
        allowCommonPrepaid: allowCommonPrepaid,
      );
    });
  }

  /// Returns eligible stock lots alongside hidden common prepaid lots and
  /// read-only foreign-owner prepaid lots for manual lot picking.
  Future<LotSelectionCatalog> inspectSelectableLots({
    required String plotId,
    required String productId,
    bool allowCommonPrepaid = false,
  }) {
    return _aplicacionesRepository.inspectSelectableLots(
      plotId: plotId,
      productId: productId,
      allowCommonPrepaid: allowCommonPrepaid,
    );
  }

  /// Returns all eligible stock lots with available quantity > 0 for [plotId]
  /// and [productId] so users can manually split seed-treatment consumption.
  Future<List<ApplicationLotOption>> listSelectableLots({
    required String plotId,
    required String productId,
    bool allowCommonPrepaid = false,
  }) {
    return _aplicacionesRepository.listSelectableLots(
      plotId: plotId,
      productId: productId,
      allowCommonPrepaid: allowCommonPrepaid,
    );
  }

  /// Delegates eligible lot lookup for seed-treatment consumption reassignment.
  Future<List<ApplicationLotOption>> eligibleLots({
    required String plotId,
    required String productId,
    required int quantity,
    bool allowCommonPrepaid = false,
    String? excludeLotId,
  }) {
    return _aplicacionesRepository.eligibleLots(
      plotId: plotId,
      productId: productId,
      quantity: quantity,
      allowCommonPrepaid: allowCommonPrepaid,
      excludeLotId: excludeLotId,
    );
  }

  Future<void> _assertCampaignOpen(String campaignId) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StockAllocationValidationException(
        'Campaign not found: $campaignId',
      );
    }
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StockAllocationValidationException(
        'Cannot modify seed treatment in a closed campaign: $campaignId.',
      );
    }
  }

  Selectable<QueryRow> _buildTreatmentsQuery(
    String campaignId, {
    String? producerId,
    String? plotId,
  }) {
    final whereClauses = <String>['st.campana_id = ?'];
    final filterVariables = <Variable<Object>>[Variable.withString(campaignId)];

    if (producerId != null) {
      whereClauses.add('cl.productor_id = ?');
      filterVariables.add(Variable.withString(producerId));
    }
    if (plotId != null) {
      whereClauses.add('st.campana_lote_id = ?');
      filterVariables.add(Variable.withString(plotId));
    }

    final sql =
        '''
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
),
item_costs AS (
  SELECT
    aic.aplicacion_item_id AS item_id,
    SUM(aic.costo_bruto_bs) AS gross_cents,
    SUM(aic.costo_neto_cobrar_bs) AS net_cents
  FROM aplicacion_item_consumos aic
  GROUP BY aic.aplicacion_item_id
),
item_pending AS (
  SELECT
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS pending_qty
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
  GROUP BY mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
),
app_stats AS (
  SELECT
    ai.aplicacion_id,
    SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL THEN 1 ELSE 0 END) AS active_item_count,
    SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL AND COALESCE(ip.pending_qty, 0) > 0 THEN 1 ELSE 0 END) AS pending_item_count,
    COALESCE(SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL THEN COALESCE(ic.gross_cents, 0) ELSE 0 END), 0) AS gross_cents,
    COALESCE(SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL THEN COALESCE(ic.net_cents, 0) ELSE 0 END), 0) AS net_cents
  FROM aplicacion_items ai
  LEFT JOIN item_reversed ir ON ir.item_id = ai.id
  LEFT JOIN item_costs ic ON ic.item_id = ai.id
  LEFT JOIN item_pending ip ON ip.item_id = ai.id
  GROUP BY ai.aplicacion_id
)
SELECT
  st.id,
  st.aplicacion_id AS app_id,
  st.campana_lote_id AS plot_id,
  cl.nombre_lote AS plot_name,
  cl.productor_id AS producer_id,
  p.nombre AS producer_name,
  cl.hectareas AS plot_area,
  a.fecha_aplicacion AS date,
  st.bolsas_semilla AS bag_count,
  st.peso_bolsa_kg AS bag_weight_kg,
  st.observaciones AS notes,
  COALESCE(s.gross_cents, 0) AS gross_cents,
  COALESCE(s.net_cents, 0) AS net_cents,
  COALESCE(s.active_item_count, 0) AS active_item_count,
  COALESCE(s.pending_item_count, 0) AS pending_item_count
FROM siembra_tratamientos st
INNER JOIN aplicaciones a ON a.id = st.aplicacion_id
INNER JOIN campana_lotes cl ON cl.id = st.campana_lote_id
INNER JOIN productores p ON p.id = cl.productor_id
LEFT JOIN app_stats s ON s.aplicacion_id = st.aplicacion_id
WHERE ${whereClauses.join(' AND ')}
ORDER BY a.fecha_aplicacion DESC, st.created_at DESC, st.id ASC
''';

    return _db.customSelect(
      sql,
      variables: [
        Variable.withString(campaignId),
        Variable.withString(campaignId),
        ...filterVariables,
      ],
      readsFrom: {
        _db.siembraTratamientos,
        _db.siembraTratamientoItems,
        _db.aplicaciones,
        _db.campanaLotes,
        _db.productores,
        _db.aplicacionItems,
        _db.aplicacionItemConsumos,
        _db.movimientosKardex,
      },
    );
  }

  SeedTreatmentSummary _mapTreatmentSummaryRow(QueryRow row) {
    final bagCount = row.read<int>('bag_count');
    final bagWeightKg = row.read<int>('bag_weight_kg');
    final basis = SeedTreatmentBasis(
      bagCount: bagCount,
      bagWeightKg: bagWeightKg,
    );
    final grossCents = row.read<int>('gross_cents');
    final netCents = row.read<int>('net_cents');
    final prepaidDiscountCents = ScaledDecimal.safeSubtract(
      grossCents,
      netCents,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    return SeedTreatmentSummary(
      id: row.read<String>('id'),
      applicationId: row.read<String>('app_id'),
      plotId: row.read<String>('plot_id'),
      plotName: row.read<String>('plot_name'),
      producerId: row.read<String>('producer_id'),
      producerName: row.read<String>('producer_name'),
      plotAreaScale2: row.read<int>('plot_area'),
      date: row.read<String>('date'),
      bagCount: bagCount,
      bagWeightKg: bagWeightKg,
      tonnesScale7: basis.tonnesScale7,
      grossCents: grossCents,
      prepaidDiscountCents: prepaidDiscountCents,
      netCents: netCents,
      activeItemCount: row.read<int>('active_item_count'),
      pendingItemCount: row.read<int>('pending_item_count'),
      notes: row.readNullable<String>('notes'),
    );
  }

  Future<SeedTreatmentCampaignReport> _loadCampaignReport(
    String campaignId,
  ) async {
    return _db.transaction(() async {
      final treatmentRows = await _buildTreatmentsQuery(campaignId).get();
      final treatments = treatmentRows
          .map(_mapTreatmentSummaryRow)
          .toList(growable: false);

      var totalBags = 0;
      var totalTonnesScale7 = BigInt.zero;
      for (final treatment in treatments) {
        totalBags = ScaledDecimal.safeAdd(totalBags, treatment.bagCount);
        totalTonnesScale7 += treatment.tonnesScale7;
      }

      const reconciliationSql = '''
WITH purchased AS (
  SELECT
    nci.producto_id,
    SUM(nci.cantidad_comprada) AS gross_qty,
    SUM(nci.cantidad_devuelta) AS returned_qty,
    SUM(nci.cantidad_comprada - nci.cantidad_devuelta) AS retained_qty,
    SUM(CASE WHEN nci.estado_entrega = 'RECIBIDO' THEN nci.cantidad_comprada - nci.cantidad_devuelta ELSE 0 END) AS received_qty,
    SUM(CASE WHEN nci.estado_entrega = 'POR_RECOGER' THEN nci.cantidad_comprada - nci.cantidad_devuelta ELSE 0 END) AS pending_pickup_qty,
    SUM(nci.subtotal_neto_bs) AS retained_cents
  FROM nota_compra_items nci
  INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
  WHERE nc.campana_id = ?
    AND nci.destino = 'SIEMBRA_INOCULANTE'
  GROUP BY nci.producto_id
),
item_reversed AS (
  SELECT DISTINCT mk.referencia_id AS item_id
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND mk.cantidad_signed = 0
    AND mk.observaciones = 'ANULACION_ITEM'
),
active_seed_items AS (
  SELECT
    ai.id AS item_id,
    ai.producto_id,
    ai.cantidad_aplicada
  FROM siembra_tratamiento_items sti
  INNER JOIN siembra_tratamientos st ON st.id = sti.siembra_tratamiento_id
  INNER JOIN aplicaciones a ON a.id = st.aplicacion_id
  INNER JOIN aplicacion_items ai ON ai.id = sti.aplicacion_item_id
  LEFT JOIN item_reversed ir ON ir.item_id = ai.id
  WHERE st.campana_id = ?
    AND a.campana_id = ?
    AND ai.estado = 'ACTIVO'
    AND ir.item_id IS NULL
),
item_consumptions AS (
  SELECT
    aic.aplicacion_item_id AS item_id,
    SUM(aic.cantidad_consumida) AS allocated_qty,
    SUM(aic.costo_bruto_bs) AS gross_cents,
    SUM(aic.costo_neto_cobrar_bs) AS net_cents
  FROM aplicacion_item_consumos aic
  INNER JOIN active_seed_items asi ON asi.item_id = aic.aplicacion_item_id
  GROUP BY aic.aplicacion_item_id
),
item_pending AS (
  SELECT
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS pending_qty
  FROM movimientos_kardex mk
  INNER JOIN active_seed_items asi ON asi.item_id = mk.referencia_id
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
  GROUP BY mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
),
applied AS (
  SELECT
    asi.producto_id,
    SUM(asi.cantidad_aplicada) AS applied_qty,
    COALESCE(SUM(COALESCE(ic.allocated_qty, 0)), 0) AS allocated_qty,
    COALESCE(SUM(COALESCE(ip.pending_qty, 0)), 0) AS pending_qty,
    COALESCE(SUM(COALESCE(ic.gross_cents, 0)), 0) AS gross_cents,
    COALESCE(SUM(COALESCE(ic.net_cents, 0)), 0) AS net_cents
  FROM active_seed_items asi
  LEFT JOIN item_consumptions ic ON ic.item_id = asi.item_id
  LEFT JOIN item_pending ip ON ip.item_id = asi.item_id
  GROUP BY asi.producto_id
),
product_keys AS (
  SELECT producto_id FROM purchased
  UNION
  SELECT producto_id FROM applied
)
SELECT
  pr.id AS product_id,
  pr.nombre_canonico AS product_name,
  pr.unidad AS unit,
  COALESCE(pur.gross_qty, 0) AS purchased_gross_qty,
  COALESCE(pur.returned_qty, 0) AS returned_qty,
  COALESCE(pur.retained_qty, 0) AS purchased_retained_qty,
  COALESCE(pur.received_qty, 0) AS received_qty,
  COALESCE(pur.pending_pickup_qty, 0) AS pending_pickup_qty,
  COALESCE(pur.retained_cents, 0) AS purchased_retained_cents,
  COALESCE(app.applied_qty, 0) AS applied_qty,
  COALESCE(app.allocated_qty, 0) AS allocated_qty,
  COALESCE(app.pending_qty, 0) AS pending_qty,
  COALESCE(app.gross_cents, 0) AS applied_gross_cents,
  COALESCE(app.net_cents, 0) AS applied_net_cents
FROM product_keys pk
INNER JOIN productos pr ON pr.id = pk.producto_id
LEFT JOIN purchased pur ON pur.producto_id = pk.producto_id
LEFT JOIN applied app ON app.producto_id = pk.producto_id
ORDER BY pr.nombre_canonico ASC, pr.id ASC
''';

      final reconciliationRows = await _db
          .customSelect(
            reconciliationSql,
            variables: [
              Variable.withString(campaignId),
              Variable.withString(campaignId),
              Variable.withString(campaignId),
              Variable.withString(campaignId),
              Variable.withString(campaignId),
            ],
          )
          .get();

      final byProduct = reconciliationRows
          .map((row) {
            final purchasedRetained = row.read<int>('purchased_retained_qty');
            final appliedQty = row.read<int>('applied_qty');
            final appliedGross = row.read<int>('applied_gross_cents');
            final appliedNet = row.read<int>('applied_net_cents');
            return SeedProductReconciliation(
              productId: row.read<String>('product_id'),
              productName: row.read<String>('product_name'),
              unit: row.read<String>('unit'),
              purchasedGrossQuantityScale4: row.read<int>(
                'purchased_gross_qty',
              ),
              returnedQuantityScale4: row.read<int>('returned_qty'),
              purchasedRetainedQuantityScale4: purchasedRetained,
              receivedQuantityScale4: row.read<int>('received_qty'),
              pendingPickupQuantityScale4: row.read<int>('pending_pickup_qty'),
              purchasedRetainedCents: row.read<int>('purchased_retained_cents'),
              appliedQuantityScale4: appliedQty,
              allocatedQuantityScale4: row.read<int>('allocated_qty'),
              pendingQuantityScale4: row.read<int>('pending_qty'),
              appliedGrossCents: appliedGross,
              appliedPrepaidDiscountCents: ScaledDecimal.safeSubtract(
                appliedGross,
                appliedNet,
                minValue: 0,
                maxValue: ScaledDecimal.maxCentsScale2,
              ),
              appliedNetCents: appliedNet,
              netRemainingQuantityScale4: ScaledDecimal.safeSubtract(
                purchasedRetained,
                appliedQty,
                minValue: -ScaledDecimal.maxQuantityScale4,
                maxValue: ScaledDecimal.maxQuantityScale4,
              ),
            );
          })
          .toList(growable: false);

      const subtotalsSql = '''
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
),
item_consumptions AS (
  SELECT
    aic.aplicacion_item_id AS item_id,
    SUM(aic.costo_bruto_bs) AS gross_cents,
    SUM(aic.costo_neto_cobrar_bs) AS net_cents
  FROM aplicacion_item_consumos aic
  GROUP BY aic.aplicacion_item_id
),
item_pending AS (
  SELECT
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS pending_qty
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
  GROUP BY mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
),
app_classified AS (
  SELECT
    a.id AS app_id,
    CASE WHEN st.id IS NOT NULL THEN 1 ELSE 0 END AS is_seed
  FROM aplicaciones a
  LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = a.id
  WHERE a.campana_id = ?
),
active_item_stats AS (
  SELECT
    ac.is_seed,
    ai.id AS item_id,
    COALESCE(ic.gross_cents, 0) AS gross_cents,
    COALESCE(ic.net_cents, 0) AS net_cents,
    CASE WHEN COALESCE(ip.pending_qty, 0) > 0 THEN 1 ELSE 0 END AS is_pending
  FROM app_classified ac
  INNER JOIN aplicacion_items ai ON ai.aplicacion_id = ac.app_id
  LEFT JOIN item_reversed ir ON ir.item_id = ai.id
  LEFT JOIN item_consumptions ic ON ic.item_id = ai.id
  LEFT JOIN item_pending ip ON ip.item_id = ai.id
  WHERE ai.estado = 'ACTIVO'
    AND ir.item_id IS NULL
),
app_counts AS (
  SELECT is_seed, COUNT(*) AS app_count
  FROM app_classified
  GROUP BY is_seed
),
item_aggs AS (
  SELECT
    is_seed,
    SUM(gross_cents) AS gross_cents,
    SUM(net_cents) AS net_cents,
    SUM(is_pending) AS pending_item_count
  FROM active_item_stats
  GROUP BY is_seed
)
SELECT
  ac.is_seed,
  ac.app_count,
  COALESCE(ia.gross_cents, 0) AS gross_cents,
  COALESCE(ia.net_cents, 0) AS net_cents,
  COALESCE(ia.pending_item_count, 0) AS pending_item_count
FROM app_counts ac
LEFT JOIN item_aggs ia ON ia.is_seed = ac.is_seed
''';

      final subtotalRows = await _db
          .customSelect(
            subtotalsSql,
            variables: [
              Variable.withString(campaignId),
              Variable.withString(campaignId),
              Variable.withString(campaignId),
            ],
          )
          .get();

      var foliarSubtotal = CampaignCategorySubtotal.empty;
      var inoculantSubtotal = CampaignCategorySubtotal.empty;

      for (final row in subtotalRows) {
        final isSeed = row.read<int>('is_seed') == 1;
        final grossCents = row.read<int>('gross_cents');
        final netCents = row.read<int>('net_cents');
        final subtotal = CampaignCategorySubtotal(
          applicationCount: row.read<int>('app_count'),
          grossCents: grossCents,
          prepaidDiscountCents: ScaledDecimal.safeSubtract(
            grossCents,
            netCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          ),
          netCents: netCents,
          pendingItemCount: row.read<int>('pending_item_count'),
        );
        if (isSeed) {
          inoculantSubtotal = subtotal;
        } else {
          foliarSubtotal = subtotal;
        }
      }

      return SeedTreatmentCampaignReport(
        campaignId: campaignId,
        treatments: List<SeedTreatmentSummary>.unmodifiable(treatments),
        totalBags: totalBags,
        totalTonnesScale7: totalTonnesScale7,
        byProduct: List<SeedProductReconciliation>.unmodifiable(byProduct),
        foliarSubtotal: foliarSubtotal,
        inoculantSubtotal: inoculantSubtotal,
      );
    });
  }

  _NormalizedSeedTreatmentDraft _validateDraft(SeedTreatmentDraft draft) {
    final campaignId = _requireNonBlank(
      draft.campaignId,
      fieldName: 'campaignId',
    );
    final plotId = _requireNonBlank(draft.plotId, fieldName: 'plotId');
    final date = normalizeCanonicalApplicationIsoDate(
      draft.date,
      fieldName: 'date',
    );
    if (draft.bagCount <= 0 || draft.bagCount > _maxBagCount) {
      throw StockAllocationValidationException(
        'Bag count must be between 1 and $_maxBagCount, got ${draft.bagCount}.',
      );
    }
    if (draft.bagWeightKg <= 0 ||
        draft.bagWeightKg > ScaledDecimal.maxQuantityScale4) {
      throw StockAllocationValidationException(
        'Bag weight kg must be between 1 and '
        '${ScaledDecimal.maxQuantityScale4}, got ${draft.bagWeightKg}.',
      );
    }
    if (draft.lines.isEmpty) {
      throw const StockAllocationValidationException(
        'Seed treatment must include at least one product line.',
      );
    }

    final SeedTreatmentBasis basis;
    try {
      basis = SeedTreatmentBasis(
        bagCount: draft.bagCount,
        bagWeightKg: draft.bagWeightKg,
      );
    } on ArgumentError catch (error) {
      throw StockAllocationValidationException(error.message.toString());
    }

    final seenProducts = <String>{};
    final normalizedLines = <_NormalizedSeedLineDraft>[];

    for (final line in draft.lines) {
      final productId = _requireNonBlank(
        line.productId,
        fieldName: 'productId',
      );
      if (!seenProducts.add(productId)) {
        throw StockAllocationValidationException(
          'Duplicate seed treatment product line for product $productId.',
        );
      }
      final mode = line.mode.trim();
      if (!SeedTreatmentCalculationModes.values.contains(mode)) {
        throw StockAllocationValidationException(
          'Unsupported seed treatment calculation mode: $mode.',
        );
      }

      final int? normalizedDose;
      final int quantityScale4;
      if (mode == SeedTreatmentCalculationModes.dosisTnSemilla) {
        final dose = line.dosePerTonneScale6;
        if (dose == null || dose <= 0 || dose > ScaledDecimal.maxDoseScale6) {
          throw StockAllocationValidationException(
            'Dose per tonne must be between 1 and '
            '${ScaledDecimal.maxDoseScale6}, got $dose.',
          );
        }
        try {
          quantityScale4 = basis.quantityForDose(dose);
        } on ArgumentError catch (error) {
          throw StockAllocationValidationException(error.message.toString());
        }
        normalizedDose = dose;
      } else {
        final fixedQty = line.quantityScale4;
        if (fixedQty == null ||
            fixedQty <= 0 ||
            fixedQty > ScaledDecimal.maxQuantityScale4) {
          throw StockAllocationValidationException(
            'Fixed quantity must be between 1 and '
            '${ScaledDecimal.maxQuantityScale4}, got $fixedQty.',
          );
        }
        normalizedDose = null;
        quantityScale4 = fixedQty;
      }

      normalizedLines.add(
        _NormalizedSeedLineDraft(
          productId: productId,
          mode: mode,
          dosePerTonneScale6: normalizedDose,
          quantityScale4: quantityScale4,
          allowCommonPrepaid: line.allowCommonPrepaid,
          shortagePolicy: line.shortagePolicy,
          manualAllocations: List<ManualLotAllocation>.unmodifiable(
            line.manualAllocations,
          ),
          notes: _normalizeOptional(line.notes),
        ),
      );
    }

    return _NormalizedSeedTreatmentDraft(
      campaignId: campaignId,
      plotId: plotId,
      date: date,
      bagCount: draft.bagCount,
      bagWeightKg: draft.bagWeightKg,
      notes: _normalizeOptional(draft.notes),
      lines: List<_NormalizedSeedLineDraft>.unmodifiable(normalizedLines),
    );
  }

  String _requireNonBlank(String value, {required String fieldName}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw StockAllocationValidationException('$fieldName must not be blank.');
    }
    return trimmed;
  }

  String? _normalizeOptional(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }
}

class _NormalizedSeedTreatmentDraft {
  const _NormalizedSeedTreatmentDraft({
    required this.campaignId,
    required this.plotId,
    required this.date,
    required this.bagCount,
    required this.bagWeightKg,
    required this.notes,
    required this.lines,
  });

  final String campaignId;
  final String plotId;
  final String date;
  final int bagCount;
  final int bagWeightKg;
  final String? notes;
  final List<_NormalizedSeedLineDraft> lines;
}

class _NormalizedSeedLineDraft {
  const _NormalizedSeedLineDraft({
    required this.productId,
    required this.mode,
    required this.dosePerTonneScale6,
    required this.quantityScale4,
    required this.allowCommonPrepaid,
    required this.shortagePolicy,
    required this.manualAllocations,
    required this.notes,
  });

  final String productId;
  final String mode;
  final int? dosePerTonneScale6;
  final int quantityScale4;
  final bool allowCommonPrepaid;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation> manualAllocations;
  final String? notes;
}

class _SeedDetailItemBuilder {
  _SeedDetailItemBuilder({
    required this.id,
    required this.applicationItemId,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.isActive,
    required this.state,
    required this.mode,
    required this.dosePerTonneScale6,
    required this.quantityScale4,
    required this.pendingQuantityScale4,
    required this.notes,
  });

  final String id;
  final String applicationItemId;
  final String productId;
  final String productName;
  final String unit;
  final bool isActive;
  final String state;
  final String mode;
  final int? dosePerTonneScale6;
  final int quantityScale4;
  final int pendingQuantityScale4;
  final String? notes;

  final Set<String> seenConsumptionIds = <String>{};
  final List<ApplicationConsumption> consumptions = <ApplicationConsumption>[];
  int grossCents = 0;
  int netCents = 0;

  SeedTreatmentItemDetail build() {
    return SeedTreatmentItemDetail(
      id: id,
      applicationItemId: applicationItemId,
      productId: productId,
      productName: productName,
      unit: unit,
      state: state,
      mode: mode,
      dosePerTonneScale6: dosePerTonneScale6,
      quantityScale4: quantityScale4,
      grossCents: isActive ? grossCents : 0,
      netCents: isActive ? netCents : 0,
      pendingQuantityScale4: isActive ? pendingQuantityScale4 : 0,
      consumptions: isActive
          ? List<ApplicationConsumption>.unmodifiable(consumptions)
          : const <ApplicationConsumption>[],
      notes: notes,
    );
  }
}
