import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/paginated_list_view.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../exportacion/presentation/exportacion_providers.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../data/compras_repository.dart';
import '../domain/third_party_payment_models.dart';
import 'compras_providers.dart';
import 'purchase_detail_sheet.dart';
import 'purchase_form_sheet.dart';
import 'return_item_dialog.dart';
import 'supplier_management_sheet.dart';
import 'third_party_payment_sheet.dart';

/// Purchases workspace with campaign selection, invoice audit notes,
/// pending pickups, returns history, and third-party receivables.
class ComprasPage extends ConsumerStatefulWidget {
  const ComprasPage({
    super.key,
    this.initialCampaignId,
    this.initialTab,
    this.scanRequestToken,
  });

  final String? initialCampaignId;
  final String? initialTab;
  final String? scanRequestToken;

  @override
  ConsumerState<ComprasPage> createState() => _ComprasPageState();
}

enum _PurchaseNoteFilter { all, discrepancy, mixedOrUsd, voided }

String _normalizeSearch(String input) {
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

bool _matchesSearch(String normalizedQuery, Iterable<String?> fields) {
  if (normalizedQuery.isEmpty) {
    return true;
  }
  for (final field in fields) {
    if (field == null || field.isEmpty) {
      continue;
    }
    if (_normalizeSearch(field).contains(normalizedQuery)) {
      return true;
    }
  }
  return false;
}

class _NoFilterResultsView extends StatelessWidget {
  const _NoFilterResultsView({
    required this.searchQuery,
    required this.onClearFilters,
    this.fallbackMessage = 'No hay registros para el filtro seleccionado.',
  });

  final String searchQuery;
  final VoidCallback onClearFilters;
  final String fallbackMessage;

  @override
  Widget build(BuildContext context) {
    final trimmed = searchQuery.trim();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.search_off_outlined,
              size: 48,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              trimmed.isNotEmpty ? "Sin resultados para '$trimmed'" : fallbackMessage,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              onPressed: onClearFilters,
              icon: const Icon(Icons.filter_alt_off_outlined),
              label: const Text('Limpiar filtros'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ComprasPageState extends ConsumerState<ComprasPage>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  late final TabController _tabController;
  String? _pendingInitialCampaignId;
  String _searchQuery = '';
  int _activeTabIndex = 0;
  _PurchaseNoteFilter _noteFilter = _PurchaseNoteFilter.all;
  String? _handledScanRequestToken;
  String? _pendingScanRequestToken;

  static int _tabIndexForName(String? tab) {
    return switch (tab) {
      'notas' => 0,
      'por_recoger' => 1,
      'devoluciones' => 2,
      'terceros' => 3,
      _ => 0,
    };
  }

  static String _noteFilterLabel(_PurchaseNoteFilter filter) {
    return switch (filter) {
      _PurchaseNoteFilter.all => 'Todas',
      _PurchaseNoteFilter.discrepancy => 'Con diferencia',
      _PurchaseNoteFilter.mixedOrUsd => 'Mixtas / USD',
      _PurchaseNoteFilter.voided => 'Anuladas',
    };
  }

  void _onTabChanged() {
    if (!mounted || _tabController.index == _activeTabIndex) {
      return;
    }
    setState(() => _activeTabIndex = _tabController.index);
  }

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
    _activeTabIndex = _tabIndexForName(widget.initialTab);
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: _activeTabIndex,
    )..addListener(_onTabChanged);
    final token = widget.scanRequestToken?.trim();
    if (token != null && token.isNotEmpty) {
      _pendingScanRequestToken = token;
    }
  }

  @override
  void didUpdateWidget(covariant ComprasPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
    if (widget.initialTab != null &&
        (widget.initialTab != oldWidget.initialTab ||
            widget.initialCampaignId != oldWidget.initialCampaignId)) {
      final targetIndex = _tabIndexForName(widget.initialTab);
      if (_tabController.index != targetIndex) {
        _activeTabIndex = targetIndex;
        _tabController.animateTo(targetIndex);
      }
    }
    final token = widget.scanRequestToken?.trim();
    if (token != null &&
        token.isNotEmpty &&
        token != _handledScanRequestToken) {
      _pendingScanRequestToken = token;
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openNotesFilterSheet(BuildContext context) async {
    final chosen = await showModalBottomSheet<_PurchaseNoteFilter>(
      context: context,
      useSafeArea: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colorScheme = theme.colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: Text(
                    'Filtrar notas',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Divider(height: 1),
                for (final option in _PurchaseNoteFilter.values)
                  ListTile(
                    minTileHeight: 52,
                    title: Text(
                      _noteFilterLabel(option),
                      style: TextStyle(
                        fontWeight: _noteFilter == option
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                    trailing: _noteFilter == option
                        ? Icon(
                            Icons.check_rounded,
                            color: colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(option),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen != null && mounted) {
      setState(() => _noteFilter = chosen);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() => _searchQuery = '');
  }

  void _clearAllFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _noteFilter = _PurchaseNoteFilter.all;
    });
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final allCampaigns = campanasAsync.value ?? const <Campana>[];
    final activeCampaigns = selectActiveCampaignsNewestFirst(allCampaigns);
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(
      activeCampaigns,
      preferredId,
    );

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Compras',
          campaigns: activeCampaigns,
          selectedCampaign: selectedCampaign,
          onSelected: (value) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(value);
          },
        ),
        actions: [
          if (selectedCampaign != null)
            IconButton(
              tooltip: 'Escanear nota',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => showScanQueueSheet(
                context,
                campaignId: selectedCampaign.id,
                kind: 'purchase',
                onReview: (context, review) => showPurchaseFormSheet(
                  context,
                  campaign: selectedCampaign,
                  scanReview: review,
                ),
              ),
              icon: const Icon(Icons.document_scanner_outlined),
            ),
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            onPressed: () => showSupplierManagementSheet(context),
            child: const Text('Proveedores'),
          ),
        ],
      ),
      floatingActionButton: selectedCampaign == null
          ? null
          : FloatingActionButton.extended(
              onPressed: () =>
                  showPurchaseFormSheet(context, campaign: selectedCampaign),
              icon: const Icon(Icons.add),
              label: const Text('Nueva nota'),
            ),
      body: campanasAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => EmptyStateView(
          icon: Icons.error_outline,
          title: 'Error al cargar campañas',
          message: mapDatabaseErrorMessage(error),
        ),
        data: (_) {
          if (selectedCampaign == null) {
            return const EmptyStateView(
              icon: Icons.campaign_outlined,
              title: 'Sin campaña activa',
              message:
                  'Crea o activa una campaña en Productores para registrar y '
                  'gestionar notas de compra.',
            );
          }

          if (_pendingScanRequestToken != null &&
              _pendingScanRequestToken != _handledScanRequestToken) {
            final targetCampaign = selectedCampaign;
            _handledScanRequestToken = _pendingScanRequestToken;
            _pendingScanRequestToken = null;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) {
                return;
              }
              showScanQueueSheet(
                context,
                campaignId: targetCampaign.id,
                kind: 'purchase',
                onReview: (reviewContext, review) => showPurchaseFormSheet(
                  reviewContext,
                  campaign: targetCampaign,
                  scanReview: review,
                ),
              );
            });
          }

          final showNotesFilter = _activeTabIndex == 0;
          final hasNoteFilter = _noteFilter != _PurchaseNoteFilter.all;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: AppSearchFilterBar(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  onClearSearch: _clearSearch,
                  hintText: 'Buscar nota, proveedor, producto o tercero...',
                  onOpenFilters: showNotesFilter
                      ? () => _openNotesFilterSheet(context)
                      : null,
                  activeFilterCount: showNotesFilter && hasNoteFilter ? 1 : 0,
                  activeFilterChips: showNotesFilter && hasNoteFilter
                      ? <ActiveFilterChipData>[
                          ActiveFilterChipData(
                            label: _noteFilterLabel(_noteFilter),
                            onDeleted: () => setState(
                              () => _noteFilter = _PurchaseNoteFilter.all,
                            ),
                          ),
                        ]
                      : const <ActiveFilterChipData>[],
                  onClearAllFilters: showNotesFilter && hasNoteFilter
                      ? _clearAllFilters
                      : null,
                ),
              ),
              Material(
                color: Theme.of(context).colorScheme.surfaceContainerLowest,
                child: TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: const [
                    Tab(text: 'Notas'),
                    Tab(text: 'Por Recoger'),
                    Tab(text: 'Devoluciones'),
                    Tab(text: 'Terceros por Cobrar'),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _NotasTab(
                      campaign: selectedCampaign,
                      searchQuery: _searchQuery,
                      selectedFilter: _noteFilter,
                      onClearFilters: _clearAllFilters,
                    ),
                    _PorRecogerTab(
                      campaignId: selectedCampaign.id,
                      searchQuery: _searchQuery,
                      onClearFilters: _clearAllFilters,
                    ),
                    _DevolucionesTab(
                      campaign: selectedCampaign,
                      searchQuery: _searchQuery,
                      onClearFilters: _clearAllFilters,
                    ),
                    _TercerosPorCobrarTab(
                      campaign: selectedCampaign,
                      searchQuery: _searchQuery,
                      onClearFilters: _clearAllFilters,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NotasTab extends ConsumerWidget {
  const _NotasTab({
    required this.campaign,
    required this.searchQuery,
    required this.selectedFilter,
    required this.onClearFilters,
  });

  final Campana campaign;
  final String searchQuery;
  final _PurchaseNoteFilter selectedFilter;
  final VoidCallback onClearFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notasAsync = ref.watch(purchaseNotesStreamProvider(campaign.id));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final normalizedQuery = _normalizeSearch(searchQuery);

    return notasAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar notas',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (notas) {
        if (notas.isEmpty) {
          return EmptyStateView(
            icon: Icons.receipt_long_outlined,
            title: 'Sin notas de compra',
            message:
                'Toca "Nueva nota" para registrar facturas y notas de venta '
                'de ${campaign.nombre}.',
          );
        }

        final filtered = notas
            .where((summary) {
              switch (selectedFilter) {
                case _PurchaseNoteFilter.all:
                  break;
                case _PurchaseNoteFilter.discrepancy:
                  if (summary.isVoided || !summary.hasDiscrepancy) {
                    return false;
                  }
                case _PurchaseNoteFilter.mixedOrUsd:
                  if (!summary.hasUsdLine) {
                    return false;
                  }
                case _PurchaseNoteFilter.voided:
                  if (!summary.isVoided) {
                    return false;
                  }
              }
              return _matchesSearch(normalizedQuery, <String?>[
                summary.note.nroNota,
                summary.supplier.nombre,
                summary.note.fecha,
                summary.note.observaciones,
                summary.searchableText,
              ]);
            })
            .toList(growable: false);

        if (filtered.isEmpty) {
          return _NoFilterResultsView(
            searchQuery: searchQuery,
            onClearFilters: onClearFilters,
            fallbackMessage: 'Sin notas para el filtro seleccionado.',
          );
        }

        return PaginatedListView<PurchaseNoteSummary>(
          items: filtered,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemBuilder: (context, summary, _) {
            final note = summary.note;
            final isVoided = summary.isVoided;
            final hasDiscrepancy = !isVoided && summary.hasDiscrepancy;
            final hasPhoto =
                note.fotoUrl != null && note.fotoUrl!.trim().isNotEmpty;
            final displayAmountCents = isVoided
                ? note.totalDeclaradoBs
                : summary.netCents;

            return Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showPurchaseDetailSheet(
                  context,
                  summary: summary,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    'Nota ${note.nroNota}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          decoration: isVoided
                                              ? TextDecoration.lineThrough
                                              : null,
                                          color: isVoided
                                              ? colorScheme.onSurfaceVariant
                                              : null,
                                        ),
                                  ),
                                ),
                                if (hasPhoto) ...[
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.photo_outlined,
                                    size: 16,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Bs ${formatMoneyBs(displayAmountCents)}',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              decoration: isVoided
                                  ? TextDecoration.lineThrough
                                  : null,
                              color: isVoided
                                  ? colorScheme.onSurfaceVariant
                                  : colorScheme.onSurface,
                            ),
                          ),
                          if (!isVoided && !hasDiscrepancy) ...[
                            const SizedBox(width: 5),
                            Icon(
                              Icons.check_circle_outline,
                              size: 16,
                              color: semantic.successFg,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${summary.supplier.nombre} • ${note.fecha}${summary.hasUsdLine ? ' • USD' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (hasDiscrepancy) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusBadge(
                              label: 'Discrepancia > 0.50 Bs',
                              icon: Icons.warning_amber_rounded,
                              backgroundColor: semantic.dangerBg,
                              foregroundColor: semantic.dangerFg,
                            ),
                            Text(
                              'Declarado: Bs ${formatMoneyBs(note.totalDeclaradoBs)} · Calc: Bs ${formatMoneyBs(summary.grossCents)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: semantic.dangerFg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (isVoided) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            StatusBadge(
                              label: 'Anulada',
                              icon: Icons.block_outlined,
                              backgroundColor: semantic.dangerBg,
                              foregroundColor: semantic.dangerFg,
                            ),
                            if (summary.voidReason != null)
                              Text(
                                'Motivo: ${summary.voidReason}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: semantic.dangerFg,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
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
}

class _PorRecogerTab extends ConsumerStatefulWidget {
  const _PorRecogerTab({
    required this.campaignId,
    required this.searchQuery,
    required this.onClearFilters,
  });

  final String campaignId;
  final String searchQuery;
  final VoidCallback onClearFilters;

  @override
  ConsumerState<_PorRecogerTab> createState() => _PorRecogerTabState();
}

class _PorRecogerTabState extends ConsumerState<_PorRecogerTab> {
  final Set<String> _busyItemIds = <String>{};
  bool _isBatchReceiving = false;

  Future<void> _markAllReceived(List<PurchaseLineSummary> items) async {
    if (_isBatchReceiving || items.isEmpty) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Recibir todos'),
        content: Text(
          '¿Marcar ${items.length} insumos como recibidos hoy?',
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _isBatchReceiving = true);
    try {
      final count = await ref
          .read(comprasRepositoryProvider)
          .markItemsAsReceived(
            items.map((line) => line.item.id).toList(growable: false),
            receivedDate: todayCanonicalIsoDate(),
          );
      if (mounted) {
        triggerSuccessHaptic();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                count == 1
                    ? '1 insumo marcado como recibido.'
                    : '$count insumos marcados como recibidos.',
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    } finally {
      if (mounted) {
        setState(() => _isBatchReceiving = false);
      }
    }
  }

  Future<void> _markReceived(PurchaseLineSummary summary) async {
    final itemId = summary.item.id;
    if (_isBatchReceiving || _busyItemIds.contains(itemId)) {
      return;
    }
    setState(() => _busyItemIds.add(itemId));
    try {
      await ref
          .read(comprasRepositoryProvider)
          .markItemAsReceived(itemId, receivedDate: todayCanonicalIsoDate());
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '${summary.product.nombreCanonico} marcado como recibido.',
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    } finally {
      if (mounted) {
        setState(() => _busyItemIds.remove(itemId));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingAsync = ref.watch(
      pendingPickupStreamProvider(widget.campaignId),
    );
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return pendingAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar pendientes',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (lines) {
        if (lines.isEmpty) {
          return const EmptyStateView(
            icon: Icons.inventory_2_outlined,
            title: 'Sin insumos por recoger',
            message:
                'Las líneas de compra marcadas como "Por recoger" aparecerán '
                'aquí para confirmar su ingreso.',
          );
        }

        final normalizedQuery = _normalizeSearch(widget.searchQuery);
        final filtered = lines
            .where(
              (line) => _matchesSearch(normalizedQuery, <String?>[
                line.note.nroNota,
                line.supplier?.nombre,
                line.product.nombreCanonico,
                purchaseDestinationLabel(line.item.destino),
                line.item.destino,
                line.item.observaciones,
                line.note.observaciones,
              ]),
            )
            .toList(growable: false);
        if (filtered.isEmpty) {
          return _NoFilterResultsView(
            searchQuery: widget.searchQuery,
            onClearFilters: widget.onClearFilters,
          );
        }

        return Column(
          children: [
            if (filtered.length >= 2)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${filtered.length} insumos por recoger',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _isBatchReceiving
                            ? null
                            : () => _markAllReceived(filtered),
                        icon: _isBatchReceiving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.done_all_rounded, size: 18),
                        label: const Text('Recibir todos'),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final line = filtered[index];
                  final item = line.item;
                  final product = line.product;
                  final isBusy =
                      _isBatchReceiving || _busyItemIds.contains(item.id);
                  final supplierName = line.supplier?.nombre ?? '';
                  final subtitleParts = <String>[
                    'Nota ${line.note.nroNota}',
                    if (supplierName.isNotEmpty) supplierName,
                    line.note.fecha,
                  ];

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
                                      product.nombreCanonico,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitleParts.join(' • '),
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              StatusBadge(
                                label:
                                    '${formatQuantityValue(line.remainingQuantity)} ${product.unidad}',
                                backgroundColor: colorScheme.tertiaryContainer,
                                foregroundColor:
                                    colorScheme.onTertiaryContainer,
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            runSpacing: 4,
                            children: [
                              Text(purchaseDestinationLabel(item.destino)),
                              Text(
                                'P.U.: Bs ${formatPriceScale4(item.precioUnitBs)}',
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerRight,
                            child: FilledButton.tonalIcon(
                              onPressed: isBusy
                                  ? null
                                  : () => _markReceived(line),
                              icon: isBusy
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.check_circle_outline),
                              label: const Text('Marcar recibido'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DevolucionesTab extends ConsumerWidget {
  const _DevolucionesTab({
    required this.campaign,
    required this.searchQuery,
    required this.onClearFilters,
  });

  final Campana campaign;
  final String searchQuery;
  final VoidCallback onClearFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final returnsAsync = ref.watch(returnsStreamProvider(campaign.id));
    final isClosed = campaign.estado == CampanaEstados.cerrada;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return returnsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar devoluciones',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (lines) {
        if (lines.isEmpty) {
          return const EmptyStateView(
            icon: Icons.assignment_return_outlined,
            title: 'Sin devoluciones registradas',
            message:
                'Las devoluciones parciales o totales registradas sobre líneas '
                'de compra aparecerán aquí.',
          );
        }

        final normalizedQuery = _normalizeSearch(searchQuery);
        final filtered = lines
            .where(
              (line) => _matchesSearch(normalizedQuery, <String?>[
                line.note.nroNota,
                line.supplier?.nombre,
                line.product.nombreCanonico,
                line.note.fecha,
                line.item.observaciones,
              ]),
            )
            .toList(growable: false);
        if (filtered.isEmpty) {
          return _NoFilterResultsView(
            searchQuery: searchQuery,
            onClearFilters: onClearFilters,
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemCount: filtered.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            final line = filtered[index];
            final item = line.item;
            final product = line.product;
            final supplierName = line.supplier?.nombre ?? '';
            final subtitleParts = <String>[
              'Nota ${line.note.nroNota}',
              if (supplierName.isNotEmpty) supplierName,
              line.note.fecha,
            ];
            final canMutate = !isClosed && line.note.anuladoAt == null;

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
                                product.nombreCanonico,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitleParts.join(' • '),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusBadge(
                          label: purchaseDeliveryStateLabel(item.estadoEntrega),
                          backgroundColor: colorScheme.errorContainer,
                          foregroundColor: colorScheme.onErrorContainer,
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Devuelto: ${formatQuantityValue(item.cantidadDevuelta)} ${product.unidad}',
                          style: TextStyle(
                            color: colorScheme.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Comprado: ${formatQuantityValue(item.cantidadComprada)} ${product.unidad}',
                        ),
                        Text(
                          'Saldo: ${formatQuantityValue(line.remainingQuantity)} ${product.unidad}',
                        ),
                        Text(
                          'Neto: Bs ${formatMoneyBs(lineNetSubtotalCents(item))}',
                        ),
                      ],
                    ),
                    if (canMutate &&
                        (item.cantidadDevuelta > 0 ||
                            line.remainingQuantity > 0)) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.end,
                          children: [
                            if (item.cantidadDevuelta > 0)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: () async {
                                  final changed = await showRevertReturnDialog(
                                    context,
                                    item: item,
                                    product: product,
                                    noteNumber: line.note.nroNota,
                                  );
                                  if (changed && context.mounted) {
                                    ScaffoldMessenger.of(context)
                                      ..hideCurrentSnackBar()
                                      ..showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Devolución revertida.',
                                          ),
                                        ),
                                      );
                                  }
                                },
                                icon: const Icon(Icons.undo),
                                label: const Text('Revertir devolución'),
                              ),
                            if (line.remainingQuantity > 0)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: () => showReturnItemDialog(
                                  context,
                                  item: item,
                                  product: product,
                                  noteNumber: line.note.nroNota,
                                ),
                                icon: const Icon(
                                  Icons.assignment_return_outlined,
                                ),
                                label: const Text('Devolver saldo'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _TercerosPorCobrarTab extends ConsumerWidget {
  const _TercerosPorCobrarTab({
    required this.campaign,
    required this.searchQuery,
    required this.onClearFilters,
  });

  final Campana campaign;
  final String searchQuery;
  final VoidCallback onClearFilters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final thirdPartyAsync = ref.watch(
      thirdPartyAccountsStreamProvider(campaign.id),
    );
    final isClosed = campaign.estado == CampanaEstados.cerrada;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return thirdPartyAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar terceros',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (accounts) {
        if (accounts.isEmpty) {
          return const EmptyStateView(
            icon: Icons.account_balance_wallet_outlined,
            title: 'Sin cuentas por cobrar a terceros',
            message:
                'Las líneas de compra asignadas a "Tercero por cobrar" '
                'aparecerán aquí sin afectar el inventario de campaña.',
          );
        }

        final normalizedQuery = _normalizeSearch(searchQuery);
        final filtered = accounts
            .where(
              (account) => _matchesSearch(normalizedQuery, <String?>[
                account.thirdPartyName,
                account.note.nroNota,
                account.supplier?.nombre,
                account.product.nombreCanonico,
              ]),
            )
            .toList(growable: false);
        if (filtered.isEmpty) {
          return _NoFilterResultsView(
            searchQuery: searchQuery,
            onClearFilters: onClearFilters,
          );
        }

        final summary = ThirdPartyReceivablesSummary.fromAccounts(filtered);

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemCount: filtered.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Card(
                color: colorScheme.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Saldo por cobrar',
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: colorScheme.onPrimaryContainer,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Bs ${formatMoneyBs(summary.totalOutstandingCents)}',
                                  style: theme.textTheme.headlineSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: colorScheme.onPrimaryContainer,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          StatusBadge(
                            label:
                                '${summary.itemCount} ${summary.itemCount == 1 ? 'ítem' : 'ítems'}',
                            backgroundColor: colorScheme.primary,
                            foregroundColor: colorScheme.onPrimary,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          Text(
                            'Adeudado: Bs ${formatMoneyBs(summary.totalOwedCents)}',
                            style: TextStyle(
                              color: colorScheme.onPrimaryContainer,
                            ),
                          ),
                          Text(
                            'Cobrado: Bs ${formatMoneyBs(summary.totalCollectedCents)}',
                            style: TextStyle(
                              color: colorScheme.onPrimaryContainer,
                            ),
                          ),
                          if (summary.totalCreditCents > 0)
                            Text(
                              'Crédito: Bs ${formatMoneyBs(summary.totalCreditCents)}',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onPrimaryContainer,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }

            final account = filtered[index - 1];
            final item = account.item;
            final product = account.product;
            final supplierName = account.supplier?.nombre ?? '';
            final subtitleParts = <String>[
              'Nota ${account.note.nroNota}',
              if (supplierName.isNotEmpty) supplierName,
              account.note.fecha,
            ];

            final String badgeLabel;
            final Color badgeBg;
            final Color badgeFg;
            if (account.hasCredit) {
              badgeLabel = 'Crédito';
              badgeBg = colorScheme.tertiaryContainer;
              badgeFg = colorScheme.onTertiaryContainer;
            } else if (account.isSettled) {
              badgeLabel = 'Saldado';
              badgeBg = colorScheme.primaryContainer;
              badgeFg = colorScheme.onPrimaryContainer;
            } else {
              badgeLabel = 'Por cobrar';
              badgeBg = colorScheme.secondaryContainer;
              badgeFg = colorScheme.onSecondaryContainer;
            }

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
                                account.thirdPartyName.isEmpty
                                    ? 'Tercero'
                                    : account.thirdPartyName,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${product.nombreCanonico} • ${subtitleParts.join(' • ')}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusBadge(
                          label: badgeLabel,
                          backgroundColor: badgeBg,
                          foregroundColor: badgeFg,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Cantidad neta: ${formatQuantityValue(account.remainingQuantity)} ${product.unidad}',
                        ),
                        Text(
                          'P.U.: Bs ${formatPriceScale4(item.precioUnitBs)}',
                        ),
                        Text(purchaseDeliveryStateLabel(item.estadoEntrega)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Adeudado: Bs ${formatMoneyBs(account.owedCents)}',
                        ),
                        Text(
                          'Cobrado: Bs ${formatMoneyBs(account.collectedCents)}',
                        ),
                        if (account.hasCredit)
                          Text(
                            'Crédito: Bs ${formatMoneyBs(account.creditCents)}',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: colorScheme.tertiary,
                            ),
                          )
                        else
                          Text(
                            'Saldo: Bs ${formatMoneyBs(account.outstandingCents)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                      ],
                    ),
                    if (account.payments.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Abonos (${account.payments.length}):',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      for (final payment in account.payments)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                payment.observaciones != null &&
                                        payment.observaciones!.trim().isNotEmpty
                                    ? '${payment.fechaAbono} • Bs ${formatMoneyBs(payment.montoBs)} • ${payment.observaciones!.trim()}'
                                    : '${payment.fechaAbono} • Bs ${formatMoneyBs(payment.montoBs)}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Comprobante PDF',
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              onPressed: () async {
                                try {
                                  final file = await ref
                                      .read(pdfExportServiceProvider)
                                      .exportThirdPartyPaymentReceiptPdfFile(
                                        account: account,
                                        payment: payment,
                                      );
                                  await ref
                                      .read(fileShareServiceProvider)
                                      .shareFile(
                                        file.path,
                                        subject:
                                            'Recibo de abono · ${account.thirdPartyName}',
                                      );
                                } catch (error) {
                                  if (context.mounted) {
                                    showErrorSnackBar(
                                      context,
                                      mapDatabaseErrorMessage(error),
                                    );
                                  }
                                }
                              },
                              icon: const Icon(
                                Icons.picture_as_pdf_outlined,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                    ],
                    if (!isClosed && account.canRegisterPayment) ...[
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.tonalIcon(
                          onPressed: () => showThirdPartyPaymentSheet(
                            context,
                            account: account,
                            isCampaignClosed: isClosed,
                          ),
                          icon: const Icon(Icons.payments_outlined),
                          label: const Text('Registrar abono'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
