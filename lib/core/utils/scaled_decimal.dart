/// Exact fixed-point scaled decimal arithmetic and formatting without floating point.
///
/// Storage scales match `schema.drift`:
/// - Areas (hectares) and monetary totals (cents): scale 2 (`10^2`)
/// - Quantities, unit prices, and exchange rates: scale 4 (`10^4`)
/// - Application doses per hectare: scale 6 (`10^6`)
class ScaledDecimal implements Comparable<ScaledDecimal> {
  const ScaledDecimal(this.raw, {required this.scale})
    : assert(scale >= 0, 'Scale must be non-negative');

  const ScaledDecimal.area(this.raw) : scale = areaScale;
  const ScaledDecimal.cents(this.raw) : scale = centsScale;
  const ScaledDecimal.quantity(this.raw) : scale = quantityScale;
  const ScaledDecimal.price(this.raw) : scale = priceScale;
  const ScaledDecimal.dose(this.raw) : scale = doseScale;

  static const int areaScale = 2;
  static const int centsScale = 2;
  static const int quantityScale = 4;
  static const int priceScale = 4;
  static const int doseScale = 6;

  static const int maxAreaScale2 = 9999999999;
  static const int maxQuantityScale4 = 999999999999;
  static const int maxPriceScale4 = 999999999999;
  static const int maxDoseScale6 = 999999999999;
  static const int maxCentsScale2 = 99999999999999;

  static final BigInt _minInt64 = BigInt.parse('-9223372036854775808');
  static final BigInt _maxInt64 = BigInt.parse('9223372036854775807');
  static final RegExp _decimalPattern = RegExp(
    r'^([+-]?)(?:(\d+)(?:[.,](\d*))?|[.,](\d+))$',
  );
  static final RegExp _trailingZerosPattern = RegExp(r'0+$');
  static final RegExp _localeWhitespacePattern = RegExp(
    r'[\s\u00A0\u2007\u202F]+',
  );
  static final RegExp _localeTrimLeadingPattern = RegExp(
    r'^[\s\u00A0\u2007\u202F]+',
  );
  static final RegExp _localeTrimTrailingPattern = RegExp(
    r'[\s\u00A0\u2007\u202F]+$',
  );
  static final RegExp _localeCurrencyPrefixPattern = RegExp(r'^[Bb][Ss]\.?');
  static final RegExp _localeBodyPattern = RegExp(r'^[0-9.,]+$');
  static final RegExp _localeHasDigitPattern = RegExp(r'[0-9]');
  static final RegExp _localeLeadingGroupPattern = RegExp(r'^[1-9]\d{0,2}$');
  static final RegExp _localeThreeDigitGroupPattern = RegExp(r'^\d{3}$');

  final int raw;
  final int scale;

  static BigInt pow10(int exponent) {
    if (exponent < 0) {
      throw ArgumentError.value(exponent, 'exponent', 'Must be non-negative');
    }
    return BigInt.from(10).pow(exponent);
  }

  static int safeAdd(int a, int b, {int? minValue, int? maxValue}) {
    return _toSafeInt(
      BigInt.from(a) + BigInt.from(b),
      minValue: minValue,
      maxValue: maxValue,
    );
  }

  static int safeSubtract(int a, int b, {int? minValue, int? maxValue}) {
    return _toSafeInt(
      BigInt.from(a) - BigInt.from(b),
      minValue: minValue,
      maxValue: maxValue,
    );
  }

  /// Rescales an exact [BigInt] from [fromScale] to [toScale] using
  /// half-away-from-zero rounding at the scale boundary.
  static int rescaleBigInt(
    BigInt value, {
    required int fromScale,
    required int toScale,
    int? minValue,
    int? maxValue,
  }) {
    if (fromScale < 0) {
      throw ArgumentError.value(fromScale, 'fromScale', 'Must be non-negative');
    }
    if (toScale < 0) {
      throw ArgumentError.value(toScale, 'toScale', 'Must be non-negative');
    }

    if (fromScale == toScale) {
      return _toSafeInt(value, minValue: minValue, maxValue: maxValue);
    }

    if (toScale > fromScale) {
      final upscaled = value * pow10(toScale - fromScale);
      return _toSafeInt(upscaled, minValue: minValue, maxValue: maxValue);
    }

    final divisor = pow10(fromScale - toScale);
    final half = divisor ~/ BigInt.two;
    final BigInt rounded;
    if (value.isNegative) {
      rounded = -((-value + half) ~/ divisor);
    } else {
      rounded = (value + half) ~/ divisor;
    }
    return _toSafeInt(rounded, minValue: minValue, maxValue: maxValue);
  }

