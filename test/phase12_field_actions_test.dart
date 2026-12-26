import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_movement_form_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/conciliacion/presentation/campaign_quick_actions.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ventas/presentation/sale_liquidation_form_sheet.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AppDatabase createApp(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 750);
    tester.view.devicePixelRatio = 1;
    return AppDatabase(NativeDatabase.memory());
  }

  Future<void> disposeApp(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Future<void> mount(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const AgroHoyApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> cancel(WidgetTester tester, Finder sheet) async {
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
  }

  testWidgets('Hoy quick tiles open the real offline forms in the selected campaign', (
    tester,
  ) async {
    final db = createApp(tester);
    try {
      late String campaignId;
      late String selectedPlot;
      await tester.runAsync(() async {
        final repository = CampanasRepository(db);
        campaignId = await repository.createCampana(
          nombre: 'Campaña activa',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-03-01',
        );
        final otherCampaign = await repository.createCampana(
          nombre: 'Campaña planificada',
          estado: CampanaEstados.planificada,
          fechaInicio: '2026-06-01',
        );
        final producer = await repository.createProductor(nombre: 'Ana Pérez');
        selectedPlot = await repository.createLote(
          campanaId: campaignId,
          productorId: producer,
          nombreLote: 'Lote actual',
          hectareasScale2: 2300,
        );
        await repository.createLote(
          campanaId: otherCampaign,
          productorId: producer,
          nombreLote: 'Lote ajeno',
          hectareasScale2: 4100,
        );
      });
      await mount(tester, db);

      // Redundant FAB is removed from Hoy.
      expect(find.widgetWithText(FloatingActionButton, 'Acciones'), findsNothing);

      // 1) Foto de Nota -> ScanQueueSheet
      await tester.tap(find.text('Foto de Nota'));
      await tester.pumpAndSettle();
      final queue = find.byType(ScanQueueSheet);
      expect(tester.widget<ScanQueueSheet>(queue).campaignId, campaignId);
      expect(tester.widget<ScanQueueSheet>(queue).kind, 'purchase');
      await cancel(tester, queue);

      // 2) Anotar Fumigada -> ApplicationFormSheet
      await tester.tap(find.text('Anotar Fumigada'));
      await tester.pumpAndSettle();
      final application = find.byType(ApplicationFormSheet);
      expect(
        tester.widget<ApplicationFormSheet>(application).campaignId,
        campaignId,
      );
      await cancel(tester, application);

      // 3) Anotar Plata -> CashMovementFormSheet
      await tester.tap(find.text('Anotar Plata'));
      await tester.pumpAndSettle();
      final cashSheet = find.byType(CashMovementFormSheet);
      expect(
        tester.widget<CashMovementFormSheet>(cashSheet).campaignId,
        campaignId,
      );
      await cancel(tester, cashSheet);

      // 4) Camión de Soya -> SaleLiquidationFormSheet
      await tester.tap(find.text('Camión de Soya'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pumpAndSettle();
      final sale = find.byType(SaleLiquidationFormSheet);
      final saleForm = tester.widget<SaleLiquidationFormSheet>(sale);
      expect(saleForm.campaignId, campaignId);
      expect(saleForm.campaignPlots.map((p) => p.lote.id), [selectedPlot]);
      await cancel(tester, sale);

      expect(tester.takeException(), isNull);
    } finally {
      await disposeApp(tester, db);
    }
  });

  testWidgets('Hoy disables all 4 quick tiles for a closed campaign', (
    tester,
  ) async {
    final db = createApp(tester);
    try {
      await tester.runAsync(
        () => CampanasRepository(db).createCampana(
          nombre: 'Campaña cerrada',
          estado: CampanaEstados.cerrada,
          fechaInicio: '2026-03-01',
        ),
      );
      await mount(tester, db);

      for (final label in [
        'Foto de Nota',
        'Anotar Fumigada',
        'Anotar Plata',
        'Camión de Soya',
      ]) {
        final inkWell = tester.widget<InkWell>(
          find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
        );
        expect(inkWell.onTap, isNull);
      }
      expect(tester.takeException(), isNull);
    } finally {
      await disposeApp(tester, db);
    }
  });

  testWidgets('Standalone CampaignQuickActions still opens manual purchase sheet', (
    tester,
  ) async {
    final db = createApp(tester);
    try {
      late String campaignId;
      await tester.runAsync(() async {
        campaignId = await CampanasRepository(db).createCampana(
          nombre: 'Campaña directa',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-03-01',
        );
      });
      final campaign = await tester.runAsync(
        () => (db.select(db.campanas)..where((t) => t.id.equals(campaignId)))
            .getSingle(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              floatingActionButton: CampaignQuickActions(campaign: campaign),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FloatingActionButton, 'Acciones'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Escanear o cargar nota'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Cargar nota manualmente'));
      await tester.pumpAndSettle();

      final purchase = find.byType(PurchaseFormSheet);
      expect(tester.widget<PurchaseFormSheet>(purchase).campaign.id, campaignId);
      await cancel(tester, purchase);
      expect(tester.takeException(), isNull);
    } finally {
      await disposeApp(tester, db);
    }
  });
}
