import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/conciliacion/data/cash_bridge_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/conciliacion/domain/cash_bridge_summary.dart';
import 'package:agrohoy/features/conciliacion/presentation/cash_bridge_section.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/data/stock_allocation_service.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _seedBaseEntities(
  AppDatabase db, {
  String campaignId = 'camp-1',
  String campaignState = 'ACTIVA',
  String producerId = 'prod-1',
  String plotId = 'plot-1',
  String supplierId = 'sup-1',
}) async {
  await db
      .into(db.campanas)
      .insert(
        CampanasCompanion.insert(
          id: campaignId,
          nombre: 'Campaña $campaignId',
          estado: Value(campaignState),
          fechaInicio: '2026-05-01',
        ),
      );
  await db
      .into(db.productores)
      .insert(
        ProductoresCompanion.insert(
          id: producerId,
          nombre: 'Productor $producerId',
        ),
      );
  await db
      .into(db.campanaLotes)
      .insert(
        CampanaLotesCompanion.insert(
          id: plotId,
          campanaId: campaignId,
          productorId: producerId,
          hectareas: 1000, // 10.00 ha
        ),
      );
  await db
      .into(db.proveedores)
      .insert(
        ProveedoresCompanion.insert(
          id: supplierId,
          nombre: 'Proveedor $supplierId',
        ),
      );
}

Future<void> _seedProduct(
  AppDatabase db, {
  required String id,
  required String name,
  required String unit,
  String category = 'HERBICIDA',
}) async {
  await db
      .into(db.productos)
      .insert(
        ProductosCompanion.insert(
          id: id,
          nombreCanonico: name,
          unidad: unit,
          categoria: category,
        ),
      );
}

Future<void> _insertCount(
  AppDatabase db, {
  required String id,
  required String campaignId,
  required String productId,
  required String date,
  required int theoreticalQty,
  required int physicalQty,
  required int refUnitPriceBs,
  int createdAt = 1000,
}) async {
  await db
      .into(db.conteosFisicos)
      .insert(
        ConteosFisicosCompanion.insert(
          id: id,
          campanaId: campaignId,
          productoId: productId,
          fechaConteo: date,
          cantidadTeorica: theoreticalQty,
          cantidadFisica: physicalQty,
          valorUnitRefBs: Value(refUnitPriceBs),
          createdAt: Value(createdAt),
        ),
      );
}

