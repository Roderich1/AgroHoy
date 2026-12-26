import '../../../core/utils/scaled_decimal.dart';
import '../../inventario/domain/stock_allocation_plan.dart';

export '../../inventario/domain/stock_allocation_plan.dart'
    show ManualLotAllocation, StockShortagePolicy;

/// Allowed calculation modes matching `aplicacion_items.modo_calculo`.
abstract final class ApplicationCalculationModes {
  static const String dosisHa = 'DOSIS_HA';
  static const String cantidadFija = 'CANTIDAD_FIJA';

  static const List<String> values = <String>[dosisHa, cantidadFija];
}

/// Resolved agronomic quantity (`scale 4`) and optional dose (`scale 6`).
class ResolvedApplicationItemQuantity {
  const ResolvedApplicationItemQuantity({
    required this.quantityScale4,
    required this.doseScale6,
  });

  final int quantityScale4;
  final int? doseScale6;
}

/// Immutable draft for a single agronomic product line in an application.
///
/// [value] represents a scale-4 quantity when [mode] is `'CANTIDAD_FIJA'`,
/// or a scale-6 dose per hectare when [mode] is `'DOSIS_HA'`.
class ApplicationItemDraft {
  const ApplicationItemDraft({
    required this.productId,
    required this.value,
    this.mode = 'CANTIDAD_FIJA',
    this.allowCommonPrepaid = false,
    this.shortagePolicy = StockShortagePolicy.block,
    this.manualAllocations = const <ManualLotAllocation>[],
    this.notes,
  });

  final String productId;
  final int value;
  final String mode;
  final bool allowCommonPrepaid;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation> manualAllocations;
  final String? notes;

  /// Validates [mode] and [value] against [areaScale2] and resolves the exact
  /// scale-4 applied quantity and optional scale-6 dose/ha.
  ResolvedApplicationItemQuantity resolveQuantity({required int areaScale2}) {
    if (areaScale2 <= 0 || areaScale2 > ScaledDecimal.maxAreaScale2) {
      throw StockAllocationValidationException(
        'Application area must be between 1 and '
        '${ScaledDecimal.maxAreaScale2}, got $areaScale2.',
      );
    }

    if (mode == ApplicationCalculationModes.cantidadFija) {
      if (value <= 0 || value > ScaledDecimal.maxQuantityScale4) {
        throw StockAllocationValidationException(
          'Fixed quantity must be between 1 and '
          '${ScaledDecimal.maxQuantityScale4}, got $value.',
        );
      }
      return ResolvedApplicationItemQuantity(
        quantityScale4: value,
        doseScale6: null,
      );
    }

    if (mode == ApplicationCalculationModes.dosisHa) {
      if (value <= 0 || value > ScaledDecimal.maxDoseScale6) {
        throw StockAllocationValidationException(
          'Dose must be between 1 and '
          '${ScaledDecimal.maxDoseScale6}, got $value.',
        );
      }
      final quantity = ScaledDecimal.quantityFromDoseAndArea(
        doseScale6: value,
        areaScale2: areaScale2,
      );
      if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
        throw StockAllocationValidationException(
          'Derived quantity $quantity out of range for dose=$value and '
          'area=$areaScale2.',
        );
      }
      return ResolvedApplicationItemQuantity(
        quantityScale4: quantity,
        doseScale6: value,
      );
    }

    throw StockAllocationValidationException(
      'Invalid calculation mode: $mode.',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationItemDraft &&
          other.productId == productId &&
          other.value == value &&
          other.mode == mode &&
          other.allowCommonPrepaid == allowCommonPrepaid &&
          other.shortagePolicy == shortagePolicy &&
          _listEquals(other.manualAllocations, manualAllocations) &&
          other.notes == notes);

  @override
  int get hashCode => Object.hash(
    productId,
    value,
    mode,
    allowCommonPrepaid,
    shortagePolicy,
    Object.hashAll(manualAllocations),
    notes,
  );
}

/// Immutable draft representing a field application stage and its product lines.
///
/// [area] is stored in scale-2 hectares (`100` = `1.00 ha`).
class ApplicationDraft {
  const ApplicationDraft({
    required this.campaignId,
    required this.plotId,
    required this.stageOrder,
    required this.stageName,
    required this.area,
    required this.date,
    this.notes,
    required this.items,
  });

  final String campaignId;
  final String plotId;
  final int stageOrder;
  final String stageName;
  final int area;
  final String date;
  final String? notes;
  final List<ApplicationItemDraft> items;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ApplicationDraft &&
          other.campaignId == campaignId &&
          other.plotId == plotId &&
          other.stageOrder == stageOrder &&
          other.stageName == stageName &&
          other.area == area &&
          other.date == date &&
          other.notes == notes &&
          _listEquals(other.items, items));

  @override
  int get hashCode => Object.hash(
    campaignId,
    plotId,
    stageOrder,
    stageName,
    area,
    date,
    notes,
    Object.hashAll(items),
  );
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
