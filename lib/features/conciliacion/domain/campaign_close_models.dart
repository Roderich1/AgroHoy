import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../inventario/data/pending_shortages_repository.dart';

/// Thrown when campaign close preconditions, deviation allocations, or
/// carryover targets fail domain validation.
class CampaignCloseValidationException implements Exception {
  const CampaignCloseValidationException(this.message);

  final String message;

  @override
  String toString() => 'CampaignCloseValidationException: $message';
}

/// Target campaign for carrying over validated ending stock and future-campaign
/// purchases during campaign closure.
@immutable
sealed class NextCampaignTarget {
  const NextCampaignTarget();
}

/// Creates a new `ACTIVA` campaign as the carryover destination.
@immutable
class CreateNextCampaign extends NextCampaignTarget {
  const CreateNextCampaign({
    required this.nombre,
    required this.fechaInicio,
    this.fechaFin,
  });

  final String nombre;
  final String fechaInicio;
  final String? fechaFin;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CreateNextCampaign &&
          other.nombre == nombre &&
          other.fechaInicio == fechaInicio &&
          other.fechaFin == fechaFin);

  @override
  int get hashCode => Object.hash(nombre, fechaInicio, fechaFin);
}

/// Uses an existing `PLANIFICADA` or `ACTIVA` campaign as the carryover
/// destination (promoting `PLANIFICADA` to `ACTIVA` atomically).
@immutable
class UseExistingNextCampaign extends NextCampaignTarget {
  const UseExistingNextCampaign({required this.campaignId});

  final String campaignId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UseExistingNextCampaign && other.campaignId == campaignId);

  @override
  int get hashCode => campaignId.hashCode;
}

/// Manual lot-level deduction resolving a physical shortage (`físico < teórico`).
@immutable
class LotShortageDeduction {
  const LotShortageDeduction({
    required this.lotId,
    required this.quantityScale4,
    this.notes,
  });

  final String lotId;
  final int quantityScale4;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LotShortageDeduction &&
          other.lotId == lotId &&
          other.quantityScale4 == quantityScale4 &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(lotId, quantityScale4, notes);
}

/// Manual owner and reference-price allocation resolving a physical surplus
/// (`físico > teórico`).
@immutable
class SurplusLotAllocation {
  const SurplusLotAllocation({
    this.ownerProducerId,
    required this.quantityScale4,
    required this.unitCostScale4,
    this.notes,
  });

  /// `null` assigns the surplus layer to the common warehouse (`bodega común`).
  final String? ownerProducerId;
  final int quantityScale4;
  final int unitCostScale4;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SurplusLotAllocation &&
          other.ownerProducerId == ownerProducerId &&
          other.quantityScale4 == quantityScale4 &&
          other.unitCostScale4 == unitCostScale4 &&
          other.notes == notes);

  @override
  int get hashCode =>
      Object.hash(ownerProducerId, quantityScale4, unitCostScale4, notes);
}

/// Manual resolution for one product with a non-zero physical deviation.
@immutable
class ProductDeviationResolution {
  const ProductDeviationResolution({
    required this.productId,
    this.shortageDeductions = const <LotShortageDeduction>[],
    this.surplusAllocations = const <SurplusLotAllocation>[],
  });

  final String productId;
  final List<LotShortageDeduction> shortageDeductions;
  final List<SurplusLotAllocation> surplusAllocations;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProductDeviationResolution &&
          other.productId == productId &&
          listEquals(other.shortageDeductions, shortageDeductions) &&
          listEquals(other.surplusAllocations, surplusAllocations));

  @override
  int get hashCode => Object.hash(
    productId,
    Object.hashAll(shortageDeductions),
    Object.hashAll(surplusAllocations),
  );
}

/// Transactional request to close [closingCampaignId] and carry over validated
/// balances and `CAMPANA_FUTURA` purchases into [nextCampaign].
@immutable
class CampaignCloseRequest {
  const CampaignCloseRequest({
    required this.closingCampaignId,
    required this.closeDate,
    required this.nextCampaign,
    this.deviationResolutions = const <ProductDeviationResolution>[],
    this.carryOverCashBalance = false,
    this.carryOverPartnerBalances = false,
  });

  final String closingCampaignId;
  final String closeDate;
  final NextCampaignTarget nextCampaign;
  final List<ProductDeviationResolution> deviationResolutions;
  final bool carryOverCashBalance;
  final bool carryOverPartnerBalances;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CampaignCloseRequest &&
          other.closingCampaignId == closingCampaignId &&
          other.closeDate == closeDate &&
          other.nextCampaign == nextCampaign &&
          other.carryOverCashBalance == carryOverCashBalance &&
          other.carryOverPartnerBalances == carryOverPartnerBalances &&
          listEquals(other.deviationResolutions, deviationResolutions));

  @override
  int get hashCode => Object.hash(
    closingCampaignId,
    closeDate,
    nextCampaign,
    carryOverCashBalance,
    carryOverPartnerBalances,
    Object.hashAll(deviationResolutions),
  );
}

typedef OpenPartnerBalance = ({
  String producerId,
  String producerName,
  int netPayableTodayCents,
});