void main() {
  test(
    'computes exact cash bridge on mixed note with returns, header discount, '
    'POR_RECOGER retained, and separated P/R operational counts',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await _seedBaseEntities(db);
      await _seedProduct(db, id: 'p-1', name: 'Glifosato', unit: 'L');
      await _seedProduct(db, id: 'p-2', name: 'Coadyuvante', unit: 'L');
      await _seedProduct(db, id: 'p-3', name: 'Fungicida', unit: 'kg');
      await _seedProduct(
        db,
        id: 'p-4',
        name: 'Inoculante',
        unit: 'L',
        category: 'INOCULANTE',
      );

      final compras = ComprasRepository(db);
      final inventario = InventarioRepository(db);
      final allocation = StockAllocationService(db);
      final bridgeRepo = CashBridgeRepository(db);

      // Prepaid initial balance: 5 L @ Bs 50.00 (0.00 net receivable when consumed).
      await inventario.createInitialBalance(
        campaignId: 'camp-1',
        productId: 'p-1',
        quantity: 50000, // 5.0000 L
        unitCost: 500000, // 50.0000 Bs
        date: '2026-05-01',
        ownerProducerId: 'prod-1',
      );

      // Mixed invoice with global discount of Bs 50.00 (ignored by outflow per DOMAIN_RULES §5).
      final purchase = await compras.createPurchase(
        const PurchaseDraft(
          campaignId: 'camp-1',
          supplierId: 'sup-1',
          number: 'F-100',
          date: '2026-05-02',
          declaredCents: 185000,
          discountCents: 5000,
          lines: [
            // 1) CAMPANA_ACTUAL RECIBIDO: 10 L @ 80 Bs = 800 Bs; return 2 L -> 640.00 Bs
            PurchaseLineDraft(
              productId: 'p-1',
              quantity: 100000,
              unitPriceOriginal: 800000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
            // 2) CAMPANA_ACTUAL POR_RECOGER: 5 L @ 60 Bs = 300.00 Bs (retained in outflow!)
            PurchaseLineDraft(
              productId: 'p-2',
              quantity: 50000,
              unitPriceOriginal: 600000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
            // 3) CAMPANA_ACTUAL RECIBIDO fully returned -> 0 net, excluded from counts
            PurchaseLineDraft(
              productId: 'p-3',
              quantity: 40000,
              unitPriceOriginal: 500000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
            // 4) CAMPANA_FUTURA RECIBIDO: 10 L @ 40 Bs = 400.00 Bs
            PurchaseLineDraft(
              productId: 'p-1',
              quantity: 100000,
              unitPriceOriginal: 400000,
              destination: PurchaseDestinations.campanaFutura,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
            // 5) CAMPANA_FUTURA POR_RECOGER: 3 kg @ 100 Bs = 300.00 Bs
            PurchaseLineDraft(
              productId: 'p-3',
              quantity: 30000,
              unitPriceOriginal: 1000000,
              destination: PurchaseDestinations.campanaFutura,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
            // 6) TERCERO_POR_COBRAR: 4 kg @ 90 Bs; return 1 kg -> 270.00 Bs
            PurchaseLineDraft(
              productId: 'p-3',
              quantity: 40000,
              unitPriceOriginal: 900000,
              destination: PurchaseDestinations.terceroPorCobrar,
              deliveryState: PurchaseDeliveryStates.recibido,
              thirdPartyName: 'Ing. Rojas',
            ),
            // 7) SIEMBRA_INOCULANTE: included in campaign outflow (creates active stock & receivables)
            PurchaseLineDraft(
              productId: 'p-4',
              quantity: 20000,
              unitPriceOriginal: 1200000,
              destination: PurchaseDestinations.siembraInoculante,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
          ],
        ),
      );

      final items = await compras.getItems(purchase.noteId);
      // Partial return on line 1 (2 L of p-1)
      await compras.registerReturn(
        items
            .singleWhere(
              (item) =>
                  item.productoId == 'p-1' &&
                  item.destino == PurchaseDestinations.campanaActual,
            )
            .id,
        quantity: 20000,
      );
      // Full return on line 3 (4 kg of p-3 -> DEVUELTO, 0 net)
      await compras.registerReturn(
        items
            .singleWhere(
              (item) =>
                  item.productoId == 'p-3' &&
                  item.destino == PurchaseDestinations.campanaActual,
            )
            .id,
        quantity: 40000,
      );
      // Partial return on line 6 (1 kg of p-3 third-party)
      await compras.registerReturn(
        items
            .singleWhere(
              (item) => item.destino == PurchaseDestinations.terceroPorCobrar,
            )
            .id,
        quantity: 10000,
      );

      // Apply 9 L of p-1: 5 L prepaid (0 Bs net) + 4 L paid @ 80 Bs = 320.00 Bs net.
      // Plus record & annul an item to verify v_liquidacion_productor excludes ANULADO.
      await db
          .into(db.aplicaciones)
          .insert(
            AplicacionesCompanion.insert(
              id: 'app-1',
              campanaId: 'camp-1',
              campanaLoteId: 'plot-1',
              ordenEtapa: 1,
              nombreEtapa: 'Herbicida',
              hectareasAplicadas: 1000,
              fechaAplicacion: '2026-05-05',
            ),
          );
      await allocation.recordItem(
        applicationId: 'app-1',
        productId: 'p-1',
        quantity: 90000, // 9 L
      );
      final annulled = await allocation.recordItem(
        applicationId: 'app-1',
        productId: 'p-1',
        quantity: 10000, // 1 L
      );
      await allocation.reverseItem(annulled.itemId);

      // Remaining p-1 theoretical in warehouse: 5 (init) + 8 (net bought) - 9 (applied) = 4.0000 L.
      // Count physical surplus as 3.5000 L @ 80.00 Bs = 280.00 Bs (slight negative cash diff).
      await _insertCount(
        db,
        id: 'cf-1',
        campaignId: 'camp-1',
        productId: 'p-1',
        date: '2026-05-10',
        theoreticalQty: 40000,
        physicalQty: 35000,
        refUnitPriceBs: 800000,
      );

      // Seed purchases are physical stock in v3 and part of campaign outflow.
      await _insertCount(
        db,
        id: 'cf-seed',
        campaignId: 'camp-1',
        productId: 'p-4',
        date: '2026-05-10',
        theoreticalQty: 20000,
        physicalQty: 0,
        refUnitPriceBs: 1200000,
      );
      final summary = await bridgeRepo.getSummary('camp-1');

      // Outflow: 640.00 + 300.00 + 240.00 (inoculant) = 1180.00 Bs (118000 cents). Discount (50 Bs) NOT subtracted.
      expect(summary.netCampaignOutflowCents, 118000);
      // Receivables: 320.00 Bs (32000 cents). Gross: 250 + 320 = 570.00 Bs.
      expect(summary.grossProducerCostCents, 57000);
      expect(summary.prepaidDiscountCents, 25000);
      expect(summary.netProducerReceivablesCents, 32000);

      // Physical surplus: 3.5 L * 80 Bs = 280.00 Bs (28000 cents).
      expect(summary.isPhysicalCountComplete, isTrue);
      expect(summary.physicalSurplusValueCents, 28000);
      expect(summary.totalRecoveryCents, 60000); // 320 + 280 = 600.00 Bs
      expect(summary.differenceCents, -58000); // 600 - 1180 = -580.00 Bs
      // -58000 / 118000 * 10000 = -4915.254... -> -4915 basis points (-49.15%)
      expect(summary.differenceBasisPoints, -4915);

      // POR_RECOGER: line 2 (5 L @ 60 = 300 Bs) + line 5 (3 kg @ 100 = 300 Bs) = 2 items, 600 Bs.
      // Line 3 (DEVUELTO, 0 net) is excluded.
      expect(summary.pendingPickup.itemCount, 2);
      expect(summary.pendingPickup.totalCents, 60000);
      expect(summary.pendingPickup.quantitiesByUnit, const [
        UnitQuantityTotal(unit: 'L', quantityScale4: 50000),
        UnitQuantityTotal(unit: 'kg', quantityScale4: 30000),
      ]);

      // CAMPANA_FUTURA separated P/R:
      expect(summary.futureCampaignReceived.itemCount, 1);
      expect(summary.futureCampaignReceived.totalCents, 40000);
      expect(summary.futureCampaignReceived.quantitiesByUnit, const [
        UnitQuantityTotal(unit: 'L', quantityScale4: 100000),
      ]);
      expect(summary.futureCampaignPendingPickup.itemCount, 1);
      expect(summary.futureCampaignPendingPickup.totalCents, 30000);
      expect(summary.futureCampaignPendingPickup.quantitiesByUnit, const [
        UnitQuantityTotal(unit: 'kg', quantityScale4: 30000),
      ]);
      expect(summary.futureCampaignTotal.itemCount, 2);
      expect(summary.futureCampaignTotal.totalCents, 70000);

      // TERCERO_POR_COBRAR: 3 kg @ 90 Bs = 270.00 Bs (before payments).
      expect(summary.thirdPartyReceivables.itemCount, 1);
      expect(summary.thirdPartyReceivables.totalCents, 27000);
      expect(summary.thirdPartyReceivables.quantitiesByUnit, const [
        UnitQuantityTotal(unit: 'kg', quantityScale4: 30000),
      ]);
      await ThirdPartyPaymentsRepository(db).registerPayment(
        itemId: items
            .singleWhere(
              (item) => item.destino == PurchaseDestinations.terceroPorCobrar,
            )
            .id,
        date: '2026-05-11',
        amountCents: 10000,
      );
      final afterPayment = await bridgeRepo.getSummary('camp-1');
      expect(afterPayment.thirdPartyReceivables.totalCents, 17000);
      expect(afterPayment.differenceCents, summary.differenceCents);
    },
  );

  test('marks incomplete when available stock lacks count or snapshot is stale on '
      'active campaign, but finalizes true zero count and ignores staleness on closed campaign', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await _seedBaseEntities(db);
    await _seedProduct(db, id: 'p-1', name: 'Glifosato', unit: 'L');
    final inventario = InventarioRepository(db);
    final allocation = StockAllocationService(db);
    final bridgeRepo = CashBridgeRepository(db);

    await inventario.createInitialBalance(
      campaignId: 'camp-1',
      productId: 'p-1',
      quantity: 100000, // 10 L
      unitCost: 500000,
      date: '2026-05-01',
    );

    // 1) Available product lacks count -> incomplete, null finalized diff & bp.
    final uncounted = await bridgeRepo.getSummary('camp-1');
    expect(uncounted.isPhysicalCountComplete, isFalse);
    expect(uncounted.availableProductCount, 1);
    expect(uncounted.uncountedProductCount, 1);
    expect(uncounted.physicalSurplusValueCents, isNull);
    expect(uncounted.totalRecoveryCents, isNull);
    expect(uncounted.differenceCents, isNull);
    expect(uncounted.differenceBasisPoints, isNull);

    // 2) True zero count (cantidad_fisica = 0, snapshot matches 10 L) -> COMPLETE!
    await _insertCount(
      db,
      id: 'cf-zero',
      campaignId: 'camp-1',
      productId: 'p-1',
      date: '2026-05-05',
      theoreticalQty: 100000,
      physicalQty: 0,
      refUnitPriceBs: 500000,
    );
    final trueZero = await bridgeRepo.getSummary('camp-1');
    expect(trueZero.isPhysicalCountComplete, isTrue);
    expect(trueZero.uncountedProductCount, 0);
    expect(trueZero.staleCountProductCount, 0);
    expect(trueZero.physicalSurplusValueCents, 0);
    expect(trueZero.totalRecoveryCents, 0);
    expect(trueZero.differenceCents, 0);

    // 3) Modify stock on active campaign -> snapshot (10 L) differs from current theoretical (8 L) -> STALE!
    await db
        .into(db.aplicaciones)
        .insert(
          AplicacionesCompanion.insert(
            id: 'app-1',
            campanaId: 'camp-1',
            campanaLoteId: 'plot-1',
            ordenEtapa: 1,
            nombreEtapa: 'Herbicida',
            hectareasAplicadas: 1000,
            fechaAplicacion: '2026-05-06',
          ),
        );
    await allocation.recordItem(
      applicationId: 'app-1',
      productId: 'p-1',
      quantity: 20000, // 2 L
      allowCommonPrepaid: true,
    );
    final staleActive = await bridgeRepo.getSummary('camp-1');
    expect(staleActive.isPhysicalCountComplete, isFalse);
    expect(staleActive.staleCountProductCount, 1);
    expect(staleActive.differenceCents, isNull);
    expect(staleActive.differenceBasisPoints, isNull);

    // 4) Closed campaign does not flag active-campaign snapshot staleness.
    await (db.update(db.campanas)..where((t) => t.id.equals('camp-1'))).write(
      const CampanasCompanion(estado: Value('CERRADA')),
    );
    final closedSummary = await bridgeRepo.getSummary('camp-1');
    expect(closedSummary.isActiveCampaign, isFalse);
    expect(closedSummary.staleCountProductCount, 0);
    expect(closedSummary.isPhysicalCountComplete, isTrue);
  });

  test(
    'selects latest physical count by date, createdAt, id without duplication '
    'and enforces campaign isolation',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await _seedBaseEntities(
        db,
        campaignId: 'camp-1',
        producerId: 'prod-1',
        plotId: 'plot-1',
        supplierId: 'sup-1',
      );
      await _seedBaseEntities(
        db,
        campaignId: 'camp-2',
        producerId: 'prod-2',
        plotId: 'plot-2',
        supplierId: 'sup-2',
      );
      await _seedProduct(db, id: 'p-1', name: 'Glifosato', unit: 'L');

      final compras = ComprasRepository(db);
      final bridgeRepo = CashBridgeRepository(db);

      await compras.createPurchase(
        const PurchaseDraft(
          campaignId: 'camp-1',
          supplierId: 'sup-1',
          number: 'C1-001',
          date: '2026-05-02',
          declaredCents: 100000,
          lines: [
            PurchaseLineDraft(
              productId: 'p-1',
              quantity: 100000, // 10 L
              unitPriceOriginal: 1000000, // 100 Bs/L
            ),
          ],
        ),
      );
      await compras.createPurchase(
        const PurchaseDraft(
          campaignId: 'camp-2',
          supplierId: 'sup-2',
          number: 'C2-001',
          date: '2026-05-02',
          declaredCents: 500000,
          lines: [
            PurchaseLineDraft(
              productId: 'p-1',
              quantity: 500000, // 50 L
              unitPriceOriginal: 1000000,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
          ],
        ),
      );

      // Older date with higher createdAt
      await _insertCount(
        db,
        id: 'cf-old-date',
        campaignId: 'camp-1',
        productId: 'p-1',
        date: '2026-05-03',
        theoreticalQty: 100000,
        physicalQty: 90000,
        refUnitPriceBs: 1000000,
        createdAt: 99999,
      );
      // Same newer date, lower createdAt
      await _insertCount(
        db,
        id: 'cf-new-early',
        campaignId: 'camp-1',
        productId: 'p-1',
        date: '2026-05-10',
        theoreticalQty: 100000,
        physicalQty: 80000,
        refUnitPriceBs: 1000000,
        createdAt: 100,
      );
      // Same newer date and createdAt, id 'cf-tie-a' < 'cf-tie-b'
      await _insertCount(
        db,
        id: 'cf-tie-a',
        campaignId: 'camp-1',
        productId: 'p-1',
        date: '2026-05-10',
        theoreticalQty: 100000,
        physicalQty: 70000,
        refUnitPriceBs: 1000000,
        createdAt: 500,
      );
      // Winner for camp-1: 6.0000 L @ 105.00 Bs = 630.00 Bs
      await _insertCount(
        db,
        id: 'cf-tie-b',
        campaignId: 'camp-1',
        productId: 'p-1',
        date: '2026-05-10',
        theoreticalQty: 100000,
        physicalQty: 60000,
        refUnitPriceBs: 1050000,
        createdAt: 500,
      );
      // Newer date in camp-2 must NOT leak into camp-1
      await _insertCount(
        db,
        id: 'cf-other-campaign',
        campaignId: 'camp-2',
        productId: 'p-1',
        date: '2026-06-01',
        theoreticalQty: 0,
        physicalQty: 200000,
        refUnitPriceBs: 2000000,
        createdAt: 999999,
      );

      final c1 = await bridgeRepo.getSummary('camp-1');
      expect(c1.netCampaignOutflowCents, 100000); // 1000.00 Bs
      expect(c1.countedProductCount, 1);
      expect(c1.physicalSurplusValueCents, 63000); // ONLY cf-tie-b, not summed
      expect(c1.differenceCents, -37000); // 630 - 1000 = -370.00 Bs
      expect(c1.differenceBasisPoints, -3700); // -37.00%
      expect(c1.pendingPickup.isEmpty, isTrue); // camp-2 POR_RECOGER excluded
    },
  );

  test('returns null differenceBasisPoints when outflow is zero, separates '
      'PENDIENTE_FACTURA units, and emits reactive stream updates', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await _seedBaseEntities(db);
    await _seedProduct(db, id: 'p-l', name: 'Herbicida L', unit: 'L');
    await _seedProduct(db, id: 'p-kg', name: 'Fungicida KG', unit: 'kg');

    final inventario = InventarioRepository(db);
    final allocation = StockAllocationService(db);
    final bridgeRepo = CashBridgeRepository(db);

    // Zero-outflow prepaid stock
    await inventario.createInitialBalance(
      campaignId: 'camp-1',
      productId: 'p-l',
      quantity: 20000, // 2 L
      unitCost: 750000, // 75 Bs/L
      date: '2026-05-01',
      ownerProducerId: 'prod-1',
    );
    await _insertCount(
      db,
      id: 'cf-1',
      campaignId: 'camp-1',
      productId: 'p-l',
      date: '2026-05-02',
      theoreticalQty: 20000,
      physicalQty: 20000,
      refUnitPriceBs: 750000,
    );

    final events = <CashBridgeSummary>[];
    final sub = bridgeRepo.watchSummary('camp-1').listen(events.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    expect(events, isNotEmpty);
    final first = events.last;
    expect(first.netCampaignOutflowCents, 0);
    expect(first.isPhysicalCountComplete, isTrue);
    expect(first.physicalSurplusValueCents, 15000);
    expect(first.differenceCents, 15000);
    expect(first.differenceBasisPoints, isNull); // Zero denominator!

    // Create two PENDIENTE_FACTURA shortages in incomparable units (L and kg)
    await db
        .into(db.aplicaciones)
        .insert(
          AplicacionesCompanion.insert(
            id: 'app-1',
            campanaId: 'camp-1',
            campanaLoteId: 'plot-1',
            ordenEtapa: 1,
            nombreEtapa: 'Mezcla',
            hectareasAplicadas: 1000,
            fechaAplicacion: '2026-05-03',
          ),
        );
    await allocation.recordItem(
      applicationId: 'app-1',
      productId: 'p-l',
      quantity: 50000, // 5 L (2 from lot + 3 pending)
      shortagePolicy: StockShortagePolicy.pendingInvoice,
    );
    await allocation.recordItem(
      applicationId: 'app-1',
      productId: 'p-kg',
      quantity: 40000, // 4 kg pending
      shortagePolicy: StockShortagePolicy.pendingInvoice,
    );
    await pumpEventQueue();

    final updated = events.last;
    expect(events.length, greaterThan(1));
    expect(updated.pendingInvoice.itemCount, 2);
    expect(updated.pendingInvoice.totalCents, isNull);
    expect(updated.pendingInvoice.quantitiesByUnit, const [
      UnitQuantityTotal(unit: 'L', quantityScale4: 30000),
      UnitQuantityTotal(unit: 'kg', quantityScale4: 40000),
    ]);
    // Active campaign stock of p-l changed (2 L -> 0 L), so cf-1 is now stale
    expect(updated.isPhysicalCountComplete, isFalse);
    expect(updated.staleCountProductCount, 1);
    expect(updated.differenceBasisPoints, isNull);
  });

  testWidgets(
    'CashBridgeSection renders neutral Spanish bridge and separated units at 360px',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await _seedBaseEntities(db);
        await _seedProduct(db, id: 'p-l', name: 'Glifosato', unit: 'L');
        await _seedProduct(db, id: 'p-kg', name: 'Azoxistrobina', unit: 'kg');

        await ComprasRepository(db).createPurchase(
          const PurchaseDraft(
            campaignId: 'camp-1',
            supplierId: 'sup-1',
            number: 'F-500',
            date: '2026-05-02',
            declaredCents: 20000,
            lines: [
              PurchaseLineDraft(
                productId: 'p-l',
                quantity: 50000, // 5 L
                unitPriceOriginal: 200000, // 20 Bs
                destination: PurchaseDestinations.campanaFutura,
                deliveryState: PurchaseDeliveryStates.recibido,
              ),
              PurchaseLineDraft(
                productId: 'p-kg',
                quantity: 30000, // 3 kg
                unitPriceOriginal: 300000, // 30 Bs
                destination: PurchaseDestinations.campanaFutura,
                deliveryState: PurchaseDeliveryStates.porRecoger,
              ),
            ],
          ),
        );

        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: EdgeInsets.all(16),
                  child: CashBridgeSection(campaignId: 'camp-1'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Puente financiero'), findsOneWidget);
        expect(find.text('Conteo completo'), findsOneWidget);
        expect(find.text('Campaña futura'), findsOneWidget);
        expect(find.text('Terceros por cobrar'), findsOneWidget);
        expect(find.text('Facturado neto (previo a pagos)'), findsOneWidget);
        expect(find.textContaining('5 L'), findsWidgets);
        expect(find.textContaining('3 kg'), findsWidgets);
        expect(find.textContaining('R: 1'), findsOneWidget);
        expect(find.textContaining('P: 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await db.close();
        tester.view.reset();
      }
    },
  );

  test(
    'balances cash bridge to zero (0.00 Bs) when combining CAMPANA_ACTUAL + '
    'SIEMBRA_INOCULANTE, foliar + seed treatments, and exact physical count',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await _seedBaseEntities(db);
      await _seedProduct(db, id: 'p-foliar', name: 'Glifosato 480', unit: 'L');
      await _seedProduct(
        db,
        id: 'p-inoc',
        name: 'Bellator',
        unit: 'L',
        category: 'INOCULANTE',
      );
      await _seedProduct(db, id: 'p-other', name: 'Insecticida', unit: 'L');

      final compras = ComprasRepository(db);
      final allocation = StockAllocationService(db);
      final seedRepo = SeedTreatmentRepository(db);
      final bridgeRepo = CashBridgeRepository(db);

      await compras.createPurchase(
        const PurchaseDraft(
          campaignId: 'camp-1',
          supplierId: 'sup-1',
          number: 'F-BAL-1',
          date: '2026-05-02',
          declaredCents: 215000,
          lines: [
            // 10 L @ 80 Bs = 800.00 Bs (included)
            PurchaseLineDraft(
              productId: 'p-foliar',
              quantity: 100000,
              unitPriceOriginal: 800000,
              destination: PurchaseDestinations.campanaActual,
            ),
            // 5 L @ 140 Bs = 700.00 Bs (included)
            PurchaseLineDraft(
              productId: 'p-inoc',
              quantity: 50000,
              unitPriceOriginal: 1400000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
            // 5 L @ 90 Bs = 450.00 Bs (excluded from current campaign outflow)
            PurchaseLineDraft(
              productId: 'p-other',
              quantity: 50000,
              unitPriceOriginal: 900000,
              destination: PurchaseDestinations.campanaFutura,
            ),
            // 2 L @ 100 Bs = 200.00 Bs (excluded from current campaign outflow)
            PurchaseLineDraft(
              productId: 'p-other',
              quantity: 20000,
              unitPriceOriginal: 1000000,
              destination: PurchaseDestinations.terceroPorCobrar,
              thirdPartyName: 'Ing. Ruiz',
            ),
          ],
        ),
      );

      // Foliar application: 6 L Glifosato @ 80 = 480.00 Bs (48000 cents)
      await db
          .into(db.aplicaciones)
          .insert(
            AplicacionesCompanion.insert(
              id: 'app-foliar',
              campanaId: 'camp-1',
              campanaLoteId: 'plot-1',
              ordenEtapa: 1,
              nombreEtapa: 'Herbicida',
              hectareasAplicadas: 1000,
              fechaAplicacion: '2026-05-05',
            ),
          );
      await allocation.recordItem(
        applicationId: 'app-foliar',
        productId: 'p-foliar',
        quantity: 60000,
      );

      // Seed treatment: 30 bags * 50 kg = 1.50 tn * 2.0 L/tn = 3.0 L @ 140 = 420.00 Bs (42000 cents)
      await seedRepo.createTreatment(
        const SeedTreatmentDraft(
          campaignId: 'camp-1',
          plotId: 'plot-1',
          date: '2026-05-06',
          bagCount: 30,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: 'p-inoc',
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );

      // Exact physical count: 4 L foliar @ 80 (32000) + 2 L inoculant @ 140 (28000) = 600.00 Bs
      await _insertCount(
        db,
        id: 'cf-foliar',
        campaignId: 'camp-1',
        productId: 'p-foliar',
        date: '2026-05-20',
        theoreticalQty: 40000,
        physicalQty: 40000,
        refUnitPriceBs: 800000,
      );
      await _insertCount(
        db,
        id: 'cf-inoc',
        campaignId: 'camp-1',
        productId: 'p-inoc',
        date: '2026-05-20',
        theoreticalQty: 20000,
        physicalQty: 20000,
        refUnitPriceBs: 1400000,
      );

      final summary = await bridgeRepo.getSummary('camp-1');
      expect(summary.isPhysicalCountComplete, isTrue);
      expect(summary.netCampaignOutflowCents, 150000); // 800 + 700
      expect(summary.netProducerReceivablesCents, 90000); // 480 + 420
      expect(summary.physicalSurplusValueCents, 60000); // 320 + 280
      expect(summary.totalRecoveryCents, 150000);
      expect(summary.differenceCents, 0);
      expect(summary.differenceBasisPoints, 0);
    },
  );
}
