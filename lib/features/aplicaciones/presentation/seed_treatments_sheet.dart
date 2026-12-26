import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/dirty_form_guard.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/seed_treatment_repository.dart';
import '../domain/application_models.dart'
    show ApplicationLotOption, normalizeCanonicalApplicationIsoDate;
import 'application_ui.dart';
import 'seed_treatment_item_editor_sheet.dart';

part 'seed_treatment_detail.dart';
part 'seed_treatment_form.dart';
part 'seed_treatment_form_cards.dart';

/// Shared Riverpod provider for [SeedTreatmentRepository].
final seedTreatmentRepositoryProvider = Provider<SeedTreatmentRepository>((
  ref,
) {
  return SeedTreatmentRepository(ref.watch(appDatabaseProvider));
});

/// Reactive list of seed treatments for a campaign.
final seedTreatmentsStreamProvider = StreamProvider.autoDispose
    .family<List<SeedTreatmentSummary>, String>((ref, campaignId) {
      return ref
          .watch(seedTreatmentRepositoryProvider)
          .watchTreatments(campaignId);
    });

/// Reactive campaign report including treatments, product reconciliation,
/// and separate foliar vs inoculant subtotals.
final seedTreatmentReportProvider = StreamProvider.autoDispose
    .family<SeedTreatmentCampaignReport, String>((ref, campaignId) {
      return ref
          .watch(seedTreatmentRepositoryProvider)
          .watchCampaignReport(campaignId);
    });

/// Reactive detail stream for one seed treatment.
final seedTreatmentDetailProvider = StreamProvider.autoDispose
    .family<SeedTreatmentDetail?, String>((ref, treatmentId) {
      return ref
          .watch(seedTreatmentRepositoryProvider)
          .watchDetail(treatmentId);
    });

typedef _SeedCampaignMeta = ({String campaignId, bool isOpen});

final _seedTreatmentMetaProvider = StreamProvider.autoDispose
    .family<_SeedCampaignMeta?, String>((ref, treatmentId) {
      final db = ref.watch(appDatabaseProvider);
      return db
          .customSelect(
            '''
SELECT st.campana_id, c.estado
FROM siembra_tratamientos st
INNER JOIN campanas c ON c.id = st.campana_id
WHERE st.id = ?
LIMIT 1
''',
            variables: [Variable.withString(treatmentId)],
            readsFrom: {db.siembraTratamientos, db.campanas},
          )
          .watchSingleOrNull()
          .map((row) {
            if (row == null) {
              return null;
            }
            return (
              campaignId: row.read<String>('campana_id'),
              isOpen: row.read<String>('estado') != 'CERRADA',
            );
          });
    });

/// Opens the seed-treatment list, reconciliation report, and creation flow
/// for [campaignId].
Future<void> showSeedTreatmentsSheet(
  BuildContext context,
  String campaignId,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SeedTreatmentsSheet(campaignId: campaignId),
  );
}

/// Opens the detail bottom sheet for a single seed treatment by [treatmentId].
Future<void> showSeedTreatmentDetailSheet(
  BuildContext context,
  String treatmentId,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _SeedTreatmentDetailSheet(treatmentId: treatmentId),
  );
}

/// Modal bottom sheet showing seed treatments, foliar vs inoculant subtotals,
/// per-product retained-vs-applied reconciliation, and new treatment creation.
class SeedTreatmentsSheet extends ConsumerWidget {
  const SeedTreatmentsSheet({super.key, required this.campaignId});

  final String campaignId;

