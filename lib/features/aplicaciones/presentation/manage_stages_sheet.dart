import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/status_badge.dart';
import '../../campanas/domain/campana_models.dart';
import '../data/campana_etapas_repository.dart';
import '../data/seed_treatment_repository.dart';
import 'application_providers.dart';

final _seedTreatmentsCountProvider = StreamProvider.autoDispose
    .family<List<SeedTreatmentSummary>, String>((ref, campaignId) {
      return SeedTreatmentRepository(
        ref.watch(appDatabaseProvider),
      ).watchTreatments(campaignId);
    });

final _campaignIsOpenProvider = StreamProvider.autoDispose.family<bool, String>(
  (ref, campaignId) {
    final db = ref.watch(appDatabaseProvider);
    return (db.select(db.campanas)..where((t) => t.id.equals(campaignId)))
        .watchSingleOrNull()
        .map((c) => c != null && c.estado != CampanaEstados.cerrada);
  },
);

/// Opens the modal bottom sheet to create, rename, reorder, and delete
/// agronomic stages (`campana_etapas`) for [campaignId].
Future<void> showManageStagesSheet(
  BuildContext context,
  String campaignId, {
  bool? isCampaignClosed,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ManageStagesSheet(
      campaignId: campaignId,
      isCampaignClosed: isCampaignClosed,
    ),
  );
}

class ManageStagesSheet extends ConsumerStatefulWidget {
  const ManageStagesSheet({
    super.key,
    required this.campaignId,
    this.isCampaignClosed,
  });

  final String campaignId;
  final bool? isCampaignClosed;

  @override
  ConsumerState<ManageStagesSheet> createState() => _ManageStagesSheetState();
}

class _ManageStagesSheetState extends ConsumerState<ManageStagesSheet> {
  bool _isBusy = false;
  bool _didEnsureDefaults = false;
  String? _errorMessage;

