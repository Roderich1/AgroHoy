part of 'seed_treatments_sheet.dart';

class _CompactSeedLineCard extends StatelessWidget {
  const _CompactSeedLineCard({
    required this.line,
    required this.basis,
    required this.preview,
    required this.isSaving,
    required this.onTap,
    required this.onRemove,
  });

  final _CompactSeedDraftLine line;
  final SeedTreatmentBasis? basis;
  final SeedTreatmentItemPreview? preview;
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
    final isFixed = line.draft.mode == SeedTreatmentCalculationModes.cantidadFija;

    int? derivedQty = preview?.quantityScale4;
    if (derivedQty == null) {
      if (isFixed) {
        derivedQty = line.draft.quantityScale4;
      } else if (basis != null && line.draft.dosePerTonneScale6 != null) {
        try {
          derivedQty = basis!.quantityForDose(line.draft.dosePerTonneScale6!);
        } catch (_) {
          derivedQty = null;
        }
      }
    }

    final qtyLabel = derivedQty != null
        ? formatQuantityValue(derivedQty, unit: unit)
        : '?';
    final modeLabel = isFixed
        ? 'Cantidad fija'
        : '${ScaledDecimal.format(line.draft.dosePerTonneScale6 ?? 0, scale: ScaledDecimal.doseScale, trimTrailingZeros: true)} $unit/tn';
    final isManual = line.draft.manualAllocations.isNotEmpty;
    final originLabel = isManual
        ? 'Manual (${line.draft.manualAllocations.length} ${line.draft.manualAllocations.length == 1 ? 'lote' : 'lotes'})'
        : 'Automático (FIFO)';
    final hasShortage = (preview?.pendingQuantityScale4 ?? 0) > 0;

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
                            ApplicationStatusBadge(
                              label: originLabel,
                              backgroundColor: colorScheme.primaryContainer,
                              foregroundColor: colorScheme.onPrimaryContainer,
                            ),
                          if (line.draft.allowCommonPrepaid)
                            ApplicationStatusBadge(
                              label: 'Prepagado común',
                              backgroundColor: semantic.neutralBg,
                              foregroundColor: semantic.neutralFg,
                            ),
                          if (hasShortage)
                            ApplicationStatusBadge(
                              icon: Icons.warning_amber_rounded,
                              label:
                                  'Falta ${formatQuantityValue(preview!.pendingQuantityScale4, unit: unit)}',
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

class _SeedStickySummaryBar extends StatelessWidget {
  const _SeedStickySummaryBar({
    required this.itemCount,
    required this.basis,
    required this.isLoading,
    required this.errorMessage,
    required this.previews,
    required this.onTap,
  });

  final int itemCount;
  final SeedTreatmentBasis? basis;
  final bool isLoading;
  final String? errorMessage;
  final List<SeedTreatmentItemPreview>? previews;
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
        if (item.pendingQuantityScale4 > 0) {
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
    final tonnesPart = basis != null
        ? ' · ${formatSeedTonnesScale7(basis!.tonnesScale7)} tn'
        : '';
    final label = hasError
        ? '$countLabel$tonnesPart · Revisar stock'
        : current == null
        ? (isLoading
              ? '$countLabel$tonnesPart · Calculando...'
              : '$countLabel$tonnesPart')
        : '$countLabel$tonnesPart · Neto: ${formatBs(totalNetCents)}';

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
                ApplicationStatusBadge(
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

class _SeedFifoPreviewCard extends StatelessWidget {
  const _SeedFifoPreviewCard({
    required this.isLoading,
    required this.errorMessage,
    required this.previews,
    required this.previewProducts,
    required this.lines,
  });

  final bool isLoading;
  final String? errorMessage;
  final List<SeedTreatmentItemPreview>? previews;
  final List<Producto> previewProducts;
  final List<_CompactSeedDraftLine> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (errorMessage != null) {
      return ApplicationErrorBanner(message: errorMessage!);
    }

    final currentPreviews = previews;
    if (currentPreviews == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            if (isLoading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                Icons.layers_outlined,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isLoading
                    ? 'Calculando capas FIFO...'
                    : 'Completa lote, bolsas, peso por bolsa y dosis para ver la previsualización FIFO.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    var totalGrossCents = 0;
    var totalNetCents = 0;
    var hasShortage = false;
    for (final item in currentPreviews) {
      totalGrossCents = ScaledDecimal.safeAdd(
        totalGrossCents,
        item.grossCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalNetCents = ScaledDecimal.safeAdd(
        totalNetCents,
        item.netCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (item.pendingQuantityScale4 > 0) {
        hasShortage = true;
      }
    }

    final totalPrepaidCents = ScaledDecimal.safeSubtract(
      totalGrossCents,
      totalNetCents,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasShortage
            ? colorScheme.errorContainer
            : colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Previsualización FIFO',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: hasShortage
                        ? colorScheme.onErrorContainer
                        : colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              ApplicationStatusBadge(
                label: hasShortage ? 'Con faltante' : 'Stock cubierto',
                icon: hasShortage
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline,
                backgroundColor: hasShortage
                    ? colorScheme.error
                    : colorScheme.primary,
                foregroundColor: hasShortage
                    ? colorScheme.onError
                    : colorScheme.onPrimary,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              ApplicationMetricItem(
                label: 'Bruto',
                value: formatBs(totalGrossCents),
              ),
              ApplicationMetricItem(
                label: 'Prepagado',
                value: formatBs(totalPrepaidCents),
              ),
              ApplicationMetricItem(
                label: 'Neto',
                value: formatBs(totalNetCents),
                highlight: !hasShortage,
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < currentPreviews.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _SeedPreviewItemCard(
              preview: currentPreviews[i],
              product: i < previewProducts.length ? previewProducts[i] : null,
              policy: i < lines.length
                  ? lines[i].draft.shortagePolicy
                  : StockShortagePolicy.block,
            ),
          ],
        ],
      ),
    );
  }
}

class _SeedPreviewItemCard extends StatelessWidget {
  const _SeedPreviewItemCard({
    required this.preview,
    required this.product,
    required this.policy,
  });

  final SeedTreatmentItemPreview preview;
  final Producto? product;
  final StockShortagePolicy policy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final unit = product?.unidad;
    final name = product?.nombreCanonico ?? preview.productId;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '$name • ${formatQuantityValue(preview.quantityScale4, unit: unit)}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                formatBs(preview.netCents),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colorScheme.primary,
                ),
              ),
            ],
          ),
          if (preview.consumptions.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final consumption in preview.consumptions)
              Text(
                '${consumption.originLabel}: '
                '${formatQuantityValue(consumption.quantity, unit: unit)} × '
                'Bs ${formatUnitCostBs(consumption.unitCost)} = '
                '${formatBs(consumption.grossCents)}'
                '${consumption.isPrepaid ? ' (Prepagado: Bs 0.00)' : ''}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
          ],
          if (preview.pendingQuantityScale4 > 0) ...[
            const SizedBox(height: 6),
            Text(
              policy == StockShortagePolicy.block
                  ? 'Faltante sin costear: ${formatQuantityValue(preview.pendingQuantityScale4, unit: unit)} — se bloqueará al guardar.'
                  : 'Faltante sin costear: ${formatQuantityValue(preview.pendingQuantityScale4, unit: unit)} — se registrará pendiente de factura.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
