import 'dart:math' as math;

import '../../../core/database/app_database.dart';
import '../domain/invoice_scanner_models.dart';

/// Fuzzy matcher from OCR-extracted product text against `productos` and
/// `producto_alias`.
class ProductAliasMatcher {
  const ProductAliasMatcher();

  static const int minSuggestedScore = 55;

  /// Normalizes accents, case, and punctuation for resilient matching.
  static String normalize(String input) {
    const replacements = <String, String>{
      'á': 'a',
      'à': 'a',
      'ä': 'a',
      'â': 'a',
      'é': 'e',
      'è': 'e',
      'ë': 'e',
      'ê': 'e',
      'í': 'i',
      'ì': 'i',
      'ï': 'i',
      'î': 'i',
      'ó': 'o',
      'ò': 'o',
      'ö': 'o',
      'ô': 'o',
      'ú': 'u',
      'ù': 'u',
      'ü': 'u',
      'û': 'u',
      'ñ': 'n',
    };
    final buffer = StringBuffer();
    var lastWasSpace = true;
    for (final rune in input.toLowerCase().runes) {
      var ch = String.fromCharCode(rune);
      ch = replacements[ch] ?? ch;
      final isAlphaNum =
          (ch.codeUnitAt(0) >= 97 && ch.codeUnitAt(0) <= 122) ||
          (ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57);
      if (isAlphaNum) {
        buffer.write(ch);
        lastWasSpace = false;
      } else if (!lastWasSpace) {
        buffer.write(' ');
        lastWasSpace = true;
      }
    }
    return buffer.toString().trim();
  }

  /// Returns the top ranked active product matches for [rawName], or empty if
  /// no candidate meets [minSuggestedScore].
  List<ProductMatchCandidate> rankMatches(
    String rawName, {
    required List<Producto> products,
    required List<ProductoAlias> aliases,
    int limit = 3,
  }) {
    final query = normalize(rawName);
    if (query.isEmpty) {
      return const <ProductMatchCandidate>[];
    }

    final productById = <String, Producto>{
      for (final p in products)
        if (p.activo == 1) p.id: p,
    };

    final bestByProductId = <String, ProductMatchCandidate>{};

    void consider({
      required Producto product,
      required String label,
      required bool isAlias,
    }) {
      final score = _score(query, normalize(label));
      if (score < minSuggestedScore) {
        return;
      }
      final existing = bestByProductId[product.id];
      if (existing == null || score > existing.score) {
        bestByProductId[product.id] = ProductMatchCandidate(
          product: product,
          matchedText: label,
          isAlias: isAlias,
          score: score,
        );
      }
    }

    for (final product in productById.values) {
      consider(
        product: product,
        label: product.nombreCanonico,
        isAlias: false,
      );
    }

    for (final alias in aliases) {
      final product = productById[alias.productoId];
      if (product == null) {
        continue;
      }
      consider(product: product, label: alias.alias, isAlias: true);
    }

    final ranked = bestByProductId.values.toList(growable: false)
      ..sort((a, b) {
        final scoreCmp = b.score.compareTo(a.score);
        if (scoreCmp != 0) {
          return scoreCmp;
        }
        return a.product.nombreCanonico.toLowerCase().compareTo(
          b.product.nombreCanonico.toLowerCase(),
        );
      });

    if (ranked.length <= limit) {
      return ranked;
    }
    return List<ProductMatchCandidate>.unmodifiable(ranked.take(limit));
  }

  /// Returns the single highest-scoring candidate if it meets [minSuggestedScore].
  ProductMatchCandidate? bestMatch(
    String rawName, {
    required List<Producto> products,
    required List<ProductoAlias> aliases,
  }) {
    final matches = rankMatches(
      rawName,
      products: products,
      aliases: aliases,
      limit: 1,
    );
    return matches.isEmpty ? null : matches.first;
  }

  /// Computes a 0..100 similarity score between two raw strings using
  /// [normalize], token overlap, substring containment, and Levenshtein distance.
  static int scoreText(String rawQuery, String rawTarget) =>
      _score(normalize(rawQuery), normalize(rawTarget));

  static int _score(String query, String target) {
    if (query.isEmpty || target.isEmpty) {
      return 0;
    }
    if (query == target) {
      return 100;
    }

    // Token overlap + substring bonus.
    final qTokens = query.split(' ').toSet();
    final tTokens = target.split(' ').toSet();
    final commonTokens = qTokens.intersection(tTokens).length;
    final maxTokens = math.max(qTokens.length, tTokens.length);
    final tokenScore = ((commonTokens * 100) / maxTokens).round();

    var containmentScore = 0;
    if (target.contains(query) || query.contains(target)) {
      final minLen = math.min(query.length, target.length);
      final maxLen = math.max(query.length, target.length);
      containmentScore = (75 + (20 * minLen / maxLen)).round();
    }

    final dist = _levenshtein(query, target);
    final maxLen = math.max(query.length, target.length);
    final levScore = (((maxLen - dist) * 100) / maxLen).round();

    return math.max(levScore, math.max(tokenScore, containmentScore));
  }

  static int _levenshtein(String a, String b) {
    if (a == b) {
      return 0;
    }
    if (a.isEmpty) {
      return b.length;
    }
    if (b.isEmpty) {
      return a.length;
    }

    var prev = List<int>.generate(b.length + 1, (i) => i);
    var curr = List<int>.filled(b.length + 1, 0);

    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      final aCode = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        final cost = aCode == b.codeUnitAt(j - 1) ? 0 : 1;
        curr[j] = math.min(
          math.min(curr[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }
}
