import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late ComprasRepository purchases;
  late ThirdPartyPaymentsRepository payments;
  late CashLedgerRepository cash;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    purchases = ComprasRepository(db);
    payments = ThirdPartyPaymentsRepository(db);
    cash = CashLedgerRepository(db);
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: 'campaign',
            nombre: 'Campaña de prueba',
            fechaInicio: '2026-05-01',
          ),
        );
    await db
        .into(db.proveedores)
        .insert(
          ProveedoresCompanion.insert(
            id: 'supplier',
            nombre: 'Proveedor de prueba',
          ),
        );
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: 'product',
            nombreCanonico: 'Producto de prueba',
            unidad: 'L',
            categoria: 'HERBICIDA',
          ),
        );
  });

  tearDown(() async => db.close());

  PurchaseDraft draft(String number, {int discountCents = 425}) =>
      PurchaseDraft(
        campaignId: 'campaign',
        supplierId: 'supplier',
        number: number,
        date: '2026-05-07',
        currency: PurchaseCurrencies.usd,
        exchangeRate: 69600,
        declaredCents: 18000,
        discountCents: discountCents,
        lines: const [
          PurchaseLineDraft(
            productId: 'product',
            quantity: 20000,
            unitPriceOriginal: 100000,
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
          PurchaseLineDraft(
            productId: 'product',
            quantity: 10000,
            unitPriceOriginal: 50000,
            destination: PurchaseDestinations.terceroPorCobrar,
            deliveryState: PurchaseDeliveryStates.recibido,
            thirdPartyName: 'Tercero de prueba',
          ),
        ],
      );

  Future<String> thirdPartyItemId(String noteId) async =>
      (await purchases.getItems(noteId))
          .singleWhere(
            (item) => item.destino == PurchaseDestinations.terceroPorCobrar,
          )
          .id;

  Future<void> failCashInsert() => db.customStatement('''
    CREATE TRIGGER reject_cash_in_fixture BEFORE INSERT ON caja_movimientos
    BEGIN SELECT RAISE(ABORT, 'fixture-cash-failure'); END;
  ''');

  test(
    'default purchase and abono change their subledgers, not cash',
    () async {
      final note = await purchases.createPurchase(draft('QA-default'));
      final itemId = await thirdPartyItemId(note.noteId);
      await payments.registerPayment(
        itemId: itemId,
        date: '2026-05-08',
        amountCents: 1000,
      );

      expect((await cash.getSnapshot('campaign')).closingCents, 0);
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);
      expect(await db.select(db.lotesStock).get(), hasLength(1));
      expect(await db.select(db.movimientosKardex).get(), hasLength(1));
      expect(
        (await payments.watchAccounts('campaign').first)
            .single
            .outstandingCents,
        2480,
      );
    },
  );

  test(
    'opt-in posts exact converted purchase and exact received payment once',
    () async {
      final note = await purchases.createPurchaseNote(
        draft('QA-opt-in'),
        registerInCashLedger: true,
      );
      final itemId = await thirdPartyItemId(note.noteId);
      final paymentId = await payments.recordPayment(
        itemId: itemId,
        date: '2026-05-08',
        amountCents: 1234,
        registerInCashLedger: true,
      );

      final snapshot = await cash.getSnapshot('campaign');
      expect(snapshot.entries.map((entry) => entry.category), [
        CashCategory.agriculturalExpense,
        CashCategory.loanRepayment,
      ]);
      expect(snapshot.entries.map((entry) => entry.date), [
        '2026-05-07',
        '2026-05-08',
      ]);
      expect(snapshot.entries.map((entry) => entry.signedCents), [
        -16975,
        1234,
      ]);
      expect(snapshot.entries.map((entry) => entry.origin!.table), [
        CashOriginTable.purchaseNote,
        CashOriginTable.thirdPartyPayment,
      ]);
      expect(snapshot.entries.map((entry) => entry.origin!.id), [
        note.noteId,
        paymentId,
      ]);
      expect(snapshot.closingCents, -15741);
      expect(
        (await payments.watchAccounts('campaign').first)
            .single
            .outstandingCents,
        2246,
      );

      await expectLater(
        cash.recordMovement(
          campaignId: 'campaign',
          category: CashCategory.agriculturalExpense,
          date: '2026-05-07',
          description: 'Duplicado',
          grossCents: 16975,
          origin: CashMovementOrigin(
            table: CashOriginTable.purchaseNote,
            id: note.noteId,
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        cash.recordMovement(
          campaignId: 'campaign',
          category: CashCategory.loanRepayment,
          date: '2026-05-08',
          description: 'Duplicado',
          grossCents: 1234,
          origin: CashMovementOrigin(
            table: CashOriginTable.thirdPartyPayment,
            id: paymentId,
          ),
        ),
        throwsStateError,
      );
      expect((await cash.getSnapshot('campaign')).entries, hasLength(2));
    },
  );

  test(
    'cash insert failure rolls back purchase, stock lot and Kardex',
    () async {
      await failCashInsert();
      await expectLater(
        purchases.createPurchase(
          draft('QA-rollback'),
          registerInCashLedger: true,
        ),
        throwsA(
          predicate(
            (error) => error.toString().contains('fixture-cash-failure'),
          ),
        ),
      );
      expect(await db.select(db.notasCompra).get(), isEmpty);
      expect(await db.select(db.notaCompraItems).get(), isEmpty);
      expect(await db.select(db.lotesStock).get(), isEmpty);
      expect(await db.select(db.movimientosKardex).get(), isEmpty);
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);
    },
  );

  test(
    'cash insert failure rolls back abono and leaves the receivable intact',
    () async {
      final purchase = await purchases.createPurchase(
        draft('QA-abono-rollback'),
      );
      final itemId = await thirdPartyItemId(purchase.noteId);
      await failCashInsert();
      await expectLater(
        payments.registerPayment(
          itemId: itemId,
          date: '2026-05-08',
          amountCents: 1000,
          registerInCashLedger: true,
        ),
        throwsA(
          predicate(
            (error) => error.toString().contains('fixture-cash-failure'),
          ),
        ),
      );
      expect(await db.select(db.terceroAbonos).get(), isEmpty);
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);
      expect(
        (await payments.watchAccounts('campaign').first)
            .single
            .outstandingCents,
        3480,
      );
      expect(await db.select(db.lotesStock).get(), hasLength(1));
      expect(await db.select(db.movimientosKardex).get(), hasLength(1));
    },
  );

  test(
    'zero or negative net expense cannot create a linked purchase',
    () async {
      for (final discount in [17400, 17401]) {
        await expectLater(
          purchases.createPurchaseNote(
            draft('QA-nonpositive', discountCents: discount),
            registerInCashLedger: true,
          ),
          throwsArgumentError,
        );
      }
      expect(await db.select(db.notasCompra).get(), isEmpty);
      expect(await db.select(db.notaCompraItems).get(), isEmpty);
      expect(await db.select(db.lotesStock).get(), isEmpty);
      expect(await db.select(db.movimientosKardex).get(), isEmpty);
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);
    },
  );
}
