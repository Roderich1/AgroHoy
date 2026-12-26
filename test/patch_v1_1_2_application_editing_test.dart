import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_detail_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/seed_treatments_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<
  ({
    String campaignId,
    String producerId,
    String plotId,
    String productA,
    String productB,
    String lotA1,
    String lotA2,
  })
>
_seedBase(AppDatabase db) async {
  final campanas = CampanasRepository(db);
  final catalogo = CatalogoRepository(db);
  final compras = ComprasRepository(db);

  final campaignId = await campanas.createCampana(
    nombre: 'Invierno 2026',
    fechaInicio: '2026-05-01',
    estado: CampanaEstados.activa,
  );
  final producerId = await campanas.createProductor(nombre: 'Ana Gómez');
  final plotId = await campanas.createLote(
    campanaId: campaignId,
    productorId: producerId,
    nombreLote: 'Lote Norte',
    hectareasScale2: 5000, // 50.00 ha
  );
  final productA = await catalogo.createProducto(
    nombreCanonico: 'Glifosato 480',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  final productB = await catalogo.createProducto(
    nombreCanonico: 'Coadyuvante Fijo',
    unidad: 'L',
    categoria: 'COADYUVANTE',
  );
  final supplierId = await compras.createSupplier(name: 'AgroTest');

  await compras.createPurchase(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'FAC-101',
      date: '2026-05-02',
      currency: 'BOB',
      declaredCents: 1000000, // Bs 10,000.00
      lines: [
        PurchaseLineDraft(
          productId: productA,
          quantity: 1000000, // 100 L
          unitPriceOriginal: 800000, // Bs 80/L
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
        PurchaseLineDraft(
          productId: productB,
          quantity: 500000, // 50 L
          unitPriceOriginal: 400000, // Bs 40/L
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );
  await compras.createPurchase(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'FAC-102',
      date: '2026-05-03',
      currency: 'BOB',
      declaredCents: 1000000,
      lines: [
        PurchaseLineDraft(
          productId: productA,
          quantity: 1000000, // 100 L
          unitPriceOriginal: 1000000, // Bs 100/L
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );

  final lotsA =
      await (db.select(db.lotesStock)
            ..where((t) => t.productoId.equals(productA))
            ..orderBy([(t) => OrderingTerm.asc(t.fechaIngreso)]))
          .get();

  return (
    campaignId: campaignId,
    producerId: producerId,
    plotId: plotId,
    productA: productA,
    productB: productB,
    lotA1: lotsA[0].id,
    lotA2: lotsA[1].id,
  );
}

void main() {
  test(
    'updateApplicationHeader recalculates DOSIS_HA (50 ha -> 60 ha), leaves CANTIDAD_FIJA untouched, and rolls back on shortage',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final base = await _seedBase(db);
      final repo = AplicacionesRepository(db);
      final inv = InventarioRepository(db);

      // Add a common prepaid lot for productA to test preservation on header edit.
      final commonLotId = await inv.createInitialBalance(
        campaignId: base.campaignId,
        productId: base.productA,
        quantity: 200000, // 20 L
        unitCost: 500000, // Bs 50/L
        date: '2026-05-01',
        ownerProducerId: null,
      );
      expect(commonLotId, isNotEmpty);

      final appId = await repo.createApplication(
        ApplicationDraft(
          campaignId: base.campaignId,
          plotId: base.plotId,
          stageOrder: 2,
          stageName: 'Herbicida',
          area: 5000, // 50 ha
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: base.productA,
              mode: ApplicationCalculationModes.dosisHa,
              value: 1000000, // 1 L/ha -> 50 L
              allowCommonPrepaid: true,
            ),
            ApplicationItemDraft(
              productId: base.productB,
              mode: ApplicationCalculationModes.cantidadFija,
              value: 50000, // 5 L fixed
            ),
          ],
        ),
      );

      // Edit 50 ha -> 60 ha: productA becomes 60 L, productB stays 5 L.
      await repo.updateApplicationHeader(
        appId,
        areaScale2: 6000,
        notes: 'Área corregida',
      );

      final detail = await repo.watchDetail(appId).first;
      expect(detail, isNotNull);
      expect(detail!.summary.area, 6000);
      expect(detail.summary.notes, 'Área corregida');
      final active = detail.items.where((i) => i.state == 'ACTIVO').toList();
      final annulled = detail.items.where((i) => i.state == 'ANULADO').toList();
      expect(active, hasLength(2));
      expect(annulled, hasLength(1)); // Old 50 L Glifosato preserved as ANULADO
      expect(
        active.singleWhere((i) => i.productId == base.productA).quantity,
        600000,
      );
      expect(
        active.singleWhere((i) => i.productId == base.productB).quantity,
        50000,
      );
      // Preserved common prepaid usage (20 L common prepaid still consumed first).
      final activeA = active.singleWhere((i) => i.productId == base.productA);
      expect(activeA.consumptions.any((c) => c.isPrepaid), isTrue);

      // Shortage rollback: 500 ha needs 500 L > 220 L available.
      await expectLater(
        () => repo.updateApplicationHeader(appId, areaScale2: 50000),
        throwsA(isA<InsufficientStockException>()),
      );
      final afterRollback = await repo.watchDetail(appId).first;
      expect(afterRollback!.summary.area, 6000);
      expect(
        afterRollback.items
            .where((i) => i.state == 'ACTIVO')
            .singleWhere((i) => i.productId == base.productA)
            .quantity,
        600000,
      );

      // Closed campaign blocks header edit.
      await (db.update(db.campanas)..where((t) => t.id.equals(base.campaignId)))
          .write(const CampanasCompanion(estado: Value('CERRADA')));
      await expectLater(
        () => repo.updateApplicationHeader(appId, notes: 'No permitido'),
        throwsA(isA<StockAllocationValidationException>()),
      );
    },
  );

  test(
    'replaceItem supports 2-lot manual split, rolls back on shortage, and keeps Kardex append-only',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final base = await _seedBase(db);
      final repo = AplicacionesRepository(db);

      final appId = await repo.createApplication(
        ApplicationDraft(
          campaignId: base.campaignId,
          plotId: base.plotId,
          stageOrder: 2,
          stageName: 'Herbicida',
          area: 5000,
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: base.productA,
              mode: ApplicationCalculationModes.cantidadFija,
              value: 300000, // 30 L from lotA1 via FIFO
            ),
          ],
        ),
      );
      final initialDetail = await repo.watchDetail(appId).first;
      final oldItemId = initialDetail!.items.single.id;
      final kardexBefore = await db.select(db.movimientosKardex).get();

      // Replace with 50 L manually split: 20 L from lotA1 (Bs 80) + 30 L from lotA2 (Bs 100).
      await repo.replaceItem(
        oldItemId,
        ApplicationItemDraft(
          productId: base.productA,
          mode: ApplicationCalculationModes.cantidadFija,
          value: 500000,
          manualAllocations: [
            ManualLotAllocation(lotId: base.lotA1, quantityScale4: 200000),
            ManualLotAllocation(lotId: base.lotA2, quantityScale4: 300000),
          ],
        ),
      );

      final updated = await repo.watchDetail(appId).first;
      final active = updated!.items.singleWhere((i) => i.state == 'ACTIVO');
      expect(active.quantity, 500000);
      expect(active.grossCents, 460000); // 20*80 + 30*100 = 4600 Bs
      expect(active.netCents, 460000);
      expect(
        updated.items.singleWhere((i) => i.id == oldItemId).state,
        'ANULADO',
      );

      final lot1 = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(base.lotA1))).getSingle();
      final lot2 = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(base.lotA2))).getSingle();
      expect(lot1.cantidadDisponible, 800000); // 100 - 20
      expect(lot2.cantidadDisponible, 700000); // 100 - 30

      // Kardex strictly append-only (no previous row lost).
      final kardexAfter = await db.select(db.movimientosKardex).get();
      expect(kardexAfter.length, greaterThan(kardexBefore.length));
      for (final oldRow in kardexBefore) {
        expect(kardexAfter.any((r) => r.id == oldRow.id), isTrue);
      }

      // Shortage rollback keeps active item untouched.
      await expectLater(
        () => repo.replaceItem(
          active.id,
          ApplicationItemDraft(
            productId: base.productA,
            mode: ApplicationCalculationModes.cantidadFija,
            value: 9000000, // 900 L > stock
          ),
        ),
        throwsA(isA<InsufficientStockException>()),
      );
      final afterFail = await repo.watchDetail(appId).first;
      expect(
        afterFail!.items.singleWhere((i) => i.state == 'ACTIVO').id,
        active.id,
      );
    },
  );

  testWidgets(
    'voidApplication returns plot to Falta cargar in CropStageBoard and shows Anulada badge',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String appId;

        await tester.runAsync(() async {
          final base = await _seedBase(db);
          final repo = AplicacionesRepository(db);
          appId = await repo.createApplication(
            ApplicationDraft(
              campaignId: base.campaignId,
              plotId: base.plotId,
              stageOrder: 2,
              stageName: 'Herbicida',
              area: 5000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: base.productA,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000,
                ),
              ],
            ),
          );
          await repo.voidApplication(appId);
          // Idempotent second call.
          await repo.voidApplication(appId);

          final lot1 = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(base.lotA1))).getSingle();
          expect(lot1.cantidadDisponible, 1000000);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const AplicacionesPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Falta cargar'), findsOneWidget);
        expect(find.text('Herbicida (0/1)'), findsOneWidget);

        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();
        expect(find.text('Anulada'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  test(
    'SeedTreatmentRepository supports updateTreatmentHeader, addItem, replaceItem, and voidTreatment',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final base = await _seedBase(db);
      final seedRepo = SeedTreatmentRepository(db);

      final treatmentId = await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: base.campaignId,
          plotId: base.plotId,
          date: '2026-05-05',
          bagCount: 20,
          bagWeightKg: 500000, // 50 kg -> 1 tn
          lines: [
            SeedTreatmentLineDraft(
              productId: base.productA,
              mode: SeedTreatmentCalculationModes.dosisTnSemilla,
              dosePerTonneScale6: 2000000, // 2 L/tn -> 2 L
            ),
          ],
        ),
      );

      // Add a fixed-qty item.
      await seedRepo.addItem(
        treatmentId,
        SeedTreatmentLineDraft(
          productId: base.productB,
          mode: SeedTreatmentCalculationModes.cantidadFija,
          quantityScale4: 30000, // 3 L fixed
        ),
      );

      // Change 20 -> 40 bags (1 tn -> 2 tn): DOSIS_TN_SEMILLA becomes 4 L, CANTIDAD_FIJA stays 3 L.
      await seedRepo.updateTreatmentHeader(treatmentId, bagCount: 40);
      final afterHeader = await seedRepo.watchDetail(treatmentId).first;
      final activeAfterHeader = afterHeader!.items
          .where((i) => i.state == 'ACTIVO')
          .toList();
      expect(
        activeAfterHeader
            .singleWhere((i) => i.productId == base.productA)
            .quantityScale4,
        40000,
      );
      expect(
        activeAfterHeader
            .singleWhere((i) => i.productId == base.productB)
            .quantityScale4,
        30000,
      );

      // Replace productA line with 5 L fixed.
      final itemA = activeAfterHeader.singleWhere(
        (i) => i.productId == base.productA,
      );
      await seedRepo.replaceItem(
        itemA.applicationItemId,
        SeedTreatmentLineDraft(
          productId: base.productA,
          mode: SeedTreatmentCalculationModes.cantidadFija,
          quantityScale4: 50000,
        ),
      );
      final afterReplace = await seedRepo.watchDetail(treatmentId).first;
      expect(
        afterReplace!.items
            .where((i) => i.state == 'ACTIVO')
            .singleWhere((i) => i.productId == base.productA)
            .quantityScale4,
        50000,
      );

      // Void full treatment -> all stock restored and activeItemCount == 0.
      await seedRepo.voidTreatment(treatmentId);
      await seedRepo.voidTreatment(treatmentId); // idempotent
      final afterVoid = await seedRepo.watchDetail(treatmentId).first;
      expect(afterVoid!.summary.activeItemCount, 0);
      final lotA1 = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(base.lotA1))).getSingle();
      expect(lotA1.cantidadDisponible, 1000000);
    },
  );

  testWidgets(
    'ApplicationDetailSheet and SeedTreatmentDetail render editing controls at 360x800 without overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;
        late String appId;

        await tester.runAsync(() async {
          final base = await _seedBase(db);
          campaignId = base.campaignId;
          final appRepo = AplicacionesRepository(db);
          appId = await appRepo.createApplication(
            ApplicationDraft(
              campaignId: base.campaignId,
              plotId: base.plotId,
              stageOrder: 2,
              stageName: 'Herbicida',
              area: 5000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: base.productA,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000,
                ),
              ],
            ),
          );
          final seedRepo = SeedTreatmentRepository(db);
          await seedRepo.createTreatment(
            SeedTreatmentDraft(
              campaignId: base.campaignId,
              plotId: base.plotId,
              date: '2026-05-05',
              bagCount: 20,
              bagWeightKg: 500000,
              lines: [
                SeedTreatmentLineDraft(
                  productId: base.productA,
                  mode: SeedTreatmentCalculationModes.dosisTnSemilla,
                  dosePerTonneScale6: 2000000,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Column(
                  children: [
                    Builder(
                      builder: (context) => ElevatedButton(
                        onPressed: () => showApplicationDetail(context, appId),
                        child: const Text('Abrir foliar'),
                      ),
                    ),
                    Builder(
                      builder: (context) => ElevatedButton(
                        onPressed: () =>
                            showSeedTreatmentsSheet(context, campaignId),
                        child: const Text('Abrir semilla'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Verify ApplicationDetailSheet controls at 360x800.
        await tester.tap(find.text('Abrir foliar'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Editar cabecera'), findsOneWidget);
        expect(find.text('Anular aplicación'), findsOneWidget);
        final addFoliarBtn = find.text('Agregar insumo');
        await tester.ensureVisible(addFoliarBtn);
        await tester.pumpAndSettle();
        expect(addFoliarBtn, findsOneWidget);
        expect(find.text('Desglose de lotes (1)'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        // Verify SeedTreatmentsSheet -> SeedTreatmentDetail controls at 360x800.
        await tester.tap(find.text('Abrir semilla'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ana Gómez • Lote Norte'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Editar cabecera'), findsOneWidget);
        expect(find.text('Anular tratamiento'), findsOneWidget);
        final addSeedBtn = find.text('Agregar insumo');
        await tester.ensureVisible(addSeedBtn);
        await tester.pumpAndSettle();
        expect(addSeedBtn, findsOneWidget);
        expect(find.text('Desglose de lotes (1)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );
}
