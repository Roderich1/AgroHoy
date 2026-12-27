/// Pure exact decimal expression evaluator using BigInt rational arithmetic.
///
/// Zero `double` arithmetic is used. Returns `null` for plain numbers (no
/// binary operator), invalid syntax, division by zero, negative results, or
/// values exceeding `10^12`.
final class _Rational {
  _Rational(BigInt n, BigInt d)
    : num = d.isNegative ? -n : n,
      den = d.isNegative ? -d : d {
    if (den == BigInt.zero) {
      throw const _EvalError();
    }
  }

  final BigInt num;
  final BigInt den;

  static final BigInt _zero = BigInt.zero;
  static final BigInt _one = BigInt.one;
  static final BigInt _maxDigitsLimit = BigInt.from(1000000000000); // 10^12

  _Rational reduced() {
    if (num == _zero) return _Rational(_zero, _one);
    final g = num.abs().gcd(den);
    if (g == _one) return this;
    return _Rational(num ~/ g, den ~/ g);
  }

  _Rational operator +(_Rational other) =>
      _Rational(num * other.den + other.num * den, den * other.den).reduced();

  _Rational operator -(_Rational other) =>
      _Rational(num * other.den - other.num * den, den * other.den).reduced();

  _Rational operator *(_Rational other) =>
      _Rational(num * other.num, den * other.den).reduced();

  _Rational operator /(_Rational other) {
    if (other.num == _zero) {
      throw const _EvalError();
    }
    return _Rational(num * other.den, den * other.num).reduced();
  }

  _Rational negate() => _Rational(-num, den);

  bool get isNegative => num.isNegative;

  /// Checks `|num| / den > 10^12`.
  bool get exceedsMax => num.abs() > _maxDigitsLimit * den;
}

final class _EvalError implements Exception {
  const _EvalError();
}

/// Evaluates an arithmetic expression string like `'4*20'`, `'120+85'`,
/// `'45*6.96'`, `'10+2*5'`, or `'100/4'` using exact rational `BigInt` math.
///
/// Only acts when [raw] contains at least one binary operator (`+`, `-`, `*`,
/// `×`, `/`, `÷`) between valid operands. Plain numbers (e.g. `'12.50'`,
/// `'1.484,82'`) return `null`.
String? evaluateDecimalExpression(
  String raw, {
  int maxDecimals = 4,
  bool useComma = false,
}) {
  if (maxDecimals < 0 || maxDecimals > 8) {
    return null;
  }
  final normalized = raw
      .replaceAll('×', '*')
      .replaceAll('÷', '/')
      .replaceAll(RegExp(r'\s+'), '');
  if (normalized.isEmpty || normalized.length > 128) {
    return null;
  }
  // Quick check: must contain an operator character to qualify as an expression.
  if (!RegExp(r'[+\-*/]').hasMatch(normalized)) {
    return null;
  }

  final parser = _ExprParser(normalized);
  try {
    final result = parser.parse();
    if (!parser.isAtEnd || parser.binaryOpCount == 0) {
      return null;
    }
    if (result.isNegative || result.exceedsMax) {
      return null;
    }
    return _formatRational(
      result,
      maxDecimals: maxDecimals,
      useComma: useComma,
    );
  } on _EvalError {
    return null;
  }
}

final class _ExprParser {
  _ExprParser(this.input);

  final String input;
  int pos = 0;
  int binaryOpCount = 0;

  bool get isAtEnd => pos >= input.length;

  String get _peek => input[pos];

  _Rational parse() => _parseAddSub();

  _Rational _parseAddSub() {
    var left = _parseMulDiv();
    while (!isAtEnd && (_peek == '+' || _peek == '-')) {
      final op = input[pos++];
      binaryOpCount++;
      final right = _parseMulDiv();
      left = op == '+' ? left + right : left - right;
    }
    return left;
  }

