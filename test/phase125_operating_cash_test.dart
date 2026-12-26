import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late OperatingCostsRepository costs;
  late CashLedgerRepository cash;
  late String campaign;
  late String producer;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    costs = OperatingCostsRepository(db);
    cash = CashLedgerRepository(db);
    final campaigns = CampanasRepository(db);
    campaign = await campaigns.createCampana(
      nombre: 'Invierno 2026',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    producer = await campaigns.createProductor(nombre: 'Ana');
    await campaigns.createLote(
      campanaId: campaign,
      productorId: producer,
      nombreLote: 'Norte',
      hectareasScale2: 10000,
    );
  });

  OperatingCostDraft draft({
    OperatingCostKind kind = OperatingCostKind.harvest,
    OperatingCostCollectionStatus? status,
    int discount = 0,
  }) => OperatingCostDraft(
    campaignId: campaign,
    date: '2026-06-01',
    kind: kind,
    detail: kind.label,
    quantityScale4: 10000,
    unitPriceScale4: 3000000,
    dieselDeductionCents: discount,
    allocationBasis: OperatingAllocationBasis.direct,
    producerIds: {producer},
    collectionStatus: status,
    thirdPartyName: status == OperatingCostCollectionStatus.onCredit
        ? 'Tercero QA'
        : null,
  );

  test(
    'posts exact net expense only when selected and rejects a duplicate origin',
    () async {
      await costs.save(draft());
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);

      final id = await costs.save(
        draft(discount: 7075),
        registerInCashLedger: true,
      );
      final posted = (await db.select(db.cajaMovimientos).get()).single;
      expect(posted.campanaId, campaign);
      expect(posted.fecha, '2026-06-01');
      expect(posted.categoria, CashCategory.agriculturalExpense.code);
      expect(posted.montoBrutoBs, 22925);
      expect(posted.origenTabla, CashOriginTable.operatingCost.code);
      expect(posted.origenId, id);
      expect((await cash.getSnapshot(campaign)).closingCents, -22925);
      await expectLater(
        cash.recordMovement(
          campaignId: campaign,
          category: CashCategory.agriculturalExpense,
          date: '2026-06-01',
          description: 'Asiento duplicado',
          grossCents: 22925,
          origin: CashMovementOrigin(
            table: CashOriginTable.operatingCost,
            id: id,
          ),
        ),
        throwsStateError,
      );
      await costs.voidEntry(id, reason: 'Ajuste de reconocimiento');
      expect((await db.select(db.cajaMovimientos).get()).single.id, posted.id);
      expect((await cash.getSnapshot(campaign)).closingCents, -22925);
    },
  );

  test(
    'rolls back both accrual and producer split if the cash insert fails',
    () async {
      await db.customStatement('''
      CREATE TRIGGER fixture_reject_operating_cash
      BEFORE INSERT ON caja_movimientos
      WHEN NEW.origen_tabla = 'costos_operativos'
      BEGIN
        SELECT RAISE(ABORT, 'fixture_cash_insert_failed');
      END
    ''');

      await expectLater(
        costs.save(draft(), registerInCashLedger: true),
        throwsA(
          predicate<Object>(
            (error) => error.toString().contains('fixture_cash_insert_failed'),
          ),
        ),
      );
      expect(await db.select(db.costosOperativos).get(), isEmpty);
      expect(await db.select(db.costosOperativosRepartos).get(), isEmpty);
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);
    },
  );

  test(
    'rejects cash for unpaid seed sales and zero costs, books paid seed income',
    () async {
      for (final status in [null, OperatingCostCollectionStatus.onCredit]) {
        await expectLater(
          costs.save(
            draft(kind: OperatingCostKind.thirdPartySeedSale, status: status),
            registerInCashLedger: true,
          ),
          throwsArgumentError,
        );
      }
      await expectLater(
        costs.save(draft(discount: 30000), registerInCashLedger: true),
        throwsArgumentError,
      );
      expect(await db.select(db.costosOperativos).get(), isEmpty);
      expect(await db.select(db.costosOperativosRepartos).get(), isEmpty);
      expect(await db.select(db.cajaMovimientos).get(), isEmpty);

      final id = await costs.save(
        draft(
          kind: OperatingCostKind.thirdPartySeedSale,
          status: OperatingCostCollectionStatus.paid,
        ),
        registerInCashLedger: true,
      );
      final posted = (await db.select(db.cajaMovimientos).get()).single;
      expect(posted.categoria, CashCategory.otherIncome.code);
      expect(posted.origenId, id);
      expect(posted.montoBrutoBs, 30000);
      expect((await cash.getSnapshot(campaign)).closingCents, 30000);
    },
  );
}
