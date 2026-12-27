import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/app_segmented_control.dart';
import '../../../core/widgets/confirm_delete_dialog.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../data/campanas_providers.dart';
import '../domain/campana_models.dart';
import 'campana_form_sheet.dart';
import 'lote_form_sheet.dart';
import 'productor_form_sheet.dart';

enum _MasterSection { productores, campanas, lotes }

/// Master CRUD hub for growers, campaigns, and campaign plots.
class ProductoresHubPage extends ConsumerStatefulWidget {
  const ProductoresHubPage({super.key});

  @override
  ConsumerState<ProductoresHubPage> createState() => _ProductoresHubPageState();
}

class _ProductoresHubPageState extends ConsumerState<ProductoresHubPage> {
  _MasterSection _section = _MasterSection.productores;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _fabLabel {
    switch (_section) {
      case _MasterSection.productores:
        return 'Nuevo productor';
      case _MasterSection.campanas:
        return 'Nueva campaña';
      case _MasterSection.lotes:
        return 'Nuevo lote';
    }
  }

  String get _searchHint {
    switch (_section) {
      case _MasterSection.productores:
        return 'Buscar productor o teléfono...';
      case _MasterSection.campanas:
        return 'Buscar campaña o estado...';
      case _MasterSection.lotes:
        return 'Buscar lote, campaña o productor...';
    }
  }

  Future<void> _onCreatePressed() async {
    switch (_section) {
      case _MasterSection.productores:
        await showProductorFormSheet(context);
      case _MasterSection.campanas:
        await showCampanaFormSheet(context);
      case _MasterSection.lotes:
        await _openLoteForm();
    }
  }

  Future<void> _openLoteForm({CampanaLote? existing}) async {
    final campanas =
        ref.read(campanasStreamProvider('')).value ?? const <Campana>[];
    final productores =
        ref.read(productoresStreamProvider('')).value ?? const <Productor>[];
    if (campanas.isEmpty || productores.isEmpty) {
      if (mounted) {
        showErrorSnackBar(
          context,
          'Crea al menos una campaña y un productor antes de registrar lotes.',
        );
      }
      return;
    }
    await showLoteFormSheet(
      context,
      existing: existing,
      campanas: campanas,
      productores: productores,
    );
  }

