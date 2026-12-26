import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_detail_sheet.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_movement_form_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_detail_sheet.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_cost_form_sheet.dart';
import 'package:agrohoy/features/ventas/presentation/sale_liquidation_detail_sheet.dart';
import 'package:agrohoy/features/ventas/presentation/sale_liquidation_form_sheet.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  Widget wrapApp({
    required AppDatabase db,
    required Widget child,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    return ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets(
    '1. SaleLiquidationFormSheet uses compact trip cards, Guardar y agregar otro, edit tap, and fixed yield/audit bar in light and dark',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;
        late List<PlotWithRelations> plots;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campaignId = await campanas.createCampana(
            nombre: 'Verano Ventas',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-06-01',
          );
          final prodId = await campanas.createProductor(nombre: 'Carlos Vega');
          await campanas.createLote(
            campanaId: campaignId,
            productorId: prodId,
            nombreLote: 'Lote Norte',
            hectareasScale2: 1000, // 10.00 ha
          );
          plots = await campanas.watchLotes(query: '').first;
        });

        for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
          await tester.pumpWidget(
            wrapApp(
              db: db,
              themeMode: mode,
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showSaleLiquidationFormSheet(
                    context,
                    campaignId: campaignId,
                    campaignPlots: plots,
                  ),
                  child: const Text('Abrir venta'),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Abrir venta'));
          await tester.pumpAndSettle();

          await tester.enterText(
            find.widgetWithText(TextFormField, 'Industria *'),
            'Gravetal',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Precio base por TN (Bs) *'),
            '2000',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Total impreso boleta (Bs) *'),
            '50000',
          );

          await tester.scrollUntilVisible(
            find.text('Agregar viaje'),
            180,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.tap(find.text('Agregar viaje'));
          await tester.pumpAndSettle();

          // Trip 1: 15,000 kg vs ticket 15,000 kg? Make digit swap 15020 vs 15200.
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Nro. guía *'),
            'G-01',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Peso neto (kg) *'),
            '15020',
          );
          await tester.enterText(
            find.widgetWithText(
              TextFormField,
              'Peso líquido ticket balanza (kg, opcional)',
            ),
            '15200',
          );
          await tester.pumpAndSettle();
          expect(
            find.textContaining('posible inversión de dígitos'),
            findsOneWidget,
          );

          await tester.tap(find.text('Guardar y agregar otro'));
          await tester.pumpAndSettle();

          // Trip 2: 9,980 kg -> total 25,000 kg on 10 ha => 2.50 TN/ha!
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Nro. guía *'),
            'G-02',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Peso neto (kg) *'),
            '9980',
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
          await tester.pumpAndSettle();

          expect(find.textContaining('G-01 · Carlos Vega'), findsOneWidget);
          expect(find.textContaining('G-02 · Carlos Vega'), findsOneWidget);
          // Exact scale-4 yield formatting (25000 kg / 10 ha = 2.50 TN/ha).
          expect(find.textContaining('2.50 TN/ha'), findsOneWidget);
          expect(find.textContaining('25.00 TN'), findsOneWidget);
          expect(
            find.textContaining('Alerta de auditoría en vivo'),
            findsOneWidget,
          );

          // Tap trip 1 card to edit guide number.
          final trip1Finder = find.textContaining('G-01 · Carlos Vega');
          await tester.ensureVisible(trip1Finder);
          await tester.pumpAndSettle();
          await tester.tap(trip1Finder);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Nro. guía *'),
            'G-01B',
          );
          await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
          await tester.pumpAndSettle();
          expect(find.textContaining('G-01B · Carlos Vega'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Dismiss sheet cleanly before next theme pass.
          await tester.ensureVisible(find.byTooltip('Cerrar'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Cerrar'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Descartar'));
          await tester.pumpAndSettle();
        }
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '2. OperatingCostFormSheet and CashMovementFormSheet keep optional deductions in + Más detalles and auto-expand when prefilled',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;
        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          campaignId = await campanas.createCampana(
            nombre: 'Invierno Prog',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await campanas.createProductor(nombre: 'Ana');
          await campanas.createLote(
            campanaId: campaignId,
            productorId: prodId,
            nombreLote: 'Lote 1',
            hectareasScale2: 1000,
          );
        });

        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showOperatingCostFormSheet(
                      context,
                      campaignId: campaignId,
                      initialKind: OperatingCostKind.harvest,
                    ),
                    child: const Text('Costo limpio'),
                  ),
                  ElevatedButton(
                    onPressed: () => showOperatingCostFormSheet(
                      context,
                      campaignId: campaignId,
                      initialKind: OperatingCostKind.harvest,
                      initialDieselDeductionCents: 5000,
                    ),
                    child: const Text('Costo prellenado'),
                  ),
                  ElevatedButton(
                    onPressed: () => showCashMovementFormSheet(
                      context,
                      campaignId: campaignId,
                      initialCategory: CashCategory.bankInterest,
                    ),
                    child: const Text('Caja limpia'),
                  ),
                  ElevatedButton(
                    onPressed: () => showCashMovementFormSheet(
                      context,
                      campaignId: campaignId,
                      initialCategory: CashCategory.bankInterest,
                      initialWithheldCents: 13000,
                    ),
                    child: const Text('Caja prellenada'),
                  ),
                ],
              ),
            ),
          ),
        );

        // OperatingCostFormSheet clean harvest: diesel hidden inside + Más detalles.
        await tester.tap(find.text('Costo limpio'));
        await tester.pumpAndSettle();
        expect(
          find.text('Descuento de diésel (Bs, opcional)'),
          findsNothing,
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (ha)'),
          '2',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs)'),
          '200',
        );
        await tester.pumpAndSettle();
        expect(find.text('Total neto: Bs 400.00'), findsOneWidget);

        await tester.ensureVisible(find.text('+ Más detalles'));
        await tester.tap(find.text('+ Más detalles'));
        await tester.pumpAndSettle();
        expect(
          find.text('Descuento de diésel (Bs, opcional)'),
          findsOneWidget,
        );
        await tester.enterText(
          find.widgetWithText(
            TextFormField,
            'Descuento de diésel (Bs, opcional)',
          ),
          '50',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Total neto: Bs 350.00 (diésel: -Bs 50.00)'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();

        // OperatingCostFormSheet prefilled diesel: auto-expanded.
        await tester.tap(find.text('Costo prellenado'));
        await tester.pumpAndSettle();
        expect(
          find.text('Descuento de diésel (Bs, opcional)'),
          findsOneWidget,
        );
        await tester.ensureVisible(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        // CashMovementFormSheet clean bank interest: withholding hidden inside + Más detalles.
        await tester.tap(find.text('Caja limpia'));
        await tester.pumpAndSettle();
        expect(find.text('Retención RC-IVA (Bs, opcional)'), findsNothing);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Monto bruto (Bs)'),
          '1000',
        );
        await tester.ensureVisible(find.text('+ Más detalles'));
        await tester.tap(find.text('+ Más detalles'));
        await tester.pumpAndSettle();
        expect(find.text('Retención RC-IVA (Bs, opcional)'), findsOneWidget);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Retención RC-IVA (Bs, opcional)'),
          '130',
        );
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Bruto: Bs 1000.00 · Retención: -Bs 130.00 · Neto caja: Bs 870.00',
          ),
          findsOneWidget,
        );
        await tester.ensureVisible(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Descartar'));
        await tester.pumpAndSettle();

        // CashMovementFormSheet prefilled withholding: auto-expanded.
        await tester.tap(find.text('Caja prellenada'));
        await tester.pumpAndSettle();
        expect(find.text('Retención RC-IVA (Bs, opcional)'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );

  testWidgets(
    '3. SnackBarAction Ver opens ApplicationDetailSheet, PurchaseDetailSheet, and SaleLiquidationDetailSheet',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late Campana campaign;
        late List<PlotWithRelations> plots;

        await tester.runAsync(() async {
          final campanas = CampanasRepository(db);
          final campaignId = await campanas.createCampana(
            nombre: 'Invierno Ver',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          campaign = await (db.select(
            db.campanas,
          )..where((t) => t.id.equals(campaignId))).getSingle();
          final prodId = await campanas.createProductor(nombre: 'Luis Soto');
          await campanas.createLote(
            campanaId: campaignId,
            productorId: prodId,
            nombreLote: 'Potrero 1',
            hectareasScale2: 1000,
          );
          plots = await campanas.watchLotes(query: '').first;

          final productId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato Ver',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final compras = ComprasRepository(db);
          final supplierId = await compras.createSupplier(name: 'AgroVer');
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-INIT',
              date: '2026-05-02',
              declaredCents: 200000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 200000,
                  unitPriceOriginal: 100000,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          wrapApp(
            db: db,
            child: Builder(
              builder: (context) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => showApplicationForm(context, campaign.id),
                    child: const Text('Nueva app'),
                  ),
                  ElevatedButton(
                    onPressed: () => showPurchaseFormSheet(
                      context,
                      campaign: campaign,
                    ),
                    child: const Text('Nueva compra'),
                  ),
                  ElevatedButton(
                    onPressed: () => showSaleLiquidationFormSheet(
                      context,
                      campaignId: campaign.id,
                      campaignPlots: plots,
                    ),
                    child: const Text('Nueva venta'),
                  ),
                ],
              ),
            ),
          ),
        );

        // A) Application -> SnackBar Ver -> ApplicationDetailSheet
        await tester.tap(find.text('Nueva app'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(
            DropdownButtonFormField<String>,
            'Productor / Lote *',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Potrero 1').last);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Agregar insumo'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Agregar insumo'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Glifosato Ver (L)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cantidad fija'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '5',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Aplicación registrada.'), findsOneWidget);
        await tester.tap(find.text('Ver'));
        await tester.pumpAndSettle();
        expect(find.byType(ApplicationDetailSheet), findsOneWidget);
        Navigator.of(tester.element(find.byType(ApplicationDetailSheet))).pop();
        await tester.pumpAndSettle();

        // B) Purchase -> SnackBar Ver -> PurchaseDetailSheet
        await tester.tap(find.text('Nueva compra'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(DropdownButtonFormField<String>, 'Proveedor *'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('AgroVer').last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nro. de nota *'),
          'NV-VER-2',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Total declarado (Bs) *'),
          '100',
        );
        await tester.scrollUntilVisible(
          find.text('Agregar ítem'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Agregar ítem'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Buscar producto (nombre o alias) *'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Glifosato Ver (L)'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad (L) *'),
          '10',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio unit. (Bs) *'),
          '10',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar nota'));
        await tester.pumpAndSettle();

        expect(find.text('Nota de compra guardada.'), findsOneWidget);
        await tester.tap(find.text('Ver'));
        await tester.pumpAndSettle();
        expect(find.byType(PurchaseDetailSheet), findsOneWidget);
        expect(find.text('Nota NV-VER-2'), findsOneWidget);
        await tester.tap(find.byTooltip('Cerrar'));
        await tester.pumpAndSettle();

        // C) Sale -> SnackBar Ver -> SaleLiquidationDetailSheet
        await tester.tap(find.text('Nueva venta'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Industria *'),
          'ADM Ver',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Precio base por TN (Bs) *'),
          '2000',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Total impreso boleta (Bs) *'),
          '20000',
        );
        await tester.scrollUntilVisible(
          find.text('Agregar viaje'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Agregar viaje'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nro. guía *'),
          'GV-1',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Peso neto (kg) *'),
          '10000',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.text('Liquidación registrada.'), findsOneWidget);
        await tester.tap(find.text('Ver'));
        await tester.pumpAndSettle();
        expect(find.byType(SaleLiquidationDetailSheet), findsOneWidget);
        expect(find.text('ADM Ver'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        await disposeWidget(tester, db);
      }
    },
  );
}
