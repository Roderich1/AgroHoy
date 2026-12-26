import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../aplicaciones/domain/application_models.dart';
import '../domain/stock_allocation_plan.dart';
import 'stock_allocation_service.dart';

export '../../aplicaciones/domain/application_models.dart'
    show ApplicationLotOption;
export '../domain/stock_allocation_plan.dart'
    show InsufficientStockException, StockAllocationValidationException;

/// Aggregated open `PENDIENTE_FACTURA:` shortage for one campaign and product.
class PendingShortage {
  const PendingShortage({
    required this.campaignId,
    required this.productId,
    required this.quantity,
  });

  final String campaignId;
  final String productId;

  /// Outstanding scale-4 quantity still awaiting invoice/lot settlement.
  final int quantity;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PendingShortage &&
          other.campaignId == campaignId &&
          other.productId == productId &&
          other.quantity == quantity);

  @override
  int get hashCode => Object.hash(campaignId, productId, quantity);

  @override
  String toString() =>
      'PendingShortage(campaignId: $campaignId, productId: $productId, '
      'quantity: $quantity)';
}

/// Open item-level `PENDIENTE_FACTURA:` shortage joined with application, plot,
/// producer, and product metadata for invoice-arrival settlement.
class OpenPendingItem {
  const OpenPendingItem({
    required this.movementId,
    required this.itemId,
    required this.productId,
    required this.plotId,
    required this.productName,
    required this.producerName,
    required this.quantity,
    required this.unit,
  });

  /// Original negative null-lot `movimientos_kardex.id` for settlement.
  final String movementId;
  final String itemId;
  final String productId;
  final String plotId;
  final String productName;
  final String producerName;

  /// Remaining open shortage quantity in scale 4.
  final int quantity;
  final String unit;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OpenPendingItem &&
          other.movementId == movementId &&
          other.itemId == itemId &&
          other.productId == productId &&
          other.plotId == plotId &&
          other.productName == productName &&
          other.producerName == producerName &&
          other.quantity == quantity &&
          other.unit == unit);

  @override
  int get hashCode => Object.hash(
    movementId,
    itemId,
    productId,
    plotId,
    productName,
    producerName,
    quantity,
    unit,
  );

  @override
  String toString() =>
      'OpenPendingItem(movementId: $movementId, itemId: $itemId, '
      'productId: $productId, plotId: $plotId, quantity: $quantity)';
}

/// Queries open null-lot `PENDIENTE_FACTURA:` shortages aggregated by campaign
/// and product, and supports item-level open shortage settlement.
class PendingShortagesRepository {
  PendingShortagesRepository(this._db)
    : _allocationService = StockAllocationService(_db);

  final AppDatabase _db;
  final StockAllocationService _allocationService;

  Selectable<PendingShortage> _buildQuery(
    String campaignId, {
    String? productId,
  }) {
    final variables = <Variable<Object>>[
      Variable.withString(campaignId),
      if (productId != null) Variable.withString(productId),
    ];
    final productClause = productId == null ? '' : ' AND mk.producto_id = ?';

    final sql =
        '''
WITH item_pending AS (
  SELECT
    mk.campana_id,
    mk.producto_id,
    mk.referencia_id,
    -SUM(mk.cantidad_signed) AS remaining_qty
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?$productClause
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
    AND NOT EXISTS (
      SELECT 1
      FROM movimientos_kardex rev
      WHERE rev.tipo = 'APLICACION'
        AND rev.lote_stock_id IS NULL
        AND rev.referencia_tabla = 'aplicacion_items'
        AND rev.referencia_id = mk.referencia_id
        AND rev.cantidad_signed = 0
        AND rev.observaciones = 'ANULACION_ITEM'
    )
  GROUP BY mk.campana_id, mk.producto_id, mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
)
SELECT
  campana_id,
  producto_id,
  SUM(remaining_qty) AS quantity
FROM item_pending
GROUP BY campana_id, producto_id
HAVING SUM(remaining_qty) > 0
ORDER BY producto_id ASC
''';

    return _db
        .customSelect(
          sql,
          variables: variables,
          readsFrom: {_db.movimientosKardex},
        )
        .map(
          (row) => PendingShortage(
            campaignId: row.read<String>('campana_id'),
            productId: row.read<String>('producto_id'),
            quantity: row.read<int>('quantity'),
          ),
        );
  }

  /// Watches open `PENDIENTE_FACTURA:` shortages for [campaignId], optionally
  /// filtered to [productId].
  Stream<List<PendingShortage>> watchByProduct(
    String campaignId, {
    String? productId,
  }) => _buildQuery(campaignId, productId: productId).watch();

  /// Returns open `PENDIENTE_FACTURA:` shortages for [campaignId], optionally
  /// filtered to [productId].
  Future<List<PendingShortage>> pendingByProduct(
    String campaignId, {
    String? productId,
  }) => _buildQuery(campaignId, productId: productId).get();

