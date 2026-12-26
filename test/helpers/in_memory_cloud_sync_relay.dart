import 'dart:convert';
import 'dart:typed_data';

import 'package:agrohoy/core/database/sync_infrastructure.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:crypto/crypto.dart';

enum CloudSyncRole { admin, operador, productorLectura }

final class _RelayRecord {
  _RelayRecord({
    required this.table,
    required this.id,
    required this.revision,
    required this.deleted,
    required this.payload,
  });

  final String table;
  final String id;
  final BigInt revision;
  final bool deleted;
  final Map<String, Object?>? payload;

  CloudSyncChange toChange() => CloudSyncChange(
    table: table,
    id: id,
    revision: revision,
    deleted: deleted,
    payload: payload == null ? null : Map<String, Object?>.from(payload!),
  );
}

final class _StoredMutation {
  const _StoredMutation({
    required this.orgId,
    required this.campaignId,
    required this.userId,
    required this.requestJson,
    required this.result,
  });

  final String orgId;
  final String campaignId;
  final String userId;
  final String requestJson;
  final CloudSyncPushResult result;
}

/// Faithful in-memory simulation of `database/supabase/phase10_sync.sql` for
/// multi-device tests without a live Supabase project.
class InMemoryCloudSyncRelay {
  static final Set<String> _tables = SyncInfrastructure.syncedTables.toSet();
  static const Set<String> _receiptTables = <String>{
    'notas_compra',
    'liquidaciones_venta',
    'apuntes_campo',
  };
  static const Set<String> _forbiddenKeys = <String>{
    'id',
    'sync_status',
    'updated_at',
    'foto_url',
    'foto_boleta_url',
    'local_path',
  };
  static const int _maxScalar = 9007199254740991;
  static final RegExp _sha256 = RegExp(r'^[0-9a-f]{64}$');

  final Map<CloudSyncScope, BigInt> _revisions = <CloudSyncScope, BigInt>{};
  final Map<CloudSyncScope, Map<String, CloudSyncRole>> _members =
      <CloudSyncScope, Map<String, CloudSyncRole>>{};
  final Map<CloudSyncScope, Map<(String, String), _RelayRecord>> _records =
      <CloudSyncScope, Map<(String, String), _RelayRecord>>{};
  final Map<CloudSyncScope, Map<String, Set<(String, String)>>> _visibleGrants =
      <CloudSyncScope, Map<String, Set<(String, String)>>>{};
  final Map<String, _StoredMutation> _mutations = <String, _StoredMutation>{};
  final Map<String, Uint8List> _objects = <String, Uint8List>{};

  /// Wire spy recording every accepted/attempted push payload.
  final List<Map<String, Object?>> receivedPayloads = <Map<String, Object?>>[];

  String? _loseNextAckTable;
  bool _loseNextAckAny = false;

  void addMember(CloudSyncScope scope, String userId, CloudSyncRole role) {
    _members.putIfAbsent(scope, () => <String, CloudSyncRole>{})[userId] = role;
    _revisions.putIfAbsent(scope, () => BigInt.zero);
    _records.putIfAbsent(scope, () => <(String, String), _RelayRecord>{});
  }

  void grantVisibleRecord(
    CloudSyncScope scope,
    String userId,
    String table,
    String recordId,
  ) {
    _visibleGrants
        .putIfAbsent(scope, () => <String, Set<(String, String)>>{})
        .putIfAbsent(userId, () => <(String, String)>{})
        .add((table, recordId));
  }

  void grantAllVisibleToReader(CloudSyncScope scope, String userId) {
    final map = _records[scope] ?? const <(String, String), _RelayRecord>{};
    for (final key in map.keys) {
      grantVisibleRecord(scope, userId, key.$1, key.$2);
    }
  }

  void loseNextPushAck({String? table}) {
    if (table == null) {
      _loseNextAckAny = true;
    } else {
      _loseNextAckTable = table;
    }
  }

  int recordCount(CloudSyncScope scope, String table) {
    final map = _records[scope];
    if (map == null) return 0;
    return map.values.where((r) => r.table == table && !r.deleted).length;
  }