  static int rescale(
    int value, {
    required int fromScale,
    required int toScale,
    int? minValue,
    int? maxValue,
  }) {
    return rescaleBigInt(
      BigInt.from(value),
      fromScale: fromScale,
      toScale: toScale,
      minValue: minValue,
      maxValue: maxValue,
    );
  }

  /// Multiplies two scaled integers in [BigInt] precision and performs a single
  /// half-away-from-zero rounding into [targetScale].
  static int multiplyAndRescale({
    required int a,
    required int aScale,
    required int b,
    required int bScale,
    required int targetScale,
    int? minValue,
    int? maxValue,
  }) {
    if (aScale < 0) {
      throw ArgumentError.value(aScale, 'aScale', 'Must be non-negative');
    }
    if (bScale < 0) {
      throw ArgumentError.value(bScale, 'bScale', 'Must be non-negative');
    }
    final product = BigInt.from(a) * BigInt.from(b);
    return rescaleBigInt(
      product,
      fromScale: aScale + bScale,
      toScale: targetScale,
      minValue: minValue,
      maxValue: maxValue,
    );
  }

  /// Derives a scale-4 quantity from a scale-6 dose/ha and a scale-2 area (ha).
  static int quantityFromDoseAndArea({
    required int doseScale6,
    required int areaScale2,
  }) {
    return multiplyAndRescale(
      a: doseScale6,
      aScale: doseScale,
      b: areaScale2,
      bScale: areaScale,
      targetScale: quantityScale,
      minValue: -maxQuantityScale4,
      maxValue: maxQuantityScale4,
    );
  }

  /// Derives scale-2 cents from a scale-4 quantity and a scale-4 unit cost.
  static int centsFromQuantityAndUnitCost({
    required int quantityScale4,
    required int unitCostScale4,
  }) {
    return multiplyAndRescale(
      a: quantityScale4,
      aScale: quantityScale,
      b: unitCostScale4,
      bScale: priceScale,
      targetScale: centsScale,
      minValue: -maxCentsScale2,
      maxValue: maxCentsScale2,
    );
  }

  /// Parses decimal text into a scaled integer without using floating point.
  static int parse(
    String input, {
    required int scale,
    int? minValue,
    int? maxValue,
  }) {
    if (scale < 0) {
      throw ArgumentError.value(scale, 'scale', 'Must be non-negative');
    }
    final trimmed = input.trim();
    final match = _decimalPattern.firstMatch(trimmed);
    if (match == null) {
      throw FormatException('Invalid scaled decimal value: "$input"');
    }

    final sign = match.group(1) ?? '';
    final intPart = match.group(2) ?? '0';
    var fracPart = match.group(3) ?? match.group(4) ?? '';

    if (scale == 0) {
      if (fracPart.replaceAll('0', '').isNotEmpty) {
        throw FormatException(
          'Too many decimal places for scale $scale: "$input"',
        );
      }
      fracPart = '';
    } else if (fracPart.length > scale) {
      final extra = fracPart.substring(scale);
      if (extra.replaceAll('0', '').isNotEmpty) {
        throw FormatException(
          'Too many decimal places for scale $scale: "$input"',
        );
      }
      fracPart = fracPart.substring(0, scale);
    } else {
      fracPart = fracPart.padRight(scale, '0');
    }

    var value = BigInt.parse('$intPart$fracPart');
    if (sign == '-') {
      value = -value;
    }
    return _toSafeInt(value, minValue: minValue, maxValue: maxValue);
  }

  static int? tryParse(
    String input, {
    required int scale,
    int? minValue,
    int? maxValue,
  }) {
    try {
      return parse(input, scale: scale, minValue: minValue, maxValue: maxValue);
    } on FormatException {
      return null;
    } on RangeError {
      return null;
    }
  }

