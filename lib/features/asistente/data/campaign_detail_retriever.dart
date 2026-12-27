import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../aplicaciones/domain/seed_treatment_basis.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../campanas/domain/campana_models.dart';
import '../../costos_operativos/domain/operating_cost_models.dart';
import '../../inventario/presentation/bodega_providers.dart';
import '../../ocr/data/product_alias_matcher.dart';
import '../../ventas/data/ventas_repository.dart';
import '../domain/campaign_assistant_models.dart';

/// Entity names belonging to a campaign for deterministic scope detection.
final class CampaignEntityNames {
  const CampaignEntityNames({
    this.producerNames = const <String>[],
    this.plotNames = const <String>[],
    this.supplierNames = const <String>[],
    this.productNamesAndAliases = const <String>[],
  });

  final List<String> producerNames;
  final List<String> plotNames;
  final List<String> supplierNames;
  final List<String> productNamesAndAliases;
}

/// Deterministic 2-layer detail retriever giving the Campaign Copilot read-only
/// access to 100% of local SQLite records across 9 bounded scopes.
///
/// All queries are strictly one-shot (`get()`/`getSingle()`) and all numeric
/// arithmetic uses `ScaledDecimal` / `int` / `BigInt` (zero `double`).
final class CampaignDetailRetriever {
  CampaignDetailRetriever(this._db);

  final AppDatabase _db;

  static const int maxEnrichedPayloadBytes = 480 * 1024;
  static const int _maxKardexRows = 120;
  static const int _maxOtherCampaigns = 12;

  static final RegExp _invoiceCodePattern = RegExp(
    r'(?:\b(?:nv|nro|nota|fac|factura|f)[-\s#]*\d+|\#\d+)',
    caseSensitive: false,
  );

