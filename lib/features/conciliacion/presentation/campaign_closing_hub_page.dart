import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import 'campaign_close_wizard_sheet.dart';
import 'cash_bridge_section.dart';
import 'physical_counts_section.dart';

final _closingLiquidacionesProvider = StreamProvider.autoDispose
    .family<List<VLiquidacionProductorData>, String>((ref, campaignId) {
      final db = ref.watch(appDatabaseProvider);
      final query = db.select(db.vLiquidacionProductor)
        ..where((t) => t.campanaId.equals(campaignId))
        ..orderBy([(t) => OrderingTerm.asc(t.productor)]);
      return query.watch();
    });

/// Dedicated closing, physical counts, and financial bridge hub (`/inicio/cierre`),
/// keeping the primary `Hoy` home screen calm and scannable in the field.
class CampaignClosingHubPage extends ConsumerStatefulWidget {
  const CampaignClosingHubPage({super.key, this.initialCampaignId});

  final String? initialCampaignId;

  @override
  ConsumerState<CampaignClosingHubPage> createState() =>
      _CampaignClosingHubPageState();
}

class _CampaignClosingHubPageState
    extends ConsumerState<CampaignClosingHubPage> {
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
  void didUpdateWidget(covariant CampaignClosingHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
  }

  List<Campana> _sortCampaigns(List<Campana> campaigns) {
    final sorted = campaigns.toList(growable: true);
    int statusPriority(String estado) => switch (estado) {
      CampanaEstados.activa => 0,
      CampanaEstados.planificada => 1,
      CampanaEstados.cerrada => 2,
      _ => 3,
    };
    sorted.sort((a, b) {
      final p = statusPriority(a.estado).compareTo(statusPriority(b.estado));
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Cierre y conteos físicos',
          campaigns: ordered,
          selectedCampaign: selectedCampaign,
          onSelected: (value) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(value);
          },
        ),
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
              title: 'Sin campañas registradas',
              message:
                  'Crea una campaña en Productores para registrar conteos físicos y cerrar.',
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              if (selectedCampaign.estado == CampanaEstados.cerrada) ...[
                Align(
                  alignment: Alignment.centerLeft,
                  child: StatusBadge(
                    label: 'Campaña cerrada · Solo lectura',
                    backgroundColor: colorScheme.surfaceContainerHighest,
                    foregroundColor: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              if (selectedCampaign.estado == CampanaEstados.activa) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: () async {
                    final result = await showCampaignCloseWizard(
                      context,
                      campaignId: selectedCampaign.id,
                    );
                    if (result != null && mounted) {
                      _pendingInitialCampaignId = null;
                      ref
                          .read(selectedCampaignIdProvider.notifier)
                          .select(result.nextCampaignId);
                      if (result.skippedPartnerNames.isNotEmpty &&
                          context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'No se arrastraron estos socios sin lote en el destino: '
                              '${result.skippedPartnerNames.join(', ')}.',
                            ),
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.lock_clock_outlined),
                  label: const Text('Cerrar campaña y abrir siguiente'),
                ),
                const SizedBox(height: 20),
              ],
              _HubProducerLiquidations(campaign: selectedCampaign),
              const SizedBox(height: 24),
              PhysicalCountsSection(campaign: selectedCampaign),
              const SizedBox(height: 24),
              CashBridgeSection(campaignId: selectedCampaign.id),
              const SizedBox(height: 24),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => context.push('/inicio/sincronizacion'),
                icon: const Icon(Icons.cloud_sync_outlined),
                label: const Text('Sincronización en nube'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _HubProducerLiquidations extends ConsumerWidget {
  const _HubProducerLiquidations({required this.campaign});

  final Campana campaign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_closingLiquidacionesProvider(campaign.id));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Liquidación por productor'),
        const SizedBox(height: 10),
        async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => EmptyStateView(
            icon: Icons.error_outline,
            title: 'Error al cargar liquidaciones',
            message: mapDatabaseErrorMessage(error),
          ),
          data: (rows) {
            if (rows.isEmpty) {
              return const Card(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Aún no hay liquidaciones en esta campaña.'),
                ),
              );
            }
            return Column(
              children: [
                for (final row in rows)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => context.push(
                          '/productores/${row.productorId}?campanaId=${campaign.id}',
                        ),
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
                                      row.productor,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  StatusBadge(
                                    label:
                                        '${ScaledDecimal.formatHectares(row.hectareasTotales ?? 0)} ha',
                                    backgroundColor:
                                        colorScheme.tertiaryContainer,
                                    foregroundColor:
                                        colorScheme.onTertiaryContainer,
                                  ),
                                ],
                              ),
                              Divider(
                                height: 18,
                                color: colorScheme.outlineVariant,
                              ),
                              Wrap(
                                spacing: 14,
                                runSpacing: 6,
                                children: [
                                  _CompactMoney(
                                    label: 'Bruto',
                                    cents: row.costoBrutoBs,
                                  ),
                                  _CompactMoney(
                                    label: 'Prepagado',
                                    cents: row.descuentoPrepagadoBs,
                                  ),
                                  _CompactMoney(
                                    label: 'Neto a pagar',
                                    cents: row.saldoNetoPagarBs,
                                    highlight: true,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _CompactMoney extends StatelessWidget {
  const _CompactMoney({
    required this.label,
    required this.cents,
    this.highlight = false,
  });

  final String label;
  final int cents;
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
          'Bs ${ScaledDecimal.format(cents, scale: 2)}',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: highlight ? theme.colorScheme.primary : null,
          ),
        ),
      ],
    );
  }
}
