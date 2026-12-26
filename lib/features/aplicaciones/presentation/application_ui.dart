import 'package:flutter/material.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/status_badge.dart';
import '../data/aplicaciones_repository.dart';

/// Formats a scale-2 cent amount as `Bs 0.00` without floating point.
String formatBs(int centsScale2) {
  final formatted = ScaledDecimal.format(
    centsScale2,
    scale: ScaledDecimal.centsScale,
  );
  return 'Bs $formatted';
}

/// Formats a scale-2 hectare amount (`4400` -> `44.00`).
String formatHectaresValue(int areaScale2) {
  return ScaledDecimal.formatHectares(areaScale2);
}

/// Formats a scale-4 quantity trimming trailing decimal zeros, with optional unit.
String formatQuantityValue(int quantityScale4, {String? unit}) {
  final formatted = ScaledDecimal.format(
    quantityScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
  if (unit == null || unit.isEmpty) {
    return formatted;
  }
  return '$formatted $unit';
}

/// Formats a scale-6 dose per hectare trimming trailing zeros.
String formatDoseValue(int doseScale6, {String? unit}) {
  final formatted = ScaledDecimal.format(
    doseScale6,
    scale: ScaledDecimal.doseScale,
    trimTrailingZeros: true,
  );
  if (unit == null || unit.isEmpty) {
    return formatted;
  }
  return '$formatted $unit/ha';
}

/// Formats a scale-4 unit cost preserving at least 2 decimal places.
String formatUnitCostBs(int priceScale4) {
  final trimmed = ScaledDecimal.format(
    priceScale4,
    scale: ScaledDecimal.priceScale,
    trimTrailingZeros: true,
  );
  final dotIndex = trimmed.indexOf('.');
  if (dotIndex < 0) {
    return '$trimmed.00';
  }
  final decimals = trimmed.length - dotIndex - 1;
  return decimals == 1 ? '${trimmed}0' : trimmed;
}

/// Formats [DateTime.now()] as canonical ISO date (`YYYY-MM-DD`).
String todayApplicationIsoDate() => formatApplicationIsoDate(DateTime.now());

/// Formats a [DateTime] as canonical ISO date (`YYYY-MM-DD`).
String formatApplicationIsoDate(DateTime date) {
  final year = date.year.toString().padLeft(4, '0');
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '$year-$month-$day';
}

/// Neutral Spanish label for [ApplicationCalculationModes].
String calculationModeLabel(String mode) {
  switch (mode) {
    case ApplicationCalculationModes.dosisHa:
      return 'Dosis / ha';
    case ApplicationCalculationModes.cantidadFija:
      return 'Cantidad fija';
    default:
      return mode;
  }
}

/// Neutral Spanish label for [StockShortagePolicy].
String shortagePolicyLabel(StockShortagePolicy policy) {
  switch (policy) {
    case StockShortagePolicy.block:
      return 'Bloquear si falta stock';
    case StockShortagePolicy.pendingInvoice:
      return 'Registrar pendiente de factura';
  }
}

/// Maps application domain, validation, and database errors into safe Spanish text.
String mapApplicationErrorMessage(
  Object error, {
  Map<String, Producto>? productsById,
}) {
  if (error is InsufficientStockException) {
    final product = productsById?[error.productId];
    final unit = product?.unidad;
    final productLabel = product == null ? '' : ' de ${product.nombreCanonico}';
    final requested = formatQuantityValue(error.requestedQuantity, unit: unit);
    final available = formatQuantityValue(error.availableQuantity, unit: unit);
    final missing = formatQuantityValue(error.missingQuantity, unit: unit);
    return 'Stock insuficiente$productLabel: solicitado $requested, '
        'disponible $available, faltan $missing. '
        'Ajusta la cantidad o cambia la política a "Registrar pendiente de factura".';
  }

  if (error is StockAllocationValidationException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('date')) {
      return 'Ingresa una fecha válida con formato AAAA-MM-DD.';
    }
    if (msg.contains('stage order')) {
      return 'El orden de etapa debe estar entre 1 y 32767.';
    }
    if (msg.contains('stagename')) {
      return 'Ingresa un nombre de etapa válido (máximo 120 caracteres).';
    }
    if (msg.contains('area')) {
      return 'La superficie aplicada debe ser mayor a 0.';
    }
    if (msg.contains('dose')) {
      return 'La dosis por hectárea debe ser mayor a 0.';
    }
    if (msg.contains('quantity')) {
      return 'La cantidad aplicada debe ser mayor a 0.';
    }
    if (msg.contains('campaign plot not found') ||
        msg.contains('belongs to campaign')) {
      return 'El lote seleccionado no corresponde a la campaña activa.';
    }
    if (msg.contains('campaign not found')) {
      return 'No se encontró la campaña seleccionada.';
    }
    if (msg.contains('product not found')) {
      return 'Uno de los productos seleccionados ya no está disponible.';
    }
    return 'Verifica los datos de la aplicación antes de guardar.';
  }

  if (error is ApplicationCloneValidationException) {
    return 'No se pudo completar la clonación de la receta.';
  }

  return mapDatabaseErrorMessage(error);
}

