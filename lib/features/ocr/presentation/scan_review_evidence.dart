import 'package:flutter/material.dart';

import '../../../core/theme/app_semantic_colors.dart';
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
