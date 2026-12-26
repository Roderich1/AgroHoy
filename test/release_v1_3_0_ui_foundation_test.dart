import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/app_search_filter_bar.dart';
import 'package:agrohoy/core/widgets/campaign_app_bar_title.dart';
import 'package:agrohoy/core/widgets/grouped_menu_card.dart';
import 'package:agrohoy/core/widgets/section_header.dart';
import 'package:agrohoy/core/widgets/soft_icon_box.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_diagnostics_page.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_providers.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  testWidgets(
    '1. AppShell hides sync banner in normal states, shows SyncStatusActionButton, and reveals alert banner on error',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          await CampanasRepository(db).createCampana(
            nombre: 'Verano 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('shell-normal'),
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        // Normal pending/offline state: top banner stays collapsed.
        expect(find.text('Sincronizar'), findsNothing);

        final syncAction = find.byKey(
          const ValueKey<String>('sync-status-action'),
        );
        expect(syncAction, findsOneWidget);
        final size = tester.getSize(syncAction);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);

        // Tap cloud icon -> opens SyncDiagnosticsPage.
        await tester.tap(syncAction);
        await tester.pumpAndSettle();
        expect(find.byType(SyncDiagnosticsPage), findsOneWidget);

        // Error state: alert banner automatically appears in AppShell.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('shell-error'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              syncStatusSnapshotProvider.overrideWithValue(
                const SyncStatusSnapshot(
                  state: SyncIndicatorState.error,
                  pendingChanges: 2,
                ),
              ),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Sincronizar'), findsOneWidget);
        expect(find.textContaining('Error'), findsWidgets);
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
    '2. AppSearchFilterBar handles search/clear, badge count, and removable chips at 360x800 in light and dark modes',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        final controller = TextEditingController();
        var latestQuery = '';
        var filterOpened = 0;
        var clearedAll = 0;
        var chipDeleted = 0;

        try {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(16),
                  child: StatefulBuilder(
                    builder: (context, setState) => AppSearchFilterBar(
                      controller: controller,
                      onChanged: (v) => setState(() => latestQuery = v),
                      onOpenFilters: () => filterOpened++,
                      activeFilterCount: 2,
                      activeFilterChips: [
                        ActiveFilterChipData(
                          label: 'Con diferencia',
                          onDeleted: () => chipDeleted++,
                        ),
                        ActiveFilterChipData(
                          label: 'USD',
                          onDeleted: () => chipDeleted++,
                        ),
                      ],
                      onClearAllFilters: () => clearedAll++,
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('2'), findsOneWidget);
          expect(find.text('Con diferencia'), findsOneWidget);
          expect(find.text('USD'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.enterText(find.byType(TextField), 'Glifosato');
          await tester.pumpAndSettle();
          expect(latestQuery, 'Glifosato');
          expect(find.byTooltip('Limpiar búsqueda'), findsOneWidget);

          await tester.tap(find.byTooltip('Limpiar búsqueda'));
          await tester.pumpAndSettle();
          expect(controller.text, isEmpty);
          expect(latestQuery, isEmpty);

          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pumpAndSettle();
          expect(filterOpened, 1);

          final chipsScrollable = find.descendant(
            of: find.descendant(
              of: find.byType(AppSearchFilterBar),
              matching: find.byType(ListView),
            ),
            matching: find.byType(Scrollable),
          );
          await tester.scrollUntilVisible(
            find.text('Limpiar'),
            120,
            scrollable: chipsScrollable,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Limpiar'));
          await tester.pumpAndSettle();
          expect(clearedAll, 1);

          await tester.scrollUntilVisible(
            find.widgetWithText(InputChip, 'USD'),
            -120,
            scrollable: chipsScrollable,
          );
          await tester.pumpAndSettle();
          await tester.tap(
            find.descendant(
              of: find.widgetWithText(InputChip, 'USD'),
              matching: find.byType(Icon),
            ),
          );
          await tester.pumpAndSettle();
          expect(chipDeleted, 1);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
        }
      }
    },
  );

  testWidgets(
    '3. CampaignAppBarTitle shows clean subtitle for 1 campaign and opens modal selector for 2+ campaigns at 360x800',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final camp1 = Campana(
        id: 'c1',
        syncStatus: 'PENDING',
        updatedAt: 1,
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
        createdAt: 1,
      );
      final camp2 = Campana(
        id: 'c2',
        syncStatus: 'PENDING',
        updatedAt: 2,
        nombre: 'Verano 2026-2027 Campaña Larga',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-11-01',
        createdAt: 2,
      );

      // Single campaign -> clean non-interactive subtitle.
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            appBar: AppBar(
              title: CampaignAppBarTitle(
                title: 'Compras',
                campaigns: [camp1],
                selectedCampaign: camp1,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Compras'), findsOneWidget);
      expect(find.text('Invierno 2026'), findsOneWidget);
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
      expect(tester.takeException(), isNull);

      // Multiple campaigns -> tapping opens modal picker.
      String? pickedId;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            appBar: AppBar(
              title: CampaignAppBarTitle(
                title: 'Compras',
                campaigns: [camp1, camp2],
                selectedCampaign: camp1,
                onSelected: (id) => pickedId = id,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsOneWidget);

      await tester.tap(find.text('Invierno 2026'));
      await tester.pumpAndSettle();
      expect(find.text('Seleccionar campaña'), findsOneWidget);

      await tester.tap(find.text('Verano 2026-2027 Campaña Larga'));
      await tester.pumpAndSettle();
      expect(pickedId, 'c2');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '4. GroupedMenuCard, SectionHeader, and SoftIconBox render cleanly in light/dark modes with >=48dp touch targets',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final theme in [AppTheme.light(), AppTheme.dark()]) {
        var tapped = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const SectionHeader(
                    title: 'Herramientas',
                    subtitle: 'Accesos rápidos de cierre',
                  ),
                  const SizedBox(height: 10),
                  GroupedMenuCard(
                    items: [
                      GroupedMenuItem(
                        icon: Icons.grain_outlined,
                        title: 'Ventas y rentabilidad',
                        subtitle: 'Liquidaciones de cosecha',
                        onTap: () => tapped++,
                      ),
                      GroupedMenuItem(
                        icon: Icons.account_balance_wallet_outlined,
                        title: 'Caja común',
                        onTap: () {},
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Herramientas'), findsOneWidget);
        expect(find.text('Accesos rápidos de cierre'), findsOneWidget);
        expect(find.byType(SoftIconBox), findsNWidgets(2));

        final tileFinder = find.widgetWithText(
          ListTile,
          'Ventas y rentabilidad',
        );
        expect(tester.getSize(tileFinder).height, greaterThanOrEqualTo(48));
        await tester.tap(tileFinder);
        await tester.pumpAndSettle();
        expect(tapped, 1);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
