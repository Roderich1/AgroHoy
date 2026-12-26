import 'package:flutter/foundation.dart';

/// Exact scale-4 quantity total for a single measurement unit (`L`, `kg`, etc.).
@immutable
class UnitQuantityTotal {
  const UnitQuantityTotal({required this.unit, required this.quantityScale4});

  final String unit;
  final int quantityScale4;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UnitQuantityTotal &&
          other.unit == unit &&
          other.quantityScale4 == quantityScale4);

  @override
  int get hashCode => Object.hash(unit, quantityScale4);

  @override
  String toString() =>
      'UnitQuantityTotal(unit: $unit, quantityScale4: $quantityScale4)';
}

/// Summary of an operational pending or non-campaign purchase bucket.
@immutable
class OperationalPendingSummary {
  const OperationalPendingSummary({
    required this.itemCount,
    this.totalCents,
    this.quantitiesByUnit = const <UnitQuantityTotal>[],
  });

  static const OperationalPendingSummary empty = OperationalPendingSummary(
    itemCount: 0,
    totalCents: 0,
  );

  static const OperationalPendingSummary emptyUnpriced =
      OperationalPendingSummary(itemCount: 0);

  final int itemCount;

  /// Net due amount in scale-2 cents, or `null` when uninvoiced (`PENDIENTE_FACTURA`).
  final int? totalCents;

  /// Exact scale-4 quantities grouped per unit so incomparable units are never summed.
  final List<UnitQuantityTotal> quantitiesByUnit;

  bool get isEmpty => itemCount == 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OperationalPendingSummary &&
          other.itemCount == itemCount &&
          other.totalCents == totalCents &&
          listEquals(other.quantitiesByUnit, quantitiesByUnit));

  @override
  int get hashCode =>
      Object.hash(itemCount, totalCents, Object.hashAll(quantitiesByUnit));

  @override
  String toString() =>
      'OperationalPendingSummary(itemCount: $itemCount, '
      'totalCents: $totalCents, quantitiesByUnit: $quantitiesByUnit)';
}

/// Exact read-only cash bridge and operational pending summary for one campaign.
@immutable
class CashBridgeSummary {
  const CashBridgeSummary({
    required this.campaignId,
    required this.isActiveCampaign,
    required this.netCampaignOutflowCents,
    required this.grossProducerCostCents,
    required this.prepaidDiscountCents,
    required this.netProducerReceivablesCents,
    required this.countedPhysicalSurplusCents,
    required this.physicalSurplusValueCents,
    required this.totalRecoveryCents,
    required this.differenceCents,
    required this.differenceBasisPoints,
    required this.isPhysicalCountComplete,
    required this.availableProductCount,
    required this.countedProductCount,
    required this.uncountedProductCount,
    required this.staleCountProductCount,
    required this.pendingPickup,
    required this.pendingInvoice,
    required this.futureCampaignReceived,
    required this.futureCampaignPendingPickup,
    required this.futureCampaignTotal,
    required this.thirdPartyReceivables,
  });

  final String campaignId;
  final bool isActiveCampaign;

  /// Sum of `nota_compra_items.subtotal_neto_bs` for `CAMPANA_ACTUAL` and `SIEMBRA_INOCULANTE` in [campaignId].
  final int netCampaignOutflowCents;
  final int grossProducerCostCents;
  final int prepaidDiscountCents;

  /// Sum of `v_liquidacion_productor.saldo_neto_pagar_bs` for [campaignId].
  final int netProducerReceivablesCents;

  /// Sum of latest physical count values present in [campaignId] (even if incomplete).
  final int countedPhysicalSurplusCents;

  /// Finalized physical surplus value in cents, or `null` when counts are incomplete.
  final int? physicalSurplusValueCents;

  /// `netProducerReceivablesCents + physicalSurplusValueCents`, or `null` when incomplete.
  final int? totalRecoveryCents;

  /// `totalRecoveryCents - netCampaignOutflowCents`, or `null` when incomplete.
  final int? differenceCents;

  /// Signed cash difference in basis points (`1% = 100 bp`), or `null` when
  /// counts are incomplete or [netCampaignOutflowCents] is zero.
  final int? differenceBasisPoints;

  final bool isPhysicalCountComplete;
  final int availableProductCount;
  final int countedProductCount;
  final int uncountedProductCount;
  final int staleCountProductCount;

  final OperationalPendingSummary pendingPickup;
  final OperationalPendingSummary pendingInvoice;
  final OperationalPendingSummary futureCampaignReceived;
  final OperationalPendingSummary futureCampaignPendingPickup;
  final OperationalPendingSummary futureCampaignTotal;
  final OperationalPendingSummary thirdPartyReceivables;

  /// Computes signed basis points (`10000 = 100.00%`) using exact [BigInt]
  /// arithmetic and half-away-from-zero rounding, returning `null` when
  /// [outflowCents] is zero or negative.
  static int? computeDifferenceBasisPoints({
    required int differenceCents,
    required int outflowCents,
  }) {
    if (outflowCents <= 0) {
      return null;
    }
    final numerator = BigInt.from(differenceCents) * BigInt.from(10000);
    final denominator = BigInt.from(outflowCents);
    final half = denominator ~/ BigInt.two;
    final BigInt rounded = numerator.isNegative
        ? -((-numerator + half) ~/ denominator)
        : (numerator + half) ~/ denominator;
    if (!rounded.isValidInt) {
      throw RangeError('Basis points overflow: $rounded');
    }
    return rounded.toInt();
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CashBridgeSummary &&
          other.campaignId == campaignId &&
          other.isActiveCampaign == isActiveCampaign &&
          other.netCampaignOutflowCents == netCampaignOutflowCents &&
          other.grossProducerCostCents == grossProducerCostCents &&
          other.prepaidDiscountCents == prepaidDiscountCents &&
          other.netProducerReceivablesCents == netProducerReceivablesCents &&
          other.countedPhysicalSurplusCents == countedPhysicalSurplusCents &&
          other.physicalSurplusValueCents == physicalSurplusValueCents &&
          other.totalRecoveryCents == totalRecoveryCents &&
          other.differenceCents == differenceCents &&
          other.differenceBasisPoints == differenceBasisPoints &&
          other.isPhysicalCountComplete == isPhysicalCountComplete &&
          other.availableProductCount == availableProductCount &&
          other.countedProductCount == countedProductCount &&
          other.uncountedProductCount == uncountedProductCount &&
          other.staleCountProductCount == staleCountProductCount &&
          other.pendingPickup == pendingPickup &&
          other.pendingInvoice == pendingInvoice &&
          other.futureCampaignReceived == futureCampaignReceived &&
          other.futureCampaignPendingPickup == futureCampaignPendingPickup &&
          other.futureCampaignTotal == futureCampaignTotal &&
          other.thirdPartyReceivables == thirdPartyReceivables);

  @override
  int get hashCode => Object.hashAll(<Object?>[
    campaignId,
    isActiveCampaign,
    netCampaignOutflowCents,
    grossProducerCostCents,
    prepaidDiscountCents,
    netProducerReceivablesCents,
    countedPhysicalSurplusCents,
    physicalSurplusValueCents,
    totalRecoveryCents,
    differenceCents,
    differenceBasisPoints,
    isPhysicalCountComplete,
    availableProductCount,
    countedProductCount,
    uncountedProductCount,
    staleCountProductCount,
    pendingPickup,
    pendingInvoice,
    futureCampaignReceived,
    futureCampaignPendingPickup,
    futureCampaignTotal,
    thirdPartyReceivables,
  ]);
}
