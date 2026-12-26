import 'package:agrohoy/core/utils/scaled_decimal.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ScaledDecimal.tryParseLocale', () {
    test('parses required regional examples and Bs/NBSP prefixes', () {
      expect(
        ScaledDecimal.tryParseLocale(
          '1.484,82',
          scale: ScaledDecimal.centsScale,
        ),
        148482,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '1,484.82',
          scale: ScaledDecimal.centsScale,
        ),
        148482,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          'Bs 80,04',
          scale: ScaledDecimal.centsScale,
        ),
        8004,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          'Bs\u00A01.484,82',
          scale: ScaledDecimal.centsScale,
        ),
        148482,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '  bs. 1,484.82  ',
          scale: ScaledDecimal.centsScale,
        ),
        148482,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '1.234.567,89',
          scale: ScaledDecimal.centsScale,
        ),
        123456789,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '1,234,567',
          scale: ScaledDecimal.centsScale,
        ),
        123456700,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '1.234.567',
          scale: ScaledDecimal.centsScale,
        ),
        123456700,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '-Bs 80,04',
          scale: ScaledDecimal.centsScale,
        ),
        -8004,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          'Bs -80,04',
          scale: ScaledDecimal.centsScale,
        ),
        -8004,
      );
    });

    test('prefers decimal for single separator such as 1.484', () {
      expect(
        ScaledDecimal.tryParseLocale(
          '1.484',
          scale: ScaledDecimal.quantityScale,
        ),
        14840,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '1,484',
          scale: ScaledDecimal.quantityScale,
        ),
        14840,
      );
      expect(
        ScaledDecimal.tryParseLocale('1.484', scale: ScaledDecimal.centsScale),
        isNull,
      );
      expect(
        ScaledDecimal.tryParseLocale('1,484', scale: ScaledDecimal.centsScale),
        isNull,
      );
      expect(
        ScaledDecimal.tryParseLocale(',5', scale: ScaledDecimal.centsScale),
        50,
      );
    });

    test('enforces minValue and maxValue bounds', () {
      expect(
        ScaledDecimal.tryParseLocale(
          '1.484,82',
          scale: ScaledDecimal.centsScale,
          minValue: 0,
          maxValue: 200000,
        ),
        148482,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '1.484,82',
          scale: ScaledDecimal.centsScale,
          maxValue: 100000,
        ),
        isNull,
      );
      expect(
        ScaledDecimal.tryParseLocale(
          '-Bs 80,04',
          scale: ScaledDecimal.centsScale,
          minValue: 0,
        ),
        isNull,
      );
    });

    test(
      'rejects invalid grouping, exponents, mixed spaces, and malformed input',
      () {
        const invalids = <String>[
          '',
          '   ',
          'Bs',
          'Bs.',
          '-',
          '+',
          '.',
          ',',
          '1.48,82',
          '1234.567,89',
          '0.484,82',
          '1.484,82.1',
          '1,484.82,1',
          '1.484.82',
          '1,484,82',
          '1.484,',
          ',484.82',
          '1 484,82',
          '1\u00A0484,82',
          '80, 04',
          '80 ,04',
          '1e3',
          '1.5E2',
          '-Bs -80,04',
          '80,04 Bs',
          'USD 80.04',
          '1..234,00',
        ];

        for (final raw in invalids) {
          expect(
            ScaledDecimal.tryParseLocale(raw, scale: ScaledDecimal.centsScale),
            isNull,
            reason: 'Expected "$raw" to be rejected',
          );
        }
      },
    );

    test(
      'keeps strict ScaledDecimal.parse and tryParse behavior unchanged',
      () {
        expect(
          ScaledDecimal.tryParse('1.484,82', scale: ScaledDecimal.centsScale),
          isNull,
        );
        expect(
          ScaledDecimal.tryParse('1,484.82', scale: ScaledDecimal.centsScale),
          isNull,
        );
        expect(
          ScaledDecimal.tryParse('Bs 80,04', scale: ScaledDecimal.centsScale),
          isNull,
        );
        expect(
          () =>
              ScaledDecimal.parse('1.484,82', scale: ScaledDecimal.centsScale),
          throwsFormatException,
        );
        expect(
          ScaledDecimal.parse('80,04', scale: ScaledDecimal.centsScale),
          8004,
        );
        expect(
          ScaledDecimal.parse('1.484', scale: ScaledDecimal.quantityScale),
          14840,
        );
      },
    );
  });
}
