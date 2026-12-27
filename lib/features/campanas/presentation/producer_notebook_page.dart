import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/platform/field_platform_bridge.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../caja_comun/presentation/cash_movement_form_sheet.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../costos_operativos/data/operating_costs_repository.dart';
import '../../exportacion/data/integral_report_builder.dart';
import '../../exportacion/presentation/exportacion_providers.dart';
import '../../ventas/data/ventas_repository.dart';
import '../data/producer_notebook_repository.dart';
import '../domain/producer_notebook_summary.dart';

final producerNotebookSummaryProvider = FutureProvider.autoDispose
    .family<ProducerNotebookSummary, ({String campaignId, String producerId})>(
      (ref, key) {
        return ProducerNotebookRepository(
          ref.watch(appDatabaseProvider),
        ).loadSummary(
          campaignId: key.campaignId,
          producerId: key.producerId,
        );
      },
    );

/// Consolidated "Libreta del Socio" screen presenting grain revenue, inputs,
/// operating costs, partner account movements, final payable today, and
/// 1-tap WhatsApp / PDF sharing.
class ProducerNotebookPage extends ConsumerStatefulWidget {
  const ProducerNotebookPage({
    super.key,
    required this.producerId,
    this.initialCampaignId,
  });

  final String producerId;
  final String? initialCampaignId;

  @override
  ConsumerState<ProducerNotebookPage> createState() =>
      _ProducerNotebookPageState();
}

class _ProducerNotebookPageState extends ConsumerState<ProducerNotebookPage> {
  String? _pendingInitialCampaignId;
  bool _isSharingPdf = false;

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
  void didUpdateWidget(covariant ProducerNotebookPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
  }