  Future<void> _openCreateForm(BuildContext context) async {
    await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SeedTreatmentFormSheet(campaignId: campaignId),
    );
  }

  Future<void> _openDetail(BuildContext context, String treatmentId) {
    return showSeedTreatmentDetailSheet(context, treatmentId);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reportAsync = ref.watch(seedTreatmentReportProvider(campaignId));
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Tratamientos de semilla',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: () => _openCreateForm(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Nuevo tratamiento'),
                ),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: reportAsync.when(
                loading: () => const SizedBox(
                  height: 220,
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Padding(
                  padding: const EdgeInsets.all(20),
                  child: EmptyStateView(
                    icon: Icons.error_outline,
                    title: 'Error al cargar tratamientos',
                    message: mapSeedTreatmentErrorMessage(error),
                  ),
                ),
                data: (report) => ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  children: [
                    _SubtotalsCard(report: report),
                    const SizedBox(height: 16),
                    Text(
                      'Tratamientos registrados (${report.treatments.length})',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (report.treatments.isEmpty)
                      EmptyStateView(
                        icon: Icons.grass_outlined,
                        title: 'Sin tratamientos registrados',
                        message:
                            'Registra bolsas, peso y dosis por tonelada para '
                            'consumir stock de bodega y conciliar inoculantes.',
                        action: OutlinedButton.icon(
                          onPressed: () => _openCreateForm(context),
                          icon: const Icon(Icons.add),
                          label: const Text('Nuevo tratamiento'),
                        ),
                      )
                    else
                      for (final treatment in report.treatments) ...[
                        _SeedTreatmentSummaryCard(
                          summary: treatment,
                          onTap: () => _openDetail(context, treatment.id),
                        ),
                        const SizedBox(height: 10),
                      ],
                    const SizedBox(height: 16),
                    Text(
                      'Conciliación por producto (${report.byProduct.length})',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (report.byProduct.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                          ),
                        ),
                        child: Text(
                          'Sin compras ni consumos de tratamiento de semilla en esta campaña.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (final item in report.byProduct) ...[
                        _ProductReconciliationCard(item: item),
                        const SizedBox(height: 10),
                      ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubtotalsCard extends StatelessWidget {
  const _SubtotalsCard({required this.report});

  final SeedTreatmentCampaignReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final foliar = report.foliarSubtotal;
    final inoculant = report.inoculantSubtotal;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Subtotales de campaña',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ApplicationStatusBadge(
                  icon: Icons.inventory_2_outlined,
                  label:
                      '${report.totalBags} ${report.totalBags == 1 ? 'bolsa' : 'bolsas'}',
                  backgroundColor: colorScheme.tertiaryContainer,
                  foregroundColor: colorScheme.onTertiaryContainer,
                ),
                ApplicationStatusBadge(
                  icon: Icons.scale_outlined,
                  label:
                      '${formatSeedTonnesScale7(report.totalTonnesScale7)} tn',
                  backgroundColor: colorScheme.secondaryContainer,
                  foregroundColor: colorScheme.onSecondaryContainer,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _SubtotalRow(
              title: 'Subtotal foliar (${foliar.applicationCount})',
              subtotal: foliar,
            ),
            const Divider(height: 16),
            _SubtotalRow(
              title: 'Subtotal inoculantes (${inoculant.applicationCount})',
              subtotal: inoculant,
            ),
          ],
        ),
      ),
    );
  }
}

class _SubtotalRow extends StatelessWidget {
  const _SubtotalRow({required this.title, required this.subtotal});

  final String title;
  final CampaignCategorySubtotal subtotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            ApplicationMetricItem(
              label: 'Bruto',
              value: formatBs(subtotal.grossCents),
            ),
            if (subtotal.prepaidDiscountCents > 0)
              ApplicationMetricItem(
                label: 'Prepagado',
                value: formatBs(subtotal.prepaidDiscountCents),
              ),
            ApplicationMetricItem(
              label: 'Neto',
              value: formatBs(subtotal.netCents),
              highlight: true,
            ),
          ],
        ),
        if (subtotal.hasPendingUncosted) ...[
          const SizedBox(height: 6),
          ApplicationStatusBadge(
            icon: Icons.warning_amber_rounded,
            label:
                '${subtotal.pendingItemCount} ${subtotal.pendingItemCount == 1 ? 'ítem pendiente sin costear' : 'ítems pendientes sin costear'}',
            backgroundColor: colorScheme.errorContainer,
            foregroundColor: colorScheme.onErrorContainer,
          ),
        ],
      ],
    );
  }
}

class _SeedTreatmentSummaryCard extends StatelessWidget {
  const _SeedTreatmentSummaryCard({required this.summary, required this.onTap});

