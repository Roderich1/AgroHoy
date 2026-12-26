import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/purchase_photo_store.dart';
import 'package:agrohoy/features/compras/presentation/compras_providers.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/main.dart';

class _CancelableFakePhotoStore extends PurchasePhotoStore {
  int pickCalls = 0;
  int persistCalls = 0;
  XFile? nextFile;

  @override
  Future<XFile?> pickImage(ImageSource source) async {
    pickCalls += 1;
    return nextFile;
  }

  @override
  Future<String> persistPickedImage(XFile pickedFile) async {
    persistCalls += 1;
    return super.persistPickedImage(pickedFile);
  }
}

void main() {
  const mobileSize = Size(412, 915);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  Finder outlinedButtonWithText(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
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

  Future<void> pumpApp(
    WidgetTester tester,
    AppDatabase db, {
    PurchasePhotoStore? photoStore,
  }) async {
    tester.view.physicalSize = mobileSize;
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          if (photoStore != null)
            purchasePhotoStoreProvider.overrideWithValue(photoStore),
        ],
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
    'shows Compras tabs, supplier modal, discrepancy badge, and marks pending item received',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final supplierId = AppDatabase.newId();
          final productId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-06-01',
                ),
              );
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierId,
                  nombre: 'Agropecuaria Salinas',
                  telefono: const Value('70012345'),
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

          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-100',
              date: '2026-06-10',
              declaredCents: 10000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 10000,
                  unitPriceOriginal: 800000,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.porRecoger,
                ),
              ],
            ),
          );
        });

        await pumpApp(tester, db);
        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Compras'),
          ),
          findsOneWidget,
        );
        expect(find.text('Notas'), findsOneWidget);
        expect(find.text('Por Recoger'), findsOneWidget);
        expect(find.text('Devoluciones'), findsOneWidget);
        expect(find.text('Terceros por Cobrar'), findsOneWidget);
        expect(find.text('Nueva nota'), findsOneWidget);
        expect(find.text('Proveedores'), findsOneWidget);

        expect(find.text('Nota NV-100'), findsOneWidget);
        expect(find.text('Discrepancia > 0.50 Bs'), findsOneWidget);

        await tester.tap(find.text('Proveedores'));
        await tester.pumpAndSettle();
        expect(find.text('Nuevo proveedor'), findsOneWidget);
        expect(find.text('Agropecuaria Salinas'), findsWidgets);

        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Por Recoger'));
        await tester.pumpAndSettle();
        expect(find.text('Glifosato 480 SL'), findsOneWidget);
        expect(find.text('Marcar recibido'), findsOneWidget);

        await tester.tap(find.text('Marcar recibido'));
        await tester.pumpAndSettle();

        expect(find.text('Sin insumos por recoger'), findsOneWidget);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'creates purchase via Nueva nota with alias search, preview discrepancy, and picker cancel without writes',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final photoStore = _CancelableFakePhotoStore();

      try {
        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final supplierId = AppDatabase.newId();
          final productId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-06-01',
                ),
              );
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierId,
                  nombre: 'AgroBig DATA',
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
        });

        await pumpApp(tester, db, photoStore: photoStore);
        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Nueva nota'));
        await tester.pumpAndSettle();

        expect(find.text('Nueva nota de compra'), findsOneWidget);
        expect(find.text('Cámara'), findsOneWidget);
        expect(find.text('Galería'), findsOneWidget);

        final galleryBtn = outlinedButtonWithText('Galería');
        expect(galleryBtn, findsOneWidget);
        await scrollAndPump(tester, galleryBtn);
        await tester.tap(galleryBtn);
        await tester.pumpAndSettle();
        expect(photoStore.pickCalls, 1);
        expect(photoStore.persistCalls, 0);

        final supplierDropdown = find
            .descendant(
              of: find.byType(PurchaseFormSheet),
              matching: find.byType(DropdownButtonFormField<String>),
            )
            .first;
        await scrollAndPump(tester, supplierDropdown);
        await tester.tap(supplierDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('AgroBig DATA').last);
        await tester.pumpAndSettle();

        final noteField = find.widgetWithText(TextFormField, 'Nro. de nota *');
        await enterTextAndUnfocus(tester, noteField, 'NV-200');

        final declaredField = find.widgetWithText(
          TextFormField,
          'Total declarado (Bs) *',
        );
        await enterTextAndUnfocus(tester, declaredField, '100.00');

        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar ítem');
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
        expect(searchField, findsOneWidget);
        await tester.enterText(searchField, 'Roundup');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final productOption = find.text('Glifosato 480 SL (L)');
        expect(productOption, findsOneWidget);
        await tester.tap(productOption);
        await tester.pumpAndSettle();

        expect(outlinedButtonWithText('Glifosato 480 SL (L)'), findsOneWidget);

        final qtyField = find.widgetWithText(TextFormField, 'Cantidad (L) *');
        await enterTextAndUnfocus(tester, qtyField, '1');

        final priceField = find.widgetWithText(
          TextFormField,
          'Precio unit. (Bs) *',
        );
        await enterTextAndUnfocus(tester, priceField, '80.00');

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Sticky summary bar shows discrepancy; tap to inspect audit modal.
        expect(find.text('1 ítem · Calc: Bs 80.00'), findsOneWidget);
        await tester.tap(find.text('1 ítem · Calc: Bs 80.00'));
        await tester.pumpAndSettle();
        expect(find.text('Discrepancia > 0.50 Bs'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Cerrar'));
        await tester.pumpAndSettle();

        final cashSwitch = find.widgetWithText(
          SwitchListTile,
          'Registrar también en Caja Común',
        );
        await scrollAndPump(tester, cashSwitch);
        expect(tester.widget<SwitchListTile>(cashSwitch).value, isFalse);
        await tester.tap(cashSwitch);
        await tester.pumpAndSettle();
        expect(tester.widget<SwitchListTile>(cashSwitch).value, isTrue);

        final saveBtn = find.ancestor(
          of: find.text('Guardar nota'),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        );
        expect(saveBtn, findsOneWidget);
        await scrollAndPump(tester, saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(find.text('Nota NV-200'), findsOneWidget);
        expect(find.text('Discrepancia > 0.50 Bs'), findsOneWidget);
        expect(photoStore.persistCalls, 0);
        await tester.runAsync(() async {
          final movement = await db.select(db.cajaMovimientos).getSingle();
          final note = await db.select(db.notasCompra).getSingle();
          expect(movement.origenTabla, 'notas_compra');
          expect(movement.origenId, note.id);
          expect(movement.montoBrutoBs, 8000);
        });
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
