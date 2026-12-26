import 'package:flutter/foundation.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../inventario/domain/stock_allocation_plan.dart';
import 'application_models.dart';
import 'seed_treatment_basis.dart';

export '../../inventario/domain/stock_allocation_plan.dart'
    show
        InsufficientStockException,
        ManualLotAllocation,
        StockAllocationPlan,
        StockAllocationResult,
        StockAllocationValidationException,
        StockShortagePolicy;
export 'application_models.dart' show ApplicationConsumption;
export 'seed_treatment_basis.dart';

/// Allowed calculation modes matching `siembra_tratamiento_items.modo_calculo`.
abstract final class SeedTreatmentCalculationModes {
  static const String dosisTnSemilla = 'DOSIS_TN_SEMILLA';
  static const String cantidadFija = 'CANTIDAD_FIJA';

  static const List<String> values = <String>[dosisTnSemilla, cantidadFija];
}

/// Formats a scale-7 BigInt tonnage value into exact decimal text without
/// floating point.
String formatSeedTonnesScale7(
  BigInt tonnesScale7, {
  bool trimTrailingZeros = true,
}) {
  final sign = tonnesScale7.isNegative ? '-' : '';
  final absDigits = tonnesScale7.abs().toString();
  final padded = absDigits.padLeft(SeedTreatmentBasis.tonnesScale + 1, '0');
  final splitIndex = padded.length - SeedTreatmentBasis.tonnesScale;
  final intPart = padded.substring(0, splitIndex);
  var fracPart = padded.substring(splitIndex);

  if (trimTrailingZeros) {
    fracPart = fracPart.replaceFirst(RegExp(r'0+$'), '');
    if (fracPart.isEmpty) {
      return '$sign$intPart';
    }
  }
  return '$sign$intPart.$fracPart';
}

/// Immutable draft for a single seed-treatment product line dosed per tonne of
/// seed (`DOSIS_TN_SEMILLA`) or entered as an explicit fixed quantity
/// (`CANTIDAD_FIJA`).
@immutable
class SeedTreatmentLineDraft {
  const SeedTreatmentLineDraft({
    required this.productId,
    this.mode = SeedTreatmentCalculationModes.dosisTnSemilla,
    this.dosePerTonneScale6,
    this.quantityScale4,
    this.allowCommonPrepaid = false,
    this.shortagePolicy = StockShortagePolicy.block,
    this.manualAllocations = const <ManualLotAllocation>[],
    this.notes,
  });

  final String productId;

  /// Calculation mode: `DOSIS_TN_SEMILLA` or `CANTIDAD_FIJA`.
  final String mode;

  /// Dose per metric tonne of seed in scale 6 (`1000000` = `1.000000` per tn).
  /// Required when [mode] is [SeedTreatmentCalculationModes.dosisTnSemilla].
  final int? dosePerTonneScale6;

  /// Fixed physical quantity in scale 4 (`10000` = `1.0000`).
  /// Required when [mode] is [SeedTreatmentCalculationModes.cantidadFija].
  final int? quantityScale4;
  final bool allowCommonPrepaid;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation> manualAllocations;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedTreatmentLineDraft &&
          other.productId == productId &&
          other.mode == mode &&
          other.dosePerTonneScale6 == dosePerTonneScale6 &&
          other.quantityScale4 == quantityScale4 &&
          other.allowCommonPrepaid == allowCommonPrepaid &&
          other.shortagePolicy == shortagePolicy &&
          listEquals(other.manualAllocations, manualAllocations) &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    productId,
    mode,
    dosePerTonneScale6,
    quantityScale4,
    allowCommonPrepaid,
    shortagePolicy,
    Object.hashAll(manualAllocations),
    notes,
  );
}

/// Immutable draft representing a seed-treatment event for one campaign plot.
@immutable
class SeedTreatmentDraft {
  const SeedTreatmentDraft({
    required this.campaignId,
    required this.plotId,
    required this.date,
    required this.bagCount,
    required this.bagWeightKg,
    this.notes,
    required this.lines,
  });

  final String campaignId;
  final String plotId;
  final String date;

