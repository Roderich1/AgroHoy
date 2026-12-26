import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/sync_infrastructure.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:drift/drift.dart' show MigrationStrategy;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'enqueues private ordered pages without creating purchase data',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _seedCampaign(db, 'campaign');
      final queue = ScanQueueRepository(db);
      final id = await queue.enqueue(
        campaignId: 'campaign',
        kind: 'purchase',
        pages: [_page(1, 'a'), _page(2, 'b')],
      );
      final job = (await queue.getJob(id))!;
      expect(job.state, ScanJobStates.pending);
      expect(job.uploadConsentedAt, job.createdAt);
      final pages = await queue.getPages(id);
      expect(pages.map((p) => p.pageIndex), [0, 1]);
      expect(pages.map((p) => p.sha256Hex), ['a' * 64, 'b' * 64]);
      expect(pages.map((p) => p.bytes[2]), [1, 2]);
      expect(await queue.watchJobs('other').first, isEmpty);
      expect(SyncInfrastructure.syncedTables, isNot(contains('scan_jobs')));
      expect(SyncInfrastructure.syncedTables, isNot(contains('scan_pages')));
      expect(await db.select(db.notasCompra).get(), isEmpty);
      expect(await db.select(db.lotesStock).get(), isEmpty);
    },
  );

  test(
    'rejects duplicates and discards an unconfirmed scan with its pages',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _seedCampaign(db, 'campaign');
      final queue = ScanQueueRepository(db);
      await expectLater(
        queue.enqueue(
          campaignId: 'campaign',
          kind: 'purchase',
          pages: [_page(1, 'a'), _page(2, 'a')],
        ),
        throwsA(_queueError('duplicate_page')),
      );
      expect(await queue.watchJobs('campaign').first, isEmpty);
      expect(await db.select(db.scanPages).get(), isEmpty);
      final id = await _enqueue(queue);
      expect(await queue.discard(id), isTrue);
      expect(await queue.getJob(id), isNull);
      expect(await queue.getPages(id), isEmpty);
    },
  );

  test(
    'expires leases, ignores stale results, and retries an offline job',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _seedCampaign(db, 'campaign');
      var clock = DateTime.utc(2026, 12, 18);
      final queue = ScanQueueRepository(
        db,
        clock: () => clock,
        leaseDuration: const Duration(seconds: 30),
      );
      final firstId = await _enqueue(queue);
      clock = clock.add(const Duration(microseconds: 1));
      final secondId = await _enqueue(queue);

      final first = (await queue.claimNext())!;
      expect(first.job.id, firstId);
      expect(first.job.state, ScanJobStates.processing);
      expect(await queue.claimNext(), isNull);
      expect(await queue.discard(firstId), isFalse);

      clock = clock.add(const Duration(seconds: 31));
      expect(await queue.complete(first, '{"kind":"purchase"}'), isFalse);
      final recovered = (await queue.claimNext())!;
      expect(recovered.job.id, firstId);
      expect(recovered.job.attempts, 2);
      expect(recovered.token, isNot(first.token));
      expect(await queue.defer(first), isFalse);
      expect(await queue.defer(recovered), isTrue);
      expect((await queue.getJob(firstId))?.state, ScanJobStates.pending);

      final second = (await queue.claimNext())!;
      expect(second.job.id, secondId);
      await expectLater(
        queue.complete(second, '"invalid payload"'),
        throwsA(_queueError('invalid_result')),
      );
      expect(await queue.fail(second, 'unexpected server data'), isTrue);
      expect((await queue.getJob(secondId))?.errorCode, 'processing_failed');
      expect(await queue.claimNext(), isNull);

      clock = clock.add(const Duration(seconds: 16));
      final connected = (await queue.claimNext())!;
      expect(connected.job.id, firstId);
      expect(await queue.complete(connected, '{"kind":"purchase"}'), isTrue);
      expect((await queue.getJob(firstId))?.resultJson, '{"kind":"purchase"}');
      expect((await queue.getJob(firstId))?.state, ScanJobStates.review);
      expect(await queue.claimNext(), isNull);
      expect(await queue.retry(secondId), isTrue);
      expect((await queue.claimNext())!.job.id, secondId);
    },
  );

  test(
    'confirmation rolls back purchase and stock on failure and saves only once',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await _seedCampaign(db, 'campaign');
      await _seedCampaign(db, 'other');
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: 'product',
              nombreCanonico: 'Fixture',
              unidad: 'L',
              categoria: 'OTRO',
            ),
          );
      final purchases = ComprasRepository(db);
      final supplier = await purchases.createSupplier(name: 'Supplier');
      final queue = ScanQueueRepository(db);
      final id = await _enqueue(queue);
      final claim = (await queue.claimNext())!;
      Future<String> save({String campaign = 'campaign'}) async =>
          (await purchases.createPurchase(
            PurchaseDraft(
              campaignId: campaign,
              supplierId: supplier,
              number: 'OCR-0001',
              date: '2026-12-18',
              declaredCents: 10000,
              lines: const [
                PurchaseLineDraft(
                  productId: 'product',
                  quantity: 20000,
                  unitPriceOriginal: 500000,
                ),
              ],
            ),
          )).noteId;
      await expectLater(
        queue.confirm(id, save),
        throwsA(_queueError('not_ready_for_review')),
      );
      expect(await queue.complete(claim, '{"kind":"purchase"}'), isTrue);
      await expectLater(
        queue.confirm(id, () async {
          await save();
          throw StateError('Injected failure after purchase and stock writes');
        }),
        throwsStateError,
      );
      await expectLater(
        queue.confirm(id, () => save(campaign: 'other')),
        throwsA(_queueError('invalid_record')),
      );
      expect((await queue.getJob(id))?.state, ScanJobStates.review);
      expect(await db.select(db.notasCompra).get(), isEmpty);
      expect(await db.select(db.lotesStock).get(), isEmpty);
      expect(await db.select(db.movimientosKardex).get(), isEmpty);

      var saves = 0;
      Future<String?> confirm() async {
        try {
          return await queue.confirm(id, () {
            saves++;
            return save();
          });
        } on ScanQueueException catch (error) {
          expect(error.code, 'not_ready_for_review');
          return null;
        }
      }

      final confirmations = await Future.wait([confirm(), confirm()]);
      final recordId = confirmations.whereType<String>().single;
      expect(saves, 1);
      final confirmed = (await queue.getJob(id))!;
      expect(confirmed.state, ScanJobStates.confirmed);
      expect(confirmed.recordId, recordId);
      expect((await db.select(db.notasCompra).get()).single.id, recordId);
      expect(
        (await db.select(db.lotesStock).get()).single.cantidadDisponible,
        20000,
      );
      expect(
        (await db.select(db.movimientosKardex).get()).single.cantidadSigned,
        20000,
      );
      expect(await queue.discard(id), isFalse);
      expect(await queue.getPages(id), hasLength(1));
    },
  );

  test(
    'migrates genuine v4 DDL additively and the queued pages survive reopening',
    () async {
      final scratch = await Directory.systemTemp.createTemp('agrohoy-scan-v4-');
      addTearDown(() => scratch.delete(recursive: true));
      final file = File.fromUri(scratch.uri.resolve('test.sqlite'));
      final v4 = _SchemaV4(NativeDatabase(file));
      try {
        await _seedCampaign(v4, 'campaign');
        await v4
            .into(v4.liquidacionesVenta)
            .insert(
              LiquidacionesVentaCompanion.insert(
                id: 'settlement',
                campanaId: 'campaign',
                industria: 'Fixture',
                precioTnBs: 25000000,
                totalImpresoBs: 12345,
              ),
            );
        final version = await v4
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(version.read<int>('user_version'), 4);
        final scanTables = await v4
            .customSelect(
              "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('scan_jobs','scan_pages')",
            )
            .get();
        expect(scanTables, isEmpty);
      } finally {
        await v4.close();
      }

      final migrated = AppDatabase(NativeDatabase(file));
      late String id;
      try {
        final version = await migrated
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(version.read<int>('user_version'), 12);
        expect(
          await migrated.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        expect(
          (await migrated.select(migrated.liquidacionesVenta).get())
              .single
              .totalImpresoBs,
          12345,
        );
        id = await _enqueue(ScanQueueRepository(migrated), kind: 'grain');
      } finally {
        await migrated.close();
      }

      final reopened = AppDatabase(NativeDatabase(file));
      try {
        final queue = ScanQueueRepository(reopened);
        expect((await queue.getJob(id))?.state, ScanJobStates.pending);
        expect((await queue.getPages(id)).single.bytes, _page(1, 'a').bytes);
        final claim = (await queue.claimNext())!;
        expect(await queue.complete(claim, '{"kind":"grain"}'), isTrue);
        final linked = await queue.confirm(
          id,
          () => reopened.transaction(() async {
            return reopened
                .into(reopened.liquidacionesVenta)
                .insertReturning(
                  LiquidacionesVentaCompanion.insert(
                    id: 'created',
                    campanaId: 'campaign',
                    industria: 'Fixture',
                    precioTnBs: 25000000,
                    totalImpresoBs: 25000,
                  ),
                )
                .then((row) => row.id);
          }),
        );
        expect(linked, 'created');
        expect((await queue.getJob(id))?.recordId, linked);
      } finally {
        await reopened.close();
      }
    },
  );
}

