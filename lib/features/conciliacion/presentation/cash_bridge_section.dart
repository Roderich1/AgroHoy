import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/status_badge.dart';
import '../data/cash_bridge_repository.dart';
import '../domain/cash_bridge_summary.dart';

final cashBridgeRepositoryProvider = Provider<CashBridgeRepository>((ref) {
  return CashBridgeRepository(ref.watch(appDatabaseProvider));
});

final cashBridgeSummaryProvider = StreamProvider.autoDispose
    .family<CashBridgeSummary, String>((ref, campaignId) {
      return ref.watch(cashBridgeRepositoryProvider).watchSummary(campaignId);
    });

/// Responsive read-only financial bridge and operational pendings section for Home.
class CashBridgeSection extends ConsumerWidget {
  const CashBridgeSection({super.key, required this.campaignId});

  final String campaignId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaryAsync = ref.watch(cashBridgeSummaryProvider(campaignId));
    return summaryAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar puente financiero',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (summary) => _CashBridgeContent(summary: summary),
    );
  }
}

class _CashBridgeContent extends StatelessWidget {
  const _CashBridgeContent({required this.summary});

  final CashBridgeSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = context.semanticColors;
    final complete = summary.isPhysicalCountComplete;

    final cards = <Widget>[
      _OperationalCard(
        title: 'Por recoger',
        icon: Icons.local_shipping_outlined,
        countLabel: _countLabel(summary.pendingPickup.itemCount, 'ítem'),
        unitsLabel: _formatUnits(summary.pendingPickup.quantitiesByUnit),
        amountLabel: 'Bs ${_formatBs(summary.pendingPickup.totalCents ?? 0)}',
        routeLabel: 'Ir a Compras',
        onOpenRoute: () => GoRouter.maybeOf(context)?.go('/compras'),
      ),
      _OperationalCard(
        title: 'Pendiente de factura',
        icon: Icons.receipt_long_outlined,
        countLabel: _countLabel(summary.pendingInvoice.itemCount, 'producto'),
        unitsLabel: _formatUnits(summary.pendingInvoice.quantitiesByUnit),
        amountLabel: 'Sin factura asociada',
        routeLabel: 'Ir a Bodega',
        onOpenRoute: () => GoRouter.maybeOf(context)?.go('/bodega'),
      ),
      _OperationalCard(
        title: 'Campaña futura',
        icon: Icons.event_repeat_outlined,
        countLabel: _countLabel(summary.futureCampaignTotal.itemCount, 'ítem'),
        unitsLabel: _formatFutureBreakdown(summary),
        amountLabel:
            'Bs ${_formatBs(summary.futureCampaignTotal.totalCents ?? 0)}',
        routeLabel: 'Ir a Compras',
        onOpenRoute: () => GoRouter.maybeOf(context)?.go('/compras'),
      ),
      _OperationalCard(
        title: 'Terceros por cobrar',
        icon: Icons.account_balance_wallet_outlined,
        countLabel: _countLabel(
          summary.thirdPartyReceivables.itemCount,
          'ítem',
        ),
        unitsLabel: _formatUnits(
          summary.thirdPartyReceivables.quantitiesByUnit,
        ),
        amountLabel:
            'Bs ${_formatBs(summary.thirdPartyReceivables.totalCents ?? 0)}',
        footnote: 'Facturado neto (previo a pagos)',
        routeLabel: 'Ir a Compras',
        onOpenRoute: () => GoRouter.maybeOf(context)?.go('/compras'),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Puente financiero',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            StatusBadge(
              label: complete ? 'Conteo completo' : 'Conteo incompleto',
              backgroundColor: complete
                  ? semantic.successBg
                  : semantic.warningBg,
              foregroundColor: complete
                  ? semantic.successFg
                  : semantic.warningFg,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _BridgeLine(
                  label: 'Egreso neto campaña',
                  value: 'Bs ${_formatBs(summary.netCampaignOutflowCents)}',
                ),
                const SizedBox(height: 8),
                _BridgeLine(
                  label: 'Cobros netos a productores',
                  value: 'Bs ${_formatBs(summary.netProducerReceivablesCents)}',
                ),
                const SizedBox(height: 8),
                _BridgeLine(
                  label: 'Valor del sobrante físico',
                  value: complete
                      ? 'Bs ${_formatBs(summary.physicalSurplusValueCents ?? 0)}'
                      : _incompleteCountLabel(summary),
                ),
                const SizedBox(height: 8),
                _BridgeLine(
                  label: 'Recuperación total',
                  value: complete
                      ? 'Bs ${_formatBs(summary.totalRecoveryCents ?? 0)}'
                      : 'Pendiente de conteo',
                ),
                const Divider(height: 24),
                _BridgeLine(
                  label: 'Diferencia de caja',
                  value: complete
                      ? _formatDifferenceValue(summary)
                      : 'Sin finalizar (conteo incompleto)',
                  emphasize: true,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          'Pendientes operativos',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 560) {
              return Column(
                children: [
                  for (var i = 0; i < cards.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    cards[i],
                  ],
                ],
              );
            }
            return Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: cards[0]),
                    const SizedBox(width: 12),
                    Expanded(child: cards[1]),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: cards[2]),
                    const SizedBox(width: 12),
                    Expanded(child: cards[3]),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  static String _incompleteCountLabel(CashBridgeSummary summary) {
    final parts = <String>[];
    if (summary.uncountedProductCount > 0) {
      parts.add('${summary.uncountedProductCount} sin conteo');
    }
    if (summary.staleCountProductCount > 0) {
      parts.add('${summary.staleCountProductCount} desactualizado(s)');
    }
    if (summary.countedPhysicalSurplusCents > 0) {
      parts.add('parcial Bs ${_formatBs(summary.countedPhysicalSurplusCents)}');
    }
    return parts.isEmpty ? 'Incompleto' : parts.join(' · ');
  }

