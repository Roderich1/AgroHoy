import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/database/app_database.dart';
import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/confirm_delete_dialog.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../../core/widgets/field_feedback.dart';
import '../../../core/widgets/form_sheet_scaffold.dart';
import '../../../core/widgets/photo_viewer_dialog.dart';
import '../../../core/widgets/section_header.dart';
import '../../../core/widgets/status_badge.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../caja_comun/presentation/cash_ledger_providers.dart';
import '../../campanas/data/campanas_providers.dart';
import '../../campanas/domain/campana_models.dart';
import '../../catalogo/data/catalogo_providers.dart';
import '../data/compras_repository.dart';
import 'compras_providers.dart';
import 'product_picker_sheet.dart';
import 'purchase_form_sheet.dart';
import 'return_item_dialog.dart';

/// Opens a modal bottom sheet displaying note header details, photo, and lines
/// with direct pickup confirmation, repeat, and return actions.
Future<void> showPurchaseDetailSheet(
  BuildContext context, {
  required PurchaseNoteSummary summary,
}) async {
  final repeatRequest =
      await showModalBottomSheet<
        ({Campana campaign, PurchaseRepeatTemplate template})?
      >(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (_) => PurchaseDetailSheet(initialSummary: summary),
      );
  if (repeatRequest != null && context.mounted) {
    await showPurchaseFormSheet(
      context,
      campaign: repeatRequest.campaign,
      repeatFrom: repeatRequest.template,
    );
  }
}

class PurchaseDetailSheet extends ConsumerStatefulWidget {
  const PurchaseDetailSheet({super.key, required this.initialSummary});

  final PurchaseNoteSummary initialSummary;

  @override
  ConsumerState<PurchaseDetailSheet> createState() =>
      _PurchaseDetailSheetState();
}

typedef _PurchaseDetailMeta = ({
  List<NotaCompraItem> items,
  Map<String, String> consumedReasons,
  Set<String> thirdPartyPaidItemIds,
  bool hasLinkedCashMovement,
});

class _PurchaseDetailSheetState extends ConsumerState<PurchaseDetailSheet> {
  late Future<_PurchaseDetailMeta> _detailFuture;
  bool _isBusy = false;

  String get _noteId => widget.initialSummary.note.id;
  String get _campaignId => widget.initialSummary.note.campanaId;

  @override
  void initState() {
    super.initState();
    _reloadItems();
  }

  void _reloadItems() {
    _detailFuture = _loadDetailMeta();
  }

  Future<_PurchaseDetailMeta> _loadDetailMeta() async {
    final compras = ref.read(comprasRepositoryProvider);
    final cash = ref.read(cashLedgerRepositoryProvider);
    final items = await compras.getItems(_noteId);
    final consumedReasons = await compras.getConsumedItemReasons(_noteId);
    final thirdPartyPaidItemIds = await compras.getItemIdsWithThirdPartyPayments(
      _noteId,
    );
    final linkedCash = await cash.findActiveMovementByOrigin(
      CashOriginTable.purchaseNote,
      _noteId,
    );
    return (
      items: items,
      consumedReasons: consumedReasons,
      thirdPartyPaidItemIds: thirdPartyPaidItemIds,
      hasLinkedCashMovement: linkedCash != null,
    );
  }

