import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/ventas/presentation/sale_liquidation_form_sheet.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_page.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Future<void> scrollAndTap(WidgetTester tester, Finder finder) async {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enterTextAndUnfocus(
    WidgetTester tester,
    Finder finder,
    String text,
  ) async {
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.enterText(finder, text);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
  }

  Future<void> pumpAgroHoyAt360(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = narrowSize;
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
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  testWidgets(
    'navigates from CuadreHomePage to VentasPage at 360px, creates liquidation with digit-transposition alert, updates payment, and shows producer profitability & yield alerts',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campanasRepo = CampanasRepository(db);
          final catalogoRepo = CatalogoRepository(db);
          final inventarioRepo = InventarioRepository(db);
          final aplicacionesRepo = AplicacionesRepository(db);

          final campId = await campanasRepo.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodA = await campanasRepo.createProductor(
            nombre: 'Carlos Mendoza',
          );
          final prodB = await campanasRepo.createProductor(
            nombre: 'María Flores',
          );
          final plotA = await campanasRepo.createLote(
            campanaId: campId,
            productorId: prodA,
            nombreLote: 'Lote Norte',
            hectareasScale2: 2000, // 20 ha
          );
          final plotB = await campanasRepo.createLote(
            campanaId: campId,
            productorId: prodB,
            nombreLote: 'Lote Sur',
            hectareasScale2: 2000, // 20 ha
          );

          final glifoId = await catalogoRepo.createProducto(
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await inventarioRepo.createInitialBalance(
            campaignId: campId,
            productId: glifoId,
            quantity: 400000,
            unitCost: 800000,
            date: '2026-05-01',
          );
          await aplicacionesRepo.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plotA,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 2000,
              date: '2026-05-03',
              items: [
                ApplicationItemDraft(
                  productId: glifoId,
                  value: 200000,
                  allowCommonPrepaid: true,
                ),
              ],
            ),
          );
          await aplicacionesRepo.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plotB,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 2000,
              date: '2026-05-03',
              items: [
                ApplicationItemDraft(
                  productId: glifoId,
                  value: 200000,
                  allowCommonPrepaid: true,
                ),
              ],
            ),
          );
        });

        await pumpAgroHoyAt360(tester, db);
        expect(find.byType(CuadreHomePage), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Ventas y rentabilidad'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await scrollAndTap(tester, find.text('Ventas y rentabilidad'));
        expect(find.byType(VentasPage), findsOneWidget);

        // Switch to Liquidaciones tab and create a liquidation with 2 trips (one with digit swap 43052 vs 43502).
        await tester.tap(find.text('Liquidaciones'));
        await tester.pumpAndSettle();

        await scrollAndTap(tester, find.text('Nueva liquidación'));
        expect(find.byType(SaleLiquidationFormSheet), findsOneWidget);
        final cashOptIn = tester.widget<SwitchListTile>(
          find.widgetWithText(
            SwitchListTile,
            'Registrar también en Caja Común',
          ),
        );
        expect(cashOptIn.value, isFalse);
        expect(cashOptIn.onChanged, isNull);

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Industria *'),
          'Gravetal',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Precio base por TN (Bs) *'),
          '2500,00',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Total impreso boleta (Bs) *'),
          '132630,00',
        );

        // Trip 1 (Carlos Mendoza, 43,052 kg vs weighbridge 43,502 kg) via SaleTripEditorSheet
        await scrollAndTap(tester, find.text('Agregar viaje'));
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Nro. guía *'),
          'GR-101',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Fecha ingreso *'),
          '2026-08-20',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Peso neto (kg) *'),
          '43052',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(
            TextFormField,
            'Peso líquido ticket balanza (kg, opcional)',
          ),
          '43502',
        );
        await tester.tap(find.text('Guardar y agregar otro'));
        await tester.pumpAndSettle();

        // Trip 2 (María Flores, 10,000 kg -> anomalous low yield vs Carlos)
        await scrollAndTap(
          tester,
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Productor / Lote *',
          ),
        );
        await tester.tap(find.textContaining('María Flores').last);
        await tester.pumpAndSettle();

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Nro. guía *'),
          'GR-102',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Fecha ingreso *'),
          '2026-08-21',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Peso neto (kg) *'),
          '10000',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        // Fixed bottom live audit bar shows digit transposition alert -> tap to inspect full audit.
        expect(
          find.textContaining('Alerta de auditoría en vivo'),
          findsOneWidget,
        );
        await tester.tap(find.textContaining('Alerta de auditoría en vivo'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('posible inversión de dígitos'),
          findsOneWidget,
        );
        await tester.tap(find.text('Entendido'));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        // List card displays digit transposition badge and Gravetal summary.
        expect(find.text('Gravetal'), findsOneWidget);
        expect(
          find.text('Alerta: inversión de dígitos en balanza'),
          findsOneWidget,
        );

        // Open detail and mark as Pagada.
        await scrollAndTap(tester, find.text('Gravetal'));
        expect(
          find.text('Alerta: posible inversión de dígitos'),
          findsOneWidget,
        );
        final detailScroll = find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Marcar Pagada'),
          120,
          scrollable: detailScroll,
        );
        await scrollAndTap(tester, find.text('Marcar Pagada'));
        expect(find.text('Pagada'), findsWidgets);

        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        // Switch to Rentabilidad tab and verify comparative cards + yield anomaly alerts.
        await tester.tap(find.text('Rentabilidad'));
        await tester.pumpAndSettle();
        final profitScroll = find
            .descendant(
              of: find.byType(TabBarView),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        final anomalyAlerts = find.text(
          'Alertas de rendimiento anómalo (±20%)',
        );
        await tester.scrollUntilVisible(
          anomalyAlerts,
          120,
          scrollable: profitScroll,
        );
        await tester.pumpAndSettle();
        expect(anomalyAlerts, findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Carlos Mendoza'),
          180,
          scrollable: profitScroll,
        );
        await tester.pumpAndSettle();
        expect(find.text('Carlos Mendoza'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('María Flores'),
          180,
          scrollable: profitScroll,
        );
        await tester.pumpAndSettle();
        expect(find.text('María Flores'), findsOneWidget);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