  static String _formatDifferenceValue(CashBridgeSummary summary) {
    final diffCents = summary.differenceCents ?? 0;
    final absFormatted = _formatBs(diffCents.abs());
    final signedBs = diffCents > 0
        ? '+Bs $absFormatted'
        : (diffCents < 0 ? '-Bs $absFormatted' : 'Bs $absFormatted');
    final bp = summary.differenceBasisPoints;
    if (bp == null) {
      return '$signedBs (sin %, egreso Bs 0.00)';
    }
    final bpFormatted = ScaledDecimal.format(bp, scale: 2);
    final signedPct = bp > 0 ? '+$bpFormatted%' : '$bpFormatted%';
    return '$signedBs ($signedPct)';
  }

  static String _formatFutureBreakdown(CashBridgeSummary summary) {
    final rec = summary.futureCampaignReceived;
    final pend = summary.futureCampaignPendingPickup;
    if (rec.isEmpty && pend.isEmpty) {
      return 'Sin movimientos';
    }
    final recText =
        'R: ${rec.itemCount} (${_formatUnits(rec.quantitiesByUnit)} · Bs ${_formatBs(rec.totalCents ?? 0)})';
    final pendText =
        'P: ${pend.itemCount} (${_formatUnits(pend.quantitiesByUnit)} · Bs ${_formatBs(pend.totalCents ?? 0)})';
    return '$recText\n$pendText';
  }
}

class _BridgeLine extends StatelessWidget {
  const _BridgeLine({
    required this.label,
    required this.value,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 4,
      children: [
        Text(
          label,
          style: emphasize
              ? theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                )
              : theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
        ),
        Text(
          value,
          style: emphasize
              ? theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: theme.colorScheme.primary,
                )
              : theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
        ),
      ],
    );
  }
}

class _OperationalCard extends StatelessWidget {
  const _OperationalCard({
    required this.title,
    required this.icon,
    required this.countLabel,
    required this.unitsLabel,
    required this.amountLabel,
    required this.routeLabel,
    required this.onOpenRoute,
    this.footnote,
  });

  final String title;
  final IconData icon;
  final String countLabel;
  final String unitsLabel;
  final String amountLabel;
  final String routeLabel;
  final VoidCallback onOpenRoute;
  final String? footnote;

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
                Icon(icon, size: 18, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              countLabel,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              unitsLabel,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              amountLabel,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colorScheme.primary,
              ),
            ),
            if (footnote != null) ...[
              const SizedBox(height: 4),
              Text(
                footnote!,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: onOpenRoute,
                child: Text(routeLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatBs(int centsScale2) {
  return ScaledDecimal.format(centsScale2, scale: ScaledDecimal.centsScale);
}

String _countLabel(int count, String singular) {
  if (count == 0) {
    return 'Sin registros';
  }
  return count == 1 ? '1 $singular' : '$count ${singular}s';
}

String _formatUnits(List<UnitQuantityTotal> units) {
  if (units.isEmpty) {
    return 'Sin saldo';
  }
  return units
      .map((u) {
        final qty = ScaledDecimal.format(
          u.quantityScale4,
          scale: ScaledDecimal.quantityScale,
          trimTrailingZeros: true,
        );
        return u.unit.isEmpty ? qty : '$qty ${u.unit}';
      })
      .join(' · ');
}
