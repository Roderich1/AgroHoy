import 'package:flutter/material.dart';

import '../../../core/theme/app_semantic_colors.dart';
import '../domain/scan_extraction.dart';
import 'scan_queue_sheet.dart';

/// Only uncertain or arithmetically inconsistent fields receive a warning color.
class ScanReviewEvidence extends StatelessWidget {
  const ScanReviewEvidence({super.key, required this.review});
  final QueuedScanReview review;

  static const _labels = {
    'number': 'Número',
    'supplier': 'Proveedor',
    'industry': 'Industria',
    'date': 'Fecha',
    'currency': 'Moneda',
    'exchangeRate': 'Tipo de cambio',
    'total': 'Total impreso',
    'paymentDate': 'Fecha de pago',
    'notes': 'Anotación',
    'label': 'Producto',
    'quantity': 'Cantidad',
    'unitPrice': 'Precio',
    'subtotal': 'Subtotal',
    'guide': 'Guía',
    'plate': 'Placa',
    'netWeight': 'Peso neto',
    'discountWeight': 'Descuento de peso',
    'liquidWeight': 'Peso líquido',
    'producer': 'Productor',
  };

  static const _uncertainLineLabels = {
    'label': 'Producto incierto',
    'quantity': 'Cantidad incierta',
    'unitPrice': 'Precio incierto',
    'subtotal': 'Subtotal incierto',
    'currency': 'Moneda incierta',
    'notes': 'Notas inciertas',
    'guide': 'Guía incierta',
    'plate': 'Placa incierta',
    'netWeight': 'Peso neto incierto',
    'discountWeight': 'Descuento incierto',
    'liquidWeight': 'Peso líquido incierto',
    'producer': 'Productor incierto',
  };

  /// Returns deduplicated Spanish warning messages for one extracted line,
  /// combining uncertain fields and arithmetic audit flags for `lines.$lineIndex.*`.
  static List<String> lineWarnings(ScanExtraction extraction, int lineIndex) {
    final prefix = 'lines.$lineIndex.';
    final warnings = <String>[];
    final seen = <String>{};
    final arithmetic = extraction.audit();

    for (final entry in arithmetic.entries) {
      if (!entry.key.startsWith(prefix)) continue;
      final field = entry.key.substring(prefix.length);
      final label = _labels[field] ?? field;
      final message = '$label: ${entry.value}';
      if (seen.add(message)) {
        warnings.add(message);
      }
    }

    for (final path in extraction.uncertain) {
      if (!path.startsWith(prefix) || arithmetic.containsKey(path)) continue;
      final field = path.substring(prefix.length);
      final label = _uncertainLineLabels[field] ?? '${_labels[field] ?? field} incierto';
      if (seen.add(label)) {
        warnings.add(label);
      }
    }

    return List<String>.unmodifiable(warnings);
  }

  @override
  Widget build(BuildContext context) {
    final extracted = review.extraction;
    final arithmetic = extracted.audit();
    final flags = <String>{...extracted.uncertain, ...arithmetic.keys};
    final colors = context.semanticColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ScanPhotoViewer(pages: review.pages),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Revisa el comprobante y corrige el formulario antes de confirmar.',
          ),
        ),
        for (final path in flags)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ColoredBox(
              color: arithmetic.containsKey(path)
                  ? colors.dangerBg
                  : colors.warningBg,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  '${_fieldLabel(path)}: ${arithmetic[path] ?? 'Lectura incierta'}',
                  style: TextStyle(
                    color: arithmetic.containsKey(path)
                        ? colors.dangerFg
                        : colors.warningFg,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _fieldLabel(String path) {
    final pieces = path.split('.');
    final label = _labels[pieces.last] ?? 'Campo';
    final index = pieces.length > 2 ? int.tryParse(pieces[1]) : null;
    return index == null ? label : 'Fila ${index + 1} · $label';
  }
}
