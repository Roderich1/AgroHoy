import 'dart:io';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/sync_infrastructure.dart';
import '../domain/remote_sync_gateway.dart';
import '../domain/sync_models.dart';

/// Offline-first queue synchronizer.
///
/// * Push: every row with `sync_status <> 'SYNCED'` is upserted (parent ->
///   child order) and only marked `SYNCED` if it was not edited meanwhile
///   (`updated_at` unchanged). Local tombstones are pushed child -> parent.
/// * Pull: remote pages for all tables are merged in ONE local transaction
///   with last-writer-wins by `updated_at`; Kardex rows are append-only.
/// * `lotes_stock` conflicts: the Kardex ledger has priority, so
///   `cantidad_disponible` is recalculated from `movimientos_kardex`.
/// * Retries are idempotent: the server dedupes by UUID, so re-pushing a
///   batch whose acknowledgement was lost never duplicates movements.
class SyncEngine {
  SyncEngine(
    this._db,
    this._gateway, {
    int Function()? nowMicros,
    this.batchSize = 200,
    this.maxPullPagesPerTable = 50,
  }) : _nowMicros = nowMicros ?? AppDatabase.nowMicros;

  final AppDatabase _db;
  final RemoteSyncGateway _gateway;
  final int Function() _nowMicros;
  final int batchSize;
  final int maxPullPagesPerTable;

  final Map<String, List<String>> _columnsCache = <String, List<String>>{};
  bool _running = false;

  bool get isRunning => _running;

  static const String _ledgerExcludedType = 'AJUSTE_CONTEO';

  String get _pendingCountSql {
    final parts = <String>[
      for (final table in SyncInfrastructure.syncedTables)
        "(SELECT COUNT(*) FROM $table WHERE sync_status <> 'SYNCED')",
      "(SELECT COUNT(*) FROM sync_tombstones WHERE sync_status <> 'SYNCED')",
    ];
    return 'SELECT ${parts.join(' + ')} AS n';
  }

  /// Number of local changes (upserts + deletes) waiting to be pushed.
  Future<int> pendingChangeCount() async {
    final row = await _db.customSelect(_pendingCountSql).getSingle();
    return row.read<int>('n');
  }

  /// Reactive pending-change counter for the status indicator.
  Stream<int> watchPendingChangeCount() {
    return _db
        .customSelect(_pendingCountSql, readsFrom: _db.allTables.toSet())
        .watchSingle()
        .map((row) => row.read<int>('n'));
  }

