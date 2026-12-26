import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../../inventario/data/stock_allocation_service.dart';
import '../../inventario/domain/stock_allocation_plan.dart';
import '../domain/application_draft.dart';
import '../domain/application_models.dart';
import 'aplicacion_clone_service.dart';

export '../../inventario/domain/stock_allocation_plan.dart'
    show
        InsufficientStockException,
        ManualLotAllocation,
        StockAllocationPlan,
        StockAllocationResult,
        StockAllocationValidationException;
export '../domain/application_draft.dart';
export '../domain/application_models.dart';
export 'aplicacion_clone_service.dart' show ApplicationCloneValidationException;

/// Drift repository for field applications, FIFO/prepaid allocation previews,
/// atomic multi-line application commits, lot eligibility queries, and item
/// adjustment/cloning delegates.
class AplicacionesRepository {
  AplicacionesRepository(this._db)
    : _allocationService = StockAllocationService(_db),
      _cloneService = AplicacionCloneService(_db);

  final AppDatabase _db;
  final StockAllocationService _allocationService;
  final AplicacionCloneService _cloneService;

  /// Returns the latest field dose at scale 6. Seed-treatment rates, fixed
  /// quantities and reversed items are not comparable field doses.
  Future<int?> latestFieldDose({
    required String campaignId,
    required String productId,
  }) async {
    final result = await _db
        .customSelect(
          '''
SELECT ai.dosis_ha
FROM aplicacion_items ai
JOIN aplicaciones a ON a.id = ai.aplicacion_id
WHERE a.campana_id = ? AND ai.producto_id = ? AND ai.modo_calculo = ?
  AND ai.dosis_ha > 0 AND ai.estado = 'ACTIVO'
  AND NOT EXISTS (SELECT 1 FROM siembra_tratamientos st WHERE st.aplicacion_id = a.id)
  AND NOT EXISTS (
    SELECT 1 FROM movimientos_kardex mk
    WHERE mk.campana_id = a.campana_id AND mk.tipo = 'APLICACION'
      AND mk.lote_stock_id IS NULL AND mk.referencia_tabla = 'aplicacion_items'
      AND mk.referencia_id = ai.id AND mk.cantidad_signed = 0
      AND mk.observaciones = 'ANULACION_ITEM'
  )
ORDER BY a.fecha_aplicacion DESC, ai.updated_at DESC, ai.id
LIMIT 1
''',
          variables: [
            Variable.withString(campaignId),
            Variable.withString(productId),
            Variable.withString(ApplicationCalculationModes.dosisHa),
          ],
          readsFrom: {
            _db.aplicacionItems,
            _db.aplicaciones,
            _db.siembraTratamientos,
            _db.movimientosKardex,
          },
        )
        .getSingleOrNull();
    return result?.read<int>('dosis_ha');
  }

