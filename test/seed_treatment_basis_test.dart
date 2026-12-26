import 'package:agrohoy/features/aplicaciones/domain/seed_treatment_basis.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'bag weight derives exact tons and dose computes a scale-4 quantity',
    () {
      final basis = SeedTreatmentBasis(bagCount: 44, bagWeightKg: 500000);
      expect(basis.tonnesScale7, BigInt.from(22000000));
      expect(basis.quantityForDose(2000000), 44000);
    },
  );

  test('rounds only the product of exact tonnage and dose at scale 4', () {
    final basis = SeedTreatmentBasis(bagCount: 1, bagWeightKg: 125000);
    expect(basis.quantityForDose(1004000), 126);
    expect(basis.quantityForDose(1003999), 125);
  });

  test(
    'rejects invalid inputs and allocations outside the quantity bounds',
    () {
      expect(
        () => SeedTreatmentBasis(bagCount: 0, bagWeightKg: 500000),
        throwsArgumentError,
      );
      expect(
        () => SeedTreatmentBasis(bagCount: 1, bagWeightKg: -1),
        throwsArgumentError,
      );
      final basis = SeedTreatmentBasis(bagCount: 1, bagWeightKg: 1);
      expect(() => basis.quantityForDose(0), throwsArgumentError);
      expect(() => basis.quantityForDose(1), throwsRangeError);
    },
  );
}
