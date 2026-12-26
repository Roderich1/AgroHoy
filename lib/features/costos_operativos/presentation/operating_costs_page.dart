import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../ocr/presentation/quick_expense_scan_flow.dart';
import '../domain/operating_cost_models.dart';
import 'operating_cost_form_sheet.dart';
import 'operating_costs_providers.dart';

/// Displays and manages non-agrochemical operating costs and third-party seed
/// sales prorated across producers for a campaign.
class OperatingCostsPage extends ConsumerStatefulWidget {
  const OperatingCostsPage({super.key, this.initialCampaignId});

  final String? initialCampaignId;

  @override
  ConsumerState<OperatingCostsPage> createState() => _OperatingCostsPageState();
}

class _OperatingCostsPageState extends ConsumerState<OperatingCostsPage> {
  String? _pendingInitialCampaignId;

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
  }

  @override
  void didUpdateWidget(covariant OperatingCostsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
  }

  List<Campana> _sortCampaigns(List<Campana> campaigns) {
    final sorted = campaigns.toList(growable: true);
    int priority(String estado) {
      switch (estado) {
        case CampanaEstados.activa:
          return 0;
        case CampanaEstados.planificada:
          return 1;
        case CampanaEstados.cerrada:
          return 2;
        default:
          return 3;
      }
    }

    sorted.sort((a, b) {
      final p = priority(a.estado).compareTo(priority(b.estado));
      if (p != 0) return p;
      final d = b.fechaInicio.compareTo(a.fechaInicio);
      if (d != 0) return d;
      return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    });
    return List<Campana>.unmodifiable(sorted);
  }

  Future<void> _confirmVoid(OperatingCostEntry entry) async {
    final reasonController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Anular costo operativo'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Se conservará el historial de "${entry.detail}", pero se excluirá de la rentabilidad.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: reasonController,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Motivo de anulación',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Indica el motivo de anulación.';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.of(dialogContext).pop(true);
              }
            },
            child: const Text('Confirmar anulación'),
          ),
        ],
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (confirmed != true || !mounted) return;

    try {
      await ref
          .read(operatingCostsRepositoryProvider)
          .voidEntry(entry.id, reason: reason);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Costo operativo anulado.')),
        );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _collectSeed(OperatingCostEntry entry) async {
    final now = DateTime.now();
    final today =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    final result =
        await showDialog<({String date, String reference, bool registerInCash})>(
          context: context,
          builder: (dialogContext) => _CollectSeedDialog(
            entry: entry,
            initialDate: today,
          ),
        );
    if (result == null || !mounted) return;
    try {
      await ref
          .read(operatingCostsRepositoryProvider)
          .markSeedReceivableCollected(
            entry.id,
            collectionDate: result.date,
            registerInCashLedger: result.registerInCash,
            reference: result.reference.isEmpty ? null : result.reference,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.registerInCash
                  ? 'Semilla marcada como cobrada y registrada en Caja Común.'
                  : 'Semilla marcada como cobrada.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final ordered = _sortCampaigns(campanasAsync.value ?? const <Campana>[]);
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(ordered, preferredId);
    final isClosed = selectedCampaign?.estado == CampanaEstados.cerrada;

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Costos operativos',
          campaigns: ordered,
          selectedCampaign: selectedCampaign,
          onSelected: (id) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(id);
          },
        ),
        actions: [
          if (selectedCampaign != null && !isClosed)
            IconButton(
              tooltip: 'Escanear gasto rápido',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => showQuickExpenseScanQueue(
                context,
                campaignId: selectedCampaign.id,
              ),
              icon: const Icon(Icons.document_scanner_outlined),
            ),
        ],
      ),
      floatingActionButton: selectedCampaign == null || isClosed
          ? null
          : FloatingActionButton.extended(
              onPressed: () async {
                final saved = await showOperatingCostFormSheet(
                  context,
                  campaignId: selectedCampaign.id,
                );
                if (saved == true && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Costo operativo registrado.'),
                    ),
                  );
                }
              },
              icon: const Icon(Icons.add),
              label: const Text('Nuevo costo'),
            ),
      body: selectedCampaign == null
          ? const EmptyStateView(
              icon: Icons.agriculture_outlined,
              title: 'Sin campañas registradas',
              message: 'Crea una campaña para registrar costos operativos y su prorrateo.',
            )
          : _OperatingCostsBody(
              selectedCampaign: selectedCampaign,
              isClosed: isClosed,
              onVoid: _confirmVoid,
              onCollectSeed: _collectSeed,
            ),
    );
  }
}

