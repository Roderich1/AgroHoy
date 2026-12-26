import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/photo_viewer_dialog.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/data/producer_notebook_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/presentation/producer_notebook_page.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/catalogo/domain/catalogo_models.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/compras_page.dart';
import 'package:agrohoy/features/compras/presentation/purchase_item_editor_sheet.dart';
import 'package:agrohoy/features/conciliacion/presentation/physical_count_sheet.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_costs_page.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/presentation/bodega_page.dart';
import 'package:agrohoy/features/inventario/presentation/initial_balance_form_sheet.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// Minimal valid 1x1 transparent PNG.
final List<int> _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeShareService extends FileShareService {
  final List<({String text, String? subject})> sharedTexts = [];

  @override
  Future<void> shareText(String text, {String? subject}) async {
    sharedTexts.add((text: text, subject: subject));
  }
}

void main() {
  const narrowSize = Size(360, 800);

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Widget wrapApp({
    required AppDatabase db,
    required Widget child,
    ThemeMode themeMode = ThemeMode.light,
    FileShareService? shareService,
  }) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        if (shareService != null)
          fileShareServiceProvider.overrideWithValue(shareService),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        home: child,
      ),
    );
  }

  testWidgets(
    '1. showPhotoViewerDialog renders InteractiveViewer and 48x48 close; FieldNotesInboxPage thumbnail opens viewer',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final tempDir = Directory.systemTemp.createTempSync('agrohoy_v150_');
      final imgFile = File('${tempDir.path}/sample.png')
        ..writeAsBytesSync(_tinyPngBytes);
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno Fotos',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          await FieldNotesRepository(db).createNote(
            campaignId: campId,
            date: '2026-06-02',
            note: 'Boleta con foto',
            estimatedAmountCents: 12000,
            photoPath: imgFile.path,
          );
        });

        // Standalone dialog check
        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showPhotoViewerDialog(
                    context,
                    filePath: imgFile.path,
                    title: 'Evidencia QA',
                  ),
                  child: const Text('Abrir visor'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir visor'));
        await tester.pumpAndSettle();

        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(find.text('Evidencia QA'), findsOneWidget);
        final closeBtn = find.byTooltip('Cerrar visor');
        expect(closeBtn, findsOneWidget);
        final closeSize = tester.getSize(closeBtn);
        expect(closeSize.width, greaterThanOrEqualTo(48));
        expect(closeSize.height, greaterThanOrEqualTo(48));
        await tester.tap(closeBtn);
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsNothing);

        // FieldNotesInboxPage thumbnail tap opens zoom viewer
        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: FieldNotesInboxPage(initialCampaignId: campId),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.zoom_in_rounded), findsOneWidget);
        await tester.tap(find.byIcon(Icons.zoom_in_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(find.text('Foto de apunte'), findsOneWidget);
        await tester.tap(find.byTooltip('Cerrar visor'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    },
  );

  testWidgets(
    '2. FieldDateChips in InitialBalanceFormSheet/PhysicalCountSheet and DirtyFormGuard in PurchaseItemEditorSheet',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        late List<ProductoWithAliases> catalog;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno Dates',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          final prodRepo = CatalogoRepository(db);
          await prodRepo.createProducto(
            nombreCanonico: 'Glifosato 75%',
            unidad: 'kg',
            categoria: 'HERBICIDA',
          );
          catalog = await prodRepo.watchCatalogo().first;
        });

        // InitialBalanceFormSheet shows FieldDateChips
        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showInitialBalanceFormSheet(
                    context,
                    campaignId: campId,
                    catalogItems: catalog,
                  ),
                  child: const Text('Abrir saldo'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir saldo'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Fecha de ingreso *'),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Fecha de ingreso *'), findsOneWidget);
        expect(find.text('Hoy'), findsOneWidget);
        expect(find.text('Ayer'), findsOneWidget);
        expect(find.text('Elegir fecha'), findsOneWidget);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Cancelar'));
        await tester.pumpAndSettle();

        // PhysicalCountSheet shows FieldDateChips
        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showPhysicalCountSheet(
                    context,
                    campaignId: campId,
                    catalogItems: catalog,
                  ),
                  child: const Text('Abrir conteo'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir conteo'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Fecha de conteo *'),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Fecha de conteo *'), findsOneWidget);
        expect(find.text('Hoy'), findsOneWidget);
        expect(find.text('Ayer'), findsOneWidget);
        expect(find.text('Elegir fecha'), findsOneWidget);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Cancelar'));
        await tester.pumpAndSettle();

        // PurchaseItemEditorSheet DirtyFormGuard
        PurchaseItemEditorResult? result;
        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    result = await showPurchaseItemEditorSheet(
                      context,
                      campaignId: campId,
                      defaultCurrency: 'BOB',
                      exchangeRateText: '6.96',
                      futureCampaigns: const [],
                      offerRecentPrice: false,
                    );
                  },
                  child: const Text('Abrir item'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir item'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad *'),
          '5',
        );
        await tester.pump();
        await tester.tap(find.widgetWithText(OutlinedButton, 'Cancelar'));
        await tester.pumpAndSettle();
        expect(find.text('¿Descartar cambios?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Descartar'));
        await tester.pumpAndSettle();
        expect(result, isNull);
        expect(find.text('Agregar ítem'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '3. Search bars, Bodega Ver movimientos, Compras Recibir todos, and ProducerNotebook preview/quick advance',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final copiedTexts = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>;
            copiedTexts.add(args['text'] as String? ?? '');
          }
          return null;
        },
      );
      final fakeShare = _FakeShareService();
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        late String anaId;
        late String prodAId;
        late String prodBId;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campId = await campanas.createCampana(
            nombre: 'Invierno Ops',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          anaId = await campanas.createProductor(nombre: 'Ana Gómez');
          final betoId = await campanas.createProductor(nombre: 'Beto Silva');
          final anaPlot = await campanas.createLote(
            campanaId: campId,
            productorId: anaId,
            nombreLote: 'Lote Ana',
            hectareasScale2: 1000,
          );
          await campanas.createLote(
            campanaId: campId,
            productorId: betoId,
            nombreLote: 'Lote Beto',
            hectareasScale2: 1000,
          );

          final catalogo = CatalogoRepository(db);
          prodAId = await catalogo.createProducto(
            nombreCanonico: 'Glifosato Alpha',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          prodBId = await catalogo.createProducto(
            nombreCanonico: 'Paraquat Beta',
            unidad: 'L',
            categoria: 'SECANTE',
          );

          final inv = InventarioRepository(db);
          await inv.createInitialBalance(
            campaignId: campId,
            productId: prodAId,
            quantity: 100000,
            unitCost: 800000,
            date: '2026-06-02',
          );
          await inv.createInitialBalance(
            campaignId: campId,
            productId: prodBId,
            quantity: 50000,
            unitCost: 600000,
            date: '2026-06-02',
          );

          // Pending pickup purchase with 2 items
          final compras = ComprasRepository(db);
          final supId = await compras.createSupplier(name: 'AgroTest');
          await compras.createPurchaseNote(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: 'N-PEND-1',
              date: '2026-06-03',
              currency: PurchaseCurrencies.bob,
              exchangeRate: 10000,
              declaredCents: 200000,
              lines: [
                PurchaseLineDraft(
                  productId: prodAId,
                  quantity: 100000,
                  unitPriceOriginal: 1000000,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.porRecoger,
                ),
                PurchaseLineDraft(
                  productId: prodBId,
                  quantity: 100000,
                  unitPriceOriginal: 1000000,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.porRecoger,
                ),
              ],
            ),
          );

          // Cash movements
          final cash = CashLedgerRepository(db);
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.industryPayment,
            date: '2026-06-04',
            description: 'Transferencia Gravetal',
            grossCents: 500000,
          );
          await cash.recordMovement(
            campaignId: campId,
            category: CashCategory.agriculturalExpense,
            date: '2026-06-05',
            description: 'Compra mangueras',
            grossCents: 50000,
          );

          // Operating costs
          final costs = OperatingCostsRepository(db);
          await costs.save(
            OperatingCostDraft(
              campaignId: campId,
              date: '2026-06-05',
              kind: OperatingCostKind.grainFreight,
              detail: 'Flete camionada norte',
              quantityScale4: 10000,
              unitPriceScale4: 3000000,
              allocationBasis: OperatingAllocationBasis.equal,
              producerIds: {anaId, betoId},
            ),
          );
          await costs.save(
            OperatingCostDraft(
              campaignId: campId,
              date: '2026-06-06',
              kind: OperatingCostKind.diesel,
              detail: 'Diesel tractor sur',
              quantityScale4: 10000,
              unitPriceScale4: 4000000,
              allocationBasis: OperatingAllocationBasis.equal,
              producerIds: {anaId, betoId},
            ),
          );

          // Sales liquidations
          await VentasRepository(db).createLiquidation(
            SaleLiquidationDraft(
              campaignId: campId,
              industry: 'Prolega',
              grain: GrainTypes.soya,
              pricePerTonneScale4: 20000000,
              printedTotalCents: 6000000,
              paymentState: SalePaymentStates.pendiente,
              items: [
                GrainDeliveryItemDraft(
                  plotId: anaPlot,
                  entryDate: '2026-06-08',
                  guideNumber: 'G-777',
                  plate: 'XYZ-123',
                  netWeightKgScale4: 300000000, // 30 TN -> 3.00 TN/ha
                  discountKgScale4: 0,
                ),
              ],
            ),
          );
        });

        // 3a. CashLedgerPage search
        await tester.pumpWidget(
          wrapApp(db: db, child: CashLedgerPage(initialCampaignId: campId)),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Buscar concepto, socio o categoría...',
          ),
          'mangueras',
        );
        await tester.pumpAndSettle();
        expect(find.text('Compra mangueras'), findsOneWidget);
        expect(find.text('Transferencia Gravetal'), findsNothing);

        // 3b. OperatingCostsPage search
        await tester.pumpWidget(
          wrapApp(db: db, child: OperatingCostsPage(initialCampaignId: campId)),
        );
        await tester.pumpAndSettle();
        final costSearchField = find.widgetWithText(
          TextField,
          'Buscar detalle, categoría, socio o comprobante...',
        );
        await tester.scrollUntilVisible(
          costSearchField,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.enterText(costSearchField, 'camionada');
        await tester.pumpAndSettle();
        expect(find.text('Flete camionada norte'), findsOneWidget);
        expect(find.text('Diesel tractor sur'), findsNothing);

        // 3c. VentasPage search by plate/guide
        await tester.pumpWidget(
          wrapApp(db: db, child: VentasPage(initialCampaignId: campId)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Liquidaciones'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Buscar industria, socio, guía o placa...',
          ),
          'XYZ-123',
        );
        await tester.pumpAndSettle();
        expect(find.text('Prolega'), findsOneWidget);

        // 3d. BodegaPage -> Ver movimientos switches to Movimientos filtered by product
        await tester.pumpWidget(
          wrapApp(db: db, child: BodegaPage(initialCampaignId: campId)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Glifosato Alpha'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(OutlinedButton, 'Ver movimientos'));
        await tester.pumpAndSettle();
        expect(find.byType(InputChip), findsWidgets);
        expect(find.text('Glifosato Alpha'), findsWidgets);

        // 3e. ComprasPage -> Por Recoger -> Recibir todos atomically
        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: ComprasPage(
              initialCampaignId: campId,
              initialTab: 'por_recoger',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('2 insumos por recoger'), findsOneWidget);
        await tester.tap(find.text('Recibir todos'));
        await tester.pumpAndSettle();
        expect(
          find.text('¿Marcar 2 insumos como recibidos hoy?'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Confirmar'));
        await tester.pumpAndSettle();
        expect(find.text('Sin insumos por recoger'), findsOneWidget);

        // Verify both items are now received in DB
        final pendingAfter = await tester.runAsync(
          () => ComprasRepository(db).watchPendingPickup(campId).first,
        );
        expect(pendingAfter, isEmpty);

        // 3f. ProducerNotebookPage WhatsApp preview + quick advance
        final summary = await tester.runAsync(
          () => ProducerNotebookRepository(
            db,
          ).loadSummary(campaignId: campId, producerId: anaId),
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('notebook-scope'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              fileShareServiceProvider.overrideWithValue(fakeShare),
              producerNotebookSummaryProvider((
                campaignId: campId,
                producerId: anaId,
              )).overrideWith((_) async => summary!),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: ProducerNotebookPage(
                producerId: anaId,
                initialCampaignId: campId,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.widgetWithText(FilledButton, 'Compartir resumen (WhatsApp)'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Vista previa para WhatsApp'), findsOneWidget);
        expect(find.text('Copiar'), findsOneWidget);
        expect(find.text('Enviar'), findsOneWidget);
        await tester.tap(find.widgetWithText(OutlinedButton, 'Copiar'));
        await tester.pumpAndSettle();
        expect(copiedTexts, hasLength(1));
        expect(copiedTexts.single, contains('3.00 TN/ha'));

        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Anotar pago / anticipo'),
        );
        await tester.pumpAndSettle();
        expect(find.text('Nuevo movimiento de caja'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(DropdownButtonFormField<String>),
            matching: find.text('Ana Gómez'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '4. VentasPage profitability renders pure-integer composition & TN/ha bars and AppTheme.heroGradient works in light and dark',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campId = await campanas.createCampana(
            nombre: 'Invierno Charts',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          final anaId = await campanas.createProductor(nombre: 'Ana Ruiz');
          final betoId = await campanas.createProductor(nombre: 'Beto Paz');
          final anaPlot = await campanas.createLote(
            campanaId: campId,
            productorId: anaId,
            nombreLote: 'Lote Ana',
            hectareasScale2: 1000, // 10 ha
          );
          final betoPlot = await campanas.createLote(
            campanaId: campId,
            productorId: betoId,
            nombreLote: 'Lote Beto',
            hectareasScale2: 1000, // 10 ha
          );

          await OperatingCostsRepository(db).save(
            OperatingCostDraft(
              campaignId: campId,
              date: '2026-06-03',
              kind: OperatingCostKind.grainFreight,
              detail: 'Flete general',
              quantityScale4: 10000,
              unitPriceScale4: 5000000,
              allocationBasis: OperatingAllocationBasis.equal,
              producerIds: {anaId, betoId},
            ),
          );

          await VentasRepository(db).createLiquidation(
            SaleLiquidationDraft(
              campaignId: campId,
              industry: 'Gravetal',
              grain: GrainTypes.soya,
              pricePerTonneScale4: 20000000,
              printedTotalCents: 10000000,
              paymentState: SalePaymentStates.pagada,
              paymentDate: '2026-06-10',
              items: [
                GrainDeliveryItemDraft(
                  plotId: anaPlot,
                  entryDate: '2026-06-09',
                  guideNumber: 'G-1',
                  netWeightKgScale4: 350000000, // 35 TN -> 3.50 TN/ha
                  discountKgScale4: 0,
                ),
                GrainDeliveryItemDraft(
                  plotId: betoPlot,
                  entryDate: '2026-06-09',
                  guideNumber: 'G-2',
                  netWeightKgScale4: 150000000, // 15 TN -> 1.50 TN/ha (low alert)
                  discountKgScale4: 0,
                ),
              ],
            ),
          );
        });

        for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
          LinearGradient? capturedGradient;
          await tester.pumpWidget(
            wrapApp(
              db: db,
              themeMode: mode,
              child: Builder(
                builder: (context) {
                  capturedGradient = AppTheme.heroGradient(context);
                  return VentasPage(
                    key: ValueKey<ThemeMode>(mode),
                    initialCampaignId: campId,
                  );
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(capturedGradient, isNotNull);
          expect(
            capturedGradient!.colors,
            mode == ThemeMode.dark
                ? const [Color(0xFF1A365D), Color(0xFF102442)]
                : const [Color(0xFF1E4E8C), Color(0xFF153866)],
          );

          await tester.tap(find.text('Rentabilidad'));
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey<String>('campaign-composition-bar')),
            findsOneWidget,
          );
          expect(find.textContaining('Costos operativos'), findsWidgets);
          expect(find.textContaining('Margen neto real'), findsWidgets);
          await tester.scrollUntilVisible(
            find.textContaining('Promedio campaña:'),
            180,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('Promedio campaña:'), findsWidgets);
          expect(tester.takeException(), isNull);
        }
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );
}