  /// Watches active item-level open `PENDIENTE_FACTURA:` shortages for
  /// [campaignId], optionally filtered to [productId].
  ///
  /// Each active item yields a single [OpenPendingItem] summing all its
  /// immutable null-lot shortage/settlement movements and exposing the original
  /// negative row ID (`movementId`) for settlement.
  Stream<List<OpenPendingItem>> watchOpenItems(
    String campaignId, {
    String? productId,
  }) {
    final normalizedCampaignId = campaignId.trim();
    final normalizedProductId = _normalizeOptional(productId);
    final variables = <Variable<Object>>[
      Variable.withString(normalizedCampaignId),
      if (normalizedProductId != null) Variable.withString(normalizedProductId),
    ];
    final productClause = normalizedProductId == null
        ? ''
        : ' AND mk.producto_id = ?';

    final sql =
        '''
WITH item_pending AS (
  SELECT
    mk.campana_id,
    mk.producto_id,
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS remaining_qty,
    (
      SELECT neg.id
      FROM movimientos_kardex neg
      WHERE neg.campana_id = mk.campana_id
        AND neg.producto_id = mk.producto_id
        AND neg.tipo = 'APLICACION'
        AND neg.lote_stock_id IS NULL
        AND neg.referencia_tabla = 'aplicacion_items'
        AND neg.referencia_id = mk.referencia_id
        AND neg.cantidad_signed < 0
        AND substr(COALESCE(neg.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
      ORDER BY neg.fecha_movimiento ASC, neg.id ASC
      LIMIT 1
    ) AS movement_id
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?$productClause
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
    AND NOT EXISTS (
      SELECT 1
      FROM movimientos_kardex rev
      WHERE rev.tipo = 'APLICACION'
        AND rev.lote_stock_id IS NULL
        AND rev.referencia_tabla = 'aplicacion_items'
        AND rev.referencia_id = mk.referencia_id
        AND rev.cantidad_signed = 0
        AND rev.observaciones = 'ANULACION_ITEM'
    )
  GROUP BY mk.campana_id, mk.producto_id, mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
)
SELECT
  ip.movement_id,
  ip.item_id,
  ip.producto_id AS product_id,
  a.campana_lote_id AS plot_id,
  pr.nombre_canonico AS product_name,
  prod.nombre AS producer_name,
  ip.remaining_qty AS quantity,
  pr.unidad AS unit
FROM item_pending ip
INNER JOIN aplicacion_items ai ON ai.id = ip.item_id
INNER JOIN aplicaciones a ON a.id = ai.aplicacion_id
INNER JOIN campana_lotes cl ON cl.id = a.campana_lote_id
INNER JOIN productores prod ON prod.id = cl.productor_id
INNER JOIN productos pr ON pr.id = ai.producto_id
WHERE ip.movement_id IS NOT NULL
  AND ai.estado = 'ACTIVO'
  AND ai.producto_id = ip.producto_id
  AND a.campana_id = ip.campana_id
  AND cl.campana_id = a.campana_id
ORDER BY a.fecha_aplicacion ASC, a.orden_etapa ASC, pr.nombre_canonico ASC, ip.item_id ASC
''';

    return _db
        .customSelect(
          sql,
          variables: variables,
          readsFrom: {
            _db.movimientosKardex,
            _db.aplicacionItems,
            _db.aplicaciones,
            _db.campanaLotes,
            _db.productores,
            _db.productos,
          },
        )
        .map(
          (row) => OpenPendingItem(
            movementId: row.read<String>('movement_id'),
            itemId: row.read<String>('item_id'),
            productId: row.read<String>('product_id'),
            plotId: row.read<String>('plot_id'),
            productName: row.read<String>('product_name'),
            producerName: row.read<String>('producer_name'),
            quantity: row.read<int>('quantity'),
            unit: row.read<String>('unit'),
          ),
        )
        .watch();
  }

  /// Returns eligible stock lots that can settle at least [quantity] (scale 4)
  /// of the open shortage identified by [movementId].
  Future<List<ApplicationLotOption>> eligibleLotsForPending({
    required String movementId,
    required int quantity,
    bool allowCommonPrepaid = false,
  }) async {
    final normalizedMovementId = movementId.trim();
    if (normalizedMovementId.isEmpty) {
      throw const StockAllocationValidationException(
        'movementId must not be blank.',
      );
    }
    if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
      throw StockAllocationValidationException(
        'Quantity must be between 1 and '
        '${ScaledDecimal.maxQuantityScale4}, got $quantity.',
      );
    }

    final movement = await (_db.select(
      _db.movimientosKardex,
    )..where((t) => t.id.equals(normalizedMovementId))).getSingleOrNull();
    if (movement == null) {
      throw StockAllocationValidationException(
        'Movement not found: $normalizedMovementId',
      );
    }

    final notes = movement.observaciones;
    final itemId = movement.referenciaId;
    if (movement.tipo != 'APLICACION' ||
        movement.loteStockId != null ||
        movement.cantidadSigned >= 0 ||
        movement.referenciaTabla != 'aplicacion_items' ||
        itemId == null ||
        itemId.isEmpty ||
        notes == null ||
        !notes.startsWith(pendingShortagePrefix)) {
      throw StockAllocationValidationException(
        'Movement $normalizedMovementId is not a valid open pending shortage row.',
      );
    }

