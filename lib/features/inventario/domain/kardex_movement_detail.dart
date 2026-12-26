import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../data/inventario_repository.dart';

final RegExp _uuidPattern = RegExp(
  r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
);

/// Enriched read model joining a `movimientos_kardex` row with its purchase,
/// application/seed-treatment, stock-layer provenance, and physical-count
/// context without exposing raw UUIDs or technical codes to the UI.
@immutable
class KardexMovementDetail {
  const KardexMovementDetail({
    required this.movement,
    this.purchaseNoteId,
    this.purchaseNoteNumber,
    this.purchaseDate,
    this.supplierName,
    this.purchaseDestination,
    this.applicationId,
    this.seedTreatmentId,
    this.producerName,
    this.plotName,
    this.stageOrder,
    this.stageName,
    this.applicationDate,
    this.lotEntryDate,
    this.lotInitialQtyScale4,
    this.lotAvailableQtyScale4,
    this.lotIsPrepaid,
    this.lotOwnerName,
    this.lotSourceNoteId,
    this.lotSourceNoteNumber,
    this.lotSourceSupplierName,
    this.physicalCountId,
    this.physicalCountDate,
    this.physicalCountTheoreticalScale4,
    this.physicalCountPhysicalScale4,
    this.physicalCountDeltaScale4,
  });

  final MovimientoKardex movement;

  // Purchase / return context
  final String? purchaseNoteId;
  final String? purchaseNoteNumber;
  final String? purchaseDate;
  final String? supplierName;
  final String? purchaseDestination;

  // Application / seed-treatment context
  final String? applicationId;
  final String? seedTreatmentId;
  final String? producerName;
  final String? plotName;
  final int? stageOrder;
  final String? stageName;
  final String? applicationDate;

  // Stock layer provenance (`lotes_stock`)
  final String? lotEntryDate;
  final int? lotInitialQtyScale4;
  final int? lotAvailableQtyScale4;
  final bool? lotIsPrepaid;
  final String? lotOwnerName;
  final String? lotSourceNoteId;
  final String? lotSourceNoteNumber;
  final String? lotSourceSupplierName;

  // Physical count context (`conteos_fisicos`)
  final String? physicalCountId;
  final String? physicalCountDate;
  final int? physicalCountTheoreticalScale4;
  final int? physicalCountPhysicalScale4;
  final int? physicalCountDeltaScale4;

  /// `true` for internal zero-quantity technical markers (e.g. `ANULACION_ITEM`).
  bool get isZeroTechnicalMarker => movement.cantidadSigned == 0;

  /// Primary human-readable origin/destination summary in neutral Spanish.
  String? get primaryContextLine {
    switch (movement.tipo) {
      case KardexMovementTypes.compra:
        final noteNum = _nonEmpty(purchaseNoteNumber);
        if (noteNum == null) {
          return null;
        }
        final parts = <String>['Nota $noteNum'];
        final supplier = _nonEmpty(supplierName);
        if (supplier != null) {
          parts.add(supplier);
        }
        final destLabel = _shortDestinationLabel(purchaseDestination);
        if (destLabel != null) {
          parts.add(destLabel);
        }
        return parts.join(' · ');

      case KardexMovementTypes.devolucion:
        final rawObs = movement.observaciones?.trim() ?? '';
        final prefix = rawObs.startsWith('ANULACION_NOTA:')
            ? 'Anulación'
            : rawObs == 'REVERSA_EDICION_ITEM'
            ? 'Edición de ítem'
            : rawObs.startsWith('REVERSA_DEVOLUCION')
            ? 'Reversa de devolución'
            : 'Devolución';
        final noteNum = _nonEmpty(purchaseNoteNumber);
        final supplier = _nonEmpty(supplierName);
        final parts = <String>[prefix];
        if (noteNum != null) {
          parts.add('Nota $noteNum');
        }
        if (supplier != null) {
          parts.add(supplier);
        }
        return parts.length > 1 ? parts.join(' · ') : null;

      case KardexMovementTypes.aplicacion:
        final parts = <String>[];
        final producer = _nonEmpty(producerName);
        final plot = _nonEmpty(plotName);
        final stage = _nonEmpty(stageName);
        if (producer != null) {
          parts.add(producer);
        }
        if (plot != null) {
          parts.add(plot);
        }
        if (seedTreatmentId != null) {
          parts.add('Siembra / Inoc.');
        } else if (stage != null) {
          parts.add(stageOrder != null ? '$stageOrder. $stage' : stage);
        }
        return parts.isEmpty ? null : parts.join(' · ');

      case KardexMovementTypes.saldoInicial:
        final owner = _nonEmpty(lotOwnerName);
        final parts = <String>[
          owner != null ? 'Prepagado de $owner' : 'Bodega común',
        ];
        final entryDate = _nonEmpty(lotEntryDate);
        if (entryDate != null) {
          parts.add('Ingreso $entryDate');
        }
        return parts.join(' · ');

      case KardexMovementTypes.ajusteConteo:
        final parts = <String>[
          movement.cantidadSigned < 0
              ? 'Merma al cierre'
              : 'Excedente al cierre',
        ];
        final countDate = _nonEmpty(physicalCountDate);
        if (countDate != null) {
          parts.add('Conteo $countDate');
        }
        return parts.join(' · ');

      default:
        return null;
    }
  }

