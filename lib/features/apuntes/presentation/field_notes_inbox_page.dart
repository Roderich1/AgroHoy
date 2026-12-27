import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/campaign_app_bar_title.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/soft_icon_box.dart';
import '../../../core/widgets/status_badge.dart';
import '../../aplicaciones/presentation/application_form_sheet.dart';
import '../../caja_comun/presentation/cash_movement_form_sheet.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/presentation/purchase_form_sheet.dart';
import '../../costos_operativos/presentation/operating_cost_form_sheet.dart';
import '../../inventario/presentation/bodega_providers.dart'
    show formatKardexTimestamp;
import '../../ocr/data/scan_queue_repository.dart';
import '../../ocr/presentation/quick_expense_scan_flow.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../../ocr/presentation/scan_runtime.dart';
import '../data/field_notes_repository.dart';
import '../data/voice_note_queue_store.dart';
import 'field_notes_providers.dart';
import 'quick_note_sheet.dart';
import 'voice_note_runtime.dart';

/// Opens the pending quick field notes inbox as a modal bottom sheet.
Future<void> showFieldNotesInboxSheet(
  BuildContext context, {
  required String campaignId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.85,
      child: FieldNotesInboxPage(initialCampaignId: campaignId),
    ),
  );
}

/// Full page listing pending quick field notes with direct atomic conversions
/// to purchase notes, operating costs, or common cash movements.
class FieldNotesInboxPage extends ConsumerStatefulWidget {
  const FieldNotesInboxPage({super.key, this.initialCampaignId});

  final String? initialCampaignId;

  @override
  ConsumerState<FieldNotesInboxPage> createState() =>
      _FieldNotesInboxPageState();
}

