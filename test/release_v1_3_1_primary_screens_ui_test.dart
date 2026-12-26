import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/campaign_app_bar_title.dart';
import 'package:agrohoy/core/widgets/grouped_menu_card.dart';
import 'package:agrohoy/core/widgets/soft_icon_box.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/compras_page.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/presentation/bodega_page.dart';
import 'package:agrohoy/features/sincronizacion/presentation/sync_status_banner.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  testWidgets(
    '1. Hoy renders gradient Hero, CampaignAppBarTitle, SyncStatusActionButton, GroupedMenuCard, and no FAB in light & dark at 360x800',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Verano 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          await CashLedgerRepository(db).recordMovement(
            campaignId: campId,
            category: CashCategory.openingBalance,
            date: '2026-05-01',
            description: 'Caja inicial',
            grossCents: 250000,
          );
        });

        for (final theme in [AppTheme.light(), AppTheme.dark()]) {
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<Brightness>(theme.brightness),
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(theme: theme, home: const CuadreHomePage()),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(CampaignAppBarTitle), findsOneWidget);
          expect(find.byType(SyncStatusActionButton), findsOneWidget);
          expect(
            find.byKey(const ValueKey<String>('hoy-hero-wallet')),
            findsOneWidget,
          );
          expect(
            find.widgetWithText(FloatingActionButton, 'Acciones'),
            findsNothing,
          );
          expect(find.text('Bs 2500.00'), findsOneWidget);
          expect(find.byType(GroupedMenuCard), findsOneWidget);
          expect(find.text('Cierre y herramientas'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    '2. Compras hides Cuadrada badge on balanced notes, shows discrepancy alert, and filters via modal sheet at 360x800',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno Compras',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato 480',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          final compras = ComprasRepository(db);
          final supId = await compras.createSupplier(name: 'AgroTest');

          // Balanced note: 10 L * Bs 50 = Bs 500.00
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: 'NV-OK',
              date: '2026-05-02',
              declaredCents: 50000,
              lines: [
                PurchaseLineDraft(
                  productId: prodId,
                  quantity: 100000,
                  unitPriceOriginal: 500000,
                ),
              ],
            ),
          );

          // Discrepant note: declared Bs 550 vs calc Bs 500
          await compras.createPurchase(
            PurchaseDraft(
              campaignId: campId,
              supplierId: supId,
              number: 'NV-DIF',
              date: '2026-05-03',
              declaredCents: 55000,
              lines: [
                PurchaseLineDraft(
                  productId: prodId,
                  quantity: 100000,
                  unitPriceOriginal: 500000,
                ),
              ],
            ),
          );
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const ComprasPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CampaignAppBarTitle), findsOneWidget);
        expect(find.text('Nota NV-OK'), findsOneWidget);
        expect(find.text('Nota NV-DIF'), findsOneWidget);
        expect(find.text('Cuadrada'), findsNothing);
        expect(find.text('Discrepancia > 0.50 Bs'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byIcon(Icons.tune_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ListTile, 'Con diferencia'));
        await tester.pumpAndSettle();

        expect(find.text('Nota NV-DIF'), findsOneWidget);
        expect(find.text('Nota NV-OK'), findsNothing);
        expect(find.widgetWithText(InputChip, 'Con diferencia'), findsOneWidget);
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
    '3. Aplicaciones uses CampaignAppBarTitle, modal Filtros sheet, compact list cards, and clean stage board in light & dark at 360x800',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campRepo = CampanasRepository(db);
          final campId = await campRepo.createCampana(
            nombre: 'Invierno Apps',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final p1 = await campRepo.createProductor(nombre: 'Ana');
          final p2 = await campRepo.createProductor(nombre: 'Beto');
          final plot1 = await campRepo.createLote(
            campanaId: campId,
            productorId: p1,
            nombreLote: 'Norte',
            hectareasScale2: 1000,
          );
          await campRepo.createLote(
            campanaId: campId,
            productorId: p2,
            nombreLote: 'Sur',
            hectareasScale2: 1500,
          );
          final prodId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Paraquat 200',
            unidad: 'L',
            categoria: 'SECANTE',
          );
          await InventarioRepository(db).createInitialBalance(
            campaignId: campId,
            productId: prodId,
            quantity: 100000,
            unitCost: 500000,
            date: '2026-05-01',
          );
          await AplicacionesRepository(db).createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plot1,
              stageOrder: 6,
              stageName: 'Secante',
              date: '2026-05-10',
              area: 1000,
              items: [
                ApplicationItemDraft(
                  productId: prodId,
                  mode: ApplicationCalculationModes.cantidadFija,
                  value: 20000, // 2 L * Bs 50 = Bs 100 prepaid
                  allowCommonPrepaid: true,
                ),
              ],
            ),
          );
        });

        for (final theme in [AppTheme.light(), AppTheme.dark()]) {
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<Brightness>(theme.brightness),
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: theme,
                home: const AplicacionesPage(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(CampaignAppBarTitle), findsOneWidget);
          expect(find.text('Aplicado'), findsNothing); // default is Herbicida
          expect(find.text('Falta cargar'), findsNWidgets(2));
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Lista'));
          await tester.pumpAndSettle();
          expect(find.text('6. Secante'), findsOneWidget);
          expect(find.text('Prepagado -Bs 100.00'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(DropdownButtonFormField<String?>, 'Productor'),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Beto').last);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
          await tester.pumpAndSettle();

          expect(find.text('Sin aplicaciones para los filtros'), findsOneWidget);
          expect(find.widgetWithText(InputChip, 'Beto'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    '4. Bodega renders CampaignAppBarTitle, warehouse summary bar, SoftIconBox movements, and modal filters in light & dark at 360x800',
    (tester) async {
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno Bodega',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await CatalogoRepository(db).createProducto(
            nombreCanonico: 'Glifosato Bodega',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await InventarioRepository(db).createInitialBalance(
            campaignId: campId,
            productId: prodId,
            quantity: 200000, // 20 L * Bs 50 = Bs 1000.00
            unitCost: 500000,
            date: '2026-05-02',
          );
        });

        for (final theme in [AppTheme.light(), AppTheme.dark()]) {
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<Brightness>(theme.brightness),
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(theme: theme, home: const BodegaPage()),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(CampaignAppBarTitle), findsOneWidget);
          expect(find.text('1 producto'), findsOneWidget);
          expect(find.text('Valor en bodega: Bs 1000.00'), findsOneWidget);
          expect(find.text('Glifosato Bodega'), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(find.text('Movimientos'));
          await tester.pumpAndSettle();
          expect(find.byType(SoftIconBox), findsOneWidget);
          expect(find.text('+20 L'), findsOneWidget);

          await tester.tap(find.byIcon(Icons.tune_rounded));
          await tester.pumpAndSettle();
          expect(find.text('Filtrar movimientos'), findsOneWidget);
          await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );
}
