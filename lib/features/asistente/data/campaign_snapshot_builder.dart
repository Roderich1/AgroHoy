import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../../core/widgets/field_date_chips.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/domain/campana_models.dart';
import '../../costos_operativos/domain/operating_cost_models.dart';
import '../../inventario/data/pending_shortages_repository.dart';
import '../../ocr/data/scan_queue_repository.dart';
import '../../ventas/data/ventas_repository.dart';
import '../domain/campaign_assistant_models.dart';

/// Deterministically aggregates a read-only, bounded base campaign snapshot
/// using strictly one-shot Drift queries (no `.watch().first`) and exact
/// `ScaledDecimal` / `int` / `BigInt` arithmetic (zero `double`).
final class CampaignSnapshotBuilder {
  CampaignSnapshotBuilder(this._db);

  final AppDatabase _db;

  static const int _maxProducers = 100;
  static const int _maxProducts = 100;
  static const int _maxPendingPlotsPerStage = 25;
  static const int _maxPendingNames = 15;
  static const int _maxRecentPurchases = 8;
  static const int _maxRecentCosts = 8;
  static const int _maxOtherCampaigns = 12;

  Future<CampaignSnapshotSummary> build(
    String campaignId, {
    DateTime? now,
  }) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('Campaign not found: $campaignId');
    }

    final generatedAt = FieldDateChips.formatIso(now ?? DateTime.now());
    final cashSnapshot = await CashLedgerRepository(_db).getSnapshot(campaignId);
    final profitability = await VentasRepository(_db).getCampaignProfitability(
      campaignId,
    );
    final openShortages = await PendingShortagesRepository(
      _db,
    ).pendingByProduct(campaignId);

    // Master lookup maps (one-shot).
    final products = await _db.select(_db.productos).get();
    final productById = <String, Producto>{for (final p in products) p.id: p};
    final producers = await _db.select(_db.productores).get();
    final producerById = <String, Productor>{for (final p in producers) p.id: p};
    final suppliers = await _db.select(_db.proveedores).get();
    final supplierById = <String, Proveedor>{for (final s in suppliers) s.id: s};

    // Third-party receivables (full list + total).
    final thirdPartyRows = await _db
        .customSelect(
          '''
          SELECT
            nci.id AS item_id,
            nci.tercero_nombre AS third_party_name,
            nc.nro_nota AS note_number,
            pr.nombre_canonico AS product_name,
            nci.subtotal_neto_bs AS total_cents,
            COALESCE(ab.paid, 0) AS paid_cents,
            MAX(0, nci.subtotal_neto_bs - COALESCE(ab.paid, 0)) AS balance_cents
          FROM nota_compra_items nci
          INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
          INNER JOIN productos pr ON pr.id = nci.producto_id
          LEFT JOIN (
            SELECT nota_compra_item_id, SUM(monto_bs) AS paid
            FROM tercero_abonos
            GROUP BY nota_compra_item_id
          ) ab ON ab.nota_compra_item_id = nci.id
          WHERE nc.campana_id = ?
            AND nc.anulado_at IS NULL
            AND nci.destino = 'TERCERO_POR_COBRAR'
          ORDER BY nc.fecha DESC, nc.nro_nota ASC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();

    var thirdPartyCents = 0;
    final thirdPartiesJson = <Map<String, Object?>>[];
    for (final row in thirdPartyRows) {
      final totalCents = row.read<int>('total_cents');
      final paidCents = row.read<int>('paid_cents');
      final balanceCents = row.read<int>('balance_cents');
      thirdPartyCents = ScaledDecimal.safeAdd(thirdPartyCents, balanceCents);
      thirdPartiesJson.add(<String, Object?>{
        'thirdPartyName': row.read<String>('third_party_name'),
        'noteNumber': row.read<String>('note_number'),
        'productName': row.read<String>('product_name'),
        'totalBs': _fmtBs(totalCents),
        'paidBs': _fmtBs(paidCents),
        'balanceBs': _fmtBs(balanceCents),
      });
    }

    final seedRow = await _db
        .customSelect(
          '''
          SELECT COALESCE(SUM(total_bs), 0) AS seed_cents
          FROM costos_operativos
          WHERE campana_id = ?
            AND categoria = 'VENTA_SEMILLA_TERCERO'
            AND estado_cobro = 'FIADO'
            AND anulado_at IS NULL
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .getSingle();
    final seedCreditCents = seedRow.read<int>('seed_cents');

    var loansBig = BigInt.zero;
    final cashCountByCat = <String, int>{};
    final cashNetByCat = <String, BigInt>{};
    for (final entry in cashSnapshot.entries) {
      if (entry.isVoided) continue;
      final code = entry.category.code;
      cashCountByCat[code] = (cashCountByCat[code] ?? 0) + 1;
      cashNetByCat[code] =
          (cashNetByCat[code] ?? BigInt.zero) + BigInt.from(entry.signedCents);
      if (entry.category == CashCategory.thirdPartyLoan) {
        loansBig += BigInt.from(entry.grossCents);
      } else if (entry.category == CashCategory.loanRepayment) {
        loansBig -= BigInt.from(entry.grossCents - entry.withheldCents);
      }
    }
    if (loansBig < BigInt.zero) loansBig = BigInt.zero;
    final cashLoansCents = loansBig.toInt();

    final cashByCategoryJson = <Map<String, Object?>>[
      for (final code in cashCountByCat.keys)
        <String, Object?>{
          'category': code,
          'label': CashCategory.fromCode(code).label,
          'count': cashCountByCat[code]!,
          'netBs': _fmtBs((cashNetByCat[code] ?? BigInt.zero).toInt()),
        },
    ];

    var compensationsTotalBig = BigInt.zero;
    for (final comp in cashSnapshot.compensations) {
      if (comp.isVoided) continue;
      compensationsTotalBig += BigInt.from(comp.amountCents);
    }

    final carryoversRow = await _db
        .customSelect(
          '''
          SELECT COALESCE(SUM(saldo_bs), 0) AS total_carry
          FROM arrastres_saldos_socios
          WHERE campana_destino_id = ?
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .getSingle();
    final carryoversTotalCents = carryoversRow.read<int>('total_carry');

    final latestVerification = cashSnapshot.verification;
    final latestVerificationJson = latestVerification == null
        ? null
        : <String, Object?>{
            'date': latestVerification.date,
            'observedBs': _fmtBs(latestVerification.observedCents),
            'bookBs': _fmtBs(latestVerification.bookCents),
            'differenceBs': _fmtBs(latestVerification.differenceCents),
            'reference': latestVerification.reference,
          };

    final totalReceivableCents = ScaledDecimal.safeAdd(
      ScaledDecimal.safeAdd(thirdPartyCents, seedCreditCents),
      cashLoansCents,
    );

    // Warehouse layers (full breakdown with exact BigInt weighted average).
    final stockLayers = await (_db.select(
      _db.lotesStock,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final qtyByProduct = <String, int>{};
    final prepaidQtyByProduct = <String, int>{};
    final commonQtyByProduct = <String, int>{};
    final weightedCostSumByProduct = <String, BigInt>{};
    final valueCentsByProduct = <String, int>{};
    var warehouseTotalCents = 0;

    for (final layer in stockLayers) {
      if (layer.cantidadDisponible <= 0) continue;
      final pid = layer.productoId;
      final qty = layer.cantidadDisponible;
      final layerCents = ScaledDecimal.centsFromQuantityAndUnitCost(
        quantityScale4: qty,
        unitCostScale4: layer.costoUnitBs,
      );
      qtyByProduct[pid] = ScaledDecimal.safeAdd(
        qtyByProduct[pid] ?? 0,
        qty,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      if (layer.esPrepagado == 1) {
        prepaidQtyByProduct[pid] = ScaledDecimal.safeAdd(
          prepaidQtyByProduct[pid] ?? 0,
          qty,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      } else {
        commonQtyByProduct[pid] = ScaledDecimal.safeAdd(
          commonQtyByProduct[pid] ?? 0,
          qty,
          maxValue: ScaledDecimal.maxQuantityScale4,
        );
      }
      weightedCostSumByProduct[pid] =
          (weightedCostSumByProduct[pid] ?? BigInt.zero) +
          (BigInt.from(qty) * BigInt.from(layer.costoUnitBs));
      valueCentsByProduct[pid] = ScaledDecimal.safeAdd(
        valueCentsByProduct[pid] ?? 0,
        layerCents,
      );
      warehouseTotalCents = ScaledDecimal.safeAdd(
        warehouseTotalCents,
        layerCents,
      );
    }

    final shortageByProduct = <String, int>{
      for (final s in openShortages) s.productId: s.quantity,
    };
    final allWarehouseIds = <String>{
      ...qtyByProduct.keys,
      ...shortageByProduct.keys,
    };
    final warehouseEntries = allWarehouseIds.toList(growable: false)
      ..sort((a, b) {
        final valCmp = (valueCentsByProduct[b] ?? 0).compareTo(
          valueCentsByProduct[a] ?? 0,
        );
        if (valCmp != 0) return valCmp;
        final nameA = productById[a]?.nombreCanonico.toLowerCase() ?? a;
        final nameB = productById[b]?.nombreCanonico.toLowerCase() ?? b;
        return nameA.compareTo(nameB);
      });

    final warehouseProductsJson = <Map<String, Object?>>[
      for (final productId in warehouseEntries.take(_maxProducts))
        () {
          final qty = qtyByProduct[productId] ?? 0;
          final avgCostScale4 = qty > 0
              ? _weightedAverageScale4(
                  weightedCostSumByProduct[productId] ?? BigInt.zero,
                  qty,
                )
              : 0;
          return <String, Object?>{
            'name': productById[productId]?.nombreCanonico ?? productId,
            'unit': productById[productId]?.unidad ?? '',
            'availableQty': ScaledDecimal.format(
              qty,
              scale: ScaledDecimal.quantityScale,
              trimTrailingZeros: true,
            ),
            'avgUnitCostBs': _fmtUnitCostBs(avgCostScale4),
            'prepaidQty': ScaledDecimal.format(
              prepaidQtyByProduct[productId] ?? 0,
              scale: ScaledDecimal.quantityScale,
              trimTrailingZeros: true,
            ),
            'commonQty': ScaledDecimal.format(
              commonQtyByProduct[productId] ?? 0,
              scale: ScaledDecimal.quantityScale,
              trimTrailingZeros: true,
            ),
            'valueBs': _fmtBs(valueCentsByProduct[productId] ?? 0),
            'pendingInvoiceQty': ScaledDecimal.format(
              shortageByProduct[productId] ?? 0,
              scale: ScaledDecimal.quantityScale,
              trimTrailingZeros: true,
            ),
          };
        }(),
    ];

    // Stages & plots progress.
    final stages =
        await (_db.select(_db.campanaEtapas)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([(t) => OrderingTerm.asc(t.orden)]))
            .get();
    final campaignPlots = await (_db.select(
      _db.campanaLotes,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final applications = await (_db.select(
      _db.aplicaciones,
    )..where((t) => t.campanaId.equals(campaignId))).get();

    final campaignPlotsJson = <Map<String, Object?>>[
      for (final plot in campaignPlots)
        <String, Object?>{
          'plotName': plot.nombreLote,
          'producerName': producerById[plot.productorId]?.nombre ?? '',
          'hectares': '${ScaledDecimal.formatHectares(plot.hectareas)} ha',
        },
    ];

    final appliedPlotIdsByStageKey = <String, Set<String>>{};
    for (final app in applications) {
      final key = '${app.ordenEtapa}:${app.nombreEtapa.trim().toLowerCase()}';
      (appliedPlotIdsByStageKey[key] ??= <String>{}).add(app.campanaLoteId);
      (appliedPlotIdsByStageKey['order:${app.ordenEtapa}'] ??= <String>{}).add(
        app.campanaLoteId,
      );
    }

    final stagesSummary = <CampaignStageProgressSummary>[];
    final stagesJson = <Map<String, Object?>>[];
    for (final stage in stages) {
      final nameKey = '${stage.orden}:${stage.nombre.trim().toLowerCase()}';
      final appliedPlotIds =
          appliedPlotIdsByStageKey[nameKey] ??
          appliedPlotIdsByStageKey['order:${stage.orden}'] ??
          const <String>{};
      final pendingPlotLabels = <String>[];
      for (final plot in campaignPlots) {
        if (!appliedPlotIds.contains(plot.id)) {
          final producerName = producerById[plot.productorId]?.nombre ?? '';
          pendingPlotLabels.add(
            producerName.isEmpty
                ? plot.nombreLote
                : '${plot.nombreLote} ($producerName)',
          );
          if (pendingPlotLabels.length >= _maxPendingPlotsPerStage) break;
        }
      }
      stagesSummary.add(
        CampaignStageProgressSummary(
          order: stage.orden,
          name: stage.nombre,
          appliedCount: appliedPlotIds.length,
          totalPlots: campaignPlots.length,
        ),
      );
      stagesJson.add(<String, Object?>{
        'order': stage.orden,
        'name': stage.nombre,
        'appliedCount': appliedPlotIds.length,
        'totalPlots': campaignPlots.length,
        'pendingPlots': pendingPlotLabels,
      });
    }

    // Pending field notes (full text), pickups, and scans.
    final pendingNotesRows =
        await (_db.select(_db.apuntesCampo)
              ..where(
                (t) =>
                    t.campanaId.equals(campaignId) &
                    t.estado.equals('PENDIENTE'),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.fecha),
                (t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    final pendingFieldNoteItemsJson = <Map<String, Object?>>[
      for (final row in pendingNotesRows)
        <String, Object?>{
          'date': row.fecha,
          'note': row.nota,
          if (row.montoEstimadoBs != null)
            'estimatedBs': _fmtBs(row.montoEstimadoBs!),
        },
    ];

    final pickupRows = await _db
        .customSelect(
          '''
          SELECT pr.nombre_canonico AS name, nci.cantidad_comprada - nci.cantidad_devuelta AS qty, pr.unidad AS unit
          FROM nota_compra_items nci
          INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
          INNER JOIN productos pr ON pr.id = nci.producto_id
          WHERE nc.campana_id = ?
            AND nc.anulado_at IS NULL
            AND nci.estado_entrega = 'POR_RECOGER'
            AND nci.cantidad_comprada > nci.cantidad_devuelta
          ORDER BY nc.fecha DESC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    final reviewScansRows =
        await (_db.select(_db.scanJobs)..where(
              (t) =>
                  t.campaignId.equals(campaignId) &
                  t.state.equals(ScanJobStates.review),
            ))
            .get();

    final pickupProductNames = <String>[
      for (final row in pickupRows.take(_maxPendingNames))
        '${row.read<String>('name')} (${ScaledDecimal.format(row.read<int>('qty'), scale: ScaledDecimal.quantityScale, trimTrailingZeros: true)} ${row.read<String>('unit')})',
    ];
    final shortageProductNames = <String>[
      for (final s in openShortages.take(_maxPendingNames))
        '${productById[s.productId]?.nombreCanonico ?? s.productId} (${ScaledDecimal.format(s.quantity, scale: ScaledDecimal.quantityScale, trimTrailingZeros: true)} ${productById[s.productId]?.unidad ?? ''})',
    ];

    // All non-voided purchase notes for supplier rollup + recent purchases.
    final allActiveNotes =
        await (_db.select(_db.notasCompra)
              ..where(
                (t) => t.campanaId.equals(campaignId) & t.anuladoAt.isNull(),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.fecha),
                (t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    final noteIds = allActiveNotes.map((n) => n.id).toList(growable: false);
    final noteGrossByNoteId = <String, int>{};
    if (noteIds.isNotEmpty) {
      final allNoteItems = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.notaCompraId.isIn(noteIds))).get();
      for (final item in allNoteItems) {
        noteGrossByNoteId[item.notaCompraId] = ScaledDecimal.safeAdd(
          noteGrossByNoteId[item.notaCompraId] ?? 0,
          ScaledDecimal.centsFromQuantityAndUnitCost(
            quantityScale4: item.cantidadComprada,
            unitCostScale4: item.precioUnitBs,
          ),
        );
      }
    }

    final supplierStats = <String, ({int count, int totalCents, int disc})>{};
    final recentPurchasesJson = <Map<String, Object?>>[];
    for (final note in allActiveNotes) {
      final grossCents = noteGrossByNoteId[note.id] ?? 0;
      final calculatedCents = ScaledDecimal.safeSubtract(
        grossCents,
        note.descuentoGlobalBs,
        minValue: 0,
      );
      final hasDisc = (note.totalDeclaradoBs - calculatedCents).abs() > 50;
      final prev = supplierStats[note.proveedorId];
      supplierStats[note.proveedorId] = (
        count: (prev?.count ?? 0) + 1,
        totalCents: ScaledDecimal.safeAdd(prev?.totalCents ?? 0, calculatedCents),
        disc: (prev?.disc ?? 0) + (hasDisc ? 1 : 0),
      );
      if (recentPurchasesJson.length < _maxRecentPurchases) {
        recentPurchasesJson.add(<String, Object?>{
          'date': note.fecha,
          'number': note.nroNota,
          'supplier': supplierById[note.proveedorId]?.nombre ?? '',
          'totalBs': _fmtBs(calculatedCents),
          'hasDiscrepancy': hasDisc,
        });
      }
    }

    final suppliersJson = <Map<String, Object?>>[
      for (final entry in supplierStats.entries)
        <String, Object?>{
          'name': supplierById[entry.key]?.nombre ?? entry.key,
          if (supplierById[entry.key]?.telefono != null &&
              supplierById[entry.key]!.telefono!.trim().isNotEmpty)
            'phone': supplierById[entry.key]!.telefono!.trim(),
          'noteCount': entry.value.count,
          'totalPurchasedBs': _fmtBs(entry.value.totalCents),
          'discrepancyCount': entry.value.disc,
        },
    ]..sort(
      (a, b) => (a['name']! as String).toLowerCase().compareTo(
        (b['name']! as String).toLowerCase(),
      ),
    );

    // Operating costs rollup by category + recent costs.
    final activeCostRows =
        await (_db.select(_db.costosOperativos)
              ..where(
                (t) => t.campanaId.equals(campaignId) & t.anuladoAt.isNull(),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.fecha),
                (t) => OrderingTerm.desc(t.createdAt),
              ]))
            .get();
    final costCountByCat = <String, int>{};
    final costSumByCat = <String, BigInt>{};
    final recentCostsJson = <Map<String, Object?>>[];
    for (final row in activeCostRows) {
      costCountByCat[row.categoria] = (costCountByCat[row.categoria] ?? 0) + 1;
      costSumByCat[row.categoria] =
          (costSumByCat[row.categoria] ?? BigInt.zero) +
          BigInt.from(row.totalBs);
      if (recentCostsJson.length < _maxRecentCosts) {
        recentCostsJson.add(<String, Object?>{
          'date': row.fecha,
          'category': OperatingCostKind.fromCode(row.categoria).label,
          'detail': row.detalle,
          'netBs': _fmtBs(row.totalBs),
        });
      }
    }
    final operatingCostsByCategoryJson = <Map<String, Object?>>[
      for (final code in costCountByCat.keys)
        () {
          final kind = OperatingCostKind.fromCode(code);
          return <String, Object?>{
            'category': code,
            'label': kind.label,
            'count': costCountByCat[code]!,
            'totalBs': _fmtBs((costSumByCat[code] ?? BigInt.zero).toInt()),
            'isRevenue': kind.isRevenue,
          };
        }(),
    ];

    // Summary of other campaigns (up to 12 most recent).
    final otherCampaigns =
        await (_db.select(_db.campanas)
              ..where((t) => t.id.equals(campaignId).not())
              ..orderBy([
                (t) => OrderingTerm.desc(t.fechaInicio),
                (t) => OrderingTerm.desc(t.createdAt),
              ])
              ..limit(_maxOtherCampaigns))
            .get();
    final ventasRepo = VentasRepository(_db);
    final otherCampaignsJson = <Map<String, Object?>>[];
    for (final other in otherCampaigns) {
      final otherProf = await ventasRepo.getCampaignProfitability(other.id);
      otherCampaignsJson.add(<String, Object?>{
        'name': other.nombre,
        'status': CampanaEstados.label(other.estado),
        'startDate': other.fechaInicio,
        if (other.fechaFin != null) 'endDate': other.fechaFin,
        'totalHectares':
            '${ScaledDecimal.formatHectares(otherProf.totalHectareasScale2)} ha',
        'totalTonnes': '${otherProf.formatTotalTonnes()} TN',
        'averageYieldTnHa':
            '${ScaledDecimal.formatYieldTonnesPerHa(otherProf.campaignAverageYieldScale4)} TN/ha',
        'realNetMarginBs': _fmtBs(otherProf.totalRealNetMarginCents),
      });
    }

    final totalHaText =
        '${ScaledDecimal.formatHectares(profitability.totalHectareasScale2)} ha';
    final cashBalanceText = _fmtBs(cashSnapshot.closingCents);
    final totalReceivableText = _fmtBs(totalReceivableCents);
    final warehouseValueText = _fmtBs(warehouseTotalCents);

    final producersJson = <Map<String, Object?>>[
      for (final row in profitability.rows.take(_maxProducers))
        <String, Object?>{
          'name': row.producerName,
          'hectares': '${ScaledDecimal.formatHectares(row.hectareasScale2)} ha',
          'tonnes': '${formatTonnesFromKgScale4(row.liquidKgScale4)} TN',
          'yieldTnHa':
              '${ScaledDecimal.formatYieldTonnesPerHa(row.yieldTonnesPerHaScale4)} TN/ha',
          'grossRevenueBs': _fmtBs(row.grossRevenueCents),
          'inputsNetBs': _fmtBs(row.totalInputsNetCents),
          'operatingCostsBs': _fmtBs(row.operatingCostCents),
          'realNetMarginBs': _fmtBs(row.realNetMarginCents),
          'partnerNetBs': _fmtBs(row.partnerAccountNetCents),
          'yieldAlert': switch (row.yieldAnomalyStatus) {
            YieldAnomalyStatus.anomalouslyLow => 'Bajo el promedio',
            YieldAnomalyStatus.anomalouslyHigh => 'Sobre el promedio',
            YieldAnomalyStatus.noHarvest => 'Sin cosecha',
            YieldAnomalyStatus.normal => 'Normal',
          },
        },
    ];

    final payload = <String, Object?>{
      'campaign': <String, Object?>{
        'name': campaign.nombre,
        'status': CampanaEstados.label(campaign.estado),
        'startDate': campaign.fechaInicio,
        'generatedAt': generatedAt,
        'totalHectares': totalHaText,
        'plots': campaignPlotsJson,
      },
      'cash': <String, Object?>{
        'availableBs': cashBalanceText,
        'incomeBs': _fmtBs(cashSnapshot.incomeCents),
        'expenseBs': _fmtBs(cashSnapshot.expenseCents),
        'receivableTotalBs': totalReceivableText,
        'receivableBreakdown': <String, Object?>{
          'thirdPartyInputsBs': _fmtBs(thirdPartyCents),
          'seedCreditBs': _fmtBs(seedCreditCents),
          'cashLoansBs': _fmtBs(cashLoansCents),
        },
        'byCategory': cashByCategoryJson,
        'latestVerification': latestVerificationJson,
        'compensationsTotalBs': _fmtBs(compensationsTotalBig.toInt()),
        'carryoversTotalBs': _fmtBs(carryoversTotalCents),
      },
      'profitability': <String, Object?>{
        'totalTonnes': '${profitability.formatTotalTonnes()} TN',
        'averageYieldTnHa':
            '${ScaledDecimal.formatYieldTonnesPerHa(profitability.campaignAverageYieldScale4)} TN/ha',
        'grossRevenueBs': _fmtBs(profitability.totalGrossRevenueCents),
        'foliarNetBs': _fmtBs(profitability.totalFoliarNetCents),
        'inoculantGrossBs': _fmtBs(profitability.totalInoculantGrossCents),
        'operatingCostsBs': _fmtBs(profitability.totalOperatingCostCents),
        'realNetMarginBs': _fmtBs(profitability.totalRealNetMarginCents),
        'producers': producersJson,
      },
      'warehouse': <String, Object?>{
        'totalValueBs': warehouseValueText,
        'productsWithStockCount': qtyByProduct.length,
        'products': warehouseProductsJson,
      },
      'stages': stagesJson,
      'pending': <String, Object?>{
        'fieldNotes': pendingNotesRows.length,
        'pickupItems': pickupRows.length,
        'scansReady': reviewScansRows.length,
        'pendingInvoiceProducts': openShortages.length,
        'pickupProductNames': pickupProductNames,
        'pendingInvoiceProductNames': shortageProductNames,
        'fieldNoteItems': pendingFieldNoteItemsJson,
      },
      'suppliers': suppliersJson,
      'thirdParties': thirdPartiesJson,
      'fieldNotes': pendingFieldNoteItemsJson,
      'operatingCostsByCategory': operatingCostsByCategoryJson,
      'otherCampaignsSummary': otherCampaignsJson,
      'recentActivity': <String, Object?>{
        'purchases': recentPurchasesJson,
        'operatingCosts': recentCostsJson,
      },
      'loadedScopes': const <String>[],
      'availableScopes': AssistantDetailScopes.all,
    };

    return CampaignSnapshotSummary(
      campaignName: campaign.nombre,
      campaignStatus: CampanaEstados.label(campaign.estado),
      generatedAt: generatedAt,
      totalHectaresText: totalHaText,
      cashBalanceText: cashBalanceText,
      totalReceivableText: totalReceivableText,
      warehouseValueText: warehouseValueText,
      warehouseProductCount: qtyByProduct.length,
      pendingNotesCount: pendingNotesRows.length,
      pendingPickupCount: pickupRows.length,
      pendingScansCount: reviewScansRows.length,
      pendingShortageCount: openShortages.length,
      stagesSummary: List<CampaignStageProgressSummary>.unmodifiable(
        stagesSummary,
      ),
      payload: payload,
      otherCampaignsCount: otherCampaigns.length,
    );
  }

  static int _weightedAverageScale4(BigInt weightedSumScale8, int totalQtyScale4) {
    final divisor = BigInt.from(totalQtyScale4);
    final half = divisor ~/ BigInt.two;
    final rounded = (weightedSumScale8 + half) ~/ divisor;
    return rounded.toInt();
  }

  static String _fmtBs(int cents) =>
      'Bs ${ScaledDecimal.format(cents, scale: ScaledDecimal.centsScale)}';

  static String _fmtUnitCostBs(int priceScale4) {
    final formatted = ScaledDecimal.format(
      priceScale4,
      scale: ScaledDecimal.priceScale,
      trimTrailingZeros: true,
    );
    final dot = formatted.indexOf('.');
    if (dot == -1) return 'Bs $formatted.00';
    final decimals = formatted.length - dot - 1;
    return decimals == 1 ? 'Bs ${formatted}0' : 'Bs $formatted';
  }
}
