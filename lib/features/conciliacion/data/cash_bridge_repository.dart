import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../../inventario/data/pending_shortages_repository.dart';
import '../domain/cash_bridge_summary.dart';

/// Read-only repository computing the exact financial cash bridge and
/// operational pending summaries for a campaign.
class CashBridgeRepository {
  CashBridgeRepository(this._db)
    : _pendingShortages = PendingShortagesRepository(_db);

  final AppDatabase _db;
  final PendingShortagesRepository _pendingShortages;

  /// Reactively watches the exact [CashBridgeSummary] for [campaignId],
  /// invalidating on writes to any underlying campaign, purchase, stock,
  /// application, kardex, or physical-count table.
  Stream<CashBridgeSummary> watchSummary(String campaignId) {
    final normalizedCampaignId = _requireCampaignId(campaignId);
    return _db
        .customSelect(
          'SELECT 1',
          readsFrom: {
            _db.campanas,
            _db.campanaLotes,
            _db.productores,
            _db.productos,
            _db.notasCompra,
            _db.notaCompraItems,
            _db.lotesStock,
            _db.aplicaciones,
            _db.aplicacionItems,
            _db.aplicacionItemConsumos,
            _db.movimientosKardex,
            _db.conteosFisicos,
            _db.terceroAbonos,
          },
        )
        .watch()
        .asyncMap((_) => getSummary(normalizedCampaignId));
  }

  /// Loads a consistent snapshot of the [CashBridgeSummary] for [campaignId].
  Future<CashBridgeSummary> getSummary(
    String campaignId,
  ) => _db.transaction(() async {
    final normalizedCampaignId = _requireCampaignId(campaignId);

    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(normalizedCampaignId))).getSingleOrNull();
    final isActiveCampaign = campaign?.estado == CampanaEstados.activa;

    final settlements = await (_db.select(
      _db.vLiquidacionProductor,
    )..where((t) => t.campanaId.equals(normalizedCampaignId))).get();

    var grossProducerBig = BigInt.zero;
    var prepaidDiscountBig = BigInt.zero;
    var netReceivablesBig = BigInt.zero;
    for (final row in settlements) {
      grossProducerBig += BigInt.from(row.costoBrutoBs);
      prepaidDiscountBig += BigInt.from(row.descuentoPrepagadoBs);
      netReceivablesBig += BigInt.from(row.saldoNetoPagarBs);
    }

    final noteLines = await (_db.select(_db.notaCompraItems).join([
      innerJoin(
        _db.notasCompra,
        _db.notasCompra.id.equalsExp(_db.notaCompraItems.notaCompraId),
      ),
      innerJoin(
        _db.productos,
        _db.productos.id.equalsExp(_db.notaCompraItems.productoId),
      ),
    ])..where(
          _db.notasCompra.campanaId.equals(normalizedCampaignId) &
              _db.notasCompra.anuladoAt.isNull(),
        )).get();

    var outflowBig = BigInt.zero;
    final pickupBucket = _OperationalBucketAccumulator(priced: true);
    final futureReceivedBucket = _OperationalBucketAccumulator(priced: true);
    final futurePendingBucket = _OperationalBucketAccumulator(priced: true);
    final futureTotalBucket = _OperationalBucketAccumulator(priced: true);
    final thirdPartyBucket = _OperationalBucketAccumulator(priced: true);
    final thirdPartyItemIds = noteLines
        .map((row) => row.readTable(_db.notaCompraItems))
        .where((item) => item.destino == PurchaseDestinations.terceroPorCobrar)
        .map((item) => item.id)
        .toList(growable: false);
    final collectedByItem = <String, BigInt>{};
    if (thirdPartyItemIds.isNotEmpty) {
      final amounts =
          await (_db.select(_db.terceroAbonos)..where(
                (payment) => payment.notaCompraItemId.isIn(thirdPartyItemIds),
              ))
              .get();
      for (final amount in amounts) {
        collectedByItem.update(
          amount.notaCompraItemId,
          (value) => value + BigInt.from(amount.montoBs),
          ifAbsent: () => BigInt.from(amount.montoBs),
        );
      }
    }