class _FieldNotesInboxPageState extends ConsumerState<FieldNotesInboxPage> {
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
  void didUpdateWidget(covariant FieldNotesInboxPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialCampaignId != null &&
        widget.initialCampaignId != oldWidget.initialCampaignId) {
      _scheduleSyncInitialCampaign(widget.initialCampaignId);
    }
  }

  FieldNotePrefill _prefillFor(ApunteCampo note, String destinationType) {
    final repo = ref.read(fieldNotesRepositoryProvider);
    return FieldNotePrefill(
      noteId: note.id,
      date: note.fecha,
      note: note.nota,
      estimatedAmountCents: note.montoEstimadoBs,
      photoPath: note.fotoUrl,
      confirm: (save) => repo.convertNote(
        noteId: note.id,
        destinationType: destinationType,
        saveDestination: save,
      ),
    );
  }

  Future<void> _convertToPurchase(Campana campaign, ApunteCampo note) async {
    await showPurchaseFormSheet(
      context,
      campaign: campaign,
      fieldNotePrefill: _prefillFor(note, FieldNoteDestinations.compra),
    );
  }

  Future<void> _convertToOperatingCost(
    Campana campaign,
    ApunteCampo note,
  ) async {
    await showOperatingCostFormSheet(
      context,
      campaignId: campaign.id,
      fieldNotePrefill: _prefillFor(
        note,
        FieldNoteDestinations.costoOperativo,
      ),
    );
  }

  Future<void> _convertToCash(Campana campaign, ApunteCampo note) async {
    await showCashMovementFormSheet(
      context,
      campaignId: campaign.id,
      fieldNotePrefill: _prefillFor(note, FieldNoteDestinations.caja),
    );
  }

  Future<void> _convertToApplication(Campana campaign, ApunteCampo note) async {
    final repo = ref.read(fieldNotesRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final createdId = await showApplicationForm(
      context,
      campaign.id,
      initialDate: note.fecha,
      initialNotes: note.nota,
    );
    if (createdId == null || !mounted) {
      return;
    }
    try {
      await repo.discardNote(note.id);
      triggerWarningHaptic();
      if (messenger != null && messenger.mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: const Text('Fumigada registrada y apunte archivado.'),
              action: SnackBarAction(
                label: 'Deshacer',
                onPressed: () =>
                    _restore(note, repo: repo, messenger: messenger),
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _scanNotePhoto(Campana campaign, ApunteCampo note) async {
    final path = note.fotoUrl?.trim();
    if (path == null || path.isEmpty) {
      return;
    }
    final file = File(path);
    if (!file.existsSync()) {
      showErrorSnackBar(
        context,
        'La foto del apunte no está disponible en este teléfono.',
      );
      return;
    }
    final kind = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '¿Qué tipo de comprobante es?',
                style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.of(sheetContext).pop('purchase'),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Nota de compra'),
              ),
              const SizedBox(height: 10),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () =>
                    Navigator.of(sheetContext).pop('quick_expense'),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Gasto rápido'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || kind == null) {
      return;
    }
    try {
      final processed = await ref.read(scanPhotoFileProcessorProvider)(path);
      if (!mounted) return;
      await ref
          .read(scanQueueProvider)
          .enqueue(
            campaignId: campaign.id,
            kind: kind,
            pages: [ScanPageInput(processed.bytes, processed.sha256Hex)],
          );
      final worker = ref.read(scanRuntimeProvider);
      if (worker != null) {
        unawaited(worker.drain().catchError((Object _) {}));
      }
      if (!mounted) return;
      if (kind == 'purchase') {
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
      } else {
        await showQuickExpenseScanQueue(context, campaignId: campaign.id);
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _discard(ApunteCampo note) async {
    final repo = ref.read(fieldNotesRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await repo.discardNote(note.id);
      triggerWarningHaptic();
      if (messenger != null && messenger.mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 5),
              content: const Text('Apunte descartado.'),
              action: SnackBarAction(
                label: 'Deshacer',
                onPressed: () => _restore(note, repo: repo, messenger: messenger),
              ),
            ),
          );
      }
    } catch (error) {
      if (mounted) {
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _restore(
    ApunteCampo note, {
    required FieldNotesRepository repo,
    required ScaffoldMessengerState messenger,
  }) async {
    try {
      await repo.restoreNote(note.id);
      if (messenger.mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Apunte restaurado.')),
          );
      }
    } catch (error) {
      if (messenger.mounted) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(mapDatabaseErrorMessage(error))),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final campanas =
        ref.watch(campanasStreamProvider('')).value ?? const <Campana>[];
    final globalCampaignId = ref.watch(selectedCampaignIdProvider);
    final preferredId = _pendingInitialCampaignId ?? globalCampaignId;
    final campaign = resolveSelectedCampaign(campanas, preferredId);
    final isClosed = campaign?.estado == CampanaEstados.cerrada;

    return Scaffold(
      appBar: AppBar(
        title: CampaignAppBarTitle(
          title: 'Apuntes por ordenar',
          campaigns: campanas,
          selectedCampaign: campaign,
          onSelected: (id) {
            _pendingInitialCampaignId = null;
            ref.read(selectedCampaignIdProvider.notifier).select(id);
          },
        ),
      ),
      floatingActionButton: campaign == null || isClosed
          ? null
          : FloatingActionButton.extended(
              onPressed: () =>
                  showQuickNoteSheet(context, campaignId: campaign.id),
              icon: const Icon(Icons.add),
              label: const Text('Nuevo apunte'),
            ),
      body: campaign == null
          ? const EmptyStateView(
              icon: Icons.sticky_note_2_outlined,
              title: 'Sin campañas registradas',
              message: 'Crea una campaña para guardar apuntes rápidos.',
            )
          : _PendingNotesList(
              campaign: campaign,
              isClosed: isClosed,
              onPurchase: (note) => _convertToPurchase(campaign, note),
              onApplication: (note) => _convertToApplication(campaign, note),
              onOperatingCost: (note) => _convertToOperatingCost(campaign, note),
              onCash: (note) => _convertToCash(campaign, note),
              onScanPhoto: (note) => _scanNotePhoto(campaign, note),
              onDiscard: _discard,
            ),
    );
  }
}

class _PendingNotesList extends ConsumerWidget {
  const _PendingNotesList({
    required this.campaign,
    required this.isClosed,
    required this.onPurchase,
    required this.onApplication,
    required this.onOperatingCost,
    required this.onCash,
    required this.onScanPhoto,
    required this.onDiscard,
  });

  final Campana campaign;
  final bool isClosed;
  final ValueChanged<ApunteCampo> onPurchase;
  final ValueChanged<ApunteCampo> onApplication;
  final ValueChanged<ApunteCampo> onOperatingCost;
  final ValueChanged<ApunteCampo> onCash;
  final ValueChanged<ApunteCampo> onScanPhoto;
  final ValueChanged<ApunteCampo> onDiscard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notesAsync = ref.watch(pendingFieldNotesProvider(campaign.id));
    final voiceNotes = ref
        .watch(voiceNoteQueueProvider)
        .where((item) => item.campaignId == campaign.id)
        .toList(growable: false);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return notesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyStateView(
        icon: Icons.error_outline,
        title: 'Error al cargar apuntes',
        message: mapDatabaseErrorMessage(error),
      ),
      data: (notes) {
        if (notes.isEmpty && voiceNotes.isEmpty) {
          return const EmptyStateView(
            icon: Icons.check_circle_outline,
            title: 'Todo al día',
            message: 'No tienes apuntes pendientes por ordenar en esta campaña.',
          );
        }

        final headerOffset = voiceNotes.isEmpty ? 0 : 1;
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemCount: headerOffset + notes.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (context, index) {
            if (voiceNotes.isNotEmpty && index == 0) {
              return _VoiceNotesSection(
                campaign: campaign,
                items: voiceNotes,
              );
            }
            final note = notes[index - headerOffset];
            final amount = note.montoEstimadoBs;
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SoftIconBox(
                          icon: Icons.sticky_note_2_outlined,
                          color: semantic.warningFg,
                          size: 38,
                          iconSize: 19,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                note.nota,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    note.fecha,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  StatusBadge(
                                    label: 'Pendiente',
                                    backgroundColor: semantic.warningBg,
                                    foregroundColor: semantic.warningFg,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (amount != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            'Bs ${ScaledDecimal.format(amount, scale: 2)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (note.fotoUrl != null &&
                        note.fotoUrl!.trim().isNotEmpty) ...[
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          onTap: () => showPhotoViewerDialog(
                            context,
                            filePath: note.fotoUrl!,
                            title: 'Foto de apunte',
                          ),
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              Image.file(
                                File(note.fotoUrl!),
                                height: 110,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const Text(
                                  'Foto adjunta guardada en este teléfono.',
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(8),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.62),
                                    borderRadius: BorderRadius.circular(999),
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
                    if (!isClosed) ...[
                      Divider(height: 20, color: colorScheme.outlineVariant),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (note.fotoUrl != null &&
                              note.fotoUrl!.trim().isNotEmpty &&
                              File(note.fotoUrl!.trim()).existsSync())
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: () => onScanPhoto(note),
                              icon: const Icon(
                                Icons.document_scanner_outlined,
                                size: 18,
                              ),
                              label: const Text('Escanear foto'),
                            ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => onPurchase(note),
                            icon: const Icon(
                              Icons.receipt_long_outlined,
                              size: 18,
                            ),
                            label: const Text('→ Nota de Compra'),
                          ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => onApplication(note),
                            icon: const Icon(
                              Icons.agriculture_outlined,
                              size: 18,
                            ),
                            label: const Text('Fumigada'),
                          ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => onOperatingCost(note),
                            icon: const Icon(
                              Icons.calculate_outlined,
                              size: 18,
                            ),
                            label: const Text('→ Costo Operativo'),
                          ),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => onCash(note),
                            icon: const Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 18,
                            ),
                            label: const Text('→ Caja Común'),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => onDiscard(note),
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: const Text('Descartar'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _VoiceNotesSection extends ConsumerWidget {
  const _VoiceNotesSection({required this.campaign, required this.items});

  final Campana campaign;
  final List<QueuedVoiceNote> items;

  String _formatDuration(int ms) {
    final totalSec = (ms / 1000).round().clamp(1, 3600);
    final m = totalSec ~/ 60;
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _discardVoice(
    BuildContext context,
    WidgetRef ref,
    QueuedVoiceNote item,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('¿Descartar nota de voz?'),
        content: const Text('Se eliminará el audio local y su transcripción.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(voiceNoteQueueProvider.notifier).remove(item.id);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionHeader(title: 'Notas de voz'),
        const SizedBox(height: 8),
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Builder(
            builder: (context) {
              final item = items[i];
              final extraction = item.extraction;
              final (label, bg, fg) = switch (item.state) {
                QueuedVoiceNoteState.ready => (
                  'Lista para revisar',
                  semantic.successBg,
                  semantic.successFg,
                ),
                QueuedVoiceNoteState.processing => (
                  'Transcribiendo…',
                  colorScheme.primaryContainer,
                  colorScheme.onPrimaryContainer,
                ),
                QueuedVoiceNoteState.error => (
                  'Error de audio',
                  semantic.dangerBg,
                  semantic.dangerFg,
                ),
                _ => (
                  'Pendiente de señal',
                  semantic.warningBg,
                  semantic.warningFg,
                ),
              };
              final amountCents = extraction?.amountCentsBob;

              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SoftIconBox(
                            icon: Icons.mic_rounded,
                            color: fg,
                            size: 38,
                            iconSize: 19,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    StatusBadge(
                                      label: label,
                                      backgroundColor: bg,
                                      foregroundColor: fg,
                                    ),
                                    Text(
                                      '${_formatDuration(item.durationMs)} · ${formatKardexTimestamp(item.createdAtMicros)}',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                                if (extraction != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    extraction.summary.isNotEmpty
                                        ? extraction.summary
                                        : extraction.transcript,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${extraction.intentLabel}'
                                    '${amountCents != null ? ' · Bs ${ScaledDecimal.format(amountCents, scale: 2)}' : ''}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (item.state == QueuedVoiceNoteState.ready &&
                              extraction != null)
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: () => showQuickNoteSheet(
                                context,
                                campaignId: campaign.id,
                                initialVoiceExtraction: extraction,
                                sourceVoiceJobId: item.id,
                              ),
                              icon: const Icon(
                                Icons.rate_review_outlined,
                                size: 18,
                              ),
                              label: const Text('Revisar'),
                            ),
                          if (item.state == QueuedVoiceNoteState.error)
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: () async {
                                await ref
                                    .read(voiceNoteQueueProvider.notifier)
                                    .retry(item.id);
                                final runner = ref.read(
                                  voiceNoteRuntimeProvider,
                                );
                                if (runner != null) {
                                  unawaited(runner.drain());
                                }
                              },
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Reintentar'),
                            ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48),
                              foregroundColor: colorScheme.error,
                            ),
                            onPressed: () => _discardVoice(context, ref, item),
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: const Text('Descartar'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}
