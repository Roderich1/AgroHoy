import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/app_search_filter_bar.dart';
import 'package:agrohoy/core/widgets/campaign_app_bar_title.dart';
import 'package:agrohoy/core/widgets/section_header.dart';
import 'package:agrohoy/core/widgets/soft_icon_box.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/data/producer_notebook_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/domain/producer_notebook_summary.dart';
import 'package:agrohoy/features/campanas/presentation/producer_notebook_page.dart';
import 'package:agrohoy/features/campanas/presentation/productores_hub_page.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/catalogo/presentation/catalogo_page.dart';
import 'package:agrohoy/features/catalogo/presentation/producto_form_sheet.dart';
import 'package:agrohoy/features/conciliacion/presentation/campaign_closing_hub_page.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_costs_page.dart';
import 'package:agrohoy/features/exportacion/presentation/export_backup_page.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _SeededData = ({
  AppDatabase db,
  String campaignId,
  String secondCampaignId,
  String producerId,
  ProducerNotebookSummary notebookSummary,
});

void main() {
  const narrowSize = Size(360, 800);

  Future<_SeededData> seedDatabase(WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    late String camp1;
    late String camp2;
    late String anaId;
    late ProducerNotebookSummary summary;

    await tester.runAsync(() async {
      final campanas = CampanasRepository(db);
      camp1 = await campanas.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      camp2 = await campanas.createCampana(
        nombre: 'Verano 2026',
        estado: CampanaEstados.planificada,
        fechaInicio: '2026-10-01',
      );
      anaId = await campanas.createProductor(
        nombre: 'Ana Mendoza',
        telefono: '70012345',
      );
      final plotId = await campanas.createLote(
        campanaId: camp1,
        productorId: anaId,
        nombreLote: 'Lote Norte',
        hectareasScale2: 1000, // 10.00 ha
      );

      final catalogo = CatalogoRepository(db);
      final glifoId = await catalogo.createProducto(
        nombreCanonico: 'Glifosato 75%',
        unidad: 'kg',
        categoria: 'HERBICIDA',
      );
      await catalogo.createAlias(productoId: glifoId, alias: 'Roundup');

      await VentasRepository(db).createLiquidation(
        SaleLiquidationDraft(
          campaignId: camp1,
          industry: 'Gravetal',
          pricePerTonneScale4: 25000000,
          printedTotalCents: 6250000,
          items: [
            GrainDeliveryItemDraft(
              plotId: plotId,
              producerId: anaId,
              entryDate: '2026-08-15',
              guideNumber: 'GR-25',
              netWeightKgScale4: 250000000, // 25,000 kg => 2.50 TN/ha
              discountKgScale4: 0,
            ),
          ],
        ),
      );

      final cash = CashLedgerRepository(db);
      await cash.recordMovement(
        campaignId: camp1,
        category: CashCategory.openingBalance,
        date: '2026-05-01',
        description: 'Apertura caja',
        grossCents: 500000,
      );
      await cash.recordMovement(
        campaignId: camp1,
        category: CashCategory.personalExpense,
        date: '2026-05-05',
        description: 'Gasto menor',
        grossCents: 45000,
      );

      await OperatingCostsRepository(db).save(
        OperatingCostDraft(
          campaignId: camp1,
          date: '2026-06-01',
          kind: OperatingCostKind.grainFreight,
          detail: 'Flete silo',
          recordingMode: OperatingCostRecordingMode.directAmount,
          originalUnitPriceScale4: 12000000,
          allocationBasis: OperatingAllocationBasis.direct,
          producerIds: {anaId},
        ),
      );

      summary = await ProducerNotebookRepository(db).loadSummary(
        campaignId: camp1,
        producerId: anaId,
      );
    });

    return (
      db: db,
      campaignId: camp1,
      secondCampaignId: camp2,
      producerId: anaId,
      notebookSummary: summary,
    );
  }

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Future<void> pumpThemed(
    WidgetTester tester,
    _SeededData seeded, {
    required ThemeData theme,
    required Widget home,
  }) async {
    tester.view.physicalSize = narrowSize;
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(seeded.db),
          producerNotebookSummaryProvider((
            campaignId: seeded.campaignId,
            producerId: seeded.producerId,
          )).overrideWith((_) async => seeded.notebookSummary),
        ],
        child: MaterialApp(theme: theme, home: home),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final mode in const [
    (label: 'light', dark: false),
    (label: 'dark', dark: true),
  ]) {
    ThemeData themeFor() => mode.dark ? AppTheme.dark() : AppTheme.light();

    testWidgets(
      'ProductoresHubPage and ProducerNotebookPage render cleanly at 360px (${mode.label})',
      (tester) async {
        final seeded = await seedDatabase(tester);
        try {
          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: const ProductoresHubPage(),
          );
          expect(find.byType(AppSearchFilterBar), findsOneWidget);
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Ana Mendoza'), findsOneWidget);
          expect(find.text('Activo'), findsNothing);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Campañas'));
          await tester.pumpAndSettle();
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Invierno 2026'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Lotes'));
          await tester.pumpAndSettle();
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Lote Norte'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: ProducerNotebookPage(
              producerId: seeded.producerId,
              initialCampaignId: seeded.campaignId,
            ),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.text('Saldo neto hoy'), findsOneWidget);
          expect(find.text('A favor'), findsOneWidget);
          expect(find.text('2.50 TN/ha'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, seeded.db);
        }
      },
    );

    testWidgets(
      'CatalogoPage renders AppSearchFilterBar, SoftIconBox and tap-to-edit at 360px (${mode.label})',
      (tester) async {
        final seeded = await seedDatabase(tester);
        try {
          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: const CatalogoPage(),
          );
          expect(find.byType(AppSearchFilterBar), findsOneWidget);
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Glifosato 75%'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Glifosato 75%'));
          await tester.pumpAndSettle();
          expect(find.byType(ProductoFormSheet), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, seeded.db);
        }
      },
    );

    testWidgets(
      'VentasPage, CashLedgerPage and OperatingCostsPage use CampaignAppBarTitle and clean cards at 360px (${mode.label})',
      (tester) async {
        final seeded = await seedDatabase(tester);
        try {
          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: VentasPage(initialCampaignId: seeded.campaignId),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.byType(DropdownButtonFormField<String>), findsNothing);
          expect(find.byType(SectionHeader), findsWidgets);
          expect(find.text('2.50 TN/ha'), findsWidgets);
          expect(tester.takeException(), isNull);

          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: CashLedgerPage(initialCampaignId: seeded.campaignId),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.byType(DropdownButtonFormField<String>), findsNothing);
          expect(find.text('Saldo disponible'), findsOneWidget);
          expect(find.byIcon(Icons.north_east_rounded), findsOneWidget);
          await tester.scrollUntilVisible(
            find.byIcon(Icons.south_west_rounded),
            200,
            scrollable: find
                .descendant(
                  of: find.byType(ListView),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.south_west_rounded), findsOneWidget);
          expect(tester.takeException(), isNull);

          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: OperatingCostsPage(initialCampaignId: seeded.campaignId),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.byType(DropdownButtonFormField<String>), findsNothing);
          expect(find.byType(SoftIconBox), findsWidgets);
          expect(find.text('Flete silo'), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, seeded.db);
        }
      },
    );

    testWidgets(
      'CampaignClosingHubPage and ExportBackupPage render CampaignAppBarTitle, SectionHeader and >=48dp buttons at 360px (${mode.label})',
      (tester) async {
        final seeded = await seedDatabase(tester);
        try {
          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: CampaignClosingHubPage(initialCampaignId: seeded.campaignId),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.byType(SectionHeader), findsWidgets);
          expect(find.byType(DropdownButtonFormField<String>), findsNothing);
          expect(tester.takeException(), isNull);

          await pumpThemed(
            tester,
            seeded,
            theme: themeFor(),
            home: ExportBackupPage(initialCampaignId: seeded.campaignId),
          );
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CampaignAppBarTitle),
            ),
            findsOneWidget,
          );
          expect(find.byType(SectionHeader), findsWidgets);
          expect(
            find.widgetWithText(DropdownButtonFormField<String>, 'Campaña'),
            findsNothing,
          );
          expect(
            find.widgetWithText(DropdownButtonFormField<String>, 'Productor'),
            findsOneWidget,
          );
          final excelBtn = find.widgetWithText(
            FilledButton,
            'Exportar Excel (.xlsx)',
          );
          await tester.ensureVisible(excelBtn);
          expect(tester.getSize(excelBtn).height, greaterThanOrEqualTo(48));
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, seeded.db);
        }
      },
    );
  }
}