  CloudSyncGateway gatewayFor({
    required CloudSyncScope scope,
    required String userId,
  }) => _RelayGateway(this, scope, userId);

  CloudSyncPage _pull(
    CloudSyncScope scope,
    String userId, {
    required BigInt after,
    int limit = 100,
  }) {
    final role = _members[scope]?[userId];
    if (role == null) {
      throw const CloudSyncException(CloudSyncFailure.forbidden);
    }
    if (after < BigInt.zero || limit < 1 || limit > 100) {
      throw const CloudSyncException(CloudSyncFailure.invalidRequest);
    }
    final grants = _visibleGrants[scope]?[userId] ?? const <(String, String)>{};
    final rows =
        (_records[scope] ?? const <(String, String), _RelayRecord>{}).values
            .where((r) {
              if (r.revision <= after) return false;
              if (role == CloudSyncRole.admin ||
                  role == CloudSyncRole.operador) {
                return true;
              }
              return grants.contains((r.table, r.id));
            })
            .toList(growable: false)
          ..sort((a, b) => a.revision.compareTo(b.revision));

    final hasMore = rows.length > limit;
    final pageRows = hasMore ? rows.sublist(0, limit) : rows;
    final cursor = pageRows.isEmpty ? after : pageRows.last.revision;
    return CloudSyncPage(
      changes: pageRows.map((r) => r.toChange()),
      cursor: cursor,
      hasMore: hasMore,
    );
  }

  CloudSyncPushResult _push(
    CloudSyncScope scope,
    String userId,
    CloudSyncMutation mutation,
  ) {
    final role = _members[scope]?[userId];
    if (role == null || role == CloudSyncRole.productorLectura) {
      throw const CloudSyncException(CloudSyncFailure.forbidden);
    }
    if (!_tables.contains(mutation.table) ||
        (mutation.table == 'campanas' && mutation.id != scope.campaignId)) {
      throw const CloudSyncException(CloudSyncFailure.invalidRequest);
    }
    if (mutation.deleted) {
      if (mutation.payload != null) {
        throw const CloudSyncException(CloudSyncFailure.invalidRequest);
      }
    } else {
      final payload = mutation.payload;
      if (payload == null) {
        throw const CloudSyncException(CloudSyncFailure.invalidRequest);
      }
      receivedPayloads.add(Map<String, Object?>.from(payload));
      for (final entry in payload.entries) {
        if (_forbiddenKeys.contains(entry.key)) {
          throw const CloudSyncException(CloudSyncFailure.invalidRequest);
        }
        final v = entry.value;
        if (v != null && v is! String && v is! int) {
          throw const CloudSyncException(CloudSyncFailure.invalidRequest);
        }
        if (v is int && (v < -_maxScalar || v > _maxScalar)) {
          throw const CloudSyncException(CloudSyncFailure.invalidRequest);
        }
        if (entry.key == 'campana_id' && v != null && v != scope.campaignId) {
          throw const CloudSyncException(CloudSyncFailure.invalidRequest);
        }
        if (entry.key == 'photo_key') {
          if (!_receiptTables.contains(mutation.table) || v is! String) {
            throw const CloudSyncException(CloudSyncFailure.invalidRequest);
          }
          _validatePhotoKey(scope, v);
        }
      }
    }

    final reqJson = jsonEncode(<String, Object?>{
      'table': mutation.table,
      'id': mutation.id,
      'base': mutation.baseRevision?.toString(),
      'deleted': mutation.deleted,
      'payload': mutation.payload,
    });

    final prev = _mutations[mutation.mutationId];
    if (prev != null) {
      if (prev.orgId != scope.organizationId ||
          prev.campaignId != scope.campaignId ||
          prev.userId != userId ||
          prev.requestJson != reqJson) {
        throw const CloudSyncException(CloudSyncFailure.invalidRequest);
      }
      return prev.result;
    }

    final scopeRecords = _records.putIfAbsent(
      scope,
      () => <(String, String), _RelayRecord>{},
    );
    final existing = scopeRecords[(mutation.table, mutation.id)];
    final baseMatches = existing?.revision == mutation.baseRevision;
    final canApply =
        baseMatches &&
        ((existing == null && !mutation.deleted) ||
            (existing != null &&
                !existing.deleted &&
                mutation.table != 'movimientos_kardex'));

    final CloudSyncPushResult result;
    if (canApply) {
      final nextRev = (_revisions[scope] ?? BigInt.zero) + BigInt.one;
      _revisions[scope] = nextRev;
      final stored = _RelayRecord(
        table: mutation.table,
        id: mutation.id,
        revision: nextRev,
        deleted: mutation.deleted,
        payload: mutation.payload == null
            ? null
            : Map<String, Object?>.from(mutation.payload!),
      );
      scopeRecords[(mutation.table, mutation.id)] = stored;
      result = CloudSyncPushResult(
        status: CloudSyncPushStatus.applied,
        change: stored.toChange(),
      );
    } else {
      result = CloudSyncPushResult(
        status: CloudSyncPushStatus.conflict,
        change: existing?.toChange(),
      );
    }

    _mutations[mutation.mutationId] = _StoredMutation(
      orgId: scope.organizationId,
      campaignId: scope.campaignId,
      userId: userId,
      requestJson: reqJson,
      result: result,
    );

    // Fault injection: commit succeeded on server, ACK lost on return.
    if (_loseNextAckAny || _loseNextAckTable == mutation.table) {
      _loseNextAckAny = false;
      _loseNextAckTable = null;
      throw const CloudSyncException(CloudSyncFailure.unavailable);
    }

    return result;
  }

