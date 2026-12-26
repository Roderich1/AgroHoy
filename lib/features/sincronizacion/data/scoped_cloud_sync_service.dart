import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/sync_infrastructure.dart';
import '../domain/cloud_sync_gateway.dart';
import '../domain/sync_models.dart';

/// Persisted binding between an account, organization, and campaign scope.
final class SyncScopeBindingRecord {
  const SyncScopeBindingRecord({
    required this.accountId,
    required this.organizationId,
    required this.campaignId,
    required this.lastRevision,
    required this.state,
    this.lastSyncedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  final String accountId;
  final String organizationId;
  final String campaignId;
  final BigInt lastRevision;
  final String state;
  final int? lastSyncedAt;
  final int createdAt;
  final int updatedAt;

  CloudSyncScope get scope =>
      CloudSyncScope(organizationId: organizationId, campaignId: campaignId);

  bool get isActive => state == 'ACTIVE';
  bool get isRevoked => state == 'REVOKED';
}

/// Persisted conflict entry from `sync_conflict_log`.
final class SyncConflictLogRecord {
  const SyncConflictLogRecord({
    required this.id,
    required this.organizationId,
    required this.campaignId,
    required this.table,
    required this.recordId,
    required this.kind,
    this.detail,
    this.resolvedAt,
    required this.createdAt,
  });

  final String id;
  final String organizationId;
  final String campaignId;
  final String table;
  final String recordId;
  final String kind;
  final String? detail;
  final int? resolvedAt;
  final int createdAt;

  bool get isResolved => resolvedAt != null;
}

/// Manages explicit local bindings and persisted conflict diagnostics without
/// requiring an active network gateway.
class SyncScopeStore {
  SyncScopeStore(this._db, {int Function()? nowMicros})
    : _nowMicros = nowMicros ?? AppDatabase.nowMicros;

  final AppDatabase _db;
  final int Function() _nowMicros;

  Future<void> bindScope({
    required String accountId,
    required CloudSyncScope scope,
    String state = 'ACTIVE',
  }) async {
    final now = _nowMicros();
    await _db.customStatement(
      '''
      INSERT INTO sync_scope_bindings (
        account_id, org_id, campaign_id, last_revision, last_synced_at,
        state, created_at, updated_at
      ) VALUES (?, ?, ?, 0, NULL, ?, ?, ?)
      ON CONFLICT (account_id, org_id, campaign_id) DO UPDATE
        SET state = excluded.state,
            updated_at = excluded.updated_at
      ''',
      <Object?>[
        accountId,
        scope.organizationId,
        scope.campaignId,
        state,
        now,
        now,
      ],
    );
    _db.markTablesUpdated(_db.allTables);
  }

  Future<SyncScopeBindingRecord?> getBinding({
    required String accountId,
    required CloudSyncScope scope,
  }) async {
    final row = await _db
        .customSelect(
          'SELECT account_id, org_id, campaign_id, last_revision, '
          'last_synced_at, state, created_at, updated_at '
          'FROM sync_scope_bindings '
          'WHERE account_id = ? AND org_id = ? AND campaign_id = ?',
          variables: <Variable<Object>>[
            Variable<String>(accountId),
            Variable<String>(scope.organizationId),
            Variable<String>(scope.campaignId),
          ],
        )
        .getSingleOrNull();
    return row == null ? null : _mapBinding(row);
  }

  Stream<List<SyncScopeBindingRecord>> watchBindings({String? accountId}) {
    final hasFilter = accountId != null && accountId.isNotEmpty;
    final sql = hasFilter
        ? 'SELECT account_id, org_id, campaign_id, last_revision, '
              'last_synced_at, state, created_at, updated_at '
              'FROM sync_scope_bindings WHERE account_id = ? '
              'ORDER BY updated_at DESC'
        : 'SELECT account_id, org_id, campaign_id, last_revision, '
              'last_synced_at, state, created_at, updated_at '
              'FROM sync_scope_bindings ORDER BY updated_at DESC';
    return _db
        .customSelect(
          sql,
          variables: hasFilter
              ? <Variable<Object>>[Variable<String>(accountId)]
              : const <Variable<Object>>[],
          readsFrom: _db.allTables.toSet(),
        )
        .watch()
        .map((rows) => rows.map(_mapBinding).toList(growable: false));
  }

  Future<void> markBindingState({
    required String accountId,
    required CloudSyncScope scope,
    required String state,
  }) async {
    await _db.customStatement(
      'UPDATE sync_scope_bindings SET state = ?, updated_at = ? '
      'WHERE account_id = ? AND org_id = ? AND campaign_id = ?',
      <Object?>[
        state,
        _nowMicros(),
        accountId,
        scope.organizationId,
        scope.campaignId,
      ],
    );
    _db.markTablesUpdated(_db.allTables);
  }

  Stream<List<SyncConflictLogRecord>> watchConflicts({
    CloudSyncScope? scope,
    bool includeResolved = false,
  }) {
    final clauses = <String>[];
    final vars = <Variable<Object>>[];
    if (scope != null) {
      clauses.add('org_id = ? AND campaign_id = ?');
      vars.add(Variable<String>(scope.organizationId));
      vars.add(Variable<String>(scope.campaignId));
    }
    if (!includeResolved) {
      clauses.add('resolved_at IS NULL');
    }
    final where = clauses.isEmpty ? '' : 'WHERE ${clauses.join(' AND ')}';
    return _db
        .customSelect(
          'SELECT id, org_id, campaign_id, tabla, registro_id, kind, detail, '
          'resolved_at, created_at FROM sync_conflict_log '
          '$where ORDER BY created_at DESC',
          variables: vars,
          readsFrom: _db.allTables.toSet(),
        )
        .watch()
        .map((rows) => rows.map(_mapConflict).toList(growable: false));
  }

  Future<void> logConflict({
    required CloudSyncScope scope,
    required String table,
    required String recordId,
    required String kind,
    String? detail,
  }) async {
    await _db.customStatement(
      'INSERT INTO sync_conflict_log '
      '(id, org_id, campaign_id, tabla, registro_id, kind, detail, resolved_at, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, NULL, ?)',
      <Object?>[
        AppDatabase.newId(),
        scope.organizationId,
        scope.campaignId,
        table,
        recordId,
        kind,
        detail,
        _nowMicros(),
      ],
    );
    _db.markTablesUpdated(_db.allTables);
  }

  Future<void> resolveConflict(String conflictId) async {
    await _db.customStatement(
      'UPDATE sync_conflict_log SET resolved_at = ? WHERE id = ?',
      <Object?>[_nowMicros(), conflictId],
    );
    _db.markTablesUpdated(_db.allTables);
  }

  Future<int> pendingCountForScope(CloudSyncScope scope) async {
    final scoped = await ScopedCloudSyncService.computeScopedIds(
      _db,
      scope.campaignId,
    );
    var total = 0;
    for (final table in SyncInfrastructure.syncedTables) {
      final ids = scoped[table];
      if (ids == null || ids.isEmpty) continue;
      final placeholders = List<String>.filled(ids.length, '?').join(', ');
      final row = await _db
          .customSelect(
            "SELECT COUNT(*) AS n FROM $table "
            "WHERE sync_status <> 'SYNCED' AND id IN ($placeholders)",
            variables: ids.map(Variable<String>.new).toList(growable: false),
          )
          .getSingle();
      total += row.read<int>('n');
    }
    final tombstones = await _db
        .customSelect(
          "SELECT COUNT(*) AS n FROM sync_tombstones st "
          'JOIN sync_record_revisions rr '
          '  ON rr.tabla = st.tabla AND rr.registro_id = st.registro_id '
          'WHERE rr.org_id = ? AND rr.campaign_id = ? '
          "  AND st.sync_status <> 'SYNCED'",
          variables: <Variable<Object>>[
            Variable<String>(scope.organizationId),
            Variable<String>(scope.campaignId),
          ],
        )
        .getSingle();
    return total + tombstones.read<int>('n');
  }

  Stream<int> watchPendingCountForScope(CloudSyncScope scope) {
    return _db
        .customSelect(
          'SELECT COUNT(*) AS tick FROM campanas WHERE id = ?',
          variables: <Variable<Object>>[Variable<String>(scope.campaignId)],
          readsFrom: _db.allTables.toSet(),
        )
        .watch()
        .asyncMap((_) => pendingCountForScope(scope));
  }

  static SyncScopeBindingRecord _mapBinding(QueryRow row) =>
      SyncScopeBindingRecord(
        accountId: row.read<String>('account_id'),
        organizationId: row.read<String>('org_id'),
        campaignId: row.read<String>('campaign_id'),
        lastRevision: BigInt.from(row.read<int>('last_revision')),
        lastSyncedAt: row.readNullable<int>('last_synced_at'),
        state: row.read<String>('state'),
        createdAt: row.read<int>('created_at'),
        updatedAt: row.read<int>('updated_at'),
      );

  static SyncConflictLogRecord _mapConflict(QueryRow row) =>
      SyncConflictLogRecord(
        id: row.read<String>('id'),
        organizationId: row.read<String>('org_id'),
        campaignId: row.read<String>('campaign_id'),
        table: row.read<String>('tabla'),
        recordId: row.read<String>('registro_id'),
        kind: row.read<String>('kind'),
        detail: row.readNullable<String>('detail'),
        resolvedAt: row.readNullable<int>('resolved_at'),
        createdAt: row.read<int>('created_at'),
      );
}

typedef _PhotoSpec = ({String column, String bucket});

typedef _CachedDownload = ({
  String bucket,
  String localPath,
  String remoteKey,
});

/// Revision-based, scope-isolated offline-first coordinator operating over a
/// single `(organizationId, campaignId)` [CloudSyncScope] and [CloudSyncGateway].
///
/// Strictly decoupled from the legacy timestamp-based [SyncEngine].
class ScopedCloudSyncService {
  ScopedCloudSyncService(
    this._db,
    this._gateway, {
    required this.accountId,
    Future<Directory> Function()? supportDirectoryProvider,
    int Function()? nowMicros,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory,
       _nowMicros = nowMicros ?? AppDatabase.nowMicros,
       _store = SyncScopeStore(
         _db,
         nowMicros: nowMicros ?? AppDatabase.nowMicros,
       );

  final AppDatabase _db;
  final CloudSyncGateway _gateway;
  final String accountId;
  final Future<Directory> Function() _supportDirectoryProvider;
  final int Function() _nowMicros;
  final SyncScopeStore _store;

  final Map<String, List<String>> _columnsCache = <String, List<String>>{};
  bool _running = false;

  CloudSyncScope get scope => _gateway.scope;
  SyncScopeStore get store => _store;

  static const String _ledgerExcludedType = 'AJUSTE_CONTEO';
  static const int _pageLimit = 100;
  static const Set<String> _forbiddenWireColumns = <String>{
    'id',
    'sync_status',
    'updated_at',
    'foto_url',
    'foto_boleta_url',
    'local_path',
  };
  static const Map<String, _PhotoSpec> _photoSpecs = <String, _PhotoSpec>{
    'notas_compra': (column: 'foto_url', bucket: 'purchase_photos'),
    'liquidaciones_venta': (
      column: 'foto_boleta_url',
      bucket: 'sale_photos',
    ),
    'apuntes_campo': (column: 'foto_url', bucket: 'field_note_photos'),
  };

  /// Explicitly binds `(accountId, scope.organizationId, scope.campaignId)` in
  /// `sync_scope_bindings`. Never inferred implicitly from login.
  Future<void> ensureExplicitBinding() {
    return _store.bindScope(accountId: accountId, scope: scope);
  }

  /// Runs a full push -> pull (+ optional 1 bounded follow-up push for lots
  /// reconciled from the append-only Kardex ledger) cycle for [scope].
  Future<SyncReport> sync() async {
    if (_running) {
      return const SyncReport(outcome: SyncOutcome.alreadyRunning);
    }
    _running = true;
    final conflicts = <SyncConflict>[];
    var pushedUpserts = 0;
    var pushedDeletes = 0;
    var pulledUpserts = 0;
    var pulledDeletes = 0;
    var uploadedPhotos = 0;
    String? error;

    try {
      final binding = await _requireActiveBinding();
      if (binding == null) {
        return SyncReport(
          outcome: SyncOutcome.partialFailure,
          errorMessage:
              'La campaña aún no está vinculada explícitamente a esta cuenta.',
          finishedAtMicros: _nowMicros(),
        );
      }

      try {
        final pushed = await _pushScoped(conflicts);
        pushedUpserts += pushed.upserts;
        pushedDeletes += pushed.deletes;
        uploadedPhotos += pushed.photos;
      } on CloudSyncException catch (e) {
        error = _describeFailure(e.failure, duringPull: false);
        return SyncReport(
          outcome: e.failure == CloudSyncFailure.unavailable ||
                  e.failure == CloudSyncFailure.timeout
              ? SyncOutcome.offline
              : SyncOutcome.partialFailure,
          pushedUpserts: pushedUpserts,
          pushedDeletes: pushedDeletes,
          uploadedPhotos: uploadedPhotos,
          conflicts: List<SyncConflict>.unmodifiable(conflicts),
          errorMessage: error,
          finishedAtMicros: _nowMicros(),
        );
      }

      final pulled = await _pullScoped(conflicts, binding.lastRevision);
      pulledUpserts = pulled.upserts;
      pulledDeletes = pulled.deletes;

      // Single bounded follow-up push when pull reconciled `lotes_stock`.
      if (pulled.reconciledLots.isNotEmpty) {
        try {
          final followUp = await _pushSpecificRows(
            'lotes_stock',
            pulled.reconciledLots,
            conflicts,
          );
          pushedUpserts += followUp;
        } on CloudSyncException catch (e) {
          error = _describeFailure(e.failure, duringPull: false);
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
    } on CloudSyncException catch (e) {
      if (e.failure == CloudSyncFailure.forbidden) {
        await _store.markBindingState(
          accountId: accountId,
          scope: scope,
          state: 'REVOKED',
        );
      }
      return SyncReport(
        outcome: e.failure == CloudSyncFailure.unavailable ||
                e.failure == CloudSyncFailure.timeout
            ? SyncOutcome.offline
            : SyncOutcome.partialFailure,
        pushedUpserts: pushedUpserts,
        pushedDeletes: pushedDeletes,
        pulledUpserts: pulledUpserts,
        pulledDeletes: pulledDeletes,
        uploadedPhotos: uploadedPhotos,
        conflicts: List<SyncConflict>.unmodifiable(conflicts),
        errorMessage: _describeFailure(e.failure, duringPull: true),
        finishedAtMicros: _nowMicros(),
      );
    } finally {
      _running = false;
    }
  }

  /// Read-only pull cycle (safe for `productor_lectura` members).
  Future<SyncReport> pull() async {
    if (_running) {
      return const SyncReport(outcome: SyncOutcome.alreadyRunning);
    }
    _running = true;
    final conflicts = <SyncConflict>[];
    try {
      final binding = await _requireActiveBinding();
      if (binding == null) {
        return SyncReport(
          outcome: SyncOutcome.partialFailure,
          errorMessage:
              'La campaña aún no está vinculada explícitamente a esta cuenta.',
          finishedAtMicros: _nowMicros(),
        );
      }
      final pulled = await _pullScoped(conflicts, binding.lastRevision);
      _db.markTablesUpdated(_db.allTables);
      return SyncReport(
        outcome: SyncOutcome.success,
        pulledUpserts: pulled.upserts,
        pulledDeletes: pulled.deletes,
        conflicts: List<SyncConflict>.unmodifiable(conflicts),
        finishedAtMicros: _nowMicros(),
      );
    } on CloudSyncException catch (e) {
      if (e.failure == CloudSyncFailure.forbidden) {
        await _store.markBindingState(
          accountId: accountId,
          scope: scope,
          state: 'REVOKED',
        );
      }
      return SyncReport(
        outcome: e.failure == CloudSyncFailure.unavailable ||
                e.failure == CloudSyncFailure.timeout
            ? SyncOutcome.offline
            : SyncOutcome.partialFailure,
        conflicts: List<SyncConflict>.unmodifiable(conflicts),
        errorMessage: _describeFailure(e.failure, duringPull: true),
        finishedAtMicros: _nowMicros(),
      );
    } finally {
      _running = false;
    }
  }

  Future<SyncScopeBindingRecord?> _requireActiveBinding() async {
    final binding = await _store.getBinding(accountId: accountId, scope: scope);
    if (binding == null || !binding.isActive) {
      return null;
    }
    return binding;
  }

  // ---------------------------------------------------------------------------
  // Scope Ownership Calculation
  // ---------------------------------------------------------------------------

  /// Returns exact record IDs belonging to [campaignId] across all 27 synced
  /// tables, including only master rows referenced by that campaign.
  static Future<Map<String, Set<String>>> computeScopedIds(
    AppDatabase db,
    String campaignId,
  ) async {
    Future<Set<String>> queryIds(String sql, [List<Object?> args = const []]) async {
      final rows = await db
          .customSelect(
            sql,
            variables: args
                .map((v) => v is String ? Variable<String>(v) : Variable<int>(v as int))
                .toList(growable: false),
          )
          .get();
      return rows
          .map((r) => r.data.values.first)
          .whereType<String>()
          .toSet();
    }

    final result = <String, Set<String>>{
      for (final table in SyncInfrastructure.syncedTables) table: <String>{},
    };

    result['campanas'] = await queryIds(
      'SELECT id FROM campanas WHERE id = ?',
      [campaignId],
    );
    for (final table in const <String>[
      'campana_lotes',
      'campana_etapas',
      'notas_compra',
      'lotes_stock',
      'aplicaciones',
      'siembra_tratamientos',
      'movimientos_kardex',
      'conteos_fisicos',
      'liquidaciones_venta',
      'costos_operativos',
      'caja_movimientos',
      'caja_verificaciones',
      'compensaciones_socios',
      'apuntes_campo',
    ]) {
      result[table] = await queryIds(
        'SELECT id FROM $table WHERE campana_id = ?',
        [campaignId],
      );
    }

    result['nota_compra_items'] = await queryIds(
      'SELECT nci.id FROM nota_compra_items nci '
      'JOIN notas_compra nc ON nc.id = nci.nota_compra_id '
      'WHERE nc.campana_id = ?',
      [campaignId],
    );
    result['aplicacion_items'] = await queryIds(
      'SELECT ai.id FROM aplicacion_items ai '
      'JOIN aplicaciones a ON a.id = ai.aplicacion_id '
      'WHERE a.campana_id = ?',
      [campaignId],
    );
    result['aplicacion_item_consumos'] = await queryIds(
      'SELECT aic.id FROM aplicacion_item_consumos aic '
      'JOIN aplicacion_items ai ON ai.id = aic.aplicacion_item_id '
      'JOIN aplicaciones a ON a.id = ai.aplicacion_id '
      'WHERE a.campana_id = ?',
      [campaignId],
    );
    result['siembra_tratamiento_items'] = await queryIds(
      'SELECT sti.id FROM siembra_tratamiento_items sti '
      'JOIN siembra_tratamientos st ON st.id = sti.siembra_tratamiento_id '
      'WHERE st.campana_id = ?',
      [campaignId],
    );
    result['tercero_abonos'] = await queryIds(
      'SELECT ta.id FROM tercero_abonos ta '
      'JOIN nota_compra_items nci ON nci.id = ta.nota_compra_item_id '
      'JOIN notas_compra nc ON nc.id = nci.nota_compra_id '
      'WHERE nc.campana_id = ?',
      [campaignId],
    );
    result['entrega_grano_items'] = await queryIds(
      'SELECT egi.id FROM entrega_grano_items egi '
      'JOIN liquidaciones_venta lv ON lv.id = egi.liquidacion_venta_id '
      'WHERE lv.campana_id = ?',
      [campaignId],
    );
    result['costos_operativos_repartos'] = await queryIds(
      'SELECT cor.id FROM costos_operativos_repartos cor '
      'JOIN costos_operativos co ON co.id = cor.costo_id '
      'WHERE co.campana_id = ?',
      [campaignId],
    );
    result['arrastres_saldos_socios'] = await queryIds(
      'SELECT id FROM arrastres_saldos_socios WHERE campana_destino_id = ?',
      [campaignId],
    );

    result['proveedores'] = await queryIds(
      'SELECT DISTINCT proveedor_id FROM notas_compra WHERE campana_id = ?',
      [campaignId],
    );
    result['productores'] = await queryIds(
      '''
      SELECT DISTINCT id FROM (
        SELECT productor_id AS id FROM campana_lotes WHERE campana_id = ?
        UNION
        SELECT propietario_productor_id AS id FROM lotes_stock
          WHERE campana_id = ? AND propietario_productor_id IS NOT NULL
        UNION
        SELECT egi.productor_id AS id FROM entrega_grano_items egi
          JOIN liquidaciones_venta lv ON lv.id = egi.liquidacion_venta_id
          WHERE lv.campana_id = ?
        UNION
        SELECT cor.productor_id AS id FROM costos_operativos_repartos cor
          JOIN costos_operativos co ON co.id = cor.costo_id
          WHERE co.campana_id = ?
        UNION
        SELECT productor_id AS id FROM caja_movimientos
          WHERE campana_id = ? AND productor_id IS NOT NULL
        UNION
        SELECT socio_origen_id AS id FROM compensaciones_socios WHERE campana_id = ?
        UNION
        SELECT socio_destino_id AS id FROM compensaciones_socios WHERE campana_id = ?
        UNION
        SELECT productor_id AS id FROM arrastres_saldos_socios
          WHERE campana_destino_id = ?
      )
      ''',
      List<Object?>.filled(8, campaignId),
    );
    result['productos'] = await queryIds(
      '''
      SELECT DISTINCT id FROM (
        SELECT nci.producto_id AS id FROM nota_compra_items nci
          JOIN notas_compra nc ON nc.id = nci.nota_compra_id
          WHERE nc.campana_id = ?
        UNION
        SELECT producto_id AS id FROM lotes_stock WHERE campana_id = ?
        UNION
        SELECT ai.producto_id AS id FROM aplicacion_items ai
          JOIN aplicaciones a ON a.id = ai.aplicacion_id
          WHERE a.campana_id = ?
        UNION
        SELECT producto_id AS id FROM movimientos_kardex WHERE campana_id = ?
        UNION
        SELECT producto_id AS id FROM conteos_fisicos WHERE campana_id = ?
      )
      ''',
      List<Object?>.filled(5, campaignId),
    );
    if (result['productos']!.isNotEmpty) {
      final prodIds = result['productos']!.toList(growable: false);
      final placeholders = List<String>.filled(prodIds.length, '?').join(', ');
      result['producto_alias'] = await queryIds(
        'SELECT id FROM producto_alias WHERE producto_id IN ($placeholders)',
        prodIds,
      );
    }

    return result;
  }

  // ---------------------------------------------------------------------------
  // Push
  // ---------------------------------------------------------------------------

  Future<({int upserts, int deletes, int photos})> _pushScoped(
    List<SyncConflict> conflicts,
  ) async {
    final scopedIds = await computeScopedIds(_db, scope.campaignId);
    var upserts = 0;
    var photos = 0;

    for (final table in SyncInfrastructure.syncedTables) {
      final ids = scopedIds[table];
      if (ids == null || ids.isEmpty) continue;
      final res = await _pushSpecificRowsWithPhotos(table, ids, conflicts);
      upserts += res.upserts;
      photos += res.photos;
    }

    final deletes = await _pushScopedDeletes(conflicts);
    return (upserts: upserts, deletes: deletes, photos: photos);
  }

  Future<int> _pushSpecificRows(
    String table,
    Set<String> ids,
    List<SyncConflict> conflicts,
  ) async {
    final res = await _pushSpecificRowsWithPhotos(table, ids, conflicts);
    return res.upserts;
  }

  Future<({int upserts, int photos})> _pushSpecificRowsWithPhotos(
    String table,
    Set<String> ids,
    List<SyncConflict> conflicts,
  ) async {
    if (ids.isEmpty) return (upserts: 0, photos: 0);
    final columns = await _columns(table);
    final idList = ids.toList(growable: false);
    final placeholders = List<String>.filled(idList.length, '?').join(', ');
    final rows = await _db
        .customSelect(
          'SELECT ${columns.join(', ')} FROM $table '
          "WHERE sync_status <> 'SYNCED' AND id IN ($placeholders) "
          'ORDER BY updated_at, id',
          variables: idList.map(Variable<String>.new).toList(growable: false),
        )
        .get();

    var pushed = 0;
    var uploadedPhotos = 0;
    final isAppendOnly = SyncInfrastructure.appendOnlyTables.contains(table);

    for (final row in rows) {
      final id = row.read<String>('id');
      final rowUpdatedAt = row.read<int>('updated_at');
      final revState = await _readRecordRevision(table, id);

      if (isAppendOnly && revState?.serverRevision != null) {
        // Already acknowledged append-only ledger row.
        await _db.customStatement(
          "UPDATE $table SET sync_status = 'SYNCED' "
          'WHERE id = ? AND updated_at = ?',
          <Object?>[id, rowUpdatedAt],
        );
        continue;
      }

      // Build sanitized wire payload (never includes local paths or sync meta).
      final payload = <String, Object?>{};
      for (final col in columns) {
        if (_forbiddenWireColumns.contains(col)) continue;
        payload[col] = row.data[col];
      }

      final photoSpec = _photoSpecs[table];
      if (photoSpec != null) {
        final localPath = row.data[photoSpec.column] as String?;
        if (localPath != null && localPath.isNotEmpty) {
          final uploadResult = await _ensurePhotoUploaded(
            localPath: localPath,
            bucket: photoSpec.bucket,
          );
          if (uploadResult.remoteKey != null) {
            payload['photo_key'] = uploadResult.remoteKey;
            if (uploadResult.didUpload) {
              uploadedPhotos++;
            }
          }
        }
      }

      final baseRevision = isAppendOnly ? null : revState?.serverRevision;
      final reusePending =
          revState != null &&
          revState.pendingMutationId != null &&
          revState.deleted == 0 &&
          revState.updatedAt == rowUpdatedAt;
      final mutationId = reusePending
          ? revState.pendingMutationId!
          : AppDatabase.newId();
      final nextGen = reusePending
          ? revState.localGeneration
          : (revState?.localGeneration ?? 0) + 1;

      await _writeRecordRevision(
        table: table,
        recordId: id,
        serverRevision: baseRevision,
        localGeneration: nextGen,
        pendingMutationId: mutationId,
        deleted: 0,
        updatedAt: rowUpdatedAt,
      );

      final result = await _gateway.push(
        CloudSyncMutation(
          mutationId: mutationId,
          table: table,
          id: id,
          baseRevision: baseRevision,
          deleted: false,
          payload: payload,
        ),
      );

      if (result.status == CloudSyncPushStatus.applied &&
          result.change != null) {
        await _db.transaction(() async {
          await _writeRecordRevision(
            table: table,
            recordId: id,
            serverRevision: result.change!.revision,
            localGeneration: nextGen,
            pendingMutationId: null,
            deleted: 0,
            updatedAt: rowUpdatedAt,
          );
          await _db.customStatement(
            "UPDATE $table SET sync_status = 'SYNCED' "
            'WHERE id = ? AND updated_at = ?',
            <Object?>[id, rowUpdatedAt],
          );
        });
        pushed++;
      } else {
        await _writeRecordRevision(
          table: table,
          recordId: id,
          serverRevision: result.change?.revision ?? baseRevision,
          localGeneration: nextGen,
          pendingMutationId: null,
          deleted: result.change?.deleted == true ? 1 : 0,
          updatedAt: rowUpdatedAt,
        );
        final detail = result.change == null
            ? 'Conflicto de revisión en servidor.'
            : 'El servidor tiene la revisión ${result.change!.revision}.';
        conflicts.add(
          SyncConflict(
            kind: SyncConflictKind.remoteWins,
            table: table,
            recordId: id,
            detail: detail,
          ),
        );
        await _store.logConflict(
          scope: scope,
          table: table,
          recordId: id,
          kind: SyncConflictKind.remoteWins.name,
          detail: detail,
        );
      }
    }

    return (upserts: pushed, photos: uploadedPhotos);
  }

  Future<int> _pushScopedDeletes(List<SyncConflict> conflicts) async {
    var pushed = 0;
    for (final table in SyncInfrastructure.syncedTables.reversed) {
      final rows = await _db
          .customSelect(
            'SELECT st.registro_id, st.deleted_at, rr.server_revision, '
            'rr.local_generation, rr.pending_mutation_id, rr.deleted, rr.updated_at '
            'FROM sync_tombstones st '
            'JOIN sync_record_revisions rr '
            '  ON rr.tabla = st.tabla AND rr.registro_id = st.registro_id '
            'WHERE st.tabla = ? AND rr.org_id = ? AND rr.campaign_id = ? '
            "  AND st.sync_status <> 'SYNCED' "
            'ORDER BY st.deleted_at',
            variables: <Variable<Object>>[
              Variable<String>(table),
              Variable<String>(scope.organizationId),
              Variable<String>(scope.campaignId),
            ],
          )
          .get();
      if (rows.isEmpty) continue;

      if (SyncInfrastructure.appendOnlyTables.contains(table)) {
        for (final row in rows) {
          final id = row.read<String>('registro_id');
          final conflict = _ledgerDeleteConflict(table, id);
          conflicts.add(conflict);
          await _db.customStatement(
            "UPDATE sync_tombstones SET sync_status = 'ERROR' "
            'WHERE tabla = ? AND registro_id = ?',
            <Object?>[table, id],
          );
          await _store.logConflict(
            scope: scope,
            table: table,
            recordId: id,
            kind: SyncConflictKind.deleteBlocked.name,
            detail: conflict.detail,
          );
        }
        continue;
      }

      for (final row in rows) {
        final id = row.read<String>('registro_id');
        final deletedAt = row.read<int>('deleted_at');
        final serverRevInt = row.readNullable<int>('server_revision');
        if (serverRevInt == null) {
          await _db.customStatement(
            'DELETE FROM sync_tombstones WHERE tabla = ? AND registro_id = ?',
            <Object?>[table, id],
          );
          continue;
        }
        final baseRevision = BigInt.from(serverRevInt);
        final prevMutation = row.readNullable<String>('pending_mutation_id');
        final prevDeleted = row.read<int>('deleted');
        final prevUpdatedAt = row.read<int>('updated_at');
        final reuse =
            prevMutation != null &&
            prevDeleted == 1 &&
            prevUpdatedAt == deletedAt;
        final mutationId = reuse ? prevMutation : AppDatabase.newId();
        final nextGen = reuse
            ? row.read<int>('local_generation')
            : row.read<int>('local_generation') + 1;

        await _writeRecordRevision(
          table: table,
          recordId: id,
          serverRevision: baseRevision,
          localGeneration: nextGen,
          pendingMutationId: mutationId,
          deleted: 1,
          updatedAt: deletedAt,
        );

        final result = await _gateway.push(
          CloudSyncMutation(
            mutationId: mutationId,
            table: table,
            id: id,
            baseRevision: baseRevision,
            deleted: true,
          ),
        );

        if (result.status == CloudSyncPushStatus.applied &&
            result.change != null) {
          await _db.transaction(() async {
            await _writeRecordRevision(
              table: table,
              recordId: id,
              serverRevision: result.change!.revision,
              localGeneration: nextGen,
              pendingMutationId: null,
              deleted: 1,
              updatedAt: deletedAt,
            );
            await _db.customStatement(
              'DELETE FROM sync_tombstones WHERE tabla = ? AND registro_id = ?',
              <Object?>[table, id],
            );
          });
          pushed++;
        } else {
          const detail = 'Conflicto al eliminar registro sincronizado.';
          await _store.logConflict(
            scope: scope,
            table: table,
            recordId: id,
            kind: SyncConflictKind.deleteBlocked.name,
            detail: detail,
          );
          conflicts.add(
            SyncConflict(
              kind: SyncConflictKind.deleteBlocked,
              table: table,
              recordId: id,
              detail: detail,
            ),
          );
        }
      }
    }
    return pushed;
  }

  // ---------------------------------------------------------------------------
  // Pull
  // ---------------------------------------------------------------------------

  Future<({int upserts, int deletes, Set<String> reconciledLots})> _pullScoped(
    List<SyncConflict> conflicts,
    BigInt startRevision,
  ) async {
    var cursor = startRevision;
    final latestByKey = <(String, String), CloudSyncChange>{};

    while (true) {
      final page = await _gateway.pull(after: cursor, limit: _pageLimit);
      for (final change in page.changes) {
        if (change.table == 'campanas' && change.id != scope.campaignId) {
          throw const CloudSyncException(CloudSyncFailure.protocol);
        }
        final payloadCampId = change.payload?['campana_id'];
        if (payloadCampId is String && payloadCampId != scope.campaignId) {
          throw const CloudSyncException(CloudSyncFailure.protocol);
        }
        latestByKey[(change.table, change.id)] = change;
      }
      cursor = page.cursor;
      if (!page.hasMore) break;
    }

    if (latestByKey.isEmpty && cursor == startRevision) {
      return (upserts: 0, deletes: 0, reconciledLots: <String>{});
    }

    // Download & verify attachments BEFORE entering the local DB transaction.
    final downloadedPhotos = <String, _CachedDownload>{};
    for (final change in latestByKey.values) {
      if (change.deleted) continue;
      final spec = _photoSpecs[change.table];
      final key = change.payload?['photo_key'];
      if (spec == null || key is! String || key.isEmpty) continue;
      if (downloadedPhotos.containsKey(key)) continue;
      downloadedPhotos[key] = await _ensurePhotoDownloaded(
        remoteKey: key,
        bucket: spec.bucket,
      );
    }

    var appliedUpserts = 0;
    var appliedDeletes = 0;
    final reconciledLots = <String>{};
    final now = _nowMicros();

    await _db.transaction(() async {
      await _db.customStatement(
        'UPDATE sync_apply_guard SET active = 1 WHERE id = 1',
      );
      try {
        for (final entry in downloadedPhotos.values) {
          await _db.customStatement(
            'INSERT OR REPLACE INTO sync_photo_cache '
            '(org_id, campaign_id, bucket, local_path, remote_key, synced_at) '
            'VALUES (?, ?, ?, ?, ?, ?)',
            <Object?>[
              scope.organizationId,
              scope.campaignId,
              entry.bucket,
              entry.localPath,
              entry.remoteKey,
              now,
            ],
          );
        }

        final touchedLots = <String>{};

        // Parent -> child upserts.
        for (final table in SyncInfrastructure.syncedTables) {
          final columns = await _columns(table);
          final changes =
              latestByKey.values
                  .where((c) => !c.deleted && c.table == table)
                  .toList(growable: false)
                ..sort((a, b) => a.revision.compareTo(b.revision));

          for (final change in changes) {
            final didApply = await _applyPulledUpsert(
              table,
              change,
              columns,
              downloadedPhotos,
              conflicts,
              now,
            );
            if (didApply) appliedUpserts++;
            if (table == 'lotes_stock') {
              touchedLots.add(change.id);
            } else if (table == 'movimientos_kardex') {
              final lotId = change.payload?['lote_stock_id'];
              if (lotId is String) touchedLots.add(lotId);
            }
          }
        }

        // Child -> parent deletes.
        for (final table in SyncInfrastructure.syncedTables.reversed) {
          final changes =
              latestByKey.values
                  .where((c) => c.deleted && c.table == table)
                  .toList(growable: false)
                ..sort((a, b) => a.revision.compareTo(b.revision));
          for (final change in changes) {
            final didDelete = await _applyPulledDelete(
              table,
              change,
              conflicts,
              now,
            );
            if (didDelete) {
              appliedDeletes++;
              touchedLots.remove(change.id);
            }
          }
        }

        await _db.customStatement(
          'UPDATE sync_apply_guard SET active = 0 WHERE id = 1',
        );

        // Reconcile touched lots against append-only Kardex ledger.
        for (final lotId in touchedLots) {
          final modified = await _reconcileLotWithLedger(lotId, conflicts, now);
          if (modified) reconciledLots.add(lotId);
        }

        await _db.customStatement(
          'UPDATE sync_scope_bindings '
          'SET last_revision = ?, last_synced_at = ?, updated_at = ? '
          'WHERE account_id = ? AND org_id = ? AND campaign_id = ?',
          <Object?>[
            cursor.toInt(),
            now,
            now,
            accountId,
            scope.organizationId,
            scope.campaignId,
          ],
        );
      } finally {
        await _db.customStatement(
          'UPDATE sync_apply_guard SET active = 0 WHERE id = 1',
        );
      }
    });

    return (
      upserts: appliedUpserts,
      deletes: appliedDeletes,
      reconciledLots: reconciledLots,
    );
  }

  Future<bool> _applyPulledUpsert(
    String table,
    CloudSyncChange change,
    List<String> columns,
    Map<String, _CachedDownload> downloadedPhotos,
    List<SyncConflict> conflicts,
    int now,
  ) async {
    final payload = Map<String, Object?>.from(change.payload ?? const {});

    // Guard partner carryovers referencing an origin campaign absent locally.
    if (table == 'arrastres_saldos_socios') {
      final originId = payload['campana_origen_id'];
      if (originId is String) {
        final origin = await _db
            .customSelect(
              'SELECT id FROM campanas WHERE id = ?',
              variables: <Variable<Object>>[Variable<String>(originId)],
            )
            .getSingleOrNull();
        if (origin == null) {
          final detail = 'Campaña origen $originId no está en este teléfono.';
          conflicts.add(
            SyncConflict(
              kind: SyncConflictKind.deleteBlocked,
              table: table,
              recordId: change.id,
              detail: detail,
            ),
          );
          await _store.logConflict(
            scope: scope,
            table: table,
            recordId: change.id,
            kind: SyncConflictKind.deleteBlocked.name,
            detail: detail,
          );
          return false;
        }
      }
    }

    // Guard cash carryovers referencing an origin campaign absent locally.
    if (table == 'caja_movimientos') {
      final originId = payload['campana_origen_id'];
      if (originId is String) {
        final origin = await _db
            .customSelect(
              'SELECT id FROM campanas WHERE id = ?',
              variables: <Variable<Object>>[Variable<String>(originId)],
            )
            .getSingleOrNull();
        if (origin == null) {
          final detail =
              'Arrastre de caja omitido: campaña origen $originId no está en este teléfono.';
          conflicts.add(
            SyncConflict(
              kind: SyncConflictKind.deleteBlocked,
              table: table,
              recordId: change.id,
              detail: detail,
            ),
          );
          await _store.logConflict(
            scope: scope,
            table: table,
            recordId: change.id,
            kind: SyncConflictKind.deleteBlocked.name,
            detail: detail,
          );
          return false;
        }
      }
    }

    // Guard physical counts pointing to a next campaign absent locally.
    if (table == 'conteos_fisicos') {
      final transferredCampaignId = payload['traspasado_campana_id'];
      if (transferredCampaignId is String) {
        final target = await _db
            .customSelect(
              'SELECT id FROM campanas WHERE id = ?',
              variables: <Variable<Object>>[
                Variable<String>(transferredCampaignId),
              ],
            )
            .getSingleOrNull();
        if (target == null) {
          payload['traspasado_campana_id'] = null;
          final detail =
              'Se limpió traspasado_campana_id ($transferredCampaignId) porque esa campaña aún no está en este teléfono.';
          conflicts.add(
            SyncConflict(
              kind: SyncConflictKind.remoteWins,
              table: table,
              recordId: change.id,
              detail: detail,
            ),
          );
          await _store.logConflict(
            scope: scope,
            table: table,
            recordId: change.id,
            kind: SyncConflictKind.remoteWins.name,
            detail: detail,
          );
        }
      }
    }

    // Reconstruct local photo path from opaque remote key.
    final photoSpec = _photoSpecs[table];
    if (photoSpec != null) {
      final photoKey = payload.remove('photo_key');
      if (photoKey is String && downloadedPhotos.containsKey(photoKey)) {
        payload[photoSpec.column] = downloadedPhotos[photoKey]!.localPath;
      }
    }

    final local = await _db
        .customSelect(
          'SELECT sync_status, updated_at FROM $table WHERE id = ?',
          variables: <Variable<Object>>[Variable<String>(change.id)],
        )
        .getSingleOrNull();

    final isAppendOnly = SyncInfrastructure.appendOnlyTables.contains(table);
    final writable = <String>[
      for (final col in columns)
        if (col != 'id' && col != 'sync_status' && col != 'updated_at' && payload.containsKey(col))
          col,
    ];

    if (local == null) {
      final insertColumns = <String>[
        'id',
        ...writable,
        'sync_status',
        'updated_at',
      ];
      final placeholders = List<String>.filled(insertColumns.length, '?');
      await _db.customStatement(
        'INSERT INTO $table (${insertColumns.join(', ')}) '
        'VALUES (${placeholders.join(', ')})',
        <Object?>[
          change.id,
          for (final col in writable) payload[col],
          'SYNCED',
          now,
        ],
      );
      await _writeRecordRevision(
        table: table,
        recordId: change.id,
        serverRevision: change.revision,
        localGeneration: 0,
        pendingMutationId: null,
        deleted: 0,
        updatedAt: now,
      );
      return true;
    }

    if (isAppendOnly) {
      await _writeRecordRevision(
        table: table,
        recordId: change.id,
        serverRevision: change.revision,
        localGeneration: 0,
        pendingMutationId: null,
        deleted: 0,
        updatedAt: local.read<int>('updated_at'),
      );
      return false;
    }

    final localStatus = local.read<String>('sync_status');
    if (localStatus != 'SYNCED') {
      final detail = 'Cambio remoto (rev. ${change.revision}) aplicado sobre edición local pendiente.';
      conflicts.add(
        SyncConflict(
          kind: SyncConflictKind.remoteWins,
          table: table,
          recordId: change.id,
          detail: detail,
        ),
      );
      await _store.logConflict(
        scope: scope,
        table: table,
        recordId: change.id,
        kind: SyncConflictKind.remoteWins.name,
        detail: detail,
      );
    }

    await _db.customStatement(
      'UPDATE $table SET '
      '${[for (final col in writable) '$col = ?', "sync_status = 'SYNCED'", 'updated_at = ?'].join(', ')} '
      'WHERE id = ?',
      <Object?>[
        for (final col in writable) payload[col],
        now,
        change.id,
      ],
    );
    await _writeRecordRevision(
      table: table,
      recordId: change.id,
      serverRevision: change.revision,
      localGeneration: 0,
      pendingMutationId: null,
      deleted: 0,
      updatedAt: now,
    );
    return true;
  }

  Future<bool> _applyPulledDelete(
    String table,
    CloudSyncChange change,
    List<SyncConflict> conflicts,
    int now,
  ) async {
    if (SyncInfrastructure.appendOnlyTables.contains(table)) {
      final conflict = _ledgerDeleteConflict(table, change.id);
      conflicts.add(conflict);
      await _store.logConflict(
        scope: scope,
        table: table,
        recordId: change.id,
        kind: SyncConflictKind.deleteBlocked.name,
        detail: conflict.detail,
      );
      return false;
    }
    try {
      await _db.customStatement('DELETE FROM $table WHERE id = ?', <Object?>[
        change.id,
      ]);
      await _writeRecordRevision(
        table: table,
        recordId: change.id,
        serverRevision: change.revision,
        localGeneration: 0,
        pendingMutationId: null,
        deleted: 1,
        updatedAt: now,
      );
      return true;
    } catch (e) {
      final detail = 'No se pudo eliminar por dependencias locales: $e';
      conflicts.add(
        SyncConflict(
          kind: SyncConflictKind.deleteBlocked,
          table: table,
          recordId: change.id,
          detail: detail,
        ),
      );
      await _store.logConflict(
        scope: scope,
        table: table,
        recordId: change.id,
        kind: SyncConflictKind.deleteBlocked.name,
        detail: detail,
      );
      return false;
    }
  }

  Future<bool> _reconcileLotWithLedger(
    String lotId,
    List<SyncConflict> conflicts,
    int now,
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
      return false;
    }
    final initial = row.read<int>('cantidad_inicial');
    final available = row.read<int>('cantidad_disponible');
    final ledger = row.read<int>('ledger');
    if (ledger == available) {
      return false;
    }

    final int corrected;
    final SyncConflictKind kind;
    final String detail;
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

    var changed = false;
    if (corrected != available) {
      await _db.customStatement(
        'UPDATE lotes_stock SET cantidad_disponible = ?, '
        "sync_status = 'PENDING', updated_at = MAX(updated_at + 1, ?) "
        'WHERE id = ?',
        <Object?>[corrected, now, lotId],
      );
      changed = true;
    }
    conflicts.add(
      SyncConflict(
        kind: kind,
        table: 'lotes_stock',
        recordId: lotId,
        detail: detail,
      ),
    );
    await _store.logConflict(
      scope: scope,
      table: 'lotes_stock',
      recordId: lotId,
      kind: kind.name,
      detail: detail,
    );
    return changed;
  }

  // ---------------------------------------------------------------------------
  // Receipt Attachment Cache (Zero device paths on wire)
  // ---------------------------------------------------------------------------

  Future<({String? remoteKey, bool didUpload})> _ensurePhotoUploaded({
    required String localPath,
    required String bucket,
  }) async {
    final cached = await _db
        .customSelect(
          'SELECT remote_key FROM sync_photo_cache '
          'WHERE org_id = ? AND campaign_id = ? AND local_path = ?',
          variables: <Variable<Object>>[
            Variable<String>(scope.organizationId),
            Variable<String>(scope.campaignId),
            Variable<String>(localPath),
          ],
        )
        .getSingleOrNull();
    if (cached != null) {
      return (remoteKey: cached.read<String>('remote_key'), didUpload: false);
    }

    final file = File(localPath);
    if (!await file.exists()) {
      return (remoteKey: null, didUpload: false);
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      return (remoteKey: null, didUpload: false);
    }
    final contentType = _detectContentType(bytes, localPath);
    final remoteKey = await _gateway.uploadReceipt(
      bytes,
      contentType: contentType,
    );
    await _db.customStatement(
      'INSERT OR REPLACE INTO sync_photo_cache '
      '(org_id, campaign_id, bucket, local_path, remote_key, synced_at) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      <Object?>[
        scope.organizationId,
        scope.campaignId,
        bucket,
        localPath,
        remoteKey,
        _nowMicros(),
      ],
    );
    return (remoteKey: remoteKey, didUpload: true);
  }

  Future<_CachedDownload> _ensurePhotoDownloaded({
    required String remoteKey,
    required String bucket,
  }) async {
    final existing = await _db
        .customSelect(
          'SELECT local_path FROM sync_photo_cache '
          'WHERE org_id = ? AND campaign_id = ? AND remote_key = ?',
          variables: <Variable<Object>>[
            Variable<String>(scope.organizationId),
            Variable<String>(scope.campaignId),
            Variable<String>(remoteKey),
          ],
        )
        .getSingleOrNull();
    if (existing != null) {
      final path = existing.read<String>('local_path');
      if (await File(path).exists()) {
        return (bucket: bucket, localPath: path, remoteKey: remoteKey);
      }
    }

    final parts = remoteKey.split('/');
    if (parts.length != 3 ||
        parts[0] != scope.organizationId ||
        parts[1] != scope.campaignId ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(parts[2])) {
      throw const CloudSyncException(CloudSyncFailure.protocol);
    }
    final digest = parts[2];
    final bytes = await _gateway.downloadReceipt(remoteKey);
    if (bytes.isEmpty || sha256.convert(bytes).toString() != digest) {
      throw const CloudSyncException(CloudSyncFailure.integrity);
    }

    final ext = _isPng(bytes) ? '.png' : '.jpg';
    final supportDir = await _supportDirectoryProvider();
    final bucketDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('$bucket/'),
    );
    await bucketDir.create(recursive: true);
    final target = File.fromUri(bucketDir.uri.resolve('$digest$ext'));
    _assertWithinDirectory(target, bucketDir);
    await target.writeAsBytes(bytes, flush: true);

    return (bucket: bucket, localPath: target.path, remoteKey: remoteKey);
  }

  static bool _isPng(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47;

  static String _detectContentType(Uint8List bytes, String path) {
    if (_isPng(bytes) || path.toLowerCase().endsWith('.png')) {
      return 'image/png';
    }
    return 'image/jpeg';
  }

  static void _assertWithinDirectory(File file, Directory directory) {
    final fileSegs = file.absolute.uri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final dirSegs = Uri.directory(directory.absolute.path).pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (fileSegs.length <= dirSegs.length) {
      throw const CloudSyncException(CloudSyncFailure.integrity);
    }
    for (var i = 0; i < dirSegs.length; i++) {
      if (fileSegs[i] != dirSegs[i]) {
        throw const CloudSyncException(CloudSyncFailure.integrity);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Local Revision Metadata Helpers
  // ---------------------------------------------------------------------------

  Future<
    ({
      BigInt? serverRevision,
      int localGeneration,
      String? pendingMutationId,
      int deleted,
      int updatedAt,
    })?
  >
  _readRecordRevision(String table, String recordId) async {
    final row = await _db
        .customSelect(
          'SELECT server_revision, local_generation, pending_mutation_id, '
          'deleted, updated_at FROM sync_record_revisions '
          'WHERE org_id = ? AND campaign_id = ? AND tabla = ? AND registro_id = ?',
          variables: <Variable<Object>>[
            Variable<String>(scope.organizationId),
            Variable<String>(scope.campaignId),
            Variable<String>(table),
            Variable<String>(recordId),
          ],
        )
        .getSingleOrNull();
    if (row == null) return null;
    final rev = row.readNullable<int>('server_revision');
    return (
      serverRevision: rev == null ? null : BigInt.from(rev),
      localGeneration: row.read<int>('local_generation'),
      pendingMutationId: row.readNullable<String>('pending_mutation_id'),
      deleted: row.read<int>('deleted'),
      updatedAt: row.read<int>('updated_at'),
    );
  }

  Future<void> _writeRecordRevision({
    required String table,
    required String recordId,
    required BigInt? serverRevision,
    required int localGeneration,
    required String? pendingMutationId,
    required int deleted,
    required int updatedAt,
  }) async {
    await _db.customStatement(
      '''
      INSERT INTO sync_record_revisions (
        org_id, campaign_id, tabla, registro_id, server_revision,
        local_generation, pending_mutation_id, deleted, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (org_id, campaign_id, tabla, registro_id) DO UPDATE
        SET server_revision = excluded.server_revision,
            local_generation = excluded.local_generation,
            pending_mutation_id = excluded.pending_mutation_id,
            deleted = excluded.deleted,
            updated_at = excluded.updated_at
      ''',
      <Object?>[
        scope.organizationId,
        scope.campaignId,
        table,
        recordId,
        serverRevision?.toInt(),
        localGeneration,
        pendingMutationId,
        deleted,
        updatedAt,
      ],
    );
  }

  Future<List<String>> _columns(String table) async {
    final cached = _columnsCache[table];
    if (cached != null) return cached;
    final rows = await _db.customSelect('PRAGMA table_xinfo($table)').get();
    final cols = <String>[
      for (final row in rows)
        if (row.read<int>('hidden') == 0) row.read<String>('name'),
    ];
    _columnsCache[table] = List<String>.unmodifiable(cols);
    return _columnsCache[table]!;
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

  static String _describeFailure(
    CloudSyncFailure failure, {
    required bool duringPull,
  }) => switch (failure) {
    CloudSyncFailure.unauthenticated =>
      'Sesión en nube no autenticada o vencida.',
    CloudSyncFailure.forbidden => duringPull
        ? 'Sin permiso para leer esta campaña en la nube.'
        : 'Tu rol actual no permite subir cambios a esta campaña.',
    CloudSyncFailure.unavailable => 'Servidor de sincronización no disponible.',
    CloudSyncFailure.timeout => 'Tiempo de espera agotado al sincronizar.',
    CloudSyncFailure.tooLarge => 'Adjunto o registro supera el límite permitido.',
    CloudSyncFailure.integrity =>
      'Error de integridad SHA-256 al verificar la foto recibida.',
    CloudSyncFailure.invalidRequest => 'Solicitud de sincronización inválida.',
    CloudSyncFailure.rejected => 'El servidor rechazó la solicitud.',
    CloudSyncFailure.protocol => 'Respuesta inesperada del servidor.',
  };
}
