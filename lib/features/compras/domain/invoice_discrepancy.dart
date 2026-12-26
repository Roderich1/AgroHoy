/// Strict threshold in cents (Bs 0.50) above which a purchase invoice
/// discrepancy must be flagged.
const int invoiceDiscrepancyThresholdCents = 50;

/// Returns the signed paper-audit difference (`declaredCents - calculatedCents`)
/// while guarding against integer overflow.
///
/// For posted notes that may have returns, [calculatedCents] must be the gross
/// paper total (`SUM(ROUND(cantidad_comprada * precio_unit_bs, 2)) - descuento_global_bs`),
/// where `descuento_global_bs` is exclusively a commercial invoice discount.
int invoiceDiscrepancyCents({
  required int declaredCents,
  required int calculatedCents,
}) {
  final diff = BigInt.from(declaredCents) - BigInt.from(calculatedCents);
  if (!diff.isValidInt) {
    throw RangeError('Invoice discrepancy overflow: $diff');
  }
  return diff.toInt();
}

/// Returns `true` when the absolute difference between [declaredCents] and
/// [calculatedCents] is strictly greater than 50 cents (Bs 0.50).
bool hasInvoiceDiscrepancy({
  required int declaredCents,
  required int calculatedCents,
}) {
  final absDiff = (BigInt.from(declaredCents) - BigInt.from(calculatedCents))
      .abs();
  return absDiff > BigInt.from(invoiceDiscrepancyThresholdCents);
}
