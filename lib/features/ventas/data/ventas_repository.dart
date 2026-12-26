import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../../costos_operativos/data/operating_costs_repository.dart';
import '../domain/producer_profitability.dart';
import '../domain/sale_audit.dart';
import '../domain/sale_models.dart';

export '../domain/producer_profitability.dart';
export '../domain/sale_audit.dart';
export '../domain/sale_models.dart';

/// Typed Drift repository for harvest sale liquidations (`liquidaciones_venta`),
/// delivery trips (`entrega_grano_items`), weighbridge discrepancy auditing,
/// and dynamic N-producer campaign profitability reports.
class VentasRepository {
  VentasRepository(this._db);

  final AppDatabase _db;

  Future<String> createLiquidation(
    SaleLiquidationDraft draft, {
    bool registerInCashLedger = false,
  }) async {
    final normalized = _validateDraft(draft);
    if (registerInCashLedger &&
        (normalized.paymentState != SalePaymentStates.pagada ||
            normalized.paymentDate == null ||
            normalized.printedTotalCents <= 0)) {
      throw ArgumentError(
        'Para registrar en Caja Común, confirma la venta pagada, la fecha '
        'de pago y un total cobrado mayor que cero.',
      );
    }

    return _db.transaction(() async {
      await _assertCampaignOpen(normalized.campaignId);
      final resolvedItems = await _resolveAndValidateItems(
        campaignId: normalized.campaignId,
        items: normalized.items,
      );

      final liquidationId = AppDatabase.newId();
      final now = AppDatabase.nowMicros();

      await _db
          .into(_db.liquidacionesVenta)
          .insert(
            LiquidacionesVentaCompanion.insert(
              id: liquidationId,
              syncStatus: const Value('PENDING'),
              campanaId: normalized.campaignId,
              industria: normalized.industry,
              acopio: Value(normalized.collectionCenter),
              cliente: Value(normalized.client),
              grano: Value(normalized.grain),
              fechaPago: Value(normalized.paymentDate),
              estadoPago: Value(normalized.paymentState),
              precioTnBs: normalized.pricePerTonneScale4,
              fotoBoletaUrl: Value(normalized.photoPath),
              totalImpresoBs: normalized.printedTotalCents,
              observaciones: Value(normalized.notes),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );

      for (final item in resolvedItems) {
        await _db
            .into(_db.entregaGranoItems)
            .insert(
              EntregaGranoItemsCompanion.insert(
                id: AppDatabase.newId(),
                syncStatus: const Value('PENDING'),
                liquidacionVentaId: liquidationId,
                campanaLoteId: item.plotId,
                productorId: item.producerId,
                fechaIngreso: item.entryDate,
                nroGuia: item.guideNumber,
                placa: Value(item.plate),
                pesoNetoKg: item.netWeightKgScale4,
                descuentoKg: Value(item.discountKgScale4),
                pesoLiquidoKg: item.liquidWeightKgScale4,
                precioUnitBs: item.unitPricePerTonneScale4,
                totalBs: item.totalCents,
                pesoLiquidoAuditadoKg: Value(item.auditedLiquidWeightKgScale4),
                observaciones: Value(item.notes),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            );
      }

      if (registerInCashLedger) {
        // The buyer's printed receipt total is the confirmed payment, not the
        // independently recalculated value used for sales discrepancy audits.
        await CashLedgerRepository(_db).recordMovement(
          campaignId: normalized.campaignId,
          category: CashCategory.industryPayment,
          date: normalized.paymentDate!,
          description: 'Pago de industria: ${normalized.industry}',
          grossCents: normalized.printedTotalCents,
          origin: CashMovementOrigin(
            table: CashOriginTable.saleLiquidation,
            id: liquidationId,
          ),
        );
      }

      return liquidationId;
    });
  }

  Future<void> updateLiquidation(
    String liquidationId,
    SaleLiquidationDraft draft,
  ) async {
    final normalizedId = _requireNonBlank(
      liquidationId,
      fieldName: 'liquidationId',
    );
    final normalized = _validateDraft(draft);

    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.liquidacionesVenta,
      )..where((t) => t.id.equals(normalizedId))).getSingleOrNull();
      if (existing == null) {
        throw StateError('Sale liquidation not found: $normalizedId');
      }
      if (existing.campanaId != normalized.campaignId) {
        throw StateError(
          'Cannot change campaign on an existing sale liquidation: $normalizedId',
        );
      }
      await _assertCampaignOpen(existing.campanaId);

      final resolvedItems = await _resolveAndValidateItems(
        campaignId: existing.campanaId,
        items: normalized.items,
      );
      final now = AppDatabase.nowMicros();

      await (_db.update(
        _db.liquidacionesVenta,
      )..where((t) => t.id.equals(normalizedId))).write(
        LiquidacionesVentaCompanion(
          industria: Value(normalized.industry),
          acopio: Value(normalized.collectionCenter),
          cliente: Value(normalized.client),
          grano: Value(normalized.grain),
          fechaPago: Value(normalized.paymentDate),
          estadoPago: Value(normalized.paymentState),
          precioTnBs: Value(normalized.pricePerTonneScale4),
          fotoBoletaUrl: Value(normalized.photoPath),
          totalImpresoBs: Value(normalized.printedTotalCents),
          observaciones: Value(normalized.notes),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );

      await (_db.delete(
        _db.entregaGranoItems,
      )..where((t) => t.liquidacionVentaId.equals(normalizedId))).go();

      for (final item in resolvedItems) {
        await _db
            .into(_db.entregaGranoItems)
            .insert(
              EntregaGranoItemsCompanion.insert(
                id: AppDatabase.newId(),
                syncStatus: const Value('PENDING'),
                liquidacionVentaId: normalizedId,
                campanaLoteId: item.plotId,
                productorId: item.producerId,
                fechaIngreso: item.entryDate,
                nroGuia: item.guideNumber,
                placa: Value(item.plate),
                pesoNetoKg: item.netWeightKgScale4,
                descuentoKg: Value(item.discountKgScale4),
                pesoLiquidoKg: item.liquidWeightKgScale4,
                precioUnitBs: item.unitPricePerTonneScale4,
                totalBs: item.totalCents,
                pesoLiquidoAuditadoKg: Value(item.auditedLiquidWeightKgScale4),
                observaciones: Value(item.notes),
                createdAt: Value(now),
                updatedAt: Value(now),
              ),
            );
      }
    });
  }

  Future<void> updatePaymentStatus(
    String liquidationId, {
    required String paymentState,
    String? paymentDate,
    bool registerInCashLedger = false,
  }) async {
    final normalizedId = _requireNonBlank(
      liquidationId,
      fieldName: 'liquidationId',
    );
    final normalizedState = paymentState.trim().toUpperCase();
    if (!SalePaymentStates.values.contains(normalizedState)) {
      throw ArgumentError.value(
        paymentState,
        'paymentState',
        'Invalid payment state',
      );
    }
    final normalizedDate = _normalizeOptionalIsoDate(
      paymentDate,
      fieldName: 'paymentDate',
    );

    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.liquidacionesVenta,
      )..where((t) => t.id.equals(normalizedId))).getSingleOrNull();
      if (existing == null) {
        throw StateError('Sale liquidation not found: $normalizedId');
      }
      await _assertCampaignOpen(existing.campanaId);

      await (_db.update(
        _db.liquidacionesVenta,
      )..where((t) => t.id.equals(normalizedId))).write(
        LiquidacionesVentaCompanion(
          estadoPago: Value(normalizedState),
          fechaPago: Value(normalizedDate),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(AppDatabase.nowMicros()),
        ),
      );

      if (registerInCashLedger && normalizedState == SalePaymentStates.pagada) {
        if (normalizedDate == null || existing.totalImpresoBs <= 0) {
          throw ArgumentError(
            'Para registrar en Caja Común, indica fecha de pago y un total mayor que cero.',
          );
        }
        final cashRepo = CashLedgerRepository(_db);
        final active = await cashRepo.findActiveMovementByOrigin(
          CashOriginTable.saleLiquidation,
          normalizedId,
        );
        if (active == null) {
          await cashRepo.recordMovement(
            campaignId: existing.campanaId,
            category: CashCategory.industryPayment,
            date: normalizedDate,
            description: 'Pago de industria: ${existing.industria}',
            grossCents: existing.totalImpresoBs,
            origin: CashMovementOrigin(
              table: CashOriginTable.saleLiquidation,
              id: normalizedId,
            ),
          );
        }
      }
    });
  }

  Future<void> deleteLiquidation(
    String liquidationId, {
    bool voidLinkedCashMovement = false,
  }) async {
    final normalizedId = _requireNonBlank(
      liquidationId,
      fieldName: 'liquidationId',
    );

    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.liquidacionesVenta,
      )..where((t) => t.id.equals(normalizedId))).getSingleOrNull();
      if (existing == null) {
        throw StateError('Sale liquidation not found: $normalizedId');
      }
      await _assertCampaignOpen(existing.campanaId);

      final cashRepo = CashLedgerRepository(_db);
      final linked = await cashRepo.findActiveMovementByOrigin(
        CashOriginTable.saleLiquidation,
        normalizedId,
      );
      if (linked != null) {
        if (!voidLinkedCashMovement) {
          throw StateError(
            'No se puede eliminar esta liquidación porque tiene un asiento activo en Caja Común. '
            'Anúlalo primero o confirma la anulación conjunta.',
          );
        }
        await cashRepo.voidMovement(
          linked.id,
          reason: 'Liquidación de venta eliminada (${existing.industria})',
        );
      }

      await (_db.delete(
        _db.liquidacionesVenta,
      )..where((t) => t.id.equals(normalizedId))).go();
    });
  }

  Stream<List<SaleLiquidationSummary>> watchLiquidations(String campaignId) {
    final normalizedCampaignId = campaignId.trim();
    if (normalizedCampaignId.isEmpty) {
      return Stream.value(const <SaleLiquidationSummary>[]);
    }

    final query =
        _db.select(_db.liquidacionesVenta).join([
            leftOuterJoin(
              _db.entregaGranoItems,
              _db.entregaGranoItems.liquidacionVentaId.equalsExp(
                _db.liquidacionesVenta.id,
              ),
            ),
            leftOuterJoin(
              _db.productores,
              _db.productores.id.equalsExp(_db.entregaGranoItems.productorId),
            ),
          ])
          ..where(_db.liquidacionesVenta.campanaId.equals(normalizedCampaignId))
          ..orderBy([
            OrderingTerm.desc(_db.liquidacionesVenta.createdAt),
            OrderingTerm.asc(_db.liquidacionesVenta.industria),
            OrderingTerm.asc(_db.liquidacionesVenta.id),
            OrderingTerm.asc(_db.entregaGranoItems.fechaIngreso),
            OrderingTerm.asc(_db.entregaGranoItems.nroGuia),
            OrderingTerm.asc(_db.entregaGranoItems.id),
          ]);

    return query.watch().map((rows) {
      final grouped = <String, _LiquidationSummaryBuilder>{};
      for (final row in rows) {
        final liq = row.readTable(_db.liquidacionesVenta);
        final item = row.readTableOrNull(_db.entregaGranoItems);
        final producer = row.readTableOrNull(_db.productores);

        final builder = grouped.putIfAbsent(
          liq.id,
          () => _LiquidationSummaryBuilder(liq),
        );
        if (item != null && builder.seenItemIds.add(item.id)) {
          builder.auditInputs.add(
            GrainDeliveryAuditInput(
              guideNumber: item.nroGuia,
              netWeightKgScale4: item.pesoNetoKg,
              discountKgScale4: item.descuentoKg,
              liquidWeightKgScale4: item.pesoLiquidoKg,
              unitPricePerTonneScale4: item.precioUnitBs,
              storedTotalCents: item.totalBs,
              auditedLiquidWeightKgScale4: item.pesoLiquidoAuditadoKg,
            ),
          );
          if (producer != null) {
            builder.producerNames.add(producer.nombre);
          }
          final guide = item.nroGuia.trim();
          if (guide.isNotEmpty) {
            builder.guideNumbers.add(guide);
          }
          final plate = item.placa?.trim();
          if (plate != null && plate.isNotEmpty) {
            builder.vehiclePlates.add(plate);
          }
        }
      }

      return grouped.values
          .map((builder) => builder.build())
          .toList(growable: false);
    });
  }

  Stream<SaleLiquidationDetail?> watchLiquidationDetail(String liquidationId) {
    final normalizedId = liquidationId.trim();
    if (normalizedId.isEmpty) {
      return Stream.value(null);
    }

    final query =
        _db.select(_db.liquidacionesVenta).join([
            leftOuterJoin(
              _db.entregaGranoItems,
              _db.entregaGranoItems.liquidacionVentaId.equalsExp(
                _db.liquidacionesVenta.id,
              ),
            ),
            leftOuterJoin(
              _db.campanaLotes,
              _db.campanaLotes.id.equalsExp(
                _db.entregaGranoItems.campanaLoteId,
              ),
            ),
            leftOuterJoin(
              _db.productores,
              _db.productores.id.equalsExp(_db.entregaGranoItems.productorId),
            ),
          ])
          ..where(_db.liquidacionesVenta.id.equals(normalizedId))
          ..orderBy([
            OrderingTerm.asc(_db.entregaGranoItems.fechaIngreso),
            OrderingTerm.asc(_db.entregaGranoItems.nroGuia),
            OrderingTerm.asc(_db.entregaGranoItems.createdAt),
            OrderingTerm.asc(_db.entregaGranoItems.id),
          ]);

    return query.watch().map((rows) {
      if (rows.isEmpty) {
        return null;
      }
      final liq = rows.first.readTable(_db.liquidacionesVenta);
      final items = <GrainDeliveryItemDetail>[];
      final auditInputs = <GrainDeliveryAuditInput>[];

      for (final row in rows) {
        final item = row.readTableOrNull(_db.entregaGranoItems);
        if (item == null) {
          continue;
        }
        final plot = row.readTableOrNull(_db.campanaLotes);
        final producer = row.readTableOrNull(_db.productores);
        final itemAudit = GrainDeliveryAudit.fromRow(item);

        items.add(
          GrainDeliveryItemDetail(
            item: item,
            plotName: plot?.nombreLote ?? '',
            producerName: producer?.nombre ?? '',
            audit: itemAudit,
          ),
        );
        auditInputs.add(
          GrainDeliveryAuditInput(
            guideNumber: item.nroGuia,
            netWeightKgScale4: item.pesoNetoKg,
            discountKgScale4: item.descuentoKg,
            liquidWeightKgScale4: item.pesoLiquidoKg,
            unitPricePerTonneScale4: item.precioUnitBs,
            storedTotalCents: item.totalBs,
            auditedLiquidWeightKgScale4: item.pesoLiquidoAuditadoKg,
          ),
        );
      }

      return SaleLiquidationDetail(
        liquidation: liq,
        items: List<GrainDeliveryItemDetail>.unmodifiable(items),
        audit: SaleLiquidationAudit.evaluate(
          printedTotalCents: liq.totalImpresoBs,
          items: auditInputs,
        ),
      );
    });
  }

  Stream<CampaignProfitabilityReport> watchCampaignProfitability(
    String campaignId, {
    int anomalyThresholdBps = defaultYieldAnomalyThresholdBps,
  }) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    return _db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            _db.campanas,
            _db.campanaLotes,
            _db.productores,
            _db.liquidacionesVenta,
            _db.entregaGranoItems,
            _db.aplicaciones,
            _db.aplicacionItems,
            _db.aplicacionItemConsumos,
            _db.movimientosKardex,
            _db.siembraTratamientos,
            _db.costosOperativos,
            _db.costosOperativosRepartos,
            _db.cajaMovimientos,
            _db.compensacionesSocios,
            _db.arrastresSaldosSocios,
          },
        )
        .watch()
        .asyncMap(
          (_) => getCampaignProfitability(
            normalizedCampaignId,
            anomalyThresholdBps: anomalyThresholdBps,
          ),
        );
  }

  Future<CampaignProfitabilityReport> getCampaignProfitability(
    String campaignId, {
    int anomalyThresholdBps = defaultYieldAnomalyThresholdBps,
  }) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );

    return _db.transaction(() async {
      const areasSql = '''
SELECT
  cl.productor_id,
  p.nombre AS producer_name,
  SUM(cl.hectareas) AS hectareas_totales
FROM campana_lotes cl
INNER JOIN productores p ON p.id = cl.productor_id
WHERE cl.campana_id = ?
GROUP BY cl.productor_id, p.nombre
ORDER BY LOWER(p.nombre) ASC, cl.productor_id ASC
''';
      final areaRows = await _db
          .customSelect(
            areasSql,
            variables: [Variable.withString(normalizedCampaignId)],
          )
          .get();

      const salesSql = '''
SELECT
  egi.productor_id,
  COUNT(*) AS trip_count,
  COALESCE(SUM(egi.peso_liquido_kg), 0) AS total_liquid_kg,
  COALESCE(SUM(egi.total_bs), 0) AS total_revenue_cents
FROM entrega_grano_items egi
INNER JOIN liquidaciones_venta lv ON lv.id = egi.liquidacion_venta_id
WHERE lv.campana_id = ?
GROUP BY egi.productor_id
''';
      final salesRows = await _db
          .customSelect(
            salesSql,
            variables: [Variable.withString(normalizedCampaignId)],
          )
          .get();
      final salesByProducer = <String, ({int trips, int kg, int cents})>{
        for (final row in salesRows)
          row.read<String>('productor_id'): (
            trips: row.read<int>('trip_count'),
            kg: row.read<int>('total_liquid_kg'),
            cents: row.read<int>('total_revenue_cents'),
          ),
      };

      const costsSql = '''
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
  cl.productor_id,
  COALESCE(SUM(CASE WHEN st.id IS NULL THEN aic.costo_bruto_bs ELSE 0 END), 0) AS foliar_gross,
  COALESCE(SUM(CASE WHEN st.id IS NULL THEN aic.costo_neto_cobrar_bs ELSE 0 END), 0) AS foliar_net,
  COALESCE(SUM(CASE WHEN st.id IS NOT NULL THEN aic.costo_bruto_bs ELSE 0 END), 0) AS inoc_gross,
  COALESCE(SUM(CASE WHEN st.id IS NOT NULL THEN aic.costo_neto_cobrar_bs ELSE 0 END), 0) AS inoc_net
FROM campana_lotes cl
INNER JOIN aplicaciones a
  ON a.campana_lote_id = cl.id AND a.campana_id = cl.campana_id
INNER JOIN aplicacion_items ai ON ai.aplicacion_id = a.id
INNER JOIN aplicacion_item_consumos aic ON aic.aplicacion_item_id = ai.id
LEFT JOIN item_reversed ir ON ir.item_id = ai.id
LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = a.id
WHERE cl.campana_id = ?
  AND ai.estado = 'ACTIVO'
  AND ir.item_id IS NULL
GROUP BY cl.productor_id
''';
      final costRows = await _db
          .customSelect(
            costsSql,
            variables: [
              Variable.withString(normalizedCampaignId),
              Variable.withString(normalizedCampaignId),
            ],
          )
          .get();
      final costsByProducer =
          <
            String,
            ({int foliarGross, int foliarNet, int inocGross, int inocNet})
          >{
            for (final row in costRows)
              row.read<String>('productor_id'): (
                foliarGross: row.read<int>('foliar_gross'),
                foliarNet: row.read<int>('foliar_net'),
                inocGross: row.read<int>('inoc_gross'),
                inocNet: row.read<int>('inoc_net'),
              ),
          };

      final operatingByProducer = await OperatingCostsRepository(_db)
          .totalsByProducer(normalizedCampaignId);
      final campaign =
          await (_db.select(_db.campanas)
                ..where((table) => table.id.equals(normalizedCampaignId)))
              .getSingleOrNull();
      final cash = campaign == null
          ? null
          : await CashLedgerRepository(_db).getSnapshot(normalizedCampaignId);
      final partnerByProducer = {
        for (final partner
            in cash?.partnerBalances ?? const <CashPartnerBalance>[])
          partner.producerId: partner.balanceCents,
      };

      final producerRows =
          <({String producerId, String producerName, int hectareasScale2})>[
            for (final row in areaRows)
              (
                producerId: row.read<String>('productor_id'),
                producerName: row.read<String>('producer_name'),
                hectareasScale2: row.read<int>('hectareas_totales'),
              ),
          ];
      final existingProducerIds = producerRows
          .map((row) => row.producerId)
          .toSet();
      final missingProducerIds =
          {...operatingByProducer.keys, ...partnerByProducer.keys}
              .where((id) => !existingProducerIds.contains(id))
              .toList(growable: false);
      if (missingProducerIds.isNotEmpty) {
        final missingProducers = await (_db.select(
          _db.productores,
        )..where((t) => t.id.isIn(missingProducerIds))).get();
        for (final producer in missingProducers) {
          producerRows.add((
            producerId: producer.id,
            producerName: producer.nombre,
            hectareasScale2: 0,
          ));
        }
        producerRows.sort((a, b) {
          final byName = a.producerName.toLowerCase().compareTo(
            b.producerName.toLowerCase(),
          );
          return byName != 0 ? byName : a.producerId.compareTo(b.producerId);
        });
      }

      final inputs = producerRows
          .map((row) {
            final producerId = row.producerId;
            final sale = salesByProducer[producerId];
            final cost = costsByProducer[producerId];
            final operating = operatingByProducer[producerId];
            return ProducerProfitabilityInput(
              producerId: producerId,
              producerName: row.producerName,
              hectareasScale2: row.hectareasScale2,
              tripCount: sale?.trips ?? 0,
              liquidKgScale4: sale?.kg ?? 0,
              grossRevenueCents: sale?.cents ?? 0,
              foliarGrossCents: cost?.foliarGross ?? 0,
              foliarNetCents: cost?.foliarNet ?? 0,
              inoculantGrossCents: cost?.inocGross ?? 0,
              inoculantNetCents: cost?.inocNet ?? 0,
              operatingCostCents: operating?.expenseCents ?? 0,
              seedSaleRevenueCents: operating?.revenueCents ?? 0,
              partnerAccountNetCents: partnerByProducer[producerId] ?? 0,
            );
          })
          .toList(growable: false);

      return CampaignProfitabilityReport.build(
        campaignId: normalizedCampaignId,
        inputs: inputs,
        anomalyThresholdBps: anomalyThresholdBps,
      );
    });
  }

  Future<void> _assertCampaignOpen(String campaignId) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('Campaign not found: $campaignId');
    }
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StateError(
        'Closed campaign does not allow sale modifications: $campaignId',
      );
    }
  }

  Future<List<_ResolvedDeliveryItem>> _resolveAndValidateItems({
    required String campaignId,
    required List<_NormalizedDeliveryDraft> items,
  }) async {
    final plotIds = items.map((i) => i.plotId).toSet().toList(growable: false);
    final plotRows = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.isIn(plotIds))).get();
    final plotById = <String, CampanaLote>{for (final p in plotRows) p.id: p};

    final resolved = <_ResolvedDeliveryItem>[];
    for (final item in items) {
      final plot = plotById[item.plotId];
      if (plot == null) {
        throw StateError('Campaign plot not found: ${item.plotId}');
      }
      if (plot.campanaId != campaignId) {
        throw StateError(
          'Plot ${plot.id} belongs to campaign ${plot.campanaId}, '
          'expected $campaignId.',
        );
      }
      final producerId = item.producerId ?? plot.productorId;
      if (producerId != plot.productorId) {
        throw StateError(
          'Producer $producerId does not match plot ${plot.id} owner '
          '${plot.productorId}.',
        );
      }
      resolved.add(
        _ResolvedDeliveryItem(
          plotId: plot.id,
          producerId: producerId,
          entryDate: item.entryDate,
          guideNumber: item.guideNumber,
          plate: item.plate,
          netWeightKgScale4: item.netWeightKgScale4,
          discountKgScale4: item.discountKgScale4,
          liquidWeightKgScale4: item.liquidWeightKgScale4,
          unitPricePerTonneScale4: item.unitPricePerTonneScale4,
          totalCents: item.totalCents,
          auditedLiquidWeightKgScale4: item.auditedLiquidWeightKgScale4,
          notes: item.notes,
        ),
      );
    }
    return resolved;
  }

  _NormalizedSaleDraft _validateDraft(SaleLiquidationDraft draft) {
    final campaignId = _requireNonBlank(
      draft.campaignId,
      fieldName: 'campaignId',
    );
    final industry = _requireNonBlank(
      draft.industry,
      fieldName: 'industry',
      maxLength: 120,
    );
    final grain = _requireNonBlank(
      draft.grain.toUpperCase(),
      fieldName: 'grain',
      maxLength: 60,
    );
    final paymentState = draft.paymentState.trim().toUpperCase();
    if (!SalePaymentStates.values.contains(paymentState)) {
      throw ArgumentError.value(
        draft.paymentState,
        'paymentState',
        'Must be PENDIENTE, PARCIAL, or PAGADA',
      );
    }
    final paymentDate = _normalizeOptionalIsoDate(
      draft.paymentDate,
      fieldName: 'paymentDate',
    );
    if (draft.pricePerTonneScale4 < 0 ||
        draft.pricePerTonneScale4 > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        draft.pricePerTonneScale4,
        0,
        ScaledDecimal.maxPriceScale4,
        'pricePerTonneScale4',
      );
    }
    if (draft.printedTotalCents < -ScaledDecimal.maxCentsScale2 ||
        draft.printedTotalCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        draft.printedTotalCents,
        -ScaledDecimal.maxCentsScale2,
        ScaledDecimal.maxCentsScale2,
        'printedTotalCents',
      );
    }
    if (draft.items.isEmpty) {
      throw ArgumentError.value(
        draft.items,
        'items',
        'Sale liquidation must contain at least one delivery item',
      );
    }

    final normalizedItems = draft.items
        .map(
          (item) => _validateItemDraft(
            item,
            headerPricePerTonneScale4: draft.pricePerTonneScale4,
          ),
        )
        .toList(growable: false);

    return _NormalizedSaleDraft(
      campaignId: campaignId,
      industry: industry,
      collectionCenter: _normalizeOptional(
        draft.collectionCenter,
        fieldName: 'collectionCenter',
        maxLength: 120,
      ),
      client: _normalizeOptional(
        draft.client,
        fieldName: 'client',
        maxLength: 120,
      ),
      grain: grain,
      paymentDate: paymentDate,
      paymentState: paymentState,
      pricePerTonneScale4: draft.pricePerTonneScale4,
      photoPath: _normalizeOptional(draft.photoPath, fieldName: 'photoPath'),
      printedTotalCents: draft.printedTotalCents,
      notes: _normalizeOptional(draft.notes, fieldName: 'notes'),
      items: normalizedItems,
    );
  }

  _NormalizedDeliveryDraft _validateItemDraft(
    GrainDeliveryItemDraft item, {
    required int headerPricePerTonneScale4,
  }) {
    final plotId = _requireNonBlank(item.plotId, fieldName: 'plotId');
    final producerId = _normalizeOptional(
      item.producerId,
      fieldName: 'producerId',
    );
    final entryDate = normalizeCanonicalIsoDate(
      item.entryDate,
      fieldName: 'entryDate',
    );
    final guideNumber = _requireNonBlank(
      item.guideNumber,
      fieldName: 'guideNumber',
      maxLength: 60,
    );
    final plate = _normalizeOptional(
      item.plate,
      fieldName: 'plate',
      maxLength: 30,
    );

    if (item.netWeightKgScale4 == 0 ||
        item.netWeightKgScale4 < -ScaledDecimal.maxQuantityScale4 ||
        item.netWeightKgScale4 > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.value(
        item.netWeightKgScale4,
        'netWeightKgScale4',
        'Must be non-zero and within scale-4 bounds',
      );
    }
    if (item.discountKgScale4 < 0 ||
        item.discountKgScale4 > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        item.discountKgScale4,
        0,
        ScaledDecimal.maxQuantityScale4,
        'discountKgScale4',
      );
    }

    final liquidKg = item.resolvedLiquidKg();
    if (liquidKg < -ScaledDecimal.maxQuantityScale4 ||
        liquidKg > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        liquidKg,
        -ScaledDecimal.maxQuantityScale4,
        ScaledDecimal.maxQuantityScale4,
        'liquidWeightKgScale4',
      );
    }

    final unitPrice = item.resolvedUnitPrice(headerPricePerTonneScale4);
    if (unitPrice < 0 || unitPrice > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        unitPrice,
        0,
        ScaledDecimal.maxPriceScale4,
        'unitPricePerTonneScale4',
      );
    }

    final totalCents = item.resolvedTotalCents(headerPricePerTonneScale4);
    if (totalCents < -ScaledDecimal.maxCentsScale2 ||
        totalCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        totalCents,
        -ScaledDecimal.maxCentsScale2,
        ScaledDecimal.maxCentsScale2,
        'totalCents',
      );
    }

    final auditedKg = item.auditedLiquidWeightKgScale4;
    if (auditedKg != null &&
        (auditedKg < -ScaledDecimal.maxQuantityScale4 ||
            auditedKg > ScaledDecimal.maxQuantityScale4)) {
      throw RangeError.range(
        auditedKg,
        -ScaledDecimal.maxQuantityScale4,
        ScaledDecimal.maxQuantityScale4,
        'auditedLiquidWeightKgScale4',
      );
    }

    return _NormalizedDeliveryDraft(
      plotId: plotId,
      producerId: producerId,
      entryDate: entryDate,
      guideNumber: guideNumber,
      plate: plate,
      netWeightKgScale4: item.netWeightKgScale4,
      discountKgScale4: item.discountKgScale4,
      liquidWeightKgScale4: liquidKg,
      unitPricePerTonneScale4: unitPrice,
      totalCents: totalCents,
      auditedLiquidWeightKgScale4: auditedKg,
      notes: _normalizeOptional(item.notes, fieldName: 'notes'),
    );
  }

  String _requireNonBlank(
    String value, {
    required String fieldName,
    int? maxLength,
  }) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(value, fieldName, 'Must not be blank');
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw ArgumentError.value(
        value,
        fieldName,
        'Must be at most $maxLength characters',
      );
    }
    return trimmed;
  }

  String? _normalizeOptional(
    String? value, {
    required String fieldName,
    int? maxLength,
  }) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw ArgumentError.value(
        value,
        fieldName,
        'Must be at most $maxLength characters',
      );
    }
    return trimmed;
  }

  String? _normalizeOptionalIsoDate(
    String? value, {
    required String fieldName,
  }) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return normalizeCanonicalIsoDate(trimmed, fieldName: fieldName);
  }
}

