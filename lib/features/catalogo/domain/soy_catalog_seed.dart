/// Immutable entry for the default Bolivian soybean input catalog template.
final class SoyCatalogSeedItem {
  const SoyCatalogSeedItem({
    required this.canonicalName,
    required this.unit,
    required this.category,
    this.aliases = const <String>[],
  });

  final String canonicalName;
  final String unit;
  final String category;
  final List<String> aliases;
}

/// Summary returned by `CatalogoRepository.seedDefaultSoyCatalog()`.
final class SoyCatalogSeedResult {
  const SoyCatalogSeedResult({
    required this.insertedProducts,
    required this.insertedAliases,
    required this.skippedProducts,
  });

  final int insertedProducts;
  final int insertedAliases;
  final int skippedProducts;

  String toSnackBarMessage() {
    if (insertedProducts == 0 && insertedAliases == 0) {
      return 'El catálogo básico ya estaba completo ($skippedProducts existentes).';
    }
    return 'Catálogo cargado: $insertedProducts productos y '
        '$insertedAliases alias nuevos'
        '${skippedProducts > 0 ? ' ($skippedProducts ya existían).' : '.'}';
  }
}

/// Default Bolivian soybean campaign catalog (25 canonical products, 17 aliases).
const List<SoyCatalogSeedItem> kDefaultSoyCatalogSeed = <SoyCatalogSeedItem>[
  SoyCatalogSeedItem(
    canonicalName: 'Glifosato granulado al 75%',
    unit: 'kg',
    category: 'HERBICIDA',
    aliases: <String>['Glifosato'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Imazetapyr',
    unit: 'L',
    category: 'HERBICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Cletodim',
    unit: 'L',
    category: 'HERBICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Paraquat',
    unit: 'L',
    category: 'SECANTE',
    aliases: <String>['Gramason', 'Gramoxone'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Bifentrín',
    unit: 'L',
    category: 'INSECTICIDA',
    aliases: <String>['Bifentrin'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Benzoato al 20%',
    unit: 'kg',
    category: 'INSECTICIDA',
    aliases: <String>['Portento', 'Benzoato'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Thiametoxan',
    unit: 'kg',
    category: 'INSECTICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Fipronil',
    unit: 'kg',
    category: 'INSECTICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Abamectina + Propargite',
    unit: 'L',
    category: 'INSECTICIDA',
    aliases: <String>['Abamec Pro'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Prosoy Max fungicida',
    unit: 'L',
    category: 'FUNGICIDA',
    aliases: <String>['Prosoy Max'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Kaylar',
    unit: 'L',
    category: 'FUNGICIDA',
    aliases: <String>['Hyoga'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Clorotalonil',
    unit: 'L',
    category: 'FUNGICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Cobre',
    unit: 'kg',
    category: 'FUNGICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Azonimbus',
    unit: 'L',
    category: 'FUNGICIDA',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Coadyuvante Expansive',
    unit: 'L',
    category: 'COADYUVANTE',
    aliases: <String>['Expansive'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Coadyuvante Big 97',
    unit: 'L',
    category: 'COADYUVANTE',
    aliases: <String>['Big 97'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Coadyuvante PH max',
    unit: 'L',
    category: 'COADYUVANTE',
    aliases: <String>['PH max', 'Pegante'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Aceite agrícola',
    unit: 'L',
    category: 'COADYUVANTE',
    aliases: <String>['Aceite'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Frasquito Hormona',
    unit: 'und',
    category: 'OTRO',
    aliases: <String>['Hormona'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Abono Nitro Big',
    unit: 'L',
    category: 'ABONO_FOLIAR',
    aliases: <String>['Nitro Big'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Abono Calcio Boro',
    unit: 'L',
    category: 'ABONO_FOLIAR',
    aliases: <String>['Calcio Boro'],
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Abono Relleno',
    unit: 'L',
    category: 'ABONO_FOLIAR',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Bellator',
    unit: 'L',
    category: 'INOCULANTE',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Germispray',
    unit: 'L',
    category: 'INOCULANTE',
  ),
  SoyCatalogSeedItem(
    canonicalName: 'Germi-100',
    unit: 'L',
    category: 'INOCULANTE',
  ),
];
