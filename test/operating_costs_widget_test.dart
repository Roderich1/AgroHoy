import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_costs_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('records a direct USD seed sale on credit from a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    final db = AppDatabase(NativeDatabase.memory());
    try {
      late String campaignId;
      await tester.runAsync(() async {
        final campaigns = CampanasRepository(db);
        campaignId = await campaigns.createCampana(
          nombre: 'Campaña de prueba',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final producerId = await campaigns.createProductor(nombre: 'Ana');
        await campaigns.createLote(
          campanaId: campaignId,
          productorId: producerId,
          nombreLote: 'Lote Norte',
          hectareasScale2: 2000,
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: OperatingCostsPage(initialCampaignId: campaignId),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FloatingActionButton, 'Nuevo costo'),
      );
      await tester.pumpAndSettle();

      final cashSwitch = find.widgetWithText(
        SwitchListTile,
        'Registrar también en Caja Común',
      );
      expect(tester.widget<SwitchListTile>(cashSwitch).value, isFalse);
      expect(tester.widget<SwitchListTile>(cashSwitch).onChanged, isNotNull);

      Future<void> choose<T>(String option) async {
        final selector = find.byType(DropdownButtonFormField<T>);
        await tester.ensureVisible(selector);
        await tester.tap(selector);
        await tester.pumpAndSettle();
        await tester.tap(find.text(option).last);
        await tester.pumpAndSettle();
      }

      Future<void> enter(String label, String value) async {
        final input = find.widgetWithText(TextFormField, label);
        await tester.ensureVisible(input);
        await tester.enterText(input, value);
        await tester.pumpAndSettle();
      }

      await choose<OperatingCostKind>('Venta de semilla a terceros (bolsa)');
      await enter('Detalle', 'Venta QA');
      await choose<OperatingCostRecordingMode>('Monto total');
      expect(
        find.byType(DropdownButtonFormField<OperatingCostUnit>),
        findsNothing,
      );
      await choose<OperatingCostCurrency>('USD');
      await enter('Tipo de cambio (Bs por USD)', '6,96');
      await enter('Monto total (USD)', '200');
      await choose<OperatingCostCollectionStatus>('Cobrado');
      await tester.ensureVisible(cashSwitch);
      await tester.tap(cashSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(cashSwitch).value, isTrue);
      await choose<OperatingCostCollectionStatus>('Fiado');
      expect(tester.widget<SwitchListTile>(cashSwitch).value, isFalse);
      expect(tester.widget<SwitchListTile>(cashSwitch).onChanged, isNull);
      await enter('Nombre del tercero', 'Graciela QA');

      final save = find.widgetWithText(FilledButton, 'Guardar costo');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('Semilla fiada por cobrar'), findsOneWidget);
      expect(find.text('Total pendiente: Bs 1392.00'), findsOneWidget);
      expect(find.text('Graciela QA'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      tester.view.reset();
    }
  });
}
