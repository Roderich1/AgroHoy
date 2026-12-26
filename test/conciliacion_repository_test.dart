import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('count stores a snapshot, values three liters exactly and does not move stock', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final campaign = AppDatabase.newId();
    final product = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaign,
            nombre: 'Campaign A',
            fechaInicio: '2026-05-01',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: product,
            nombreCanonico: 'Inventory fixture',
            unidad: 'L',
            categoria: 'OTRO',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaign,
            productoId: product,
            cantidadInicial: 40000,
            cantidadDisponible: 40000,
            costoUnitBs: 800000,
            fechaIngreso: '2026-05-02',
          ),
        );
    final repository = ConciliacionRepository(db);
    final countId = await repository.recordPhysicalCount(
      campaignId: campaign,
      productId: product,
      date: '2026-05-10',
      physicalQuantity: 30000,
      referenceUnitCost: 800000,
    );
    final count = await db.select(db.conteosFisicos).getSingle();
    expect(count.id, countId);
    expect(count.cantidadTeorica, 40000);
    expect(count.cantidadFisica, 30000);
    expect(count.desvio, -10000);
    expect(count.syncStatus, 'PENDING');
    final report = await repository.watchPhysicalReconciliation(campaign).first;
    expect(report.single.physicalValueCents, 24000);
    expect(
      (await db.select(db.lotesStock).getSingle()).cantidadDisponible,
      40000,
    );
    expect(await db.select(db.movimientosKardex).get(), isEmpty);
  });

  test('distinguishes explicit zero count from uncounted stock and absent reference value', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final campaignId = AppDatabase.newId();
    final zeroProductId = AppDatabase.newId();
    final uncountedProductId = AppDatabase.newId();

    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Invierno 2026',
            fechaInicio: '2026-05-01',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: zeroProductId,
            nombreCanonico: 'Atrazina 500 SC',
            unidad: 'L',
            categoria: 'HERBICIDA',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: uncountedProductId,
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: zeroProductId,
            cantidadInicial: 50000,
            cantidadDisponible: 50000,
            costoUnitBs: 600000,
            fechaIngreso: '2026-05-02',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: uncountedProductId,
            cantidadInicial: 100000,
            cantidadDisponible: 100000,
            costoUnitBs: 800000,
            fechaIngreso: '2026-05-02',
          ),
        );

    final repository = ConciliacionRepository(db);
    await repository.recordPhysicalCount(
      campaignId: campaignId,
      productId: zeroProductId,
      date: '2026-05-10',
      physicalQuantity: 0,
      referenceUnitCost: 0,
    );

    final report = await repository
        .watchPhysicalReconciliation(campaignId)
        .first;
    expect(report, hasLength(2));

    final zeroItem = report.firstWhere((r) => r.productId == zeroProductId);
    expect(zeroItem.isCounted, isTrue);
    expect(zeroItem.physicalQuantity, 0);
    expect(zeroItem.referenceUnitCost, 0);
    expect(zeroItem.physicalValueCents, 0);
    expect(zeroItem.capturedTheoreticalQuantity, 50000);
    expect(zeroItem.capturedDeviationQuantity, -50000);
    expect(zeroItem.deviationStatus, PhysicalDeviationStatus.shortage);

    final uncountedItem = report.firstWhere(
      (r) => r.productId == uncountedProductId,
    );
    expect(uncountedItem.isCounted, isFalse);
    expect(uncountedItem.latestCountId, isNull);
    expect(uncountedItem.countDate, isNull);
    expect(uncountedItem.physicalQuantity, isNull);
    expect(uncountedItem.referenceUnitCost, isNull);
    expect(uncountedItem.physicalValueCents, isNull);
    expect(uncountedItem.capturedTheoreticalQuantity, isNull);
    expect(uncountedItem.capturedDeviationQuantity, isNull);
    expect(uncountedItem.liveDeviationQuantity, isNull);
    expect(uncountedItem.deviationStatus, PhysicalDeviationStatus.uncounted);
  });

  test(
    'rejects invalid ISO dates and negative physical quantity or unit cost',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final campaignId = AppDatabase.newId();
      final productId = AppDatabase.newId();

      await db
          .into(db.campanas)
          .insert(
            CampanasCompanion.insert(
              id: campaignId,
              nombre: 'Invierno 2026',
              fechaInicio: '2026-05-01',
            ),
          );
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: productId,
              nombreCanonico: 'Paraquat',
              unidad: 'L',
              categoria: 'HERBICIDA',
            ),
          );

      final repository = ConciliacionRepository(db);

      for (final badDate in const ['', '2026-02-30', '2026/05/10', 'invalid']) {
        await expectLater(
          repository.recordPhysicalCount(
            campaignId: campaignId,
            productId: productId,
            date: badDate,
            physicalQuantity: 10000,
            referenceUnitCost: 500000,
          ),
          throwsArgumentError,
        );
      }

      await expectLater(
        repository.recordPhysicalCount(
          campaignId: campaignId,
          productId: productId,
          date: '2026-05-10',
          physicalQuantity: -1,
          referenceUnitCost: 500000,
        ),
        throwsRangeError,
      );

      await expectLater(
        repository.recordPhysicalCount(
          campaignId: campaignId,
          productId: productId,
          date: '2026-05-10',
          physicalQuantity: 10000,
          referenceUnitCost: -1,
        ),
        throwsRangeError,
      );

      expect(await db.select(db.conteosFisicos).get(), isEmpty);
    },
  );

  test('refuses new count writes on closed campaigns while keeping historic counts readable', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final campaignId = AppDatabase.newId();
    final productId = AppDatabase.newId();

    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Verano 2025',
            estado: const Value('ACTIVA'),
            fechaInicio: '2025-11-01',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: productId,
            nombreCanonico: 'Benzoato 20%',
            unidad: 'kg',
            categoria: 'INSECTICIDA',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: productId,
            cantidadInicial: 20000,
            cantidadDisponible: 20000,
            costoUnitBs: 1500000,
            fechaIngreso: '2025-11-02',
          ),
        );

    final repository = ConciliacionRepository(db);
    final historicId = await repository.recordPhysicalCount(
      campaignId: campaignId,
      productId: productId,
      date: '2025-12-20',
      physicalQuantity: 15000,
      referenceUnitCost: 1500000,
    );

    await (db.update(db.campanas)..where((t) => t.id.equals(campaignId))).write(
      const CampanasCompanion(estado: Value('CERRADA')),
    );

    await expectLater(
      repository.recordPhysicalCount(
        campaignId: campaignId,
        productId: productId,
        date: '2025-12-21',
        physicalQuantity: 10000,
        referenceUnitCost: 1500000,
      ),
      throwsStateError,
    );

    final counts = await repository.watchPhysicalCounts(campaignId).first;
    expect(counts, hasLength(1));
    expect(counts.single.id, historicId);

    final report = await repository
        .watchPhysicalReconciliation(campaignId)
        .first;
    expect(report.single.latestCountId, historicId);
    expect(report.single.physicalQuantity, 15000);
    expect(report.single.physicalValueCents, 22500);
  });

  test('selects latest capture deterministically by fecha_conteo DESC, created_at DESC, id DESC without summing', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final campaignId = AppDatabase.newId();
    final productId = AppDatabase.newId();

    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Invierno 2026',
            fechaInicio: '2026-05-01',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: productId,
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: productId,
            cantidadInicial: 100000,
            cantidadDisponible: 100000,
            costoUnitBs: 800000,
            fechaIngreso: '2026-05-02',
          ),
        );

    const sameTimestamp = 1778400000123456;
    const earlierTimestamp = 1778400000123400;

    await db
        .into(db.conteosFisicos)
        .insert(
          ConteosFisicosCompanion.insert(
            id: '00000000-0000-4000-8000-000000000001',
            campanaId: campaignId,
            productoId: productId,
            fechaConteo: '2026-05-12',
            cantidadTeorica: 100000,
            cantidadFisica: 40000,
            valorUnitRefBs: const Value(700000),
            createdAt: const Value(earlierTimestamp),
          ),
        );
    await db
        .into(db.conteosFisicos)
        .insert(
          ConteosFisicosCompanion.insert(
            id: '00000000-0000-4000-8000-000000000002',
            campanaId: campaignId,
            productoId: productId,
            fechaConteo: '2026-05-12',
            cantidadTeorica: 100000,
            cantidadFisica: 50000,
            valorUnitRefBs: const Value(750000),
            createdAt: const Value(sameTimestamp),
          ),
        );
    await db
        .into(db.conteosFisicos)
        .insert(
          ConteosFisicosCompanion.insert(
            id: '00000000-0000-4000-8000-000000000009',
            campanaId: campaignId,
            productoId: productId,
            fechaConteo: '2026-05-12',
            cantidadTeorica: 100000,
            cantidadFisica: 75000,
            valorUnitRefBs: const Value(800000),
            createdAt: const Value(sameTimestamp),
          ),
        );
    // Older count date inserted with a higher created_at must still lose on fecha_conteo DESC.
    await db
        .into(db.conteosFisicos)
        .insert(
          ConteosFisicosCompanion.insert(
            id: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
            campanaId: campaignId,
            productoId: productId,
            fechaConteo: '2026-05-05',
            cantidadTeorica: 100000,
            cantidadFisica: 90000,
            valorUnitRefBs: const Value(900000),
            createdAt: const Value(sameTimestamp + 999999),
          ),
        );

    final repository = ConciliacionRepository(db);
    final report = await repository
        .watchPhysicalReconciliation(campaignId)
        .first;
    expect(report, hasLength(1));
    final item = report.single;
    expect(item.latestCountId, '00000000-0000-4000-8000-000000000009');
    expect(item.countDate, '2026-05-12');
    expect(item.countCreatedAtMicros, sameTimestamp);
    expect(item.physicalQuantity, 75000);
    expect(item.referenceUnitCost, 800000);
    expect(item.physicalValueCents, 60000);
    expect(item.capturedDeviationQuantity, -25000);
  });

  test('reports uncounted stock movements and count-only products without stock lots', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final campaignId = AppDatabase.newId();
    final supplierId = AppDatabase.newId();
    final producerId = AppDatabase.newId();
    final plotId = AppDatabase.newId();
    final noteId = AppDatabase.newId();
    final noteItemId = AppDatabase.newId();
    final stockProductId = AppDatabase.newId();
    final countOnlyProductId = AppDatabase.newId();

    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Invierno 2026',
            fechaInicio: '2026-05-01',
          ),
        );
    await db
        .into(db.proveedores)
        .insert(
          ProveedoresCompanion.insert(id: supplierId, nombre: 'Agro Salinas'),
        );
    await db
        .into(db.productores)
        .insert(
          ProductoresCompanion.insert(id: producerId, nombre: 'Productor 1'),
        );
    await db
        .into(db.campanaLotes)
        .insert(
          CampanaLotesCompanion.insert(
            id: plotId,
            campanaId: campaignId,
            productorId: producerId,
            hectareas: 1000,
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: stockProductId,
            nombreCanonico: 'Coadyuvante X',
            unidad: 'L',
            categoria: 'COADYUVANTE',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: countOnlyProductId,
            nombreCanonico: 'Inoculante Y',
            unidad: 'und',
            categoria: 'INOCULANTE',
          ),
        );

    await db
        .into(db.notasCompra)
        .insert(
          NotasCompraCompanion.insert(
            id: noteId,
            campanaId: campaignId,
            proveedorId: supplierId,
            nroNota: 'NV-1',
            fecha: '2026-05-03',
            totalDeclaradoBs: 100000,
          ),
        );
    await db
        .into(db.notaCompraItems)
        .insert(
          NotaCompraItemsCompanion.insert(
            id: noteItemId,
            notaCompraId: noteId,
            productoId: stockProductId,
            cantidadComprada: 100000,
            precioUnitOrig: 500000,
            precioUnitBs: 500000,
          ),
        );

    final initialLotId = AppDatabase.newId();
    final purchaseLotId = AppDatabase.newId();
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: initialLotId,
            campanaId: campaignId,
            productoId: stockProductId,
            esPrepagado: const Value(1),
            cantidadInicial: 40000,
            cantidadDisponible: 40000,
            costoUnitBs: 400000,
            fechaIngreso: '2026-05-01',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: purchaseLotId,
            campanaId: campaignId,
            productoId: stockProductId,
            notaCompraItemId: Value(noteItemId),
            cantidadInicial: 100000,
            cantidadDisponible: 60000,
            costoUnitBs: 500000,
            fechaIngreso: '2026-05-03',
          ),
        );
    await db
        .into(db.movimientosKardex)
        .insert(
          MovimientosKardexCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: campaignId,
            productoId: stockProductId,
            loteStockId: Value(purchaseLotId),
            tipo: 'DEVOLUCION',
            cantidadSigned: -20000,
            costoUnitBs: const Value(500000),
          ),
        );

    final appId = AppDatabase.newId();
    final appItemId = AppDatabase.newId();
    await db
        .into(db.aplicaciones)
        .insert(
          AplicacionesCompanion.insert(
            id: appId,
            campanaId: campaignId,
            campanaLoteId: plotId,
            ordenEtapa: 1,
            nombreEtapa: 'Herbicida',
            hectareasAplicadas: 1000,
            fechaAplicacion: '2026-05-04',
          ),
        );
    await db
        .into(db.aplicacionItems)
        .insert(
          AplicacionItemsCompanion.insert(
            id: appItemId,
            aplicacionId: appId,
            productoId: stockProductId,
            cantidadAplicada: 20000,
          ),
        );
    await db
        .into(db.aplicacionItemConsumos)
        .insert(
          AplicacionItemConsumosCompanion.insert(
            id: AppDatabase.newId(),
            aplicacionItemId: appItemId,
            loteStockId: purchaseLotId,
            cantidadConsumida: 20000,
            costoUnitBs: 500000,
          ),
        );

    final repository = ConciliacionRepository(db);
    await repository.recordPhysicalCount(
      campaignId: campaignId,
      productId: countOnlyProductId,
      date: '2026-05-05',
      physicalQuantity: 30000,
      referenceUnitCost: 200000,
    );

    final report = await repository
        .watchPhysicalReconciliation(campaignId)
        .first;
    expect(report, hasLength(2));

    final stockOnly = report.firstWhere((r) => r.productId == stockProductId);
    expect(stockOnly.isCounted, isFalse);
    expect(stockOnly.initialStock, 40000);
    expect(stockOnly.receivedPurchases, 100000);
    expect(stockOnly.returnedQuantity, 20000);
    expect(stockOnly.netPurchases, 80000);
    expect(stockOnly.totalAvailable, 120000);
    expect(stockOnly.totalApplied, 20000);
    expect(stockOnly.liveTheoreticalQuantity, 100000);
    expect(stockOnly.liveTheoreticalValueCents, 46000);
    expect(stockOnly.physicalQuantity, isNull);
    expect(stockOnly.physicalValueCents, isNull);

    final countOnly = report.firstWhere(
      (r) => r.productId == countOnlyProductId,
    );
    expect(countOnly.isCounted, isTrue);
    expect(countOnly.initialStock, 0);
    expect(countOnly.liveTheoreticalQuantity, 0);
    expect(countOnly.capturedTheoreticalQuantity, 0);
    expect(countOnly.physicalQuantity, 30000);
    expect(countOnly.capturedDeviationQuantity, 30000);
    expect(countOnly.physicalValueCents, 6000);
  });

  test('tracks captured vs live theoretical when warehouse stock moves after count', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final campaignId = AppDatabase.newId();
    final productId = AppDatabase.newId();
    final lotId = AppDatabase.newId();

    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Invierno 2026',
            fechaInicio: '2026-05-01',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: productId,
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          ),
        );
    await db
        .into(db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: lotId,
            campanaId: campaignId,
            productoId: productId,
            cantidadInicial: 400000,
            cantidadDisponible: 400000,
            costoUnitBs: 800000,
            fechaIngreso: '2026-05-02',
          ),
        );

    final repository = ConciliacionRepository(db);
    await repository.recordPhysicalCount(
      campaignId: campaignId,
      productId: productId,
      date: '2026-05-10',
      physicalQuantity: 300000,
      referenceUnitCost: 800000,
    );

    final beforeMovement =
        (await repository.watchPhysicalReconciliation(campaignId).first).single;
    expect(beforeMovement.capturedTheoreticalQuantity, 400000);
    expect(beforeMovement.liveTheoreticalQuantity, 400000);
    expect(beforeMovement.capturedDeviationQuantity, -100000);
    expect(beforeMovement.liveDeviationQuantity, -100000);
    expect(beforeMovement.hasLiveStockChangedSinceCount, isFalse);
    expect(beforeMovement.differsFromLiveStock, isTrue);

    await (db.update(db.lotesStock)..where((t) => t.id.equals(lotId))).write(
      const LotesStockCompanion(cantidadDisponible: Value(250000)),
    );

    final afterMovement =
        (await repository.watchPhysicalReconciliation(campaignId).first).single;
    expect(afterMovement.capturedTheoreticalQuantity, 400000);
    expect(afterMovement.liveTheoreticalQuantity, 250000);
    expect(afterMovement.capturedDeviationQuantity, -100000);
    expect(afterMovement.liveDeviationQuantity, 50000);
    expect(afterMovement.hasLiveStockChangedSinceCount, isTrue);
    expect(afterMovement.differsFromLiveStock, isTrue);
    expect(afterMovement.deviationStatus, PhysicalDeviationStatus.shortage);
    expect(afterMovement.liveDeviationStatus, PhysicalDeviationStatus.surplus);
  });
}
