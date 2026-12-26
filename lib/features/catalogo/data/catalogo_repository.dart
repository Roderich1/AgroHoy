import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../domain/catalogo_models.dart';
import '../domain/soy_catalog_seed.dart';

/// Typed Drift repository for canonical products and commercial aliases.
class CatalogoRepository {
  CatalogoRepository(this._db);

  final AppDatabase _db;

  Stream<List<ProductoWithAliases>> watchCatalogo({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    final joinedQuery =
        _db.select(_db.productos).join([
          leftOuterJoin(
            _db.productoAlias,
            _db.productoAlias.productoId.equalsExp(_db.productos.id),
          ),
        ])..orderBy([
          OrderingTerm.desc(_db.productos.activo),
          OrderingTerm.asc(_db.productos.nombreCanonico),
          OrderingTerm.asc(_db.productoAlias.alias),
        ]);

    return joinedQuery.watch().map((rows) {
      final grouped = <String, _ProductoGroupBuilder>{};
      for (final row in rows) {
        final producto = row.readTable(_db.productos);
        final alias = row.readTableOrNull(_db.productoAlias);
        final bucket = grouped.putIfAbsent(
          producto.id,
          () => _ProductoGroupBuilder(producto),
        );
        if (alias != null) {
          bucket.aliases.add(alias);
        }
      }

      final allItems = grouped.values
          .map(
            (builder) => ProductoWithAliases(
              producto: builder.producto,
              aliases: List<ProductoAlias>.unmodifiable(builder.aliases),
            ),
          )
          .toList(growable: false);

      if (normalized.isEmpty) {
        return allItems;
      }

      return allItems
          .where((item) {
            if (item.producto.nombreCanonico.toLowerCase().contains(
              normalized,
            )) {
              return true;
            }
            if (ProductoCategorias.label(item.producto.categoria)
                .toLowerCase()
                .contains(normalized)) {
              return true;
            }
            return item.aliases.any(
              (alias) => alias.alias.toLowerCase().contains(normalized),
            );
          })
          .toList(growable: false);
    });
  }

  Stream<List<Producto>> watchProductos() {
    final statement = _db.select(_db.productos)
      ..orderBy([
        (t) => OrderingTerm.desc(t.activo),
        (t) => OrderingTerm.asc(t.nombreCanonico),
      ]);
    return statement.watch();
  }

  Future<Producto?> getProductoById(String id) {
    return (_db.select(_db.productos)..where((t) => t.id.equals(id)))
        .getSingleOrNull();
  }

  Future<String> createProducto({
    required String nombreCanonico,
    required String unidad,
    required String categoria,
    bool activo = true,
  }) async {
    final id = AppDatabase.newId();
    final now = AppDatabase.nowMicros();
    await _db
        .into(_db.productos)
        .insert(
          ProductosCompanion.insert(
            id: id,
            syncStatus: const Value('PENDING'),
            nombreCanonico: nombreCanonico.trim(),
            unidad: unidad,
            categoria: categoria,
            activo: Value(activo ? 1 : 0),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return id;
  }

  Future<void> updateProducto({
    required String id,
    required String nombreCanonico,
    required String unidad,
    required String categoria,
    required bool activo,
  }) async {
    final now = AppDatabase.nowMicros();
    await (_db.update(_db.productos)..where((t) => t.id.equals(id))).write(
      ProductosCompanion(
        nombreCanonico: Value(nombreCanonico.trim()),
        unidad: Value(unidad),
        categoria: Value(categoria),
        activo: Value(activo ? 1 : 0),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
  }

  Future<void> deleteProducto(String id) async {
    await (_db.delete(_db.productos)..where((t) => t.id.equals(id))).go();
  }

  Future<String> createAlias({
    required String productoId,
    required String alias,
  }) async {
    final id = AppDatabase.newId();
    final now = AppDatabase.nowMicros();
    await _db
        .into(_db.productoAlias)
        .insert(
          ProductoAliasCompanion.insert(
            id: id,
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
            productoId: productoId,
            alias: alias.trim(),
          ),
        );
    return id;
  }

  Future<void> updateAlias({
    required String id,
    required String productoId,
    required String alias,
  }) async {
    final now = AppDatabase.nowMicros();
    await (_db.update(_db.productoAlias)..where((t) => t.id.equals(id))).write(
      ProductoAliasCompanion(
        productoId: Value(productoId),
        alias: Value(alias.trim()),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
  }

  Future<void> deleteAlias(String id) async {
    await (_db.delete(_db.productoAlias)..where((t) => t.id.equals(id))).go();
  }

  /// Idempotently inserts the default Bolivian soybean input catalog and its
  /// commercial aliases inside a single transaction, comparing case-insensitively
  /// so existing products/aliases are never duplicated.
  Future<SoyCatalogSeedResult> seedDefaultSoyCatalog({
    List<SoyCatalogSeedItem> items = kDefaultSoyCatalogSeed,
  }) {
    return _db.transaction(() async {
      final existingProducts = await _db.select(_db.productos).get();
      final existingAliases = await _db.select(_db.productoAlias).get();

      final productIdByName = <String, String>{
        for (final p in existingProducts)
          p.nombreCanonico.trim().toLowerCase(): p.id,
      };
      final aliasKeys = <String>{
        for (final a in existingAliases) a.alias.trim().toLowerCase(),
      };

      var insertedProducts = 0;
      var insertedAliases = 0;
      var skippedProducts = 0;
      final now = AppDatabase.nowMicros();

      for (final item in items) {
        final nameKey = item.canonicalName.trim().toLowerCase();
        var productId = productIdByName[nameKey];
        if (productId == null) {
          productId = AppDatabase.newId();
          await _db
              .into(_db.productos)
              .insert(
                ProductosCompanion.insert(
                  id: productId,
                  syncStatus: const Value('PENDING'),
                  nombreCanonico: item.canonicalName.trim(),
                  unidad: item.unit,
                  categoria: item.category,
                  activo: const Value(1),
                  createdAt: Value(now),
                  updatedAt: Value(now),
                ),
              );
          productIdByName[nameKey] = productId;
          insertedProducts++;
        } else {
          skippedProducts++;
        }

        for (final rawAlias in item.aliases) {
          final alias = rawAlias.trim();
          final aliasKey = alias.toLowerCase();
          if (alias.isEmpty || aliasKeys.contains(aliasKey)) {
            continue;
          }
          await _db
              .into(_db.productoAlias)
              .insert(
                ProductoAliasCompanion.insert(
                  id: AppDatabase.newId(),
                  syncStatus: const Value('PENDING'),
                  updatedAt: Value(now),
                  productoId: productId,
                  alias: alias,
                ),
              );
          aliasKeys.add(aliasKey);
          insertedAliases++;
        }
      }

      return SoyCatalogSeedResult(
        insertedProducts: insertedProducts,
        insertedAliases: insertedAliases,
        skippedProducts: skippedProducts,
      );
    });
  }
}

class _ProductoGroupBuilder {
  _ProductoGroupBuilder(this.producto);

  final Producto producto;
  final List<ProductoAlias> aliases = <ProductoAlias>[];
}
