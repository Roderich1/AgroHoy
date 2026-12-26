import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/data/pending_shortages_repository.dart';
import 'package:agrohoy/main.dart';

void main() {
  const narrowMobileSize = Size(360, 780);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  Future<void> scrollAndPump(WidgetTester tester, Finder finder) async {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
  }

  Future<void> pumpAgroHoyApp(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = narrowMobileSize;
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
    'settles open pending shortage partially with locale decimal then in full at 360px width, updating DB and Bodega alert',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      late String campaignId;
      late String productId;
      late String appId;
      late String lot2Id;

      try {
        await tester.runAsync(() async {
          campaignId = AppDatabase.newId();
          final producerId = AppDatabase.newId();
          final plotId = AppDatabase.newId();
          productId = AppDatabase.newId();
          final compras = ComprasRepository(db);
          final aplicaciones = AplicacionesRepository(db);

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-04-01',
                ),
              );
          await db
              .into(db.productores)
              .insert(
                ProductoresCompanion.insert(
                  id: producerId,
                  nombre: 'Luis Vargas',
                ),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: plotId,
                  campanaId: campaignId,
                  productorId: producerId,
                  nombreLote: const Value('Lote Este'),
                  hectareas: 2000, // 20.00 ha
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: productId,
                  nombreCanonico: 'Fipronil',
                  unidad: 'L',
                  categoria: 'INSECTICIDA',
                ),
              );

          final supplierId = await compras.createSupplier(name: 'AgroEste');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'FAC-401',
              date: '2026-05-01',
              declaredCents: 32000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 40000, // 4.0000 L
                  unitPriceOriginal: 800000, // 80.0000 Bs/L
                ),
              ],
            ),
          );

          appId = await aplicaciones.createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plotId,
              stageOrder: 1,
              stageName: 'Insecticida',
              area: 2000,
              date: '2026-05-10',
              items: [
                ApplicationItemDraft(
                  productId: productId,
                  value: 100000, // 10 L -> 4 L covered, 6 L pending
                  shortagePolicy: StockShortagePolicy.pendingInvoice,
                ),
              ],
            ),
          );

          final purchase2 = await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'FAC-402',
              date: '2026-05-15',
              declaredCents: 85000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 100000, // 10.0000 L
                  unitPriceOriginal: 850000, // 85.0000 Bs/L
                ),
              ],
            ),
          );
          final purchase2Items = await compras.getItems(purchase2.noteId);
          final lot2 =
              await (db.select(db.lotesStock)..where(
                    (t) => t.notaCompraItemId.equals(purchase2Items.single.id),
                  ))
                  .getSingle();
          lot2Id = lot2.id;
        });

        await pumpAgroHoyApp(tester, db);
        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();

        expect(find.text('Fipronil'), findsOneWidget);
        expect(find.text('10 L'), findsOneWidget);
        expect(find.text('Pendiente factura: 6 L'), findsOneWidget);
        expect(find.text('Liquidar con lote'), findsOneWidget);
        expect(find.bySemanticsLabel('Liquidar con lote'), findsOneWidget);

        await tester.tap(find.text('Liquidar con lote'));
        await tester.pumpAndSettle();

        expect(find.text('Liquidar pendiente'), findsOneWidget);
        expect(find.text('Productor: Luis Vargas'), findsOneWidget);
        expect(find.text('Pendiente abierto: 6 L'), findsWidgets);
        expect(find.text('Nota FAC-402 • AgroEste'), findsOneWidget);
        expect(find.text('Disponible: 10 L'), findsOneWidget);
        expect(find.text('Precio: Bs 85.00/L'), findsOneWidget);

        final qtyField = find.widgetWithText(
          TextFormField,
          'Cantidad a liquidar (L) *',
        );
        await scrollAndPump(tester, qtyField);
        await tester.enterText(qtyField, '2,5');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final settleBtn = find.ancestor(
          of: find.text('Liquidar'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        );
        await scrollAndPump(tester, settleBtn);
        await tester.tap(settleBtn);
        await tester.pumpAndSettle();

        expect(find.text('Pendiente liquidado con lote.'), findsOneWidget);
        expect(find.text('Pendiente factura: 3.5 L'), findsOneWidget);
        expect(find.text('Pendiente factura: 6 L'), findsNothing);
        expect(find.text('7.5 L'), findsOneWidget);
        expect(find.text('Liquidar con lote'), findsOneWidget);

        await tester.runAsync(() async {
          final shortages = await PendingShortagesRepository(db)
              .pendingByProduct(campaignId);
          expect(shortages, hasLength(1));
          expect(shortages.single.quantity, 35000);

          final openItems = await PendingShortagesRepository(db)
              .watchOpenItems(campaignId, productId: productId)
              .first;
          expect(openItems, hasLength(1));
          expect(openItems.single.quantity, 35000);

          final lotAfterPartial = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lot2Id))).getSingle();
          expect(lotAfterPartial.cantidadDisponible, 75000);

          final consumptions = await (db.select(
            db.aplicacionItemConsumos,
          )..where((t) => t.loteStockId.equals(lot2Id))).get();
          expect(consumptions, hasLength(1));
          expect(consumptions.single.cantidadConsumida, 25000);
          expect(consumptions.single.costoUnitBs, 850000);
        });

        await tester.tap(find.text('Liquidar con lote'));
        await tester.pumpAndSettle();

        expect(find.text('Pendiente liquidado con lote.'), findsNothing);
        expect(find.text('Pendiente abierto: 3.5 L'), findsWidgets);
        expect(find.text('Disponible: 7.5 L'), findsOneWidget);

        final qtyField2 = find.widgetWithText(
          TextFormField,
          'Cantidad a liquidar (L) *',
        );
        await scrollAndPump(tester, qtyField2);
        await tester.enterText(qtyField2, '5');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(
          find.text('Supera el pendiente abierto (3.5 L).'),
          findsOneWidget,
        );

        final settleBtn2 = find.ancestor(
          of: find.text('Liquidar'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        );
        await scrollAndPump(tester, settleBtn2);
        expect(tester.widget<FilledButton>(settleBtn2).onPressed, isNull);

        await tester.tap(settleBtn2);
        await tester.pumpAndSettle();

        expect(find.text('Liquidar pendiente'), findsOneWidget);
        expect(
          find.text('Supera el pendiente abierto (3.5 L).'),
          findsOneWidget,
        );

        await tester.runAsync(() async {
          final shortagesUnchanged = await PendingShortagesRepository(db)
              .pendingByProduct(campaignId);
          expect(shortagesUnchanged, hasLength(1));
          expect(shortagesUnchanged.single.quantity, 35000);

          final lotUnchanged = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lot2Id))).getSingle();
          expect(lotUnchanged.cantidadDisponible, 75000);

          final consumptionsUnchanged = await (db.select(
            db.aplicacionItemConsumos,
          )..where((t) => t.loteStockId.equals(lot2Id))).get();
          expect(consumptionsUnchanged, hasLength(1));
        });

        final maxChip = find.text('Todo (3.5 L)');
        await scrollAndPump(tester, maxChip);
        await tester.tap(maxChip);
        await tester.pumpAndSettle();

        expect(find.text('Supera el pendiente abierto (3.5 L).'), findsNothing);
        await scrollAndPump(tester, settleBtn2);
        expect(tester.widget<FilledButton>(settleBtn2).onPressed, isNotNull);
        await tester.tap(settleBtn2);
        await tester.pumpAndSettle();

        expect(find.text('Pendiente factura: 3.5 L'), findsNothing);
        expect(find.text('Liquidar con lote'), findsNothing);
        expect(find.text('4 L'), findsOneWidget);

        await tester.runAsync(() async {
          expect(
            await PendingShortagesRepository(db).pendingByProduct(campaignId),
            isEmpty,
          );
          final lotAfterFull = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lot2Id))).getSingle();
          expect(lotAfterFull.cantidadDisponible, 40000);

          final consumptionsAfterFull = await (db.select(
            db.aplicacionItemConsumos,
          )..where((t) => t.loteStockId.equals(lot2Id))).get();
          expect(consumptionsAfterFull, hasLength(2));

          final detail = await AplicacionesRepository(db)
              .watchDetail(appId)
              .first;
          expect(detail, isNotNull);
          expect(detail!.summary.pendingItemCount, 0);
          expect(detail.items.single.pendingQuantity, 0);
          expect(detail.items.single.netCents, 83000);
        });
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'offers multiple pending items across producers and respects common prepaid opt-in at 360px width',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      late String campaignId;
      late String app2Id;
      late String commonPrepaidLotId;

      try {
        await tester.runAsync(() async {
          campaignId = AppDatabase.newId();
          final p1Id = AppDatabase.newId();
          final p2Id = AppDatabase.newId();
          final plot1Id = AppDatabase.newId();
          final plot2Id = AppDatabase.newId();
          final productId = AppDatabase.newId();
          final aplicaciones = AplicacionesRepository(db);
          final inventario = InventarioRepository(db);

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Verano 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-06-01',
                ),
              );
          await db
              .into(db.productores)
              .insert(
                ProductoresCompanion.insert(id: p1Id, nombre: 'Ana Gómez'),
              );
          await db
              .into(db.productores)
              .insert(
                ProductoresCompanion.insert(id: p2Id, nombre: 'Carlos Pérez'),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: plot1Id,
                  campanaId: campaignId,
                  productorId: p1Id,
                  nombreLote: const Value('Lote Norte'),
                  hectareas: 1000,
                ),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: plot2Id,
                  campanaId: campaignId,
                  productorId: p2Id,
                  nombreLote: const Value('Lote Sur'),
                  hectareas: 1000,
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

          await aplicaciones.createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plot1Id,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 1000,
              date: '2026-06-10',
              items: [
                ApplicationItemDraft(
                  productId: productId,
                  value: 40000, // 4 L pending
                  shortagePolicy: StockShortagePolicy.pendingInvoice,
                ),
              ],
            ),
          );

          app2Id = await aplicaciones.createApplication(
            ApplicationDraft(
              campaignId: campaignId,
              plotId: plot2Id,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 1000,
              date: '2026-06-11',
              items: [
                ApplicationItemDraft(
                  productId: productId,
                  value: 30000, // 3 L pending
                  shortagePolicy: StockShortagePolicy.pendingInvoice,
                ),
              ],
            ),
          );

          commonPrepaidLotId = await inventario.createInitialBalance(
            campaignId: campaignId,
            productId: productId,
            quantity: 100000, // 10 L common prepaid
            unitCost: 500000, // 50 Bs/L
            date: '2026-06-05',
          );
        });

        await pumpAgroHoyApp(tester, db);
        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();

        expect(find.text('Glifosato 480 SL'), findsOneWidget);
        expect(find.text('10 L'), findsOneWidget);
        expect(find.text('Pendiente factura: 7 L'), findsOneWidget);
        expect(find.text('Liquidar con lote'), findsOneWidget);

        await tester.tap(find.text('Liquidar con lote'));
        await tester.pumpAndSettle();

        expect(find.text('Consumos pendientes (2)'), findsOneWidget);
        expect(find.text('Ana Gómez'), findsOneWidget);
        expect(find.text('Pendiente abierto: 4 L'), findsWidgets);
        expect(find.text('Carlos Pérez'), findsOneWidget);
        expect(find.text('Pendiente abierto: 3 L'), findsWidgets);

        final carlosOption = find.text('Carlos Pérez');
        await scrollAndPump(tester, carlosOption);
        await tester.tap(carlosOption);
        await tester.pumpAndSettle();

        expect(find.text('Todo (3 L)'), findsOneWidget);
        expect(find.text('Saldo inicial prepagado'), findsNothing);

        final settleBtn = find.ancestor(
          of: find.text('Liquidar'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        );
        await scrollAndPump(tester, settleBtn);
        expect(tester.widget<FilledButton>(settleBtn).onPressed, isNull);

        final commonSwitch = find.text('Usar prepagado común');
        await scrollAndPump(tester, commonSwitch);
        await tester.tap(commonSwitch);
        await tester.pumpAndSettle();

        expect(find.text('Saldo inicial prepagado'), findsOneWidget);
        expect(find.text('Prepagado'), findsOneWidget);
        expect(find.text('Disponible: 10 L'), findsOneWidget);
        expect(find.text('Precio: Bs 50.00/L'), findsOneWidget);

        await scrollAndPump(tester, settleBtn);
        expect(tester.widget<FilledButton>(settleBtn).onPressed, isNotNull);
        await tester.tap(settleBtn);
        await tester.pumpAndSettle();

        expect(find.text('Pendiente factura: 4 L'), findsOneWidget);
        expect(find.text('Pendiente factura: 7 L'), findsNothing);
        expect(find.text('7 L'), findsOneWidget);
        expect(find.text('Liquidar con lote'), findsOneWidget);

        await tester.runAsync(() async {
          final remaining = await PendingShortagesRepository(db)
              .pendingByProduct(campaignId);
          expect(remaining, hasLength(1));
          expect(remaining.single.quantity, 40000);

          final lot = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(commonPrepaidLotId))).getSingle();
          expect(lot.cantidadDisponible, 70000);

          final app2Detail = await AplicacionesRepository(db)
              .watchDetail(app2Id)
              .first;
          expect(app2Detail, isNotNull);
          expect(app2Detail!.items.single.pendingQuantity, 0);
          expect(app2Detail.items.single.grossCents, 15000);
          expect(app2Detail.items.single.netCents, 0);
        });
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