  /// Stock-layer origin line for applications and count shortages.
  String? get lotProvenanceLine {
    final isRelevantType =
        movement.tipo == KardexMovementTypes.aplicacion ||
        (movement.tipo == KardexMovementTypes.ajusteConteo &&
            movement.cantidadSigned < 0);
    if (!isRelevantType || movement.loteStockId == null) {
      return null;
    }
    final sourceNote = _nonEmpty(lotSourceNoteNumber);
    if (sourceNote != null) {
      final sourceSupplier = _nonEmpty(lotSourceSupplierName);
      return sourceSupplier != null
          ? 'Lote: Nota $sourceNote · $sourceSupplier'
          : 'Lote: Nota $sourceNote';
    }
    if (lotIsPrepaid == true) {
      final owner = _nonEmpty(lotOwnerName);
      return 'Lote: Saldo inicial (${owner ?? 'Bodega común'})';
    }
    return null;
  }

  /// User-safe cleaned notes translating internal markers and removing UUIDs.
  String? get cleanNotes {
    final raw = movement.observaciones?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }
    if (raw == 'ANULACION_ITEM') {
      return 'Registro de anulación de ítem';
    }
    if (raw == 'ANULACION_ITEM: reversión de consumo') {
      return 'Reversión por anulación o edición de ítem';
    }
    if (raw == 'REVERSA_EDICION_ITEM') {
      return 'Reversa por edición de ítem en compra';
    }
    if (raw == 'LIQUIDACION_PENDIENTE') {
      return 'Liquidación de pendiente sin factura';
    }
    if (raw.startsWith('ANULACION_NOTA:')) {
      final rest = _stripUuids(raw.substring('ANULACION_NOTA:'.length));
      return rest.isEmpty ? 'Anulación de nota' : 'Motivo: $rest';
    }
    if (raw.startsWith('REVERSA_DEVOLUCION_SIN_LOTE:')) {
      final rest = _stripUuids(
        raw.substring('REVERSA_DEVOLUCION_SIN_LOTE:'.length),
      );
      return rest.isEmpty
          ? 'Reversa de devolución'
          : 'Reversa de devolución: $rest';
    }
    if (raw.startsWith('REVERSA_DEVOLUCION:')) {
      final rest = _stripUuids(raw.substring('REVERSA_DEVOLUCION:'.length));
      return rest.isEmpty
          ? 'Reversa de devolución'
          : 'Reversa de devolución: $rest';
    }
    if (raw.startsWith('PENDIENTE_FACTURA:')) {
      final lower = raw.toLowerCase();
      if (lower.contains('liquidación') || lower.contains('liquidacion')) {
        return 'Pendiente de factura: liquidación contra lote';
      }
      if (lower.contains('anulación de ítem') ||
          lower.contains('anulacion de item')) {
        return 'Pendiente de factura: anulación de ítem';
      }
      final cleaned = _stripUuids(
        raw
            .substring('PENDIENTE_FACTURA:'.length)
            .replaceAll(RegExp(r'contra lote\s*'), ''),
      );
      if (cleaned.isEmpty) {
        return 'Pendiente de factura: consumo sin lote asignado';
      }
      return 'Pendiente de factura: $cleaned';
    }
    if (raw.startsWith('REASIGNACION_LOTE:')) {
      final rest = _stripUuids(raw.substring('REASIGNACION_LOTE:'.length))
          .replaceAll(RegExp(r'\bde\s+lote\b', caseSensitive: false), 'de lote')
          .replaceAll(RegExp(r'\ba\s+lote\b', caseSensitive: false), 'a lote')
          .trim();
      if (rest.isEmpty) {
        return 'Reasignación de lote';
      }
      final lower = rest.toLowerCase();
      if (lower.contains('liberación') || lower.contains('liberacion')) {
        return 'Reasignación de lote (liberación)';
      }
      if (lower.contains('asignación') || lower.contains('asignacion')) {
        return 'Reasignación de lote (asignación)';
      }
      return 'Reasignación de lote';
    }
    if (raw.startsWith('AJUSTE_CONTEO:')) {
      final rest = _stripUuids(raw.substring('AJUSTE_CONTEO:'.length));
      return rest.isEmpty ? null : rest;
    }

    final sanitized = _stripUuids(raw);
    return sanitized.isEmpty ? null : sanitized;
  }

  /// Whether tapping this movement card can navigate to a detail sheet.
  bool get canOpenOrigin =>
      purchaseNoteId != null ||
      seedTreatmentId != null ||
      applicationId != null ||
      (movement.tipo == KardexMovementTypes.saldoInicial &&
          lotInitialQtyScale4 != null) ||
      physicalCountId != null;

  static String? _shortDestinationLabel(String? destination) {
    switch (destination) {
      case 'SIEMBRA_INOCULANTE':
        return 'Siembra / Inoc.';
      case 'CAMPANA_FUTURA':
        return 'Campaña futura';
      default:
        return null;
    }
  }

  static String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  static String _stripUuids(String input) {
    return input
        .replaceAll(_uuidPattern, '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }
}
