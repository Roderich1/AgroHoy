import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../domain/catalogo_models.dart';
import 'catalogo_repository.dart';

final catalogoRepositoryProvider = Provider<CatalogoRepository>((ref) {
  return CatalogoRepository(ref.watch(appDatabaseProvider));
});

final catalogoStreamProvider = StreamProvider.autoDispose
    .family<List<ProductoWithAliases>, String>((ref, query) {
      return ref.watch(catalogoRepositoryProvider).watchCatalogo(query: query);
    });

final productosStreamProvider = StreamProvider.autoDispose<List<Producto>>((
  ref,
) {
  return ref.watch(catalogoRepositoryProvider).watchProductos();
});
