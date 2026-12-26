import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/conciliacion/presentation/campaign_closing_hub_page.dart';
import 'package:agrohoy/features/conciliacion/presentation/physical_counts_section.dart';
import 'package:agrohoy/main.dart';

void main() {
  const narrowSize = Size(360, 800);

  Finder homeScroll() => find
      .descendant(
        of: find.byType(CampaignClosingHubPage),
        matching: find.byType(Scrollable),
      )
      .first;
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 180, scrollable: homeScroll());
    await tester.pumpAndSettle();
  }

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

  testWidgets('the physical-count notice has a 48dp dismiss target', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      await tester.runAsync(
        () => CampanasRepository(db).createCampana(
          nombre: 'Campaña sin catálogo',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-06-01',
        ),
      );
      await pumpAgroHoyAt360(tester, db);
      await tester.scrollUntilVisible(
        find.text('Cierre y conteos físicos'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cierre y conteos físicos'));
      await tester.pumpAndSettle();
      final open = find.text('Registrar conteo');
      await reveal(tester, open);
      await scrollAndTap(tester, open);
      final button = find.byTooltip('Ocultar aviso');
      expect(button, findsOneWidget);
      final size = tester.getSize(button);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await scrollAndTap(tester, button);
      expect(button, findsNothing);
    } finally {
      await disposeAppAndDb(tester, db);
    }
  });

  testWidgets(
    'records physical count at 360px, recalculates alert without obscured next interaction, and keeps closed campaigns read-only',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final activeCampaignId = AppDatabase.newId();
          final closedCampaignId = AppDatabase.newId();
          final activeProducerId = AppDatabase.newId();
          final closedProducerId = AppDatabase.newId();
          final glyphoId = AppDatabase.newId();
          final atrazineId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: activeCampaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-05-01',
                ),
              );
          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: closedCampaignId,
                  nombre: 'Verano 2025',
                  estado: const Value('CERRADA'),
                  fechaInicio: '2025-11-01',
                ),
              );

          await db
              .into(db.productores)
              .insert(
                ProductoresCompanion.insert(
                  id: activeProducerId,
                  nombre: 'Productor Activo',
                ),
              );
          await db
              .into(db.productores)
              .insert(
                ProductoresCompanion.insert(
                  id: closedProducerId,
                  nombre: 'Productor Cerrado',
                ),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaId: activeCampaignId,
                  productorId: activeProducerId,
                  hectareas: 2500,
                ),
              );
          await db
              .into(db.campanaLotes)
              .insert(
                CampanaLotesCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaId: closedCampaignId,
                  productorId: closedProducerId,
                  hectareas: 1500,
                ),
              );

          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: glyphoId,
                  nombreCanonico: 'Glifosato 480 SL',
                  unidad: 'L',
                  categoria: 'HERBICIDA',
                ),
              );
          await db
              .into(db.productoAlias)
              .insert(
                ProductoAliasCompanion.insert(
                  id: AppDatabase.newId(),
                  productoId: glyphoId,
                  alias: 'Roundup Full',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: atrazineId,
                  nombreCanonico: 'Atrazina 500 SC',
                  unidad: 'L',
                  categoria: 'HERBICIDA',
                ),
              );

          await db
              .into(db.lotesStock)
              .insert(
                LotesStockCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaId: activeCampaignId,
                  productoId: glyphoId,
                  cantidadInicial: 400000,
                  cantidadDisponible: 400000,
                  costoUnitBs: 800000,
                  fechaIngreso: '2026-05-02',
                ),
              );
          await db
              .into(db.lotesStock)
              .insert(
                LotesStockCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaId: closedCampaignId,
                  productoId: atrazineId,
                  cantidadInicial: 100000,
                  cantidadDisponible: 100000,
                  costoUnitBs: 500000,
                  fechaIngreso: '2025-11-02',
                ),
              );

          await db
              .into(db.conteosFisicos)
              .insert(
                ConteosFisicosCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaId: closedCampaignId,
                  productoId: atrazineId,
                  fechaConteo: '2025-12-15',
                  cantidadTeorica: 100000,
                  cantidadFisica: 80000,
                  valorUnitRefBs: const Value(500000),
                ),
              );
        });

        await pumpAgroHoyAt360(tester, db);

        expect(find.text('Hoy'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Cierre y conteos físicos'),
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cierre y conteos físicos'));
        await tester.pumpAndSettle();
        // The taller sync controls can place this lazy list section offscreen.
        await reveal(tester, find.text('Productor Activo'));
        expect(find.text('Productor Activo'), findsOneWidget);
        expect(find.text('Productor Cerrado'), findsNothing);
        await reveal(tester, find.text('Conteos físicos'));
        expect(find.text('Conteos físicos'), findsOneWidget);
        expect(find.text('Glifosato 480 SL'), findsOneWidget);
        expect(find.text('No contado'), findsOneWidget);
        expect(find.text('Sin valoración'), findsOneWidget);
        expect(find.text('Sin precio ref.'), findsOneWidget);

        await scrollAndTap(tester, find.text('Registrar conteo'));

        expect(find.text('Registrar conteo'), findsWidgets);
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextField, 'Buscar producto'),
          'Roundup',
        );
        expect(find.text('Glifosato 480 SL (L)'), findsWidgets);

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Cantidad física *'),
          '30,5',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Valor unitario ref. (Bs) *'),
          '80,00',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Fecha de conteo *'),
          '2026-05-10',
        );
        await scrollAndTap(tester, find.text('Guardar'));

        expect(find.byType(SnackBar), findsNothing);
        expect(find.text('30.5 L'), findsOneWidget);
        expect(find.text('Desvío: -9.5 L'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(PhysicalCountsSection),
            matching: find.text('Bs 2440.00'),
          ),
          findsOneWidget,
        );

        // Immediately perform the next interaction without any overlay/snackbar blocking it.
        await scrollAndTap(tester, find.text('Nuevo conteo'));
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Cantidad física *'),
          '42',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Valor unitario ref. (Bs) *'),
          '80',
        );
        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Fecha de conteo *'),
          '2026-05-11',
        );
        await scrollAndTap(tester, find.text('Guardar'));

        expect(find.text('42 L'), findsOneWidget);
        expect(find.text('Desvío: +2 L'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(PhysicalCountsSection),
            matching: find.text('Bs 3360.00'),
          ),
          findsOneWidget,
        );

        tester.state<ScrollableState>(homeScroll()).position.jumpTo(0);
        await tester.pumpAndSettle();
        final campaignSelector = find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Invierno 2026'),
        );
        await tester.tap(campaignSelector);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Verano 2025').last);
        await tester.pumpAndSettle();

        await reveal(tester, find.text('Productor Cerrado'));
        expect(find.text('Productor Cerrado'), findsOneWidget);
        expect(find.text('Productor Activo'), findsNothing);
        await reveal(tester, find.text('Solo lectura'));
        expect(find.text('Solo lectura'), findsOneWidget);
        expect(find.text('Registrar conteo'), findsNothing);
        expect(find.text('Atrazina 500 SC'), findsOneWidget);
        expect(find.text('8 L'), findsOneWidget);
        expect(find.text('Desvío: -2 L'), findsOneWidget);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'recalculates alert when live stock changes after count and renders real financial bridge at 360px',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String campaignId;
        late String lotId;

        await tester.runAsync(() async {
          campaignId = AppDatabase.newId();
          final productId = AppDatabase.newId();
          lotId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-05-01',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: productId,
                  nombreCanonico: 'Paraquat 200 SL',
                  unidad: 'L',
                  categoria: 'HERBICIDA',
                ),
              );
          await db
              .into(db.lotesStock)
              .insert(
                LotesStockCompanion.insert(
                  id: lotId,
                  campanaId: campaignId,
                  productoId: productId,
                  cantidadInicial: 400000,
                  cantidadDisponible: 400000,
                  costoUnitBs: 600000,
                  fechaIngreso: '2026-05-02',
                ),
              );

          await ConciliacionRepository(db).recordPhysicalCount(
            campaignId: campaignId,
            productId: productId,
            date: '2026-05-08',
            physicalQuantity: 350000,
            referenceUnitCost: 600000,
          );
        });

        tester.view.physicalSize = narrowSize;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const CampaignClosingHubPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await reveal(tester, find.text('Desvío: -5 L'));
        expect(find.text('Desvío: -5 L'), findsOneWidget);
        await reveal(tester, find.text('Puente financiero'));
        expect(find.text('Puente financiero'), findsOneWidget);

        await tester.runAsync(() async {
          await (db.update(
            db.lotesStock,
          )..where((t) => t.id.equals(lotId))).write(
            const LotesStockCompanion(cantidadDisponible: Value(300000)),
          );
        });
        await tester.pumpAndSettle();

        await tester.drag(homeScroll(), const Offset(0, 300));
        await tester.pumpAndSettle();
        await reveal(tester, find.text('Desvío actual: +5 L'));
        expect(find.text('Desvío actual: +5 L'), findsOneWidget);
        expect(
          find.textContaining('Stock modificado desde el conteo'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Registro informativo, no ajusta stock'),
          findsOneWidget,
        );
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
