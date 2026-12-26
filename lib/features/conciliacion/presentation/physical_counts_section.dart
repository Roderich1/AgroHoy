import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../campanas/domain/campana_models.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../data/conciliacion_repository.dart';
import 'physical_count_sheet.dart';

final conciliacionRepositoryProvider = Provider<ConciliacionRepository>((ref) {
  return ConciliacionRepository(ref.watch(appDatabaseProvider));
});

final physicalReconciliationProvider = StreamProvider.autoDispose
    .family<List<PhysicalReconciliationItem>, String>((ref, campaignId) {
      return ref
          .watch(conciliacionRepositoryProvider)
          .watchPhysicalReconciliation(campaignId);
    });

/// Active/historic campaign physical counts and stock reconciliation section.
class PhysicalCountsSection extends ConsumerStatefulWidget {
  const PhysicalCountsSection({super.key, required this.campaign});

  final Campana campaign;

  @override
  ConsumerState<PhysicalCountsSection> createState() =>
      _PhysicalCountsSectionState();
}

class _PhysicalCountsSectionState extends ConsumerState<PhysicalCountsSection> {
  String? _inlineNotice;

  bool get _isClosed => widget.campaign.estado == CampanaEstados.cerrada;

  Future<void> _openCountSheet({String? initialProductId}) async {
    if (_isClosed) {
      setState(() {
        _inlineNotice = 'La campaña está cerrada: los conteos históricos son de solo lectura.';
      });
      return;
    }

    final catalogItems =
        ref.read(catalogoStreamProvider('')).value ??
        const <ProductoWithAliases>[];
    if (catalogItems.isEmpty) {
      setState(() {
        _inlineNotice = 'Registra al menos un producto en el Catálogo antes de cargar conteos físicos.';
      });
      return;
    }

    if (_inlineNotice != null) {
      setState(() => _inlineNotice = null);
    }

    await showPhysicalCountSheet(
      context,
      campaignId: widget.campaign.id,
      catalogItems: catalogItems,
      initialProductId: initialProductId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final reportAsync = ref.watch(
      physicalReconciliationProvider(widget.campaign.id),
    );
    // Keep catalog warm for product search/dropdown inside Registrar conteo.
    ref.watch(catalogoStreamProvider(''));

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Conteos físicos',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_isClosed)
              _WidthSafeBadge(
                icon: Icons.lock_outline,
                label: 'Solo lectura',
                backgroundColor: colorScheme.surfaceContainerHighest,
                foregroundColor: colorScheme.onSurfaceVariant,
              )
            else
              FilledButton.tonalIcon(
                onPressed: () => _openCountSheet(),
                icon: const Icon(Icons.fact_check_outlined, size: 18),
                label: const Text('Registrar conteo'),
              ),
          ],
        ),
        if (_isClosed) ...[
          const SizedBox(height: 10),
          _InlineNoticeCard(
            icon: Icons.lock_outline,
            message:
                'Campaña cerrada: los conteos físicos históricos son de solo '
                'lectura y no admiten nuevos registros.',
            backgroundColor: colorScheme.surfaceContainerHigh,
            foregroundColor: colorScheme.onSurfaceVariant,
          ),
        ],
        if (_inlineNotice != null) ...[
          const SizedBox(height: 10),
          _InlineNoticeCard(
            icon: Icons.info_outline,
            message: _inlineNotice!,
            backgroundColor: colorScheme.secondaryContainer,
            foregroundColor: colorScheme.onSecondaryContainer,
            onDismiss: () => setState(() => _inlineNotice = null),
          ),
        ],
        const SizedBox(height: 12),
        reportAsync.when(
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => EmptyStateView(
            icon: Icons.error_outline,
            title: 'Error al cargar conteos físicos',
            message: mapConciliacionErrorMessage(error),
          ),
          data: (items) {
            if (items.isEmpty) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: EmptyStateView(
                    icon: Icons.inventory_2_outlined,
                    title: 'Sin stock ni conteos todavía',
                    message: _isClosed
                        ? 'Esta campaña cerrada no tiene productos en stock ni conteos registrados.'
                        : 'Registra compras, saldos iniciales o toca "Registrar conteo" para conciliar existencias.',
                  ),
                ),
              );
            }

            final countedItems = items.where((item) => item.isCounted).toList();
            var totalPhysicalCents = 0;
            for (final item in countedItems) {
              totalPhysicalCents = ScaledDecimal.safeAdd(
                totalPhysicalCents,
                item.physicalValueCents ?? 0,
                minValue: 0,
                maxValue: ScaledDecimal.maxCentsScale2,
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _WidthSafeBadge(
                      label: 'Contados: ${countedItems.length}/${items.length}',
                      backgroundColor: colorScheme.secondaryContainer,
                      foregroundColor: colorScheme.onSecondaryContainer,
                    ),
                    _WidthSafeBadge(
                      label: countedItems.isEmpty
                          ? 'Sin conteos valorados'
                          : 'Valor físico: Bs ${_formatCents(totalPhysicalCents)}',
                      backgroundColor: countedItems.isEmpty
                          ? colorScheme.surfaceContainerHighest
                          : colorScheme.primaryContainer,
                      foregroundColor: countedItems.isEmpty
                          ? colorScheme.onSurfaceVariant
                          : colorScheme.onPrimaryContainer,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _PhysicalReconciliationCard(
                    item: items[i],
                    canRecordCount: !_isClosed,
                    onRecordCount: () =>
                        _openCountSheet(initialProductId: items[i].productId),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _PhysicalReconciliationCard extends StatelessWidget {
  const _PhysicalReconciliationCard({
    required this.item,
    required this.canRecordCount,
    required this.onRecordCount,
  });

  final PhysicalReconciliationItem item;
  final bool canRecordCount;
  final VoidCallback onRecordCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final unit = item.unit;

    final effectiveDeviation = item.hasLiveStockChangedSinceCount
        ? item.liveDeviationQuantity
        : item.capturedDeviationQuantity;
    final effectiveStatus = PhysicalReconciliationItem.classifyDeviation(
      effectiveDeviation,
    );

    final badgeStyle = _deviationBadgeStyle(
      context,
      status: effectiveStatus,
      deviation: effectiveDeviation,
      unit: unit,
      isLiveComparison: item.hasLiveStockChangedSinceCount,
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.productName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.isCounted
                            ? 'Último conteo: ${item.countDate}'
                            : 'Sin conteo físico registrado',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: _WidthSafeBadge(
                    icon: badgeStyle.icon,
                    label: badgeStyle.label,
                    backgroundColor: badgeStyle.backgroundColor,
                    foregroundColor: badgeStyle.foregroundColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                _MetricBlock(
                  label: 'Contado',
                  value: item.isCounted
                      ? _formatQty(item.physicalQuantity!, unit)
                      : 'No contado',
                  highlight: item.isCounted,
                ),
                _MetricBlock(
                  label: 'Inicial',
                  value: _formatQty(item.initialStock, unit),
                ),
                _MetricBlock(
                  label: 'Recibido',
                  value: _formatQty(item.receivedPurchases, unit),
                ),
                if (item.returnedQuantity > 0)
                  _MetricBlock(
                    label: 'Devuelto',
                    value: _formatQty(item.returnedQuantity, unit),
                  ),
                _MetricBlock(
                  label: 'Neto',
                  value: _formatQty(item.netPurchases, unit),
                ),
                _MetricBlock(
                  label: 'Aplicado',
                  value: _formatQty(item.totalApplied, unit),
                ),
                _MetricBlock(
                  label: 'Restante',
                  value: _formatQty(item.liveTheoreticalQuantity, unit),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                _MetricBlock(
                  label: 'Valoración física',
                  value: item.physicalValueCents != null
                      ? 'Bs ${_formatCents(item.physicalValueCents!)}'
                      : 'Sin valoración',
                  highlight: item.physicalValueCents != null,
                ),
                _MetricBlock(
                  label: 'Precio ref.',
                  value: item.referenceUnitCost != null
                      ? 'Bs ${_formatUnitCost(item.referenceUnitCost!)}/$unit'
                      : 'Sin precio ref.',
                ),
                _MetricBlock(
                  label: 'Valor teórico',
                  value: 'Bs ${_formatCents(item.liveTheoreticalValueCents)}',
                ),
              ],
            ),
            if (item.hasLiveStockChangedSinceCount) ...[
              const SizedBox(height: 12),
              _InlineNoticeCard(
                icon: Icons.sync_problem_outlined,
                message: _liveChangeNotice(item),
                backgroundColor: colorScheme.secondaryContainer,
                foregroundColor: colorScheme.onSecondaryContainer,
              ),
            ],
            if (item.countNotes != null && item.countNotes!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Nota: ${item.countNotes!}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (canRecordCount) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: onRecordCount,
                  icon: const Icon(Icons.edit_note_outlined, size: 18),
                  label: Text(item.isCounted ? 'Nuevo conteo' : 'Contar'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _liveChangeNotice(PhysicalReconciliationItem item) {
    final unit = item.unit;
    final capturedTheo = _formatQty(item.capturedTheoreticalQuantity!, unit);
    final capturedDev = _formatSignedQty(item.capturedDeviationQuantity!, unit);
    final liveTheo = _formatQty(item.liveTheoreticalQuantity, unit);
    final liveDiff = item.liveDeviationQuantity!;
    final comparison = item.differsFromLiveStock
        ? 'diferencia vs. restante actual: ${_formatSignedQty(liveDiff, unit)}'
        : 'el conteo coincide ahora con el restante actual';
    return 'Stock modificado desde el conteo (${item.countDate}): teórico al '
        'conteo $capturedTheo (desvío $capturedDev); restante actual $liveTheo '
        '($comparison). Registro informativo, no ajusta stock.';
  }
}

typedef _BadgeStyle = ({
  String label,
  IconData? icon,
  Color backgroundColor,
  Color foregroundColor,
});

_BadgeStyle _deviationBadgeStyle(
  BuildContext context, {
  required PhysicalDeviationStatus status,
  required int? deviation,
  required String unit,
  required bool isLiveComparison,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  final prefix = isLiveComparison ? 'Desvío actual' : 'Desvío';
  switch (status) {
    case PhysicalDeviationStatus.uncounted:
      return (
        label: 'Sin conteo',
        icon: Icons.help_outline,
        backgroundColor: colorScheme.surfaceContainerHighest,
        foregroundColor: colorScheme.onSurfaceVariant,
      );
    case PhysicalDeviationStatus.shortage:
      return (
        label: '$prefix: ${_formatSignedQty(deviation!, unit)}',
        icon: Icons.warning_amber_rounded,
        backgroundColor: colorScheme.errorContainer,
        foregroundColor: colorScheme.onErrorContainer,
      );
    case PhysicalDeviationStatus.surplus:
      return (
        label: '$prefix: ${_formatSignedQty(deviation!, unit)}',
        icon: Icons.info_outline,
        backgroundColor: colorScheme.tertiaryContainer,
        foregroundColor: colorScheme.onTertiaryContainer,
      );
    case PhysicalDeviationStatus.matched:
      return (
        label: isLiveComparison
            ? 'Sin desvío actual (0 $unit)'
            : 'Sin desvío (0 $unit)',
        icon: Icons.check_circle_outline,
        backgroundColor: colorScheme.primaryContainer,
        foregroundColor: colorScheme.onPrimaryContainer,
      );
  }
}

class _MetricBlock extends StatelessWidget {
  const _MetricBlock({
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

class _InlineNoticeCard extends StatelessWidget {
  const _InlineNoticeCard({
    required this.icon,
    required this.message,
    required this.backgroundColor,
    required this.foregroundColor,
    this.onDismiss,
  });

  final IconData icon;
  final String message;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
              style: theme.textTheme.bodySmall?.copyWith(
                color: foregroundColor,
              ),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              tooltip: 'Ocultar aviso',
              onPressed: onDismiss,
              icon: Icon(Icons.close, size: 16, color: foregroundColor),
            ),
        ],
      ),
    );
  }
}

class _WidthSafeBadge extends StatelessWidget {
  const _WidthSafeBadge({
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    this.icon,
  });

  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: foregroundColor),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: foregroundColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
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

String _formatUnitCost(int priceScale4) {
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