  /// Watches application summaries for [campaignId] with optional filters,
  /// aggregating active-item costs without fan-out duplication.
  Stream<List<ApplicationSummary>> watchApplications(
    String campaignId, {
    String? producerId,
    String? plotId,
    int? stageOrder,
    String? stageName,
  }) {
    final normalizedCampaignId = campaignId.trim();
    final normalizedProducerId = _normalizeOptional(producerId);
    final normalizedPlotId = _normalizeOptional(plotId);
    final normalizedStageName = _normalizeOptional(stageName);

    final whereClauses = <String>[
      'a.campana_id = ?',
      'NOT EXISTS (SELECT 1 FROM siembra_tratamientos st WHERE st.aplicacion_id = a.id)',
    ];
    final filterVariables = <Variable<Object>>[
      Variable.withString(normalizedCampaignId),
    ];

    if (normalizedProducerId != null) {
      whereClauses.add('cl.productor_id = ?');
      filterVariables.add(Variable.withString(normalizedProducerId));
    }
    if (normalizedPlotId != null) {
      whereClauses.add('a.campana_lote_id = ?');
      filterVariables.add(Variable.withString(normalizedPlotId));
    }
    if (stageOrder != null) {
      whereClauses.add('a.orden_etapa = ?');
      filterVariables.add(Variable.withInt(stageOrder));
    }
    if (normalizedStageName != null) {
      whereClauses.add('LOWER(TRIM(a.nombre_etapa)) = LOWER(TRIM(?))');
      filterVariables.add(Variable.withString(normalizedStageName));
    }

    final sql =
        '''
WITH item_reversed AS (
  SELECT DISTINCT mk.referencia_id AS item_id
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND mk.cantidad_signed = 0
    AND mk.observaciones = 'ANULACION_ITEM'
),
item_costs AS (
  SELECT
    aic.aplicacion_item_id AS item_id,
    SUM(aic.costo_bruto_bs) AS gross_cents,
    SUM(aic.costo_neto_cobrar_bs) AS net_cents
  FROM aplicacion_item_consumos aic
  GROUP BY aic.aplicacion_item_id
),
item_pending AS (
  SELECT
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS pending_qty
  FROM movimientos_kardex mk
  WHERE mk.campana_id = ?
    AND mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IS NOT NULL
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
  GROUP BY mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
),
app_stats AS (
  SELECT
    ai.aplicacion_id,
    SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL THEN 1 ELSE 0 END) AS active_item_count,
    SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL AND COALESCE(ip.pending_qty, 0) > 0 THEN 1 ELSE 0 END) AS pending_item_count,
    COALESCE(SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL THEN COALESCE(ic.gross_cents, 0) ELSE 0 END), 0) AS gross_cents,
    COALESCE(SUM(CASE WHEN ai.estado = 'ACTIVO' AND ir.item_id IS NULL THEN COALESCE(ic.net_cents, 0) ELSE 0 END), 0) AS net_cents
  FROM aplicacion_items ai
  LEFT JOIN item_reversed ir ON ir.item_id = ai.id
  LEFT JOIN item_costs ic ON ic.item_id = ai.id
  LEFT JOIN item_pending ip ON ip.item_id = ai.id
  GROUP BY ai.aplicacion_id
),
active_distinct_products AS (
  SELECT DISTINCT ai.aplicacion_id, pr.nombre_canonico
  FROM aplicacion_items ai
  INNER JOIN productos pr ON pr.id = ai.producto_id
  LEFT JOIN item_reversed ir ON ir.item_id = ai.id
  WHERE ai.estado = 'ACTIVO' AND ir.item_id IS NULL
),
all_distinct_products AS (
  SELECT DISTINCT ai.aplicacion_id, pr.nombre_canonico
  FROM aplicacion_items ai
  INNER JOIN productos pr ON pr.id = ai.producto_id
),
app_products AS (
  SELECT
    ap.id AS aplicacion_id,
    COALESCE(
      (SELECT GROUP_CONCAT(adp.nombre_canonico, char(31)) FROM active_distinct_products adp WHERE adp.aplicacion_id = ap.id),
      (SELECT GROUP_CONCAT(allp.nombre_canonico, char(31)) FROM all_distinct_products allp WHERE allp.aplicacion_id = ap.id)
    ) AS product_names_joined
  FROM aplicaciones ap
  WHERE ap.campana_id = ?
)
SELECT
  a.id,
  a.campana_lote_id AS plot_id,
  cl.nombre_lote AS plot_name,
  cl.productor_id AS producer_id,
  p.nombre AS producer_name,
  a.orden_etapa AS stage_order,
  a.nombre_etapa AS stage_name,
  a.fecha_aplicacion AS date,
  a.hectareas_aplicadas AS area,
  a.observaciones AS notes,
  COALESCE(s.gross_cents, 0) AS gross_cents,
  COALESCE(s.net_cents, 0) AS net_cents,
  COALESCE(s.active_item_count, 0) AS active_item_count,
  COALESCE(s.pending_item_count, 0) AS pending_item_count,
  aprod.product_names_joined AS product_names_joined
FROM aplicaciones a
INNER JOIN campana_lotes cl ON cl.id = a.campana_lote_id
INNER JOIN productores p ON p.id = cl.productor_id
LEFT JOIN app_stats s ON s.aplicacion_id = a.id
LEFT JOIN app_products aprod ON aprod.aplicacion_id = a.id
WHERE ${whereClauses.join(' AND ')}
ORDER BY a.fecha_aplicacion DESC, a.orden_etapa ASC, a.created_at DESC, a.id ASC
''';

    final variables = <Variable<Object>>[
      Variable.withString(normalizedCampaignId),
      Variable.withString(normalizedCampaignId),
      Variable.withString(normalizedCampaignId),
      ...filterVariables,
    ];

    return _db
        .customSelect(
          sql,
          variables: variables,
          readsFrom: {
            _db.aplicaciones,
            _db.siembraTratamientos,
            _db.campanaLotes,
            _db.productores,
            _db.aplicacionItems,
            _db.productos,
            _db.aplicacionItemConsumos,
            _db.movimientosKardex,
          },
        )
        .watch()
        .map(
          (rows) => rows
              .map((row) {
                final area = row.read<int>('area');
                final grossCents = row.read<int>('gross_cents');
                final netCents = row.read<int>('net_cents');
                final prepaidDiscountCents = ScaledDecimal.safeSubtract(
                  grossCents,
                  netCents,
                  minValue: 0,
                  maxValue: ScaledDecimal.maxCentsScale2,
                );
                final rawNames = row.readNullable<String>(
                  'product_names_joined',
                );
                final productNames = rawNames == null || rawNames.isEmpty
                    ? const <String>[]
                    : List<String>.unmodifiable(
                        rawNames
                            .split('\u001f')
                            .where((name) => name.trim().isNotEmpty),
                      );
                return ApplicationSummary(
                  id: row.read<String>('id'),
                  plotId: row.read<String>('plot_id'),
                  plotName: row.read<String>('plot_name'),
                  producerId: row.read<String>('producer_id'),
                  producerName: row.read<String>('producer_name'),
                  stageOrder: row.read<int>('stage_order'),
                  stageName: row.read<String>('stage_name'),
                  date: row.read<String>('date'),
                  area: area,
                  grossCents: grossCents,
                  prepaidDiscountCents: prepaidDiscountCents,
                  netCents: netCents,
                  costPerHaCents: netCostPerHaCents(
                    netCents: netCents,
                    areaScale2: area,
                  ),
                  activeItemCount: row.read<int>('active_item_count'),
                  pendingItemCount: row.read<int>('pending_item_count'),
                  notes: row.readNullable<String>('notes'),
                  productNames: productNames,
                );
              })
              .toList(growable: false),
        );
  }