  static String _norm(String raw) => raw.trim().toLowerCase();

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
      // Errors surface via stream/user action.
    }
  }

  Future<String?> _showNameDialog({
    required String title,
    required String confirmLabel,
    String initialValue = '',
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => _StageNameDialog(
        title: title,
        confirmLabel: confirmLabel,
        initialValue: initialValue,
      ),
    );
  }

  Future<void> _createStage() async {
    if (_isBusy) return;
    final name = await _showNameDialog(
      title: 'Nueva etapa',
      confirmLabel: 'Crear',
    );
    if (name == null || !mounted) return;
    await _runAction(() async {
      await ref
          .read(campanaEtapasRepositoryProvider)
          .createStage(campaignId: widget.campaignId, name: name);
    });
  }

  Future<void> _renameStage(CampanaEtapa stage) async {
    if (_isBusy) return;
    final newName = await _showNameDialog(
      title: 'Renombrar etapa',
      confirmLabel: 'Guardar',
      initialValue: stage.nombre,
    );
    if (newName == null || newName == stage.nombre || !mounted) return;
    await _runAction(() async {
      await ref
          .read(campanaEtapasRepositoryProvider)
          .renameStage(stageId: stage.id, newName: newName);
    });
  }

  Future<void> _moveStage(
    List<CampanaEtapa> stages,
    int oldIndex,
    int newIndex,
  ) async {
    if (_isBusy) return;
    final ordered = stages.map((s) => s.id).toList(growable: true);
    if (newIndex < 0 || newIndex >= ordered.length || oldIndex == newIndex) {
      return;
    }
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    await _runAction(() async {
      await ref
          .read(campanaEtapasRepositoryProvider)
          .reorderStages(
            campaignId: widget.campaignId,
            orderedStageIds: ordered,
          );
    });
  }

  Future<void> _deleteStage(CampanaEtapa stage, int linkedCount) async {
    if (_isBusy) return;
    if (stage.esSiembra == 1) {
      setState(() {
        _errorMessage = 'No puedes eliminar la etapa de Siembra / Inoc.';
      });
      return;
    }
    if (linkedCount > 0) {
      setState(() {
        _errorMessage =
            'No puedes eliminar "${stage.nombre}" porque tiene $linkedCount '
            '${linkedCount == 1 ? 'aplicación registrada' : 'aplicaciones registradas'}.';
      });
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Eliminar etapa'),
        content: Text('¿Seguro que deseas eliminar "${stage.nombre}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runAction(() async {
      await ref.read(campanaEtapasRepositoryProvider).deleteStage(stage.id);
    });
  }

  Future<void> _runAction(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() => _isBusy = false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _errorMessage = error is StateError
            ? error.message.toString()
            : (error is ArgumentError
                  ? error.message.toString()
                  : mapDatabaseErrorMessage(error));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final stagesAsync = ref.watch(
      campanaEtapasStreamProvider(widget.campaignId),
    );
    final isOpen = widget.isCampaignClosed != null
        ? !widget.isCampaignClosed!
        : (ref.watch(_campaignIsOpenProvider(widget.campaignId)).value ?? true);
    final apps =
        ref
            .watch(
              applicationsStreamProvider((
                campaignId: widget.campaignId,
                producerId: null,
                plotId: null,
                stageOrder: null,
                stageName: null,
              )),
            )
            .value ??
        const [];
    final seedCount =
        ref.watch(_seedTreatmentsCountProvider(widget.campaignId)).value?.length ??
        0;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 10, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Gestionar etapas',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: _isBusy
                        ? null
                        : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            Divider(height: 1, color: colorScheme.outlineVariant),
            Flexible(
              child: stagesAsync.when(
                loading: () => const SizedBox(
                  height: 200,
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Padding(
                  padding: const EdgeInsets.all(20),
                  child: EmptyStateView(
                    icon: Icons.error_outline,
                    title: 'Error al cargar etapas',
                    message: mapDatabaseErrorMessage(error),
                  ),
                ),
                data: (stages) {
                  if (stages.isEmpty) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) {
                        _ensureDefaultsIfNeeded(stages);
                      }
                    });
                    return const SizedBox(
                      height: 180,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }

                  final appCounts = <String, int>{};
                  for (final app in apps) {
                    final key = _norm(app.stageName);
                    appCounts[key] = (appCounts[key] ?? 0) + 1;
                  }

                  return ReorderableListView.builder(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    itemCount: stages.length,
                    onReorderItem: (oldIndex, newIndex) {
                      if (!isOpen || _isBusy) return;
                      _moveStage(stages, oldIndex, newIndex);
                    },
                    itemBuilder: (context, index) {
                      final stage = stages[index];
                      final isSeed = stage.esSiembra == 1;
                      final count = isSeed
                          ? seedCount
                          : (appCounts[_norm(stage.nombre)] ?? 0);
                      final countLabel = isSeed
                          ? '$count ${count == 1 ? 'tratamiento' : 'tratamientos'}'
                          : '$count ${count == 1 ? 'aplicación' : 'aplicaciones'}';
                      final canDelete =
                          isOpen &&
                          !_isBusy &&
                          !isSeed &&
                          stages.length > 1 &&
                          count == 0;

                      return Padding(
                        key: ValueKey<String>(stage.id),
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Card(
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: isOpen && !_isBusy
                                ? () => _renameStage(stage)
                                : null,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                              child: Row(
                                children: [
                                  ReorderableDragStartListener(
                                    index: index,
                                    enabled: isOpen && !_isBusy,
                                    child: const SizedBox(
                                      width: 36,
                                      height: 48,
                                      child: Icon(Icons.drag_indicator),
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              '${stage.orden}. ${stage.nombre}',
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                            if (isSeed)
                                              StatusBadge(
                                                label: 'Siembra',
                                                backgroundColor:
                                                    semantic.neutralBg,
                                                foregroundColor:
                                                    semantic.neutralFg,
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          isOpen
                                              ? '$countLabel · Toca para renombrar'
                                              : countLabel,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Subir ${stage.nombre}',
                                    constraints: const BoxConstraints(
                                      minWidth: 40,
                                      minHeight: 48,
                                    ),
                                    onPressed: isOpen && !_isBusy && index > 0
                                        ? () => _moveStage(
                                            stages,
                                            index,
                                            index - 1,
                                          )
                                        : null,
                                    icon: const Icon(
                                      Icons.arrow_upward,
                                      size: 20,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Bajar ${stage.nombre}',
                                    constraints: const BoxConstraints(
                                      minWidth: 40,
                                      minHeight: 48,
                                    ),
                                    onPressed:
                                        isOpen &&
                                            !_isBusy &&
                                            index < stages.length - 1
                                        ? () => _moveStage(
                                            stages,
                                            index,
                                            index + 1,
                                          )
                                        : null,
                                    icon: const Icon(
                                      Icons.arrow_downward,
                                      size: 20,
                                    ),
                                  ),
                                  if (!isSeed)
                                    IconButton(
                                      tooltip: 'Eliminar ${stage.nombre}',
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 48,
                                      ),
                                      onPressed: canDelete
                                          ? () => _deleteStage(stage, count)
                                          : null,
                                      icon: Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                        color: canDelete
                                            ? colorScheme.error
                                            : colorScheme.outline,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: isOpen && !_isBusy ? _createStage : null,
                icon: const Icon(Icons.add),
                label: const Text('Nueva etapa'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StageNameDialog extends StatefulWidget {
  const _StageNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.initialValue,
  });

  final String title;
  final String confirmLabel;
  final String initialValue;

  @override
  State<_StageNameDialog> createState() => _StageNameDialogState();
}

class _StageNameDialogState extends State<_StageNameDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          maxLength: CampanaEtapasRepository.maxNameLength,
          decoration: const InputDecoration(
            labelText: 'Nombre de etapa *',
            hintText: 'Ej. 4.º Fung., Insecticida',
          ),
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) {
              return 'Ingresa el nombre de la etapa.';
            }
            if (trimmed.length > CampanaEtapasRepository.maxNameLength) {
              return 'Máximo ${CampanaEtapasRepository.maxNameLength} caracteres.';
            }
            return null;
          },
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
              Navigator.of(context).pop(_controller.text.trim());
            }
          },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