Future<void> _seedCampaign(AppDatabase db, String id) async {
  await db
      .into(db.campanas)
      .insert(
        CampanasCompanion.insert(id: id, nombre: id, fechaInicio: '2026-12-18'),
      );
}

ScanPageInput _page(int marker, String letter) => ScanPageInput(
  Uint8List.fromList([0xff, 0xd8, marker, 0xff, 0xd9]),
  letter * 64,
);

Future<String> _enqueue(
  ScanQueueRepository queue, {
  String kind = 'purchase',
}) => queue.enqueue(campaignId: 'campaign', kind: kind, pages: [_page(1, 'a')]);

Matcher _queueError(String code) =>
    isA<ScanQueueException>().having((error) => error.code, 'code', code);

class _SchemaV4 extends AppDatabase {
  _SchemaV4(super.executor);

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      for (final entity in allSchemaEntities) {
        final name = entity.entityName;
        if (name.startsWith('scan_') ||
            name.startsWith('idx_scan_') ||
            name.startsWith('costos_operativos') ||
            name.startsWith('caja_') ||
            name == 'compensaciones_socios' ||
            name == 'arrastres_saldos_socios' ||
            name.startsWith('idx_arrastres_') ||
            name.startsWith('idx_costos_') ||
            name.startsWith('idx_caja_') ||
            name.startsWith('idx_compensaciones_') ||
            name == 'apuntes_campo' ||
            name.startsWith('idx_apuntes_campo_')) {
          continue;
        }
        await m.create(entity);
      }
    },
    beforeOpen: super.migration.beforeOpen,
  );
}
