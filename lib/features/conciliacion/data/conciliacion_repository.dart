import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../domain/physical_reconciliation.dart';

export '../domain/physical_reconciliation.dart';

/// Typed Drift repository for physical inventory counts and non-destructive
/// campaign reconciliation reports.
class ConciliacionRepository {
  ConciliacionRepository(this._db);

  final AppDatabase _db;

  /// Records an immutable physical count snapshot for [campaignId] and [productId].
  ///
  /// Reads the capture-time theoretical remaining stock from typed
  /// [VCuadreFisicoCampana] inside the same transaction, refuses writes on
  /// closed campaigns (`CERRADA`), generates a client UUID v4 with `PENDING`
  /// sync status and UTC microsecond timestamps, and never mutates `lotes_stock`
  /// or `movimientos_kardex`.
  Future<String> recordPhysicalCount({
    required String campaignId,
    required String productId,
    required String date,
    required int physicalQuantity,
    required int referenceUnitCost,
    String? notes,
  }) async {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );
    final normalizedProductId = _requireNonBlank(
      productId,
      fieldName: 'productId',
    );
    final normalizedDate = normalizeCanonicalIsoDate(date, fieldName: 'date');

    if (physicalQuantity < 0 ||
        physicalQuantity > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        physicalQuantity,
        0,
        ScaledDecimal.maxQuantityScale4,
        'physicalQuantity',
      );
    }
    if (referenceUnitCost < 0 ||
        referenceUnitCost > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        referenceUnitCost,
        0,
        ScaledDecimal.maxPriceScale4,
        'referenceUnitCost',
      );
    }
    final normalizedNotes = _normalizeOptional(notes);

    return _db.transaction(() async {
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(normalizedCampaignId))).getSingleOrNull();
      if (campaign == null) {
        throw StateError('Campaign not found: $normalizedCampaignId');
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StateError(
          'Closed campaign does not allow new physical counts: '
          '$normalizedCampaignId',
        );
      }

      final product = await (_db.select(
        _db.productos,
      )..where((t) => t.id.equals(normalizedProductId))).getSingleOrNull();
      if (product == null) {
        throw StateError('Product not found: $normalizedProductId');
      }

      final cuadreRow =
          await (_db.select(_db.vCuadreFisicoCampana)..where(
                (t) =>
                    t.campanaId.equals(normalizedCampaignId) &
                    t.productoId.equals(normalizedProductId),
              ))
              .getSingleOrNull();
      final theoreticalQuantity = cuadreRow?.sobranteTeorico ?? 0;

      final countId = AppDatabase.newId();
      final now = AppDatabase.nowMicros();

      await _db
          .into(_db.conteosFisicos)
          .insert(
            ConteosFisicosCompanion.insert(
              id: countId,
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              campanaId: normalizedCampaignId,
              productoId: normalizedProductId,
              fechaConteo: normalizedDate,
              cantidadTeorica: theoreticalQuantity,
              cantidadFisica: physicalQuantity,
              valorUnitRefBs: Value(referenceUnitCost),
              observaciones: Value(normalizedNotes),
              createdAt: Value(now),
            ),
          );

      return countId;
    });
  }

  /// Watches the physical reconciliation report for [campaignId].
  ///
  /// Includes every product present in campaign stock (`v_cuadre_fisico_campana`)
  /// or physical counts (`conteos_fisicos`). Multiple historical counts for a
  /// product are never summed; only the single latest observation ordered by
  /// `fecha_conteo DESC, created_at DESC, id DESC` is joined.
  Stream<List<PhysicalReconciliationItem>> watchPhysicalReconciliation(
    String campaignId,
  ) {
    final normalizedCampaignId = campaignId.trim();
    if (normalizedCampaignId.isEmpty) {
      return Stream.value(const <PhysicalReconciliationItem>[]);
    }

    const sql = '''
WITH latest_counts AS (
  SELECT
    cf.id,
    cf.campana_id,
    cf.producto_id,
    cf.fecha_conteo,
    cf.cantidad_teorica,
    cf.cantidad_fisica,
    cf.desvio,
    cf.valor_unit_ref_bs,
    cf.observaciones,
    cf.created_at,
    ROW_NUMBER() OVER (
      PARTITION BY cf.campana_id, cf.producto_id
      ORDER BY cf.fecha_conteo DESC, cf.created_at DESC, cf.id DESC
    ) AS rn
  FROM conteos_fisicos cf
  WHERE cf.campana_id = ?
),
latest AS (
  SELECT * FROM latest_counts WHERE rn = 1
),
product_keys AS (
  SELECT producto_id FROM v_cuadre_fisico_campana WHERE campana_id = ?
  UNION
  SELECT producto_id FROM latest
)
SELECT
  pr.id AS producto_id,
  pr.nombre_canonico AS producto,
  pr.unidad AS unidad,
  COALESCE(vc.stock_inicial, 0) AS stock_inicial,
  COALESCE(vc.compras_recibidas, 0) AS compras_recibidas,
  COALESCE(vc.total_disponible, 0) AS total_disponible,
  COALESCE(vc.total_aplicado, 0) AS total_aplicado,
  COALESCE(vc.sobrante_teorico, 0) AS sobrante_teorico,
  COALESCE(vc.valor_sobrante_teorico_bs, 0) AS valor_sobrante_teorico_bs,
  COALESCE(vc.total_devuelto, 0) AS total_devuelto,
  COALESCE(vc.compras_netas, 0) AS compras_netas,
  lc.id AS latest_count_id,
  lc.fecha_conteo AS fecha_conteo,
  lc.created_at AS count_created_at,
  lc.cantidad_teorica AS captured_theoretical,
  lc.cantidad_fisica AS physical_quantity,
  lc.desvio AS captured_deviation,
  lc.valor_unit_ref_bs AS reference_unit_cost,
  lc.observaciones AS count_notes
FROM product_keys pk
INNER JOIN productos pr ON pr.id = pk.producto_id
LEFT JOIN v_cuadre_fisico_campana vc
  ON vc.campana_id = ? AND vc.producto_id = pk.producto_id
LEFT JOIN latest lc
  ON lc.producto_id = pk.producto_id
ORDER BY LOWER(pr.nombre_canonico) ASC, pr.id ASC
''';

    return _db
        .customSelect(
          sql,
          variables: [
            Variable.withString(normalizedCampaignId),
            Variable.withString(normalizedCampaignId),
            Variable.withString(normalizedCampaignId),
          ],
          readsFrom: {
            _db.vCuadreFisicoCampana,
            _db.conteosFisicos,
            _db.productos,
            _db.lotesStock,
            _db.aplicacionItemConsumos,
            _db.aplicacionItems,
            _db.aplicaciones,
            _db.movimientosKardex,
          },
        )
        .watch()
        .map(
          (rows) => rows
              .map((row) => _mapRow(normalizedCampaignId, row))
              .toList(growable: false),
        );
  }

  /// Watches raw physical count history for [campaignId] (read-only on closed
  /// campaigns) ordered deterministically from newest to oldest.
  Stream<List<ConteoFisico>> watchPhysicalCounts(
    String campaignId, {
    String? productId,
  }) {
    final normalizedCampaignId = campaignId.trim();
    if (normalizedCampaignId.isEmpty) {
      return Stream.value(const <ConteoFisico>[]);
    }
    final normalizedProductId = _normalizeOptional(productId);
    final query = _db.select(_db.conteosFisicos)
      ..where((t) {
        Expression<bool> expr = t.campanaId.equals(normalizedCampaignId);
        if (normalizedProductId != null) {
          expr = expr & t.productoId.equals(normalizedProductId);
        }
        return expr;
      })
      ..orderBy([
        (t) => OrderingTerm.desc(t.fechaConteo),
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ]);
    return query.watch();
  }

  PhysicalReconciliationItem _mapRow(String campaignId, QueryRow row) {
    final latestCountId = row.readNullable<String>('latest_count_id');
    final physicalQuantity = row.readNullable<int>('physical_quantity');
    final capturedTheoretical = row.readNullable<int>('captured_theoretical');
    final capturedDeviationRaw = row.readNullable<int>('captured_deviation');
    final referenceUnitCost = row.readNullable<int>('reference_unit_cost');

    final int? capturedDeviation;
    if (latestCountId == null) {
      capturedDeviation = null;
    } else if (capturedDeviationRaw != null) {
      capturedDeviation = capturedDeviationRaw;
    } else if (physicalQuantity != null && capturedTheoretical != null) {
      capturedDeviation = ScaledDecimal.safeSubtract(
        physicalQuantity,
        capturedTheoretical,
        minValue: -ScaledDecimal.maxQuantityScale4,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
    } else {
      capturedDeviation = null;
    }

    final int? physicalValueCents;
    if (latestCountId != null &&
        physicalQuantity != null &&
        referenceUnitCost != null) {
      physicalValueCents = ScaledDecimal.centsFromQuantityAndUnitCost(
        quantityScale4: physicalQuantity,
        unitCostScale4: referenceUnitCost,
      );
    } else {
      physicalValueCents = null;
    }

    return PhysicalReconciliationItem(
      campaignId: campaignId,
      productId: row.read<String>('producto_id'),
      productName: row.read<String>('producto'),
      unit: row.read<String>('unidad'),
      initialStock: row.read<int>('stock_inicial'),
      receivedPurchases: row.read<int>('compras_recibidas'),
      returnedQuantity: row.read<int>('total_devuelto'),
      netPurchases: row.read<int>('compras_netas'),
      totalAvailable: row.read<int>('total_disponible'),
      totalApplied: row.read<int>('total_aplicado'),
      liveTheoreticalQuantity: row.read<int>('sobrante_teorico'),
      liveTheoreticalValueCents: row.read<int>('valor_sobrante_teorico_bs'),
      latestCountId: latestCountId,
      countDate: row.readNullable<String>('fecha_conteo'),
      countCreatedAtMicros: row.readNullable<int>('count_created_at'),
      physicalQuantity: physicalQuantity,
      capturedTheoreticalQuantity: capturedTheoretical,
      capturedDeviationQuantity: capturedDeviation,
      referenceUnitCost: referenceUnitCost,
      physicalValueCents: physicalValueCents,
      countNotes: row.readNullable<String>('count_notes'),
    );
  }

  String _requireNonBlank(String value, {required String fieldName}) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(value, fieldName, 'Must not be blank');
    }
    return trimmed;
  }

  String? _normalizeOptional(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }
}
