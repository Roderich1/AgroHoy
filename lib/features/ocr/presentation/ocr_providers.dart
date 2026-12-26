import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/product_alias_matcher.dart';

final productAliasMatcherProvider = Provider<ProductAliasMatcher>((ref) {
  return const ProductAliasMatcher();
});
