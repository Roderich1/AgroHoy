import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/aplicaciones_repository.dart';
import '../data/seed_treatment_repository.dart';
import 'application_detail_sheet.dart';
import 'application_form_sheet.dart';
import 'application_providers.dart';
import 'clone_application_sheet.dart';
import 'manage_stages_sheet.dart';
import 'seed_treatments_sheet.dart';

final _seedTreatmentsForBoardProvider = StreamProvider.autoDispose
    .family<List<SeedTreatmentSummary>, String>((ref, campaignId) {
      return SeedTreatmentRepository(
        ref.watch(appDatabaseProvider),
      ).watchTreatments(campaignId);
    });

class _StageDef {
  const _StageDef({
    required this.id,
    required this.order,
    required this.name,
    this.isSeed = false,
  });

  final String id;
  final int order;
  final String name;
  final bool isSeed;
}

/// Visual "Avance del Cultivo" board grouping campaign plots by agronomic
/// stage with 1-tap recipe cloning onto pending plots.
class CropStageBoard extends ConsumerStatefulWidget {
  const CropStageBoard({
    super.key,
    required this.campaignId,
    required this.campaignPlots,
    required this.applications,
  });

  final String campaignId;
  final List<PlotWithRelations> campaignPlots;
  final List<ApplicationSummary> applications;

  @override
  ConsumerState<CropStageBoard> createState() => _CropStageBoardState();
}

class _CropStageBoardState extends ConsumerState<CropStageBoard> {
  String? _selectedStageId;
  bool _didEnsureDefaults = false;

