import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import 'invoice_discrepancy.dart';

/// Allowed purchase invoice currencies matching `notas_compra.moneda`.
abstract final class PurchaseCurrencies {
  static const String bob = 'BOB';
  static const String usd = 'USD';

  static const List<String> values = <String>[bob, usd];
}

/// Allowed line-level destinations matching `nota_compra_items.destino`.
abstract final class PurchaseDestinations {
  static const String campanaActual = 'CAMPANA_ACTUAL';
  static const String campanaFutura = 'CAMPANA_FUTURA';
  static const String terceroPorCobrar = 'TERCERO_POR_COBRAR';
  static const String siembraInoculante = 'SIEMBRA_INOCULANTE';

  static const List<String> values = <String>[
    campanaActual,
    campanaFutura,
    terceroPorCobrar,
    siembraInoculante,
  ];
}

/// Allowed line-level delivery states matching `nota_compra_items.estado_entrega`.
abstract final class PurchaseDeliveryStates {
  static const String recibido = 'RECIBIDO';
  static const String porRecoger = 'POR_RECOGER';
  static const String devuelto = 'DEVUELTO';

  static const List<String> values = <String>[recibido, porRecoger, devuelto];
}

final RegExp _canonicalIsoDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Validates and returns a canonical ISO calendar date (`YYYY-MM-DD`).
String normalizeCanonicalIsoDate(String input, {String fieldName = 'date'}) {
  final trimmed = input.trim();
  final match = _canonicalIsoDatePattern.firstMatch(trimmed);
  if (match == null) {
    throw ArgumentError.value(
      input,
      fieldName,
      'Must be a canonical ISO date (YYYY-MM-DD)',
    );
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final utcDate = DateTime.utc(year, month, day);
  if (utcDate.year != year || utcDate.month != month || utcDate.day != day) {
    throw ArgumentError.value(
      input,
      fieldName,
      'Invalid calendar date (YYYY-MM-DD)',
    );
  }
  return trimmed;
}

/// Immutable line-item draft for creating or updating a purchase note.
@immutable
class PurchaseLineDraft {
  const PurchaseLineDraft({
    required this.productId,
    required this.quantity,
    required this.unitPriceOriginal,
    this.currency,
    this.destination = PurchaseDestinations.campanaActual,
    this.deliveryState = PurchaseDeliveryStates.recibido,
    this.destinationCampaignId,
    this.thirdPartyName,
    this.notes,
  });

  final String productId;
  final int quantity;
  final int unitPriceOriginal;

  /// Optional line-level currency (`BOB` or `USD`). When `null`, inherits
  /// [PurchaseDraft.currency].
  final String? currency;
  final String destination;
  final String deliveryState;
  final String? destinationCampaignId;
  final String? thirdPartyName;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PurchaseLineDraft &&
          other.productId == productId &&
          other.quantity == quantity &&
          other.unitPriceOriginal == unitPriceOriginal &&
          other.currency == currency &&
          other.destination == destination &&
          other.deliveryState == deliveryState &&
          other.destinationCampaignId == destinationCampaignId &&
          other.thirdPartyName == thirdPartyName &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    productId,
    quantity,
    unitPriceOriginal,
    currency,
    destination,
    deliveryState,
    destinationCampaignId,
    thirdPartyName,
    notes,
  );
}

/// Preview calculation for a single [PurchaseLineDraft].
@immutable
class PurchasePreviewLine {
  const PurchasePreviewLine({
    required this.line,
    required this.unitPriceBs,
    required this.subtotalCents,
  });

  final PurchaseLineDraft line;
  final int unitPriceBs;
  final int subtotalCents;
}

/// Pure domain calculation output for previewing a [PurchaseDraft].
///
/// [discountCents] represents an invoice-level commercial discount only
/// (never product returns).
@immutable
class PurchasePreviewResult {
  const PurchasePreviewResult({
    required this.subtotalCents,
    required this.discountCents,
    required this.calculatedCents,
    required this.declaredCents,
    required this.discrepancyCents,
    required this.hasDiscrepancy,
    required this.lines,
  });

  final int subtotalCents;

  /// Commercial invoice discount in scale-2 cents (never used for returns).
  final int discountCents;
  final int calculatedCents;
  final int declaredCents;
  final int discrepancyCents;
  final bool hasDiscrepancy;
  final List<PurchasePreviewLine> lines;

  /// Explicit gross paper-audit total in scale-2 cents (equal to [calculatedCents]
  /// on a pre-return draft).
  int get grossCents => calculatedCents;