  Future<void> _deleteProductor(Productor productor) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Eliminar productor',
      message: '¿Seguro que deseas eliminar a "${productor.nombre}"?',
    );
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(campanasRepositoryProvider).deleteProductor(productor.id);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _deleteCampana(Campana campana) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Eliminar campaña',
      message: '¿Seguro que deseas eliminar la campaña "${campana.nombre}"?',
    );
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(campanasRepositoryProvider).deleteCampana(campana.id);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _deleteLote(PlotWithRelations entry) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Eliminar lote',
      message:
          '¿Seguro que deseas eliminar el lote "${entry.lote.nombreLote}" '
          'de ${entry.productor.nombre}?',
    );
    if (!confirmed || !mounted) {
      return;
    }
    try {
      await ref.read(campanasRepositoryProvider).deleteLote(entry.lote.id);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep base lists warm so Lotes creation has immediate access to masters.
    ref.watch(campanasStreamProvider(''));
    ref.watch(productoresStreamProvider(''));

    return Scaffold(
      appBar: AppBar(title: const Text('Productores')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _onCreatePressed,
        icon: const Icon(Icons.add),
        label: Text(_fabLabel),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSegmentedControl<_MasterSection>(
                  options: const [
                    AppSegmentedOption<_MasterSection>(
                      value: _MasterSection.productores,
                      label: 'Productores',
                    ),
                    AppSegmentedOption<_MasterSection>(
                      value: _MasterSection.campanas,
                      label: 'Campañas',
                    ),
                    AppSegmentedOption<_MasterSection>(
                      value: _MasterSection.lotes,
                      label: 'Lotes',
                    ),
                  ],
                  selected: _section,
                  onChanged: (section) => setState(() => _section = section),
                ),
                const SizedBox(height: 12),
                AppSearchFilterBar(
                  controller: _searchController,
                  hintText: _searchHint,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  onClearSearch: () => setState(() => _searchQuery = ''),
                ),
              ],
            ),
          ),
          Expanded(child: _buildActiveSection()),
        ],
      ),
    );
  }

  Widget _buildActiveSection() {
    switch (_section) {
      case _MasterSection.productores:
        return _buildProductoresList();
      case _MasterSection.campanas:
        return _buildCampanasList();
      case _MasterSection.lotes:
        return _buildLotesList();
    }
  }

  Widget _buildProductoresList() {
    final productoresAsync = ref.watch(productoresStreamProvider(_searchQuery));
    return productoresAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar productores',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (productores) {
        if (productores.isEmpty) {
          return EmptyStateView(
            icon: Icons.people_outline,
            title: _searchQuery.trim().isEmpty
                ? 'Sin productores registrados'
                : 'Sin coincidencias',
            message: _searchQuery.trim().isEmpty
                ? 'Agrega los productores participantes para asignarles lotes y liquidaciones.'
                : 'No encontramos productores que coincidan con "$_searchQuery".',
            action: _searchQuery.trim().isEmpty
                ? FilledButton.icon(
                    onPressed: () => showProductorFormSheet(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Nuevo productor'),
                  )
                : null,
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          itemCount: productores.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final productor = productores[index];
            final isActive = productor.activo == 1;
            final theme = Theme.of(context);
            final colorScheme = theme.colorScheme;
            final rawPhone = productor.telefono?.trim() ?? '';
            final phoneText = rawPhone.isNotEmpty
                ? 'Tel: $rawPhone'
                : 'Sin teléfono';
            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.push('/productores/${productor.id}'),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SoftIconBox(
                            icon: Icons.person_outline,
                            color: isActive
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      productor.nombre,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    if (!isActive)
                                      StatusBadge(
                                        label: 'Inactivo',
                                        backgroundColor:
                                            colorScheme.surfaceContainerHighest,
                                        foregroundColor:
                                            colorScheme.onSurfaceVariant,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  phoneText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Editar productor',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () => showProductorFormSheet(
                              context,
                              existing: productor,
                            ),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                          IconButton(
                            tooltip: 'Eliminar productor',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () => _deleteProductor(productor),
                            icon: Icon(
                              Icons.delete_outline,
                              color: colorScheme.error,
                            ),
                          ),
                        ],
                      ),
                      if (rawPhone.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: () async {
                                  final ok = await ref
                                      .read(fieldPlatformBridgeProvider)
                                      .dialPhone(rawPhone);
                                  if (!ok && context.mounted) {
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'No se pudo abrir la aplicación en este teléfono.',
                                          ),
                                        ),
                                      );
                                  }
                                },
                                icon: const Icon(Icons.phone_outlined, size: 18),
                                label: const Text('Llamar'),
                              ),
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: () async {
                                  final ok = await ref
                                      .read(fieldPlatformBridgeProvider)
                                      .openWhatsApp(rawPhone);
                                  if (!ok && context.mounted) {
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'No se pudo abrir la aplicación en este teléfono.',
                                          ),
                                        ),
                                      );
                                  }
                                },
                                icon: const Icon(Icons.chat_outlined, size: 18),
                                label: const Text('Abrir WhatsApp'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildCampanasList() {
    final campanasAsync = ref.watch(campanasStreamProvider(_searchQuery));
    return campanasAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar campañas',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (campanas) {
        if (campanas.isEmpty) {
          return EmptyStateView(
            icon: Icons.agriculture_outlined,
            title: _searchQuery.trim().isEmpty
                ? 'Sin campañas registradas'
                : 'Sin coincidencias',
            message: _searchQuery.trim().isEmpty
                ? 'Crea una campaña agrícola para registrar compras, lotes y aplicaciones.'
                : 'No encontramos campañas que coincidan con "$_searchQuery".',
            action: _searchQuery.trim().isEmpty
                ? FilledButton.icon(
                    onPressed: () => showCampanaFormSheet(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Nueva campaña'),
                  )
                : null,
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          itemCount: campanas.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final campana = campanas[index];
            final theme = Theme.of(context);
            final colorScheme = theme.colorScheme;
            final isActive = campana.estado == CampanaEstados.activa;
            final dateRange = campana.fechaFin != null
                ? '${campana.fechaInicio} → ${campana.fechaFin}'
                : 'Inicio: ${campana.fechaInicio}';
            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showCampanaFormSheet(context, existing: campana),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                  child: Row(
                    children: [
                      SoftIconBox(
                        icon: Icons.calendar_today_outlined,
                        color: isActive
                            ? colorScheme.primary
                            : colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  campana.nombre,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                StatusBadge(
                                  label: CampanaEstados.label(campana.estado),
                                  backgroundColor: isActive
                                      ? colorScheme.primaryContainer
                                      : colorScheme.surfaceContainerHighest,
                                  foregroundColor: isActive
                                      ? colorScheme.onPrimaryContainer
                                      : colorScheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              dateRange,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Editar campaña',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () =>
                            showCampanaFormSheet(context, existing: campana),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: 'Eliminar campaña',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => _deleteCampana(campana),
                        icon: Icon(
                          Icons.delete_outline,
                          color: colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildLotesList() {
    final lotesAsync = ref.watch(lotesStreamProvider(_searchQuery));
    return lotesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar lotes',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (lotes) {
        if (lotes.isEmpty) {
          return EmptyStateView(
            icon: Icons.grid_view_outlined,
            title: _searchQuery.trim().isEmpty
                ? 'Sin lotes registrados'
                : 'Sin coincidencias',
            message: _searchQuery.trim().isEmpty
                ? 'Asigna lotes con sus hectáreas exactas a cada productor por campaña.'
                : 'No encontramos lotes que coincidan con "$_searchQuery".',
            action: _searchQuery.trim().isEmpty
                ? FilledButton.icon(
                    onPressed: () => _openLoteForm(),
                    icon: const Icon(Icons.add),
                    label: const Text('Nuevo lote'),
                  )
                : null,
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          itemCount: lotes.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            final entry = lotes[index];
            final theme = Theme.of(context);
            final colorScheme = theme.colorScheme;
            final hectaresText = ScaledDecimal.formatHectares(
              entry.lote.hectareas,
            );
            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _openLoteForm(existing: entry.lote),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                  child: Row(
                    children: [
                      SoftIconBox(
                        icon: Icons.terrain_outlined,
                        color: colorScheme.tertiary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  entry.lote.nombreLote,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                StatusBadge(
                                  label: '$hectaresText ha',
                                  backgroundColor:
                                      colorScheme.tertiaryContainer,
                                  foregroundColor:
                                      colorScheme.onTertiaryContainer,
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${entry.productor.nombre} • ${entry.campana.nombre}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Editar lote',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => _openLoteForm(existing: entry.lote),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: 'Eliminar lote',
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        onPressed: () => _deleteLote(entry),
                        icon: Icon(
                          Icons.delete_outline,
                          color: colorScheme.error,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
