import '../../../core/utils/scaled_decimal.dart';

/// Behavior when eligible campaign inventory cannot cover a requested quantity.
enum StockShortagePolicy {
  /// Abort and roll back the entire allocation (and enclosing batch).
  block,

  /// Consume all eligible stock and record the remainder as pending invoice.
  pendingInvoice,
}

/// Thrown when [StockShortagePolicy.block] is active and eligible stock is short.
class InsufficientStockException implements Exception {
  InsufficientStockException({
    required this.productId,
    required this.requestedQuantity,
    required this.availableQuantity,
    required this.missingQuantity,
    String? message,
  }) : message =
           message ??
           'Insufficient stock for product $productId: '
               'requested $requestedQuantity, available $availableQuantity, '
               'missing $missingQuantity.';

  final String productId;
  final int requestedQuantity;
  final int availableQuantity;
  final int missingQuantity;
  final String message;

  @override
  String toString() => 'InsufficientStockException: $message';
}

/// Thrown when allocation inputs or relational invariants are invalid.
class StockAllocationValidationException implements Exception {
  const StockAllocationValidationException(this.message);

  final String message;

  @override
  String toString() => 'StockAllocationValidationException: $message';
}

/// Summary of an allocated application item persisted in the database.
class StockAllocationResult {
  const StockAllocationResult({
    required this.itemId,
    required this.grossCents,
    required this.netCents,
    required this.pendingQuantity,
  });

  final String itemId;
  final int grossCents;
  final int netCents;
  final int pendingQuantity;
}

/// Pure representation of an inventory stock layer candidate for allocation.
class StockLayerCandidate {
  const StockLayerCandidate({
    required this.id,
    required this.campaignId,
    required this.productId,
    required this.isPrepaid,
    required this.ownerProducerId,
    required this.availableQuantity,
    required this.unitCostScale4,
    required this.entryDate,
  });

  final String id;
  final String campaignId;
  final String productId;
  final bool isPrepaid;
  final String? ownerProducerId;
  final int availableQuantity;
  final int unitCostScale4;
  final String entryDate;
}

/// Pure plan for consuming a specific quantity from one stock layer.
class StockLayerConsumptionPlan {
  const StockLayerConsumptionPlan({
    required this.lotId,
    required this.previousAvailable,
    required this.consumedQuantity,
    required this.remainingAvailable,
    required this.unitCostScale4,
    required this.isPrepaid,
  });

  final String lotId;
  final int previousAvailable;
  final int consumedQuantity;
  final int remainingAvailable;
  final int unitCostScale4;
  final bool isPrepaid;
}

/// Explicit manual consumption request selecting a specific stock layer.
class ManualLotAllocation {
  const ManualLotAllocation({
    required this.lotId,
    required this.quantityScale4,
  });

  final String lotId;
  final int quantityScale4;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ManualLotAllocation &&
          other.lotId == lotId &&
          other.quantityScale4 == quantityScale4);

  @override
  int get hashCode => Object.hash(lotId, quantityScale4);
}

/// Deterministic, Drift-free allocation plan across prioritized FIFO layers.
class StockAllocationPlan {
  const StockAllocationPlan({
    required this.consumptions,
    required this.allocatedQuantity,
    required this.pendingQuantity,
  });

  final List<StockLayerConsumptionPlan> consumptions;
  final int allocatedQuantity;
  final int pendingQuantity;
}

class _PrioritizedLayer {
  const _PrioritizedLayer(this.tier, this.candidate);

  final int tier;
  final StockLayerCandidate candidate;
}

/// Returns the allocation priority tier for a stock layer when consumed by
/// [currentProducerId], or `null` when the layer is ineligible.
///
/// Tiers:
/// - `0`: Owner prepaid (`isPrepaid && lotOwnerProducerId == currentProducerId`)
/// - `1`: Common prepaid (`isPrepaid && lotOwnerProducerId == null`, only if
///   [allowCommonPrepaid] is `true`)
/// - `2`: Common paid (`!isPrepaid && lotOwnerProducerId == null`)
///
/// Paid stock with a non-null owner and prepaid stock belonging to another
/// producer are always ineligible (`null`).
int? stockLayerPriorityTier({
  required bool isPrepaid,
  required String? lotOwnerProducerId,
  required String currentProducerId,
  bool allowCommonPrepaid = false,
}) {
  if (isPrepaid) {
    if (lotOwnerProducerId == currentProducerId) {
      return 0;
    }
    if (lotOwnerProducerId == null && allowCommonPrepaid) {
      return 1;
    }
    return null;
  }
  if (lotOwnerProducerId == null) {
    return 2;
  }
  return null;
}

