import 'dart:typed_data';

/// Revision-based cloud transport. Local projection and merge policy are not
/// part of this port; a scope-bound repository decides when to advance a cursor.
abstract interface class CloudSyncGateway {
  CloudSyncScope get scope;

  Future<CloudSyncPage> pull({required BigInt after, int limit = 100});

  Future<CloudSyncPushResult> push(CloudSyncMutation mutation);

  /// Returns an opaque, scope-relative object key, never a URL or local path.
  Future<String> uploadReceipt(Uint8List bytes, {required String contentType});

  Future<Uint8List> downloadReceipt(String key);
}

final class CloudSyncScope {
  const CloudSyncScope({
    required this.organizationId,
    required this.campaignId,
  });

  final String organizationId;
  final String campaignId;

  @override
  bool operator ==(Object other) =>
      other is CloudSyncScope &&
      other.organizationId == organizationId &&
      other.campaignId == campaignId;

  @override
  int get hashCode => Object.hash(organizationId, campaignId);
}

final class CloudSyncMutation {
  const CloudSyncMutation({
    required this.mutationId,
    required this.table,
    required this.id,
    this.baseRevision,
    this.deleted = false,
    this.payload,
  });

  /// Keep this UUID stable across retries of the same logical mutation.
  final String mutationId;
  final String table;
  final String id;

  /// Null for inserts. For updates/deletes, the last server revision observed.
  final BigInt? baseRevision;
  final bool deleted;
  final Map<String, Object?>? payload;
}

final class CloudSyncChange {
  CloudSyncChange({
    required this.table,
    required this.id,
    required this.revision,
    required this.deleted,
    required Map<String, Object?>? payload,
  }) : payload = payload == null ? null : Map.unmodifiable(payload);

  final String table;
  final String id;
  final BigInt revision;
  final bool deleted;
  final Map<String, Object?>? payload;
}

final class CloudSyncPage {
  CloudSyncPage({
    required Iterable<CloudSyncChange> changes,
    required this.cursor,
    required this.hasMore,
  }) : changes = List.unmodifiable(changes);

  final List<CloudSyncChange> changes;
  final BigInt cursor;
  final bool hasMore;
}

enum CloudSyncPushStatus { applied, conflict }

final class CloudSyncPushResult {
  const CloudSyncPushResult({required this.status, required this.change});

  final CloudSyncPushStatus status;
  final CloudSyncChange? change;
}

enum CloudSyncFailure {
  invalidRequest,
  unauthenticated,
  forbidden,
  unavailable,
  timeout,
  rejected,
  protocol,
  tooLarge,
  integrity,
}

/// Errors crossing this boundary intentionally contain no request or provider
/// details: neither bearer tokens nor receipt paths belong in diagnostics.
final class CloudSyncException implements Exception {
  const CloudSyncException(this.failure);

  final CloudSyncFailure failure;

  @override
  String toString() => 'CloudSyncException(${failure.name})';
}
