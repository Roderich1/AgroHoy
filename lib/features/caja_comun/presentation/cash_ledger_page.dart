import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/app_search_filter_bar.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../exportacion/presentation/exportacion_providers.dart';
import '../../ocr/presentation/quick_expense_scan_flow.dart';
import '../domain/cash_ledger.dart';
import 'cash_ledger_providers.dart';
import 'cash_movement_form_sheet.dart';

/// Displays the common cash ledger, partner accounts, and observed balance
/// verifications for a campaign.
class CashLedgerPage extends ConsumerStatefulWidget {
  const CashLedgerPage({super.key, this.initialCampaignId});

  final String? initialCampaignId;

  @override
  ConsumerState<CashLedgerPage> createState() => _CashLedgerPageState();
}

class _CashLedgerPageState extends ConsumerState<CashLedgerPage> {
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
  void didUpdateWidget(covariant CashLedgerPage oldWidget) {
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

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final ordered = _sortCampaigns(campanasAsync.value ?? const <Campana>[]);
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(ordered, preferredId);
    final isClosed = selectedCampaign?.estado == CampanaEstados.cerrada;

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: CampaignAppBarTitle(
            title: 'Caja común',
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
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Movimientos'),
              Tab(text: 'Socios'),
              Tab(text: 'Verificaciones'),
            ],
          ),
        ),
        body: selectedCampaign == null
            ? const EmptyStateView(
                icon: Icons.account_balance_wallet_outlined,
                title: 'Sin campañas registradas',
                message: 'Crea una campaña para llevar el libro de caja común y cuentas de socios.',
              )
            : _CashLedgerBody(
                selectedCampaign: selectedCampaign,
                isClosed: isClosed,
              ),
      ),
    );
  }
}

class _CashLedgerBody extends ConsumerWidget {
  const _CashLedgerBody({
    required this.selectedCampaign,
    required this.isClosed,
  });