  /// Number of seed bags (`bolsas_semilla`).
  final int bagCount;

  /// Weight per bag in scale-4 kg (`500000` = `50.0000 kg`).
  final int bagWeightKg;
  final String? notes;
  final List<SeedTreatmentLineDraft> lines;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedTreatmentDraft &&
          other.campaignId == campaignId &&
          other.plotId == plotId &&
          other.date == date &&
          other.bagCount == bagCount &&
          other.bagWeightKg == bagWeightKg &&
          other.notes == notes &&
          listEquals(other.lines, lines));

  @override
  int get hashCode => Object.hash(
    campaignId,
    plotId,
    date,
    bagCount,
    bagWeightKg,
    notes,
    Object.hashAll(lines),
  );
}

/// Read model summarizing one recorded seed treatment and its active cost totals.
@immutable
class SeedTreatmentSummary {
  const SeedTreatmentSummary({
    required this.id,
    required this.applicationId,
    required this.plotId,
    required this.plotName,
    required this.producerId,
    required this.producerName,
    required this.plotAreaScale2,
    required this.date,
    required this.bagCount,
    required this.bagWeightKg,
    required this.tonnesScale7,
    required this.grossCents,
    required this.prepaidDiscountCents,
    required this.netCents,
    required this.activeItemCount,
    required this.pendingItemCount,
    this.notes,
  });

  final String id;
  final String applicationId;
  final String plotId;
  final String plotName;
  final String producerId;
  final String producerName;

  /// Plot reference area in scale-2 hectares (`campana_lotes.hectareas`).
  final int plotAreaScale2;
  final String date;
  final int bagCount;
  final int bagWeightKg;

  /// Exact derived seed tonnage in scale 7 (`bagCount * bagWeightKg`).
  final BigInt tonnesScale7;
  final int grossCents;
  final int prepaidDiscountCents;
  final int netCents;
  final int activeItemCount;
  final int pendingItemCount;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedTreatmentSummary &&
          other.id == id &&
          other.applicationId == applicationId &&
          other.plotId == plotId &&
          other.plotName == plotName &&
          other.producerId == producerId &&
          other.producerName == producerName &&
          other.plotAreaScale2 == plotAreaScale2 &&
          other.date == date &&
          other.bagCount == bagCount &&
          other.bagWeightKg == bagWeightKg &&
          other.tonnesScale7 == tonnesScale7 &&
          other.grossCents == grossCents &&
          other.prepaidDiscountCents == prepaidDiscountCents &&
          other.netCents == netCents &&
          other.activeItemCount == activeItemCount &&
          other.pendingItemCount == pendingItemCount &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    id,
    applicationId,
    plotId,
    plotName,
    producerId,
    producerName,
    plotAreaScale2,
    date,
    bagCount,
    bagWeightKg,
    tonnesScale7,
    grossCents,
    prepaidDiscountCents,
    netCents,
    activeItemCount,
    pendingItemCount,
    notes,
  );
}

/// Read model for one seed-treatment line item and its lot-level consumptions.
@immutable
class SeedTreatmentItemDetail {
  const SeedTreatmentItemDetail({
    required this.id,
    required this.applicationItemId,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.state,
    required this.mode,
    required this.dosePerTonneScale6,
    required this.quantityScale4,
    required this.grossCents,
    required this.netCents,
    required this.pendingQuantityScale4,
    required this.consumptions,
    this.notes,
  });

  final String id;
  final String applicationItemId;
  final String productId;
  final String productName;
  final String unit;
  final String state;
  final String mode;
  final int? dosePerTonneScale6;
  final int quantityScale4;
  final int grossCents;
  final int netCents;
  final int pendingQuantityScale4;
  final List<ApplicationConsumption> consumptions;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedTreatmentItemDetail &&
          other.id == id &&
          other.applicationItemId == applicationItemId &&
          other.productId == productId &&
          other.productName == productName &&
          other.unit == unit &&
          other.state == state &&
          other.mode == mode &&
          other.dosePerTonneScale6 == dosePerTonneScale6 &&
          other.quantityScale4 == quantityScale4 &&
          other.grossCents == grossCents &&
          other.netCents == netCents &&
          other.pendingQuantityScale4 == pendingQuantityScale4 &&
          listEquals(other.consumptions, consumptions) &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    id,
    applicationItemId,
    productId,
    productName,
    unit,
    state,
    mode,
    dosePerTonneScale6,
    quantityScale4,
    grossCents,
    netCents,
    pendingQuantityScale4,
    Object.hashAll(consumptions),
    notes,
  );
}

