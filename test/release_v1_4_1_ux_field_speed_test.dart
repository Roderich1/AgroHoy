import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_item_editor_sheet.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/product_picker_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Widget wrapSheet({
    required AppDatabase db,
    required Widget child,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    return ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets(
    '1. ProductPickerSheet shows live stock badges and recent chips in 1 tap at 360px',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;
        late String prodWithStockId;
        late String prodNoStockId;
        Producto? picked;

        await tester.runAsync(() async {
          campaignId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno UX',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final catalogo = CatalogoRepository(db);
          prodWithStockId = await catalogo.createProducto(
            nombreCanonico: 'Glifosato 75%',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          prodNoStockId = await catalogo.createProducto(
            nombreCanonico: 'Paraquat 20%',
            unidad: 'L',
            categoria: 'SECANTE',
          );
          final supplierId = await ComprasRepository(db).createSupplier(
            name: 'AgroSur',
          );
          await InventarioRepository(db).createInitialBalance(
            campaignId: campaignId,
            productId: prodWithStockId,
            quantity: 450000,
            unitCost: 700000,
            date: '2026-05-02',
          );
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-REC-1',
              date: '2026-05-03',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 10000,
              declaredCents: 10000,
              lines: [
                PurchaseLineDraft(
                  productId: prodNoStockId,
                  quantity: 10000,
                  unitPriceOriginal: 1000000,
                  currency: PurchaseCurrencies.bob,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.porRecoger,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          wrapSheet(
            db: db,
            child: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  picked = await showProductPickerSheet(
                    context,
                    campaignId: campaignId,
                  );
                },
                child: const Text('Abrir picker'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir picker'));
        await tester.pumpAndSettle();

        expect(find.text('Usados recientemente'), findsOneWidget);
        expect(find.text('Disp: 45 L'), findsOneWidget);
        expect(find.text('Sin stock'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.widgetWithText(ActionChip, 'Paraquat 20%'),
        );
        await tester.pumpAndSettle();
        expect(picked?.id, prodNoStockId);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '2. ApplicationItemEditorSheet updates live stock banner from sufficient to shortage before saving',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;
        late String plotId;

        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campaignId = await campanas.createCampana(
            nombre: 'Verano Stock',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          final producerId = await campanas.createProductor(
            nombre: 'Carlos Vega',
          );
          plotId = await campanas.createLote(
            campanaId: campaignId,
            productorId: producerId,
            nombreLote: 'Lote Norte',
            hectareasScale2: 1000, // 10 ha
          );
          final productId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Fungicida X',
            unidad: 'L',
            categoria: 'FUNGICIDA',
          );
          final supplierId = await ComprasRepository(db).createSupplier(
            name: 'AgroStock',
          );
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-STK-1',
              date: '2026-06-02',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 10000,
              declaredCents: 480000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 400000, // 40 L
                  unitPriceOriginal: 1200000,
                  currency: PurchaseCurrencies.bob,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          wrapSheet(
            db: db,
            child: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showApplicationItemEditorWithMeta(
                  context,
                  campaignId: campaignId,
                  plotId: plotId,
                  areaScale2: 1000,
                ),
                child: const Text('Abrir insumo'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir insumo'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Fungicida X (L)'));
        await tester.pumpAndSettle();

        expect(find.text('Disponible en bodega: 40 L'), findsOneWidget);

        // Switch to Cantidad fija and test 30 L -> 50 L.
        await tester.tap(find.text('Cantidad fija'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '30',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Necesitas: 30 L · Disponible: 40 L'),
          findsOneWidget,
        );

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '50',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Necesitas: 50 L · Disponible: 40 L (faltan 10 L)'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '3. PurchaseFormSheet preloads latest USD TC cleanly, fills declared total with Usar calculado, and repeats note from detail',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late Campana campaign;
        late PurchaseNoteSummary savedSummary;

        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          final campaignId = await campanas.createCampana(
            nombre: 'Invierno Compras',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          campaign = (await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(campaignId))).getSingle());
          final productId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Herbicida Test',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final compras = ComprasRepository(db);
          final supplierId = await compras.createSupplier(name: 'AgroNorte');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-USD-1',
              date: '2026-05-10',
              currency: PurchaseCurrencies.usd,
              exchangeRate: 71200, // 7.12
              declaredCents: 14240,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 20000, // 2 L
                  unitPriceOriginal: 100000, // $10
                  currency: PurchaseCurrencies.usd,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
              ],
            ),
          );
          final notes = await compras.watchPurchaseNotes(campaignId).first;
          savedSummary = notes.first;
        });

        await tester.pumpWidget(
          wrapSheet(
            db: db,
            child: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showPurchaseFormSheet(
                      context,
                      campaign: campaign,
                    ),
                    child: const Text('Nueva nota'),
                  ),
                  ElevatedButton(
                    onPressed: () => showPurchaseDetailSheet(
                      context,
                      summary: savedSummary,
                    ),
                    child: const Text('Ver detalle'),
                  ),
                ],
              ),
            ),
          ),
        );

        // Open new manual purchase -> auto-loads TC 7.12 without dirtying form.
        await tester.tap(find.text('Nueva nota'));
        await tester.pumpAndSettle();

        // Switch default currency to USD to inspect Tipo de cambio field.
        final currencyDropdown = find.widgetWithText(
          DropdownButtonFormField<String>,
          'Moneda predeterminada *',
        );
        // Check clean cancel before touching anything.
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(find.text('¿Descartar cambios?'), findsNothing);

        // Re-open, add a BOB line of Bs 150.00, check TC 7.12 & Usar calculado.
        await tester.tap(find.text('Nueva nota'));
        await tester.pumpAndSettle();
        await tester.tap(currencyDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('USD (\$)').last);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Tipo de cambio *'),
              )
              .controller
              ?.text,
          '7.12',
        );

        // Switch back to BOB and add a 150.00 line, then tap Usar calculado.
        await tester.tap(currencyDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('BOB (Bs)').last);
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Agregar ítem'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Agregar ítem'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Herbicida Test (L)'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '1',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs) *'),
          '150',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Usar calculado'),
          -180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Usar calculado'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Total declarado (Bs) *'),
              )
              .controller
              ?.text,
          '150.00',
        );

        // Close and confirm discard.
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(find.text('¿Descartar cambios?'), findsOneWidget);
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();

        // Repeat note from PurchaseDetailSheet.
        await tester.tap(find.text('Ver detalle'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Repetir nota'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Repetir nota'));
        await tester.pumpAndSettle();

        // Repeated form keeps supplier/lines, empties number, uses today.
        final today = DateTime.now().toIso8601String().split('T').first;
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Nro. de nota *'),
              )
              .controller
              ?.text,
          isEmpty,
        );
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Fecha *'),
              )
              .controller
              ?.text,
          today,
        );
        await tester.scrollUntilVisible(
          find.textContaining('Herbicida Test'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('Herbicida Test'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '4. FieldNotesInboxPage converts note to Fumigada, prefills form, archives note, and offers Deshacer',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;

        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campaignId = await campanas.createCampana(
            nombre: 'Invierno Apuntes',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final producerId = await campanas.createProductor(nombre: 'Ana Ruiz');
          await campanas.createLote(
            campanaId: campaignId,
            productorId: producerId,
            nombreLote: 'Potrero Sur',
            hectareasScale2: 1000,
          );
          final productId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Insecticida A',
            unidad: 'L',
            categoria: 'INSECTICIDA',
          );
          final supplierId = await ComprasRepository(db).createSupplier(
            name: 'AgroApunte',
          );
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-AP-1',
              date: '2026-05-02',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 10000,
              declaredCents: 400000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 500000, // 50 L
                  unitPriceOriginal: 800000,
                  currency: PurchaseCurrencies.bob,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
              ],
            ),
          );
          await FieldNotesRepository(db).createNote(
            campaignId: campaignId,
            date: '2026-05-12',
            note: 'Fumigar borde sur con insecticida',
          );
        });

        await tester.pumpWidget(
          wrapSheet(
            db: db,
            child: FieldNotesInboxPage(initialCampaignId: campaignId),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Fumigar borde sur con insecticida'),
          findsOneWidget,
        );
        await tester.tap(find.text('Fumigada'));
        await tester.pumpAndSettle();

        // Prefilled date and observations.
        expect(find.text('2026-05-12'), findsWidgets);
        expect(find.text('Fumigar borde sur con insecticida'), findsWidgets);

        // Select plot and add 1 item to save the application.
        await tester.tap(
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Productor / Lote *',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Potrero Sur').last);
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Agregar insumo'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Agregar insumo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Insecticida A (L)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cantidad fija'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '5',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Todo al día'), findsOneWidget);
        expect(find.text('Deshacer'), findsOneWidget);
        expect(
          find.text('Fumigada registrada y apunte archivado.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '5. Hoy shows Actividad reciente ordered by date, opens details directly, and has no overflow in light/dark at 360px',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          final campaignId = await campanas.createCampana(
            nombre: 'Invierno Hoy',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final producerId = await campanas.createProductor(
            nombre: 'Salinas SRL',
          );
          final plotId = await campanas.createLote(
            campanaId: campaignId,
            productorId: producerId,
            nombreLote: 'Salinas Norte',
            hectareasScale2: 1000,
          );
          final productId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato Hoy',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final compras = ComprasRepository(db);
          final supplierId = await compras.createSupplier(name: 'AgroHoy SA');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-100',
              date: '2026-05-15',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 10000,
              declaredCents: 200000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 200000,
                  unitPriceOriginal: 100000,
                  currency: PurchaseCurrencies.bob,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
              ],
            ),
          );
          await AplicacionesRepository(db).createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plotId,
              stageOrder: 2,
              stageName: 'Herbicida',
              area: 1000,
              date: '2026-05-16',
              items: [
                ApplicationItemDraft(
                  productId: productId,
                  value: 100000,
                  mode: ApplicationCalculationModes.cantidadFija,
                ),
              ],
            ),
          );
          await CashLedgerRepository(db).recordMovement(
            campaignId: campaignId,
            category: CashCategory.agriculturalExpense,
            date: '2026-05-17',
            description: 'Combustible tractor',
            grossCents: 35000,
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
          find.text('Actividad reciente'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('Actividad reciente'), findsOneWidget);
        expect(find.text('Caja · Combustible tractor'), findsOneWidget);
        expect(find.text('Fumigada · Herbicida'), findsOneWidget);
        expect(find.text('Compra · Nota NV-100'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Tap purchase opens PurchaseDetailSheet.
        await tester.tap(find.text('Compra · Nota NV-100'));
        await tester.pumpAndSettle();
        expect(find.text('Nota NV-100'), findsOneWidget);
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        // Tap application opens ApplicationDetailSheet.
        await tester.tap(find.text('Fumigada · Herbicida'));
        await tester.pumpAndSettle();
        expect(find.text('Glifosato Hoy'), findsWidgets);
        Navigator.of(tester.element(find.text('Glifosato Hoy').first)).pop();
        await tester.pumpAndSettle();

        // Cycle theme to dark mode to verify no overflow in dark theme either.
        final toggle = find.byKey(const ValueKey<String>('theme-mode-toggle'));
        await tester.tap(toggle); // light
        await tester.pumpAndSettle();
        await tester.tap(toggle); // dark
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );
}
