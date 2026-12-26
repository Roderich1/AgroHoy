import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/confirm_delete_dialog.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../data/catalogo_providers.dart';
import '../domain/catalogo_models.dart';
import 'alias_form_sheet.dart';
import 'producto_form_sheet.dart';

/// Offline catalog screen for canonical products, commercial aliases, and search.
class CatalogoPage extends ConsumerStatefulWidget {
  const CatalogoPage({super.key});

  @override
  ConsumerState<CatalogoPage> createState() => _CatalogoPageState();
}

class _CatalogoPageState extends ConsumerState<CatalogoPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSeeding = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _seedSoyCatalog({required bool askConfirmation}) async {
    if (_isSeeding) return;
    if (askConfirmation) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Cargar catálogo básico de soya'),
          content: const Text(
            '¿Cargar los insumos base de soya que aún falten? No se duplicarán '
            'productos ni alias existentes.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Cargar'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _isSeeding = true);
    try {
      final result = await ref
          .read(catalogoRepositoryProvider)
          .seedDefaultSoyCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.toSnackBarMessage())),
      );
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _isSeeding = false);
    }
  }

  Future<void> _openAliasForm({
    ProductoAlias? existing,
    String? initialProductoId,
  }) async {
    final productos =
        ref.read(productosStreamProvider).value ?? const <Producto>[];
    if (productos.isEmpty) {
      if (mounted) {
        showErrorSnackBar(
          context,
          'Registra primero un producto canónico antes de agregar un alias.',
        );
      }
      return;
    }
    await showAliasFormSheet(
      context,
      existing: existing,
      initialProductoId: initialProductoId,
      productos: productos,
    );
  }

  Future<void> _deleteProducto(Producto producto) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Eliminar producto',
      message:
          '¿Seguro que deseas eliminar "${producto.nombreCanonico}"? '
          'Se eliminarán también sus alias asociados.',
    );
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(catalogoRepositoryProvider).deleteProducto(producto.id);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _deleteAlias(ProductoAlias alias) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Eliminar alias',
      message: '¿Seguro que deseas eliminar el alias "${alias.alias}"?',
    );
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(catalogoRepositoryProvider).deleteAlias(alias.id);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalogoAsync = ref.watch(catalogoStreamProvider(_searchQuery));
    final productosAsync = ref.watch(productosStreamProvider);
    final hasProductos =
        (productosAsync.value ?? const <Producto>[]).isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Catálogo'),
        actions: [
          if (hasProductos)
            TextButton.icon(
              onPressed: () => _openAliasForm(),
              icon: const Icon(Icons.label_outline),
              label: const Text('Nuevo alias'),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showProductoFormSheet(context),
        icon: const Icon(Icons.add),
        label: const Text('Nuevo producto'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: AppSearchFilterBar(
              controller: _searchController,
              hintText: 'Buscar producto o alias comercial...',
              onChanged: (value) => setState(() => _searchQuery = value),
              onClearSearch: () => setState(() => _searchQuery = ''),
            ),
          ),
          if (hasProductos)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _isSeeding
                    ? null
                    : () => _seedSoyCatalog(askConfirmation: true),
                icon: const Icon(Icons.playlist_add_outlined),
                label: const Text('Cargar catálogo básico de soya'),
              ),
            ),
          Expanded(
            child: catalogoAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyStateView(
                icon: Icons.error_outline,
                title: 'Error al cargar catálogo',
                message: mapDatabaseErrorMessage(error),
              ),
              data: (items) {
                if (items.isEmpty) {
                  return EmptyStateView(
                    icon: Icons.inventory_2_outlined,
                    title: _searchQuery.trim().isEmpty
                        ? 'Catálogo vacío'
                        : 'Sin resultados',
                    message: _searchQuery.trim().isEmpty
                        ? 'Carga los insumos más usados de soya en 1 toque o registra productos manualmente.'
                        : 'No hay productos ni alias que coincidan con "$_searchQuery".',
                    action: _searchQuery.trim().isEmpty
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                onPressed: _isSeeding
                                    ? null
                                    : () => _seedSoyCatalog(
                                        askConfirmation: false,
                                      ),
                                icon: const Icon(Icons.playlist_add_outlined),
                                label: const Text(
                                  'Cargar catálogo básico de soya',
                                ),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                onPressed: () => showProductoFormSheet(context),
                                icon: const Icon(Icons.add),
                                label: const Text('Nuevo producto'),
                              ),
                            ],
                          )
                        : null,
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final entry = items[index];
                    return _ProductoCard(
                      entry: entry,
                      onEditProducto: () => showProductoFormSheet(
                        context,
                        existing: entry.producto,
                      ),
                      onDeleteProducto: () => _deleteProducto(entry.producto),
                      onAddAlias: () =>
                          _openAliasForm(initialProductoId: entry.producto.id),
                      onEditAlias: (alias) => _openAliasForm(existing: alias),
                      onDeleteAlias: _deleteAlias,
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductoCard extends StatelessWidget {
  const _ProductoCard({
    required this.entry,
    required this.onEditProducto,
    required this.onDeleteProducto,
    required this.onAddAlias,
    required this.onEditAlias,
    required this.onDeleteAlias,
  });

  final ProductoWithAliases entry;
  final VoidCallback onEditProducto;
  final VoidCallback onDeleteProducto;
  final VoidCallback onAddAlias;
  final void Function(ProductoAlias alias) onEditAlias;
  final void Function(ProductoAlias alias) onDeleteAlias;

  IconData _categoryIcon(String categoria) => switch (categoria) {
    'HERBICIDA' => Icons.grass_outlined,
    'INSECTICIDA' => Icons.bug_report_outlined,
    'FUNGICIDA' => Icons.science_outlined,
    'COADYUVANTE' => Icons.water_drop_outlined,
    'SECANTE' => Icons.wb_sunny_outlined,
    'INOCULANTE' => Icons.biotech_outlined,
    _ => Icons.inventory_2_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final producto = entry.producto;
    final isActive = producto.activo == 1;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEditProducto,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SoftIconBox(
                    icon: _categoryIcon(producto.categoria),
                    color: isActive
                        ? colorScheme.primary
                        : colorScheme.onSurfaceVariant,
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
                                producto.nombreCanonico,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                producto.unidad,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colorScheme.onSurfaceVariant,
                                ),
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
                              ProductoCategorias.label(producto.categoria),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (!isActive)
                              StatusBadge(
                                label: 'Inactivo',
                                backgroundColor: colorScheme.errorContainer,
                                foregroundColor: colorScheme.onErrorContainer,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Editar producto',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: onEditProducto,
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  IconButton(
                    tooltip: 'Eliminar producto',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: onDeleteProducto,
                    icon: Icon(Icons.delete_outline, color: colorScheme.error),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Divider(height: 1, color: colorScheme.outlineVariant),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      entry.aliases.isEmpty
                          ? 'Sin alias registrados'
                          : 'Alias comerciales',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: onAddAlias,
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Agregar alias'),
                  ),
                ],
              ),
              if (entry.aliases.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 6, top: 2),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: entry.aliases
                        .map(
                          (alias) => InputChip(
                            label: Text(alias.alias),
                            visualDensity: VisualDensity.compact,
                            onPressed: () => onEditAlias(alias),
                            onDeleted: () => onDeleteAlias(alias),
                            deleteButtonTooltipMessage: 'Eliminar alias',
                          ),
                        )
                        .toList(growable: false),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
