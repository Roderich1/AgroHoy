import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/domain/stock_allocation_plan.dart';
import 'package:agrohoy/main.dart';

void main() {
  const narrowMobileSize = Size(360, 800);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  Finder outlinedButtonWithText(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
  );

  Finder filledButtonWithText(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((widget) => widget is FilledButton),
  );

  Future<void> scrollAndPump(WidgetTester tester, Finder finder) async {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
  }

  Future<void> enterTextAndUnfocus(
    WidgetTester tester,
    Finder finder,
    String text,
  ) async {
    await scrollAndPump(tester, finder);
    await tester.enterText(finder, text);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  }

  Future<void> pumpApp(WidgetTester tester, AppDatabase db) async {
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
    'mounts Aplicaciones route at 360px, creates canonical 44 L multi-price application with live FIFO preview, verifies 1 item / 2 consumptions / 380800 cents, and opens expanded sibling detail',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      late String lot1Id;
      late String lot2Id;

      try {
        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final producerId = AppDatabase.newId();
          final plotId = AppDatabase.newId();
          final productId = AppDatabase.newId();
          final supplierAId = AppDatabase.newId();
          final supplierBId = AppDatabase.newId();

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
                  nombre: 'Juan Pérez',
                ),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: plotId,
                  campanaId: campaignId,
                  productorId: producerId,
                  nombreLote: const Value('Lote Norte'),
                  hectareas: 4400, // 44.00 ha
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
              .into(db.productoAlias)
              .insert(
                ProductoAliasCompanion.insert(
                  id: AppDatabase.newId(),
                  productoId: productId,
                  alias: 'Roundup Full',
                ),
              );

          final compras = ComprasRepository(db);
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierAId,
                  nombre: 'Agropecuaria Salinas',
                ),
              );
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierBId,
                  nombre: 'AgroBig DATA',
                ),
              );

          final purchaseA = await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierAId,
              number: 'FAC-001',
              date: '2026-05-01',
              declaredCents: 160000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 200000, // 20 L
                  unitPriceOriginal: 800000, // 80.00 Bs/L
                ),
              ],
            ),
          );
          final purchaseB = await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierBId,
              number: 'FAC-002',
              date: '2026-05-02',
              declaredCents: 460000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 500000, // 50 L
                  unitPriceOriginal: 920000, // 92.00 Bs/L
                ),
              ],
            ),
          );

          final itemsA = await compras.getItems(purchaseA.noteId);
          final itemsB = await compras.getItems(purchaseB.noteId);
          lot1Id =
              (await (db.select(db.lotesStock)..where(
                        (t) => t.notaCompraItemId.equals(itemsA.single.id),
                      ))
                      .getSingle())
                  .id;
          lot2Id =
              (await (db.select(db.lotesStock)..where(
                        (t) => t.notaCompraItemId.equals(itemsB.single.id),
                      ))
                      .getSingle())
                  .id;
        });

        await pumpApp(tester, db);

        await tester.tap(navLabel('Aplicaciones'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Aplicaciones'),
          ),
          findsOneWidget,
        );
        expect(find.text('Nueva aplicación'), findsOneWidget);

        await tester.tap(find.text('Nueva aplicación'));
        await tester.pumpAndSettle();

        expect(find.byType(ApplicationFormSheet), findsOneWidget);

        final plotDropdown = find
            .descendant(
              of: find.byType(ApplicationFormSheet),
              matching: find.byType(DropdownButtonFormField<String>),
            )
            .first;
        await scrollAndPump(tester, plotDropdown);
        await tester.tap(plotDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Lote Norte').last);
        await tester.pumpAndSettle();

        final areaField = find.widgetWithText(
          TextFormField,
          'Superficie (ha) *',
        );
        expect(
          tester.widget<TextFormField>(areaField).controller?.text,
          '44.00',
        );

        final stageDropdown = find.widgetWithText(
          DropdownButtonFormField<String>,
          'Etapa *',
        );
        await scrollAndPump(tester, stageDropdown);
        await tester.tap(stageDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('2. Herbicida').last);
        await tester.pumpAndSettle();
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Fecha *'),
          '2026-05-10',
        );

        final addItemBtn = filledButtonWithText('Agregar insumo');
        await scrollAndPump(tester, addItemBtn);
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        final productBtn = outlinedButtonWithText(
          'Buscar producto (nombre o alias) *',
        );
        expect(productBtn, findsOneWidget);
        await scrollAndPump(tester, productBtn);
        await tester.tap(productBtn);
        await tester.pumpAndSettle();

        expect(find.text('Seleccionar producto'), findsOneWidget);
        final searchField = find.widgetWithText(
          TextField,
          'Buscar por nombre o alias',
        );
        await tester.enterText(searchField, 'Roundup');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final productOption = find.text('Glifosato 480 SL (L)');
        expect(productOption, findsOneWidget);
        await tester.tap(productOption);
        await tester.pumpAndSettle();

        expect(outlinedButtonWithText('Glifosato 480 SL (L)'), findsOneWidget);

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '1',
        );

        expect(find.textContaining('Cantidad calculada: 44 L'), findsOneWidget);
        await tester.tap(filledButtonWithText('Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Previsualización FIFO'), findsOneWidget);
        expect(find.text('Stock cubierto'), findsOneWidget);
        expect(find.textContaining('FAC-001'), findsOneWidget);
        expect(find.textContaining('FAC-002'), findsOneWidget);
        expect(find.text('Bs 3808.00'), findsWidgets);
        expect(find.text('Bs 86.55/ha'), findsOneWidget);

        // Live preview must not persist anything before Guardar.
        await tester.runAsync(() async {
          expect(await db.select(db.aplicaciones).get(), isEmpty);
          expect(await db.select(db.aplicacionItems).get(), isEmpty);
          expect(await db.select(db.aplicacionItemConsumos).get(), isEmpty);
        });

        final saveBtn = filledButtonWithText('Guardar');
        expect(saveBtn, findsOneWidget);
        await scrollAndPump(tester, saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(find.byType(ApplicationFormSheet), findsNothing);
        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();
        expect(find.text('2. Herbicida'), findsOneWidget);
        expect(find.textContaining('44.00 ha'), findsOneWidget);
        expect(find.text('Bs 3808.00'), findsOneWidget);

        await tester.runAsync(() async {
          final apps = await db.select(db.aplicaciones).get();
          expect(apps, hasLength(1));

          final items = await db.select(db.aplicacionItems).get();
          expect(items, hasLength(1));
          expect(items.single.cantidadAplicada, 440000);
          expect(items.single.modoCalculo, 'DOSIS_HA');
          expect(items.single.dosisHa, 1000000);

          final consumptions = await db.select(db.aplicacionItemConsumos).get();
          expect(consumptions, hasLength(2));

          final totalNetCents = consumptions.fold<int>(
            0,
            (sum, row) => sum + (row.costoNetoCobrarBs ?? 0),
          );
          final totalGrossCents = consumptions.fold<int>(
            0,
            (sum, row) => sum + (row.costoBrutoBs ?? 0),
          );
          expect(totalGrossCents, 380800);
          expect(totalNetCents, 380800);

          final c1 = consumptions.singleWhere((c) => c.loteStockId == lot1Id);
          final c2 = consumptions.singleWhere((c) => c.loteStockId == lot2Id);
          expect(c1.cantidadConsumida, 200000);
          expect(c1.costoNetoCobrarBs, 160000);
          expect(c2.cantidadConsumida, 240000);
          expect(c2.costoNetoCobrarBs, 220800);

          final lot1 = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lot1Id))).getSingle();
          final lot2 = await (db.select(
            db.lotesStock,
          )..where((t) => t.id.equals(lot2Id))).getSingle();
          expect(lot1.cantidadDisponible, 0);
          expect(lot2.cantidadDisponible, 260000);
        });

        // Tap list row to open sibling detail sheet and expand breakdown per note.
        await tester.tap(find.text('2. Herbicida'));
        await tester.pumpAndSettle();

        if (find.textContaining('FAC-001').evaluate().isEmpty) {
          final expansionTile = find.byType(ExpansionTile);
          if (expansionTile.evaluate().isNotEmpty) {
            await scrollAndPump(tester, expansionTile.first);
            await tester.tap(expansionTile.first);
            await tester.pumpAndSettle();
          } else {
            final itemTitle = find.textContaining('Glifosato 480 SL');
            if (itemTitle.evaluate().isNotEmpty) {
              await scrollAndPump(tester, itemTitle.last);
              await tester.tap(itemTitle.last);
              await tester.pumpAndSettle();
            }
          }
        }

        expect(find.textContaining('FAC-001'), findsAtLeastNWidgets(1));
        expect(find.textContaining('FAC-002'), findsAtLeastNWidgets(1));
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'enforces block vs pendingInvoice shortage policy, common prepaid toggle, dynamic fixed-qty line, pending badge, and producer/plot/stage filters at 360px',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final p1Id = AppDatabase.newId();
          final p2Id = AppDatabase.newId();
          final plot1Id = AppDatabase.newId();
          final plot2Id = AppDatabase.newId();
          final prodAId = AppDatabase.newId();
          final prodBId = AppDatabase.newId();
          final supplierId = AppDatabase.newId();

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
              .insert(ProductoresCompanion.insert(id: p1Id, nombre: 'Ana'));
          await db
              .into(db.productores)
              .insert(ProductoresCompanion.insert(id: p2Id, nombre: 'Beto'));
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: plot1Id,
                  campanaId: campaignId,
                  productorId: p1Id,
                  nombreLote: const Value('Lote Uno'),
                  hectareas: 1000, // 10.00 ha
                ),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: plot2Id,
                  campanaId: campaignId,
                  productorId: p2Id,
                  nombreLote: const Value('Lote Dos'),
                  hectareas: 2000, // 20.00 ha
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: prodAId,
                  nombreCanonico: 'Paraquat 200 SL',
                  unidad: 'L',
                  categoria: 'SECANTE',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: prodBId,
                  nombreCanonico: 'Coadyuvante Pro',
                  unidad: 'L',
                  categoria: 'COADYUVANTE',
                ),
              );
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierId,
                  nombre: 'AgroCentro',
                ),
              );

          // Common prepaid lot for Paraquat: 5 L at 50 Bs/L
          await InventarioRepository(db).createInitialBalance(
            campaignId: campaignId,
            productId: prodAId,
            quantity: 50000,
            unitCost: 500000,
            date: '2026-04-05',
          );
          // Paid lot for Coadyuvante: 10 L at 20 Bs/L
          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'FAC-777',
              date: '2026-04-10',
              declaredCents: 20000,
              lines: [
                PurchaseLineDraft(
                  productId: prodBId,
                  quantity: 100000,
                  unitPriceOriginal: 200000,
                ),
              ],
            ),
          );
        });

        await pumpApp(tester, db);

        await tester.tap(navLabel('Aplicaciones'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Nueva aplicación'));
        await tester.pumpAndSettle();

        final plotDropdown = find
            .descendant(
              of: find.byType(ApplicationFormSheet),
              matching: find.byType(DropdownButtonFormField<String>),
            )
            .first;
        await scrollAndPump(tester, plotDropdown);
        await tester.tap(plotDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Lote Uno').last);
        await tester.pumpAndSettle();

        final stageDropdown1 = find.widgetWithText(
          DropdownButtonFormField<String>,
          'Etapa *',
        );
        await scrollAndPump(tester, stageDropdown1);
        await tester.tap(stageDropdown1);
        await tester.pumpAndSettle();
        await tester.tap(find.text('6. Secante').last);
        await tester.pumpAndSettle();

        // Add Paraquat on line 1 (10 L needed via 1 L/ha * 10 ha; 5 L common prepaid only).
        await scrollAndPump(tester, filledButtonWithText('Agregar insumo'));
        await tester.tap(filledButtonWithText('Agregar insumo'));
        await tester.pumpAndSettle();

        await tester.tap(
          outlinedButtonWithText('Buscar producto (nombre o alias) *'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paraquat 200 SL (L)'));
        await tester.pumpAndSettle();

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Dosis (L/ha) *'),
          '1',
        );
        await tester.tap(filledButtonWithText('Guardar').last);
        await tester.pumpAndSettle();

        // Default policy = block; tapping Guardar must show safe error without closing.
        await tester.tap(filledButtonWithText('Guardar'));
        await tester.pumpAndSettle();

        expect(find.byType(ApplicationFormSheet), findsOneWidget);
        expect(find.textContaining('Stock insuficiente'), findsOneWidget);

        // Tap compact card to edit: enable common prepaid & pendingInvoice policy.
        final paraquatCard = find.text('Paraquat 200 SL (L)');
        await scrollAndPump(tester, paraquatCard);
        await tester.tap(paraquatCard);
        await tester.pumpAndSettle();

        final commonPrepaidSwitch = find.byType(SwitchListTile).first;
        await tester.ensureVisible(commonPrepaidSwitch);
        await tester.pumpAndSettle();
        await tester.tap(commonPrepaidSwitch);
        await tester.pumpAndSettle();

        final policyDropdown = find
            .byType(DropdownButtonFormField<StockShortagePolicy>)
            .first;
        await tester.ensureVisible(policyDropdown);
        await tester.pumpAndSettle();
        await tester.tap(policyDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Dejar pendiente de factura').last);
        await tester.pumpAndSettle();
        await tester.tap(filledButtonWithText('Guardar').last);
        await tester.pumpAndSettle();

        // Add dynamic second line in fixed quantity mode (2 L of Coadyuvante Pro).
        await scrollAndPump(tester, filledButtonWithText('Agregar insumo'));
        await tester.tap(filledButtonWithText('Agregar insumo'));
        await tester.pumpAndSettle();

        final secondPicker = outlinedButtonWithText(
          'Buscar producto (nombre o alias) *',
        );
        await tester.tap(secondPicker);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Coadyuvante Pro (L)'));
        await tester.pumpAndSettle();

        final fixedSegment = find.text('Cantidad fija').last;
        await tester.tap(fixedSegment);
        await tester.pumpAndSettle();

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '2',
        );
        await tester.tap(filledButtonWithText('Guardar').last);
        await tester.pumpAndSettle();

        // Preview reflects 5 L common prepaid (250.00 gross, 0 net) + 2 L paid (40.00 net) + 5 L shortage.
        expect(find.text('Con faltante'), findsWidgets);
        expect(find.text('Bs 290.00'), findsWidgets);
        expect(find.text('Bs 250.00'), findsWidgets);
        expect(find.text('Bs 40.00'), findsWidgets);

        await tester.tap(filledButtonWithText('Guardar'));
        await tester.pumpAndSettle();

        expect(find.byType(ApplicationFormSheet), findsNothing);
        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();
        expect(find.text('6. Secante'), findsOneWidget);
        expect(find.text('1 pendiente de factura'), findsOneWidget);
        expect(find.text('Prepagado -Bs 250.00'), findsOneWidget);
        expect(find.text('Bs 40.00'), findsOneWidget);

        // Create second application for Beto / Lote Dos / stage 2. Herbicida.
        await tester.tap(find.text('Nueva aplicación'));
        await tester.pumpAndSettle();

        final plotDropdown2 = find
            .descendant(
              of: find.byType(ApplicationFormSheet),
              matching: find.byType(DropdownButtonFormField<String>),
            )
            .first;
        await scrollAndPump(tester, plotDropdown2);
        await tester.tap(plotDropdown2);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Lote Dos').last);
        await tester.pumpAndSettle();

        final stageDropdown2 = find.widgetWithText(
          DropdownButtonFormField<String>,
          'Etapa *',
        );
        await scrollAndPump(tester, stageDropdown2);
        await tester.tap(stageDropdown2);
        await tester.pumpAndSettle();
        await tester.tap(find.text('2. Herbicida').last);
        await tester.pumpAndSettle();

        await scrollAndPump(tester, filledButtonWithText('Agregar insumo'));
        await tester.tap(filledButtonWithText('Agregar insumo'));
        await tester.pumpAndSettle();

        await tester.tap(
          outlinedButtonWithText('Buscar producto (nombre o alias) *'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Coadyuvante Pro (L)'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Cantidad fija'));
        await tester.pumpAndSettle();

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '5',
        );

        await scrollAndPump(tester, filledButtonWithText('Guardar').last);
        await tester.tap(filledButtonWithText('Guardar').last);
        await tester.pumpAndSettle();

        await scrollAndPump(tester, filledButtonWithText('Guardar').last);
        await tester.tap(filledButtonWithText('Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('6. Secante'), findsOneWidget);
        expect(find.text('2. Herbicida'), findsOneWidget);

        // Filter by producer Beto via Filtros modal -> only 2. Herbicida visible.
        await tester.tap(find.byIcon(Icons.tune_rounded));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(DropdownButtonFormField<String?>, 'Productor'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Beto').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
        await tester.pumpAndSettle();

        expect(find.text('2. Herbicida'), findsOneWidget);
        expect(find.text('6. Secante'), findsNothing);

        // Filter by stage 6. Secante while Beto is selected -> empty filtered state.
        await tester.tap(find.byIcon(Icons.tune_rounded));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(DropdownButtonFormField<String?>, 'Etapa'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('6. Secante').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
        await tester.pumpAndSettle();

        expect(find.text('Sin aplicaciones para los filtros'), findsOneWidget);

        await tester.ensureVisible(find.text('Limpiar filtros'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Limpiar filtros'));
        await tester.pumpAndSettle();

        expect(find.text('6. Secante'), findsOneWidget);
        expect(find.text('2. Herbicida'), findsOneWidget);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
