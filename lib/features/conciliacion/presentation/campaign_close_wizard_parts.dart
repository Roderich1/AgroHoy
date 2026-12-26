part of 'campaign_close_wizard_sheet.dart';

class _SurplusRowControllers {
  _SurplusRowControllers({
    required this.ownerProducerId,
    required String quantityText,
    required String unitCostText,
  }) : quantityController = TextEditingController(text: quantityText),
       unitCostController = TextEditingController(text: unitCostText);

  String? ownerProducerId;
  final TextEditingController quantityController;
  final TextEditingController unitCostController;

  void dispose() {
    quantityController.dispose();
    unitCostController.dispose();
  }
}

class _ProductValidationState {
  const _ProductValidationState({
    required this.isValid,
    required this.assignedQty,
    required this.requiredQty,
    this.resolution,
  });

  final bool isValid;
  final int assignedQty;
  final int requiredQty;
  final ProductDeviationResolution? resolution;
}

class _CarryoverPreviewLine {
  const _CarryoverPreviewLine({
    required this.productName,
    required this.unit,
    required this.ownerLabel,
    required this.quantityScale4,
    required this.unitCostScale4,
    required this.subtotalCents,
    required this.tag,
  });

  final String productName;
  final String unit;
  final String ownerLabel;
  final int quantityScale4;
  final int unitCostScale4;
  final int subtotalCents;
  final String tag;
}

class _StepIndicatorBar extends StatelessWidget {
  const _StepIndicatorBar({required this.currentStep});

  final int currentStep;

  static const List<String> _labels = <String>[
    '1. Conteos',
    '2. Desvíos',
    '3. Siguiente',
    '4. Resumen',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (var i = 0; i < _labels.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: i == currentStep
                  ? colorScheme.primaryContainer
                  : (i < currentStep
                        ? colorScheme.secondaryContainer
                        : colorScheme.surfaceContainerHighest),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              _labels[i],
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: i == currentStep
                    ? FontWeight.w700
                    : FontWeight.w500,
                color: i == currentStep
                    ? colorScheme.onPrimaryContainer
                    : (i < currentStep
                          ? colorScheme.onSecondaryContainer
                          : colorScheme.onSurfaceVariant),
              ),
            ),
          ),
      ],
    );
  }
}

class _WizardBanner extends StatelessWidget {
  const _WizardBanner({
    required this.icon,
    required this.message,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String message;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: foregroundColor),
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyValueChip extends StatelessWidget {
  const _KeyValueChip({required this.label, required this.value});

  final String label;
  final String value;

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
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

String _formatQty(int qtyScale4, String unit) {
  final formatted = ScaledDecimal.format(
    qtyScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
  return unit.isEmpty ? formatted : '$formatted $unit';
}

String _formatSignedQty(int qtyScale4, String unit) {
  final base = _formatQty(qtyScale4, unit);
  return qtyScale4 > 0 ? '+$base' : base;
}

String _formatCents(int centsScale2) {
  return ScaledDecimal.format(centsScale2, scale: ScaledDecimal.centsScale);
}

String _formatUnitPriceInput(int priceScale4) {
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
