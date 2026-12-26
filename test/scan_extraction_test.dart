import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> extractionJson(
  String kind, {
  Map<String, String?> header = const {},
  List<Map<String, String?>> lines = const [],
  List<String> uncertain = const [],
}) => {
  'kind': kind,
  'header': <String, Object?>{
    for (final key in [
      'number',
      'supplier',
      'industry',
      'date',
      'currency',
      'exchangeRate',
      'total',
      'paymentDate',
      'notes',
    ])
      key: header[key],
  },
  'lines': [
    for (final row in lines)
      <String, Object?>{
        for (final key in [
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
        ])
          key: row[key],
      },
  ],
  'uncertain': uncertain,
};

void main() {
  test(
    'retains handwritten context and computes an exact mixed-currency total',
    () {
      final source = extractionJson(
        'purchase',
        header: {'currency': 'BOB', 'exchangeRate': '6.9600', 'total': '16.41'},
        lines: [
          {
            'label': 'Insumo A',
            'quantity': '3',
            'unitPrice': '2.5000',
            'subtotal': '7.50',
            'currency': 'BOB',
            'notes': 'por recoger',
          },
          {
            'label': 'Insumo B',
            'quantity': '2',
            'unitPrice': '0.6400',
            'subtotal': '1.28',
            'currency': 'USD',
            'notes': 'Para Verano 26/27',
          },
        ],
        uncertain: ['lines.1.label'],
      );
      final result = ScanExtraction.fromJson(source);
      expect(result.audit(), isEmpty);
      expect(result.uncertain, {'lines.1.label'});
      expect(result.lines.last['notes'], 'Para Verano 26/27');
      expect(result.toJson(), source);
    },
  );

  test(
    'reports mismatches even at one cent and requires an explicit FX rate',
    () {
      final result = ScanExtraction.fromJson(
        extractionJson(
          'purchase',
          header: {'currency': 'BOB', 'total': '6.00'},
          lines: [
            {
              'quantity': '3',
              'unitPrice': '2',
              'subtotal': '6.01',
              'currency': 'USD',
            },
          ],
        ),
      );
      expect(
        result.audit().keys,
        containsAll([
          'header.exchangeRate',
          'lines.0.subtotal',
          'header.total',
        ]),
      );
    },
  );

  test('a liquid kg adjustment is signed and valued once in Bs per tonne', () {
    final extraction = ScanExtraction.fromJson(
      extractionJson(
        'grain',
        header: {'currency': 'BOB', 'total': '8704.20'},
        lines: [
          {
            'netWeight': '12000.00',
            'discountWeight': '125.00',
            'liquidWeight': '11875.00',
            'unitPrice': '741.0000',
            'subtotal': '8799.38',
          },
          {
            'netWeight': '-128.45',
            'discountWeight': '0',
            'liquidWeight': '-128.45',
            'unitPrice': '741.0000',
            'subtotal': '-95.18',
          },
        ],
      ),
    );
    expect(extraction.audit(), isEmpty);
  });

  test(
    'rejects extra/missing fields, numeric values and unknown confidence paths',
    () {
      final source = extractionJson(
        'grain',
        lines: [
          {'liquidWeight': '10'},
        ],
      );
      for (final edit in <void Function(Map<String, Object?>)>[
        (map) => map['unexpected'] = true,
        (map) => (map['header'] as Map).remove('notes'),
        (map) => (map['header'] as Map)['total'] = 50.5,
        (map) => map['uncertain'] = ['lines.1.label'],
      ]) {
        final candidate = extractionJson(
          'grain',
          lines: [
            {'liquidWeight': '10'},
          ],
        );
        edit(candidate);
        expect(() => ScanExtraction.fromJson(candidate), throwsFormatException);
      }
      expect(ScanExtraction.fromJson(source).kind, 'grain');
    },
  );

  test('does not guess noncanonical decimals, zero-weight trips or altered liquid weight', () {
    final result = ScanExtraction.fromJson(
      extractionJson(
        'grain',
        header: {'total': '1.234,00'},
        lines: [
          {
            'netWeight': '10',
            'discountWeight': '2',
            'liquidWeight': '9',
            'unitPrice': '100',
            'subtotal': '0.90',
          },
          {
            'netWeight': '0',
            'discountWeight': '0',
            'liquidWeight': '0',
            'unitPrice': '100',
            'subtotal': '0',
          },
        ],
      ),
    );
    expect(
      result.audit().keys,
      containsAll([
        'header.total',
        'lines.0.liquidWeight',
        'lines.1.netWeight',
      ]),
    );
  });
}
