import '../../../core/utils/scaled_decimal.dart';
import '../../ventas/domain/sale_audit.dart' show computeGrainTotalCents;

/// Untrusted OCR suggestions, never a persisted purchase or sale.
final class ScanExtraction {
  ScanExtraction._(this.kind, this.header, this.lines, this.uncertain);

  static const kinds = {'purchase', 'grain', 'quick_expense'};
  static const headerKeys = {
    'number',
    'supplier',
    'industry',
    'date',
    'currency',
    'exchangeRate',
    'total',
    'paymentDate',
    'notes',
  };
  static const lineKeys = {
    'label',
    'quantity',
    'unitPrice',
    'subtotal',
    'currency',
    'notes',
    'guide',
    'plate',
    'netWeight',
    'discountWeight',
    'liquidWeight',
    'producer',
  };
  static const _maxLineCount = 250;
  static const _maxTextLength = 512;
  static final _decimal = RegExp(r'^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$');
  static final _linePath = RegExp(r'^lines\.(0|[1-9][0-9]*)\.([A-Za-z]+)$');

  final String kind;
  final Map<String, String?> header;
  final List<Map<String, String?>> lines;
  final Set<String> uncertain;

  factory ScanExtraction.fromJson(Map<String, Object?> json) {
    _requireKeys(json, const {'kind', 'header', 'lines', 'uncertain'});
    final kind = json['kind'];
    if (kind is! String || !kinds.contains(kind)) {
      throw const FormatException('Invalid scan kind.');
    }
    final header = _fields(json['header'], headerKeys);
    final rawLines = json['lines'];
    if (rawLines is! List || rawLines.length > _maxLineCount) {
      throw const FormatException('Invalid scan lines.');
    }
    final lines = List<Map<String, String?>>.unmodifiable(
      rawLines.map((row) => _fields(row, lineKeys)),
    );
    final rawPaths = json['uncertain'];
    if (rawPaths is! List ||
        rawPaths.length > headerKeys.length + lines.length * lineKeys.length) {
      throw const FormatException('Invalid confidence paths.');
    }
    final uncertain = <String>{};
    for (final path in rawPaths) {
      if (path is! String ||
          !_validPath(path, lines.length) ||
          !uncertain.add(path)) {
        throw const FormatException('Invalid confidence path.');
      }
    }
    return ScanExtraction._(kind, header, lines, Set.unmodifiable(uncertain));
  }

  Map<String, Object?> toJson() => {
    'kind': kind,
    'header': header,
    'lines': lines,
    'uncertain': uncertain.toList(growable: false),
  };

  /// Audits input without rounding intermediate values or modifying the draft.
  /// A line currency defaults to the document currency only when omitted.
  Map<String, String> audit() {
    final warnings = <String, String>{};
    final purchase = kind == 'purchase';
    final isQuickExpense = kind == 'quick_expense';
    final allowsUsd = purchase || isQuickExpense;
    final documentCurrency = header['currency'] ?? (allowsUsd ? null : 'BOB');
    final validDocCurrency = allowsUsd
        ? _isCurrency(documentCurrency)
        : documentCurrency == 'BOB';
    if (!validDocCurrency) {
      warnings['header.currency'] = 'Revisa la moneda del comprobante.';
    }

    final totalText = header['total'];
    final printedTotal = isQuickExpense && totalText == null && lines.isNotEmpty
        ? null
        : _readDecimal(
            warnings,
            'header.total',
            totalText,
            scale: 2,
            max: ScaledDecimal.maxCentsScale2,
            min: allowsUsd ? 0 : -ScaledDecimal.maxCentsScale2,
          );
    int? rate;
    final rateText = header['exchangeRate'];
    if (allowsUsd && rateText != null) {
      rate = _readDecimal(
        warnings,
        'header.exchangeRate',
        rateText,
        scale: 4,
        max: ScaledDecimal.maxPriceScale4,
        min: 1,
      );
    }

    var subtotalSum = BigInt.zero;
    var canSum = lines.isNotEmpty && validDocCurrency;
    for (var i = 0; i < lines.length; i++) {
      final row = lines[i];
      final path = 'lines.$i';
      final printedSubtotal = isQuickExpense && row['subtotal'] == null
          ? null
          : _readDecimal(
              warnings,
              '$path.subtotal',
              row['subtotal'],
              scale: 2,
              max: ScaledDecimal.maxCentsScale2,
              min: -ScaledDecimal.maxCentsScale2,
            );
      final price = isQuickExpense && row['unitPrice'] == null
          ? null
          : _readDecimal(
              warnings,
              '$path.unitPrice',
              row['unitPrice'],
              scale: 4,
              max: ScaledDecimal.maxPriceScale4,
              min: 0,
            );

      final quantity = purchase
          ? _readDecimal(
              warnings,
              '$path.quantity',
              row['quantity'],
              scale: 4,
              max: ScaledDecimal.maxQuantityScale4,
              min: -ScaledDecimal.maxQuantityScale4,
              nonzero: true,
            )
          : isQuickExpense
          ? (row['quantity'] == null
                ? null
                : _readDecimal(
                    warnings,
                    '$path.quantity',
                    row['quantity'],
                    scale: 4,
                    max: ScaledDecimal.maxQuantityScale4,
                    min: -ScaledDecimal.maxQuantityScale4,
                    nonzero: true,
                  ))
          : _auditGrainWeights(warnings, path, row);
      if (price != null && quantity != null && printedSubtotal != null) {
        try {
          final expected = allowsUsd
              ? ScaledDecimal.multiplyAndRescale(
                  a: quantity,
                  aScale: 4,
                  b: price,
                  bScale: 4,
                  targetScale: 2,
                  minValue: -ScaledDecimal.maxCentsScale2,
                  maxValue: ScaledDecimal.maxCentsScale2,
                )
              : computeGrainTotalCents(
                  liquidKgScale4: quantity,
                  pricePerTonneScale4: price,
                );
          if (printedSubtotal != expected) {
            warnings['$path.subtotal'] =
                'No coincide con la cantidad por el precio.';
          }
        } on RangeError {
          warnings['$path.subtotal'] = 'El subtotal excede el rango admitido.';
        }
      }

      final lineCurrency = row['currency'] ?? documentCurrency;
      final validLineCurrency = allowsUsd
          ? _isCurrency(lineCurrency)
          : lineCurrency == 'BOB';
      if (!validLineCurrency) {
        warnings['$path.currency'] = 'Revisa la moneda de esta línea.';
      }
      if (printedSubtotal == null || !validLineCurrency || !validDocCurrency) {
        canSum = false;
        continue;
      }
      final amount = BigInt.from(printedSubtotal);
      if (lineCurrency == documentCurrency) {
        subtotalSum += amount;
      } else if (rate != null) {
        final factor = ScaledDecimal.pow10(4);
        final rateInt = BigInt.from(rate);
        subtotalSum += lineCurrency == 'USD'
            ? _divideRounded(amount * rateInt, factor)
            : _divideRounded(amount * factor, rateInt);
      } else {
        warnings['header.exchangeRate'] =
            'Se requiere un tipo de cambio válido.';
        canSum = false;
      }
    }
    if (printedTotal != null && !(isQuickExpense && lines.isEmpty)) {
      if (!canSum) {
        warnings['header.total'] =
            'No se puede verificar el total con estas líneas.';
      } else if (BigInt.from(printedTotal) != subtotalSum) {
        warnings['header.total'] = 'No coincide con la suma de los subtotales.';
      }
    }
    return Map.unmodifiable(warnings);
  }

