import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../data/pending_shortages_repository.dart';
import 'bodega_providers.dart';
import 'pending_settlement_sheet.dart';

/// Displays active warehouse stock layers grouped by product, along with
/// open `PENDIENTE_FACTURA` shortages even when no stock layers remain.
class BodegaStockSection extends ConsumerWidget {
  const BodegaStockSection({
    super.key,
    required this.campaignId,
    required this.onCreateInitialBalance,
    this.searchQuery = '',
    this.onClearSearch,
    this.onViewProductMovements,
  });

  final String campaignId;
  final VoidCallback onCreateInitialBalance;
  final String searchQuery;
  final VoidCallback? onClearSearch;
  final ValueChanged<String>? onViewProductMovements;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layersAsync = ref.watch(stockLayersProvider(campaignId));
    final shortagesAsync = ref.watch(pendingShortagesProvider(campaignId));
    final products =
        ref.watch(productosStreamProvider).value ?? const <Producto>[];
    final catalogItems =
        ref.watch(catalogoStreamProvider('')).value ??
        const <ProductoWithAliases>[];
    final producers =
        ref.watch(productoresStreamProvider('')).value ?? const <Productor>[];

    if (layersAsync.isLoading || shortagesAsync.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (layersAsync.hasError) {
      return EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar stock',
        message: mapDatabaseErrorMessage(layersAsync.error!),
      );
    }
    if (shortagesAsync.hasError) {
      return EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar pendientes',
        message: mapDatabaseErrorMessage(shortagesAsync.error!),
      );
    }

    final layers = layersAsync.value ?? const <LoteStock>[];
    final shortages = shortagesAsync.value ?? const <PendingShortage>[];

    final productsById = <String, Producto>{
      for (final product in products) product.id: product,
    };
    final producersById = <String, Productor>{
      for (final producer in producers) producer.id: producer,
    };

    final aliasesByProductId = <String, List<String>>{
      for (final entry in catalogItems)
        entry.producto.id: entry.aliases.map((a) => a.alias).toList(),
    };
    final groups = _buildProductStockGroups(
      layers: layers,
      shortages: shortages,
      productsById: productsById,
    );
    final normalizedQuery = normalizeBodegaSearch(searchQuery);
    final filteredGroups = normalizedQuery.isEmpty
        ? groups
        : groups
              .where(
                (group) => _stockGroupMatchesQuery(
                  group,
                  normalizedQuery,
                  aliasesByProductId[group.productId] ?? const <String>[],
                ),
              )
              .toList(growable: false);

    if (groups.isEmpty) {
      return EmptyStateView(
        icon: Icons.warehouse_outlined,
        title: 'Bodega sin stock activo',
        message:
            'Registra un saldo inicial o recibe compras de campaña para ver '
            'las capas de inventario disponibles.',
        action: FilledButton.icon(
          onPressed: onCreateInitialBalance,
          icon: const Icon(Icons.add),
          label: const Text('Saldo inicial'),
        ),
      );
    }

    if (filteredGroups.isEmpty) {
      return EmptyStateView(
        icon: Icons.search_off_outlined,
        title: "Sin resultados para '${searchQuery.trim()}'",
        message: 'Prueba con otro nombre de producto, alias o nota.',
        action: onClearSearch == null
            ? null
            : OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: onClearSearch,
                icon: const Icon(Icons.filter_alt_off_outlined),
                label: const Text('Limpiar búsqueda'),
              ),
      );
    }

    var warehouseTotalCents = 0;
    for (final group in groups) {
      warehouseTotalCents = ScaledDecimal.safeAdd(
        warehouseTotalCents,
        group.totalValueCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
    }

    final productCountLabel = groups.length == 1
        ? '1 producto'
        : '${groups.length} productos';

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: filteredGroups.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        if (index == 0) {
          final theme = Theme.of(context);
          final colorScheme = theme.colorScheme;
          return Card(
            color: colorScheme.surfaceContainerHigh,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Text(
                    productCountLabel,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      'Valor en bodega: Bs ${formatCentsBs(warehouseTotalCents)}',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        final group = filteredGroups[index - 1];
        return _ProductStockCard(
          group: group,
          producersById: producersById,
          onSettlePending: group.pendingShortageScale4 > 0
              ? () => _openSettlementSheet(context, group)
              : null,
          onViewMovements: onViewProductMovements == null
              ? null
              : () => onViewProductMovements!(group.productId),
        );
      },
    );
  }

  Future<void> _openSettlementSheet(
    BuildContext context,
    _ProductStockGroup group,
  ) async {
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final settled = await showPendingSettlementSheet(
      context,
      campaignId: campaignId,
      productId: group.productId,
      productName: group.displayName,
      unit: group.unit,
    );
    if (settled && context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Pendiente liquidado con lote.')),
        );
    }
  }
}