  final SeedTreatmentSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isAnnulled = summary.activeItemCount == 0;
    final bagWeightLabel = formatQuantityValue(summary.bagWeightKg, unit: 'kg');
    final tonnesLabel = '${formatSeedTonnesScale7(summary.tonnesScale7)} tn';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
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
                          '${summary.producerName} • ${summary.plotName}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isAnnulled
                                ? colorScheme.onSurfaceVariant
                                : null,
                            decoration: isAnnulled
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${summary.date} • ${formatHectaresValue(summary.plotAreaScale2)} ha • '
                          '${summary.bagCount} bolsas × $bagWeightLabel',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ApplicationStatusBadge(
                    label: tonnesLabel,
                    backgroundColor: colorScheme.tertiaryContainer,
                    foregroundColor: colorScheme.onTertiaryContainer,
                  ),
                ],
              ),
              if (isAnnulled) ...[
                const SizedBox(height: 8),
                ApplicationStatusBadge(
                  icon: Icons.cancel_outlined,
                  label: 'Anulado',
                  backgroundColor: colorScheme.errorContainer,
                  foregroundColor: colorScheme.onErrorContainer,
                ),
              ],
              if (!isAnnulled && summary.pendingItemCount > 0) ...[
                const SizedBox(height: 8),
                ApplicationStatusBadge(
                  icon: Icons.warning_amber_rounded,
                  label: summary.pendingItemCount == 1
                      ? '1 pendiente de factura (sin costear)'
                      : '${summary.pendingItemCount} pendientes de factura (sin costear)',
                  backgroundColor: colorScheme.errorContainer,
                  foregroundColor: colorScheme.onErrorContainer,
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 16,
                runSpacing: 6,
                children: [
                  ApplicationMetricItem(
                    label: 'Bruto',
                    value: formatBs(summary.grossCents),
                  ),
                  if (summary.prepaidDiscountCents > 0)
                    ApplicationMetricItem(
                      label: 'Prepagado',
                      value: formatBs(summary.prepaidDiscountCents),
                    ),
                  ApplicationMetricItem(
                    label: 'Neto',
                    value: formatBs(summary.netCents),
                    highlight: true,
                  ),
                  ApplicationMetricItem(
                    label: 'Insumos activos',
                    value: '${summary.activeItemCount}',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductReconciliationCard extends StatelessWidget {
  const _ProductReconciliationCard({required this.item});

  final SeedProductReconciliation item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    item.productName,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ApplicationStatusBadge(label: item.unit),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                ApplicationMetricItem(
                  label: 'Comprado neto',
                  value: formatQuantityValue(
                    item.purchasedRetainedQuantityScale4,
                    unit: item.unit,
                  ),
                ),
                ApplicationMetricItem(
                  label: 'Aplicado',
                  value: formatQuantityValue(
                    item.appliedQuantityScale4,
                    unit: item.unit,
                  ),
                ),
                ApplicationMetricItem(
                  label: 'Saldo',
                  value: formatQuantityValue(
                    item.netRemainingQuantityScale4,
                    unit: item.unit,
                  ),
                  highlight: item.netRemainingQuantityScale4 >= 0,
                ),
                ApplicationMetricItem(
                  label: 'Neto aplicado',
                  value: formatBs(item.appliedNetCents),
                ),
              ],
            ),
            if (item.pendingPickupQuantityScale4 > 0) ...[
              const SizedBox(height: 8),
              Text(
                'Por recoger: ${formatQuantityValue(item.pendingPickupQuantityScale4, unit: item.unit)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (item.hasPendingUncosted) ...[
              const SizedBox(height: 8),
              ApplicationStatusBadge(
                icon: Icons.warning_amber_rounded,
                label:
                    'Pendiente sin costear: ${formatQuantityValue(item.pendingQuantityScale4, unit: item.unit)}',
                backgroundColor: colorScheme.errorContainer,
                foregroundColor: colorScheme.onErrorContainer,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String mapSeedTreatmentErrorMessage(
  Object error, {
  Map<String, Producto>? productsById,
}) {
  if (error is StockAllocationValidationException) {
    final msg = error.message.toLowerCase();
    if (msg.contains('closed campaign')) {
      return 'La campaña está cerrada y no admite registros ni cambios.';
    }
    if (msg.contains('duplicate seed treatment product')) {
      return 'No repitas el mismo producto en el mismo tratamiento.';
    }
    if (msg.contains('bag count')) {
      return 'La cantidad de bolsas debe ser mayor a 0.';
    }
    if (msg.contains('bag weight')) {
      return 'El peso por bolsa debe ser mayor a 0.';
    }
    if (msg.contains('dose per tonne')) {
      return 'La dosis por tonelada debe ser mayor a 0.';
    }
    if (msg.contains('fixed quantity')) {
      return 'La cantidad fija debe ser mayor a 0.';
    }
  }
  return mapApplicationErrorMessage(error, productsById: productsById);
}
