import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ocr/presentation/scan_queue_sheet.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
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
import '../data/ventas_repository.dart';
import 'sale_liquidation_detail_sheet.dart';
import 'sale_liquidation_form_sheet.dart';
import 'ventas_providers.dart';

/// Executive harvest sales and per-producer profitability screen.
class VentasPage extends ConsumerStatefulWidget {
  const VentasPage({
    super.key,
    this.initialCampaignId,
    this.scanRequestToken,
  });

  final String? initialCampaignId;
  final String? scanRequestToken;

  @override
  ConsumerState<VentasPage> createState() => _VentasPageState();
}

class _VentasPageState extends ConsumerState<VentasPage> {
  String? _pendingInitialCampaignId;
  String? _handledScanRequestToken;
  String? _pendingScanRequestToken;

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
    final token = widget.scanRequestToken?.trim();
    if (token != null && token.isNotEmpty) {
      _pendingScanRequestToken = token;
    }
  }

  @override
  void didUpdateWidget(covariant VentasPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
    final token = widget.scanRequestToken?.trim();
    if (token != null &&
        token.isNotEmpty &&
        token != _handledScanRequestToken) {
      _pendingScanRequestToken = token;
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
      final prioCmp = priority(a.estado).compareTo(priority(b.estado));
      if (prioCmp != 0) {
        return prioCmp;
      }
      final dateCmp = b.fechaInicio.compareTo(a.fechaInicio);
      if (dateCmp != 0) {
        return dateCmp;
      }
      return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
    });
    return List<Campana>.unmodifiable(sorted);
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final plotsAsync = ref.watch(lotesStreamProvider(''));
    final orderedCampaigns = _sortCampaigns(
      campanasAsync.value ?? const <Campana>[],
    );
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(
      orderedCampaigns,
      preferredId,
    );
    final isClosed = selectedCampaign?.estado == CampanaEstados.cerrada;

    final campaignPlots = selectedCampaign == null
        ? const <PlotWithRelations>[]
        : (plotsAsync.value ?? const <PlotWithRelations>[])
              .where((p) => p.lote.campanaId == selectedCampaign.id)
              .toList(growable: false);

    if (selectedCampaign != null &&
        !isClosed &&
        _pendingScanRequestToken != null &&
        _pendingScanRequestToken != _handledScanRequestToken) {
      final targetCampaign = selectedCampaign;
      final targetPlots = campaignPlots;
      _handledScanRequestToken = _pendingScanRequestToken;
      _pendingScanRequestToken = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        showScanQueueSheet(
          context,
          campaignId: targetCampaign.id,
          kind: 'grain',
          onReview: (reviewContext, review) => showSaleLiquidationFormSheet(
            reviewContext,
            campaignId: targetCampaign.id,
            campaignPlots: targetPlots,
            scanReview: review,
          ),
        );
      });
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: CampaignAppBarTitle(
            title: 'Ventas y rentabilidad',
            campaigns: orderedCampaigns,
            selectedCampaign: selectedCampaign,
            onSelected: (value) {
              _pendingInitialCampaignId = null;
              ref.read(selectedCampaignIdProvider.notifier).select(value);
            },
          ),
          actions: [
            if (selectedCampaign != null && !isClosed)
              IconButton(
                tooltip: 'Escanear liquidación de grano',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => showScanQueueSheet(
                  context,
                  campaignId: selectedCampaign.id,
                  kind: 'grain',
                  onReview: (context, review) => showSaleLiquidationFormSheet(
                    context,
                    campaignId: selectedCampaign.id,
                    campaignPlots: campaignPlots,
                    scanReview: review,
                  ),
                ),
                icon: const Icon(Icons.document_scanner_outlined),
              ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Rentabilidad'),
              Tab(text: 'Liquidaciones'),
            ],
          ),
        ),
        body: selectedCampaign == null
            ? const EmptyStateView(
                icon: Icons.grain_outlined,
                title: 'Sin campañas registradas',
                message:
                    'Crea una campaña y lotes en Productores para registrar '
                    'liquidaciones de venta y calcular márgenes.',
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isClosed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: StatusBadge(
                          label: 'Campaña cerrada · Solo lectura',
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest,
                          foregroundColor: Theme.of(context)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                      ),
                    ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _ProfitabilityTab(campaignId: selectedCampaign.id),
                        _LiquidationsTab(
                          campaignId: selectedCampaign.id,
                          isCampaignClosed: isClosed,
                          campaignPlots: campaignPlots,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ProfitabilityTab extends ConsumerWidget {
  const _ProfitabilityTab({required this.campaignId});

  final String campaignId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reportAsync = ref.watch(campaignProfitabilityProvider(campaignId));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return reportAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al calcular rentabilidad',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (report) {
        if (report.rows.isEmpty) {
          return const EmptyStateView(
            icon: Icons.analytics_outlined,
            title: 'Sin productores en campaña',
            message:
                'Registra lotes de productores en esta campaña para ver '
                'rendimientos, costos de insumos y margen bruto.',
          );
        }

        var maxCampaignYieldScale4 = 0;
        for (final row in report.rows) {
          if (row.yieldTonnesPerHaScale4 > maxCampaignYieldScale4) {
            maxCampaignYieldScale4 = row.yieldTonnesPerHaScale4;
          }
        }
        final showComposition =
            report.totalGrossRevenueCents > 0 ||
            report.totalFoliarGrossCents > 0 ||
            report.totalInoculantGrossCents > 0 ||
            report.totalOperatingCostCents > 0;

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SectionHeader(title: 'Resumen ejecutivo de campaña'),
                    Divider(height: 20, color: colorScheme.outlineVariant),
                    Wrap(
                      spacing: 16,
                      runSpacing: 10,
                      children: [
                        _Metric(
                          label: 'Hectáreas',
                          value:
                              '${ScaledDecimal.formatHectares(report.totalHectareasScale2)} ha',
                        ),
                        _Metric(
                          label: 'TN líquidas',
                          value: '${report.formatTotalTonnes()} TN',
                        ),
                        _Metric(
                          label: 'Rend. promedio',
                          value:
                              '${ScaledDecimal.formatYieldTonnesPerHa(report.campaignAverageYieldScale4)} TN/ha',
                        ),
                        _Metric(
                          label: 'Ingreso bruto',
                          value:
                              'Bs ${_formatBs(report.totalGrossRevenueCents)}',
                        ),
                        _Metric(
                          label: 'Agroquímicos (Bruto / Neto)',
                          value:
                              'Bs ${_formatBs(report.totalFoliarGrossCents)} / Bs ${_formatBs(report.totalFoliarNetCents)}',
                        ),
                        _Metric(
                          label: 'Inoculantes',
                          value:
                              'Bs ${_formatBs(report.totalInoculantGrossCents)}',
                        ),
                        _Metric(
                          label: 'Costos operativos',
                          value:
                              'Bs ${_formatBs(report.totalOperatingCostCents)}',
                        ),
                        if (report.totalSeedSaleRevenueCents > 0)
                          _Metric(
                            label: 'Venta de semilla',
                            value:
                                'Bs ${_formatBs(report.totalSeedSaleRevenueCents)}',
                          ),
                        _Metric(
                          label: 'Margen bruto tras insumos',
                          value:
                              'Bs ${_formatBs(report.totalGrossMarginCents)}',
                        ),
                        _Metric(
                          label: 'Margen técnico del cultivo (con prepagados)',
                          value:
                              'Bs ${_formatBs(report.totalRealNetMarginCents)}',
                          highlight: true,
                        ),
                      ],
                    ),
                    if (showComposition) ...[
                      const SizedBox(height: 14),
                      _CampaignCompositionBar(report: report),
                    ],
                  ],
                ),
              ),
            ),
            if (report.yieldAlerts.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 20,
                          color: colorScheme.onErrorContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Alertas de rendimiento anómalo (±20%)',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final alert in report.yieldAlerts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '• ${alert.message}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 18),
            const SectionHeader(title: 'Comparativo por productor'),
            const SizedBox(height: 10),
            for (final row in report.rows) ...[
              _ProducerProfitabilityCard(
                campaignId: campaignId,
                row: row,
                campaignAverageYieldScale4: report.campaignAverageYieldScale4,
                maxCampaignYieldScale4: maxCampaignYieldScale4,
              ),
              const SizedBox(height: 10),
            ],
          ],
        );
      },
    );
  }
}