  /// Watches the full detail of [applicationId], including active and annulled
  /// items, exact posted per-consumption cents, and invoice/prepaid provenance.
  Stream<ApplicationDetail?> watchDetail(String applicationId) {
    final normalizedAppId = applicationId.trim();

    const sql = '''
WITH item_reversed AS (
  SELECT DISTINCT mk.referencia_id AS item_id
  FROM movimientos_kardex mk
  WHERE mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IN (
      SELECT id FROM aplicacion_items WHERE aplicacion_id = ?
    )
    AND mk.cantidad_signed = 0
    AND mk.observaciones = 'ANULACION_ITEM'
),
item_pending AS (
  SELECT
    mk.referencia_id AS item_id,
    -SUM(mk.cantidad_signed) AS pending_qty
  FROM movimientos_kardex mk
  WHERE mk.tipo = 'APLICACION'
    AND mk.lote_stock_id IS NULL
    AND mk.referencia_tabla = 'aplicacion_items'
    AND mk.referencia_id IN (
      SELECT id FROM aplicacion_items WHERE aplicacion_id = ?
    )
    AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
  GROUP BY mk.referencia_id
  HAVING -SUM(mk.cantidad_signed) > 0
)
SELECT
  a.id AS app_id,
  a.campana_lote_id AS plot_id,
  cl.nombre_lote AS plot_name,
  cl.productor_id AS producer_id,
  p.nombre AS producer_name,
  a.orden_etapa AS stage_order,
  a.nombre_etapa AS stage_name,
  a.fecha_aplicacion AS date,
  a.hectareas_aplicadas AS area,
  a.observaciones AS app_notes,
  ai.id AS item_id,
  ai.producto_id AS item_product_id,
  pr.nombre_canonico AS item_product_name,
  pr.unidad AS item_unit,
  ai.estado AS item_estado,
  CASE WHEN ir.item_id IS NOT NULL THEN 1 ELSE 0 END AS item_has_reversal_marker,
  ai.modo_calculo AS item_mode,
  ai.dosis_ha AS item_dose,
  ai.cantidad_aplicada AS item_quantity,
  ai.observaciones AS item_notes,
  COALESCE(ip.pending_qty, 0) AS item_pending_qty,
  aic.id AS consumption_id,
  aic.lote_stock_id AS consumption_lot_id,
  aic.cantidad_consumida AS consumption_qty,
  aic.costo_unit_bs AS consumption_unit_cost,
  aic.es_prepagado AS consumption_is_prepaid,
  aic.costo_bruto_bs AS consumption_gross_cents,
  aic.costo_neto_cobrar_bs AS consumption_net_cents,
  ls.nota_compra_item_id AS lot_invoice_item_id,
  ls.propietario_productor_id AS lot_owner_id,
  owner.nombre AS lot_owner_name,
  nc.nro_nota AS lot_note_number,
  prov.nombre AS lot_supplier_name
FROM aplicaciones a
INNER JOIN campana_lotes cl ON cl.id = a.campana_lote_id
INNER JOIN productores p ON p.id = cl.productor_id
LEFT JOIN aplicacion_items ai ON ai.aplicacion_id = a.id
LEFT JOIN productos pr ON pr.id = ai.producto_id
LEFT JOIN item_reversed ir ON ir.item_id = ai.id
LEFT JOIN item_pending ip ON ip.item_id = ai.id
LEFT JOIN aplicacion_item_consumos aic ON aic.aplicacion_item_id = ai.id
LEFT JOIN lotes_stock ls ON ls.id = aic.lote_stock_id
LEFT JOIN nota_compra_items nci ON nci.id = ls.nota_compra_item_id
LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
LEFT JOIN productores owner ON owner.id = ls.propietario_productor_id
WHERE a.id = ?
ORDER BY
  ai.id ASC,
  CASE
    WHEN aic.es_prepagado = 1
      AND ls.propietario_productor_id IS NOT NULL
      AND ls.propietario_productor_id = cl.productor_id THEN 0
    WHEN aic.es_prepagado = 1
      AND ls.propietario_productor_id IS NULL THEN 1
    WHEN aic.es_prepagado = 0 THEN 2
    ELSE 3
  END ASC,
  ls.fecha_ingreso ASC,
  ls.id ASC,
  aic.created_at ASC,
  aic.id ASC
''';

    return _db
        .customSelect(
          sql,
          variables: [
            Variable.withString(normalizedAppId),
            Variable.withString(normalizedAppId),
            Variable.withString(normalizedAppId),
          ],
          readsFrom: {
            _db.aplicaciones,
            _db.siembraTratamientos,
            _db.campanaLotes,
            _db.productores,
            _db.aplicacionItems,
            _db.productos,
            _db.movimientosKardex,
            _db.aplicacionItemConsumos,
            _db.lotesStock,
            _db.notaCompraItems,
            _db.notasCompra,
            _db.proveedores,
          },
        )
        .watch()
        .map((rows) {
          if (rows.isEmpty) {
            return null;
          }

          final first = rows.first;
          final appId = first.read<String>('app_id');
          final plotId = first.read<String>('plot_id');
          final plotName = first.read<String>('plot_name');
          final producerId = first.read<String>('producer_id');
          final producerName = first.read<String>('producer_name');
          final stageOrder = first.read<int>('stage_order');
          final stageName = first.read<String>('stage_name');
          final date = first.read<String>('date');
          final area = first.read<int>('area');
          final appNotes = first.readNullable<String>('app_notes');

          final itemBuilders = <String, _DetailItemBuilder>{};
          for (final row in rows) {
            final itemId = row.readNullable<String>('item_id');
            if (itemId == null) {
              continue;
            }

            final builder = itemBuilders.putIfAbsent(itemId, () {
              final rawEstado = row.read<String>('item_estado');
              final hasReversal =
                  row.read<int>('item_has_reversal_marker') == 1;
              final isActive = rawEstado == 'ACTIVO' && !hasReversal;
              return _DetailItemBuilder(
                id: itemId,
                productId: row.read<String>('item_product_id'),
                productName: row.read<String>('item_product_name'),
                unit: row.read<String>('item_unit'),
                isActive: isActive,
                state: isActive ? 'ACTIVO' : 'ANULADO',
                mode: row.read<String>('item_mode'),
                dose: row.readNullable<int>('item_dose'),
                quantity: row.read<int>('item_quantity'),
                pendingQuantity: isActive
                    ? row.read<int>('item_pending_qty')
                    : 0,
                notes: row.readNullable<String>('item_notes'),
              );
            });

            if (!builder.isActive) {
              continue;
            }

            final consumptionId = row.readNullable<String>('consumption_id');
            if (consumptionId == null ||
                !builder.seenConsumptionIds.add(consumptionId)) {
              continue;
            }

            final isPrepaid = row.read<int>('consumption_is_prepaid') == 1;
            final grossCents = row.read<int>('consumption_gross_cents');
            final netCents = row.read<int>('consumption_net_cents');
            final invoiceItemId = row.readNullable<String>(
              'lot_invoice_item_id',
            );
            final originLabel = formatLotOriginLabel(
              noteNumber: row.readNullable<String>('lot_note_number'),
              supplierName: row.readNullable<String>('lot_supplier_name'),
              isPrepaid: isPrepaid,
              ownerProducerName: row.readNullable<String>('lot_owner_name'),
              ownerProducerId: row.readNullable<String>('lot_owner_id'),
              hasInvoiceItemLink: invoiceItemId != null,
            );

            builder.consumptions.add(
              ApplicationConsumption(
                id: consumptionId,
                lotId: row.read<String>('consumption_lot_id'),
                quantity: row.read<int>('consumption_qty'),
                unitCost: row.read<int>('consumption_unit_cost'),
                grossCents: grossCents,
                netCents: netCents,
                originLabel: originLabel,
                isPrepaid: isPrepaid,
              ),
            );
            builder.grossCents = ScaledDecimal.safeAdd(
              builder.grossCents,
              grossCents,
              minValue: 0,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
            builder.netCents = ScaledDecimal.safeAdd(
              builder.netCents,
              netCents,
              minValue: 0,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
          }

          var totalGrossCents = 0;
          var totalNetCents = 0;
          var activeItemCount = 0;
          var pendingItemCount = 0;
          final items = <ApplicationItemDetail>[];

          for (final builder in itemBuilders.values) {
            final item = builder.build();
            items.add(item);
            if (builder.isActive) {
              activeItemCount += 1;
              if (item.pendingQuantity > 0) {
                pendingItemCount += 1;
              }
              totalGrossCents = ScaledDecimal.safeAdd(
                totalGrossCents,
                item.grossCents,
                minValue: 0,
                maxValue: ScaledDecimal.maxCentsScale2,
              );
              totalNetCents = ScaledDecimal.safeAdd(
                totalNetCents,
                item.netCents,
                minValue: 0,
                maxValue: ScaledDecimal.maxCentsScale2,
              );
            }
          }

          final prepaidDiscountCents = ScaledDecimal.safeSubtract(
            totalGrossCents,
            totalNetCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );

          return ApplicationDetail(
            summary: ApplicationSummary(
              id: appId,
              plotId: plotId,
              plotName: plotName,
              producerId: producerId,
              producerName: producerName,
              stageOrder: stageOrder,
              stageName: stageName,
              date: date,
              area: area,
              grossCents: totalGrossCents,
              prepaidDiscountCents: prepaidDiscountCents,
              netCents: totalNetCents,
              costPerHaCents: netCostPerHaCents(
                netCents: totalNetCents,
                areaScale2: area,
              ),
              activeItemCount: activeItemCount,
              pendingItemCount: pendingItemCount,
              notes: appNotes,
            ),
            items: List<ApplicationItemDetail>.unmodifiable(items),
          );
        });
  }

  /// Computes a non-persistent FIFO/prepaid allocation preview for [draft].
  ///
  /// Always uses [StockShortagePolicy.pendingInvoice] so shortages are surfaced
  /// via `pendingQuantity` regardless of each item's commit-time policy, and
  /// decrements virtual per-lot availability across repeated product lines.
  Future<List<ApplicationItemPreview>> preview(ApplicationDraft draft) async {
    final normalized = _validateDraft(draft);
    final plot = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.equals(normalized.plotId))).getSingleOrNull();
    if (plot == null) {
      throw StockAllocationValidationException(
        'Campaign plot not found: ${normalized.plotId}',
      );
    }
    if (plot.campanaId != normalized.campaignId) {
      throw StockAllocationValidationException(
        'Plot ${plot.id} belongs to campaign ${plot.campanaId}, '
        'expected ${normalized.campaignId}.',
      );
    }

    if (normalized.items.isEmpty) {
      return const <ApplicationItemPreview>[];
    }

    final productIds = normalized.items
        .map((item) => item.productId)
        .toSet()
        .toList(growable: false);
    final existingProducts = await (_db.select(
      _db.productos,
    )..where((t) => t.id.isIn(productIds))).get();
    final existingProductIds = existingProducts.map((p) => p.id).toSet();
    for (final productId in productIds) {
      if (!existingProductIds.contains(productId)) {
        throw StockAllocationValidationException(
          'Product not found: $productId',
        );
      }
    }

    final virtualLotsByProduct = <String, List<_MutableVirtualLot>>{};
    for (final productId in productIds) {
      final lots = await _loadLotsWithProvenance(
        campaignId: normalized.campaignId,
        productId: productId,
        minQuantity: 1,
      );
      virtualLotsByProduct[productId] = lots
          .map((lot) => _MutableVirtualLot(lot))
          .toList(growable: false);
    }

    final previews = <ApplicationItemPreview>[];
    for (final item in normalized.items) {
      final virtualLots =
          virtualLotsByProduct[item.productId] ?? const <_MutableVirtualLot>[];
      final virtualLotById = <String, _MutableVirtualLot>{
        for (final entry in virtualLots) entry.lotId: entry,
      };

      final candidates = virtualLots
          .map((entry) => entry.candidate)
          .toList(growable: false);
      final plan = item.manualAllocations.isNotEmpty
          ? planManualStockAllocation(
              campaignId: normalized.campaignId,
              productId: item.productId,
              ownerProducerId: plot.productorId,
              requestedQuantity: item.quantityScale4,
              candidates: candidates,
              manualAllocations: item.manualAllocations,
              allowCommonPrepaid: item.allowCommonPrepaid,
              shortagePolicy: StockShortagePolicy.pendingInvoice,
            )
          : planStockAllocation(
              campaignId: normalized.campaignId,
              productId: item.productId,
              ownerProducerId: plot.productorId,
              requestedQuantity: item.quantityScale4,
              candidates: candidates,
              allowCommonPrepaid: item.allowCommonPrepaid,
              shortagePolicy: StockShortagePolicy.pendingInvoice,
            );

      final consumptions = <ApplicationConsumption>[];
      var grossCents = 0;
      var netCents = 0;

      for (final step in plan.consumptions) {
        final virtualLot = virtualLotById[step.lotId]!;
        virtualLot.availableQuantity = step.remainingAvailable;

        final lineGross = ScaledDecimal.centsFromQuantityAndUnitCost(
          quantityScale4: step.consumedQuantity,
          unitCostScale4: step.unitCostScale4,
        );
        final lineNet = step.isPrepaid ? 0 : lineGross;

        consumptions.add(
          ApplicationConsumption(
            id: '',
            lotId: step.lotId,
            quantity: step.consumedQuantity,
            unitCost: step.unitCostScale4,
            grossCents: lineGross,
            netCents: lineNet,
            originLabel: virtualLot.originLabel,
            isPrepaid: step.isPrepaid,
          ),
        );
        grossCents = ScaledDecimal.safeAdd(
          grossCents,
          lineGross,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
        netCents = ScaledDecimal.safeAdd(
          netCents,
          lineNet,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
      }

      previews.add(
        ApplicationItemPreview(
          productId: item.productId,
          quantity: item.quantityScale4,
          plan: plan,
          consumptions: List<ApplicationConsumption>.unmodifiable(consumptions),
          grossCents: grossCents,
          netCents: netCents,
          pendingQuantity: plan.pendingQuantity,
        ),
      );
    }

    return List<ApplicationItemPreview>.unmodifiable(previews);
  }

  /// Atomically creates an application header and allocates all [draft.items]
  /// against current stock balances. Any item validation or stock failure rolls
  /// back the entire application.
  Future<String> createApplication(ApplicationDraft draft) async {
    final normalized = _validateDraft(draft);

    return _db.transaction(() async {
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(normalized.campaignId))).getSingleOrNull();
      if (campaign == null) {
        throw StockAllocationValidationException(
          'Campaign not found: ${normalized.campaignId}',
        );
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StockAllocationValidationException(
          'Cannot create application in a closed campaign: ${campaign.id}.',
        );
      }

      final plot = await (_db.select(
        _db.campanaLotes,
      )..where((t) => t.id.equals(normalized.plotId))).getSingleOrNull();
      if (plot == null) {
        throw StockAllocationValidationException(
          'Campaign plot not found: ${normalized.plotId}',
        );
      }
      if (plot.campanaId != normalized.campaignId) {
        throw StockAllocationValidationException(
          'Plot ${plot.id} belongs to campaign ${plot.campanaId}, '
          'expected ${normalized.campaignId}.',
        );
      }

      final applicationId = AppDatabase.newId();
      final now = AppDatabase.nowMicros();

      await _db
          .into(_db.aplicaciones)
          .insert(
            AplicacionesCompanion.insert(
              id: applicationId,
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              createdAt: Value(now),
              campanaId: normalized.campaignId,
              campanaLoteId: normalized.plotId,
              ordenEtapa: normalized.stageOrder,
              nombreEtapa: normalized.stageName,
              hectareasAplicadas: normalized.area,
              fechaAplicacion: normalized.date,
              observaciones: Value(normalized.notes),
            ),
          );

      for (final item in normalized.items) {
        await _allocationService.recordItem(
          applicationId: applicationId,
          productId: item.productId,
          quantity: item.quantityScale4,
          mode: item.mode,
          dose: item.doseScale6,
          notes: item.notes,
          allowCommonPrepaid: item.allowCommonPrepaid,
          shortagePolicy: item.shortagePolicy,
          manualAllocations: item.manualAllocations.isEmpty
              ? null
              : item.manualAllocations,
        );
      }

      return applicationId;
    });
  }

