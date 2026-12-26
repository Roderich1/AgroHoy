import 'package:flutter/material.dart';

import 'field_feedback.dart';

/// Displays a clear confirmation dialog when the user attempts to leave a form
/// containing unsaved edits. Returns `true` only when discarding is confirmed.
Future<bool> confirmDiscardChanges(BuildContext context) async {
  final colorScheme = Theme.of(context).colorScheme;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('¿Descartar cambios?'),
      content: const Text(
        'Tienes datos sin guardar en este formulario. Si sales ahora, se perderán.',
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Seguir editando'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            backgroundColor: colorScheme.error,
            foregroundColor: colorScheme.onError,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Descartar'),
        ),
      ],
    ),
  );
  final confirmed = result == true;
  if (confirmed) {
    triggerWarningHaptic();
  }
  return confirmed;
}

/// Helper for explicit `Cancelar` / `Icons.close` buttons inside form sheets.
/// Pops immediately when clean; asks for confirmation when [isDirty] is true.
Future<void> closeFormSheet(
  BuildContext context, {
  required bool isDirty,
  required bool isSaving,
  Object? popResult,
}) async {
  if (isSaving) {
    return;
  }
  if (!isDirty) {
    Navigator.of(context).pop(popResult);
    return;
  }
  final discard = await confirmDiscardChanges(context);
  if (discard && context.mounted) {
    Navigator.of(context).pop(popResult);
  }
}

/// Guards a form sheet against accidental back-gesture, barrier-tap, or
/// drag-down dismissal when [isDirty] is true or while [isSaving] is true.
class DirtyFormGuard extends StatefulWidget {
  const DirtyFormGuard({
    super.key,
    required this.isDirty,
    required this.isSaving,
    required this.child,
    this.onDiscardConfirmed,
    this.discardResult,
  });

  final bool isDirty;
  final bool isSaving;
  final Widget child;
  final VoidCallback? onDiscardConfirmed;
  final Object? discardResult;

  @override
  State<DirtyFormGuard> createState() => _DirtyFormGuardState();
}

class _DirtyFormGuardState extends State<DirtyFormGuard> {
  bool _isConfirming = false;

  Future<void> _handlePopInvoked(bool didPop, Object? result) async {
    if (didPop || widget.isSaving || !widget.isDirty || _isConfirming) {
      return;
    }
    _isConfirming = true;
    try {
      final discard = await confirmDiscardChanges(context);
      if (discard && mounted) {
        widget.onDiscardConfirmed?.call();
        Navigator.of(context).pop(widget.discardResult);
      }
    } finally {
      _isConfirming = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.isDirty && !widget.isSaving,
      onPopInvokedWithResult: _handlePopInvoked,
      child: widget.child,
    );
  }
}
