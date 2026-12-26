import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../campanas/domain/campana_models.dart';

/// Default agronomic stage definition seeded for every campaign.
typedef DefaultCampaignStage = ({int order, String name, bool isSeed});

/// Repository managing per-campaign agronomic stages (`campana_etapas`) and
/// keeping `aplicaciones.{orden_etapa, nombre_etapa}` synchronized atomically.
class CampanaEtapasRepository {
  CampanaEtapasRepository(this._db);

  final AppDatabase _db;

  static const int maxOrder = 32767;
  static const int maxNameLength = 120;

  static const List<DefaultCampaignStage> defaultStages =
      <DefaultCampaignStage>[
        (order: 1, name: 'Siembra / Inoc.', isSeed: true),
        (order: 2, name: 'Herbicida', isSeed: false),
        (order: 3, name: '1.º Fung.', isSeed: false),
        (order: 4, name: '2.º Fung.', isSeed: false),
        (order: 5, name: '3.º Fung.', isSeed: false),
        (order: 6, name: 'Secante', isSeed: false),
      ];

  /// Idempotently seeds [defaultStages] (plus any distinct foliar stage names
  /// already present in `aplicaciones`) when [campaignId] has no stages yet.
  Future<void> ensureDefaultStages(String campaignId) async {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    await _db.transaction(() async {
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(normalizedCampaignId))).getSingleOrNull();
      if (campaign == null) {
        throw StateError('Campaign not found: $normalizedCampaignId');
      }

      final existing = await (_db.select(
        _db.campanaEtapas,
      )..where((t) => t.campanaId.equals(normalizedCampaignId))).get();
      if (existing.isNotEmpty) {
        return;
      }

      final now = AppDatabase.nowMicros();
      final seededNames = <String>{};
      var nextOrder = 1;

      for (final stage in defaultStages) {
        await _db
            .into(_db.campanaEtapas)
            .insert(
              CampanaEtapasCompanion.insert(
                id: AppDatabase.newId(),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
                campanaId: normalizedCampaignId,
                orden: stage.order,
                nombre: stage.name,
                esSiembra: Value(stage.isSeed ? 1 : 0),
                createdAt: Value(now),
              ),
            );
        seededNames.add(_normalizeName(stage.name));
        nextOrder = stage.order + 1;
      }

      final appRows = await _db
          .customSelect(
            '''
            SELECT a.nombre_etapa
            FROM aplicaciones a
            LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = a.id
            WHERE a.campana_id = ?
              AND st.id IS NULL
            ORDER BY a.orden_etapa ASC, a.created_at ASC, a.id ASC
            ''',
            variables: <Variable<Object>>[
              Variable.withString(normalizedCampaignId),
            ],
          )
          .get();

      for (final row in appRows) {
        final rawName = row.read<String>('nombre_etapa').trim();
        if (rawName.isEmpty) {
          continue;
        }
        final norm = _normalizeName(rawName);
        if (!seededNames.add(norm)) {
          continue;
        }
        if (nextOrder > maxOrder) {
          break;
        }
        await _db
            .into(_db.campanaEtapas)
            .insert(
              CampanaEtapasCompanion.insert(
                id: AppDatabase.newId(),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
                campanaId: normalizedCampaignId,
                orden: nextOrder,
                nombre: rawName,
                esSiembra: const Value(0),
                createdAt: Value(now),
              ),
            );
        nextOrder++;
      }
    });
  }

  /// Watches all stages of [campaignId] ordered by `orden ASC, createdAt ASC, id ASC`.
  Stream<List<CampanaEtapa>> watchStages(String campaignId) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    return (_db.select(_db.campanaEtapas)
          ..where((t) => t.campanaId.equals(normalizedCampaignId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.orden),
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .watch();
  }

  /// Returns all stages of [campaignId] ordered by `orden ASC, createdAt ASC, id ASC`.
  Future<List<CampanaEtapa>> listStages(String campaignId) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    return (_db.select(_db.campanaEtapas)
          ..where((t) => t.campanaId.equals(normalizedCampaignId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.orden),
            (t) => OrderingTerm.asc(t.createdAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
  }

  /// Creates a new non-seed stage at the end of [campaignId]'s ordered list.
  Future<String> createStage({
    required String campaignId,
    required String name,
  }) async {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    final cleanName = _validateStageName(name);

    return _db.transaction(() async {
      await _requireOpenCampaign(normalizedCampaignId);
      final stages = await listStages(normalizedCampaignId);
      final normTarget = _normalizeName(cleanName);
      if (stages.any((s) => _normalizeName(s.nombre) == normTarget)) {
        throw StateError('Ya existe una etapa llamada "$cleanName".');
      }
      final nextOrder = stages.isEmpty
          ? 1
          : stages.map((s) => s.orden).reduce((a, b) => a > b ? a : b) + 1;
      if (nextOrder > maxOrder) {
        throw StateError('Se alcanzó el límite máximo de etapas ($maxOrder).');
      }

      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.campanaEtapas)
          .insert(
            CampanaEtapasCompanion.insert(
              id: id,
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              campanaId: normalizedCampaignId,
              orden: nextOrder,
              nombre: cleanName,
              esSiembra: const Value(0),
              createdAt: Value(now),
            ),
          );
      return id;
    });
  }

  /// Renames [stageId] and, for foliar stages, propagates `aplicaciones.nombre_etapa`
  /// atomically inside the same transaction.
  Future<void> renameStage({
    required String stageId,
    required String newName,
  }) async {
    final normalizedId = _requireNonBlank(stageId, fieldName: 'stageId');
    final cleanName = _validateStageName(newName);

    await _db.transaction(() async {
      final stage = await (_db.select(
        _db.campanaEtapas,
      )..where((t) => t.id.equals(normalizedId))).getSingleOrNull();
      if (stage == null) {
        throw StateError('No se encontró la etapa solicitada.');
      }
      await _requireOpenCampaign(stage.campanaId);

      final stages = await listStages(stage.campanaId);
      final normTarget = _normalizeName(cleanName);
      if (stages.any(
        (s) => s.id != stage.id && _normalizeName(s.nombre) == normTarget,
      )) {
        throw StateError('Ya existe una etapa llamada "$cleanName".');
      }

      final now = AppDatabase.nowMicros();
      final oldNorm = _normalizeName(stage.nombre);
      await (_db.update(
        _db.campanaEtapas,
      )..where((t) => t.id.equals(stage.id))).write(
        CampanaEtapasCompanion(
          nombre: Value(cleanName),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );

      if (stage.esSiembra == 0) {
        await _db.customStatement(
          '''
          UPDATE aplicaciones
          SET nombre_etapa = ?,
              sync_status = 'PENDING',
              updated_at = ?
          WHERE campana_id = ?
            AND LOWER(TRIM(nombre_etapa)) = ?
            AND id NOT IN (
              SELECT aplicacion_id FROM siembra_tratamientos WHERE campana_id = ?
            )
          ''',
          <Object?>[
            cleanName,
            now,
            stage.campanaId,
            oldNorm,
            stage.campanaId,
          ],
        );
        _db.markTablesUpdated({_db.aplicaciones});
      }
    });
  }

  /// Persists the exact stage order `1..N` for [campaignId] and synchronizes
  /// `aplicaciones.orden_etapa` for matching foliar stages atomically.
  Future<void> reorderStages({
    required String campaignId,
    required List<String> orderedStageIds,
  }) async {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );

    await _db.transaction(() async {
      await _requireOpenCampaign(normalizedCampaignId);
      final current = await listStages(normalizedCampaignId);
      if (current.length != orderedStageIds.length) {
        throw StateError(
          'El orden enviado no coincide con las etapas actuales de la campaña.',
        );
      }
      final byId = <String, CampanaEtapa>{
        for (final stage in current) stage.id: stage,
      };
      final seen = <String>{};
      for (final id in orderedStageIds) {
        if (!byId.containsKey(id) || !seen.add(id)) {
          throw StateError(
            'El orden enviado contiene etapas inválidas o duplicadas.',
          );
        }
      }

      final now = AppDatabase.nowMicros();
      for (var i = 0; i < orderedStageIds.length; i++) {
        final stage = byId[orderedStageIds[i]]!;
        final newOrder = i + 1;
        await (_db.update(
          _db.campanaEtapas,
        )..where((t) => t.id.equals(stage.id))).write(
          CampanaEtapasCompanion(
            orden: Value(newOrder),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );

        if (stage.esSiembra == 0) {
          await _db.customStatement(
            '''
            UPDATE aplicaciones
            SET orden_etapa = ?,
                sync_status = 'PENDING',
                updated_at = ?
            WHERE campana_id = ?
              AND LOWER(TRIM(nombre_etapa)) = ?
              AND id NOT IN (
                SELECT aplicacion_id FROM siembra_tratamientos WHERE campana_id = ?
              )
            ''',
            <Object?>[
              newOrder,
              now,
              normalizedCampaignId,
              _normalizeName(stage.nombre),
              normalizedCampaignId,
            ],
          );
        }
      }
      _db.markTablesUpdated({_db.aplicaciones});
    });
  }

  /// Deletes an empty non-seed stage and recompacts the remaining stages to
  /// `orden = 1..N`, updating `aplicaciones.orden_etapa` atomically.
  Future<void> deleteStage(String stageId) async {
    final normalizedId = _requireNonBlank(stageId, fieldName: 'stageId');

    await _db.transaction(() async {
      final stage = await (_db.select(
        _db.campanaEtapas,
      )..where((t) => t.id.equals(normalizedId))).getSingleOrNull();
      if (stage == null) {
        throw StateError('No se encontró la etapa solicitada.');
      }
      await _requireOpenCampaign(stage.campanaId);

      if (stage.esSiembra == 1) {
        throw StateError(
          'La etapa de Siembra / Inoc. puede renombrarse o moverse de orden, pero no eliminarse.',
        );
      }

      final current = await listStages(stage.campanaId);
      if (current.length <= 1) {
        throw StateError('La campaña debe conservar al menos una etapa.');
      }

      final linkedRow = await _db
          .customSelect(
            '''
            SELECT COUNT(*) AS n
            FROM aplicaciones a
            LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = a.id
            WHERE a.campana_id = ?
              AND st.id IS NULL
              AND LOWER(TRIM(a.nombre_etapa)) = ?
            ''',
            variables: <Variable<Object>>[
              Variable.withString(stage.campanaId),
              Variable.withString(_normalizeName(stage.nombre)),
            ],
          )
          .getSingle();
      final linkedCount = linkedRow.read<int>('n');
      if (linkedCount > 0) {
        throw StateError(
          'No puedes eliminar "${stage.nombre}" porque tiene $linkedCount '
          '${linkedCount == 1 ? 'aplicación registrada' : 'aplicaciones registradas'}.',
        );
      }

      await (_db.delete(
        _db.campanaEtapas,
      )..where((t) => t.id.equals(stage.id))).go();

      final remaining = current
          .where((s) => s.id != stage.id)
          .toList(growable: false);
      final now = AppDatabase.nowMicros();
      for (var i = 0; i < remaining.length; i++) {
        final item = remaining[i];
        final newOrder = i + 1;
        await (_db.update(
          _db.campanaEtapas,
        )..where((t) => t.id.equals(item.id))).write(
          CampanaEtapasCompanion(
            orden: Value(newOrder),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );
        if (item.esSiembra == 0) {
          await _db.customStatement(
            '''
            UPDATE aplicaciones
            SET orden_etapa = ?,
                sync_status = 'PENDING',
                updated_at = ?
            WHERE campana_id = ?
              AND LOWER(TRIM(nombre_etapa)) = ?
              AND id NOT IN (
                SELECT aplicacion_id FROM siembra_tratamientos WHERE campana_id = ?
              )
            ''',
            <Object?>[
              newOrder,
              now,
              stage.campanaId,
              _normalizeName(item.nombre),
              stage.campanaId,
            ],
          );
        }
      }
      _db.markTablesUpdated({_db.aplicaciones});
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
      throw StateError(
        'La campaña está cerrada y no permite editar etapas.',
      );
    }
    return campaign;
  }

  String _validateStageName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Ingresa el nombre de la etapa.');
    }
    if (trimmed.length > maxNameLength) {
      throw ArgumentError('Máximo $maxNameLength caracteres.');
    }
    return trimmed;
  }

  String _requireNonBlank(String value, {required String fieldName}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(value, fieldName, 'Must not be blank');
    }
    return trimmed;
  }

  static String _normalizeName(String raw) => raw.trim().toLowerCase();
}