/// Width-safe pill badge whose label wraps/ellipsizes cleanly at 360px.
class ApplicationStatusBadge extends StatelessWidget {
  const ApplicationStatusBadge({
    super.key,
    required this.label,
    this.backgroundColor,
    this.foregroundColor,
    this.icon,
  });

  final String label;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return StatusBadge(
      label: label,
      backgroundColor: backgroundColor,
      foregroundColor: foregroundColor,
      icon: icon,
    );
  }
}

/// Compact labeled monetary/count metric block used in application cards and previews.
class ApplicationMetricItem extends StatelessWidget {
  const ApplicationMetricItem({
    super.key,
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
            color: highlight ? theme.colorScheme.primary : null,
          ),
        ),
      ],
    );
  }
}

/// Compact inline stock availability banner displayed inside application and
/// seed-treatment item editors before saving.
class LiveStockAvailabilityBanner extends StatelessWidget {
  const LiveStockAvailabilityBanner({
    super.key,
    required this.neededScale4,
    required this.availableScale4,
    required this.unit,
    required this.shortagePolicy,
  });

  final int? neededScale4;
  final int availableScale4;
  final String unit;
  final StockShortagePolicy shortagePolicy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = context.semanticColors;
    final needed = neededScale4;
    final availableLabel = formatQuantityValue(availableScale4, unit: unit);

    final Color bg;
    final Color fg;
    final IconData icon;
    final String message;

    if (needed == null || needed <= 0) {
      bg = semantic.neutralBg;
      fg = semantic.neutralFg;
      icon = Icons.inventory_2_outlined;
      message = 'Disponible en bodega: $availableLabel';
    } else {
      final neededLabel = formatQuantityValue(needed, unit: unit);
      if (availableScale4 >= needed) {
        bg = semantic.successBg;
        fg = semantic.successFg;
        icon = Icons.check_circle_outline;
        message = 'Necesitas: $neededLabel · Disponible: $availableLabel';
      } else {
        final missing = ScaledDecimal.safeSubtract(
          needed,
          availableScale4,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
        final missingLabel = formatQuantityValue(missing, unit: unit);
        final isPending = shortagePolicy == StockShortagePolicy.pendingInvoice;
        bg = isPending ? semantic.warningBg : semantic.dangerBg;
        fg = isPending ? semantic.warningFg : semantic.dangerFg;
        icon = isPending ? Icons.pending_actions_outlined : Icons.warning_amber;
        message =
            'Necesitas: $neededLabel · Disponible: $availableLabel (faltan $missingLabel)';
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reusable Material 3 inline error banner.
class ApplicationErrorBanner extends StatelessWidget {
  const ApplicationErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            color: colorScheme.onErrorContainer,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
