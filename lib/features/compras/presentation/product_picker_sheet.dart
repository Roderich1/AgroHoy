import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../../catalogo/presentation/alias_form_sheet.dart';
import '../../catalogo/presentation/producto_form_sheet.dart';
import '../../inventario/presentation/bodega_providers.dart';

/// Opens a searchable modal bottom sheet backed by [CatalogoRepository]
/// across canonical product names and commercial aliases, with inline creation
/// of new products and aliases.
Future<Producto?> showProductPickerSheet(
  BuildContext context, {
  String? selectedProductId,
  String? campaignId,
}) async {
  return showModalBottomSheet<Producto>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ProductPickerSheet(
      selectedProductId: selectedProductId,
      campaignId: campaignId,
    ),
  );
}

class ProductPickerSheet extends ConsumerStatefulWidget {
  const ProductPickerSheet({
    super.key,
    this.selectedProductId,
    this.campaignId,
  });

  final String? selectedProductId;
  final String? campaignId;

  @override
  ConsumerState<ProductPickerSheet> createState() => _ProductPickerSheetState();
}

class _ProductPickerSheetState extends ConsumerState<ProductPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _createProductInline({String? initialName}) async {
    final created = await showCreateProductoAndReturn(
      context,
      initialName: initialName,
    );
    if (!mounted || created == null) {
      return;
    }
    if (created.activo == 1) {
      Navigator.of(context).pop(created);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'El producto "${created.nombreCanonico}" se guardó como inactivo y no se puede seleccionar en líneas activas.',
          ),
        ),
      );
  }

  Future<void> _createAliasInline(
    List<Producto> activeProducts, {
    String? initialAlias,
  }) async {
    final canonical = await showCreateAliasAndReturnProduct(
      context,
      productos: activeProducts,
      initialAlias: initialAlias,
    );
    if (!mounted || canonical == null) {
      return;
    }
    Navigator.of(context).pop(canonical);
  }

  @override
  Widget build(BuildContext context) {
    final catalogoAsync = ref.watch(catalogoStreamProvider(_query));
    final allProducts =
        ref.watch(productosStreamProvider).value ?? const <Producto>[];
    final allActiveProducts = allProducts
        .where((producto) => producto.activo == 1)
        .toList(growable: false);
    final trimmedQuery = _query.trim();
    final queryLower = trimmedQuery.toLowerCase();
    final campaignId = widget.campaignId?.trim();
    final hasCampaign = campaignId != null && campaignId.isNotEmpty;

    final stockByProduct = <String, int>{};
    if (hasCampaign) {
      final layers =
          ref.watch(stockLayersProvider(campaignId)).value ??
          const <LoteStock>[];
      for (final lot in layers) {
        if (lot.cantidadDisponible <= 0) continue;
        final current = stockByProduct[lot.productoId] ?? 0;
        stockByProduct[lot.productoId] = ScaledDecimal.safeAdd(
          current,
          lot.cantidadDisponible,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
    }

    final recentProducts = <Producto>[];
    if (hasCampaign && trimmedQuery.isEmpty) {
      final activeById = <String, Producto>{
        for (final p in allActiveProducts) p.id: p,
      };
      final recentIds =
          ref.watch(recentCampaignProductIdsProvider(campaignId)).value ??
          const <String>[];
      for (final id in recentIds) {
        final product = activeById[id];
        if (product != null) {
          recentProducts.add(product);
        }
        if (recentProducts.length >= 5) {
          break;
        }
      }
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.85;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Seleccionar producto',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => _createProductInline(
                        initialName: trimmedQuery.isEmpty ? null : trimmedQuery,
                      ),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Nuevo producto'),
                    ),
                    IconButton(
                      tooltip: 'Cerrar',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: TextField(
                  controller: _searchController,
                  autofocus: false,
                  decoration: InputDecoration(
                    labelText: 'Buscar por nombre o alias',
                    hintText: 'Ej. Glifosato, Roundup, Kaylar...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            tooltip: 'Limpiar búsqueda',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.clear),
                          )
                        : null,
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              if (recentProducts.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Usados recientemente',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (var i = 0; i < recentProducts.length; i++) ...[
                              if (i > 0) const SizedBox(width: 8),
                              ActionChip(
                                materialTapTargetSize:
                                    MaterialTapTargetSize.padded,
                                label: Text(
                                  recentProducts[i].nombreCanonico,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onPressed: () => Navigator.of(
                                  context,
                                ).pop(recentProducts[i]),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const Divider(height: 1),
              Flexible(
                child: catalogoAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (error, _) => Padding(
                    padding: const EdgeInsets.all(20),
                    child: EmptyStateView(
                      icon: Icons.error_outline,
                      title: 'Error al buscar productos',
                      message: mapDatabaseErrorMessage(error),
                    ),
                  ),
                  data: (items) {
                    final activeItems = items
                        .where((entry) => entry.producto.activo == 1)
                        .toList(growable: false);
                    if (activeItems.isEmpty) {
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Icon(
                              trimmedQuery.isEmpty
                                  ? Icons.inventory_2_outlined
                                  : Icons.search_off_outlined,
                              size: 44,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              trimmedQuery.isEmpty
                                  ? 'Sin productos activos'
                                  : 'Sin resultados para "$trimmedQuery"',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (trimmedQuery.isNotEmpty) ...[
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                onPressed: () => _createProductInline(
                                  initialName: trimmedQuery,
                                ),
                                icon: const Icon(Icons.add),
                                label: Text('Crear "$trimmedQuery"'),
                              ),
                              if (allActiveProducts.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size.fromHeight(48),
                                  ),
                                  onPressed: () => _createAliasInline(
                                    allActiveProducts,
                                    initialAlias: trimmedQuery,
                                  ),
                                  icon: const Icon(Icons.label_outline),
                                  label: Text(
                                    'Guardar "$trimmedQuery" como alias',
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              Text(
                                'Si es otra marca comercial de un químico que ya usas, guárdalo como alias para mantener unido tu inventario.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ] else ...[
                              Text(
                                'Crea tu primer producto aquí mismo o carga el catálogo básico de soya desde Hoy o Catálogo.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                onPressed: () => _createProductInline(),
                                icon: const Icon(Icons.add),
                                label: const Text('Crear primer producto'),
                              ),
                            ],
                          ],
                        ),
                      );
                    }

                    final hasExactMatch =
                        trimmedQuery.isEmpty ||
                        activeItems.any(
                          (entry) =>
                              entry.producto.nombreCanonico
                                  .trim()
                                  .toLowerCase() ==
                                  queryLower ||
                              entry.aliases.any(
                                (alias) =>
                                    alias.alias.trim().toLowerCase() ==
                                    queryLower,
                              ),
                        );
                    final showFooterCreate = !hasExactMatch;

                    return ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                      itemCount:
                          activeItems.length + (showFooterCreate ? 1 : 0),
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        if (showFooterCreate && index == activeItems.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              onPressed: () => _createProductInline(
                                initialName: trimmedQuery,
                              ),
                              icon: const Icon(Icons.add),
                              label: Text('+ Crear "$trimmedQuery"'),
                            ),
                          );
                        }

                        final entry = activeItems[index];
                        final product = entry.producto;
                        final isSelected =
                            product.id == widget.selectedProductId;
                        final aliasesText = entry.aliases.isEmpty
                            ? null
                            : entry.aliases.map((a) => a.alias).join(', ');
                        final stockQty = stockByProduct[product.id] ?? 0;
                        final hasStock = stockQty > 0;
                        return Card(
                          color: isSelected
                              ? colorScheme.primaryContainer
                              : null,
                          child: ListTile(
                            onTap: () => Navigator.of(context).pop(product),
                            title: Text(
                              '${product.nombreCanonico} (${product.unidad})',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              aliasesText == null
                                  ? ProductoCategorias.label(product.categoria)
                                  : '${ProductoCategorias.label(product.categoria)} • Alias: $aliasesText',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: hasCampaign
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 108,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: hasStock
                                                ? semantic.successBg
                                                : semantic.neutralBg,
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Text(
                                            hasStock
                                                ? 'Disp: ${formatScaledQuantity(stockQty, unit: product.unidad)}'
                                                : 'Sin stock',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: hasStock
                                                      ? semantic.successFg
                                                      : semantic.neutralFg,
                                                  fontWeight: FontWeight.w700,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      isSelected
                                          ? Icon(
                                              Icons.check_circle,
                                              color: colorScheme.primary,
                                            )
                                          : const Icon(Icons.chevron_right),
                                    ],
                                  )
                                : (isSelected
                                      ? Icon(
                                          Icons.check_circle,
                                          color: colorScheme.primary,
                                        )
                                      : const Icon(Icons.chevron_right)),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