  _Rational _parseMulDiv() {
    var left = _parseUnary();
    while (!isAtEnd && (_peek == '*' || _peek == '/')) {
      final op = input[pos++];
      binaryOpCount++;
      final right = _parseUnary();
      left = op == '*' ? left * right : left / right;
    }
    return left;
  }

  _Rational _parseUnary() {
    if (!isAtEnd && _peek == '+') {
      pos++;
      return _parseUnary();
    }
    if (!isAtEnd && _peek == '-') {
      pos++;
      return _parseUnary().negate();
    }
    return _parsePrimary();
  }

  _Rational _parsePrimary() {
    if (isAtEnd) {
      throw const _EvalError();
    }
    if (_peek == '(') {
      pos++;
      final inner = _parseAddSub();
      if (isAtEnd || _peek != ')') {
        throw const _EvalError();
      }
      pos++;
      return inner;
    }
    return _parseNumber();
  }

  _Rational _parseNumber() {
    final start = pos;
    while (!isAtEnd) {
      final code = input.codeUnitAt(pos);
      final isDigit = code >= 48 && code <= 57;
      final isSep = code == 46 || code == 44; // '.' or ','
      if (!isDigit && !isSep) break;
      pos++;
    }
    if (pos == start) {
      throw const _EvalError();
    }
    final token = input.substring(start, pos);
    return _parseDecimalToken(token);
  }

  static _Rational _parseDecimalToken(String token) {
    final dotCount = '.'.allMatches(token).length;
    final commaCount = ','.allMatches(token).length;
    String normalized;
    if (dotCount > 0 && commaCount > 0) {
      final lastDot = token.lastIndexOf('.');
      final lastComma = token.lastIndexOf(',');
      if (lastComma > lastDot) {
        // e.g. 1.484,82 -> thousands '.' and decimal ','
        if (commaCount > 1) throw const _EvalError();
        normalized = token.replaceAll('.', '').replaceAll(',', '.');
      } else {
        // e.g. 1,484.82 -> thousands ',' and decimal '.'
        if (dotCount > 1) throw const _EvalError();
        normalized = token.replaceAll(',', '');
      }
    } else if (commaCount > 0) {
      if (commaCount > 1) throw const _EvalError();
      normalized = token.replaceAll(',', '.');
    } else if (dotCount > 1) {
      throw const _EvalError();
    } else {
      normalized = token;
    }

    if (!RegExp(r'^(?:\d+(?:\.\d*)?|\.\d+)$').hasMatch(normalized)) {
      throw const _EvalError();
    }
    final parts = normalized.split('.');
    final intPart = parts[0].isEmpty ? '0' : parts[0];
    final fracPart = parts.length > 1 ? parts[1] : '';
    final digits = '$intPart$fracPart';
    if (digits.length > 24) {
      throw const _EvalError();
    }
    final num = BigInt.parse(digits);
    final den = BigInt.from(10).pow(fracPart.length);
    return _Rational(num, den).reduced();
  }
}

String _formatRational(
  _Rational value, {
  required int maxDecimals,
  required bool useComma,
}) {
  final scaleFactor = BigInt.from(10).pow(maxDecimals);
  final scaledNumerator = value.num * scaleFactor;
  final den = value.den;
  var quotient = scaledNumerator ~/ den;
  final remainder = scaledNumerator.remainder(den).abs();
  // Half away from zero (value is guaranteed non-negative here).
  if (remainder * BigInt.two >= den) {
    quotient += BigInt.one;
  }

  final limit = BigInt.from(1000000000000) * scaleFactor;
  if (quotient > limit) {
    throw const _EvalError();
  }

  if (maxDecimals == 0) {
    return quotient.toString();
  }

  final intPart = quotient ~/ scaleFactor;
  final fracPart = (quotient % scaleFactor).toString().padLeft(
    maxDecimals,
    '0',
  );
  final trimmedFrac = fracPart.replaceFirst(RegExp(r'0+$'), '');
  if (trimmedFrac.isEmpty) {
    return intPart.toString();
  }
  final sep = useComma ? ',' : '.';
  return '$intPart$sep$trimmedFrac';
}
