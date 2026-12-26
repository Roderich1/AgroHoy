import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/empty_state_view.dart';
import '../data/pending_shortages_repository.dart';
import 'bodega_providers.dart';

typedef _PendingOpenItemsKey = ({String campaignId, String productId});

final _openPendingItemsProvider = StreamProvider.autoDispose
    .family<List<OpenPendingItem>, _PendingOpenItemsKey>((ref, key) {
      return ref
          .watch(pendingShortagesRepositoryProvider)
          .watchOpenItems(key.campaignId, productId: key.productId);
    });

/// Opens the modal bottom sheet to settle open `PENDIENTE_FACTURA:` shortages
/// for [productId] in [campaignId] against an eligible warehouse stock lot.
Future<bool> showPendingSettlementSheet(
  BuildContext context, {
  required String campaignId,
  required String productId,
  required String productName,
  required String unit,
}) async {
  ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    useRootNavigator: true,
    builder: (_) => PendingSettlementSheet(
      campaignId: campaignId,
      productId: productId,
      productName: productName,
      unit: unit,
    ),
  );
  return result ?? false;
}

/// Modal bottom sheet allowing full or partial settlement of an open
/// pending-invoice consumption against an eligible stock lot.
class PendingSettlementSheet extends ConsumerStatefulWidget {
  const PendingSettlementSheet({
    super.key,
    required this.campaignId,
    required this.productId,
    required this.productName,
    required this.unit,
  });

  final String campaignId;
  final String productId;
  final String productName;
  final String unit;

  @override
  ConsumerState<PendingSettlementSheet> createState() =>
      _PendingSettlementSheetState();
}

