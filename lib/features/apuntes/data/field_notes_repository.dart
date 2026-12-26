import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/field_note_models.dart';

export '../../../core/database/app_database.dart' show ApunteCampo;
export '../domain/field_note_models.dart';

/// Local offline-first repository for quick field notes (`apuntes_campo`).
final class FieldNotesRepository {
  FieldNotesRepository(this._db);

  final AppDatabase _db;

  Future<String> createNote({
    required String campaignId,
    required String date,
    required String note,
    int? estimatedAmountCents,
    String? photoPath,
  }) async {
    final normalizedCampaignId = _requireNonBlank(campaignId, 'campaña');
    final normalizedDate = _requireIsoDate(date);
    final normalizedNote = _requireNonBlank(note, 'nota', maxLength: 300);
    if (estimatedAmountCents != null &&
        (estimatedAmountCents < 1 ||
            estimatedAmountCents > ScaledDecimal.maxCentsScale2)) {
      throw ArgumentError(
        'El monto estimado debe ser mayor que cero y estar dentro del rango permitido.',
      );
    }
    final cleanPhoto = photoPath?.trim();
    final photoOrNull = cleanPhoto == null || cleanPhoto.isEmpty
        ? null
        : cleanPhoto;

    return _db.transaction(() async {
      await _requireOpenCampaign(normalizedCampaignId);
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.apuntesCampo)
          .insert(
            ApuntesCampoCompanion.insert(
              id: id,
              campanaId: normalizedCampaignId,
              fecha: normalizedDate,
              nota: normalizedNote,
              montoEstimadoBs: Value(estimatedAmountCents),
              fotoUrl: Value(photoOrNull),
              estado: const Value(FieldNoteStates.pendiente),
              createdAt: now,
              updatedAt: now,
            ),
          );
      return id;
    });
  }

  Stream<List<ApunteCampo>> watchPendingNotes(String campaignId) {
    return (_db.select(_db.apuntesCampo)
          ..where(
            (t) =>
                t.campanaId.equals(campaignId) &
                t.estado.equals(FieldNoteStates.pendiente),
          )
          ..orderBy([
            (t) => OrderingTerm.desc(t.fecha),
            (t) => OrderingTerm.desc(t.createdAt),
            (t) => OrderingTerm.desc(t.id),
          ]))
        .watch();
  }

  Stream<List<ApunteCampo>> watchAllNotes(String campaignId) {
    return (_db.select(_db.apuntesCampo)
          ..where((t) => t.campanaId.equals(campaignId))
          ..orderBy([
            (t) => OrderingTerm.desc(t.fecha),
            (t) => OrderingTerm.desc(t.createdAt),
            (t) => OrderingTerm.desc(t.id),
          ]))
        .watch();
  }

  Future<void> discardNote(String noteId) {
    return _db.transaction(() async {
      final note = await (_db.select(
        _db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).getSingleOrNull();
      if (note == null) {
        throw StateError('No se encontró el apunte.');
      }
      await _requireOpenCampaign(note.campanaId);
      if (note.estado != FieldNoteStates.pendiente) {
        throw StateError('Solo se pueden descartar apuntes pendientes.');
      }
      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).write(
        ApuntesCampoCompanion(
          estado: const Value(FieldNoteStates.descartado),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );
    });
  }

  /// Restores a previously discarded field note back to `PENDIENTE`.
  Future<void> restoreNote(String noteId) {
    return _db.transaction(() async {
      final note = await (_db.select(
        _db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).getSingleOrNull();
      if (note == null) {
        throw StateError('No se encontró el apunte.');
      }
      await _requireOpenCampaign(note.campanaId);
      if (note.estado != FieldNoteStates.descartado) {
        throw StateError('Solo se pueden restaurar apuntes descartados.');
      }
      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).write(
        ApuntesCampoCompanion(
          estado: const Value(FieldNoteStates.pendiente),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );
    });
  }

  /// Atomically runs [saveDestination] and marks [noteId] as `CONVERTIDO`,
  /// preventing double conversion and verifying the target row belongs to the
  /// same open campaign.
  Future<String> convertNote({
    required String noteId,
    required String destinationType,
    required Future<String> Function() saveDestination,
  }) {
    if (destinationType != FieldNoteDestinations.compra &&
        destinationType != FieldNoteDestinations.costoOperativo &&
        destinationType != FieldNoteDestinations.caja) {
      throw ArgumentError('Destino de conversión no válido: $destinationType');
    }

    return _db.transaction(() async {
      final note = await (_db.select(
        _db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).getSingleOrNull();
      if (note == null) {
        throw StateError('No se encontró el apunte.');
      }
      await _requireOpenCampaign(note.campanaId);
      if (note.estado != FieldNoteStates.pendiente) {
        throw StateError('Este apunte ya fue convertido o descartado.');
      }

      final destinationId = await saveDestination();
      final exists = await _destinationExistsInCampaign(
        destinationType: destinationType,
        destinationId: destinationId,
        campaignId: note.campanaId,
      );
      if (!exists) {
        throw StateError(
          'El registro destino no existe en la campaña del apunte.',
        );
      }

      await markConverted(
        noteId: noteId,
        destinationType: destinationType,
        destinationId: destinationId,
      );
      return destinationId;
    });
  }

  /// Marks a pending field note as `CONVERTIDO` inside the current transaction
  /// or its own transaction if called standalone.
  Future<void> markConverted({
    required String noteId,
    required String destinationType,
    required String destinationId,
  }) {
    if (destinationType != FieldNoteDestinations.compra &&
        destinationType != FieldNoteDestinations.costoOperativo &&
        destinationType != FieldNoteDestinations.caja) {
      throw ArgumentError('Destino de conversión no válido: $destinationType');
    }
    final cleanDestId = _requireNonBlank(destinationId, 'destinoId');

    return _db.transaction(() async {
      final note = await (_db.select(
        _db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).getSingleOrNull();
      if (note == null) {
        throw StateError('No se encontró el apunte.');
      }
      await _requireOpenCampaign(note.campanaId);
      if (note.estado != FieldNoteStates.pendiente) {
        throw StateError('Este apunte ya fue convertido o descartado.');
      }
      final exists = await _destinationExistsInCampaign(
        destinationType: destinationType,
        destinationId: cleanDestId,
        campaignId: note.campanaId,
      );
      if (!exists) {
        throw StateError(
          'El registro destino no existe en la campaña del apunte.',
        );
      }

      final now = AppDatabase.nowMicros();
      final updated =
          await (_db.update(_db.apuntesCampo)..where(
                (t) =>
                    t.id.equals(noteId) &
                    t.estado.equals(FieldNoteStates.pendiente),
              ))
              .write(
                ApuntesCampoCompanion(
                  estado: const Value(FieldNoteStates.convertido),
                  destinoTipo: Value(destinationType),
                  destinoId: Value(cleanDestId),
                  updatedAt: Value(now),
                  syncStatus: const Value('PENDING'),
                ),
              );
      if (updated != 1) {
        throw StateError('No se pudo convertir el apunte.');
      }
    });
  }

  Future<bool> _destinationExistsInCampaign({
    required String destinationType,
    required String destinationId,
    required String campaignId,
  }) async {
    return switch (destinationType) {
      FieldNoteDestinations.compra =>
        (await (_db.select(_db.notasCompra)..where(
                  (t) =>
                      t.id.equals(destinationId) &
                      t.campanaId.equals(campaignId),
                ))
                .getSingleOrNull()) !=
            null,
      FieldNoteDestinations.costoOperativo =>
        (await (_db.select(_db.costosOperativos)..where(
                  (t) =>
                      t.id.equals(destinationId) &
                      t.campanaId.equals(campaignId),
                ))
                .getSingleOrNull()) !=
            null,
      FieldNoteDestinations.caja =>
        (await (_db.select(_db.cajaMovimientos)..where(
                  (t) =>
                      t.id.equals(destinationId) &
                      t.campanaId.equals(campaignId),
                ))
                .getSingleOrNull()) !=
            null,
      _ => false,
    };
  }

  Future<void> _requireOpenCampaign(String campaignId) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('No se encontró la campaña.');
    }
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StateError(
        'No se pueden agregar ni modificar apuntes en una campaña cerrada.',
      );
    }
  }

  static String _requireNonBlank(
    String raw,
    String label, {
    int maxLength = 120,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.runes.length > maxLength) {
      throw ArgumentError(
        'El campo $label debe tener entre 1 y $maxLength caracteres.',
      );
    }
    return trimmed;
  }

  static String _requireIsoDate(String raw) {
    final text = raw.trim();
    final parsed = DateTime.tryParse(text);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text) ||
        parsed == null ||
        parsed.year < 1 ||
        parsed.toIso8601String().split('T').first != text) {
      throw ArgumentError('Indica una fecha válida en formato AAAA-MM-DD.');
    }
    return text;
  }
}
