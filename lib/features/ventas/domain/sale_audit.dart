import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';

/// Allowed payment lifecycle states matching `liquidaciones_venta.estado_pago`.
abstract final class SalePaymentStates {
  static const String pendiente = 'PENDIENTE';
  static const String parcial = 'PARCIAL';
  static const String pagada = 'PAGADA';

  static const List<String> values = <String>[pendiente, parcial, pagada];

  static String label(String state) {
    switch (state) {
      case pendiente:
        return 'Pendiente';
      case parcial:
        return 'Parcial';
      case pagada:
        return 'Pagada';
      default:
        return state;
    }
  }
}

/// Supported grain types for `liquidaciones_venta.grano`.
abstract final class GrainTypes {
  static const String soya = 'SOYA';
  static const String maiz = 'MAIZ';
  static const String sorgo = 'SORGO';
  static const String girasol = 'GIRASOL';
  static const String trigo = 'TRIGO';

  static const List<String> values = <String>[
    soya,
    maiz,
    sorgo,
    girasol,
    trigo,
  ];

  static String label(String grain) {
    switch (grain) {
      case soya:
        return 'Soya';
      case maiz:
        return 'Maíz';
      case sorgo:
        return 'Sorgo';
      case girasol:
        return 'Girasol';
      case trigo:
        return 'Trigo';
      default:
        return grain;
    }
  }
}

/// Monetary discrepancy tolerance (0.50 Bs = 50 cents) matching invoice audits.
const int saleTotalDiscrepancyThresholdCents = 50;

/// Derives exact scale-2 cents from a scale-4 kg weight (= scale-7 metric
/// tonnes) and a scale-4 Bs/TN price using single half-away-from-zero rounding.
int computeGrainTotalCents({
  required int liquidKgScale4,
  required int pricePerTonneScale4,
}) {
  final product = BigInt.from(liquidKgScale4) * BigInt.from(pricePerTonneScale4);
  return ScaledDecimal.rescaleBigInt(
    product,
    fromScale: 11,
    toScale: ScaledDecimal.centsScale,
    minValue: -ScaledDecimal.maxCentsScale2,
    maxValue: ScaledDecimal.maxCentsScale2,
  );
}

/// Formats a scale-4 kg value (= scale-7 metric tonnes) into metric tonnes
/// with [decimals] precision using exact [BigInt] rounding.
String formatTonnesFromKgScale4(int kgScale4, {int decimals = 3}) {
  final rescaled = ScaledDecimal.rescaleBigInt(
    BigInt.from(kgScale4),
    fromScale: 7,
    toScale: decimals,
  );
  return ScaledDecimal.format(rescaled, scale: decimals);
}