  /// Loads campaign entity names one-shot for [detectScopesForQuestion].
  Future<CampaignEntityNames> loadEntityNames(String campaignId) async {
    final producers = await _db
        .customSelect(
          '''
          SELECT DISTINCT p.nombre AS name
          FROM campana_lotes cl
          INNER JOIN productores p ON p.id = cl.productor_id
          WHERE cl.campana_id = ?
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    final plots = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final suppliers = await _db
        .customSelect(
          '''
          SELECT DISTINCT pr.nombre AS name
          FROM notas_compra nc
          INNER JOIN proveedores pr ON pr.id = nc.proveedor_id
          WHERE nc.campana_id = ?
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    final products = await _db.select(_db.productos).get();
    final aliases = await _db.select(_db.productoAlias).get();

    return CampaignEntityNames(
      producerNames: producers.map((r) => r.read<String>('name')).toList(),
      plotNames: plots.map((p) => p.nombreLote).toList(),
      supplierNames: suppliers.map((r) => r.read<String>('name')).toList(),
      productNamesAndAliases: <String>[
        for (final p in products) p.nombreCanonico,
        for (final a in aliases) a.alias,
      ],
    );
  }

  /// Deterministically maps a user question and campaign entity names to the
  /// relevant subset of [AssistantDetailScopes].
  Set<String> detectScopesForQuestion(
    String question, {
    Iterable<String> producerNames = const <String>[],
    Iterable<String> plotNames = const <String>[],
    Iterable<String> supplierNames = const <String>[],
    Iterable<String> productNamesAndAliases = const <String>[],
  }) {
    final normalized = ProductAliasMatcher.normalize(question);
    if (normalized.isEmpty) return <String>{};
    final padded = ' $normalized ';
    final scopes = <String>{};

    bool hasAny(Iterable<String> terms) {
      for (final term in terms) {
        final t = ProductAliasMatcher.normalize(term);
        if (t.isEmpty) continue;
        if (t.contains(' ')) {
          if (padded.contains(' $t ')) return true;
        } else {
          if (padded.contains(' $t ')) return true;
        }
      }
      return false;
    }

    bool matchesEntity(Iterable<String> names) {
      for (final raw in names) {
        final n = ProductAliasMatcher.normalize(raw);
        if (n.length < 3) continue;
        if (padded.contains(' $n ')) return true;
      }
      return false;
    }

    final mentionedSupplier = matchesEntity(supplierNames);
    final mentionedPlot = matchesEntity(plotNames);
    final mentionedProduct = matchesEntity(productNamesAndAliases);
    final mentionedProducer = matchesEntity(producerNames);

    if (mentionedSupplier ||
        _invoiceCodePattern.hasMatch(question) ||
        hasAny(const [
          'compra',
          'compras',
          'compramos',
          'compro',
          'nota',
          'notas',
          'factura',
          'facturas',
          'proveedor',
          'proveedores',
          'precio',
          'precios',
          'dolar',
          'dolares',
          'usd',
          'tc',
          'tipo de cambio',
          'devolucion',
          'devoluciones',
          'devuelto',
          'recoger',
          'discrepancia',
          'discrepancias',
          'descuento',
        ])) {
      scopes.add(AssistantDetailScopes.purchasesFull);
    }

    if (mentionedPlot ||
        hasAny(const [
          'aplicacion',
          'aplicaciones',
          'aplicado',
          'aplicaron',
          'fumigada',
          'fumigadas',
          'fumigo',
          'fumigar',
          'fumigacion',
          'dosis',
          'etapa',
          'etapas',
          'herbicida',
          'fungicida',
          'insecticida',
          'desecacion',
          'secante',
          'lote aplicado',
          'mezcla',
          'foliar',
        ])) {
      scopes.add(AssistantDetailScopes.applicationsFull);
    }

    if (hasAny(const [
      'semilla',
      'inoculante',
      'inoculantes',
      'bolsa',
      'bolsas',
      'curasemilla',
      'siembra',
      'tratamiento',
      'tratamientos',
    ])) {
      scopes.add(AssistantDetailScopes.seedTreatments);
    }

    if (hasAny(const [
      'venta',
      'ventas',
      'soya',
      'grano',
      'camion',
      'camiones',
      'guia',
      'guias',
      'placa',
      'placas',
      'balanza',
      'liquidacion',
      'liquidaciones',
      'industria',
      'acopio',
      'humedad',
      'impureza',
      'cosecha vendida',
      'tonelada',
      'toneladas',
      'tn',
      'rendimiento',
    ])) {
      scopes.add(AssistantDetailScopes.grainSalesFull);
    }

    if (hasAny(const [
      'caja',
      'efectivo',
      'banco',
      'bancario',
      'anticipo',
      'anticipos',
      'prestamo',
      'prestamos',
      'arqueo',
      'verificacion',
      'compensacion',
      'compensaciones',
      'arrastre',
      'arrastres',
      'retencion',
      'rc iva',
      'rciva',
      'ingreso',
      'ingresos',
      'egreso',
      'egresos',
      'gasto personal',
      'aporte',
      'aportes',
      'plata',
    ])) {
      scopes.add(AssistantDetailScopes.cashLedgerFull);
    }

    if (hasAny(const [
      'costo',
      'costos',
      'flete',
      'fletes',
      'diesel',
      'combustible',
      'tractor',
      'maquinaria',
      'cosechadora',
      'cosecha',
      'abono base',
      'reparto',
      'prorrateo',
      'semilla fiada',
      'operativo',
      'operativos',
    ])) {
      scopes.add(AssistantDetailScopes.operatingCostsFull);
    }

    if (mentionedProduct ||
        hasAny(const [
          'bodega',
          'stock',
          'kardex',
          'movimiento',
          'movimientos',
          'capa',
          'capas',
          'fifo',
          'prepagado',
          'prepagados',
          'conteo',
          'conteos',
          'merma',
          'excedente',
          'saldo inicial',
          'sobrante',
          'inventario',
        ])) {
      scopes.add(AssistantDetailScopes.warehouseKardex);
      if (mentionedProduct) {
        if (hasAny(const ['compr', 'compra', 'compras', 'precio', 'nota', 'factura', 'proveedor']) ||
            normalized.contains('compr')) {
          scopes.add(AssistantDetailScopes.purchasesFull);
        }
        if (hasAny(const ['aplic', 'aplico', 'aplicacion', 'fumigo', 'fumigada', 'donde', 'uso', 'gasto']) ||
            normalized.contains('aplic') ||
            normalized.contains('fumig')) {
          scopes.add(AssistantDetailScopes.applicationsFull);
        }
      }
    }

    if (hasAny(const [
      'tercero',
      'terceros',
      'abono',
      'abonos',
      'deuda',
      'deudas',
      'apunte',
      'apuntes',
      'nota rapida',
      'alias',
      'catalogo',
      'por cobrar',
    ])) {
      scopes.add(AssistantDetailScopes.thirdPartiesAndNotes);
    }

    if (hasAny(const [
      'otra campana',
      'otras campanas',
      'campana anterior',
      'campanas anteriores',
      'comparar',
      'comparacion',
      'historico',
      'historial',
      'invierno',
      'verano',
      'campanas',
      'ano pasado',
      'pasada',
    ])) {
      scopes.add(AssistantDetailScopes.otherCampaigns);
    }

    if (mentionedProducer && scopes.isEmpty) {
      scopes.addAll(const [
        AssistantDetailScopes.applicationsFull,
        AssistantDetailScopes.grainSalesFull,
        AssistantDetailScopes.cashLedgerFull,
        AssistantDetailScopes.operatingCostsFull,
      ]);
    }

    return scopes;
  }

  /// Loads exact one-shot detail blocks for each requested valid scope.
  Future<Map<String, Object?>> loadScopes(
    String campaignId,
    Set<String> scopes,
  ) async {
    final result = <String, Object?>{};
    final validScopes = scopes.where(AssistantDetailScopes.all.contains).toSet();
    if (validScopes.isEmpty) return result;

    // Shared lookup tables loaded once for the requested batch.
    final products = await _db.select(_db.productos).get();
    final productById = <String, Producto>{for (final p in products) p.id: p};
    final producers = await _db.select(_db.productores).get();
    final producerById = <String, Productor>{for (final p in producers) p.id: p};
    final suppliers = await _db.select(_db.proveedores).get();
    final supplierById = <String, Proveedor>{for (final s in suppliers) s.id: s};
    final plots = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final plotById = <String, CampanaLote>{for (final l in plots) l.id: l};

    if (validScopes.contains(AssistantDetailScopes.purchasesFull)) {
      result[AssistantDetailScopes.purchasesFull] = await _loadPurchasesFull(
        campaignId,
        productById: productById,
        supplierById: supplierById,
      );
    }
    if (validScopes.contains(AssistantDetailScopes.applicationsFull)) {
      result[AssistantDetailScopes.applicationsFull] =
          await _loadApplicationsFull(
            campaignId,
            productById: productById,
            producerById: producerById,
            plotById: plotById,
          );
    }
    if (validScopes.contains(AssistantDetailScopes.seedTreatments)) {
      result[AssistantDetailScopes.seedTreatments] = await _loadSeedTreatments(
        campaignId,
        productById: productById,
        producerById: producerById,
        plotById: plotById,
      );
    }
    if (validScopes.contains(AssistantDetailScopes.grainSalesFull)) {
      result[AssistantDetailScopes.grainSalesFull] = await _loadGrainSalesFull(
        campaignId,
        producerById: producerById,
        plotById: plotById,
      );
    }
    if (validScopes.contains(AssistantDetailScopes.cashLedgerFull)) {
      result[AssistantDetailScopes.cashLedgerFull] = await _loadCashLedgerFull(
        campaignId,
        producerById: producerById,
      );
    }
    if (validScopes.contains(AssistantDetailScopes.operatingCostsFull)) {
      result[AssistantDetailScopes.operatingCostsFull] =
          await _loadOperatingCostsFull(campaignId, producerById: producerById);
    }
    if (validScopes.contains(AssistantDetailScopes.warehouseKardex)) {
      result[AssistantDetailScopes.warehouseKardex] =
          await _loadWarehouseKardex(
            campaignId,
            productById: productById,
            producerById: producerById,
          );
    }
    if (validScopes.contains(AssistantDetailScopes.thirdPartiesAndNotes)) {
      result[AssistantDetailScopes.thirdPartiesAndNotes] =
          await _loadThirdPartiesAndNotes(
            campaignId,
            products: products,
            productById: productById,
          );
    }
    if (validScopes.contains(AssistantDetailScopes.otherCampaigns)) {
      result[AssistantDetailScopes.otherCampaigns] = await _loadOtherCampaigns(
        campaignId,
      );
    }
    return result;
  }

  /// Combines [basePayload] with [loadedDetails], updates `loadedScopes`, and
  /// deterministically trims the longest detail lists if serialized UTF-8 size
  /// exceeds [maxEnrichedPayloadBytes] (`480 KiB`).
  Map<String, Object?> buildEnrichedPayload({
    required Map<String, Object?> basePayload,
    required Map<String, Object?> loadedDetails,
  }) {
    final sortedScopes = loadedDetails.keys
        .where(AssistantDetailScopes.all.contains)
        .toList(growable: false)
      ..sort();
    final mutableDetails = <String, Object?>{
      for (final scope in sortedScopes)
        scope: _deepClone(loadedDetails[scope]),
    };

    final merged = <String, Object?>{
      for (final entry in basePayload.entries)
        entry.key: entry.value,
      'loadedScopes': sortedScopes,
      'availableScopes': AssistantDetailScopes.all,
      if (mutableDetails.isNotEmpty) 'details': mutableDetails,
    };

    var byteLen = utf8.encode(jsonEncode(merged)).length;
    if (byteLen <= maxEnrichedPayloadBytes || mutableDetails.isEmpty) {
      return merged;
    }

    // Deterministically halve the longest list inside details until it fits.
    for (var guard = 0; guard < 40 && byteLen > maxEnrichedPayloadBytes; guard++) {
      Map<String, Object?>? bestParent;
      String? bestKey;
      var bestLen = 1;

      for (final scopeValue in mutableDetails.values) {
        if (scopeValue is Map<String, Object?>) {
          for (final entry in scopeValue.entries) {
            final value = entry.value;
            if (value is List<Object?> && value.length > bestLen) {
              bestLen = value.length;
              bestParent = scopeValue;
              bestKey = entry.key;
            }
          }
        }
      }

      if (bestParent == null || bestKey == null) break;
      final list = bestParent[bestKey]! as List<Object?>;
      final nextLen = list.length ~/ 2;
      bestParent[bestKey] = list.sublist(0, nextLen < 1 ? 0 : nextLen);
      bestParent['truncated'] = true;
      byteLen = utf8.encode(jsonEncode(merged)).length;
    }

    return merged;
  }

  Future<Map<String, Object?>> _loadPurchasesFull(
    String campaignId, {
    required Map<String, Producto> productById,
    required Map<String, Proveedor> supplierById,
  }) async {
    final allNotes =
        await (_db.select(_db.notasCompra)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.fecha),
                (t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    final activeNotes = allNotes.where((n) => n.anuladoAt == null).toList();
    final voidedNotes = allNotes.where((n) => n.anuladoAt != null).toList();
    final activeIds = activeNotes.map((n) => n.id).toList(growable: false);
    final itemsByNoteId = <String, List<NotaCompraItem>>{};
    if (activeIds.isNotEmpty) {
      final items = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.notaCompraId.isIn(activeIds))).get();
      for (final item in items) {
        (itemsByNoteId[item.notaCompraId] ??= <NotaCompraItem>[]).add(item);
      }
    }

    final notesJson = <Map<String, Object?>>[];
    for (final note in activeNotes) {
      final items = itemsByNoteId[note.id] ?? const <NotaCompraItem>[];
      final itemsJson = <Map<String, Object?>>[];
      var grossCents = 0;
      for (final item in items) {
        final product = productById[item.productoId];
        grossCents = ScaledDecimal.safeAdd(
          grossCents,
          ScaledDecimal.centsFromQuantityAndUnitCost(
            quantityScale4: item.cantidadComprada,
            unitCostScale4: item.precioUnitBs,
          ),
        );
        itemsJson.add(<String, Object?>{
          'product': product?.nombreCanonico ?? item.productoId,
          'unit': product?.unidad ?? '',
          'qtyBought': _fmtQty(item.cantidadComprada),
          'qtyReturned': _fmtQty(item.cantidadDevuelta),
          'currency': item.moneda,
          'unitPriceOrig': _fmtPlainPrice(item.precioUnitOrig),
          'unitPriceBs': _fmtUnitCostBs(item.precioUnitBs),
          'netSubtotalBs': _fmtBs(item.subtotalNetoBs ?? 0),
          'destination': item.destino,
          'deliveryState': item.estadoEntrega,
          if (item.terceroNombre != null && item.terceroNombre!.trim().isNotEmpty)
            'thirdParty': item.terceroNombre!.trim(),
          if (item.observaciones != null && item.observaciones!.trim().isNotEmpty)
            'notes': item.observaciones!.trim(),
        });
      }
      final calculatedCents = ScaledDecimal.safeSubtract(
        grossCents,
        note.descuentoGlobalBs,
        minValue: 0,
      );
      notesJson.add(<String, Object?>{
        'date': note.fecha,
        'number': note.nroNota,
        'supplier': supplierById[note.proveedorId]?.nombre ?? note.proveedorId,
        'currency': note.moneda,
        'exchangeRate': ScaledDecimal.format(
          note.tipoCambio,
          scale: ScaledDecimal.priceScale,
          trimTrailingZeros: true,
        ),
        'globalDiscountBs': _fmtBs(note.descuentoGlobalBs),
        'declaredTotalBs': _fmtBs(note.totalDeclaradoBs),
        'calculatedTotalBs': _fmtBs(calculatedCents),
        'hasDiscrepancy': (note.totalDeclaradoBs - calculatedCents).abs() > 50,
        if (note.observaciones != null && note.observaciones!.trim().isNotEmpty)
          'notes': note.observaciones!.trim(),
        'items': itemsJson,
      });
    }

    final voidedJson = <Map<String, Object?>>[
      for (final note in voidedNotes)
        <String, Object?>{
          'date': note.fecha,
          'number': note.nroNota,
          'supplier': supplierById[note.proveedorId]?.nombre ?? note.proveedorId,
          'reason': note.motivoAnulacion ?? '',
        },
    ];

    return <String, Object?>{
      'notes': notesJson,
      'voidedNotes': voidedJson,
    };
  }

