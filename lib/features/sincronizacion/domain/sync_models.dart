import 'package:flutter/foundation.dart';

/// One row snapshot exchanged with the remote server.
///
/// [payload] contains every non-generated column except `sync_status`,
/// using only SQLite STRICT-compatible values (`int`, `String`, `null`).
@immutable
class SyncRecord {
  const SyncRecord({
    required this.table,
    required this.id,
    required this.updatedAt,
    required this.payload,
  });

  final String table;
  final String id;

  /// `updated_at` in UTC microseconds (last-writer-wins comparison key).
  final int updatedAt;
  final Map<String, Object?> payload;
}

/// Result of pushing a batch of upserts for one table.
@immutable
class SyncPushResult {
  const SyncPushResult({
    required this.acceptedIds,
    this.rejectedIds = const <String>{},
  });

  /// Rows stored by the server (idempotent by UUID).
  final Set<String> acceptedIds;

  /// Rows the server refused because it holds a newer version; the next pull
  /// brings the newer version back (last-writer-wins).
  final Set<String> rejectedIds;
}

/// One page of remote changes for a table since a cursor.
@immutable
class SyncPullPage {
  const SyncPullPage({
    required this.records,
    required this.deletedIds,
    required this.nextCursor,
  });

  final List<SyncRecord> records;
  final Set<String> deletedIds;

  /// Opaque server cursor to persist and send on the next pull.
  final String nextCursor;
}

/// Kind of conflict resolution applied while merging pulled changes.
enum SyncConflictKind {
  /// Remote row was newer than an unsynced local edit; remote version applied.
  remoteWins,

  /// Local unsynced edit was newer; kept and re-queued for push.
  localWins,

  /// `lotes_stock.cantidad_disponible` recalculated from the Kardex ledger.
  ledgerRecalculated,

  /// Ledger implies more consumption than the lot holds (concurrent use on
  /// several devices); the lot was clamped to zero and needs human review.
  oversoldLot,

  /// A remote delete could not be applied because local rows still depend on
  /// the record (foreign key restriction).
  deleteBlocked,
}

@immutable
class SyncConflict {
  const SyncConflict({
    required this.kind,
    required this.table,
    required this.recordId,
    this.detail,
  });

  final SyncConflictKind kind;
  final String table;
  final String recordId;
  final String? detail;
}

/// Overall outcome of one sync attempt.
enum SyncOutcome { offline, success, partialFailure, alreadyRunning }

@immutable
class SyncReport {
  const SyncReport({
    required this.outcome,
    this.pushedUpserts = 0,
    this.pushedDeletes = 0,
    this.pulledUpserts = 0,
    this.pulledDeletes = 0,
    this.uploadedPhotos = 0,
    this.conflicts = const <SyncConflict>[],
    this.errorMessage,
    this.finishedAtMicros,
  });

  final SyncOutcome outcome;
  final int pushedUpserts;
  final int pushedDeletes;
  final int pulledUpserts;
  final int pulledDeletes;
  final int uploadedPhotos;
  final List<SyncConflict> conflicts;
  final String? errorMessage;
  final int? finishedAtMicros;

  bool get isSuccess => outcome == SyncOutcome.success;

  Iterable<SyncConflict> conflictsOf(SyncConflictKind kind) =>
      conflicts.where((c) => c.kind == kind);
}

/// Connectivity/queue state shown in the top status bar.
enum SyncIndicatorState { offline, pending, synced, error, syncing }

@immutable
class SyncStatusSnapshot {
  const SyncStatusSnapshot({
    required this.state,
    required this.pendingChanges,
    this.lastReport,
  });

  final SyncIndicatorState state;
  final int pendingChanges;
  final SyncReport? lastReport;

  /// Short human label (Spanish UI copy, matching the rest of the app).
  String get label {
    final changes = pendingChanges == 1
        ? '1 cambio pendiente'
        : '$pendingChanges cambios pendientes';
    switch (state) {
      case SyncIndicatorState.syncing:
        return 'Sincronizando…';
      case SyncIndicatorState.offline:
        return pendingChanges == 0
            ? 'Sin conexión'
            : 'Sin conexión · $changes';
      case SyncIndicatorState.error:
        return 'Error de sincronización · $changes';
      case SyncIndicatorState.pending:
        return changes;
      case SyncIndicatorState.synced:
        return 'Sincronizado';
    }
  }
}