  /// Parses regional UI input (such as `1.484,82`, `1,484.82`, or `Bs 80,04`)
  /// into a scaled integer without floating point, keeping strict [parse] and
  /// [tryParse] unchanged.
  static int? tryParseLocale(
    String input, {
    required int scale,
    int? minValue,
    int? maxValue,
  }) {
    if (scale < 0) {
      throw ArgumentError.value(scale, 'scale', 'Must be non-negative');
    }

    var text = _trimLocaleWhitespace(input);
    if (text.isEmpty) {
      return null;
    }

    var sign = '';
    if (text.startsWith('+') || text.startsWith('-')) {
      sign = text[0];
      text = _trimLocaleWhitespace(text.substring(1));
    }

    final currencyMatch = _localeCurrencyPrefixPattern.firstMatch(text);
    if (currencyMatch != null) {
      text = _trimLocaleWhitespace(text.substring(currencyMatch.end));
      if (sign.isEmpty && (text.startsWith('+') || text.startsWith('-'))) {
        sign = text[0];
        text = _trimLocaleWhitespace(text.substring(1));
      }
    }

    if (text.isEmpty ||
        _localeWhitespacePattern.hasMatch(text) ||
        !_localeBodyPattern.hasMatch(text) ||
        !_localeHasDigitPattern.hasMatch(text)) {
      return null;
    }

    final normalized = _normalizeLocaleNumericBody(text);
    if (normalized == null) {
      return null;
    }

    return tryParse(
      '$sign$normalized',
      scale: scale,
      minValue: minValue,
      maxValue: maxValue,
    );
  }

  static String _trimLocaleWhitespace(String value) {
    return value
        .replaceFirst(_localeTrimLeadingPattern, '')
        .replaceFirst(_localeTrimTrailingPattern, '');
  }

  static String? _normalizeLocaleNumericBody(String body) {
    final hasDot = body.contains('.');
    final hasComma = body.contains(',');

    if (hasDot && hasComma) {
      final lastDot = body.lastIndexOf('.');
      final lastComma = body.lastIndexOf(',');
      final String decimalSep;
      final String groupSep;
      final int splitIndex;
      if (lastComma > lastDot) {
        decimalSep = ',';
        groupSep = '.';
        splitIndex = lastComma;
      } else {
        decimalSep = '.';
        groupSep = ',';
        splitIndex = lastDot;
      }

      final intSection = body.substring(0, splitIndex);
      final fracSection = body.substring(splitIndex + 1);
      if (intSection.isEmpty ||
          fracSection.isEmpty ||
          intSection.contains(decimalSep) ||
          fracSection.contains(groupSep) ||
          fracSection.contains(decimalSep)) {
        return null;
      }

      final groups = intSection.split(groupSep);
      if (!_isValidThousandsGrouping(groups)) {
        return null;
      }

      return '${groups.join()}.$fracSection';
    }

    if (hasDot || hasComma) {
      final sep = hasDot ? '.' : ',';
      final parts = body.split(sep);
      if (parts.length == 2) {
        // Single separator: prefer decimal so values like '1.484' are not
        // mistaken for grouped thousands.
        return '${parts[0]}.${parts[1]}';
      }
      // Multiple occurrences of the same separator must form valid thousands
      // grouping without a decimal fraction.
      if (!_isValidThousandsGrouping(parts)) {
        return null;
      }
      return parts.join();
    }

    return body;
  }

  static bool _isValidThousandsGrouping(List<String> groups) {
    if (groups.length < 2) {
      return false;
    }
    if (!_localeLeadingGroupPattern.hasMatch(groups.first)) {
      return false;
    }
    for (var i = 1; i < groups.length; i++) {
      if (!_localeThreeDigitGroupPattern.hasMatch(groups[i])) {
        return false;
      }
    }
    return true;
  }

  /// Parses UI hectare input text into a scale-2 integer.
  static int parseHectares(String input) {
    return parse(
      input,
      scale: areaScale,
      minValue: -maxAreaScale2,
      maxValue: maxAreaScale2,
    );
  }

  static int? tryParseHectares(String input) {
    return tryParse(
      input,
      scale: areaScale,
      minValue: -maxAreaScale2,
      maxValue: maxAreaScale2,
    );
  }

