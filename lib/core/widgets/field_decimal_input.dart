import 'package:flutter/material.dart';

import '../utils/decimal_expression_evaluator.dart';

/// An exact decimal text field with an optional separator key for keyboards
/// that omit it and optional inline quick-math evaluation (`4*20` -> `80`).
/// Parsing and range validation remain with the caller.
class FieldDecimalInput extends StatelessWidget {
  const FieldDecimalInput({
    super.key,
    required this.controller,
    required this.decoration,
    this.enabled = true,
    this.validator,
    this.showDecimalKey = false,
    this.enableQuickMath = true,
  });

  final TextEditingController controller;
  final InputDecoration decoration;
  final bool enabled;
  final FormFieldValidator<String>? validator;
  final bool showDecimalKey;
  final bool enableQuickMath;

  void _insertDecimalSeparator() {
    final value = controller.value;
    // Never rewrite an IME composition or a number pasted with separators.
    if (!value.composing.isCollapsed ||
        value.text.contains('.') ||
        value.text.contains(',')) {
      return;
    }
    final selection = value.selection;
    final hasSelection =
        selection.isValid && selection.end <= value.text.length;
    final start = hasSelection ? selection.start : value.text.length;
    final end = hasSelection ? selection.end : value.text.length;
    final insertion = start == 0 ? '0,' : ',';
    controller.value = TextEditingValue(
      text: value.text.replaceRange(start, end, insertion),
      selection: TextSelection.collapsed(offset: start + insertion.length),
    );
  }

  void _applyEvaluation(String result) {
    controller.value = TextEditingValue(
      text: result,
      selection: TextSelection.collapsed(offset: result.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(!showDecimalKey || decoration.suffixIcon == null);
    final field = TextFormField(
      controller: controller,
      enabled: enabled,
      decoration: showDecimalKey
          ? decoration.copyWith(
              suffixIcon: IconButton(
                tooltip: 'Insertar separador decimal',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: enabled ? _insertDecimalSeparator : null,
                icon: const Text(',', style: TextStyle(fontSize: 20)),
              ),
            )
          : decoration,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      validator: validator,
      onFieldSubmitted: enableQuickMath
          ? (value) {
              final evaluated = evaluateDecimalExpression(value);
              if (evaluated != null && enabled) {
                _applyEvaluation(evaluated);
              }
            }
          : null,
    );
    if (!enableQuickMath) {
      return field;
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final evaluated = enabled
                ? evaluateDecimalExpression(value.text)
                : null;
            if (evaluated == null) {
              return const SizedBox.shrink();
            }
            return Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Semantics(
                  button: true,
                  label: 'Calcular expresión',
                  child: Tooltip(
                    message: 'Calcular expresión',
                    child: ActionChip(
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      avatar: const Icon(Icons.calculate_outlined, size: 18),
                      label: Text('= $evaluated'),
                      onPressed: () => _applyEvaluation(evaluated),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Applies a recent value only after the user taps and only into an empty field.
class RecentDecimalSuggestion extends StatelessWidget {
  const RecentDecimalSuggestion({
    super.key,
    required this.controller,
    required this.label,
    required this.formattedValue,
  });

  final TextEditingController controller;
  final String label;
  final String formattedValue;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) => value.text.trim().isNotEmpty
          ? const SizedBox.shrink()
          : TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () {
                if (controller.text.trim().isNotEmpty) return;
                controller.value = TextEditingValue(
                  text: formattedValue,
                  selection: TextSelection.collapsed(
                    offset: formattedValue.length,
                  ),
                );
              },
              child: Text('$label: $formattedValue'),
            ),
    );
  }
}
