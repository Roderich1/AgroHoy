import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late CampanasRepository campaigns;
  late OperatingCostsRepository repository;
  late String campaign;
  late List<String> producers;
  late List<String> plots;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    campaigns = CampanasRepository(db);
    repository = OperatingCostsRepository(db);
    campaign = await campaigns.createCampana(
      nombre: 'Invierno 2026',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    producers = [];
    plots = [];
    for (var index = 1; index <= 4; index++) {
      final producer = await campaigns.createProductor(nombre: 'Socio $index');
      producers.add(producer);
      plots.add(
        await campaigns.createLote(
          campanaId: campaign,
          productorId: producer,
          nombreLote: 'Principal',
          hectareasScale2: index * 100,
        ),
      );
    }
  });

  test('freight proration stores weights and preserves every cent for four producers', () async {
    final id = await repository.save(
      OperatingCostDraft(
        campaignId: campaign,
        date: '2026-06-01',
        kind: OperatingCostKind.grainFreight,
        detail: 'Flete de silo',
        quantityScale4: 10000,
        unitPriceScale4: 100100,
        allocationBasis: OperatingAllocationBasis.hectares,
        producerIds: producers.toSet(),
      ),
    );

    final entry = (await repository.watchEntries(campaign).first).single;
    expect(entry.id, id);
    expect(entry.amountCents, 1001);
    expect(
      entry.allocations.map((e) => e.producerId).toSet(),
      producers.toSet(),
    );
    expect(entry.allocations.fold(0, (sum, e) => sum + e.amountCents), 1001);
    expect(
      entry.allocations.map((e) => e.weight),
      unorderedEquals([100, 200, 300, 400]),
    );
    expect(
      entry.allocations.map((e) => e.amountCents),
      unorderedEquals([100, 200, 300, 401]),
    );
  });

  test('documented harvest deduction and third-party seed revenue affect only real margin', () async {
    Future<String> save(
      OperatingCostKind kind,
      int price, {
      int deduction = 0,
    }) => repository.save(
      OperatingCostDraft(
        campaignId: campaign,
        date: '2026-06-01',
        kind: kind,
        detail: 'Comprobante 46',
        quantityScale4: 20000,
        unitPriceScale4: price,
        dieselDeductionCents: deduction,
        reference: 'Guía 46',
        allocationBasis: OperatingAllocationBasis.direct,
        producerIds: {producers.first},
      ),
    );

    final harvest = await save(
      OperatingCostKind.harvest,
      200000,
      deduction: 500,
    );
    await save(OperatingCostKind.thirdPartySeedSale, 62500);
    final report = await VentasRepository(db)
        .getCampaignProfitability(campaign);
    final row = report.rows.singleWhere((r) => r.producerId == producers.first);
    expect(row.operatingCostCents, 3500);
    expect(row.seedSaleRevenueCents, 1250);
    expect(row.realNetMarginCents, -2250);
    expect(row.grossMarginAfterGrossInputsCents, 0);
    expect(row.cashMarginAfterNetInputsCents, 0);
    expect(report.totalRealNetMarginCents, -2250);
    expect((await db.select(db.movimientosKardex).get()), isEmpty);
    await repository.voidEntry(harvest, reason: 'Duplicado detectado');
    final corrected = await VentasRepository(db)
        .getCampaignProfitability(campaign);
    expect(corrected.totalRealNetMarginCents, 1250);
    final entries = await repository.watchEntries(campaign).first;
    expect(
      entries.singleWhere((e) => e.id == harvest).voidReason,
      'Duplicado detectado',
    );
  });

  test('out-of-campaign allocation and diesel outside harvest leave no financial rows', () async {
    final outsider = await campaigns.createProductor(nombre: 'Otro productor');
    Future<String> save(Set<String> ids, int deduction) => repository.save(
      OperatingCostDraft(
        campaignId: campaign,
        date: '2026-06-01',
        kind: OperatingCostKind.grainFreight,
        detail: 'Cosecha',
        quantityScale4: 10000,
        unitPriceScale4: 200000,
        dieselDeductionCents: deduction,
        allocationBasis: OperatingAllocationBasis.equal,
        producerIds: ids,
      ),
    );

    await expectLater(
      save({producers.first, outsider}, 0),
      throwsArgumentError,
    );
    await expectLater(save({producers.first}, 500), throwsArgumentError);
    expect(await repository.watchEntries(campaign).first, isEmpty);
    expect(await db.select(db.costosOperativosRepartos).get(), isEmpty);
  });

  test(
    'historical allocations stay in profitability after a plot is removed',
    () async {
      await repository.save(
        OperatingCostDraft(
          campaignId: campaign,
          date: '2026-06-01',
          kind: OperatingCostKind.diesel,
          detail: 'Turril para maquinaria',
          quantityScale4: 10000,
          unitPriceScale4: 70000,
          allocationBasis: OperatingAllocationBasis.direct,
          producerIds: {producers.first},
        ),
      );

      await (db.delete(
        db.campanaLotes,
      )..where((t) => t.id.equals(plots.first))).go();
      final report = await VentasRepository(db)
          .getCampaignProfitability(campaign);
      final row = report.rows.singleWhere(
        (r) => r.producerId == producers.first,
      );
      expect(row.hectareasScale2, 0);
      expect(row.operatingCostCents, 700);
      expect(report.totalOperatingCostCents, 700);
    },
  );

  test('a closed campaign does not allow new entries or voids', () async {
    final closed = await campaigns.createCampana(
      nombre: 'Invierno anterior',
      estado: CampanaEstados.cerrada,
      fechaInicio: '2025-05-01',
    );
    await expectLater(
      repository.save(
        OperatingCostDraft(
          campaignId: closed,
          date: '2026-06-01',
          kind: OperatingCostKind.seed,
          detail: 'Semilla',
          quantityScale4: 10000,
          unitPriceScale4: 10000,
          allocationBasis: OperatingAllocationBasis.direct,
          producerIds: {producers.first},
        ),
      ),
      throwsStateError,
    );
    expect(await repository.watchEntries(closed).first, isEmpty);
  });
}