  @override
  void didUpdateWidget(covariant CropStageBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.campaignId != widget.campaignId) {
      _selectedStageId = null;
      _didEnsureDefaults = false;
    }
  }

  Future<void> _ensureDefaultsIfNeeded(List<CampanaEtapa> stages) async {
    if (_didEnsureDefaults || stages.isNotEmpty) {
      return;
    }
    _didEnsureDefaults = true;
    try {
      await ref
          .read(campanaEtapasRepositoryProvider)
          .ensureDefaultStages(widget.campaignId);
    } catch (_) {
      // Surfacing happens via provider stream.
    }
  }

  List<_StageDef> _buildStages(List<CampanaEtapa> persistedStages) {
    final stages = persistedStages
        .map(
          (s) => _StageDef(
            id: s.id,
            order: s.orden,
            name: s.nombre,
            isSeed: s.esSiembra == 1,
          ),
        )
        .toList(growable: true);
    final known = {for (final s in stages) _norm(s.name)};
    final customByKey = <String, _StageDef>{};
    for (final app in widget.applications) {
      final normName = _norm(app.stageName);
      if (known.contains(normName)) continue;
      final key = 'custom_${app.stageOrder}_$normName';
      customByKey.putIfAbsent(
        key,
        () => _StageDef(
          id: key,
          order: app.stageOrder,
          name: app.stageName.trim(),
        ),
      );
    }
    final custom = customByKey.values.toList(growable: false)
      ..sort((a, b) => a.order.compareTo(b.order));
    stages.addAll(custom);
    return stages;
  }

  static String _norm(String raw) => raw.trim().toLowerCase();

  bool _matchesStage(
    ApplicationSummary app,
    _StageDef stage,
    Set<String> allStageNames,
  ) {
    final appNorm = _norm(app.stageName);
    final stageNorm = _norm(stage.name);
    if (appNorm == stageNorm) {
      return true;
    }
    // Fallback by order only when no stage in the campaign matches app's name,
    // avoiding collisions with historical stageOrder=1 'Herbicida' rows.
    return !allStageNames.contains(appNorm) && app.stageOrder == stage.order;
  }

  ApplicationSummary? _findAppForPlot(
    PlotWithRelations plot,
    _StageDef stage,
    Set<String> allStageNames,
  ) {
    for (final app in widget.applications) {
      if (app.activeItemCount > 0 &&
          app.plotId == plot.lote.id &&
          _matchesStage(app, stage, allStageNames)) {
        return app;
      }
    }
    return null;
  }

  ApplicationSummary? _findDonorApp(
    _StageDef stage,
    Set<String> allStageNames,
  ) {
    for (final app in widget.applications) {
      if (app.activeItemCount > 0 && _matchesStage(app, stage, allStageNames)) {
        return app;
      }
    }
    return null;
  }

  Future<void> _cloneFromDonor(
    ApplicationSummary donor,
    PlotWithRelations targetPlot,
  ) async {
    try {
      final detail = await ref
          .read(appRepositoryProvider)
          .watchDetail(donor.id)
          .first;
      if (!mounted) return;
      if (detail == null) {
        showErrorSnackBar(context, 'No se encontró la aplicación origen.');
        return;
      }
      await showCloneApplicationSheet(
        context,
        detail: detail,
        initialTargetPlotIds: <String>{targetPlot.lote.id},
      );
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.campaignPlots.isEmpty) {
      return const EmptyStateView(
        icon: Icons.eco_outlined,
        title: 'Sin lotes en campaña',
        message: 'Registra lotes en Productores para seguir el avance por etapa.',
      );
    }

    final stagesAsync = ref.watch(
      campanaEtapasStreamProvider(widget.campaignId),
    );
    final persistedStages = stagesAsync.value ?? const <CampanaEtapa>[];
    if (stagesAsync.hasValue && persistedStages.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _ensureDefaultsIfNeeded(persistedStages);
        }
      });
    }
    if (stagesAsync.isLoading && !stagesAsync.hasValue) {
      return const Center(child: CircularProgressIndicator());
    }

    final stages = _buildStages(persistedStages);
    if (stages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
            ),
            onPressed: () => showManageStagesSheet(context, widget.campaignId),
            icon: const Icon(Icons.tune),
            label: const Text('Configurar etapas'),
          ),
        ),
      );
    }

    final allStageNames = {for (final s in stages) _norm(s.name)};
    final defaultStage = stages.firstWhere(
      (s) => !s.isSeed,
      orElse: () => stages.first,
    );
    final activeStage = _selectedStageId == null
        ? defaultStage
        : stages.firstWhere(
            (s) => s.id == _selectedStageId,
            orElse: () => defaultStage,
          );
    final seedTreatments =
        ref.watch(_seedTreatmentsForBoardProvider(widget.campaignId)).value ??
        const <SeedTreatmentSummary>[];
    final sortedPlots = widget.campaignPlots.toList(growable: false)
      ..sort((a, b) {
        final byProd = a.productor.nombre.toLowerCase().compareTo(
          b.productor.nombre.toLowerCase(),
        );
        return byProd != 0
            ? byProd
            : a.lote.nombreLote.toLowerCase().compareTo(
                b.lote.nombreLote.toLowerCase(),
              );
      });

    final totalPlots = sortedPlots.length;
    final donorApp = activeStage.isSeed
        ? null
        : _findDonorApp(activeStage, allStageNames);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var index = 0; index < stages.length; index++) ...[
                  if (index > 0) const SizedBox(width: 8),
                  Builder(
                    builder: (context) {
                      final stage = stages[index];
                      final appliedCount = stage.isSeed
                          ? sortedPlots
                                .where(
                                  (p) => seedTreatments.any(
                                    (t) =>
                                        t.plotId == p.lote.id &&
                                        t.activeItemCount > 0,
                                  ),
                                )
                                .length
                          : sortedPlots
                                .where(
                                  (p) =>
                                      _findAppForPlot(
                                        p,
                                        stage,
                                        allStageNames,
                                      ) !=
                                      null,
                                )
                                .length;
                      return ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: ChoiceChip(
                          label: Text(
                            '${stage.name} ($appliedCount/$totalPlots)',
                          ),
                          selected: stage.id == activeStage.id,
                          materialTapTargetSize:
                              MaterialTapTargetSize.padded,
                          onSelected: (_) =>
                              setState(() => _selectedStageId = stage.id),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
        if (activeStage.isSeed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () =>
                  showSeedTreatmentsSheet(context, widget.campaignId),
              icon: const Icon(Icons.grass_outlined, size: 18),
              label: const Text('Resumen y reporte de semilla'),
            ),
          ),
        const SizedBox(height: 6),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
            itemCount: sortedPlots.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final plot = sortedPlots[index];
              final haText = ScaledDecimal.formatHectares(plot.lote.hectareas);

              if (activeStage.isSeed) {
                final treatment = seedTreatments
                    .where(
                      (t) => t.plotId == plot.lote.id && t.activeItemCount > 0,
                    )
                    .firstOrNull;
                final done = treatment != null;
                return _StagePlotCard(
                  accentColor: done ? semantic.successFg : semantic.warningFg,
                  onTap: () =>
                      showSeedTreatmentsSheet(context, widget.campaignId),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${plot.productor.nombre} · ${plot.lote.nombreLote}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          StatusBadge(
                            label: done ? 'Aplicado' : 'Falta cargar',
                            backgroundColor: done
                                ? semantic.successBg
                                : semantic.warningBg,
                            foregroundColor: done
                                ? semantic.successFg
                                : semantic.warningFg,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        done
                            ? '${treatment.date} · ${treatment.bagCount} bolsas · Neto Bs ${ScaledDecimal.format(treatment.netCents, scale: 2)}'
                            : '$haText ha · Toca para registrar tratamiento de semilla',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                );
              }

              final app = _findAppForPlot(plot, activeStage, allStageNames);
              if (app != null) {
                return _StagePlotCard(
                  accentColor: semantic.successFg,
                  onTap: () => showApplicationDetail(context, app.id),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            '${plot.productor.nombre} · ${plot.lote.nombreLote}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          StatusBadge(
                            label: 'Aplicado',
                            backgroundColor: semantic.successBg,
                            foregroundColor: semantic.successFg,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${app.date} · $haText ha · Neto Bs ${ScaledDecimal.format(app.netCents, scale: 2)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                );
              }

              return _StagePlotCard(
                accentColor: semantic.warningFg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${plot.productor.nombre} · ${plot.lote.nombreLote}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        StatusBadge(
                          label: 'Falta cargar',
                          backgroundColor: semantic.warningBg,
                          foregroundColor: semantic.warningFg,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$haText ha sin registro en ${activeStage.name}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (donorApp != null)
                      FilledButton.tonalIcon(
                        onPressed: () => _cloneFromDonor(donorApp, plot),
                        icon: const Icon(Icons.copy_outlined, size: 18),
                        label: Text(
                          'Copiar mezcla de ${donorApp.producerName} (escalar a $haText ha)',
                        ),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: () => showApplicationForm(
                          context,
                          widget.campaignId,
                          initialPlotId: plot.lote.id,
                          initialStageId: activeStage.id.startsWith('custom_')
                              ? null
                              : activeStage.id,
                          initialStageOrder: activeStage.order,
                          initialStageName: activeStage.name,
                        ),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Anotar ahora'),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _StagePlotCard extends StatelessWidget {
  const _StagePlotCard({
    required this.accentColor,
    required this.child,
    this.onTap,
  });

  final Color accentColor;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(width: 4, color: accentColor),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: child,
            ),
          ),
        ],
      ),
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}
