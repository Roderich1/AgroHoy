import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../../ocr/data/http_invoice_scanner_service.dart';
import '../../ocr/presentation/scan_runtime.dart';
import '../data/campaign_detail_retriever.dart';
import '../data/campaign_snapshot_builder.dart';
import '../domain/campaign_assistant_models.dart';

typedef CampaignAssistantAskFn =
    Future<CampaignAssistantAnswer> Function({
      required String question,
      required Map<String, Object?> snapshot,
      List<AssistantChatTurn> history,
    });

/// Deterministic one-shot builder for read-only campaign snapshots.
final campaignSnapshotBuilderProvider = Provider<CampaignSnapshotBuilder>((
  ref,
) {
  return CampaignSnapshotBuilder(ref.watch(appDatabaseProvider));
});

/// Deterministic one-shot detail retriever for the 2-layer Campaign Copilot.
final campaignDetailRetrieverProvider = Provider<CampaignDetailRetriever>((
  ref,
) {
  return CampaignDetailRetriever(ref.watch(appDatabaseProvider));
});

/// Optional read-only copilot transport powered by the configured OCR/Gemini
/// gateway. Returns `null` when no server session is connected.
final campaignAssistantAskProvider = Provider<CampaignAssistantAskFn?>((ref) {
  final origin = ref.watch(scanOriginProvider);
  final token = ref.watch(scanSessionProvider);
  if (origin == null || token == null) return null;
  final injectedClient = ref.watch(scanHttpClientProvider);
  return ({
    required String question,
    required Map<String, Object?> snapshot,
    List<AssistantChatTurn> history = const <AssistantChatTurn>[],
  }) async {
    final scanner = HttpInvoiceScannerService(
      baseUri: origin,
      client: injectedClient,
      sessionToken: () async => token,
    );
    try {
      return await scanner.askAssistant(
        question: question,
        snapshot: snapshot,
        history: history,
      );
    } finally {
      scanner.close();
    }
  };
});
