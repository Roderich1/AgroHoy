import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicacion_clone_service.dart';
import 'package:agrohoy/features/compras/domain/invoice_discrepancy.dart';
import 'package:agrohoy/features/inventario/data/pending_shortages_repository.dart';
import 'package:agrohoy/features/inventario/data/stock_allocation_service.dart';
import 'package:agrohoy/features/inventario/domain/stock_allocation_plan.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late StockAllocationService allocationService;
  late AplicacionCloneService cloneService;
  late PendingShortagesRepository pendingShortagesRepository;
  late String campaignId;

  Future<String> insertProducer(String name) async {
    final id = AppDatabase.newId();
    await db
        .into(db.productores)
        .insert(ProductoresCompanion.insert(id: id, nombre: name));
    return id;
  }

  Future<String> insertPlot(
    String producerId,
    int areaScale2, {
    String name = 'Principal',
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

  Future<String> insertProduct(
    String name, {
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

  Future<String> insertLot({
    required String productId,
    required int quantityScale4,
    required int unitCostScale4,
    required String entryDate,
    bool isPrepaid = false,
    String? ownerProducerId,
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: id,
            campanaId: campaignId,
            productoId: productId,
            esPrepagado: Value(isPrepaid ? 1 : 0),
            propietarioProductorId: Value(ownerProducerId),
            cantidadInicial: quantityScale4,
            cantidadDisponible: quantityScale4,
            costoUnitBs: unitCostScale4,
            fechaIngreso: entryDate,
          ),
        );
    return id;
  }

  Future<String> insertApplication({
    required String plotId,
    required int areaScale2,
    int stageOrder = 1,
    String stageName = 'Herbicida',
    String date = '2026-06-10',
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.aplicaciones)
        .insert(
          AplicacionesCompanion.insert(
            id: id,
            campanaId: campaignId,
            campanaLoteId: plotId,
            ordenEtapa: stageOrder,
            nombreEtapa: stageName,
            hectareasAplicadas: areaScale2,
            fechaAplicacion: date,
          ),
        );
    return id;
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    allocationService = StockAllocationService(db);
    cloneService = AplicacionCloneService(db);
    pendingShortagesRepository = PendingShortagesRepository(db);
    campaignId = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Winter 2026',
            fechaInicio: '2026-06-01',
          ),
        );
  });

  tearDown(() async => db.close());

  test(
    '1. allocates 44 L across two FIFO price layers into one agronomic item',
    () async {
      final producerId = await insertProducer('Carlos');
      final plotId = await insertPlot(producerId, 4400);
      final productId = await insertProduct('Glifosato');

      final lotA = await insertLot(
        productId: productId,
        quantityScale4: 200000,
        unitCostScale4: 800000,
        entryDate: '2026-06-01',
      );
      final lotB = await insertLot(
        productId: productId,
        quantityScale4: 500000,
        unitCostScale4: 920000,
        entryDate: '2026-06-02',
      );
      final appId = await insertApplication(plotId: plotId, areaScale2: 4400);

      final result = await allocationService.recordItem(
        applicationId: appId,
        productId: productId,
        quantity: 440000,
        mode: 'DOSIS_HA',
        dose: 1000000,
      );

      expect(result.grossCents, 380800);
      expect(result.netCents, 380800);
      expect(result.pendingQuantity, 0);

      final items = await (db.select(
        db.aplicacionItems,
      )..where((t) => t.aplicacionId.equals(appId))).get();
      expect(items, hasLength(1));
      expect(items.single.id, result.itemId);
      expect(items.single.cantidadAplicada, 440000);

      final consumptions =
          await (db.select(db.aplicacionItemConsumos)
                ..where((t) => t.aplicacionItemId.equals(result.itemId))
                ..orderBy([(t) => OrderingTerm.asc(t.costoUnitBs)]))
              .get();
      expect(consumptions, hasLength(2));
      expect(consumptions[0].loteStockId, lotA);
      expect(consumptions[0].cantidadConsumida, 200000);
      expect(consumptions[0].costoBrutoBs, 160000);
      expect(consumptions[1].loteStockId, lotB);
      expect(consumptions[1].cantidadConsumida, 240000);
      expect(consumptions[1].costoBrutoBs, 220800);

      final kardex =
          await (db.select(db.movimientosKardex)
                ..where((t) => t.productoId.equals(productId))
                ..orderBy([(t) => OrderingTerm.asc(t.costoUnitBs)]))
              .get();
      expect(kardex, hasLength(2));
      expect(kardex[0].tipo, 'APLICACION');
      expect(kardex[0].loteStockId, lotA);
      expect(kardex[0].cantidadSigned, -200000);
      expect(kardex[0].referenciaTabla, 'aplicacion_item_consumos');
      expect(kardex[0].referenciaId, consumptions[0].id);
      expect(kardex[1].tipo, 'APLICACION');
      expect(kardex[1].loteStockId, lotB);
      expect(kardex[1].cantidadSigned, -240000);
      expect(kardex[1].referenciaTabla, 'aplicacion_item_consumos');
      expect(kardex[1].referenciaId, consumptions[1].id);

      final updatedLotA = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotA))).getSingle();
      final updatedLotB = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotB))).getSingle();
      expect(updatedLotA.cantidadDisponible, 0);
      expect(updatedLotA.syncStatus, 'PENDING');
      expect(updatedLotB.cantidadDisponible, 260000);
      expect(updatedLotB.syncStatus, 'PENDING');
    },
  );

  test('2. prioritizes owner prepaid, common prepaid, then paid FIFO and isolates other private prepaid', () async {
    final producerId = await insertProducer('Ana');
    final otherProducerId = await insertProducer('Luis');
    final plotId = await insertPlot(producerId, 10000);
    final productId = await insertProduct(
      'Benzoato 20%',
      unit: 'kg',
      category: 'INSECTICIDA',
    );

    final otherPrivateLot = await insertLot(
      productId: productId,
      quantityScale4: 500000,
      unitCostScale4: 100000,
      entryDate: '2026-06-01',
      isPrepaid: true,
      ownerProducerId: otherProducerId,
    );
    final paidLot = await insertLot(
      productId: productId,
      quantityScale4: 3000000,
      unitCostScale4: 100000,
      entryDate: '2026-06-02',
    );
    final commonPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 250000,
      unitCostScale4: 100000,
      entryDate: '2026-06-04',
      isPrepaid: true,
    );
    final ownerPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 600000,
      unitCostScale4: 100000,
      entryDate: '2026-06-05',
      isPrepaid: true,
      ownerProducerId: producerId,
    );

    final appId = await insertApplication(
      plotId: plotId,
      areaScale2: 10000,
      stageName: 'Insecticida',
    );

    final result = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 2970000,
      allowCommonPrepaid: true,
    );

    expect(result.grossCents, 297000);
    expect(result.netCents, 212000);
    expect(result.pendingQuantity, 0);

    final consumptions = await (db.select(
      db.aplicacionItemConsumos,
    )..where((t) => t.aplicacionItemId.equals(result.itemId))).get();
    expect(consumptions, hasLength(3));
    expect(consumptions.map((c) => c.loteStockId).toList(), [
      ownerPrepaidLot,
      commonPrepaidLot,
      paidLot,
    ]);

    final byLot = {for (final c in consumptions) c.loteStockId: c};
    expect(byLot.keys, {ownerPrepaidLot, commonPrepaidLot, paidLot});
    expect(byLot[ownerPrepaidLot]!.cantidadConsumida, 600000);
    expect(byLot[ownerPrepaidLot]!.esPrepagado, 1);
    expect(byLot[ownerPrepaidLot]!.costoBrutoBs, 60000);
    expect(byLot[ownerPrepaidLot]!.costoNetoCobrarBs, 0);

    expect(byLot[commonPrepaidLot]!.cantidadConsumida, 250000);
    expect(byLot[commonPrepaidLot]!.esPrepagado, 1);
    expect(byLot[commonPrepaidLot]!.costoBrutoBs, 25000);
    expect(byLot[commonPrepaidLot]!.costoNetoCobrarBs, 0);

    expect(byLot[paidLot]!.cantidadConsumida, 2120000);
    expect(byLot[paidLot]!.esPrepagado, 0);
    expect(byLot[paidLot]!.costoBrutoBs, 212000);
    expect(byLot[paidLot]!.costoNetoCobrarBs, 212000);

    final untouchedOther = await (db.select(
      db.lotesStock,
    )..where((t) => t.id.equals(otherPrivateLot))).getSingle();
    expect(untouchedOther.cantidadDisponible, 500000);

    final settlement = await (db.select(
      db.vLiquidacionProductor,
    )..where((t) => t.productorId.equals(producerId))).getSingle();
    expect(settlement.costoBrutoBs, 297000);
    expect(settlement.descuentoPrepagadoBs, 85000);
    expect(settlement.saldoNetoPagarBs, 212000);
  });

  test('3. clones dose and fixed recipe items to four plots with exact settlement total', () async {
    final sourceProducerId = await insertProducer('Origen');
    final sourcePlotId = await insertPlot(sourceProducerId, 1000);

    final targetAreas = [1000, 2000, 3000, 4000];
    final targetProducerIds = <String>[];
    final targetPlotIds = <String>[];
    for (var i = 0; i < targetAreas.length; i++) {
      final pid = await insertProducer('Producer ${i + 1}');
      targetProducerIds.add(pid);
      targetPlotIds.add(await insertPlot(pid, targetAreas[i]));
    }

    final doseProductId = await insertProduct('Fungicida', unit: 'L');
    final fixedProductId = await insertProduct(
      'Coadyuvante',
      unit: 'und',
      category: 'COADYUVANTE',
    );
    await insertLot(
      productId: doseProductId,
      quantityScale4: 2000000,
      unitCostScale4: 20000,
      entryDate: '2026-06-01',
    );
    await insertLot(
      productId: fixedProductId,
      quantityScale4: 500000,
      unitCostScale4: 30000,
      entryDate: '2026-06-01',
    );

    final sourceAppId = await insertApplication(
      plotId: sourcePlotId,
      areaScale2: 1000,
      stageName: 'Foliar',
    );
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: AppDatabase.newId(),
            aplicacionId: sourceAppId,
            productoId: doseProductId,
            modoCalculo: const Value('DOSIS_HA'),
            dosisHa: const Value(1000000),
            cantidadAplicada: 100000,
          ),
        );
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: AppDatabase.newId(),
            aplicacionId: sourceAppId,
            productoId: fixedProductId,
            modoCalculo: const Value('CANTIDAD_FIJA'),
            dosisHa: const Value(null),
            cantidadAplicada: 20000,
          ),
        );

    final clonedIds = await cloneService.clone(
      sourceApplicationId: sourceAppId,
      targetPlotIds: targetPlotIds,
    );
    expect(clonedIds, hasLength(4));

    final expectedDoseQuantities = [100000, 200000, 300000, 400000];
    for (var i = 0; i < clonedIds.length; i++) {
      final clonedApp = await (db.select(
        db.aplicaciones,
      )..where((t) => t.id.equals(clonedIds[i]))).getSingle();
      expect(clonedApp.campanaLoteId, targetPlotIds[i]);
      expect(clonedApp.hectareasAplicadas, targetAreas[i]);

      final clonedItems = await (db.select(
        db.aplicacionItems,
      )..where((t) => t.aplicacionId.equals(clonedIds[i]))).get();
      expect(clonedItems, hasLength(2));
      final byProduct = {for (final item in clonedItems) item.productoId: item};
      expect(
        byProduct[doseProductId]!.cantidadAplicada,
        expectedDoseQuantities[i],
      );
      expect(byProduct[fixedProductId]!.cantidadAplicada, 20000);
    }

    final settlements = await (db.select(
      db.vLiquidacionProductor,
    )..where((t) => t.productorId.isIn(targetProducerIds))).get();
    expect(settlements, hasLength(4));
    final totalNetCents = settlements.fold<int>(
      0,
      (sum, row) => sum + row.saldoNetoPagarBs,
    );
    expect(totalNetCents, 22400);
  });

  test(
    '4. flags invoice discrepancies strictly above 50 cents in either sign',
    () {
      expect(
        hasInvoiceDiscrepancy(declaredCents: 10000, calculatedCents: 10000),
        isFalse,
      );
      expect(
        hasInvoiceDiscrepancy(declaredCents: 10050, calculatedCents: 10000),
        isFalse,
      );
      expect(
        hasInvoiceDiscrepancy(declaredCents: 9950, calculatedCents: 10000),
        isFalse,
      );
      expect(
        hasInvoiceDiscrepancy(declaredCents: 10051, calculatedCents: 10000),
        isTrue,
      );
      expect(
        hasInvoiceDiscrepancy(declaredCents: 9949, calculatedCents: 10000),
        isTrue,
      );
    },
  );

  test('5. rolls back shortage by default and records pending invoice shortage with null lot', () async {
    final producerId = await insertProducer('Elena');
    final plotId = await insertPlot(producerId, 1500);
    final productId = await insertProduct('Secante');
    final lotId = await insertLot(
      productId: productId,
      quantityScale4: 100000,
      unitCostScale4: 500000,
      entryDate: '2026-06-01',
    );
    final appId = await insertApplication(plotId: plotId, areaScale2: 1500);

    await expectLater(
      allocationService.recordItem(
        applicationId: appId,
        productId: productId,
        quantity: 150000,
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    expect(await db.select(db.aplicacionItems).get(), isEmpty);
    expect(await db.select(db.aplicacionItemConsumos).get(), isEmpty);
    expect(await db.select(db.movimientosKardex).get(), isEmpty);
    final lotAfterRollback = await (db.select(
      db.lotesStock,
    )..where((t) => t.id.equals(lotId))).getSingle();
    expect(lotAfterRollback.cantidadDisponible, 100000);

    final pendingResult = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 150000,
      shortagePolicy: StockShortagePolicy.pendingInvoice,
    );

    expect(pendingResult.grossCents, 50000);
    expect(pendingResult.netCents, 50000);
    expect(pendingResult.pendingQuantity, 50000);

    final items = await db.select(db.aplicacionItems).get();
    expect(items, hasLength(1));
    expect(items.single.id, pendingResult.itemId);
    expect(items.single.cantidadAplicada, 150000);

    final lots = await db.select(db.lotesStock).get();
    expect(lots, hasLength(1));
    expect(lots.single.cantidadDisponible, 0);

    final consumptions = await db.select(db.aplicacionItemConsumos).get();
    expect(consumptions, hasLength(1));
    expect(consumptions.single.loteStockId, lotId);
    expect(consumptions.single.cantidadConsumida, 100000);
    expect(consumptions.single.costoBrutoBs, 50000);
    expect(consumptions.single.costoNetoCobrarBs, 50000);

    final kardex = await db.select(db.movimientosKardex).get();
    expect(kardex, hasLength(2));
    final pendingMovement = kardex.singleWhere((m) => m.loteStockId == null);
    expect(pendingMovement.tipo, 'APLICACION');
    expect(pendingMovement.cantidadSigned, -50000);
    expect(pendingMovement.costoUnitBs, 0);
    expect(pendingMovement.referenciaTabla, 'aplicacion_items');
    expect(pendingMovement.referenciaId, pendingResult.itemId);
    expect(pendingMovement.observaciones, isNotNull);
    expect(pendingMovement.observaciones!.toUpperCase(), contains('PEND'));
  });

  test('6. rejects DOSIS_HA quantity mismatch or non-positive dose without touching stock, then accepts exact match', () async {
    final producerId = await insertProducer('Mateo');
    final plotId = await insertPlot(producerId, 1000);
    final productId = await insertProduct('Paraquat');
    final lotId = await insertLot(
      productId: productId,
      quantityScale4: 200000,
      unitCostScale4: 500000,
      entryDate: '2026-06-01',
    );
    final appId = await insertApplication(plotId: plotId, areaScale2: 1000);

    await expectLater(
      allocationService.recordItem(
        applicationId: appId,
        productId: productId,
        quantity: 100000,
        mode: 'DOSIS_HA',
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );
    await expectLater(
      allocationService.recordItem(
        applicationId: appId,
        productId: productId,
        quantity: 100000,
        mode: 'DOSIS_HA',
        dose: 0,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );
    await expectLater(
      allocationService.recordItem(
        applicationId: appId,
        productId: productId,
        quantity: 99000,
        mode: 'DOSIS_HA',
        dose: 1000000,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );

    expect(await db.select(db.aplicacionItems).get(), isEmpty);
    expect(await db.select(db.aplicacionItemConsumos).get(), isEmpty);
    expect(await db.select(db.movimientosKardex).get(), isEmpty);
    final lotBeforeSuccess = await (db.select(
      db.lotesStock,
    )..where((t) => t.id.equals(lotId))).getSingle();
    expect(lotBeforeSuccess.cantidadDisponible, 200000);

    final result = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 100000,
      mode: 'DOSIS_HA',
      dose: 1000000,
    );

    expect(result.grossCents, 50000);
    expect(result.netCents, 50000);
    expect(result.pendingQuantity, 0);

    final items = await db.select(db.aplicacionItems).get();
    expect(items, hasLength(1));
    expect(items.single.id, result.itemId);
    expect(items.single.cantidadAplicada, 100000);
    expect(items.single.dosisHa, 1000000);

    final lotAfterSuccess = await (db.select(
      db.lotesStock,
    )..where((t) => t.id.equals(lotId))).getSingle();
    expect(lotAfterSuccess.cantidadDisponible, 100000);
  });

  test('7. rolls back entire clone batch including first target Kardex and stock when second target runs short', () async {
    final sourceProducerId = await insertProducer('Origen');
    final sourcePlotId = await insertPlot(sourceProducerId, 1000);
    final targetProducer1 = await insertProducer('Destino 1');
    final targetPlot1 = await insertPlot(targetProducer1, 1000);
    final targetProducer2 = await insertProducer('Destino 2');
    final targetPlot2 = await insertPlot(targetProducer2, 2000);

    final productId = await insertProduct('Glifosato');
    final lotId = await insertLot(
      productId: productId,
      quantityScale4: 150000,
      unitCostScale4: 800000,
      entryDate: '2026-06-01',
    );

    final sourceAppId = await insertApplication(
      plotId: sourcePlotId,
      areaScale2: 1000,
      stageName: 'Herbicida',
    );
    final sourceItemId = AppDatabase.newId();
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: sourceItemId,
            aplicacionId: sourceAppId,
            productoId: productId,
            modoCalculo: const Value('DOSIS_HA'),
            dosisHa: const Value(1000000),
            cantidadAplicada: 100000,
          ),
        );

    await expectLater(
      cloneService.clone(
        sourceApplicationId: sourceAppId,
        targetPlotIds: [targetPlot1, targetPlot2],
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    final apps = await db.select(db.aplicaciones).get();
    expect(apps.map((a) => a.id).toList(), [sourceAppId]);

    final items = await db.select(db.aplicacionItems).get();
    expect(items.map((i) => i.id).toList(), [sourceItemId]);

    expect(await db.select(db.aplicacionItemConsumos).get(), isEmpty);
    expect(await db.select(db.movimientosKardex).get(), isEmpty);

    final lotAfterRollback = await (db.select(
      db.lotesStock,
    )..where((t) => t.id.equals(lotId))).getSingle();
    expect(lotAfterRollback.cantidadDisponible, 150000);
  });

  test('8. SQL CHECK rejects paid private lots and allocation excludes ineligible prepaid lots', () async {
    final producerA = await insertProducer('Productor A');
    final producerB = await insertProducer('Productor B');
    final plotA = await insertPlot(producerA, 1000);
    final productId = await insertProduct('Glifosato');

    await expectLater(
      db
          .into(db.lotesStock)
          .insert(
            LotesStockCompanion.insert(
              id: AppDatabase.newId(),
              campanaId: campaignId,
              productoId: productId,
              esPrepagado: const Value(0),
              propietarioProductorId: Value(producerA),
              cantidadInicial: 300000,
              cantidadDisponible: 300000,
              costoUnitBs: 750000,
              fechaIngreso: '2026-06-01',
            ),
          ),
      throwsA(
        predicate<Object>(
          (e) => e.toString().contains('CHECK constraint failed'),
        ),
      ),
    );
    await expectLater(
      db.customStatement(
        'INSERT INTO lotes_stock '
        '(id, campana_id, producto_id, es_prepagado, propietario_productor_id, '
        'cantidad_inicial, cantidad_disponible, costo_unit_bs, fecha_ingreso) '
        "VALUES ('bad-lot-sql', ?, ?, 0, ?, 100000, 100000, 500000, '2026-06-01')",
        [campaignId, productId, producerB],
      ),
      throwsA(
        predicate<Object>(
          (e) => e.toString().contains('CHECK constraint failed'),
        ),
      ),
    );

    final otherPrivatePrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 300000,
      unitCostScale4: 750000,
      entryDate: '2026-06-01',
      isPrepaid: true,
      ownerProducerId: producerB,
    );
    final commonPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 300000,
      unitCostScale4: 750000,
      entryDate: '2026-06-01',
      isPrepaid: true,
    );
    final appId = await insertApplication(plotId: plotA, areaScale2: 1000);

    await expectLater(
      allocationService.recordItem(
        applicationId: appId,
        productId: productId,
        quantity: 100000,
        allowCommonPrepaid: false,
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    expect(await db.select(db.aplicacionItems).get(), isEmpty);
    expect(await db.select(db.aplicacionItemConsumos).get(), isEmpty);
    expect(await db.select(db.movimientosKardex).get(), isEmpty);
    expect(
      (await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(otherPrivatePrepaidLot))).getSingle())
          .cantidadDisponible,
      300000,
    );
    expect(
      (await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(commonPrepaidLot))).getSingle())
          .cantidadDisponible,
      300000,
    );

    final commonPaidLot = await insertLot(
      productId: productId,
      quantityScale4: 150000,
      unitCostScale4: 820000,
      entryDate: '2026-06-02',
    );

    final result = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 100000,
    );
    expect(result.grossCents, 82000);
    expect(result.netCents, 82000);
    expect(
      (await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(commonPaidLot))).getSingle())
          .cantidadDisponible,
      50000,
    );
    expect(
      (await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(otherPrivatePrepaidLot))).getSingle())
          .cantidadDisponible,
      300000,
    );
    expect(
      (await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(commonPrepaidLot))).getSingle())
          .cantidadDisponible,
      300000,
    );
  });

  test('8b. pure planner and eligibility validator exclude private paid stock layers', () {
    const ownPrivatePaid = StockLayerCandidate(
      id: 'own-private-paid',
      campaignId: 'camp-1',
      productId: 'prod-1',
      isPrepaid: false,
      ownerProducerId: 'prod-a',
      availableQuantity: 300000,
      unitCostScale4: 750000,
      entryDate: '2026-06-01',
    );
    const otherPrivatePaid = StockLayerCandidate(
      id: 'other-private-paid',
      campaignId: 'camp-1',
      productId: 'prod-1',
      isPrepaid: false,
      ownerProducerId: 'prod-b',
      availableQuantity: 300000,
      unitCostScale4: 750000,
      entryDate: '2026-06-01',
    );
    const commonPaid = StockLayerCandidate(
      id: 'common-paid',
      campaignId: 'camp-1',
      productId: 'prod-1',
      isPrepaid: false,
      ownerProducerId: null,
      availableQuantity: 150000,
      unitCostScale4: 820000,
      entryDate: '2026-06-02',
    );

    expect(
      () => planStockAllocation(
        campaignId: 'camp-1',
        productId: 'prod-1',
        ownerProducerId: 'prod-a',
        requestedQuantity: 100000,
        candidates: const [ownPrivatePaid, otherPrivatePaid],
        allowCommonPrepaid: true,
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    final plan = planStockAllocation(
      campaignId: 'camp-1',
      productId: 'prod-1',
      ownerProducerId: 'prod-a',
      requestedQuantity: 100000,
      candidates: const [ownPrivatePaid, otherPrivatePaid, commonPaid],
      allowCommonPrepaid: true,
    );
    expect(plan.consumptions, hasLength(1));
    expect(plan.consumptions.single.lotId, 'common-paid');
    expect(plan.consumptions.single.consumedQuantity, 100000);

    for (final illegal in const [ownPrivatePaid, otherPrivatePaid]) {
      expect(
        () => validateEligibleStockLayer(
          lot: illegal,
          campaignId: 'camp-1',
          productId: 'prod-1',
          ownerProducerId: 'prod-a',
          allowCommonPrepaid: true,
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );
    }
  });

  test('9. reassignConsumption swaps lots atomically, updates costs and Kardex, and enforces eligibility', () async {
    final producerId = await insertProducer('Carlos');
    final otherProducerId = await insertProducer('Mario');
    final plotId = await insertPlot(producerId, 2000);
    final productId = await insertProduct('Fungicida');
    final otherProductId = await insertProduct('Insecticida');

    final lotA = await insertLot(
      productId: productId,
      quantityScale4: 200000,
      unitCostScale4: 800000,
      entryDate: '2026-06-01',
    );
    final lotB = await insertLot(
      productId: productId,
      quantityScale4: 500000,
      unitCostScale4: 920000,
      entryDate: '2026-06-02',
    );
    final commonPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 300000,
      unitCostScale4: 700000,
      entryDate: '2026-06-03',
      isPrepaid: true,
    );
    final otherPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 300000,
      unitCostScale4: 700000,
      entryDate: '2026-06-03',
      isPrepaid: true,
      ownerProducerId: otherProducerId,
    );
    final wrongProductLot = await insertLot(
      productId: otherProductId,
      quantityScale4: 300000,
      unitCostScale4: 700000,
      entryDate: '2026-06-03',
    );
    final shortLot = await insertLot(
      productId: productId,
      quantityScale4: 100000,
      unitCostScale4: 700000,
      entryDate: '2026-06-04',
    );

    final otherCampaignId = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: otherCampaignId,
            nombre: 'Summer 2026',
            fechaInicio: '2026-10-01',
          ),
        );
    final otherCampaignLot = AppDatabase.newId();
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: otherCampaignLot,
            campanaId: otherCampaignId,
            productoId: productId,
            cantidadInicial: 300000,
            cantidadDisponible: 300000,
            costoUnitBs: 700000,
            fechaIngreso: '2026-10-02',
          ),
        );

    final appId = await insertApplication(plotId: plotId, areaScale2: 2000);
    final result = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 200000,
    );
    final consumption = await (db.select(
      db.aplicacionItemConsumos,
    )..where((t) => t.aplicacionItemId.equals(result.itemId))).getSingle();
    expect(consumption.loteStockId, lotA);
    final ownerPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 300000,
      unitCostScale4: 600000,
      entryDate: '2026-06-03',
      isPrepaid: true,
      ownerProducerId: producerId,
    );

    await allocationService.reassignConsumption(
      consumptionId: consumption.id,
      targetLotId: lotB,
    );

    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotA))).getSingle()).cantidadDisponible,
      200000,
    );
    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotB))).getSingle()).cantidadDisponible,
      300000,
    );

    final afterPaidSwap = await (db.select(
      db.aplicacionItemConsumos,
    )..where((t) => t.id.equals(consumption.id))).getSingle();
    expect(afterPaidSwap.loteStockId, lotB);
    expect(afterPaidSwap.costoUnitBs, 920000);
    expect(afterPaidSwap.esPrepagado, 0);
    expect(afterPaidSwap.costoBrutoBs, 184000);
    expect(afterPaidSwap.costoNetoCobrarBs, 184000);

    final kardexAfterPaidSwap = await (db.select(
      db.movimientosKardex,
    )..where((t) => t.referenciaId.equals(consumption.id))).get();
    expect(kardexAfterPaidSwap, hasLength(3));
    expect(kardexAfterPaidSwap.every((m) => m.tipo == 'APLICACION'), isTrue);
    final lotAMovements = kardexAfterPaidSwap
        .where((m) => m.loteStockId == lotA)
        .map((m) => m.cantidadSigned)
        .toList();
    expect(lotAMovements, unorderedEquals([-200000, 200000]));
    final lotBMovement = kardexAfterPaidSwap.singleWhere(
      (m) => m.loteStockId == lotB,
    );
    expect(lotBMovement.cantidadSigned, -200000);

    for (final invalidTarget in [
      lotB,
      commonPrepaidLot,
      otherPrepaidLot,
      wrongProductLot,
      otherCampaignLot,
    ]) {
      await expectLater(
        allocationService.reassignConsumption(
          consumptionId: consumption.id,
          targetLotId: invalidTarget,
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );
    }
    await expectLater(
      allocationService.reassignConsumption(
        consumptionId: consumption.id,
        targetLotId: shortLot,
      ),
      throwsA(isA<InsufficientStockException>()),
    );

    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotB))).getSingle()).cantidadDisponible,
      300000,
    );

    await allocationService.reassignConsumption(
      consumptionId: consumption.id,
      targetLotId: commonPrepaidLot,
      allowCommonPrepaid: true,
    );
    final afterCommonPrepaid = await (db.select(
      db.aplicacionItemConsumos,
    )..where((t) => t.id.equals(consumption.id))).getSingle();
    expect(afterCommonPrepaid.esPrepagado, 1);
    expect(afterCommonPrepaid.costoBrutoBs, 140000);
    expect(afterCommonPrepaid.costoNetoCobrarBs, 0);

    await allocationService.reassignConsumption(
      consumptionId: consumption.id,
      targetLotId: ownerPrepaidLot,
    );
    final settlement = await (db.select(
      db.vLiquidacionProductor,
    )..where((t) => t.productorId.equals(producerId))).getSingle();
    expect(settlement.costoBrutoBs, 120000);
    expect(settlement.descuentoPrepagadoBs, 120000);
    expect(settlement.saldoNetoPagarBs, 0);
  });

  test('10. reverseItem restores balances, clears charges and pending, is idempotent, and blocks reuse', () async {
    final producerId = await insertProducer('Elena');
    final plotId = await insertPlot(producerId, 2000);
    final productId = await insertProduct('Secante');

    final lotA = await insertLot(
      productId: productId,
      quantityScale4: 100000,
      unitCostScale4: 500000,
      entryDate: '2026-06-01',
    );
    final lotB = await insertLot(
      productId: productId,
      quantityScale4: 150000,
      unitCostScale4: 600000,
      entryDate: '2026-06-02',
    );
    final appId = await insertApplication(plotId: plotId, areaScale2: 2000);

    final result = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 350000,
      shortagePolicy: StockShortagePolicy.pendingInvoice,
    );
    expect(result.pendingQuantity, 100000);

    final pendingBefore = await pendingShortagesRepository.pendingByProduct(
      campaignId,
    );
    expect(pendingBefore, [
      PendingShortage(
        campaignId: campaignId,
        productId: productId,
        quantity: 100000,
      ),
    ]);

    final initialPendingRow =
        await (db.select(db.movimientosKardex)..where(
              (t) =>
                  t.referenciaTabla.equals('aplicacion_items') &
                  t.referenciaId.equals(result.itemId),
            ))
            .getSingle();

    final itemBeforeReverse = await (db.select(
      db.aplicacionItems,
    )..where((t) => t.id.equals(result.itemId))).getSingle();
    expect(itemBeforeReverse.estado, 'ACTIVO');

    await allocationService.reverseItem(result.itemId);

    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotA))).getSingle()).cantidadDisponible,
      100000,
    );
    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotB))).getSingle()).cantidadDisponible,
      150000,
    );
    expect(
      await (db.select(
        db.aplicacionItemConsumos,
      )..where((t) => t.aplicacionItemId.equals(result.itemId))).get(),
      isEmpty,
    );
    final reversedItems = await (db.select(
      db.aplicacionItems,
    )..where((t) => t.id.equals(result.itemId))).get();
    expect(reversedItems, hasLength(1));
    expect(reversedItems.single.estado, 'ANULADO');
    expect(reversedItems.single.syncStatus, 'PENDING');
    expect(
      reversedItems.single.updatedAt >= itemBeforeReverse.updatedAt,
      isTrue,
    );

    final settlement = await (db.select(
      db.vLiquidacionProductor,
    )..where((t) => t.productorId.equals(producerId))).getSingle();
    expect(settlement.costoBrutoBs, 0);
    expect(settlement.saldoNetoPagarBs, 0);

    expect(
      await pendingShortagesRepository.pendingByProduct(campaignId),
      isEmpty,
    );

    final kardexAfterFirstReverse = await db.select(db.movimientosKardex).get();
    expect(kardexAfterFirstReverse, hasLength(7));
    expect(
      kardexAfterFirstReverse.where(
        (m) =>
            m.referenciaTabla == 'aplicacion_items' &&
            m.referenciaId == result.itemId &&
            m.loteStockId == null &&
            m.cantidadSigned == 0 &&
            m.observaciones == 'ANULACION_ITEM',
      ),
      hasLength(1),
    );

    await allocationService.reverseItem(result.itemId);

    expect(await db.select(db.movimientosKardex).get(), hasLength(7));
    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotA))).getSingle()).cantidadDisponible,
      100000,
    );
    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lotB))).getSingle()).cantidadDisponible,
      150000,
    );

    final extraLot = await insertLot(
      productId: productId,
      quantityScale4: 200000,
      unitCostScale4: 700000,
      entryDate: '2026-06-05',
    );
    await expectLater(
      allocationService.settlePendingShortage(
        movementId: initialPendingRow.id,
        targetLotId: extraLot,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );
  });

  test('11. settlePendingShortage settles partial/full shortages, enforces guards, and updates queries/streams', () async {
    final producerId = await insertProducer('Lucia');
    final otherProducerId = await insertProducer('Pedro');
    final plotId = await insertPlot(producerId, 1000);
    final productId = await insertProduct('Paraquat');
    final otherProductId = await insertProduct('Coadyuvante');
    final appId = await insertApplication(plotId: plotId, areaScale2: 1000);

    final shortageResult = await allocationService.recordItem(
      applicationId: appId,
      productId: productId,
      quantity: 500000,
      shortagePolicy: StockShortagePolicy.pendingInvoice,
    );
    expect(shortageResult.pendingQuantity, 500000);

    final legacyItemId = AppDatabase.newId();
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: legacyItemId,
            aplicacionId: appId,
            productoId: otherProductId,
            cantidadAplicada: 150000,
          ),
        );
    final legacyMovementId = AppDatabase.newId();
    await db
        .into(db.movimientosKardex)
        .insert(
          MovimientosKardexCompanion.insert(
            id: legacyMovementId,
            campanaId: campaignId,
            productoId: otherProductId,
            loteStockId: const Value(null),
            tipo: 'APLICACION',
            cantidadSigned: -150000,
            referenciaTabla: const Value('aplicacion_items'),
            referenciaId: Value(legacyItemId),
            observaciones: const Value('PENDIENTE_FACTURA: legado campo'),
          ),
        );

    final streamEmissions = <List<PendingShortage>>[];
    final sub = pendingShortagesRepository
        .watchByProduct(campaignId, productId: productId)
        .listen(streamEmissions.add);

    final initialAll = await pendingShortagesRepository.pendingByProduct(
      campaignId,
    );
    expect(
      initialAll,
      containsAll([
        PendingShortage(
          campaignId: campaignId,
          productId: productId,
          quantity: 500000,
        ),
        PendingShortage(
          campaignId: campaignId,
          productId: otherProductId,
          quantity: 150000,
        ),
      ]),
    );

    final pendingRow =
        await (db.select(db.movimientosKardex)..where(
              (t) =>
                  t.referenciaTabla.equals('aplicacion_items') &
                  t.referenciaId.equals(shortageResult.itemId),
            ))
            .getSingle();

    final lot1 = await insertLot(
      productId: productId,
      quantityScale4: 300000,
      unitCostScale4: 1000000,
      entryDate: '2026-06-11',
    );
    final lot2 = await insertLot(
      productId: productId,
      quantityScale4: 400000,
      unitCostScale4: 1100000,
      entryDate: '2026-06-12',
    );
    final commonPrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 500000,
      unitCostScale4: 900000,
      entryDate: '2026-06-12',
      isPrepaid: true,
    );
    final otherPrivatePrepaidLot = await insertLot(
      productId: productId,
      quantityScale4: 500000,
      unitCostScale4: 900000,
      entryDate: '2026-06-12',
      isPrepaid: true,
      ownerProducerId: otherProducerId,
    );

    final partialConsumptionId = await allocationService.settlePendingShortage(
      movementId: pendingRow.id,
      targetLotId: lot1,
      quantity: 200000,
    );

    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lot1))).getSingle()).cantidadDisponible,
      100000,
    );
    expect(
      await pendingShortagesRepository.pendingByProduct(
        campaignId,
        productId: productId,
      ),
      [
        PendingShortage(
          campaignId: campaignId,
          productId: productId,
          quantity: 300000,
        ),
      ],
    );

    await expectLater(
      allocationService.settlePendingShortage(
        movementId: pendingRow.id,
        targetLotId: lot2,
        quantity: 350000,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );
    await expectLater(
      allocationService.settlePendingShortage(
        movementId: pendingRow.id,
        targetLotId: commonPrepaidLot,
        quantity: 100000,
        allowCommonPrepaid: false,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );
    await expectLater(
      allocationService.settlePendingShortage(
        movementId: pendingRow.id,
        targetLotId: otherPrivatePrepaidLot,
        quantity: 100000,
        allowCommonPrepaid: true,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );

    final fullConsumptionId = await allocationService.settlePendingShortage(
      movementId: pendingRow.id,
      targetLotId: lot2,
    );
    expect(fullConsumptionId, isNot(partialConsumptionId));

    expect(
      (await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(lot2))).getSingle()).cantidadDisponible,
      100000,
    );
    expect(
      await pendingShortagesRepository.pendingByProduct(
        campaignId,
        productId: productId,
      ),
      isEmpty,
    );

    final untouchedInitial = await (db.select(
      db.movimientosKardex,
    )..where((t) => t.id.equals(pendingRow.id))).getSingle();
    expect(untouchedInitial.cantidadSigned, -500000);
    expect(untouchedInitial.loteStockId, isNull);

    final settlement = await (db.select(
      db.vLiquidacionProductor,
    )..where((t) => t.productorId.equals(producerId))).getSingle();
    expect(settlement.saldoNetoPagarBs, 530000);

    await expectLater(
      allocationService.settlePendingShortage(
        movementId: pendingRow.id,
        targetLotId: lot2,
        quantity: 10000,
      ),
      throwsA(isA<StockAllocationValidationException>()),
    );

    final legacyConsumptionId = await allocationService.settlePendingShortage(
      movementId: legacyMovementId,
      targetLotId: await insertLot(
        productId: otherProductId,
        quantityScale4: 200000,
        unitCostScale4: 500000,
        entryDate: '2026-06-12',
      ),
    );
    expect(legacyConsumptionId, isNotEmpty);
    expect(
      await pendingShortagesRepository.pendingByProduct(campaignId),
      isEmpty,
    );

    await pumpEventQueue();
    await sub.cancel();
    expect(streamEmissions.first, [
      PendingShortage(
        campaignId: campaignId,
        productId: productId,
        quantity: 500000,
      ),
    ]);
    expect(
      streamEmissions.any(
        (list) =>
            list.length == 1 &&
            list.single.quantity == 300000 &&
            list.single.productId == productId,
      ),
      isTrue,
    );
    expect(streamEmissions.last, isEmpty);
  });

  test('12. clone supports includedItemIds, fechaAplicacion, targetAreaOverrides, excludes reversed items, and validates inputs', () async {
    final sourceProducer = await insertProducer('Origen');
    final sourcePlot = await insertPlot(sourceProducer, 1000);
    final targetProducer1 = await insertProducer('Destino 1');
    final targetPlot1 = await insertPlot(targetProducer1, 2000);
    final targetProducer2 = await insertProducer('Destino 2');
    final targetPlot2 = await insertPlot(targetProducer2, 3000);

    final doseProduct = await insertProduct('Herbicida');
    final fixedProduct = await insertProduct('Coadyuvante', unit: 'und');
    final reversedProduct = await insertProduct('Secante');
    final excludedProduct = await insertProduct('Insecticida');

    await insertLot(
      productId: doseProduct,
      quantityScale4: 2000000,
      unitCostScale4: 100000,
      entryDate: '2026-06-01',
    );
    await insertLot(
      productId: fixedProduct,
      quantityScale4: 500000,
      unitCostScale4: 200000,
      entryDate: '2026-06-01',
    );
    await insertLot(
      productId: reversedProduct,
      quantityScale4: 500000,
      unitCostScale4: 300000,
      entryDate: '2026-06-01',
    );
    await insertLot(
      productId: excludedProduct,
      quantityScale4: 500000,
      unitCostScale4: 400000,
      entryDate: '2026-06-01',
    );

    final sourceAppId = await insertApplication(
      plotId: sourcePlot,
      areaScale2: 1000,
      date: '2026-06-10',
    );
    final doseResult = await allocationService.recordItem(
      applicationId: sourceAppId,
      productId: doseProduct,
      quantity: 150000,
      mode: 'DOSIS_HA',
      dose: 1500000,
    );
    final fixedResult = await allocationService.recordItem(
      applicationId: sourceAppId,
      productId: fixedProduct,
      quantity: 20000,
      mode: 'CANTIDAD_FIJA',
    );
    final reversedResult = await allocationService.recordItem(
      applicationId: sourceAppId,
      productId: reversedProduct,
      quantity: 200000,
      mode: 'DOSIS_HA',
      dose: 2000000,
    );
    await allocationService.recordItem(
      applicationId: sourceAppId,
      productId: excludedProduct,
      quantity: 10000,
      mode: 'CANTIDAD_FIJA',
    );
    await allocationService.reverseItem(reversedResult.itemId);
    final reversedSourceItem = await (db.select(
      db.aplicacionItems,
    )..where((t) => t.id.equals(reversedResult.itemId))).getSingle();
    expect(reversedSourceItem.estado, 'ANULADO');

    // Direct ANULADO state (without Kardex marker) and v1 ANULACION_ITEM marker
    // (with ACTIVO estado) are both skipped automatically by clone.
    final directAnuladoProduct = await insertProduct('DirectAnulado');
    final directAnuladoItemId = AppDatabase.newId();
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: directAnuladoItemId,
            aplicacionId: sourceAppId,
            productoId: directAnuladoProduct,
            modoCalculo: const Value('CANTIDAD_FIJA'),
            cantidadAplicada: 10000,
            estado: const Value('ANULADO'),
          ),
        );
    final legacyMarkedProduct = await insertProduct('LegacyMarked');
    final legacyMarkedItemId = AppDatabase.newId();
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: legacyMarkedItemId,
            aplicacionId: sourceAppId,
            productoId: legacyMarkedProduct,
            modoCalculo: const Value('CANTIDAD_FIJA'),
            cantidadAplicada: 10000,
          ),
        );
    await db
        .into(db.movimientosKardex)
        .insert(
          MovimientosKardexCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: legacyMarkedProduct,
            loteStockId: const Value(null),
            tipo: 'APLICACION',
            cantidadSigned: 0,
            referenciaTabla: const Value('aplicacion_items'),
            referenciaId: Value(legacyMarkedItemId),
            observaciones: const Value('ANULACION_ITEM'),
          ),
        );

    await expectLater(
      cloneService.clone(
        sourceApplicationId: sourceAppId,
        targetPlotIds: [targetPlot1, targetPlot2],
        fechaAplicacion: '2026-02-30',
      ),
      throwsA(isA<ApplicationCloneValidationException>()),
    );
    await expectLater(
      cloneService.clone(
        sourceApplicationId: sourceAppId,
        targetPlotIds: [targetPlot1, targetPlot2],
        targetAreaOverrides: {sourcePlot: 1500},
      ),
      throwsA(isA<ApplicationCloneValidationException>()),
    );
    await expectLater(
      cloneService.clone(
        sourceApplicationId: sourceAppId,
        targetPlotIds: [targetPlot1, targetPlot2],
        targetAreaOverrides: {targetPlot2: 0},
      ),
      throwsA(isA<ApplicationCloneValidationException>()),
    );

    final clonedIds = await cloneService.clone(
      sourceApplicationId: sourceAppId,
      targetPlotIds: [targetPlot1, targetPlot2],
      includedItemIds: {
        doseResult.itemId,
        fixedResult.itemId,
        reversedResult.itemId,
        directAnuladoItemId,
        legacyMarkedItemId,
      },
      fechaAplicacion: '2026-06-25',
      targetAreaOverrides: {targetPlot2: 1250},
    );
    expect(clonedIds, hasLength(2));

    final app1 = await (db.select(
      db.aplicaciones,
    )..where((t) => t.id.equals(clonedIds[0]))).getSingle();
    expect(app1.fechaAplicacion, '2026-06-25');
    expect(app1.hectareasAplicadas, 2000);
    final items1 = await (db.select(
      db.aplicacionItems,
    )..where((t) => t.aplicacionId.equals(app1.id))).get();
    expect(items1, hasLength(2));
    expect(items1.every((item) => item.estado == 'ACTIVO'), isTrue);
    final byProd1 = {for (final i in items1) i.productoId: i};
    expect(byProd1.keys, {doseProduct, fixedProduct});
    expect(byProd1[doseProduct]!.cantidadAplicada, 300000);
    expect(byProd1[fixedProduct]!.cantidadAplicada, 20000);

    final app2 = await (db.select(
      db.aplicaciones,
    )..where((t) => t.id.equals(clonedIds[1]))).getSingle();
    expect(app2.fechaAplicacion, '2026-06-25');
    expect(app2.hectareasAplicadas, 1250);
    final items2 = await (db.select(
      db.aplicacionItems,
    )..where((t) => t.aplicacionId.equals(app2.id))).get();
    expect(items2, hasLength(2));
    expect(items2.every((item) => item.estado == 'ACTIVO'), isTrue);
    final byProd2 = {for (final i in items2) i.productoId: i};
    expect(byProd2.keys, {doseProduct, fixedProduct});
    expect(byProd2[doseProduct]!.cantidadAplicada, 187500);
    expect(byProd2[fixedProduct]!.cantidadAplicada, 20000);
  });
}
