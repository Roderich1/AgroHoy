import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../ocr/data/http_invoice_scanner_service.dart';
import '../../ocr/presentation/scan_runtime.dart';
import '../data/voice_note_queue_store.dart';
import '../domain/voice_extraction.dart';

typedef VoiceExtractorFn =
    Future<VoiceExtraction> Function({
      required Uint8List audioBytes,
      String mimeType,
      String? referenceDate,
      ScanExtractionHints? hints,
    });

/// Gathers campaign-scoped products, aliases, suppliers, and producers/plots
/// as bounded hints for Gemini voice transcription.
Future<ScanExtractionHints?> buildCampaignVoiceHints(
  AppDatabase db, {
  required String campaignId,
}) async {
  final purchaseHints = await buildCampaignOcrHints(
    db,
    campaignId: campaignId,
    kind: 'purchase',
  );
  final grainHints = await buildCampaignOcrHints(
    db,
    campaignId: campaignId,
    kind: 'grain',
  );
  final combined = ScanExtractionHints(
    products: purchaseHints?.products ?? const <String>[],
    suppliers: purchaseHints?.suppliers ?? const <String>[],
    producers: grainHints?.producers ?? const <String>[],
  );
  return combined.isEmpty ? null : combined;
}

final voiceNoteQueueStoreProvider = Provider<VoiceNoteQueueStore>((ref) {
  return VoiceNoteQueueStore(
    supportDirectoryProvider: ref.watch(voiceNotesSupportDirProvider),
  );
});

/// Reactive notifier holding the local offline voice-note queue snapshot.
final voiceNoteQueueProvider =
    NotifierProvider<VoiceNoteQueueNotifier, List<QueuedVoiceNote>>(
      VoiceNoteQueueNotifier.new,
    );

final class VoiceNoteQueueNotifier extends Notifier<List<QueuedVoiceNote>> {
  bool _mutatedBeforeHydrate = false;

  @override
  List<QueuedVoiceNote> build() {
    unawaited(_hydrate());
    return const <QueuedVoiceNote>[];
  }

  Future<void> _hydrate() async {
    try {
      final loaded = await ref.read(voiceNoteQueueStoreProvider).list();
      if (!ref.mounted || _mutatedBeforeHydrate) return;
      state = loaded;
    } catch (_) {
      // Keep empty list when private storage is unavailable.
    }
  }

  Future<void> reload() async {
    try {
      final loaded = await ref.read(voiceNoteQueueStoreProvider).list();
      if (ref.mounted) {
        state = loaded;
      }
    } catch (_) {
      // Ignore transient read errors.
    }
  }

  Future<QueuedVoiceNote> enqueue({
    required String campaignId,
    required String sourceAudioPath,
    required int durationMs,
  }) async {
    _mutatedBeforeHydrate = true;
    final store = ref.read(voiceNoteQueueStoreProvider);
    final item = await store.enqueue(
      campaignId: campaignId,
      sourceAudioPath: sourceAudioPath,
      durationMs: durationMs,
    );
    await reload();
    return item;
  }

  Future<void> markProcessing(String id) async {
    _mutatedBeforeHydrate = true;
    await ref.read(voiceNoteQueueStoreProvider).markProcessing(id);
    await reload();
  }

  Future<void> markReady(String id, VoiceExtraction extraction) async {
    _mutatedBeforeHydrate = true;
    await ref.read(voiceNoteQueueStoreProvider).markReady(id, extraction);
    await reload();
  }

  Future<void> markPending(String id) async {
    _mutatedBeforeHydrate = true;
    await ref.read(voiceNoteQueueStoreProvider).markPending(id);
    await reload();
  }

  Future<void> markError(String id, String code) async {
    _mutatedBeforeHydrate = true;
    await ref.read(voiceNoteQueueStoreProvider).markError(id, code);
    await reload();
  }

  Future<void> retry(String id) async {
    _mutatedBeforeHydrate = true;
    await ref.read(voiceNoteQueueStoreProvider).retry(id);
    await reload();
  }

  Future<void> remove(String id) async {
    _mutatedBeforeHydrate = true;
    await ref.read(voiceNoteQueueStoreProvider).remove(id);
    await reload();
  }
}

