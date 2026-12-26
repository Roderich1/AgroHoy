import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/stock_allocation_plan.dart';

export '../domain/stock_allocation_plan.dart'
    show
        InsufficientStockException,
        ManualLotAllocation,
        StockAllocationResult,
        StockAllocationValidationException,
        StockShortagePolicy,
        planManualStockAllocation;

part 'stock_allocation_adjustments.dart';

/// Orchestrates atomic FIFO + prepaid stock allocations and ledger adjustments
/// against local Drift storage.
class StockAllocationService {
  StockAllocationService(this._db);

  final AppDatabase _db;

  /// Records a single agronomic [AplicacionItem] and allocates its quantity
  /// across eligible [LotesStock] layers inside an atomic database transaction.
  Future<StockAllocationResult> recordItem({
    required String applicationId,
    required String productId,
    required int quantity,
    String mode = 'CANTIDAD_FIJA',
    int? dose,
    String? notes,
    bool allowCommonPrepaid = false,
    StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
    List<ManualLotAllocation>? manualAllocations,
  }) async {
    if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
      throw StockAllocationValidationException(
        'Quantity must be between 1 and '
        '${ScaledDecimal.maxQuantityScale4}, got $quantity.',
      );
    }
    if (mode != 'CANTIDAD_FIJA' && mode != 'DOSIS_HA') {
      throw StockAllocationValidationException(
        'Invalid calculation mode: $mode.',
      );
    }
    if (dose != null && (dose < 0 || dose > ScaledDecimal.maxDoseScale6)) {
      throw StockAllocationValidationException(
        'Dose must be between 0 and ${ScaledDecimal.maxDoseScale6}, got $dose.',
      );
    }

    return _db.transaction(() async {
      final application = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(applicationId))).getSingleOrNull();
      if (application == null) {
        throw StockAllocationValidationException(
          'Application not found: $applicationId',
        );
      }
      await _assertCampaignOpen(application.campanaId);

      if (mode == 'DOSIS_HA') {
        if (dose == null || dose <= 0) {
          throw StockAllocationValidationException(
            'Dose must be positive for DOSIS_HA mode, got $dose.',
          );
        }
        final expectedQuantity = ScaledDecimal.quantityFromDoseAndArea(
          doseScale6: dose,
          areaScale2: application.hectareasAplicadas,
        );
        if (quantity != expectedQuantity) {
          throw StockAllocationValidationException(
            'Quantity $quantity does not match DOSIS_HA expected '
            '$expectedQuantity (dose=$dose, area=${application.hectareasAplicadas}).',
          );
        }
      }

      final plot =
          await (_db.select(_db.campanaLotes)
                ..where((t) => t.id.equals(application.campanaLoteId)))
              .getSingleOrNull();
      if (plot == null) {
        throw StockAllocationValidationException(
          'Campaign plot not found: ${application.campanaLoteId}',
        );
      }
      if (plot.campanaId != application.campanaId) {
        throw StockAllocationValidationException(
          'Application campaign ${application.campanaId} does not match '
          'plot campaign ${plot.campanaId}.',
        );
      }

      final product = await (_db.select(
        _db.productos,
      )..where((t) => t.id.equals(productId))).getSingleOrNull();
      if (product == null) {
        throw StockAllocationValidationException(
          'Product not found: $productId',
        );
      }

      final lotRows =
          await (_db.select(_db.lotesStock)
                ..where(
                  (t) =>
                      t.campanaId.equals(application.campanaId) &
                      t.productoId.equals(product.id) &
                      t.cantidadDisponible.isBiggerThanValue(0),
                )
                ..orderBy([
                  (t) => OrderingTerm.asc(t.fechaIngreso),
                  (t) => OrderingTerm.asc(t.id),
                ]))
              .get();

      final candidates = lotRows
          .map(_toStockLayerCandidate)
          .toList(growable: false);
      final plan = (manualAllocations != null && manualAllocations.isNotEmpty)
          ? planManualStockAllocation(
              campaignId: application.campanaId,
              productId: product.id,
              ownerProducerId: plot.productorId,
              requestedQuantity: quantity,
              candidates: candidates,
              manualAllocations: manualAllocations,
              allowCommonPrepaid: allowCommonPrepaid,
              shortagePolicy: shortagePolicy,
            )
          : planStockAllocation(
              campaignId: application.campanaId,
              productId: product.id,
              ownerProducerId: plot.productorId,
              requestedQuantity: quantity,
              candidates: candidates,
              allowCommonPrepaid: allowCommonPrepaid,
              shortagePolicy: shortagePolicy,
            );

      final now = AppDatabase.nowMicros();
      final itemId = AppDatabase.newId();

      await _db
          .into(_db.aplicacionItems)
          .insert(
            AplicacionItemsCompanion.insert(
              id: itemId,
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              aplicacionId: application.id,
              productoId: product.id,
              modoCalculo: Value(mode),
              dosisHa: Value(dose),
              cantidadAplicada: quantity,
              observaciones: Value(notes),
            ),
          );