  String _uploadReceipt(
    CloudSyncScope scope,
    String userId,
    Uint8List bytes,
    String contentType,
  ) {
    final role = _members[scope]?[userId];
    if (role == null || role == CloudSyncRole.productorLectura) {
      throw const CloudSyncException(CloudSyncFailure.forbidden);
    }
    if (bytes.isEmpty ||
        (contentType != 'image/jpeg' && contentType != 'image/png')) {
      throw const CloudSyncException(CloudSyncFailure.invalidRequest);
    }
    final key =
        '${scope.organizationId}/${scope.campaignId}/${sha256.convert(bytes)}';
    _objects.putIfAbsent(key, () => Uint8List.fromList(bytes));
    return key;
  }

  Uint8List _downloadReceipt(CloudSyncScope scope, String userId, String key) {
    final role = _members[scope]?[userId];
    if (role == null || role == CloudSyncRole.productorLectura) {
      throw const CloudSyncException(CloudSyncFailure.forbidden);
    }
    _validatePhotoKey(scope, key);
    final bytes = _objects[key];
    if (bytes == null) {
      throw const CloudSyncException(CloudSyncFailure.rejected);
    }
    return Uint8List.fromList(bytes);
  }

  static void _validatePhotoKey(CloudSyncScope scope, String key) {
    final parts = key.split('/');
    if (key.length != 138 ||
        parts.length != 3 ||
        parts[0] != scope.organizationId ||
        parts[1] != scope.campaignId ||
        !_sha256.hasMatch(parts[2])) {
      throw const CloudSyncException(CloudSyncFailure.invalidRequest);
    }
  }
}

final class _RelayGateway implements CloudSyncGateway {
  _RelayGateway(this._relay, this.scope, this._userId);

  final InMemoryCloudSyncRelay _relay;
  @override
  final CloudSyncScope scope;
  final String _userId;

  @override
  Future<CloudSyncPage> pull({required BigInt after, int limit = 100}) async =>
      _relay._pull(scope, _userId, after: after, limit: limit);

  @override
  Future<CloudSyncPushResult> push(CloudSyncMutation mutation) async =>
      _relay._push(scope, _userId, mutation);

  @override
  Future<String> uploadReceipt(
    Uint8List bytes, {
    required String contentType,
  }) async => _relay._uploadReceipt(scope, _userId, bytes, contentType);

  @override
  Future<Uint8List> downloadReceipt(String key) async =>
      _relay._downloadReceipt(scope, _userId, key);
}
