import '../../../core/utils/scaled_decimal.dart';

/// Distributes an operating cost without changing its total in cents.
///
/// Weights must use the same scale and unit for the whole input (for example,
/// hectares or tonnes). Entries with zero weight get zero cents. Remaining
/// cents go to the largest fractional shares, breaking ties by producer ID.
/// Returns an immutable map ordered by producer ID.
Map<String, int> allocateOperatingCostCents({
  required int totalCents,
  required Map<String, int> weightByProducerId,
}) {
  RangeError.checkValueInInterval(
    totalCents,
    0,
    ScaledDecimal.maxCentsScale2,
    'totalCents',
  );

  var totalWeight = BigInt.zero;
  for (final MapEntry(key: producerId, value: weight)
      in weightByProducerId.entries) {
    if (producerId.isEmpty || producerId.trim() != producerId || weight < 0) {
      throw ArgumentError('Expected a producer ID and nonnegative weight.');
    }
    totalWeight += BigInt.from(weight);
  }
  if (totalWeight == BigInt.zero) {
    throw ArgumentError('At least one producer must have positive weight.');
  }

  final sortedIds = weightByProducerId.keys.toList()..sort();
  final total = BigInt.from(totalCents);
  final shares = <String, int>{};
  final remainders = <({String producerId, BigInt remainder})>[];
  var centsLeft = totalCents;

  for (final producerId in sortedIds) {
    final weighted = total * BigInt.from(weightByProducerId[producerId]!);
    // The quotient cannot exceed totalCents because weight <= totalWeight.
    final cents = (weighted ~/ totalWeight).toInt();
    final remainder = weighted.remainder(totalWeight);
    shares[producerId] = cents;
    centsLeft -= cents;
    if (remainder > BigInt.zero) {
      remainders.add((producerId: producerId, remainder: remainder));
    }
  }

  remainders.sort((a, b) {
    final byRemainder = b.remainder.compareTo(a.remainder);
    return byRemainder != 0
        ? byRemainder
        : a.producerId.compareTo(b.producerId);
  });
  for (final split in remainders.take(centsLeft)) {
    shares[split.producerId] = shares[split.producerId]! + 1;
  }

  return Map.unmodifiable(shares);
}