  /// Atomically appends and allocates one [ApplicationItemDraft] onto an
  /// existing application, resolving dose-per-hectare against the stored area.
  Future<StockAllocationResult> addItem(
    String applicationId,
    ApplicationItemDraft draft,
  ) async {
    final normalizedAppId = _requireNonBlank(
      applicationId,
      fieldName: 'applicationId',
    );
    final normalizedProductId = _requireNonBlank(
      draft.productId,
      fieldName: 'productId',
    );
    final normalizedNotes = _normalizeOptional(draft.notes);

    return _db.transaction(() async {
      final application = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(normalizedAppId))).getSingleOrNull();
      if (application == null) {
        throw StockAllocationValidationException(
          'Application not found: $normalizedAppId',
        );
      }
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(application.campanaId))).getSingleOrNull();
      if (campaign == null) {
        throw StockAllocationValidationException(
          'Campaign not found: ${application.campanaId}',
        );
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StockAllocationValidationException(
          'Cannot modify application in a closed campaign: ${campaign.id}.',
        );
      }

      final seedTreatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.aplicacionId.equals(normalizedAppId)))
              .getSingleOrNull();
      if (seedTreatment != null) {
        throw StockAllocationValidationException(
          'Seed treatment lines must preserve their dose per tonne.',
        );
      }

      final resolved = draft.resolveQuantity(
        areaScale2: application.hectareasAplicadas,
      );

      return _allocationService.recordItem(
        applicationId: normalizedAppId,
        productId: normalizedProductId,
        quantity: resolved.quantityScale4,
        mode: draft.mode,
        dose: resolved.doseScale6,
        notes: normalizedNotes,
        allowCommonPrepaid: draft.allowCommonPrepaid,
        shortagePolicy: draft.shortagePolicy,
        manualAllocations: draft.manualAllocations.isEmpty
            ? null
            : draft.manualAllocations,
      );
    });
  }

  /// Updates the header fields of a non-seed foliar application inside an
  /// atomic transaction. When [areaScale2] changes, every active `DOSIS_HA`
  /// item whose derived quantity changes is safely reversed (append-only
  /// Kardex) and re-recorded at the new quantity while leaving `CANTIDAD_FIJA`
  /// items untouched.
  Future<void> updateApplicationHeader(
    String applicationId, {
    String? stageName,
    int? stageOrder,
    String? date,
    int? areaScale2,
    String? notes,
    bool clearNotes = false,
    bool allowCommonPrepaid = false,
    StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
  }) async {
    final normalizedAppId = _requireNonBlank(
      applicationId,
      fieldName: 'applicationId',
    );

    await _db.transaction(() async {
      final application = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(normalizedAppId))).getSingleOrNull();
      if (application == null) {
        throw StockAllocationValidationException(
          'Application not found: $normalizedAppId',
        );
      }
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(application.campanaId))).getSingleOrNull();
      if (campaign == null) {
        throw StockAllocationValidationException(
          'Campaign not found: ${application.campanaId}',
        );
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StockAllocationValidationException(
          'Cannot modify application in a closed campaign: ${campaign.id}.',
        );
      }

      final seedTreatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.aplicacionId.equals(normalizedAppId)))
              .getSingleOrNull();
      if (seedTreatment != null) {
        throw StockAllocationValidationException(
          'Seed treatment headers must be edited from seed treatments.',
        );
      }

      final nextStageName = stageName == null
          ? application.nombreEtapa
          : _requireNonBlank(
              stageName,
              fieldName: 'stageName',
              maxLength: 120,
            );
      final nextStageOrder = stageOrder ?? application.ordenEtapa;
      if (nextStageOrder <= 0 || nextStageOrder > 32767) {
        throw StockAllocationValidationException(
          'Stage order must be between 1 and 32767, got $nextStageOrder.',
        );
      }
      final nextDate = date == null
          ? application.fechaAplicacion
          : normalizeCanonicalApplicationIsoDate(date, fieldName: 'date');
      final nextArea = areaScale2 ?? application.hectareasAplicadas;
      if (nextArea <= 0 || nextArea > ScaledDecimal.maxAreaScale2) {
        throw StockAllocationValidationException(
          'Application area must be between 1 and '
          '${ScaledDecimal.maxAreaScale2}, got $nextArea.',
        );
      }
      final nextNotes = clearNotes
          ? null
          : (notes != null
                ? _normalizeOptional(notes)
                : application.observaciones);
      final now = AppDatabase.nowMicros();

      await (_db.update(
        _db.aplicaciones,
      )..where((t) => t.id.equals(normalizedAppId))).write(
        AplicacionesCompanion(
          nombreEtapa: Value(nextStageName),
          ordenEtapa: Value(nextStageOrder),
          fechaAplicacion: Value(nextDate),
          hectareasAplicadas: Value(nextArea),
          observaciones: Value(nextNotes),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(now),
        ),
      );

      if (nextArea != application.hectareasAplicadas) {
        final items =
            await (_db.select(_db.aplicacionItems)
                  ..where((t) => t.aplicacionId.equals(normalizedAppId))
                  ..orderBy([
                    (t) => OrderingTerm.asc(t.updatedAt),
                    (t) => OrderingTerm.asc(t.id),
                  ]))
                .get();

        for (final item in items) {
          if (item.modoCalculo != ApplicationCalculationModes.dosisHa ||
              item.dosisHa == null) {
            continue;
          }
          final isActive = await _isApplicationItemActive(item);
          if (!isActive) {
            continue;
          }
          final newQty = ScaledDecimal.quantityFromDoseAndArea(
            doseScale6: item.dosisHa!,
            areaScale2: nextArea,
          );
          if (newQty == item.cantidadAplicada) {
            continue;
          }

          final usedCommonPrepaid = await _itemUsedCommonPrepaid(item.id);
          final hadPendingShortage = await _itemHasPendingShortage(item.id);
          final effectiveAllowCommon = allowCommonPrepaid || usedCommonPrepaid;
          final effectiveShortagePolicy =
              (shortagePolicy == StockShortagePolicy.pendingInvoice ||
                  hadPendingShortage)
              ? StockShortagePolicy.pendingInvoice
              : StockShortagePolicy.block;

          await _allocationService.reverseItem(item.id);
          await _allocationService.recordItem(
            applicationId: normalizedAppId,
            productId: item.productoId,
            quantity: newQty,
            mode: ApplicationCalculationModes.dosisHa,
            dose: item.dosisHa,
            notes: item.observaciones,
            allowCommonPrepaid: effectiveAllowCommon,
            shortagePolicy: effectiveShortagePolicy,
          );
        }
      }
    });
  }

  /// Atomically reverses an active non-seed item (append-only Kardex) and
  /// replaces it with [updatedDraft] resolved against the stored area.
  Future<StockAllocationResult> replaceItem(
    String itemId,
    ApplicationItemDraft updatedDraft,
  ) async {
    final normalizedItemId = _requireNonBlank(itemId, fieldName: 'itemId');
    final normalizedProductId = _requireNonBlank(
      updatedDraft.productId,
      fieldName: 'productId',
    );
    final normalizedNotes = _normalizeOptional(updatedDraft.notes);

    return _db.transaction(() async {
      final oldItem = await (_db.select(
        _db.aplicacionItems,
      )..where((t) => t.id.equals(normalizedItemId))).getSingleOrNull();
      if (oldItem == null) {
        throw StockAllocationValidationException(
          'Application item not found: $normalizedItemId',
        );
      }
      final application = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(oldItem.aplicacionId))).getSingleOrNull();
      if (application == null) {
        throw StockAllocationValidationException(
          'Application not found: ${oldItem.aplicacionId}',
        );
      }
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(application.campanaId))).getSingleOrNull();
      if (campaign == null) {
        throw StockAllocationValidationException(
          'Campaign not found: ${application.campanaId}',
        );
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StockAllocationValidationException(
          'Cannot modify application in a closed campaign: ${campaign.id}.',
        );
      }
      final seedTreatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.aplicacionId.equals(application.id)))
              .getSingleOrNull();
      if (seedTreatment != null) {
        throw StockAllocationValidationException(
          'Seed treatment lines must be edited from seed treatments.',
        );
      }
      final isActive = await _isApplicationItemActive(oldItem);
      if (!isActive) {
        throw StockAllocationValidationException(
          'Cannot edit an already annulled application item: $normalizedItemId.',
        );
      }

      final resolved = updatedDraft.resolveQuantity(
        areaScale2: application.hectareasAplicadas,
      );

      await _allocationService.reverseItem(normalizedItemId);
      return _allocationService.recordItem(
        applicationId: application.id,
        productId: normalizedProductId,
        quantity: resolved.quantityScale4,
        mode: updatedDraft.mode,
        dose: resolved.doseScale6,
        notes: normalizedNotes,
        allowCommonPrepaid: updatedDraft.allowCommonPrepaid,
        shortagePolicy: updatedDraft.shortagePolicy,
        manualAllocations: updatedDraft.manualAllocations.isEmpty
            ? null
            : updatedDraft.manualAllocations,
      );
    });
  }

  /// Idempotently reverses every active item of a non-seed foliar application
  /// inside an atomic transaction (append-only Kardex).
  Future<void> voidApplication(String applicationId) async {
    final normalizedAppId = _requireNonBlank(
      applicationId,
      fieldName: 'applicationId',
    );
    await _db.transaction(() async {
      final application = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.equals(normalizedAppId))).getSingleOrNull();
      if (application == null) {
        throw StockAllocationValidationException(
          'Application not found: $normalizedAppId',
        );
      }
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(application.campanaId))).getSingleOrNull();
      if (campaign == null) {
        throw StockAllocationValidationException(
          'Campaign not found: ${application.campanaId}',
        );
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StockAllocationValidationException(
          'Cannot modify application in a closed campaign: ${campaign.id}.',
        );
      }
      final seedTreatment =
          await (_db.select(_db.siembraTratamientos)
                ..where((t) => t.aplicacionId.equals(normalizedAppId)))
              .getSingleOrNull();
      if (seedTreatment != null) {
        throw StockAllocationValidationException(
          'Seed treatment applications must be voided from seed treatments.',
        );
      }

      final items = await (_db.select(
        _db.aplicacionItems,
      )..where((t) => t.aplicacionId.equals(normalizedAppId))).get();
      for (final item in items) {
        final isActive = await _isApplicationItemActive(item);
        if (isActive) {
          await _allocationService.reverseItem(item.id);
        }
      }
    });
  }

  Future<bool> _isApplicationItemActive(AplicacionItem item) async {
    if (item.estado != 'ACTIVO') {
      return false;
    }
    final marker = await _db
        .customSelect(
          '''
SELECT 1 AS hit
FROM movimientos_kardex mk
WHERE mk.tipo = 'APLICACION'
  AND mk.lote_stock_id IS NULL
  AND mk.referencia_tabla = 'aplicacion_items'
  AND mk.referencia_id = ?
  AND mk.cantidad_signed = 0
  AND mk.observaciones = 'ANULACION_ITEM'
LIMIT 1
''',
          variables: [Variable.withString(item.id)],
        )
        .getSingleOrNull();
    return marker == null;
  }

  Future<bool> _itemUsedCommonPrepaid(String itemId) async {
    final hit = await _db
        .customSelect(
          '''
SELECT 1 AS hit
FROM aplicacion_item_consumos aic
INNER JOIN lotes_stock ls ON ls.id = aic.lote_stock_id
WHERE aic.aplicacion_item_id = ?
  AND aic.es_prepagado = 1
  AND ls.propietario_productor_id IS NULL
LIMIT 1
''',
          variables: [Variable.withString(itemId)],
        )
        .getSingleOrNull();
    return hit != null;
  }

  Future<bool> _itemHasPendingShortage(String itemId) async {
    final row = await _db
        .customSelect(
          '''
SELECT -COALESCE(SUM(mk.cantidad_signed), 0) AS pending_qty
FROM movimientos_kardex mk
WHERE mk.tipo = 'APLICACION'
  AND mk.lote_stock_id IS NULL
  AND mk.referencia_tabla = 'aplicacion_items'
  AND mk.referencia_id = ?
  AND substr(COALESCE(mk.observaciones, ''), 1, 18) = 'PENDIENTE_FACTURA:'
''',
          variables: [Variable.withString(itemId)],
        )
        .getSingle();
    return row.read<int>('pending_qty') > 0;
  }

  /// Delegates manual lot reassignment for an existing consumption row.
  Future<void> reassignConsumption({
    required String consumptionId,
    required String targetLotId,
    bool allowCommonPrepaid = false,
  }) {
    return _allocationService.reassignConsumption(
      consumptionId: consumptionId,
      targetLotId: targetLotId,
      allowCommonPrepaid: allowCommonPrepaid,
    );
  }

  /// Delegates idempotent agronomic item reversal.
  Future<void> reverseItem(String itemId) {
    return _allocationService.reverseItem(itemId);
  }

  /// Delegates multi-plot stage recipe cloning.
  Future<List<String>> clone({
    required String sourceApplicationId,
    required List<String> targetPlotIds,
    Set<String>? includedItemIds,
    List<ApplicationItemDraft>? customItems,
    String? fechaAplicacion,
    Map<String, int>? targetAreaOverrides,
    int? targetStageOrder,
    String? targetStageName,
    String? notes,
    bool overrideNotes = false,
    bool allowCommonPrepaid = false,
    StockShortagePolicy shortagePolicy = StockShortagePolicy.block,
  }) {
    return _cloneService.clone(
      sourceApplicationId: sourceApplicationId,
      targetPlotIds: targetPlotIds,
      includedItemIds: includedItemIds,
      customItems: customItems,
      fechaAplicacion: fechaAplicacion,
      targetAreaOverrides: targetAreaOverrides,
      targetStageOrder: targetStageOrder,
      targetStageName: targetStageName,
      notes: notes,
      overrideNotes: overrideNotes,
      allowCommonPrepaid: allowCommonPrepaid,
      shortagePolicy: shortagePolicy,
    );
  }

  /// Returns eligible stock lots alongside hidden common prepaid lots (when
  /// [allowCommonPrepaid] is false) and read-only prepaid lots owned by other
  /// producers so [LotAllocationPickerSheet] can explain every lot clearly.
  Future<LotSelectionCatalog> inspectSelectableLots({
    required String plotId,
    required String productId,
    bool allowCommonPrepaid = false,
  }) async {
    final normalizedPlotId = _requireNonBlank(plotId, fieldName: 'plotId');
    final normalizedProductId = _requireNonBlank(
      productId,
      fieldName: 'productId',
    );

    final plot = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.equals(normalizedPlotId))).getSingleOrNull();
    if (plot == null) {
      throw StockAllocationValidationException(
        'Campaign plot not found: $normalizedPlotId',
      );
    }

    final product = await (_db.select(
      _db.productos,
    )..where((t) => t.id.equals(normalizedProductId))).getSingleOrNull();
    if (product == null) {
      throw StockAllocationValidationException(
        'Product not found: $normalizedProductId',
      );
    }

    final lots = await _loadLotsWithProvenance(
      campaignId: plot.campanaId,
      productId: product.id,
      minQuantity: 1,
    );

    final eligible = selectEligibleLotOptions(
      lots: lots,
      campaignId: plot.campanaId,
      productId: product.id,
      ownerProducerId: plot.productorId,
      minQuantity: 1,
      allowCommonPrepaid: allowCommonPrepaid,
    );

    final commonPrepaid = <ApplicationLotOption>[];
    if (!allowCommonPrepaid) {
      final eligibleIds = {for (final l in eligible) l.lotId};
      final withCommon = selectEligibleLotOptions(
        lots: lots,
        campaignId: plot.campanaId,
        productId: product.id,
        ownerProducerId: plot.productorId,
        minQuantity: 1,
        allowCommonPrepaid: true,
      );
      for (final lot in withCommon) {
        if (!eligibleIds.contains(lot.lotId)) {
          commonPrepaid.add(lot);
        }
      }
    }

    final foreignBlocked = <BlockedPrepaidLotOption>[];
    for (final lot in lots) {
      final ownerId = lot.candidate.ownerProducerId;
      if (lot.candidate.isPrepaid &&
          ownerId != null &&
          ownerId != plot.productorId &&
          lot.candidate.availableQuantity > 0) {
        foreignBlocked.add(
          BlockedPrepaidLotOption(
            lotId: lot.candidate.id,
            originLabel: lot.originLabel,
            ownerName: lot.ownerName?.trim().isNotEmpty == true
                ? lot.ownerName!.trim()
                : 'Otro productor',
            quantity: lot.candidate.availableQuantity,
            unitCost: lot.candidate.unitCostScale4,
            entryDate: lot.candidate.entryDate,
          ),
        );
      }
    }

    return LotSelectionCatalog(
      eligibleLots: List<ApplicationLotOption>.unmodifiable(eligible),
      commonPrepaidLots: List<ApplicationLotOption>.unmodifiable(commonPrepaid),
      foreignOwnerBlockedLots: List<BlockedPrepaidLotOption>.unmodifiable(
        foreignBlocked,
      ),
    );
  }

  /// Returns all eligible stock lots with available quantity > 0 for [plotId]
  /// and [productId] so users can manually split across multiple notes/lots.
  Future<List<ApplicationLotOption>> listSelectableLots({
    required String plotId,
    required String productId,
    bool allowCommonPrepaid = false,
  }) {
    return eligibleLots(
      plotId: plotId,
      productId: productId,
      quantity: 1,
      allowCommonPrepaid: allowCommonPrepaid,
    );
  }

  /// Returns eligible stock lots for [plotId] and [productId] that can cover
  /// at least [quantity] (scale 4), ordered by priority tier and FIFO entry date.
  Future<List<ApplicationLotOption>> eligibleLots({
    required String plotId,
    required String productId,
    required int quantity,
    bool allowCommonPrepaid = false,
    String? excludeLotId,
  }) async {
    final normalizedPlotId = _requireNonBlank(plotId, fieldName: 'plotId');
    final normalizedProductId = _requireNonBlank(
      productId,
      fieldName: 'productId',
    );
    if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
      throw StockAllocationValidationException(
        'Quantity must be between 1 and '
        '${ScaledDecimal.maxQuantityScale4}, got $quantity.',
      );
    }

    final plot = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.id.equals(normalizedPlotId))).getSingleOrNull();
    if (plot == null) {
      throw StockAllocationValidationException(
        'Campaign plot not found: $normalizedPlotId',
      );
    }

    final product = await (_db.select(
      _db.productos,
    )..where((t) => t.id.equals(normalizedProductId))).getSingleOrNull();
    if (product == null) {
      throw StockAllocationValidationException(
        'Product not found: $normalizedProductId',
      );
    }

    final lots = await _loadLotsWithProvenance(
      campaignId: plot.campanaId,
      productId: product.id,
      minQuantity: quantity,
    );

    return selectEligibleLotOptions(
      lots: lots,
      campaignId: plot.campanaId,
      productId: product.id,
      ownerProducerId: plot.productorId,
      minQuantity: quantity,
      allowCommonPrepaid: allowCommonPrepaid,
      excludeLotId: _normalizeOptional(excludeLotId),
    );
  }

  Future<List<StockLotWithProvenance>> _loadLotsWithProvenance({
    required String campaignId,
    required String productId,
    required int minQuantity,
  }) async {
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
            Variable.withString(campaignId),
            Variable.withString(productId),
            Variable.withInt(minQuantity),
          ],
        )
        .get();

    return rows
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
          final noteNumber = row.readNullable<String>('note_number');
          final supplierName = row.readNullable<String>('supplier_name');
          final ownerName = row.readNullable<String>('owner_name');
          final originLabel = formatLotOriginLabel(
            noteNumber: noteNumber,
            supplierName: supplierName,
            isPrepaid: isPrepaid,
            ownerProducerName: ownerName,
            ownerProducerId: ownerId,
            hasInvoiceItemLink: invoiceItemId != null,
          );
          return StockLotWithProvenance(
            candidate: candidate,
            originLabel: originLabel,
            noteNumber: noteNumber,
            supplierName: supplierName,
            ownerName: ownerName,
          );
        })
        .toList(growable: false);
  }

  _NormalizedApplicationDraft _validateDraft(ApplicationDraft draft) {
    final campaignId = _requireNonBlank(
      draft.campaignId,
      fieldName: 'campaignId',
    );
    final plotId = _requireNonBlank(draft.plotId, fieldName: 'plotId');
    if (draft.stageOrder <= 0 || draft.stageOrder > 32767) {
      throw StockAllocationValidationException(
        'Stage order must be between 1 and 32767, got ${draft.stageOrder}.',
      );
    }
    final stageName = _requireNonBlank(
      draft.stageName,
      fieldName: 'stageName',
      maxLength: 120,
    );
    if (draft.area <= 0 || draft.area > ScaledDecimal.maxAreaScale2) {
      throw StockAllocationValidationException(
        'Application area must be between 1 and '
        '${ScaledDecimal.maxAreaScale2}, got ${draft.area}.',
      );
    }
    final date = normalizeCanonicalApplicationIsoDate(
      draft.date,
      fieldName: 'date',
    );
    final notes = _normalizeOptional(draft.notes);

    final normalizedItems = <_NormalizedApplicationItemDraft>[];
    for (final item in draft.items) {
      final productId = _requireNonBlank(
        item.productId,
        fieldName: 'productId',
      );
      final resolved = item.resolveQuantity(areaScale2: draft.area);
      normalizedItems.add(
        _NormalizedApplicationItemDraft(
          productId: productId,
          mode: item.mode,
          quantityScale4: resolved.quantityScale4,
          doseScale6: resolved.doseScale6,
          allowCommonPrepaid: item.allowCommonPrepaid,
          shortagePolicy: item.shortagePolicy,
          manualAllocations: List<ManualLotAllocation>.unmodifiable(
            item.manualAllocations,
          ),
          notes: _normalizeOptional(item.notes),
        ),
      );
    }

    return _NormalizedApplicationDraft(
      campaignId: campaignId,
      plotId: plotId,
      stageOrder: draft.stageOrder,
      stageName: stageName,
      area: draft.area,
      date: date,
      notes: notes,
      items: List<_NormalizedApplicationItemDraft>.unmodifiable(
        normalizedItems,
      ),
    );
  }

  String _requireNonBlank(
    String value, {
    required String fieldName,
    int? maxLength,
  }) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw StockAllocationValidationException('$fieldName must not be blank.');
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw StockAllocationValidationException(
        '$fieldName must be at most $maxLength characters.',
      );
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

