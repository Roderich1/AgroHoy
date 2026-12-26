import '../../inventario/domain/stock_allocation_plan.dart';

final RegExp _canonicalIsoDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// Validates and returns a canonical ISO calendar date (`YYYY-MM-DD`),
/// throwing [StockAllocationValidationException] on malformed or non-existent dates.
String normalizeCanonicalApplicationIsoDate(
  String input, {
  String fieldName = 'date',
}) {
  final trimmed = input.trim();
  final match = _canonicalIsoDatePattern.firstMatch(trimmed);
  if (match == null) {
    throw StockAllocationValidationException(
      'Invalid ISO $fieldName "$input"; expected YYYY-MM-DD.',
    );
  }
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final utcDate = DateTime.utc(year, month, day);
  if (utcDate.year != year || utcDate.month != month || utcDate.day != day) {
    throw StockAllocationValidationException(
      'Invalid calendar $fieldName "$input".',
    );
  }
  return trimmed;
}

/// Computes net cost per hectare in scale-2 cents (`ROUND(netCents * 100 / areaScale2)`)
/// using exact [BigInt] arithmetic and half-away-from-zero rounding.
int netCostPerHaCents({required int netCents, required int areaScale2}) {
  if (areaScale2 <= 0 || netCents == 0) {
    return 0;
  }
  final numerator = BigInt.from(netCents) * BigInt.from(100);
  final denominator = BigInt.from(areaScale2);
  final half = denominator ~/ BigInt.two;
  final BigInt rounded;
  if (numerator.isNegative) {
    rounded = -((-numerator + half) ~/ denominator);
  } else {
    rounded = (numerator + half) ~/ denominator;
  }
  if (!rounded.isValidInt) {
    throw RangeError('Net cost per hectare overflow: $rounded');
  }
  return rounded.toInt();
}

/// Formats a lot provenance label from joined invoice/supplier or initial/prepaid
/// metadata without fabricating placeholder invoice numbers or suppliers.
String formatLotOriginLabel({
  required String? noteNumber,
  required String? supplierName,
  required bool isPrepaid,
  String? ownerProducerName,
  String? ownerProducerId,
  bool hasInvoiceItemLink = false,
}) {
  final trimmedNote = noteNumber?.trim();
  final trimmedSupplier = supplierName?.trim();
  final hasNote = trimmedNote != null && trimmedNote.isNotEmpty;
  final hasSupplier = trimmedSupplier != null && trimmedSupplier.isNotEmpty;

  if (hasNote && hasSupplier) {
    return 'Nota $trimmedNote • $trimmedSupplier';
  }
  if (hasNote) {
    return 'Nota $trimmedNote';
  }
  if (hasSupplier) {
    return trimmedSupplier;
  }

  final trimmedOwnerName = ownerProducerName?.trim();
  final trimmedOwnerId = ownerProducerId?.trim();
  final ownerLabel = (trimmedOwnerName != null && trimmedOwnerName.isNotEmpty)
      ? trimmedOwnerName
      : (trimmedOwnerId != null && trimmedOwnerId.isNotEmpty
            ? 'Productor $trimmedOwnerId'
            : null);

  if (isPrepaid) {
    return ownerLabel == null
        ? 'Saldo inicial prepagado'
        : 'Saldo inicial prepagado • $ownerLabel';
  }

  if (hasInvoiceItemLink) {
    return 'Compra sin nota registrada';
  }

  return ownerLabel == null ? 'Saldo inicial' : 'Saldo inicial • $ownerLabel';
}

/// Read model summarizing one field application stage, its cost totals,
/// and active/pending item counts.
class ApplicationSummary {
  const ApplicationSummary({
    required this.id,
    required this.plotId,
    required this.plotName,
    required this.producerId,
    required this.producerName,
    required this.stageOrder,
    required this.stageName,
    required this.date,
    required this.area,
    required this.grossCents,
    required this.prepaidDiscountCents,
    required this.netCents,
    required this.costPerHaCents,
    required this.activeItemCount,
    required this.pendingItemCount,
    this.notes,
    this.productNames = const <String>[],
  });

  final String id;
  final String plotId;
  final String plotName;
  final String producerId;
  final String producerName;
  final int stageOrder;
  final String stageName;
  final String date;

  /// Applied area in scale-2 hectares (`100` = `1.00 ha`).
  final int area;

  /// Total gross agronomic cost in scale-2 cents across active items.
  final int grossCents;

  /// Prepaid discount (`grossCents - netCents`) in scale-2 cents across active items.
  final int prepaidDiscountCents;

  /// Total net billable cost in scale-2 cents across active items.
  final int netCents;

  /// Net billable cost per hectare in scale-2 cents (`ROUND(netCents * 100 / area)`).
  final int costPerHaCents;

  /// Count of non-reversed items (`estado == 'ACTIVO'`).
  final int activeItemCount;

  /// Count of active items with an outstanding `PENDIENTE_FACTURA:` shortage.
  final int pendingItemCount;

  final String? notes;

