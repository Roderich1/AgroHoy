import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/database_error_mapper.dart';
import '../../../core/widgets/field_decimal_input.dart';
import 'compras_providers.dart';

/// Opens a dialog to register an exact-quantity return for a purchase line item.
Future<bool> showReturnItemDialog(
  BuildContext context, {
  required NotaCompraItem item,
  required Producto product,
  required String noteNumber,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _ReturnItemDialog(item: item, product: product, noteNumber: noteNumber),
  );
  return result ?? false;
}

class _ReturnItemDialog extends ConsumerStatefulWidget {
  const _ReturnItemDialog({
    required this.item,
    required this.product,
    required this.noteNumber,
  });

  final NotaCompraItem item;
  final Producto product;
  final String noteNumber;

  @override
  ConsumerState<_ReturnItemDialog> createState() => _ReturnItemDialogState();
}

class _ReturnItemDialogState extends ConsumerState<_ReturnItemDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _qtyController;
  bool _isSaving = false;
  String? _errorMessage;

  int get _remainingQty => ScaledDecimal.safeSubtract(
    widget.item.cantidadComprada,
    widget.item.cantidadDevuelta,
    minValue: 0,
    maxValue: ScaledDecimal.maxQuantityScale4,
  );

  @override
  void initState() {
    super.initState();
    _qtyController = TextEditingController(
      text: formatQuantityValue(_remainingQty),
    );
  }

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final remaining = _remainingQty;
    final parsedQty = ScaledDecimal.tryParse(
      _qtyController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: remaining,
    );
    if (parsedQty == null) {
      setState(() {
        _errorMessage =
            'Ingresa una cantidad exacta mayor a 0 y hasta ${formatQuantityValue(remaining)} ${widget.product.unidad}.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(comprasRepositoryProvider)
          .registerReturn(widget.item.id, quantity: parsedQty);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = _mapReturnError(error);
        });
      }
    }
  }

  String _mapReturnError(Object error) {
    final text = error.toString();
    if (text.contains('exceeds available lot stock')) {
      return 'La devolución supera el stock disponible en el lote (parte ya fue aplicado).';
    }
    if (text.contains('exceeds remaining purchased quantity')) {
      return 'La cantidad excede el saldo pendiente de la línea.';
    }
    return mapDatabaseErrorMessage(error);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final remainingLabel = formatQuantityValue(_remainingQty);

    return AlertDialog(
      title: const Text('Registrar devolución'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.product.nombreCanonico} • Nota ${widget.noteNumber}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Saldo disponible para devolver: $remainingLabel ${widget.product.unidad}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextFormField(
                controller: _qtyController,
                enabled: !_isSaving,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Cantidad a devolver (${widget.product.unidad}) *',
                  suffixText: widget.product.unidad,
                ),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  if (raw.isEmpty) {
                    return 'Ingresa la cantidad a devolver.';
                  }
                  final parsed = ScaledDecimal.tryParse(
                    raw,
                    scale: ScaledDecimal.quantityScale,
                    minValue: 1,
                    maxValue: _remainingQty,
                  );
                  if (parsed == null) {
                    return 'Cantidad inválida (máx. 4 decimales, hasta $remainingLabel).';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  label: Text(
                    'Todo ($remainingLabel ${widget.product.unidad})',
                  ),
                  onPressed: _isSaving
                      ? null
                      : () {
                          _qtyController.text = remainingLabel;
                        },
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _isSaving ? null : _submit,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Confirmar devolución'),
        ),
      ],
    );
  }
}

/// Opens a dialog to revert a previously registered partial or total return.
Future<bool> showRevertReturnDialog(
  BuildContext context, {
  required NotaCompraItem item,
  required Producto product,
  required String noteNumber,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _RevertReturnDialog(
      item: item,
      product: product,
      noteNumber: noteNumber,
    ),
  );
  return result ?? false;
}

class _RevertReturnDialog extends ConsumerStatefulWidget {
  const _RevertReturnDialog({
    required this.item,
    required this.product,
    required this.noteNumber,
  });

  final NotaCompraItem item;
  final Producto product;
  final String noteNumber;

  @override
  ConsumerState<_RevertReturnDialog> createState() =>
      _RevertReturnDialogState();
}

class _RevertReturnDialogState extends ConsumerState<_RevertReturnDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _qtyController;
  final TextEditingController _reasonController = TextEditingController();
  bool _isSaving = false;
  String? _errorMessage;

  int get _returnedQty => widget.item.cantidadDevuelta;

  @override
  void initState() {
    super.initState();
    _qtyController = TextEditingController(
      text: formatQuantityValue(_returnedQty),
    );
  }

  @override
  void dispose() {
    _qtyController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    final returned = _returnedQty;
    final parsedQty = ScaledDecimal.tryParseLocale(
      _qtyController.text,
      scale: ScaledDecimal.quantityScale,
      minValue: 1,
      maxValue: returned,
    );
    if (parsedQty == null) {
      setState(() {
        _errorMessage =
            'Ingresa una cantidad exacta mayor a 0 y hasta ${formatQuantityValue(returned)} ${widget.product.unidad}.';
      });
      return;
    }
    final reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      setState(() {
        _errorMessage = 'Ingresa el motivo de la reversa.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(comprasRepositoryProvider)
          .revertReturn(widget.item.id, quantity: parsedQty, reason: reason);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMessage = _mapRevertReturnError(error);
        });
      }
    }
  }

  String _mapRevertReturnError(Object error) {
    final lower = error.toString().toLowerCase();
    if (lower.contains('supera lo devuelto')) {
      return 'La cantidad a revertir supera lo devuelto actualmente en esta línea.';
    }
    if (lower.contains('supera la cantidad inicial')) {
      return 'La reversa supera la cantidad inicial del lote de stock.';
    }
    return mapDatabaseErrorMessage(error);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final returnedLabel = formatQuantityValue(_returnedQty);

    return AlertDialog(
      title: const Text('Revertir devolución'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${widget.product.nombreCanonico} • Nota ${widget.noteNumber}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Devuelto actualmente: $returnedLabel ${widget.product.unidad}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              FieldDecimalInput(
                controller: _qtyController,
                enabled: !_isSaving,
                decoration: InputDecoration(
                  labelText: 'Cantidad a revertir (${widget.product.unidad}) *',
                  suffixText: widget.product.unidad,
                ),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  if (raw.isEmpty) {
                    return 'Ingresa la cantidad a revertir.';
                  }
                  final parsed = ScaledDecimal.tryParseLocale(
                    raw,
                    scale: ScaledDecimal.quantityScale,
                    minValue: 1,
                    maxValue: _returnedQty,
                  );
                  if (parsed == null) {
                    return 'Cantidad inválida (máx. 4 decimales, hasta $returnedLabel).';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: ActionChip(
                  label: Text(
                    'Todo ($returnedLabel ${widget.product.unidad})',
                  ),
                  onPressed: _isSaving
                      ? null
                      : () {
                          _qtyController.text = returnedLabel;
                        },
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reasonController,
                enabled: !_isSaving,
                maxLength: 200,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Motivo de la reversa *',
                  hintText: 'Ej. Devolución cargada por error',
                ),
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) {
                    return 'Ingresa el motivo de la reversa.';
                  }
                  if (trimmed.length > 200) {
                    return 'Máximo 200 caracteres.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 4),
              Text(
                'Nota: Si se registró un reembolso en Caja Común, ajústalo manualmente.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _isSaving ? null : _submit,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Confirmar reversa'),
        ),
      ],
    );
  }
}
