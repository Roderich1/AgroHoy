import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../domain/kardex_movement_detail.dart';

/// Allowed kardex movement types matching `movimientos_kardex.tipo`.
abstract final class KardexMovementTypes {
  static const String saldoInicial = 'SALDO_INICIAL';
  static const String compra = 'COMPRA';
  static const String devolucion = 'DEVOLUCION';
  static const String aplicacion = 'APLICACION';
  static const String prestamoTercero = 'PRESTAMO_TERCERO';
  static const String ajusteConteo = 'AJUSTE_CONTEO';

  static const List<String> values = <String>[
    saldoInicial,
    compra,
    devolucion,
    aplicacion,
    prestamoTercero,
    ajusteConteo,
  ];

  /// Operational movement types exposed in the Warehouse Movimientos filter.
  static const List<String> filterableValues = <String>[
    saldoInicial,
    compra,
    devolucion,
    aplicacion,
    ajusteConteo,
  ];
}

/// Typed Drift repository for warehouse stock layers (FIFO + prepaid) and
/// immutable kardex movements.
class InventarioRepository {
  InventarioRepository(this._db);

  final AppDatabase _db;

  Future<String> createInitialBalance({
    required String campaignId,
    required String productId,
    required int quantity,
    required int unitCost,
    required String date,
    String? ownerProducerId,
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
    if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        quantity,
        1,
        ScaledDecimal.maxQuantityScale4,
        'quantity',
      );
    }
    if (unitCost < 0 || unitCost > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        unitCost,
        0,
        ScaledDecimal.maxPriceScale4,
        'unitCost',
      );
    }
    final normalizedDate = normalizeCanonicalIsoDate(date, fieldName: 'date');
    final normalizedOwnerId = _normalizeOptional(ownerProducerId);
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
          'Closed campaign does not allow new stock entries: '
          '$normalizedCampaignId',
        );
      }

      final lotId = AppDatabase.newId();
      final now = AppDatabase.nowMicros();

      await _db
          .into(_db.lotesStock)
          .insert(
            LotesStockCompanion.insert(
              id: lotId,
              syncStatus: const Value('PENDING'),
              campanaId: normalizedCampaignId,
              productoId: normalizedProductId,
              notaCompraItemId: const Value(null),
              esPrepagado: const Value(1),
              propietarioProductorId: Value(normalizedOwnerId),
              cantidadInicial: quantity,
              cantidadDisponible: quantity,
              costoUnitBs: unitCost,
              fechaIngreso: normalizedDate,
              observaciones: Value(normalizedNotes),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );

      await _db
          .into(_db.movimientosKardex)
          .insert(
            MovimientosKardexCompanion.insert(
              id: AppDatabase.newId(),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              campanaId: normalizedCampaignId,
              productoId: normalizedProductId,
              loteStockId: Value(lotId),
              tipo: KardexMovementTypes.saldoInicial,
              cantidadSigned: quantity,
              costoUnitBs: Value(unitCost),
              referenciaTabla: const Value('lotes_stock'),
              referenciaId: Value(lotId),
              fechaMovimiento: Value(now),
              observaciones: Value(normalizedNotes),
            ),
          );

      return lotId;
    });
  }

  /// Watches active stock layers (`cantidad_disponible > 0`) for [campaignId],
  /// sorted by eligibility/priority -> `fecha_ingreso` (FIFO) -> `id`.
  ///
  /// When [producerId] is null (warehouse overview), private prepaid layers are
  /// included alongside common layers, while private non-prepaid layers are
  /// excluded.
  Stream<List<LoteStock>> watchStockLayers(
    String campaignId, {
    String? productId,
    String? producerId,
    bool allowCommonPrepaid = true,
  }) {
    final normalizedProductId = _normalizeOptional(productId);
    final normalizedProducerId = _normalizeOptional(producerId);

    final query = _db.select(_db.lotesStock)
      ..where((t) {
        Expression<bool> expr =
            t.campanaId.equals(campaignId) &
            t.cantidadDisponible.isBiggerThanValue(0);
        if (normalizedProductId != null) {
          expr = expr & t.productoId.equals(normalizedProductId);
        }
        return expr;
      });

    return query.watch().map((rows) {
      final prioritized = <_PrioritizedStockLayer>[];
      for (final lot in rows) {
        final priority = _layerPriority(
          lot,
          producerId: normalizedProducerId,
          allowCommonPrepaid: allowCommonPrepaid,
        );
        if (priority != null) {
          prioritized.add(_PrioritizedStockLayer(lot: lot, priority: priority));
        }
      }

      prioritized.sort((a, b) {
        final priorityCmp = a.priority.compareTo(b.priority);
        if (priorityCmp != 0) {
          return priorityCmp;
        }
        final dateCmp = a.lot.fechaIngreso.compareTo(b.lot.fechaIngreso);
        if (dateCmp != 0) {
          return dateCmp;
        }
        return a.lot.id.compareTo(b.lot.id);
      });

      return prioritized.map((entry) => entry.lot).toList(growable: false);
    });
  }

  /// Watches up to [limit] recently used product IDs in [campaignId], ordered
  /// from most recent across non-voided purchases and active applications.
  Stream<List<String>> watchRecentCampaignProductIds(
    String campaignId, {
    int limit = 5,
  }) {
    final safeLimit = limit.clamp(1, 20);
    return _db
        .customSelect(
          '''
SELECT producto_id
FROM (
  SELECT nci.producto_id AS producto_id,
         MAX(COALESCE(nci.updated_at, nc.created_at)) AS last_used
  FROM nota_compra_items nci
  INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
  WHERE nc.campana_id = ? AND nc.anulado_at IS NULL
  GROUP BY nci.producto_id
  UNION ALL
  SELECT ai.producto_id AS producto_id,
         MAX(COALESCE(ai.updated_at, a.created_at)) AS last_used
  FROM aplicacion_items ai
  INNER JOIN aplicaciones a ON a.id = ai.aplicacion_id
  WHERE a.campana_id = ? AND ai.estado = 'ACTIVO'
  GROUP BY ai.producto_id
)
GROUP BY producto_id
ORDER BY MAX(last_used) DESC, producto_id ASC
LIMIT ?
''',
          variables: [
            Variable.withString(campaignId),
            Variable.withString(campaignId),
            Variable.withInt(safeLimit),
          ],
          readsFrom: {
            _db.notaCompraItems,
            _db.notasCompra,
            _db.aplicacionItems,
            _db.aplicaciones,
          },
        )
        .watch()
        .map(
          (rows) => rows
              .map((row) => row.read<String>('producto_id'))
              .toList(growable: false),
        );
  }

  Stream<List<MovimientoKardex>> watchKardex(
    String campaignId, {
    String? productId,
    String? type,
  }) {
    final normalizedProductId = _normalizeOptional(productId);
    final normalizedType = _normalizeOptional(type);

    final query = _db.select(_db.movimientosKardex)
      ..where((t) {
        Expression<bool> expr = t.campanaId.equals(campaignId);
        if (normalizedProductId != null) {
          expr = expr & t.productoId.equals(normalizedProductId);
        }
        if (normalizedType != null) {
          expr = expr & t.tipo.equals(normalizedType);
        }
        return expr;
      })
      ..orderBy([
        (t) => OrderingTerm.desc(t.fechaMovimiento),
        (t) => OrderingTerm.desc(t.id),
      ]);

    return query.watch();
  }

  /// Watches campaign kardex movements enriched with purchase, application /
  /// seed-treatment, stock-layer provenance, and physical-count details using
  /// LEFT JOINs so synthetic or unlinked movements are never dropped.
  Stream<List<KardexMovementDetail>> watchEnrichedKardex(
    String campaignId, {
    String? productId,
    String? type,
    bool includeTechnicalMarkers = false,
  }) {
    final normalizedProductId = _normalizeOptional(productId);
    final normalizedType = _normalizeOptional(type);

    final whereClauses = <String>['mk.campana_id = ?'];
    final variables = <Variable<Object>>[Variable.withString(campaignId)];

    if (normalizedProductId != null) {
      whereClauses.add('mk.producto_id = ?');
      variables.add(Variable.withString(normalizedProductId));
    }
    if (normalizedType != null) {
      whereClauses.add('mk.tipo = ?');
      variables.add(Variable.withString(normalizedType));
    }
    if (!includeTechnicalMarkers) {
      whereClauses.add('mk.cantidad_signed != 0');
    }

    final sql =
        '''
WITH resolved AS (
  SELECT
    mk.id AS mk_id,
    COALESCE(
      CASE WHEN mk.referencia_tabla = 'aplicacion_items' THEN mk.referencia_id END,
      (
        SELECT aic.aplicacion_item_id
        FROM aplicacion_item_consumos aic
        WHERE mk.referencia_tabla = 'aplicacion_item_consumos'
          AND aic.id = mk.referencia_id
        LIMIT 1
      ),
      CASE
        WHEN mk.referencia_tabla = 'aplicacion_item_consumos'
             AND mk.observaciones = 'ANULACION_ITEM: reversión de consumo'
        THEN (
          SELECT m_mark.referencia_id
          FROM movimientos_kardex m_mark
          WHERE m_mark.campana_id = mk.campana_id
            AND m_mark.producto_id = mk.producto_id
            AND m_mark.referencia_tabla = 'aplicacion_items'
            AND m_mark.cantidad_signed = 0
            AND m_mark.observaciones = 'ANULACION_ITEM'
            AND m_mark.fecha_movimiento = mk.fecha_movimiento
          ORDER BY m_mark.id DESC
          LIMIT 1
        )
      END,
      CASE
        WHEN mk.referencia_tabla = 'aplicacion_item_consumos'
        THEN (
          SELECT m_mark.referencia_id
          FROM movimientos_kardex m_rev
          INNER JOIN movimientos_kardex m_mark
            ON m_mark.campana_id = m_rev.campana_id
            AND m_mark.producto_id = m_rev.producto_id
            AND m_mark.referencia_tabla = 'aplicacion_items'
            AND m_mark.cantidad_signed = 0
            AND m_mark.observaciones = 'ANULACION_ITEM'
            AND m_mark.fecha_movimiento = m_rev.fecha_movimiento
          WHERE m_rev.campana_id = mk.campana_id
            AND m_rev.producto_id = mk.producto_id
            AND m_rev.referencia_tabla = 'aplicacion_item_consumos'
            AND m_rev.referencia_id = mk.referencia_id
            AND m_rev.observaciones = 'ANULACION_ITEM: reversión de consumo'
          ORDER BY m_rev.fecha_movimiento DESC, m_mark.id DESC
          LIMIT 1
        )
      END
    ) AS effective_app_item_id
  FROM movimientos_kardex mk
  WHERE ${whereClauses.join(' AND ')}
)
SELECT
  mk.id,
  mk.sync_status,
  mk.updated_at,
  mk.campana_id,
  mk.producto_id,
  mk.lote_stock_id,
  mk.tipo,
  mk.cantidad_signed,
  mk.costo_unit_bs,
  mk.referencia_tabla,
  mk.referencia_id,
  mk.fecha_movimiento,
  mk.observaciones,
  nc.id AS purchase_note_id,
  nc.nro_nota AS purchase_note_number,
  nc.fecha AS purchase_date,
  prov.nombre AS supplier_name,
  nci.destino AS purchase_destination,
  app.id AS application_id,
  st.id AS seed_treatment_id,
  prod.nombre AS producer_name,
  cl.nombre_lote AS plot_name,
  app.orden_etapa AS stage_order,
  app.nombre_etapa AS stage_name,
  app.fecha_aplicacion AS application_date,
  ls.fecha_ingreso AS lot_entry_date,
  ls.cantidad_inicial AS lot_initial_qty,
  ls.cantidad_disponible AS lot_available_qty,
  ls.es_prepagado AS lot_is_prepaid,
  lot_owner.nombre AS lot_owner_name,
  ls_nc.id AS lot_source_note_id,
  ls_nc.nro_nota AS lot_source_note_number,
  ls_prov.nombre AS lot_source_supplier_name,
  cf.id AS physical_count_id,
  cf.fecha_conteo AS physical_count_date,
  cf.cantidad_teorica AS physical_count_theoretical,
  cf.cantidad_fisica AS physical_count_physical,
  cf.desvio AS physical_count_delta
FROM resolved
INNER JOIN movimientos_kardex mk ON mk.id = resolved.mk_id
LEFT JOIN nota_compra_items nci
  ON mk.referencia_tabla = 'nota_compra_items'
  AND nci.id = mk.referencia_id
LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
LEFT JOIN aplicacion_items ai ON ai.id = resolved.effective_app_item_id
LEFT JOIN aplicaciones app ON app.id = ai.aplicacion_id
LEFT JOIN campana_lotes cl ON cl.id = app.campana_lote_id
LEFT JOIN productores prod ON prod.id = cl.productor_id
LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = app.id
LEFT JOIN lotes_stock ls ON ls.id = mk.lote_stock_id
LEFT JOIN productores lot_owner ON lot_owner.id = ls.propietario_productor_id
LEFT JOIN nota_compra_items ls_nci ON ls_nci.id = ls.nota_compra_item_id
LEFT JOIN notas_compra ls_nc ON ls_nc.id = ls_nci.nota_compra_id
LEFT JOIN proveedores ls_prov ON ls_prov.id = ls_nc.proveedor_id
LEFT JOIN conteos_fisicos cf
  ON mk.referencia_tabla = 'conteos_fisicos'
  AND cf.id = mk.referencia_id
ORDER BY mk.fecha_movimiento DESC, mk.id DESC
''';

    return _db
        .customSelect(
          sql,
          variables: variables,
          readsFrom: {
            _db.movimientosKardex,
            _db.lotesStock,
            _db.notaCompraItems,
            _db.notasCompra,
            _db.proveedores,
            _db.aplicacionItemConsumos,
            _db.aplicacionItems,
            _db.aplicaciones,
            _db.campanaLotes,
            _db.productores,
            _db.siembraTratamientos,
            _db.conteosFisicos,
          },
        )
        .watch()
        .map(
          (rows) => rows
              .map((row) {
                final movement = MovimientoKardex(
                  id: row.read<String>('id'),
                  syncStatus: row.read<String>('sync_status'),
                  updatedAt: row.read<int>('updated_at'),
                  campanaId: row.read<String>('campana_id'),
                  productoId: row.read<String>('producto_id'),
                  loteStockId: row.readNullable<String>('lote_stock_id'),
                  tipo: row.read<String>('tipo'),
                  cantidadSigned: row.read<int>('cantidad_signed'),
                  costoUnitBs: row.read<int>('costo_unit_bs'),
                  referenciaTabla: row.readNullable<String>('referencia_tabla'),
                  referenciaId: row.readNullable<String>('referencia_id'),
                  fechaMovimiento: row.read<int>('fecha_movimiento'),
                  observaciones: row.readNullable<String>('observaciones'),
                );
                final lotIsPrepaidInt = row.readNullable<int>('lot_is_prepaid');
                return KardexMovementDetail(
                  movement: movement,
                  purchaseNoteId: row.readNullable<String>('purchase_note_id'),
                  purchaseNoteNumber: row.readNullable<String>(
                    'purchase_note_number',
                  ),
                  purchaseDate: row.readNullable<String>('purchase_date'),
                  supplierName: row.readNullable<String>('supplier_name'),
                  purchaseDestination: row.readNullable<String>(
                    'purchase_destination',
                  ),
                  applicationId: row.readNullable<String>('application_id'),
                  seedTreatmentId: row.readNullable<String>(
                    'seed_treatment_id',
                  ),
                  producerName: row.readNullable<String>('producer_name'),
                  plotName: row.readNullable<String>('plot_name'),
                  stageOrder: row.readNullable<int>('stage_order'),
                  stageName: row.readNullable<String>('stage_name'),
                  applicationDate: row.readNullable<String>('application_date'),
                  lotEntryDate: row.readNullable<String>('lot_entry_date'),
                  lotInitialQtyScale4: row.readNullable<int>('lot_initial_qty'),
                  lotAvailableQtyScale4: row.readNullable<int>(
                    'lot_available_qty',
                  ),
                  lotIsPrepaid: lotIsPrepaidInt == null
                      ? null
                      : lotIsPrepaidInt == 1,
                  lotOwnerName: row.readNullable<String>('lot_owner_name'),
                  lotSourceNoteId: row.readNullable<String>(
                    'lot_source_note_id',
                  ),
                  lotSourceNoteNumber: row.readNullable<String>(
                    'lot_source_note_number',
                  ),
                  lotSourceSupplierName: row.readNullable<String>(
                    'lot_source_supplier_name',
                  ),
                  physicalCountId: row.readNullable<String>(
                    'physical_count_id',
                  ),
                  physicalCountDate: row.readNullable<String>(
                    'physical_count_date',
                  ),
                  physicalCountTheoreticalScale4: row.readNullable<int>(
                    'physical_count_theoretical',
                  ),
                  physicalCountPhysicalScale4: row.readNullable<int>(
                    'physical_count_physical',
                  ),
                  physicalCountDeltaScale4: row.readNullable<int>(
                    'physical_count_delta',
                  ),
                );
              })
              .toList(growable: false),
        );
  }

  int? _layerPriority(
    LoteStock lot, {
    required String? producerId,
    required bool allowCommonPrepaid,
  }) {
    final isPrepaid = lot.esPrepagado == 1;
    final ownerId = lot.propietarioProductorId;

    if (!isPrepaid && ownerId != null) {
      return null;
    }
    if (isPrepaid && ownerId != null) {
      if (producerId == null || ownerId == producerId) {
        return 0;
      }
      return null;
    }
    if (isPrepaid && ownerId == null) {
      return allowCommonPrepaid ? 1 : null;
    }
    return 2;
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

class _PrioritizedStockLayer {
  const _PrioritizedStockLayer({required this.lot, required this.priority});

  final LoteStock lot;
  final int priority;
}
