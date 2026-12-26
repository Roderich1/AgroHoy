import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../aplicaciones/presentation/application_form_sheet.dart';
import '../../caja_comun/presentation/cash_movement_form_sheet.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/presentation/purchase_form_sheet.dart';
import '../../ocr/presentation/scan_queue_sheet.dart';
import '../../ventas/presentation/sale_liquidation_form_sheet.dart';

enum _CampaignAction { purchase, application, sale, cash }

enum _PurchaseEntry { scan, manual }

/// Opens the existing write flows without leaving the selected campaign on Inicio.
class CampaignQuickActions extends ConsumerWidget {
  const CampaignQuickActions({required this.campaign, super.key});

  final Campana? campaign;

  Future<void> _openMenu(BuildContext context, WidgetRef ref) async {
    final selected = campaign;
    final isClosed = selected?.estado == CampanaEstados.cerrada;
    final isActive = selected?.estado == CampanaEstados.activa;

    final action = await showModalBottomSheet<_CampaignAction>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _ActionMenu(
        title: 'Acciones de campo',
        subtitle: switch (selected) {
          null => 'Selecciona una campaña para registrar operaciones.',
          _ when isClosed => 'La campaña seleccionada está cerrada.',
          _ when !isActive =>
            'Las compras y fumigadas requieren una campaña activa.',
          _ => selected.nombre,
        },
        children: [
          FilledButton.icon(
            onPressed: isActive
                ? () => Navigator.pop(sheetContext, _CampaignAction.purchase)
                : null,
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Escanear o cargar nota'),
          ),
          FilledButton.icon(
            onPressed: isActive
                ? () => Navigator.pop(sheetContext, _CampaignAction.application)
                : null,
            icon: const Icon(Icons.agriculture_outlined),
            label: const Text('Nueva fumigada'),
          ),
          FilledButton.icon(
            onPressed: selected != null && !isClosed
                ? () => Navigator.pop(sheetContext, _CampaignAction.sale)
                : null,
            icon: const Icon(Icons.grain_outlined),
            label: const Text('Registrar venta'),
          ),
          FilledButton.icon(
            onPressed: selected != null && !isClosed
                ? () => Navigator.pop(sheetContext, _CampaignAction.cash)
                : null,
            icon: const Icon(Icons.account_balance_wallet_outlined),
            label: const Text('Anotar movimiento de caja'),
          ),
        ],
      ),
    );
    if (!context.mounted || selected == null || action == null) return;

    switch (action) {
      case _CampaignAction.purchase:
        await _openPurchase(context, selected);
      case _CampaignAction.application:
        await showApplicationForm(context, selected.id);
      case _CampaignAction.sale:
        final repository = ref.read(campanasRepositoryProvider);
        final List<PlotWithRelations> plots;
        try {
          plots = (await repository.watchLotes().first)
              .where((plot) => plot.lote.campanaId == selected.id)
              .toList(growable: false);
        } catch (error) {
          if (context.mounted) {
            showErrorSnackBar(context, mapDatabaseErrorMessage(error));
          }
          return;
        }
        if (!context.mounted) return;
        if (plots.isEmpty) {
          showErrorSnackBar(
            context,
            'Registra un lote de la campaña antes de anotar una venta.',
          );
          return;
        }
        await showSaleLiquidationFormSheet(
          context,
          campaignId: selected.id,
          campaignPlots: plots,
        );
      case _CampaignAction.cash:
        await showCashMovementFormSheet(context, campaignId: selected.id);
    }
  }

  Future<void> _openPurchase(BuildContext context, Campana selected) async {
    final entry = await showModalBottomSheet<_PurchaseEntry>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _ActionMenu(
        title: 'Nota de compra',
        subtitle: selected.nombre,
        children: [
          FilledButton.icon(
            onPressed: () => Navigator.pop(sheetContext, _PurchaseEntry.scan),
            icon: const Icon(Icons.document_scanner_outlined),
            label: const Text('Escanear nota'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(sheetContext, _PurchaseEntry.manual),
            icon: const Icon(Icons.edit_note_outlined),
            label: const Text('Cargar nota manualmente'),
          ),
        ],
      ),
    );
    if (!context.mounted || entry == null) return;
    switch (entry) {
      case _PurchaseEntry.scan:
        await showScanQueueSheet(
          context,
          campaignId: selected.id,
          kind: 'purchase',
          onReview: (context, review) => showPurchaseFormSheet(
            context,
            campaign: selected,
            scanReview: review,
          ),
        );
      case _PurchaseEntry.manual:
        await showPurchaseFormSheet(context, campaign: selected);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FloatingActionButton.extended(
      heroTag: null,
      onPressed: () => _openMenu(context, ref),
      icon: const Icon(Icons.add),
      label: const Text('Acciones'),
    );
  }
}

class _ActionMenu extends StatelessWidget {
  const _ActionMenu({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            Text(subtitle, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            for (final child in children)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: child),
          ],
        ),
      ),
    );
  }
}