  final Campana selectedCampaign;
  final bool isClosed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshotAsync = ref.watch(
      cashLedgerSnapshotProvider(selectedCampaign.id),
    );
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
        if (!isClosed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () async {
                    final saved = await showCashMovementFormSheet(
                      context,
                      campaignId: selectedCampaign.id,
                    );
                    if (saved == true && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Movimiento registrado en caja común.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Nuevo movimiento'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () async {
                    final saved = await showCashVerificationSheet(
                      context,
                      campaignId: selectedCampaign.id,
                    );
                    if (saved == true && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Verificación de saldo registrada.'),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('Verificar saldo'),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () async {
                    final saved = await showPartnerCompensationSheet(
                      context,
                      campaignId: selectedCampaign.id,
                    );
                    if (saved == true && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Compensación entre socios registrada.',
                          ),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.swap_horiz_outlined, size: 18),
                  label: const Text('Compensar socios'),
                ),
              ],
            ),
          ),
        Expanded(
          child: snapshotAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar caja común',
              message: mapDatabaseErrorMessage(error),
            ),
            data: (snapshot) => TabBarView(
              children: [
                _MovementsTab(
                  snapshot: snapshot,
                  isClosed: isClosed,
                  campaignName: selectedCampaign.nombre,
                ),
                _PartnersTab(snapshot: snapshot, isClosed: isClosed),
                _VerificationsTab(snapshot: snapshot),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

enum _CashMovementFilter {
  all('Todos'),
  income('Ingresos'),
  expense('Egresos'),
  voided('Anulados');

  const _CashMovementFilter(this.label);
  final String label;
}

String _normalizeCashSearch(String input) => input
    .toLowerCase()
    .trim()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ü', 'u')
    .replaceAll('ñ', 'n');

class _MovementsTab extends ConsumerStatefulWidget {
  const _MovementsTab({
    required this.snapshot,
    required this.isClosed,
    required this.campaignName,
  });

  final CashLedgerSnapshot snapshot;
  final bool isClosed;
  final String campaignName;

  @override
  ConsumerState<_MovementsTab> createState() => _MovementsTabState();
}

class _MovementsTabState extends ConsumerState<_MovementsTab> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  _CashMovementFilter _filter = _CashMovementFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _filter = _CashMovementFilter.all;
    });
  }

  Future<void> _openFilterSheet() async {
    final selected = await showModalBottomSheet<_CashMovementFilter>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Filtrar movimientos',
                style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in _CashMovementFilter.values)
                    ChoiceChip(
                      label: Text(option.label),
                      selected: _filter == option,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: (_) =>
                          Navigator.of(sheetContext).pop(option),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() => _filter = selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.snapshot;
    final isClosed = widget.isClosed;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    final normalizedQuery = _normalizeCashSearch(_searchQuery);
    final filteredEntries = snapshot.entries.reversed.where((entry) {
      switch (_filter) {
        case _CashMovementFilter.all:
          break;
        case _CashMovementFilter.income:
          if (entry.isVoided || entry.signedCents < 0) return false;
          break;
        case _CashMovementFilter.expense:
          if (entry.isVoided || entry.signedCents >= 0) return false;
          break;
        case _CashMovementFilter.voided:
          if (!entry.isVoided) return false;
          break;
      }
      if (normalizedQuery.isEmpty) {
        return true;
      }
      final haystack = _normalizeCashSearch(
        [
          entry.description,
          entry.partnerName ?? '',
          entry.category.label,
          entry.originCampaignName ?? '',
          entry.date,
        ].join(' '),
      );
      return haystack.contains(normalizedQuery);
    }).toList(growable: false);

    final activeChips = <ActiveFilterChipData>[
      if (_filter != _CashMovementFilter.all)
        ActiveFilterChipData(
          label: _filter.label,
          onDeleted: () => setState(() => _filter = _CashMovementFilter.all),
        ),
    ];
    final hasActiveFilter =
        normalizedQuery.isNotEmpty || _filter != _CashMovementFilter.all;

    var agriculturalOutflow = 0;
    var personalOutflow = 0;
    var thirdPartyLoansNet = 0;
    for (final entry in snapshot.entries) {
      if (entry.isVoided) continue;
      if (entry.category == CashCategory.agriculturalExpense) {
        agriculturalOutflow = ScaledDecimal.safeSubtract(
          agriculturalOutflow,
          entry.signedCents,
        );
      } else if (entry.category == CashCategory.personalExpense) {
        personalOutflow = ScaledDecimal.safeSubtract(
          personalOutflow,
          entry.signedCents,
        );
      } else if (entry.category == CashCategory.thirdPartyLoan ||
          entry.category == CashCategory.loanRepayment) {
        thirdPartyLoansNet = ScaledDecimal.safeAdd(
          thirdPartyLoansNet,
          entry.signedCents,
        );
      }
    }

    final latest = snapshot.verification;
    final balanceColor = snapshot.closingCents < 0
        ? const Color(0xFFFCA5A5)
        : Colors.white;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: AppTheme.heroGradient(context),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Saldo disponible',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: Colors.white.withValues(alpha: 0.80),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Bs ${ScaledDecimal.format(snapshot.closingCents, scale: 2)}',
                style: AppTheme.moneyHeroStyle(context, color: balanceColor),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _HeroCashMetric(
                        label: 'Apertura',
                        value:
                            'Bs ${ScaledDecimal.format(snapshot.openingCents, scale: 2)}',
                      ),
                    ),
                    Expanded(
                      child: _HeroCashMetric(
                        label: 'Ingresos',
                        value:
                            'Bs ${ScaledDecimal.format(snapshot.incomeCents, scale: 2)}',
                      ),
                    ),
                    Expanded(
                      child: _HeroCashMetric(
                        label: 'Egresos',
                        value:
                            'Bs ${ScaledDecimal.format(snapshot.expenseCents, scale: 2)}',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    _CashMetric(
                      label: 'Agrícola',
                      value:
                          'Bs ${ScaledDecimal.format(agriculturalOutflow, scale: 2)}',
                    ),
                    _CashMetric(
                      label: 'Personal / familiar',
                      value:
                          'Bs ${ScaledDecimal.format(personalOutflow, scale: 2)}',
                    ),
                    _CashMetric(
                      label: 'Préstamos (neto)',
                      value:
                          'Bs ${ScaledDecimal.format(thirdPartyLoansNet, scale: 2)}',
                    ),
                  ],
                ),
                if (latest != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: latest.bookChanged || latest.differenceCents != 0
                          ? semantic.warningBg
                          : semantic.successBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Última verificación (${latest.date}): '
                          'Observado Bs ${ScaledDecimal.format(latest.observedCents, scale: 2)} · '
                          'Diferencia Bs ${ScaledDecimal.format(latest.differenceCents, scale: 2)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color:
                                latest.bookChanged ||
                                    latest.differenceCents != 0
                                ? semantic.warningFg
                                : semantic.successFg,
                          ),
                        ),
                        if (latest.bookChanged)
                          Text(
                            'Atención: los movimientos cambiaron después de registrar esta verificación.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: semantic.warningFg,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (snapshot.entries.isEmpty)
          const EmptyStateView(
            icon: Icons.receipt_long_outlined,
            title: 'Sin movimientos de caja',
            message: 'Anota pagos de industria, intereses, gastos, préstamos o anticipos de socios.',
          )
        else ...[
          const SectionHeader(title: 'Movimientos'),
          const SizedBox(height: 8),
          AppSearchFilterBar(
            controller: _searchController,
            hintText: 'Buscar concepto, socio o categoría...',
            onChanged: (value) => setState(() => _searchQuery = value),
            onClearSearch: () {
              _searchController.clear();
              setState(() => _searchQuery = '');
            },
            onOpenFilters: _openFilterSheet,
            activeFilterCount: activeChips.length,
            activeFilterChips: activeChips,
            onClearAllFilters: activeChips.isNotEmpty
                ? () => setState(() => _filter = _CashMovementFilter.all)
                : null,
          ),
          const SizedBox(height: 10),
          if (filteredEntries.isEmpty && hasActiveFilter)
            EmptyStateView(
              icon: Icons.filter_alt_off_outlined,
              title: 'Sin resultados',
              message: 'No hay movimientos que coincidan con los filtros.',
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
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SoftIconBox(
                          icon: entry.signedCents >= 0
                              ? Icons.south_west_rounded
                              : Icons.north_east_rounded,
                          color: entry.isVoided
                              ? colorScheme.onSurfaceVariant
                              : entry.signedCents >= 0
                              ? semantic.successFg
                              : semantic.warningFg,
                          size: 36,
                          iconSize: 18,
                          borderRadius: 10,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.description,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  decoration: entry.isVoided
                                      ? TextDecoration.lineThrough
                                      : null,
                                  color: entry.isVoided
                                      ? colorScheme.onSurfaceVariant
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${entry.date} · ${entry.category.label}'
                                '${entry.partnerName != null ? ' · ${entry.partnerName}' : ''}'
                                '${entry.originCampaignName != null ? ' · Origen: ${entry.originCampaignName}' : ''}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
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
                              '${entry.signedCents >= 0 ? '+' : ''}Bs ${ScaledDecimal.format(entry.signedCents, scale: 2)}',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                decoration: entry.isVoided
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: entry.isVoided
                                    ? colorScheme.onSurfaceVariant
                                    : entry.signedCents >= 0
                                    ? semantic.successFg
                                    : semantic.dangerFg,
                              ),
                            ),
                            if (entry.isVoided) ...[
                              const SizedBox(height: 4),
                              StatusBadge(
                                label: 'Anulado',
                                backgroundColor: semantic.dangerBg,
                                foregroundColor: semantic.dangerFg,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        if (entry.withheldCents > 0)
                          Text(
                            'Bruto Bs ${ScaledDecimal.format(entry.grossCents, scale: 2)} · '
                            'Retención Bs ${ScaledDecimal.format(entry.withheldCents, scale: 2)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        Text(
                          'Saldo: Bs ${ScaledDecimal.format(entry.balanceCents, scale: 2)}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (entry.isVoided) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Motivo: ${entry.voidReason}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.dangerFg,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.end,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () async {
                              try {
                                final file = await ref
                                    .read(pdfExportServiceProvider)
                                    .exportCashMovementReceiptPdfFile(
                                      campaignName: widget.campaignName,
                                      entry: entry,
                                    );
                                await ref
                                    .read(fileShareServiceProvider)
                                    .shareFile(
                                      file.path,
                                      subject:
                                          'Comprobante de caja · ${entry.date}',
                                    );
                              } catch (error) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          mapDatabaseErrorMessage(error),
                                        ),
                                      ),
                                    );
                                }
                              }
                            },
                            icon: const Icon(
                              Icons.picture_as_pdf_outlined,
                              size: 18,
                            ),
                            label: const Text('Comprobante PDF'),
                          ),
                          if (!entry.isVoided && !isClosed)
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: () => _confirmVoidCash(
                                context,
                                title: 'Anular movimiento',
                                label: entry.description,
                                onConfirm: (reason) => ref
                                    .read(cashLedgerRepositoryProvider)
                                    .voidMovement(entry.id, reason: reason),
                                successMessage: 'Movimiento anulado.',
                              ),
                              icon: const Icon(Icons.block_outlined, size: 18),
                              label: const Text('Anular'),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    );
  }
}

