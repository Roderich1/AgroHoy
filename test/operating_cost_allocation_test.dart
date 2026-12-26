import 'package:agrohoy/core/utils/scaled_decimal.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_allocation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('allocates a cost across four producers and conserves every cent', () {
    final shares = allocateOperatingCostCents(
      totalCents: 101,
      weightByProducerId: const {
        'producer-d': 4400,
        'producer-a': 3000,
        'producer-b': 1700,
        'producer-c': 900,
      },
    );

    expect(shares, {
      'producer-a': 30,
      'producer-b': 17,
      'producer-c': 9,
      'producer-d': 45,
    });
    expect(shares.values.reduce((a, b) => a + b), 101);
  });

  test('equal remainders use producer ID, not input order', () {
    const weights = {'producer-c': 1, 'producer-a': 1, 'producer-b': 1};
    final reversed = Map.fromEntries(weights.entries.toList().reversed);

    for (final input in [weights, reversed]) {
      final shares = allocateOperatingCostCents(
        totalCents: 2,
        weightByProducerId: input,
      );
      expect(shares, {'producer-a': 1, 'producer-b': 1, 'producer-c': 0});
      expect(
        shares.keys,
        orderedEquals(['producer-a', 'producer-b', 'producer-c']),
      );
    }
  });

  test('zero weights never receive a cent and zero cost stays zero', () {
    const weights = {'producer-a': 0, 'producer-b': 2700};
    expect(
      allocateOperatingCostCents(totalCents: 1, weightByProducerId: weights),
      {'producer-a': 0, 'producer-b': 1},
    );
    expect(
      allocateOperatingCostCents(totalCents: 0, weightByProducerId: weights),
      {'producer-a': 0, 'producer-b': 0},
    );
  });

  test('multiplication stays exact at the supported monetary limit', () {
    final shares = allocateOperatingCostCents(
      totalCents: ScaledDecimal.maxCentsScale2,
      weightByProducerId: const {
        'producer-a': ScaledDecimal.maxQuantityScale4,
        'producer-b': ScaledDecimal.maxQuantityScale4,
      },
    );

    expect(shares, {
      'producer-a': 50000000000000,
      'producer-b': 49999999999999,
    });
  });

  test('rejects invalid amounts instead of reclassifying them as costs', () {
    for (final total in [-1, ScaledDecimal.maxCentsScale2 + 1]) {
      expect(
        () => allocateOperatingCostCents(
          totalCents: total,
          weightByProducerId: const {'producer-a': 1},
        ),
        throwsRangeError,
      );
    }
  });

  test('rejects missing, invalid and all-zero allocation bases', () {
    for (final weights in const <Map<String, int>>[
      {},
      {'producer-a': 0},
      {'producer-a': 20, 'producer-b': -1},
      {' ': 1},
      {'producer-a ': 1},
    ]) {
      expect(
        () => allocateOperatingCostCents(
          totalCents: 101,
          weightByProducerId: weights,
        ),
        throwsArgumentError,
      );
    }
  });
}