class _NormalizedApplicationDraft {
  const _NormalizedApplicationDraft({
    required this.campaignId,
    required this.plotId,
    required this.stageOrder,
    required this.stageName,
    required this.area,
    required this.date,
    required this.notes,
    required this.items,
  });

  final String campaignId;
  final String plotId;
  final int stageOrder;
  final String stageName;
  final int area;
  final String date;
  final String? notes;
  final List<_NormalizedApplicationItemDraft> items;
}

class _NormalizedApplicationItemDraft {
  const _NormalizedApplicationItemDraft({
    required this.productId,
    required this.mode,
    required this.quantityScale4,
    required this.doseScale6,
    required this.allowCommonPrepaid,
    required this.shortagePolicy,
    required this.manualAllocations,
    required this.notes,
  });

  final String productId;
  final String mode;
  final int quantityScale4;
  final int? doseScale6;
  final bool allowCommonPrepaid;
  final StockShortagePolicy shortagePolicy;
  final List<ManualLotAllocation> manualAllocations;
  final String? notes;
}

class _MutableVirtualLot {
  _MutableVirtualLot(this._source)
    : availableQuantity = _source.candidate.availableQuantity;

  final StockLotWithProvenance _source;
  int availableQuantity;

  String get lotId => _source.candidate.id;
  String get originLabel => _source.originLabel;

