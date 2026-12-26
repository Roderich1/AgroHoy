import 'package:flutter/foundation.dart';

import '../../../core/utils/scaled_decimal.dart';

/// Deviation classification between counted physical stock and theoretical stock.
enum PhysicalDeviationStatus { uncounted, matched, shortage, surplus }

/// Combined physical reconciliation report row for one campaign and product.
///
/// Uncounted products keep all count snapshot fields (`latestCountId`,
/// `countDate`, `physicalQuantity`, `capturedTheoreticalQuantity`,
/// `capturedDeviationQuantity`, `referenceUnitCost`, `physicalValueCents`)
/// strictly `null` to distinguish uncounted items from explicit zero counts.
@immutable
class PhysicalReconciliationItem {
  const PhysicalReconciliationItem({
    required this.campaignId,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.initialStock,
    required this.receivedPurchases,
    required this.returnedQuantity,
    required this.netPurchases,
    required this.totalAvailable,
    required this.totalApplied,
    required this.liveTheoreticalQuantity,
    required this.liveTheoreticalValueCents,
    this.latestCountId,
    this.countDate,
    this.countCreatedAtMicros,
    this.physicalQuantity,
    this.capturedTheoreticalQuantity,
    this.capturedDeviationQuantity,
    this.referenceUnitCost,
    this.physicalValueCents,
    this.countNotes,
  });

  final String campaignId;
  final String productId;
  final String productName;
  final String unit;

  /// Scale-4 stock metrics from `v_cuadre_fisico_campana` (0 when no stock lots exist).
  final int initialStock;
  final int receivedPurchases;
  final int returnedQuantity;
  final int netPurchases;
  final int totalAvailable;
  final int totalApplied;
  final int liveTheoreticalQuantity;

  /// Scale-2 monetary valuation of live stock layers from `v_cuadre_fisico_campana`.
  final int liveTheoreticalValueCents;

  /// Latest physical count snapshot metadata and values (null when uncounted).
  final String? latestCountId;
  final String? countDate;
  final int? countCreatedAtMicros;

  /// Scale-4 counted physical stock (`null` if uncounted; `0` if counted zero).
  final int? physicalQuantity;

  /// Scale-4 theoretical stock captured transactionally at count creation time.
  final int? capturedTheoreticalQuantity;

  /// Scale-4 generated deviation stored at capture time (`physical - capturedTheoretical`).
  final int? capturedDeviationQuantity;

  /// Scale-4 per-unit reference price entered on the count (`null` if uncounted).
  final int? referenceUnitCost;

  /// Scale-2 exact cents valuation (`physicalQuantity * referenceUnitCost`, `null` if uncounted).
  final int? physicalValueCents;

  final String? countNotes;

  /// Whether at least one physical count observation has been recorded.
  bool get isCounted => latestCountId != null;

  /// Captured snapshot deviation (`physicalQuantity - capturedTheoreticalQuantity`).
  int? get deviationQuantity => capturedDeviationQuantity;

  /// Live comparison against current warehouse stock (`physicalQuantity - liveTheoreticalQuantity`).
  int? get liveDeviationQuantity {
    final physical = physicalQuantity;
    if (physical == null) {
      return null;
    }
    return ScaledDecimal.safeSubtract(
      physical,
      liveTheoreticalQuantity,
      minValue: -ScaledDecimal.maxQuantityScale4,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  /// True when warehouse stock changed after the latest count was captured.
  bool get hasLiveStockChangedSinceCount =>
      isCounted && capturedTheoreticalQuantity != liveTheoreticalQuantity;

  /// True when the latest physical count differs from current live theoretical stock.
  bool get differsFromLiveStock =>
      physicalQuantity != null && physicalQuantity != liveTheoreticalQuantity;

  PhysicalDeviationStatus get deviationStatus =>
      classifyDeviation(capturedDeviationQuantity);

  PhysicalDeviationStatus get liveDeviationStatus =>
      classifyDeviation(liveDeviationQuantity);

  static PhysicalDeviationStatus classifyDeviation(int? deviation) {
    if (deviation == null) {
      return PhysicalDeviationStatus.uncounted;
    }
    if (deviation < 0) {
      return PhysicalDeviationStatus.shortage;
    }
    if (deviation > 0) {
      return PhysicalDeviationStatus.surplus;
    }
    return PhysicalDeviationStatus.matched;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PhysicalReconciliationItem &&
          other.campaignId == campaignId &&
          other.productId == productId &&
          other.productName == productName &&
          other.unit == unit &&
          other.initialStock == initialStock &&
          other.receivedPurchases == receivedPurchases &&
          other.returnedQuantity == returnedQuantity &&
          other.netPurchases == netPurchases &&
          other.totalAvailable == totalAvailable &&
          other.totalApplied == totalApplied &&
          other.liveTheoreticalQuantity == liveTheoreticalQuantity &&
          other.liveTheoreticalValueCents == liveTheoreticalValueCents &&
          other.latestCountId == latestCountId &&
          other.countDate == countDate &&
          other.countCreatedAtMicros == countCreatedAtMicros &&
          other.physicalQuantity == physicalQuantity &&
          other.capturedTheoreticalQuantity == capturedTheoreticalQuantity &&
          other.capturedDeviationQuantity == capturedDeviationQuantity &&
          other.referenceUnitCost == referenceUnitCost &&
          other.physicalValueCents == physicalValueCents &&
          other.countNotes == countNotes);

  @override
  int get hashCode => Object.hashAll([
    campaignId,
    productId,
    productName,
    unit,
    initialStock,
    receivedPurchases,
    returnedQuantity,
    netPurchases,
    totalAvailable,
    totalApplied,
    liveTheoreticalQuantity,
    liveTheoreticalValueCents,
    latestCountId,
    countDate,
    countCreatedAtMicros,
    physicalQuantity,
    capturedTheoreticalQuantity,
    capturedDeviationQuantity,
    referenceUnitCost,
    physicalValueCents,
    countNotes,
  ]);
}
