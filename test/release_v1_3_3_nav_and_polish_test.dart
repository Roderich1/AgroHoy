import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/app_segmented_control.dart';
import 'package:agrohoy/core/widgets/campaign_app_bar_title.dart';
import 'package:agrohoy/core/widgets/section_header.dart';
import 'package:agrohoy/core/widgets/soft_icon_box.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/presentation/productores_hub_page.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/presentation/compras_page.dart';
import 'package:agrohoy/features/inventario/presentation/bodega_page.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_diagnostics_page.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Future<({AppDatabase db, String campaignId})> seedDb(
    WidgetTester tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    late String campId;
    await tester.runAsync(() async {
      final campanas = CampanasRepository(db);
      campId = await campanas.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      await campanas.createCampana(
        nombre: 'Verano 2026',
        estado: CampanaEstados.planificada,
        fechaInicio: '2026-10-01',
      );
      final prodId = await campanas.createProductor(
        nombre: 'Ana Mendoza',
        telefono: '70012345',
      );
      await campanas.createLote(
        campanaId: campId,
        productorId: prodId,
        nombreLote: 'Lote Norte',
        hectareasScale2: 1500,
      );
      await CatalogoRepository(db).createProducto(
        nombreCanonico: 'Glifosato 75%',
        unidad: 'kg',
        categoria: 'HERBICIDA',
      );
      await CashLedgerRepository(db).recordMovement(
        campaignId: campId,
        category: CashCategory.openingBalance,
        date: '2026-05-01',
        description: 'Saldo inicial',
        grossCents: 250000,
      );
      await FieldNotesRepository(db).createNote(
        campaignId: campId,
        date: '2026-05-03',
        note: 'Comprar flete para soya',
        estimatedAmountCents: 45000,
      );
    });
    return (db: db, campaignId: campId);
  }

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Future<void> pumpScaled(
    WidgetTester tester,
    AppDatabase db, {
    required Widget child,
    ThemeData? theme,
    double textScale = 1.0,
    bool wrapMaterial = true,
  }) async {
    tester.view.physicalSize = narrowSize;
    tester.view.devicePixelRatio = 1.0;

    final inner = wrapMaterial
        ? MaterialApp(
            theme: theme ?? AppTheme.light(),
            home: child,
          )
        : child;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MediaQuery(
          data: MediaQueryData(
            size: narrowSize,
            textScaler: TextScaler.linear(textScale),
          ),
          child: inner,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'AppShell uses compact icon-only NavigationBar with tooltips and no overflow at 360px & 1.3x text',
    (tester) async {
      final seeded = await seedDb(tester);
      try {
        await pumpScaled(
          tester,
          seeded.db,
          child: const AgroHoyApp(),
          textScale: 1.3,
          wrapMaterial: false,
        );

        final navBarFinder = find.byType(NavigationBar);
        expect(navBarFinder, findsOneWidget);
        final navBar = tester.widget<NavigationBar>(navBarFinder);
        expect(
          navBar.labelBehavior,
          NavigationDestinationLabelBehavior.alwaysHide,
        );
        expect(tester.getSize(navBarFinder).height, 60);

        for (final label in const [
          'Inicio',
          'Compras',
          'Aplicaciones',
          'Bodega',
          'Productores',
        ]) {
          expect(
            find.descendant(
              of: navBarFinder,
              matching: find.byTooltip(label),
            ),
            findsOneWidget,
          );
        }

        // Hidden text labels must not paint visibly inside NavigationBar
        // (Material 3 wraps alwaysHide labels in FadeTransition(0.0) / clipped Align).
        for (final hiddenLabel in const ['Aplicaciones', 'Productores']) {
          final finder = find.descendant(
            of: navBarFinder,
            matching: find.text(hiddenLabel),
          );
          for (final element in finder.evaluate()) {
            final fadeOpacities = find
                .ancestor(
                  of: find.byWidget(element.widget),
                  matching: find.byType(FadeTransition),
                )
                .evaluate()
                .map((e) => (e.widget as FadeTransition).opacity.value);
            final size = element.size ?? Size.zero;
            final isHidden =
                size.height == 0 ||
                fadeOpacities.any((opacity) => opacity == 0.0);
            expect(
              isHidden,
              isTrue,
              reason: '$hiddenLabel should not be visibly painted in alwaysHide NavigationBar',
            );
          }
          expect(finder.hitTestable(), findsNothing);
        }

        // Navigate across all 5 branches with 1.3x text scale.
        for (final label in const [
          'Compras',
          'Aplicaciones',
          'Bodega',
          'Productores',
          'Inicio',
        ]) {
          await tester.tap(
            find.descendant(
              of: navBarFinder,
              matching: find.byTooltip(label),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      } finally {
        await disposeWidget(tester, seeded.db);
      }
    },
  );

  testWidgets(
    'AppSegmentedControl switches views cleanly at 360px & 1.3x text in Aplicaciones, Bodega, and Productores',
    (tester) async {
      final seeded = await seedDb(tester);
      try {
        // AplicacionesPage
        await pumpScaled(
          tester,
          seeded.db,
          child: const AplicacionesPage(),
          textScale: 1.3,
        );
        final segPredicate = find.byWidgetPredicate(
          (w) => w is AppSegmentedControl,
        );
        expect(segPredicate, findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);
        expect(tester.getSize(segPredicate).height, greaterThanOrEqualTo(48));
        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // BodegaPage
        await pumpScaled(
          tester,
          seeded.db,
          child: const BodegaPage(),
          textScale: 1.3,
        );
        expect(segPredicate, findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);
        expect(tester.getSize(segPredicate).height, greaterThanOrEqualTo(48));
        await tester.tap(find.text('Movimientos'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // ProductoresHubPage (3 options on a single row at 360px + 1.3x text)
        await pumpScaled(
          tester,
          seeded.db,
          child: const ProductoresHubPage(),
          textScale: 1.3,
        );
        expect(segPredicate, findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);
        expect(tester.getSize(segPredicate).height, greaterThanOrEqualTo(48));
        expect(find.text('Productores'), findsWidgets);
        expect(find.text('Campañas'), findsOneWidget);
        expect(find.text('Lotes'), findsOneWidget);
        await tester.tap(find.text('Campañas'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lotes'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, seeded.db);
      }
    },
  );

  testWidgets(
    'CashLedgerPage TabBar is scrollable and ComprasPage AppBar fits Proveedores compactly at 360px & 1.3x text',
    (tester) async {
      final seeded = await seedDb(tester);
      try {
        await pumpScaled(
          tester,
          seeded.db,
          child: CashLedgerPage(initialCampaignId: seeded.campaignId),
          textScale: 1.3,
        );
        final tabBar = tester.widget<TabBar>(find.byType(TabBar));
        expect(tabBar.isScrollable, isTrue);
        expect(tabBar.tabAlignment, TabAlignment.start);
        expect(tester.takeException(), isNull);

        await pumpScaled(
          tester,
          seeded.db,
          child: ComprasPage(initialCampaignId: seeded.campaignId),
          textScale: 1.3,
        );
        final suppliersBtn = find.widgetWithText(TextButton, 'Proveedores');
        expect(suppliersBtn, findsOneWidget);
        expect(tester.getSize(suppliersBtn).height, greaterThanOrEqualTo(48));
        expect(find.byTooltip('Escanear nota'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, seeded.db);
      }
    },
  );

  for (final mode in const [
    (label: 'light', dark: false),
    (label: 'dark', dark: true),
  ]) {
    testWidgets(
      'FieldNotesInboxPage and SyncDiagnosticsPage use v1.3.x UI kit without overflow at 360px (${mode.label})',
      (tester) async {
        final seeded = await seedDb(tester);
        try {
          final theme = mode.dark ? AppTheme.dark() : AppTheme.light();

          await pumpScaled(
            tester,
            seeded.db,
            theme: theme,
            child: FieldNotesInboxPage(initialCampaignId: seeded.campaignId),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Comprar flete para soya'), findsOneWidget);
          expect(find.text('Bs 450.00'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await pumpScaled(
            tester,
            seeded.db,
            theme: theme,
            child: const SyncDiagnosticsPage(),
          );
          expect(find.byType(SectionHeader), findsWidgets);
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Solo en este teléfono'), findsOneWidget);
          expect(
            find.text('No hay conflictos pendientes de revisión.'),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, seeded.db);
        }
      },
    );
  }
}