/// Full reactive detail view for a single seed treatment and all its items.
@immutable
class SeedTreatmentDetail {
  const SeedTreatmentDetail({required this.summary, required this.items});

  final SeedTreatmentSummary summary;
  final List<SeedTreatmentItemDetail> items;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedTreatmentDetail &&
          other.summary == summary &&
          listEquals(other.items, items));

  @override
  int get hashCode => Object.hash(summary, Object.hashAll(items));
}

/// Non-persistent FIFO/prepaid allocation preview for one line of a
/// [SeedTreatmentDraft].
@immutable
class SeedTreatmentItemPreview {
  const SeedTreatmentItemPreview({
    required this.productId,
    this.mode = SeedTreatmentCalculationModes.dosisTnSemilla,
    required this.dosePerTonneScale6,
    required this.quantityScale4,
    required this.plan,
    required this.consumptions,
    required this.grossCents,
    required this.netCents,
    required this.pendingQuantityScale4,
  });

  final String productId;
  final String mode;
  final int? dosePerTonneScale6;
  final int quantityScale4;
  final StockAllocationPlan plan;
  final List<ApplicationConsumption> consumptions;
  final int grossCents;
  final int netCents;
  final int pendingQuantityScale4;
}

/// Per-product campaign reconciliation comparing net retained `SIEMBRA_INOCULANTE`
/// purchases against active seed-treatment consumption and billable net cost.
@immutable
class SeedProductReconciliation {
  const SeedProductReconciliation({
    required this.productId,
    required this.productName,
    required this.unit,
    required this.purchasedGrossQuantityScale4,
    required this.returnedQuantityScale4,
    required this.purchasedRetainedQuantityScale4,
    required this.receivedQuantityScale4,
    required this.pendingPickupQuantityScale4,
    required this.purchasedRetainedCents,
    required this.appliedQuantityScale4,
    required this.allocatedQuantityScale4,
    required this.pendingQuantityScale4,
    required this.appliedGrossCents,
    required this.appliedPrepaidDiscountCents,
    required this.appliedNetCents,
    required this.netRemainingQuantityScale4,
  });

  final String productId;
  final String productName;
  final String unit;
  final int purchasedGrossQuantityScale4;
  final int returnedQuantityScale4;
  final int purchasedRetainedQuantityScale4;
  final int receivedQuantityScale4;
  final int pendingPickupQuantityScale4;
  final int purchasedRetainedCents;
  final int appliedQuantityScale4;
  final int allocatedQuantityScale4;
  final int pendingQuantityScale4;
  final int appliedGrossCents;
  final int appliedPrepaidDiscountCents;
  final int appliedNetCents;
  final int netRemainingQuantityScale4;

  bool get hasPendingUncosted => pendingQuantityScale4 > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedProductReconciliation &&
          other.productId == productId &&
          other.productName == productName &&
          other.unit == unit &&
          other.purchasedGrossQuantityScale4 == purchasedGrossQuantityScale4 &&
          other.returnedQuantityScale4 == returnedQuantityScale4 &&
          other.purchasedRetainedQuantityScale4 ==
              purchasedRetainedQuantityScale4 &&
          other.receivedQuantityScale4 == receivedQuantityScale4 &&
          other.pendingPickupQuantityScale4 == pendingPickupQuantityScale4 &&
          other.purchasedRetainedCents == purchasedRetainedCents &&
          other.appliedQuantityScale4 == appliedQuantityScale4 &&
          other.allocatedQuantityScale4 == allocatedQuantityScale4 &&
          other.pendingQuantityScale4 == pendingQuantityScale4 &&
          other.appliedGrossCents == appliedGrossCents &&
          other.appliedPrepaidDiscountCents == appliedPrepaidDiscountCents &&
          other.appliedNetCents == appliedNetCents &&
          other.netRemainingQuantityScale4 == netRemainingQuantityScale4);

  @override
  int get hashCode => Object.hash(
    productId,
    productName,
    unit,
    purchasedGrossQuantityScale4,
    returnedQuantityScale4,
    purchasedRetainedQuantityScale4,
    receivedQuantityScale4,
    pendingPickupQuantityScale4,
    purchasedRetainedCents,
    appliedQuantityScale4,
    allocatedQuantityScale4,
    pendingQuantityScale4,
    appliedGrossCents,
    appliedPrepaidDiscountCents,
    appliedNetCents,
    netRemainingQuantityScale4,
  );
}

