import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../aplicaciones/domain/application_models.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/domain/campana_models.dart';
import '../../compras/domain/purchase_draft.dart';
import '../../inventario/data/inventario_repository.dart';
import '../../inventario/data/pending_shortages_repository.dart';
import '../../ventas/data/ventas_repository.dart';
import '../domain/campaign_close_models.dart';

export '../domain/campaign_close_models.dart';

/// Transactional service that validates closing preconditions, posts manual
/// `AJUSTE_CONTEO` movements, closes the source campaign (`CERRADA`), creates
/// or activates the next campaign (`ACTIVA`), carries over prepaid ending stock
/// (`es_prepagado = 1`) + `SALDO_INICIAL` Kardex entries, links
/// `conteos_fisicos.traspasado_campana_id`, and transfers received
/// `CAMPANA_FUTURA` purchases (`es_prepagado = 0`) in a single Drift
/// transaction.
class CampaignCloseService {
  CampaignCloseService(this._db)
    : _pendingShortages = PendingShortagesRepository(_db);

  final AppDatabase _db;
  final PendingShortagesRepository _pendingShortages;

  /// Loads a transactionally consistent pre-close preview for [campaignId].
  Future<CampaignClosePreview> loadClosePreview(String campaignId) {
    final normalizedCampaignId = _requireNonBlank(
      campaignId,
      fieldName: 'campaignId',
    );

    return _db.transaction(() async {
      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(normalizedCampaignId))).getSingleOrNull();
      if (campaign == null) {
        throw CampaignCloseValidationException(
          'Campaign not found: $normalizedCampaignId',
        );
      }

      final openPendingShortages = await _pendingShortages
          .watchOpenItems(normalizedCampaignId)
          .first;

      final productSnapshots = await _loadProductSnapshots(
        normalizedCampaignId,
      );

      final futureItems = await _loadFutureCampaignItems(normalizedCampaignId);
      final futureReceived = <FutureCampaignTransferItem>[];
      final futurePendingPickup = <FutureCampaignTransferItem>[];
      for (final entry in futureItems) {
        if (entry.alreadyHasStockLot) {
          continue;
        }
        if (entry.item.deliveryState == PurchaseDeliveryStates.recibido) {
          futureReceived.add(entry.item);
        } else if (entry.item.deliveryState ==
            PurchaseDeliveryStates.porRecoger) {
          futurePendingPickup.add(entry.item);
        }
      }

      final allCampaigns =
          await (_db.select(_db.campanas)..orderBy([
                (t) => OrderingTerm.desc(t.fechaInicio),
                (t) => OrderingTerm.asc(t.nombre),
                (t) => OrderingTerm.asc(t.id),
              ]))
              .get();
      final candidateNext =
          allCampaigns
              .where(
                (c) =>
                    c.id != normalizedCampaignId &&
                    c.estado != CampanaEstados.cerrada,
              )
              .toList(growable: true)
            ..sort((a, b) {
              int priority(String estado) {
                switch (estado) {
                  case CampanaEstados.planificada:
                    return 0;
                  case CampanaEstados.activa:
                    return 1;
                  default:
                    return 2;
                }
              }

              final prioCmp = priority(a.estado).compareTo(priority(b.estado));
              if (prioCmp != 0) {
                return prioCmp;
              }
              final dateCmp = b.fechaInicio.compareTo(a.fechaInicio);
              if (dateCmp != 0) {
                return dateCmp;
              }
              return a.nombre.toLowerCase().compareTo(b.nombre.toLowerCase());
            });

      final producers =
          await (_db.select(_db.productores)..orderBy([
                (t) => OrderingTerm.desc(t.activo),
                (t) => OrderingTerm.asc(t.nombre),
                (t) => OrderingTerm.asc(t.id),
              ]))
              .get();

      final ledger = await CashLedgerRepository(_db).getSnapshot(campaign.id);
      final partnerBalances = await _openPartnerBalances(campaign.id);
      return CampaignClosePreview(
        campaign: campaign,
        openPendingShortages: List<OpenPendingItem>.unmodifiable(
          openPendingShortages,
        ),
        products: productSnapshots,
        futureCampaignReceivedItems:
            List<FutureCampaignTransferItem>.unmodifiable(futureReceived),
        futureCampaignPendingPickupItems:
            List<FutureCampaignTransferItem>.unmodifiable(futurePendingPickup),
        candidateNextCampaigns: List<Campana>.unmodifiable(candidateNext),
        producers: List<Productor>.unmodifiable(producers),
        closingCashBalanceCents: ledger.closingCents,
        openPartnerBalances: partnerBalances,
      );
    });
  }

  /// Atomically closes `request.closingCampaignId` and carries over all
  /// validated balances and `CAMPANA_FUTURA` received purchases into the
  /// target campaign.
  Future<CampaignCloseResult> closeCampaignAndCarryOver(
    CampaignCloseRequest request, {
    bool carryOverCashBalance = false,
    bool carryOverPartnerBalances = false,
  }) {
    final carryCash = carryOverCashBalance || request.carryOverCashBalance;
    final carryPartners =
        carryOverPartnerBalances || request.carryOverPartnerBalances;
    final closingCampaignId = _requireNonBlank(
      request.closingCampaignId,
      fieldName: 'closingCampaignId',
    );
    final closeDate = _normalizeIsoDate(
      request.closeDate,
      fieldName: 'closeDate',
    );

    final resolutionByProductId = <String, ProductDeviationResolution>{};
    for (final resolution in request.deviationResolutions) {
      final productId = _requireNonBlank(
        resolution.productId,
        fieldName: 'productId',
      );
      if (resolutionByProductId.containsKey(productId)) {
        throw CampaignCloseValidationException(
          'Duplicate deviation resolution for product $productId.',
        );
      }
      resolutionByProductId[productId] = resolution;
    }

    return _db.transaction(() async {
      final closingCampaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(closingCampaignId))).getSingleOrNull();
      if (closingCampaign == null) {
        throw CampaignCloseValidationException(
          'Campaign not found: $closingCampaignId',
        );
      }
      if (closingCampaign.estado == CampanaEstados.cerrada) {
        throw CampaignCloseValidationException(
          'La campaña "${closingCampaign.nombre}" ya está cerrada.',
        );
      }
      if (closingCampaign.estado != CampanaEstados.activa) {
        throw CampaignCloseValidationException(
          'Solo se pueden cerrar campañas activas (estado actual: '
          '${closingCampaign.estado}).',
        );
      }
      if (closeDate.compareTo(closingCampaign.fechaInicio) < 0) {
        throw CampaignCloseValidationException(
          'La fecha de cierre ($closeDate) no puede ser anterior al inicio '
          'de la campaña (${closingCampaign.fechaInicio}).',
        );
      }

      final ledger = CashLedgerRepository(_db);
      final closingCash = carryCash
          ? await ledger.getSnapshot(closingCampaignId)
          : null;
      final cashToCarry = closingCash?.closingCents ?? 0;
      if (cashToCarry < 0) {
        throw const CampaignCloseValidationException(
          'No se puede arrastrar un saldo de caja negativo.',
        );
      }
      if (closingCash != null &&
          closingCash.entries.any(
            (entry) => entry.date.compareTo(closeDate) > 0,
          )) {
        throw const CampaignCloseValidationException(
          'Hay movimientos de caja posteriores a la fecha de cierre.',
        );
      }
      final openPartners = carryPartners
          ? await _openPartnerBalances(closingCampaignId)
          : const <OpenPartnerBalance>[];

      final pendingShortages = await _pendingShortages.pendingByProduct(
        closingCampaignId,
      );
      if (pendingShortages.isNotEmpty) {
        throw CampaignCloseValidationException(
          'Existen ${pendingShortages.length} producto(s) con consumo '
          'PENDIENTE_FACTURA sin liquidar. Liquida los faltantes antes de cerrar.',
        );
      }

      final products = await _loadProductSnapshots(closingCampaignId);
      final productIds = products.map((p) => p.productId).toSet();
      for (final resProductId in resolutionByProductId.keys) {
        if (!productIds.contains(resProductId)) {
          throw CampaignCloseValidationException(
            'Deviation resolution references unknown or out-of-campaign '
            'product $resProductId.',
          );
        }
      }

      final allProducers = await _db.select(_db.productores).get();
      final producerIds = allProducers.map((p) => p.id).toSet();

      final validatedShortageByProduct =
          <String, Map<String, LotShortageDeduction>>{};
      final validatedSurplusByProduct = <String, List<SurplusLotAllocation>>{};

      for (final product in products) {
        final latestCount = product.latestCount;
        if (latestCount == null) {
          throw CampaignCloseValidationException(
            'El producto "${product.productName}" no tiene conteo físico '
            'validado (si el depósito está vacío, registra explícitamente 0).',
          );
        }
        if (product.isStaleCount) {
          throw CampaignCloseValidationException(
            'El conteo físico de "${product.productName}" está desactualizado '
            'respecto al stock teórico actual; registra un nuevo conteo.',
          );
        }
        if (product.isAlreadyTransferred) {
          throw CampaignCloseValidationException(
            'El conteo de "${product.productName}" ya fue traspasado a otra '
            'campaña (${latestCount.traspasadoCampanaId}).',
          );
        }

        final deviation = product.deviationQuantity ?? 0;
        final resolution = resolutionByProductId[product.productId];

        if (deviation == 0) {
          if (resolution != null &&
              (resolution.shortageDeductions.isNotEmpty ||
                  resolution.surplusAllocations.isNotEmpty)) {
            throw CampaignCloseValidationException(
              'El producto "${product.productName}" no tiene desvío y no '
              'admite asignaciones manuales.',
            );
          }
          continue;
        }

        if (deviation < 0) {
          final shortageQty = -deviation;
          if (resolution == null ||
              resolution.shortageDeductions.isEmpty ||
              resolution.surplusAllocations.isNotEmpty) {
            throw CampaignCloseValidationException(
              'Falta asignación manual de merma por lote/propietario para '
              '"${product.productName}".',
            );
          }

          final lotById = <String, CloseStockLotInfo>{
            for (final lot in product.openLots) lot.lotId: lot,
          };
          final deductionsByLot = <String, LotShortageDeduction>{};
          var allocatedTotal = 0;

          for (final deduction in resolution.shortageDeductions) {
            final lotId = _requireNonBlank(deduction.lotId, fieldName: 'lotId');
            if (deductionsByLot.containsKey(lotId)) {
              throw CampaignCloseValidationException(
                'Lote duplicado ($lotId) en la merma de "${product.productName}".',
              );
            }
            final lot = lotById[lotId];
            if (lot == null) {
              throw CampaignCloseValidationException(
                'El lote $lotId no pertenece a "${product.productName}" en la '
                'campaña que se cierra.',
              );
            }
            if (deduction.quantityScale4 <= 0 ||
                deduction.quantityScale4 > lot.availableQuantity) {
              throw CampaignCloseValidationException(
                'Cantidad inválida (${deduction.quantityScale4}) al descontar '
                'del lote ${lot.originLabel} de "${product.productName}" '
                '(disponible: ${lot.availableQuantity}).',
              );
            }
            deductionsByLot[lotId] = deduction;
            allocatedTotal = ScaledDecimal.safeAdd(
              allocatedTotal,
              deduction.quantityScale4,
              minValue: 0,
              maxValue: ScaledDecimal.maxQuantityScale4,
            );
          }

          if (allocatedTotal != shortageQty) {
            throw CampaignCloseValidationException(
              'La merma asignada ($allocatedTotal) no coincide con el desvío '
              'de "${product.productName}" ($shortageQty).',
            );
          }
          validatedShortageByProduct[product.productId] = deductionsByLot;
        } else {
          final surplusQty = deviation;
          if (resolution == null ||
              resolution.surplusAllocations.isEmpty ||
              resolution.shortageDeductions.isNotEmpty) {
            throw CampaignCloseValidationException(
              'Falta asignación y valoración manual del excedente para '
              '"${product.productName}".',
            );
          }

          final normalizedAllocations = <SurplusLotAllocation>[];
          var allocatedTotal = 0;
          for (final allocation in resolution.surplusAllocations) {
            if (allocation.quantityScale4 <= 0 ||
                allocation.quantityScale4 > ScaledDecimal.maxQuantityScale4) {
              throw CampaignCloseValidationException(
                'La cantidad del excedente de "${product.productName}" debe '
                'ser mayor a 0.',
              );
            }
            if (allocation.unitCostScale4 < 0 ||
                allocation.unitCostScale4 > ScaledDecimal.maxPriceScale4) {
              throw CampaignCloseValidationException(
                'El costo unitario de referencia del excedente de '
                '"${product.productName}" debe ser >= 0.',
              );
            }
            final ownerId = _normalizeOptional(allocation.ownerProducerId);
            if (ownerId != null && !producerIds.contains(ownerId)) {
              throw CampaignCloseValidationException(
                'Productor propietario no encontrado para excedente: $ownerId',
              );
            }
            allocatedTotal = ScaledDecimal.safeAdd(
              allocatedTotal,
              allocation.quantityScale4,
              minValue: 0,
              maxValue: ScaledDecimal.maxQuantityScale4,
            );
            normalizedAllocations.add(
              SurplusLotAllocation(
                ownerProducerId: ownerId,
                quantityScale4: allocation.quantityScale4,
                unitCostScale4: allocation.unitCostScale4,
                notes: _normalizeOptional(allocation.notes),
              ),
            );
          }

          if (allocatedTotal != surplusQty) {
            throw CampaignCloseValidationException(
              'El excedente asignado ($allocatedTotal) no coincide con el '
              'desvío de "${product.productName}" ($surplusQty).',
            );
          }
          validatedSurplusByProduct[product.productId] = normalizedAllocations;
        }
      }

      // Resolve or create the next campaign (`ACTIVA`) inside the transaction.
      final adjustmentMicros = AppDatabase.nowMicros();
      final carryoverMicros = adjustmentMicros + 1;

      final String nextCampaignId;
      final String nextCampaignName;
      final String nextCampaignStart;
      switch (request.nextCampaign) {
        case CreateNextCampaign(
          :final nombre,
          :final fechaInicio,
          :final fechaFin,
        ):
          final cleanName = _requireNonBlank(
            nombre,
            fieldName: 'nombre',
            maxLength: 120,
          );
          final cleanStart = _normalizeIsoDate(
            fechaInicio,
            fieldName: 'fechaInicio',
          );
          final cleanEnd = _normalizeOptional(fechaFin) != null
              ? _normalizeIsoDate(fechaFin!, fieldName: 'fechaFin')
              : null;
          if (cleanEnd != null && cleanEnd.compareTo(cleanStart) < 0) {
            throw CampaignCloseValidationException(
              'La fecha de fin de la nueva campaña ($cleanEnd) no puede ser '
              'anterior al inicio ($cleanStart).',
            );
          }
          final existingByName = await (_db.select(
            _db.campanas,
          )..where((t) => t.nombre.equals(cleanName))).getSingleOrNull();
          if (existingByName != null) {
            throw CampaignCloseValidationException(
              'Ya existe una campaña con el nombre "$cleanName".',
            );
          }

          nextCampaignId = AppDatabase.newId();
          nextCampaignName = cleanName;
          nextCampaignStart = cleanStart;
          await _db
              .into(_db.campanas)
              .insert(
                CampanasCompanion.insert(
                  id: nextCampaignId,
                  syncStatus: const Value('PENDING'),
                  nombre: cleanName,
                  estado: const Value(CampanaEstados.activa),
                  fechaInicio: cleanStart,
                  fechaFin: Value(cleanEnd),
                  createdAt: Value(carryoverMicros),
                  updatedAt: Value(carryoverMicros),
                ),
              );
        case UseExistingNextCampaign(:final campaignId):
          final targetId = _requireNonBlank(
            campaignId,
            fieldName: 'nextCampaign.campaignId',
          );
          if (targetId == closingCampaignId) {
            throw CampaignCloseValidationException(
              'La campaña destino no puede ser la misma campaña que se cierra.',
            );
          }
          final existingNext = await (_db.select(
            _db.campanas,
          )..where((t) => t.id.equals(targetId))).getSingleOrNull();
          if (existingNext == null) {
            throw CampaignCloseValidationException(
              'Campaña destino no encontrada: $targetId',
            );
          }
          if (existingNext.estado == CampanaEstados.cerrada) {
            throw CampaignCloseValidationException(
              'La campaña destino "${existingNext.nombre}" ya está cerrada.',
            );
          }
          if (existingNext.estado == CampanaEstados.planificada) {
            await (_db.update(
              _db.campanas,
            )..where((t) => t.id.equals(targetId))).write(
              CampanasCompanion(
                estado: const Value(CampanaEstados.activa),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(carryoverMicros),
              ),
            );
          }
          nextCampaignId = existingNext.id;
          nextCampaignName = existingNext.nombre;
          nextCampaignStart = existingNext.fechaInicio;
      }

      // 1) Post AJUSTE_CONTEO Kardex rows in closing campaign BEFORE creating
      //    carried-over lots in nextCampaignId.
      //    We keep closing `lotes_stock.cantidad_disponible` intact so
      //    `v_cuadre_fisico_campana` historical totals and closed-count
      //    comparisons remain consistent.
      var adjustmentMovementCount = 0;
      for (final product in products) {
        final countId = product.latestCount!.id;
        final shortageMap = validatedShortageByProduct[product.productId];
        if (shortageMap != null) {
          for (final lot in product.openLots) {
            final deduction = shortageMap[lot.lotId];
            if (deduction == null) {
              continue;
            }
            final reason = _normalizeOptional(deduction.notes);
            final obs = reason == null
                ? 'AJUSTE_CONTEO: merma al cierre de campaña'
                : 'AJUSTE_CONTEO: merma al cierre ($reason)';
            await _db
                .into(_db.movimientosKardex)
                .insert(
                  MovimientosKardexCompanion.insert(
                    id: AppDatabase.newId(),
                    syncStatus: const Value('PENDING'),
                    updatedAt: Value(adjustmentMicros),
                    campanaId: closingCampaignId,
                    productoId: product.productId,
                    loteStockId: Value(lot.lotId),
                    tipo: KardexMovementTypes.ajusteConteo,
                    cantidadSigned: -deduction.quantityScale4,
                    costoUnitBs: Value(lot.unitCostScale4),
                    referenciaTabla: const Value('conteos_fisicos'),
                    referenciaId: Value(countId),
                    fechaMovimiento: Value(adjustmentMicros),
                    observaciones: Value(obs),
                  ),
                );
            adjustmentMovementCount++;
          }
        }

        final surplusList = validatedSurplusByProduct[product.productId];
        if (surplusList != null) {
          for (final alloc in surplusList) {
            final obs = alloc.notes == null
                ? 'AJUSTE_CONTEO: excedente al cierre de campaña'
                : 'AJUSTE_CONTEO: excedente al cierre (${alloc.notes})';
            await _db
                .into(_db.movimientosKardex)
                .insert(
                  MovimientosKardexCompanion.insert(
                    id: AppDatabase.newId(),
                    syncStatus: const Value('PENDING'),
                    updatedAt: Value(adjustmentMicros),
                    campanaId: closingCampaignId,
                    productoId: product.productId,
                    loteStockId: const Value(null),
                    tipo: KardexMovementTypes.ajusteConteo,
                    cantidadSigned: alloc.quantityScale4,
                    costoUnitBs: Value(alloc.unitCostScale4),
                    referenciaTabla: const Value('conteos_fisicos'),
                    referenciaId: Value(countId),
                    fechaMovimiento: Value(adjustmentMicros),
                    observaciones: Value(obs),
                  ),
                );
            adjustmentMovementCount++;
          }
        }
      }

      // 2) Carry over adjusted/matched prepaid ending stock into nextCampaignId.
      var carriedOverPrepaidLotCount = 0;
      var carriedOverPrepaidValueCents = 0;

      for (final product in products) {
        final shortageMap = validatedShortageByProduct[product.productId];
        for (final lot in product.openLots) {
          final deducted = shortageMap?[lot.lotId]?.quantityScale4 ?? 0;
          final remaining = ScaledDecimal.safeSubtract(
            lot.availableQuantity,
            deducted,
            minValue: 0,
            maxValue: lot.availableQuantity,
          );
          if (remaining <= 0) {
            continue;
          }

          final newLotId = AppDatabase.newId();
          final carryNotes =
              'SALDO_INICIAL: arrastre desde ${closingCampaign.nombre} (${lot.originLabel})';
          await _db
              .into(_db.lotesStock)
              .insert(
                LotesStockCompanion.insert(
                  id: newLotId,
                  syncStatus: const Value('PENDING'),
                  campanaId: nextCampaignId,
                  productoId: product.productId,
                  notaCompraItemId: const Value(null),
                  esPrepagado: const Value(1),
                  propietarioProductorId: Value(lot.ownerProducerId),
                  cantidadInicial: remaining,
                  cantidadDisponible: remaining,
                  costoUnitBs: lot.unitCostScale4,
                  fechaIngreso: lot.entryDate,
                  observaciones: Value(carryNotes),
                  createdAt: Value(carryoverMicros),
                  updatedAt: Value(carryoverMicros),
                ),
              );

          await _db
              .into(_db.movimientosKardex)
              .insert(
                MovimientosKardexCompanion.insert(
                  id: AppDatabase.newId(),
                  syncStatus: const Value('PENDING'),
                  updatedAt: Value(carryoverMicros),
                  campanaId: nextCampaignId,
                  productoId: product.productId,
                  loteStockId: Value(newLotId),
                  tipo: KardexMovementTypes.saldoInicial,
                  cantidadSigned: remaining,
                  costoUnitBs: Value(lot.unitCostScale4),
                  referenciaTabla: const Value('lotes_stock'),
                  referenciaId: Value(newLotId),
                  fechaMovimiento: Value(carryoverMicros),
                  observaciones: Value(carryNotes),
                ),
              );

          carriedOverPrepaidLotCount++;
          final lotCents = ScaledDecimal.centsFromQuantityAndUnitCost(
            quantityScale4: remaining,
            unitCostScale4: lot.unitCostScale4,
          );
          carriedOverPrepaidValueCents = ScaledDecimal.safeAdd(
            carriedOverPrepaidValueCents,
            lotCents,
            minValue: 0,
            maxValue: ScaledDecimal.maxCentsScale2,
          );
        }

        final surplusList = validatedSurplusByProduct[product.productId];
        if (surplusList != null) {
          for (final alloc in surplusList) {
            final newLotId = AppDatabase.newId();
            final obs = alloc.notes == null
                ? 'SALDO_INICIAL: excedente al cierre de ${closingCampaign.nombre}'
                : 'SALDO_INICIAL: excedente de ${closingCampaign.nombre} (${alloc.notes})';
            await _db
                .into(_db.lotesStock)
                .insert(
                  LotesStockCompanion.insert(
                    id: newLotId,
                    syncStatus: const Value('PENDING'),
                    campanaId: nextCampaignId,
                    productoId: product.productId,
                    notaCompraItemId: const Value(null),
                    esPrepagado: const Value(1),
                    propietarioProductorId: Value(alloc.ownerProducerId),
                    cantidadInicial: alloc.quantityScale4,
                    cantidadDisponible: alloc.quantityScale4,
                    costoUnitBs: alloc.unitCostScale4,
                    fechaIngreso: closeDate,
                    observaciones: Value(obs),
                    createdAt: Value(carryoverMicros),
                    updatedAt: Value(carryoverMicros),
                  ),
                );

            await _db
                .into(_db.movimientosKardex)
                .insert(
                  MovimientosKardexCompanion.insert(
                    id: AppDatabase.newId(),
                    syncStatus: const Value('PENDING'),
                    updatedAt: Value(carryoverMicros),
                    campanaId: nextCampaignId,
                    productoId: product.productId,
                    loteStockId: Value(newLotId),
                    tipo: KardexMovementTypes.saldoInicial,
                    cantidadSigned: alloc.quantityScale4,
                    costoUnitBs: Value(alloc.unitCostScale4),
                    referenciaTabla: const Value('lotes_stock'),
                    referenciaId: Value(newLotId),
                    fechaMovimiento: Value(carryoverMicros),
                    observaciones: Value(obs),
                  ),
                );

            carriedOverPrepaidLotCount++;
            final surplusCents = ScaledDecimal.centsFromQuantityAndUnitCost(
              quantityScale4: alloc.quantityScale4,
              unitCostScale4: alloc.unitCostScale4,
            );
            carriedOverPrepaidValueCents = ScaledDecimal.safeAdd(
              carriedOverPrepaidValueCents,
              surplusCents,
              minValue: 0,
              maxValue: ScaledDecimal.maxCentsScale2,
            );
          }
        }
      }

      // 3) Transfer received CAMPANA_FUTURA items into active non-prepaid stock
      //    (`es_prepagado = 0`) of nextCampaignId with COMPRA Kardex rows.
      final futureEntries = await _loadFutureCampaignItems(closingCampaignId);
      var transferredFutureLotCount = 0;
      var transferredFutureValueCents = 0;

      for (final entry in futureEntries) {
        final item = entry.item;
        if (item.deliveryState != PurchaseDeliveryStates.recibido) {
          continue;
        }
        if (item.destinationCampaignId != null &&
            item.destinationCampaignId != nextCampaignId) {
          continue;
        }
        if (entry.alreadyHasStockLot) {
          throw CampaignCloseValidationException(
            'El ítem de campaña futura ${item.itemId} ya tiene un lote de '
            'stock asociado.',
          );
        }

        final newLotId = AppDatabase.newId();
        final transferNotes =
            'TRASPASO_CAMPANA_FUTURA: Nota ${item.noteNumber} (${closingCampaign.nombre})';
        await _db
            .into(_db.lotesStock)
            .insert(
              LotesStockCompanion.insert(
                id: newLotId,
                syncStatus: const Value('PENDING'),
                campanaId: nextCampaignId,
                productoId: item.productId,
                notaCompraItemId: Value(item.itemId),
                esPrepagado: const Value(0),
                propietarioProductorId: const Value(null),
                cantidadInicial: item.netQuantityScale4,
                cantidadDisponible: item.netQuantityScale4,
                costoUnitBs: item.unitPriceBsScale4,
                fechaIngreso: item.noteDate,
                observaciones: Value(transferNotes),
                createdAt: Value(carryoverMicros),
                updatedAt: Value(carryoverMicros),
              ),
            );

        await _db
            .into(_db.movimientosKardex)
            .insert(
              MovimientosKardexCompanion.insert(
                id: AppDatabase.newId(),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(carryoverMicros),
                campanaId: nextCampaignId,
                productoId: item.productId,
                loteStockId: Value(newLotId),
                tipo: KardexMovementTypes.compra,
                cantidadSigned: item.netQuantityScale4,
                costoUnitBs: Value(item.unitPriceBsScale4),
                referenciaTabla: const Value('nota_compra_items'),
                referenciaId: Value(item.itemId),
                fechaMovimiento: Value(carryoverMicros),
                observaciones: Value(transferNotes),
              ),
            );

        if (item.destinationCampaignId == null) {
          await (_db.update(
            _db.notaCompraItems,
          )..where((t) => t.id.equals(item.itemId))).write(
            NotaCompraItemsCompanion(
              campanaDestinoId: Value(nextCampaignId),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(carryoverMicros),
            ),
          );
        }

        transferredFutureLotCount++;
        transferredFutureValueCents = ScaledDecimal.safeAdd(
          transferredFutureValueCents,
          item.subtotalCents,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
      }

      // 4) Link latest conteos_fisicos rows to nextCampaignId.
      var linkedCountRowCount = 0;
      for (final product in products) {
        final countId = product.latestCount!.id;
        await (_db.update(
          _db.conteosFisicos,
        )..where((t) => t.id.equals(countId))).write(
          ConteosFisicosCompanion(
            traspasadoCampanaId: Value(nextCampaignId),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(carryoverMicros),
          ),
        );
        linkedCountRowCount++;
      }

      // 5) Lock the closing campaign (`estado = CERRADA`).
      await (_db.update(
        _db.campanas,
      )..where((t) => t.id.equals(closingCampaignId))).write(
        CampanasCompanion(
          estado: const Value(CampanaEstados.cerrada),
          fechaFin: Value(closeDate),
          syncStatus: const Value('PENDING'),
          updatedAt: Value(carryoverMicros),
        ),
      );

      final carryDate = closeDate.compareTo(nextCampaignStart) >= 0
          ? closeDate
          : nextCampaignStart;
      if ((cashToCarry > 0 || openPartners.isNotEmpty) &&
          nextCampaignStart.compareTo(closingCampaign.fechaInicio) <= 0) {
        throw const CampaignCloseValidationException(
          'Para arrastrar saldos, la campaña destino debe iniciar después de la campaña de origen.',
        );
      }
      if (cashToCarry > 0) {
        try {
          await ledger.recordMovement(
            campaignId: nextCampaignId,
            date: carryDate,
            category: CashCategory.carryForward,
            description: 'Arrastre de ${closingCampaign.nombre}',
            grossCents: cashToCarry,
            originCampaignId: closingCampaignId,
          );
        } on StateError catch (error) {
          throw CampaignCloseValidationException(error.message);
        }
      }
      final skippedPartners = <String>[];
      var carriedPartners = 0;
      if (openPartners.isNotEmpty) {
        final members = (await ledger.listPartners(nextCampaignId))
            .map((item) => item.id)
            .toSet();
        for (final partner in openPartners) {
          if (!members.contains(partner.producerId)) {
            skippedPartners.add(partner.producerName);
            continue;
          }
          await _db
              .into(_db.arrastresSaldosSocios)
              .insert(
                ArrastresSaldosSociosCompanion.insert(
                  id: AppDatabase.newId(),
                  campanaOrigenId: closingCampaignId,
                  campanaDestinoId: nextCampaignId,
                  productorId: partner.producerId,
                  fecha: carryDate,
                  saldoBs: partner.netPayableTodayCents,
                  createdAt: carryoverMicros,
                  updatedAt: carryoverMicros,
                ),
              );
          carriedPartners++;
        }
      }

      return CampaignCloseResult(
        closedCampaignId: closingCampaignId,
        nextCampaignId: nextCampaignId,
        nextCampaignName: nextCampaignName,
        closeDate: closeDate,
        adjustmentMovementCount: adjustmentMovementCount,
        carriedOverPrepaidLotCount: carriedOverPrepaidLotCount,
        carriedOverPrepaidValueCents: carriedOverPrepaidValueCents,
        transferredFutureLotCount: transferredFutureLotCount,
        transferredFutureValueCents: transferredFutureValueCents,
        linkedCountRowCount: linkedCountRowCount,
        carriedCashCents: cashToCarry,
        carriedPartnerCount: carriedPartners,
        skippedPartnerNames: List.unmodifiable(skippedPartners),
      );
    });
  }

  Future<List<OpenPartnerBalance>> _openPartnerBalances(
    String campaignId,
  ) async {
    final report = await VentasRepository(_db)
        .getCampaignProfitability(campaignId);
    return List.unmodifiable([
      for (final row in report.rows)
        if (row.netPayableTodayCents != 0)
          (
            producerId: row.producerId,
            producerName: row.producerName,
            netPayableTodayCents: row.netPayableTodayCents,
          ),
    ]);
  }

  Future<List<CloseProductSnapshot>> _loadProductSnapshots(
    String campaignId,
  ) async {
    final cuadreRows = await (_db.select(
      _db.vCuadreFisicoCampana,
    )..where((t) => t.campanaId.equals(campaignId))).get();
    final cuadreByProduct = <String, VCuadreFisicoCampanaData>{
      for (final row in cuadreRows) row.productoId: row,
    };

    final countRows =
        await (_db.select(_db.conteosFisicos)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.fechaConteo),
                (t) => OrderingTerm.desc(t.createdAt),
                (t) => OrderingTerm.desc(t.id),
              ]))
            .get();
    final latestCountByProduct = <String, ConteoFisico>{};
    for (final count in countRows) {
      latestCountByProduct.putIfAbsent(count.productoId, () => count);
    }

    final productIds = <String>{
      ...cuadreByProduct.keys,
      ...latestCountByProduct.keys,
    };
    if (productIds.isEmpty) {
      return const <CloseProductSnapshot>[];
    }

    final productRows = await (_db.select(
      _db.productos,
    )..where((t) => t.id.isIn(productIds.toList(growable: false)))).get();
    final productById = <String, Producto>{
      for (final p in productRows) p.id: p,
    };

    const lotsSql = '''
SELECT
  ls.id AS lot_id,
  ls.producto_id,
  ls.nota_compra_item_id,
  ls.es_prepagado,
  ls.propietario_productor_id,
  ls.cantidad_disponible,
  ls.costo_unit_bs,
  ls.fecha_ingreso,
  ls.observaciones,
  owner.nombre AS owner_name,
  nc.nro_nota AS note_number,
  prov.nombre AS supplier_name
FROM lotes_stock ls
LEFT JOIN productores owner ON owner.id = ls.propietario_productor_id
LEFT JOIN nota_compra_items nci ON nci.id = ls.nota_compra_item_id
LEFT JOIN notas_compra nc ON nc.id = nci.nota_compra_id
LEFT JOIN proveedores prov ON prov.id = nc.proveedor_id
WHERE ls.campana_id = ?
  AND ls.cantidad_disponible > 0
ORDER BY
  CASE
    WHEN ls.es_prepagado = 1 AND ls.propietario_productor_id IS NOT NULL THEN 0
    WHEN ls.es_prepagado = 1 AND ls.propietario_productor_id IS NULL THEN 1
    ELSE 2
  END ASC,
  ls.fecha_ingreso ASC,
  ls.id ASC
''';

    final lotQueryRows = await _db
        .customSelect(lotsSql, variables: [Variable.withString(campaignId)])
        .get();

    final lotsByProduct = <String, List<CloseStockLotInfo>>{};
    for (final row in lotQueryRows) {
      final productId = row.read<String>('producto_id');
      final isPrepaid = row.read<int>('es_prepagado') == 1;
      final ownerId = row.readNullable<String>('propietario_productor_id');
      final ownerName = row.readNullable<String>('owner_name');
      final noteNumber = row.readNullable<String>('note_number');
      final supplierName = row.readNullable<String>('supplier_name');
      final invoiceItemId = row.readNullable<String>('nota_compra_item_id');

      final lotInfo = CloseStockLotInfo(
        lotId: row.read<String>('lot_id'),
        productId: productId,
        isPrepaid: isPrepaid,
        ownerProducerId: ownerId,
        ownerProducerName: ownerName,
        availableQuantity: row.read<int>('cantidad_disponible'),
        unitCostScale4: row.read<int>('costo_unit_bs'),
        entryDate: row.read<String>('fecha_ingreso'),
        originLabel: formatLotOriginLabel(
          noteNumber: noteNumber,
          supplierName: supplierName,
          isPrepaid: isPrepaid,
          ownerProducerName: ownerName,
          ownerProducerId: ownerId,
          hasInvoiceItemLink: invoiceItemId != null,
        ),
        notes: row.readNullable<String>('observaciones'),
      );
      lotsByProduct
          .putIfAbsent(productId, () => <CloseStockLotInfo>[])
          .add(lotInfo);
    }

    final sortedProductIds = productIds.toList(growable: true)
      ..sort((a, b) {
        final nameA = productById[a]?.nombreCanonico.toLowerCase() ?? '';
        final nameB = productById[b]?.nombreCanonico.toLowerCase() ?? '';
        final nameCmp = nameA.compareTo(nameB);
        return nameCmp != 0 ? nameCmp : a.compareTo(b);
      });

    return sortedProductIds
        .map((productId) {
          final cuadre = cuadreByProduct[productId];
          final product = productById[productId];
          return CloseProductSnapshot(
            productId: productId,
            productName: cuadre?.producto ?? product?.nombreCanonico ?? '',
            unit: cuadre?.unidad ?? product?.unidad ?? '',
            liveTheoreticalQuantity: cuadre?.sobranteTeorico ?? 0,
            liveTheoreticalValueCents: cuadre?.valorSobranteTeoricoBs ?? 0,
            latestCount: latestCountByProduct[productId],
            openLots: List<CloseStockLotInfo>.unmodifiable(
              lotsByProduct[productId] ?? const <CloseStockLotInfo>[],
            ),
          );
        })
        .toList(growable: false);
  }

  Future<List<_FutureItemRecord>> _loadFutureCampaignItems(
    String campaignId,
  ) async {
    final query =
        _db.select(_db.notaCompraItems).join([
            innerJoin(
              _db.notasCompra,
              _db.notasCompra.id.equalsExp(_db.notaCompraItems.notaCompraId),
            ),
            innerJoin(
              _db.productos,
              _db.productos.id.equalsExp(_db.notaCompraItems.productoId),
            ),
            innerJoin(
              _db.proveedores,
              _db.proveedores.id.equalsExp(_db.notasCompra.proveedorId),
            ),
          ])
          ..where(
            _db.notasCompra.campanaId.equals(campaignId) &
                _db.notasCompra.anuladoAt.isNull() &
                _db.notaCompraItems.destino.equals(
                  PurchaseDestinations.campanaFutura,
                ),
          )
          ..orderBy([
            OrderingTerm.asc(_db.notasCompra.fecha),
            OrderingTerm.asc(_db.notasCompra.nroNota),
            OrderingTerm.asc(_db.productos.nombreCanonico),
            OrderingTerm.asc(_db.notaCompraItems.id),
          ]);

    final rows = await query.get();
    if (rows.isEmpty) {
      return const <_FutureItemRecord>[];
    }

    final itemIds = rows
        .map((r) => r.readTable(_db.notaCompraItems).id)
        .toList(growable: false);
    final existingLots = await (_db.select(
      _db.lotesStock,
    )..where((t) => t.notaCompraItemId.isIn(itemIds))).get();
    final lotItemIds = existingLots
        .map((lot) => lot.notaCompraItemId)
        .whereType<String>()
        .toSet();

    final result = <_FutureItemRecord>[];
    for (final row in rows) {
      final item = row.readTable(_db.notaCompraItems);
      final note = row.readTable(_db.notasCompra);
      final product = row.readTable(_db.productos);
      final supplier = row.readTable(_db.proveedores);
      final netQty = ScaledDecimal.safeSubtract(
        item.cantidadComprada,
        item.cantidadDevuelta,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      if (netQty <= 0) {
        continue;
      }
      final subtotalCents =
          item.subtotalNetoBs ??
          PurchaseDraft.lineSubtotalCents(
            netQuantity: netQty,
            unitPriceBs: item.precioUnitBs,
          );
      result.add(
        _FutureItemRecord(
          item: FutureCampaignTransferItem(
            itemId: item.id,
            noteId: note.id,
            noteNumber: note.nroNota,
            noteDate: note.fecha,
            supplierName: supplier.nombre,
            productId: product.id,
            productName: product.nombreCanonico,
            unit: product.unidad,
            netQuantityScale4: netQty,
            unitPriceBsScale4: item.precioUnitBs,
            subtotalCents: subtotalCents,
            deliveryState: item.estadoEntrega,
            destinationCampaignId: item.campanaDestinoId,
            notes: item.observaciones,
          ),
          alreadyHasStockLot: lotItemIds.contains(item.id),
        ),
      );
    }
    return result;
  }

  String _normalizeIsoDate(String value, {required String fieldName}) {
    try {
      return normalizeCanonicalIsoDate(value, fieldName: fieldName);
    } on ArgumentError catch (error) {
      throw CampaignCloseValidationException(
        error.message?.toString() ?? 'Invalid date for $fieldName: $value',
      );
    }
  }

  String _requireNonBlank(
    String value, {
    required String fieldName,
    int? maxLength,
  }) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw CampaignCloseValidationException('$fieldName must not be blank.');
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw CampaignCloseValidationException(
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

class _FutureItemRecord {
  const _FutureItemRecord({
    required this.item,
    required this.alreadyHasStockLot,
  });

  final FutureCampaignTransferItem item;
  final bool alreadyHasStockLot;
}
