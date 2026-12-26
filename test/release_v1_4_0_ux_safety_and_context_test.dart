import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/database_error_mapper.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Finder navTooltip(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  testWidgets(
    '1. selectedCampaignIdProvider keeps active campaign synced across Hoy, Compras, Aplicaciones, and Bodega',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          await campanas.createCampana(
            nombre: 'Campaña A',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          await campanas.createCampana(
            nombre: 'Campaña B',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text('Campaña A')),
          findsOneWidget,
        );

        // Switch to Campaña B from Hoy.
        await tester.tap(
          find.descendant(of: find.byType(AppBar), matching: find.text('Campaña A')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Campaña B').last);
        await tester.pumpAndSettle();

        // Compras, Aplicaciones, and Bodega must all reflect Campaña B.
        for (final tab in const ['Compras', 'Aplicaciones', 'Bodega']) {
          await tester.tap(navTooltip(tab));
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.text('Campaña B'),
            ),
            findsOneWidget,
            reason: '$tab should display synced Campaña B',
          );
        }

        // Switch back to Campaña A from Bodega and verify Hoy updates.
        await tester.tap(
          find.descendant(of: find.byType(AppBar), matching: find.text('Campaña B')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Campaña A').last);
        await tester.pumpAndSettle();

        await tester.tap(navTooltip('Inicio'));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Campaña A'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '2. DirtyFormGuard closes clean PurchaseFormSheet instantly and guards dirty edits on Cancelar & back pop',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late Campana campaign;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          final campId = await campanas.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          campaign = (await db.select(db.campanas).get())
              .singleWhere((c) => c.id == campId);
          await ComprasRepository(db).createSupplier(name: 'AgroSur');
          await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: FilledButton(
                      onPressed: () => showPurchaseFormSheet(
                        context,
                        campaign: campaign,
                      ),
                      child: const Text('Abrir compra'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // A) Clean sheet closes immediately on Cancelar.
        await tester.tap(find.text('Abrir compra'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(find.text('¿Descartar cambios?'), findsNothing);
        expect(find.byType(PurchaseFormSheet), findsNothing);

        // B) Dirty sheet guards Cancelar and back/maybePop.
        await tester.tap(find.text('Abrir compra'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nro. de nota *'),
          'NV-777',
        );
        await tester.pumpAndSettle();

        // Back gesture (maybePop) triggers confirmation dialog.
        final navigator = Navigator.of(
          tester.element(find.byType(PurchaseFormSheet)),
        );
        navigator.maybePop();
        await tester.pumpAndSettle();
        expect(find.text('¿Descartar cambios?'), findsOneWidget);

        // Seguir editando keeps form open and preserves typed data.
        await tester.tap(find.text('Seguir editando'));
        await tester.pumpAndSettle();
        expect(find.byType(PurchaseFormSheet), findsOneWidget);
        expect(find.text('NV-777'), findsOneWidget);

        // Cancelar triggers confirmation; Descartar closes sheet.
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(find.text('¿Descartar cambios?'), findsOneWidget);
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();
        expect(find.byType(PurchaseFormSheet), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '3. FieldNotesInboxPage offers Deshacer SnackBar restoring discarded note to PENDIENTE',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          await FieldNotesRepository(db).createNote(
            campaignId: campId,
            date: '2026-05-02',
            note: 'Revisar factura diésel',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: FieldNotesInboxPage(initialCampaignId: campId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Revisar factura diésel'), findsOneWidget);
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();

        expect(find.text('Revisar factura diésel'), findsNothing);
        expect(find.text('Deshacer'), findsOneWidget);

        await tester.tap(find.text('Deshacer'));
        await tester.pumpAndSettle();

        expect(find.text('Revisar factura diésel'), findsOneWidget);
        expect(find.text('Apunte restaurado.'), findsOneWidget);
        final rows = await tester.runAsync(
          () => db.select(db.apuntesCampo).get(),
        );
        expect(rows!.single.estado, FieldNoteStates.pendiente);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '4. Hoy displays PENDIENTE_FACTURA shortage alert and navigates straight to Bodega Stock',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          final campId = await campanas.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await campanas.createProductor(nombre: 'Ana');
          final plotId = await campanas.createLote(
            campanaId: campId,
            productorId: prodId,
            nombreLote: 'Lote Norte',
            hectareasScale2: 1000,
          );
          final productId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Fipronil Pendiente',
            unidad: 'kg',
            categoria: 'INSECTICIDA',
          );
          await AplicacionesRepository(db).createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plotId,
              stageOrder: 1,
              stageName: 'Insecticida',
              area: 1000,
              date: '2026-05-03',
              items: [
                ApplicationItemDraft(
                  productId: productId,
                  value: 20000, // 2 kg without stock
                  shortagePolicy: StockShortagePolicy.pendingInvoice,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('1 producto sin factura'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('1 producto sin factura'), findsOneWidget);

        await tester.tap(find.text('1 producto sin factura'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: find.byType(AppBar), matching: find.text('Bodega')),
          findsOneWidget,
        );
        expect(find.text('Fipronil Pendiente'), findsOneWidget);
        expect(find.text('Pendiente factura: 2 kg'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  test(
    '5. mapDatabaseErrorMessage produces clean Spanish messages without raw technical prefixes',
    () {
      final insufficient = InsufficientStockException(
        productId: 'prod-1',
        requestedQuantity: 10000,
        availableQuantity: 0,
        missingQuantity: 10000,
      );
      expect(
        mapDatabaseErrorMessage(insufficient),
        'Stock insuficiente en bodega para completar la operación.',
      );
      expect(
        mapDatabaseErrorMessage(
          const StockAllocationValidationException('Application not found'),
        ),
        'No se encontró la aplicación seleccionada.',
      );
      expect(
        mapDatabaseErrorMessage(
          const ApplicationCloneValidationException(
            'Quantity must be greater than zero',
          ),
        ),
        'La cantidad debe ser mayor que cero y estar dentro del rango permitido.',
      );
      expect(
        mapDatabaseErrorMessage(const FormatException('bad number')),
        'Formato de dato inválido. Revisa los números o fechas ingresados.',
      );
      expect(
        mapDatabaseErrorMessage(RangeError('overflow')),
        'Uno de los valores ingresados supera el límite permitido.',
      );
      expect(
        mapDatabaseErrorMessage(StateError('Closed campaign')),
        'La campaña está cerrada y no admite modificaciones.',
      );
      final generic = mapDatabaseErrorMessage(
        Exception('internal raw sqlite stack trace'),
      );
      expect(
        generic,
        'No se pudo completar la operación. Verifica los datos e intenta nuevamente.',
      );
      expect(generic, isNot(contains('Exception:')));
      expect(generic, isNot(contains('StateError:')));
      expect(generic, isNot(contains('internal raw')));
    },
  );
}