    final item = await (_db.select(
      _db.aplicacionItems,
    )..where((t) => t.id.equals(itemId))).getSingleOrNull();
    if (item == null) {
      throw StockAllocationValidationException(
        'Application item not found: $itemId',
      );
    }

    final application = await (_db.select(
      _db.aplicaciones,
    )..where((t) => t.id.equals(item.aplicacionId))).getSingleOrNull();
    if (application == null) {
      throw StockAllocationValidationException(
        'Application not found for item $itemId: ${item.aplicacionId}',
      );
    }

    final plot = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.equals(application.campanaLoteId))).getSingleOrNull();
    if (plot == null || plot.campanaId != application.campanaId) {
      throw StockAllocationValidationException(
        'Campaign plot is invalid for application ${application.id}.',
      );
    }
    if (movement.campanaId != application.campanaId ||
        movement.productoId != item.productoId) {
      throw StockAllocationValidationException(
        'Pending movement $normalizedMovementId does not match application item '
        '$itemId campaign/product.',
      );
    }

    final reversalMarkers =
        await (_db.select(_db.movimientosKardex)..where(
              (t) =>
                  t.tipo.equals('APLICACION') &
                  t.loteStockId.isNull() &
                  t.referenciaTabla.equals('aplicacion_items') &
                  t.referenciaId.equals(itemId) &
                  t.cantidadSigned.equals(0) &
                  t.observaciones.equals(itemReversalMarker),
            ))
            .get();
    if (item.estado != applicationItemStateActivo ||
        reversalMarkers.isNotEmpty) {
      throw StockAllocationValidationException(
        'Cannot inspect lots for reversed item $itemId.',
      );
    }

    const sql = '''
SELECT
  ls.id AS lot_id,
  ls.campana_id,
  ls.producto_id,
  ls.nota_compra_item_id,
  ls.es_prepagado,
  ls.propietario_productor_id,
  ls.cantidad_disponible,
  ls.costo_unit_bs,
  ls.fecha_ingreso,
  nc.nro_nota AS note_number,
  prov.nombre AS supplier_name,
  owner.nombre AS owner_name
FROM lotes_stock ls
LEFT JOIN nota_compra_items nci ON nci.id = ls.nota_compra_item_id
LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
LEFT JOIN productores owner ON owner.id = ls.propietario_productor_id
WHERE ls.campana_id = ?
  AND ls.producto_id = ?
  AND ls.cantidad_disponible >= ?
ORDER BY ls.fecha_ingreso ASC, ls.id ASC
''';

    final rows = await _db
        .customSelect(
          sql,
          variables: [
            Variable.withString(application.campanaId),
            Variable.withString(item.productoId),
            Variable.withInt(quantity),
          ],
        )
        .get();

    final lots = rows
        .map((row) {
          final isPrepaid = row.read<int>('es_prepagado') == 1;
          final ownerId = row.readNullable<String>('propietario_productor_id');
          final invoiceItemId = row.readNullable<String>('nota_compra_item_id');
          final candidate = StockLayerCandidate(
            id: row.read<String>('lot_id'),
            campaignId: row.read<String>('campana_id'),
            productId: row.read<String>('producto_id'),
            isPrepaid: isPrepaid,
            ownerProducerId: ownerId,
            availableQuantity: row.read<int>('cantidad_disponible'),
            unitCostScale4: row.read<int>('costo_unit_bs'),
            entryDate: row.read<String>('fecha_ingreso'),
          );
          final originLabel = formatLotOriginLabel(
            noteNumber: row.readNullable<String>('note_number'),
            supplierName: row.readNullable<String>('supplier_name'),
            isPrepaid: isPrepaid,
            ownerProducerName: row.readNullable<String>('owner_name'),
            ownerProducerId: ownerId,
            hasInvoiceItemLink: invoiceItemId != null,
          );
          return StockLotWithProvenance(
            candidate: candidate,
            originLabel: originLabel,
          );
        })
        .toList(growable: false);

    return selectEligibleLotOptions(
      lots: lots,
      campaignId: application.campanaId,
      productId: item.productoId,
      ownerProducerId: plot.productorId,
      minQuantity: quantity,
      allowCommonPrepaid: allowCommonPrepaid,
    );
  }

  /// Settles all or part of an open `PENDIENTE_FACTURA:` shortage movement
  /// against [targetLotId] via [StockAllocationService.settlePendingShortage].
  Future<String> settlePendingShortage({
    required String movementId,
    required String targetLotId,
    int? quantity,
    bool allowCommonPrepaid = false,
  }) {
    return _allocationService.settlePendingShortage(
      movementId: movementId,
      targetLotId: targetLotId,
      quantity: quantity,
      allowCommonPrepaid: allowCommonPrepaid,
    );
  }

  String? _normalizeOptional(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }
}
