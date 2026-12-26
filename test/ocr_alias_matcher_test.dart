import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/ocr/data/product_alias_matcher.dart';
import 'package:agrohoy/features/ocr/domain/invoice_scanner_models.dart';
import 'package:agrohoy/features/ocr/domain/invoice_scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const matcher = ProductAliasMatcher();

  final products = <Producto>[
    const Producto(
      id: 'p-glifo',
      syncStatus: 'PENDING',
      updatedAt: 1,
      nombreCanonico: 'Glifosato 480 SL',
      unidad: 'L',
      categoria: 'HERBICIDA',
      activo: 1,
      createdAt: 1,
    ),
    const Producto(
      id: 'p-bellator',
      syncStatus: 'PENDING',
      updatedAt: 1,
      nombreCanonico: 'Bellator 360',
      unidad: 'L',
      categoria: 'INSECTICIDA',
      activo: 1,
      createdAt: 1,
    ),
    const Producto(
      id: 'p-inactivo',
      syncStatus: 'PENDING',
      updatedAt: 1,
      nombreCanonico: 'Producto Descontinuado',
      unidad: 'L',
      categoria: 'OTRO',
      activo: 0,
      createdAt: 1,
    ),
  ];

  final aliases = <ProductoAlias>[
    const ProductoAlias(
      id: 'a-1',
      syncStatus: 'PENDING',
      updatedAt: 1,
      productoId: 'p-glifo',
      alias: 'Roundup Full II',
    ),
    const ProductoAlias(
      id: 'a-2',
      syncStatus: 'PENDING',
      updatedAt: 1,
      productoId: 'p-bellator',
      alias: 'Inoculante Bellator',
    ),
  ];

  test('matches canonical name ignoring accents, case and punctuation', () {
    final match = matcher.bestMatch(
      'GLIFÓSATO-480 SL.',
      products: products,
      aliases: aliases,
    );
    expect(match, isNotNull);
    expect(match!.product.id, 'p-glifo');
    expect(match.isAlias, isFalse);
    expect(match.score, 100);
  });

  test('matches fuzzy product alias with minor OCR typos', () {
    final match = matcher.bestMatch(
      'Rounup Ful II',
      products: products,
      aliases: aliases,
    );
    expect(match, isNotNull);
    expect(match!.product.id, 'p-glifo');
    expect(match.isAlias, isTrue);
    expect(match.score, greaterThanOrEqualTo(ProductAliasMatcher.minSuggestedScore));
  });

  test('ignores inactive products and rejects unrelated OCR noise', () {
    final inactiveMatch = matcher.bestMatch(
      'Producto Descontinuado',
      products: products,
      aliases: aliases,
    );
    expect(inactiveMatch, isNull);

    final noiseMatch = matcher.bestMatch(
      'Factura original cliente',
      products: products,
      aliases: aliases,
    );
    expect(noiseMatch, isNull);
  });

  test('OfflineInvoiceScannerService degrades cleanly without network', () async {
    const scanner = OfflineInvoiceScannerService();
    expect(await scanner.isAvailable(), isFalse);

    final draft = await scanner.scanDocument(
      photoPath: '/tmp/nota.jpg',
      kind: InvoiceScanDocumentKind.purchaseNote,
    );
    expect(draft.isOfflineFallback, isTrue);
    expect(draft.lines, isEmpty);
    expect(draft.notice, isNotEmpty);
  });
}
