import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/catalogo/domain/soy_catalog_seed.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'seedDefaultSoyCatalog inserts all 25 products + 17 aliases, is idempotent, and supports alias search',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = CatalogoRepository(db);

      final first = await repo.seedDefaultSoyCatalog();
      expect(first.insertedProducts, kDefaultSoyCatalogSeed.length);
      expect(first.insertedProducts, 25);
      expect(first.insertedAliases, 17);
      expect(first.skippedProducts, 0);

      final second = await repo.seedDefaultSoyCatalog();
      expect(second.insertedProducts, 0);
      expect(second.insertedAliases, 0);
      expect(second.skippedProducts, 25);

      final byHyoga = await repo.watchCatalogo(query: 'Hyoga').first;
      expect(byHyoga.map((e) => e.producto.nombreCanonico), ['Kaylar']);

      final byPortento = await repo.watchCatalogo(query: 'Portento').first;
      expect(byPortento.map((e) => e.producto.nombreCanonico), [
        'Benzoato al 20%',
      ]);

      final byGramason = await repo.watchCatalogo(query: 'Gramason').first;
      expect(byGramason.map((e) => e.producto.nombreCanonico), ['Paraquat']);
    },
  );

  for (final (label, themeBuilder) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    testWidgets(
      'CuadreHomePage renders 3-step onboarding at 360px ($label) and seeds soy catalog in 1 tap',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        final db = AppDatabase(NativeDatabase.memory());

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: themeBuilder(),
                home: const CuadreHomePage(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Inicio rápido en 3 pasos'), findsOneWidget);
          expect(find.text('Cargar catálogo básico de soya'), findsNWidgets(2));
          expect(
            find.text('Crear productores y primera campaña'),
            findsOneWidget,
          );
          expect(find.text('Empezar a anotar en el campo'), findsOneWidget);
          expect(tester.takeException(), isNull);

          final seedBtn = find.widgetWithText(
            FilledButton,
            'Cargar catálogo básico de soya',
          );
          await tester.ensureVisible(seedBtn);
          await tester.tap(seedBtn);
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pumpAndSettle();

          expect(
            find.text('25 productos listos en tu catálogo.'),
            findsOneWidget,
          );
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
}
