import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/widgets/grouped_menu_card.dart';
import '../../apuntes/presentation/field_notes_providers.dart';
import '../../apuntes/presentation/quick_note_sheet.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/presentation/purchase_form_sheet.dart';
import '../../ventas/presentation/sale_liquidation_form_sheet.dart';
import '../data/scan_queue_repository.dart';
import 'quick_expense_scan_flow.dart';
import 'scan_queue_sheet.dart';
import 'scan_runtime.dart';

enum _IncomingShareTarget { purchase, grain, quickExpense, quickNote }

Future<void> _cleanupSharedIncomingTempFiles(List<String> paths) async {
  for (final path in paths) {
    if (!path.contains('shared_incoming')) continue;
    try {
      final file = File(path);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort temp cleanup.
    }
  }
}

/// Resolves the active open campaign using the global campaign selection.
Future<Campana?> resolveOpenCampaign(WidgetRef ref) async {
  final allCampaigns =
      ref.read(campanasStreamProvider('')).value ??
      await ref.read(campanasRepositoryProvider).watchCampanas(query: '').first;
  final openCampaigns = allCampaigns
      .where((c) => c.estado == CampanaEstados.activa)
      .toList(growable: false);
  if (openCampaigns.isEmpty) return null;
  final preferredId = ref.read(selectedCampaignIdProvider);
  return resolveSelectedCampaign(openCampaigns, preferredId);
}

/// Shows a clean destination chooser for images shared into AgroHoy (e.g. from
/// WhatsApp), targeting the currently active open campaign.
Future<void> showIncomingShareSheet(
  BuildContext context,
  WidgetRef ref, {
  required List<String> filePaths,
}) async {
  final cleanedPaths = filePaths
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList(growable: false);
  if (cleanedPaths.isEmpty) return;

  final campaign = await resolveOpenCampaign(ref);
  if (!context.mounted) return;
  if (campaign == null) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Crea o activa una campaña antes de importar fotos.'),
        ),
      );
    await _cleanupSharedIncomingTempFiles(cleanedPaths);
    return;
  }

  final target = await showModalBottomSheet<_IncomingShareTarget>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _IncomingShareChooserSheet(
      campaign: campaign,
      filePaths: cleanedPaths,
    ),
  );
  if (target == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.maybeOf(context);
  if (target == _IncomingShareTarget.quickNote) {
    try {
      final savedPath = await ref
          .read(fieldNotePhotoStoreProvider)
          .saveCompressed(cleanedPaths.first);
      await _cleanupSharedIncomingTempFiles(cleanedPaths);
      if (!context.mounted) return;
      await showQuickNoteSheet(
        context,
        campaignId: campaign.id,
        initialPhotoPath: savedPath,
      );
    } catch (_) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('No se pudo preparar la foto para el apunte rápido.'),
          ),
        );
    }
    return;
  }

  final kind = switch (target) {
    _IncomingShareTarget.purchase => 'purchase',
    _IncomingShareTarget.grain => 'grain',
    _IncomingShareTarget.quickExpense => 'quick_expense',
    _IncomingShareTarget.quickNote => throw StateError('Unreachable'),
  };

  try {
    final processor = ref.read(scanPhotoFileProcessorProvider);
    final pages = <ScanPageInput>[];
    final seenDigests = <String>{};
    for (final path in cleanedPaths) {
      if (pages.length >= ScanQueueRepository.maxPages) break;
      final prepared = await processor(path);
      if (seenDigests.add(prepared.sha256Hex)) {
        pages.add(ScanPageInput(prepared.bytes, prepared.sha256Hex));
      }
    }
    if (pages.isEmpty) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('No se pudo leer ninguna de las fotos compartidas.'),
          ),
        );
      return;
    }

    await ref
        .read(scanQueueProvider)
        .enqueue(campaignId: campaign.id, kind: kind, pages: pages);
    await _cleanupSharedIncomingTempFiles(cleanedPaths);

    final worker = ref.read(scanRuntimeProvider);
    if (worker != null) {
      unawaited(worker.drain().catchError((Object _) {}));
    }
    if (!context.mounted) return;

    if (kind == 'purchase') {
      await showScanQueueSheet(
        context,
        campaignId: campaign.id,
        kind: 'purchase',
        onReview: (reviewCtx, review) => showPurchaseFormSheet(
          reviewCtx,
          campaign: campaign,
          scanReview: review,
        ),
      );
    } else if (kind == 'grain') {
      final allPlots = await ref
          .read(campanasRepositoryProvider)
          .watchLotes(query: '')
          .first;
      final campaignPlots = allPlots
          .where((p) => p.campana.id == campaign.id)
          .toList(growable: false);
      if (!context.mounted) return;
      await showScanQueueSheet(
        context,
        campaignId: campaign.id,
        kind: 'grain',
        onReview: (reviewCtx, review) => showSaleLiquidationFormSheet(
          reviewCtx,
          campaignId: campaign.id,
          campaignPlots: campaignPlots,
          scanReview: review,
        ),
      );
    } else {
      await showQuickExpenseScanQueue(context, campaignId: campaign.id);
    }
  } catch (_) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('No se pudo encolar las fotos recibidas para OCR.'),
        ),
      );
  }
}

class _IncomingShareChooserSheet extends StatelessWidget {
  const _IncomingShareChooserSheet({
    required this.campaign,
    required this.filePaths,
  });

  final Campana campaign;
  final List<String> filePaths;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final count = filePaths.length;
    final title = count == 1 ? '1 foto recibida' : '$count fotos recibidas';

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Campaña activa: ${campaign.nombre}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 76,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: filePaths.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) => ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.file(
                    File(filePaths[index]),
                    width: 76,
                    height: 76,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 76,
                      height: 76,
                      color: colorScheme.surfaceContainerHigh,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.image_outlined,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            GroupedMenuCard(
              items: [
                GroupedMenuItem(
                  icon: Icons.receipt_long_outlined,
                  iconColor: colorScheme.primary,
                  title: 'Nota de compra (OCR)',
                  subtitle: 'Encolar y extraer ítems de agroquímicos',
                  onTap: () =>
                      Navigator.pop(context, _IncomingShareTarget.purchase),
                ),
                GroupedMenuItem(
                  icon: Icons.local_shipping_outlined,
                  iconColor: semantic.successFg,
                  title: 'Boleta de soya (OCR)',
                  subtitle: 'Encolar y extraer viajes de liquidación',
                  onTap: () =>
                      Navigator.pop(context, _IncomingShareTarget.grain),
                ),
                GroupedMenuItem(
                  icon: Icons.payments_outlined,
                  iconColor: semantic.warningFg,
                  title: 'Gasto rápido / Caja (OCR)',
                  subtitle: 'Encolar recibo de flete, diésel o cosecha',
                  onTap: () =>
                      Navigator.pop(context, _IncomingShareTarget.quickExpense),
                ),
                GroupedMenuItem(
                  icon: Icons.sticky_note_2_outlined,
                  iconColor: colorScheme.secondary,
                  title: 'Apunte rápido',
                  subtitle: 'Guardar foto con nota breve para ordenar luego',
                  onTap: () =>
                      Navigator.pop(context, _IncomingShareTarget.quickNote),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
