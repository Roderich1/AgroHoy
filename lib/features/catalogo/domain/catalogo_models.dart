import '../../../core/database/app_database.dart';

/// Allowed base measurement units matching `productos.unidad`.
abstract final class ProductoUnidades {
  static const List<String> values = <String>['L', 'kg', 'und', 'g', 'ml'];
}

/// Allowed product categories matching `productos.categoria`.
abstract final class ProductoCategorias {
  static const List<String> values = <String>[
    'HERBICIDA',
    'FUNGICIDA',
    'INSECTICIDA',
    'COADYUVANTE',
    'ABONO_FOLIAR',
    'INOCULANTE',
    'SECANTE',
    'OTRO',
  ];

  static String label(String categoria) {
    switch (categoria) {
      case 'HERBICIDA':
        return 'Herbicida';
      case 'FUNGICIDA':
        return 'Fungicida';
      case 'INSECTICIDA':
        return 'Insecticida';
      case 'COADYUVANTE':
        return 'Coadyuvante';
      case 'ABONO_FOLIAR':
        return 'Abono foliar';
      case 'INOCULANTE':
        return 'Inoculante';
      case 'SECANTE':
        return 'Secante';
      case 'OTRO':
        return 'Otro';
      default:
        return categoria;
    }
  }
}

/// Canonical product paired with its commercial aliases.
class ProductoWithAliases {
  const ProductoWithAliases({required this.producto, required this.aliases});

  final Producto producto;
  final List<ProductoAlias> aliases;
}