class _CampaignCompositionBar extends StatelessWidget {
  const _CampaignCompositionBar({required this.report});

  final CampaignProfitabilityReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    final segments = <({String label, int cents, Color color})>[
      if (report.totalFoliarGrossCents > 0)
        (
          label: 'Agroquímicos foliares',
          cents: report.totalFoliarGrossCents,
          color: colorScheme.primary,
        ),
      if (report.totalInoculantGrossCents > 0)
        (
          label: 'Semilla / Inoculantes',
          cents: report.totalInoculantGrossCents,
          color: colorScheme.tertiary,
        ),
      if (report.totalOperatingCostCents > 0)
        (
          label: 'Costos operativos',
          cents: report.totalOperatingCostCents,
          color: semantic.warningFg,
        ),
      if (report.totalRealNetMarginCents > 0)
        (
          label: 'Margen neto real',
          cents: report.totalRealNetMarginCents,
          color: semantic.successFg,
        ),
    ];

    if (segments.isEmpty) {
      return const SizedBox.shrink();
    }

    var totalBig = BigInt.zero;
    for (final s in segments) {
      totalBig += BigInt.from(s.cents);
    }
    if (totalBig <= BigInt.zero) {
      return const SizedBox.shrink();
    }

    int percentOf(int cents) {
      final num = BigInt.from(cents) * BigInt.from(100) + totalBig ~/ BigInt.two;
      return (num ~/ totalBig).toInt();
    }

