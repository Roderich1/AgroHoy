import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;
  late OperatingCostsRepository repository;
  late String campaignId;
  late String producerId;

  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    repository = OperatingCostsRepository(database);
    final campaigns = CampanasRepository(database);
    campaignId = await campaigns.createCampana(
      nombre: 'Invierno 2026',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-05-01',
    );
    producerId = await campaigns.createProductor(nombre: 'Lucía');
    await campaigns.createLote(
      campanaId: campaignId,
      productorId: producerId,
      nombreLote: 'Norte',
      hectareasScale2: 4016,
    );
  });

  OperatingCostDraft draft(
    OperatingCostKind kind, {
    required int originalPrice,
    int quantity = 10000,
    OperatingCostRecordingMode mode = OperatingCostRecordingMode.quantityPrice,
    OperatingCostCurrency currency = OperatingCostCurrency.bob,
    int exchangeRate = 10000,
    OperatingCostUnit? unit,
    int dieselDeduction = 0,
    OperatingCostCollectionStatus? collectionStatus,
    String? thirdPartyName,
  }) => OperatingCostDraft(
    campaignId: campaignId,
    date: '2026-06-01',
    kind: kind,
    detail: kind.label,
    quantityScale4: quantity,
    originalUnitPriceScale4: originalPrice,
    recordingMode: mode,
    currency: currency,
    exchangeRateScale4: exchangeRate,
    unit: unit,
    dieselDeductionCents: dieselDeduction,
    collectionStatus: collectionStatus,
    thirdPartyName: thirdPartyName,
    allocationBasis: OperatingAllocationBasis.direct,
    producerIds: {producerId},
  );

  test('stores a direct tractor amount as one global unit', () async {
    final id = await repository.save(
      draft(
        OperatingCostKind.machinery,
        originalPrice: 1037450000,
        mode: OperatingCostRecordingMode.directAmount,
        quantity: 70000,
        unit: OperatingCostUnit.hours,
      ),
    );

    final row = (await database.select(database.costosOperativos).get()).single;
    expect(row.id, id);
    expect(row.modoRegistro, 'MONTO_DIRECTO');
    expect(row.cantidad, 10000);
    expect(row.unidad, 'global');
    expect(row.moneda, 'BOB');
    expect(row.precioUnitarioOrig, 1037450000);
    expect(row.precioUnitarioBs, 1037450000);
    expect(row.totalBs, 10374500);
    expect(
      (await repository.watchEntries(campaignId).first)
          .single
          .allocations
          .single
          .amountCents,
      10374500,
    );
  });

  test('converts USD prices exactly and accepts harvest diesel without a reference', () async {
    final seedId = await repository.save(
      draft(
        OperatingCostKind.seed,
        originalPrice: 8000000,
        quantity: 250000,
        currency: OperatingCostCurrency.usd,
        exchangeRate: 69600,
        unit: OperatingCostUnit.tonnes,
      ),
    );
    final harvestId = await repository.save(
      draft(
        OperatingCostKind.harvest,
        originalPrice: 900000,
        quantity: 401600,
        currency: OperatingCostCurrency.usd,
        exchangeRate: 69600,
        dieselDeduction: 230000,
      ),
    );
    final rows = await database.select(database.costosOperativos).get();
    final seeds = rows.singleWhere((row) => row.id == seedId);
    final harvest = rows.singleWhere((row) => row.id == harvestId);
    expect(seeds.unidad, 'TN');
    expect(seeds.moneda, 'USD');
    expect(seeds.tipoCambio, 69600);
    expect(seeds.precioUnitarioOrig, 8000000);
    expect(seeds.precioUnitarioBs, 55680000);
    expect(seeds.totalBs, 13920000);
    expect(harvest.unidad, 'ha');
    expect(harvest.precioUnitarioBs, 6264000);
    expect(harvest.brutoBs, 2515622);
    expect(harvest.totalBs, 2285622);
    expect(harvest.referencia, isNull);
  });

  test('exposes only nonvoid credit seed sales with a debtor', () async {
    await expectLater(
      repository.save(
        draft(
          OperatingCostKind.thirdPartySeedSale,
          originalPrice: 80000,
          collectionStatus: OperatingCostCollectionStatus.onCredit,
          thirdPartyName: '   ',
        ),
      ),
      throwsArgumentError,
    );
    await expectLater(
      repository.save(
        draft(
          OperatingCostKind.seed,
          originalPrice: 80000,
          collectionStatus: OperatingCostCollectionStatus.paid,
        ),
      ),
      throwsArgumentError,
    );

    final credit = await repository.save(
      draft(
        OperatingCostKind.thirdPartySeedSale,
        originalPrice: 80000,
        collectionStatus: OperatingCostCollectionStatus.onCredit,
        thirdPartyName: '  Graciela  ',
      ),
    );
    await repository.save(
      draft(
        OperatingCostKind.thirdPartySeedSale,
        originalPrice: 80000,
        collectionStatus: OperatingCostCollectionStatus.paid,
      ),
    );

    final outstanding =
        (await repository.watchSeedReceivables(campaignId).first).single;
    expect(outstanding.id, credit);
    expect(outstanding.thirdPartyName, 'Graciela');
    expect(outstanding.amountCents, 800);
    expect(
      outstanding.collectionStatus,
      OperatingCostCollectionStatus.onCredit,
    );
    await repository.voidEntry(credit, reason: 'Duplicado');
    expect(await repository.watchSeedReceivables(campaignId).first, isEmpty);
    expect(await database.select(database.cajaMovimientos).get(), isEmpty);
  });
}
