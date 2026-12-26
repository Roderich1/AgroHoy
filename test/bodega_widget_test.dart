import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/main.dart';

void main() {
  const mobileSize = Size(412, 915);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

  Future<void> pumpAgroHoyApp(WidgetTester tester, AppDatabase db) async {
    tester.view.physicalSize = mobileSize;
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
    await tester.runAsync(() async {
      await db.close();
    });
    tester.view.reset();
  }

  testWidgets(
    'displays expandable stock layers, PENDIENTE_FACTURA shortage, and filtered Kardex',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final glyphoId = AppDatabase.newId();
          final shortageProdId = AppDatabase.newId();
          final producerId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-04-01',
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
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: shortageProdId,
                  nombreCanonico: 'Benzoato 20%',
                  unidad: 'kg',
                  categoria: 'INSECTICIDA',
                ),
              );
          await db
              .into(db.productores)
              .insert(
                ProductoresCompanion.insert(
                  id: producerId,
                  nombre: 'Carlos Pérez',
                ),
              );

          await InventarioRepository(db).createInitialBalance(
            campaignId: campaignId,
            productId: glyphoId,
            quantity: 200000,
            unitCost: 800000,
            date: '2026-04-05',
            ownerProducerId: producerId,
          );

          await db
              .into(db.movimientosKardex)
              .insert(
                MovimientosKardexCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaId: campaignId,
                  productoId: shortageProdId,
                  loteStockId: const Value(null),
                  tipo: KardexMovementTypes.aplicacion,
                  cantidadSigned: -50000,
                  costoUnitBs: const Value(0),
                  referenciaTabla: const Value('aplicacion_items'),
                  referenciaId: Value(AppDatabase.newId()),
                  observaciones: const Value(
                    'PENDIENTE_FACTURA: Consumo sin lote',
                  ),
                ),
              );
        });

        await pumpAgroHoyApp(tester, db);

        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Bodega'),
          ),
          findsOneWidget,
        );
        expect(find.text('Catálogo'), findsOneWidget);
        expect(find.text('Glifosato 480 SL'), findsOneWidget);
        expect(find.text('20 L'), findsOneWidget);
        expect(find.text('Valor: Bs 1600.00'), findsOneWidget);
        expect(find.text('Benzoato 20%'), findsOneWidget);
        expect(find.text('Pendiente factura: 5 kg'), findsOneWidget);
        expect(find.text('Ingreso: 2026-04-05'), findsNothing);

        await tester.tap(find.text('Glifosato 480 SL'));
        await tester.pumpAndSettle();

        expect(find.text('20 L • Bs 80.00/L'), findsOneWidget);
        expect(find.text('Prepagado'), findsOneWidget);
        expect(find.text('Ingreso: 2026-04-05'), findsOneWidget);
        expect(find.text('Carlos Pérez'), findsOneWidget);

        await tester.tap(find.text('Movimientos'));
        await tester.pumpAndSettle();

        expect(find.text('+20 L'), findsOneWidget);
        expect(find.text('Costo unit.: Bs 80.00'), findsOneWidget);
        expect(find.text('-5 kg'), findsOneWidget);

        // Open Filtros bottom sheet -> verify 5 operational types (no Préstamo a tercero) and filter by Aplicación.
        await tester.tap(find.byIcon(Icons.tune_rounded));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DropdownButtonFormField<String?>, 'Tipo'));
        await tester.pumpAndSettle();
        for (final label in const <String>[
          'Saldo inicial',
          'Compra',
          'Devolución',
          'Aplicación',
          'Ajuste por conteo',
        ]) {
          expect(find.text(label), findsAtLeastNWidgets(1));
        }
        expect(find.text('Préstamo a tercero'), findsNothing);
        await tester.tap(find.text('Aplicación').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
        await tester.pumpAndSettle();

        expect(find.text('-5 kg'), findsOneWidget);
        expect(find.text('+20 L'), findsNothing);

        await tester.tap(find.byIcon(Icons.tune_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DropdownButtonFormField<String?>, 'Producto'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Glifosato 480 SL').last);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Aplicar'));
        await tester.pumpAndSettle();

        expect(find.text('Sin movimientos para los filtros'), findsOneWidget);
        await tester.tap(find.text('Limpiar filtros'));
        await tester.pumpAndSettle();

        expect(find.text('+20 L'), findsOneWidget);
        expect(find.text('-5 kg'), findsOneWidget);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'creates Saldo inicial from form sheet with validation and updates Stock and Kardex',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: AppDatabase.newId(),
                  nombre: 'Verano 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-05-01',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: AppDatabase.newId(),
                  nombreCanonico: 'Atrazina 500 SC',
                  unidad: 'L',
                  categoria: 'HERBICIDA',
                ),
              );
        });

        await pumpAgroHoyApp(tester, db);

        await tester.tap(navLabel('Bodega'));
        await tester.pumpAndSettle();

        expect(find.text('Bodega sin stock activo'), findsOneWidget);

        await tester.tap(find.text('Saldo inicial').first);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Guardar'));
        await tester.tap(find.text('Guardar'));
        await tester.pumpAndSettle();

        expect(find.text('Ingresa la cantidad inicial.'), findsOneWidget);
        expect(find.text('Ingresa el costo unitario.'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Cantidad *'),
          '12.5000',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Costo unitario (Bs) *'),
          '45.2500',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Fecha de ingreso *'),
          '2026-05-10',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Guardar'));
        await tester.tap(find.text('Guardar'));
        await tester.pumpAndSettle();

        expect(find.text('Atrazina 500 SC'), findsOneWidget);
        expect(find.text('12.5 L'), findsOneWidget);
        expect(find.text('Valor: Bs 565.63'), findsOneWidget);

        await tester.tap(find.text('Atrazina 500 SC'));
        await tester.pumpAndSettle();

        expect(find.text('12.5 L • Bs 45.25/L'), findsOneWidget);
        expect(find.text('Ingreso: 2026-05-10'), findsOneWidget);
        expect(find.text('Prepagado'), findsOneWidget);
        expect(find.text('Bodega común'), findsOneWidget);

        await tester.tap(find.text('Movimientos'));
        await tester.pumpAndSettle();

        expect(find.text('+12.5 L'), findsOneWidget);
        expect(find.text('Costo unit.: Bs 45.25'), findsOneWidget);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
