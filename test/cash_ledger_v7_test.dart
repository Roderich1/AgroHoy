import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late CashLedgerRepository ledger;
  late String campaign;
  late String partner;
  late String otherPartner;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    ledger = CashLedgerRepository(db);
    final campaigns = CampanasRepository(db);
    campaign = await campaigns.createCampana(
      nombre: 'Invierno 2026',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    partner = await campaigns.createProductor(nombre: 'Ana');
    otherPartner = await campaigns.createProductor(nombre: 'Bruno');
    for (final id in [partner, otherPartner]) {
      await campaigns.createLote(
        campanaId: campaign,
        productorId: id,
        nombreLote: 'Campo',
        hectareasScale2: 1000,
      );
    }
  });

  Future<String> move(
    CashCategory category,
    int cents, {
    String? partnerId,
    CashMovementOrigin? origin,
    String date = '2026-05-02',
  }) => ledger.recordMovement(
    campaignId: campaign,
    category: category,
    date: date,
    description: 'Comprobante local',
    grossCents: cents,
    partnerId: partnerId,
    origin: origin,
  );

  test(
    'reports a single opening balance and signed partner movements',
    () async {
      await move(CashCategory.openingBalance, 40000, date: '2026-05-01');
      await expectLater(move(CashCategory.openingBalance, 1), throwsStateError);
      await expectLater(
        db.customStatement(
          'INSERT INTO caja_movimientos '
          '(id,campana_id,fecha,categoria,concepto,monto_bruto_bs) '
          "VALUES ('raw-opening',?,'2026-05-02','SALDO_INICIAL_CAJA','Duplicado',1)",
          [campaign],
        ),
        throwsException,
      );
      await move(CashCategory.partnerContribution, 1200, partnerId: partner);
      await move(CashCategory.partnerAdvance, 100, partnerId: partner);
      await move(
        CashCategory.partnerWithdrawalAdvance,
        500,
        partnerId: partner,
      );
      await move(CashCategory.partnerRepayment, 300, partnerId: partner);
      await expectLater(
        move(CashCategory.partnerWithdrawalAdvance, 10),
        throwsArgumentError,
      );
      await ledger.recordCompensation(
        campaignId: campaign,
        date: '2026-05-03',
        fromProducerId: partner,
        toProducerId: otherPartner,
        amountCents: 200,
        description: 'Compensación bilateral',
      );

      final snapshot = await ledger.getSnapshot(campaign);
      expect(snapshot.openingCents, 40000);
      expect(snapshot.entries, hasLength(5));
      expect(snapshot.incomeCents, 1300);
      expect(snapshot.expenseCents, 800);
      expect(snapshot.closingCents, 40500);
      expect(snapshot.entries.first.originCampaignName, isNull);
      final withdrawals = snapshot.entries.where(
        (entry) => entry.category == CashCategory.partnerWithdrawalAdvance,
      );
      expect(withdrawals.single.signedCents, -500);
      final ana = snapshot.partnerBalances.singleWhere(
        (balance) => balance.producerId == partner,
      );
      expect(ana.aporteCents, 1300);
      expect(ana.retiroAnticipoCents, 500);
      expect(ana.pagoFinalCents, 300);
      expect(ana.compensationOutCents, 200);
      expect(ana.balanceCents, 300);
      expect(snapshot.partnerBalances.last.balanceCents, 200);
    },
  );

  test(
    'rejects replayed document origins without changing the cash balance',
    () async {
      const origin = CashMovementOrigin(
        table: CashOriginTable.purchaseNote,
        id: 'note-1',
      );
      await move(CashCategory.agriculturalExpense, 2175, origin: origin);
      await expectLater(
        move(CashCategory.agriculturalExpense, 2175, origin: origin),
        throwsStateError,
      );
      final snapshot = await ledger.getSnapshot(campaign);
      expect(snapshot.closingCents, -2175);
      expect(
        snapshot.entries.single.origin?.table,
        CashOriginTable.purchaseNote,
      );
      expect(snapshot.entries.single.origin?.id, 'note-1');

      Future<void> insertRaw(
        String id,
        String? table,
        String? document,
      ) => db.customStatement(
        'INSERT INTO caja_movimientos '
        '(id,campana_id,fecha,categoria,concepto,monto_bruto_bs,origen_tabla,origen_id) '
        'VALUES (?,?,\'2026-05-04\',\'GASTO_AGRICOLA\',\'Duplicado\',123,?,?)',
        [id, campaign, table, document],
      );
      await expectLater(
        insertRaw('raw-1', 'notas_compra', 'note-1'),
        throwsException,
      );
      await expectLater(
        insertRaw('raw-2', 'notas_compra', null),
        throwsException,
      );
      expect((await ledger.getSnapshot(campaign)).entries, hasLength(1));
    },
  );
}