class _LiquidationSummaryBuilder {
  _LiquidationSummaryBuilder(this.liquidation);

  final LiquidacionVenta liquidation;
  final Set<String> seenItemIds = <String>{};
  final List<GrainDeliveryAuditInput> auditInputs = <GrainDeliveryAuditInput>[];
  final Set<String> producerNames = <String>{};
  final Set<String> guideNumbers = <String>{};
  final Set<String> vehiclePlates = <String>{};

  SaleLiquidationSummary build() {
    final names = producerNames.toList(growable: false)..sort();
    final guides = guideNumbers.toList(growable: false)..sort();
    final plates = vehiclePlates.toList(growable: false)..sort();
    return SaleLiquidationSummary(
      liquidation: liquidation,
      audit: SaleLiquidationAudit.evaluate(
        printedTotalCents: liquidation.totalImpresoBs,
        items: auditInputs,
      ),
      producerNames: List<String>.unmodifiable(names),
      guideNumbers: List<String>.unmodifiable(guides),
      vehiclePlates: List<String>.unmodifiable(plates),
    );
  }
}

class _NormalizedSaleDraft {
  const _NormalizedSaleDraft({
    required this.campaignId,
    required this.industry,
    required this.collectionCenter,
    required this.client,
    required this.grain,
    required this.paymentDate,
    required this.paymentState,
    required this.pricePerTonneScale4,
    required this.photoPath,
    required this.printedTotalCents,
    required this.notes,
    required this.items,
  });

