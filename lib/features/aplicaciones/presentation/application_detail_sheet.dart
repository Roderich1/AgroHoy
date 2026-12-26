import 'package:drift/drift.dart' show Variable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/status_badge.dart';
import '../data/aplicaciones_repository.dart';
import 'application_item_editor_sheet.dart';
import 'application_providers.dart';
import 'clone_application_sheet.dart';

typedef _AppCampaignMeta = ({String campaignId, bool isOpen});

final _applicationMetaProvider = StreamProvider.autoDispose
    .family<_AppCampaignMeta?, String>((ref, applicationId) {
      final db = ref.watch(appDatabaseProvider);
      return db
          .customSelect(
            '''
SELECT a.campana_id, c.estado
FROM aplicaciones a
INNER JOIN campanas c ON c.id = a.campana_id
WHERE a.id = ?
LIMIT 1
''',
            variables: [Variable.withString(applicationId)],
            readsFrom: {db.aplicaciones, db.campanas},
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

/// Opens a modal bottom sheet watching the reactive detail of [applicationId].
Future<void> showApplicationDetail(
  BuildContext context,
  String applicationId,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ApplicationDetailSheet(applicationId: applicationId),
  );
}

/// Modal bottom sheet displaying application summary, agronomic items with
/// expandable lot-level provenance, lot reassignment, item reversal, and clone.
class ApplicationDetailSheet extends ConsumerStatefulWidget {
  const ApplicationDetailSheet({super.key, required this.applicationId});

  final String applicationId;

  @override
  ConsumerState<ApplicationDetailSheet> createState() =>
      _ApplicationDetailSheetState();
}

class _ApplicationDetailSheetState
    extends ConsumerState<ApplicationDetailSheet> {
  bool _isBusy = false;
  String? _actionErrorMessage;

  Future<void> _editHeader(ApplicationDetail detail, String campaignId) async {
    if (_isBusy) {
      return;
    }
    final hasActiveDoseItems = detail.items.any(
      (item) =>
          item.state == 'ACTIVO' &&
          item.mode == ApplicationCalculationModes.dosisHa &&
          item.dose != null,
    );
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditApplicationHeaderSheet(
        campaignId: campaignId,
        summary: detail.summary,
        hasActiveDoseItems: hasActiveDoseItems,
      ),
    );
    if (!mounted || updated != true) {
      return;
    }
    setState(() => _actionErrorMessage = null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Cabecera actualizada correctamente.')),
      );
  }

  Future<void> _addItem(ApplicationDetail detail, String campaignId) async {
    if (_isBusy) {
      return;
    }
    final draft = await showApplicationItemEditorSheet(
      context,
      campaignId: campaignId,
      plotId: detail.summary.plotId,
      areaScale2: detail.summary.area,
    );
    if (!mounted || draft == null) {
      return;
    }
    setState(() {
      _isBusy = true;
      _actionErrorMessage = null;
    });
    try {
      await ref
          .read(appRepositoryProvider)
          .addItem(detail.summary.id, draft);
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Insumo agregado correctamente.')),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = _mapDetailActionError(error);
      setState(() {
        _isBusy = false;
        _actionErrorMessage = message;
      });
      showErrorSnackBar(context, message);
    }
  }

  Future<void> _editItem(
    ApplicationDetail detail,
    String campaignId,
    ApplicationItemDetail item,
  ) async {
    if (_isBusy) {
      return;
    }
    final draft = await showApplicationItemEditorSheet(
      context,
      campaignId: campaignId,
      plotId: detail.summary.plotId,
      areaScale2: detail.summary.area,
      existingItem: item,
      initialAllowCommonPrepaid: item.consumptions.any((c) => c.isPrepaid),
    );
    if (!mounted || draft == null) {
      return;
    }
    setState(() {
      _isBusy = true;
      _actionErrorMessage = null;
    });
    try {
      await ref.read(appRepositoryProvider).replaceItem(item.id, draft);
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Insumo actualizado correctamente.')),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = _mapDetailActionError(error);
      setState(() {
        _isBusy = false;
        _actionErrorMessage = message;
      });
      showErrorSnackBar(context, message);
    }
  }

  Future<void> _voidApplication(ApplicationDetail detail) async {
    if (_isBusy) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Anular aplicación completa'),
          content: Text(
            '¿Seguro que deseas anular "${detail.summary.stageOrder}. '
            '${detail.summary.stageName}" en ${detail.summary.plotName}?\n\n'
            'Se devolverá el stock de todos los insumos activos a sus lotes '
            'en bodega y el lote volverá a figurar como pendiente en Avance.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Anular aplicación'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _isBusy = true;
      _actionErrorMessage = null;
    });
    try {
      await ref
          .read(appRepositoryProvider)
          .voidApplication(detail.summary.id);
      triggerWarningHaptic();
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Aplicación anulada. Stock devuelto a bodega.'),
          ),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = _mapDetailActionError(error);
      setState(() {
        _isBusy = false;
        _actionErrorMessage = message;
      });
      showErrorSnackBar(context, message);
    }
  }

  Future<void> _openClone(ApplicationDetail detail) async {
    if (_isBusy) {
      return;
    }
    final clonedIds = await showCloneApplicationSheet(context, detail: detail);
    if (!mounted || clonedIds == null || clonedIds.isEmpty) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Receta clonada a ${clonedIds.length} '
            '${clonedIds.length == 1 ? 'lote' : 'lotes'}.',
          ),
        ),
      );
  }

  Future<void> _reassignConsumption({
    required ApplicationDetail detail,
    required ApplicationItemDetail item,
    required ApplicationConsumption consumption,
  }) async {
    if (_isBusy) {
      return;
    }
    final reassigned = await showDialog<bool>(
      context: context,
      builder: (_) => _ReassignConsumptionDialog(
        plotId: detail.summary.plotId,
        item: item,
        consumption: consumption,
      ),
    );
    if (!mounted || reassigned != true) {
      return;
    }
    setState(() => _actionErrorMessage = null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Lote reasignado correctamente.')),
      );
  }

  Future<void> _reverseItem(ApplicationItemDetail item) async {
    if (_isBusy) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Confirmar anulación'),
          content: Text(
            '¿Seguro que deseas anular "${item.productName}" '
            '(${_formatQty(item.quantity)} ${item.unit})?\n\n'
            'Se devolverá el stock consumido a sus lotes en bodega y el ítem '
            'quedará visible como ANULADO, excluido del costo total.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Anular ítem'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _isBusy = true;
      _actionErrorMessage = null;
    });

    try {
      await ref.read(appRepositoryProvider).reverseItem(item.id);
      if (!mounted) {
        return;
      }
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Ítem anulado. Stock devuelto a bodega.'),
          ),
        );
    } catch (error) {
      if (!mounted) {
        return;
      }
      final message = _mapDetailActionError(error);
      setState(() {
        _isBusy = false;
        _actionErrorMessage = message;
      });
      showErrorSnackBar(context, message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(
      applicationDetailProvider(widget.applicationId),
    );
    final meta = ref
        .watch(_applicationMetaProvider(widget.applicationId))
        .asData
        ?.value;
    final canMutate = meta?.isOpen == true;
    final campaignId = meta?.campaignId;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: detailAsync.when(
          loading: () => const SizedBox(
            height: 240,
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (error, _) => Padding(
            padding: const EdgeInsets.all(20),
            child: EmptyStateView(
              icon: Icons.error_outline,
              title: 'Error al cargar aplicación',
              message: mapDatabaseErrorMessage(error),
              action: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cerrar'),
              ),
            ),
          ),
          data: (detail) {
            if (detail == null) {
              return Padding(
                padding: const EdgeInsets.all(20),
                child: EmptyStateView(
                  icon: Icons.eco_outlined,
                  title: 'Aplicación no encontrada',
                  message:
                      'El registro ya no está disponible en la base local.',
                  action: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cerrar'),
                  ),
                ),
              );
            }

            final summary = detail.summary;
            final activeItems = detail.items
                .where((item) => item.state == 'ACTIVO')
                .toList(growable: false);
            final annulledItems = detail.items
                .where((item) => item.state != 'ACTIVO')
                .toList(growable: false);
            final hasActiveItems = activeItems.isNotEmpty;

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 12, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${summary.stageOrder}. ${summary.stageName}',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${summary.producerName} • ${summary.plotName} • ${summary.date}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (canMutate && campaignId != null)
                        IconButton(
                          tooltip: 'Editar cabecera',
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _editHeader(detail, campaignId),
                          icon: const Icon(Icons.edit_outlined),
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
                Divider(height: 1, color: colorScheme.outlineVariant),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                      if (_actionErrorMessage != null) ...[
                        _DetailErrorBanner(
                          message: _actionErrorMessage!,
                          onDismiss: () =>
                              setState(() => _actionErrorMessage = null),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: (canMutate && campaignId != null && !_isBusy)
                              ? () => _editHeader(detail, campaignId)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    StatusBadge(
                                      label:
                                          '${ScaledDecimal.formatHectares(summary.area)} ha',
                                      backgroundColor:
                                          colorScheme.tertiaryContainer,
                                      foregroundColor:
                                          colorScheme.onTertiaryContainer,
                                    ),
                                    StatusBadge(
                                      label:
                                          '${summary.activeItemCount} ${summary.activeItemCount == 1 ? 'producto activo' : 'productos activos'}',
                                      backgroundColor:
                                          colorScheme.secondaryContainer,
                                      foregroundColor:
                                          colorScheme.onSecondaryContainer,
                                    ),
                                    if (!hasActiveItems)
                                      StatusBadge(
                                        icon: Icons.cancel_outlined,
                                        label: 'Anulada',
                                        backgroundColor:
                                            colorScheme.errorContainer,
                                        foregroundColor:
                                            colorScheme.onErrorContainer,
                                      ),
                                    if (hasActiveItems &&
                                        summary.pendingItemCount > 0)
                                      StatusBadge(
                                        icon: Icons.warning_amber_rounded,
                                        label:
                                            '${summary.pendingItemCount} pendiente(s) de factura',
                                        backgroundColor:
                                            colorScheme.errorContainer,
                                        foregroundColor:
                                            colorScheme.onErrorContainer,
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Wrap(
                                  spacing: 18,
                                  runSpacing: 8,
                                  children: [
                                    _MetricBlock(
                                      label: 'Costo bruto',
                                      value:
                                          'Bs ${_formatMoney(summary.grossCents)}',
                                    ),
                                    if (summary.prepaidDiscountCents > 0)
                                      _MetricBlock(
                                        label: 'Prepagado',
                                        value:
                                            '- Bs ${_formatMoney(summary.prepaidDiscountCents)}',
                                      ),
                                    _MetricBlock(
                                      label: 'Neto a cobrar',
                                      value:
                                          'Bs ${_formatMoney(summary.netCents)}',
                                      highlight: true,
                                    ),
                                    _MetricBlock(
                                      label: 'Costo por ha',
                                      value:
                                          'Bs ${_formatMoney(summary.costPerHaCents)}/ha',
                                    ),
                                  ],
                                ),
                                if (summary.notes != null &&
                                    summary.notes!.trim().isNotEmpty) ...[
                                  const SizedBox(height: 10),
                                  Text(
                                    'Observaciones: ${summary.notes}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 12),
                                SizedBox(
                                  width: double.infinity,
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    alignment: WrapAlignment.end,
                                    children: [
                                      if (canMutate && hasActiveItems)
                                        OutlinedButton.icon(
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: colorScheme.error,
                                            minimumSize: const Size(48, 48),
                                          ),
                                          onPressed: _isBusy
                                              ? null
                                              : () => _voidApplication(detail),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                          ),
                                          label: const Text(
                                            'Anular aplicación',
                                          ),
                                        ),
                                      FilledButton.tonalIcon(
                                        style: FilledButton.styleFrom(
                                          minimumSize: const Size(48, 48),
                                        ),
                                        onPressed: (_isBusy || !hasActiveItems)
                                            ? null
                                            : () => _openClone(detail),
                                        icon: const Icon(
                                          Icons.copy_all_outlined,
                                        ),
                                        label: const Text('Clonar receta'),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      SectionHeader(
                        title: 'Productos aplicados (${activeItems.length})',
                      ),
                      const SizedBox(height: 8),
                      if (activeItems.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: colorScheme.outlineVariant,
                            ),
                          ),
                          child: Text(
                            'Aplicación anulada: no quedan insumos activos. Los movimientos previos permanecen en el historial.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        for (final item in activeItems) ...[
                          _AgronomicItemCard(
                            item: item,
                            canMutate: canMutate && campaignId != null,
                            isBusy: _isBusy,
                            onEdit: campaignId == null
                                ? null
                                : () => _editItem(detail, campaignId, item),
                            onReassign: (consumption) => _reassignConsumption(
                              detail: detail,
                              item: item,
                              consumption: consumption,
                            ),
                            onReverse: () => _reverseItem(item),
                          ),
                          const SizedBox(height: 10),
                        ],
                      if (canMutate && campaignId != null) ...[
                        const SizedBox(height: 4),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _addItem(detail, campaignId),
                          icon: const Icon(Icons.add),
                          label: const Text('Agregar insumo'),
                        ),
                      ],
                      if (annulledItems.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Card(
                          clipBehavior: Clip.antiAlias,
                          color: colorScheme.surfaceContainerLow,
                          child: ExpansionTile(
                            key: PageStorageKey<String>(
                              'annulled_history_${summary.id}',
                            ),
                            shape: const Border(),
                            collapsedShape: const Border(),
                            initiallyExpanded: false,
                            title: Text(
                              'Historial de cambios / anulados (${annulledItems.length})',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            childrenPadding: const EdgeInsets.fromLTRB(
                              12,
                              0,
                              12,
                              12,
                            ),
                            children: [
                              for (var i = 0; i < annulledItems.length; i++) ...[
                                if (i > 0) const SizedBox(height: 8),
                                _AgronomicItemCard(
                                  item: annulledItems[i],
                                  canMutate: false,
                                  isBusy: true,
                                  onEdit: null,
                                  onReassign: (_) {},
                                  onReverse: () {},
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AgronomicItemCard extends StatelessWidget {
  const _AgronomicItemCard({
    required this.item,
    required this.canMutate,
    required this.isBusy,
    required this.onEdit,
    required this.onReassign,
    required this.onReverse,
  });

  final ApplicationItemDetail item;
  final bool canMutate;
  final bool isBusy;
  final VoidCallback? onEdit;
  final ValueChanged<ApplicationConsumption> onReassign;
  final VoidCallback onReverse;

  bool get _isAnnulled => item.state == 'ANULADO';

  String _modeSummary() {
    if (item.mode == ApplicationCalculationModes.dosisHa && item.dose != null) {
      return 'Dosis: ${_formatDose(item.dose!)} ${item.unit}/ha';
    }
    return 'Cantidad fija';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final qtyLabel = '${_formatQty(item.quantity)} ${item.unit}';

    if (_isAnnulled) {
      return Card(
        color: colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.productName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.lineThrough,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    StatusBadge(
                      label: 'ANULADO',
                      icon: Icons.cancel_outlined,
                      backgroundColor: colorScheme.errorContainer,
                      foregroundColor: colorScheme.onErrorContainer,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    '$qtyLabel • ${_modeSummary()}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    'Excluido del costo (Bs 0.00)',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: (canMutate && !isBusy) ? onEdit : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          item.productName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        StatusBadge(
                          label: qtyLabel,
                          backgroundColor: colorScheme.secondaryContainer,
                          foregroundColor: colorScheme.onSecondaryContainer,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      Text(
                        _modeSummary(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Text('Bruto: Bs ${_formatMoney(item.grossCents)}'),
                      Text(
                        'Neto: Bs ${_formatMoney(item.netCents)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  if (item.pendingQuantity > 0) ...[
                    const SizedBox(height: 6),
                    StatusBadge(
                      icon: Icons.warning_amber_rounded,
                      label:
                          'Pendiente factura: ${_formatQty(item.pendingQuantity)} ${item.unit}',
                      backgroundColor: colorScheme.errorContainer,
                      foregroundColor: colorScheme.onErrorContainer,
                    ),
                  ],
                  if (item.notes != null && item.notes!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Obs: ${item.notes}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          ExpansionTile(
            key: PageStorageKey<String>('agronomic_item_${item.id}'),
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            title: Text(
              'Desglose de lotes (${item.consumptions.length})',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            children: [
              if (item.consumptions.isEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Sin lotes asignados aún (consumo pendiente de factura).',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (var i = 0; i < item.consumptions.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _ConsumptionTile(
                    consumption: item.consumptions[i],
                    unit: item.unit,
                    isBusy: isBusy || !canMutate,
                    onReassign: () => onReassign(item.consumptions[i]),
                  ),
                ],
            ],
          ),
          if (canMutate) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: isBusy ? null : onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Editar'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colorScheme.error,
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: isBusy ? null : onReverse,
                    icon: const Icon(Icons.undo, size: 18),
                    label: const Text('Anular ítem'),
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

class _EditApplicationHeaderSheet extends ConsumerStatefulWidget {
  const _EditApplicationHeaderSheet({
    required this.campaignId,
    required this.summary,
    required this.hasActiveDoseItems,
  });

  final String campaignId;
  final ApplicationSummary summary;
  final bool hasActiveDoseItems;

  @override
  ConsumerState<_EditApplicationHeaderSheet> createState() =>
      _EditApplicationHeaderSheetState();
}

class _EditApplicationHeaderSheetState
    extends ConsumerState<_EditApplicationHeaderSheet> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _dateController;
  late final TextEditingController _areaController;
  late final TextEditingController _notesController;

  String? _selectedStageKey;
  late int _stageOrder;
  late String _stageName;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _stageOrder = widget.summary.stageOrder;
    _stageName = widget.summary.stageName;
    _dateController = TextEditingController(text: widget.summary.date);
    _areaController = TextEditingController(
      text: ScaledDecimal.formatHectares(widget.summary.area),
    );
    _notesController = TextEditingController(text: widget.summary.notes ?? '');
    _areaController.addListener(_onAreaChanged);
  }

  void _onAreaChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _areaController.removeListener(_onAreaChanged);
    _dateController.dispose();
    _areaController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  int? _parsedAreaScale2() {
    final trimmed = _areaController.text.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final parsed = ScaledDecimal.parse(trimmed, scale: ScaledDecimal.areaScale);
      return parsed > 0 && parsed <= ScaledDecimal.maxAreaScale2 ? parsed : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final nextArea = _parsedAreaScale2();
    if (nextArea == null) {
      setState(() => _errorMessage = 'Ingresa una superficie válida mayor a 0.');
      return;
    }
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(appRepositoryProvider)
          .updateApplicationHeader(
            widget.summary.id,
            stageName: _stageName,
            stageOrder: _stageOrder,
            date: _dateController.text.trim(),
            areaScale2: nextArea,
            notes: _notesController.text.trim(),
            clearNotes: _notesController.text.trim().isEmpty,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _errorMessage = _mapDetailActionError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final stages =
        ref.watch(campanaEtapasStreamProvider(widget.campaignId)).value ??
        const <CampanaEtapa>[];
    final options = <({String key, int order, String name})>[
      for (final s in stages.where((s) => s.esSiembra == 0))
        (key: 'id:${s.id}', order: s.orden, name: s.nombre),
    ];
    final currentMatches = options.where(
      (o) => o.name.trim().toLowerCase() == _stageName.trim().toLowerCase(),
    );
    if (currentMatches.isEmpty) {
      options.insert(
        0,
        (key: 'cur:$_stageOrder:$_stageName', order: _stageOrder, name: _stageName),
      );
    }
    final effectiveKey =
        _selectedStageKey != null &&
            options.any((o) => o.key == _selectedStageKey)
        ? _selectedStageKey!
        : (currentMatches.isNotEmpty
              ? currentMatches.first.key
              : options.first.key);

    final parsedArea = _parsedAreaScale2();
    final areaChanged = parsedArea != null && parsedArea != widget.summary.area;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Editar cabecera',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cerrar',
                      onPressed: _isSaving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_errorMessage != null) ...[
                  _DetailErrorBanner(message: _errorMessage!),
                  const SizedBox(height: 12),
                ],
                DropdownButtonFormField<String>(
                  key: ValueKey<String>(effectiveKey),
                  initialValue: effectiveKey,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Etapa *'),
                  items: options
                      .map(
                        (o) => DropdownMenuItem<String>(
                          value: o.key,
                          child: Text('${o.order}. ${o.name}'),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: _isSaving
                      ? null
                      : (key) {
                          if (key == null) return;
                          final picked = options.firstWhere(
                            (o) => o.key == key,
                          );
                          setState(() {
                            _selectedStageKey = picked.key;
                            _stageOrder = picked.order;
                            _stageName = picked.name;
                          });
                        },
                ),
                const SizedBox(height: 12),
                FieldDateChips(
                  controller: _dateController,
                  label: 'Fecha *',
                  enabled: !_isSaving,
                  validator: (value) {
                    try {
                      normalizeCanonicalApplicationIsoDate(value ?? '');
                      return null;
                    } catch (_) {
                      return 'Fecha inválida (usa AAAA-MM-DD).';
                    }
                  },
                ),
                const SizedBox(height: 12),
                FieldDecimalInput(
                  controller: _areaController,
                  decoration: const InputDecoration(
                    labelText: 'Hectáreas aplicadas *',
                  ),
                  enabled: !_isSaving,
                  validator: (value) {
                    final parsed = _parsedAreaScale2();
                    if (parsed == null) {
                      return 'Ingresa hectáreas mayores a 0.';
                    }
                    return null;
                  },
                ),
                if (areaChanged && widget.hasActiveDoseItems) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colorScheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Se recalcularán automáticamente los insumos en modo Dosis/ha. '
                      'Los ítems de Cantidad fija se conservan intactos.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onTertiaryContainer,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesController,
                  enabled: !_isSaving,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Observaciones (opcional)',
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSaving
                            ? null
                            : () => Navigator.of(context).pop(false),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: _isSaving ? null : _save,
                        child: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Guardar'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConsumptionTile extends StatelessWidget {
  const _ConsumptionTile({
    required this.consumption,
    required this.unit,
    required this.isBusy,
    required this.onReassign,
  });

  final ApplicationConsumption consumption;
  final String unit;
  final bool isBusy;
  final VoidCallback onReassign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final qtyText = _formatQty(consumption.quantity);
    final unitCostText = _formatUnitCost(consumption.unitCost);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                consumption.originLabel,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (consumption.isPrepaid)
                StatusBadge(
                  label: 'Prepagado',
                  backgroundColor: colorScheme.primaryContainer,
                  foregroundColor: colorScheme.onPrimaryContainer,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '$qtyText $unit × Bs $unitCostText/$unit',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              Text('Bruto: Bs ${_formatMoney(consumption.grossCents)}'),
              Text(
                'Neto: Bs ${_formatMoney(consumption.netCents)}',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: consumption.isPrepaid ? colorScheme.primary : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: isBusy ? null : onReassign,
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Reasignar lote'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReassignConsumptionDialog extends ConsumerStatefulWidget {
  const _ReassignConsumptionDialog({
    required this.plotId,
    required this.item,
    required this.consumption,
  });

  final String plotId;
  final ApplicationItemDetail item;
  final ApplicationConsumption consumption;

  @override
  ConsumerState<_ReassignConsumptionDialog> createState() =>
      _ReassignConsumptionDialogState();
}

class _ReassignConsumptionDialogState
    extends ConsumerState<_ReassignConsumptionDialog> {
  bool _allowCommonPrepaid = false;
  late Future<List<ApplicationLotOption>> _lotsFuture;
  String? _selectedLotId;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _reloadLots();
  }

  void _reloadLots() {
    _lotsFuture = ref
        .read(appRepositoryProvider)
        .eligibleLots(
          plotId: widget.plotId,
          productId: widget.item.productId,
          quantity: widget.consumption.quantity,
          allowCommonPrepaid: _allowCommonPrepaid,
          excludeLotId: widget.consumption.lotId,
        );
  }

  Future<void> _confirmAndSave(List<ApplicationLotOption> lots) async {
    final targetId = _selectedLotId;
    if (targetId == null) {
      setState(() {
        _errorMessage = 'Selecciona un lote destino.';
      });
      return;
    }
    ApplicationLotOption? selectedOption;
    for (final option in lots) {
      if (option.lotId == targetId) {
        selectedOption = option;
        break;
      }
    }
    if (selectedOption == null) {
      setState(() {
        _errorMessage = 'El lote seleccionado ya no está disponible.';
      });
      return;
    }

    final target = selectedOption;
    final qtyLabel =
        '${_formatQty(widget.consumption.quantity)} ${widget.item.unit}';
    final oldPrice = _formatUnitCost(widget.consumption.unitCost);
    final newPrice = _formatUnitCost(target.unitCost);
    final prepaidNote = target.isPrepaid
        ? '\n\nEl lote destino es prepagado (aportará Bs 0.00 al neto a cobrar).'
        : '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirmar reasignación'),
        content: Text(
          '¿Confirmas reasignar $qtyLabel de "${widget.consumption.originLabel}" '
          '(Bs $oldPrice/${widget.item.unit}) al lote "${target.originLabel}" '
          '(Bs $newPrice/${widget.item.unit})?$prepaidNote',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(appRepositoryProvider)
          .reassignConsumption(
            consumptionId: widget.consumption.id,
            targetLotId: target.lotId,
            allowCommonPrepaid: _allowCommonPrepaid,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _errorMessage = _mapDetailActionError(error);
        _reloadLots();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final qtyText =
        '${_formatQty(widget.consumption.quantity)} ${widget.item.unit}';
    final unitCostText = _formatUnitCost(widget.consumption.unitCost);

    return AlertDialog(
      title: const Text('Reasignar lote'),
      content: SizedBox(
        width: double.maxFinite,
        child: FutureBuilder<List<ApplicationLotOption>>(
          future: _lotsFuture,
          builder: (context, snapshot) {
            final lots = snapshot.data ?? const <ApplicationLotOption>[];
            final hasSelectedInLots =
                _selectedLotId != null &&
                lots.any((lot) => lot.lotId == _selectedLotId);

            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${widget.item.productName} • $qtyText',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Actual: ${widget.consumption.originLabel} '
                    '(Bs $unitCostText/${widget.item.unit})',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Incluir prepagado común'),
                    subtitle: const Text(
                      'Muestra lotes prepagados sin propietario asignado',
                    ),
                    value: _allowCommonPrepaid,
                    onChanged: _isSaving
                        ? null
                        : (value) {
                            setState(() {
                              _allowCommonPrepaid = value;
                              _selectedLotId = null;
                              _errorMessage = null;
                              _reloadLots();
                            });
                          },
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: 8),
                    _DetailErrorBanner(message: _errorMessage!),
                  ],
                  const SizedBox(height: 8),
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (snapshot.hasError)
                    _DetailErrorBanner(
                      message: _mapDetailActionError(snapshot.error!),
                    )
                  else if (lots.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'No hay otros lotes elegibles con al menos $qtyText disponibles.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else ...[
                    Text(
                      'Lotes elegibles (${lots.length})',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final option in lots) ...[
                      _EligibleLotOptionTile(
                        option: option,
                        unit: widget.item.unit,
                        selected:
                            hasSelectedInLots && _selectedLotId == option.lotId,
                        enabled: !_isSaving,
                        onTap: () {
                          setState(() {
                            _selectedLotId = option.lotId;
                            _errorMessage = null;
                          });
                        },
                      ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FutureBuilder<List<ApplicationLotOption>>(
          future: _lotsFuture,
          builder: (context, snapshot) {
            final lots = snapshot.data ?? const <ApplicationLotOption>[];
            final canSubmit =
                !_isSaving &&
                _selectedLotId != null &&
                lots.any((lot) => lot.lotId == _selectedLotId);
            return FilledButton(
              onPressed: canSubmit ? () => _confirmAndSave(lots) : null,
              child: _isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Reasignar'),
            );
          },
        ),
      ],
    );
  }
}

class _EligibleLotOptionTile extends StatelessWidget {
  const _EligibleLotOptionTile({
    required this.option,
    required this.unit,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final ApplicationLotOption option;
  final String unit;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primaryContainer.withValues(alpha: 0.35)
              : colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colorScheme.primary : colorScheme.outlineVariant,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: selected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    option.originLabel,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 10,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Disponible: ${_formatQty(option.quantity)} $unit',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        'P.U.: Bs ${_formatUnitCost(option.unitCost)}/$unit',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (option.isPrepaid)
                        StatusBadge(
                          label: 'Prepagado',
                          backgroundColor: colorScheme.primaryContainer,
                          foregroundColor: colorScheme.onPrimaryContainer,
                        ),
                    ],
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

class _MetricBlock extends StatelessWidget {
  const _MetricBlock({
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
            fontWeight: highlight ? FontWeight.w700 : FontWeight.w600,
            color: highlight ? theme.colorScheme.primary : null,
          ),
        ),
      ],
    );
  }
}

class _DetailErrorBanner extends StatelessWidget {
  const _DetailErrorBanner({required this.message, this.onDismiss});

  final String message;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline,
            color: colorScheme.onErrorContainer,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: colorScheme.onErrorContainer),
            ),
          ),
          if (onDismiss != null)
            IconButton(
              tooltip: 'Cerrar aviso',
              onPressed: onDismiss,
              icon: Icon(
                Icons.close,
                size: 18,
                color: colorScheme.onErrorContainer,
              ),
            ),
        ],
      ),
    );
  }
}

String _mapDetailActionError(Object error) {
  if (error is InsufficientStockException) {
    return 'Stock insuficiente en el lote seleccionado: '
        'faltan ${_formatQty(error.missingQuantity)}.';
  }
  if (error is StockAllocationValidationException) {
    final msg = error.message;
    if (msg.contains('common prepaid stock')) {
      return 'El lote seleccionado es prepagado común; activa "Incluir prepagado común".';
    }
    if (msg.contains('private prepaid stock')) {
      return 'Ese lote prepagado pertenece a otro productor.';
    }
    if (msg.contains('reversed item')) {
      return 'No se puede reasignar un ítem ya anulado.';
    }
    if (msg.contains('Concurrent stock update')) {
      return 'El saldo del lote cambió concurrentemente. Intenta nuevamente.';
    }
    return 'Validación de inventario: $msg';
  }
  return mapDatabaseErrorMessage(error);
}

String _formatMoney(int centsScale2) {
  return ScaledDecimal.format(centsScale2, scale: ScaledDecimal.centsScale);
}

String _formatQty(int quantityScale4) {
  return ScaledDecimal.format(
    quantityScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );
}

String _formatDose(int doseScale6) {
  return ScaledDecimal.format(
    doseScale6,
    scale: ScaledDecimal.doseScale,
    trimTrailingZeros: true,
  );
}

String _formatUnitCost(int priceScale4) {
  final trimmed = ScaledDecimal.format(
    priceScale4,
    scale: ScaledDecimal.priceScale,
    trimTrailingZeros: true,
  );
  final dotIndex = trimmed.indexOf('.');
  if (dotIndex < 0) {
    return '$trimmed.00';
  }
  final decimals = trimmed.length - dotIndex - 1;
  return decimals == 1 ? '${trimmed}0' : trimmed;
}
