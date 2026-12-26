import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late CampanasRepository campaigns;
  late CashLedgerRepository ledger;
  late String current;
  late String a;
  late String b;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    campaigns = CampanasRepository(db);
    ledger = CashLedgerRepository(db);
    current = await campaigns.createCampana(
      nombre: 'Invierno 2026',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    a = await campaigns.createProductor(nombre: 'Ada');
    b = await campaigns.createProductor(nombre: 'Bruno');
    for (final id in [a, b]) {
      await campaigns.createLote(
        campanaId: current,
        productorId: id,
        nombreLote: 'Campo',
        hectareasScale2: 1000,
      );
    }
  });

  Future<void> move(
    CashCategory category,
    int cents, {
    String date = '2026-05-02',
    String? partner,
    int withheld = 0,
    String? origin,
    String? campaignId,
  }) async {
    await ledger.recordMovement(
      campaignId: campaignId ?? current,
      category: category,
      date: date,
      description: 'Comprobante local',
      grossCents: cents,
      withheldCents: withheld,
      partnerId: partner,
      originCampaignId: origin,
    );
  }

  test('running balances post gross less documented withholding once', () async {
    expect(estimateInterestWithholdingCents(1005), 131);
    await move(CashCategory.personalExpense, 700, date: '2026-05-03');
    await move(CashCategory.industryPayment, 10000);
    await move(CashCategory.bankInterest, 1005, withheld: 131);
    await move(CashCategory.agriculturalExpense, 1375, date: '2026-05-04');
    await move(CashCategory.thirdPartyLoan, 99, date: '2026-05-05');
    final snapshot = await ledger.getSnapshot(current);
    expect(snapshot.entries.first.date, '2026-05-02');
    expect(snapshot.entries.last.balanceCents, 8700);
    expect(snapshot.incomeCents, 10874);
    expect(snapshot.expenseCents, 2174);
    expect(snapshot.closingCents, 8700);
    expect(snapshot.entries.where((row) => row.category == CashCategory.bankInterest).single.signedCents, 874);
    await expectLater(move(CashCategory.supplierRefund, 100, withheld: 2), throwsArgumentError);
    await expectLater(move(CashCategory.bankInterest, 100, withheld: 100), throwsArgumentError);
    await expectLater(move(CashCategory.otherIncome, 100, date: '2026-02-30'), throwsArgumentError);
    expect((await ledger.getSnapshot(current)).entries, hasLength(5));
  });

  test('cutoff verification detects backdated changes but not later cash', () async {
    await move(CashCategory.industryPayment, 5000);
    await move(CashCategory.agriculturalExpense, 1000, date: '2026-05-04');
    await ledger.recordVerification(
      campaignId: current,
      date: '2026-05-02',
      observedCents: 4995,
      reference: 'Extracto',
    );
    var snapshot = await ledger.getSnapshot(current);
    expect(snapshot.verification!.bookCents, 5000);
    expect(snapshot.verification!.differenceCents, -5);
    expect(snapshot.verification!.bookChanged, isFalse);
    expect(snapshot.closingCents, 4000);
    await move(CashCategory.supplierRefund, 25);
    snapshot = await ledger.getSnapshot(current);
    expect(snapshot.verification!.recordedBookCents, 5000);
    expect(snapshot.verification!.bookCents, 5025);
    expect(snapshot.verification!.differenceCents, -30);
    expect(snapshot.verification!.bookChanged, isTrue);
  });

  test('partner compensation conserves claims and never changes cash', () async {
    await move(CashCategory.partnerAdvance, 30000, partner: a);
    await move(CashCategory.partnerRepayment, 4000, partner: a);
    final outsider = await campaigns.createProductor(nombre: 'Otro');
    await expectLater(move(CashCategory.partnerAdvance, 100, partner: outsider), throwsStateError);
    await expectLater(ledger.recordCompensation(
      campaignId: current, date: '2026-05-03',
      fromProducerId: a, toProducerId: a, amountCents: 5000, description: 'No bilateral',
    ), throwsArgumentError);
    await ledger.recordCompensation(
      campaignId: current, date: '2026-05-03',
      fromProducerId: a, toProducerId: b, amountCents: 5000, description: 'Grano compartido',
    );
    final snapshot = await ledger.getSnapshot(current);
    expect(snapshot.entries, hasLength(2));
    expect(snapshot.closingCents, 26000);
    expect(snapshot.partnerBalances.singleWhere((row) => row.producerId == a).balanceCents, 21000);
    expect(snapshot.partnerBalances.singleWhere((row) => row.producerId == b).balanceCents, 5000);
    expect(snapshot.compensations.single.description, 'Grano compartido');
  });

  test('carry-forward is separate from income, auditable and not duplicable', () async {
    final origin = await campaigns.createCampana(
      nombre: 'Verano 2025', estado: CampanaEstados.activa, fechaInicio: '2025-11-01',
    );
    await move(CashCategory.industryPayment, 12000, campaignId: origin, date: '2026-04-01');
    await expectLater(move(CashCategory.carryForward, 12000, origin: origin), throwsStateError);
    await campaigns.updateCampana(
      id: origin, nombre: 'Verano 2025', estado: CampanaEstados.cerrada,
      fechaInicio: '2025-11-01', fechaFin: '2026-04-30',
    );
    await expectLater(move(CashCategory.carryForward, 12001, origin: origin), throwsStateError);
    await move(CashCategory.carryForward, 12000, origin: origin);
    final newer = await campaigns.createCampana(
      nombre: 'Verano 2026', estado: CampanaEstados.activa, fechaInicio: '2026-11-01',
    );
    await expectLater(move(CashCategory.carryForward, 100, origin: origin, campaignId: newer, date: '2026-11-02'), throwsStateError);
    await expectLater(move(CashCategory.otherIncome, 500, campaignId: origin), throwsStateError);
    expect((await ledger.getSnapshot(origin)).closingCents, 12000);
    final snapshot = await ledger.getSnapshot(current);
    expect(snapshot.entries.single.originCampaignName, 'Verano 2025');
    expect(snapshot.openingCents, 12000);
    expect(snapshot.incomeCents, 0);
    expect(snapshot.closingCents, 12000);
  });
}
