import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/operating_cost_allocation.dart';
import '../domain/operating_cost_models.dart';

/// Local accrual ledger with an optional, atomic cash posting. It does not change stock.
final class OperatingCostsRepository {
  OperatingCostsRepository(this._db);

  final AppDatabase _db;

  Future<String> save(
    OperatingCostDraft draft, {
    bool registerInCashLedger = false,
  }) async {
    final campaignId = _text(
      draft.campaignId,
      maxLength: 120,
      label: 'campaña',
    );
    final detail = _text(draft.detail, maxLength: 200, label: 'detalle');
    final date = _date(draft.date);
    final reference = draft.reference?.trim();
    final referenceOrNull = reference == null || reference.isEmpty
        ? null
        : _text(reference, maxLength: 120, label: 'comprobante');
    final ids = Set<String>.of(draft.producerIds);
    final customWeights = Map<String, int>.of(draft.customWeights);
    final debtorInput = draft.thirdPartyName?.trim();
    final debtor = debtorInput == null || debtorInput.isEmpty
        ? null
        : _text(debtorInput, maxLength: 120, label: 'tercero');
    if (!draft.kind.isRevenue &&
        (draft.collectionStatus != null || debtor != null)) {
      throw ArgumentError(
        'El estado de cobro solo corresponde a ventas de semilla.',
      );
    }
    if (draft.collectionStatus == OperatingCostCollectionStatus.onCredit &&
        debtor == null) {
      throw ArgumentError('Indica el nombre del tercero para una venta fiada.');
    }
    if (registerInCashLedger &&
        draft.kind.isRevenue &&
        draft.collectionStatus != OperatingCostCollectionStatus.paid) {
      throw ArgumentError(
        'Solo las ventas de semilla cobradas se registran en Caja Común.',
      );
    }
    final amounts = priceOperatingCost(
      kind: draft.kind,
      recordingMode: draft.recordingMode,
      currency: draft.currency,
      exchangeRateScale4: draft.exchangeRateScale4,
      quantityScale4: draft.quantityScale4,
      originalUnitPriceScale4:
          draft.originalUnitPriceScale4 ?? draft.unitPriceScale4,
      dieselDeductionCents: draft.dieselDeductionCents,
      unit: draft.unit,
    );
    if (registerInCashLedger && amounts.amountCents == 0) {
      throw ArgumentError(
        'Un costo neto de Bs 0 no genera movimiento de caja.',
      );
    }

    return _db.transaction(() async {
      await _requireOpen(campaignId);
      final participants = {
        for (final participant in await _participantsQuery(campaignId).get())
          participant.id: participant,
      };
      final weights = _allocationWeights(
        draft.allocationBasis,
        ids,
        customWeights,
        participants,
      );
      final shares = allocateOperatingCostCents(
        totalCents: amounts.amountCents,
        weightByProducerId: weights,
      );
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.costosOperativos)
          .insert(
            CostosOperativosCompanion.insert(
              id: id,
              campanaId: campaignId,
              fecha: date,
              categoria: draft.kind.code,
              detalle: detail,
              cantidad: amounts.quantityScale4,
              precioUnitarioBs: amounts.unitPriceScale4,
              modoRegistro: Value(draft.recordingMode.code),
              unidad: Value(amounts.unit.code),
              moneda: Value(draft.currency.code),
              tipoCambio: Value(draft.exchangeRateScale4),
              precioUnitarioOrig: Value(amounts.originalUnitPriceScale4),
              estadoCobro: Value(draft.collectionStatus?.code),
              terceroNombre: Value(debtor),
              brutoBs: amounts.grossCents,
              descuentoDieselBs: Value(draft.dieselDeductionCents),
              totalBs: amounts.amountCents,
              referencia: Value(referenceOrNull),
              baseReparto: draft.allocationBasis.code,
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _db.batch((batch) {
        batch.insertAll(_db.costosOperativosRepartos, [
          for (final share in shares.entries)
            CostosOperativosRepartosCompanion.insert(
              id: AppDatabase.newId(),
              costoId: id,
              productorId: share.key,
              peso: weights[share.key]!,
              montoBs: share.value,
              createdAt: now,
              updatedAt: now,
            ),
        ]);
      });
      if (registerInCashLedger) {
        // This nested write shares the transaction: a rejected cash movement
        // also rolls back the operating entry and all its producer shares.
        await CashLedgerRepository(_db).recordMovement(
          campaignId: campaignId,
          category: draft.kind.isRevenue
              ? CashCategory.otherIncome
              : CashCategory.agriculturalExpense,
          date: date,
          description: '${draft.kind.label}: $detail',
          grossCents: amounts.amountCents,
          origin: CashMovementOrigin(
            table: CashOriginTable.operatingCost,
            id: id,
          ),
        );
      }
      return id;
    });
  }

  /// Excludes recognition from profitability but retains its split and any
  /// actual cash movement. A real refund or disbursement is a separate fact.
  Future<void> voidEntry(String id, {required String reason}) async {
    final normalizedReason = _text(reason, maxLength: 200, label: 'motivo');
    await _db.transaction(() async {
      final entry = await (_db.select(
        _db.costosOperativos,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      if (entry == null) throw StateError('No se encontró el costo operativo.');
      await _requireOpen(entry.campanaId);
      if (entry.anuladoAt != null) {
        throw StateError('El registro ya está anulado.');
      }
      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.costosOperativos,
      )..where((t) => t.id.equals(id))).write(
        CostosOperativosCompanion(
          motivoAnulacion: Value(normalizedReason),
          anuladoAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );
    });
  }

  /// Marks an open on-credit third-party seed sale as collected (`COBRADO`)
  /// and optionally posts the corresponding `INGRESO_OTRO` cash entry inside
  /// the same transaction.
  Future<void> markSeedReceivableCollected(
    String costId, {
    required String collectionDate,
    bool registerInCashLedger = false,
    String? reference,
  }) async {
    final normalizedDate = _date(collectionDate);
    final rawRef = reference?.trim();
    final refOrNull = rawRef == null || rawRef.isEmpty
        ? null
        : _text(rawRef, maxLength: 120, label: 'comprobante');

    await _db.transaction(() async {
      final entry = await (_db.select(
        _db.costosOperativos,
      )..where((t) => t.id.equals(costId))).getSingleOrNull();
      if (entry == null) {
        throw StateError('No se encontró la venta de semilla.');
      }
      await _requireOpen(entry.campanaId);
      if (entry.categoria != OperatingCostKind.thirdPartySeedSale.code) {
        throw StateError('Solo aplica a ventas de semilla a terceros.');
      }
      if (entry.anuladoAt != null) {
        throw StateError('No se puede cobrar una venta anulada.');
      }
      if (entry.estadoCobro != OperatingCostCollectionStatus.onCredit.code) {
        throw StateError('Esta venta de semilla ya no está fiada.');
      }

      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.costosOperativos,
      )..where((t) => t.id.equals(costId))).write(
        CostosOperativosCompanion(
          estadoCobro: Value(OperatingCostCollectionStatus.paid.code),
          referencia: refOrNull != null
              ? Value(refOrNull)
              : const Value.absent(),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );

      if (registerInCashLedger) {
        final thirdParty = entry.terceroNombre;
        await CashLedgerRepository(_db).recordMovement(
          campaignId: entry.campanaId,
          category: CashCategory.otherIncome,
          date: normalizedDate,
          description:
              'Cobro semilla fiada: ${entry.detalle}'
              '${thirdParty != null ? ' ($thirdParty)' : ''}',
          grossCents: entry.totalBs,
          origin: CashMovementOrigin(
            table: CashOriginTable.operatingCost,
            id: costId,
          ),
        );
      }
    });
  }

  Stream<List<OperatingParticipant>> watchParticipants(String campaignId) =>
      _participantsQuery(campaignId).watch();

  Selectable<OperatingParticipant> _participantsQuery(String campaignId) {
    return _db
        .customSelect(
          '''
SELECT p.id, p.nombre, SUM(cl.hectareas) AS total_hectares
FROM campana_lotes cl
JOIN productores p ON p.id = cl.productor_id
WHERE cl.campana_id = ?
GROUP BY p.id, p.nombre
ORDER BY LOWER(p.nombre), p.id
''',
          variables: [Variable.withString(campaignId)],
          readsFrom: {_db.campanaLotes, _db.productores},
        )
        .map(
          (row) => OperatingParticipant(
            id: row.read<String>('id'),
            name: row.read<String>('nombre'),
            hectaresScale2: row.read<int>('total_hectares'),
          ),
        );
  }

  Stream<List<OperatingCostEntry>> watchEntries(String campaignId) =>
      _watchEntries(campaignId);

  /// Seed balances are operational receivables, not incoming cash.
  Stream<List<OperatingCostEntry>> watchSeedReceivables(String campaignId) =>
      _watchEntries(campaignId, receivablesOnly: true);

  Stream<List<OperatingCostEntry>> _watchEntries(
    String campaignId, {
    bool receivablesOnly = false,
  }) {
    final costs = _db.costosOperativos;
    final splits = _db.costosOperativosRepartos;
    final producers = _db.productores;
    final query =
        _db.select(costs).join([
            innerJoin(splits, splits.costoId.equalsExp(costs.id)),
            innerJoin(producers, producers.id.equalsExp(splits.productorId)),
          ])
          ..where(
            costs.campanaId.equals(campaignId) &
                (receivablesOnly
                    ? costs.categoria.equals(
                            OperatingCostKind.thirdPartySeedSale.code,
                          ) &
                          costs.estadoCobro.equals(
                            OperatingCostCollectionStatus.onCredit.code,
                          ) &
                          costs.anuladoAt.isNull()
                    : const Constant(true)),
          )
          ..orderBy([
            OrderingTerm.desc(costs.fecha),
            OrderingTerm.desc(costs.createdAt),
            OrderingTerm.desc(costs.id),
            OrderingTerm.asc(producers.nombre),
            OrderingTerm.asc(producers.id),
          ]);

    return query.watch().map((rows) {
      final entries =
          <String, ({CostoOperativo cost, List<OperatingAllocation> split})>{};
      for (final row in rows) {
        final cost = row.readTable(costs);
        final allocation = row.readTable(splits);
        final split = entries
            .putIfAbsent(cost.id, () => (cost: cost, split: []))
            .split;
        split.add(
          OperatingAllocation(
            producerId: allocation.productorId,
            producerName: row.readTable(producers).nombre,
            weight: allocation.peso,
            amountCents: allocation.montoBs,
          ),
        );
      }
      return List<OperatingCostEntry>.unmodifiable([
        for (final (:cost, :split) in entries.values)
          OperatingCostEntry(
            id: cost.id,
            date: cost.fecha,
            kind: OperatingCostKind.fromCode(cost.categoria),
            detail: cost.detalle,
            quantityScale4: cost.cantidad,
            unitPriceScale4: cost.precioUnitarioBs,
            originalUnitPriceScale4: cost.precioUnitarioOrig,
            recordingMode: OperatingCostRecordingMode.fromCode(
              cost.modoRegistro,
            ),
            unit: OperatingCostUnit.fromCode(cost.unidad),
            currency: OperatingCostCurrency.fromCode(cost.moneda),
            exchangeRateScale4: cost.tipoCambio,
            collectionStatus: cost.estadoCobro == null
                ? null
                : OperatingCostCollectionStatus.fromCode(cost.estadoCobro!),
            thirdPartyName: cost.terceroNombre,
            grossCents: cost.brutoBs,
            dieselDeductionCents: cost.descuentoDieselBs,
            amountCents: cost.totalBs,
            reference: cost.referencia,
            allocationBasis: OperatingAllocationBasis.fromCode(
              cost.baseReparto,
            ),
            voidReason: cost.motivoAnulacion,
            allocations: split,
          ),
      ]);
    });
  }

  Future<Map<String, ({int expenseCents, int revenueCents})>> totalsByProducer(
    String campaignId,
  ) async {
    final rows = await _db
        .customSelect(
          '''
SELECT r.productor_id,
       SUM(CASE WHEN c.categoria = 'VENTA_SEMILLA_TERCERO' THEN 0 ELSE r.monto_bs END) AS expenses,
       SUM(CASE WHEN c.categoria = 'VENTA_SEMILLA_TERCERO' THEN r.monto_bs ELSE 0 END) AS revenues
FROM costos_operativos_repartos r
JOIN costos_operativos c ON c.id = r.costo_id
WHERE c.campana_id = ? AND c.anulado_at IS NULL
GROUP BY r.productor_id
''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('productor_id'): (
          expenseCents: row.read<int>('expenses'),
          revenueCents: row.read<int>('revenues'),
        ),
    };
  }

  Future<void> _requireOpen(String campaignId) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) throw StateError('No se encontró la campaña.');
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StateError(
        'Los costos de una campaña cerrada son de solo lectura.',
      );
    }
  }

  static Map<String, int> _allocationWeights(
    OperatingAllocationBasis basis,
    Set<String> ids,
    Map<String, int> customWeights,
    Map<String, OperatingParticipant> participants,
  ) {
    if (ids.isEmpty || ids.any((id) => !participants.containsKey(id))) {
      throw ArgumentError('Selecciona productores de la campaña.');
    }
    if (basis == OperatingAllocationBasis.direct && ids.length != 1) {
      throw ArgumentError('El reparto directo requiere un solo productor.');
    }
    if (basis == OperatingAllocationBasis.weighted) {
      if (customWeights.length != ids.length ||
          ids.any((id) => !customWeights.containsKey(id))) {
        throw ArgumentError('Indica un peso para cada productor seleccionado.');
      }
      if (customWeights.values.any(
        (weight) => weight < 1 || weight > ScaledDecimal.maxQuantityScale4,
      )) {
        throw ArgumentError(
          'Cada peso manual debe ser válido y mayor que cero.',
        );
      }
    } else if (customWeights.isNotEmpty) {
      throw ArgumentError(
        'Los pesos manuales requieren su propia base de reparto.',
      );
    }
    return {
      for (final id in ids)
        id: switch (basis) {
          OperatingAllocationBasis.direct ||
          OperatingAllocationBasis.equal => 1,
          OperatingAllocationBasis.hectares => participants[id]!.hectaresScale2,
          OperatingAllocationBasis.weighted => customWeights[id]!,
        },
    };
  }

  static String _date(String raw) {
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

  static String _text(
    String raw, {
    required int maxLength,
    required String label,
  }) {
    final text = raw.trim();
    if (text.isEmpty || text.runes.length > maxLength) {
      throw ArgumentError(
        'El campo $label debe tener entre 1 y $maxLength caracteres.',
      );
    }
    return text;
  }
}