/// Monetary subtotal for one application category (foliar vs seed/inoculant).
@immutable
class CampaignCategorySubtotal {
  const CampaignCategorySubtotal({
    required this.applicationCount,
    required this.grossCents,
    required this.prepaidDiscountCents,
    required this.netCents,
    required this.pendingItemCount,
  });

  static const CampaignCategorySubtotal empty = CampaignCategorySubtotal(
    applicationCount: 0,
    grossCents: 0,
    prepaidDiscountCents: 0,
    netCents: 0,
    pendingItemCount: 0,
  );

  final int applicationCount;
  final int grossCents;
  final int prepaidDiscountCents;
  final int netCents;
  final int pendingItemCount;

  bool get hasPendingUncosted => pendingItemCount > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CampaignCategorySubtotal &&
          other.applicationCount == applicationCount &&
          other.grossCents == grossCents &&
          other.prepaidDiscountCents == prepaidDiscountCents &&
          other.netCents == netCents &&
          other.pendingItemCount == pendingItemCount);

  @override
  int get hashCode => Object.hash(
    applicationCount,
    grossCents,
    prepaidDiscountCents,
    netCents,
    pendingItemCount,
  );
}

/// Campaign-level seed-treatment report including recorded treatments,
/// per-product retained-vs-applied reconciliation, and foliar/inoculant subtotals.
@immutable
class SeedTreatmentCampaignReport {
  const SeedTreatmentCampaignReport({
    required this.campaignId,
    required this.treatments,
    required this.totalBags,
    required this.totalTonnesScale7,
    required this.byProduct,
    required this.foliarSubtotal,
    required this.inoculantSubtotal,
  });

  final String campaignId;
  final List<SeedTreatmentSummary> treatments;
  final int totalBags;
  final BigInt totalTonnesScale7;
  final List<SeedProductReconciliation> byProduct;
  final CampaignCategorySubtotal foliarSubtotal;
  final CampaignCategorySubtotal inoculantSubtotal;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SeedTreatmentCampaignReport &&
          other.campaignId == campaignId &&
          listEquals(other.treatments, treatments) &&
          other.totalBags == totalBags &&
          other.totalTonnesScale7 == totalTonnesScale7 &&
          listEquals(other.byProduct, byProduct) &&
          other.foliarSubtotal == foliarSubtotal &&
          other.inoculantSubtotal == inoculantSubtotal);

  @override
  int get hashCode => Object.hash(
    campaignId,
    Object.hashAll(treatments),
    totalBags,
    totalTonnesScale7,
    Object.hashAll(byProduct),
    foliarSubtotal,
    inoculantSubtotal,
  );
}

/// Validates and rescales a scale-4 bag weight input (`kg`).
int? tryParseSeedBagWeightKg(String input) {
  return ScaledDecimal.tryParseLocale(
    input,
    scale: ScaledDecimal.quantityScale,
    minValue: 1,
    maxValue: ScaledDecimal.maxQuantityScale4,
  );
}

/// Validates and rescales a scale-6 seed dose per tonne input.
int? tryParseSeedDosePerTonne(String input) {
  return ScaledDecimal.tryParseLocale(
    input,
    scale: ScaledDecimal.doseScale,
    minValue: 1,
    maxValue: ScaledDecimal.maxDoseScale6,
  );
}
