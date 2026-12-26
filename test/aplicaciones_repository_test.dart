import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/data/pending_shortages_repository.dart';

class _TestFixture {
  factory _TestFixture.open() {
    return _TestFixture._withDb(AppDatabase(NativeDatabase.memory()));
  }

  _TestFixture._withDb(this.db)
    : compras = ComprasRepository(db),
      inventario = InventarioRepository(db),
      aplicaciones = AplicacionesRepository(db),
      pendingShortages = PendingShortagesRepository(db);

  final AppDatabase db;
  final ComprasRepository compras;
  final InventarioRepository inventario;
  final AplicacionesRepository aplicaciones;
  final PendingShortagesRepository pendingShortages;

  Future<String> createCampaign({
    required String name,
    String startDate = '2026-04-01',
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: id,
            nombre: name,
            fechaInicio: startDate,
          ),
        );
    return id;
  }

  Future<String> createProducer({required String name}) async {
    final id = AppDatabase.newId();
    await db
        .into(db.productores)
        .insert(ProductoresCompanion.insert(id: id, nombre: name));
    return id;
  }

  Future<String> createPlot({
    required String campaignId,
    required String producerId,
    required String name,
    required int areaScale2,
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.campanaLotes)
        .insert(
          CampanaLotesCompanion.insert(
            id: id,
            campanaId: campaignId,
            productorId: producerId,
            nombreLote: Value(name),
            hectareas: areaScale2,
          ),
        );
    return id;
  }

  Future<String> createProduct({
    required String name,
    String unit = 'L',
    String category = 'HERBICIDA',
  }) async {
    final id = AppDatabase.newId();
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
    return id;
  }

  Future<String> createSupplier({required String name}) {
    return compras.createSupplier(name: name);
  }

  Future<String> createReceivedPurchaseLot({
    required String campaignId,
    required String supplierId,
    required String number,
    required String date,
    required String productId,
    required int quantityScale4,
    required int unitPriceBsScale4,
    required int declaredCents,
  }) async {
    final result = await compras.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: number,
        date: date,
        declaredCents: declaredCents,
        lines: [
          PurchaseLineDraft(
            productId: productId,
            quantity: quantityScale4,
            unitPriceOriginal: unitPriceBsScale4,
          ),
        ],
      ),
    );

    final items = await compras.getItems(result.noteId);
    final lot = await (db.select(
      db.lotesStock,
    )..where((t) => t.notaCompraItemId.equals(items.single.id))).getSingle();
    return lot.id;
  }

  Future<String> createPrepaidInitialLot({
    required String campaignId,
    required String productId,
    required int quantityScale4,
    required int unitCostScale4,
    required String date,
    String? ownerProducerId,
  }) {
    return inventario.createInitialBalance(
      campaignId: campaignId,
      productId: productId,
      quantity: quantityScale4,
      unitCost: unitCostScale4,
      date: date,
      ownerProducerId: ownerProducerId,
    );
  }

  Future<void> close() => db.close();
}

