import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/app_segmented_control.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../data/inventario_repository.dart';
import 'bodega_kardex_section.dart';
import 'bodega_providers.dart';
import 'bodega_stock_section.dart';
import 'initial_balance_form_sheet.dart';

enum _BodegaSection { stock, kardex }

/// Warehouse inventory screen with campaign switcher in AppBar, compact search
/// & modal filters, active stock layers summary, and directional movements log.
class BodegaPage extends ConsumerStatefulWidget {
  const BodegaPage({
    super.key,
    this.initialCampaignId,
    this.initialTab,
  });

  final String? initialCampaignId;
  final String? initialTab;

  @override
  ConsumerState<BodegaPage> createState() => _BodegaPageState();
}

class _BodegaPageState extends ConsumerState<BodegaPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  _BodegaSection _section = _BodegaSection.stock;
  String? _pendingInitialCampaignId;
  String? _kardexProductId;
  String? _kardexType;
  bool _includeTechnicalMarkers = false;

  static _BodegaSection? _sectionForTab(String? tab) => switch (tab) {
    'stock' => _BodegaSection.stock,
    'movimientos' || 'kardex' => _BodegaSection.kardex,
    _ => null,
  };

  void _scheduleSyncInitialCampaign(String? campaignId) {
    final trimmed = campaignId?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _pendingInitialCampaignId = trimmed;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingInitialCampaignId != trimmed) return;
      if (ref.read(selectedCampaignIdProvider) != trimmed) {
        ref.read(selectedCampaignIdProvider.notifier).select(trimmed);
      }
      _pendingInitialCampaignId = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _scheduleSyncInitialCampaign(widget.initialCampaignId);
    final section = _sectionForTab(widget.initialTab);
    if (section != null) {
      _section = section;
    }
  }

  @override
  void didUpdateWidget(covariant BodegaPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
    if (widget.initialTab != null &&
        (widget.initialTab != oldWidget.initialTab ||
            widget.initialCampaignId != oldWidget.initialCampaignId)) {
      final section = _sectionForTab(widget.initialTab);
      if (section != null && section != _section) {
        setState(() => _section = section);
      }
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  void _clearKardexFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _kardexProductId = null;
      _kardexType = null;
      _includeTechnicalMarkers = false;
    });
  }

  Future<void> _openInitialBalanceSheet(String campaignId) async {
    final catalogItems =
        ref.read(catalogoStreamProvider('')).value ??
        const <ProductoWithAliases>[];
    final producers =
        ref.read(productoresStreamProvider('')).value ?? const <Productor>[];

    final saved = await showInitialBalanceFormSheet(
      context,
      campaignId: campaignId,
      catalogItems: catalogItems,
      producers: producers,
    );
    if (saved && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Saldo inicial registrado.')),
        );
    }
  }

  Future<void> _openKardexFilterSheet(
    BuildContext context, {
    required List<Producto> products,
    required String? initialProductId,
    required String? initialType,
    required bool initialIncludeTechnicalMarkers,
  }) async {
    var draftProductId = initialProductId;
    var draftType = initialType;
    var draftIncludeTechnical = initialIncludeTechnicalMarkers;

    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setModalState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Filtrar movimientos',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<String?>(
                  key: ValueKey<String?>('kardex-modal-prod-$draftProductId'),
                  initialValue: draftProductId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Producto'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        'Todos los productos',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ...products.map(
                      (product) => DropdownMenuItem<String?>(
                        value: product.id,
                        child: Text(
                          product.nombreCanonico,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setModalState(() => draftProductId = value),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  key: ValueKey<String?>('kardex-modal-type-$draftType'),
                  initialValue: draftType,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        'Todos los tipos',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ...KardexMovementTypes.filterableValues.map(
                      (tipo) => DropdownMenuItem<String?>(
                        value: tipo,
                        child: Text(
                          kardexMovementTypeLabel(tipo),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setModalState(() => draftType = value),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Incluir registros técnicos (0)'),
                  subtitle: const Text(
                    'Muestra marcas internas de anulación en cantidad 0',
                  ),
                  value: draftIncludeTechnical,
                  onChanged: (value) =>
                      setModalState(() => draftIncludeTechnical = value),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () {
                          draftProductId = null;
                          draftType = null;
                          draftIncludeTechnical = false;
                          Navigator.of(sheetContext).pop(true);
                        },
                        child: const Text('Limpiar'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => Navigator.of(sheetContext).pop(true),
                        child: const Text('Aplicar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (applied == true && mounted) {
      setState(() {
        _kardexProductId = draftProductId;
        _kardexType = draftType;
        _includeTechnicalMarkers = draftIncludeTechnical;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    // Keep shared master streams warm for Stock, Movimientos, and Saldo inicial.
    ref.watch(catalogoStreamProvider(''));
    final products =
        ref.watch(productosStreamProvider).value ?? const <Producto>[];
    ref.watch(productoresStreamProvider(''));

    final activeCampaigns = campanasAsync.hasValue
        ? selectActiveCampaigns(campanasAsync.value ?? const <Campana>[])
        : const <Campana>[];
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(
      activeCampaigns,
      preferredId,
    );

    final productsById = <String, Producto>{
      for (final product in products) product.id: product,
    };
    final effectiveKardexProductId =
        _kardexProductId != null && productsById.containsKey(_kardexProductId)
        ? _kardexProductId
        : null;
    final effectiveKardexType =
        _kardexType != null &&
            KardexMovementTypes.filterableValues.contains(_kardexType)
        ? _kardexType
        : null;

    final kardexFilterChips = <ActiveFilterChipData>[];
    if (_section == _BodegaSection.kardex) {
      if (effectiveKardexProductId != null) {
        kardexFilterChips.add(
          ActiveFilterChipData(
            label: productsById[effectiveKardexProductId]!.nombreCanonico,
            onDeleted: () => setState(() => _kardexProductId = null),
          ),
        );
      }
      if (effectiveKardexType != null) {
        kardexFilterChips.add(
          ActiveFilterChipData(
            label: kardexMovementTypeLabel(effectiveKardexType),
            onDeleted: () => setState(() => _kardexType = null),
          ),
        );
      }
      if (_includeTechnicalMarkers) {
        kardexFilterChips.add(
          ActiveFilterChipData(
            label: 'Incluye técnicos (0)',
            onDeleted: () => setState(() => _includeTechnicalMarkers = false),
          ),
        );
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Bodega',
          campaigns: activeCampaigns,
          selectedCampaign: selectedCampaign,
          onSelected: (value) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(value);
            setState(() {
              _kardexProductId = null;
              _kardexType = null;
              _includeTechnicalMarkers = false;
            });
          },
        ),
        actions: [
          TextButton.icon(
            onPressed: () => context.go('/bodega/catalogo'),
            icon: const Icon(Icons.menu_book_outlined),
            label: const Text('Catálogo'),
          ),
        ],
      ),
      floatingActionButton: selectedCampaign == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openInitialBalanceSheet(selectedCampaign.id),
              icon: const Icon(Icons.add),
              label: const Text('Saldo inicial'),
            ),
      body: campanasAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => EmptyStateView(
          icon: Icons.error_outline,
          title: 'Error al cargar bodega',
          message: mapDatabaseErrorMessage(error),
        ),
        data: (_) {
          if (selectedCampaign == null) {
            return EmptyStateView(
              icon: Icons.warehouse_outlined,
              title: 'Sin campaña activa',
              message:
                  'Activa o crea una campaña en Productores para consultar el '
                  'stock disponible, el kardex y registrar saldos iniciales.',
              action: OutlinedButton.icon(
                onPressed: () => context.go('/productores'),
                icon: const Icon(Icons.people_outline),
                label: const Text('Ir a Productores'),
              ),
            );
          }

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSegmentedControl<_BodegaSection>(
                      options: const [
                        AppSegmentedOption<_BodegaSection>(
                          value: _BodegaSection.stock,
                          label: 'Stock',
                        ),
                        AppSegmentedOption<_BodegaSection>(
                          value: _BodegaSection.kardex,
                          label: 'Movimientos',
                        ),
                      ],
                      selected: _section,
                      onChanged: (section) =>
                          setState(() => _section = section),
                    ),
                    const SizedBox(height: 10),
                    AppSearchFilterBar(
                      controller: _searchController,
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      onClearSearch: _clearSearch,
                      hintText: 'Buscar producto, alias o nota...',
                      onOpenFilters: _section == _BodegaSection.kardex
                          ? () => _openKardexFilterSheet(
                              context,
                              products: products,
                              initialProductId: effectiveKardexProductId,
                              initialType: effectiveKardexType,
                              initialIncludeTechnicalMarkers:
                                  _includeTechnicalMarkers,
                            )
                          : null,
                      activeFilterCount: kardexFilterChips.length,
                      activeFilterChips: kardexFilterChips,
                      onClearAllFilters: kardexFilterChips.isNotEmpty
                          ? _clearKardexFilters
                          : null,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _section == _BodegaSection.stock
                    ? BodegaStockSection(
                        campaignId: selectedCampaign.id,
                        searchQuery: _searchQuery,
                        onClearSearch: _clearSearch,
                        onCreateInitialBalance: () =>
                            _openInitialBalanceSheet(selectedCampaign.id),
                        onViewProductMovements: (productId) {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                            _section = _BodegaSection.kardex;
                            _kardexProductId = productId;
                            _kardexType = null;
                          });
                        },
                      )
                    : BodegaKardexSection(
                        campaignId: selectedCampaign.id,
                        searchQuery: _searchQuery,
                        selectedProductId: effectiveKardexProductId,
                        selectedType: effectiveKardexType,
                        includeTechnicalMarkers: _includeTechnicalMarkers,
                        onClearSearch: _clearSearch,
                        onClearFilters: _clearKardexFilters,
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