/// Optional voice extractor powered by the configured OCR/Gemini gateway.
/// Returns `null` when offline / disconnected so voice clips queue locally.
final voiceExtractorProvider = Provider<VoiceExtractorFn?>((ref) {
  final origin = ref.watch(scanOriginProvider);
  final token = ref.watch(scanSessionProvider);
  if (origin == null || token == null) return null;
  final injectedClient = ref.watch(scanHttpClientProvider);
  return ({
    required Uint8List audioBytes,
    String mimeType = 'audio/mp4',
    String? referenceDate,
    ScanExtractionHints? hints,
  }) async {
    final scanner = HttpInvoiceScannerService(
      baseUri: origin,
      client: injectedClient,
      sessionToken: () async => token,
    );
    try {
      return await scanner.extractVoice(
        audioBytes: audioBytes,
        mimeType: mimeType,
        referenceDate: referenceDate,
        hints: hints,
      );
    } finally {
      scanner.close();
    }
  };
});

/// Background coordinator draining pending voice notes when signal returns or
/// when the app resumes foreground.
final class VoiceNoteDrainController {
  VoiceNoteDrainController(this._ref);

  final Ref _ref;
  bool _running = false;
  bool _disposed = false;

  void dispose() {
    _disposed = true;
  }

  Future<void> drain() async {
    if (_running || _disposed) return;
    final extractor = _ref.read(voiceExtractorProvider);
    if (extractor == null) return;
    _running = true;
    try {
      final queueNotifier = _ref.read(voiceNoteQueueProvider.notifier);
      final store = _ref.read(voiceNoteQueueStoreProvider);
      final db = _ref.read(appDatabaseProvider);
      final items = await store.list();
      for (final item in items) {
        if (_disposed || item.state != QueuedVoiceNoteState.pending) continue;
        final file = File(item.audioPath);
        if (!file.existsSync()) {
          await queueNotifier.markError(item.id, 'audio_missing');
          continue;
        }
        await queueNotifier.markProcessing(item.id);
        try {
          final bytes = file.readAsBytesSync();
          ScanExtractionHints? hints;
          try {
            hints = await buildCampaignVoiceHints(
              db,
              campaignId: item.campaignId,
            );
          } catch (_) {
            hints = null;
          }
          final extraction = await extractor(
            audioBytes: bytes,
            mimeType: 'audio/mp4',
            referenceDate: FieldDateChips.formatIso(
              DateTime.fromMicrosecondsSinceEpoch(item.createdAtMicros),
            ),
            hints: hints,
          );
          if (!_disposed) {
            await queueNotifier.markReady(item.id, extraction);
            unawaited(
              _ref
                  .read(fieldPlatformBridgeProvider)
                  .showLocalNotification(
                    id: 2102,
                    title: 'Nota de voz transcrita',
                    body: 'Toca para revisar y confirmar el borrador.',
                    action: 'open_voice_inbox',
                  ),
            );
          }
        } on ScanTransportException catch (error) {
          if (_disposed) return;
          if (error.retryable) {
            await queueNotifier.markPending(item.id);
            return;
          }
          await queueNotifier.markError(item.id, error.code);
          if (error.code == 'unauthorized') {
            _ref.read(scanSessionProvider.notifier).end();
            return;
          }
        } catch (_) {
          if (!_disposed) {
            await queueNotifier.markError(item.id, 'invalid_extraction');
          }
        }
      }
    } finally {
      _running = false;
    }
  }
}

final voiceNoteRuntimeProvider = Provider<VoiceNoteDrainController?>((ref) {
  final extractor = ref.watch(voiceExtractorProvider);
  if (extractor == null) return null;
  final bridge = ref.watch(fieldPlatformBridgeProvider);
  final controller = VoiceNoteDrainController(ref);
  final networkSub = bridge.onNetworkAvailable.listen(
    (_) => unawaited(controller.drain()),
  );
  final lifecycle = AppLifecycleListener(
    onResume: () => unawaited(controller.drain()),
  );
  unawaited(controller.drain());
  ref.onDispose(() {
    controller.dispose();
    unawaited(networkSub.cancel());
    lifecycle.dispose();
  });
  return controller;
});