void main() {
  test('canonical 44 L multi-lot preview matches create detail with invoice provenance and prepaid origin without writing on preview', () async {
    final fixture = _TestFixture.open();
    try {
      expect(fixture.db.schemaVersion, 12);

      final campaignId = await fixture.createCampaign(name: 'Invierno 2026');
      final producerId = await fixture.createProducer(name: 'Juan Pérez');
      final plotId = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Lote Norte',
        areaScale2: 4400, // 44.00 ha
      );
      final product1Id = await fixture.createProduct(name: 'Glifosato 480 SL');
      final product2Id = await fixture.createProduct(name: 'Atrazina 500 SC');

      final supplierAId = await fixture.createSupplier(
        name: 'Agropecuaria Salinas',
      );
      final supplierBId = await fixture.createSupplier(name: 'AgroBig DATA');

      final lot1Id = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierAId,
        number: 'FAC-001',
        date: '2026-05-01',
        productId: product1Id,
        quantityScale4: 200000, // 20.0000 L
        unitPriceBsScale4: 800000, // 80.0000 Bs/L
        declaredCents: 160000, // 1,600.00 Bs
      );
      final lot2Id = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierBId,
        number: 'FAC-002',
        date: '2026-05-02',
        productId: product1Id,
        quantityScale4: 240000, // 24.0000 L
        unitPriceBsScale4: 920000, // 92.0000 Bs/L
        declaredCents: 220800, // 2,208.00 Bs
      );
      final prepaidLotId = await fixture.createPrepaidInitialLot(
        campaignId: campaignId,
        productId: product2Id,
        quantityScale4: 100000, // 10.0000 L
        unitCostScale4: 500000, // 50.0000 Bs/L
        date: '2026-04-20',
        ownerProducerId: producerId,
      );

      const stageOrder = 1;
      const stageName = 'Herbicida';
      const area = 4400;
      const date = '2026-05-10';
      final draft = ApplicationDraft(
        campaignId: campaignId,
        plotId: plotId,
        stageOrder: stageOrder,
        stageName: stageName,
        area: area,
        date: date,
        items: [
          ApplicationItemDraft(
            productId: product1Id,
            value: 440000, // 44.0000 L
          ),
          ApplicationItemDraft(
            productId: product2Id,
            value: 100000, // 10.0000 L
          ),
        ],
      );

      final previews = await fixture.aplicaciones.preview(draft);
      expect(previews, hasLength(2));

      // No writes after preview.
      expect(await fixture.db.select(fixture.db.aplicaciones).get(), isEmpty);
      expect(
        await fixture.db.select(fixture.db.aplicacionItems).get(),
        isEmpty,
      );
      expect(
        await fixture.db.select(fixture.db.aplicacionItemConsumos).get(),
        isEmpty,
      );
      expect(
        await (fixture.db.select(
          fixture.db.movimientosKardex,
        )..where((t) => t.tipo.equals('APLICACION'))).get(),
        isEmpty,
      );
      expect(
        await fixture.aplicaciones.watchApplications(campaignId).first,
        isEmpty,
      );
      final lotsAfterPreview = await fixture.db
          .select(fixture.db.lotesStock)
          .get();
      final byLotIdBefore = {for (final lot in lotsAfterPreview) lot.id: lot};
      expect(byLotIdBefore[lot1Id]!.cantidadDisponible, 200000);
      expect(byLotIdBefore[lot2Id]!.cantidadDisponible, 240000);
      expect(byLotIdBefore[prepaidLotId]!.cantidadDisponible, 100000);

      final preview1 = previews.singleWhere((p) => p.productId == product1Id);
      expect(preview1.quantity, 440000);
      expect(preview1.grossCents, 380800);
      expect(preview1.netCents, 380800);
      expect(preview1.pendingQuantity, 0);
      expect(preview1.consumptions, hasLength(2));

      final preview2 = previews.singleWhere((p) => p.productId == product2Id);
      expect(preview2.quantity, 100000);
      expect(preview2.grossCents, 50000);
      expect(preview2.netCents, 0);
      expect(preview2.pendingQuantity, 0);
      expect(preview2.consumptions, hasLength(1));

      final applicationId = await fixture.aplicaciones.createApplication(draft);

      final summaries = await fixture.aplicaciones
          .watchApplications(campaignId)
          .first;
      expect(summaries, hasLength(1));
      final summary = summaries.single;
      expect(summary.id, applicationId);
      expect(summary.plotId, plotId);
      expect(summary.plotName, 'Lote Norte');
      expect(summary.producerId, producerId);
      expect(summary.producerName, 'Juan Pérez');
      expect(summary.stageOrder, stageOrder);
      expect(summary.stageName, stageName);
      expect(summary.date, date);
      expect(summary.area, area);
      expect(summary.grossCents, 430800); // 3,808.00 + 500.00 Bs
      expect(summary.prepaidDiscountCents, 50000); // 500.00 Bs
      expect(summary.netCents, 380800); // 3,808.00 Bs
      expect(summary.costPerHaCents, 8655); // round(380800 * 100 / 4400)
      expect(summary.activeItemCount, 2);
      expect(summary.pendingItemCount, 0);

      final detail = await fixture.aplicaciones
          .watchDetail(applicationId)
          .first;
      expect(detail, isNotNull);
      expect(detail!.summary.id, applicationId);
      expect(detail.items, hasLength(2));

      for (final previewItem in previews) {
        final actualItem = detail.items.singleWhere(
          (i) => i.productId == previewItem.productId,
        );
        expect(actualItem.id, isNotEmpty);
        expect(actualItem.quantity, previewItem.quantity);
        expect(actualItem.grossCents, previewItem.grossCents);
        expect(actualItem.netCents, previewItem.netCents);
        expect(actualItem.pendingQuantity, previewItem.pendingQuantity);
        expect(
          actualItem.consumptions,
          hasLength(previewItem.consumptions.length),
        );

        for (var i = 0; i < previewItem.consumptions.length; i++) {
          final expectedC = previewItem.consumptions[i];
          final actualC = actualItem.consumptions[i];
          expect(actualC.id, isNotEmpty);
          expect(actualC.lotId, expectedC.lotId);
          expect(actualC.quantity, expectedC.quantity);
          expect(actualC.unitCost, expectedC.unitCost);
          expect(actualC.grossCents, expectedC.grossCents);
          expect(actualC.netCents, expectedC.netCents);
          expect(actualC.isPrepaid, expectedC.isPrepaid);
          expect(actualC.originLabel, expectedC.originLabel);
        }
      }

      final detailItem1 = detail.items.singleWhere(
        (i) => i.productId == product1Id,
      );
      final cLot1 = detailItem1.consumptions.singleWhere(
        (c) => c.lotId == lot1Id,
      );
      expect(cLot1.quantity, 200000);
      expect(cLot1.unitCost, 800000);
      expect(cLot1.grossCents, 160000);
      expect(cLot1.netCents, 160000);
      expect(cLot1.isPrepaid, isFalse);
      expect(cLot1.originLabel, contains('FAC-001'));
      expect(cLot1.originLabel, contains('Agropecuaria Salinas'));

      final cLot2 = detailItem1.consumptions.singleWhere(
        (c) => c.lotId == lot2Id,
      );
      expect(cLot2.quantity, 240000);
      expect(cLot2.unitCost, 920000);
      expect(cLot2.grossCents, 220800);
      expect(cLot2.netCents, 220800);
      expect(cLot2.isPrepaid, isFalse);
      expect(cLot2.originLabel, contains('FAC-002'));
      expect(cLot2.originLabel, contains('AgroBig DATA'));

      final detailItem2 = detail.items.singleWhere(
        (i) => i.productId == product2Id,
      );
      final cPrepaid = detailItem2.consumptions.single;
      expect(cPrepaid.lotId, prepaidLotId);
      expect(cPrepaid.isPrepaid, isTrue);
      expect(cPrepaid.grossCents, 50000);
      expect(cPrepaid.netCents, 0);
      expect(cPrepaid.originLabel, isNot(contains('FAC-001')));
      expect(cPrepaid.originLabel, isNot(contains('FAC-002')));
      expect(
        cPrepaid.originLabel.toLowerCase(),
        anyOf(contains('saldo inicial'), contains('prepagad')),
      );
      expect(cPrepaid.originLabel, contains('Juan Pérez'));

      final persistedHeader = await (fixture.db.select(
        fixture.db.aplicaciones,
      )..where((t) => t.id.equals(applicationId))).getSingle();
      expect(persistedHeader.syncStatus, 'PENDING');
    } finally {
      await fixture.close();
    }
  });

  test('createApplication rolls back header, items, consumptions, kardex, and lot balances when second item lacks stock', () async {
    final fixture = _TestFixture.open();
    try {
      final campaignId = await fixture.createCampaign(name: 'Invierno 2026');
      final producerId = await fixture.createProducer(name: 'María López');
      final plotId = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Lote Sur',
        areaScale2: 2500, // 25.00 ha
      );
      final productAId = await fixture.createProduct(name: 'Paraquat 200 SL');
      final productBId = await fixture.createProduct(name: 'Cletodim 240 EC');
      final supplierId = await fixture.createSupplier(name: 'AgroSur');

      final lotAId = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-101',
        date: '2026-05-01',
        productId: productAId,
        quantityScale4: 150000, // 15.0000 L
        unitPriceBsScale4: 600000, // 60.0000 Bs/L
        declaredCents: 90000,
      );
      final lotBId = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-102',
        date: '2026-05-01',
        productId: productBId,
        quantityScale4: 20000, // 2.0000 L
        unitPriceBsScale4: 400000, // 40.0000 Bs/L
        declaredCents: 8000,
      );

      final draft = ApplicationDraft(
        campaignId: campaignId,
        plotId: plotId,
        stageOrder: 1,
        stageName: 'Secante',
        area: 2500,
        date: '2026-05-11',
        items: [
          ApplicationItemDraft(
            productId: productAId,
            value: 100000, // 10.0000 L (can be served)
            shortagePolicy: StockShortagePolicy.block,
          ),
          ApplicationItemDraft(
            productId: productBId,
            value: 50000, // 5.0000 L (lacks stock: only 2 L available)
            shortagePolicy: StockShortagePolicy.block,
          ),
        ],
      );

      await expectLater(
        fixture.aplicaciones.createApplication(draft),
        throwsA(isA<InsufficientStockException>()),
      );

      expect(await fixture.db.select(fixture.db.aplicaciones).get(), isEmpty);
      expect(
        await fixture.db.select(fixture.db.aplicacionItems).get(),
        isEmpty,
      );
      expect(
        await fixture.db.select(fixture.db.aplicacionItemConsumos).get(),
        isEmpty,
      );
      expect(
        await (fixture.db.select(
          fixture.db.movimientosKardex,
        )..where((t) => t.tipo.equals('APLICACION'))).get(),
        isEmpty,
      );
      expect(
        await fixture.aplicaciones.watchApplications(campaignId).first,
        isEmpty,
      );

      final lotA = await (fixture.db.select(
        fixture.db.lotesStock,
      )..where((t) => t.id.equals(lotAId))).getSingle();
      final lotB = await (fixture.db.select(
        fixture.db.lotesStock,
      )..where((t) => t.id.equals(lotBId))).getSingle();
      expect(lotA.cantidadDisponible, 150000);
      expect(lotB.cantidadDisponible, 20000);
    } finally {
      await fixture.close();
    }
  });

  test('preview decrements virtual stock across duplicate product lines using pending semantics even with block policy', () async {
    final fixture = _TestFixture.open();
    try {
      final campaignId = await fixture.createCampaign(name: 'Verano 2026');
      final producerId = await fixture.createProducer(name: 'Carlos Rojas');
      final plotId = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Parcela 1',
        areaScale2: 1000, // 10.00 ha
      );
      final productId = await fixture.createProduct(name: 'Benzoato al 20%');
      final supplierId = await fixture.createSupplier(name: 'AgroCentral');

      final lotId = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-201',
        date: '2026-05-01',
        productId: productId,
        quantityScale4: 100000, // 10.0000 L
        unitPriceBsScale4: 500000, // 50.0000 Bs/L
        declaredCents: 50000,
      );

      final draft = ApplicationDraft(
        campaignId: campaignId,
        plotId: plotId,
        stageOrder: 1,
        stageName: 'Insecticida',
        area: 1000,
        date: '2026-05-12',
        items: [
          ApplicationItemDraft(
            productId: productId,
            value: 70000, // 7.0000 L
            shortagePolicy: StockShortagePolicy.block,
          ),
          ApplicationItemDraft(
            productId: productId,
            value: 60000, // 6.0000 L -> only 3.0000 L left virtually
            shortagePolicy: StockShortagePolicy.block,
          ),
        ],
      );

      final previews = await fixture.aplicaciones.preview(draft);
      expect(previews, hasLength(2));

      expect(previews[0].quantity, 70000);
      expect(previews[0].pendingQuantity, 0);
      expect(previews[0].grossCents, 35000);
      expect(previews[0].consumptions.single.quantity, 70000);

      expect(previews[1].quantity, 60000);
      expect(previews[1].pendingQuantity, 30000);
      expect(previews[1].grossCents, 15000);
      expect(previews[1].consumptions.single.quantity, 30000);

      final lot = await (fixture.db.select(
        fixture.db.lotesStock,
      )..where((t) => t.id.equals(lotId))).getSingle();
      expect(lot.cantidadDisponible, 100000);
      expect(await fixture.db.select(fixture.db.aplicaciones).get(), isEmpty);
    } finally {
      await fixture.close();
    }
  });

  test('supports watchApplications filters, addItem, eligibleLots, reassignConsumption, visible ANULADO reverseItem, and clone', () async {
    final fixture = _TestFixture.open();
    try {
      final campaignId = await fixture.createCampaign(name: 'Invierno 2026');
      final p1Id = await fixture.createProducer(name: 'Productor Uno');
      final p2Id = await fixture.createProducer(name: 'Productor Dos');
      final plot1Id = await fixture.createPlot(
        campaignId: campaignId,
        producerId: p1Id,
        name: 'Lote A',
        areaScale2: 2000, // 20.00 ha
      );
      final plot2Id = await fixture.createPlot(
        campaignId: campaignId,
        producerId: p2Id,
        name: 'Lote B',
        areaScale2: 3000, // 30.00 ha
      );
      final productAId = await fixture.createProduct(name: 'Glifosato');
      final productBId = await fixture.createProduct(name: 'Coadyuvante');
      final supplierId = await fixture.createSupplier(name: 'Proveedor Uno');

      final lot1Id = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-301',
        date: '2026-05-01',
        productId: productAId,
        quantityScale4: 500000, // 50 L
        unitPriceBsScale4: 800000, // 80 Bs/L
        declaredCents: 400000,
      );
      final lot2Id = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-302',
        date: '2026-05-02',
        productId: productAId,
        quantityScale4: 500000, // 50 L
        unitPriceBsScale4: 900000, // 90 Bs/L
        declaredCents: 450000,
      );
      final smallLotId = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-303',
        date: '2026-05-03',
        productId: productAId,
        quantityScale4: 50000, // 5 L (too small for 20 L)
        unitPriceBsScale4: 700000,
        declaredCents: 35000,
      );
      final commonPrepaidId = await fixture.createPrepaidInitialLot(
        campaignId: campaignId,
        productId: productAId,
        quantityScale4: 300000, // 30 L
        unitCostScale4: 500000,
        date: '2026-04-15',
      );
      final otherPrivatePrepaidId = await fixture.createPrepaidInitialLot(
        campaignId: campaignId,
        productId: productAId,
        quantityScale4: 300000, // 30 L
        unitCostScale4: 400000,
        date: '2026-04-10',
        ownerProducerId: p2Id,
      );
      final lotBId = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-304',
        date: '2026-05-01',
        productId: productBId,
        quantityScale4: 400000, // 40 L
        unitPriceBsScale4: 200000, // 20 Bs/L
        declaredCents: 80000,
      );

      final app1Id = await fixture.aplicaciones.createApplication(
        ApplicationDraft(
          campaignId: campaignId,
          plotId: plot1Id,
          stageOrder: 1,
          stageName: 'Herbicida',
          area: 2000, // 20.00 ha
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: productAId,
              mode: 'DOSIS_HA',
              value: 1000000, // 1.000000 L/ha -> 20.0000 L
            ),
          ],
        ),
      );

      final addResult = await fixture.aplicaciones.addItem(
        app1Id,
        ApplicationItemDraft(
          productId: productBId,
          value: 50000, // 5.0000 L fixed
        ),
      );
      expect(addResult.grossCents, 10000);
      expect(addResult.netCents, 10000);

      expect(
        await fixture.aplicaciones
            .watchApplications(
              campaignId,
              producerId: p1Id,
              plotId: plot1Id,
              stageOrder: 1,
              stageName: 'Herbicida',
            )
            .first,
        hasLength(1),
      );
      expect(
        await fixture.aplicaciones
            .watchApplications(campaignId, producerId: p2Id)
            .first,
        isEmpty,
      );

      final detailBeforeReassign = await fixture.aplicaciones
          .watchDetail(app1Id)
          .first;
      final itemA = detailBeforeReassign!.items.singleWhere(
        (i) => i.productId == productAId,
      );
      expect(itemA.mode, 'DOSIS_HA');
      expect(itemA.dose, 1000000);
      expect(itemA.quantity, 200000);
      expect(itemA.consumptions.single.lotId, lot1Id);

      final lotsWithoutCommon = await fixture.aplicaciones.eligibleLots(
        plotId: plot1Id,
        productId: productAId,
        quantity: 200000,
        excludeLotId: lot1Id,
      );
      final idsWithoutCommon = lotsWithoutCommon.map((l) => l.lotId).toSet();
      expect(idsWithoutCommon, equals({lot2Id}));
      expect(idsWithoutCommon, isNot(contains(smallLotId)));
      expect(idsWithoutCommon, isNot(contains(commonPrepaidId)));
      expect(idsWithoutCommon, isNot(contains(otherPrivatePrepaidId)));

      final lotsWithCommon = await fixture.aplicaciones.eligibleLots(
        plotId: plot1Id,
        productId: productAId,
        quantity: 200000,
        allowCommonPrepaid: true,
        excludeLotId: lot1Id,
      );
      expect(
        lotsWithCommon.map((l) => l.lotId).toSet(),
        equals({lot2Id, commonPrepaidId}),
      );

      await fixture.aplicaciones.reassignConsumption(
        consumptionId: itemA.consumptions.single.id,
        targetLotId: lot2Id,
      );
      final lot1AfterReassign = await (fixture.db.select(
        fixture.db.lotesStock,
      )..where((t) => t.id.equals(lot1Id))).getSingle();
      expect(lot1AfterReassign.cantidadDisponible, 500000);

      await fixture.aplicaciones.reverseItem(addResult.itemId);
      final lotBAfterReverse = await (fixture.db.select(
        fixture.db.lotesStock,
      )..where((t) => t.id.equals(lotBId))).getSingle();
      expect(lotBAfterReverse.cantidadDisponible, 400000);

      final detailAfterReverse = await fixture.aplicaciones
          .watchDetail(app1Id)
          .first;
      expect(detailAfterReverse!.summary.activeItemCount, 1);
      expect(detailAfterReverse.summary.netCents, 180000); // 20 L * 90 Bs
      expect(detailAfterReverse.items, hasLength(2));
      final reversedItem = detailAfterReverse.items.singleWhere(
        (i) => i.id == addResult.itemId,
      );
      expect(reversedItem.state, 'ANULADO');
      expect(reversedItem.consumptions, isEmpty);

      final clonedIds = await fixture.aplicaciones.clone(
        sourceApplicationId: app1Id,
        targetPlotIds: [plot2Id],
        fechaAplicacion: '2026-05-12',
      );
      expect(clonedIds, hasLength(1));

      final clonedDetail = await fixture.aplicaciones
          .watchDetail(clonedIds.single)
          .first;
      expect(clonedDetail, isNotNull);
      expect(clonedDetail!.summary.plotId, plot2Id);
      expect(clonedDetail.summary.producerId, p2Id);
      expect(clonedDetail.summary.area, 3000);
      expect(clonedDetail.summary.activeItemCount, 1);
      expect(clonedDetail.items, hasLength(1));
      expect(clonedDetail.items.single.productId, productAId);
      expect(clonedDetail.items.single.quantity, 300000); // 1 L/ha * 30 ha
    } finally {
      await fixture.close();
    }
  });

  test('PendingShortagesRepository watchOpenItems preserves original negative movementId across partial settlement and clears on full settlement', () async {
    final fixture = _TestFixture.open();
    try {
      final campaignId = await fixture.createCampaign(name: 'Invierno 2026');
      final producerId = await fixture.createProducer(name: 'Luis Vargas');
      final plotId = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Lote Este',
        areaScale2: 1000, // 10.00 ha
      );
      final productId = await fixture.createProduct(name: 'Fipronil');
      final supplierId = await fixture.createSupplier(name: 'AgroEste');

      await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-401',
        date: '2026-05-01',
        productId: productId,
        quantityScale4: 40000, // 4.0000 L
        unitPriceBsScale4: 800000, // 80.0000 Bs/L
        declaredCents: 32000,
      );

      final appId = await fixture.aplicaciones.createApplication(
        ApplicationDraft(
          campaignId: campaignId,
          plotId: plotId,
          stageOrder: 1,
          stageName: 'Insecticida',
          area: 1000,
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: productId,
              value: 100000, // 10.0000 L -> 4 L covered, 6 L pending
              shortagePolicy: StockShortagePolicy.pendingInvoice,
            ),
          ],
        ),
      );

      final openInitial = await fixture.pendingShortages
          .watchOpenItems(campaignId)
          .first;
      expect(openInitial, hasLength(1));
      final firstOpen = openInitial.single;
      final originalMovementId = firstOpen.movementId;
      expect(firstOpen.productId, productId);
      expect(firstOpen.plotId, plotId);
      expect(firstOpen.productName, 'Fipronil');
      expect(firstOpen.producerName, 'Luis Vargas');
      expect(firstOpen.quantity, 60000); // 6.0000 L
      expect(firstOpen.unit, 'L');

      final lot2Id = await fixture.createReceivedPurchaseLot(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-402',
        date: '2026-05-15',
        productId: productId,
        quantityScale4: 100000, // 10.0000 L
        unitPriceBsScale4: 850000, // 85.0000 Bs/L
        declaredCents: 85000,
      );

      final eligible = await fixture.aplicaciones.eligibleLots(
        plotId: firstOpen.plotId,
        productId: firstOpen.productId,
        quantity: 20000,
      );
      expect(eligible.map((e) => e.lotId), contains(lot2Id));

      await fixture.pendingShortages.settlePendingShortage(
        movementId: originalMovementId,
        targetLotId: lot2Id,
        quantity: 20000, // partial settle 2.0000 L
      );

      final openAfterPartial = await fixture.pendingShortages
          .watchOpenItems(campaignId, productId: productId)
          .first;
      expect(openAfterPartial, hasLength(1));
      expect(openAfterPartial.single.movementId, originalMovementId);
      expect(openAfterPartial.single.itemId, firstOpen.itemId);
      expect(openAfterPartial.single.quantity, 40000); // 4.0000 L remaining

      final detailAfterPartial = await fixture.aplicaciones
          .watchDetail(appId)
          .first;
      expect(detailAfterPartial!.summary.pendingItemCount, 1);
      expect(detailAfterPartial.items.single.pendingQuantity, 40000);
      expect(
        detailAfterPartial.items.single.consumptions.fold<int>(
          0,
          (sum, c) => sum + c.quantity,
        ),
        60000,
      );

      await fixture.pendingShortages.settlePendingShortage(
        movementId: originalMovementId,
        targetLotId: lot2Id,
      );

      expect(
        await fixture.pendingShortages.watchOpenItems(campaignId).first,
        isEmpty,
      );
      final detailAfterFull = await fixture.aplicaciones
          .watchDetail(appId)
          .first;
      expect(detailAfterFull!.summary.pendingItemCount, 0);
      expect(detailAfterFull.items.single.pendingQuantity, 0);
      expect(
        detailAfterFull.items.single.consumptions.fold<int>(
          0,
          (sum, c) => sum + c.quantity,
        ),
        100000,
      );
    } finally {
      await fixture.close();
    }
  });

  test('createApplication rejects cross-campaign plot without leaving orphaned rows', () async {
    final fixture = _TestFixture.open();
    try {
      final campaignAId = await fixture.createCampaign(name: 'Campaña A');
      final campaignBId = await fixture.createCampaign(name: 'Campaña B');
      final producerId = await fixture.createProducer(name: 'Ana Gómez');
      final plotBId = await fixture.createPlot(
        campaignId: campaignBId,
        producerId: producerId,
        name: 'Lote B',
        areaScale2: 1000,
      );
      final productId = await fixture.createProduct(name: 'Tebuconazol');
      final supplierId = await fixture.createSupplier(name: 'AgroNorte');

      await fixture.createReceivedPurchaseLot(
        campaignId: campaignAId,
        supplierId: supplierId,
        number: 'FAC-501',
        date: '2026-05-01',
        productId: productId,
        quantityScale4: 50000,
        unitPriceBsScale4: 500000,
        declaredCents: 25000,
      );

      final draft = ApplicationDraft(
        campaignId: campaignAId,
        plotId: plotBId,
        stageOrder: 1,
        stageName: 'Fungicida',
        area: 1000,
        date: '2026-05-10',
        items: [ApplicationItemDraft(productId: productId, value: 10000)],
      );

      await expectLater(
        fixture.aplicaciones.createApplication(draft),
        throwsA(isA<Exception>()),
      );
      expect(await fixture.db.select(fixture.db.aplicaciones).get(), isEmpty);
      expect(
        await fixture.db.select(fixture.db.aplicacionItems).get(),
        isEmpty,
      );
    } finally {
      await fixture.close();
    }
  });
}