class _PartnersTab extends ConsumerWidget {
  const _PartnersTab({required this.snapshot, required this.isClosed});

  final CashLedgerSnapshot snapshot;
  final bool isClosed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (snapshot.partnerBalances.isEmpty)
          const EmptyStateView(
            icon: Icons.people_outline,
            title: 'Sin socios en la campaña',
            message: 'Registra lotes de productores para gestionar anticipos, reintegros y compensaciones.',
          )
        else
          for (final partner in snapshot.partnerBalances) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SoftIconBox(
                          icon: Icons.person_outline,
                          color: colorScheme.primary,
                          size: 36,
                          iconSize: 18,
                          borderRadius: 10,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            partner.producerName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        StatusBadge(
                          label:
                              'Saldo Bs ${ScaledDecimal.format(partner.balanceCents, scale: 2)}',
                          backgroundColor: partner.balanceCents >= 0
                              ? semantic.neutralBg
                              : semantic.warningBg,
                          foregroundColor: partner.balanceCents >= 0
                              ? semantic.neutralFg
                              : semantic.warningFg,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        _CashMetric(
                          label: 'Aportes recibidos',
                          value:
                              'Bs ${ScaledDecimal.format(partner.aporteCents, scale: 2)}',
                        ),
                        _CashMetric(
                          label: 'Retiros / anticipos pagados',
                          value:
                              'Bs ${ScaledDecimal.format(partner.retiroAnticipoCents, scale: 2)}',
                        ),
                        if (partner.openingCarryCents != 0)
                          _CashMetric(
                            label: 'Saldo arrastrado',
                            value:
                                'Bs ${ScaledDecimal.format(partner.openingCarryCents, scale: 2)}',
                          ),
                        _CashMetric(
                          label: 'Pagos finales',
                          value:
                              'Bs ${ScaledDecimal.format(partner.pagoFinalCents, scale: 2)}',
                        ),
                        _CashMetric(
                          label: 'Comp. recibida',
                          value:
                              'Bs ${ScaledDecimal.format(partner.compensationInCents, scale: 2)}',
                        ),
                        _CashMetric(
                          label: 'Comp. entregada',
                          value:
                              'Bs ${ScaledDecimal.format(partner.compensationOutCents, scale: 2)}',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        if (snapshot.compensations.isNotEmpty) ...[
          const SizedBox(height: 12),
          const SectionHeader(title: 'Compensaciones registradas'),
          const SizedBox(height: 8),
          for (final comp in snapshot.compensations.reversed) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${comp.fromProducerName} → ${comp.toProducerName}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            decoration: comp.isVoided
                                ? TextDecoration.lineThrough
                                : null,
                            color: comp.isVoided
                                ? colorScheme.onSurfaceVariant
                                : null,
                          ),
                        ),
                        if (comp.isVoided)
                          StatusBadge(
                            label: 'Anulado',
                            backgroundColor: semantic.dangerBg,
                            foregroundColor: semantic.dangerFg,
                          ),
                      ],
                    ),
                    Text(
                      '${comp.date} · ${comp.description}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Bs ${ScaledDecimal.format(comp.amountCents, scale: 2)}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        decoration: comp.isVoided
                            ? TextDecoration.lineThrough
                            : null,
                        color: comp.isVoided
                            ? colorScheme.onSurfaceVariant
                            : null,
                      ),
                    ),
                    if (comp.isVoided) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Motivo: ${comp.voidReason}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.dangerFg,
                        ),
                      ),
                    ] else if (!isClosed) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => _confirmVoidCash(
                            context,
                            title: 'Anular compensación',
                            label:
                                '${comp.fromProducerName} → ${comp.toProducerName}',
                            onConfirm: (reason) => ref
                                .read(cashLedgerRepositoryProvider)
                                .voidCompensation(comp.id, reason: reason),
                            successMessage: 'Compensación anulada.',
                          ),
                          icon: const Icon(Icons.block_outlined, size: 18),
                          label: const Text('Anular'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    );
  }
}

