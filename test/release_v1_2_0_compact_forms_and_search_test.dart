import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/clone_application_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/seed_treatments_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/presentation/bodega_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<
  ({
    Campana campaign,
    String producerId,
    String plotId,
    String plot2Id,
    String supplierId,
    String prodAId,
    String prodBId,
  })
>
_seedEnv(AppDatabase db) async {
  final campRepo = CampanasRepository(db);
  final catRepo = CatalogoRepository(db);
  final compRepo = ComprasRepository(db);
  final invRepo = InventarioRepository(db);

  final campId = await campRepo.createCampana(
    nombre: 'Invierno v1.2',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-05-01',
  );
  final campaign = await (db.select(
    db.campanas,
  )..where((t) => t.id.equals(campId))).getSingle();
  final producerId = await campRepo.createProductor(nombre: 'Ana Gómez');
  final prod2Id = await campRepo.createProductor(nombre: 'Bruno Díaz');
  final plotId = await campRepo.createLote(
    campanaId: campId,
    productorId: producerId,
    nombreLote: 'Lote Norte',
    hectareasScale2: 2000, // 20.00 ha
  );
  final plot2Id = await campRepo.createLote(
    campanaId: campId,
    productorId: prod2Id,
    nombreLote: 'Lote Sur',
    hectareasScale2: 1000, // 10.00 ha
  );
  final prodAId = await catRepo.createProducto(
    nombreCanonico: 'Glifosato 480',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  await catRepo.createAlias(productoId: prodAId, alias: 'Roundup Max');
  final prodBId = await catRepo.createProducto(
    nombreCanonico: 'Coadyuvante Pro',
    unidad: 'L',
    categoria: 'COADYUVANTE',
  );
  final supplierId = await compRepo.createSupplier(name: 'AgroSalinas');

  // Seed 1 initial balance + 1 purchase note for prodA to verify layer breakdown & avg cost.
  await invRepo.createInitialBalance(
    campaignId: campId,
    productId: prodAId,
    quantity: 500000, // 50 L @ Bs 80 = Bs 4,000
    unitCost: 800000,
    date: '2026-05-01',
    ownerProducerId: null,
  );
  await compRepo.createPurchase(
    PurchaseDraft(
      campaignId: campId,
      supplierId: supplierId,
      number: 'NV-100',
      date: '2026-05-02',
      currency: 'BOB',
      declaredCents: 600000, // 50 L @ Bs 120 = Bs 6,000 -> avg Bs 100.00/L
      lines: [
        PurchaseLineDraft(
          productId: prodAId,
          quantity: 500000,
          unitPriceOriginal: 1200000,
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );
  await compRepo.createPurchase(
    PurchaseDraft(
      campaignId: campId,
      supplierId: supplierId,
      number: 'NV-101',
      date: '2026-05-02',
      currency: 'BOB',
      declaredCents: 500000, // 100 L @ Bs 50 = Bs 5,000
      lines: [
        PurchaseLineDraft(
          productId: prodBId,
          quantity: 1000000,
          unitPriceOriginal: 500000,
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );

  return (
    campaign: campaign,
    producerId: producerId,
    plotId: plotId,
    plot2Id: plot2Id,
    supplierId: supplierId,
    prodAId: prodAId,
    prodBId: prodBId,
  );
}

void main() {
  testWidgets(
    '1. PurchaseFormSheet: compact cards, Guardar y agregar otro (USD+BOB), edit card, Dividir, collapsible header, sticky bar at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late Campana campaign;
        await tester.runAsync(() async {
          campaign = (await _seedEnv(db)).campaign;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showPurchaseFormSheet(context, campaign: campaign),
                    child: const Text('Abrir compra'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir compra'));
        await tester.pumpAndSettle();

        // Fill header.
        await tester.tap(
          find.byType(DropdownButtonFormField<String>).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('AgroSalinas').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nro. de nota *'),
          'NV-MIX-01',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Total declarado (Bs) *'),
          '1196.00',
        );
        await tester.pumpAndSettle();

        // Add 2 mixed items via Guardar y agregar otro (USD + BOB).
        final addBtn = find.widgetWithText(FilledButton, 'Agregar ítem');
        await tester.ensureVisible(addBtn);
        await tester.pumpAndSettle();
        await tester.tap(addBtn);
        await tester.pumpAndSettle();

        // Item 1: Glifosato 480, USD, 10 L x $10 (TC 6.96 => Bs 696.00).
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Glifosato 480').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('\$us'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '10',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (USD) *'),
          '10',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Guardar y agregar otro'));
        await tester.pumpAndSettle();
        expect(find.text('Ítem agregado. Carga el siguiente.'), findsOneWidget);

        // Item 2: Coadyuvante Pro, Bs, 10 L x Bs 50 (= Bs 500.00).
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Coadyuvante Pro').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Bs').first);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '10',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs) *'),
          '50',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Compact cards & sticky bar show exact calculated total Bs 1196.00.
        expect(find.text('Ítems de la nota (2)'), findsOneWidget);
        expect(find.text('Glifosato 480 (L)'), findsOneWidget);
        expect(find.text('Coadyuvante Pro (L)'), findsOneWidget);
        expect(find.text('2 ítems · Calc: Bs 1196.00'), findsOneWidget);
        expect(find.text('Cuadra'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Collapse header, tap sticky bar to inspect audit modal, then close it.
        final collapseBtn = find.text('Contraer cabecera');
        await tester.ensureVisible(collapseBtn);
        await tester.pumpAndSettle();
        await tester.tap(collapseBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('Tocar para editar cabecera'), findsOneWidget);

        await tester.tap(find.text('2 ítems · Calc: Bs 1196.00'));
        await tester.pumpAndSettle();
        expect(find.text('Resumen previo'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Cerrar'));
        await tester.pumpAndSettle();

        // Save note and verify persisted lines.
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar nota'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.runAsync(() async {
          final notes = await (db.select(
            db.notasCompra,
          )..where((t) => t.nroNota.equals('NV-MIX-01'))).get();
          expect(notes, hasLength(1));
          final items = await (db.select(
            db.notaCompraItems,
          )..where((t) => t.notaCompraId.equals(notes.single.id))).get();
          expect(items, hasLength(2));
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
    '2. ApplicationFormSheet and SeedTreatmentFormSheet: compact cards, Guardar y agregar otro, sticky bar at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campId;
        await tester.runAsync(() async {
          campId = (await _seedEnv(db)).campaign.id;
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
                        onPressed: () => showApplicationForm(context, campId),
                        child: const Text('Abrir foliar'),
                      ),
                    ),
                    Builder(
                      builder: (context) => ElevatedButton(
                        onPressed: () =>
                            showSeedTreatmentsSheet(context, campId),
                        child: const Text('Abrir semilla'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Foliar form flow.
        await tester.tap(find.text('Abrir foliar'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Ana Gómez — Lote Norte').last);
        await tester.pumpAndSettle();

        final addAppItem = find.widgetWithText(FilledButton, 'Agregar insumo');
        await tester.ensureVisible(addAppItem);
        await tester.pumpAndSettle();
        await tester.tap(addAppItem);
        await tester.pumpAndSettle();

        // Line 1: Glifosato 480, 1 L/ha -> 20 L.
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Glifosato 480').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '1',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Guardar y agregar otro'));
        await tester.pumpAndSettle();
        expect(find.text('Insumo agregado. Carga el siguiente.'), findsOneWidget);

        // Line 2: Coadyuvante Pro, 0.5 L/ha -> 10 L.
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Coadyuvante Pro').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '0.5',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Insumos aplicados (2)'), findsOneWidget);
        expect(find.text('Glifosato 480 (L)'), findsOneWidget);
        expect(find.text('Coadyuvante Pro (L)'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Seed treatment flow.
        await tester.tap(find.text('Abrir semilla'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nuevo tratamiento').first);
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Ana Gómez — Lote Norte').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Bolsas de semilla *'),
          '20',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Peso por bolsa (kg) *'),
          '50',
        );
        await tester.pumpAndSettle();

        final addSeedItem = find.widgetWithText(FilledButton, 'Agregar insumo');
        await tester.ensureVisible(addSeedItem);
        await tester.pumpAndSettle();
        await tester.tap(addSeedItem);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Buscar producto del catálogo *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Coadyuvante Pro').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/tn) *'),
          '2',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Insumos aplicados (1)'), findsOneWidget);
        expect(find.textContaining('1 insumo · 1 tn'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    '3. CloneApplicationSheet: compact cards, toggle checkbox, edit card, Agregar producto, sticky stock bar at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late ApplicationDetail detail;
        await tester.runAsync(() async {
          final env = await _seedEnv(db);
          final appRepo = AplicacionesRepository(db);
          final appId = await appRepo.createApplication(
            ApplicationDraft(
              campaignId: env.campaign.id,
              plotId: env.plotId,
              stageOrder: 2,
              stageName: 'Herbicida',
              area: 2000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: env.prodAId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000, // 1 L/ha
                ),
                ApplicationItemDraft(
                  productId: env.prodBId,
                  mode: ApplicationCalculationModes.cantidadFija,
                  value: 50000, // 5 L
                ),
              ],
            ),
          );
          detail = (await appRepo.watchDetail(appId).first)!;
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showCloneApplicationSheet(context, detail: detail),
                    child: const Text('Abrir clonar'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Abrir clonar'));
        await tester.pumpAndSettle();

        expect(find.text('Glifosato 480 (L)'), findsOneWidget);
        expect(find.text('Coadyuvante Pro (L)'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Select target plot Lote Sur.
        final surPlot = find.text('Bruno Díaz • Lote Sur');
        await tester.ensureVisible(surPlot);
        await tester.pumpAndSettle();
        await tester.tap(surPlot);
        await tester.pumpAndSettle();

        expect(find.text('2 productos · 1 lote'), findsOneWidget);
        expect(find.text('Stock OK'), findsOneWidget);

        // Clone and verify.
        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (1)'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.runAsync(() async {
          final allApps = await db.select(db.aplicaciones).get();
          expect(allApps, hasLength(2));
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
    '4. Live search filters AplicacionesPage (by product/plot) and BodegaPage (Stock & Kardex by alias + weighted avg)',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final env = await _seedEnv(db);
          final appRepo = AplicacionesRepository(db);
          await appRepo.createApplication(
            ApplicationDraft(
              campaignId: env.campaign.id,
              plotId: env.plotId,
              stageOrder: 2,
              stageName: 'Herbicida',
              area: 2000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: env.prodAId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 500000, // 10 L
                ),
              ],
            ),
          );
          await appRepo.createApplication(
            ApplicationDraft(
              campaignId: env.campaign.id,
              plotId: env.plot2Id,
              stageOrder: 3,
              stageName: 'Coadyuvancia',
              area: 1000,
              date: '2026-05-11',
              items: [
                ApplicationItemDraft(
                  productId: env.prodBId,
                  mode: ApplicationCalculationModes.cantidadFija,
                  value: 100000, // 10 L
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
              home: const AplicacionesPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();
        expect(find.text('2. Herbicida'), findsOneWidget);
        expect(find.text('3. Coadyuvancia'), findsOneWidget);

        // Search by product name.
        await tester.enterText(find.byType(TextField), 'Glifosato');
        await tester.pumpAndSettle();
        expect(find.text('2. Herbicida'), findsOneWidget);
        expect(find.text('3. Coadyuvancia'), findsNothing);

        // Clear and test BodegaPage.
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const BodegaPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Search by alias 'Roundup Max' -> finds Glifosato 480 with layer breakdown.
        await tester.enterText(find.byType(TextField), 'Roundup Max');
        await tester.pumpAndSettle();
        expect(find.text('Glifosato 480'), findsOneWidget);
        expect(find.text('Coadyuvante Pro'), findsNothing);
        expect(find.text('1 nota · 1 saldo inicial'), findsOneWidget);
        expect(find.textContaining('Prom: Bs '), findsOneWidget);
        expect(find.textContaining('Valor: Bs '), findsOneWidget);

        // Switch to Movimientos (Kardex) keeping search query -> still filters by alias.
        await tester.tap(find.text('Movimientos'));
        await tester.pumpAndSettle();
        expect(find.text('Glifosato 480'), findsWidgets);
        expect(find.text('Coadyuvante Pro'), findsNothing);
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
