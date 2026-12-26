import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/campana_etapas_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/clone_application_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/lot_allocation_picker_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/manage_stages_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/seed_treatments_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    '1. AppBar shows Etapas (no Semilla), protects Siembra / Inoc., and opens SeedTreatmentsSheet from stage button at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          campId = await campRepo.createCampana(
            nombre: 'Invierno UX',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final pId = await campRepo.createProductor(nombre: 'Ana');
          await campRepo.createLote(
            campanaId: campId,
            productorId: pId,
            nombreLote: 'Norte',
            hectareasScale2: 1500,
          );
          final stages = await CampanaEtapasRepository(db).listStages(campId);
          final seedStage = stages.singleWhere((s) => s.esSiembra == 1);
          await expectLater(
            () => CampanaEtapasRepository(db).deleteStage(seedStage.id),
            throwsA(
              isA<StateError>().having(
                (e) => e.message,
                'message',
                contains('puede renombrarse o moverse de orden, pero no eliminarse'),
              ),
            ),
          );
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

        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Etapas'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Semilla'),
          ),
          findsNothing,
        );

        await tester.tap(find.text('Etapas'));
        await tester.pumpAndSettle();
        expect(find.byType(ManageStagesSheet), findsOneWidget);
        expect(find.byTooltip('Eliminar Siembra / Inoc.'), findsNothing);
        expect(find.byTooltip('Eliminar Herbicida'), findsOneWidget);

        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Siembra / Inoc. (0/1)'));
        await tester.pumpAndSettle();
        expect(find.text('Resumen y reporte de semilla'), findsOneWidget);

        await tester.tap(find.text('Resumen y reporte de semilla'));
        await tester.pumpAndSettle();
        expect(find.byType(SeedTreatmentsSheet), findsOneWidget);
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
    '2. AplicacionCloneService supports customItems, cross-stage cloning to source plot, single-plot manual lots, and rejects invalid combos',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campRepo = CampanasRepository(db);
      final campId = await campRepo.createCampana(
        nombre: 'Invierno Clone',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final p1 = await campRepo.createProductor(nombre: 'Ana');
      final p2 = await campRepo.createProductor(nombre: 'Beto');
      final plot1 = await campRepo.createLote(
        campanaId: campId,
        productorId: p1,
        nombreLote: 'Lote 1',
        hectareasScale2: 1000, // 10 ha
      );
      final plot2 = await campRepo.createLote(
        campanaId: campId,
        productorId: p2,
        nombreLote: 'Lote 2',
        hectareasScale2: 2000, // 20 ha
      );

      final cat = CatalogoRepository(db);
      final prodA = await cat.createProducto(
        nombreCanonico: 'Fungicida A',
        unidad: 'L',
        categoria: 'FUNGICIDA',
      );
      final prodB = await cat.createProducto(
        nombreCanonico: 'Coadyuvante B',
        unidad: 'L',
        categoria: 'COADYUVANTE',
      );

      final compras = ComprasRepository(db);
      final supId = await compras.createSupplier(name: 'Agro');
      final n1 = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supId,
          number: 'NV-100',
          date: '2026-05-02',
          declaredCents: 1000000,
          lines: [
            PurchaseLineDraft(
              productId: prodA,
              quantity: 1000000, // 100 L @ 100 Bs
              unitPriceOriginal: 1000000,
            ),
            PurchaseLineDraft(
              productId: prodB,
              quantity: 500000, // 50 L @ 20 Bs
              unitPriceOriginal: 200000,
            ),
          ],
        ),
      );
      final n2 = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supId,
          number: 'NV-200',
          date: '2026-05-03',
          declaredCents: 900000,
          lines: [
            PurchaseLineDraft(
              productId: prodA,
              quantity: 1000000, // 100 L @ 90 Bs
              unitPriceOriginal: 900000,
            ),
          ],
        ),
      );

      final n1ItemA = await (db.select(db.notaCompraItems)
            ..where(
              (t) =>
                  t.notaCompraId.equals(n1.noteId) & t.productoId.equals(prodA),
            ))
          .getSingle();
      final n2ItemA = await (db.select(db.notaCompraItems)
            ..where(
              (t) =>
                  t.notaCompraId.equals(n2.noteId) & t.productoId.equals(prodA),
            ))
          .getSingle();
      final lot1 = await (db.select(db.lotesStock)
            ..where((t) => t.notaCompraItemId.equals(n1ItemA.id)))
          .getSingle();
      final lot2 = await (db.select(db.lotesStock)
            ..where((t) => t.notaCompraItemId.equals(n2ItemA.id)))
          .getSingle();

      final appsRepo = AplicacionesRepository(db);
      final sourceAppId = await appsRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plot1,
          stageOrder: 3,
          stageName: '1.º Fung.',
          area: 1000,
          date: '2026-05-10',
          notes: 'Nota vieja',
          items: [
            ApplicationItemDraft(
              productId: prodA,
              mode: ApplicationCalculationModes.dosisHa,
              value: 1000000, // 1 L/ha -> 10 L (lot1: 90 L left)
            ),
          ],
        ),
      );

      // Same stage + source plot rejected
      await expectLater(
        () => appsRepo.clone(
          sourceApplicationId: sourceAppId,
          targetPlotIds: [plot1],
        ),
        throwsA(isA<ApplicationCloneValidationException>()),
      );

      // Multi-plot + manual allocations rejected
      await expectLater(
        () => appsRepo.clone(
          sourceApplicationId: sourceAppId,
          targetPlotIds: [plot1, plot2],
          targetStageOrder: 4,
          targetStageName: '2.º Fung.',
          customItems: [
            ApplicationItemDraft(
              productId: prodA,
              mode: ApplicationCalculationModes.cantidadFija,
              value: 100000,
              manualAllocations: [
                ManualLotAllocation(lotId: lot1.id, quantityScale4: 50000),
                ManualLotAllocation(lotId: lot2.id, quantityScale4: 50000),
              ],
            ),
          ],
        ),
        throwsA(isA<ApplicationCloneValidationException>()),
      );

      // Cross-stage clone onto source plot with edited dose, added product, override notes, and manual 2-lot split!
      final clonedIds = await appsRepo.clone(
        sourceApplicationId: sourceAppId,
        targetPlotIds: [plot1],
        targetStageOrder: 4,
        targetStageName: '2.º Fung.',
        fechaAplicacion: '2026-05-25',
        notes: 'Segunda pasada con coadyuvante',
        overrideNotes: true,
        customItems: [
          ApplicationItemDraft(
            productId: prodA,
            mode: ApplicationCalculationModes.dosisHa,
            value: 2000000, // 2 L/ha * 10 ha = 20 L (8 from lot1 + 12 from lot2)
            manualAllocations: [
              ManualLotAllocation(lotId: lot1.id, quantityScale4: 80000),
              ManualLotAllocation(lotId: lot2.id, quantityScale4: 120000),
            ],
          ),
          ApplicationItemDraft(
            productId: prodB,
            mode: ApplicationCalculationModes.cantidadFija,
            value: 30000, // 3 L fixed
          ),
        ],
      );
      expect(clonedIds, hasLength(1));

      final detail = await appsRepo.watchDetail(clonedIds.single).first;
      expect(detail, isNotNull);
      expect(detail!.summary.stageOrder, 4);
      expect(detail.summary.stageName, '2.º Fung.');
      expect(detail.summary.notes, 'Segunda pasada con coadyuvante');
      expect(detail.items, hasLength(2));

      final clonedA = detail.items.singleWhere((i) => i.productId == prodA);
      // 8 * 100 + 12 * 90 = 800 + 1080 = 1880.00 Bs (188000 cents)
      expect(clonedA.netCents, 188000);
      expect(clonedA.consumptions, hasLength(2));

      final lot1After = await (db.select(db.lotesStock)
            ..where((t) => t.id.equals(lot1.id)))
          .getSingle();
      final lot2After = await (db.select(db.lotesStock)
            ..where((t) => t.id.equals(lot2.id)))
          .getSingle();
      expect(lot1After.cantidadDisponible, 820000); // 100 - 10 - 8
      expect(lot2After.cantidadDisponible, 880000); // 100 - 12
    },
  );

  testWidgets(
    '3. 360x800 CloneApplicationSheet edits dose, adds product, switches stage, uses Seleccionar pendientes, shows live stock & Ya aplicado',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      late ApplicationDetail sourceDetail;
      late String prodA;
      late String prodB;

      try {
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          final campId = await campRepo.createCampana(
            nombre: 'Invierno Clone UI',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final p1 = await campRepo.createProductor(nombre: 'Ana');
          final p2 = await campRepo.createProductor(nombre: 'Beto');
          final p3 = await campRepo.createProductor(nombre: 'Carlos');
          final plot1 = await campRepo.createLote(
            campanaId: campId,
            productorId: p1,
            nombreLote: 'Uno',
            hectareasScale2: 1000, // 10 ha
          );
          final plot2 = await campRepo.createLote(
            campanaId: campId,
            productorId: p2,
            nombreLote: 'Dos',
            hectareasScale2: 1500, // 15 ha
          );
          await campRepo.createLote(
            campanaId: campId,
            productorId: p3,
            nombreLote: 'Tres',
            hectareasScale2: 2000, // 20 ha
          );

          final cat = CatalogoRepository(db);
          prodA = await cat.createProducto(
            nombreCanonico: 'Glifosato',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          prodB = await cat.createProducto(
            nombreCanonico: 'Aceite',
            unidad: 'L',
            categoria: 'COADYUVANTE',
          );
          final compras = ComprasRepository(db);
          final supId = await compras.createSupplier(name: 'Sup');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: 'NV-C1',
              date: '2026-05-02',
              declaredCents: 1000000,
              lines: [
                PurchaseLineDraft(
                  productId: prodA,
                  quantity: 1200000, // 120 L
                  unitPriceOriginal: 800000,
                ),
                PurchaseLineDraft(
                  productId: prodB,
                  quantity: 500000, // 50 L
                  unitPriceOriginal: 200000,
                ),
              ],
            ),
          );

          final appsRepo = AplicacionesRepository(db);
          final app1Id = await appsRepo.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plot1,
              stageOrder: 3,
              stageName: '1.º Fung.',
              area: 1000,
              date: '2026-05-05',
              items: [
                ApplicationItemDraft(
                  productId: prodA,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000,
                ),
              ],
            ),
          );
          // Already applied in 2.º Fung. on plot2
          await appsRepo.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plot2,
              stageOrder: 4,
              stageName: '2.º Fung.',
              area: 1500,
              date: '2026-05-08',
              items: [
                ApplicationItemDraft(
                  productId: prodA,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000,
                ),
              ],
            ),
          );
          sourceDetail = (await appsRepo.watchDetail(app1Id).first)!;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: FilledButton(
                      onPressed: () => showCloneApplicationSheet(
                        ctx,
                        detail: sourceDetail,
                      ),
                      child: const Text('Abrir clonador'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir clonador'));
        await tester.pumpAndSettle();
        expect(find.byType(CloneApplicationSheet), findsOneWidget);

        // Switch Etapa destino -> 4. 2.º Fung.
        await tester.tap(
          find.widgetWithText(DropdownButtonFormField<String>, 'Etapa destino *'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('4. 2.º Fung.').last);
        await tester.pumpAndSettle();

        final sheetScroll = find
            .descendant(
              of: find.byType(CloneApplicationSheet),
              matching: find.byType(Scrollable),
            )
            .first;

        // Edit inherited dose from 1 to 2 L/ha by tapping compact card.
        final glyphoCard = find.text('Glifosato (L)');
        await tester.scrollUntilVisible(
          glyphoCard,
          120,
          scrollable: sheetScroll,
        );
        await tester.tap(glyphoCard);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '2',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Add product Aceite via ApplicationItemEditorSheet.
        await tester.scrollUntilVisible(
          find.text('Agregar producto'),
          120,
          scrollable: sheetScroll,
        );
        await tester.tap(find.text('Agregar producto'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Aceite (L)').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '0.5',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Tap Seleccionar pendientes (should select Uno & Tres, skipping Dos which has Ya aplicado)
        await tester.scrollUntilVisible(
          find.text('Seleccionar pendientes'),
          150,
          scrollable: sheetScroll,
        );
        expect(find.text('Ya aplicado'), findsOneWidget);
        await tester.tap(find.text('Seleccionar pendientes'));
        await tester.pumpAndSettle();

        // Verify live stock preview for 30 ha total (Uno 10 + Tres 20) -> 60 L Glifosato (Disp: 95 L)
        await tester.scrollUntilVisible(
          find.text('Glifosato: 60 L'),
          200,
          scrollable: sheetScroll,
        );
        expect(find.text('Glifosato: 60 L'), findsOneWidget);
        expect(find.text('Disp: 95 L'), findsOneWidget);
        expect(find.text('Aceite: 15 L'), findsOneWidget);
        expect(find.text('Disp: 50 L'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (2)'));
        await tester.pumpAndSettle();
        expect(find.byType(CloneApplicationSheet), findsNothing);

        await tester.runAsync(() async {
          final apps = await db.select(db.aplicaciones).get();
          final stage2Apps = apps
              .where((a) => a.nombreEtapa == '2.º Fung.')
              .toList();
          // Beto (pre-existing) + Ana (source plot!) + Carlos = 3 apps in 2.º Fung.
          expect(stage2Apps, hasLength(3));
          final items = await db.select(db.aplicacionItems).get();
          expect(
            items.where((i) => i.productoId == prodB),
            hasLength(2),
          );
        });
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    '4. LotAllocationPickerSheet reveals hidden common prepaid via switch, shows foreign blocked lot read-only, and syncs allowCommonPrepaid',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      late String campId;
      late String plotAna;

      try {
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          campId = await campRepo.createCampana(
            nombre: 'Invierno Prepagado UI',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final ana = await campRepo.createProductor(nombre: 'Ana');
          final beto = await campRepo.createProductor(nombre: 'Beto');
          plotAna = await campRepo.createLote(
            campanaId: campId,
            productorId: ana,
            nombreLote: 'Lote Ana',
            hectareasScale2: 1000,
          );
          final prodId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Paraquat',
            unidad: 'L',
            categoria: 'SECANTE',
          );
          final inv = InventarioRepository(db);
          // Common prepaid (20 L)
          await inv.createInitialBalance(
            campaignId: campId,
            productId: prodId,
            quantity: 200000,
            unitCost: 500000,
            date: '2026-04-20',
          );
          // Foreign prepaid owned by Beto (15 L)
          await inv.createInitialBalance(
            campaignId: campId,
            productId: prodId,
            quantity: 150000,
            unitCost: 500000,
            date: '2026-04-21',
            ownerProducerId: beto,
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: FilledButton(
                      onPressed: () => showApplicationForm(
                        ctx,
                        campId,
                        initialPlotId: plotAna,
                      ),
                      child: const Text('Abrir app'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir app'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Superficie (ha) *'),
          '10',
        );
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar insumo');
        await tester.ensureVisible(addItemBtn);
        await tester.pumpAndSettle();
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paraquat (L)').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '1',
        );
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Elegir notas / lotes'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Elegir notas / lotes'));
        await tester.pumpAndSettle();

        expect(find.byType(LotAllocationPickerSheet), findsOneWidget);
        expect(
          find.text('Incluir saldo inicial prepagado común'),
          findsOneWidget,
        );
        expect(
          find.text('Bloqueado: pertenece a Beto'),
          findsOneWidget,
        );

        // Toggle common prepaid ON inside the picker sheet
        await tester.tap(find.text('Incluir saldo inicial prepagado común'));
        await tester.pumpAndSettle();
        expect(find.text('Usar máx'), findsOneWidget);

        await tester.tap(find.text('Usar máx'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Confirmar reparto'));
        await tester.pumpAndSettle();

        // Switch in ApplicationItemEditorSheet must now be synced ON!
        final formSwitch = tester.widget<SwitchListTile>(
          find.byType(SwitchListTile).first,
        );
        expect(formSwitch.value, isTrue);

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        // Compact card shows Prepagado común & Manual (1 lote) badges!
        expect(find.text('Prepagado común'), findsOneWidget);
        expect(find.text('Manual (1 lote)'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        expect(find.byType(ApplicationFormSheet), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.runAsync(() async {
          final consumptions = await db.select(db.aplicacionItemConsumos).get();
          expect(consumptions, hasLength(1));
          expect(consumptions.single.cantidadConsumida, 100000);
          expect(consumptions.single.esPrepagado, 1);
          expect(consumptions.single.costoNetoCobrarBs, 0);
        });
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );
}
