import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import 'sale_audit.dart';

/// Immutable draft for one grain delivery trip or standalone weight adjustment
/// (e.g. `-450 kg`) inside a sale liquidation.
@immutable
class GrainDeliveryItemDraft {
  const GrainDeliveryItemDraft({
    required this.plotId,
    this.producerId,
    required this.entryDate,
    required this.guideNumber,
    this.plate,
    required this.netWeightKgScale4,
    this.discountKgScale4 = 0,
    this.liquidWeightKgScale4,
    this.unitPricePerTonneScale4,
    this.totalCents,
    this.auditedLiquidWeightKgScale4,
    this.notes,
  });

  final String plotId;
  final String? producerId;
  final String entryDate;
  final String guideNumber;
  final String? plate;
  final int netWeightKgScale4;
  final int discountKgScale4;
  final int? liquidWeightKgScale4;
  final int? unitPricePerTonneScale4;
  final int? totalCents;
  final int? auditedLiquidWeightKgScale4;
  final String? notes;

  int resolvedLiquidKg() {
    return liquidWeightKgScale4 ??
        ScaledDecimal.safeSubtract(
          netWeightKgScale4,
          discountKgScale4,
          minValue: -ScaledDecimal.maxQuantityScale4,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
  }

  int resolvedUnitPrice(int headerPricePerTonneScale4) =>
      unitPricePerTonneScale4 ?? headerPricePerTonneScale4;

  int resolvedTotalCents(int headerPricePerTonneScale4) {
    return totalCents ??
        computeGrainTotalCents(
          liquidKgScale4: resolvedLiquidKg(),
          pricePerTonneScale4: resolvedUnitPrice(headerPricePerTonneScale4),
        );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GrainDeliveryItemDraft &&
          other.plotId == plotId &&
          other.producerId == producerId &&
          other.entryDate == entryDate &&
          other.guideNumber == guideNumber &&
          other.plate == plate &&
          other.netWeightKgScale4 == netWeightKgScale4 &&
          other.discountKgScale4 == discountKgScale4 &&
          other.liquidWeightKgScale4 == liquidWeightKgScale4 &&
          other.unitPricePerTonneScale4 == unitPricePerTonneScale4 &&
          other.totalCents == totalCents &&
          other.auditedLiquidWeightKgScale4 == auditedLiquidWeightKgScale4 &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    plotId,
    producerId,
    entryDate,
    guideNumber,
    plate,
    netWeightKgScale4,
    discountKgScale4,
    liquidWeightKgScale4,
    unitPricePerTonneScale4,
    totalCents,
    auditedLiquidWeightKgScale4,
    notes,
  );
}

/// Immutable draft for creating or updating a harvest sale liquidation and its
/// trip items inside one atomic transaction.
@immutable
class SaleLiquidationDraft {
  const SaleLiquidationDraft({
    required this.campaignId,
    required this.industry,
    this.collectionCenter,
    this.client,
    this.grain = GrainTypes.soya,
    this.paymentDate,
    this.paymentState = SalePaymentStates.pendiente,
    required this.pricePerTonneScale4,
    this.photoPath,
    required this.printedTotalCents,
    this.notes,
    required this.items,
  });

  final String campaignId;
  final String industry;
  final String? collectionCenter;
  final String? client;
  final String grain;
  final String? paymentDate;
  final String paymentState;
  final int pricePerTonneScale4;
  final String? photoPath;
  final int printedTotalCents;
  final String? notes;
  final List<GrainDeliveryItemDraft> items;

  SaleLiquidationAudit buildPreviewAudit() {
    return SaleLiquidationAudit.evaluate(
      printedTotalCents: printedTotalCents,
      items: items
          .map(
            (item) => GrainDeliveryAuditInput(
              guideNumber: item.guideNumber,
              netWeightKgScale4: item.netWeightKgScale4,
              discountKgScale4: item.discountKgScale4,
              liquidWeightKgScale4: item.resolvedLiquidKg(),
              unitPricePerTonneScale4: item.resolvedUnitPrice(
                pricePerTonneScale4,
              ),
              storedTotalCents: item.resolvedTotalCents(pricePerTonneScale4),
              auditedLiquidWeightKgScale4: item.auditedLiquidWeightKgScale4,
            ),
          )
          .toList(growable: false),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SaleLiquidationDraft &&
          other.campaignId == campaignId &&
          other.industry == industry &&
          other.collectionCenter == collectionCenter &&
          other.client == client &&
          other.grain == grain &&
          other.paymentDate == paymentDate &&
          other.paymentState == paymentState &&
          other.pricePerTonneScale4 == pricePerTonneScale4 &&
          other.photoPath == photoPath &&
          other.printedTotalCents == printedTotalCents &&
          other.notes == notes &&
          listEquals(other.items, items));

  @override
  int get hashCode => Object.hash(
    campaignId,
    industry,
    collectionCenter,
    client,
    grain,
    paymentDate,
    paymentState,
    pricePerTonneScale4,
    photoPath,
    printedTotalCents,
    notes,
    Object.hashAll(items),
  );
}

/// Summary card model for one liquidation in the Ventas list.
@immutable
class SaleLiquidationSummary {
  const SaleLiquidationSummary({
    required this.liquidation,
    required this.audit,
    required this.producerNames,
    this.guideNumbers = const <String>[],
    this.vehiclePlates = const <String>[],
  });

  final LiquidacionVenta liquidation;
  final SaleLiquidationAudit audit;
  final List<String> producerNames;
  final List<String> guideNumbers;
  final List<String> vehiclePlates;
}

/// Detailed delivery trip row joined with its plot, producer, and audit check.
@immutable
class GrainDeliveryItemDetail {
  const GrainDeliveryItemDetail({
    required this.item,
    required this.plotName,
    required this.producerName,
    required this.audit,
  });

  final EntregaGranoItem item;
  final String plotName;
  final String producerName;
  final GrainDeliveryAudit audit;
}

/// Complete liquidation header, trip items, and audit summary.
@immutable
class SaleLiquidationDetail {
  const SaleLiquidationDetail({
    required this.liquidation,
    required this.items,
    required this.audit,
  });

  final LiquidacionVenta liquidation;
  final List<GrainDeliveryItemDetail> items;
  final SaleLiquidationAudit audit;
}