/// Validates whether [lot] is eligible for [ownerProducerId] in [campaignId]
/// and [productId] for direct lot assignment/settlement.
///
/// Throws [StockAllocationValidationException] if [lot] violates campaign,
/// product, ownership, or prepaid opt-in rules.
int validateEligibleStockLayer({
  required StockLayerCandidate lot,
  required String campaignId,
  required String productId,
  required String ownerProducerId,
  bool allowCommonPrepaid = false,
}) {
  if (lot.campaignId != campaignId) {
    throw StockAllocationValidationException(
      'Target lot ${lot.id} belongs to campaign ${lot.campaignId}, '
      'expected $campaignId.',
    );
  }
  if (lot.productId != productId) {
    throw StockAllocationValidationException(
      'Target lot ${lot.id} belongs to product ${lot.productId}, '
      'expected $productId.',
    );
  }
  final tier = stockLayerPriorityTier(
    isPrepaid: lot.isPrepaid,
    lotOwnerProducerId: lot.ownerProducerId,
    currentProducerId: ownerProducerId,
    allowCommonPrepaid: allowCommonPrepaid,
  );
  if (tier != null) {
    return tier;
  }
  if (lot.isPrepaid) {
    if (lot.ownerProducerId == null) {
      throw StockAllocationValidationException(
        'Target lot ${lot.id} is common prepaid stock and requires '
        'allowCommonPrepaid=true.',
      );
    }
    throw StockAllocationValidationException(
      'Target lot ${lot.id} is private prepaid stock for producer '
      '${lot.ownerProducerId}, not $ownerProducerId.',
    );
  }
  throw StockAllocationValidationException(
    'Target lot ${lot.id} is private paid stock owned by '
    '${lot.ownerProducerId}; paid lots must have null owner.',
  );
}

