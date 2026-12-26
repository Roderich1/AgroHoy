import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/conciliacion/data/campaign_close_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late CashLedgerRepository ledger;
  late CampaignCloseService closer;
  late String source;
  late String target;
  late String ana;
  late String beto;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    ledger = CashLedgerRepository(db);
    closer = CampaignCloseService(db);
    final campanas = CampanasRepository(db);
    source = await campanas.createCampana(
      nombre: 'Invierno',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    target = await campanas.createCampana(
      nombre: 'Verano',
      estado: CampanaEstados.planificada,
      fechaInicio: '2026-10-01',
    );
    ana = await campanas.createProductor(nombre: 'Ana');
    beto = await campanas.createProductor(nombre: 'Beto');
    for (final (campaign, producer) in [
      (source, ana),
      (source, beto),
      (target, ana),
    ]) {
      await campanas.createLote(
        campanaId: campaign,
        productorId: producer,
        nombreLote: 'Lote QA',
        hectareasScale2: 100,
      );
    }
  });

  tearDown(() async => db.close());

  Future<void> movement(
    CashCategory category,
    int cents, {
    String? partner,
  }) async {
    await ledger.recordMovement(
      campaignId: source,
      date: '2026-06-01',
      category: category,
      description: 'Movimiento QA',
      grossCents: cents,
      partnerId: partner,
    );
  }

  CampaignCloseRequest request({bool partners = false}) => CampaignCloseRequest(
    closingCampaignId: source,
    closeDate: '2026-09-30',
    nextCampaign: UseExistingNextCampaign(campaignId: target),
    carryOverCashBalance: true,
    carryOverPartnerBalances: partners,
  );

  test('carries cash and eligible signed partner claims once', () async {
    await movement(CashCategory.openingBalance, 5000);
    await movement(CashCategory.partnerContribution, 700, partner: ana);
    await movement(CashCategory.partnerWithdrawalAdvance, 200, partner: ana);
    await movement(CashCategory.partnerContribution, 300, partner: beto);
    final preview = await closer.loadClosePreview(source);
    expect(preview.closingCashBalanceCents, 5800);
    expect(preview.openPartnerBalances.map((p) => p.netPayableTodayCents), [
      500,
      300,
    ]);
    final result = await closer.closeCampaignAndCarryOver(
      request(partners: true),
    );
    final next = await ledger.getSnapshot(target);
    expect(next.closingCents, 5800);
    expect(next.openingCents, 5800);
    expect(next.entries.single.category, CashCategory.carryForward);
    expect(next.entries.single.originCampaignName, 'Invierno');
    expect(next.entries.single.date, '2026-10-01');
    expect(next.partnerBalances.single.balanceCents, 500);
    expect(result.skippedPartnerNames, ['Beto']);
    final carry = await db.select(db.arrastresSaldosSocios).getSingle();
    expect(carry.productorId, ana);
    expect(carry.campanaOrigenId, source);
    expect(carry.campanaDestinoId, target);
    await expectLater(
      closer.closeCampaignAndCarryOver(request(partners: true)),
      throwsA(isA<CampaignCloseValidationException>()),
    );
    expect((await ledger.getSnapshot(target)).entries, hasLength(1));
    expect(await db.select(db.arrastresSaldosSocios).get(), hasLength(1));
  });

  test('a failed linked cash write rolls back the entire close', () async {
    await movement(CashCategory.openingBalance, 5000);
    await db.customStatement('''
      CREATE TRIGGER test_reject_cash_carry BEFORE INSERT ON caja_movimientos
      WHEN NEW.categoria = 'ARRASTRE_CAMPANA'
      BEGIN SELECT RAISE(ABORT, 'fixture cash failure'); END;
    ''');
    await expectLater(
      closer.closeCampaignAndCarryOver(request()),
      throwsA(anything),
    );
    final campaigns = {
      for (final row in await db.select(db.campanas).get()) row.id: row.estado,
    };
    expect(campaigns[source], CampanaEstados.activa);
    expect(campaigns[target], CampanaEstados.planificada);
    expect((await ledger.getSnapshot(target)).entries, isEmpty);
    expect((await ledger.getSnapshot(source)).closingCents, 5000);
  });

  test(
    'rejects an optional cash carry when the closing balance is negative',
    () async {
      await movement(CashCategory.agriculturalExpense, 700);
      await expectLater(
        closer.closeCampaignAndCarryOver(request()),
        throwsA(
          isA<CampaignCloseValidationException>().having(
            (e) => e.message,
            'message',
            contains('negativo'),
          ),
        ),
      );
      expect((await ledger.getSnapshot(target)).entries, isEmpty);
      expect((await closer.loadClosePreview(source)).isAlreadyClosed, isFalse);
    },
  );
}