  /// Runs one push + pull + photo upload cycle.
  Future<SyncReport> sync() async {
    if (_running) {
      return const SyncReport(outcome: SyncOutcome.alreadyRunning);
    }
    _running = true;
    try {
      bool reachable;
      try {
        reachable = await _gateway.isReachable();
      } catch (_) {
        reachable = false;
      }
      if (!reachable) {
        return SyncReport(
          outcome: SyncOutcome.offline,
          finishedAtMicros: _nowMicros(),
        );
      }

      final conflicts = <SyncConflict>[];
      var pushedUpserts = 0;
      var pushedDeletes = 0;
      var pulledUpserts = 0;
      var pulledDeletes = 0;
      var uploadedPhotos = 0;
      String? error;

      try {
        pushedUpserts = await _pushUpserts();
        pushedDeletes = await _pushDeletes(conflicts);
        final pulled = await _pull(conflicts);
        pulledUpserts = pulled.$1;
        pulledDeletes = pulled.$2;
      } catch (e) {
        error = e.toString();
      }

      if (error == null) {
        try {
          uploadedPhotos = await _uploadPhotos();
        } catch (e) {
          error = e.toString();
        }
      }

      _db.markTablesUpdated(_db.allTables);
      return SyncReport(
        outcome: error == null
            ? SyncOutcome.success
            : SyncOutcome.partialFailure,
        pushedUpserts: pushedUpserts,
        pushedDeletes: pushedDeletes,
        pulledUpserts: pulledUpserts,
        pulledDeletes: pulledDeletes,
        uploadedPhotos: uploadedPhotos,
        conflicts: List<SyncConflict>.unmodifiable(conflicts),
        errorMessage: error,
        finishedAtMicros: _nowMicros(),
      );
    } finally {
      _running = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Push
  // ---------------------------------------------------------------------------

  Future<int> _pushUpserts() async {
    var pushed = 0;
    for (final table in SyncInfrastructure.syncedTables) {
      final columns = await _columns(table);
      final rows = await _db
          .customSelect(
            'SELECT ${columns.join(', ')} FROM $table '
            "WHERE sync_status <> 'SYNCED' ORDER BY updated_at, id",
          )
          .get();
      if (rows.isEmpty) {
        continue;
      }
      final records = rows
          .map((row) => _recordFromRow(table, row, columns))
          .toList(growable: false);

      for (var start = 0; start < records.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, records.length);
        final chunk = records.sublist(start, end);
        SyncPushResult result;
        try {
          result = await _gateway.pushUpserts(table, chunk);
        } catch (_) {
          await _markChunkError(table, chunk);
          rethrow;
        }
        await _db.transaction(() async {
          for (final record in chunk) {
            if (!result.acceptedIds.contains(record.id)) {
              continue;
            }
            await _db.customStatement(
              "UPDATE $table SET sync_status = 'SYNCED' "
              'WHERE id = ? AND updated_at = ?',
              <Object?>[record.id, record.updatedAt],
            );
            pushed++;
          }
        });
      }
    }
    return pushed;
  }

  Future<void> _markChunkError(String table, List<SyncRecord> chunk) async {
    await _db.transaction(() async {
      for (final record in chunk) {
        await _db.customStatement(
          "UPDATE $table SET sync_status = 'ERROR' "
          "WHERE id = ? AND updated_at = ? AND sync_status <> 'SYNCED'",
          <Object?>[record.id, record.updatedAt],
        );
      }
    });
  }

  Future<int> _pushDeletes(List<SyncConflict> conflicts) async {
    var pushed = 0;
    for (final table in SyncInfrastructure.syncedTables.reversed) {
      final rows = await _db
          .customSelect(
            'SELECT registro_id FROM sync_tombstones '
            "WHERE tabla = ? AND sync_status <> 'SYNCED' ORDER BY deleted_at",
            variables: <Variable<Object>>[Variable<String>(table)],
          )
          .get();
      if (rows.isEmpty) {
        continue;
      }
      final ids = rows.map((r) => r.read<String>('registro_id')).toList();
      if (SyncInfrastructure.appendOnlyTables.contains(table)) {
        // Keep the invalid operation visible to diagnostics without sending it.
        await _db.customStatement(
          "UPDATE sync_tombstones SET sync_status = 'ERROR' "
          "WHERE tabla = ? AND sync_status = 'PENDING'",
          <Object?>[table],
        );
        conflicts.addAll(ids.map((id) => _ledgerDeleteConflict(table, id)));
        continue;
      }
      for (var start = 0; start < ids.length; start += batchSize) {
        final end = (start + batchSize).clamp(0, ids.length);
        final chunk = ids.sublist(start, end).toSet();
        try {
          await _gateway.pushDeletes(table, chunk);
        } catch (_) {
          await _db.transaction(() async {
            for (final id in chunk) {
              await _db.customStatement(
                "UPDATE sync_tombstones SET sync_status = 'ERROR' "
                'WHERE tabla = ? AND registro_id = ?',
                <Object?>[table, id],
              );
            }
          });
          rethrow;
        }
        await _db.transaction(() async {
          for (final id in chunk) {
            await _db.customStatement(
              'DELETE FROM sync_tombstones WHERE tabla = ? AND registro_id = ?',
              <Object?>[table, id],
            );
          }
        });
        pushed += chunk.length;
      }
    }
    return pushed;
  }

  // ---------------------------------------------------------------------------
  // Pull
  // ---------------------------------------------------------------------------

  Future<(int, int)> _pull(List<SyncConflict> conflicts) async {
    // 1) Network phase: download every table before touching local data.
    final pages = <String, List<SyncPullPage>>{};
    final nextCursors = <String, String>{};
    for (final table in SyncInfrastructure.syncedTables) {
      var cursor = await _readCursor(table);
      final tablePages = <SyncPullPage>[];
      for (var i = 0; i < maxPullPagesPerTable; i++) {
        final page = await _gateway.pullChanges(table, cursor);
        tablePages.add(page);
        final advanced = page.nextCursor != cursor;
        cursor = page.nextCursor;
        if (!advanced || (page.records.isEmpty && page.deletedIds.isEmpty)) {
          break;
        }
      }
      pages[table] = tablePages;
      if (cursor != null) {
        nextCursors[table] = cursor;
      }
    }

    // 2) Merge phase: one atomic transaction in FK order.
    var applied = 0;
    var deleted = 0;
    await _db.transaction(() async {
      await _db.customStatement(
        'UPDATE sync_apply_guard SET active = 1 WHERE id = 1',
      );
      final touchedLots = <String>{};

      for (final table in SyncInfrastructure.syncedTables) {
        final columns = await _columns(table);
        for (final page in pages[table]!) {
          for (final record in page.records) {
            final didApply = await _applyRemoteRecord(
              table,
              record,
              columns,
              conflicts,
            );
            if (didApply) {
              applied++;
            }
            if (table == 'lotes_stock') {
              touchedLots.add(record.id);
            } else if (table == 'movimientos_kardex') {
              final lotId = record.payload['lote_stock_id'];
              if (lotId is String) {
                touchedLots.add(lotId);
              }
            }
          }
        }
      }

      for (final table in SyncInfrastructure.syncedTables.reversed) {
        for (final page in pages[table]!) {
          for (final id in page.deletedIds) {
            if (await _applyRemoteDelete(table, id, conflicts)) {
              deleted++;
            }
            touchedLots.remove(id);
          }
        }
      }

      await _db.customStatement(
        'UPDATE sync_apply_guard SET active = 0 WHERE id = 1',
      );

      for (final lotId in touchedLots) {
        await _reconcileLotWithLedger(lotId, conflicts);
      }

      for (final entry in nextCursors.entries) {
        await _db.customStatement(
          'INSERT OR REPLACE INTO sync_cursors (tabla, cursor, updated_at) '
          'VALUES (?, ?, ?)',
          <Object?>[entry.key, entry.value, _nowMicros()],
        );
      }
    });
    return (applied, deleted);
  }

  Future<bool> _applyRemoteRecord(
    String table,
    SyncRecord record,
    List<String> columns,
    List<SyncConflict> conflicts,
  ) async {
    final local = await _db
        .customSelect(
          'SELECT sync_status, updated_at FROM $table WHERE id = ?',
          variables: <Variable<Object>>[Variable<String>(record.id)],
        )
        .getSingleOrNull();

    final writable = <String>[
      for (final column in columns)
        if (column != 'id' && record.payload.containsKey(column)) column,
    ];

    if (local == null) {
      final insertColumns = <String>['id', ...writable, 'sync_status'];
      final placeholders = List<String>.filled(insertColumns.length, '?');
      await _db.customStatement(
        'INSERT INTO $table (${insertColumns.join(', ')}) '
        'VALUES (${placeholders.join(', ')})',
        <Object?>[
          record.id,
          for (final column in writable) record.payload[column],
          'SYNCED',
        ],
      );
      return true;
    }

    if (SyncInfrastructure.appendOnlyTables.contains(table)) {
      return false;
    }

    final localStatus = local.read<String>('sync_status');
    final localUpdatedAt = local.read<int>('updated_at');
    if (localStatus == 'SYNCED') {
      if (record.updatedAt <= localUpdatedAt) {
        return false;
      }
    } else {
      if (record.updatedAt <= localUpdatedAt) {
        conflicts.add(
          SyncConflict(
            kind: SyncConflictKind.localWins,
            table: table,
            recordId: record.id,
          ),
        );
        return false;
      }
      conflicts.add(
        SyncConflict(
          kind: SyncConflictKind.remoteWins,
          table: table,
          recordId: record.id,
        ),
      );
    }

    await _db.customStatement(
      'UPDATE $table SET '
      '${[for (final column in writable) '$column = ?', "sync_status = 'SYNCED'"].join(', ')} '
      'WHERE id = ?',
      <Object?>[
        for (final column in writable) record.payload[column],
        record.id,
      ],
    );
    return true;
  }

  Future<bool> _applyRemoteDelete(
    String table,
    String id,
    List<SyncConflict> conflicts,
  ) async {
    if (SyncInfrastructure.appendOnlyTables.contains(table)) {
      conflicts.add(_ledgerDeleteConflict(table, id));
      return false;
    }
    try {
      await _db.customStatement('DELETE FROM $table WHERE id = ?', <Object?>[
        id,
      ]);
      return true;
    } catch (e) {
      conflicts.add(
        SyncConflict(
          kind: SyncConflictKind.deleteBlocked,
          table: table,
          recordId: id,
          detail: e.toString(),
        ),
      );
      return false;
    }
  }

  static SyncConflict _ledgerDeleteConflict(String table, String id) =>
      SyncConflict(
        kind: SyncConflictKind.deleteBlocked,
        table: table,
        recordId: id,
        detail:
            'Los movimientos del Kardex no se eliminan. '
            'Registre un movimiento de reversión para corregirlos.',
      );

  /// Ledger priority: `cantidad_disponible = Σ kardex.cantidad_signed` for the
  /// lot, excluding closing `AJUSTE_CONTEO` rows (which intentionally keep
  /// closed-campaign balances intact).
  Future<void> _reconcileLotWithLedger(
    String lotId,
    List<SyncConflict> conflicts,
  ) async {
    final row = await _db
        .customSelect(
          'SELECT ls.cantidad_inicial, ls.cantidad_disponible, '
          '(SELECT COUNT(*) FROM movimientos_kardex mk '
          ' WHERE mk.lote_stock_id = ls.id AND mk.tipo <> ?) AS movimientos, '
          '(SELECT COALESCE(SUM(mk.cantidad_signed), 0) FROM movimientos_kardex mk '
          ' WHERE mk.lote_stock_id = ls.id AND mk.tipo <> ?) AS ledger '
          'FROM lotes_stock ls WHERE ls.id = ?',
          variables: <Variable<Object>>[
            const Variable<String>(_ledgerExcludedType),
            const Variable<String>(_ledgerExcludedType),
            Variable<String>(lotId),
          ],
        )
        .getSingleOrNull();
    if (row == null || row.read<int>('movimientos') == 0) {
      return;
    }
    final initial = row.read<int>('cantidad_inicial');
    final available = row.read<int>('cantidad_disponible');
    final ledger = row.read<int>('ledger');
    if (ledger == available) {
      return;
    }

    int corrected;
    SyncConflictKind kind;
    String detail;
    if (ledger < 0) {
      corrected = 0;
      kind = SyncConflictKind.oversoldLot;
      detail = 'ledger=$ledger, faltante=${-ledger}';
    } else if (ledger > initial) {
      corrected = initial;
      kind = SyncConflictKind.ledgerRecalculated;
      detail = 'ledger=$ledger excede inicial=$initial';
    } else {
      corrected = ledger;
      kind = SyncConflictKind.ledgerRecalculated;
      detail = 'disponible $available -> $ledger';
    }
    if (corrected != available) {
      await _db.customStatement(
        'UPDATE lotes_stock SET cantidad_disponible = ?, '
        "sync_status = 'PENDING', updated_at = MAX(updated_at + 1, ?) "
        'WHERE id = ?',
        <Object?>[corrected, _nowMicros(), lotId],
      );
    }
    conflicts.add(
      SyncConflict(
        kind: kind,
        table: 'lotes_stock',
        recordId: lotId,
        detail: detail,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Photos
  // ---------------------------------------------------------------------------

  Future<int> _uploadPhotos() async {
    final rows = await _db.customSelect('''
      SELECT p FROM (
        SELECT foto_url AS p FROM notas_compra WHERE foto_url IS NOT NULL
        UNION
        SELECT foto_boleta_url AS p FROM liquidaciones_venta
          WHERE foto_boleta_url IS NOT NULL
      )
      WHERE p NOT IN (SELECT local_path FROM sync_photo_uploads)
      ORDER BY p
    ''').get();
    var uploaded = 0;
    for (final row in rows) {
      final path = row.read<String>('p');
      if (!File(path).existsSync()) {
        continue;
      }
      final remoteKey = await _gateway.uploadPhoto(path);
      await _db.customStatement(
        'INSERT OR REPLACE INTO sync_photo_uploads '
        '(local_path, remote_key, uploaded_at) VALUES (?, ?, ?)',
        <Object?>[path, remoteKey, _nowMicros()],
      );
      uploaded++;
    }
    return uploaded;
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  Future<String?> _readCursor(String table) async {
    final row = await _db
        .customSelect(
          'SELECT cursor FROM sync_cursors WHERE tabla = ?',
          variables: <Variable<Object>>[Variable<String>(table)],
        )
        .getSingleOrNull();
    return row?.read<String>('cursor');
  }

  /// Non-generated columns except `sync_status`, in declaration order.
  Future<List<String>> _columns(String table) async {
    final cached = _columnsCache[table];
    if (cached != null) {
      return cached;
    }
    final rows = await _db.customSelect('PRAGMA table_xinfo($table)').get();
    final columns = <String>[
      for (final row in rows)
        if (row.read<int>('hidden') == 0 &&
            row.read<String>('name') != 'sync_status')
          row.read<String>('name'),
    ];
    _columnsCache[table] = List<String>.unmodifiable(columns);
    return _columnsCache[table]!;
  }

  SyncRecord _recordFromRow(String table, QueryRow row, List<String> columns) {
    final payload = <String, Object?>{
      for (final column in columns) column: row.data[column],
    };
    return SyncRecord(
      table: table,
      id: row.read<String>('id'),
      updatedAt: row.read<int>('updated_at'),
      payload: Map<String, Object?>.unmodifiable(payload),
    );
  }
}
