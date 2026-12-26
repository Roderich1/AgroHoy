import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../domain/sync_models.dart';
import 'cloud_sync_runtime.dart';
import 'sync_providers.dart';

final class _ResolvedSyncStatus {
  const _ResolvedSyncStatus({
    required this.state,
    required this.label,
    required this.hasCloudSession,
    required this.conflicts,
  });

  final SyncIndicatorState state;
  final String label;
  final bool hasCloudSession;
  final List<SyncConflict> conflicts;

  bool get isAlert => state == SyncIndicatorState.error || conflicts.isNotEmpty;
}

_ResolvedSyncStatus _resolveSyncStatus(WidgetRef ref) {
  final runtime = ref.watch(cloudSyncRuntimeProvider);
  final hasCloudSession = runtime.isConfigured;
  final legacySnapshot = ref.watch(syncStatusSnapshotProvider);
  final scopedPending = ref.watch(scopedPendingCountProvider).value ?? 0;

  final SyncIndicatorState state;
  final String label;
  if (hasCloudSession) {
    if (runtime.isSyncing) {
      state = SyncIndicatorState.syncing;
      label = 'Sincronizando…';
    } else if (runtime.lastError != null ||
        runtime.lastReport?.outcome == SyncOutcome.partialFailure) {
      state = SyncIndicatorState.error;
      label = 'Error de sincronización';
    } else if (!runtime.hasBoundCampaign) {
      state = SyncIndicatorState.offline;
      label = 'Conectado · Sin campaña vinculada';
    } else if (scopedPending > 0) {
      state = SyncIndicatorState.pending;
      label = 'Conectado · $scopedPending pendientes';
    } else {
      state = SyncIndicatorState.synced;
      label = 'Sincronizado';
    }
  } else {
    state = legacySnapshot.state;
    label = legacySnapshot.label;
  }

  final conflicts =
      (hasCloudSession ? runtime.lastReport : legacySnapshot.lastReport)
          ?.conflicts ??
      const <SyncConflict>[];

  return _ResolvedSyncStatus(
    state: state,
    label: label,
    hasCloudSession: hasCloudSession,
    conflicts: conflicts,
  );
}

IconData _iconForSyncState(SyncIndicatorState state) => switch (state) {
  SyncIndicatorState.syncing => Icons.sync,
  SyncIndicatorState.offline => Icons.cloud_off_outlined,
  SyncIndicatorState.pending => Icons.cloud_upload_outlined,
  SyncIndicatorState.error => Icons.sync_problem_outlined,
  SyncIndicatorState.synced => Icons.cloud_done_outlined,
};

/// Compact cloud-sync button for `AppBar.actions` (48×48 touch target) with a
/// subtle dot indicator when there are pending items or sync errors.
class SyncStatusActionButton extends ConsumerWidget {
  const SyncStatusActionButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _resolveSyncStatus(ref);
    final semantic = context.semanticColors;
    final colorScheme = Theme.of(context).colorScheme;

    final Color iconColor = switch (status.state) {
      SyncIndicatorState.error => semantic.dangerFg,
      SyncIndicatorState.syncing => colorScheme.primary,
      SyncIndicatorState.synced => semantic.successFg,
      SyncIndicatorState.pending ||
      SyncIndicatorState.offline => colorScheme.onSurfaceVariant,
    };

    final Color? dotColor = status.isAlert
        ? semantic.dangerFg
        : status.state == SyncIndicatorState.pending
        ? semantic.warningFg
        : null;

    return IconButton(
      key: const ValueKey<String>('sync-status-action'),
      tooltip: status.label,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      onPressed: () => GoRouter.maybeOf(context)?.push('/inicio/sincronizacion'),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(_iconForSyncState(status.state), color: iconColor),
          if (dotColor != null)
            Positioned(
              top: -2,
              right: -2,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: colorScheme.surfaceContainerLowest,
                    width: 1.2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Top status bar showing offline/pending/synced state and allowing manual sync
/// trigger or navigation to cloud sync diagnostics.
///
/// When [onlyAlerts] is `true`, the banner collapses to zero height unless
/// there is a sync error or active conflict.
class SyncStatusBanner extends ConsumerWidget {
  const SyncStatusBanner({super.key, this.onlyAlerts = false});

  final bool onlyAlerts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = _resolveSyncStatus(ref);
    if (onlyAlerts && !status.isAlert) {
      return const SizedBox.shrink();
    }

    final state = status.state;
    final label = status.label;
    final hasCloudSession = status.hasCloudSession;
    final conflicts = status.conflicts;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    final Color bg;
    final Color fg;
    final IconData icon = _iconForSyncState(state);

    switch (state) {
      case SyncIndicatorState.syncing:
        bg = colorScheme.primaryContainer;
        fg = colorScheme.onPrimaryContainer;
      case SyncIndicatorState.offline:
        bg = semantic.neutralBg;
        fg = semantic.neutralFg;
      case SyncIndicatorState.pending:
        bg = semantic.warningBg;
        fg = semantic.warningFg;
      case SyncIndicatorState.error:
        bg = semantic.dangerBg;
        fg = semantic.dangerFg;
      case SyncIndicatorState.synced:
        bg = semantic.successBg;
        fg = semantic.successFg;
    }

    return Material(
      color: bg,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () =>
                    GoRouter.maybeOf(context)?.push('/inicio/sincronizacion'),
                borderRadius: BorderRadius.circular(8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 40),
                  child: Row(
                    children: [
                      Icon(icon, size: 16, color: fg),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: fg,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (conflicts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: fg,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () {
                    final router = GoRouter.maybeOf(context);
                    if (router != null) {
                      router.push('/inicio/sincronizacion');
                    } else {
                      _showConflictsDialog(context, conflicts);
                    }
                  },
                  child: Text('${conflicts.length} aviso(s)'),
                ),
              ),
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: fg,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 48),
              ),
              onPressed: state == SyncIndicatorState.syncing
                  ? null
                  : () {
                      if (hasCloudSession) {
                        ref.read(cloudSyncRuntimeProvider.notifier).syncNow();
                      } else {
                        ref.read(syncControllerProvider.notifier).syncNow();
                      }
                    },
              icon: const Icon(Icons.refresh, size: 15),
              label: const Text('Sincronizar'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showConflictsDialog(
    BuildContext context,
    List<SyncConflict> conflicts,
  ) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Conflictos resueltos en sincronización'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: conflicts.length,
            separatorBuilder: (_, _) => const Divider(height: 12),
            itemBuilder: (_, index) {
              final c = conflicts[index];
              return Text(
                '${c.kind.name} · ${c.table} (${c.recordId})'
                '${c.detail == null ? '' : '\n${c.detail}'}',
                style: Theme.of(context).textTheme.bodySmall,
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }
}
