import 'package:agrohoy/core/database/app_database.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late String campaignId;
  late String producerId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    campaignId = AppDatabase.newId();
    producerId = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: campaignId,
            nombre: 'Winter campaign',
            fechaInicio: '2026-06-01',
          ),
        );
    await db
        .into(db.productores)
        .insert(ProductoresCompanion.insert(id: producerId, nombre: 'Grower'));
  });

  tearDown(() async => db.close());

  test('uses UUID v4, pending sync metadata and enforced foreign keys', () async {
    final campaign = await db.select(db.campanas).getSingle();
    final uuidV4 = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    expect(campaign.id, matches(uuidV4));
    expect(campaign.syncStatus, 'PENDING');
    expect(campaign.updatedAt, greaterThan(0));
    await expectLater(
      db
          .into(db.campanaLotes)
          .insert(
            CampanaLotesCompanion.insert(
              id: AppDatabase.newId(),
              campanaId: campaignId,
              productorId: AppDatabase.newId(),
              hectareas: 100,
            ),
          ),
      throwsA(isA<Exception>()),
    );
    expect(await db.select(db.campanaLotes).get(), isEmpty);
  });

  test('counts two distinct plots even when their areas match', () async {
    for (final name in ['North', 'South']) {
      await db.customStatement(
        'INSERT INTO campana_lotes(id, campana_id, productor_id, nombre_lote, hectareas) '
        'VALUES (?, ?, ?, ?, ?)',
        [AppDatabase.newId(), campaignId, producerId, name, 4400],
      );
    }
    final row = await db.select(db.vLiquidacionProductor).getSingle();
    expect(row.hectareasTotales, 8800);
    expect(row.saldoNetoPagarBs, 0);
  });
}
