import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import 'purchase_draft.dart';

/// Collection status for a third-party receivable purchase line item.
enum ThirdPartyAccountStatus { unpaid, partial, settled, credit }

/// Computes the net receivable in scale-2 cents for a purchase line item.
int computeThirdPartyLineOwedCents(NotaCompraItem item) {
  final persisted = item.subtotalNetoBs;
  if (persisted != null) {
    return persisted;
  }
  final remaining = ScaledDecimal.safeSubtract(
    item.cantidadComprada,
    item.cantidadDevuelta,
    minValue: 0,
    maxValue: ScaledDecimal.maxQuantityScale4,
  );
  return PurchaseDraft.lineSubtotalCents(
    netQuantity: remaining,
    unitPriceBs: item.precioUnitBs,
  );
}

/// Reactive read model for one `TERCERO_POR_COBRAR` purchase line item and its
/// recorded BOB payments (`tercero_abonos`).
@immutable
class ThirdPartyAccount {
  ThirdPartyAccount({
    required this.note,
    required this.item,
    required this.product,
    this.supplier,
    required this.owedCents,
    required this.collectedCents,
    List<TerceroAbono> payments = const <TerceroAbono>[],
  }) : payments = List<TerceroAbono>.unmodifiable(payments);

  final NotaCompra note;
  final NotaCompraItem item;
  final Producto product;
  final Proveedor? supplier;

  /// Current net receivable in scale-2 cents after any purchase returns.
  final int owedCents;

  /// Total actual BOB cash/transfers recorded in `tercero_abonos` (scale-2 cents).
  final int collectedCents;

  /// Individual payment rows recorded against [item], preserved across returns.
  final List<TerceroAbono> payments;

  String get itemId => item.id;
  String get noteId => note.id;
  String get campaignId => note.campanaId;
  String get thirdPartyName => item.terceroNombre?.trim() ?? '';

  int get remainingQuantity => ScaledDecimal.safeSubtract(
    item.cantidadComprada,
    item.cantidadDevuelta,
    minValue: 0,
    maxValue: ScaledDecimal.maxQuantityScale4,
  );

  /// Signed balance (`owedCents - collectedCents`). Negative when later purchase
  /// returns reduce net debt below payments already collected.
  int get netBalanceCents => ScaledDecimal.safeSubtract(
    owedCents,
    collectedCents,
    minValue: -ScaledDecimal.maxCentsScale2,
    maxValue: ScaledDecimal.maxCentsScale2,
  );

  /// Remaining collectible amount in scale-2 cents (never negative).
  int get outstandingCents => netBalanceCents > 0 ? netBalanceCents : 0;

  /// Positive credit in scale-2 cents when returns exceed net remaining debt.
  int get creditCents => netBalanceCents < 0 ? -netBalanceCents : 0;

  bool get hasCredit => creditCents > 0;
  bool get isSettled => netBalanceCents == 0;
  bool get canRegisterPayment => outstandingCents > 0;
  bool get isHeld => item.estadoEntrega == PurchaseDeliveryStates.porRecoger;

  ThirdPartyAccountStatus get status {
    if (hasCredit) {
      return ThirdPartyAccountStatus.credit;
    }
    if (outstandingCents == 0) {
      return ThirdPartyAccountStatus.settled;
    }
    if (collectedCents > 0) {
      return ThirdPartyAccountStatus.partial;
    }
    return ThirdPartyAccountStatus.unpaid;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ThirdPartyAccount &&
          other.note == note &&
          other.item == item &&
          other.product == product &&
          other.supplier == supplier &&
          other.owedCents == owedCents &&
          other.collectedCents == collectedCents &&
          listEquals(other.payments, payments));

  @override
  int get hashCode => Object.hash(
    note,
    item,
    product,
    supplier,
    owedCents,
    collectedCents,
    Object.hashAll(payments),
  );
}

/// Exact scale-2 cents aggregate across a campaign's third-party accounts.
@immutable
class ThirdPartyReceivablesSummary {
  const ThirdPartyReceivablesSummary({
    required this.itemCount,
    required this.totalOwedCents,
    required this.totalCollectedCents,
    required this.totalOutstandingCents,
    required this.totalCreditCents,
  });

  factory ThirdPartyReceivablesSummary.fromAccounts(
    List<ThirdPartyAccount> accounts,
  ) {
    var totalOwed = 0;
    var totalCollected = 0;
    var totalOutstanding = 0;
    var totalCredit = 0;

    for (final account in accounts) {
      totalOwed = ScaledDecimal.safeAdd(
        totalOwed,
        account.owedCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalCollected = ScaledDecimal.safeAdd(
        totalCollected,
        account.collectedCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalOutstanding = ScaledDecimal.safeAdd(
        totalOutstanding,
        account.outstandingCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalCredit = ScaledDecimal.safeAdd(
        totalCredit,
        account.creditCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
    }

    return ThirdPartyReceivablesSummary(
      itemCount: accounts.length,
      totalOwedCents: totalOwed,
      totalCollectedCents: totalCollected,
      totalOutstandingCents: totalOutstanding,
      totalCreditCents: totalCredit,
    );
  }

  final int itemCount;
  final int totalOwedCents;
  final int totalCollectedCents;
  final int totalOutstandingCents;
  final int totalCreditCents;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ThirdPartyReceivablesSummary &&
          other.itemCount == itemCount &&
          other.totalOwedCents == totalOwedCents &&
          other.totalCollectedCents == totalCollectedCents &&
          other.totalOutstandingCents == totalOutstandingCents &&
          other.totalCreditCents == totalCreditCents);

  @override
  int get hashCode => Object.hash(
    itemCount,
    totalOwedCents,
    totalCollectedCents,
    totalOutstandingCents,
    totalCreditCents,
  );
}
