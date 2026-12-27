import 'package:flutter/foundation.dart';

/// Allowed detail scopes for the 2-layer Campaign Copilot retrieval protocol.
/// Mirrors `assistantDetailScopes` in `server/ocr_proxy.mjs`.
abstract final class AssistantDetailScopes {
  static const String purchasesFull = 'purchases_full';
  static const String applicationsFull = 'applications_full';
  static const String seedTreatments = 'seed_treatments';
  static const String grainSalesFull = 'grain_sales_full';
  static const String cashLedgerFull = 'cash_ledger_full';
  static const String operatingCostsFull = 'operating_costs_full';
  static const String warehouseKardex = 'warehouse_kardex';
  static const String thirdPartiesAndNotes = 'third_parties_and_notes';
  static const String otherCampaigns = 'other_campaigns';

  static const List<String> all = <String>[
    purchasesFull,
    applicationsFull,
    seedTreatments,
    grainSalesFull,
    cashLedgerFull,
    operatingCostsFull,
    warehouseKardex,
    thirdPartiesAndNotes,
    otherCampaigns,
  ];

  static String labelEs(String scope) => switch (scope) {
    purchasesFull => 'Compras',
    applicationsFull => 'Aplicaciones',
    seedTreatments => 'Semilla',
    grainSalesFull => 'Ventas',
    cashLedgerFull => 'Caja común',
    operatingCostsFull => 'Costos operativos',
    warehouseKardex => 'Bodega y Kardex',
    thirdPartiesAndNotes => 'Terceros y apuntes',
    otherCampaigns => 'Otras campañas',
    _ => scope,
  };
}

/// A single prior chat turn forwarded to `POST /v1/assistant/ask`.
@immutable
final class AssistantChatTurn {
  const AssistantChatTurn({required this.role, required this.text})
    : assert(role == 'user' || role == 'assistant');

  final String role;
  final String text;

  Map<String, Object?> toJson() => <String, Object?>{
    'role': role,
    'text': text,
  };
}

/// Structured read-only response returned by `POST /v1/assistant/ask`.
@immutable
final class CampaignAssistantAnswer {
  const CampaignAssistantAnswer({
    required this.answer,
    this.highlights = const <String>[],
    this.followUps = const <String>[],
    required this.dataSufficient,
    this.requestScopes = const <String>[],
  });

  final String answer;
  final List<String> highlights;
  final List<String> followUps;
  final bool dataSufficient;
  final List<String> requestScopes;

  factory CampaignAssistantAnswer.fromJson(Map<String, Object?> json) {
    final answer = json['answer'];
    final dataSufficient = json['dataSufficient'];
    final rawHighlights = json['highlights'];
    final rawFollowUps = json['followUps'];
    final rawRequestScopes = json['requestScopes'];
    if (answer is! String ||
        answer.trim().isEmpty ||
        dataSufficient is! bool ||
        rawHighlights is! List ||
        rawFollowUps is! List) {
      throw const FormatException('Invalid assistant response payload.');
    }
    List<String> parseList(List<Object?> raw) {
      final out = <String>[];
      for (final item in raw) {
        if (item is! String) {
          throw const FormatException('Invalid assistant list item.');
        }
        final trimmed = item.trim();
        if (trimmed.isNotEmpty) {
          out.add(trimmed);
        }
      }
      return List<String>.unmodifiable(out);
    }

    var parsedScopes = const <String>[];
    if (rawRequestScopes != null) {
      if (rawRequestScopes is! List) {
        throw const FormatException('Invalid assistant requestScopes.');
      }
      final unique = <String>[];
      final seen = <String>{};
      for (final item in rawRequestScopes) {
        if (item is! String) {
          throw const FormatException('Invalid assistant requestScope item.');
        }
        final trimmed = item.trim();
        if (AssistantDetailScopes.all.contains(trimmed) && seen.add(trimmed)) {
          unique.add(trimmed);
        }
      }
      parsedScopes = List<String>.unmodifiable(unique);
    }

    return CampaignAssistantAnswer(
      answer: answer.trim(),
      highlights: parseList(rawHighlights),
      followUps: parseList(rawFollowUps),
      dataSufficient: dataSufficient,
      requestScopes: parsedScopes,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'answer': answer,
    'highlights': highlights,
    'followUps': followUps,
    'dataSufficient': dataSufficient,
    if (requestScopes.isNotEmpty) 'requestScopes': requestScopes,
  };
}

/// Compact local summary of a campaign stage for offline display.
@immutable
final class CampaignStageProgressSummary {
  const CampaignStageProgressSummary({
    required this.order,
    required this.name,
    required this.appliedCount,
    required this.totalPlots,
  });

  final int order;
  final String name;
  final int appliedCount;
  final int totalPlots;
}

/// Exact pre-computed campaign snapshot built locally using integer/BigInt
/// `ScaledDecimal` arithmetic. Works both for offline summary display and as
/// read-only bounded context for Gemini (`POST /v1/assistant/ask`).
@immutable
final class CampaignSnapshotSummary {
  const CampaignSnapshotSummary({
    required this.campaignName,
    required this.campaignStatus,
    required this.generatedAt,
    required this.totalHectaresText,
    required this.cashBalanceText,
    required this.totalReceivableText,
    required this.warehouseValueText,
    required this.warehouseProductCount,
    required this.pendingNotesCount,
    required this.pendingPickupCount,
    required this.pendingScansCount,
    required this.pendingShortageCount,
    required this.stagesSummary,
    required this.payload,
    this.otherCampaignsCount = 0,
  });

  final String campaignName;
  final String campaignStatus;
  final String generatedAt;
  final String totalHectaresText;
  final String cashBalanceText;
  final String totalReceivableText;
  final String warehouseValueText;
  final int warehouseProductCount;
  final int pendingNotesCount;
  final int pendingPickupCount;
  final int pendingScansCount;
  final int pendingShortageCount;
  final List<CampaignStageProgressSummary> stagesSummary;
  final Map<String, Object?> payload;
  final int otherCampaignsCount;

  int get totalPendingCount =>
      pendingNotesCount +
      pendingPickupCount +
      pendingScansCount +
      pendingShortageCount;

  Map<String, Object?> toBoundedJson() => payload;
}