/// Formats a scale-4 kg value into concise kg text without trailing zeros.
String formatKgScale4(int kgScale4) {
  return ScaledDecimal.format(
    kgScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
}

/// Detects an adjacent-digit transposition between two scale-4 quantities
/// (for example `43502` kg vs `43052` kg).
bool isDigitTransposition(int aScale4, int bScale4) {
  if (aScale4 == bScale4 || aScale4.sign != bScale4.sign) {
    return false;
  }
  final textA = ScaledDecimal.format(
    aScale4.abs(),
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
  final textB = ScaledDecimal.format(
    bScale4.abs(),
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
  if (textA.indexOf('.') != textB.indexOf('.')) {
    return false;
  }
  final digitsA = textA.replaceAll('.', '');
  final digitsB = textB.replaceAll('.', '');
  if (digitsA.length != digitsB.length || digitsA.length < 2) {
    return false;
  }
  final diffIndices = <int>[];
  for (var i = 0; i < digitsA.length; i++) {
    if (digitsA[i] != digitsB[i]) {
      diffIndices.add(i);
      if (diffIndices.length > 2) {
        return false;
      }
    }
  }
  if (diffIndices.length != 2) {
    return false;
  }
  final first = diffIndices[0];
  final second = diffIndices[1];
  return second == first + 1 &&
      digitsA[first] == digitsB[second] &&
      digitsA[second] == digitsB[first];
}

/// Per-line audit comparison against net-minus-discount and weighbridge ticket.
@immutable
class GrainDeliveryAudit {
  const GrainDeliveryAudit({
    required this.expectedLiquidFromNetKg,
    required this.netFormulaDiffKg,
    required this.ticketDiffKg,
    required this.hasDigitTransposition,
    required this.computedTotalCents,
    required this.auditedTotalCents,
    required this.lineTotalDiffCents,
    required this.ticketValueDiffCents,
    required this.hasWeightDiscrepancy,
    required this.hasTotalDiscrepancy,
    required this.alerts,
  });

  final int expectedLiquidFromNetKg;
  final int netFormulaDiffKg;
  final int? ticketDiffKg;
  final bool hasDigitTransposition;
  final int computedTotalCents;
  final int? auditedTotalCents;
  final int lineTotalDiffCents;
  final int? ticketValueDiffCents;
  final bool hasWeightDiscrepancy;
  final bool hasTotalDiscrepancy;
  final List<String> alerts;

  bool get hasDiscrepancy =>
      hasDigitTransposition || hasWeightDiscrepancy || hasTotalDiscrepancy;

  factory GrainDeliveryAudit.fromValues({
    required String guideNumber,
    required int netWeightKgScale4,
    required int discountKgScale4,
    required int liquidWeightKgScale4,
    required int unitPricePerTonneScale4,
    required int storedTotalCents,
    int? auditedLiquidWeightKgScale4,
  }) {
    final expectedLiquid = ScaledDecimal.safeSubtract(
      netWeightKgScale4,
      discountKgScale4,
      minValue: -ScaledDecimal.maxQuantityScale4,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    final netFormulaDiff = ScaledDecimal.safeSubtract(
      liquidWeightKgScale4,
      expectedLiquid,
      minValue: -ScaledDecimal.maxQuantityScale4,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );

    final computedTotal = computeGrainTotalCents(
      liquidKgScale4: liquidWeightKgScale4,
      pricePerTonneScale4: unitPricePerTonneScale4,
    );
    final lineTotalDiff = ScaledDecimal.safeSubtract(
      storedTotalCents,
      computedTotal,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );

    final int? ticketDiff;
    final int? auditedTotal;
    final int? ticketValueDiff;
    final bool digitTransposition;
    if (auditedLiquidWeightKgScale4 != null) {
      ticketDiff = ScaledDecimal.safeSubtract(
        liquidWeightKgScale4,
        auditedLiquidWeightKgScale4,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      digitTransposition = isDigitTransposition(
        liquidWeightKgScale4,
        auditedLiquidWeightKgScale4,
      );
      auditedTotal = computeGrainTotalCents(
        liquidKgScale4: auditedLiquidWeightKgScale4,
        pricePerTonneScale4: unitPricePerTonneScale4,
      );
      ticketValueDiff = ScaledDecimal.safeSubtract(
        storedTotalCents,
        auditedTotal,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
    } else {
      ticketDiff = null;
      auditedTotal = null;
      ticketValueDiff = null;
      digitTransposition = false;
    }

    final hasWeightDiff =
        netFormulaDiff != 0 || (ticketDiff != null && ticketDiff != 0);
    final hasTotalDiff =
        lineTotalDiff.abs() > saleTotalDiscrepancyThresholdCents ||
        (ticketValueDiff != null &&
            ticketValueDiff.abs() > saleTotalDiscrepancyThresholdCents);

    final alerts = <String>[];
    if (digitTransposition && auditedLiquidWeightKgScale4 != null) {
      alerts.add(
        'Guía $guideNumber: posible inversión de dígitos entre liquidación '
        '(${formatKgScale4(liquidWeightKgScale4)} kg) y ticket de balanza '
        '(${formatKgScale4(auditedLiquidWeightKgScale4)} kg).',
      );
    } else if (ticketDiff != null &&
        ticketDiff != 0 &&
        auditedLiquidWeightKgScale4 != null) {
      alerts.add(
        'Guía $guideNumber: diferencia de peso vs. balanza '
        '(${_formatSignedKg(ticketDiff)} kg; boleta '
        '${formatKgScale4(liquidWeightKgScale4)} kg vs. ticket '
        '${formatKgScale4(auditedLiquidWeightKgScale4)} kg).',
      );
    }
    if (netFormulaDiff != 0) {
      alerts.add(
        'Guía $guideNumber: peso líquido (${formatKgScale4(liquidWeightKgScale4)} kg) '
        'difiere de neto − descuento (${formatKgScale4(expectedLiquid)} kg).',
      );
    }
    if (lineTotalDiff.abs() > saleTotalDiscrepancyThresholdCents) {
      alerts.add(
        'Guía $guideNumber: total registrado Bs ${_formatBs(storedTotalCents)} '
        'difiere del calculado Bs ${_formatBs(computedTotal)}.',
      );
    }

    return GrainDeliveryAudit(
      expectedLiquidFromNetKg: expectedLiquid,
      netFormulaDiffKg: netFormulaDiff,
      ticketDiffKg: ticketDiff,
      hasDigitTransposition: digitTransposition,
      computedTotalCents: computedTotal,
      auditedTotalCents: auditedTotal,
      lineTotalDiffCents: lineTotalDiff,
      ticketValueDiffCents: ticketValueDiff,
      hasWeightDiscrepancy: hasWeightDiff,
      hasTotalDiscrepancy: hasTotalDiff,
      alerts: List<String>.unmodifiable(alerts),
    );
  }

  factory GrainDeliveryAudit.fromRow(EntregaGranoItem item) {
    return GrainDeliveryAudit.fromValues(
      guideNumber: item.nroGuia,
      netWeightKgScale4: item.pesoNetoKg,
      discountKgScale4: item.descuentoKg,
      liquidWeightKgScale4: item.pesoLiquidoKg,
      unitPricePerTonneScale4: item.precioUnitBs,
      storedTotalCents: item.totalBs,
      auditedLiquidWeightKgScale4: item.pesoLiquidoAuditadoKg,
    );
  }
}

/// Liquidation-level audit comparing printed total against item sums and
/// weighbridge ticket totals.
@immutable
class SaleLiquidationAudit {
  const SaleLiquidationAudit({
    required this.tripCount,
    required this.adjustmentCount,
    required this.totalNetKgScale4,
    required this.totalDiscountKgScale4,
    required this.totalLiquidKgScale4,
    required this.totalAuditedLiquidKgScale4,
    required this.calculatedTotalCents,
    required this.auditedTotalCents,
    required this.printedTotalCents,
    required this.printedVsCalculatedDiffCents,
    required this.printedVsAuditedDiffCents,
    required this.totalWeightAuditDiffKgScale4,
    required this.hasDigitTransposition,
    required this.hasWeightDiscrepancy,
    required this.hasPrintedTotalDiscrepancy,
    required this.alerts,
  });

  final int tripCount;
  final int adjustmentCount;
  final int totalNetKgScale4;
  final int totalDiscountKgScale4;
  final int totalLiquidKgScale4;
  final int totalAuditedLiquidKgScale4;
  final int calculatedTotalCents;
  final int auditedTotalCents;
  final int printedTotalCents;
  final int printedVsCalculatedDiffCents;
  final int printedVsAuditedDiffCents;
  final int totalWeightAuditDiffKgScale4;
  final bool hasDigitTransposition;
  final bool hasWeightDiscrepancy;
  final bool hasPrintedTotalDiscrepancy;
  final List<String> alerts;

  bool get hasDiscrepancy =>
      hasDigitTransposition ||
      hasWeightDiscrepancy ||
      hasPrintedTotalDiscrepancy ||
      alerts.isNotEmpty;

  factory SaleLiquidationAudit.evaluate({
    required int printedTotalCents,
    required List<GrainDeliveryAuditInput> items,
  }) {
    var tripCount = 0;
    var adjustmentCount = 0;
    var totalNetKg = 0;
    var totalDiscountKg = 0;
    var totalLiquidKg = 0;
    var totalAuditedLiquidKg = 0;
    var calculatedTotalCents = 0;
    var auditedTotalCents = 0;
    var anyDigitTransposition = false;
    var anyWeightDiscrepancy = false;
    final alerts = <String>[];

    for (final entry in items) {
      if (entry.netWeightKgScale4 < 0) {
        adjustmentCount++;
      } else {
        tripCount++;
      }
      totalNetKg = ScaledDecimal.safeAdd(
        totalNetKg,
        entry.netWeightKgScale4,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      totalDiscountKg = ScaledDecimal.safeAdd(
        totalDiscountKg,
        entry.discountKgScale4,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      totalLiquidKg = ScaledDecimal.safeAdd(
        totalLiquidKg,
        entry.liquidWeightKgScale4,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );

      final effectiveAuditedKg =
          entry.auditedLiquidWeightKgScale4 ?? entry.liquidWeightKgScale4;
      totalAuditedLiquidKg = ScaledDecimal.safeAdd(
        totalAuditedLiquidKg,
        effectiveAuditedKg,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );

      calculatedTotalCents = ScaledDecimal.safeAdd(
        calculatedTotalCents,
        entry.storedTotalCents,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );

      final lineAudit = GrainDeliveryAudit.fromValues(
        guideNumber: entry.guideNumber,
        netWeightKgScale4: entry.netWeightKgScale4,
        discountKgScale4: entry.discountKgScale4,
        liquidWeightKgScale4: entry.liquidWeightKgScale4,
        unitPricePerTonneScale4: entry.unitPricePerTonneScale4,
        storedTotalCents: entry.storedTotalCents,
        auditedLiquidWeightKgScale4: entry.auditedLiquidWeightKgScale4,
      );

      final effectiveAuditedCents =
          lineAudit.auditedTotalCents ?? entry.storedTotalCents;
      auditedTotalCents = ScaledDecimal.safeAdd(
        auditedTotalCents,
        effectiveAuditedCents,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );

      if (lineAudit.hasDigitTransposition) {
        anyDigitTransposition = true;
      }
      if (lineAudit.hasWeightDiscrepancy) {
        anyWeightDiscrepancy = true;
      }
      alerts.addAll(lineAudit.alerts);
    }

    final printedVsCalculatedDiff = ScaledDecimal.safeSubtract(
      printedTotalCents,
      calculatedTotalCents,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final printedVsAuditedDiff = ScaledDecimal.safeSubtract(
      printedTotalCents,
      auditedTotalCents,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final totalWeightAuditDiff = ScaledDecimal.safeSubtract(
      totalLiquidKg,
      totalAuditedLiquidKg,
      minValue: -ScaledDecimal.maxQuantityScale4,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );

    final hasPrintedDiff =
        printedVsCalculatedDiff.abs() > saleTotalDiscrepancyThresholdCents ||
        printedVsAuditedDiff.abs() > saleTotalDiscrepancyThresholdCents;

    if (printedVsCalculatedDiff.abs() > saleTotalDiscrepancyThresholdCents) {
      alerts.add(
        'Total impreso (Bs ${_formatBs(printedTotalCents)}) difiere de la suma '
        'de guías (Bs ${_formatBs(calculatedTotalCents)}) por '
        '${_formatSignedBs(printedVsCalculatedDiff)}.',
      );
    } else if (printedVsAuditedDiff.abs() >
        saleTotalDiscrepancyThresholdCents) {
      alerts.add(
        'Total impreso (Bs ${_formatBs(printedTotalCents)}) difiere del valor '
        'auditado según balanza (Bs ${_formatBs(auditedTotalCents)}) por '
        '${_formatSignedBs(printedVsAuditedDiff)}.',
      );
    }

    return SaleLiquidationAudit(
      tripCount: tripCount,
      adjustmentCount: adjustmentCount,
      totalNetKgScale4: totalNetKg,
      totalDiscountKgScale4: totalDiscountKg,
      totalLiquidKgScale4: totalLiquidKg,
      totalAuditedLiquidKgScale4: totalAuditedLiquidKg,
      calculatedTotalCents: calculatedTotalCents,
      auditedTotalCents: auditedTotalCents,
      printedTotalCents: printedTotalCents,
      printedVsCalculatedDiffCents: printedVsCalculatedDiff,
      printedVsAuditedDiffCents: printedVsAuditedDiff,
      totalWeightAuditDiffKgScale4: totalWeightAuditDiff,
      hasDigitTransposition: anyDigitTransposition,
      hasWeightDiscrepancy: anyWeightDiscrepancy || totalWeightAuditDiff != 0,
      hasPrintedTotalDiscrepancy: hasPrintedDiff,
      alerts: List<String>.unmodifiable(alerts),
    );
  }
}

/// Lightweight input tuple for running [SaleLiquidationAudit.evaluate] on
/// both persisted rows and unsaved form drafts.
@immutable
class GrainDeliveryAuditInput {
  const GrainDeliveryAuditInput({
    required this.guideNumber,
    required this.netWeightKgScale4,
    required this.discountKgScale4,
    required this.liquidWeightKgScale4,
    required this.unitPricePerTonneScale4,
    required this.storedTotalCents,
    this.auditedLiquidWeightKgScale4,
  });

  final String guideNumber;
  final int netWeightKgScale4;
  final int discountKgScale4;
  final int liquidWeightKgScale4;
  final int unitPricePerTonneScale4;
  final int storedTotalCents;
  final int? auditedLiquidWeightKgScale4;
}

String _formatBs(int cents) =>
    ScaledDecimal.format(cents, scale: ScaledDecimal.centsScale);

String _formatSignedBs(int cents) {
  final formatted = _formatBs(cents.abs());
  if (cents > 0) {
    return '+Bs $formatted';
  }
  if (cents < 0) {
    return '-Bs $formatted';
  }
  return 'Bs $formatted';
}

String _formatSignedKg(int kgScale4) {
  final formatted = formatKgScale4(kgScale4.abs());
  if (kgScale4 > 0) {
    return '+$formatted';
  }
  if (kgScale4 < 0) {
    return '-$formatted';
  }
  return formatted;
}