    for (final row in noteLines) {
      final item = row.readTable(_db.notaCompraItems);
      final product = row.readTable(_db.productos);
      final netQty = ScaledDecimal.safeSubtract(
        item.cantidadComprada,
        item.cantidadDevuelta,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      final lineCents =
          item.subtotalNetoBs ??
          PurchaseDraft.lineSubtotalCents(
            netQuantity: netQty,
            unitPriceBs: item.precioUnitBs,
          );

      // DOMAIN_RULES §5: Egreso Neto Campaña sums CAMPANA_ACTUAL and
      // SIEMBRA_INOCULANTE line nets (retained quantity regardless of pickup
      // status, never header discounts), excluding CAMPANA_FUTURA and
      // TERCERO_POR_COBRAR.
      if (item.destino == PurchaseDestinations.campanaActual ||
          item.destino == PurchaseDestinations.siembraInoculante) {
        outflowBig += BigInt.from(lineCents);
      }

      // Exclude zero-net lines (e.g., DEVUELTO) from operational pending counts.
      if (netQty <= 0) {
        continue;
      }

      if (item.estadoEntrega == PurchaseDeliveryStates.porRecoger) {
        pickupBucket.add(
          unit: product.unidad,
          quantityScale4: netQty,
          cents: lineCents,
        );
      }
      if (item.destino == PurchaseDestinations.campanaFutura) {
        if (item.estadoEntrega == PurchaseDeliveryStates.recibido) {
          futureReceivedBucket.add(
            unit: product.unidad,
            quantityScale4: netQty,
            cents: lineCents,
          );
          futureTotalBucket.add(
            unit: product.unidad,
            quantityScale4: netQty,
            cents: lineCents,
          );
        } else if (item.estadoEntrega == PurchaseDeliveryStates.porRecoger) {
          futurePendingBucket.add(
            unit: product.unidad,
            quantityScale4: netQty,
            cents: lineCents,
          );
          futureTotalBucket.add(
            unit: product.unidad,
            quantityScale4: netQty,
            cents: lineCents,
          );
        }
      }
      if (item.destino == PurchaseDestinations.terceroPorCobrar) {
        final outstanding =
            BigInt.from(lineCents) - (collectedByItem[item.id] ?? BigInt.zero);
        if (outstanding > BigInt.zero) {
          thirdPartyBucket.add(
            unit: product.unidad,
            quantityScale4: netQty,
            cents: _toSafeInt(outstanding),
          );
        }
      }
    }

    final shortages = await _pendingShortages.pendingByProduct(
      normalizedCampaignId,
    );
    final pendingInvoiceBucket = _OperationalBucketAccumulator(priced: false);
    if (shortages.isNotEmpty) {
      final shortageProductIds = shortages
          .map((s) => s.productId)
          .toList(growable: false);
      final shortageProducts = await (_db.select(
        _db.productos,
      )..where((t) => t.id.isIn(shortageProductIds))).get();
      final unitsByProductId = <String, String>{
        for (final product in shortageProducts) product.id: product.unidad,
      };
      for (final shortage in shortages) {
        if (shortage.quantity <= 0) {
          continue;
        }
        pendingInvoiceBucket.add(
          unit: unitsByProductId[shortage.productId] ?? '',
          quantityScale4: shortage.quantity,
        );
      }
    }

    final theoreticalRows = await (_db.select(
      _db.vCuadreFisicoCampana,
    )..where((t) => t.campanaId.equals(normalizedCampaignId))).get();
    final theoreticalByProduct = <String, int>{
      for (final row in theoreticalRows)
        row.productoId: row.sobranteTeorico ?? 0,
    };

    final countRows =
        await (_db.select(_db.conteosFisicos)
              ..where((t) => t.campanaId.equals(normalizedCampaignId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.fechaConteo),
                (t) => OrderingTerm.desc(t.createdAt),
                (t) => OrderingTerm.desc(t.id),
              ]))
            .get();
    final latestCountByProduct = <String, ConteoFisico>{};
    for (final count in countRows) {
      latestCountByProduct.putIfAbsent(count.productoId, () => count);
    }

    final allPhysicalProductIds = <String>{
      ...theoreticalByProduct.keys,
      ...latestCountByProduct.keys,
    };

    var availableProductCount = 0;
    var countedProductCount = 0;
    var uncountedProductCount = 0;
    var staleCountProductCount = 0;
    var countedPhysicalSurplusBig = BigInt.zero;

    for (final productId in allPhysicalProductIds) {
      final theoreticalQty = theoreticalByProduct[productId] ?? 0;
      if (theoreticalQty > 0) {
        availableProductCount++;
      }
      final latestCount = latestCountByProduct[productId];
      if (latestCount == null) {
        if (theoreticalQty > 0) {
          uncountedProductCount++;
        }
        continue;
      }

      countedProductCount++;
      if (isActiveCampaign && latestCount.cantidadTeorica != theoreticalQty) {
        staleCountProductCount++;
      }
      final productValueCents = ScaledDecimal.centsFromQuantityAndUnitCost(
        quantityScale4: latestCount.cantidadFisica,
        unitCostScale4: latestCount.valorUnitRefBs,
      );
      countedPhysicalSurplusBig += BigInt.from(productValueCents);
    }