  final String campaignId;
  final String industry;
  final String? collectionCenter;
  final String? client;
  final String grain;
  final String? paymentDate;
  final String paymentState;
  final int pricePerTonneScale4;
  final String? photoPath;
  final int printedTotalCents;
  final String? notes;
  final List<_NormalizedDeliveryDraft> items;
}

class _NormalizedDeliveryDraft {
  const _NormalizedDeliveryDraft({
    required this.plotId,
    required this.producerId,
    required this.entryDate,
    required this.guideNumber,
    required this.plate,
    required this.netWeightKgScale4,
    required this.discountKgScale4,
    required this.liquidWeightKgScale4,
    required this.unitPricePerTonneScale4,
    required this.totalCents,
    required this.auditedLiquidWeightKgScale4,
    required this.notes,
  });

  final String plotId;
  final String? producerId;
  final String entryDate;
  final String guideNumber;
  final String? plate;
  final int netWeightKgScale4;
  final int discountKgScale4;
  final int liquidWeightKgScale4;
  final int unitPricePerTonneScale4;
  final int totalCents;
  final int? auditedLiquidWeightKgScale4;
  final String? notes;
}

class _ResolvedDeliveryItem {
  const _ResolvedDeliveryItem({
    required this.plotId,
    required this.producerId,
    required this.entryDate,
    required this.guideNumber,
    required this.plate,
    required this.netWeightKgScale4,
    required this.discountKgScale4,
    required this.liquidWeightKgScale4,
    required this.unitPricePerTonneScale4,
    required this.totalCents,
    required this.auditedLiquidWeightKgScale4,
    required this.notes,
  });

  final String plotId;
  final String producerId;
  final String entryDate;
  final String guideNumber;
  final String? plate;
  final int netWeightKgScale4;
  final int discountKgScale4;
  final int liquidWeightKgScale4;
  final int unitPricePerTonneScale4;
  final int totalCents;
  final int? auditedLiquidWeightKgScale4;
  final String? notes;
}
