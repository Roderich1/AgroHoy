import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/theme_mode_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/grouped_menu_card.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../aplicaciones/data/aplicaciones_repository.dart';
import '../../aplicaciones/presentation/application_detail_sheet.dart';
import '../../aplicaciones/presentation/application_form_sheet.dart';
import '../../aplicaciones/presentation/application_providers.dart';
import '../../asistente/presentation/campaign_assistant_sheet.dart';
import '../../apuntes/data/voice_note_queue_store.dart';
import '../../apuntes/presentation/field_notes_inbox_page.dart';
import '../../apuntes/presentation/field_notes_providers.dart';
import '../../apuntes/presentation/quick_note_sheet.dart';
import '../../apuntes/presentation/voice_note_runtime.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../caja_comun/presentation/cash_ledger_providers.dart';
import '../../caja_comun/presentation/cash_movement_form_sheet.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../../compras/data/compras_repository.dart';
import '../../compras/data/third_party_payments_repository.dart';
import '../../compras/presentation/compras_providers.dart';
import '../../compras/presentation/purchase_detail_sheet.dart';
import '../../compras/presentation/purchase_form_sheet.dart';
import '../../costos_operativos/data/operating_costs_repository.dart';
import '../../exportacion/presentation/exportacion_providers.dart';
import '../../inventario/presentation/bodega_providers.dart';
import '../../ocr/data/scan_queue_repository.dart';
import '../../ocr/presentation/quick_expense_scan_flow.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../../sincronizacion/presentation/sync_status_banner.dart';
import '../../ventas/data/ventas_repository.dart';
import '../../ventas/presentation/sale_liquidation_detail_sheet.dart';
import '../../ventas/presentation/sale_liquidation_form_sheet.dart';
import '../../ventas/presentation/ventas_providers.dart';
import 'global_search_sheet.dart';

final _pendingPickupCountProvider = StreamProvider.autoDispose
    .family<int, String>((ref, campaignId) {
      return ComprasRepository(
        ref.watch(appDatabaseProvider),
      ).watchPendingPickup(campaignId).map((rows) => rows.length);
    });

final _pendingReviewScansProvider = StreamProvider.autoDispose
    .family<List<ScanJob>, String>((ref, campaignId) {
      return ScanQueueRepository(ref.watch(appDatabaseProvider))
          .watchJobs(campaignId)
          .map(
            (jobs) => jobs
                .where((j) => j.state == ScanJobStates.review)
                .toList(growable: false),
          );
    });

final _thirdPartyReceivablesCentsProvider = StreamProvider.autoDispose
    .family<int, String>((ref, campaignId) {
      return ThirdPartyPaymentsRepository(
        ref.watch(appDatabaseProvider),
      ).watchAccounts(campaignId).map((accounts) {
        var total = 0;
        for (final account in accounts) {
          total = ScaledDecimal.safeAdd(total, account.outstandingCents);
        }
        return total;
      });
    });

final _seedReceivablesCentsProvider = StreamProvider.autoDispose
    .family<int, String>((ref, campaignId) {
      return OperatingCostsRepository(
        ref.watch(appDatabaseProvider),
      ).watchSeedReceivables(campaignId).map((entries) {
        var total = 0;
        for (final entry in entries) {
          if (entry.voidReason != null) continue;
          total = ScaledDecimal.safeAdd(total, entry.amountCents);
        }
        return total;
      });
    });

/// Redesigned "Hoy en el Chaco" home screen keeping the main wallet card,
/// tactile 2×2 action grid, "Te falta resolver" inbox, and clean 1-tap access
/// to closing & tools.
class CuadreHomePage extends ConsumerStatefulWidget {
  const CuadreHomePage({super.key});

  @override
  ConsumerState<CuadreHomePage> createState() => _CuadreHomePageState();
}

class _CuadreHomePageState extends ConsumerState<CuadreHomePage> {
  List<Campana> _sortCampaigns(List<Campana> campaigns) {
    final sorted = campaigns.toList(growable: true);
    int statusPriority(String estado) => switch (estado) {
      CampanaEstados.activa => 0,
      CampanaEstados.planificada => 1,
      CampanaEstados.cerrada => 2,
      _ => 3,
    };

    sorted.sort((a, b) {
      final statusCmp = statusPriority(
        a.estado,
      ).compareTo(statusPriority(b.estado));
      if (statusCmp != 0) return statusCmp;
      final dateCmp = b.fechaInicio.compareTo(a.fechaInicio);
      if (dateCmp != 0) return dateCmp;
      final createdCmp = b.createdAt.compareTo(a.createdAt);
      if (createdCmp != 0) return createdCmp;
      final nameCmp = a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
      if (nameCmp != 0) return nameCmp;
      return a.id.compareTo(b.id);
    });
    return List<Campana>.unmodifiable(sorted);
  }