/// Available `lotes_stock` layer inside the closing campaign for deviation
/// allocation and automatic carryover preview.
@immutable
class CloseStockLotInfo {
  const CloseStockLotInfo({
    required this.lotId,
    required this.productId,
    required this.isPrepaid,
    required this.ownerProducerId,
    required this.ownerProducerName,
    required this.availableQuantity,
    required this.unitCostScale4,
    required this.entryDate,
    required this.originLabel,
    this.notes,
  });

  final String lotId;
  final String productId;
  final bool isPrepaid;
  final String? ownerProducerId;
  final String? ownerProducerName;
  final int availableQuantity;
  final int unitCostScale4;
  final String entryDate;
  final String originLabel;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CloseStockLotInfo &&
          other.lotId == lotId &&
          other.productId == productId &&
          other.isPrepaid == isPrepaid &&
          other.ownerProducerId == ownerProducerId &&
          other.ownerProducerName == ownerProducerName &&
          other.availableQuantity == availableQuantity &&
          other.unitCostScale4 == unitCostScale4 &&
          other.entryDate == entryDate &&
          other.originLabel == originLabel &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    lotId,
    productId,
    isPrepaid,
    ownerProducerId,
    ownerProducerName,
    availableQuantity,
    unitCostScale4,
    entryDate,
    originLabel,
    notes,
  );
}

/// Physical count and live stock snapshot for one product in the closing
/// campaign.
@immutable
class CloseProductSnapshot {
  const CloseProductSnapshot({
    required this.productId,
    required this.productName,
    required this.unit,
    required this.liveTheoreticalQuantity,
    required this.liveTheoreticalValueCents,
    required this.latestCount,
    required this.openLots,
  });

  final String productId;
  final String productName;
  final String unit;
  final int liveTheoreticalQuantity;
  final int liveTheoreticalValueCents;
  final ConteoFisico? latestCount;
  final List<CloseStockLotInfo> openLots;

  /// Explicitly distinguishes `0` counted (`latestCount != null`) from uncounted.
  bool get isCounted => latestCount != null;

  int? get physicalQuantity => latestCount?.cantidadFisica;

  int? get referenceUnitCost => latestCount?.valorUnitRefBs;

  bool get isStaleCount =>
      latestCount != null &&
      latestCount!.cantidadTeorica != liveTheoreticalQuantity;

  bool get isAlreadyTransferred => latestCount?.traspasadoCampanaId != null;

  int? get deviationQuantity {
    final count = latestCount;
    if (count == null) {
      return null;
    }
    return ScaledDecimal.safeSubtract(
      count.cantidadFisica,
      liveTheoreticalQuantity,
      minValue: -ScaledDecimal.maxQuantityScale4,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  bool get hasDeviation =>
      isCounted && !isStaleCount && (deviationQuantity ?? 0) != 0;

  bool get isShortage => (deviationQuantity ?? 0) < 0;

  bool get isSurplus => (deviationQuantity ?? 0) > 0;

  int get absoluteDeviationQuantity => (deviationQuantity ?? 0).abs();

  /// True when only one open lot exists and it belongs to the common warehouse,
  /// enabling one-tap UI prefill with explicit confirmation.
  bool get canPrefillSingleCommonLot =>
      openLots.length == 1 && openLots.single.ownerProducerId == null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CloseProductSnapshot &&
          other.productId == productId &&
          other.productName == productName &&
          other.unit == unit &&
          other.liveTheoreticalQuantity == liveTheoreticalQuantity &&
          other.liveTheoreticalValueCents == liveTheoreticalValueCents &&
          other.latestCount == latestCount &&
          listEquals(other.openLots, openLots));

  @override
  int get hashCode => Object.hash(
    productId,
    productName,
    unit,
    liveTheoreticalQuantity,
    liveTheoreticalValueCents,
    latestCount,
    Object.hashAll(openLots),
  );
}

/// Purchase line tagged `CAMPANA_FUTURA` eligible for or pending carryover.
@immutable
class FutureCampaignTransferItem {
  const FutureCampaignTransferItem({
    required this.itemId,
    required this.noteId,
    required this.noteNumber,
    required this.noteDate,
    required this.supplierName,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.netQuantityScale4,
    required this.unitPriceBsScale4,
    required this.subtotalCents,
    required this.deliveryState,
    required this.destinationCampaignId,
    this.notes,
  });

  final String itemId;
  final String noteId;
  final String noteNumber;
  final String noteDate;
  final String supplierName;
  final String productId;
  final String productName;
  final String unit;
  final int netQuantityScale4;
  final int unitPriceBsScale4;
  final int subtotalCents;
  final String deliveryState;
  final String? destinationCampaignId;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FutureCampaignTransferItem &&
          other.itemId == itemId &&
          other.noteId == noteId &&
          other.noteNumber == noteNumber &&
          other.noteDate == noteDate &&
          other.supplierName == supplierName &&
          other.productId == productId &&
          other.productName == productName &&
          other.unit == unit &&
          other.netQuantityScale4 == netQuantityScale4 &&
          other.unitPriceBsScale4 == unitPriceBsScale4 &&
          other.subtotalCents == subtotalCents &&
          other.deliveryState == deliveryState &&
          other.destinationCampaignId == destinationCampaignId &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    itemId,
    noteId,
    noteNumber,
    noteDate,
    supplierName,
    productId,
    productName,
    unit,
    netQuantityScale4,
    unitPriceBsScale4,
    subtotalCents,
    deliveryState,
    destinationCampaignId,
    notes,
  );
}

