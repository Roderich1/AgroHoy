part of 'application_form_sheet.dart';

class _CompactApplicationLineCard extends StatelessWidget {
  const _CompactApplicationLineCard({
    required this.line,
    required this.areaScale2,
    required this.preview,
    required this.isSaving,
    required this.onTap,
    required this.onRemove,
  });

  final _CompactAppDraftLine line;
  final int? areaScale2;
  final ApplicationItemPreview? preview;
  final bool isSaving;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final product = line.product;
    final unit = product.unidad;
    final isDoseMode = line.draft.mode == ApplicationCalculationModes.dosisHa;
    int? derivedQty = preview?.quantity;
    if (derivedQty == null) {
      if (!isDoseMode) {
        derivedQty = line.draft.value;
      } else if (areaScale2 != null && areaScale2! > 0) {
        try {
          derivedQty = ScaledDecimal.quantityFromDoseAndArea(
            doseScale6: line.draft.value,
            areaScale2: areaScale2!,
          );
        } catch (_) {
          derivedQty = null;
        }
      }
    }

    final qtyLabel = derivedQty != null
        ? formatQuantityValue(derivedQty, unit: unit)
        : '?';
    final modeLabel = isDoseMode
        ? '${ScaledDecimal.format(line.draft.value, scale: ScaledDecimal.doseScale, trimTrailingZeros: true)} $unit/ha'
        : 'Cantidad fija';
    final isManual = line.draft.manualAllocations.isNotEmpty;
    final originLabel = isManual
        ? 'Manual (${line.draft.manualAllocations.length} ${line.draft.manualAllocations.length == 1 ? 'lote' : 'lotes'})'
        : 'Automático (FIFO)';
    final hasShortage = (preview?.pendingQuantity ?? 0) > 0;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: isSaving ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            '${product.nombreCanonico} ($unit)',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          preview != null
                              ? '~${formatBs(preview!.netCents)}'
                              : qtyLabel,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: hasShortage
                                ? colorScheme.error
                                : colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$qtyLabel · $modeLabel · $originLabel',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (isManual || hasShortage || line.draft.allowCommonPrepaid) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (isManual)
                            StatusBadge(
                              label: originLabel,
                              backgroundColor: colorScheme.primaryContainer,
                              foregroundColor: colorScheme.onPrimaryContainer,
                            ),
                          if (line.draft.allowCommonPrepaid)
                            StatusBadge(
                              label: 'Prepagado común',
                              backgroundColor: semantic.neutralBg,
                              foregroundColor: semantic.neutralFg,
                            ),
                          if (hasShortage)
                            StatusBadge(
                              icon: Icons.warning_amber_rounded,
                              label:
                                  'Falta ${formatQuantityValue(preview!.pendingQuantity, unit: unit)}',
                              backgroundColor: colorScheme.errorContainer,
                              foregroundColor: colorScheme.onErrorContainer,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Quitar insumo',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: isSaving ? null : onRemove,
                icon: Icon(
                  Icons.delete_outline,
                  size: 18,
                  color: colorScheme.error,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApplicationStickySummaryBar extends StatelessWidget {
  const _ApplicationStickySummaryBar({
    required this.itemCount,
    required this.isLoading,
    required this.errorMessage,
    required this.previews,
    required this.onTap,
  });

  final int itemCount;
  final bool isLoading;
  final String? errorMessage;
  final List<ApplicationItemPreview>? previews;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    var totalNetCents = 0;
    var hasShortage = false;
    final current = previews;
    if (current != null) {
      for (final item in current) {
        totalNetCents = ScaledDecimal.safeAdd(
          totalNetCents,
          item.netCents,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
        if (item.pendingQuantity > 0) {
          hasShortage = true;
        }
      }
    }

    final hasError = errorMessage != null;
    final bgColor = (hasError || hasShortage)
        ? colorScheme.errorContainer
        : (current != null
              ? semantic.successBg
              : colorScheme.surfaceContainerHigh);
    final fgColor = (hasError || hasShortage)
        ? colorScheme.onErrorContainer
        : (current != null
              ? semantic.successFg
              : colorScheme.onSurfaceVariant);

    final countLabel = itemCount == 1 ? '1 insumo' : '$itemCount insumos';
    final label = hasError
        ? '$countLabel · Revisar stock'
        : current == null
        ? (isLoading
              ? '$countLabel · Calculando...'
              : '$countLabel · Completa datos para estimar')
        : '$countLabel · Neto est.: ${formatBs(totalNetCents)}';

    return Material(
      color: bgColor,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fgColor,
                  ),
                ),
              ),
              if (current != null && !hasError) ...[
                const SizedBox(width: 8),
                StatusBadge(
                  label: hasShortage ? 'Con faltante' : 'Ver capas',
                  backgroundColor: hasShortage
                      ? colorScheme.error
                      : colorScheme.primary,
                  foregroundColor: hasShortage
                      ? colorScheme.onError
                      : colorScheme.onPrimary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
