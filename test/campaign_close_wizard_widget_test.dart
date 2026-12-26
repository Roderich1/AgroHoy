import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/conciliacion/presentation/campaign_close_wizard_sheet.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Future<void> scrollAndTap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enterTextAndUnfocus(
    WidgetTester tester,
    Finder finder,
    String text,
  ) async {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.enterText(finder, text);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  }

  Future<void> pumpAgroHoyAt360(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = narrowSize;
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const AgroHoyApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeAppAndDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  testWidgets(
    'closes campaign via 4-step wizard at 360px with 1-tap common lot confirmation and switches Home to next campaign',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        late String prodShortageId;
        late String prodSurplusId;
        late String prodMatchedId;

        await tester.runAsync(() async {
          final campanasRepo = CampanasRepository(db);
          final catalogoRepo = CatalogoRepository(db);
          final inventarioRepo = InventarioRepository(db);
          final conciliacionRepo = ConciliacionRepository(db);

          campId = await campanasRepo.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final producerId = await campanasRepo.createProductor(
            nombre: 'Carlos Mendoza',
          );
          await campanasRepo.createLote(
            campanaId: campId,
            productorId: producerId,
            nombreLote: 'Principal',
            hectareasScale2: 4400,
          );

          prodMatchedId = await catalogoRepo.createProducto(
            nombreCanonico: 'Atrazina 500 SC',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          prodShortageId = await catalogoRepo.createProducto(
            nombreCanonico: 'Coadyuvante Pro',
            unidad: 'L',
            categoria: 'COADYUVANTE',
          );
          prodSurplusId = await catalogoRepo.createProducto(
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );

          await inventarioRepo.createInitialBalance(
            campaignId: campId,
            productId: prodMatchedId,
            quantity: 100000, // 10 L
            unitCost: 500000, // Bs 50
            date: '2026-05-02',
          );
          await inventarioRepo.createInitialBalance(
            campaignId: campId,
            productId: prodShortageId,
            quantity: 100000, // 10 L single common lot
            unitCost: 600000, // Bs 60
            date: '2026-05-02',
          );
          await inventarioRepo.createInitialBalance(
            campaignId: campId,
            productId: prodSurplusId,
            quantity: 100000, // 10 L single common lot
            unitCost: 800000, // Bs 80
            date: '2026-05-02',
          );

          // Leave prodSurplusId uncounted first to verify blocker in step 1.
          await conciliacionRepo.recordPhysicalCount(
            campaignId: campId,
            productId: prodMatchedId,
            date: '2026-08-30',
            physicalQuantity: 100000,
            referenceUnitCost: 500000,
          );
          await conciliacionRepo.recordPhysicalCount(
            campaignId: campId,
            productId: prodShortageId,
            date: '2026-08-30',
            physicalQuantity: 80000, // -2 L shortage
            referenceUnitCost: 600000,
          );
        });

        await pumpAgroHoyAt360(tester, db);
        expect(find.byType(CuadreHomePage), findsOneWidget);
        await scrollAndTap(tester, find.text('Cierre y conteos físicos'));

        await scrollAndTap(
          tester,
          find.text('Cerrar campaña y abrir siguiente'),
        );
        expect(find.textContaining('sin contar'), findsWidgets);

        // Close wizard, record final count, and reopen.
        await scrollAndTap(tester, find.text('Cancelar'));

        await tester.runAsync(() async {
          await ConciliacionRepository(db).recordPhysicalCount(
            campaignId: campId,
            productId: prodSurplusId,
            date: '2026-08-30',
            physicalQuantity: 120000, // +2 L surplus
            referenceUnitCost: 850000, // Bs 85
          );
        });
        await tester.pumpAndSettle();

        await scrollAndTap(
          tester,
          find.text('Cerrar campaña y abrir siguiente'),
        );

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextField, 'Fecha de cierre *'),
          '2026-08-31',
        );
        await scrollAndTap(tester, find.text('Siguiente'));

        // Step 2: 2 deviation products, both single common lot pre-filled.
        expect(
          find.text('Paso 2 · Asignación manual de desvíos'),
          findsOneWidget,
        );
        final wizardScroll = find
            .descendant(
              of: find.byType(CampaignCloseWizardSheet),
              matching: find.byType(Scrollable),
            )
            .first;

        expect(
          find.textContaining('Lote común único pre-rellenado'),
          findsOneWidget,
        );
        await scrollAndTap(tester, find.text('Confirmar ajuste').first);

        await tester.scrollUntilVisible(
          find.descendant(
            of: find.byType(CampaignCloseWizardSheet),
            matching: find.text('Glifosato 480 SL'),
          ),
          180,
          scrollable: wizardScroll,
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Confirmar ajuste'),
          180,
          scrollable: wizardScroll,
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Lote común único pre-rellenado'),
          findsWidgets,
        );
        await scrollAndTap(tester, find.text('Confirmar ajuste').first);

        await scrollAndTap(tester, find.text('Siguiente'));

        // Step 3: create next campaign.
        expect(find.text('Paso 3 · Campaña siguiente'), findsOneWidget);
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Nombre nueva campaña *'),
          'Verano 2026/2027',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Fecha de inicio *'),
          '2026-09-01',
        );
        await scrollAndTap(tester, find.text('Siguiente'));

        // Step 4: summary & confirm.
        expect(
          find.text('Paso 4 · Resumen del traspaso y confirmación'),
          findsOneWidget,
        );
        expect(find.text('Arrastrar saldo de caja común'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Total prepagado arrastrado: Bs 1950.00'),
          210,
          scrollable: find
              .byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              )
              .last,
        );
        expect(
          find.text('Total prepagado arrastrado: Bs 1950.00'),
          findsOneWidget,
        );

        await scrollAndTap(tester, find.text('Confirmar cierre y traspaso'));

        // Home switched to the new campaign (`Verano 2026/2027`) and old is closed.
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Verano 2026/2027'),
          ),
          findsOneWidget,
        );

        final campaigns = await tester.runAsync(
          () => db.select(db.campanas).get(),
        );
        expect(campaigns, hasLength(2));
        final closed = campaigns!.firstWhere((c) => c.id == campId);
        expect(closed.estado, CampanaEstados.cerrada);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