  /// Canonical product names applied in this record (active items, or all items
  /// when annulled), used for live search in `AplicacionesPage`.
  final List<String> productNames;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationSummary &&
          other.id == id &&
          other.plotId == plotId &&
          other.plotName == plotName &&
          other.producerId == producerId &&
          other.producerName == producerName &&
          other.stageOrder == stageOrder &&
          other.stageName == stageName &&
          other.date == date &&
          other.area == area &&
          other.grossCents == grossCents &&
          other.prepaidDiscountCents == prepaidDiscountCents &&
          other.netCents == netCents &&
          other.costPerHaCents == costPerHaCents &&
          other.activeItemCount == activeItemCount &&
          other.pendingItemCount == pendingItemCount &&
          other.notes == notes &&
          _listEquals(other.productNames, productNames));

  @override
  int get hashCode => Object.hash(
    id,
    plotId,
    plotName,
    producerId,
    producerName,
    stageOrder,
    stageName,
    date,
    area,
    grossCents,
    prepaidDiscountCents,
    netCents,
    costPerHaCents,
    activeItemCount,
    pendingItemCount,
    notes,
    Object.hashAll(productNames),
  );
}

/// Detailed consumption breakdown linking one agronomic item to one stock lot.
class ApplicationConsumption {
  const ApplicationConsumption({
    required this.id,
    required this.lotId,
    required this.quantity,
    required this.unitCost,
    required this.grossCents,
    required this.netCents,
    required this.originLabel,
    required this.isPrepaid,
  });

  final String id;
  final String lotId;

  /// Consumed quantity in scale 4.
  final int quantity;

  /// Unit cost in scale 4 (`Bs`).
  final int unitCost;

  /// Posted gross cost in scale-2 cents.
  final int grossCents;

  /// Posted net billable cost in scale-2 cents (`0` when [isPrepaid]).
  final int netCents;

  final String originLabel;
  final bool isPrepaid;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationConsumption &&
          other.id == id &&
          other.lotId == lotId &&
          other.quantity == quantity &&
          other.unitCost == unitCost &&
          other.grossCents == grossCents &&
          other.netCents == netCents &&
          other.originLabel == originLabel &&
          other.isPrepaid == isPrepaid);

  @override
  int get hashCode => Object.hash(
    id,
    lotId,
    quantity,
    unitCost,
    grossCents,
    netCents,
    originLabel,
    isPrepaid,
  );
}

/// Read model for one agronomic application item (active or annulled) and its
/// lot-level consumptions.
class ApplicationItemDetail {
  const ApplicationItemDetail({
    required this.id,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.state,
    required this.mode,
    required this.dose,
    required this.quantity,
    required this.grossCents,
    required this.netCents,
    required this.pendingQuantity,
    required this.consumptions,
    this.notes,
  });

  final String id;
  final String productId;
  final String productName;
  final String unit;
  final String state;
  final String mode;
  final int? dose;
  final int quantity;
  final int grossCents;
  final int netCents;
  final int pendingQuantity;
  final List<ApplicationConsumption> consumptions;
  final String? notes;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationItemDetail &&
          other.id == id &&
          other.productId == productId &&
          other.productName == productName &&
          other.unit == unit &&
          other.state == state &&
          other.mode == mode &&
          other.dose == dose &&
          other.quantity == quantity &&
          other.grossCents == grossCents &&
          other.netCents == netCents &&
          other.pendingQuantity == pendingQuantity &&
          _listEquals(other.consumptions, consumptions) &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    id,
    productId,
    productName,
    unit,
    state,
    mode,
    dose,
    quantity,
    grossCents,
    netCents,
    pendingQuantity,
    Object.hashAll(consumptions),
    notes,
  );
}

/// Full reactive detail view for a single application and all its items.
class ApplicationDetail {
  const ApplicationDetail({required this.summary, required this.items});

  final ApplicationSummary summary;
  final List<ApplicationItemDetail> items;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationDetail &&
          other.summary == summary &&
          _listEquals(other.items, items));

  @override
  int get hashCode => Object.hash(summary, Object.hashAll(items));
}

/// Non-persistent allocation preview for one line of an [ApplicationDraft].
class ApplicationItemPreview {
  const ApplicationItemPreview({
    required this.productId,
    required this.quantity,
    required this.plan,
    required this.consumptions,
    required this.grossCents,
    required this.netCents,
    required this.pendingQuantity,
  });

  final String productId;
  final int quantity;
  final StockAllocationPlan plan;
  final List<ApplicationConsumption> consumptions;
  final int grossCents;
  final int netCents;
  final int pendingQuantity;
}

/// Eligible stock lot option presented for manual reassignment, manual split
/// allocation, or pending shortage settlement.
class ApplicationLotOption {
  const ApplicationLotOption({
    required this.lotId,
    required this.originLabel,
    required this.quantity,
    required this.unitCost,
    required this.isPrepaid,
    this.noteNumber,
    this.supplierName,
    this.entryDate,
    this.ownerName,
  });

  final String lotId;
  final String originLabel;