  Future<void> _openPurchaseFlow(Campana campaign) async {
    await showScanQueueSheet(
      context,
      campaignId: campaign.id,
      kind: 'purchase',
      onReview: (reviewContext, review) => showPurchaseFormSheet(
        reviewContext,
        campaign: campaign,
        scanReview: review,
      ),
    );
  }

  Future<void> _openSaleFlow(Campana campaign) async {
    final repository = ref.read(campanasRepositoryProvider);
    final List<PlotWithRelations> plots;
    try {
      plots = (await repository.watchLotes().first)
          .where((plot) => plot.lote.campanaId == campaign.id)
          .toList(growable: false);
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
      return;
    }
    if (!mounted) return;
    if (plots.isEmpty) {
      showErrorSnackBar(
        context,
        'Registra un lote de la campaña antes de anotar una venta.',
      );
      return;
    }
    await showSaleLiquidationFormSheet(
      context,
      campaignId: campaign.id,
      campaignPlots: plots,
    );
  }

  @override
  Widget build(BuildContext context) {
    final campanasAsync = ref.watch(campanasStreamProvider(''));
    final orderedCampaigns = _sortCampaigns(
      campanasAsync.value ?? const <Campana>[],
    );
    final selectedCampaign = resolveSelectedCampaign(
      orderedCampaigns,
      ref.watch(selectedCampaignIdProvider),
    );
    final themeMode = ref.watch(themeModeProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    final themeIcon = switch (themeMode) {
      ThemeMode.system => Icons.brightness_auto_outlined,
      ThemeMode.light => Icons.light_mode_outlined,
      ThemeMode.dark => Icons.dark_mode_outlined,
    };
    final nextModeLabel = switch (themeMode) {
      ThemeMode.system => ThemeModeNotifier.labelEs(ThemeMode.light),
      ThemeMode.light => ThemeModeNotifier.labelEs(ThemeMode.dark),
      ThemeMode.dark => ThemeModeNotifier.labelEs(ThemeMode.system),
    };

    final isActive = selectedCampaign?.estado == CampanaEstados.activa;
    final isOpen =
        selectedCampaign != null &&
        selectedCampaign.estado != CampanaEstados.cerrada;

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Hoy',
          campaigns: orderedCampaigns,
          selectedCampaign: selectedCampaign,
          onSelected: (value) =>
              ref.read(selectedCampaignIdProvider.notifier).select(value),
        ),
        actions: [
          if (selectedCampaign != null)
            IconButton(
              key: const ValueKey<String>('global-search-button'),
              tooltip: 'Buscar en la campaña',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => showGlobalSearchSheet(
                context,
                campaign: selectedCampaign,
              ),
              icon: const Icon(Icons.search_rounded),
            ),
          const SyncStatusActionButton(),
          IconButton(
            key: const ValueKey<String>('theme-mode-toggle'),
            tooltip:
                'Tema: ${ThemeModeNotifier.labelEs(themeMode)} (cambiar a $nextModeLabel)',
            onPressed: () =>
                ref.read(themeModeProvider.notifier).cycleThemeMode(),
            icon: Icon(themeIcon),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: [
          if (campanasAsync.isLoading && !campanasAsync.hasValue)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (campanasAsync.hasError)
            EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar campañas',
              message: mapDatabaseErrorMessage(campanasAsync.error!),
            )
          else if (selectedCampaign == null)
            const _OnboardingQuickStartCard()
          else ...[
            _WalletHeroCard(campaign: selectedCampaign),
            const SizedBox(height: 18),
            const SectionHeader(title: 'Acciones rápidas'),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _QuickTileButton(
                    icon: Icons.photo_camera_outlined,
                    label: 'Foto de Nota',
                    color: colorScheme.primary,
                    onPressed: isActive
                        ? () => _openPurchaseFlow(selectedCampaign)
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickTileButton(
                    icon: Icons.agriculture_outlined,
                    label: 'Anotar Fumigada',
                    color: colorScheme.primary,
                    onPressed: isActive
                        ? () => showApplicationForm(
                            context,
                            selectedCampaign.id,
                          )
                        : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _QuickTileButton(
                    icon: Icons.payments_outlined,
                    label: 'Anotar Plata',
                    color: semantic.successFg,
                    onPressed: isOpen
                        ? () => showCashMovementFormSheet(
                            context,
                            campaignId: selectedCampaign.id,
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QuickTileButton(
                    icon: Icons.local_shipping_outlined,
                    label: 'Camión de Soya',
                    color: semantic.warningFg,
                    onPressed: isOpen
                        ? () => _openSaleFlow(selectedCampaign)
                        : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                enabled: isOpen,
                minTileHeight: 52,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                leading: SoftIconBox(
                  icon: Icons.sticky_note_2_outlined,
                  color: isOpen ? colorScheme.primary : colorScheme.outline,
                  size: 36,
                  iconSize: 18,
                  borderRadius: 10,
                ),
                title: Text(
                  '+ Apunte rápido (5 seg)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: isOpen
                        ? colorScheme.onSurface
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
                trailing: Icon(
                  Icons.chevron_right,
                  color: isOpen
                      ? colorScheme.onSurfaceVariant
                      : colorScheme.outlineVariant,
                ),
                onTap: isOpen
                    ? () => showQuickNoteSheet(
                        context,
                        campaignId: selectedCampaign.id,
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 18),
            _PendingInboxSection(campaign: selectedCampaign),
            _RecentActivitySection(campaign: selectedCampaign),
          ],
          const SizedBox(height: 18),
          const SectionHeader(title: 'Cierre y herramientas'),
          const SizedBox(height: 10),
          GroupedMenuCard(
            items: [
              if (selectedCampaign != null)
                GroupedMenuItem(
                  icon: Icons.auto_awesome_outlined,
                  iconColor: colorScheme.primary,
                  title: 'Pregúntale a AgroHoy',
                  subtitle: 'Consulta caja, stock, etapas y socios con IA',
                  onTap: () => showCampaignAssistantSheet(
                    context,
                    campaign: selectedCampaign,
                  ),
                ),
              if (selectedCampaign != null)
                GroupedMenuItem(
                  icon: Icons.fact_check_outlined,
                  iconColor: colorScheme.primary,
                  title: 'Cierre y conteos físicos',
                  subtitle: 'Conteos, puente financiero y cierre',
                  onTap: () => context.go(
                    '/inicio/cierre?campanaId=${selectedCampaign.id}',
                  ),
                ),
              GroupedMenuItem(
                icon: Icons.grain_outlined,
                iconColor: semantic.warningFg,
                title: 'Ventas y rentabilidad',
                subtitle: 'Liquidaciones de grano y márgenes',
                onTap: () => context.go(
                  selectedCampaign == null
                      ? '/inicio/ventas'
                      : '/inicio/ventas?campanaId=${selectedCampaign.id}',
                ),
              ),
              GroupedMenuItem(
                icon: Icons.calculate_outlined,
                iconColor: colorScheme.tertiary,
                title: 'Costos operativos',
                subtitle: 'Maquinaria, combustible y gastos',
                onTap: () => context.go(
                  selectedCampaign == null
                      ? '/inicio/costos'
                      : '/inicio/costos?campanaId=${selectedCampaign.id}',
                ),
              ),
              GroupedMenuItem(
                icon: Icons.account_balance_wallet_outlined,
                iconColor: semantic.successFg,
                title: 'Caja común',
                subtitle: 'Ingresos, egresos y saldo diario',
                onTap: () => context.go(
                  selectedCampaign == null
                      ? '/inicio/caja'
                      : '/inicio/caja?campanaId=${selectedCampaign.id}',
                ),
              ),
              GroupedMenuItem(
                icon: Icons.file_download_outlined,
                iconColor: colorScheme.primary,
                title: 'Exportar y respaldo',
                subtitle: 'Excel, PDF y copia de seguridad',
                onTap: () => context.go(
                  selectedCampaign == null
                      ? '/inicio/exportar'
                      : '/inicio/exportar?campanaId=${selectedCampaign.id}',
                ),
              ),
              GroupedMenuItem(
                icon: Icons.menu_book_outlined,
                iconColor: colorScheme.onSurfaceVariant,
                title: 'Abrir catálogo',
                subtitle: 'Productos canónicos y alias',
                onTap: () => context.go('/bodega/catalogo'),
              ),
              GroupedMenuItem(
                icon: Icons.people_outline,
                iconColor: colorScheme.onSurfaceVariant,
                title: 'Productores y lotes',
                subtitle: 'Socios, campañas y hectáreas',
                onTap: () => context.go('/productores'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OnboardingQuickStartCard extends ConsumerStatefulWidget {
  const _OnboardingQuickStartCard();

  @override
  ConsumerState<_OnboardingQuickStartCard> createState() =>
      _OnboardingQuickStartCardState();
}

class _OnboardingQuickStartCardState
    extends ConsumerState<_OnboardingQuickStartCard> {
  bool _isSeeding = false;

  Future<void> _seedCatalog() async {
    if (_isSeeding) return;
    setState(() => _isSeeding = true);
    try {
      final result = await ref
          .read(catalogoRepositoryProvider)
          .seedDefaultSoyCatalog();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.toSnackBarMessage())),
      );
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    } finally {
      if (mounted) setState(() => _isSeeding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final productsCount =
        ref.watch(productosStreamProvider).value?.length ?? 0;
    final producersCount =
        ref.watch(productoresStreamProvider('')).value?.length ?? 0;
    final hasCatalog = productsCount > 0;
    final hasProducers = producersCount > 0;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    Widget stepIcon(bool done, int number) {
      if (done) {
        return CircleAvatar(
          radius: 15,
          backgroundColor: semantic.successBg,
          foregroundColor: semantic.successFg,
          child: const Icon(Icons.check, size: 18),
        );
      }
      return CircleAvatar(
        radius: 15,
        backgroundColor: colorScheme.primaryContainer,
        foregroundColor: colorScheme.onPrimaryContainer,
        child: Text(
          '$number',
          style: theme.textTheme.labelLarge?.copyWith(
            color: colorScheme.onPrimaryContainer,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Inicio rápido en 3 pasos',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Prepara tu teléfono nuevo en menos de un minuto para empezar tu campaña.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                stepIcon(hasCatalog, 1),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cargar catálogo básico de soya',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasCatalog
                            ? '$productsCount productos listos en tu catálogo.'
                            : 'Agrega 25 insumos y alias comunes de soya en un toque.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (!hasCatalog)
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: _isSeeding ? null : _seedCatalog,
                              icon: const Icon(Icons.playlist_add_outlined),
                              label: const Text(
                                'Cargar catálogo básico de soya',
                              ),
                            ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => context.go('/bodega/catalogo'),
                            icon: const Icon(Icons.menu_book_outlined),
                            label: const Text('Abrir catálogo'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                stepIcon(hasProducers, 2),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Crear productores y primera campaña',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        hasProducers
                            ? '$producersCount productor(es) cargados. Ahora crea una campaña activa.'
                            : 'Da de alta a los socios, sus hectáreas y la campaña activa.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => context.go('/productores'),
                        icon: const Icon(Icons.people_outline),
                        label: const Text('Ir a Productores'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                stepIcon(false, 3),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Empezar a anotar en el campo',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Al activar una campaña aparecerán aquí tu billetera, accesos rápidos y apuntes de campo.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WalletHeroCard extends ConsumerWidget {
  const _WalletHeroCard({required this.campaign});

  final Campana campaign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cashAsync = ref.watch(cashLedgerSnapshotProvider(campaign.id));
    final thirdPartyAsync = ref.watch(
      _thirdPartyReceivablesCentsProvider(campaign.id),
    );
    final seedReceivableAsync = ref.watch(
      _seedReceivablesCentsProvider(campaign.id),
    );

    final cashHasError = cashAsync.hasError && !cashAsync.hasValue;
    final cashHasValue = cashAsync.hasValue;
    final cashSnapshot = cashAsync.value;
    final cashCents = cashSnapshot?.closingCents ?? 0;

    final receivablesHasError =
        (cashAsync.hasError && !cashAsync.hasValue) ||
        (thirdPartyAsync.hasError && !thirdPartyAsync.hasValue) ||
        (seedReceivableAsync.hasError && !seedReceivableAsync.hasValue);
    final receivablesReady =
        cashAsync.hasValue &&
        thirdPartyAsync.hasValue &&
        seedReceivableAsync.hasValue;

    final thirdPartyCents = thirdPartyAsync.value ?? 0;
    final seedReceivableCents = seedReceivableAsync.value ?? 0;
    var loansBig = BigInt.zero;
    if (cashSnapshot != null) {
      for (final entry in cashSnapshot.entries) {
        if (entry.isVoided) continue;
        if (entry.category == CashCategory.thirdPartyLoan) {
          loansBig += BigInt.from(entry.grossCents);
        } else if (entry.category == CashCategory.loanRepayment) {
          loansBig -= BigInt.from(entry.grossCents - entry.withheldCents);
        }
      }
    }
    if (loansBig < BigInt.zero) loansBig = BigInt.zero;
    final cashLoansReceivableCents = loansBig.toInt();
    final totalReceivableCents = receivablesReady
        ? ScaledDecimal.safeAdd(
            ScaledDecimal.safeAdd(thirdPartyCents, seedReceivableCents),
            cashLoansReceivableCents,
          )
        : 0;

    final theme = Theme.of(context);
    final softWhite = Colors.white.withValues(alpha: 0.78);
    const alertOnHero = Color(0xFFFECACA);

    Widget buildPlaceholder() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Cargando...',
            style: theme.textTheme.titleSmall?.copyWith(
              color: softWhite,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            height: 6,
            width: 72,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.24),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ],
      );
    }

    return DecoratedBox(
      key: const ValueKey<String>('hoy-hero-wallet'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: AppTheme.heroGradient(context),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  campaign.nombre,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                StatusBadge(
                  label: CampanaEstados.label(campaign.estado),
                  backgroundColor: Colors.white.withValues(alpha: 0.16),
                  foregroundColor: Colors.white,
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Caja disponible',
              style: theme.textTheme.labelMedium?.copyWith(color: softWhite),
            ),
            const SizedBox(height: 2),
            if (cashHasError)
              Text(
                'No disponible',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: alertOnHero,
                ),
              )
            else if (!cashHasValue)
              buildPlaceholder()
            else
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'Bs ${ScaledDecimal.format(cashCents, scale: 2)}',
                  style: AppTheme.moneyHeroStyle(
                    context,
                    color: cashCents >= 0 ? Colors.white : alertOnHero,
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Material(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: !receivablesReady
                    ? null
                    : () => showDialog<void>(
                        context: context,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('Desglose Por cobrar'),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Insumos terceros: Bs ${ScaledDecimal.format(thirdPartyCents, scale: 2)}',
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Semilla fiada: Bs ${ScaledDecimal.format(seedReceivableCents, scale: 2)}',
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Préstamos caja: Bs ${ScaledDecimal.format(cashLoansReceivableCents, scale: 2)}',
                              ),
                              const Divider(height: 18),
                              Text(
                                'Total: Bs ${ScaledDecimal.format(totalReceivableCents, scale: 2)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(),
                              child: const Text('Cerrar'),
                            ),
                          ],
                        ),
                      ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Por cobrar',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: softWhite,
                                ),
                              ),
                              const SizedBox(height: 2),
                              if (receivablesHasError)
                                Text(
                                  'No disponible',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: alertOnHero,
                                  ),
                                )
                              else if (!receivablesReady)
                                buildPlaceholder()
                              else
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Bs ${ScaledDecimal.format(totalReceivableCents, scale: 2)}',
                                    style: AppTheme.moneyHighlightStyle(
                                      context,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.chevron_right,
                          color: Colors.white70,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (cashHasError || receivablesHasError) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  onPressed: () {
                    ref.invalidate(cashLedgerSnapshotProvider(campaign.id));
                    ref.invalidate(
                      _thirdPartyReceivablesCentsProvider(campaign.id),
                    );
                    ref.invalidate(_seedReceivablesCentsProvider(campaign.id));
                  },
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Reintentar'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuickTileButton extends StatelessWidget {
  const _QuickTileButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final enabled = onPressed != null;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SoftIconBox(
                  icon: icon,
                  color: enabled ? color : colorScheme.outline,
                  size: 40,
                  iconSize: 20,
                  borderRadius: 12,
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: enabled
                        ? colorScheme.onSurface
                        : colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingInboxSection extends ConsumerWidget {
  const _PendingInboxSection({required this.campaign});

  final Campana campaign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notesAsync = ref.watch(pendingFieldNotesProvider(campaign.id));
    final voiceNotes = ref
        .watch(voiceNoteQueueProvider)
        .where((item) => item.campaignId == campaign.id)
        .toList(growable: false);
    final readyVoiceCount = voiceNotes
        .where((item) => item.state == QueuedVoiceNoteState.ready)
        .length;
    final pendingVoiceCount = voiceNotes
        .where(
          (item) =>
              item.state == QueuedVoiceNoteState.pending ||
              item.state == QueuedVoiceNoteState.error,
        )
        .length;
    final shortagesAsync = ref.watch(pendingShortagesProvider(campaign.id));
    final pickupAsync = ref.watch(_pendingPickupCountProvider(campaign.id));
    final scansAsync = ref.watch(_pendingReviewScansProvider(campaign.id));
    final backupFreshness = ref
        .watch(backupFreshnessProvider(campaign.id))
        .value;

    final notesCount = notesAsync.value?.length ?? 0;
    final shortageCount = shortagesAsync.value?.length ?? 0;
    final pickupCount = pickupAsync.value ?? 0;
    final reviewScans = scansAsync.value ?? const <ScanJob>[];
    final scansCount = reviewScans.length;
    final hasPendingError =
        (notesAsync.hasError && !notesAsync.hasValue) ||
        (shortagesAsync.hasError && !shortagesAsync.hasValue) ||
        (pickupAsync.hasError && !pickupAsync.hasValue) ||
        (scansAsync.hasError && !scansAsync.hasValue);

    final items = <Widget>[];
    final theme = Theme.of(context);
    final semantic = context.semanticColors;
    final encodedCampaignId = Uri.encodeQueryComponent(campaign.id);

    if (readyVoiceCount > 0) {
      items.add(
        _PendingCard(
          icon: Icons.mic_rounded,
          label: readyVoiceCount == 1
              ? '1 nota de voz lista para revisar'
              : '$readyVoiceCount notas de voz listas para revisar',
          bg: semantic.successBg,
          fg: semantic.successFg,
          onTap: () => showFieldNotesInboxSheet(
            context,
            campaignId: campaign.id,
          ),
        ),
      );
    }
    if (pendingVoiceCount > 0) {
      items.add(
        _PendingCard(
          icon: Icons.mic_rounded,
          label: pendingVoiceCount == 1
              ? '1 nota de voz pendiente de señal'
              : '$pendingVoiceCount notas de voz pendientes de señal',
          bg: semantic.warningBg,
          fg: semantic.warningFg,
          onTap: () => showFieldNotesInboxSheet(
            context,
            campaignId: campaign.id,
          ),
        ),
      );
    }
    if (notesCount > 0) {
      items.add(
        _PendingCard(
          icon: Icons.push_pin_outlined,
          label: notesCount == 1
              ? '1 apunte por ordenar'
              : '$notesCount apuntes por ordenar',
          bg: semantic.warningBg,
          fg: semantic.warningFg,
          onTap: () => showFieldNotesInboxSheet(
            context,
            campaignId: campaign.id,
          ),
        ),
      );
    }
    if (shortageCount > 0) {
      items.add(
        _PendingCard(
          icon: Icons.warning_amber_rounded,
          label: shortageCount == 1
              ? '1 producto sin factura'
              : '$shortageCount productos sin factura',
          bg: semantic.dangerBg,
          fg: semantic.dangerFg,
          onTap: () =>
              context.go('/bodega?campanaId=$encodedCampaignId&tab=stock'),
        ),
      );
    }
    if (pickupCount > 0) {
      items.add(
        _PendingCard(
          icon: Icons.inventory_2_outlined,
          label: pickupCount == 1
              ? '1 producto por recoger'
              : '$pickupCount productos por recoger',
          bg: semantic.warningBg,
          fg: semantic.warningFg,
          onTap: () =>
              context.go('/compras?campanaId=$encodedCampaignId&tab=por_recoger'),
        ),
      );
    }
    if (scansCount > 0) {
      items.add(
        _PendingCard(
          icon: Icons.document_scanner_outlined,
          label: scansCount == 1
              ? '1 foto escaneada por revisar'
              : '$scansCount fotos escaneadas por revisar',
          bg: semantic.warningBg,
          fg: semantic.warningFg,
          onTap: () => _openPendingScansInbox(
            context,
            campaign: campaign,
            encodedCampaignId: encodedCampaignId,
            reviewScans: reviewScans,
          ),
        ),
      );
    }
    if (backupFreshness != null &&
        backupFreshness.level == BackupFreshnessLevel.stale) {
      items.add(
        _PendingCard(
          icon: Icons.backup_outlined,
          label:
              'Último respaldo hace ${backupFreshness.daysSinceLastBackup} días · Crear respaldo',
          bg: semantic.warningBg,
          fg: semantic.warningFg,
          onTap: () => context.push(
            '/inicio/exportar?campanaId=$encodedCampaignId',
          ),
        ),
      );
    } else if (backupFreshness != null &&
        backupFreshness.level == BackupFreshnessLevel.missing) {
      items.add(
        _PendingCard(
          icon: Icons.shield_outlined,
          label: 'Sin respaldo local (.zip) · Proteger campaña',
          bg: semantic.warningBg,
          fg: semantic.warningFg,
          onTap: () => context.push(
            '/inicio/exportar?campanaId=$encodedCampaignId',
          ),
        ),
      );
    }

    if (hasPendingError) {
      items.add(
        Material(
          color: semantic.dangerBg,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: [
                Icon(Icons.error_outline, color: semantic.dangerFg, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'No se pudieron consultar algunos pendientes',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: semantic.dangerFg,
                    ),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: semantic.dangerFg,
                  ),
                  onPressed: () {
                    ref.invalidate(pendingFieldNotesProvider(campaign.id));
                    ref.invalidate(pendingShortagesProvider(campaign.id));
                    ref.invalidate(_pendingPickupCountProvider(campaign.id));
                    ref.invalidate(_pendingReviewScansProvider(campaign.id));
                  },
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Te falta resolver',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < items.length; i++) ...[
          items[i],
          if (i < items.length - 1) const SizedBox(height: 8),
        ],
      ],
    );
  }
  Future<void> _openPendingScansInbox(
    BuildContext context, {
    required Campana campaign,
    required String encodedCampaignId,
    required List<ScanJob> reviewScans,
  }) async {
    final purchaseCount =
        reviewScans.where((j) => j.kind == 'purchase').length;
    final grainCount = reviewScans.where((j) => j.kind == 'grain').length;
    final quickCount =
        reviewScans.where((j) => j.kind == 'quick_expense').length;
    final nonEmptyKinds = [
      if (purchaseCount > 0) 'purchase',
      if (grainCount > 0) 'grain',
      if (quickCount > 0) 'quick_expense',
    ];
    final token = DateTime.now().microsecondsSinceEpoch;
    if (nonEmptyKinds.length == 1) {
      switch (nonEmptyKinds.single) {
        case 'purchase':
          context.go('/compras?campanaId=$encodedCampaignId&openScans=$token');
          return;
        case 'grain':
          context.go(
            '/inicio/ventas?campanaId=$encodedCampaignId&openScans=$token',
          );
          return;
        case 'quick_expense':
          await showQuickExpenseScanQueue(context, campaignId: campaign.id);
          return;
      }
    }

    if (!context.mounted) return;
    final colorScheme = Theme.of(context).colorScheme;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Text(
                  'Fotos escaneadas por revisar',
                  style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              GroupedMenuCard(
                items: [
                  if (purchaseCount > 0)
                    GroupedMenuItem(
                      icon: Icons.receipt_long_outlined,
                      iconColor: colorScheme.primary,
                      title: 'Notas de compra ($purchaseCount)',
                      subtitle: 'Insumos, facturas y notas de venta',
                      onTap: () => Navigator.of(sheetContext).pop('purchase'),
                    ),
                  if (grainCount > 0)
                    GroupedMenuItem(
                      icon: Icons.agriculture_outlined,
                      iconColor: colorScheme.tertiary,
                      title: 'Liquidaciones de soya ($grainCount)',
                      subtitle: 'Boletas de balanza y entregas de grano',
                      onTap: () => Navigator.of(sheetContext).pop('grain'),
                    ),
                  if (quickCount > 0)
                    GroupedMenuItem(
                      icon: Icons.payments_outlined,
                      iconColor: colorScheme.secondary,
                      title: 'Gastos rápidos ($quickCount)',
                      subtitle: 'Fletes, cosecha, diésel o maquinaria',
                      onTap: () =>
                          Navigator.of(sheetContext).pop('quick_expense'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || chosen == null) return;
    switch (chosen) {
      case 'purchase':
        context.go('/compras?campanaId=$encodedCampaignId&openScans=$token');
      case 'grain':
        context.go(
          '/inicio/ventas?campanaId=$encodedCampaignId&openScans=$token',
        );
      case 'quick_expense':
        await showQuickExpenseScanQueue(context, campaignId: campaign.id);
    }
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard({
    required this.icon,
    required this.label,
    required this.bg,
    required this.fg,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color bg;
  final Color fg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Icon(icon, color: fg, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: fg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecentActivityItem {
  const _RecentActivityItem({
    required this.date,
    required this.timestamp,
    required this.typePriority,
    required this.id,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.amountText,
    required this.onTap,
  });

  final String date;
  final int timestamp;
  final int typePriority;
  final String id;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String amountText;
  final VoidCallback onTap;
}

class _RecentActivitySection extends ConsumerWidget {
  const _RecentActivitySection({required this.campaign});

  final Campana campaign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    final notes =
        ref.watch(purchaseNotesStreamProvider(campaign.id)).value ??
        const <PurchaseNoteSummary>[];
    final apps =
        ref
            .watch(
              applicationsStreamProvider((
                campaignId: campaign.id,
                producerId: null,
                plotId: null,
                stageOrder: null,
                stageName: null,
              )),
            )
            .value ??
        const <ApplicationSummary>[];
    final sales =
        ref.watch(campaignLiquidationsProvider(campaign.id)).value ??
        const <SaleLiquidationSummary>[];
    final cashSnapshot = ref.watch(cashLedgerSnapshotProvider(campaign.id)).value;
    final plots = ref.watch(lotesStreamProvider('')).value ??
        const <PlotWithRelations>[];
    final campaignPlots = plots
        .where((p) => p.lote.campanaId == campaign.id)
        .toList(growable: false);

    final items = <_RecentActivityItem>[];

    for (final summary in notes) {
      if (summary.isVoided) continue;
      items.add(
        _RecentActivityItem(
          date: summary.note.fecha,
          timestamp: summary.note.createdAt,
          typePriority: 0,
          id: summary.note.id,
          icon: Icons.receipt_long_outlined,
          iconColor: colorScheme.primary,
          title: 'Compra · Nota ${summary.note.nroNota}',
          subtitle: '${summary.supplier.nombre} · ${summary.note.fecha}',
          amountText: 'Bs ${ScaledDecimal.format(summary.netCents, scale: 2)}',
          onTap: () => showPurchaseDetailSheet(context, summary: summary),
        ),
      );
    }

    for (final app in apps) {
      if (app.activeItemCount <= 0) continue;
      items.add(
        _RecentActivityItem(
          date: app.date,
          timestamp: 0,
          typePriority: 1,
          id: app.id,
          icon: Icons.agriculture_outlined,
          iconColor: colorScheme.tertiary,
          title: 'Fumigada · ${app.stageName}',
          subtitle: '${app.plotName} · ${app.date}',
          amountText: 'Bs ${ScaledDecimal.format(app.netCents, scale: 2)}',
          onTap: () => showApplicationDetail(context, app.id),
        ),
      );
    }

    for (final sale in sales) {
      final date =
          sale.liquidation.fechaPago ??
          DateTime.fromMicrosecondsSinceEpoch(
            sale.liquidation.createdAt,
            isUtc: true,
          ).toLocal().toIso8601String().split('T').first;
      items.add(
        _RecentActivityItem(
          date: date,
          timestamp: sale.liquidation.createdAt,
          typePriority: 2,
          id: sale.liquidation.id,
          icon: Icons.grain_outlined,
          iconColor: semantic.warningFg,
          title: 'Venta · ${sale.liquidation.industria}',
          subtitle:
              '${sale.producerNames.isEmpty ? sale.liquidation.grano : sale.producerNames.join(', ')} · $date',
          amountText:
              'Bs ${ScaledDecimal.format(sale.liquidation.totalImpresoBs, scale: 2)}',
          onTap: () => showSaleLiquidationDetailSheet(
            context,
            liquidationId: sale.liquidation.id,
            isCampaignClosed: campaign.estado == CampanaEstados.cerrada,
            campaignPlots: campaignPlots,
          ),
        ),
      );
    }

    if (cashSnapshot != null) {
      for (final entry in cashSnapshot.entries) {
        if (entry.isVoided) continue;
        final isInflow = entry.signedCents >= 0;
        final absCents = entry.signedCents.abs();
        items.add(
          _RecentActivityItem(
            date: entry.date,
            timestamp: 0,
            typePriority: 3,
            id: entry.id,
            icon: isInflow
                ? Icons.south_west_rounded
                : Icons.north_east_rounded,
            iconColor: isInflow ? semantic.successFg : semantic.dangerFg,
            title: 'Caja · ${entry.description}',
            subtitle: '${entry.category.label} · ${entry.date}',
            amountText:
                '${isInflow ? '+' : '-'}Bs ${ScaledDecimal.format(absCents, scale: 2)}',
            onTap: () => context.go('/inicio/caja?campanaId=${campaign.id}'),
          ),
        );
      }
    }

    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    items.sort((a, b) {
      final dateCmp = b.date.compareTo(a.date);
      if (dateCmp != 0) return dateCmp;
      final tsCmp = b.timestamp.compareTo(a.timestamp);
      if (tsCmp != 0) return tsCmp;
      final typeCmp = a.typePriority.compareTo(b.typePriority);
      if (typeCmp != 0) return typeCmp;
      return b.id.compareTo(a.id);
    });

    final topItems = items.take(4).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        const SectionHeader(title: 'Actividad reciente'),
        const SizedBox(height: 10),
        GroupedMenuCard(
          items: [
            for (final item in topItems)
              GroupedMenuItem(
                icon: item.icon,
                iconColor: item.iconColor,
                title: item.title,
                subtitle: item.subtitle,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.amountText,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                onTap: item.onTap,
              ),
          ],
        ),
      ],
    );
  }
}
