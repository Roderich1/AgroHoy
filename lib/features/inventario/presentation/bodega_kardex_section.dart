import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/paginated_list_view.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../aplicaciones/presentation/application_detail_sheet.dart';
import '../../aplicaciones/presentation/seed_treatments_sheet.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../../compras/data/compras_repository.dart';
import '../../compras/presentation/purchase_detail_sheet.dart';
import '../data/inventario_repository.dart';
import 'bodega_providers.dart';
import 'bodega_stock_section.dart' show normalizeBodegaSearch;

/// Displays campaign kardex ledger movements enriched with purchase,
/// application/seed-treatment, stock-layer provenance, and physical-count
/// context, plus live search and direct navigation to each origin record.
class BodegaKardexSection extends ConsumerWidget {
  const BodegaKardexSection({
    super.key,
    required this.campaignId,
    this.searchQuery = '',
    this.selectedProductId,
    this.selectedType,
    this.includeTechnicalMarkers = false,
    this.onClearSearch,
    this.onClearFilters,
  });

  final String campaignId;
  final String searchQuery;
  final String? selectedProductId;
  final String? selectedType;
  final bool includeTechnicalMarkers;
  final VoidCallback? onClearSearch;
  final VoidCallback? onClearFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products =
        ref.watch(productosStreamProvider).value ?? const <Producto>[];
    final catalogItems =
        ref.watch(catalogoStreamProvider('')).value ??
        const <ProductoWithAliases>[];
    final layersAsync = ref.watch(stockLayersProvider(campaignId));
    final productsById = <String, Producto>{
      for (final product in products) product.id: product,
    };
    final aliasesByProductId = <String, List<String>>{
      for (final entry in catalogItems)
        entry.producto.id: entry.aliases.map((a) => a.alias).toList(),
    };
    final effectiveProductId =
        selectedProductId != null && productsById.containsKey(selectedProductId)
        ? selectedProductId
        : null;
    final effectiveType =
        selectedType != null &&
            KardexMovementTypes.filterableValues.contains(selectedType)
        ? selectedType
        : null;

    final kardexAsync = ref.watch(
      enrichedKardexStreamProvider((
        campaignId: campaignId,
        productId: effectiveProductId,
        type: effectiveType,
        includeTechnicalMarkers: includeTechnicalMarkers,
      )),
    );
    final normalizedQuery = normalizeBodegaSearch(searchQuery);
    final hasFilters =
        effectiveProductId != null ||
        effectiveType != null ||
        includeTechnicalMarkers ||
        normalizedQuery.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text(
            'Movimientos (Kardex)',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: kardexAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar kardex',
              message: mapDatabaseErrorMessage(error),
            ),
            data: (details) {
              final filtered = normalizedQuery.isEmpty
                  ? details
                  : details
                        .where((detail) {
                          final movement = detail.movement;
                          final product = productsById[movement.productoId];
                          final aliases =
                              aliasesByProductId[movement.productoId] ??
                              const <String>[];
                          final candidates = <String?>[
                            product?.nombreCanonico,
                            ...aliases,
                            kardexMovementTypeLabel(movement.tipo),
                            movement.tipo,
                            detail.purchaseNoteNumber,
                            detail.supplierName,
                            detail.producerName,
                            detail.plotName,
                            detail.stageName,
                            detail.lotOwnerName,
                            detail.lotSourceNoteNumber,
                            detail.lotSourceSupplierName,
                            detail.primaryContextLine,
                            detail.lotProvenanceLine,
                            detail.cleanNotes,
                            movement.referenciaTabla,
                          ];
                          for (final field in candidates) {
                            if (field != null &&
                                field.isNotEmpty &&
                                normalizeBodegaSearch(
                                  field,
                                ).contains(normalizedQuery)) {
                              return true;
                            }
                          }
                          return false;
                        })
                        .toList(growable: false);
              if (filtered.isEmpty) {
                return EmptyStateView(
                  icon: Icons.history_outlined,
                  title: hasFilters
                      ? 'Sin movimientos para los filtros'
                      : 'Kardex sin movimientos',
                  message: hasFilters
                      ? 'Prueba cambiando la búsqueda, el producto o el tipo de movimiento.'
                      : 'Los ingresos y salidas de inventario aparecerán aquí.',
                  action: hasFilters
                      ? OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () {
                            if (onClearFilters != null) {
                              onClearFilters!();
                            } else {
                              onClearSearch?.call();
                            }
                          },
                          icon: const Icon(Icons.filter_alt_off_outlined),
                          label: const Text('Limpiar filtros'),
                        )
                      : null,
                );
              }

