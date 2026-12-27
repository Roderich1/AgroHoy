import '../../../core/database/app_database.dart';
import '../../campanas/domain/campana_models.dart';
import '../../catalogo/domain/catalogo_models.dart';
import '../../ocr/data/product_alias_matcher.dart';

/// Conservative semantic prefill resolver mapping untrusted voice hints onto
/// existing local campaign entities.
///
/// Only accepts matches with score `>= 80` and a clear lead of `>= 10` over
/// the runner-up candidate.
abstract final class VoicePrefillResolver {
  static const int minScore = 80;
  static const int minLead = 10;

  static final RegExp _quantityPattern = RegExp(r'(\d+(?:[.,]\d+)?)');

  /// Matches a grower (`productores`) ID from a voice [partyHint].
  static String? matchProducerId(
    String? partyHint,
    List<Productor> producers,
  ) {
    final query = _cleanHint(partyHint);
    if (query == null) return null;
    final candidates = <_Scored<String>>[];
    for (final producer in producers) {
      if (producer.activo != 1) continue;
      final score = ProductAliasMatcher.scoreText(query, producer.nombre);
      if (score >= minScore) {
        candidates.add(_Scored(producer.id, score));
      }
    }
    return _pickUniqueWinner(candidates);
  }

  /// Matches a supplier (`proveedores`) ID from a voice [partyHint].
  static String? matchSupplierId(
    String? partyHint,
    List<Proveedor> suppliers,
  ) {
    final query = _cleanHint(partyHint);
    if (query == null) return null;
    final candidates = <_Scored<String>>[];
    for (final supplier in suppliers) {
      final score = ProductAliasMatcher.scoreText(query, supplier.nombre);
      if (score >= minScore) {
        candidates.add(_Scored(supplier.id, score));
      }
    }
    return _pickUniqueWinner(candidates);
  }

  /// Matches a campaign plot (`campana_lotes`) ID from [plotHint] and optional
  /// [partyHint] (grower name).
  static String? matchPlotId({
    String? plotHint,
    String? partyHint,
    required List<PlotWithRelations> plots,
  }) {
    if (plots.isEmpty) return null;
    final cleanPlot = _cleanHint(plotHint);
    final cleanParty = _cleanHint(partyHint);
    if (cleanPlot == null && cleanParty == null) return null;

    var pool = plots;
    if (cleanParty != null) {
      final growerFiltered = plots.where((p) {
        return ProductAliasMatcher.scoreText(cleanParty, p.productor.nombre) >=
            minScore;
      }).toList(growable: false);
      if (growerFiltered.isNotEmpty) {
        pool = growerFiltered;
        if (cleanPlot == null) {
          return pool.length == 1 ? pool.first.lote.id : null;
        }
      }
    }

    if (cleanPlot == null) return null;

    final candidates = <_Scored<String>>[];
    for (final entry in pool) {
      final plotName = entry.lote.nombreLote;
      final scorePlot = ProductAliasMatcher.scoreText(cleanPlot, plotName);
      final scoreCombined = ProductAliasMatcher.scoreText(
        cleanPlot,
        '${entry.productor.nombre} $plotName',
      );
      final best = scorePlot >= scoreCombined ? scorePlot : scoreCombined;
      if (best >= minScore) {
        candidates.add(_Scored(entry.lote.id, best));
      }
    }
    return _pickUniqueWinner(candidates);
  }

  /// Matches an active [Producto] from a voice [productHint] using
  /// [ProductAliasMatcher.rankMatches] against canonical names and aliases.
  static Producto? matchProduct(
    String? productHint, {
    required List<Producto> products,
    required List<ProductoAlias> aliases,
  }) {
    final query = _cleanHint(productHint);
    if (query == null) return null;
    const matcher = ProductAliasMatcher();
    final ranked = matcher.rankMatches(
      query,
      products: products,
      aliases: aliases,
      limit: 2,
    );
    if (ranked.isEmpty) return null;
    final best = ranked.first;
    if (best.score < minScore) return null;
    if (ranked.length > 1 && best.score - ranked[1].score < minLead) {
      return null;
    }
    return best.product;
  }

  /// Extracts a normalized numeric quantity string (dot decimal) from a voice
  /// hint such as `'40 litros' -> '40'`, `'2,5 L' -> '2.5'`, `'15 kg' -> '15'`.
  static String? extractQuantityNumber(String? quantityHint) {
    final raw = quantityHint?.trim();
    if (raw == null || raw.isEmpty) return null;
    final match = _quantityPattern.firstMatch(raw);
    if (match == null) return null;
    final token = match.group(1);
    if (token == null || token.isEmpty) return null;
    return token.replaceAll(',', '.');
  }

  /// Convenience helper matching a [ProductoWithAliases] list directly.
  static Producto? matchProductFromCatalog(
    String? productHint,
    List<ProductoWithAliases> catalog,
  ) {
    final products = catalog.map((e) => e.producto).toList(growable: false);
    final aliases = catalog
        .expand((e) => e.aliases)
        .toList(growable: false);
    return matchProduct(productHint, products: products, aliases: aliases);
  }

  static String? _cleanHint(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final normalized = ProductAliasMatcher.normalize(trimmed);
    return normalized.isEmpty ? null : normalized;
  }

  static String? _pickUniqueWinner(List<_Scored<String>> candidates) {
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final best = candidates.first;
    if (best.score < minScore) return null;
    if (candidates.length > 1 && best.score - candidates[1].score < minLead) {
      return null;
    }
    return best.value;
  }
}

final class _Scored<T> {
  const _Scored(this.value, this.score);

  final T value;
  final int score;
}