class _VerificationsTab extends StatelessWidget {
  const _VerificationsTab({required this.snapshot});

  final CashLedgerSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    if (snapshot.verifications.isEmpty) {
      return const EmptyStateView(
        icon: Icons.fact_check_outlined,
        title: 'Sin verificaciones registradas',
        message: 'Registra extractos bancarios o arqueos físicos para contrastarlos con el saldo de libros.',
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final v in snapshot.verifications.reversed) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SoftIconBox(
                        icon: Icons.fact_check_outlined,
                        color: v.differenceCents == 0
                            ? semantic.successFg
                            : semantic.warningFg,
                        size: 36,
                        iconSize: 18,
                        borderRadius: 10,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          v.reference,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      StatusBadge(
                        label: v.differenceCents == 0
                            ? 'Cuadrado'
                            : 'Diferencia',
                        backgroundColor: v.differenceCents == 0
                            ? semantic.successBg
                            : semantic.warningBg,
                        foregroundColor: v.differenceCents == 0
                            ? semantic.successFg
                            : semantic.warningFg,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Fecha de corte: ${v.date}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      _CashMetric(
                        label: 'Saldo libros',
                        value:
                            'Bs ${ScaledDecimal.format(v.bookCents, scale: 2)}',
                      ),
                      _CashMetric(
                        label: 'Saldo observado',
                        value:
                            'Bs ${ScaledDecimal.format(v.observedCents, scale: 2)}',
                      ),
                      _CashMetric(
                        label: 'Diferencia',
                        value:
                            'Bs ${ScaledDecimal.format(v.differenceCents, scale: 2)}',
                      ),
                    ],
                  ),
                  if (v.bookChanged) ...[
                    const SizedBox(height: 6),
                    Text(
                      'El libro cambió después de esta verificación (saldo grabado: Bs ${ScaledDecimal.format(v.recordedBookCents, scale: 2)}).',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: semantic.warningFg,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _HeroCashMetric extends StatelessWidget {
  const _HeroCashMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: Colors.white.withValues(alpha: 0.78),
          ),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _CashMetric extends StatelessWidget {
  const _CashMetric({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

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
            color: colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}

Future<void> _confirmVoidCash(
  BuildContext context, {
  required String title,
  required String label,
  required Future<void> Function(String reason) onConfirm,
  required String successMessage,
}) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (dialogContext) => _VoidCashReasonDialog(
      title: title,
      label: label,
    ),
  );
  if (reason == null || !context.mounted) return;
  try {
    await onConfirm(reason);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMessage)),
      );
    }
  } catch (error) {
    if (context.mounted) {
      showErrorSnackBar(context, mapDatabaseErrorMessage(error));
    }
  }
}

class _VoidCashReasonDialog extends StatefulWidget {
  const _VoidCashReasonDialog({
    required this.title,
    required this.label,
  });

  final String title;
  final String label;

  @override
  State<_VoidCashReasonDialog> createState() => _VoidCashReasonDialogState();
}

class _VoidCashReasonDialogState extends State<_VoidCashReasonDialog> {
  final _reasonController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Se conservará el historial de "${widget.label}", pero se excluirá de saldos y reportes.',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reasonController,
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
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            if (_formKey.currentState?.validate() ?? false) {
              Navigator.of(context).pop(_reasonController.text.trim());
            }
          },
          child: const Text('Confirmar anulación'),
        ),
      ],
    );
  }
}
