import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';

/// Document kind supported by [InvoiceScannerService].
enum InvoiceScanDocumentKind { purchaseNote, saleLiquidation }

/// One line extracted by OCR before human review.
@immutable
class ScannedInvoiceLine {
  const ScannedInvoiceLine({
    required this.rawProductName,
    this.quantityScale4,
    this.unitPriceScale4,
    this.confidence,
  });

  final String rawProductName;
  final int? quantityScale4;
  final int? unitPriceScale4;
  final double? confidence;
}

/// Pre-filled draft returned by [InvoiceScannerService] for human review.
///
/// When [isOfflineFallback] is `true`, no network call succeeded and the UI
/// must degrade cleanly to manual entry with the photo already attached.
@immutable
class ScannedInvoiceDraft {
  const ScannedInvoiceDraft({
    required this.kind,
    this.supplierOrBuyerName,
    this.documentNumber,
    this.isoDate,
    this.currency = 'BOB',
    this.exchangeRateScale4,
    this.declaredTotalCents,
    this.discountCents,
    this.lines = const <ScannedInvoiceLine>[],
    this.isOfflineFallback = false,
    this.notice,
  });

  final InvoiceScanDocumentKind kind;
  final String? supplierOrBuyerName;
  final String? documentNumber;
  final String? isoDate;
  final String currency;
  final int? exchangeRateScale4;
  final int? declaredTotalCents;
  final int? discountCents;
  final List<ScannedInvoiceLine> lines;
  final bool isOfflineFallback;
  final String? notice;
}

/// Candidate canonical product suggested by [ProductAliasMatcher].
@immutable
class ProductMatchCandidate {
  const ProductMatchCandidate({
    required this.product,
    required this.matchedText,
    required this.isAlias,
    required this.score,
  });

  final Producto product;
  final String matchedText;
  final bool isAlias;

  /// Similarity score in `0..100`.
  final int score;
}