    final netCampaignOutflowCents = _toSafeInt(outflowBig);
    final grossProducerCostCents = _toSafeInt(grossProducerBig);
    final prepaidDiscountCents = _toSafeInt(prepaidDiscountBig);
    final netProducerReceivablesCents = _toSafeInt(netReceivablesBig);
    final countedPhysicalSurplusCents = _toSafeInt(countedPhysicalSurplusBig);

    final isPhysicalCountComplete =
        uncountedProductCount == 0 && staleCountProductCount == 0;

    final int? physicalSurplusValueCents;
    final int? totalRecoveryCents;
    final int? differenceCents;
    final int? differenceBasisPoints;
    if (isPhysicalCountComplete) {
      physicalSurplusValueCents = countedPhysicalSurplusCents;
      totalRecoveryCents = _toSafeInt(
        netReceivablesBig + countedPhysicalSurplusBig,
      );
      differenceCents = _toSafeInt(
        BigInt.from(totalRecoveryCents) - BigInt.from(netCampaignOutflowCents),
      );
      differenceBasisPoints = CashBridgeSummary.computeDifferenceBasisPoints(
        differenceCents: differenceCents,
        outflowCents: netCampaignOutflowCents,
      );
    } else {
      physicalSurplusValueCents = null;
      totalRecoveryCents = null;
      differenceCents = null;
      differenceBasisPoints = null;
    }

    return CashBridgeSummary(
      campaignId: normalizedCampaignId,
      isActiveCampaign: isActiveCampaign,
      netCampaignOutflowCents: netCampaignOutflowCents,
      grossProducerCostCents: grossProducerCostCents,
      prepaidDiscountCents: prepaidDiscountCents,
      netProducerReceivablesCents: netProducerReceivablesCents,
      countedPhysicalSurplusCents: countedPhysicalSurplusCents,
      physicalSurplusValueCents: physicalSurplusValueCents,
      totalRecoveryCents: totalRecoveryCents,
      differenceCents: differenceCents,
      differenceBasisPoints: differenceBasisPoints,
      isPhysicalCountComplete: isPhysicalCountComplete,
      availableProductCount: availableProductCount,
      countedProductCount: countedProductCount,
      uncountedProductCount: uncountedProductCount,
      staleCountProductCount: staleCountProductCount,
      pendingPickup: pickupBucket.build(),
      pendingInvoice: pendingInvoiceBucket.build(),
      futureCampaignReceived: futureReceivedBucket.build(),
      futureCampaignPendingPickup: futurePendingBucket.build(),
      futureCampaignTotal: futureTotalBucket.build(),
      thirdPartyReceivables: thirdPartyBucket.build(),
    );
  });

  String _requireCampaignId(String campaignId) {
    final trimmed = campaignId.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(campaignId, 'campaignId', 'Must not be blank');
    }
    return trimmed;
  }

  int _toSafeInt(BigInt value) {
    if (!value.isValidInt) {
      throw RangeError('Integer overflow in cash bridge calculation: $value');
    }
    return value.toInt();
  }
}

class _OperationalBucketAccumulator {
  _OperationalBucketAccumulator({required this.priced});

  final bool priced;
  int _itemCount = 0;
  BigInt _totalCents = BigInt.zero;
  final Map<String, BigInt> _qtyByUnit = <String, BigInt>{};

  void add({required String unit, required int quantityScale4, int cents = 0}) {
    _itemCount++;
    if (priced) {
      _totalCents += BigInt.from(cents);
    }
    _qtyByUnit[unit] =
        (_qtyByUnit[unit] ?? BigInt.zero) + BigInt.from(quantityScale4);
  }

  OperationalPendingSummary build() {
    final units = _qtyByUnit.keys.toList(growable: false)..sort();
    return OperationalPendingSummary(
      itemCount: _itemCount,
      totalCents: priced ? _totalCents.toInt() : null,
      quantitiesByUnit: units
          .map(
            (unit) => UnitQuantityTotal(
              unit: unit,
              quantityScale4: _qtyByUnit[unit]!.toInt(),
            ),
          )
          .toList(growable: false),
    );
  }
}
