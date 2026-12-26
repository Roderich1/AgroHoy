import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/sincronizacion/data/in_memory_remote_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/data/sync_engine.dart';
import 'package:agrohoy/features/sincronizacion/domain/sync_models.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// Server that stores the batch but loses the acknowledgement once.
class _LostAckGateway extends InMemoryRemoteSyncGateway {
  _LostAckGateway({required this.failTable});

  final String failTable;
  bool _failed = false;

  @override
  Future<SyncPushResult> pushUpserts(
    String table,
    List<SyncRecord> records,
  ) async {
    final result = await super.pushUpserts(table, records);
    if (table == failTable && !_failed) {
      _failed = true;
      throw const SocketException('Conexión interrumpida antes del ACK');
    }
    return result;
  }
}

class _Seed {
  _Seed(this.campaignId, this.productId, this.lotId, this.producerId);

  final String campaignId;
  final String productId;
  final String lotId;
  final String producerId;
}

AppDatabase _openDb() => AppDatabase(NativeDatabase.memory());

Future<_Seed> _seedBase(AppDatabase db) async {
  final campanas = CampanasRepository(db);
  final campaignId = await campanas.createCampana(
    nombre: 'Invierno 2026',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-05-01',
  );
  final producerId = await campanas.createProductor(nombre: 'Carlos Mendoza');
  final productId = await CatalogoRepository(db).createProducto(
    nombreCanonico: 'Glifosato 480 SL',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  await InventarioRepository(db).createInitialBalance(
    campaignId: campaignId,
    productId: productId,
    quantity: 1000000, // 100.0000 L
    unitCost: 800000, // 80.0000 Bs/L
    date: '2026-05-01',
  );
  final lot = await db.select(db.lotesStock).getSingle();
  return _Seed(campaignId, productId, lot.id, producerId);
}

/// Field consumption that updates the lot WITHOUT touching sync_status,
/// exercising the dirty-tracking trigger on already-synced rows.
Future<void> _consume(AppDatabase db, _Seed seed, int quantity) {
  return db.transaction(() async {
    await db
        .into(db.movimientosKardex)
        .insert(
          MovimientosKardexCompanion.insert(
            id: AppDatabase.newId(),
            campanaId: seed.campaignId,
            productoId: seed.productId,
            loteStockId: Value(seed.lotId),
            tipo: 'APLICACION',
            cantidadSigned: -quantity,
            costoUnitBs: const Value(800000),
          ),
        );
    await db.customStatement(
      'UPDATE lotes_stock SET cantidad_disponible = cantidad_disponible - ? '
      'WHERE id = ?',
      <Object?>[quantity, seed.lotId],
    );
  });
}

Future<int> _available(AppDatabase db, String lotId) async {
  final lot = await (db.select(
    db.lotesStock,
  )..where((t) => t.id.equals(lotId))).getSingle();
  return lot.cantidadDisponible;
}

Future<int> _kardexCount(AppDatabase db) async {
  final rows = await db.select(db.movimientosKardex).get();
  return rows.length;
}

void main() {
  test(
    'offline fallback keeps every local change queued without errors',
    () async {
      final db = _openDb();
      addTearDown(db.close);
      await _seedBase(db);
      final gateway = InMemoryRemoteSyncGateway(reachable: false);
      final engine = SyncEngine(db, gateway);

      final before = await engine.pendingChangeCount();
      expect(before, greaterThan(0));

      final report = await engine.sync();
      expect(report.outcome, SyncOutcome.offline);
      expect(await engine.pendingChangeCount(), before);
      final errors = await db
          .customSelect(
            "SELECT COUNT(*) AS n FROM lotes_stock WHERE sync_status = 'ERROR'",
          )
          .getSingle();
      expect(errors.read<int>('n'), 0);
      expect(gateway.countOf('campanas'), 0);
    },
  );

  test('retry after a lost acknowledgement is idempotent: no duplicated Kardex '
      'movements, rows end SYNCED and receipt photos upload once', () async {
    final db = _openDb();
    final tempDir = Directory.systemTemp.createTempSync('agrohoy_sync_');
    addTearDown(() async {
      await db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });
    final seed = await _seedBase(db);

    final photo = File('${tempDir.path}/nota.jpg')
      ..writeAsBytesSync(<int>[1, 2, 3]);
    final compras = ComprasRepository(db);
    final supplierId = await compras.createSupplier(name: 'Agro Salinas');
    await compras.createPurchase(
      PurchaseDraft(
        campaignId: seed.campaignId,
        supplierId: supplierId,
        number: 'NV-900',
        date: '2026-05-03',
        declaredCents: 160000,
        photoPath: photo.path,
        lines: <PurchaseLineDraft>[
          PurchaseLineDraft(
            productId: seed.productId,
            quantity: 200000,
            unitPriceOriginal: 800000,
          ),
        ],
      ),
    );
    final localKardex = await _kardexCount(db);
    expect(localKardex, 2); // SALDO_INICIAL + COMPRA

    final gateway = _LostAckGateway(failTable: 'movimientos_kardex');
    final engine = SyncEngine(db, gateway);

    final first = await engine.sync();
    expect(first.outcome, SyncOutcome.partialFailure);
    final errorRows = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM movimientos_kardex '
          "WHERE sync_status = 'ERROR'",
        )
        .getSingle();
    expect(errorRows.read<int>('n'), localKardex);
    // The server already stored the batch despite the lost ACK.
    expect(gateway.countOf('movimientos_kardex'), localKardex);

    final second = await engine.sync();
    expect(second.outcome, SyncOutcome.success);
    expect(gateway.countOf('movimientos_kardex'), localKardex);
    expect(await _kardexCount(db), localKardex);
    expect(await engine.pendingChangeCount(), 0);
    expect(second.uploadedPhotos, 1);
    expect(gateway.uploadedPhotos.keys.single, photo.path);

    final third = await engine.sync();
    expect(third.outcome, SyncOutcome.success);
    expect(third.pushedUpserts, 0);
    expect(third.uploadedPhotos, 0);
    expect(gateway.countOf('movimientos_kardex'), localKardex);
  });

  test('concurrent consumption on two devices converges by Kardex ledger '
      'priority without duplicating movements', () async {
    final server = InMemoryRemoteSyncGateway();
    final dbA = _openDb();
    final dbB = _openDb();
    addTearDown(() async {
      await dbA.close();
      await dbB.close();
    });
    final engineA = SyncEngine(dbA, server);
    final engineB = SyncEngine(dbB, server);

    final seed = await _seedBase(dbA);
    expect((await engineA.sync()).outcome, SyncOutcome.success);
    expect((await engineB.sync()).outcome, SyncOutcome.success);
    expect(await _available(dbB, seed.lotId), 1000000);
    expect(await engineB.pendingChangeCount(), 0);

    // Both devices work offline on the same lot.
    await _consume(dbA, seed, 100000); // 10 L
    await _consume(dbB, seed, 150000); // 15 L
    expect(await engineA.pendingChangeCount(), 2); // kardex + dirty lot

    expect((await engineA.sync()).outcome, SyncOutcome.success);
    final reportB = await engineB.sync();
    expect(reportB.outcome, SyncOutcome.success);
    expect(
      reportB.conflictsOf(SyncConflictKind.ledgerRecalculated),
      isNotEmpty,
    );
    expect(await _available(dbB, seed.lotId), 750000);

    for (var round = 0; round < 2; round++) {
      expect((await engineA.sync()).outcome, SyncOutcome.success);
      expect((await engineB.sync()).outcome, SyncOutcome.success);
    }

    expect(await _available(dbA, seed.lotId), 750000);
    expect(await _available(dbB, seed.lotId), 750000);
    expect(
      server.rowsOf('lotes_stock')[seed.lotId]!.payload['cantidad_disponible'],
      750000,
    );
    expect(await _kardexCount(dbA), 3);
    expect(await _kardexCount(dbB), 3);
    expect(server.countOf('movimientos_kardex'), 3);
    expect(await engineA.pendingChangeCount(), 0);
    expect(await engineB.pendingChangeCount(), 0);
  });

  test(
    'oversold lot across devices is clamped to zero and reported for review',
    () async {
      final server = InMemoryRemoteSyncGateway();
      final dbA = _openDb();
      final dbB = _openDb();
      addTearDown(() async {
        await dbA.close();
        await dbB.close();
      });
      final engineA = SyncEngine(dbA, server);
      final engineB = SyncEngine(dbB, server);

      final seed = await _seedBase(dbA);
      await engineA.sync();
      await engineB.sync();

      await _consume(dbA, seed, 700000); // 70 L
      await _consume(dbB, seed, 500000); // 50 L

      await engineA.sync();
      final reportB = await engineB.sync();
      final oversold = reportB
          .conflictsOf(SyncConflictKind.oversoldLot)
          .toList();
      expect(oversold, hasLength(1));
      expect(oversold.single.recordId, seed.lotId);
      expect(oversold.single.detail, contains('faltante=200000'));
      expect(await _available(dbB, seed.lotId), 0);
    },
  );

  test(
    'local edits of synced rows are re-queued, local deletes push tombstones, '
    'and remote deletes apply without echoing tombstones',
    () async {
      final server = InMemoryRemoteSyncGateway();
      final db = _openDb();
      addTearDown(db.close);
      final engine = SyncEngine(db, server);
      final seed = await _seedBase(db);
      final campanas = CampanasRepository(db);
      final extraProducer = await campanas.createProductor(nombre: 'Ana Paz');
      await engine.sync();
      expect(await engine.pendingChangeCount(), 0);

      final beforeEdit = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(seed.lotId))).getSingle();
      // Raw writer that leaves sync_status/updated_at untouched.
      await db.customStatement(
        "UPDATE lotes_stock SET observaciones = 'Revisado' WHERE id = ?",
        <Object?>[seed.lotId],
      );
      final afterEdit = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(seed.lotId))).getSingle();
      expect(afterEdit.syncStatus, 'PENDING');
      expect(afterEdit.updatedAt, greaterThan(beforeEdit.updatedAt));

      await campanas.deleteProductor(extraProducer);
      expect(await engine.pendingChangeCount(), 2);

      final report = await engine.sync();
      expect(report.outcome, SyncOutcome.success);
      expect(report.pushedDeletes, 1);
      expect(server.isDeleted('productores', extraProducer), isTrue);
      expect(
        server.rowsOf('lotes_stock')[seed.lotId]!.payload['observaciones'],
        'Revisado',
      );

      server.deleteFromOtherDevice('productores', seed.producerId);
      final pull = await engine.sync();
      expect(pull.pulledDeletes, 1);
      final producers = await db.select(db.productores).get();
      expect(producers.where((p) => p.id == seed.producerId), isEmpty);
      expect(await engine.pendingChangeCount(), 0);
    },
  );

  test(
    'Kardex rejects a remote tombstone without deleting or changing stock',
    () async {
      final server = InMemoryRemoteSyncGateway();
      final db = _openDb();
      addTearDown(db.close);
      final engine = SyncEngine(db, server);
      final seed = await _seedBase(db);
      await engine.sync();
      final movement = await db.select(db.movimientosKardex).getSingle();

      server.deleteFromOtherDevice('movimientos_kardex', movement.id);
      final report = await engine.sync();

      expect(report.pulledDeletes, 0);
      expect(report.conflicts.single.kind, SyncConflictKind.deleteBlocked);
      expect(report.conflicts.single.recordId, movement.id);
      expect(await db.select(db.movimientosKardex).getSingle(), movement);
      expect(await _available(db, seed.lotId), 1000000);
      expect(await engine.pendingChangeCount(), 0);
    },
  );

  test(
    'Kardex rejects a queued local tombstone and retains it as evidence',
    () async {
      final server = InMemoryRemoteSyncGateway();
      final db = _openDb();
      addTearDown(db.close);
      final engine = SyncEngine(db, server);
      await _seedBase(db);
      await engine.sync();
      final movement = await db.select(db.movimientosKardex).getSingle();
      await db.customStatement(
        "INSERT INTO sync_tombstones (tabla, registro_id, deleted_at) "
        "VALUES ('movimientos_kardex', ?, 1)",
        <Object?>[movement.id],
      );

      final report = await engine.sync();

      expect(report.pushedDeletes, 0);
      expect(report.conflicts.single.kind, SyncConflictKind.deleteBlocked);
      expect(report.conflicts.single.recordId, movement.id);
      expect(server.rowsOf('movimientos_kardex').keys, contains(movement.id));
      expect(server.isDeleted('movimientos_kardex', movement.id), isFalse);
      expect(await engine.pendingChangeCount(), 1);
      final tombstone = await db
          .customSelect('SELECT sync_status FROM sync_tombstones')
          .getSingle();
      expect(tombstone.read<String>('sync_status'), 'ERROR');
    },
  );

  test(
    'newer remote edit wins over an older unsynced local edit (LWW)',
    () async {
      final server = InMemoryRemoteSyncGateway();
      final db = _openDb();
      addTearDown(db.close);
      final engine = SyncEngine(db, server);
      final seed = await _seedBase(db);
      await engine.sync();

      await CampanasRepository(db).updateProductor(
        id: seed.producerId,
        nombre: 'Carlos Mendoza (local)',
        activo: true,
      );
      final local = await (db.select(
        db.productores,
      )..where((t) => t.id.equals(seed.producerId))).getSingle();
      final remote = server.rowsOf('productores')[seed.producerId]!;
      server.writeFromOtherDevice(
        SyncRecord(
          table: 'productores',
          id: seed.producerId,
          updatedAt: local.updatedAt + 1000,
          payload: <String, Object?>{
            ...remote.payload,
            'nombre': 'Carlos Mendoza (remoto)',
            'updated_at': local.updatedAt + 1000,
          },
        ),
      );

      final report = await engine.sync();
      expect(report.outcome, SyncOutcome.success);
      expect(report.conflictsOf(SyncConflictKind.remoteWins), isNotEmpty);
      final merged = await (db.select(
        db.productores,
      )..where((t) => t.id.equals(seed.producerId))).getSingle();
      expect(merged.nombre, 'Carlos Mendoza (remoto)');
      expect(merged.syncStatus, 'SYNCED');
    },
  );
}