  /// Formats a scaled integer into exact decimal text without floating point.
  static String format(
    int value, {
    required int scale,
    bool trimTrailingZeros = false,
  }) {
    if (scale < 0) {
      throw ArgumentError.value(scale, 'scale', 'Must be non-negative');
    }
    final sign = value < 0 ? '-' : '';
    final absDigits = BigInt.from(value).abs().toString();
    if (scale == 0) {
      return '$sign$absDigits';
    }

    final padded = absDigits.padLeft(scale + 1, '0');
    final splitIndex = padded.length - scale;
    final intPart = padded.substring(0, splitIndex);
    var fracPart = padded.substring(splitIndex);

    if (trimTrailingZeros) {
      fracPart = fracPart.replaceFirst(_trailingZerosPattern, '');
      if (fracPart.isEmpty) {
        return '$sign$intPart';
      }
    }

    return '$sign$intPart.$fracPart';
  }

  /// Formats a scale-2 hectare integer into exact decimal text for UI.
  static String formatHectares(
    int areaScale2, {
    bool trimTrailingZeros = false,
  }) {
    return format(
      areaScale2,
      scale: areaScale,
      trimTrailingZeros: trimTrailingZeros,
    );
  }

  /// Formats a scale-4 agricultural yield (`25000` = `2.5000 TN/ha`) rounded
  /// half-up to [decimals] decimal places (default `2` -> `2.50`).
  static String formatYieldTonnesPerHa(
    int yieldScale4, {
    int decimals = 2,
  }) {
    if (decimals < 0 || decimals > quantityScale) {
      throw ArgumentError.value(
        decimals,
        'decimals',
        'Must be between 0 and $quantityScale',
      );
    }
    final rescaled = rescale(
      yieldScale4,
      fromScale: quantityScale,
      toScale: decimals,
    );
    return format(rescaled, scale: decimals);
  }

  static int _toSafeInt(BigInt value, {int? minValue, int? maxValue}) {
    if (value < _minInt64 || value > _maxInt64 || !value.isValidInt) {
      throw RangeError('Integer overflow for scaled decimal: $value');
    }
    final result = value.toInt();
    if (minValue != null && result < minValue) {
      throw RangeError.range(result, minValue, maxValue, 'value');
    }
    if (maxValue != null && result > maxValue) {
      throw RangeError.range(result, minValue, maxValue, 'value');
    }
    return result;
  }

  ScaledDecimal rescaleTo(int targetScale, {int? minValue, int? maxValue}) {
    return ScaledDecimal(
      rescale(
        raw,
        fromScale: scale,
        toScale: targetScale,
        minValue: minValue,
        maxValue: maxValue,
      ),
      scale: targetScale,
    );
  }

  ScaledDecimal multiply(
    ScaledDecimal other, {
    required int targetScale,
    int? minValue,
    int? maxValue,
  }) {
    return ScaledDecimal(
      multiplyAndRescale(
        a: raw,
        aScale: scale,
        b: other.raw,
        bScale: other.scale,
        targetScale: targetScale,
        minValue: minValue,
        maxValue: maxValue,
      ),
      scale: targetScale,
    );
  }

  ScaledDecimal operator +(ScaledDecimal other) {
    _requireSameScale(other);
    return ScaledDecimal(safeAdd(raw, other.raw), scale: scale);
  }

  ScaledDecimal operator -(ScaledDecimal other) {
    _requireSameScale(other);
    return ScaledDecimal(safeSubtract(raw, other.raw), scale: scale);
  }

  String formatValue({bool trimTrailingZeros = false}) {
    return format(raw, scale: scale, trimTrailingZeros: trimTrailingZeros);
  }

  void _requireSameScale(ScaledDecimal other) {
    if (scale != other.scale) {
      throw ArgumentError(
        'Cannot combine ScaledDecimal with scales $scale and ${other.scale}.',
      );
    }
  }

  @override
  int compareTo(ScaledDecimal other) {
    _requireSameScale(other);
    return raw.compareTo(other.raw);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ScaledDecimal && other.raw == raw && other.scale == scale);

  @override
  int get hashCode => Object.hash(raw, scale);

  @override
  String toString() => formatValue();
}
