import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const narrowSize = Size(360, 800);

  Finder navLabel(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.byTooltip(label),
  );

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

  Future<void> pumpAppAt360(WidgetTester tester, AppDatabase db) async {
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
    'navigates to Terceros por Cobrar at 360px, shows held notes, and records locale decimal and full abonos without touching stock',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final supplierId = AppDatabase.newId();
          final productId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-06-01',
                ),
              );
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierId,
                  nombre: 'Agropecuaria Salinas',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: productId,
                  nombreCanonico: 'Oberon 240 SC',
                  unidad: 'L',
                  categoria: 'INSECTICIDA',
                ),
              );

          await ComprasRepository(db).createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-101',
              date: '2026-06-05',
              declaredCents: 90000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 100000,
                  unitPriceOriginal: 500000,
                  destination: PurchaseDestinations.campanaActual,
                  deliveryState: PurchaseDeliveryStates.recibido,
                ),
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 40000,
                  unitPriceOriginal: 1000000,
                  destination: PurchaseDestinations.terceroPorCobrar,
                  deliveryState: PurchaseDeliveryStates.porRecoger,
                  thirdPartyName: 'Ing. Rojas',
                ),
              ],
            ),
          );
        });

        await pumpAppAt360(tester, db);

        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();

        expect(find.text('Notas'), findsOneWidget);
        expect(find.text('Por Recoger'), findsOneWidget);
        expect(find.text('Devoluciones'), findsOneWidget);
        expect(find.text('Terceros por Cobrar'), findsOneWidget);

        await scrollAndTap(tester, find.text('Terceros por Cobrar'));

        expect(find.text('Ing. Rojas'), findsOneWidget);
        expect(find.text('Por recoger'), findsOneWidget);
        expect(find.text('Adeudado: Bs 400.00'), findsWidgets);
        expect(find.text('Cobrado: Bs 0.00'), findsWidgets);
        expect(find.text('Saldo: Bs 400.00'), findsOneWidget);

        final registerButton = find.ancestor(
          of: find.text('Registrar abono'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        );
        expect(registerButton, findsOneWidget);
        expect(tester.getSize(registerButton).height, greaterThanOrEqualTo(40));

        await scrollAndTap(tester, registerButton);

        await enterTextAndUnfocus(
          tester,
          find.widgetWithText(TextFormField, 'Monto del abono (Bs) *'),
          '150,50',
        );
        await scrollAndTap(tester, find.text('Guardar abono'));

        expect(find.text('Cobrado: Bs 150.50'), findsWidgets);
        expect(find.text('Saldo: Bs 249.50'), findsOneWidget);
        expect(find.text('Abonos (1):'), findsOneWidget);

        await tester.runAsync(() async {
          final payments = await db.select(db.terceroAbonos).get();
          expect(payments, hasLength(1));
          expect(payments.single.montoBs, 15050);
          final lot = await db.select(db.lotesStock).getSingle();
          expect(lot.cantidadDisponible, 100000);
        });

        await scrollAndTap(tester, find.text('Registrar abono'));
        await scrollAndTap(tester, find.text('Total pendiente (Bs 249.50)'));
        await scrollAndTap(tester, find.text('Guardar abono'));

        expect(find.text('Saldado'), findsOneWidget);
        expect(find.text('Cobrado: Bs 400.00'), findsWidgets);
        expect(find.text('Saldo: Bs 0.00'), findsOneWidget);
        expect(find.text('Registrar abono'), findsNothing);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'displays Crédito label when later purchase returns reduce debt below collected payments at 360px',
    (WidgetTester tester) async {
      final db = AppDatabase(NativeDatabase.memory());

      try {
        late String thirdPartyItemId;

        await tester.runAsync(() async {
          final campaignId = AppDatabase.newId();
          final supplierId = AppDatabase.newId();
          final productId = AppDatabase.newId();

          await db
              .into(db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: campaignId,
                  nombre: 'Invierno 2026',
                  estado: const Value('ACTIVA'),
                  fechaInicio: '2026-06-01',
                ),
              );
          await db
              .into(db.proveedores)
              .insert(
                ProveedoresCompanion.insert(
                  id: supplierId,
                  nombre: 'AgroBig DATA',
                ),
              );
          await db
              .into(db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: productId,
                  nombreCanonico: 'Glifosato 480 SL',
                  unidad: 'L',
                  categoria: 'HERBICIDA',
                ),
              );

          final comprasRepo = ComprasRepository(db);
          final saved = await comprasRepo.createPurchase(
            PurchaseDraft(
              campaignId: campaignId,
              supplierId: supplierId,
              number: 'NV-202',
              date: '2026-06-05',
              declaredCents: 40000,
              lines: [
                PurchaseLineDraft(
                  productId: productId,
                  quantity: 40000,
                  unitPriceOriginal: 1000000,
                  destination: PurchaseDestinations.terceroPorCobrar,
                  deliveryState: PurchaseDeliveryStates.recibido,
                  thirdPartyName: 'Ing. Vargas',
                ),
              ],
            ),
          );
          thirdPartyItemId = (await comprasRepo.getItems(saved.noteId))
              .single
              .id;

          await ThirdPartyPaymentsRepository(db).registerPayment(
            itemId: thirdPartyItemId,
            date: '2026-06-06',
            amountCents: 30000,
            notes: 'Transferencia',
          );
        });

        await pumpAppAt360(tester, db);
        await tester.tap(navLabel('Compras'));
        await tester.pumpAndSettle();
        await scrollAndTap(tester, find.text('Terceros por Cobrar'));

        expect(find.text('Ing. Vargas'), findsOneWidget);
        expect(find.text('Adeudado: Bs 400.00'), findsWidgets);
        expect(find.text('Cobrado: Bs 300.00'), findsWidgets);
        expect(find.text('Saldo: Bs 100.00'), findsOneWidget);

        await tester.runAsync(() async {
          await ComprasRepository(db)
              .registerReturn(thirdPartyItemId, quantity: 20000);
        });
        await tester.pumpAndSettle();

        expect(find.text('Crédito'), findsOneWidget);
        expect(find.text('Adeudado: Bs 200.00'), findsWidgets);
        expect(find.text('Cobrado: Bs 300.00'), findsWidgets);
        expect(find.text('Crédito: Bs 100.00'), findsWidgets);
        expect(find.text('Abonos (1):'), findsOneWidget);
        expect(find.text('Registrar abono'), findsNothing);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );
}