  /// Explicit net financial total in scale-2 cents (equal to [calculatedCents]
  /// on a pre-return draft).
  int get netCents => calculatedCents;
}

/// Immutable draft representing a purchase note header and its line items.
@immutable
class PurchaseDraft {
  const PurchaseDraft({
    required this.campaignId,
    required this.supplierId,
    required this.number,
    required this.date,
    this.currency = PurchaseCurrencies.bob,
    this.exchangeRate = 10000,
    required this.declaredCents,
    this.discountCents = 0,
    this.photoPath,
    this.notes,
    required this.lines,
  });

  final String campaignId;
  final String supplierId;
  final String number;
  final String date;
  final String currency;
  final int exchangeRate;
  final int declaredCents;

  /// Commercial invoice discount in scale-2 cents (`descuento_global_bs`).
  /// Exclusively for commercial discounts; never use for returns.
  final int discountCents;
  final String? photoPath;
  final String? notes;
  final List<PurchaseLineDraft> lines;

  static const int _maxExchangeRateScale4 = 9999999999;

  /// Converts a scale-4 unit price in [currency] into a scale-4 BOB unit price.
  static int unitPriceBs({
    required int unitPriceOriginal,
    required String currency,
    required int exchangeRate,
  }) {
    if (unitPriceOriginal < 0 ||
        unitPriceOriginal > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        unitPriceOriginal,
        0,
        ScaledDecimal.maxPriceScale4,
        'unitPriceOriginal',
      );
    }
    if (exchangeRate <= 0 || exchangeRate > _maxExchangeRateScale4) {
      throw RangeError.range(
        exchangeRate,
        1,
        _maxExchangeRateScale4,
        'exchangeRate',
      );
    }
    final normalizedCurrency = currency.trim().toUpperCase();
    switch (normalizedCurrency) {
      case PurchaseCurrencies.bob:
        return unitPriceOriginal;
      case PurchaseCurrencies.usd:
        return ScaledDecimal.multiplyAndRescale(
          a: unitPriceOriginal,
          aScale: ScaledDecimal.priceScale,
          b: exchangeRate,
          bScale: ScaledDecimal.priceScale,
          targetScale: ScaledDecimal.priceScale,
          minValue: 0,
          maxValue: ScaledDecimal.maxPriceScale4,
        );
      default:
        throw ArgumentError.value(currency, 'currency', 'Must be BOB or USD');
    }
  }

  /// Calculates scale-2 line subtotal cents using the exact same rounding as
  /// SQLite's `nota_compra_items.subtotal_neto_bs`.
  static int lineSubtotalCents({
    required int netQuantity,
    required int unitPriceBs,
  }) {
    if (netQuantity < 0 || netQuantity > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        netQuantity,
        0,
        ScaledDecimal.maxQuantityScale4,
        'netQuantity',
      );
    }
    if (unitPriceBs < 0 || unitPriceBs > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        unitPriceBs,
        0,
        ScaledDecimal.maxPriceScale4,
        'unitPriceBs',
      );
    }
    return ScaledDecimal.centsFromQuantityAndUnitCost(
      quantityScale4: netQuantity,
      unitCostScale4: unitPriceBs,
    );
  }

  /// Pure domain preview calculation matching persisted SQLite totals and the
  /// strict >50-cent invoice discrepancy rule.
  static PurchasePreviewResult calculatePreview(PurchaseDraft draft) {
    if (draft.declaredCents < 0 ||
        draft.declaredCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        draft.declaredCents,
        0,
        ScaledDecimal.maxCentsScale2,
        'declaredCents',
      );
    }
    if (draft.discountCents < 0 ||
        draft.discountCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        draft.discountCents,
        0,
        ScaledDecimal.maxCentsScale2,
        'discountCents',
      );
    }

    var subtotalCents = 0;
    final previewLines = <PurchasePreviewLine>[];
    for (final line in draft.lines) {
      if (line.quantity <= 0 ||
          line.quantity > ScaledDecimal.maxQuantityScale4) {
        throw RangeError.range(
          line.quantity,
          1,
          ScaledDecimal.maxQuantityScale4,
          'quantity',
        );
      }
      final lineCurrency = line.currency ?? draft.currency;
      final priceBs = unitPriceBs(
        unitPriceOriginal: line.unitPriceOriginal,
        currency: lineCurrency,
        exchangeRate: draft.exchangeRate,
      );
      final lineCents = lineSubtotalCents(
        netQuantity: line.quantity,
        unitPriceBs: priceBs,
      );
      subtotalCents = ScaledDecimal.safeAdd(
        subtotalCents,
        lineCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      previewLines.add(
        PurchasePreviewLine(
          line: line,
          unitPriceBs: priceBs,
          subtotalCents: lineCents,
        ),
      );
    }

    final calculatedCents = ScaledDecimal.safeSubtract(
      subtotalCents,
      draft.discountCents,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final discrepancyCents = invoiceDiscrepancyCents(
      declaredCents: draft.declaredCents,
      calculatedCents: calculatedCents,
    );
    final hasDiscrepancy = hasInvoiceDiscrepancy(
      declaredCents: draft.declaredCents,
      calculatedCents: calculatedCents,
    );

    return PurchasePreviewResult(
      subtotalCents: subtotalCents,
      discountCents: draft.discountCents,
      calculatedCents: calculatedCents,
      declaredCents: draft.declaredCents,
      discrepancyCents: discrepancyCents,
      hasDiscrepancy: hasDiscrepancy,
      lines: List<PurchasePreviewLine>.unmodifiable(previewLines),
    );
  }

  PurchasePreviewResult preview() => calculatePreview(this);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PurchaseDraft &&
          other.campaignId == campaignId &&
          other.supplierId == supplierId &&
          other.number == number &&
          other.date == date &&
          other.currency == currency &&
          other.exchangeRate == exchangeRate &&
          other.declaredCents == declaredCents &&
          other.discountCents == discountCents &&
          other.photoPath == photoPath &&
          other.notes == notes &&
          listEquals(other.lines, lines));

  @override
  int get hashCode => Object.hash(
    campaignId,
    supplierId,
    number,
    date,
    currency,
    exchangeRate,
    declaredCents,
    discountCents,
    photoPath,
    notes,
    Object.hashAll(lines),
  );
}