/// Complete pre-close snapshot loaded transactionally for the closure wizard.
@immutable
class CampaignClosePreview {
  const CampaignClosePreview({
    required this.campaign,
    required this.openPendingShortages,
    required this.products,
    required this.futureCampaignReceivedItems,
    required this.futureCampaignPendingPickupItems,
    required this.candidateNextCampaigns,
    required this.producers,
    this.closingCashBalanceCents = 0,
    this.openPartnerBalances = const [],
  });

  final Campana campaign;
  final List<OpenPendingItem> openPendingShortages;
  final List<CloseProductSnapshot> products;
  final List<FutureCampaignTransferItem> futureCampaignReceivedItems;
  final List<FutureCampaignTransferItem> futureCampaignPendingPickupItems;
  final List<Campana> candidateNextCampaigns;
  final List<Productor> producers;
  final int closingCashBalanceCents;
  final List<OpenPartnerBalance> openPartnerBalances;

  bool get isAlreadyClosed => campaign.estado == 'CERRADA';

  bool get isNotActive => campaign.estado != 'ACTIVA';

  List<CloseProductSnapshot> get uncountedProducts =>
      products.where((p) => !p.isCounted).toList(growable: false);

  List<CloseProductSnapshot> get staleProducts =>
      products.where((p) => p.isStaleCount).toList(growable: false);

  List<CloseProductSnapshot> get alreadyTransferredProducts =>
      products.where((p) => p.isAlreadyTransferred).toList(growable: false);

  List<CloseProductSnapshot> get deviationProducts =>
      products.where((p) => p.hasDeviation).toList(growable: false);

  List<CloseProductSnapshot> get matchedProducts => products
      .where(
        (p) =>
            p.isCounted &&
            !p.isStaleCount &&
            !p.isAlreadyTransferred &&
            !p.hasDeviation,
      )
      .toList(growable: false);

  bool get hasBlockingIssues =>
      isNotActive ||
      openPendingShortages.isNotEmpty ||
      uncountedProducts.isNotEmpty ||
      staleProducts.isNotEmpty ||
      alreadyTransferredProducts.isNotEmpty;
}

/// Summary returned after an atomic campaign closure and carryover transaction.
@immutable
class CampaignCloseResult {
  const CampaignCloseResult({
    required this.closedCampaignId,
    required this.nextCampaignId,
    required this.nextCampaignName,
    required this.closeDate,
    required this.adjustmentMovementCount,
    required this.carriedOverPrepaidLotCount,
    required this.carriedOverPrepaidValueCents,
    required this.transferredFutureLotCount,
    required this.transferredFutureValueCents,
    required this.linkedCountRowCount,
    this.carriedCashCents = 0,
    this.carriedPartnerCount = 0,
    this.skippedPartnerNames = const [],
  });

  final String closedCampaignId;
  final String nextCampaignId;
  final String nextCampaignName;
  final String closeDate;
  final int adjustmentMovementCount;
  final int carriedOverPrepaidLotCount;
  final int carriedOverPrepaidValueCents;
  final int transferredFutureLotCount;
  final int transferredFutureValueCents;
  final int linkedCountRowCount;
  final int carriedCashCents;
  final int carriedPartnerCount;
  final List<String> skippedPartnerNames;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CampaignCloseResult &&
          other.closedCampaignId == closedCampaignId &&
          other.nextCampaignId == nextCampaignId &&
          other.nextCampaignName == nextCampaignName &&
          other.closeDate == closeDate &&
          other.adjustmentMovementCount == adjustmentMovementCount &&
          other.carriedOverPrepaidLotCount == carriedOverPrepaidLotCount &&
          other.carriedOverPrepaidValueCents == carriedOverPrepaidValueCents &&
          other.transferredFutureLotCount == transferredFutureLotCount &&
          other.transferredFutureValueCents == transferredFutureValueCents &&
          other.linkedCountRowCount == linkedCountRowCount &&
          other.carriedCashCents == carriedCashCents &&
          other.carriedPartnerCount == carriedPartnerCount &&
          listEquals(other.skippedPartnerNames, skippedPartnerNames));

  @override
  int get hashCode => Object.hash(
    closedCampaignId,
    nextCampaignId,
    nextCampaignName,
    closeDate,
    adjustmentMovementCount,
    carriedOverPrepaidLotCount,
    carriedOverPrepaidValueCents,
    transferredFutureLotCount,
    transferredFutureValueCents,
    linkedCountRowCount,
    carriedCashCents,
    carriedPartnerCount,
    Object.hashAll(skippedPartnerNames),
  );
}
