import 'package:flutter/material.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/field_decimal_input.dart';
import '../../inventario/domain/stock_allocation_plan.dart';
import '../domain/application_models.dart';
import 'application_ui.dart';

/// Opens a modal bottom sheet allowing the operator to manually split
/// [targetQuantityScale4] across eligible stock lots/notes.
///
/// Returns:
/// - `null` when dismissed/cancelled (keep previous selection)
/// - `const <ManualLotAllocation>[]` when the user taps `Usar automático (FIFO)`
/// - non-empty allocations when confirmed
Future<List<ManualLotAllocation>?> showLotAllocationPickerSheet(
  BuildContext context, {
  required String productName,
  required String unit,
  required int targetQuantityScale4,
  required List<ApplicationLotOption> lots,
  required StockShortagePolicy shortagePolicy,
  List<ManualLotAllocation> initialAllocations = const <ManualLotAllocation>[],
  bool allowCommonPrepaid = false,
  bool hasHiddenCommonPrepaid = false,
  Future<List<ApplicationLotOption>> Function(bool allowCommonPrepaid)?
  onReloadLots,
  ValueChanged<bool>? onAllowCommonPrepaidChanged,
  List<BlockedPrepaidLotOption> foreignBlockedLots =
      const <BlockedPrepaidLotOption>[],
}) {
  return showModalBottomSheet<List<ManualLotAllocation>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => LotAllocationPickerSheet(
      productName: productName,
      unit: unit,
      targetQuantityScale4: targetQuantityScale4,
      lots: lots,
      shortagePolicy: shortagePolicy,
      initialAllocations: initialAllocations,
      allowCommonPrepaid: allowCommonPrepaid,
      hasHiddenCommonPrepaid: hasHiddenCommonPrepaid,
      onReloadLots: onReloadLots,
      onAllowCommonPrepaidChanged: onAllowCommonPrepaidChanged,
      foreignBlockedLots: foreignBlockedLots,
    ),
  );
}

class LotAllocationPickerSheet extends StatefulWidget {
  const LotAllocationPickerSheet({
    super.key,
    required this.productName,
    required this.unit,
    required this.targetQuantityScale4,
    required this.lots,
    required this.shortagePolicy,
    this.initialAllocations = const <ManualLotAllocation>[],
    this.allowCommonPrepaid = false,
    this.hasHiddenCommonPrepaid = false,
    this.onReloadLots,
    this.onAllowCommonPrepaidChanged,
    this.foreignBlockedLots = const <BlockedPrepaidLotOption>[],
  });

  final String productName;
  final String unit;
  final int targetQuantityScale4;
  final List<ApplicationLotOption> lots;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation> initialAllocations;
  final bool allowCommonPrepaid;
  final bool hasHiddenCommonPrepaid;
  final Future<List<ApplicationLotOption>> Function(bool allowCommonPrepaid)?
  onReloadLots;
  final ValueChanged<bool>? onAllowCommonPrepaidChanged;
  final List<BlockedPrepaidLotOption> foreignBlockedLots;

  @override
  State<LotAllocationPickerSheet> createState() =>
      _LotAllocationPickerSheetState();
}

class _LotAllocationPickerSheetState extends State<LotAllocationPickerSheet> {
  late List<ApplicationLotOption> _lots;
  late final Map<String, TextEditingController> _controllers;
  late bool _includeCommonPrepaid;
  bool _toggledCommonPrepaid = false;
  bool _isReloadingLots = false;

  @override
  void initState() {
    super.initState();
    _lots = List<ApplicationLotOption>.of(widget.lots);
    _includeCommonPrepaid = widget.allowCommonPrepaid;
    final initialByLot = <String, int>{
      for (final item in widget.initialAllocations)
        item.lotId: item.quantityScale4,
    };
    _controllers = <String, TextEditingController>{};
    for (final lot in _lots) {
      final preset = initialByLot[lot.lotId];
      final controller = TextEditingController(
        text: preset == null || preset <= 0 ? '' : formatQuantityValue(preset),
      );
      controller.addListener(_onChanged);
      _controllers[lot.lotId] = controller;
    }
  }