  StockLayerCandidate get candidate => StockLayerCandidate(
    id: _source.candidate.id,
    campaignId: _source.candidate.campaignId,
    productId: _source.candidate.productId,
    isPrepaid: _source.candidate.isPrepaid,
    ownerProducerId: _source.candidate.ownerProducerId,
    availableQuantity: availableQuantity,
    unitCostScale4: _source.candidate.unitCostScale4,
    entryDate: _source.candidate.entryDate,
  );
}

class _DetailItemBuilder {
  _DetailItemBuilder({
    required this.id,
    required this.productId,
    required this.productName,
    required this.unit,
    required this.isActive,
    required this.state,
    required this.mode,
    required this.dose,
    required this.quantity,
    required this.pendingQuantity,
    required this.notes,
  });

  final String id;
  final String productId;
  final String productName;
  final String unit;
  final bool isActive;
  final String state;
  final String mode;
  final int? dose;
  final int quantity;
  final int pendingQuantity;
  final String? notes;

  final Set<String> seenConsumptionIds = <String>{};
  final List<ApplicationConsumption> consumptions = <ApplicationConsumption>[];
  int grossCents = 0;
  int netCents = 0;

  ApplicationItemDetail build() {
    return ApplicationItemDetail(
      id: id,
      productId: productId,
      productName: productName,
      unit: unit,
      state: state,
      mode: mode,
      dose: dose,
      quantity: quantity,
      grossCents: isActive ? grossCents : 0,
      netCents: isActive ? netCents : 0,
      pendingQuantity: isActive ? pendingQuantity : 0,
      consumptions: isActive
          ? List<ApplicationConsumption>.unmodifiable(consumptions)
          : const <ApplicationConsumption>[],
      notes: notes,
    );
  }
}
