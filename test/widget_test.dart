import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/main.dart';

void main() {
  const mobileSize = Size(412, 915);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  NavigationBar readNavBar(WidgetTester tester) =>
      tester.widget<NavigationBar>(find.byType(NavigationBar));

  Future<void> pumpAgroHoyApp(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = mobileSize;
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
    await db.close();
    tester.view.reset();
  }

  testWidgets(
    'navigates all 5 Material 3 tabs and reaches Bodega Catalogo and Productores masters',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await pumpAgroHoyApp(tester, db);

        expect(find.byType(NavigationBar), findsOneWidget);
        for (final label in const [
          'Inicio',
          'Compras',
          'Aplicaciones',
          'Bodega',
          'Productores',
        ]) {
          expect(navLabel(label), findsOneWidget);
        }

        expect(readNavBar(tester).selectedIndex, 0);
        expect(find.text('Hoy'), findsWidgets);

        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();
        expect(readNavBar(tester).selectedIndex, 1);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Compras'),
          ),
          findsOneWidget,
        );

        await tester.tap(navLabel('Aplicaciones'));
        await tester.pumpAndSettle();
        expect(readNavBar(tester).selectedIndex, 2);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Aplicaciones'),
          ),
          findsOneWidget,
        );

        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();
        expect(readNavBar(tester).selectedIndex, 3);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Bodega'),
          ),
          findsOneWidget,
        );
        expect(find.text('Catálogo'), findsWidgets);

        await tester.tap(navLabel('Productores'));
        await tester.pumpAndSettle();
        expect(readNavBar(tester).selectedIndex, 4);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Productores'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Campañas'), findsWidgets);
        expect(find.textContaining('Lotes'), findsWidgets);

        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Catálogo').first);
        await tester.pumpAndSettle();

        expect(find.textContaining('Catálogo'), findsWidgets);
        expect(find.byType(TextField), findsWidgets);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets('searches canonical product by seeded alias in Catalogo', (
    WidgetTester tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());

    try {
      final glyphosateId = AppDatabase.newId();
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: glyphosateId,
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
              productoId: glyphosateId,
              alias: 'Roundup Full',
            ),
          );
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: AppDatabase.newId(),
              nombreCanonico: 'Atrazina 500 SC',
              unidad: 'L',
              categoria: 'HERBICIDA',
            ),
          );

      await pumpAgroHoyApp(tester, db);

      await tester.tap(navLabel('Bodega'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Catálogo').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('Glifosato 480 SL'), findsWidgets);
      expect(find.textContaining('Atrazina 500 SC'), findsWidgets);

      await tester.enterText(find.byType(TextField).first, 'Roundup');
      await tester.pumpAndSettle();

      expect(find.textContaining('Glifosato 480 SL'), findsWidgets);
      expect(find.textContaining('Roundup Full'), findsWidgets);
      expect(find.textContaining('Atrazina 500 SC'), findsNothing);
    } finally {
      await disposeAppAndDb(tester, db);
    }
  });
}