  void _onChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.removeListener(_onChanged);
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _toggleCommonPrepaid(bool value) async {
    final reloader = widget.onReloadLots;
    if (reloader == null || _isReloadingLots) {
      return;
    }
    setState(() {
      _isReloadingLots = true;
      _includeCommonPrepaid = value;
      _toggledCommonPrepaid = true;
    });
    try {
      final reloaded = await reloader(value);
      if (!mounted) {
        return;
      }
      final nextIds = {for (final lot in reloaded) lot.lotId};
      // Create controllers for newly visible lots while preserving existing text.
      for (final lot in reloaded) {
        if (!_controllers.containsKey(lot.lotId)) {
          final controller = TextEditingController();
          controller.addListener(_onChanged);
          _controllers[lot.lotId] = controller;
        }
      }
      // Clear stale text for lots no longer eligible so totals stay accurate.
      for (final entry in _controllers.entries) {
        if (!nextIds.contains(entry.key) && entry.value.text.isNotEmpty) {
          entry.value.clear();
        }
      }
      setState(() {
        _lots = List<ApplicationLotOption>.of(reloaded);
        _isReloadingLots = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _includeCommonPrepaid = !value;
          _isReloadingLots = false;
        });
      }
    }
  }

  int? _parseLotQty(ApplicationLotOption lot) {
    final raw = _controllers[lot.lotId]?.text.trim() ?? '';
    if (raw.isEmpty) {
      return 0;
    }
    return ScaledDecimal.tryParseLocale(
      raw,
      scale: ScaledDecimal.quantityScale,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
  }

  void _useMax(ApplicationLotOption targetLot) {
    var otherAssigned = 0;
    for (final lot in _lots) {
      if (lot.lotId == targetLot.lotId) {
        continue;
      }
      final parsed = _parseLotQty(lot) ?? 0;
      otherAssigned = ScaledDecimal.safeAdd(
        otherAssigned,
        parsed,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    }
    final remaining = widget.targetQuantityScale4 - otherAssigned;
    final desired = remaining <= 0
        ? 0
        : (remaining < targetLot.quantity ? remaining : targetLot.quantity);
    final controller = _controllers[targetLot.lotId]!;
    final formatted = desired == 0 ? '' : formatQuantityValue(desired);
    controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }

  void _confirm(List<ManualLotAllocation> allocations) {
    if (_includeCommonPrepaid != widget.allowCommonPrepaid) {
      widget.onAllowCommonPrepaidChanged?.call(_includeCommonPrepaid);
    }
    Navigator.of(context).pop(
      List<ManualLotAllocation>.unmodifiable(allocations),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    var totalAssigned = 0;
    var estimatedGrossCents = 0;
    var estimatedNetCents = 0;
    var hasInvalidField = false;
    var hasLotOverflow = false;
    final allocations = <ManualLotAllocation>[];

    for (final lot in _lots) {
      final parsed = _parseLotQty(lot);
      if (parsed == null) {
        hasInvalidField = true;
        continue;
      }
      if (parsed > lot.quantity) {
        hasLotOverflow = true;
      }
      if (parsed > 0) {
        allocations.add(
          ManualLotAllocation(lotId: lot.lotId, quantityScale4: parsed),
        );
        totalAssigned = ScaledDecimal.safeAdd(
          totalAssigned,
          parsed,
          minValue: 0,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
        final lineGross = ScaledDecimal.centsFromQuantityAndUnitCost(
          quantityScale4: parsed,
          unitCostScale4: lot.unitCost,
        );
        estimatedGrossCents = ScaledDecimal.safeAdd(
          estimatedGrossCents,
          lineGross,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
        if (!lot.isPrepaid) {
          estimatedNetCents = ScaledDecimal.safeAdd(
            estimatedNetCents,
            lineGross,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
        }
      }
    }

    final diff = widget.targetQuantityScale4 - totalAssigned;
    final isComplete = diff == 0;
    final isOver = diff < 0;
    final canConfirm =
        !hasInvalidField &&
        !hasLotOverflow &&
        allocations.isNotEmpty &&
        (isComplete ||
            (widget.shortagePolicy == StockShortagePolicy.pendingInvoice &&
                !isOver));

    final String statusText;
    final Color statusBg;
    final Color statusFg;
    if (hasInvalidField) {
      statusText = 'Revisa las cantidades ingresadas.';
      statusBg = semantic.dangerBg;
      statusFg = semantic.dangerFg;
    } else if (hasLotOverflow) {
      statusText = 'Uno o más lotes superan su saldo disponible.';
      statusBg = semantic.dangerBg;
      statusFg = semantic.dangerFg;
    } else if (isOver) {
      statusText =
          'Excede por ${formatQuantityValue(-diff, unit: widget.unit)}';
      statusBg = semantic.dangerBg;
      statusFg = semantic.dangerFg;
    } else if (isComplete) {
      statusText = 'Reparto completo';
      statusBg = semantic.successBg;
      statusFg = semantic.successFg;
    } else {
      statusText =
          'Faltan ${formatQuantityValue(diff, unit: widget.unit)}';
      statusBg = semantic.warningBg;
      statusFg = semantic.warningFg;
    }

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Elegir notas / lotes',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${widget.productName} • Objetivo: ${formatQuantityValue(widget.targetQuantityScale4, unit: widget.unit)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Cerrar',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: statusBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Text(
                            'Asignado: ${formatQuantityValue(totalAssigned)} / '
                            '${formatQuantityValue(widget.targetQuantityScale4, unit: widget.unit)}',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: statusFg,
                            ),
                          ),
                          Text(
                            statusText,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: statusFg,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 14,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Costo estimado: ${formatBs(estimatedNetCents)}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: statusFg,
                            ),
                          ),
                          if (estimatedGrossCents != estimatedNetCents)
                            Text(
                              'Bruto: ${formatBs(estimatedGrossCents)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: statusFg,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if ((widget.hasHiddenCommonPrepaid || _toggledCommonPrepaid) &&
                  widget.onReloadLots != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Card(
                    margin: EdgeInsets.zero,
                    color: semantic.warningBg,
                    child: SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 2,
                      ),
                      title: Text(
                        'Incluir saldo inicial prepagado común',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: semantic.warningFg,
                        ),
                      ),
                      subtitle: Text(
                        'Actívalo para ver y descontar saldo inicial sin propietario.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.warningFg,
                        ),
                      ),
                      value: _includeCommonPrepaid,
                      onChanged: _isReloadingLots ? null : _toggleCommonPrepaid,
                    ),
                  ),
                ),
              const Divider(height: 1),
              Flexible(
                child: _isReloadingLots
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        children: [
                          if (_lots.isEmpty)
                            Card(
                              color: colorScheme.surfaceContainerLow,
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Text(
                                  widget.hasHiddenCommonPrepaid &&
                                          !_includeCommonPrepaid
                                      ? 'No hay lotes pagados ni prepagados propios disponibles. Activa "Incluir saldo inicial prepagado común" arriba para usar el saldo común.'
                                      : widget.foreignBlockedLots.isNotEmpty
                                      ? 'No hay lotes elegibles para este productor. Revisa los lotes bloqueados de otros socios abajo.'
                                      : 'No hay lotes disponibles para este producto.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            )
                          else
                            for (var index = 0; index < _lots.length; index++) ...[
                              if (index > 0) const SizedBox(height: 10),
                              Builder(
                                builder: (context) {
                                  final lot = _lots[index];
                                  final parsed = _parseLotQty(lot);
                                  final exceeds =
                                      parsed != null && parsed > lot.quantity;
                                  final priceLabel = lot.isPrepaid
                                      ? 'Prepagado · neto Bs 0,00 (ref. Bs ${formatUnitCostBs(lot.unitCost)}/${widget.unit})'
                                      : 'Bs ${formatUnitCostBs(lot.unitCost)} / ${widget.unit}';

                                  return Card(
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Wrap(
                                            spacing: 8,
                                            runSpacing: 6,
                                            alignment:
                                                WrapAlignment.spaceBetween,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                lot.originLabel,
                                                style: theme
                                                    .textTheme
                                                    .titleSmall
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                              ),
                                              ApplicationStatusBadge(
                                                label:
                                                    'Disp: ${formatQuantityValue(lot.quantity, unit: widget.unit)}',
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Wrap(
                                            spacing: 12,
                                            runSpacing: 2,
                                            children: [
                                              if (lot.entryDate != null &&
                                                  lot.entryDate!.isNotEmpty)
                                                Text(
                                                  'Ingreso: ${lot.entryDate}',
                                                  style: theme
                                                      .textTheme
                                                      .bodySmall
                                                      ?.copyWith(
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                ),
                                              Text(
                                                priceLabel,
                                                style: theme.textTheme.bodySmall
                                                    ?.copyWith(
                                                      color: colorScheme
                                                          .onSurfaceVariant,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 10),
                                          Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Expanded(
                                                child: FieldDecimalInput(
                                                  controller:
                                                      _controllers[lot.lotId]!,
                                                  showDecimalKey: true,
                                                  decoration: InputDecoration(
                                                    labelText:
                                                        'Sacar (${widget.unit})',
                                                    hintText: '0',
                                                    errorText: parsed == null
                                                        ? 'Cantidad inválida'
                                                        : exceeds
                                                        ? 'Máx. ${formatQuantityValue(lot.quantity, unit: widget.unit)}'
                                                        : null,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 4,
                                                ),
                                                child: OutlinedButton(
                                                  style: OutlinedButton.styleFrom(
                                                    minimumSize: const Size(
                                                      48,
                                                      48,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 12,
                                                        ),
                                                  ),
                                                  onPressed: () => _useMax(lot),
                                                  child: const Text('Usar máx'),
                                                ),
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
                          if (widget.foreignBlockedLots.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              'Prepagado de otros socios (solo lectura)',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            for (final blocked in widget.foreignBlockedLots) ...[
                              Opacity(
                                opacity: 0.65,
                                child: Card(
                                  color: colorScheme.surfaceContainerLow,
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              blocked.originLabel,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                            ),
                                            ApplicationStatusBadge(
                                              icon: Icons.lock_outline,
                                              label:
                                                  'Bloqueado: pertenece a ${blocked.ownerName}',
                                              backgroundColor:
                                                  semantic.neutralBg,
                                              foregroundColor:
                                                  semantic.neutralFg,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Saldo: ${formatQuantityValue(blocked.quantity, unit: widget.unit)}'
                                          '${blocked.entryDate != null ? ' • Ingreso: ${blocked.entryDate}' : ''}',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                            ],
                          ],
                        ],
                      ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => Navigator.of(
                        context,
                      ).pop(const <ManualLotAllocation>[]),
                      child: const Text('Usar automático (FIFO)'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: canConfirm ? () => _confirm(allocations) : null,
                      child: const Text('Confirmar reparto'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reusable inline control rendered in application and seed-treatment line
/// cards to switch between automatic FIFO and manual note/lot selection.
class LotAllocationOriginSection extends StatelessWidget {
  const LotAllocationOriginSection({
    super.key,
    required this.unit,
    required this.targetQuantityScale4,
    required this.shortagePolicy,
    required this.manualAllocations,
    required this.manualLotMeta,
    required this.enabled,
    required this.onPickLots,
    required this.onResetFifo,
  });

  final String unit;
  final int targetQuantityScale4;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation> manualAllocations;
  final Map<String, ApplicationLotOption> manualLotMeta;
  final bool enabled;
  final VoidCallback onPickLots;
  final VoidCallback onResetFifo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = context.semanticColors;

    if (manualAllocations.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Origen: Automático (FIFO)',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              onPressed: enabled ? onPickLots : null,
              icon: const Icon(Icons.layers_outlined, size: 18),
              label: const Text('Elegir notas / lotes'),
            ),
          ],
        ),
      );
    }

    var manualSum = 0;
    final parts = <String>[];
    for (final entry in manualAllocations) {
      manualSum = ScaledDecimal.safeAdd(
        manualSum,
        entry.quantityScale4,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      final meta = manualLotMeta[entry.lotId];
      final pricePart = meta == null
          ? ''
          : meta.isPrepaid
          ? ' (prepagado)'
          : ' @ Bs ${formatUnitCostBs(meta.unitCost)}';
      parts.add(
        '${formatQuantityValue(entry.quantityScale4, unit: unit)}$pricePart',
      );
    }
    final isMismatch =
        manualSum != targetQuantityScale4 &&
        !(shortagePolicy == StockShortagePolicy.pendingInvoice &&
            manualSum < targetQuantityScale4);

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isMismatch ? semantic.warningBg : colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Manual: ${manualAllocations.length} '
            '${manualAllocations.length == 1 ? 'lote' : 'lotes'} · '
            '${parts.join(' + ')}',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: isMismatch
                  ? semantic.warningFg
                  : colorScheme.onPrimaryContainer,
            ),
          ),
          if (isMismatch) ...[
            const SizedBox(height: 4),
            Text(
              'El reparto suma ${formatQuantityValue(manualSum, unit: unit)} y la línea pide '
              '${formatQuantityValue(targetQuantityScale4, unit: unit)}. Ajusta el reparto o vuelve a FIFO.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: semantic.warningFg,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: enabled ? onPickLots : null,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Cambiar'),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: enabled ? onResetFifo : null,
                child: const Text('Volver a FIFO'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