              Widget? summaryHeader;
              if (effectiveProductId != null) {
                final selectedProduct = productsById[effectiveProductId];
                final unit = selectedProduct?.unidad ?? '';
                var inflows = 0;
                var outflows = 0;
                for (final detail in filtered) {
                  final qty = detail.movement.cantidadSigned;
                  if (qty > 0) {
                    inflows = ScaledDecimal.safeAdd(
                      inflows,
                      qty,
                      minValue: 0,
                      maxValue: ScaledDecimal.maxQuantityScale4,
                    );
                  } else if (qty < 0) {
                    outflows = ScaledDecimal.safeAdd(
                      outflows,
                      -qty,
                      minValue: 0,
                      maxValue: ScaledDecimal.maxQuantityScale4,
                    );
                  }
                }
                var available = 0;
                final layers = layersAsync.value ?? const <LoteStock>[];
                for (final lot in layers) {
                  if (lot.productoId == effectiveProductId) {
                    available = ScaledDecimal.safeAdd(
                      available,
                      lot.cantidadDisponible,
                      minValue: 0,
                      maxValue: ScaledDecimal.maxQuantityScale4,
                    );
                  }
                }
                summaryHeader = _ProductFlowSummaryCard(
                  inflowsScale4: inflows,
                  outflowsScale4: outflows,
                  availableScale4: available,
                  unit: unit,
                );
              }