      for (final step in plan.consumptions) {
        final updatedRows =
            await (_db.update(_db.lotesStock)..where(
                  (t) =>
                      t.id.equals(step.lotId) &
                      t.cantidadDisponible.equals(step.previousAvailable) &
                      t.cantidadDisponible.isBiggerOrEqualValue(
                        step.consumedQuantity,
                      ),
                ))
                .write(
                  LotesStockCompanion(
                    cantidadDisponible: Value(step.remainingAvailable),
                    updatedAt: Value(now),
                    syncStatus: const Value('PENDING'),
                  ),
                );
        if (updatedRows != 1) {
          throw InsufficientStockException(
            productId: product.id,
            requestedQuantity: quantity,
            availableQuantity: plan.allocatedQuantity,
            missingQuantity: plan.pendingQuantity,
            message:
                'Concurrent stock update prevented consuming lot ${step.lotId}.',
          );
        }

        final consumptionId = AppDatabase.newId();
        await _db
            .into(_db.aplicacionItemConsumos)
            .insert(
              AplicacionItemConsumosCompanion.insert(
                id: consumptionId,
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
                createdAt: Value(now),
                aplicacionItemId: itemId,
                loteStockId: step.lotId,
                cantidadConsumida: step.consumedQuantity,
                costoUnitBs: step.unitCostScale4,
                esPrepagado: Value(step.isPrepaid ? 1 : 0),
              ),
            );

        await _appendKardexMovement(
          now: now,
          campaignId: application.campanaId,
          productId: product.id,
          lotId: step.lotId,
          tipo: 'APLICACION',
          quantitySigned: -step.consumedQuantity,
          unitCostScale4: step.unitCostScale4,
          referenceTable: 'aplicacion_item_consumos',
          referenceId: consumptionId,
        );
      }

      if (plan.pendingQuantity > 0) {
        await _appendKardexMovement(
          now: now,
          campaignId: application.campanaId,
          productId: product.id,
          lotId: null,
          tipo: 'APLICACION',
          quantitySigned: -plan.pendingQuantity,
          unitCostScale4: 0,
          referenceTable: 'aplicacion_items',
          referenceId: itemId,
          notes: '$pendingShortagePrefix consumo sin lote asignado',
        );
      }

      var grossCents = 0;
      var netCents = 0;
      if (plan.consumptions.isNotEmpty) {
        final persistedConsumptions = await (_db.select(
          _db.aplicacionItemConsumos,
        )..where((t) => t.aplicacionItemId.equals(itemId))).get();

        for (final row in persistedConsumptions) {
          final rowGross = row.costoBrutoBs;
          final rowNet = row.costoNetoCobrarBs;
          if (rowGross == null || rowNet == null) {
            throw StateError(
              'Database did not compute generated cost columns for consumption ${row.id}.',
            );
          }
          grossCents = ScaledDecimal.safeAdd(
            grossCents,
            rowGross,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          netCents = ScaledDecimal.safeAdd(
            netCents,
            rowNet,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
        }
      }

      return StockAllocationResult(
        itemId: itemId,
        grossCents: grossCents,
        netCents: netCents,
        pendingQuantity: plan.pendingQuantity,
      );
    });
  }

  /// Reassigns an existing [AplicacionItemConsumo] to another eligible
  /// [LoteStock] atomically, releasing the old lot, debiting the target lot,
  /// recomputing stored unit cost/prepaid flag, and appending `+old` / `-new`
  /// Kardex movements.
  Future<void> reassignConsumption({
    required String consumptionId,
    required String targetLotId,
    bool allowCommonPrepaid = false,
  }) => _reassignConsumptionImpl(
    consumptionId: consumptionId,
    targetLotId: targetLotId,
    allowCommonPrepaid: allowCommonPrepaid,
  );

  /// Idempotently reverses an [AplicacionItem], restoring all active lot
  /// balances, appending compensating Kardex movements, removing active
  /// consumption rows, clearing open pending shortages, preserving the
  /// agronomic item, and writing a zero-quantity `ANULACION_ITEM` marker.
  Future<void> reverseItem(String itemId) => _reverseItemImpl(itemId);

  /// Settles all or part of an open `PENDIENTE_FACTURA:` shortage movement
  /// against an eligible [LoteStock] inside an atomic transaction, returning
  /// the newly created `aplicacion_item_consumos` ID.
  Future<String> settlePendingShortage({
    required String movementId,
    required String targetLotId,
    int? quantity,
    bool allowCommonPrepaid = false,
  }) => _settlePendingShortageImpl(
    movementId: movementId,
    targetLotId: targetLotId,
    quantity: quantity,
    allowCommonPrepaid: allowCommonPrepaid,
  );
}