  Future<Map<String, Object?>> _loadApplicationsFull(
    String campaignId, {
    required Map<String, Producto> productById,
    required Map<String, Productor> producerById,
    required Map<String, CampanaLote> plotById,
  }) async {
    final apps =
        await (_db.select(_db.aplicaciones)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([
                (t) => OrderingTerm.asc(t.ordenEtapa),
                (t) => OrderingTerm.desc(t.fechaAplicacion),
              ]))
            .get();
    final appIds = apps.map((a) => a.id).toList(growable: false);
    final itemsByApp = <String, List<AplicacionItem>>{};
    final consumosByItem = <String, List<AplicacionItemConsumo>>{};
    final pendingByItemId = <String, int>{};

    if (appIds.isNotEmpty) {
      final items =
          await (_db.select(_db.aplicacionItems)..where(
                (t) => t.aplicacionId.isIn(appIds) & t.estado.equals('ACTIVO'),
              ))
              .get();
      final itemIds = items.map((i) => i.id).toList(growable: false);
      for (final item in items) {
        (itemsByApp[item.aplicacionId] ??= <AplicacionItem>[]).add(item);
      }
      if (itemIds.isNotEmpty) {
        final consumos = await (_db.select(
          _db.aplicacionItemConsumos,
        )..where((t) => t.aplicacionItemId.isIn(itemIds))).get();
        for (final c in consumos) {
          (consumosByItem[c.aplicacionItemId] ??= <AplicacionItemConsumo>[])
              .add(c);
        }
        final pendingRows = await _db
            .customSelect(
              '''
              SELECT referencia_id AS item_id, SUM(-cantidad_signed) AS qty
              FROM movimientos_kardex
              WHERE campana_id = ?
                AND tipo = 'APLICACION'
                AND lote_stock_id IS NULL
                AND referencia_tabla = 'aplicacion_items'
                AND observaciones LIKE 'PENDIENTE_FACTURA:%'
              GROUP BY referencia_id
              ''',
              variables: [Variable.withString(campaignId)],
            )
            .get();
        for (final row in pendingRows) {
          final itemId = row.readNullable<String>('item_id');
          final qty = row.readNullable<int>('qty') ?? 0;
          if (itemId != null && qty > 0) {
            pendingByItemId[itemId] = qty;
          }
        }
      }
    }

    final appsJson = <Map<String, Object?>>[];
    for (final app in apps) {
      final plot = plotById[app.campanaLoteId];
      final producer = plot == null ? null : producerById[plot.productorId];
      final items = itemsByApp[app.id] ?? const <AplicacionItem>[];
      final itemsJson = <Map<String, Object?>>[];
      for (final item in items) {
        final product = productById[item.productoId];
        var grossCents = 0;
        var netCents = 0;
        for (final c in consumosByItem[item.id] ?? const <AplicacionItemConsumo>[]) {
          grossCents = ScaledDecimal.safeAdd(grossCents, c.costoBrutoBs ?? 0);
          netCents = ScaledDecimal.safeAdd(netCents, c.costoNetoCobrarBs ?? 0);
        }
        final prepaidDiscount = ScaledDecimal.safeSubtract(
          grossCents,
          netCents,
          minValue: 0,
        );
        final pendingQty = pendingByItemId[item.id] ?? 0;
        itemsJson.add(<String, Object?>{
          'product': product?.nombreCanonico ?? item.productoId,
          'unit': product?.unidad ?? '',
          'mode': item.modoCalculo,
          if (item.dosisHa != null)
            'dosePerHa': ScaledDecimal.format(
              item.dosisHa!,
              scale: ScaledDecimal.doseScale,
              trimTrailingZeros: true,
            ),
          'qty': _fmtQty(item.cantidadAplicada),
          'grossBs': _fmtBs(grossCents),
          'netBs': _fmtBs(netCents),
          'prepaidDiscountBs': _fmtBs(prepaidDiscount),
          if (pendingQty > 0) 'pendingInvoiceQty': _fmtQty(pendingQty),
        });
      }
      appsJson.add(<String, Object?>{
        'date': app.fechaAplicacion,
        'stageOrder': app.ordenEtapa,
        'stageName': app.nombreEtapa,
        'producer': producer?.nombre ?? '',
        'plot': plot?.nombreLote ?? '',
        'hectares': '${ScaledDecimal.formatHectares(app.hectareasAplicadas)} ha',
        if (app.observaciones != null && app.observaciones!.trim().isNotEmpty)
          'notes': app.observaciones!.trim(),
        'items': itemsJson,
      });
    }

    return <String, Object?>{'applications': appsJson};
  }