class _ProductStockGroup {
  const _ProductStockGroup({
    required this.productId,
    required this.product,
    required this.layers,
    required this.pendingShortageScale4,
    required this.totalAvailableScale4,
    required this.totalValueCents,
  });

  final String productId;
  final Producto? product;
  final List<LoteStock> layers;
  final int pendingShortageScale4;
  final int totalAvailableScale4;
  final int totalValueCents;

  String get displayName => product?.nombreCanonico ?? productId;
  String get unit => product?.unidad ?? '';
}

List<_ProductStockGroup> _buildProductStockGroups({
  required List<LoteStock> layers,
  required List<PendingShortage> shortages,
  required Map<String, Producto> productsById,
}) {
  final layersByProduct = <String, List<LoteStock>>{};
  for (final lot in layers) {
    layersByProduct.putIfAbsent(lot.productoId, () => <LoteStock>[]).add(lot);
  }

  final shortagesByProduct = <String, int>{};
  for (final shortage in shortages) {
    if (shortage.quantity > 0) {
      shortagesByProduct[shortage.productId] = ScaledDecimal.safeAdd(
        shortagesByProduct[shortage.productId] ?? 0,
        shortage.quantity,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }
  }

  final allProductIds = <String>{
    ...layersByProduct.keys,
    ...shortagesByProduct.keys,
  };

  final groups = <_ProductStockGroup>[];
  for (final productId in allProductIds) {
    final productLayers = List<LoteStock>.unmodifiable(
      layersByProduct[productId] ?? const <LoteStock>[],
    );
    var totalAvailable = 0;
    for (final lot in productLayers) {
      totalAvailable = ScaledDecimal.safeAdd(
        totalAvailable,
        lot.cantidadDisponible,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }
    groups.add(
      _ProductStockGroup(
        productId: productId,
        product: productsById[productId],
        layers: productLayers,
        pendingShortageScale4: shortagesByProduct[productId] ?? 0,
        totalAvailableScale4: totalAvailable,
        totalValueCents: computeLayersTotalCents(productLayers),
      ),
    );
  }

  groups.sort((a, b) {
    final nameCmp = a.displayName.toLowerCase().compareTo(
      b.displayName.toLowerCase(),
    );
    return nameCmp != 0 ? nameCmp : a.productId.compareTo(b.productId);
  });

  return groups;
}

class _ProductStockCard extends StatelessWidget {
  const _ProductStockCard({
    required this.group,
    required this.producersById,
    this.onSettlePending,
    this.onViewMovements,
  });

  final _ProductStockGroup group;
  final Map<String, Productor> producersById;
  final VoidCallback? onSettlePending;
  final VoidCallback? onViewMovements;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final unit = group.unit;
    final totalAvailableText = formatScaledQuantity(
      group.totalAvailableScale4,
      unit: unit,
    );
    final totalValueText = formatCentsBs(group.totalValueCents);
    final layerSummary = _formatLayerBreakdown(group.layers);
    final weightedAvgScale4 = _computeWeightedAvgUnitCostScale4(
      group.layers,
      group.totalAvailableScale4,
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                group.displayName,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              StatusBadge(
                label: totalAvailableText,
                backgroundColor: colorScheme.secondaryContainer,
                foregroundColor: colorScheme.onSecondaryContainer,
              ),
            ],
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Valor: Bs $totalValueText',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (weightedAvgScale4 != null)
                    Text(
                      'Prom: Bs ${formatUnitCostBs(weightedAvgScale4)}${unit.isNotEmpty ? '/$unit' : ''}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                layerSummary,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (group.pendingShortageScale4 > 0) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusBadge(
                      icon: Icons.warning_amber_rounded,
                      label:
                          'Pendiente factura: ${formatScaledQuantity(group.pendingShortageScale4, unit: unit)}',
                      backgroundColor: colorScheme.errorContainer,
                      foregroundColor: colorScheme.onErrorContainer,
                    ),
                    if (onSettlePending != null)
                      FilledButton.tonalIcon(
                        onPressed: onSettlePending,
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text('Liquidar con lote'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        children: [
          if (group.layers.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Sin capas disponibles en bodega para cubrir este pendiente.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < group.layers.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _StockLayerTile(
                    lot: group.layers[i],
                    unit: unit,
                    ownerName: group.layers[i].propietarioProductorId != null
                        ? (producersById[group.layers[i].propietarioProductorId]
                                  ?.nombre ??
                              group.layers[i].propietarioProductorId!)
                        : null,
                  ),
                ],
              ],
            ),
          if (onViewMovements != null) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: onViewMovements,
                icon: const Icon(Icons.history_rounded, size: 18),
                label: const Text('Ver movimientos'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _StockLayerTile extends StatelessWidget {
  const _StockLayerTile({
    required this.lot,
    required this.unit,
    this.ownerName,
  });

  final LoteStock lot;
  final String unit;
  final String? ownerName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isPrepaid = lot.esPrepagado == 1;
    final qtyText = formatScaledQuantity(lot.cantidadDisponible, unit: unit);
    final costText = formatUnitCostBs(lot.costoUnitBs);
    final notes = lot.observaciones?.trim();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '$qtyText • Bs $costText${unit.isNotEmpty ? '/$unit' : ''}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                StatusBadge(
                  label: isPrepaid ? 'Prepagado' : 'Pagado',
                  backgroundColor: isPrepaid
                      ? colorScheme.primaryContainer
                      : colorScheme.surfaceContainerHighest,
                  foregroundColor: isPrepaid
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Ingreso: ${lot.fechaIngreso}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (ownerName != null)
                StatusBadge(
                  icon: Icons.person_outline,
                  label: ownerName!,
                  backgroundColor: colorScheme.tertiaryContainer,
                  foregroundColor: colorScheme.onTertiaryContainer,
                )
              else
                Text(
                  'Bodega común',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          if (notes != null && notes.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              notes,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Accent-insensitive search normalizer shared by Bodega Stock and Kardex.
String normalizeBodegaSearch(String input) {
  final lower = input.toLowerCase().trim();
  if (lower.isEmpty) {
    return '';
  }
  return lower
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u')
      .replaceAll('ü', 'u')
      .replaceAll('ñ', 'n');
}

bool _stockGroupMatchesQuery(
  _ProductStockGroup group,
  String normalizedQuery,
  List<String> aliases,
) {
  if (normalizedQuery.isEmpty) {
    return true;
  }
  final fields = <String?>[
    group.displayName,
    group.product?.categoria,
    ...aliases,
    for (final lot in group.layers) lot.observaciones,
  ];
  for (final field in fields) {
    if (field != null &&
        field.isNotEmpty &&
        normalizeBodegaSearch(field).contains(normalizedQuery)) {
      return true;
    }
  }
  return false;
}

String _formatLayerBreakdown(List<LoteStock> layers) {
  if (layers.isEmpty) {
    return 'Sin capas';
  }
  var noteCount = 0;
  var initialCount = 0;
  for (final lot in layers) {
    if (lot.notaCompraItemId != null) {
      noteCount += 1;
    } else {
      initialCount += 1;
    }
  }
  final parts = <String>[];
  if (noteCount > 0) {
    parts.add(
      noteCount == 1
          ? (initialCount == 0 ? '1 nota activa' : '1 nota')
          : '$noteCount notas',
    );
  }
  if (initialCount > 0) {
    parts.add(
      initialCount == 1
          ? '1 saldo inicial'
          : '$initialCount saldos iniciales',
    );
  }
  return parts.join(' · ');
}

/// Computes exact weighted-average unit cost at scale 4 using pure [BigInt]
/// (half-away-from-zero rounding; zero floating point).
int? _computeWeightedAvgUnitCostScale4(
  List<LoteStock> layers,
  int totalAvailableScale4,
) {
  if (layers.isEmpty || totalAvailableScale4 <= 0) {
    return null;
  }
  var totalScale8 = BigInt.zero;
  for (final lot in layers) {
    totalScale8 +=
        BigInt.from(lot.cantidadDisponible) * BigInt.from(lot.costoUnitBs);
  }
  final denom = BigInt.from(totalAvailableScale4);
  final half = denom ~/ BigInt.two;
  final avgScale4 = (totalScale8 + half) ~/ denom;
  if (!avgScale4.isValidInt || avgScale4 < BigInt.zero) {
    return null;
  }
  return avgScale4.toInt();
}
