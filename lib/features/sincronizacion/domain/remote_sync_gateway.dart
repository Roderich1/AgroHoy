import 'sync_models.dart';

/// Server boundary for offline-first synchronization.
///
/// Implementations (e.g. PostgreSQL/Supabase) must treat every upsert and
/// delete as idempotent by UUID so client retries never duplicate rows or
/// Kardex movements. Credentials come from the authenticated session at
/// runtime, never from constants compiled into the APK.
abstract class RemoteSyncGateway {
  /// Cheap reachability probe; `false` degrades cleanly to offline mode.
  Future<bool> isReachable();

  Future<SyncPushResult> pushUpserts(String table, List<SyncRecord> records);

  Future<void> pushDeletes(String table, Set<String> ids);

  Future<SyncPullPage> pullChanges(String table, String? cursor);

  /// Uploads a local receipt photo to object storage and returns its key.
  /// The local file is kept as cache.
  Future<String> uploadPhoto(String localPath);
}

/// Default gateway while no server is configured: always offline.
class OfflineRemoteSyncGateway implements RemoteSyncGateway {
  const OfflineRemoteSyncGateway();

  static const String _message =
      'Sincronización cloud no configurada en este dispositivo.';

  @override
  Future<bool> isReachable() async => false;

  @override
  Future<SyncPushResult> pushUpserts(String table, List<SyncRecord> records) =>
      Future<SyncPushResult>.error(StateError(_message));

  @override
  Future<void> pushDeletes(String table, Set<String> ids) =>
      Future<void>.error(StateError(_message));

  @override
  Future<SyncPullPage> pullChanges(String table, String? cursor) =>
      Future<SyncPullPage>.error(StateError(_message));

  @override
  Future<String> uploadPhoto(String localPath) =>
      Future<String>.error(StateError(_message));
}