class _PendingSettlementSheetState
    extends ConsumerState<PendingSettlementSheet> {
  final _formKey = GlobalKey<FormState>();
  final _quantityController = TextEditingController();

  String? _selectedMovementId;
  int? _lastSyncedOpenQuantity;
  bool _allowCommonPrepaid = false;
  bool _isLoadingLots = false;
  bool _isSaving = false;
  bool _syncScheduled = false;
  int _lotsRequestId = 0;

  List<ApplicationLotOption> _eligibleLots = const <ApplicationLotOption>[];
  String? _selectedLotId;
  String? _errorMessage;
  String? _lotsErrorMessage;

  _PendingOpenItemsKey get _itemsKey =>
      (campaignId: widget.campaignId, productId: widget.productId);

  @override
  void dispose() {
    _quantityController.dispose();
    super.dispose();
  }

  void _scheduleInitialSyncIfNeeded(List<OpenPendingItem> items) {
    if (_syncScheduled || _selectedMovementId != null || items.isEmpty) {
      return;
    }
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) {
        return;
      }
      final latest = ref.read(_openPendingItemsProvider(_itemsKey)).value;
      if (latest != null) {
        _applyOpenItemsUpdate(latest);
      }
    });
  }

  void _applyOpenItemsUpdate(List<OpenPendingItem> items) {
    if (!mounted) {
      return;
    }
    if (items.isEmpty) {
      if (_selectedMovementId != null || _eligibleLots.isNotEmpty) {
        setState(() {
          _selectedMovementId = null;
          _lastSyncedOpenQuantity = null;
          _eligibleLots = const <ApplicationLotOption>[];
          _selectedLotId = null;
          _lotsErrorMessage = null;
        });
      }
      return;
    }

    OpenPendingItem? current;
    if (_selectedMovementId != null) {
      for (final item in items) {
        if (item.movementId == _selectedMovementId) {
          current = item;
          break;
        }
      }
    }

    final target = current ?? items.first;
    final itemChanged = target.movementId != _selectedMovementId;
    final qtyChanged = _lastSyncedOpenQuantity != target.quantity;

    if (itemChanged || qtyChanged) {
      setState(() {
        _selectedMovementId = target.movementId;
        _lastSyncedOpenQuantity = target.quantity;
        _quantityController.text = ScaledDecimal.format(
          target.quantity,
          scale: ScaledDecimal.quantityScale,
          trimTrailingZeros: true,
        );
        _selectedLotId = null;
        _errorMessage = null;
        _lotsErrorMessage = null;
      });
      _reloadEligibleLots(target, quantityScale4: target.quantity);
    }
  }

  OpenPendingItem? _resolveSelectedItem(List<OpenPendingItem> items) {
    if (items.isEmpty) {
      return null;
    }
    if (_selectedMovementId != null) {
      for (final item in items) {
        if (item.movementId == _selectedMovementId) {
          return item;
        }
      }
    }
    return items.first;
  }

  void _selectPendingItem(OpenPendingItem item) {
    if (_isSaving || item.movementId == _selectedMovementId) {
      return;
    }
    setState(() {
      _selectedMovementId = item.movementId;
      _lastSyncedOpenQuantity = item.quantity;
      _quantityController.text = ScaledDecimal.format(
        item.quantity,
        scale: ScaledDecimal.quantityScale,
        trimTrailingZeros: true,
      );
      _selectedLotId = null;
      _errorMessage = null;
      _lotsErrorMessage = null;
    });
    _reloadEligibleLots(item, quantityScale4: item.quantity);
  }

  String? _validateQuantity(
    String? value, {
    required int maxQuantity,
    required String unit,
  }) {
    final raw = value?.trim() ?? '';
    if (raw.isEmpty) {
      return 'Ingresa la cantidad a liquidar.';
    }
    final parsedPositive = ScaledDecimal.tryParseLocale(
      raw,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    if (parsedPositive == null) {
      return 'Cantidad inválida (> 0, máx. 4 decimales).';
    }
    if (parsedPositive > maxQuantity) {
      final fullOpenText = formatScaledQuantity(maxQuantity, unit: unit);
      return 'Supera el pendiente abierto ($fullOpenText).';
    }
    return null;
  }

  int? _parseSettleQuantity(String raw, {required int maxQuantity}) {
    return ScaledDecimal.tryParseLocale(
      raw,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: maxQuantity,
    );
  }

  void _onQuantityChanged(String raw, OpenPendingItem item) {
    setState(() {
      _errorMessage = null;
      _lotsErrorMessage = null;
    });
    final parsed = _parseSettleQuantity(raw, maxQuantity: item.quantity);
    if (parsed == null) {
      _lotsRequestId += 1;
      setState(() {
        _isLoadingLots = false;
        _eligibleLots = const <ApplicationLotOption>[];
        _selectedLotId = null;
      });
      return;
    }
    _reloadEligibleLots(item, quantityScale4: parsed);
  }

  void _fillMaxQuantity(OpenPendingItem item) {
    if (_isSaving) {
      return;
    }
    final formatted = ScaledDecimal.format(
      item.quantity,
      scale: ScaledDecimal.quantityScale,
      trimTrailingZeros: true,
    );
    _quantityController.text = formatted;
    _onQuantityChanged(formatted, item);
  }

  void _onAllowCommonPrepaidChanged(bool value, OpenPendingItem item) {
    if (_isSaving) {
      return;
    }
    setState(() {
      _allowCommonPrepaid = value;
      _errorMessage = null;
      _lotsErrorMessage = null;
    });
    final parsed = _parseSettleQuantity(
      _quantityController.text,
      maxQuantity: item.quantity,
    );
    if (parsed != null) {
      _reloadEligibleLots(item, quantityScale4: parsed);
    }
  }

  Future<void> _reloadEligibleLots(
    OpenPendingItem item, {
    required int quantityScale4,
  }) async {
    final requestId = ++_lotsRequestId;
    setState(() {
      _isLoadingLots = true;
      _lotsErrorMessage = null;
    });

    try {
      final lots = await ref
          .read(pendingShortagesRepositoryProvider)
          .eligibleLotsForPending(
            movementId: item.movementId,
            quantity: quantityScale4,
            allowCommonPrepaid: _allowCommonPrepaid,
          );
      if (!mounted || requestId != _lotsRequestId) {
        return;
      }
      final keepSelection = lots.any((lot) => lot.lotId == _selectedLotId);
      setState(() {
        _isLoadingLots = false;
        _eligibleLots = lots;
        _selectedLotId = keepSelection
            ? _selectedLotId
            : (lots.isNotEmpty ? lots.first.lotId : null);
      });
    } catch (error) {
      if (!mounted || requestId != _lotsRequestId) {
        return;
      }
      setState(() {
        _isLoadingLots = false;
        _eligibleLots = const <ApplicationLotOption>[];
        _selectedLotId = null;
        _lotsErrorMessage = error is StockAllocationValidationException
            ? error.message
            : mapDatabaseErrorMessage(error);
      });
    }
  }

  Future<void> _submit(OpenPendingItem item) async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final settleQty = _parseSettleQuantity(
      _quantityController.text,
      maxQuantity: item.quantity,
    );
    if (settleQty == null) {
      setState(() {
        _errorMessage =
            'Ingresa una cantidad válida mayor a 0 y hasta '
            '${formatScaledQuantity(item.quantity, unit: item.unit)}.';
      });
      return;
    }
    if (_isLoadingLots) {
      return;
    }
    final targetLotId = _selectedLotId;
    if (targetLotId == null ||
        !_eligibleLots.any((lot) => lot.lotId == targetLotId)) {
      setState(() {
        _errorMessage = 'Selecciona un lote elegible para liquidar.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(pendingShortagesRepositoryProvider)
          .settlePendingShortage(
            movementId: item.movementId,
            targetLotId: targetLotId,
            quantity: settleQty,
            allowCommonPrepaid: _allowCommonPrepaid,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = _mapSettlementError(error);
        });
      }
    }
  }

  String _mapSettlementError(Object error) {
    if (error is InsufficientStockException) {
      return 'El lote seleccionado ya no tiene saldo suficiente.';
    }
    if (error is StockAllocationValidationException) {
      return error.message;
    }
    return mapDatabaseErrorMessage(error);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<List<OpenPendingItem>>>(
      _openPendingItemsProvider(_itemsKey),
      (_, next) {
        next.whenData(_applyOpenItemsUpdate);
      },
    );

    final openItemsAsync = ref.watch(_openPendingItemsProvider(_itemsKey));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return openItemsAsync.when(
      loading: () => const _SheetMessageScaffold(
        title: 'Liquidar pendiente',
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (error, _) => _SheetMessageScaffold(
        title: 'Liquidar pendiente',
        child: EmptyStateView(
          icon: Icons.error_outline,
          title: 'Error al cargar pendientes',
          message: mapDatabaseErrorMessage(error),
        ),
      ),
      data: (items) {
        if (items.isEmpty) {
          return _SheetMessageScaffold(
            title: 'Liquidar pendiente',
            child: EmptyStateView(
              icon: Icons.check_circle_outline,
              title: 'Sin pendientes abiertos',
              message:
                  'No quedan consumos pendientes de factura para '
                  '${widget.productName}.',
            ),
          );
        }

        _scheduleInitialSyncIfNeeded(items);
        final selectedItem = _resolveSelectedItem(items)!;
        final itemUnit = selectedItem.unit.isNotEmpty
            ? selectedItem.unit
            : widget.unit;

        var totalPendingScale4 = 0;
        for (final entry in items) {
          totalPendingScale4 = ScaledDecimal.safeAdd(
            totalPendingScale4,
            entry.quantity,
            minValue: 0,
            maxValue: ScaledDecimal.maxQuantityScale4,
          );
        }

        final fullOpenText = formatScaledQuantity(
          selectedItem.quantity,
          unit: itemUnit,
        );
        final parsedQty = _parseSettleQuantity(
          _quantityController.text,
          maxQuantity: selectedItem.quantity,
        );
        final quantityError = _validateQuantity(
          _quantityController.text,
          maxQuantity: selectedItem.quantity,
          unit: itemUnit,
        );
        final canSubmit =
            !_isSaving &&
            !_isLoadingLots &&
            quantityError == null &&
            parsedQty != null &&
            _lotsErrorMessage == null &&
            _selectedLotId != null &&
            _eligibleLots.any((lot) => lot.lotId == _selectedLotId);

        return _SettlementFormScaffold(
          title: 'Liquidar pendiente',
          saveLabel: 'Liquidar',
          formKey: _formKey,
          isSaving: _isSaving,
          errorMessage: _errorMessage,
          onSave: canSubmit ? () => _submit(selectedItem) : null,
          children: [
            Text(
              '${widget.productName} • Pendiente total: '
              '${formatScaledQuantity(totalPendingScale4, unit: itemUnit)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 14),
            if (items.length > 1) ...[
              Text(
                'Consumos pendientes (${items.length})',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _PendingItemOptionCard(
                  item: items[i],
                  unit: items[i].unit.isNotEmpty ? items[i].unit : widget.unit,
                  isSelected: items[i].movementId == selectedItem.movementId,
                  enabled: !_isSaving,
                  onTap: () => _selectPendingItem(items[i]),
                ),
              ],
            ] else
              _SinglePendingItemSummary(
                producerName: selectedItem.producerName,
                openQuantityLabel: fullOpenText,
              ),
            const SizedBox(height: 16),
            TextFormField(
              key: ValueKey<String>('pending-qty-${selectedItem.movementId}'),
              controller: _quantityController,
              enabled: !_isSaving,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: itemUnit.isEmpty
                    ? 'Cantidad a liquidar *'
                    : 'Cantidad a liquidar ($itemUnit) *',
                hintText: 'Ej. 2.50',
                suffixText: itemUnit.isEmpty ? null : itemUnit,
                helperText: 'Pendiente abierto: $fullOpenText',
                errorMaxLines: 2,
              ),
              onChanged: (value) => _onQuantityChanged(value, selectedItem),
              validator: (value) {
                final currentItems =
                    ref.read(_openPendingItemsProvider(_itemsKey)).value ??
                    const <OpenPendingItem>[];
                final currentItem =
                    _resolveSelectedItem(currentItems) ?? selectedItem;
                final currentUnit = currentItem.unit.isNotEmpty
                    ? currentItem.unit
                    : widget.unit;
                return _validateQuantity(
                  value,
                  maxQuantity: currentItem.quantity,
                  unit: currentUnit,
                );
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                label: Text('Todo ($fullOpenText)'),
                onPressed: _isSaving
                    ? null
                    : () => _fillMaxQuantity(selectedItem),
              ),
            ),
            const SizedBox(height: 4),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Usar prepagado común'),
              subtitle: const Text(
                'Incluir lotes prepagados de bodega común sin propietario',
              ),
              value: _allowCommonPrepaid,
              onChanged: _isSaving
                  ? null
                  : (value) =>
                        _onAllowCommonPrepaidChanged(value, selectedItem),
            ),
            const SizedBox(height: 12),
            Text(
              'Lotes elegibles',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (_isLoadingLots)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_lotsErrorMessage != null)
              Text(
                _lotsErrorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              )
            else if (parsedQty == null)
              Text(
                'Ingresa una cantidad válida hasta $fullOpenText para consultar '
                'los lotes elegibles.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else if (_eligibleLots.isEmpty)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: Text(
                  _allowCommonPrepaid
                      ? 'No hay lotes elegibles con al menos '
                            '${formatScaledQuantity(parsedQty, unit: itemUnit)} '
                            'disponibles. Reduce la cantidad para liquidar '
                            'parcialmente.'
                      : 'No hay lotes elegibles con al menos '
                            '${formatScaledQuantity(parsedQty, unit: itemUnit)} '
                            'disponibles. Reduce la cantidad o activa '
                            '"Usar prepagado común".',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Column(
                children: [
                  for (var i = 0; i < _eligibleLots.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    _EligibleLotOptionCard(
                      option: _eligibleLots[i],
                      unit: itemUnit,
                      isSelected: _eligibleLots[i].lotId == _selectedLotId,
                      enabled: !_isSaving,
                      onTap: () {
                        setState(() {
                          _selectedLotId = _eligibleLots[i].lotId;
                          _errorMessage = null;
                        });
                      },
                    ),
                  ],
                ],
              ),
          ],
        );
      },
    );
  }
}

