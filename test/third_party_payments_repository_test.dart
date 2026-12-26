import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/utils/scaled_decimal.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'watchAccounts returns empty list for unknown or blank campaignId',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final repo = ThirdPartyPaymentsRepository(db);
      expect(await repo.watchAccounts('').first, isEmpty);
      expect(await repo.watchAccounts('   ').first, isEmpty);
      expect(await repo.watchAccounts('non-existent-campaign').first, isEmpty);
    },
  );

  test('records partial and full BOB payments separately per item without modifying stock or kardex', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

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
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          ),
        );

    final comprasRepo = ComprasRepository(db);
    final saveResult = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'NV-100',
        date: '2026-06-05',
        declaredCents: 82000,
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
            unitPriceOriginal: 800000,
            destination: PurchaseDestinations.terceroPorCobrar,
            deliveryState: PurchaseDeliveryStates.recibido,
            thirdPartyName: 'Ing. Pérez',
          ),
        ],
      ),
    );

    final items = await comprasRepo.getItems(saveResult.noteId);
    final thirdPartyItem = items.singleWhere(
      (item) => item.destino == PurchaseDestinations.terceroPorCobrar,
    );

    final initialLots = await db.select(db.lotesStock).get();
    final initialKardex = await db.select(db.movimientosKardex).get();
    expect(initialLots, hasLength(1));
    expect(initialLots.single.cantidadDisponible, 100000);
    expect(initialKardex, hasLength(1));

    final paymentsRepo = ThirdPartyPaymentsRepository(db);

    final payment1Id = await paymentsRepo.registerPayment(
      itemId: thirdPartyItem.id,
      date: '2026-06-10',
      amountCents: 12000,
      notes: 'Efectivo',
    );

    final afterPartial = await paymentsRepo.watchAccounts(campaignId).first;
    expect(afterPartial, hasLength(1));
    expect(afterPartial.single.itemId, thirdPartyItem.id);
    expect(afterPartial.single.owedCents, 32000);
    expect(afterPartial.single.collectedCents, 12000);
    expect(afterPartial.single.outstandingCents, 20000);
    expect(afterPartial.single.creditCents, 0);
    expect(afterPartial.single.status, ThirdPartyAccountStatus.partial);
    expect(afterPartial.single.payments, hasLength(1));
    expect(afterPartial.single.payments.single.id, payment1Id);
    expect(afterPartial.single.payments.single.syncStatus, 'PENDING');
    expect(afterPartial.single.payments.single.montoBs, 12000);
    expect(afterPartial.single.payments.single.observaciones, 'Efectivo');
    expect(afterPartial.single.payments.single.createdAt, greaterThan(0));
    expect(afterPartial.single.payments.single.updatedAt, greaterThan(0));

    final payment2Id = await paymentsRepo.registerPayment(
      itemId: thirdPartyItem.id,
      date: '2026-06-12',
      amountCents: 20000,
      notes: 'QR',
    );
    expect(payment2Id, isNot(payment1Id));

    final afterFull = await paymentsRepo.watchAccounts(campaignId).first;
    expect(afterFull, hasLength(1));
    expect(afterFull.single.owedCents, 32000);
    expect(afterFull.single.collectedCents, 32000);
    expect(afterFull.single.outstandingCents, 0);
    expect(afterFull.single.creditCents, 0);
    expect(afterFull.single.isSettled, isTrue);
    expect(afterFull.single.status, ThirdPartyAccountStatus.settled);
    expect(afterFull.single.payments, hasLength(2));
    expect(
      afterFull.single.payments.map((p) => p.id),
      containsAll(<String>[payment1Id, payment2Id]),
    );

    final lotsAfter = await db.select(db.lotesStock).get();
    final kardexAfter = await db.select(db.movimientosKardex).get();
    expect(lotsAfter, hasLength(1));
    expect(lotsAfter.single.cantidadDisponible, 100000);
    expect(kardexAfter, hasLength(1));
    expect(kardexAfter.single.id, initialKardex.single.id);
  });

  test('refuses overpayment, non-tercero items, invalid dates, non-positive or excessive cents, and closed campaigns', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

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
          ProveedoresCompanion.insert(id: supplierId, nombre: 'AgroBig DATA'),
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

    final comprasRepo = ComprasRepository(db);
    final saveResult = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'NV-200',
        date: '2026-06-05',
        declaredCents: 40000,
        lines: [
          PurchaseLineDraft(
            productId: productId,
            quantity: 20000,
            unitPriceOriginal: 500000,
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
          PurchaseLineDraft(
            productId: productId,
            quantity: 20000,
            unitPriceOriginal: 1000000,
            destination: PurchaseDestinations.terceroPorCobrar,
            deliveryState: PurchaseDeliveryStates.recibido,
            thirdPartyName: 'Ing. Ruiz',
          ),
          PurchaseLineDraft(
            productId: productId,
            quantity: 10000,
            unitPriceOriginal: 1000000,
            destination: PurchaseDestinations.terceroPorCobrar,
            deliveryState: PurchaseDeliveryStates.recibido,
            thirdPartyName: 'Ing. Mendoza',
          ),
        ],
      ),
    );

    final items = await comprasRepo.getItems(saveResult.noteId);
    final campaignItem = items.singleWhere(
      (i) => i.destino == PurchaseDestinations.campanaActual,
    );
    final terceroItems = items
        .where((i) => i.destino == PurchaseDestinations.terceroPorCobrar)
        .toList(growable: false);
    final item200Bs = terceroItems.singleWhere(
      (i) => i.terceroNombre == 'Ing. Ruiz',
    );
    final item100Bs = terceroItems.singleWhere(
      (i) => i.terceroNombre == 'Ing. Mendoza',
    );

    final paymentsRepo = ThirdPartyPaymentsRepository(db);

    await expectLater(
      paymentsRepo.registerPayment(
        itemId: item200Bs.id,
        date: '2026-06-10',
        amountCents: 20001,
      ),
      throwsStateError,
    );

    await expectLater(
      paymentsRepo.registerPayment(
        itemId: campaignItem.id,
        date: '2026-06-10',
        amountCents: 1000,
      ),
      throwsStateError,
    );

    await expectLater(
      paymentsRepo.registerPayment(
        itemId: 'unknown-item-id',
        date: '2026-06-10',
        amountCents: 1000,
      ),
      throwsStateError,
    );

    for (final badDate in const ['', '2026-02-30', '2026/06/10', 'invalid']) {
      await expectLater(
        paymentsRepo.registerPayment(
          itemId: item200Bs.id,
          date: badDate,
          amountCents: 1000,
        ),
        throwsArgumentError,
      );
    }

    for (final badCents in <int>[0, -100, ScaledDecimal.maxCentsScale2 + 1]) {
      await expectLater(
        paymentsRepo.registerPayment(
          itemId: item200Bs.id,
          date: '2026-06-10',
          amountCents: badCents,
        ),
        throwsRangeError,
      );
    }

    await paymentsRepo.registerPayment(
      itemId: item200Bs.id,
      date: '2026-06-10',
      amountCents: 5000,
    );
    await expectLater(
      paymentsRepo.registerPayment(
        itemId: item200Bs.id,
        date: '2026-06-11',
        amountCents: 15001,
      ),
      throwsStateError,
    );

    await paymentsRepo.registerPayment(
      itemId: item200Bs.id,
      date: '2026-06-11',
      amountCents: 15000,
    );
    await expectLater(
      paymentsRepo.registerPayment(
        itemId: item200Bs.id,
        date: '2026-06-12',
        amountCents: 1,
      ),
      throwsStateError,
    );

    await (db.update(db.campanas)..where((t) => t.id.equals(campaignId))).write(
      const CampanasCompanion(estado: Value('CERRADA')),
    );

    await expectLater(
      paymentsRepo.registerPayment(
        itemId: item100Bs.id,
        date: '2026-06-12',
        amountCents: 1000,
      ),
      throwsStateError,
    );

    final persistedPayments = await db.select(db.terceroAbonos).get();
    expect(persistedPayments, hasLength(2));
    expect(
      persistedPayments.fold<int>(0, (sum, row) => sum + row.montoBs),
      20000,
    );
  });

  test('includes held POR_RECOGER notes and shows separate credit when later purchase returns reduce debt below collected', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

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

    final comprasRepo = ComprasRepository(db);
    final saveResult = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'NV-300',
        date: '2026-06-05',
        declaredCents: 40000,
        lines: [
          PurchaseLineDraft(
            productId: productId,
            quantity: 40000,
            unitPriceOriginal: 1000000,
            destination: PurchaseDestinations.terceroPorCobrar,
            deliveryState: PurchaseDeliveryStates.porRecoger,
            thirdPartyName: 'Ing. Vargas',
          ),
        ],
      ),
    );

    final heldItem = (await comprasRepo.getItems(saveResult.noteId)).single;
    final paymentsRepo = ThirdPartyPaymentsRepository(db);

    final initialAccounts = await paymentsRepo.watchAccounts(campaignId).first;
    expect(initialAccounts, hasLength(1));
    expect(initialAccounts.single.isHeld, isTrue);
    expect(initialAccounts.single.owedCents, 40000);
    expect(initialAccounts.single.collectedCents, 0);
    expect(initialAccounts.single.outstandingCents, 40000);

    final paymentId = await paymentsRepo.registerPayment(
      itemId: heldItem.id,
      date: '2026-06-07',
      amountCents: 30000,
      notes: 'Anticipo',
    );

    await expectLater(
      comprasRepo.deletePurchaseItem(heldItem.id),
      throwsStateError,
    );
    await expectLater(
      comprasRepo.deletePurchase(saveResult.noteId),
      throwsStateError,
    );
    // Later return of 2 L reduces net debt from 400.00 Bs to 200.00 Bs.
    await comprasRepo.registerReturn(heldItem.id, quantity: 20000);

    final accountsAfterReturn = await paymentsRepo
        .watchAccounts(campaignId)
        .first;
    expect(accountsAfterReturn, hasLength(1));
    final account = accountsAfterReturn.single;
    expect(account.owedCents, 20000);
    expect(account.collectedCents, 30000);
    expect(account.netBalanceCents, -10000);
    expect(account.outstandingCents, 0);
    expect(account.creditCents, 10000);
    expect(account.hasCredit, isTrue);
    expect(account.isSettled, isFalse);
    expect(account.canRegisterPayment, isFalse);
    expect(account.status, ThirdPartyAccountStatus.credit);
    expect(account.payments, hasLength(1));
    expect(account.payments.single.id, paymentId);
    expect(account.payments.single.montoBs, 30000);

    final summary = ThirdPartyReceivablesSummary.fromAccounts(
      accountsAfterReturn,
    );
    expect(summary.totalOwedCents, 20000);
    expect(summary.totalCollectedCents, 30000);
    expect(summary.totalOutstandingCents, 0);
    expect(summary.totalCreditCents, 10000);

    await expectLater(
      paymentsRepo.registerPayment(
        itemId: heldItem.id,
        date: '2026-06-09',
        amountCents: 100,
      ),
      throwsStateError,
    );
  });
}
