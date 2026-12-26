import '../../../core/utils/scaled_decimal.dart';

/// Exact seed mass for one plot treatment; bag weight is stored in scale-4 kg.
final class SeedTreatmentBasis {
  SeedTreatmentBasis({required this.bagCount, required this.bagWeightKg}) {
    if (bagCount <= 0) {
      throw ArgumentError.value(bagCount, 'bagCount', 'Must be positive');
    }
    if (bagWeightKg <= 0 || bagWeightKg > ScaledDecimal.maxQuantityScale4) {
      throw ArgumentError.value(
        bagWeightKg,
        'bagWeightKg',
        'Must be a positive scale-4 weight within the storage range',
      );
    }
  }

  static const int tonnesScale = ScaledDecimal.quantityScale + 3;

  final int bagCount;
  final int bagWeightKg;

  /// Scale-7 tonnes: dividing scale-4 kilograms by 1,000 needs no rounding.
  BigInt get tonnesScale7 => BigInt.from(bagCount) * BigInt.from(bagWeightKg);

  /// Multiplies by a scale-6 dose per tonne and rounds once at scale 4.
  int quantityForDose(int dosePerTonne) {
    if (dosePerTonne <= 0 || dosePerTonne > ScaledDecimal.maxDoseScale6) {
      throw ArgumentError.value(
        dosePerTonne,
        'dosePerTonne',
        'Must be a positive scale-6 dose within the storage range',
      );
    }
    return ScaledDecimal.rescaleBigInt(
      tonnesScale7 * BigInt.from(dosePerTonne),
      fromScale: tonnesScale + ScaledDecimal.doseScale,
      toScale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }
}
