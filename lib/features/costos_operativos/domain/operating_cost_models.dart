import '../../../core/utils/scaled_decimal.dart';

enum OperatingCostKind {
  seed('SEMILLA', 'Semilla', 'bolsa'),
  thirdPartySeedSale(
    'VENTA_SEMILLA_TERCERO',
    'Venta de semilla a terceros',
    'bolsa',
  ),
  baseFertilizer('ABONO_BASE', 'Abono base', 'kg'),
  inputFreight('FLETE_INSUMOS', 'Flete de insumos', 'TN'),
  grainFreight('FLETE_GRANO', 'Flete de grano', 'TN'),
  harvest('COSECHA', 'Cosecha', 'ha'),
  machinery('MAQUINARIA', 'Tractor / maquinaria', 'hora'),
  diesel('DIESEL', 'Diésel', 'turril');

  const OperatingCostKind(this.code, this.label, this.unit);

  final String code;
  final String label;
  final String unit;

  bool get isRevenue => this == thirdPartySeedSale;

  static OperatingCostKind fromCode(String code) =>
      values.firstWhere((kind) => kind.code == code);
}

enum OperatingAllocationBasis {
  direct('DIRECTO', 'Un productor'),
  equal('IGUAL', 'En partes iguales'),
  hectares('HECTAREAS', 'Según hectáreas'),
  weighted('PONDERADO', 'Pesos manuales');

  const OperatingAllocationBasis(this.code, this.label);

  final String code;
  final String label;

  static OperatingAllocationBasis fromCode(String code) =>
      values.firstWhere((basis) => basis.code == code);
}

enum OperatingCostRecordingMode {
  quantityPrice('CANTIDAD_PRECIO', 'Por cantidad'),
  directAmount('MONTO_DIRECTO', 'Monto total');

  const OperatingCostRecordingMode(this.code, this.label);

  final String code;
  final String label;

  static OperatingCostRecordingMode fromCode(String code) =>
      values.firstWhere((mode) => mode.code == code);
}

enum OperatingCostUnit {
  bag('bolsa'),
  kilograms('kg'),
  tonnes('TN'),
  hectares('ha'),
  barrel('turril'),
  hours('hora'),
  global('global');

  const OperatingCostUnit(this.code);

  final String code;

  static OperatingCostUnit fromCode(String code) =>
      values.firstWhere((unit) => unit.code == code);
}

enum OperatingCostCurrency {
  bob('BOB'),
  usd('USD');

  const OperatingCostCurrency(this.code);

  final String code;

  static OperatingCostCurrency fromCode(String code) =>
      values.firstWhere((currency) => currency.code == code);
}

enum OperatingCostCollectionStatus {
  paid('COBRADO', 'Cobrado'),
  onCredit('FIADO', 'Fiado');

  const OperatingCostCollectionStatus(this.code, this.label);

  final String code;
  final String label;

  static OperatingCostCollectionStatus fromCode(String code) =>
      values.firstWhere((status) => status.code == code);
}

const operatingCostUnitScale4 = 10000;
const operatingCostMaxExchangeRateScale4 = 9999999999;

final class OperatingCostDraft {
  const OperatingCostDraft({
    required this.campaignId,
    required this.date,
    required this.kind,
    required this.detail,
    this.quantityScale4 = operatingCostUnitScale4,
    this.unitPriceScale4 = 0,
    this.originalUnitPriceScale4,
    this.recordingMode = OperatingCostRecordingMode.quantityPrice,
    this.unit,
    this.currency = OperatingCostCurrency.bob,
    this.exchangeRateScale4 = operatingCostUnitScale4,
    this.collectionStatus,
    this.thirdPartyName,
    this.dieselDeductionCents = 0,
    this.reference,
    required this.allocationBasis,
    required this.producerIds,
    this.customWeights = const {},
  });

  final String campaignId;
  final String date;
  final OperatingCostKind kind;
  final String detail;
  final int quantityScale4;

  /// Legacy BOB price, used if the caller does not specify an original price.
  final int unitPriceScale4;

  /// Price entered in the selected currency, or the whole amount in direct mode.
  final int? originalUnitPriceScale4;
  final OperatingCostRecordingMode recordingMode;
  final OperatingCostUnit? unit;
  final OperatingCostCurrency currency;
  final int exchangeRateScale4;
  final OperatingCostCollectionStatus? collectionStatus;
  final String? thirdPartyName;
  final int dieselDeductionCents;
  final String? reference;
  final OperatingAllocationBasis allocationBasis;
  final Set<String> producerIds;
  final Map<String, int> customWeights;
}

typedef OperatingCostPricing = ({
  int quantityScale4,
  OperatingCostUnit unit,
  int originalUnitPriceScale4,
  int unitPriceScale4,
  int grossCents,
  int amountCents,
});

