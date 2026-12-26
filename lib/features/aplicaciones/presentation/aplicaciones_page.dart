import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/app_segmented_control.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/paginated_list_view.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/aplicaciones_repository.dart';
import 'application_detail_sheet.dart';
import 'application_form_sheet.dart';
import 'application_providers.dart';
import 'application_ui.dart';
import 'crop_stage_board.dart';
import 'manage_stages_sheet.dart';

typedef _StageOption = ({int order, String name, String key});
enum _ApplicationsViewMode { byStage, list }

/// Field applications workspace with campaign switcher in the AppBar,
/// stage board, compact list cards, and modal filter sheet.
class AplicacionesPage extends ConsumerStatefulWidget {
  const AplicacionesPage({super.key});

  @override
  ConsumerState<AplicacionesPage> createState() => _AplicacionesPageState();
}

class _AplicacionesPageState extends ConsumerState<AplicacionesPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String? _selectedProducerId;
  String? _selectedPlotId;
  String? _selectedStageKey;
  _ApplicationsViewMode _viewMode = _ApplicationsViewMode.byStage;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedProducerId = null;
      _selectedPlotId = null;
      _selectedStageKey = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final allCampaigns = campanasAsync.value ?? const <Campana>[];
    final activeCampaigns = selectActiveApplicationCampaigns(allCampaigns);
    final selectedCampaign = resolveSelectedCampaign(
      activeCampaigns,
      ref.watch(selectedCampaignIdProvider),
    );

    return ScaffoldMessenger(
      child: Builder(
        builder: (messengerContext) => Scaffold(
          appBar: AppBar(
            title: CampaignAppBarTitle(
              title: 'Aplicaciones',
              campaigns: activeCampaigns,
              selectedCampaign: selectedCampaign,
              onSelected: (campaignId) {
                ref.read(selectedCampaignIdProvider.notifier).select(campaignId);
                setState(() {
                  _selectedProducerId = null;
                  _selectedPlotId = null;
                  _selectedStageKey = null;
                });
              },
            ),
            actions: [
              if (selectedCampaign != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => showManageStagesSheet(
                    messengerContext,
                    selectedCampaign.id,
                    isCampaignClosed:
                        selectedCampaign.estado == CampanaEstados.cerrada,
                  ),
                  icon: const Icon(Icons.tune),
                  label: const Text('Etapas'),
                ),
            ],
          ),
          floatingActionButton: selectedCampaign == null
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => showApplicationForm(
                    messengerContext,
                    selectedCampaign.id,
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Nueva aplicación'),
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
                  icon: Icons.eco_outlined,
                  title: 'Sin campaña activa',
                  message:
                      'Crea o activa una campaña en Productores para registrar y '
                      'consultar aplicaciones en campo.',
                );
              }

              return _ActiveCampaignApplicationsView(
                selectedCampaign: selectedCampaign,
                viewMode: _viewMode,
                onViewModeChanged: (mode) => setState(() => _viewMode = mode),
                searchController: _searchController,
                searchQuery: _searchQuery,
                onSearchChanged: (value) =>
                    setState(() => _searchQuery = value),
                onClearSearch: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
                selectedProducerId: _selectedProducerId,
                selectedPlotId: _selectedPlotId,
                selectedStageKey: _selectedStageKey,
                onFiltersApplied:
                    ({
                      required String? producerId,
                      required String? plotId,
                      required String? stageKey,
                    }) {
                      setState(() {
                        _selectedProducerId = producerId;
                        _selectedPlotId = plotId;
                        _selectedStageKey = stageKey;
                      });
                    },
                onClearFilters: _clearFilters,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ActiveCampaignApplicationsView extends ConsumerWidget {
  const _ActiveCampaignApplicationsView({
    required this.selectedCampaign,
    required this.viewMode,
    required this.onViewModeChanged,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.selectedProducerId,
    required this.selectedPlotId,
    required this.selectedStageKey,
    required this.onFiltersApplied,
    required this.onClearFilters,
  });

  final Campana selectedCampaign;
  final _ApplicationsViewMode viewMode;
  final ValueChanged<_ApplicationsViewMode> onViewModeChanged;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final String? selectedProducerId;
  final String? selectedPlotId;
  final String? selectedStageKey;
  final void Function({
    required String? producerId,
    required String? plotId,
    required String? stageKey,
  })
  onFiltersApplied;
  final VoidCallback onClearFilters;

  Future<void> _openFiltersSheet(
    BuildContext context, {
    required List<Productor> producers,
    required List<PlotWithRelations> campaignPlots,
    required List<_StageOption> stageOptions,
    required String? initialProducerId,
    required String? initialPlotId,
    required String? initialStageKey,
  }) async {
    var draftProducerId = initialProducerId;
    var draftPlotId = initialPlotId;
    var draftStageKey = initialStageKey;

    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setModalState) {
          final availablePlots =
              campaignPlots
                  .where(
                    (entry) =>
                        draftProducerId == null ||
                        entry.productor.id == draftProducerId,
                  )
                  .toList(growable: false)
                ..sort((a, b) {
                  final prodCmp = a.productor.nombre.toLowerCase().compareTo(
                    b.productor.nombre.toLowerCase(),
                  );
                  if (prodCmp != 0) {
                    return prodCmp;
                  }
                  return a.lote.nombreLote.toLowerCase().compareTo(
                    b.lote.nombreLote.toLowerCase(),
                  );
                });
          final effectiveDraftPlotId =
              draftPlotId != null &&
                  availablePlots.any((entry) => entry.lote.id == draftPlotId)
              ? draftPlotId
              : null;

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Filtrar aplicaciones',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String?>(
                    key: ValueKey<String?>('modal-prod-$draftProducerId'),
                    initialValue: draftProducerId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Productor'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Todos', overflow: TextOverflow.ellipsis),
                      ),
                      ...producers.map(
                        (producer) => DropdownMenuItem<String?>(
                          value: producer.id,
                          child: Text(
                            producer.nombre,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) => setModalState(() {
                      draftProducerId = value;
                      draftPlotId = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    key: ValueKey<String?>(
                      'modal-plot-$draftProducerId-$effectiveDraftPlotId',
                    ),
                    initialValue: effectiveDraftPlotId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Lote'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Todos', overflow: TextOverflow.ellipsis),
                      ),
                      ...availablePlots.map(
                        (entry) => DropdownMenuItem<String?>(
                          value: entry.lote.id,
                          child: Text(
                            draftProducerId == null
                                ? '${entry.lote.nombreLote} (${entry.productor.nombre})'
                                : entry.lote.nombreLote,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setModalState(() => draftPlotId = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    key: ValueKey<String?>('modal-stage-$draftStageKey'),
                    initialValue: draftStageKey,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Etapa'),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text(
                          'Todas las etapas',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ...stageOptions.map(
                        (stage) => DropdownMenuItem<String?>(
                          value: stage.key,
                          child: Text(
                            '${stage.order}. ${stage.name}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setModalState(() => draftStageKey = value),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            draftProducerId = null;
                            draftPlotId = null;
                            draftStageKey = null;
                            Navigator.of(sheetContext).pop(true);
                          },
                          child: const Text('Limpiar'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: () =>
                              Navigator.of(sheetContext).pop(true),
                          child: const Text('Aplicar'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (applied == true) {
      onFiltersApplied(
        producerId: draftProducerId,
        plotId: draftPlotId,
        stageKey: draftStageKey,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lotesAsync = ref.watch(lotesStreamProvider(''));
    final campaignPlots = (lotesAsync.value ?? const <PlotWithRelations>[])
        .where((entry) => entry.lote.campanaId == selectedCampaign.id)
        .toList(growable: false);

    final producersById = <String, Productor>{
      for (final entry in campaignPlots) entry.productor.id: entry.productor,
    };
    final producers = producersById.values.toList(
      growable: false,
    )..sort((a, b) => a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase()));

    final effectiveProducerId =
        selectedProducerId != null &&
            producersById.containsKey(selectedProducerId)
        ? selectedProducerId
        : null;

    final availablePlots = campaignPlots
        .where(
          (entry) =>
              effectiveProducerId == null ||
              entry.productor.id == effectiveProducerId,
        )
        .toList(growable: false);

    final effectivePlotId =
        selectedPlotId != null &&
            availablePlots.any((entry) => entry.lote.id == selectedPlotId)
        ? selectedPlotId
        : null;

    final unfilteredApps =
        ref
            .watch(
              applicationsStreamProvider((
                campaignId: selectedCampaign.id,
                producerId: null,
                plotId: null,
                stageOrder: null,
                stageName: null,
              )),
            )
            .value ??
        const <ApplicationSummary>[];

    final stageOptionsByKey = <String, _StageOption>{};
    for (final app in unfilteredApps) {
      final trimmedName = app.stageName.trim();
      final key = '${app.stageOrder}\u0000$trimmedName';
      stageOptionsByKey.putIfAbsent(
        key,
        () => (order: app.stageOrder, name: trimmedName, key: key),
      );
    }
    final stageOptions = stageOptionsByKey.values.toList(growable: false)
      ..sort((a, b) {
        final orderCmp = a.order.compareTo(b.order);
        if (orderCmp != 0) {
          return orderCmp;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

    final selectedStage = selectedStageKey != null
        ? stageOptionsByKey[selectedStageKey]
        : null;

    final filterKey = (
      campaignId: selectedCampaign.id,
      producerId: effectiveProducerId,
      plotId: effectivePlotId,
      stageOrder: selectedStage?.order,
      stageName: selectedStage?.name,
    );
    final applicationsAsync = ref.watch(applicationsStreamProvider(filterKey));
    final normalizedQuery = _normalizeAppSearch(searchQuery);

    final activeFilterChips = <ActiveFilterChipData>[];
    if (effectiveProducerId != null) {
      final name = producersById[effectiveProducerId]!.nombre;
      activeFilterChips.add(
        ActiveFilterChipData(
          label: name,
          onDeleted: () => onFiltersApplied(
            producerId: null,
            plotId: null,
            stageKey: selectedStage?.key,
          ),
        ),
      );
    }
    if (effectivePlotId != null) {
      final plot = availablePlots
          .firstWhere((entry) => entry.lote.id == effectivePlotId)
          .lote;
      activeFilterChips.add(
        ActiveFilterChipData(
          label: plot.nombreLote,
          onDeleted: () => onFiltersApplied(
            producerId: effectiveProducerId,
            plotId: null,
            stageKey: selectedStage?.key,
          ),
        ),
      );
    }
    if (selectedStage != null) {
      activeFilterChips.add(
        ActiveFilterChipData(
          label: '${selectedStage.order}. ${selectedStage.name}',
          onDeleted: () => onFiltersApplied(
            producerId: effectiveProducerId,
            plotId: effectivePlotId,
            stageKey: null,
          ),
        ),
      );
    }

    final hasActiveFilter =
        activeFilterChips.isNotEmpty || normalizedQuery.isNotEmpty;

    final effectiveMode = campaignPlots.isEmpty
        ? _ApplicationsViewMode.list
        : viewMode;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (campaignPlots.isNotEmpty) ...[
                AppSegmentedControl<_ApplicationsViewMode>(
                  options: const [
                    AppSegmentedOption<_ApplicationsViewMode>(
                      value: _ApplicationsViewMode.byStage,
                      label: 'Por etapa',
                    ),
                    AppSegmentedOption<_ApplicationsViewMode>(
                      value: _ApplicationsViewMode.list,
                      label: 'Lista',
                    ),
                  ],
                  selected: effectiveMode,
                  onChanged: onViewModeChanged,
                ),
                const SizedBox(height: 10),
              ],
              if (effectiveMode == _ApplicationsViewMode.list)
                AppSearchFilterBar(
                  controller: searchController,
                  onChanged: onSearchChanged,
                  onClearSearch: onClearSearch,
                  hintText: 'Buscar lote, socio, etapa o producto...',
                  activeFilterCount: activeFilterChips.length,
                  activeFilterChips: activeFilterChips,
                  onClearAllFilters: activeFilterChips.isNotEmpty
                      ? onClearFilters
                      : null,
                  onOpenFilters: () => _openFiltersSheet(
                    context,
                    producers: producers,
                    campaignPlots: campaignPlots,
                    stageOptions: stageOptions,
                    initialProducerId: effectiveProducerId,
                    initialPlotId: effectivePlotId,
                    initialStageKey: selectedStage?.key,
                  ),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        if (effectiveMode == _ApplicationsViewMode.byStage)
          Expanded(
            child: CropStageBoard(
              campaignId: selectedCampaign.id,
              campaignPlots: campaignPlots,
              applications: unfilteredApps,
            ),
          )
        else
          Expanded(
            child: applicationsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => EmptyStateView(
                icon: Icons.error_outline,
                title: 'Error al cargar aplicaciones',
                message: mapApplicationErrorMessage(error),
              ),
              data: (items) {
                final filtered = normalizedQuery.isEmpty
                    ? items
                    : items
                          .where(
                            (item) => _applicationMatchesQuery(
                              item,
                              normalizedQuery,
                            ),
                          )
                          .toList(growable: false);
                if (filtered.isEmpty) {
                  if (hasActiveFilter) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.only(bottom: 96),
                      child: EmptyStateView(
                        icon: Icons.filter_alt_off_outlined,
                        title: 'Sin aplicaciones para los filtros',
                        message:
                            'Prueba cambiando el texto, productor, lote o etapa seleccionada.',
                        action: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: onClearFilters,
                          icon: const Icon(Icons.clear),
                          label: const Text('Limpiar filtros'),
                        ),
                      ),
                    );
                  }
                  return const EmptyStateView(
                    icon: Icons.eco_outlined,
                    title: 'Sin aplicaciones registradas',
                    message:
                        'Toca "Nueva aplicación" para registrar fumigadas y '
                        'calcular consumos FIFO por productor y lote.',
                  );
                }

                return PaginatedListView<ApplicationSummary>(
                  items: filtered,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  itemBuilder: (context, item, _) => _ApplicationSummaryCard(
                    summary: item,
                    onTap: () => showApplicationDetail(context, item.id),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _ApplicationSummaryCard extends StatelessWidget {
  const _ApplicationSummaryCard({required this.summary, required this.onTap});

  final ApplicationSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final isAnnulled = summary.activeItemCount == 0;
    final hasPending = !isAnnulled && summary.pendingItemCount > 0;
    final hasPrepaid = !isAnnulled && summary.prepaidDiscountCents > 0;
    final pendingLabel = summary.pendingItemCount == 1
        ? '1 pendiente de factura'
        : '${summary.pendingItemCount} pendientes de factura';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      '${summary.stageOrder}. ${summary.stageName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isAnnulled ? colorScheme.onSurfaceVariant : null,
                        decoration: isAnnulled
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    formatBs(summary.netCents),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isAnnulled
                          ? colorScheme.onSurfaceVariant
                          : colorScheme.primary,
                      decoration: isAnnulled
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                '${summary.producerName} (${summary.plotName}) • '
                '${formatHectaresValue(summary.area)} ha • ${summary.date}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (isAnnulled || hasPending || hasPrepaid) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (isAnnulled)
                      ApplicationStatusBadge(
                        icon: Icons.cancel_outlined,
                        label: 'Anulada',
                        backgroundColor: semantic.dangerBg,
                        foregroundColor: semantic.dangerFg,
                      ),
                    if (hasPending)
                      ApplicationStatusBadge(
                        icon: Icons.warning_amber_rounded,
                        label: pendingLabel,
                        backgroundColor: semantic.dangerBg,
                        foregroundColor: semantic.dangerFg,
                      ),
                    if (hasPrepaid)
                      ApplicationStatusBadge(
                        label:
                            'Prepagado -${formatBs(summary.prepaidDiscountCents)}',
                        backgroundColor: semantic.neutralBg,
                        foregroundColor: semantic.neutralFg,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _normalizeAppSearch(String input) {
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

bool _applicationMatchesQuery(
  ApplicationSummary summary,
  String normalizedQuery,
) {
  if (normalizedQuery.isEmpty) {
    return true;
  }
  final fields = <String?>[
    summary.plotName,
    summary.producerName,
    summary.stageName,
    summary.date,
    summary.notes,
    ...summary.productNames,
  ];
  for (final field in fields) {
    if (field != null &&
        field.isNotEmpty &&
        _normalizeAppSearch(field).contains(normalizedQuery)) {
      return true;
    }
  }
  return false;
}