  Future<void> _markReceived(NotaCompraItem item) async {
    if (_isBusy) {
      return;
    }
    setState(() => _isBusy = true);
    try {
      await ref
          .read(comprasRepositoryProvider)
          .markItemAsReceived(item.id, receivedDate: todayCanonicalIsoDate());
      if (!mounted) {
        return;
      }
      setState(() {
        _isBusy = false;
        _reloadItems();
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Ítem marcado como recibido.')),
        );
    } catch (error) {
      if (mounted) {
        setState(() => _isBusy = false);
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _openReturn(
    NotaCompraItem item,
    Producto product,
    String noteNumber,
  ) async {
    final changed = await showReturnItemDialog(
      context,
      item: item,
      product: product,
      noteNumber: noteNumber,
    );
    if (changed && mounted) {
      setState(() {
        _reloadItems();
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Devolución registrada.')));
    }
  }

  Future<void> _openRevertReturn(
    NotaCompraItem item,
    Producto product,
    String noteNumber,
  ) async {
    final changed = await showRevertReturnDialog(
      context,
      item: item,
      product: product,
      noteNumber: noteNumber,
    );
    if (changed && mounted) {
      setState(() {
        _reloadItems();
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Devolución revertida.')));
    }
  }

  Future<void> _deleteNote(PurchaseNoteSummary summary) async {
    final linked = await ref
        .read(cashLedgerRepositoryProvider)
        .findActiveMovementByOrigin(
          CashOriginTable.purchaseNote,
          summary.note.id,
        );
    if (!mounted) return;

    var voidLinked = false;
    final confirmed = linked == null
        ? await showConfirmDeleteDialog(
            context,
            title: 'Eliminar nota de compra',
            message:
                '¿Seguro que deseas eliminar la nota "${summary.note.nroNota}"? '
                'Solo se pueden eliminar notas sin ítems recibidos ni devueltos.',
          )
        : await showDialog<bool>(
            context: context,
            builder: (dialogContext) => StatefulBuilder(
              builder: (dialogContext, setDialogState) => AlertDialog(
                title: const Text('Eliminar nota de compra'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'La nota "${summary.note.nroNota}" tiene un asiento activo en Caja Común.',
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
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _isBusy = true);
    try {
      await ref
          .read(comprasRepositoryProvider)
          .deletePurchase(
            summary.note.id,
            voidLinkedCashMovement: voidLinked,
          );
      if (!mounted) {
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Nota eliminada.')));
    } catch (error) {
      if (mounted) {
        setState(() => _isBusy = false);
        final msg = error.toString().contains('Cannot delete a posted')
            ? 'No se puede eliminar una nota con ítems ya recibidos o con historial en inventario.'
            : mapDatabaseErrorMessage(error);
        showErrorSnackBar(context, msg);
      }
    }
  }

  Future<void> _openEditOrAddItem({
    required NotaCompra note,
    NotaCompraItem? item,
    Producto? initialProduct,
  }) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditPurchaseItemSheet(
        note: note,
        item: item,
        initialProduct: initialProduct,
      ),
    );
    if (changed == true && mounted) {
      setState(_reloadItems);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              item == null ? 'Ítem agregado a la nota.' : 'Ítem actualizado.',
            ),
          ),
        );
    }
  }

  Future<void> _deleteItem(NotaCompraItem item, String productName) async {
    final confirmed = await showConfirmDeleteDialog(
      context,
      title: 'Quitar ítem',
      message: '¿Deseas quitar "$productName" de esta nota de compra?',
    );
    if (confirmed != true || !mounted) return;
    setState(() => _isBusy = true);
    try {
      await ref.read(comprasRepositoryProvider).deletePurchaseItem(item.id);
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _reloadItems();
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Ítem quitado.')));
    } catch (error) {
      if (mounted) {
        setState(() => _isBusy = false);
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _voidNote(
    PurchaseNoteSummary summary, {
    required bool hasLinkedCashMovement,
  }) async {
    final result = await showDialog<({String reason, bool voidLinkedCash})>(
      context: context,
      builder: (_) => _VoidPurchaseNoteDialog(
        noteNumber: summary.note.nroNota,
        hasLinkedCashMovement: hasLinkedCashMovement,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _isBusy = true);
    try {
      await ref
          .read(comprasRepositoryProvider)
          .voidPurchaseNote(
            summary.note.id,
            reason: result.reason,
            voidLinkedCashMovement: result.voidLinkedCash,
          );
      if (!mounted) return;
      triggerWarningHaptic();
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Nota anulada.')));
    } catch (error) {
      if (mounted) {
        setState(() => _isBusy = false);
        showErrorSnackBar(context, mapDatabaseErrorMessage(error));
      }
    }
  }

  Future<void> _editHeader(PurchaseNoteSummary summary) async {
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditPurchaseHeaderSheet(summary: summary),
    );
    if (updated == true && mounted) {
      setState(() {
        _reloadItems();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final notesAsync = ref.watch(purchaseNotesStreamProvider(_campaignId));
    final products =
        ref.watch(productosStreamProvider).value ?? const <Producto>[];
    final productById = <String, Producto>{for (final p in products) p.id: p};

    final liveSummary =
        notesAsync.value
            ?.where((n) => n.note.id == _noteId)
            .cast<PurchaseNoteSummary?>()
            .firstOrNull ??
        widget.initialSummary;

    final note = liveSummary.note;
    final isVoided = liveSummary.isVoided;
    final campaigns =
        ref.watch(campanasStreamProvider('')).value ?? const <Campana>[];
    final campaign = campaigns
        .where((c) => c.id == _campaignId)
        .cast<Campana?>()
        .firstOrNull;
    final isCampaignClosed = campaign?.estado == CampanaEstados.cerrada;
    final canMutate = !isVoided && !isCampaignClosed;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;
    final diffCents = liveSummary.discrepancyCents;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Nota ${note.nroNota}',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            decoration: isVoided
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        Text(
                          '${liveSummary.supplier.nombre} • ${note.fecha}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canMutate)
                    IconButton(
                      tooltip: 'Editar cabecera',
                      onPressed: _isBusy ? null : () => _editHeader(liveSummary),
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  IconButton(
                    tooltip: 'Cerrar',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.outlineVariant),
            Flexible(
              child: FutureBuilder<_PurchaseDetailMeta>(
                future: _detailFuture,
                builder: (context, snapshot) {
                  final meta = snapshot.data;
                  final items = meta?.items ?? const <NotaCompraItem>[];
                  final consumedReasons =
                      meta?.consumedReasons ?? const <String, String>{};
                  final thirdPartyPaidItemIds =
                      meta?.thirdPartyPaidItemIds ?? const <String>{};
                  final hasLinkedCashMovement =
                      meta?.hasLinkedCashMovement ?? false;
                  final canDeleteNote =
                      canMutate &&
                      (items.isEmpty ||
                          items.every(
                            (item) =>
                                item.estadoEntrega ==
                                    PurchaseDeliveryStates.porRecoger &&
                                item.cantidadDevuelta == 0,
                          ));

                  final hasBob = items.any(
                    (item) => item.moneda == PurchaseCurrencies.bob,
                  );
                  final hasUsd = items.any(
                    (item) => item.moneda == PurchaseCurrencies.usd,
                  );
                  final headerCurrencyLabel = hasBob && hasUsd
                      ? 'Moneda: Mixta BOB/USD (TC ${formatPriceScale4(note.tipoCambio)})'
                      : hasUsd ||
                            (items.isEmpty &&
                                note.moneda == PurchaseCurrencies.usd)
                      ? 'Moneda: USD (TC ${formatPriceScale4(note.tipoCambio)})'
                      : 'Moneda: BOB (Bs)';

                  return ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      if (isVoided) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: semantic.dangerBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Nota anulada (solo lectura)',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: semantic.dangerFg,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (liveSummary.voidReason != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Motivo: ${liveSummary.voidReason}',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: semantic.dangerFg,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                      ] else if (hasLinkedCashMovement && !isCampaignClosed) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: semantic.warningBg,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'Esta nota tiene un asiento activo en Caja Común. '
                            'Editar o agregar ítems no ajusta automáticamente el monto pagado en caja.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: semantic.warningFg,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: canMutate && !_isBusy
                              ? () => _editHeader(liveSummary)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.all(14),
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
                                      headerCurrencyLabel,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    StatusBadge(
                                      label: isVoided
                                          ? 'Anulada'
                                          : liveSummary.hasDiscrepancy
                                          ? 'Discrepancia > 0.50 Bs'
                                          : 'Cuadrada',
                                      icon: isVoided
                                          ? Icons.block_outlined
                                          : liveSummary.hasDiscrepancy
                                          ? Icons.warning_amber_rounded
                                          : Icons.check_circle_outline,
                                      backgroundColor:
                                          isVoided || liveSummary.hasDiscrepancy
                                          ? colorScheme.errorContainer
                                          : colorScheme.primaryContainer,
                                      foregroundColor:
                                          isVoided || liveSummary.hasDiscrepancy
                                          ? colorScheme.onErrorContainer
                                          : colorScheme.onPrimaryContainer,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 16,
                                  runSpacing: 6,
                                  children: [
                                    Text(
                                      'Declarado: Bs ${formatMoneyBs(note.totalDeclaradoBs)}',
                                    ),
                                    Text(
                                      'Bruto (papel): Bs ${formatMoneyBs(liveSummary.grossCents)}',
                                    ),
                                    Text(
                                      'Neto actual: Bs ${formatMoneyBs(liveSummary.netCents)}',
                                    ),
                                    if (note.descuentoGlobalBs > 0)
                                      Text(
                                        'Descuento comercial: Bs ${formatMoneyBs(note.descuentoGlobalBs)}',
                                      ),
                                    if (!isVoided && diffCents != 0)
                                      Text(
                                        'Diferencia: Bs ${formatMoneyBs(diffCents)}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: liveSummary.hasDiscrepancy
                                              ? colorScheme.error
                                              : colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                  ],
                                ),
                                if (note.observaciones != null &&
                                    note.observaciones!.trim().isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(
                                    'Obs: ${note.observaciones}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (note.fotoUrl != null &&
                          note.fotoUrl!.trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _NotePhotoCard(photoPath: note.fotoUrl!),
                      ],
                      const SizedBox(height: 16),
                      SectionHeader(title: 'Ítems de la nota (${items.length})'),
                      const SizedBox(height: 8),
                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (snapshot.hasError)
                        Text(
                          mapDatabaseErrorMessage(snapshot.error!),
                          style: TextStyle(color: colorScheme.error),
                        )
                      else if (items.isEmpty)
                        const Text('Esta nota no tiene líneas registradas.')
                      else
                        for (final item in items) ...[
                          _DetailItemCard(
                            item: item,
                            product: productById[item.productoId],
                            currency: item.moneda,
                            isBusy: _isBusy,
                            canMutate: canMutate,
                            consumedReason: consumedReasons[item.id],
                            hasThirdPartyPayments: thirdPartyPaidItemIds
                                .contains(item.id),
                            canRemove: canMutate &&
                                items.length > 1 &&
                                item.estadoEntrega ==
                                    PurchaseDeliveryStates.porRecoger &&
                                item.cantidadDevuelta == 0 &&
                                !thirdPartyPaidItemIds.contains(item.id),
                            onMarkReceived: () => _markReceived(item),
                            onReturn: productById[item.productoId] == null
                                ? null
                                : () => _openReturn(
                                    item,
                                    productById[item.productoId]!,
                                    note.nroNota,
                                  ),
                            onRevertReturn:
                                item.cantidadDevuelta <= 0 ||
                                    productById[item.productoId] == null
                                ? null
                                : () => _openRevertReturn(
                                    item,
                                    productById[item.productoId]!,
                                    note.nroNota,
                                  ),
                            onEdit: () => _openEditOrAddItem(
                              note: note,
                              item: item,
                              initialProduct: productById[item.productoId],
                            ),
                            onRemove: () => _deleteItem(
                              item,
                              productById[item.productoId]?.nombreCanonico ??
                                  item.productoId,
                            ),
                          ),
                          const SizedBox(height: 8),
                        ],
                      if (canMutate) ...[
                        const SizedBox(height: 4),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _openEditOrAddItem(note: note),
                          icon: const Icon(Icons.add),
                          label: const Text('Agregar ítem'),
                        ),
                      ],
                      if (!isCampaignClosed &&
                          campaign != null &&
                          items.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () {
                                  final templateItems =
                                      <PurchaseRepeatItemTemplate>[];
                                  for (final item in items) {
                                    final product =
                                        productById[item.productoId];
                                    if (product == null) continue;
                                    templateItems.add(
                                      PurchaseRepeatItemTemplate(
                                        product: product,
                                        quantity: item.cantidadComprada,
                                        unitPriceOriginal: item.precioUnitOrig,
                                        currency: item.moneda,
                                        destination: item.destino,
                                        thirdPartyName:
                                            item.terceroNombre ?? '',
                                        futureCampaignId:
                                            item.campanaDestinoId,
                                        deliveryState:
                                            item.estadoEntrega ==
                                                PurchaseDeliveryStates.devuelto
                                            ? PurchaseDeliveryStates.recibido
                                            : item.estadoEntrega,
                                        notes: item.observaciones ?? '',
                                      ),
                                    );
                                  }
                                  if (templateItems.isEmpty) return;
                                  final template = PurchaseRepeatTemplate(
                                    supplierId: note.proveedorId,
                                    currency: note.moneda,
                                    exchangeRateScale4: note.tipoCambio,
                                    discountCents: note.descuentoGlobalBs,
                                    items: templateItems,
                                  );
                                  Navigator.of(context).pop((
                                    campaign: campaign,
                                    template: template,
                                  ));
                                },
                          icon: const Icon(Icons.copy_all_outlined),
                          label: const Text('Repetir nota'),
                        ),
                      ],
                      if (canDeleteNote) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.error,
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _deleteNote(liveSummary),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Eliminar nota'),
                        ),
                      ] else if (canMutate) ...[
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: colorScheme.error,
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: _isBusy
                              ? null
                              : () => _voidNote(
                                  liveSummary,
                                  hasLinkedCashMovement: hasLinkedCashMovement,
                                ),
                          icon: const Icon(Icons.block_outlined),
                          label: const Text('Anular nota'),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NotePhotoCard extends StatelessWidget {
  const _NotePhotoCard({required this.photoPath});

  final String photoPath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final file = File(photoPath);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
            child: Row(
              children: [
                Icon(
                  Icons.photo_outlined,
                  size: 18,
                  color: colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  'Foto de nota adjunta',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: InkWell(
              onTap: () => showPhotoViewerDialog(
                context,
                filePath: photoPath,
                title: 'Foto de nota',
              ),
              child: Stack(
                alignment: Alignment.bottomRight,
                children: [
                  Image.file(
                    file,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      color: colorScheme.surfaceContainerHighest,
                      child: Row(
                        children: [
                          Icon(
                            Icons.broken_image_outlined,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Archivo local: $photoPath',
                              style: theme.textTheme.bodySmall,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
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
      ),
    );
  }
}

class _DetailItemCard extends StatelessWidget {
  const _DetailItemCard({
    required this.item,
    required this.product,
    required this.currency,
    required this.isBusy,
    required this.canMutate,
    required this.consumedReason,
    required this.hasThirdPartyPayments,
    required this.canRemove,
    required this.onMarkReceived,
    required this.onReturn,
    required this.onRevertReturn,
    required this.onEdit,
    required this.onRemove,
  });

  final NotaCompraItem item;
  final Producto? product;
  final String currency;
  final bool isBusy;
  final bool canMutate;
  final String? consumedReason;
  final bool hasThirdPartyPayments;
  final bool canRemove;
  final VoidCallback onMarkReceived;
  final VoidCallback? onReturn;
  final VoidCallback? onRevertReturn;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final unit = product?.unidad ?? 'und';
    final name = product?.nombreCanonico ?? item.productoId;
    final remaining = ScaledDecimal.safeSubtract(
      item.cantidadComprada,
      item.cantidadDevuelta,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    final subtotalCents = lineNetSubtotalCents(item);
    final canEdit = canMutate &&
        consumedReason == null &&
        item.cantidadDevuelta == 0 &&
        !hasThirdPartyPayments;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canEdit && !isBusy ? onEdit : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusBadge(
                    label: purchaseDeliveryStateLabel(item.estadoEntrega),
                    backgroundColor:
                        item.estadoEntrega == PurchaseDeliveryStates.porRecoger
                        ? colorScheme.tertiaryContainer
                        : item.estadoEntrega == PurchaseDeliveryStates.devuelto
                        ? colorScheme.errorContainer
                        : colorScheme.primaryContainer,
                    foregroundColor:
                        item.estadoEntrega == PurchaseDeliveryStates.porRecoger
                        ? colorScheme.onTertiaryContainer
                        : item.estadoEntrega == PurchaseDeliveryStates.devuelto
                        ? colorScheme.onErrorContainer
                        : colorScheme.onPrimaryContainer,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    'Comprado: ${formatQuantityValue(item.cantidadComprada)} $unit',
                  ),
                  if (item.cantidadDevuelta > 0)
                    Text(
                      'Devuelto: ${formatQuantityValue(item.cantidadDevuelta)} $unit',
                      style: TextStyle(
                        color: colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  Text('P.U.: Bs ${formatPriceScale4(item.precioUnitBs)}'),
                  if (currency == PurchaseCurrencies.usd)
                    Text('Orig: \$ ${formatPriceScale4(item.precioUnitOrig)}'),
                  Text(
                    'Subtotal neto: Bs ${formatMoneyBs(subtotalCents)}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                item.destino == PurchaseDestinations.terceroPorCobrar &&
                        item.terceroNombre != null
                    ? '${purchaseDestinationLabel(item.destino)}: ${item.terceroNombre}'
                    : purchaseDestinationLabel(item.destino),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (consumedReason != null) ...[
                const SizedBox(height: 8),
                StatusBadge(
                  label: 'En uso en aplicaciones',
                  icon: Icons.lock_outline,
                  backgroundColor: semantic.warningBg,
                  foregroundColor: semantic.warningFg,
                ),
                const SizedBox(height: 4),
                Text(
                  consumedReason!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: semantic.warningFg,
                  ),
                ),
              ],
              if (canMutate &&
                  (item.estadoEntrega == PurchaseDeliveryStates.porRecoger ||
                      (remaining > 0 && onReturn != null) ||
                      (item.cantidadDevuelta > 0 && onRevertReturn != null) ||
                      canEdit ||
                      canRemove)) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (item.estadoEntrega == PurchaseDeliveryStates.porRecoger)
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: isBusy ? null : onMarkReceived,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('Marcar recibido'),
                      ),
                    if (remaining > 0 && onReturn != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: isBusy ? null : onReturn,
                        icon: const Icon(Icons.assignment_return_outlined),
                        label: const Text('Devolver'),
                      ),
                    if (item.cantidadDevuelta > 0 && onRevertReturn != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: isBusy ? null : onRevertReturn,
                        icon: const Icon(Icons.undo),
                        label: const Text('Revertir devolución'),
                      ),
                    if (canEdit)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: isBusy ? null : onEdit,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Editar'),
                      ),
                    if (canRemove)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colorScheme.error,
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: isBusy ? null : onRemove,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Quitar'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EditPurchaseHeaderSheet extends ConsumerStatefulWidget {
  const _EditPurchaseHeaderSheet({required this.summary});

  final PurchaseNoteSummary summary;

  @override
  ConsumerState<_EditPurchaseHeaderSheet> createState() =>
      _EditPurchaseHeaderSheetState();
}

class _EditPurchaseHeaderSheetState
    extends ConsumerState<_EditPurchaseHeaderSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _numberController;
  late final TextEditingController _dateController;
  late final TextEditingController _declaredController;
  late final TextEditingController _discountController;
  late final TextEditingController _notesController;
  late String _supplierId;
  XFile? _newPhoto;
  bool _clearPhoto = false;
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final note = widget.summary.note;
    _supplierId = note.proveedorId;
    _numberController = TextEditingController(text: note.nroNota);
    _dateController = TextEditingController(text: note.fecha);
    _declaredController = TextEditingController(
      text: formatMoneyBs(note.totalDeclaradoBs),
    );
    _discountController = TextEditingController(
      text: formatMoneyBs(note.descuentoGlobalBs),
    );
    _notesController = TextEditingController(text: note.observaciones ?? '');
  }

  @override
  void dispose() {
    _numberController.dispose();
    _dateController.dispose();
    _declaredController.dispose();
    _discountController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final picked = await ref
          .read(purchasePhotoStoreProvider)
          .pickImage(source);
      if (picked != null && mounted) {
        setState(() {
          _newPhoto = picked;
          _clearPhoto = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _errorMessage =
              'No se pudo obtener la foto. Verifica permisos o intenta nuevamente.';
        });
      }
    }
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final declaredCents = ScaledDecimal.tryParseLocale(
      _declaredController.text,
      scale: ScaledDecimal.centsScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final discountCents = ScaledDecimal.tryParseLocale(
      _discountController.text.trim().isEmpty ? '0' : _discountController.text,
      scale: ScaledDecimal.centsScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    if (declaredCents == null || discountCents == null) {
      setState(() {
        _errorMessage = 'Revisa los montos ingresados (máx. 2 decimales).';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final photoStore = ref.read(purchasePhotoStoreProvider);
    String? persistedPath;

    try {
      if (_newPhoto != null) {
        persistedPath = await photoStore.persistPickedImage(_newPhoto!);
      }
      final notesText = _notesController.text.trim();
      await ref
          .read(comprasRepositoryProvider)
          .updatePurchaseHeader(
            widget.summary.note.id,
            supplierId: _supplierId,
            number: _numberController.text.trim(),
            date: _dateController.text.trim(),
            declaredCents: declaredCents,
            discountCents: discountCents,
            photoPath: persistedPath,
            clearPhotoPath: _clearPhoto && persistedPath == null,
            notes: notesText.isEmpty ? null : notesText,
            clearNotes: notesText.isEmpty,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      await photoStore.deleteIfManaged(persistedPath);
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final suppliers =
        ref.watch(suppliersStreamProvider).value ?? const <Proveedor>[];
    final currentPhoto = widget.summary.note.fotoUrl;

    return FormSheetScaffold(
      title: 'Editar cabecera de nota',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        if (suppliers.isNotEmpty) ...[
          DropdownButtonFormField<String>(
            initialValue: suppliers.any((s) => s.id == _supplierId)
                ? _supplierId
                : suppliers.first.id,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Proveedor *'),
            items: suppliers
                .map(
                  (s) => DropdownMenuItem<String>(
                    value: s.id,
                    child: Text(s.nombre, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(growable: false),
            onChanged: _isSaving
                ? null
                : (value) {
                    if (value != null) {
                      setState(() => _supplierId = value);
                    }
                  },
          ),
          const SizedBox(height: 12),
        ],
        TextFormField(
          controller: _numberController,
          decoration: const InputDecoration(labelText: 'Nro. de nota *'),
          maxLength: 60,
          validator: (value) =>
              (value?.trim().isEmpty ?? true) ? 'Ingresa el número.' : null,
        ),
        const SizedBox(height: 12),
        FieldDateChips(
          controller: _dateController,
          label: 'Fecha (AAAA-MM-DD) *',
          enabled: !_isSaving,
          validator: (value) {
            try {
              normalizeCanonicalIsoDate(value ?? '');
              return null;
            } on ArgumentError {
              return 'Formato AAAA-MM-DD.';
            }
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: _declaredController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Total declarado (Bs) *',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                controller: _discountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Descuento comercial (Bs)',
                  helperText: 'Solo descuento comercial (no devoluciones).',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _notesController,
          decoration: const InputDecoration(labelText: 'Observaciones'),
          maxLines: 2,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _isSaving
                  ? null
                  : () => _pickPhoto(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('Cámara'),
            ),
            OutlinedButton.icon(
              onPressed: _isSaving
                  ? null
                  : () => _pickPhoto(ImageSource.gallery),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Galería'),
            ),
            if ((currentPhoto != null && !_clearPhoto) || _newPhoto != null)
              TextButton(
                onPressed: _isSaving
                    ? null
                    : () => setState(() {
                        _newPhoto = null;
                        _clearPhoto = true;
                      }),
                child: const Text('Quitar foto'),
              ),
          ],
        ),
        if (_newPhoto != null) ...[
          const SizedBox(height: 6),
          Text('Nueva foto: ${_newPhoto!.name}'),
        ],
      ],
    );
  }
}

class _VoidPurchaseNoteDialog extends StatefulWidget {
  const _VoidPurchaseNoteDialog({
    required this.noteNumber,
    required this.hasLinkedCashMovement,
  });

  final String noteNumber;
  final bool hasLinkedCashMovement;

  @override
  State<_VoidPurchaseNoteDialog> createState() =>
      _VoidPurchaseNoteDialogState();
}

class _VoidPurchaseNoteDialogState extends State<_VoidPurchaseNoteDialog> {
  final _reasonController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _voidLinkedCash = false;

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = !widget.hasLinkedCashMovement || _voidLinkedCash;
    return AlertDialog(
      title: const Text('Anular nota de compra'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Se revertirá el stock no consumido de "${widget.noteNumber}" '
                'vía DEVOLUCION en Kardex y se liberará el número de nota.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reasonController,
                maxLength: 200,
                decoration: const InputDecoration(
                  labelText: 'Motivo de anulación *',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'Indica el motivo de anulación.';
                  }
                  return null;
                },
              ),
              if (widget.hasLinkedCashMovement) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Anular también el asiento vinculado en Caja Común',
                  ),
                  value: _voidLinkedCash,
                  onChanged: (value) =>
                      setState(() => _voidLinkedCash = value),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: canSubmit
              ? () {
                  if (_formKey.currentState?.validate() ?? false) {
                    Navigator.of(context).pop((
                      reason: _reasonController.text.trim(),
                      voidLinkedCash: _voidLinkedCash,
                    ));
                  }
                }
              : null,
          child: const Text('Confirmar anulación'),
        ),
      ],
    );
  }
}

class _EditPurchaseItemSheet extends ConsumerStatefulWidget {
  const _EditPurchaseItemSheet({
    required this.note,
    this.item,
    this.initialProduct,
  });

  final NotaCompra note;
  final NotaCompraItem? item;
  final Producto? initialProduct;

  @override
  ConsumerState<_EditPurchaseItemSheet> createState() =>
      _EditPurchaseItemSheetState();
}

class _EditPurchaseItemSheetState
    extends ConsumerState<_EditPurchaseItemSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _qtyController;
  late final TextEditingController _priceController;
  late final TextEditingController _exchangeRateController;
  late final TextEditingController _thirdPartyController;
  late final TextEditingController _notesController;
  Producto? _product;
  late String _currency;
  late String _destination;
  late String _deliveryState;
  String? _destinationCampaignId;
  bool _isSaving = false;
  String? _errorMessage;

  bool get _isEditing => widget.item != null;
  bool get _needsExchangeRateInput => _currency == PurchaseCurrencies.usd;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _product = widget.initialProduct;
    _currency = item?.moneda ?? widget.note.moneda;
    _destination = item?.destino ?? PurchaseDestinations.campanaActual;
    _deliveryState = item?.estadoEntrega ?? PurchaseDeliveryStates.recibido;
    _destinationCampaignId = item?.campanaDestinoId;
    _qtyController = TextEditingController(
      text: item == null ? '' : formatQuantityValue(item.cantidadComprada),
    );
    _priceController = TextEditingController(
      text: item == null ? '' : formatPriceScale4(item.precioUnitOrig),
    );
    _exchangeRateController = TextEditingController(
      text: widget.note.tipoCambio == 10000
          ? ''
          : formatPriceScale4(widget.note.tipoCambio),
    );
    _thirdPartyController = TextEditingController(
      text: item?.terceroNombre ?? '',
    );
    _notesController = TextEditingController(text: item?.observaciones ?? '');
    _priceController.addListener(_refresh);
    _exchangeRateController.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _priceController.removeListener(_refresh);
    _exchangeRateController.removeListener(_refresh);
    _qtyController.dispose();
    _priceController.dispose();
    _exchangeRateController.dispose();
    _thirdPartyController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickProduct() async {
    final picked = await showProductPickerSheet(
      context,
      selectedProductId: _product?.id,
      campaignId: widget.note.campanaId,
    );
    if (picked != null && mounted) {
      setState(() {
        _product = picked;
        _errorMessage = null;
      });
    }
  }

  int? _parseExchangeRateScale4() {
    if (!_needsExchangeRateInput) {
      return widget.note.tipoCambio;
    }
    return ScaledDecimal.tryParseLocale(
      _exchangeRateController.text,
      scale: ScaledDecimal.priceScale,
      minValue: 1,
      maxValue: 9999999999,
    );
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final product = _product;
    if (product == null) {
      setState(() => _errorMessage = 'Selecciona un producto.');
      return;
    }
    final qty = ScaledDecimal.tryParseLocale(
      _qtyController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    final price = ScaledDecimal.tryParseLocale(
      _priceController.text,
      scale: ScaledDecimal.priceScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxPriceScale4,
    );
    if (qty == null || price == null) {
      setState(() => _errorMessage = 'Revisa la cantidad y el precio.');
      return;
    }
    final rate = _parseExchangeRateScale4();
    if (_needsExchangeRateInput && rate == null) {
      setState(() => _errorMessage = 'Ingresa un tipo de cambio válido > 0.');
      return;
    }
    final thirdParty = _thirdPartyController.text.trim();
    if (_destination == PurchaseDestinations.terceroPorCobrar &&
        thirdParty.isEmpty) {
      setState(() => _errorMessage = 'Ingresa el nombre del tercero.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });
    try {
      final line = PurchaseLineDraft(
        productId: product.id,
        quantity: qty,
        unitPriceOriginal: price,
        currency: _currency,
        destination: _destination,
        deliveryState: _deliveryState,
        destinationCampaignId:
            _destination == PurchaseDestinations.campanaFutura
            ? _destinationCampaignId
            : null,
        thirdPartyName: _destination == PurchaseDestinations.terceroPorCobrar
            ? thirdParty
            : null,
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
      );
      final repo = ref.read(comprasRepositoryProvider);
      if (_isEditing) {
        await repo.updatePurchaseItem(
          widget.item!.id,
          line,
          exchangeRate: _needsExchangeRateInput ? rate : null,
        );
      } else {
        await repo.addPurchaseItem(
          widget.note.id,
          line,
          exchangeRate: _needsExchangeRateInput ? rate : null,
        );
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = mapDatabaseErrorMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final futureCampaigns = (ref.watch(campanasStreamProvider('')).value ??
            const <Campana>[])
        .where((c) => c.id != widget.note.campanaId)
        .toList(growable: false);
    final rate = _parseExchangeRateScale4();
    String? usdEquivText;
    if (_currency == PurchaseCurrencies.usd && rate != null) {
      final parsedOrig = ScaledDecimal.tryParseLocale(
        _priceController.text,
        scale: ScaledDecimal.priceScale,
        minValue: 0,
        maxValue: ScaledDecimal.maxPriceScale4,
      );
      if (parsedOrig != null) {
        try {
          final bsScale4 = PurchaseDraft.unitPriceBs(
            unitPriceOriginal: parsedOrig,
            currency: PurchaseCurrencies.usd,
            exchangeRate: rate,
          );
          final bsCents = ScaledDecimal.rescaleBigInt(
            BigInt.from(bsScale4),
            fromScale: ScaledDecimal.priceScale,
            toScale: ScaledDecimal.centsScale,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
          final unitSuffix = _product == null ? '' : ' / ${_product!.unidad}';
          usdEquivText =
              'Equivale a Bs ${ScaledDecimal.format(bsCents, scale: ScaledDecimal.centsScale).replaceAll('.', ',')}$unitSuffix';
        } on RangeError {
          usdEquivText = null;
        } on ArgumentError {
          usdEquivText = null;
        }
      }
    }

    return FormSheetScaffold(
      title: _isEditing ? 'Editar ítem' : 'Agregar ítem',
      formKey: _formKey,
      isSaving: _isSaving,
      errorMessage: _errorMessage,
      onSave: _save,
      children: [
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          onPressed: _isSaving ? null : _pickProduct,
          icon: const Icon(Icons.search),
          label: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _product == null
                  ? 'Buscar producto (nombre o alias) *'
                  : '${_product!.nombreCanonico} (${_product!.unidad})',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Moneda:'),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: SegmentedButton<String>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  tapTargetSize: MaterialTapTargetSize.padded,
                  visualDensity: VisualDensity.compact,
                ),
                segments: const [
                  ButtonSegment<String>(
                    value: PurchaseCurrencies.bob,
                    label: Text('Bs'),
                  ),
                  ButtonSegment<String>(
                    value: PurchaseCurrencies.usd,
                    label: Text('\$us'),
                  ),
                ],
                selected: <String>{_currency},
                onSelectionChanged: _isSaving
                    ? null
                    : (selection) {
                        if (selection.isNotEmpty) {
                          setState(() => _currency = selection.first);
                        }
                      },
              ),
            ),
          ],
        ),
        if (_needsExchangeRateInput) ...[
          const SizedBox(height: 12),
          FieldDecimalInput(
            controller: _exchangeRateController,
            enabled: !_isSaving,
            showDecimalKey: true,
            decoration: const InputDecoration(
              labelText: 'Tipo de cambio *',
              hintText: 'Ej. 6,96',
            ),
            validator: (value) {
              if (!_needsExchangeRateInput) return null;
              final parsed = ScaledDecimal.tryParseLocale(
                value ?? '',
                scale: ScaledDecimal.priceScale,
                minValue: 1,
                maxValue: 9999999999,
              );
              return parsed == null ? 'Ingresa TC > 0.' : null;
            },
          ),
        ],
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: FieldDecimalInput(
                controller: _qtyController,
                enabled: !_isSaving,
                decoration: InputDecoration(
                  labelText: _product == null
                      ? 'Cantidad *'
                      : 'Cantidad (${_product!.unidad}) *',
                ),
                validator: (value) {
                  final parsed = ScaledDecimal.tryParseLocale(
                    value ?? '',
                    scale: ScaledDecimal.quantityScale,
                    minValue: 1,
                    maxValue: ScaledDecimal.maxQuantityScale4,
                  );
                  return parsed == null ? 'Cantidad > 0' : null;
                },
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FieldDecimalInput(
                controller: _priceController,
                enabled: !_isSaving,
                showDecimalKey: true,
                decoration: InputDecoration(
                  labelText: _currency == PurchaseCurrencies.usd
                      ? 'Precio unit. (USD) *'
                      : 'Precio unit. (Bs) *',
                ),
                validator: (value) {
                  final parsed = ScaledDecimal.tryParseLocale(
                    value ?? '',
                    scale: ScaledDecimal.priceScale,
                    minValue: 0,
                    maxValue: ScaledDecimal.maxPriceScale4,
                  );
                  return parsed == null ? 'Precio inválido' : null;
                },
              ),
            ),
          ],
        ),
        if (usdEquivText != null) ...[
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              usdEquivText,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _destination,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Destino *'),
          items: PurchaseDestinations.values
              .map(
                (dest) => DropdownMenuItem<String>(
                  value: dest,
                  child: Text(purchaseDestinationLabel(dest)),
                ),
              )
              .toList(growable: false),
          onChanged: _isSaving
              ? null
              : (value) {
                  if (value != null) setState(() => _destination = value);
                },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _deliveryState,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Estado entrega *'),
          items: const [
            DropdownMenuItem(
              value: PurchaseDeliveryStates.recibido,
              child: Text('Recibido'),
            ),
            DropdownMenuItem(
              value: PurchaseDeliveryStates.porRecoger,
              child: Text('Por recoger'),
            ),
          ],
          onChanged: _isSaving
              ? null
              : (value) {
                  if (value != null) setState(() => _deliveryState = value);
                },
        ),
        if (_destination == PurchaseDestinations.terceroPorCobrar) ...[
          const SizedBox(height: 12),
          TextFormField(
            controller: _thirdPartyController,
            enabled: !_isSaving,
            maxLength: 120,
            decoration: const InputDecoration(
              labelText: 'Nombre del tercero *',
            ),
            validator: (value) {
              if (_destination != PurchaseDestinations.terceroPorCobrar) {
                return null;
              }
              return (value?.trim().isEmpty ?? true)
                  ? 'Ingresa el nombre del tercero.'
                  : null;
            },
          ),
        ],
        if (_destination == PurchaseDestinations.campanaFutura &&
            futureCampaigns.isNotEmpty) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: futureCampaigns.any(
              (c) => c.id == _destinationCampaignId,
            )
                ? _destinationCampaignId
                : null,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Campaña destino (opcional)',
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Sin asignar'),
              ),
              ...futureCampaigns.map(
                (c) => DropdownMenuItem<String?>(
                  value: c.id,
                  child: Text(c.nombre, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            onChanged: _isSaving
                ? null
                : (value) => setState(() => _destinationCampaignId = value),
          ),
        ],
        const SizedBox(height: 12),
        TextFormField(
          controller: _notesController,
          enabled: !_isSaving,
          maxLines: 2,
          decoration: const InputDecoration(labelText: 'Observaciones'),
        ),
      ],
    );
  }
}