/// Result returned after saving or updating a purchase note.
@immutable
class PurchaseSaveResult {
  const PurchaseSaveResult({
    required this.noteId,
    required this.calculatedCents,
    required this.hasDiscrepancy,
    int? grossCents,
    int? netCents,
  }) : grossCents = grossCents ?? calculatedCents,
       netCents = netCents ?? calculatedCents;

  final String noteId;

  /// Paper-audit gross calculated total in scale-2 cents (`grossCents`),
  /// preserving invoice paper totals after returns.
  final int calculatedCents;

  /// Gross paper-audit total in scale-2 cents.
  final int grossCents;

  /// Net financial total in scale-2 cents after returns and commercial discount.
  final int netCents;

  final bool hasDiscrepancy;
}

/// Reactive read model pairing a purchase note with its supplier and
/// paper-audit (gross) vs. financial-net totals.
@immutable
class PurchaseNoteSummary {
  const PurchaseNoteSummary({
    required this.note,
    required this.supplier,
    required this.calculatedCents,
    required this.hasDiscrepancy,
    this.searchableText = '',
    this.hasUsdLine = false,
    int? grossCents,
    int? netCents,
  }) : grossCents = grossCents ?? calculatedCents,
       netCents = netCents ?? calculatedCents;

  final NotaCompra note;
  final Proveedor supplier;

  /// Paper-audit gross calculated total in scale-2 cents (matches [grossCents]).
  final int calculatedCents;

  /// Gross paper-audit total in scale-2 cents (`SUM(original qty * unit Bs) - descuento_global_bs`).
  final int grossCents;

  /// Financial net total in scale-2 cents (`SUM(subtotal_neto_bs) - descuento_global_bs`).
  final int netCents;

  final bool hasDiscrepancy;

  /// Concatenated product canonical names, aliases, third-party names, and
  /// line notes used for live accent-insensitive search in `ComprasPage`.
  final String searchableText;

  /// True when the note header or at least one line item uses `USD`.
  final bool hasUsdLine;

  /// Signed paper-audit discrepancy (`totalDeclaradoBs - grossCents`).
  int get discrepancyCents => invoiceDiscrepancyCents(
    declaredCents: note.totalDeclaradoBs,
    calculatedCents: grossCents,
  );

  bool get isVoided => note.anuladoAt != null;

  String? get voidReason => note.motivoAnulacion;
}

/// Reactive read model pairing a purchase line item with its note and canonical product.
@immutable
class PurchaseLineSummary {
  const PurchaseLineSummary({
    required this.note,
    required this.item,
    required this.product,
    this.supplier,
  });

  final NotaCompra note;
  final NotaCompraItem item;
  final Producto product;
  final Proveedor? supplier;

  int get remainingQuantity => item.cantidadComprada - item.cantidadDevuelta;
}
