import '../../../core/utils/scaled_decimal.dart';

/// Structured untrusted suggestion returned by `POST /v1/voice/extract`.
final class VoiceExtraction {
  const VoiceExtraction({
    required this.transcript,
    required this.summary,
    required this.suggestedIntent,
    this.date,
    this.amount,
    this.currency,
    this.party,
    this.plotHint,
    this.productHint,
    this.quantityHint,
    this.uncertain = const <String>[],
  });

  static const Set<String> intents = <String>{
    'field_note',
    'operating_cost',
    'cash_movement',
    'application',
    'purchase',
  };

  final String transcript;
  final String summary;
  final String suggestedIntent;
  final String? date;
  final String? amount;
  final String? currency;
  final String? party;
  final String? plotHint;
  final String? productHint;
  final String? quantityHint;
  final List<String> uncertain;

  factory VoiceExtraction.fromJson(Map<String, Object?> json) {
    final transcript = json['transcript'];
    final summary = json['summary'];
    final suggestedIntent = json['suggestedIntent'];
    if (transcript is! String ||
        summary is! String ||
        suggestedIntent is! String ||
        !intents.contains(suggestedIntent)) {
      throw const FormatException('Invalid voice extraction payload.');
    }
    String? optStr(String key) {
      final value = json[key];
      if (value == null) return null;
      if (value is! String) {
        throw FormatException('Invalid voice field: $key.');
      }
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }

    final rawUncertain = json['uncertain'];
    final uncertain = <String>[];
    if (rawUncertain is List) {
      for (final item in rawUncertain) {
        if (item is String && item.trim().isNotEmpty) {
          uncertain.add(item.trim());
        }
      }
    } else if (rawUncertain != null) {
      throw const FormatException('Invalid uncertain list.');
    }

    return VoiceExtraction(
      transcript: transcript,
      summary: summary,
      suggestedIntent: suggestedIntent,
      date: optStr('date'),
      amount: optStr('amount'),
      currency: optStr('currency'),
      party: optStr('party'),
      plotHint: optStr('plotHint'),
      productHint: optStr('productHint'),
      quantityHint: optStr('quantityHint'),
      uncertain: List<String>.unmodifiable(uncertain),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'transcript': transcript,
    'summary': summary,
    'suggestedIntent': suggestedIntent,
    'date': date,
    'amount': amount,
    'currency': currency,
    'party': party,
    'plotHint': plotHint,
    'productHint': productHint,
    'quantityHint': quantityHint,
    'uncertain': uncertain,
  };

  /// Exact integer cents in BOB when `amount` is present and currency is `BOB`
  /// (or omitted). Returns `null` for USD or unparseable values (never `double`).
  int? get amountCentsBob {
    final raw = amount?.trim();
    if (raw == null || raw.isEmpty) return null;
    if (currency != null && currency != 'BOB') return null;
    return ScaledDecimal.tryParse(
      raw,
      scale: ScaledDecimal.centsScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
  }

  /// Human-friendly Spanish label for [suggestedIntent].
  String get intentLabel => switch (suggestedIntent) {
    'operating_cost' => 'Costo operativo',
    'cash_movement' => 'Movimiento de caja',
    'application' => 'Fumigada',
    'purchase' => 'Nota de compra',
    _ => 'Apunte rápido',
  };
}
