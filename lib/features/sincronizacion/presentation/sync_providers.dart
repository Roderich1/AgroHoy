import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/sync_engine.dart';
import '../domain/remote_sync_gateway.dart';
import '../domain/sync_models.dart';

final remoteSyncGatewayProvider = Provider<RemoteSyncGateway>((ref) {
  return const OfflineRemoteSyncGateway();
});

final syncEngineProvider = Provider<SyncEngine>((ref) {
  return SyncEngine(
    ref.watch(appDatabaseProvider),
    ref.watch(remoteSyncGatewayProvider),
  );
});

final syncPendingCountProvider = StreamProvider<int>((ref) {
  return ref.watch(syncEngineProvider).watchPendingChangeCount();
});

@immutable
class SyncUiState {
  const SyncUiState({
    this.isSyncing = false,
    this.isOnline = false,
    this.lastReport,
  });

  final bool isSyncing;
  final bool isOnline;
  final SyncReport? lastReport;

  SyncUiState copyWith({
    bool? isSyncing,
    bool? isOnline,
    SyncReport? lastReport,
  }) {
    return SyncUiState(
      isSyncing: isSyncing ?? this.isSyncing,
      isOnline: isOnline ?? this.isOnline,
      lastReport: lastReport ?? this.lastReport,
    );
  }
}

class SyncController extends Notifier<SyncUiState> {
  @override
  SyncUiState build() {
    return const SyncUiState();
  }

  Future<SyncReport> syncNow() async {
    if (state.isSyncing) {
      return const SyncReport(outcome: SyncOutcome.alreadyRunning);
    }
    state = state.copyWith(isSyncing: true);
    try {
      final report = await ref.read(syncEngineProvider).sync();
      final online = report.outcome != SyncOutcome.offline;
      state = state.copyWith(
        isSyncing: false,
        isOnline: online,
        lastReport: report,
      );
      return report;
    } catch (error) {
      final fallback = SyncReport(
        outcome: SyncOutcome.partialFailure,
        errorMessage: error.toString(),
      );
      state = state.copyWith(isSyncing: false, lastReport: fallback);
      return fallback;
    }
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncUiState>(
  SyncController.new,
);

final syncStatusSnapshotProvider = Provider<SyncStatusSnapshot>((ref) {
  final pending = ref.watch(syncPendingCountProvider).value ?? 0;
  final ui = ref.watch(syncControllerProvider);

  final SyncIndicatorState indicator;
  if (ui.isSyncing) {
    indicator = SyncIndicatorState.syncing;
  } else if (ui.lastReport?.outcome == SyncOutcome.partialFailure) {
    indicator = SyncIndicatorState.error;
  } else if (!ui.isOnline) {
    indicator = SyncIndicatorState.offline;
  } else if (pending > 0) {
    indicator = SyncIndicatorState.pending;
  } else {
    indicator = SyncIndicatorState.synced;
  }

  return SyncStatusSnapshot(
    state: indicator,
    pendingChanges: pending,
    lastReport: ui.lastReport,
  );
});