              return Column(
                children: [
                  if (summaryHeader != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: summaryHeader,
                    ),
                  Expanded(
                    child: PaginatedListView<KardexMovementDetail>(
                      items: filtered,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                      spacing: 8,
                      itemBuilder: (context, detail, _) => _KardexMovementCard(
                        detail: detail,
                        product: productsById[detail.movement.productoId],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ProductFlowSummaryCard extends StatelessWidget {
  const _ProductFlowSummaryCard({
    required this.inflowsScale4,
    required this.outflowsScale4,
    required this.availableScale4,
    required this.unit,
  });

  final int inflowsScale4;
  final int outflowsScale4;
  final int availableScale4;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return Card(
      color: colorScheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Wrap(
          spacing: 14,
          runSpacing: 6,
          alignment: WrapAlignment.spaceBetween,
          children: [
            _FlowMetric(
              label: 'Entradas',
              value: formatSignedQuantity(inflowsScale4, unit: unit),
              color: semantic.successFg,
            ),
            _FlowMetric(
              label: 'Salidas',
              value: outflowsScale4 > 0
                  ? formatSignedQuantity(-outflowsScale4, unit: unit)
                  : formatScaledQuantity(0, unit: unit),
              color: semantic.dangerFg,
            ),
            _FlowMetric(
              label: 'Disponible',
              value: formatScaledQuantity(availableScale4, unit: unit),
              color: colorScheme.onSurface,
            ),
          ],
        ),
      ),
    );
  }
}

class _FlowMetric extends StatelessWidget {
  const _FlowMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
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
            fontWeight: FontWeight.w700,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _KardexMovementCard extends ConsumerWidget {
  const _KardexMovementCard({required this.detail, this.product});

  final KardexMovementDetail detail;
  final Producto? product;

  Future<void> _openMovementOrigin(BuildContext context, WidgetRef ref) async {
    if (detail.purchaseNoteId != null) {
      final summary = await ComprasRepository(
        ref.read(appDatabaseProvider),
      ).getPurchaseNoteSummary(detail.purchaseNoteId!);
      if (!context.mounted) {
        return;
      }
      if (summary == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('No se encontró la nota de compra origen.'),
            ),
          );
        return;
      }
      await showPurchaseDetailSheet(context, summary: summary);
      return;
    }

    if (detail.seedTreatmentId != null) {
      await showSeedTreatmentDetailSheet(context, detail.seedTreatmentId!);
      return;
    }

    if (detail.applicationId != null) {
      await showApplicationDetail(context, detail.applicationId!);
      return;
    }

    if (detail.movement.tipo == KardexMovementTypes.saldoInicial &&
        detail.lotInitialQtyScale4 != null) {
      await _showInitialBalanceInfoSheet(context, detail, product);
      return;
    }

    if (detail.physicalCountId != null) {
      await _showPhysicalCountInfoSheet(context, detail, product);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final movement = detail.movement;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final unit = product?.unidad ?? '';
    final isPositive = movement.cantidadSigned > 0;
    final isNegative = movement.cantidadSigned < 0;
    final qtyText = formatSignedQuantity(movement.cantidadSigned, unit: unit);
    final unitCostText = formatUnitCostBs(movement.costoUnitBs);
    final dateText = formatKardexTimestamp(movement.fechaMovimiento);
    final primaryContext = detail.primaryContextLine;
    final lotProvenance = detail.lotProvenanceLine;
    final cleanNotes = detail.cleanNotes;
    final showNotes =
        cleanNotes != null &&
        cleanNotes.isNotEmpty &&
        cleanNotes != primaryContext;
    final isNullLotReturn =
        movement.tipo == KardexMovementTypes.devolucion &&
        movement.loteStockId == null;

    final iconColor = isPositive
        ? semantic.successFg
        : isNegative
        ? semantic.warningFg
        : colorScheme.onSurfaceVariant;
    final iconData = isPositive
        ? Icons.south_west_rounded
        : isNegative
        ? Icons.north_east_rounded
        : Icons.sync_alt_rounded;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: detail.canOpenOrigin
            ? () => _openMovementOrigin(context, ref)
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SoftIconBox(
                icon: iconData,
                color: iconColor,
                size: 36,
                iconSize: 18,
                borderRadius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            product?.nombreCanonico ?? movement.productoId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          qtyText,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: isPositive
                                ? semantic.successFg
                                : isNegative
                                ? semantic.dangerFg
                                : colorScheme.onSurface,
                          ),
                        ),
                        if (detail.canOpenOrigin) ...[
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          kardexMovementTypeLabel(movement.tipo),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (primaryContext != null)
                          Text(
                            '· $primaryContext',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          dateText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          'Costo unit.: Bs $unitCostText',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (isNullLotReturn)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: semantic.neutralBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Sin ajuste de bodega',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: semantic.neutralFg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (lotProvenance != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        lotProvenance,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (showNotes) ...[
                      const SizedBox(height: 3),
                      Text(
                        cleanNotes,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showInitialBalanceInfoSheet(
  BuildContext context,
  KardexMovementDetail detail,
  Producto? product,
) {
  final unit = product?.unidad ?? '';
  final owner = detail.lotOwnerName ?? 'Bodega común';
  final notes = detail.cleanNotes;

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) => _ReadOnlyInfoSheet(
      title: 'Detalle de saldo inicial',
      rows: [
        ('Producto', product?.nombreCanonico ?? detail.movement.productoId),
        ('Propietario', owner),
        if (detail.lotEntryDate != null)
          ('Fecha de ingreso', detail.lotEntryDate!),
        (
          'Cantidad inicial',
          formatScaledQuantity(detail.lotInitialQtyScale4!, unit: unit),
        ),
        if (detail.lotAvailableQtyScale4 != null)
          (
            'Disponible actual',
            formatScaledQuantity(detail.lotAvailableQtyScale4!, unit: unit),
          ),
        ('Costo unitario', 'Bs ${formatUnitCostBs(detail.movement.costoUnitBs)}'),
        if (notes != null && notes.isNotEmpty) ('Observaciones', notes),
      ],
    ),
  );
}

Future<void> _showPhysicalCountInfoSheet(
  BuildContext context,
  KardexMovementDetail detail,
  Producto? product,
) {
  final unit = product?.unidad ?? '';
  final notes = detail.cleanNotes;
  final lotSource = detail.lotProvenanceLine;

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (sheetContext) => _ReadOnlyInfoSheet(
      title: 'Detalle de ajuste por conteo',
      rows: [
        ('Producto', product?.nombreCanonico ?? detail.movement.productoId),
        if (detail.physicalCountDate != null)
          ('Fecha de conteo', detail.physicalCountDate!),
        if (detail.physicalCountTheoreticalScale4 != null)
          (
            'Cantidad teórica',
            formatScaledQuantity(
              detail.physicalCountTheoreticalScale4!,
              unit: unit,
            ),
          ),
        if (detail.physicalCountPhysicalScale4 != null)
          (
            'Cantidad física',
            formatScaledQuantity(
              detail.physicalCountPhysicalScale4!,
              unit: unit,
            ),
          ),
        if (detail.physicalCountDeltaScale4 != null)
          (
            'Desvío total',
            formatSignedQuantity(detail.physicalCountDeltaScale4!, unit: unit),
          ),
        (
          'Ajuste en este lote',
          formatSignedQuantity(detail.movement.cantidadSigned, unit: unit),
        ),
        if (lotSource != null) ('Capa afectada', lotSource),
        if (notes != null && notes.isNotEmpty) ('Observaciones', notes),
      ],
    ),
  );
}

class _ReadOnlyInfoSheet extends StatelessWidget {
  const _ReadOnlyInfoSheet({required this.title, required this.rows});

  final String title;
  final List<(String label, String value)> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(height: 12, color: colorScheme.outlineVariant),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(
                      rows[i].$1,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 3,
                    child: Text(
                      rows[i].$2,
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      ),
    );
  }
}