    int flexOf(int cents) {
      final scaled = (BigInt.from(cents) * BigInt.from(1000)) ~/ totalBig;
      final value = scaled.toInt();
      return value < 1 ? 1 : value;
    }

    return Column(
      key: const ValueKey<String>('campaign-composition-bar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                for (final seg in segments)
                  Expanded(
                    flex: flexOf(seg.cents),
                    child: ColoredBox(color: seg.color),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            for (final seg in segments)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: seg.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '${seg.label} ${percentOf(seg.cents)}%',
                      softWrap: true,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

class _YieldComparisonBar extends StatelessWidget {
  const _YieldComparisonBar({
    required this.producerYieldScale4,
    required this.campaignAverageYieldScale4,
    required this.maxCampaignYieldScale4,
    required this.anomalyStatus,
  });

  final int producerYieldScale4;
  final int campaignAverageYieldScale4;
  final int maxCampaignYieldScale4;
  final YieldAnomalyStatus anomalyStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    final maxBig = BigInt.from(maxCampaignYieldScale4);
    final rawFlex = (BigInt.from(producerYieldScale4) * BigInt.from(1000)) ~/ maxBig;
    final filledFlex = rawFlex.toInt().clamp(1, 1000);
    final remainingFlex = 1000 - filledFlex;
    final barColor = anomalyStatus == YieldAnomalyStatus.anomalouslyLow
        ? semantic.dangerFg
        : semantic.successFg;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                Expanded(
                  flex: filledFlex,
                  child: ColoredBox(color: barColor),
                ),
                if (remainingFlex > 0)
                  Expanded(
                    flex: remainingFlex,
                    child: ColoredBox(
                      color: colorScheme.surfaceContainerHighest,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Promedio campaña: ${ScaledDecimal.formatYieldTonnesPerHa(campaignAverageYieldScale4)} TN/ha',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _ProducerProfitabilityCard extends StatelessWidget {
  const _ProducerProfitabilityCard({
    required this.campaignId,
    required this.row,
    required this.campaignAverageYieldScale4,
    required this.maxCampaignYieldScale4,
  });

  final String campaignId;
  final ProducerProfitabilityRow row;
  final int campaignAverageYieldScale4;
  final int maxCampaignYieldScale4;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final yieldBadge = _yieldBadge(context, row);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SoftIconBox(
                  icon: Icons.person_outline,
                  color: colorScheme.primary,
                  size: 38,
                  iconSize: 19,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    row.producerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                yieldBadge,
              ],
            ),
            if (row.yieldTonnesPerHaScale4 > 0 &&
                maxCampaignYieldScale4 > 0) ...[
              const SizedBox(height: 10),
              _YieldComparisonBar(
                producerYieldScale4: row.yieldTonnesPerHaScale4,
                campaignAverageYieldScale4: campaignAverageYieldScale4,
                maxCampaignYieldScale4: maxCampaignYieldScale4,
                anomalyStatus: row.yieldAnomalyStatus,
              ),
            ],
            Divider(height: 20, color: colorScheme.outlineVariant),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                _Metric(
                  label: 'Hectáreas',
                  value:
                      '${ScaledDecimal.formatHectares(row.hectareasScale2)} ha',
                ),
                _Metric(
                  label: 'TN líquidas',
                  value:
                      '${formatTonnesFromKgScale4(row.liquidKgScale4)} TN (${row.tripCount} mov.)',
                ),
                _Metric(
                  label: 'Ingreso bruto',
                  value: 'Bs ${_formatBs(row.grossRevenueCents)}',
                ),
                _Metric(
                  label: 'Agroquímicos (Bruto / Neto)',
                  value:
                      'Bs ${_formatBs(row.foliarGrossCents)} / Bs ${_formatBs(row.foliarNetCents)}',
                ),
                _Metric(
                  label: 'Inoculantes',
                  value: 'Bs ${_formatBs(row.inoculantGrossCents)}',
                ),
                _Metric(
                  label: 'Costos operativos',
                  value: 'Bs ${_formatBs(row.operatingCostCents)}',
                ),
                if (row.seedSaleRevenueCents > 0)
                  _Metric(
                    label: 'Venta de semilla',
                    value: 'Bs ${_formatBs(row.seedSaleRevenueCents)}',
                  ),
                _Metric(
                  label: 'Margen bruto',
                  value:
                      'Bs ${_formatBs(row.grossMarginAfterGrossInputsCents)}',
                ),
                _Metric(
                  label: 'Margen técnico del cultivo (con prepagados)',
                  value: 'Bs ${_formatBs(row.realNetMarginCents)}',
                  highlight: true,
                ),
                _Metric(
                  label: 'Saldo neto a liquidar hoy (respetando prepagados, anticipos y cruces)',
                  value: 'Bs ${_formatBs(row.netPayableTodayCents)}',
                  highlight: true,
                ),
                _Metric(
                  label: 'Margen / ha',
                  value: 'Bs ${_formatBs(row.marginPerHaCents)}/ha',
                ),
                if (row.prepaidDiscountCents > 0)
                  _Metric(
                    label: 'Margen caja (neto)',
                    value: 'Bs ${_formatBs(row.cashMarginAfterNetInputsCents)}',
                  ),
              ],
            ),
            if (row.yieldDeviationBasisPoints != null) ...[
              const SizedBox(height: 8),
              Text(
                'Desvío vs. promedio campaña: '
                '${_formatSignedBps(row.yieldDeviationBasisPoints!)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => context.push(
                  '/productores/${row.producerId}?campanaId=$campaignId',
                ),
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: const Text('Ver libreta'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _yieldBadge(BuildContext context, ProducerProfitabilityRow row) {
    final colorScheme = Theme.of(context).colorScheme;
    final yieldText =
        '${ScaledDecimal.formatYieldTonnesPerHa(row.yieldTonnesPerHaScale4)} TN/ha';
    switch (row.yieldAnomalyStatus) {
      case YieldAnomalyStatus.noHarvest:
        return StatusBadge(
          label: 'Sin cosecha',
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.onSurfaceVariant,
        );
      case YieldAnomalyStatus.anomalouslyLow:
        return StatusBadge(
          label: 'Bajo · $yieldText',
          backgroundColor: colorScheme.errorContainer,
          foregroundColor: colorScheme.onErrorContainer,
        );
      case YieldAnomalyStatus.anomalouslyHigh:
        return StatusBadge(
          label: 'Alto · $yieldText',
          backgroundColor: colorScheme.tertiaryContainer,
          foregroundColor: colorScheme.onTertiaryContainer,
        );
      case YieldAnomalyStatus.normal:
        return StatusBadge(
          label: yieldText,
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
        );
    }
  }
}

enum _LiquidationFilter {
  all('Todas'),
  pending('Pendientes'),
  paid('Pagadas'),
  alert('Con alerta balanza');

  const _LiquidationFilter(this.label);
  final String label;
}

String _normalizeSalesSearch(String input) => input
    .toLowerCase()
    .trim()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ü', 'u')
    .replaceAll('ñ', 'n');

class _LiquidationsTab extends ConsumerStatefulWidget {
  const _LiquidationsTab({
    required this.campaignId,
    required this.isCampaignClosed,
    required this.campaignPlots,
  });

  final String campaignId;
  final bool isCampaignClosed;
  final List<PlotWithRelations> campaignPlots;

  @override
  ConsumerState<_LiquidationsTab> createState() => _LiquidationsTabState();
}

class _LiquidationsTabState extends ConsumerState<_LiquidationsTab> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  _LiquidationFilter _filter = _LiquidationFilter.all;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _filter = _LiquidationFilter.all;
    });
  }

  Future<void> _openFilterSheet() async {
    final selected = await showModalBottomSheet<_LiquidationFilter>(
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
                'Filtrar liquidaciones',
                style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in _LiquidationFilter.values)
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
    final campaignId = widget.campaignId;
    final isCampaignClosed = widget.isCampaignClosed;
    final campaignPlots = widget.campaignPlots;
    final liquidationsAsync = ref.watch(
      campaignLiquidationsProvider(campaignId),
    );
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final activeChips = <ActiveFilterChipData>[
      if (_filter != _LiquidationFilter.all)
        ActiveFilterChipData(
          label: _filter.label,
          onDeleted: () => setState(() => _filter = _LiquidationFilter.all),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isCampaignClosed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: FilledButton.icon(
              onPressed: campaignPlots.isEmpty
                  ? null
                  : () => showSaleLiquidationFormSheet(
                      context,
                      campaignId: campaignId,
                      campaignPlots: campaignPlots,
                    ),
              icon: const Icon(Icons.add),
              label: const Text('Nueva liquidación'),
            ),
          ),
        Expanded(
          child: liquidationsAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar liquidaciones',
              message: mapDatabaseErrorMessage(error),
            ),
            data: (items) {
              if (items.isEmpty) {
                return const EmptyStateView(
                  icon: Icons.receipt_long_outlined,
                  title: 'Sin liquidaciones de venta',
                  message:
                      'Registra las boletas de Prolega, Gravetal u otros compradores '
                      'asignando cada viaje a su productor.',
                );
              }

              final normalizedQuery = _normalizeSalesSearch(_searchQuery);
              final filtered = items.where((summary) {
                final liq = summary.liquidation;
                final audit = summary.audit;
                switch (_filter) {
                  case _LiquidationFilter.all:
                    break;
                  case _LiquidationFilter.pending:
                    if (liq.estadoPago == SalePaymentStates.pagada) {
                      return false;
                    }
                    break;
                  case _LiquidationFilter.paid:
                    if (liq.estadoPago != SalePaymentStates.pagada) {
                      return false;
                    }
                    break;
                  case _LiquidationFilter.alert:
                    if (!audit.hasDiscrepancy) return false;
                    break;
                }
                if (normalizedQuery.isEmpty) {
                  return true;
                }
                final haystack = _normalizeSalesSearch(
                  [
                    liq.industria,
                    liq.acopio ?? '',
                    liq.cliente ?? '',
                    GrainTypes.label(liq.grano),
                    ...summary.producerNames,
                    ...summary.guideNumbers,
                    ...summary.vehiclePlates,
                  ].join(' '),
                );
                return haystack.contains(normalizedQuery);
              }).toList(growable: false);

              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                    child: AppSearchFilterBar(
                      controller: _searchController,
                      hintText: 'Buscar industria, socio, guía o placa...',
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
                          ? () =>
                                setState(() => _filter = _LiquidationFilter.all)
                          : null,
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? EmptyStateView(
                            icon: Icons.filter_alt_off_outlined,
                            title: 'Sin resultados',
                            message:
                                'No hay liquidaciones que coincidan con los filtros.',
                            action: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: _clearFilters,
                              child: const Text('Limpiar filtros'),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(16),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final summary = filtered[index];
                  final liq = summary.liquidation;
                  final audit = summary.audit;

                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => showSaleLiquidationDetailSheet(
                        context,
                        liquidationId: liq.id,
                        isCampaignClosed: isCampaignClosed,
                        campaignPlots: campaignPlots,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SoftIconBox(
                                  icon: Icons.receipt_long_outlined,
                                  color: audit.hasDiscrepancy
                                      ? semantic.dangerFg
                                      : colorScheme.primary,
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
                                        liq.industria,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      Text(
                                        '${GrainTypes.label(liq.grano)} · '
                                        '${audit.tripCount} viaje(s)'
                                        '${audit.adjustmentCount > 0 ? ' + ${audit.adjustmentCount} ajuste(s)' : ''}',
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color:
                                                  colorScheme.onSurfaceVariant,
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
                                      'Bs ${_formatBs(audit.calculatedTotalCents)}',
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                    const SizedBox(height: 4),
                                    StatusBadge(
                                      label: SalePaymentStates.label(
                                        liq.estadoPago,
                                      ),
                                      backgroundColor:
                                          liq.estadoPago ==
                                              SalePaymentStates.pagada
                                          ? semantic.successBg
                                          : colorScheme.surfaceContainerHighest,
                                      foregroundColor:
                                          liq.estadoPago ==
                                              SalePaymentStates.pagada
                                          ? semantic.successFg
                                          : colorScheme.onSurfaceVariant,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            if (summary.producerNames.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(
                                'Productores: ${summary.producerNames.join(', ')}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                            Divider(
                              height: 18,
                              color: colorScheme.outlineVariant,
                            ),
                            Wrap(
                              spacing: 16,
                              runSpacing: 6,
                              children: [
                                _Metric(
                                  label: 'Peso líquido',
                                  value:
                                      '${formatTonnesFromKgScale4(audit.totalLiquidKgScale4)} TN',
                                ),
                                _Metric(
                                  label: 'Calculado',
                                  value:
                                      'Bs ${_formatBs(audit.calculatedTotalCents)}',
                                ),
                                _Metric(
                                  label: 'Impreso',
                                  value:
                                      'Bs ${_formatBs(audit.printedTotalCents)}',
                                ),
                              ],
                            ),
                            if (audit.hasDiscrepancy) ...[
                              const SizedBox(height: 10),
                              StatusBadge(
                                label: audit.hasDigitTransposition
                                    ? 'Alerta: inversión de dígitos en balanza'
                                    : 'Alerta: discrepancia en boleta',
                                backgroundColor: semantic.dangerBg,
                                foregroundColor: semantic.dangerFg,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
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

class _Metric extends StatelessWidget {
  const _Metric({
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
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
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: highlight ? theme.colorScheme.primary : null,
          ),
        ),
      ],
    );
  }
}

String _formatBs(int cents) {
  return ScaledDecimal.format(cents, scale: ScaledDecimal.centsScale);
}

String _formatSignedBps(int bps) {
  final formatted = ScaledDecimal.format(bps.abs(), scale: 2);
  if (bps > 0) {
    return '+$formatted%';
  }
  if (bps < 0) {
    return '-$formatted%';
  }
  return '$formatted%';
}
