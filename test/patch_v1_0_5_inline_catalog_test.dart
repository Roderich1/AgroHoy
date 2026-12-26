import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/catalogo/presentation/alias_form_sheet.dart';
import 'package:agrohoy/features/catalogo/presentation/producto_form_sheet.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/product_picker_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'creates absent product Atrazina 90 inline from PurchaseFormSheet preserving note number and auto-selecting it at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        late Campana camp;
        await tester.runAsync(() async {
          final id = await CampanasRepository(db).createCampana(
            nombre: 'Inline Catálogo',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          camp = await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(id))).getSingle();
          await ComprasRepository(db).createSupplier(name: 'Proveedor Inline');
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () =>
                          showPurchaseFormSheet(context, campaign: camp),
                      child: const Text('Abrir compra'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir compra'));
        await tester.pumpAndSettle();

        await tester.tap(
          find.widgetWithText(DropdownButtonFormField<String>, 'Proveedor *'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Proveedor Inline').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nro. de nota *'),
          'NV-INLINE-1',
        );
        await tester.pumpAndSettle();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar ítem');
        await tester.ensureVisible(addItemBtn);
        await tester.pumpAndSettle();
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        final pickBtn = find.text('Buscar producto (nombre o alias) *');
        await tester.tap(pickBtn);
        await tester.pumpAndSettle();

        final searchField = find.descendant(
          of: find.byType(ProductPickerSheet),
          matching: find.byType(TextField),
        );
        await tester.enterText(searchField, 'Atrazina 90');
        await tester.pumpAndSettle();

        final createBtn = find.widgetWithText(
          FilledButton,
          'Crear "Atrazina 90"',
        );
        expect(createBtn, findsOneWidget);
        expect(tester.getSize(createBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(createBtn);
        await tester.pumpAndSettle();

        expect(find.byType(ProductoFormSheet), findsOneWidget);
        final nameField = find.descendant(
          of: find.byType(ProductoFormSheet),
          matching: find.widgetWithText(TextFormField, 'Nombre canónico *'),
        );
        final nameWidget = tester.widget<TextFormField>(nameField);
        expect(nameWidget.controller?.text, 'Atrazina 90');

        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(
              DropdownButtonFormField<String>,
              'Unidad base *',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('kg').last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(
              DropdownButtonFormField<String>,
              'Categoría *',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Herbicida').last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(FilledButton, 'Guardar'),
          ),
        );
        await tester.pumpAndSettle();

        // Picker closed automatically and product selected on Line 1.
        expect(find.byType(ProductPickerSheet), findsNothing);
        expect(find.text('Atrazina 90 (kg)'), findsOneWidget);

        // Note number was preserved in PurchaseFormSheet.
        final noteField = find.descendant(
          of: find.byType(PurchaseFormSheet),
          matching: find.widgetWithText(TextFormField, 'Nro. de nota *'),
        );
        expect(tester.widget<TextFormField>(noteField).controller?.text, 'NV-INLINE-1');

        final savedProducts = await tester.runAsync(
          () => db.select(db.productos).get(),
        );
        expect(savedProducts, hasLength(1));
        expect(savedProducts!.single.nombreCanonico, 'Atrazina 90');
        expect(savedProducts.single.unidad, 'kg');
        expect(savedProducts.single.categoria, 'HERBICIDA');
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
    'saves Roundup Full as alias of Glifosato granulado al 75% without duplicating productos at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        await tester.runAsync(() async {
          await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato granulado al 75%',
            unidad: 'kg',
            categoria: 'HERBICIDA',
          );
        });

        Producto? returnedProduct;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        returnedProduct = await showProductPickerSheet(context);
                      },
                      child: const Text('Elegir producto'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Elegir producto'));
        await tester.pumpAndSettle();

        final searchField = find.descendant(
          of: find.byType(ProductPickerSheet),
          matching: find.byType(TextField),
        );
        await tester.enterText(searchField, 'Roundup Full');
        await tester.pumpAndSettle();

        final aliasBtn = find.widgetWithText(
          OutlinedButton,
          'Guardar "Roundup Full" como alias',
        );
        expect(aliasBtn, findsOneWidget);
        expect(tester.getSize(aliasBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(aliasBtn);
        await tester.pumpAndSettle();

        expect(find.byType(AliasFormSheet), findsOneWidget);
        final aliasField = find.descendant(
          of: find.byType(AliasFormSheet),
          matching: find.widgetWithText(
            TextFormField,
            'Nombre comercial / alias *',
          ),
        );
        expect(
          tester.widget<TextFormField>(aliasField).controller?.text,
          'Roundup Full',
        );

        await tester.tap(
          find.descendant(
            of: find.byType(AliasFormSheet),
            matching: find.widgetWithText(FilledButton, 'Guardar'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ProductPickerSheet), findsNothing);
        expect(returnedProduct?.nombreCanonico, 'Glifosato granulado al 75%');

        final products = await tester.runAsync(
          () => db.select(db.productos).get(),
        );
        expect(products, hasLength(1));

        // Re-open picker and search Roundup Full -> shows canonical product.
        await tester.tap(find.text('Elegir producto'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.descendant(
            of: find.byType(ProductPickerSheet),
            matching: find.byType(TextField),
          ),
          'Roundup Full',
        );
        await tester.pumpAndSettle();
        expect(find.text('Glifosato granulado al 75% (kg)'), findsOneWidget);
        expect(find.textContaining('Roundup Full'), findsWidgets);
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
    'shows Nuevo producto and footer + Crear "Glifosato" on partial match and creates Glifosato líquido 48% at 360x800',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());
      try {
        await tester.runAsync(() async {
          await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato granulado al 75%',
            unidad: 'kg',
            categoria: 'HERBICIDA',
          );
        });

        Producto? returnedProduct;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        returnedProduct = await showProductPickerSheet(context);
                      },
                      child: const Text('Elegir producto'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Elegir producto'));
        await tester.pumpAndSettle();

        final searchField = find.descendant(
          of: find.byType(ProductPickerSheet),
          matching: find.byType(TextField),
        );
        await tester.enterText(searchField, 'Glifosato');
        await tester.pumpAndSettle();

        expect(find.text('Glifosato granulado al 75% (kg)'), findsOneWidget);
        expect(find.text('Nuevo producto'), findsOneWidget);
        final footerCreate = find.widgetWithText(
          OutlinedButton,
          '+ Crear "Glifosato"',
        );
        expect(footerCreate, findsOneWidget);
        expect(tester.getSize(footerCreate).height, greaterThanOrEqualTo(48));

        await tester.tap(footerCreate);
        await tester.pumpAndSettle();

        final nameField = find.descendant(
          of: find.byType(ProductoFormSheet),
          matching: find.widgetWithText(TextFormField, 'Nombre canónico *'),
        );
        await tester.enterText(nameField, 'Glifosato líquido 48%');

        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(
              DropdownButtonFormField<String>,
              'Unidad base *',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('L').last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(
              DropdownButtonFormField<String>,
              'Categoría *',
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Herbicida').last);
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byType(ProductoFormSheet),
            matching: find.widgetWithText(FilledButton, 'Guardar'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ProductPickerSheet), findsNothing);
        expect(returnedProduct?.nombreCanonico, 'Glifosato líquido 48%');
        expect(returnedProduct?.unidad, 'L');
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
