import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/confirm_delete_dialog.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/status_badge.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../caja_comun/presentation/cash_ledger_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/ventas_repository.dart';
import 'sale_liquidation_form_sheet.dart';
import 'ventas_providers.dart';

/// Opens the modal bottom sheet showing full trip breakdown, weighbridge
/// audit alerts, payment state updates, and edit/delete actions.
Future<void> showSaleLiquidationDetailSheet(
  BuildContext context, {
  required String liquidationId,
  required bool isCampaignClosed,
  required List<PlotWithRelations> campaignPlots,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => SaleLiquidationDetailSheet(
      liquidationId: liquidationId,
      isCampaignClosed: isCampaignClosed,
      campaignPlots: campaignPlots,
    ),
  );
}

class SaleLiquidationDetailSheet extends ConsumerStatefulWidget {
  const SaleLiquidationDetailSheet({
    super.key,
    required this.liquidationId,
    required this.isCampaignClosed,
    required this.campaignPlots,
  });

  final String liquidationId;
  final bool isCampaignClosed;
  final List<PlotWithRelations> campaignPlots;

  @override
  ConsumerState<SaleLiquidationDetailSheet> createState() =>
      _SaleLiquidationDetailSheetState();
}

class _SaleLiquidationDetailSheetState
    extends ConsumerState<SaleLiquidationDetailSheet> {
  bool _registerInCashLedger = false;

  String get liquidationId => widget.liquidationId;
  bool get isCampaignClosed => widget.isCampaignClosed;
  List<PlotWithRelations> get campaignPlots => widget.campaignPlots;

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(liquidationDetailProvider(liquidationId));
    final cashRepo = ref.watch(cashLedgerRepositoryProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return FractionallySizedBox(
      heightFactor: 0.92,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: detailAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar liquidación',
              message: mapDatabaseErrorMessage(error),
            ),
            data: (detail) {
              if (detail == null) {
                return const EmptyStateView(
                  icon: Icons.receipt_long_outlined,
                  title: 'Liquidación no encontrada',
                  message: 'El registro ya no existe en la base local.',
                );
              }

              final liq = detail.liquidation;
              final audit = detail.audit;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              liq.industria,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              '${GrainTypes.label(liq.grano)} · '
                              'Bs ${ScaledDecimal.format(liq.precioTnBs, scale: ScaledDecimal.priceScale, trimTrailingZeros: true)}/TN',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      _paymentBadge(context, liq.estadoPago),
                      IconButton(
                        tooltip: 'Cerrar',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Divider(height: 1, color: colorScheme.outlineVariant),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      children: [
                        if (audit.hasDiscrepancy) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  audit.hasDigitTransposition
                                      ? 'Alerta: posible inversión de dígitos'
                                      : 'Alerta de auditoría',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: colorScheme.onErrorContainer,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                for (final alert in audit.alerts)
                                  Text(
                                    '• $alert',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onErrorContainer,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Wrap(
                              spacing: 16,
                              runSpacing: 8,
                              children: [
                                _Metric(
                                  label: 'Peso líquido',
                                  value:
                                      '${formatTonnesFromKgScale4(audit.totalLiquidKgScale4)} TN (${formatKgScale4(audit.totalLiquidKgScale4)} kg)',
                                ),
                                _Metric(
                                  label: 'Total calculado',
                                  value:
                                      'Bs ${ScaledDecimal.format(audit.calculatedTotalCents, scale: ScaledDecimal.centsScale)}',
                                ),
                                _Metric(
                                  label: 'Total impreso',
                                  value:
                                      'Bs ${ScaledDecimal.format(audit.printedTotalCents, scale: ScaledDecimal.centsScale)}',
                                ),
                                if (liq.acopio != null)
                                  _Metric(label: 'Acopio', value: liq.acopio!),
                                if (liq.cliente != null)
                                  _Metric(
                                    label: 'Cliente',
                                    value: liq.cliente!,
                                  ),
                                if (liq.fechaPago != null)
                                  _Metric(
                                    label: 'Fecha de pago',
                                    value: liq.fechaPago!,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        if (liq.fotoBoletaUrl != null) ...[
                          const SizedBox(height: 12),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: InkWell(
                              onTap: () => showPhotoViewerDialog(
                                context,
                                filePath: liq.fotoBoletaUrl!,
                                title: 'Boleta ${liq.industria}',
                              ),
                              child: Stack(
                                alignment: Alignment.bottomRight,
                                children: [
                                  Image.file(
                                    File(liq.fotoBoletaUrl!),
                                    height: 140,
                                    width: double.infinity,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const SizedBox.shrink(),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Colors.black.withValues(
                                          alpha: 0.62,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: const Padding(
                                        padding: EdgeInsets.all(6),
                                        child: Icon(
                                          Icons.zoom_in_rounded,
                                          size: 18,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        if (!isCampaignClosed) ...[
                          const SizedBox(height: 12),
                          if (liq.estadoPago != SalePaymentStates.pagada)
                            FutureBuilder<Object?>(
                              future: cashRepo.findActiveMovementByOrigin(
                                CashOriginTable.saleLiquidation,
                                liquidationId,
                              ),
                              builder: (context, cashSnap) {
                                final hasLinked = cashSnap.data != null;
                                return SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text(
                                    'Registrar cobro en Caja Común',
                                  ),
                                  subtitle: hasLinked
                                      ? const Text(
                                          'Ya tiene un asiento activo en Caja Común.',
                                        )
                                      : null,
                                  value: hasLinked
                                      ? false
                                      : _registerInCashLedger,
                                  onChanged: hasLinked
                                      ? null
                                      : (value) => setState(
                                          () => _registerInCashLedger = value,
                                        ),
                                );
                              },
                            ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final state in SalePaymentStates.values)
                                if (state != liq.estadoPago)
                                  OutlinedButton(
                                    onPressed: () => _updatePayment(
                                      context,
                                      ref,
                                      state,
                                    ),
                                    child: Text(
                                      'Marcar ${SalePaymentStates.label(state)}',
                                    ),
                                  ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 16),
                        SectionHeader(
                          title: 'Entregas de grano (${detail.items.length})',
                        ),
                        const SizedBox(height: 8),
                        for (final entry in detail.items) ...[
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${entry.producerName} · ${entry.plotName}',
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      ),
                                      if (entry.audit.hasDiscrepancy)
                                        StatusBadge(
                                          label: entry.audit.hasDigitTransposition
                                              ? 'Dígitos'
                                              : 'Desfase',
                                          backgroundColor:
                                              colorScheme.errorContainer,
                                          foregroundColor:
                                              colorScheme.onErrorContainer,
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Guía ${entry.item.nroGuia} · ${entry.item.fechaIngreso}'
                                    '${entry.item.placa != null ? ' · Placa ${entry.item.placa}' : ''}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 14,
                                    runSpacing: 6,
                                    children: [
                                      _Metric(
                                        label: 'Neto',
                                        value:
                                            '${formatKgScale4(entry.item.pesoNetoKg)} kg',
                                      ),
                                      if (entry.item.descuentoKg > 0)
                                        _Metric(
                                          label: 'Desc.',
                                          value:
                                              '${formatKgScale4(entry.item.descuentoKg)} kg',
                                        ),
                                      _Metric(
                                        label: 'Líquido',
                                        value:
                                            '${formatKgScale4(entry.item.pesoLiquidoKg)} kg',
                                      ),
                                      if (entry.item.pesoLiquidoAuditadoKg !=
                                          null)
                                        _Metric(
                                          label: 'Ticket balanza',
                                          value:
                                              '${formatKgScale4(entry.item.pesoLiquidoAuditadoKg!)} kg',
                                        ),
                                      _Metric(
                                        label: 'Total',
                                        value:
                                            'Bs ${ScaledDecimal.format(entry.item.totalBs, scale: ScaledDecimal.centsScale)}',
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                  if (!isCampaignClosed) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _delete(context, ref),
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('Eliminar'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => showSaleLiquidationFormSheet(
                              context,
                              campaignId: liq.campanaId,
                              campaignPlots: campaignPlots,
                              existing: detail,
                            ),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Editar'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _updatePayment(
    BuildContext context,
    WidgetRef ref,
    String state,
  ) async {
    try {
      final now = DateTime.now();
      final today =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}';
      await ref.read(ventasRepositoryProvider).updatePaymentStatus(
            liquidationId,
            paymentState: state,
            paymentDate: state == SalePaymentStates.pagada ? today : null,
            registerInCashLedger:
                state == SalePaymentStates.pagada && _registerInCashLedger,
          );
      if (mounted && state == SalePaymentStates.pagada) {
        setState(() => _registerInCashLedger = false);
      }
    } catch (error) {
      if (context.mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final linked = await ref
        .read(cashLedgerRepositoryProvider)
        .findActiveMovementByOrigin(
          CashOriginTable.saleLiquidation,
          liquidationId,
        );
    if (!context.mounted) return;

    var voidLinked = false;
    final confirmed = linked == null
        ? await showConfirmDeleteDialog(
            context,
            title: 'Eliminar liquidación',
            message:
                'Se eliminará la liquidación y todos sus viajes de grano. Esta acción no se puede deshacer.',
          )
        : await showDialog<bool>(
            context: context,
            builder: (dialogContext) => StatefulBuilder(
              builder: (dialogContext, setDialogState) => AlertDialog(
                title: const Text('Eliminar liquidación'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Esta liquidación tiene un asiento activo en Caja Común.',
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Anular también el asiento vinculado en Caja Común',
                      ),
                      value: voidLinked,
                      onChanged: (value) =>
                          setDialogState(() => voidLinked = value),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: voidLinked
                        ? () => Navigator.of(dialogContext).pop(true)
                        : null,
                    child: const Text('Eliminar'),
                  ),
                ],
              ),
            ),
          );
    if (confirmed != true || !context.mounted) {
      return;
    }
    try {
      await ref
          .read(ventasRepositoryProvider)
          .deleteLiquidation(
            liquidationId,
            voidLinkedCashMovement: voidLinked,
          );
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (context.mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Widget _paymentBadge(BuildContext context, String estadoPago) {
    final colorScheme = Theme.of(context).colorScheme;
    switch (estadoPago) {
      case SalePaymentStates.pagada:
        return StatusBadge(
          label: 'Pagada',
          backgroundColor: colorScheme.primaryContainer,
          foregroundColor: colorScheme.onPrimaryContainer,
        );
      case SalePaymentStates.parcial:
        return StatusBadge(
          label: 'Parcial',
          backgroundColor: colorScheme.tertiaryContainer,
          foregroundColor: colorScheme.onTertiaryContainer,
        );
      default:
        return StatusBadge(
          label: 'Pendiente',
          backgroundColor: colorScheme.surfaceContainerHighest,
          foregroundColor: colorScheme.onSurfaceVariant,
        );
    }
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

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
          style: theme.textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}