  /// Available quantity on this lot in scale 4.
  final int quantity;

  /// Lot unit cost in scale 4 (`Bs`).
  final int unitCost;

  final bool isPrepaid;
  final String? noteNumber;
  final String? supplierName;
  final String? entryDate;
  final String? ownerName;

  int get availableQuantity => quantity;
  int get unitCostScale4 => unitCost;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationLotOption &&
          other.lotId == lotId &&
          other.originLabel == originLabel &&
          other.quantity == quantity &&
          other.unitCost == unitCost &&
          other.isPrepaid == isPrepaid &&
          other.noteNumber == noteNumber &&
          other.supplierName == supplierName &&
          other.entryDate == entryDate &&
          other.ownerName == ownerName);

  @override
  int get hashCode => Object.hash(
    lotId,
    originLabel,
    quantity,
    unitCost,
    isPrepaid,
    noteNumber,
    supplierName,
    entryDate,
    ownerName,
  );
}

/// Pure stock layer candidate paired with its pre-formatted provenance label.
class StockLotWithProvenance {
  const StockLotWithProvenance({
    required this.candidate,
    required this.originLabel,
    this.noteNumber,
    this.supplierName,
    this.ownerName,
  });

  final StockLayerCandidate candidate;
  final String originLabel;
  final String? noteNumber;
  final String? supplierName;
  final String? ownerName;
}

class _PrioritizedLotOption {
  const _PrioritizedLotOption({required this.tier, required this.lot});

  final int tier;
  final StockLotWithProvenance lot;
}

/// Filters and orders [lots] using the shared [stockLayerPriorityTier] rules,
/// excluding [excludeLotId] and layers below [minQuantity].
List<ApplicationLotOption> selectEligibleLotOptions({
  required Iterable<StockLotWithProvenance> lots,
  required String campaignId,
  required String productId,
  required String ownerProducerId,
  required int minQuantity,
  bool allowCommonPrepaid = false,
  String? excludeLotId,
}) {
  final prioritized = <_PrioritizedLotOption>[];
  for (final lot in lots) {
    final candidate = lot.candidate;
    if (excludeLotId != null && candidate.id == excludeLotId) {
      continue;
    }
    if (candidate.campaignId != campaignId ||
        candidate.productId != productId ||
        candidate.availableQuantity <= 0 ||
        candidate.availableQuantity < minQuantity) {
      continue;
    }

    final tier = stockLayerPriorityTier(
      isPrepaid: candidate.isPrepaid,
      lotOwnerProducerId: candidate.ownerProducerId,
      currentProducerId: ownerProducerId,
      allowCommonPrepaid: allowCommonPrepaid,
    );
    if (tier == null) {
      continue;
    }

    prioritized.add(_PrioritizedLotOption(tier: tier, lot: lot));
  }

  prioritized.sort((a, b) {
    final tierCmp = a.tier.compareTo(b.tier);
    if (tierCmp != 0) {
      return tierCmp;
    }
    final dateCmp = a.lot.candidate.entryDate.compareTo(
      b.lot.candidate.entryDate,
    );
    if (dateCmp != 0) {
      return dateCmp;
    }
    return a.lot.candidate.id.compareTo(b.lot.candidate.id);
  });

  return prioritized
      .map(
        (entry) => ApplicationLotOption(
          lotId: entry.lot.candidate.id,
          originLabel: entry.lot.originLabel,
          quantity: entry.lot.candidate.availableQuantity,
          unitCost: entry.lot.candidate.unitCostScale4,
          isPrepaid: entry.lot.candidate.isPrepaid,
          noteNumber: entry.lot.noteNumber,
          supplierName: entry.lot.supplierName,
          entryDate: entry.lot.candidate.entryDate,
          ownerName: entry.lot.ownerName,
        ),
      )
      .toList(growable: false);
}

/// Read-only representation of a prepaid lot belonging to another producer
/// so operators immediately see why it cannot be consumed for the current plot.
class BlockedPrepaidLotOption {
  const BlockedPrepaidLotOption({
    required this.lotId,
    required this.originLabel,
    required this.ownerName,
    required this.quantity,
    required this.unitCost,
    this.entryDate,
  });

  final String lotId;
  final String originLabel;
  final String ownerName;
  final int quantity;
  final int unitCost;
  final String? entryDate;
}

/// Complete lot inspection result used by [LotAllocationPickerSheet] to expose
/// hidden common prepaid stock and foreign-owner blocked prepaid lots.
class LotSelectionCatalog {
  const LotSelectionCatalog({
    required this.eligibleLots,
    required this.commonPrepaidLots,
    required this.foreignOwnerBlockedLots,
  });

  final List<ApplicationLotOption> eligibleLots;
  final List<ApplicationLotOption> commonPrepaidLots;
  final List<BlockedPrepaidLotOption> foreignOwnerBlockedLots;

  bool get hasHiddenCommonPrepaid => commonPrepaidLots.isNotEmpty;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) {
    return true;
  }
  if (a.length != b.length) {
    return false;
  }
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}
