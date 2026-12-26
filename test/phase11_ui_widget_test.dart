import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_costs_page.dart';
import 'package:agrohoy/features/exportacion/data/integral_report_export_service.dart';
import 'package:agrohoy/features/exportacion/presentation/export_backup_page.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AppDatabase db, String campaignId, String anaId, String betoId})>
  seedCampaign(WidgetTester tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    late String campaignId;
    late String anaId;
    late String betoId;
    await tester.runAsync(() async {
      final repo = CampanasRepository(db);
      campaignId = await repo.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      anaId = await repo.createProductor(nombre: 'Ana');
      betoId = await repo.createProductor(nombre: 'Beto');
      await repo.createLote(
        campanaId: campaignId,
        productorId: anaId,
        nombreLote: 'Lote Norte',
        hectareasScale2: 1000, // 10.00 ha
      );
      await repo.createLote(
        campanaId: campaignId,
        productorId: betoId,
        nombreLote: 'Lote Sur',
        hectareasScale2: 3000, // 30.00 ha
      );
    });
    return (db: db, campaignId: campaignId, anaId: anaId, betoId: betoId);
  }

  void setMobileViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
  }

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  testWidgets(
    'OperatingCostsPage registers cost by hectares and updates VentasPage real net margin at 360px',
    (tester) async {
      setMobileViewport(tester);
      final seeded = await seedCampaign(tester);
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(seeded.db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: OperatingCostsPage(initialCampaignId: seeded.campaignId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.widgetWithText(FloatingActionButton, 'Nuevo costo'),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Detalle'),
          'Flete a silo',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (TN)'),
          '10',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs)'),
          '100',
        );
        await tester.pumpAndSettle();

        // Live preview: 1000.00 split 10ha/30ha => Ana 250.00, Beto 750.00
        expect(find.text('Bs 250.00'), findsOneWidget);
        expect(find.text('Bs 750.00'), findsOneWidget);

        final saveCostBtn = find.widgetWithText(FilledButton, 'Guardar costo');
        await tester.ensureVisible(saveCostBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveCostBtn);
        await tester.pumpAndSettle();

        expect(find.text('Flete a silo'), findsOneWidget);
        expect(find.text('Total: Bs 1000.00'), findsOneWidget);
        expect(tester.takeException(), isNull);

        late CampaignProfitabilityReport report;
        await tester.runAsync(() async {
          report = await VentasRepository(seeded.db)
              .getCampaignProfitability(seeded.campaignId);
        });
        expect(report.totalOperatingCostCents, 100000);
        expect(report.totalRealNetMarginCents, -100000);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(seeded.db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: VentasPage(initialCampaignId: seeded.campaignId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Costos operativos'), findsWidgets);
        expect(
          find.text('Margen técnico del cultivo (con prepagados)'),
          findsWidgets,
        );
        expect(find.text('Bs -1000.00'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, seeded.db);
      }
    },
  );

  testWidgets(
    'CashLedgerPage records bank interest with 13% RC-IVA estimate, personal expense, verification and partner compensation at 360px',
    (tester) async {
      setMobileViewport(tester);
      final seeded = await seedCampaign(tester);
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(seeded.db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CashLedgerPage(initialCampaignId: seeded.campaignId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Record bank interest using 'Estimar 13% RC-IVA'
        await tester.tap(find.widgetWithText(FilledButton, 'Nuevo movimiento'));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(DropdownButtonFormField<CashCategory>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Interés bancario (ingreso)').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Concepto / descripción'),
          'Interés junio',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Monto bruto (Bs)'),
          '1000',
        );
        await tester.pumpAndSettle();

        final moreDetails = find.text('+ Más detalles');
        await tester.ensureVisible(moreDetails);
        await tester.tap(moreDetails);
        await tester.pumpAndSettle();

        final estimateBtn = find.widgetWithText(
          OutlinedButton,
          'Estimar 13% RC-IVA',
        );
        await tester.ensureVisible(estimateBtn);
        await tester.tap(estimateBtn);
        await tester.pumpAndSettle();

        expect(find.text('130.00'), findsOneWidget);
        final saveBtn = find.widgetWithText(FilledButton, 'Guardar movimiento');
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(find.text('Interés junio'), findsOneWidget);
        expect(find.text('+Bs 870.00'), findsOneWidget);

        // 2. Record personal expense
        await tester.tap(find.widgetWithText(FilledButton, 'Nuevo movimiento'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<CashCategory>));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Gasto personal o familiar (egreso)').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Concepto / descripción'),
          'Gasto hogar',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Monto bruto (Bs)'),
          '170',
        );
        final saveExpenseBtn = find.widgetWithText(
          FilledButton,
          'Guardar movimiento',
        );
        await tester.ensureVisible(saveExpenseBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveExpenseBtn);
        await tester.pumpAndSettle();

        expect(find.text('Gasto hogar'), findsOneWidget);
        expect(find.text('Bs 700.00'), findsWidgets); // Saldo corrido

        // 3. Record verification
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Verificar saldo'),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Saldo real observado (Bs)'),
          '700',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Referencia / extracto'),
          'Extracto junio',
        );
        final saveVerifBtn = find.widgetWithText(
          FilledButton,
          'Registrar verificación',
        );
        await tester.ensureVisible(saveVerifBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveVerifBtn);
        await tester.pumpAndSettle();

        // 4. Record partner compensation
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Compensar socios'),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Monto a compensar (Bs)'),
          '200',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Concepto'),
          'Ajuste entre socios',
        );
        final saveCompBtn = find.widgetWithText(
          FilledButton,
          'Registrar compensación',
        );
        await tester.ensureVisible(saveCompBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveCompBtn);
        await tester.pumpAndSettle();

        // Verify tabs render cleanly without overflows
        await tester.tap(find.text('Socios'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.textContaining('Ajuste entre socios'),
          220,
          scrollable: find
              .byWidgetPredicate(
                (widget) =>
                    widget is Scrollable &&
                    widget.axisDirection == AxisDirection.down,
              )
              .first,
        );
        expect(find.textContaining('Ajuste entre socios'), findsOneWidget);
        expect(find.text('Bs 200.00'), findsWidgets);

        await tester.tap(find.text('Verificaciones'));
        await tester.pumpAndSettle();
        expect(find.text('Extracto junio'), findsOneWidget);
        expect(find.text('Cuadrado'), findsOneWidget);

        late CashLedgerSnapshot snapshot;
        await tester.runAsync(() async {
          snapshot = await CashLedgerRepository(seeded.db)
              .getSnapshot(seeded.campaignId);
        });
        expect(snapshot.closingCents, 70000);
        expect(snapshot.verification?.differenceCents, 0);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, seeded.db);
      }
    },
  );

  testWidgets(
    'ExportBackupPage exports integral settlement and common cash closing in Excel and PDF at 360px',
    (tester) async {
      setMobileViewport(tester);
      final seeded = await seedCampaign(tester);
      final tempDir = Directory.systemTemp.createTempSync('agrohoy-p11-exp-');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(seeded.db),
              integralReportExportServiceProvider.overrideWithValue(
                IntegralReportExportService(
                  supportDirectoryProvider: () async => tempDir,
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: ExportBackupPage(initialCampaignId: seeded.campaignId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> tapExportButton(String label) async {
          final finder = find.widgetWithText(OutlinedButton, label);
          await tester.scrollUntilVisible(
            finder,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pump();
          for (var i = 0; i < 150; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
            if (find.byType(LinearProgressIndicator).evaluate().isEmpty) {
              break;
            }
          }
          await tester.pumpAndSettle();
        }

        await tapExportButton('Integral Excel (.xlsx)');
        await tapExportButton('Integral PDF (.pdf)');
        await tapExportButton('Cierre de caja Excel (.xlsx)');
        await tapExportButton('Cierre de caja PDF (.pdf)');

        final exportsDir = Directory(
          '${tempDir.path}${Platform.pathSeparator}exports',
        );
        expect(exportsDir.existsSync(), isTrue);
        final files = exportsDir.listSync().whereType<File>().toList(
          growable: false,
        );
        expect(files, hasLength(4));
        for (final file in files) {
          expect(file.lengthSync(), greaterThan(0));
        }
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, seeded.db);
      }
    },
  );
}
