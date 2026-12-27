part of 'purchase_form_sheet.dart';

class _CompactPurchaseLineCard extends StatelessWidget {
  const _CompactPurchaseLineCard({
    required this.line,
    required this.exchangeRateScale4,
    required this.isSaving,
    required this.canSplit,
    required this.onTap,
    required this.onSplit,
    required this.onRemove,
  });

  final PurchaseItemDraftData line;
  final int? exchangeRateScale4;
  final bool isSaving;
  final bool canSplit;
  final VoidCallback onTap;
  final VoidCallback onSplit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final product = line.selectedProduct;
    final unit = product?.unidad ?? 'und';
    final displayTitle = product != null
        ? '${product.nombreCanonico} (${product.unidad})'
        : (line.readName != null && line.readName!.trim().isNotEmpty
              ? line.readName!.trim()
              : 'Producto sin seleccionar');

    final qty = ScaledDecimal.tryParseLocale(
      line.quantityText,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    final price = ScaledDecimal.tryParseLocale(
      line.priceText,
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
    final isUsd = line.currency == PurchaseCurrencies.usd;
    final missingThirdParty =
        line.destination == PurchaseDestinations.terceroPorCobrar &&
        line.thirdPartyName.trim().isEmpty;
    final needsReview =
        product == null ||
        qty == null ||
        price == null ||
        missingThirdParty ||
        (isUsd && exchangeRateScale4 == null);

    int? subtotalCents;
    int? unitBsScale4;
    if (qty != null && price != null && (!isUsd || exchangeRateScale4 != null)) {
      try {
        unitBsScale4 = PurchaseDraft.unitPriceBs(
          unitPriceOriginal: price,
          currency: line.currency,
          exchangeRate: isUsd ? exchangeRateScale4! : 10000,
        );
        subtotalCents = ScaledDecimal.rescaleBigInt(
          BigInt.from(qty) * BigInt.from(unitBsScale4),
          fromScale: ScaledDecimal.quantityScale + ScaledDecimal.priceScale,
          toScale: ScaledDecimal.centsScale,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
      } on RangeError {
        subtotalCents = null;
      } on ArgumentError {
        subtotalCents = null;
      }
    }

    final qtyLabel = qty != null
        ? '${formatQuantityValue(qty)} $unit'
        : (line.quantityText.trim().isEmpty ? '?' : line.quantityText.trim());
    final priceLabel = price != null
        ? (isUsd
              ? '\$us ${ScaledDecimal.format(price, scale: ScaledDecimal.priceScale, trimTrailingZeros: true).replaceAll('.', ',')}'
              : 'Bs ${ScaledDecimal.format(price, scale: ScaledDecimal.priceScale, trimTrailingZeros: true).replaceAll('.', ',')}')
        : '?';
    final bsEquivSuffix = isUsd && unitBsScale4 != null
        ? ' (Bs ${ScaledDecimal.format(ScaledDecimal.rescaleBigInt(BigInt.from(unitBsScale4), fromScale: ScaledDecimal.priceScale, toScale: ScaledDecimal.centsScale, maxValue: ScaledDecimal.maxCentsScale2), scale: ScaledDecimal.centsScale).replaceAll('.', ',')})'
        : '';

    final destLabel = line.destination == PurchaseDestinations.terceroPorCobrar
        ? (line.thirdPartyName.trim().isEmpty
              ? 'Tercero (sin nombre)'
              : 'Tercero: ${line.thirdPartyName.trim()}')
        : purchaseDestinationLabel(line.destination);
    final deliveryLabel = line.deliveryState == PurchaseDeliveryStates.recibido
        ? 'Recibido'
        : 'Por recoger';

    final hasOcrWarnings = line.ocrWarnings.isNotEmpty;
    final readSubtotal = line.readSubtotalText?.trim();
    final hasReadSubtotal = readSubtotal != null && readSubtotal.isNotEmpty;
    final currencySymbol = isUsd ? '\$us' : 'Bs';

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: hasOcrWarnings
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: semantic.warningFg.withValues(alpha: 0.55),
                width: 1.5,
              ),
            )
          : null,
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
                            displayTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (needsReview)
                          StatusBadge(
                            label: product == null ? 'Revisar' : 'Falta dato',
                            backgroundColor: semantic.warningBg,
                            foregroundColor: semantic.warningFg,
                          )
                        else if (subtotalCents != null)
                          Text(
                            'Bs ${formatMoneyBs(subtotalCents)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colorScheme.primary,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$qtyLabel × $priceLabel$bsEquivSuffix',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '$destLabel · $deliveryLabel',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (line.saveAlias && product != null)
                          StatusBadge(
                            label: 'Guardar alias',
                            backgroundColor: colorScheme.primaryContainer,
                            foregroundColor: colorScheme.onPrimaryContainer,
                          ),
                      ],
                    ),
                    if (hasOcrWarnings) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: semantic.warningBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 14,
                              color: semantic.warningFg,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                '${line.ocrWarnings.join(' · ')}'
                                '${hasReadSubtotal ? ' · Leído: $currencySymbol $readSubtotal' : ''}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: semantic.warningFg,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Dividir',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: (!isSaving && canSplit) ? onSplit : null,
                icon: const Icon(Icons.call_split, size: 18),
              ),
              IconButton(
                tooltip: 'Quitar línea',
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

class _PurchaseStickySummaryBar extends StatelessWidget {
  const _PurchaseStickySummaryBar({
    required this.itemCount,
    required this.preview,
    required this.onTap,
  });

  final int itemCount;
  final PurchasePreviewResult? preview;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final current = preview;
    final hasDiscrepancy = current?.hasDiscrepancy ?? false;

    final bgColor = current == null
        ? colorScheme.surfaceContainerHigh
        : (hasDiscrepancy ? colorScheme.errorContainer : semantic.successBg);
    final fgColor = current == null
        ? colorScheme.onSurfaceVariant
        : (hasDiscrepancy ? colorScheme.onErrorContainer : semantic.successFg);

    final itemsLabel = itemCount == 1 ? '1 ítem' : '$itemCount ítems';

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
                  current == null
                      ? '$itemsLabel · Agrega datos para calcular'
                      : '$itemsLabel · Calc: Bs ${formatMoneyBs(current.calculatedCents)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fgColor,
                  ),
                ),
              ),
              if (current != null) ...[
                const SizedBox(width: 8),
                StatusBadge(
                  label: hasDiscrepancy
                      ? 'Dif: Bs ${formatMoneyBs(current.discrepancyCents)}'
                      : 'Cuadra',
                  backgroundColor: hasDiscrepancy
                      ? colorScheme.error
                      : colorScheme.primary,
                  foregroundColor: hasDiscrepancy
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
