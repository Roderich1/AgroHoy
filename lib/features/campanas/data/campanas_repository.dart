import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../aplicaciones/data/campana_etapas_repository.dart';
import '../domain/campana_models.dart';

/// Typed Drift repository for campaigns, growers, and campaign plots.
class CampanasRepository {
  CampanasRepository(this._db);

  final AppDatabase _db;

  Stream<List<Campana>> watchCampanas({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    final statement = _db.select(_db.campanas)
      ..orderBy([
        (t) => OrderingTerm.desc(t.fechaInicio),
        (t) => OrderingTerm.asc(t.nombre),
      ]);
    return statement.watch().map((rows) {
      if (normalized.isEmpty) {
        return rows;
      }
      return rows
          .where(
            (row) =>
                row.nombre.toLowerCase().contains(normalized) ||
                CampanaEstados.label(row.estado)
                    .toLowerCase()
                    .contains(normalized),
          )
          .toList(growable: false);
    });
  }

  Future<String> createCampana({
    required String nombre,
    required String estado,
    required String fechaInicio,
    String? fechaFin,
  }) async {
    return _db.transaction(() async {
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.campanas)
          .insert(
            CampanasCompanion.insert(
              id: id,
              syncStatus: const Value('PENDING'),
              nombre: nombre.trim(),
              estado: Value(estado),
              fechaInicio: fechaInicio.trim(),
              fechaFin: Value(_normalizeOptional(fechaFin)),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await CampanaEtapasRepository(_db).ensureDefaultStages(id);
      return id;
    });
  }

  Future<Campana> _requireOpenCampaign(String campaignId) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('Campaign not found: $campaignId');
    }
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StateError('Closed campaign cannot be modified: $campaignId');
    }
    return campaign;
  }

  Future<void> updateCampana({
    required String id,
    required String nombre,
    required String estado,
    required String fechaInicio,
    String? fechaFin,
  }) async {
    await _db.transaction(() async {
      await _requireOpenCampaign(id);
      final now = AppDatabase.nowMicros();
      await (_db.update(_db.campanas)..where((t) => t.id.equals(id))).write(
        CampanasCompanion(
          nombre: Value(nombre.trim()),
          estado: Value(estado),
          fechaInicio: Value(fechaInicio.trim()),
          fechaFin: Value(_normalizeOptional(fechaFin)),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );
    });
  }

  Future<void> deleteCampana(String id) async {
    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (existing != null && existing.estado == CampanaEstados.cerrada) {
        throw StateError('Closed campaign cannot be deleted: $id');
      }
      await (_db.delete(_db.campanas)..where((t) => t.id.equals(id))).go();
    });
  }

  Stream<List<Productor>> watchProductores({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    final statement = _db.select(_db.productores)
      ..orderBy([
        (t) => OrderingTerm.desc(t.activo),
        (t) => OrderingTerm.asc(t.nombre),
      ]);
    return statement.watch().map((rows) {
      if (normalized.isEmpty) {
        return rows;
      }
      return rows
          .where(
            (row) =>
                row.nombre.toLowerCase().contains(normalized) ||
                (row.telefono ?? '').toLowerCase().contains(normalized),
          )
          .toList(growable: false);
    });
  }

  Future<String> createProductor({
    required String nombre,
    String? telefono,
    bool activo = true,
  }) async {
    final id = AppDatabase.newId();
    final now = AppDatabase.nowMicros();
    await _db
        .into(_db.productores)
        .insert(
          ProductoresCompanion.insert(
            id: id,
            syncStatus: const Value('PENDING'),
            nombre: nombre.trim(),
            telefono: Value(_normalizeOptional(telefono)),
            activo: Value(activo ? 1 : 0),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
    return id;
  }

  Future<void> updateProductor({
    required String id,
    required String nombre,
    String? telefono,
    required bool activo,
  }) async {
    final now = AppDatabase.nowMicros();
    await (_db.update(_db.productores)..where((t) => t.id.equals(id))).write(
      ProductoresCompanion(
        nombre: Value(nombre.trim()),
        telefono: Value(_normalizeOptional(telefono)),
        activo: Value(activo ? 1 : 0),
        syncStatus: const Value('PENDING'),
        updatedAt: Value(now),
      ),
    );
  }

  Future<void> deleteProductor(String id) async {
    await (_db.delete(_db.productores)..where((t) => t.id.equals(id))).go();
  }

  Stream<List<PlotWithRelations>> watchLotes({String query = ''}) {
    final normalized = query.trim().toLowerCase();
    final joinedQuery =
        _db.select(_db.campanaLotes).join([
          innerJoin(
            _db.campanas,
            _db.campanas.id.equalsExp(_db.campanaLotes.campanaId),
          ),
          innerJoin(
            _db.productores,
            _db.productores.id.equalsExp(_db.campanaLotes.productorId),
          ),
        ])..orderBy([
          OrderingTerm.asc(_db.campanas.nombre),
          OrderingTerm.asc(_db.productores.nombre),
          OrderingTerm.asc(_db.campanaLotes.nombreLote),
        ]);

    return joinedQuery.watch().map((rows) {
      final mapped = rows
          .map(
            (row) => PlotWithRelations(
              lote: row.readTable(_db.campanaLotes),
              campana: row.readTable(_db.campanas),
              productor: row.readTable(_db.productores),
            ),
          )
          .toList(growable: false);

      if (normalized.isEmpty) {
        return mapped;
      }

      return mapped
          .where(
            (entry) =>
                entry.lote.nombreLote.toLowerCase().contains(normalized) ||
                entry.campana.nombre.toLowerCase().contains(normalized) ||
                entry.productor.nombre.toLowerCase().contains(normalized),
          )
          .toList(growable: false);
    });
  }

  Future<String> createLote({
    required String campanaId,
    required String productorId,
    required String nombreLote,
    required int hectareasScale2,
  }) async {
    return _db.transaction(() async {
      await _requireOpenCampaign(campanaId);
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.campanaLotes)
          .insert(
            CampanaLotesCompanion.insert(
              id: id,
              syncStatus: const Value('PENDING'),
              campanaId: campanaId,
              productorId: productorId,
              nombreLote: Value(nombreLote.trim()),
              hectareas: hectareasScale2,
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    });
  }

  Future<void> updateLote({
    required String id,
    required String campanaId,
    required String productorId,
    required String nombreLote,
    required int hectareasScale2,
  }) async {
    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.campanaLotes,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (existing != null) {
        await _requireOpenCampaign(existing.campanaId);
      }
      await _requireOpenCampaign(campanaId);
      final now = AppDatabase.nowMicros();
      await (_db.update(_db.campanaLotes)..where((t) => t.id.equals(id))).write(
        CampanaLotesCompanion(
          campanaId: Value(campanaId),
          productorId: Value(productorId),
          nombreLote: Value(nombreLote.trim()),
          hectareas: Value(hectareasScale2),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );
    });
  }

  Future<void> deleteLote(String id) async {
    await _db.transaction(() async {
      final existing = await (_db.select(
        _db.campanaLotes,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (existing != null) {
        await _requireOpenCampaign(existing.campanaId);
      }
      await (_db.delete(_db.campanaLotes)..where((t) => t.id.equals(id))).go();
    });
  }

  String? _normalizeOptional(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }
}