/// Pure FIFO + prepaid layer planner.
///
/// Priority tiers for [ownerProducerId]:
/// 0. Owner prepaid (`isPrepaid && ownerProducerId == owner`)
/// 1. Common prepaid (`isPrepaid && ownerProducerId == null`), only when
///    [allowCommonPrepaid] is `true`
/// 2. Paid stock (`!isPrepaid && ownerProducerId == null`)
///
/// Private paid stock and prepaid stock belonging to any other producer are
/// always excluded. Within each tier, layers are ordered by `entryDate ASC`,
/// then `id ASC`.
StockAllocationPlan planStockAllocation({
  required String campaignId,
  required String productId,
  required String ownerProducerId,
  required int requestedQuantity,
  required List<StockLayerCandidate> candidates,
  bool allowCommonPrepaid = false,
  StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
}) {
  if (requestedQuantity <= 0 ||
      requestedQuantity > ScaledDecimal.maxQuantityScale4) {
    throw StockAllocationValidationException(
      'Requested quantity must be between 1 and '
      '${ScaledDecimal.maxQuantityScale4}, got $requestedQuantity.',
    );
  }

  final eligible = <_PrioritizedLayer>[];
  for (final lot in candidates) {
    if (lot.campaignId != campaignId ||
        lot.productId != productId ||
        lot.availableQuantity <= 0) {
      continue;
    }

    final tier = stockLayerPriorityTier(
      isPrepaid: lot.isPrepaid,
      lotOwnerProducerId: lot.ownerProducerId,
      currentProducerId: ownerProducerId,
      allowCommonPrepaid: allowCommonPrepaid,
    );

    if (tier != null) {
      eligible.add(_PrioritizedLayer(tier, lot));
    }
  }

  eligible.sort((a, b) {
    final tierCompare = a.tier.compareTo(b.tier);
    if (tierCompare != 0) {
      return tierCompare;
    }
    final dateCompare = a.candidate.entryDate.compareTo(b.candidate.entryDate);
    if (dateCompare != 0) {
      return dateCompare;
    }
    return a.candidate.id.compareTo(b.candidate.id);
  });

  var remaining = requestedQuantity;
  var allocated = 0;
  final consumptions = <StockLayerConsumptionPlan>[];

  for (final entry in eligible) {
    if (remaining == 0) {
      break;
    }
    final lot = entry.candidate;
    final take = remaining < lot.availableQuantity
        ? remaining
        : lot.availableQuantity;

    consumptions.add(
      StockLayerConsumptionPlan(
        lotId: lot.id,
        previousAvailable: lot.availableQuantity,
        consumedQuantity: take,
        remainingAvailable: lot.availableQuantity - take,
        unitCostScale4: lot.unitCostScale4,
        isPrepaid: lot.isPrepaid,
      ),
    );
    allocated = ScaledDecimal.safeAdd(
      allocated,
      take,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    remaining -= take;
  }

  if (remaining > 0 && shortagePolicy == StockShortagePolicy.block) {
    throw InsufficientStockException(
      productId: productId,
      requestedQuantity: requestedQuantity,
      availableQuantity: allocated,
      missingQuantity: remaining,
    );
  }

  return StockAllocationPlan(
    consumptions: List<StockLayerConsumptionPlan>.unmodifiable(consumptions),
    allocatedQuantity: allocated,
    pendingQuantity: remaining,
  );
}

/// Pure manual stock layer planner allowing explicit selection of exact
/// quantities per eligible lot while preserving campaign, product, ownership,
/// and prepaid opt-in invariants.
StockAllocationPlan planManualStockAllocation({
  required String campaignId,
  required String productId,
  required String ownerProducerId,
  required int requestedQuantity,
  required List<StockLayerCandidate> candidates,
  required List<ManualLotAllocation> manualAllocations,
  bool allowCommonPrepaid = false,
  StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
}) {
  if (requestedQuantity <= 0 ||
      requestedQuantity > ScaledDecimal.maxQuantityScale4) {
    throw StockAllocationValidationException(
      'Requested quantity must be between 1 and '
      '${ScaledDecimal.maxQuantityScale4}, got $requestedQuantity.',
    );
  }
  if (manualAllocations.isEmpty) {
    throw const StockAllocationValidationException(
      'Debes asignar al menos un lote.',
    );
  }

  final candidateById = <String, StockLayerCandidate>{
    for (final lot in candidates) lot.id: lot,
  };
  final seenLotIds = <String>{};
  final consumptions = <StockLayerConsumptionPlan>[];
  var allocated = 0;

  for (final entry in manualAllocations) {
    if (!seenLotIds.add(entry.lotId)) {
      throw const StockAllocationValidationException(
        'No repitas el mismo lote en el reparto manual.',
      );
    }
    if (entry.quantityScale4 <= 0 ||
        entry.quantityScale4 > ScaledDecimal.maxQuantityScale4) {
      throw const StockAllocationValidationException(
        'Cada cantidad asignada debe ser mayor a 0.',
      );
    }

    final lot = candidateById[entry.lotId];
    if (lot == null || lot.availableQuantity <= 0) {
      throw const StockAllocationValidationException(
        'El lote seleccionado ya no está disponible.',
      );
    }

    validateEligibleStockLayer(
      lot: lot,
      campaignId: campaignId,
      productId: productId,
      ownerProducerId: ownerProducerId,
      allowCommonPrepaid: allowCommonPrepaid,
    );

    if (entry.quantityScale4 > lot.availableQuantity) {
      throw InsufficientStockException(
        productId: productId,
        requestedQuantity: entry.quantityScale4,
        availableQuantity: lot.availableQuantity,
        missingQuantity: entry.quantityScale4 - lot.availableQuantity,
        message: 'La cantidad asignada excede el disponible del lote.',
      );
    }

    consumptions.add(
      StockLayerConsumptionPlan(
        lotId: lot.id,
        previousAvailable: lot.availableQuantity,
        consumedQuantity: entry.quantityScale4,
        remainingAvailable: lot.availableQuantity - entry.quantityScale4,
        unitCostScale4: lot.unitCostScale4,
        isPrepaid: lot.isPrepaid,
      ),
    );
    allocated = ScaledDecimal.safeAdd(
      allocated,
      entry.quantityScale4,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  if (allocated > requestedQuantity) {
    throw const StockAllocationValidationException(
      'La suma asignada supera la cantidad aplicada.',
    );
  }

  final missing = requestedQuantity - allocated;
  if (missing > 0 && shortagePolicy == StockShortagePolicy.block) {
    throw InsufficientStockException(
      productId: productId,
      requestedQuantity: requestedQuantity,
      availableQuantity: allocated,
      missingQuantity: missing,
    );
  }

  return StockAllocationPlan(
    consumptions: List<StockLayerConsumptionPlan>.unmodifiable(consumptions),
    allocatedQuantity: allocated,
    pendingQuantity: missing,
  );
}
