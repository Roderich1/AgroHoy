import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/presentation/aplicaciones_page.dart';
import 'package:agrohoy/features/aplicaciones/presentation/seed_treatments_sheet.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'creates seed treatment from Aplicaciones sheet at 360px width, shows subtotals and reconciliation, and keeps generic foliar list filtered',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;

      try {
        final compras = ComprasRepository(db);
        final aplicaciones = AplicacionesRepository(db);

        final campaignId = AppDatabase.newId();
        await db
            .into(db.campanas)
            .insert(
              CampanasCompanion.insert(
                id: campaignId,
                nombre: 'Invierno 2026',
                fechaInicio: '2026-05-01',
              ),
            );
        final producerId = AppDatabase.newId();
        await db
            .into(db.productores)
            .insert(
              ProductoresCompanion.insert(id: producerId, nombre: 'Juan Pérez'),
            );
        final plotId = AppDatabase.newId();
        await db
            .into(db.campanaLotes)
            .insert(
              CampanaLotesCompanion.insert(
                id: plotId,
                campanaId: campaignId,
                productorId: producerId,
                nombreLote: const Value('Lote Norte'),
                hectareas: 4400, // 44.00 ha
              ),
            );
        final supplierId = await compras.createSupplier(
          name: 'Proveedor Central',
        );

        final seedProductId = AppDatabase.newId();
        await db
            .into(db.productos)
            .insert(
              ProductosCompanion.insert(
                id: seedProductId,
                nombreCanonico: 'Inoculante A',
                unidad: 'L',
                categoria: 'INOCULANTE',
              ),
            );
        final foliarProductId = AppDatabase.newId();
        await db
            .into(db.productos)
            .insert(
              ProductosCompanion.insert(
                id: foliarProductId,
                nombreCanonico: 'Herbicida B',
                unidad: 'L',
                categoria: 'HERBICIDA',
              ),
            );

        await compras.createPurchase(
          PurchaseDraft(
            campaignId: campaignId,
            supplierId: supplierId,
            number: 'FAC-100',
            date: '2026-05-02',
            declaredCents: 200000,
            lines: [
              PurchaseLineDraft(
                productId: seedProductId,
                quantity: 100000, // 10.0000 L
                unitPriceOriginal: 1000000, // 100.00 Bs/L
                destination: PurchaseDestinations.siembraInoculante,
              ),
              PurchaseLineDraft(
                productId: foliarProductId,
                quantity: 200000, // 20.0000 L
                unitPriceOriginal: 500000, // 50.00 Bs/L
                destination: PurchaseDestinations.campanaActual,
              ),
            ],
          ),
        );

        // Seed 1 foliar application.
        await aplicaciones.createApplication(
          ApplicationDraft(
            campaignId: campaignId,
            plotId: plotId,
            stageOrder: 1,
            stageName: 'Etapa Foliar 1',
            area: 1000,
            date: '2026-05-05',
            items: [
              ApplicationItemDraft(
                productId: foliarProductId,
                value: 100000, // 10 L * 50 Bs = 500.00 Bs
              ),
            ],
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: const MaterialApp(home: AplicacionesPage()),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();

        expect(find.text('1. Etapa Foliar 1'), findsOneWidget);
        expect(find.text('Etapas'), findsOneWidget);
        expect(find.text('Semilla'), findsNothing);
        expect(tester.takeException(), isNull);

        // Switch to Por etapa -> Siembra / Inoc. -> Resumen y reporte de semilla.
        await tester.tap(find.text('Por etapa'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Siembra / Inoc. (0/1)'));
        await tester.pumpAndSettle();
        expect(find.text('Resumen y reporte de semilla'), findsOneWidget);
        await tester.tap(find.text('Resumen y reporte de semilla'));
        await tester.pumpAndSettle();

        expect(find.text('Subtotal foliar (1)'), findsOneWidget);
        expect(find.text('Bs 500.00'), findsWidgets);
        expect(find.text('Subtotal inoculantes (0)'), findsOneWidget);
        final reportScroll = find
            .descendant(
              of: find.byType(SeedTreatmentsSheet),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('Inoculante A'),
          200,
          scrollable: reportScroll,
        );
        expect(find.text('Inoculante A'), findsOneWidget);

        // Open creation form.
        await tester.tap(find.text('Nuevo tratamiento').first);
        await tester.pumpAndSettle();

        // Select plot.
        final plotDropdown = find
            .descendant(
              of: find.byType(SeedTreatmentFormSheet),
              matching: find.byType(DropdownButtonFormField<String>),
            )
            .first;
        await tester.ensureVisible(plotDropdown);
        await tester.tap(plotDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Lote Norte').last);
        await tester.pumpAndSettle();

        // Enter bags and weight per bag.
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Bolsas de semilla *'),
          '44',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Peso por bolsa (kg) *'),
          '50',
        );
        await tester.pumpAndSettle();

        expect(find.text('Toneladas de semilla: 2.2 tn'), findsOneWidget);

        // Open SeedTreatmentItemEditorSheet.
        final addItemBtn = find.widgetWithText(FilledButton, 'Agregar insumo');
        await tester.ensureVisible(addItemBtn);
        await tester.pumpAndSettle();
        await tester.tap(addItemBtn);
        await tester.pumpAndSettle();

        // Pick product from canonical catalog picker.
        await tester.tap(find.text('Buscar producto del catálogo *'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Inoculante A').last);
        await tester.pumpAndSettle();

        // Enter dose per tonne.
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Dosis (L/tn) *'),
          '2.00',
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('4.4 L'), findsWidgets);
        await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
        await tester.pumpAndSettle();

        expect(find.textContaining('Bs 440.00'), findsWidgets);

        await tester.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await tester.pumpAndSettle();

        // Verify saved treatment and updated subtotals/reconciliation in sheet.
        tester.state<ScrollableState>(reportScroll).position.jumpTo(0);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Tratamientos registrados (1)'),
          180,
          scrollable: reportScroll,
        );
        expect(find.text('Tratamientos registrados (1)'), findsOneWidget);
        expect(find.text('Subtotal foliar (1)'), findsOneWidget);
        expect(find.text('Subtotal inoculantes (1)'), findsOneWidget);
        expect(find.text('Bs 440.00'), findsWidgets);
        await tester.scrollUntilVisible(
          find.text('5.6 L'),
          180,
          scrollable: reportScroll,
        );
        expect(find.text('5.6 L'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Close sheet and confirm generic foliar list remains clean.
        await tester.tap(find.byTooltip('Cerrar').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Lista'));
        await tester.pumpAndSettle();

        expect(find.text('1. Etapa Foliar 1'), findsOneWidget);
        expect(find.text('1. Tratamiento de semilla'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await db.close();
        tester.view.reset();
      }
    },
  );
}
