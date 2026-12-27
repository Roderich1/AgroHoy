import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../apuntes/data/voice_note_queue_store.dart';
import '../../apuntes/presentation/field_notes_providers.dart';
import '../../apuntes/presentation/voice_note_runtime.dart';
import '../../caja_comun/presentation/cash_ledger_providers.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/presentation/compras_providers.dart';
import '../../inventario/presentation/bodega_providers.dart';
import '../../ocr/data/scan_queue_repository.dart';
import '../../ocr/presentation/scan_runtime.dart';

final _widgetReviewScanCountProvider = StreamProvider.autoDispose
    .family<int, String>((ref, campaignId) {
      return ref
          .watch(scanQueueProvider)
          .watchJobs(campaignId)
          .map(
            (jobs) =>
                jobs.where((j) => j.state == ScanJobStates.review).length,
          );
    });

List<Campana> _sortWidgetCampaigns(List<Campana> campaigns) {
  final sorted = campaigns.toList(growable: true);
  int priority(String estado) => switch (estado) {
    CampanaEstados.activa => 0,
    CampanaEstados.planificada => 1,
    CampanaEstados.cerrada => 2,
    _ => 3,
  };
  sorted.sort((a, b) {
    final prioCmp = priority(a.estado).compareTo(priority(b.estado));
    if (prioCmp != 0) return prioCmp;
    final dateCmp = b.fechaInicio.compareTo(a.fechaInicio);
    if (dateCmp != 0) return dateCmp;
    final createdCmp = b.createdAt.compareTo(a.createdAt);
    if (createdCmp != 0) return createdCmp;
    return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
  });
  return List<Campana>.unmodifiable(sorted);
}

String _formatUpdatedLabel(DateTime now) {
  final hh = now.hour.toString().padLeft(2, '0');
  final mm = now.minute.toString().padLeft(2, '0');
  return 'Act. $hh:$mm';
}

/// Keeps the native Android 4x2 home widget synchronized with the active
/// campaign's live cash balance and pending inbox count, deduplicating
/// unchanged payloads so redundant redraws are avoided.
final homeWidgetSyncProvider =
    NotifierProvider<HomeWidgetSyncNotifier, HomeWidgetSnapshot?>(
      HomeWidgetSyncNotifier.new,
    );

final class HomeWidgetSyncNotifier extends Notifier<HomeWidgetSnapshot?> {
  HomeWidgetSnapshot? _lastSent;

  void _emitIfChanged(FieldPlatformBridge bridge, HomeWidgetSnapshot next) {
    if (_lastSent != null && _lastSent!.sameContentAs(next)) {
      return;
    }
    _lastSent = next;
    unawaited(bridge.updateHomeWidget(next));
  }

  @override
  HomeWidgetSnapshot? build() {
    final bridge = ref.watch(fieldPlatformBridgeProvider);
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    if (campanasAsync.isLoading && !campanasAsync.hasValue) {
      return _lastSent;
    }

    final ordered = _sortWidgetCampaigns(
      campanasAsync.value ?? const <Campana>[],
    );
    final selectedCampaign = resolveSelectedCampaign(
      ordered,
      ref.watch(selectedCampaignIdProvider),
    );
    final nowLabel = _formatUpdatedLabel(DateTime.now());

    if (selectedCampaign == null) {
      final snapshot = HomeWidgetSnapshot(
        campaignName: 'Sin campaña activa',
        cashText: 'Bs 0.00',
        pendingSummary: 'Abre AgroHoy para empezar',
        updatedLabel: nowLabel,
      );
      _emitIfChanged(bridge, snapshot);
      return snapshot;
    }

    final cashAsync = ref.watch(cashLedgerSnapshotProvider(selectedCampaign.id));
    if (!cashAsync.hasValue) {
      return _lastSent;
    }

    final notesCount =
        ref.watch(pendingFieldNotesProvider(selectedCampaign.id)).value?.length ??
        0;
    final shortagesCount =
        ref.watch(pendingShortagesProvider(selectedCampaign.id)).value?.length ??
        0;
    final pickupCount =
        ref.watch(pendingPickupStreamProvider(selectedCampaign.id)).value?.length ??
        0;
    final reviewScansCount =
        ref.watch(_widgetReviewScanCountProvider(selectedCampaign.id)).value ??
        0;
    final voicePendingCount = ref
        .watch(voiceNoteQueueProvider)
        .where(
          (item) =>
              item.campaignId == selectedCampaign.id &&
              (item.state == QueuedVoiceNoteState.ready ||
                  item.state == QueuedVoiceNoteState.pending ||
                  item.state == QueuedVoiceNoteState.error),
        )
        .length;

    final totalPending =
        notesCount +
        shortagesCount +
        pickupCount +
        reviewScansCount +
        voicePendingCount;
    final cashCents = cashAsync.value!.closingCents;
    final pendingSummary = totalPending == 0
        ? 'Todo al día'
        : (totalPending == 1
              ? '1 pendiente por resolver'
              : '$totalPending pendientes por resolver');

    final snapshot = HomeWidgetSnapshot(
      campaignName: selectedCampaign.nombre,
      cashText: 'Bs ${ScaledDecimal.format(cashCents, scale: 2)}',
      pendingSummary: pendingSummary,
      updatedLabel: nowLabel,
    );
    _emitIfChanged(bridge, snapshot);
    return snapshot;
  }
}