class _SettlementSheetHeader extends StatelessWidget {
  const _SettlementSheetHeader({required this.title, required this.onClose});

  final String title;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        IconButton(
          tooltip: 'Cerrar',
          onPressed: onClose,
          icon: const Icon(Icons.close),
        ),
      ],
    );
  }
}

class _SettlementFormScaffold extends StatelessWidget {
  const _SettlementFormScaffold({
    required this.title,
    required this.formKey,
    required this.children,
    required this.onSave,
    this.saveLabel = 'Liquidar',
    this.isSaving = false,
    this.errorMessage,
  });

  final String title;
  final GlobalKey<FormState> formKey;
  final List<Widget> children;
  final VoidCallback? onSave;
  final String saveLabel;
  final bool isSaving;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
        child: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SettlementSheetHeader(
                  title: title,
                  onClose: isSaving
                      ? null
                      : () => Navigator.of(context).pop(false),
                ),
                const SizedBox(height: 16),
                if (errorMessage != null) ...[
                  Container(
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
                            errorMessage!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                ...children,
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: isSaving
                            ? null
                            : () => Navigator.of(context).pop(false),
                        child: const Text('Cancelar'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: isSaving ? null : onSave,
                        child: isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(saveLabel),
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

class _SheetMessageScaffold extends StatelessWidget {
  const _SheetMessageScaffold({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SettlementSheetHeader(
                title: title,
                onClose: () => Navigator.of(context).pop(false),
              ),
              const SizedBox(height: 12),
              child,
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cerrar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SinglePendingItemSummary extends StatelessWidget {
  const _SinglePendingItemSummary({
    required this.producerName,
    required this.openQuantityLabel,
  });

  final String producerName;
  final String openQuantityLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Text(
            'Productor: $producerName',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            'Pendiente abierto: $openQuantityLabel',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.error,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _PendingItemOptionCard extends StatelessWidget {
  const _PendingItemOptionCard({
    required this.item,
    required this.unit,
    required this.isSelected,
    required this.enabled,
    required this.onTap,
  });

  final OpenPendingItem item;
  final String unit;
  final bool isSelected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final openLabel = formatScaledQuantity(item.quantity, unit: unit);

    return Card(
      margin: EdgeInsets.zero,
      color: isSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.45)
          : colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isSelected ? colorScheme.primary : colorScheme.outlineVariant,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                isSelected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.producerName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Pendiente abierto: $openLabel',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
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

class _EligibleLotOptionCard extends StatelessWidget {
  const _EligibleLotOptionCard({
    required this.option,
    required this.unit,
    required this.isSelected,
    required this.enabled,
    required this.onTap,
  });

  final ApplicationLotOption option;
  final String unit;
  final bool isSelected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final availableLabel = formatScaledQuantity(option.quantity, unit: unit);
    final priceLabel =
        'Bs ${formatUnitCostBs(option.unitCost)}'
        '${unit.isNotEmpty ? '/$unit' : ''}';

    return Card(
      margin: EdgeInsets.zero,
      color: isSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.45)
          : colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isSelected ? colorScheme.primary : colorScheme.outlineVariant,
          width: isSelected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  isSelected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  color: isSelected
                      ? colorScheme.primary
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          option.originLabel,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (option.isPrepaid)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Prepagado',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onPrimaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      children: [
                        Text(
                          'Disponible: $availableLabel',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          'Precio: $priceLabel',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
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