  static int? _auditGrainWeights(
    Map<String, String> warnings,
    String path,
    Map<String, String?> row,
  ) {
    const max = ScaledDecimal.maxQuantityScale4;
    final net = _readDecimal(
      warnings,
      '$path.netWeight',
      row['netWeight'],
      scale: 4,
      max: max,
      min: -max,
      nonzero: true,
    );
    final discount = _readDecimal(
      warnings,
      '$path.discountWeight',
      row['discountWeight'],
      scale: 4,
      max: max,
      min: 0,
    );
    final liquid = _readDecimal(
      warnings,
      '$path.liquidWeight',
      row['liquidWeight'],
      scale: 4,
      max: max,
      min: -max,
    );
    if (net != null && discount != null && liquid != null) {
      // Negative net weights represent a signed correction, not a new trip.
      if ((net < 0 && discount != 0) || (net > 0 && discount > net)) {
        warnings['$path.discountWeight'] =
            'El descuento no es válido para ese peso.';
      } else if (net - discount != liquid) {
        warnings['$path.liquidWeight'] =
            'No coincide con el peso neto menos el descuento.';
      }
    }
    return liquid;
  }

  static int? _readDecimal(
    Map<String, String> warnings,
    String path,
    String? value, {
    required int scale,
    required int min,
    required int max,
    bool nonzero = false,
  }) {
    final number = value != null && _decimal.hasMatch(value)
        ? ScaledDecimal.tryParse(
            value,
            scale: scale,
            minValue: min,
            maxValue: max,
          )
        : null;
    if (number == null || (nonzero && number == 0)) {
      warnings[path] = value == null || value.isEmpty
          ? 'Falta este importe o cantidad.'
          : 'Revisa el número y su precisión.';
      return null;
    }
    return number;
  }

  static bool _isCurrency(String? value) => value == 'USD' || value == 'BOB';

  static bool _validPath(String path, int lineCount) {
    if (path.startsWith('header.')) {
      return headerKeys.contains(path.substring(7));
    }
    final match = _linePath.firstMatch(path);
    if (match == null) return false;
    final line = int.tryParse(match.group(1)!);
    return line != null &&
        line < lineCount &&
        lineKeys.contains(match.group(2));
  }

  static Map<String, String?> _fields(Object? value, Set<String> keys) {
    if (value is! Map) {
      throw const FormatException('Invalid scan fields.');
    }
    _requireKeys(value, keys);
    final decoded = <String, String?>{};
    for (final key in keys) {
      final field = value[key];
      if (field != null &&
          (field is! String || field.length > _maxTextLength)) {
        throw const FormatException('Invalid scan field value.');
      }
      decoded[key] = field as String?;
    }
    return Map.unmodifiable(decoded);
  }

  static void _requireKeys(Map map, Set<String> keys) {
    if (map.length != keys.length || !map.keys.every(keys.contains)) {
      throw const FormatException('Invalid scan object shape.');
    }
  }

  static BigInt _divideRounded(BigInt value, BigInt divisor) {
    final absolute =
        (value.abs() * BigInt.two + divisor) ~/ (divisor * BigInt.two);
    return value.isNegative ? -absolute : absolute;
  }
}