  Future<void> _shareWhatsApp(ProducerNotebookSummary summary) async {
    final text = buildProducerWhatsAppSummary(summary);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Vista previa para WhatsApp',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.52,
                ),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      text,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () =>
                          Navigator.of(sheetContext).pop('copy'),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('Copiar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () =>
                          Navigator.of(sheetContext).pop('send'),
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: const Text('Enviar'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (!mounted || action == null) {
      return;
    }
    try {
      if (action == 'copy') {
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(content: Text('Resumen copiado.')),
            );
        }
        return;
      }
      if (action == 'send') {
        await ref
            .read(fileShareServiceProvider)
            .shareText(
              text,
              subject:
                  'Resumen ${summary.producerName} - ${summary.campaignName}',
            );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _recordPartnerAdvance(Campana campaign) async {
    final saved = await showCashMovementFormSheet(
      context,
      campaignId: campaign.id,
      initialCategory: CashCategory.partnerAdvance,
      initialPartnerId: widget.producerId,
    );
    if (saved == true && mounted) {
      ref.invalidate(
        producerNotebookSummaryProvider((
          campaignId: campaign.id,
          producerId: widget.producerId,
        )),
      );
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Movimiento de socio registrado.')),
        );
    }
  }

  Future<void> _sharePdf(ProducerNotebookSummary summary) async {
    if (_isSharingPdf) return;
    setState(() => _isSharingPdf = true);
    try {
      final db = ref.read(appDatabaseProvider);
      final profitability = await VentasRepository(
        db,
      ).getCampaignProfitability(summary.campaignId);
      final row = profitability.rows.firstWhere(
        (r) => r.producerId == summary.producerId,
      );
      final operatingEntries = await OperatingCostsRepository(
        db,
      ).watchEntries(summary.campaignId).first;
      final cashSnapshot = await CashLedgerRepository(
        db,
      ).getSnapshot(summary.campaignId);
      final report = buildProducerIntegralSettlement(
        campaignName: summary.campaignName,
        producerName: summary.producerName,
        producerId: summary.producerId,
        profitability: row,
        operatingEntries: operatingEntries,
        partnerBalance: cashSnapshot.partnerBalances
            .where((b) => b.producerId == summary.producerId)
            .firstOrNull,
      );
      final pdfFile = await ref
          .read(integralReportExportServiceProvider)
          .writePdf(report);
      await ref
          .read(fileShareServiceProvider)
          .shareFile(
            pdfFile.path,
            subject:
                'Liquidación integral ${summary.producerName} - ${summary.campaignName}',
          );
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _isSharingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final campaigns =
        ref.watch(campanasStreamProvider('')).value ?? const <Campana>[];
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final selectedCampaign = resolveSelectedCampaign(campaigns, preferredId);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    if (selectedCampaign == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Libreta del socio')),
        body: const EmptyStateView(
          icon: Icons.book_outlined,
          title: 'Sin campañas registradas',
          message: 'Crea una campaña para ver el resumen de este socio.',
        ),
      );
    }

    final summaryAsync = ref.watch(
      producerNotebookSummaryProvider((
        campaignId: selectedCampaign.id,
        producerId: widget.producerId,
      )),
    );
    final allProducers =
        ref.watch(productoresStreamProvider('')).value ?? const <Productor>[];
    final producerPhone =
        allProducers
            .where((p) => p.id == widget.producerId)
            .firstOrNull
            ?.telefono
            ?.trim() ??
        '';

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Libreta del socio',
          campaigns: campaigns,
          selectedCampaign: selectedCampaign,
          onSelected: (value) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(value);
          },
        ),
      ),
      body: summaryAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => EmptyStateView(
          icon: Icons.error_outline,
          title: 'Error al cargar libreta',
          message: mapDatabaseErrorMessage(error),
        ),
        data: (summary) {
          final isPositive = summary.netPayableTodayCents >= 0;
          final netColor = isPositive ? semantic.successFg : semantic.dangerFg;

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SoftIconBox(
                                  icon: Icons.person_outline,
                                  color: colorScheme.primary,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        summary.producerName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      Text(
                                        summary.campaignName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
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
                                StatusBadge(
                                  label: isPositive
                                      ? 'A favor'
                                      : 'Saldo a cubrir',
                                  backgroundColor: isPositive
                                      ? semantic.successBg
                                      : semantic.dangerBg,
                                  foregroundColor: isPositive
                                      ? semantic.successFg
                                      : semantic.dangerFg,
                                ),
                              ],
                            ),
                            if (producerPhone.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Wrap(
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
                                          .dialPhone(producerPhone);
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
                                    icon: const Icon(
                                      Icons.phone_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Llamar'),
                                  ),
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                    ),
                                    onPressed: () async {
                                      final ok = await ref
                                          .read(fieldPlatformBridgeProvider)
                                          .openWhatsApp(producerPhone);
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
                                    icon: const Icon(
                                      Icons.chat_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('Abrir WhatsApp'),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 16),
                            Text(
                              'Saldo neto hoy',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Bs ${ScaledDecimal.format(summary.netPayableTodayCents, scale: 2)}',
                              style: AppTheme.moneyHeroStyle(
                                context,
                                color: netColor,
                              ),
                            ),
                            Divider(
                              height: 24,
                              color: colorScheme.outlineVariant,
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: _HeaderStat(
                                    label: 'Hectáreas',
                                    value:
                                        '${ScaledDecimal.formatHectares(summary.hectareasScale2)} ha',
                                  ),
                                ),
                                Expanded(
                                  child: _HeaderStat(
                                    label: 'TN vendidas',
                                    value:
                                        '${formatTonnesFromKgScale4(summary.liquidKgScale4)} TN',
                                  ),
                                ),
                                Expanded(
                                  child: _HeaderStat(
                                    label: 'Rendimiento',
                                    value:
                                        '${ScaledDecimal.formatYieldTonnesPerHa(summary.yieldTonnesPerHaScale4)} TN/ha',
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _NotebookBlockCard(
                      title: 'Soya vendida',
                      amountText: _signedBs(summary.grossRevenueCents),
                      amountColor: semantic.successFg,
                      lines: summary.grainLines,
                      emptyText: 'Sin entregas de grano registradas.',
                    ),
                    const SizedBox(height: 10),
                    _NotebookBlockCard(
                      title: 'Insumos (Venenos e Inoculantes)',
                      amountText:
                          '-Bs ${ScaledDecimal.format(summary.totalInputsNetCents, scale: 2)}',
                      amountColor: semantic.dangerFg,
                      subtitle: summary.prepaidDiscountCents > 0
                          ? 'Bruto Bs ${ScaledDecimal.format(summary.totalInputsGrossCents, scale: 2)} · Prepagado Bs ${ScaledDecimal.format(summary.prepaidDiscountCents, scale: 2)}'
                          : 'Bruto Bs ${ScaledDecimal.format(summary.totalInputsGrossCents, scale: 2)}',
                      lines: summary.inputLines,
                      emptyText: 'Sin aplicaciones ni tratamientos de semilla.',
                    ),
                    const SizedBox(height: 10),
                    _NotebookBlockCard(
                      title: 'Trabajos y Costos',
                      amountText: _signedBs(summary.workNetImpactCents),
                      amountColor: summary.workNetImpactCents >= 0
                          ? semantic.successFg
                          : semantic.dangerFg,
                      lines: summary.workLines,
                      emptyText: 'Sin costos operativos prorrateados.',
                    ),
                    const SizedBox(height: 10),
                    _NotebookBlockCard(
                      title: 'Anticipos, Arrastres y Cruces',
                      amountText: _signedBs(summary.partnerAccountNetCents),
                      amountColor: summary.partnerAccountNetCents >= 0
                          ? semantic.successFg
                          : semantic.dangerFg,
                      lines: summary.cashAndCrossLines,
                      emptyText: 'Sin movimientos ni cruces en cuenta de socio.',
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLowest,
                  border: Border(
                    top: BorderSide(color: colorScheme.outlineVariant),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Margen técnico del cultivo: Bs ${ScaledDecimal.format(summary.realNetMarginCents, scale: 2)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Saldo final a liquidar hoy:',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            'Bs ${ScaledDecimal.format(summary.netPayableTodayCents, scale: 2)}',
                            style: AppTheme.moneyHighlightStyle(
                              context,
                              color: netColor,
                            ),
                          ),
                        ],
                      ),
                      if (selectedCampaign.estado != CampanaEstados.cerrada) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: () =>
                              _recordPartnerAdvance(selectedCampaign),
                          icon: const Icon(Icons.payments_outlined),
                          label: const Text('Anotar pago / anticipo'),
                        ),
                      ],
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => _shareWhatsApp(summary),
                        icon: const Icon(Icons.share_outlined),
                        label: const Text('Compartir resumen (WhatsApp)'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSharingPdf
                            ? null
                            : () => _sharePdf(summary),
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        label: Text(
                          _isSharingPdf ? 'Generando PDF...' : 'Compartir PDF',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static String _signedBs(int cents) {
    if (cents >= 0) {
      return '+Bs ${ScaledDecimal.format(cents, scale: 2)}';
    }
    return '-Bs ${ScaledDecimal.format(cents.abs(), scale: 2)}';
  }
}

class _HeaderStat extends StatelessWidget {
  const _HeaderStat({required this.label, required this.value});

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
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _NotebookBlockCard extends StatelessWidget {
  const _NotebookBlockCard({
    required this.title,
    required this.amountText,
    required this.amountColor,
    this.subtitle,
    required this.lines,
    required this.emptyText,
  });

  final String title;
  final String amountText;
  final Color amountColor;
  final String? subtitle;
  final List<NotebookLineItem> lines;
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              amountText,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: amountColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        subtitle: subtitle == null ? null : Text(subtitle!),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          if (lines.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                emptyText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (var i = 0; i < lines.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colorScheme.outlineVariant),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            lines[i].title,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${lines[i].date} · ${lines[i].subtitle}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${lines[i].isPositive ? '+' : '-'}Bs ${ScaledDecimal.format(lines[i].amountCents, scale: 2)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: lines[i].isPositive
                            ? semantic.successFg
                            : semantic.dangerFg,
                      ),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}