enum _OperatingCostStatusFilter {
  all('Todos'),
  active('Activos'),
  voided('Anulados');

  const _OperatingCostStatusFilter(this.label);
  final String label;
}

String _normalizeCostSearch(String input) => input
    .toLowerCase()
    .trim()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ü', 'u')
    .replaceAll('ñ', 'n');

class _OperatingCostsBody extends ConsumerStatefulWidget {
  const _OperatingCostsBody({
    required this.selectedCampaign,
    required this.isClosed,
    required this.onVoid,
    required this.onCollectSeed,
  });

  final Campana selectedCampaign;
  final bool isClosed;
  final ValueChanged<OperatingCostEntry> onVoid;
  final ValueChanged<OperatingCostEntry> onCollectSeed;

  @override
  ConsumerState<_OperatingCostsBody> createState() =>
      _OperatingCostsBodyState();
}

class _OperatingCostsBodyState extends ConsumerState<_OperatingCostsBody> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  OperatingCostKind? _selectedKind;
  _OperatingCostStatusFilter _statusFilter = _OperatingCostStatusFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedKind = null;
      _statusFilter = _OperatingCostStatusFilter.all;
    });
  }

  Future<void> _openFilterSheet() async {
    OperatingCostKind? tempKind = _selectedKind;
    _OperatingCostStatusFilter tempStatus = _statusFilter;
    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Filtrar costos operativos',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Estado',
                  style: Theme.of(sheetContext).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final status in _OperatingCostStatusFilter.values)
                      ChoiceChip(
                        label: Text(status.label),
                        selected: tempStatus == status,
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: (_) =>
                            setSheetState(() => tempStatus = status),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Categoría',
                  style: Theme.of(sheetContext).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Todas'),
                      selected: tempKind == null,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: (_) => setSheetState(() => tempKind = null),
                    ),
                    for (final kind in OperatingCostKind.values)
                      ChoiceChip(
                        label: Text(kind.label),
                        selected: tempKind == kind,
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        onSelected: (_) => setSheetState(() => tempKind = kind),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () {
                          setSheetState(() {
                            tempKind = null;
                            tempStatus = _OperatingCostStatusFilter.all;
                          });
                        },
                        child: const Text('Limpiar'),
                      ),
                    ),
                    const SizedBox(width: 10),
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
        _selectedKind = tempKind;
        _statusFilter = tempStatus;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedCampaign = widget.selectedCampaign;
    final isClosed = widget.isClosed;
    final onVoid = widget.onVoid;
    final onCollectSeed = widget.onCollectSeed;
    final entriesAsync = ref.watch(
      operatingCostEntriesProvider(selectedCampaign.id),
    );
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return Column(
      children: [
        if (isClosed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: StatusBadge(
                label: 'Campaña cerrada · Solo lectura',
                backgroundColor: semantic.neutralBg,
                foregroundColor: semantic.neutralFg,
              ),
            ),
          ),
        Expanded(
          child: entriesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar costos operativos',
              message: mapDatabaseErrorMessage(error),
            ),
            data: (entries) {
              var totalExpenses = 0;
              var totalRevenues = 0;
              var totalReceivable = 0;
              final seedReceivables = <OperatingCostEntry>[];
              for (final entry in entries) {
                if (entry.voidReason != null) continue;
                if (entry.kind.isRevenue) {
                  totalRevenues = ScaledDecimal.safeAdd(
                    totalRevenues,
                    entry.amountCents,
                  );
                  if (entry.collectionStatus ==
                      OperatingCostCollectionStatus.onCredit) {
                    seedReceivables.add(entry);
                    totalReceivable = ScaledDecimal.safeAdd(
                      totalReceivable,
                      entry.amountCents,
                    );
                  }
                } else {
                  totalExpenses = ScaledDecimal.safeAdd(
                    totalExpenses,
                    entry.amountCents,
                  );
                }
              }
              final netImpact = ScaledDecimal.safeSubtract(
                totalRevenues,
                totalExpenses,
              );
              final normalizedQuery = _normalizeCostSearch(_searchQuery);
              final filteredEntries = entries.where((entry) {
                final isVoided = entry.voidReason != null;
                if (_statusFilter == _OperatingCostStatusFilter.active &&
                    isVoided) {
                  return false;
                }
                if (_statusFilter == _OperatingCostStatusFilter.voided &&
                    !isVoided) {
                  return false;
                }
                if (_selectedKind != null && entry.kind != _selectedKind) {
                  return false;
                }
                if (normalizedQuery.isEmpty) {
                  return true;
                }
                final haystack = _normalizeCostSearch(
                  [
                    entry.detail,
                    entry.kind.label,
                    entry.thirdPartyName ?? '',
                    entry.reference ?? '',
                    entry.date,
                    for (final a in entry.allocations) a.producerName,
                  ].join(' '),
                );
                return haystack.contains(normalizedQuery);
              }).toList(growable: false);

              final activeChips = <ActiveFilterChipData>[
                if (_statusFilter != _OperatingCostStatusFilter.all)
                  ActiveFilterChipData(
                    label: _statusFilter.label,
                    onDeleted: () => setState(
                      () => _statusFilter = _OperatingCostStatusFilter.all,
                    ),
                  ),
                if (_selectedKind != null)
                  ActiveFilterChipData(
                    label: _selectedKind!.label,
                    onDeleted: () => setState(() => _selectedKind = null),
                  ),
              ];
              final hasActiveFilter =
                  normalizedQuery.isNotEmpty || activeChips.isNotEmpty;

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SectionHeader(title: 'Resumen operativo'),
                          Divider(
                            height: 20,
                            color: colorScheme.outlineVariant,
                          ),
                          Wrap(
                            spacing: 16,
                            runSpacing: 10,
                            children: [
                              _SummaryItem(
                                label: 'Costos operativos',
                                value:
                                    'Bs ${ScaledDecimal.format(totalExpenses, scale: 2)}',
                              ),
                              _SummaryItem(
                                label: 'Venta semilla terceros',
                                value:
                                    'Bs ${ScaledDecimal.format(totalRevenues, scale: 2)}',
                              ),
                              _SummaryItem(
                                label: 'Impacto neto',
                                value:
                                    'Bs ${ScaledDecimal.format(netImpact, scale: 2)}',
                                highlight: true,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (seedReceivables.isNotEmpty) ...[
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                SoftIconBox(
                                  icon: Icons.payments_outlined,
                                  color: semantic.warningFg,
                                  size: 38,
                                  iconSize: 19,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Semilla fiada por cobrar',
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        'Total pendiente: Bs ${ScaledDecimal.format(totalReceivable, scale: 2)}',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: semantic.warningFg,
                                              fontWeight: FontWeight.w600,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            Divider(
                              height: 20,
                              color: colorScheme.outlineVariant,
                            ),
                            for (final entry in seedReceivables)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      entry.thirdPartyName!,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${entry.date} · ${entry.detail}',
                                    ),
                                    trailing: Text(
                                      'Bs ${ScaledDecimal.format(entry.amountCents, scale: 2)}',
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ),
                                  if (!isClosed)
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: FilledButton.tonalIcon(
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(48, 48),
                                        ),
                                        onPressed: () => onCollectSeed(entry),
                                        icon: const Icon(
                                          Icons.payments_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('Marcar cobrado'),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (entries.isEmpty)
                    const EmptyStateView(
                      icon: Icons.receipt_long_outlined,
                      title: 'Sin costos registrados',
                      message: 'Registra semilla, fletes, cosecha, maquinaria o diésel para prorratear entre productores.',
                    )
                  else ...[
                    AppSearchFilterBar(
                      controller: _searchController,
                      hintText:
                          'Buscar detalle, categoría, socio o comprobante...',
                      onChanged: (value) =>
                          setState(() => _searchQuery = value),
                      onClearSearch: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                      onOpenFilters: _openFilterSheet,
                      activeFilterCount: activeChips.length,
                      activeFilterChips: activeChips,
                      onClearAllFilters: activeChips.isNotEmpty
                          ? () => setState(() {
                              _selectedKind = null;
                              _statusFilter = _OperatingCostStatusFilter.all;
                            })
                          : null,
                    ),
                    const SizedBox(height: 10),
                    if (filteredEntries.isEmpty && hasActiveFilter)
                      EmptyStateView(
                        icon: Icons.filter_alt_off_outlined,
                        title: 'Sin resultados',
                        message: 'No hay costos que coincidan con los filtros.',
                        action: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: _clearFilters,
                          child: const Text('Limpiar filtros'),
                        ),
                      )
                    else
                      for (final entry in filteredEntries) ...[
                        _OperatingCostCard(
                          entry: entry,
                          isCampaignClosed: isClosed,
                          onVoid: () => onVoid(entry),
                          onCollectSeed: () => onCollectSeed(entry),
                        ),
                        const SizedBox(height: 10),
                      ],
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SummaryItem extends StatelessWidget {
  const _SummaryItem({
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
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: highlight ? colorScheme.primary : colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

class _OperatingCostCard extends StatelessWidget {
  const _OperatingCostCard({
    required this.entry,
    required this.isCampaignClosed,
    required this.onVoid,
    required this.onCollectSeed,
  });

  final OperatingCostEntry entry;
  final bool isCampaignClosed;
  final VoidCallback onVoid;
  final VoidCallback onCollectSeed;

  IconData _kindIcon(OperatingCostKind kind) => switch (kind) {
    OperatingCostKind.thirdPartySeedSale => Icons.payments_outlined,
    OperatingCostKind.grainFreight ||
    OperatingCostKind.inputFreight => Icons.local_shipping_outlined,
    OperatingCostKind.diesel => Icons.local_gas_station_outlined,
    OperatingCostKind.harvest ||
    OperatingCostKind.machinery => Icons.agriculture_outlined,
    OperatingCostKind.seed ||
    OperatingCostKind.baseFertilizer => Icons.spa_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final isVoided = entry.voidReason != null;
    final isPendingCredit =
        !isVoided &&
        entry.kind.isRevenue &&
        entry.collectionStatus == OperatingCostCollectionStatus.onCredit;
    final iconColor = isVoided
        ? colorScheme.onSurfaceVariant
        : entry.kind.isRevenue
        ? semantic.successFg
        : colorScheme.primary;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SoftIconBox(
                  icon: _kindIcon(entry.kind),
                  color: iconColor,
                  size: 38,
                  iconSize: 19,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.detail,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          decoration: isVoided
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${entry.date} · ${entry.kind.label} · ${entry.allocationBasis.label}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      'Total: Bs ${ScaledDecimal.format(entry.amountCents, scale: 2)}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        decoration: isVoided
                            ? TextDecoration.lineThrough
                            : null,
                        color: isVoided
                            ? colorScheme.onSurfaceVariant
                            : entry.kind.isRevenue
                            ? semantic.successFg
                            : colorScheme.onSurface,
                      ),
                    ),
                    if (isVoided || isPendingCredit) ...[
                      const SizedBox(height: 4),
                      StatusBadge(
                        label: isVoided ? 'Anulado' : 'Por cobrar',
                        backgroundColor: isVoided
                            ? semantic.dangerBg
                            : semantic.warningBg,
                        foregroundColor: isVoided
                            ? semantic.dangerFg
                            : semantic.warningFg,
                      ),
                    ],
                  ],
                ),
              ],
            ),
            if (entry.dieselDeductionCents > 0) ...[
              const SizedBox(height: 6),
              Text(
                'Desc. diésel: Bs ${ScaledDecimal.format(entry.dieselDeductionCents, scale: 2)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
            const SizedBox(height: 6),
            if (entry.recordingMode == OperatingCostRecordingMode.directAmount)
              Text(
                'Monto total',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              Text(
                '${ScaledDecimal.format(entry.quantityScale4, scale: 4, trimTrailingZeros: true)} ${entry.unit.code}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            if (entry.currency == OperatingCostCurrency.usd)
              Text(
                '${entry.recordingMode == OperatingCostRecordingMode.directAmount ? 'Monto original' : 'Precio unitario original'}: '
                'USD ${ScaledDecimal.format(entry.originalUnitPriceScale4, scale: 4, trimTrailingZeros: true)} · '
                'TC ${ScaledDecimal.format(entry.exchangeRateScale4, scale: 4, trimTrailingZeros: true)}',
              ),
            if (entry.kind.isRevenue)
              Text(
                '${entry.collectionStatus?.label ?? 'Cobro sin registrar'}'
                '${entry.thirdPartyName == null ? '' : ' · ${entry.thirdPartyName}'}',
              ),
            if (entry.reference != null) ...[
              const SizedBox(height: 2),
              Text(
                'Ref.: ${entry.reference}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (isVoided) ...[
              const SizedBox(height: 4),
              Text(
                'Motivo de anulación: ${entry.voidReason}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: semantic.dangerFg,
                ),
              ),
            ],
            Divider(height: 16, color: colorScheme.outlineVariant),
            for (final allocation in entry.allocations)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        allocation.producerName,
                        style: theme.textTheme.bodySmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      'Bs ${ScaledDecimal.format(allocation.amountCents, scale: 2)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            if (!isVoided && !isCampaignClosed) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  if (entry.kind.isRevenue &&
                      entry.collectionStatus ==
                          OperatingCostCollectionStatus.onCredit)
                    FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: onCollectSeed,
                      icon: const Icon(Icons.payments_outlined, size: 18),
                      label: const Text('Marcar cobrado'),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: onVoid,
                    icon: const Icon(Icons.block_outlined, size: 18),
                    label: const Text('Anular'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CollectSeedDialog extends StatefulWidget {
  const _CollectSeedDialog({
    required this.entry,
    required this.initialDate,
  });

  final OperatingCostEntry entry;
  final String initialDate;

  @override
  State<_CollectSeedDialog> createState() => _CollectSeedDialogState();
}

class _CollectSeedDialogState extends State<_CollectSeedDialog> {
  late final TextEditingController _dateController;
  final _refController = TextEditingController();
  bool _registerInCash = false;

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: widget.initialDate);
  }

  @override
  void dispose() {
    _dateController.dispose();
    _refController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Marcar semilla cobrada'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.entry.thirdPartyName ?? widget.entry.detail} · Bs ${ScaledDecimal.format(widget.entry.amountCents, scale: 2)}',
            ),
            const SizedBox(height: 12),
            FieldDateChips(
              controller: _dateController,
              label: 'Fecha de cobro',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _refController,
              maxLength: 120,
              decoration: const InputDecoration(
                labelText: 'Comprobante (opcional)',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Registrar ingreso en Caja Común'),
              value: _registerInCash,
              onChanged: (value) => setState(() => _registerInCash = value),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            date: _dateController.text.trim(),
            reference: _refController.text.trim(),
            registerInCash: _registerInCash,
          )),
          child: const Text('Confirmar cobro'),
        ),
      ],
    );
  }
}
