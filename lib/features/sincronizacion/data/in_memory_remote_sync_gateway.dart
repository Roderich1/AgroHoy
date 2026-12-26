import '../domain/remote_sync_gateway.dart';
import '../domain/sync_models.dart';

/// In-memory server used by tests and local development.
///
/// Mirrors the contract a real PostgreSQL/Supabase backend must honour:
/// upserts and deletes are idempotent by UUID, a stored row with a newer
/// `updated_at` rejects older writes (last-writer-wins), and pulls return
/// everything changed after a monotonically increasing server sequence.
class InMemoryRemoteSyncGateway implements RemoteSyncGateway {
  InMemoryRemoteSyncGateway({this.reachable = true});

  bool reachable;

  final Map<String, Map<String, _ServerRow>> _rows =
      <String, Map<String, _ServerRow>>{};
  final Map<String, Map<String, int>> _tombstones =
      <String, Map<String, int>>{};
  final Map<String, String> uploadedPhotos = <String, String>{};
  int _sequence = 0;
  int pushUpsertCalls = 0;

  /// Rows currently stored for [table], keyed by id.
  Map<String, SyncRecord> rowsOf(String table) => <String, SyncRecord>{
    for (final entry in (_rows[table] ?? const <String, _ServerRow>{}).entries)
      entry.key: entry.value.record,
  };

  int countOf(String table) => _rows[table]?.length ?? 0;

  bool isDeleted(String table, String id) =>
      _tombstones[table]?.containsKey(id) ?? false;

  /// Simulates a write performed by another device.
  void writeFromOtherDevice(SyncRecord record) {
    _store(record);
  }

  /// Simulates a delete performed by another device.
  void deleteFromOtherDevice(String table, String id) {
    _delete(table, id);
  }

  @override
  Future<bool> isReachable() async => reachable;

  @override
  Future<SyncPushResult> pushUpserts(
    String table,
    List<SyncRecord> records,
  ) async {
    _ensureReachable();
    pushUpsertCalls++;
    final accepted = <String>{};
    final rejected = <String>{};
    for (final record in records) {
      final existing = _rows[table]?[record.id];
      if (existing != null && existing.record.updatedAt > record.updatedAt) {
        rejected.add(record.id);
        continue;
      }
      if (existing != null &&
          existing.record.updatedAt == record.updatedAt) {
        // Idempotent retry: same version already stored.
        accepted.add(record.id);
        continue;
      }
      _store(record);
      accepted.add(record.id);
    }
    return SyncPushResult(acceptedIds: accepted, rejectedIds: rejected);
  }

  @override
  Future<void> pushDeletes(String table, Set<String> ids) async {
    _ensureReachable();
    for (final id in ids) {
      _delete(table, id);
    }
  }

  @override
  Future<SyncPullPage> pullChanges(String table, String? cursor) async {
    _ensureReachable();
    final since = int.tryParse(cursor ?? '') ?? 0;
    final records = <SyncRecord>[
      for (final row in (_rows[table] ?? const <String, _ServerRow>{}).values)
        if (row.sequence > since) row.record,
    ];
    final deleted = <String>{
      for (final entry
          in (_tombstones[table] ?? const <String, int>{}).entries)
        if (entry.value > since) entry.key,
    };
    return SyncPullPage(
      records: records,
      deletedIds: deleted,
      nextCursor: '$_sequence',
    );
  }

  @override
  Future<String> uploadPhoto(String localPath) async {
    _ensureReachable();
    final existing = uploadedPhotos[localPath];
    if (existing != null) {
      return existing;
    }
    final key = 'photos/${uploadedPhotos.length + 1}';
    uploadedPhotos[localPath] = key;
    return key;
  }

  void _store(SyncRecord record) {
    _sequence++;
    (_rows[record.table] ??= <String, _ServerRow>{})[record.id] = _ServerRow(
      record,
      _sequence,
    );
    _tombstones[record.table]?.remove(record.id);
  }

  void _delete(String table, String id) {
    _sequence++;
    _rows[table]?.remove(id);
    (_tombstones[table] ??= <String, int>{})[id] = _sequence;
  }

  void _ensureReachable() {
    if (!reachable) {
      throw StateError('Servidor no disponible');
    }
  }
}

class _ServerRow {
  _ServerRow(this.record, this.sequence);

  final SyncRecord record;
  final int sequence;
}