/// Converts the original price once, then computes the same cents for the
/// preview and the persisted producer split.
OperatingCostPricing priceOperatingCost({
  required OperatingCostKind kind,
  required OperatingCostRecordingMode recordingMode,
  required OperatingCostCurrency currency,
  required int exchangeRateScale4,
  required int quantityScale4,
  required int originalUnitPriceScale4,
  required int dieselDeductionCents,
  OperatingCostUnit? unit,
}) {
  if (exchangeRateScale4 < 1 ||
      exchangeRateScale4 > operatingCostMaxExchangeRateScale4 ||
      (currency == OperatingCostCurrency.bob &&
          exchangeRateScale4 != operatingCostUnitScale4)) {
    throw ArgumentError('El tipo de cambio no es válido para la moneda.');
  }
  if (originalUnitPriceScale4 < 1 ||
      originalUnitPriceScale4 > ScaledDecimal.maxPriceScale4) {
    throw ArgumentError(
      'El precio en la moneda original debe ser mayor que cero.',
    );
  }

  final direct = recordingMode == OperatingCostRecordingMode.directAmount;
  final quantity = direct ? operatingCostUnitScale4 : quantityScale4;
  final effectiveUnit = direct
      ? OperatingCostUnit.global
      : unit ?? OperatingCostUnit.fromCode(kind.unit);
  final priceBs = ScaledDecimal.multiplyAndRescale(
    a: originalUnitPriceScale4,
    aScale: ScaledDecimal.priceScale,
    b: exchangeRateScale4,
    bScale: ScaledDecimal.priceScale,
    targetScale: ScaledDecimal.priceScale,
    minValue: 0,
    maxValue: ScaledDecimal.maxPriceScale4,
  );
  final amounts = calculateOperatingCost(
    kind: kind,
    quantityScale4: quantity,
    unitPriceScale4: priceBs,
    dieselDeductionCents: dieselDeductionCents,
  );
  return (
    quantityScale4: quantity,
    unit: effectiveUnit,
    originalUnitPriceScale4: originalUnitPriceScale4,
    unitPriceScale4: priceBs,
    grossCents: amounts.grossCents,
    amountCents: amounts.amountCents,
  );
}

/// Price and quantity use the shared scale 4 and become cents only here.
({int grossCents, int amountCents}) calculateOperatingCost({
  required OperatingCostKind kind,
  required int quantityScale4,
  required int unitPriceScale4,
  required int dieselDeductionCents,
  String? reference,
}) {
  if (quantityScale4 < 1 || quantityScale4 > ScaledDecimal.maxQuantityScale4) {
    throw ArgumentError('La cantidad debe ser válida y mayor que cero.');
  }
  if (unitPriceScale4 < 1 || unitPriceScale4 > ScaledDecimal.maxPriceScale4) {
    throw ArgumentError('El precio unitario debe ser válido y mayor que cero.');
  }
  final grossCents = ScaledDecimal.centsFromQuantityAndUnitCost(
    quantityScale4: quantityScale4,
    unitCostScale4: unitPriceScale4,
  );
  if (grossCents == 0) {
    throw ArgumentError('El importe bruto debe ser de al menos un centavo.');
  }
  if (dieselDeductionCents < 0 || dieselDeductionCents > grossCents) {
    throw ArgumentError(
      'El descuento de diésel no puede superar el importe bruto.',
    );
  }
  if (dieselDeductionCents > 0 && kind != OperatingCostKind.harvest) {
    throw ArgumentError('El descuento de diésel solo corresponde a cosecha.');
  }
  return (
    grossCents: grossCents,
    amountCents: grossCents - dieselDeductionCents,
  );
}

final class OperatingParticipant {
  const OperatingParticipant({
    required this.id,
    required this.name,
    required this.hectaresScale2,
  });

  final String id;
  final String name;
  final int hectaresScale2;
}

final class OperatingAllocation {
  const OperatingAllocation({
    required this.producerId,
    required this.producerName,
    required this.weight,
    required this.amountCents,
  });

  final String producerId;
  final String producerName;
  final int weight;
  final int amountCents;
}

final class OperatingCostEntry {
  OperatingCostEntry({
    required this.id,
    required this.date,
    required this.kind,
    required this.detail,
    required this.quantityScale4,
    required this.unitPriceScale4,
    int? originalUnitPriceScale4,
    this.recordingMode = OperatingCostRecordingMode.quantityPrice,
    OperatingCostUnit? unit,
    this.currency = OperatingCostCurrency.bob,
    this.exchangeRateScale4 = operatingCostUnitScale4,
    this.collectionStatus,
    this.thirdPartyName,
    required this.grossCents,
    required this.dieselDeductionCents,
    required this.amountCents,
    required this.reference,
    required this.allocationBasis,
    required this.voidReason,
    required List<OperatingAllocation> allocations,
  }) : originalUnitPriceScale4 = originalUnitPriceScale4 ?? unitPriceScale4,
       unit = unit ?? OperatingCostUnit.fromCode(kind.unit),
       allocations = List.unmodifiable(allocations);

  final String id;
  final String date;
  final OperatingCostKind kind;
  final String detail;
  final int quantityScale4;
  final int unitPriceScale4;
  final int originalUnitPriceScale4;
  final OperatingCostRecordingMode recordingMode;
  final OperatingCostUnit unit;
  final OperatingCostCurrency currency;
  final int exchangeRateScale4;
  final OperatingCostCollectionStatus? collectionStatus;
  final String? thirdPartyName;
  final int grossCents;
  final int dieselDeductionCents;
  final int amountCents;
  final String? reference;
  final OperatingAllocationBasis allocationBasis;
  final String? voidReason;
  final List<OperatingAllocation> allocations;
}
