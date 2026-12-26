import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_detail_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/clone_application_sheet.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';

class _TestDetailHost extends StatelessWidget {
  const _TestDetailHost({required this.applicationId});

  final String applicationId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Aplicaciones')),
      body: Center(
        child: FilledButton(
          onPressed: () => showApplicationDetail(context, applicationId),
          child: const Text('Abrir detalle'),
        ),
      ),
    );
  }
}

void main() {
  const mobile360Size = Size(360, 800);

  Future<void> pumpHost(
    WidgetTester tester,
    AppDatabase db,
    String applicationId,
  ) async {
    tester.view.physicalSize = mobile360Size;
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: _TestDetailHost(applicationId: applicationId),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> disposeHostAndDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Future<void> ensureVisibleAndTap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<String> createCampaign(AppDatabase db, String name) async {
    final id = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: id,
            nombre: name,
            estado: const Value('ACTIVA'),
            fechaInicio: '2026-04-01',
          ),
        );
    return id;
  }

  Future<String> createProducer(AppDatabase db, String name) async {
    final id = AppDatabase.newId();
    await db
        .into(db.productores)
        .insert(ProductoresCompanion.insert(id: id, nombre: name));
    return id;
  }

  Future<String> createPlot(
    AppDatabase db, {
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

  Future<String> createProduct(
    AppDatabase db, {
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

  Future<String> createReceivedPurchaseLot(
    AppDatabase db, {
    required String campaignId,
    required String supplierId,
    required String number,
    required String date,
    required String productId,
    required int quantityScale4,
    required int unitPriceBsScale4,
    required int declaredCents,
  }) async {
    final compras = ComprasRepository(db);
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

  testWidgets(
    'watches detail with expandable multi-lot provenance, reassigns with optional common prepaid & confirmation, and reverses item to ANULADO excluded from cost',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String appId;
        late String lot1Id;
        late String commonPrepaidLotId;
        late String lotCId;

        await tester.runAsync(() async {
          final compras = ComprasRepository(db);
          final inventario = InventarioRepository(db);
          final aplicaciones = AplicacionesRepository(db);

          final campaignId = await createCampaign(db, 'Invierno 2026');
          final producerId = await createProducer(db, 'Juan Pérez');
          final plotId = await createPlot(
            db,
            campaignId: campaignId,
            producerId: producerId,
            name: 'Lote Norte',
            areaScale2: 4400, // 44.00 ha
          );
          final glyphoId = await createProduct(db, name: 'Glifosato 480 SL');
          final coadId = await createProduct(
            db,
            name: 'Coadyuvante X',
            category: 'COADYUVANTE',
          );
          final supplierAId = await compras.createSupplier(
            name: 'Agropecuaria Salinas',
          );
          final supplierBId = await compras.createSupplier(
            name: 'AgroBig DATA',
          );

          lot1Id = await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierAId,
            number: 'FAC-001',
            date: '2026-05-01',
            productId: glyphoId,
            quantityScale4: 200000, // 20 L
            unitPriceBsScale4: 800000, // 80.00 Bs/L
            declaredCents: 160000,
          );
          await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierBId,
            number: 'FAC-002',
            date: '2026-05-02',
            productId: glyphoId,
            quantityScale4: 240000, // 24 L
            unitPriceBsScale4: 920000, // 92.00 Bs/L
            declaredCents: 220800,
          );
          await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierBId,
            number: 'FAC-003',
            date: '2026-05-03',
            productId: glyphoId,
            quantityScale4: 300000, // 30 L eligible replacement
            unitPriceBsScale4: 950000, // 95.00 Bs/L
            declaredCents: 285000,
          );
          commonPrepaidLotId = await inventario.createInitialBalance(
            campaignId: campaignId,
            productId: glyphoId,
            quantity: 300000, // 30 L common prepaid
            unitCost: 600000, // 60.00 Bs/L
            date: '2026-04-15',
            ownerProducerId: null,
          );
          lotCId = await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierAId,
            number: 'FAC-004',
            date: '2026-05-01',
            productId: coadId,
            quantityScale4: 100000, // 10 L
            unitPriceBsScale4: 300000, // 30.00 Bs/L
            declaredCents: 30000,
          );

          appId = await aplicaciones.createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plotId,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 4400,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: glyphoId,
                  value: 440000, // 44 L fixed
                ),
                ApplicationItemDraft(
                  productId: coadId,
                  value: 50000, // 5 L fixed
                ),
              ],
            ),
          );
        });

        await pumpHost(tester, db, appId);
        await tester.tap(find.text('Abrir detalle'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('1. Herbicida'), findsOneWidget);
        expect(
          find.text('Juan Pérez • Lote Norte • 2026-05-10'),
          findsOneWidget,
        );
        expect(find.text('44.00 ha'), findsOneWidget);
        expect(find.text('Bs 3958.00'), findsWidgets);
        expect(find.text('Glifosato 480 SL'), findsOneWidget);
        expect(find.text('Coadyuvante X'), findsOneWidget);
        expect(find.text('Nota FAC-001 • Agropecuaria Salinas'), findsNothing);

        final glyphoCard = find.ancestor(
          of: find.text('Glifosato 480 SL'),
          matching: find.byType(Card),
        );
        final glyphoExpand = find.descendant(
          of: glyphoCard,
          matching: find.text('Desglose de lotes (2)'),
        );
        await ensureVisibleAndTap(tester, glyphoExpand);

        expect(
          find.text('Nota FAC-001 • Agropecuaria Salinas'),
          findsOneWidget,
        );
        expect(find.text('20 L × Bs 80.00/L'), findsOneWidget);
        expect(find.text('Bruto: Bs 1600.00'), findsOneWidget);
        expect(find.text('Nota FAC-002 • AgroBig DATA'), findsOneWidget);
        expect(find.text('24 L × Bs 92.00/L'), findsOneWidget);
        expect(find.text('Bruto: Bs 2208.00'), findsOneWidget);

        final firstReassignBtn = find
            .descendant(
              of: glyphoCard,
              matching: find.widgetWithText(OutlinedButton, 'Reasignar lote'),
            )
            .first;
        await ensureVisibleAndTap(tester, firstReassignBtn);

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.text('Actual: Nota FAC-001 • Agropecuaria Salinas (Bs 80.00/L)'),
          findsOneWidget,
        );
        expect(find.text('Nota FAC-003 • AgroBig DATA'), findsOneWidget);
        expect(find.text('Saldo inicial prepagado'), findsNothing);

        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(SwitchListTile, 'Incluir prepagado común'),
        );
        expect(find.text('Saldo inicial prepagado'), findsOneWidget);
        expect(find.text('P.U.: Bs 60.00/L'), findsOneWidget);

        await ensureVisibleAndTap(tester, find.text('Saldo inicial prepagado'));
        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Reasignar'),
        );

        expect(find.text('Confirmar reasignación'), findsOneWidget);
        expect(
          find.textContaining('aportará Bs 0.00 al neto a cobrar'),
          findsOneWidget,
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Confirmar'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Lote reasignado correctamente.'), findsOneWidget);
        expect(find.text('Saldo inicial prepagado'), findsOneWidget);
        expect(find.text('20 L × Bs 60.00/L'), findsOneWidget);
        final scroller = find
            .descendant(
              of: find.byType(ApplicationDetailSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        final scrollPosition = tester.state<ScrollableState>(scroller).position;
        scrollPosition.jumpTo(0);
        await tester.pumpAndSettle();
        expect(find.text('Bs 3558.00'), findsOneWidget);
        expect(find.text('- Bs 1200.00'), findsOneWidget);
        expect(find.text('Bs 2358.00'), findsOneWidget);

        await tester.runAsync(() async {
          final lot1 = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lot1Id))).getSingle();
          final commonLot = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(commonPrepaidLotId))).getSingle();
          expect(lot1.cantidadDisponible, 200000);
          expect(commonLot.cantidadDisponible, 100000);
        });

        final coadCard = find.ancestor(
          of: find.text('Coadyuvante X'),
          matching: find.byType(Card),
        );
        await tester.scrollUntilVisible(
          find.text('Coadyuvante X'),
          120,
          scrollable: scroller,
        );
        final reverseCoadBtn = find.descendant(
          of: coadCard,
          matching: find.widgetWithText(OutlinedButton, 'Anular ítem'),
        );
        await ensureVisibleAndTap(tester, reverseCoadBtn);

        expect(find.text('Confirmar anulación'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Anular ítem'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final items = await (db.select(
            db.aplicacionItems,
          )..where((row) => row.aplicacionId.equals(appId))).get();
          expect(
            items.map((row) => row.estado),
            unorderedEquals(['ACTIVO', 'ANULADO']),
          );
        });
        await tester.pumpAndSettle();
        final historyTitle = find.text('Historial de cambios / anulados (1)');
        await tester.scrollUntilVisible(
          historyTitle,
          120,
          scrollable: scroller,
        );
        await ensureVisibleAndTap(tester, historyTitle);
        await tester.scrollUntilVisible(
          find.text('ANULADO'),
          100,
          scrollable: scroller,
        );
        expect(find.text('ANULADO'), findsOneWidget);
        expect(find.text('Excluido del costo (Bs 0.00)'), findsOneWidget);
        scrollPosition.jumpTo(0);
        await tester.pumpAndSettle();
        expect(find.text('1 producto activo'), findsOneWidget);
        expect(find.text('Bs 3408.00'), findsOneWidget);
        expect(find.text('Bs 2208.00'), findsWidgets);

        await tester.runAsync(() async {
          final lotC = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lotCId))).getSingle();
          expect(lotC.cantidadDisponible, 100000);
        });
      } finally {
        await disposeHostAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'clones recipe to multiple producers with deselected product, optional target area override, and fixed quantities intact',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String sourceAppId;
        late String plotSurId;
        late String plotEsteId;
        late String glyphoId;
        late String inocId;

        await tester.runAsync(() async {
          final compras = ComprasRepository(db);
          final aplicaciones = AplicacionesRepository(db);

          final campaignId = await createCampaign(db, 'Invierno 2026');
          final anaId = await createProducer(db, 'Ana Gómez');
          final carlosId = await createProducer(db, 'Carlos Méndez');
          final mariaId = await createProducer(db, 'María López');

          final plotOrigenId = await createPlot(
            db,
            campaignId: campaignId,
            producerId: anaId,
            name: 'Lote Origen',
            areaScale2: 2000, // 20.00 ha
          );
          plotSurId = await createPlot(
            db,
            campaignId: campaignId,
            producerId: carlosId,
            name: 'Lote Sur',
            areaScale2: 3000, // 30.00 ha
          );
          plotEsteId = await createPlot(
            db,
            campaignId: campaignId,
            producerId: mariaId,
            name: 'Lote Este',
            areaScale2: 1000, // 10.00 ha (will override to 15.00 ha)
          );

          glyphoId = await createProduct(db, name: 'Glifosato 480 SL');
          inocId = await createProduct(
            db,
            name: 'Inoculante Fijo',
            unit: 'und',
            category: 'INOCULANTE',
          );
          final secanteId = await createProduct(
            db,
            name: 'Secante Opcional',
            category: 'SECANTE',
          );

          final supplierId = await compras.createSupplier(name: 'AgroCentral');

          await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierId,
            number: 'FAC-501',
            date: '2026-05-01',
            productId: glyphoId,
            quantityScale4: 2000000, // 200 L
            unitPriceBsScale4: 800000,
            declaredCents: 1600000,
          );
          await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierId,
            number: 'FAC-502',
            date: '2026-05-01',
            productId: inocId,
            quantityScale4: 500000, // 50 und
            unitPriceBsScale4: 400000,
            declaredCents: 200000,
          );
          await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierId,
            number: 'FAC-503',
            date: '2026-05-01',
            productId: secanteId,
            quantityScale4: 1000000, // 100 L
            unitPriceBsScale4: 600000,
            declaredCents: 600000,
          );

          sourceAppId = await aplicaciones.createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plotOrigenId,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 2000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: glyphoId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1500000, // 1.5 L/ha -> 30 L
                ),
                ApplicationItemDraft(
                  productId: inocId,
                  mode: ApplicationCalculationModes.cantidadFija,
                  value: 50000, // 5 und fixed
                ),
                ApplicationItemDraft(
                  productId: secanteId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 500000, // 0.5 L/ha -> 10 L (will deselect)
                ),
              ],
            ),
          );
        });

        await pumpHost(tester, db, sourceAppId);
        await tester.tap(find.text('Abrir detalle'));
        await tester.pumpAndSettle();

        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Clonar receta'),
        );

        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byType(CloneApplicationSheet),
            matching: find.text('Clonar receta'),
          ),
          findsOneWidget,
        );
        expect(find.text('Carlos Méndez • Lote Sur'), findsOneWidget);
        expect(find.text('María López • Lote Este'), findsOneWidget);
        expect(
          find.widgetWithText(CheckboxListTile, 'Ana Gómez • Lote Origen'),
          findsNothing,
        );

        final secanteCard = find.ancestor(
          of: find.textContaining('Secante Opcional'),
          matching: find.byType(Card),
        );
        await ensureVisibleAndTap(
          tester,
          find.descendant(of: secanteCard, matching: find.byType(Checkbox)),
        );

        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(CheckboxListTile, 'Carlos Méndez • Lote Sur'),
        );
        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(CheckboxListTile, 'María López • Lote Este'),
        );

        final dateField = find.widgetWithText(
          TextFormField,
          'Fecha de aplicación *',
        );
        await tester.ensureVisible(dateField);
        await tester.pumpAndSettle();
        await tester.enterText(dateField, '2026-05-20');
        await tester.pumpAndSettle();

        final esteAreaField = find.widgetWithText(
          TextFormField,
          'Área a aplicar en Lote Este (ha, opcional)',
        );
        await tester.ensureVisible(esteAreaField);
        await tester.pumpAndSettle();
        await tester.enterText(esteAreaField, '15.00');
        await tester.pumpAndSettle();

        final previewGlifosatoSur = find.text('Glifosato 480 SL: 45 L');
        await tester.ensureVisible(previewGlifosatoSur);
        await tester.pumpAndSettle();
        expect(previewGlifosatoSur, findsOneWidget);
        expect(find.text('Glifosato 480 SL: 22.5 L'), findsOneWidget);
        expect(find.text('Inoculante Fijo: 5 und'), findsNWidgets(2));
        expect(find.text('Glifosato 480 SL: 67.5 L'), findsOneWidget);
        expect(find.text('Inoculante Fijo: 10 und'), findsOneWidget);
        expect(find.textContaining('Secante Opcional:'), findsNothing);

        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (2)'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Receta clonada a 2 lotes.'), findsOneWidget);

        await tester.runAsync(() async {
          final repo = AplicacionesRepository(db);
          final allApps = await db.select(db.aplicaciones).get();
          expect(allApps, hasLength(3));

          final surApp = allApps.singleWhere(
            (a) => a.campanaLoteId == plotSurId,
          );
          expect(surApp.hectareasAplicadas, 3000);
          expect(surApp.fechaAplicacion, '2026-05-20');
          final surDetail = await repo.watchDetail(surApp.id).first;
          expect(surDetail!.items, hasLength(2));
          expect(
            surDetail.items
                .singleWhere((i) => i.productId == glyphoId)
                .quantity,
            450000,
          );
          expect(
            surDetail.items.singleWhere((i) => i.productId == inocId).quantity,
            50000,
          );

          final esteApp = allApps.singleWhere(
            (a) => a.campanaLoteId == plotEsteId,
          );
          expect(esteApp.hectareasAplicadas, 1500);
          expect(esteApp.fechaAplicacion, '2026-05-20');
          final esteDetail = await repo.watchDetail(esteApp.id).first;
          expect(esteDetail!.items, hasLength(2));
          expect(
            esteDetail.items
                .singleWhere((i) => i.productId == glyphoId)
                .quantity,
            225000,
          );
          expect(
            esteDetail.items.singleWhere((i) => i.productId == inocId).quantity,
            50000,
          );
        });
      } finally {
        await disposeHostAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'displays firm validation and stock shortage errors in CloneApplicationSheet without partial writes',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String sourceAppId;

        await tester.runAsync(() async {
          final compras = ComprasRepository(db);
          final aplicaciones = AplicacionesRepository(db);

          final campaignId = await createCampaign(db, 'Invierno 2026');
          final p1Id = await createProducer(db, 'Productor Uno');
          final p2Id = await createProducer(db, 'Productor Dos');

          final plotAId = await createPlot(
            db,
            campaignId: campaignId,
            producerId: p1Id,
            name: 'Lote A',
            areaScale2: 1000, // 10.00 ha
          );
          await createPlot(
            db,
            campaignId: campaignId,
            producerId: p2Id,
            name: 'Lote B',
            areaScale2: 2000, // 20.00 ha
          );

          final glyphoId = await createProduct(db, name: 'Glifosato 480 SL');
          final supplierId = await compras.createSupplier(name: 'AgroEste');
          await createReceivedPurchaseLot(
            db,
            campaignId: campaignId,
            supplierId: supplierId,
            number: 'FAC-601',
            date: '2026-05-01',
            productId: glyphoId,
            quantityScale4: 150000, // 15 L total -> 5 L left after 10 L source
            unitPriceBsScale4: 800000,
            declaredCents: 120000,
          );

          sourceAppId = await aplicaciones.createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plotAId,
              stageOrder: 1,
              stageName: 'Secante',
              area: 1000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: glyphoId,
                  mode: ApplicationCalculationModes.dosisHa,
                  value: 1000000, // 1.0 L/ha -> 10 L
                ),
              ],
            ),
          );
        });

        await pumpHost(tester, db, sourceAppId);
        await tester.tap(find.text('Abrir detalle'));
        await tester.pumpAndSettle();

        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Clonar receta'),
        );

        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (0)'));
        await tester.pumpAndSettle();
        expect(
          find.text('Selecciona al menos un lote destino para clonar.'),
          findsOneWidget,
        );

        await ensureVisibleAndTap(
          tester,
          find.widgetWithText(CheckboxListTile, 'Productor Dos • Lote B'),
        );

        final dateField = find.widgetWithText(
          TextFormField,
          'Fecha de aplicación *',
        );
        await tester.ensureVisible(dateField);
        await tester.pumpAndSettle();
        await tester.enterText(dateField, '2026-02-30');
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (1)'));
        await tester.pumpAndSettle();
        expect(find.text('Usa formato válido AAAA-MM-DD.'), findsOneWidget);

        await tester.ensureVisible(dateField);
        await tester.pumpAndSettle();
        await tester.enterText(dateField, '2026-05-15');
        await tester.pumpAndSettle();

        final glyphoCard = find.ancestor(
          of: find.textContaining('Glifosato 480 SL'),
          matching: find.byType(Card),
        );
        await ensureVisibleAndTap(
          tester,
          find.descendant(of: glyphoCard, matching: find.byType(Checkbox)),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (1)'));
        await tester.pumpAndSettle();
        expect(
          find.text('Selecciona al menos un producto para clonar.'),
          findsOneWidget,
        );

        await ensureVisibleAndTap(
          tester,
          find.descendant(of: glyphoCard, matching: find.byType(Checkbox)),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Clonar (1)'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Stock insuficiente de Glifosato 480 SL'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.runAsync(() async {
          final allApps = await db.select(db.aplicaciones).get();
          expect(allApps, hasLength(1));
        });
      } finally {
        await disposeHostAndDb(tester, db);
      }
    },
  );
}