  Future<Map<String, Object?>> _loadSeedTreatments(
    String campaignId, {
    required Map<String, Producto> productById,
    required Map<String, Productor> producerById,
    required Map<String, CampanaLote> plotById,
  }) async {
    final treatments = await (_db.select(
      _db.siembraTratamientos,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final treatmentIds = treatments.map((t) => t.id).toList(growable: false);
    final appIds = treatments.map((t) => t.aplicacionId).toList(growable: false);

    final appById = <String, Aplicacion>{};
    if (appIds.isNotEmpty) {
      final apps = await (_db.select(
        _db.aplicaciones,
      )..where((t) => t.id.isIn(appIds))).get();
      for (final a in apps) {
        appById[a.id] = a;
      }
    }

    final tItemsByTreatment = <String, List<SiembraTratamientoItem>>{};
    final appItemById = <String, AplicacionItem>{};
    final consumosByItem = <String, List<AplicacionItemConsumo>>{};
    if (treatmentIds.isNotEmpty) {
      final tItems = await (_db.select(
        _db.siembraTratamientoItems,
      )..where((t) => t.siembraTratamientoId.isIn(treatmentIds))).get();
      final appItemIds = tItems.map((i) => i.aplicacionItemId).toList();
      for (final ti in tItems) {
        (tItemsByTreatment[ti.siembraTratamientoId] ??=
                <SiembraTratamientoItem>[])
            .add(ti);
      }
      if (appItemIds.isNotEmpty) {
        final appItems = await (_db.select(
          _db.aplicacionItems,
        )..where((t) => t.id.isIn(appItemIds) & t.estado.equals('ACTIVO'))).get();
        for (final ai in appItems) {
          appItemById[ai.id] = ai;
        }
        final activeIds = appItemById.keys.toList(growable: false);
        if (activeIds.isNotEmpty) {
          final consumos = await (_db.select(
            _db.aplicacionItemConsumos,
          )..where((t) => t.aplicacionItemId.isIn(activeIds))).get();
          for (final c in consumos) {
            (consumosByItem[c.aplicacionItemId] ??= <AplicacionItemConsumo>[])
                .add(c);
          }
        }
      }
    }

    final listJson = <Map<String, Object?>>[];
    for (final tr in treatments) {
      final plot = plotById[tr.campanaLoteId];
      final producer = plot == null ? null : producerById[plot.productorId];
      final app = appById[tr.aplicacionId];
      final basis = SeedTreatmentBasis(
        bagCount: tr.bolsasSemilla,
        bagWeightKg: tr.pesoBolsaKg,
      );
      final itemsJson = <Map<String, Object?>>[];
      for (final ti in tItemsByTreatment[tr.id] ?? const <SiembraTratamientoItem>[]) {
        final ai = appItemById[ti.aplicacionItemId];
        if (ai == null) continue;
        final product = productById[ai.productoId];
        var grossCents = 0;
        var netCents = 0;
        for (final c in consumosByItem[ai.id] ?? const <AplicacionItemConsumo>[]) {
          grossCents = ScaledDecimal.safeAdd(grossCents, c.costoBrutoBs ?? 0);
          netCents = ScaledDecimal.safeAdd(netCents, c.costoNetoCobrarBs ?? 0);
        }
        itemsJson.add(<String, Object?>{
          'product': product?.nombreCanonico ?? ai.productoId,
          'unit': product?.unidad ?? '',
          'mode': ti.modoCalculo,
          if (ti.dosisTnSemilla != null)
            'dosePerTonne': ScaledDecimal.format(
              ti.dosisTnSemilla!,
              scale: ScaledDecimal.doseScale,
              trimTrailingZeros: true,
            ),
          'qty': _fmtQty(ai.cantidadAplicada),
          'grossBs': _fmtBs(grossCents),
          'netBs': _fmtBs(netCents),
        });
      }
      listJson.add(<String, Object?>{
        'date': app?.fechaAplicacion ?? '',
        'producer': producer?.nombre ?? '',
        'plot': plot?.nombreLote ?? '',
        'bags': tr.bolsasSemilla,
        'bagWeightKg': _fmtQty(tr.pesoBolsaKg),
        'seedTonnes':
            '${ScaledDecimal.format(ScaledDecimal.rescaleBigInt(basis.tonnesScale7, fromScale: 7, toScale: 3), scale: 3, trimTrailingZeros: true)} TN',
        if (tr.observaciones != null && tr.observaciones!.trim().isNotEmpty)
          'notes': tr.observaciones!.trim(),
        'items': itemsJson,
      });
    }

    return <String, Object?>{'treatments': listJson};
  }

  Future<Map<String, Object?>> _loadGrainSalesFull(
    String campaignId, {
    required Map<String, Productor> producerById,
    required Map<String, CampanaLote> plotById,
  }) async {
    final liquidations =
        await (_db.select(_db.liquidacionesVenta)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
            .get();
    final liqIds = liquidations.map((l) => l.id).toList(growable: false);
    final itemsByLiq = <String, List<EntregaGranoItem>>{};
    if (liqIds.isNotEmpty) {
      final items = await (_db.select(
        _db.entregaGranoItems,
      )..where((t) => t.liquidacionVentaId.isIn(liqIds))).get();
      for (final item in items) {
        (itemsByLiq[item.liquidacionVentaId] ??= <EntregaGranoItem>[])
            .add(item);
      }
    }

    final liqsJson = <Map<String, Object?>>[];
    for (final liq in liquidations) {
      final trips = itemsByLiq[liq.id] ?? const <EntregaGranoItem>[];
      var calculatedCents = 0;
      final alerts = <String>[];
      final tripsJson = <Map<String, Object?>>[];
      for (final trip in trips) {
        final audit = GrainDeliveryAudit.fromValues(
          guideNumber: trip.nroGuia,
          netWeightKgScale4: trip.pesoNetoKg,
          discountKgScale4: trip.descuentoKg,
          liquidWeightKgScale4: trip.pesoLiquidoKg,
          unitPricePerTonneScale4: trip.precioUnitBs,
          storedTotalCents: trip.totalBs,
          auditedLiquidWeightKgScale4: trip.pesoLiquidoAuditadoKg,
        );
        calculatedCents = ScaledDecimal.safeAdd(calculatedCents, trip.totalBs);
        alerts.addAll(audit.alerts);
        tripsJson.add(<String, Object?>{
          'guide': trip.nroGuia,
          if (trip.placa != null && trip.placa!.trim().isNotEmpty)
            'plate': trip.placa!.trim(),
          'date': trip.fechaIngreso,
          'producer': producerById[trip.productorId]?.nombre ?? trip.productorId,
          'plot': plotById[trip.campanaLoteId]?.nombreLote ?? '',
          'netKg': formatKgScale4(trip.pesoNetoKg),
          'discountKg': formatKgScale4(trip.descuentoKg),
          'liquidKg': formatKgScale4(trip.pesoLiquidoKg),
          if (trip.pesoLiquidoAuditadoKg != null)
            'auditedLiquidKg': formatKgScale4(trip.pesoLiquidoAuditadoKg!),
          'totalBs': _fmtBs(trip.totalBs),
          if (trip.observaciones != null && trip.observaciones!.trim().isNotEmpty)
            'notes': trip.observaciones!.trim(),
        });
      }
      if ((liq.totalImpresoBs - calculatedCents).abs() >
          saleTotalDiscrepancyThresholdCents) {
        alerts.add(
          'Diferencia entre total impreso (${_fmtBs(liq.totalImpresoBs)}) y suma de viajes (${_fmtBs(calculatedCents)}).',
        );
      }
      liqsJson.add(<String, Object?>{
        'industry': liq.industria,
        if (liq.acopio != null && liq.acopio!.trim().isNotEmpty)
          'collectionCenter': liq.acopio!.trim(),
        if (liq.cliente != null && liq.cliente!.trim().isNotEmpty)
          'client': liq.cliente!.trim(),
        'grain': liq.grano,
        'paymentState': liq.estadoPago,
        if (liq.fechaPago != null) 'paymentDate': liq.fechaPago,
        'pricePerTonneBs': _fmtUnitCostBs(liq.precioTnBs),
        'printedTotalBs': _fmtBs(liq.totalImpresoBs),
        'calculatedTotalBs': _fmtBs(calculatedCents),
        if (alerts.isNotEmpty) 'auditAlerts': alerts,
        if (liq.observaciones != null && liq.observaciones!.trim().isNotEmpty)
          'notes': liq.observaciones!.trim(),
        'trips': tripsJson,
      });
    }

    return <String, Object?>{'liquidations': liqsJson};
  }

  Future<Map<String, Object?>> _loadCashLedgerFull(
    String campaignId, {
    required Map<String, Productor> producerById,
  }) async {
    final snapshot = await CashLedgerRepository(_db).getSnapshot(campaignId);
    final entriesJson = <Map<String, Object?>>[
      for (final e in snapshot.entries)
        if (!e.isVoided)
          <String, Object?>{
            'date': e.date,
            'category': e.category.code,
            'label': e.category.label,
            'description': e.description,
            if (e.partnerName != null) 'partner': e.partnerName,
            'grossBs': _fmtBs(e.grossCents),
            'withheldBs': _fmtBs(e.withheldCents),
            'netBs': _fmtBs(e.signedCents),
            if (e.originCampaignName != null)
              'originCampaign': e.originCampaignName,
          },
    ];
    final verificationsJson = <Map<String, Object?>>[
      for (final v in snapshot.verifications)
        <String, Object?>{
          'date': v.date,
          'observedBs': _fmtBs(v.observedCents),
          'bookBs': _fmtBs(v.bookCents),
          'differenceBs': _fmtBs(v.differenceCents),
          'reference': v.reference,
        },
    ];
    final compensationsJson = <Map<String, Object?>>[
      for (final c in snapshot.compensations)
        if (!c.isVoided)
          <String, Object?>{
            'date': c.date,
            'fromProducer': c.fromProducerName,
            'toProducer': c.toProducerName,
            'description': c.description,
            'amountBs': _fmtBs(c.amountCents),
          },
    ];
    final carryRows = await (_db.select(
      _db.arrastresSaldosSocios,
    )..where((t) => t.campanaDestinoId.equals(campaignId))).get();
    final originCampaignIds = carryRows.map((c) => c.campanaOrigenId).toSet();
    final originNameById = <String, String>{};
    if (originCampaignIds.isNotEmpty) {
      final origins = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.isIn(originCampaignIds))).get();
      for (final o in origins) {
        originNameById[o.id] = o.nombre;
      }
    }
    final carryoversJson = <Map<String, Object?>>[
      for (final row in carryRows)
        <String, Object?>{
          'date': row.fecha,
          'originCampaign': originNameById[row.campanaOrigenId] ?? '',
          'producer': producerById[row.productorId]?.nombre ?? row.productorId,
          'balanceBs': _fmtBs(row.saldoBs),
        },
    ];

    return <String, Object?>{
      'entries': entriesJson,
      'verifications': verificationsJson,
      'compensations': compensationsJson,
      'carryovers': carryoversJson,
    };
  }

  Future<Map<String, Object?>> _loadOperatingCostsFull(
    String campaignId, {
    required Map<String, Productor> producerById,
  }) async {
    final costs =
        await (_db.select(_db.costosOperativos)
              ..where(
                (t) => t.campanaId.equals(campaignId) & t.anuladoAt.isNull(),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.fecha),
                (t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    final costIds = costs.map((c) => c.id).toList(growable: false);
    final splitsByCost = <String, List<CostoOperativoReparto>>{};
    if (costIds.isNotEmpty) {
      final splits = await (_db.select(
        _db.costosOperativosRepartos,
      )..where((t) => t.costoId.isIn(costIds))).get();
      for (final s in splits) {
        (splitsByCost[s.costoId] ??= <CostoOperativoReparto>[]).add(s);
      }
    }

    final costsJson = <Map<String, Object?>>[];
    for (final c in costs) {
      final kind = OperatingCostKind.fromCode(c.categoria);
      final splitsJson = <Map<String, Object?>>[
        for (final s in splitsByCost[c.id] ?? const <CostoOperativoReparto>[])
          <String, Object?>{
            'producer': producerById[s.productorId]?.nombre ?? s.productorId,
            'amountBs': _fmtBs(s.montoBs),
          },
      ];
      costsJson.add(<String, Object?>{
        'date': c.fecha,
        'category': kind.code,
        'label': kind.label,
        'detail': c.detalle,
        'mode': c.modoRegistro,
        'qty': _fmtQty(c.cantidad),
        'unit': c.unidad,
        'currency': c.moneda,
        'exchangeRate': ScaledDecimal.format(
          c.tipoCambio,
          scale: ScaledDecimal.priceScale,
          trimTrailingZeros: true,
        ),
        'dieselDeductionBs': _fmtBs(c.descuentoDieselBs),
        'netTotalBs': _fmtBs(c.totalBs),
        if (c.estadoCobro != null) 'collectionStatus': c.estadoCobro,
        if (c.terceroNombre != null) 'thirdParty': c.terceroNombre,
        'allocationBasis': c.baseReparto,
        'splits': splitsJson,
      });
    }

    return <String, Object?>{'costs': costsJson};
  }

  Future<Map<String, Object?>> _loadWarehouseKardex(
    String campaignId, {
    required Map<String, Producto> productById,
    required Map<String, Productor> producerById,
  }) async {
    final layers = await _db
        .customSelect(
          '''
          SELECT
            ls.id,
            ls.producto_id,
            ls.fecha_ingreso,
            ls.cantidad_inicial,
            ls.cantidad_disponible,
            ls.costo_unit_bs,
            ls.es_prepagado,
            ls.propietario_productor_id,
            nc.nro_nota AS source_note,
            prov.nombre AS source_supplier
          FROM lotes_stock ls
          LEFT JOIN nota_compra_items nci ON nci.id = ls.nota_compra_item_id
          LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
          LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
          WHERE ls.campana_id = ? AND ls.cantidad_disponible > 0
          ORDER BY ls.fecha_ingreso ASC, ls.id ASC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();

    final layersJson = <Map<String, Object?>>[
      for (final row in layers)
        () {
          final pid = row.read<String>('producto_id');
          final product = productById[pid];
          final ownerId = row.readNullable<String>('propietario_productor_id');
          return <String, Object?>{
            'product': product?.nombreCanonico ?? pid,
            'unit': product?.unidad ?? '',
            'entryDate': row.read<String>('fecha_ingreso'),
            'initialQty': _fmtQty(row.read<int>('cantidad_inicial')),
            'availableQty': _fmtQty(row.read<int>('cantidad_disponible')),
            'unitCostBs': _fmtUnitCostBs(row.read<int>('costo_unit_bs')),
            'isPrepaid': row.read<int>('es_prepagado') == 1,
            if (ownerId != null)
              'ownerProducer': producerById[ownerId]?.nombre ?? ownerId,
            if (row.readNullable<String>('source_note') != null)
              'sourceNote': row.read<String>('source_note'),
            if (row.readNullable<String>('source_supplier') != null)
              'sourceSupplier': row.read<String>('source_supplier'),
          };
        }(),
    ];

    final kardexRows = await _db
        .customSelect(
          '''
          SELECT
            mk.producto_id,
            mk.tipo,
            mk.cantidad_signed,
            mk.costo_unit_bs,
            mk.fecha_movimiento,
            mk.observaciones,
            nc.nro_nota AS purchase_note,
            prov.nombre AS supplier_name,
            prod.nombre AS app_producer,
            cl.nombre_lote AS app_plot,
            app.nombre_etapa AS app_stage
          FROM movimientos_kardex mk
          LEFT JOIN nota_compra_items nci
            ON mk.referencia_tabla = 'nota_compra_items'
            AND nci.id = mk.referencia_id
          LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
          LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
          LEFT JOIN aplicacion_items ai
            ON mk.referencia_tabla = 'aplicacion_items'
            AND ai.id = mk.referencia_id
          LEFT JOIN aplicacion_item_consumos aic
            ON mk.referencia_tabla = 'aplicacion_item_consumos'
            AND aic.id = mk.referencia_id
          LEFT JOIN aplicacion_items ai2 ON ai2.id = aic.aplicacion_item_id
          LEFT JOIN aplicaciones app
            ON app.id = COALESCE(ai.aplicacion_id, ai2.aplicacion_id)
          LEFT JOIN campana_lotes cl ON cl.id = app.campana_lote_id
          LEFT JOIN productores prod ON prod.id = cl.productor_id
          WHERE mk.campana_id = ? AND mk.cantidad_signed != 0
          ORDER BY mk.fecha_movimiento DESC, mk.id DESC
          LIMIT ?
          ''',
          variables: [
            Variable.withString(campaignId),
            Variable.withInt(_maxKardexRows),
          ],
        )
        .get();

    final kardexJson = <Map<String, Object?>>[
      for (final row in kardexRows)
        () {
          final pid = row.read<String>('producto_id');
          final product = productById[pid];
          final signed = row.read<int>('cantidad_signed');
          final purchaseNote = row.readNullable<String>('purchase_note');
          final supplier = row.readNullable<String>('supplier_name');
          final appProducer = row.readNullable<String>('app_producer');
          final appPlot = row.readNullable<String>('app_plot');
          final appStage = row.readNullable<String>('app_stage');
          final notes = row.readNullable<String>('observaciones');
          String context = '';
          if (purchaseNote != null) {
            context = supplier != null
                ? 'Nota $purchaseNote · $supplier'
                : 'Nota $purchaseNote';
          } else if (appProducer != null) {
            context = [appProducer, appPlot, appStage]
                .whereType<String>()
                .where((s) => s.trim().isNotEmpty)
                .join(' · ');
          } else if (notes != null && notes.trim().isNotEmpty) {
            context = notes.trim();
          }
          return <String, Object?>{
            'date': formatKardexTimestamp(row.read<int>('fecha_movimiento')),
            'type': kardexMovementTypeLabel(row.read<String>('tipo')),
            'product': product?.nombreCanonico ?? pid,
            'signedQty': formatSignedQuantity(signed, unit: product?.unidad),
            'unitCostBs': _fmtUnitCostBs(row.read<int>('costo_unit_bs')),
            if (context.isNotEmpty) 'reference': context,
          };
        }(),
    ];

    final counts = await (_db.select(
      _db.conteosFisicos,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final countsJson = <Map<String, Object?>>[
      for (final c in counts)
        <String, Object?>{
          'date': c.fechaConteo,
          'product': productById[c.productoId]?.nombreCanonico ?? c.productoId,
          'unit': productById[c.productoId]?.unidad ?? '',
          'theoreticalQty': _fmtQty(c.cantidadTeorica),
          'physicalQty': _fmtQty(c.cantidadFisica),
          'deltaQty': _fmtQty(c.desvio ?? (c.cantidadFisica - c.cantidadTeorica)),
          'refUnitValueBs': _fmtUnitCostBs(c.valorUnitRefBs),
          if (c.observaciones != null && c.observaciones!.trim().isNotEmpty)
            'notes': c.observaciones!.trim(),
        },
    ];

    return <String, Object?>{
      'activeLayers': layersJson,
      'kardexMovements': kardexJson,
      'physicalCounts': countsJson,
    };
  }

  Future<Map<String, Object?>> _loadThirdPartiesAndNotes(
    String campaignId, {
    required List<Producto> products,
    required Map<String, Producto> productById,
  }) async {
    final thirdPartyRows = await _db
        .customSelect(
          '''
          SELECT
            nci.id AS item_id,
            nci.tercero_nombre AS third_party_name,
            nc.nro_nota AS note_number,
            nci.producto_id AS product_id,
            nci.subtotal_neto_bs AS total_cents
          FROM nota_compra_items nci
          INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
          WHERE nc.campana_id = ?
            AND nc.anulado_at IS NULL
            AND nci.destino = 'TERCERO_POR_COBRAR'
          ORDER BY nc.fecha DESC, nc.nro_nota ASC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    final itemIds = thirdPartyRows.map((r) => r.read<String>('item_id')).toList();
    final paymentsByItem = <String, List<TerceroAbono>>{};
    if (itemIds.isNotEmpty) {
      final payments = await (_db.select(
        _db.terceroAbonos,
      )..where((t) => t.notaCompraItemId.isIn(itemIds))).get();
      for (final p in payments) {
        (paymentsByItem[p.notaCompraItemId] ??= <TerceroAbono>[]).add(p);
      }
    }

    final thirdPartyAccounts = <Map<String, Object?>>[];
    for (final row in thirdPartyRows) {
      final itemId = row.read<String>('item_id');
      final totalCents = row.read<int>('total_cents');
      final payments = paymentsByItem[itemId] ?? const <TerceroAbono>[];
      var paidCents = 0;
      for (final p in payments) {
        paidCents = ScaledDecimal.safeAdd(paidCents, p.montoBs);
      }
      final balanceCents = ScaledDecimal.safeSubtract(
        totalCents,
        paidCents,
        minValue: 0,
      );
      thirdPartyAccounts.add(<String, Object?>{
        'thirdPartyName': row.read<String>('third_party_name'),
        'noteNumber': row.read<String>('note_number'),
        'product':
            productById[row.read<String>('product_id')]?.nombreCanonico ?? '',
        'totalBs': _fmtBs(totalCents),
        'paidBs': _fmtBs(paidCents),
        'balanceBs': _fmtBs(balanceCents),
        'payments': <Map<String, Object?>>[
          for (final p in payments)
            <String, Object?>{
              'date': p.fechaAbono,
              'amountBs': _fmtBs(p.montoBs),
              if (p.observaciones != null && p.observaciones!.trim().isNotEmpty)
                'notes': p.observaciones!.trim(),
            },
        ],
      });
    }

    final notes =
        await (_db.select(_db.apuntesCampo)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.fecha),
                (t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    final notesJson = <Map<String, Object?>>[
      for (final n in notes)
        <String, Object?>{
          'date': n.fecha,
          'note': n.nota,
          'status': n.estado,
          if (n.montoEstimadoBs != null) 'estimatedBs': _fmtBs(n.montoEstimadoBs!),
          if (n.destinoTipo != null) 'destinationType': n.destinoTipo,
        },
    ];

    final aliases = await _db.select(_db.productoAlias).get();
    final aliasesByProd = <String, List<String>>{};
    for (final a in aliases) {
      (aliasesByProd[a.productoId] ??= <String>[]).add(a.alias);
    }
    final catalogJson = <Map<String, Object?>>[
      for (final p in products)
        <String, Object?>{
          'name': p.nombreCanonico,
          'unit': p.unidad,
          'category': p.categoria,
          if ((aliasesByProd[p.id] ?? const <String>[]).isNotEmpty)
            'aliases': aliasesByProd[p.id]!,
        },
    ];

    return <String, Object?>{
      'thirdPartyAccounts': thirdPartyAccounts,
      'fieldNotes': notesJson,
      'catalog': catalogJson,
    };
  }

  Future<Map<String, Object?>> _loadOtherCampaigns(String campaignId) async {
    final others =
        await (_db.select(_db.campanas)
              ..where((t) => t.id.equals(campaignId).not())
              ..orderBy([
                (t) => OrderingTerm.desc(t.fechaInicio),
                (t) => OrderingTerm.desc(t.createdAt),
              ])
              ..limit(_maxOtherCampaigns))
            .get();
    final ventasRepo = VentasRepository(_db);
    final cashRepo = CashLedgerRepository(_db);
    final listJson = <Map<String, Object?>>[];

    for (final other in others) {
      final prof = await ventasRepo.getCampaignProfitability(other.id);
      final cash = await cashRepo.getSnapshot(other.id);
      final layers = await (_db.select(
        _db.lotesStock,
      )..where((t) => t.campanaId.equals(other.id))).get();
      var warehouseCents = 0;
      for (final l in layers) {
        if (l.cantidadDisponible <= 0) continue;
        warehouseCents = ScaledDecimal.safeAdd(
          warehouseCents,
          ScaledDecimal.centsFromQuantityAndUnitCost(
            quantityScale4: l.cantidadDisponible,
            unitCostScale4: l.costoUnitBs,
          ),
        );
      }
      final costRows = await (_db.select(
        _db.costosOperativos,
      )..where((t) => t.campanaId.equals(other.id) & t.anuladoAt.isNull())).get();
      final costSumByCat = <String, BigInt>{};
      for (final r in costRows) {
        costSumByCat[r.categoria] =
            (costSumByCat[r.categoria] ?? BigInt.zero) + BigInt.from(r.totalBs);
      }
      listJson.add(<String, Object?>{
        'name': other.nombre,
        'status': CampanaEstados.label(other.estado),
        'startDate': other.fechaInicio,
        if (other.fechaFin != null) 'endDate': other.fechaFin,
        'totalHectares':
            '${ScaledDecimal.formatHectares(prof.totalHectareasScale2)} ha',
        'totalTonnes': '${prof.formatTotalTonnes()} TN',
        'averageYieldTnHa':
            '${ScaledDecimal.formatYieldTonnesPerHa(prof.campaignAverageYieldScale4)} TN/ha',
        'cashBalanceBs': _fmtBs(cash.closingCents),
        'warehouseValueBs': _fmtBs(warehouseCents),
        'grossRevenueBs': _fmtBs(prof.totalGrossRevenueCents),
        'realNetMarginBs': _fmtBs(prof.totalRealNetMarginCents),
        'operatingCostsByCategory': <Map<String, Object?>>[
          for (final entry in costSumByCat.entries)
            <String, Object?>{
              'category': entry.key,
              'label': OperatingCostKind.fromCode(entry.key).label,
              'totalBs': _fmtBs(entry.value.toInt()),
            },
        ],
        'producers': <Map<String, Object?>>[
          for (final row in prof.rows)
            <String, Object?>{
              'name': row.producerName,
              'hectares': '${ScaledDecimal.formatHectares(row.hectareasScale2)} ha',
              'tonnes': '${formatTonnesFromKgScale4(row.liquidKgScale4)} TN',
              'yieldTnHa':
                  '${ScaledDecimal.formatYieldTonnesPerHa(row.yieldTonnesPerHaScale4)} TN/ha',
              'realNetMarginBs': _fmtBs(row.realNetMarginCents),
            },
        ],
      });
    }

    return <String, Object?>{'campaigns': listJson};
  }

  static Object? _deepClone(Object? value) {
    if (value is Map<String, Object?>) {
      return <String, Object?>{
        for (final e in value.entries) e.key: _deepClone(e.value),
      };
    }
    if (value is List) {
      return <Object?>[for (final item in value) _deepClone(item)];
    }
    return value;
  }

  static String _fmtBs(int cents) =>
      'Bs ${ScaledDecimal.format(cents, scale: ScaledDecimal.centsScale)}';

  static String _fmtQty(int qtyScale4) => ScaledDecimal.format(
    qtyScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );

  static String _fmtPlainPrice(int priceScale4) {
    final formatted = ScaledDecimal.format(
      priceScale4,
      scale: ScaledDecimal.priceScale,
      trimTrailingZeros: true,
    );
    final dot = formatted.indexOf('.');
    if (dot == -1) return '$formatted.00';
    return formatted.length - dot - 1 == 1 ? '${formatted}0' : formatted;
  }

  static String _fmtUnitCostBs(int priceScale4) =>
      'Bs ${_fmtPlainPrice(priceScale4)}';
}
