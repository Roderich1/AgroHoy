part of 'stock_allocation_service.dart';

/// Prefix marking null-lot `APLICACION` pending-invoice Kardex entries and offsets.
const String pendingShortagePrefix = 'PENDIENTE_FACTURA:';

/// Stable zero-quantity Kardex observation marking a reversed `AplicacionItem`.
const String itemReversalMarker = 'ANULACION_ITEM';

/// Active agronomic application item state (`aplicacion_items.estado`).
const String applicationItemStateActivo = 'ACTIVO';

/// Reversed agronomic application item state (`aplicacion_items.estado`).
const String applicationItemStateAnulado = 'ANULADO';

class _ApplicationItemContext {
  const _ApplicationItemContext({
    required this.item,
    required this.application,
    required this.plot,
  });

  final AplicacionItem item;
  final Aplicacion application;
  final CampanaLote plot;
}

extension _StockAllocationAdjustments on StockAllocationService {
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
        'Cannot modify applications or stock in a closed campaign: $campaignId.',
      );
    }
  }

  StockLayerCandidate _toStockLayerCandidate(LoteStock row) {
    return StockLayerCandidate(
      id: row.id,
      campaignId: row.campanaId,
      productId: row.productoId,
      isPrepaid: row.esPrepagado == 1,
      ownerProducerId: row.propietarioProductorId,
      availableQuantity: row.cantidadDisponible,
      unitCostScale4: row.costoUnitBs,
      entryDate: row.fechaIngreso,
    );
  }

  Future<void> _appendKardexMovement({
    required int now,
    required String campaignId,
    required String productId,
    required String? lotId,
    required String tipo,
    required int quantitySigned,
    required int unitCostScale4,
    required String referenceTable,
    required String referenceId,
    String? notes,
  }) async {
    await _db
        .into(_db.movimientosKardex)
        .insert(
          MovimientosKardexCompanion.insert(
            id: AppDatabase.newId(),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
            campanaId: campaignId,
            productoId: productId,
            loteStockId: Value(lotId),
            tipo: tipo,
            cantidadSigned: quantitySigned,
            costoUnitBs: Value(unitCostScale4),
            referenciaTabla: Value(referenceTable),
            referenciaId: Value(referenceId),
            fechaMovimiento: Value(now),
            observaciones: Value(notes),
          ),
        );
  }

  Future<_ApplicationItemContext> _loadItemContext(String itemId) async {
    final item = await (_db.select(
      _db.aplicacionItems,
    )..where((t) => t.id.equals(itemId))).getSingleOrNull();
    if (item == null) {
      throw StockAllocationValidationException(
        'Application item not found: $itemId',
      );
    }

    final application = await (_db.select(
      _db.aplicaciones,
    )..where((t) => t.id.equals(item.aplicacionId))).getSingleOrNull();
    if (application == null) {
      throw StockAllocationValidationException(
        'Application not found for item $itemId: ${item.aplicacionId}',
      );
    }

    final plot = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.equals(application.campanaLoteId))).getSingleOrNull();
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

    return _ApplicationItemContext(
      item: item,
      application: application,
      plot: plot,
    );
  }

  Future<bool> _isItemReversed(AplicacionItem item) async {
    if (item.estado == applicationItemStateAnulado) {
      return true;
    }
    final markers =
        await (_db.select(_db.movimientosKardex)..where(
              (t) =>
                  t.tipo.equals('APLICACION') &
                  t.loteStockId.isNull() &
                  t.referenciaTabla.equals('aplicacion_items') &
                  t.referenciaId.equals(item.id) &
                  t.cantidadSigned.equals(0) &
                  t.observaciones.equals(itemReversalMarker),
            ))
            .get();
    return markers.isNotEmpty;
  }

  Future<int> _outstandingPendingForItem({
    required String campaignId,
    required String productId,
    required String itemId,
  }) async {
    final rows =
        await (_db.select(_db.movimientosKardex)..where(
              (t) =>
                  t.campanaId.equals(campaignId) &
                  t.productoId.equals(productId) &
                  t.tipo.equals('APLICACION') &
                  t.loteStockId.isNull() &
                  t.referenciaTabla.equals('aplicacion_items') &
                  t.referenciaId.equals(itemId),
            ))
            .get();

    var netSigned = 0;
    for (final row in rows) {
      final obs = row.observaciones;
      if (obs == null || !obs.startsWith(pendingShortagePrefix)) {
        continue;
      }
      netSigned = ScaledDecimal.safeAdd(
        netSigned,
        row.cantidadSigned,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }

    if (netSigned >= 0) {
      return 0;
    }
    return -netSigned;
  }

  Future<void> _releaseLotBalance({
    required LoteStock lot,
    required int quantity,
    required int now,
  }) async {
    if (quantity <= 0 ||
        lot.cantidadDisponible + quantity > lot.cantidadInicial) {
      throw StockAllocationValidationException(
        'Cannot release $quantity into lot ${lot.id}: '
        'available=${lot.cantidadDisponible}, initial=${lot.cantidadInicial}.',
      );
    }

    final nextAvailable = ScaledDecimal.safeAdd(
      lot.cantidadDisponible,
      quantity,
      minValue: 0,
      maxValue: lot.cantidadInicial,
    );
    final updatedRows =
        await (_db.update(_db.lotesStock)..where(
              (t) =>
                  t.id.equals(lot.id) &
                  t.cantidadDisponible.equals(lot.cantidadDisponible) &
                  t.cantidadDisponible.isSmallerOrEqualValue(
                    lot.cantidadInicial - quantity,
                  ),
            ))
            .write(
              LotesStockCompanion(
                cantidadDisponible: Value(nextAvailable),
                updatedAt: Value(now),
                syncStatus: const Value('PENDING'),
              ),
            );
    if (updatedRows != 1) {
      throw StockAllocationValidationException(
        'Concurrent stock update prevented releasing lot ${lot.id}.',
      );
    }
  }

  Future<void> _debitLotBalance({
    required LoteStock lot,
    required int quantity,
    required int now,
  }) async {
    if (quantity <= 0 || lot.cantidadDisponible < quantity) {
      throw InsufficientStockException(
        productId: lot.productoId,
        requestedQuantity: quantity,
        availableQuantity: lot.cantidadDisponible,
        missingQuantity: quantity - lot.cantidadDisponible,
      );
    }

    final nextAvailable = ScaledDecimal.safeSubtract(
      lot.cantidadDisponible,
      quantity,
      minValue: 0,
      maxValue: lot.cantidadInicial,
    );
    final updatedRows =
        await (_db.update(_db.lotesStock)..where(
              (t) =>
                  t.id.equals(lot.id) &
                  t.cantidadDisponible.equals(lot.cantidadDisponible) &
                  t.cantidadDisponible.isBiggerOrEqualValue(quantity),
            ))
            .write(
              LotesStockCompanion(
                cantidadDisponible: Value(nextAvailable),
                updatedAt: Value(now),
                syncStatus: const Value('PENDING'),
              ),
            );
    if (updatedRows != 1) {
      throw InsufficientStockException(
        productId: lot.productoId,
        requestedQuantity: quantity,
        availableQuantity: lot.cantidadDisponible,
        missingQuantity: quantity - lot.cantidadDisponible,
        message: 'Concurrent stock update prevented debiting lot ${lot.id}.',
      );
    }
  }

  Future<void> _reassignConsumptionImpl({
    required String consumptionId,
    required String targetLotId,
    required bool allowCommonPrepaid,
  }) async {
    await _db.transaction(() async {
      final consumption = await (_db.select(
        _db.aplicacionItemConsumos,
      )..where((t) => t.id.equals(consumptionId))).getSingleOrNull();
      if (consumption == null) {
        throw StockAllocationValidationException(
          'Consumption not found: $consumptionId',
        );
      }

      if (consumption.loteStockId == targetLotId) {
        throw StockAllocationValidationException(
          'Target lot $targetLotId is already assigned to consumption '
          '$consumptionId.',
        );
      }

      final context = await _loadItemContext(consumption.aplicacionItemId);
      await _assertCampaignOpen(context.application.campanaId);
      if (await _isItemReversed(context.item)) {
        throw StockAllocationValidationException(
          'Cannot reassign consumption of reversed item ${context.item.id}.',
        );
      }

      final oldLot = await (_db.select(
        _db.lotesStock,
      )..where((t) => t.id.equals(consumption.loteStockId))).getSingleOrNull();
      if (oldLot == null) {
        throw StockAllocationValidationException(
          'Source lot not found: ${consumption.loteStockId}',
        );
      }
      if (oldLot.campanaId != context.application.campanaId ||
          oldLot.productoId != context.item.productoId) {
        throw StockAllocationValidationException(
          'Source lot ${oldLot.id} does not match item campaign/product.',
        );
      }

      final targetLot = await (_db.select(
        _db.lotesStock,
      )..where((t) => t.id.equals(targetLotId))).getSingleOrNull();
      if (targetLot == null) {
        throw StockAllocationValidationException(
          'Target lot not found: $targetLotId',
        );
      }

      validateEligibleStockLayer(
        lot: _toStockLayerCandidate(targetLot),
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        ownerProducerId: context.plot.productorId,
        allowCommonPrepaid: allowCommonPrepaid,
      );

      final now = AppDatabase.nowMicros();
      await _releaseLotBalance(
        lot: oldLot,
        quantity: consumption.cantidadConsumida,
        now: now,
      );
      await _debitLotBalance(
        lot: targetLot,
        quantity: consumption.cantidadConsumida,
        now: now,
      );

      await (_db.update(
        _db.aplicacionItemConsumos,
      )..where((t) => t.id.equals(consumption.id))).write(
        AplicacionItemConsumosCompanion(
          loteStockId: Value(targetLot.id),
          costoUnitBs: Value(targetLot.costoUnitBs),
          esPrepagado: Value(targetLot.esPrepagado),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );

      await _appendKardexMovement(
        now: now,
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        lotId: oldLot.id,
        tipo: 'APLICACION',
        quantitySigned: consumption.cantidadConsumida,
        unitCostScale4: consumption.costoUnitBs,
        referenceTable: 'aplicacion_item_consumos',
        referenceId: consumption.id,
        notes: 'REASIGNACION_LOTE: liberación de lote ${oldLot.id}',
      );
      await _appendKardexMovement(
        now: now,
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        lotId: targetLot.id,
        tipo: 'APLICACION',
        quantitySigned: -consumption.cantidadConsumida,
        unitCostScale4: targetLot.costoUnitBs,
        referenceTable: 'aplicacion_item_consumos',
        referenceId: consumption.id,
        notes: 'REASIGNACION_LOTE: asignación a lote ${targetLot.id}',
      );
    });
  }

  Future<void> _reverseItemImpl(String itemId) async {
    await _db.transaction(() async {
      final context = await _loadItemContext(itemId);
      await _assertCampaignOpen(context.application.campanaId);
      if (await _isItemReversed(context.item)) {
        return;
      }

      final activeConsumptions =
          await (_db.select(_db.aplicacionItemConsumos)
                ..where((t) => t.aplicacionItemId.equals(itemId))
                ..orderBy([(t) => OrderingTerm.asc(t.id)]))
              .get();

      final now = AppDatabase.nowMicros();
      for (final consumption in activeConsumptions) {
        final lot =
            await (_db.select(_db.lotesStock)
                  ..where((t) => t.id.equals(consumption.loteStockId)))
                .getSingleOrNull();
        if (lot == null) {
          throw StockAllocationValidationException(
            'Lot not found for consumption ${consumption.id}: '
            '${consumption.loteStockId}',
          );
        }

        await _releaseLotBalance(
          lot: lot,
          quantity: consumption.cantidadConsumida,
          now: now,
        );
        await _appendKardexMovement(
          now: now,
          campaignId: context.application.campanaId,
          productId: context.item.productoId,
          lotId: lot.id,
          tipo: 'APLICACION',
          quantitySigned: consumption.cantidadConsumida,
          unitCostScale4: consumption.costoUnitBs,
          referenceTable: 'aplicacion_item_consumos',
          referenceId: consumption.id,
          notes: '$itemReversalMarker: reversión de consumo',
        );
      }

      await (_db.delete(
        _db.aplicacionItemConsumos,
      )..where((t) => t.aplicacionItemId.equals(itemId))).go();

      final outstandingPending = await _outstandingPendingForItem(
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        itemId: itemId,
      );
      if (outstandingPending > 0) {
        await _appendKardexMovement(
          now: now,
          campaignId: context.application.campanaId,
          productId: context.item.productoId,
          lotId: null,
          tipo: 'APLICACION',
          quantitySigned: outstandingPending,
          unitCostScale4: 0,
          referenceTable: 'aplicacion_items',
          referenceId: itemId,
          notes: '$pendingShortagePrefix anulación de ítem',
        );
      }

      await _appendKardexMovement(
        now: now,
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        lotId: null,
        tipo: 'APLICACION',
        quantitySigned: 0,
        unitCostScale4: 0,
        referenceTable: 'aplicacion_items',
        referenceId: itemId,
        notes: itemReversalMarker,
      );

      final updatedItems =
          await (_db.update(
            _db.aplicacionItems,
          )..where((t) => t.id.equals(itemId))).write(
            AplicacionItemsCompanion(
              estado: const Value(applicationItemStateAnulado),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
            ),
          );
      if (updatedItems != 1) {
        throw StockAllocationValidationException(
          'Application item not found while setting $applicationItemStateAnulado: '
          '$itemId',
        );
      }
    });
  }

  Future<String> _settlePendingShortageImpl({
    required String movementId,
    required String targetLotId,
    required int? quantity,
    required bool allowCommonPrepaid,
  }) async {
    if (quantity != null &&
        (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4)) {
      throw StockAllocationValidationException(
        'Settlement quantity must be between 1 and '
        '${ScaledDecimal.maxQuantityScale4}, got $quantity.',
      );
    }

    return _db.transaction(() async {
      final movement = await (_db.select(
        _db.movimientosKardex,
      )..where((t) => t.id.equals(movementId))).getSingleOrNull();
      if (movement == null) {
        throw StockAllocationValidationException(
          'Movement not found: $movementId',
        );
      }

      final notes = movement.observaciones;
      final itemId = movement.referenciaId;
      if (movement.tipo != 'APLICACION' ||
          movement.loteStockId != null ||
          movement.cantidadSigned >= 0 ||
          movement.referenciaTabla != 'aplicacion_items' ||
          itemId == null ||
          itemId.isEmpty ||
          notes == null ||
          !notes.startsWith(pendingShortagePrefix)) {
        throw StockAllocationValidationException(
          'Movement $movementId is not a valid open pending shortage row.',
        );
      }

      final context = await _loadItemContext(itemId);
      await _assertCampaignOpen(context.application.campanaId);
      if (movement.campanaId != context.application.campanaId ||
          movement.productoId != context.item.productoId) {
        throw StockAllocationValidationException(
          'Pending movement $movementId does not match application item '
          '$itemId campaign/product.',
        );
      }

      if (await _isItemReversed(context.item)) {
        throw StockAllocationValidationException(
          'Cannot settle pending shortage for reversed item $itemId.',
        );
      }

      final outstanding = await _outstandingPendingForItem(
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        itemId: itemId,
      );
      if (outstanding <= 0) {
        throw StockAllocationValidationException(
          'Pending shortage for item $itemId is already settled.',
        );
      }

      final settleQty = quantity ?? outstanding;
      if (settleQty > outstanding) {
        throw StockAllocationValidationException(
          'Settlement quantity $settleQty exceeds outstanding shortage '
          '$outstanding for item $itemId.',
        );
      }

      final targetLot = await (_db.select(
        _db.lotesStock,
      )..where((t) => t.id.equals(targetLotId))).getSingleOrNull();
      if (targetLot == null) {
        throw StockAllocationValidationException(
          'Target lot not found: $targetLotId',
        );
      }

      validateEligibleStockLayer(
        lot: _toStockLayerCandidate(targetLot),
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        ownerProducerId: context.plot.productorId,
        allowCommonPrepaid: allowCommonPrepaid,
      );

      final now = AppDatabase.nowMicros();
      await _debitLotBalance(lot: targetLot, quantity: settleQty, now: now);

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
              loteStockId: targetLot.id,
              cantidadConsumida: settleQty,
              costoUnitBs: targetLot.costoUnitBs,
              esPrepagado: Value(targetLot.esPrepagado),
            ),
          );

      await _appendKardexMovement(
        now: now,
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        lotId: null,
        tipo: 'APLICACION',
        quantitySigned: settleQty,
        unitCostScale4: 0,
        referenceTable: 'aplicacion_items',
        referenceId: itemId,
        notes: '$pendingShortagePrefix liquidación contra lote ${targetLot.id}',
      );
      await _appendKardexMovement(
        now: now,
        campaignId: context.application.campanaId,
        productId: context.item.productoId,
        lotId: targetLot.id,
        tipo: 'APLICACION',
        quantitySigned: -settleQty,
        unitCostScale4: targetLot.costoUnitBs,
        referenceTable: 'aplicacion_item_consumos',
        referenceId: consumptionId,
        notes: 'LIQUIDACION_PENDIENTE',
      );

      return consumptionId;
    });
  }
}
