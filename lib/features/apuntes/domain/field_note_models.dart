/// Lifecycle states for quick field notes (`apuntes_campo`).
abstract final class FieldNoteStates {
  static const String pendiente = 'PENDIENTE';
  static const String convertido = 'CONVERTIDO';
  static const String descartado = 'DESCARTADO';
}

/// Supported target record types when converting a field note.
abstract final class FieldNoteDestinations {
  static const String compra = 'COMPRA';
  static const String costoOperativo = 'COSTO_OPERATIVO';
  static const String caja = 'CAJA';
}

/// Prefill payload and atomic confirmation callback passed into destination
/// forms when converting a quick field note.
final class FieldNotePrefill {
  const FieldNotePrefill({
    required this.noteId,
    required this.date,
    required this.note,
    this.estimatedAmountCents,
    this.photoPath,
    required this.confirm,
  });

  final String noteId;
  final String date;
  final String note;
  final int? estimatedAmountCents;
  final String? photoPath;

  /// Runs [save] and marks the source field note as `CONVERTIDO` inside the
  /// same atomic database transaction.
  final Future<String> Function(Future<String> Function() save) confirm;
}
