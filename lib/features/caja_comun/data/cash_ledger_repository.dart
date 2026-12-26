import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/cash_ledger.dart';

/// Actual cash, end-of-day controls and partner claims are distinct facts.
/// No payable, sale or production-cost record automatically posts here.
final class CashLedgerRepository {
  CashLedgerRepository(this._db);

  final AppDatabase _db;

  Future<String> recordMovement({
    required String campaignId,
    required CashCategory category,
    required String date,
    required String description,
    required int grossCents,
    int withheldCents = 0,
    String? partnerId,
    String? originCampaignId,
    CashMovementOrigin? origin,
  }) async {
    final day = _requireDate(date);
    final concept = _requireDescription(description);
    final originId = origin?.id.trim();
    _requireAmount(grossCents);
    if (withheldCents < 0 ||
        withheldCents >= grossCents ||
        (category != CashCategory.bankInterest && withheldCents != 0)) {
      throw ArgumentError(
        'La retención debe ser menor al interés bruto y solo aplica a intereses.',
      );
    }
    if (category.requiresPartner != (partnerId != null)) {
      throw ArgumentError(
        'Selecciona un socio solo para aportes, retiros o pagos finales.',
      );
    }
    if ((category == CashCategory.carryForward) != (originCampaignId != null)) {
      throw ArgumentError(
        'Selecciona una campaña de origen solo para un arrastre.',
      );
    }
    if (originId != null && originId.isEmpty) {
      throw ArgumentError(
        'El documento de origen debe tener un identificador.',
      );
    }

    return _db.transaction(() async {
      final campaign = await _requireOpen(campaignId);
      if (partnerId != null) await _requireMember(campaignId, partnerId);
      if (originCampaignId != null) {
        await _validateCarry(originCampaignId, campaign, day, grossCents);
      }
      if (category == CashCategory.openingBalance) {
        final existing =
            await (_db.select(_db.cajaMovimientos)..where(
                  (t) =>
                      t.campanaId.equals(campaignId) &
                      t.categoria.equals(category.code) &
                      t.anuladoAt.isNull(),
                ))
                .getSingleOrNull();
        if (existing != null) {
          throw StateError(
            'Ya registraste el saldo inicial de caja de esta campaña.',
          );
        }
      }
      if (origin != null) {
        final existing =
            await (_db.select(_db.cajaMovimientos)..where(
                  (t) =>
                      t.origenTabla.equals(origin.table.code) &
                      t.origenId.equals(originId!) &
                      t.anuladoAt.isNull(),
                ))
                .getSingleOrNull();
        if (existing != null) {
          throw StateError(
            'Este documento ya tiene un movimiento en Caja Común.',
          );
        }
      }

      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.cajaMovimientos)
          .insert(
            CajaMovimientosCompanion.insert(
              id: id,
              campanaId: campaignId,
              fecha: day,
              categoria: category.code,
              concepto: concept,
              montoBrutoBs: grossCents,
              retencionBs: Value(withheldCents),
              productorId: Value(partnerId),
              campanaOrigenId: Value(originCampaignId),
              origenTabla: Value(origin?.table.code),
              origenId: Value(originId),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    });
  }

  Future<String> recordVerification({
    required String campaignId,
    required String date,
    required int observedCents,
    required String reference,
  }) async {
    final day = _requireDate(date);
    final document = _requireDescription(reference);
    if (observedCents < -ScaledDecimal.maxCentsScale2 ||
        observedCents > ScaledDecimal.maxCentsScale2) {
      throw ArgumentError('El saldo observado no cabe en el rango de montos.');
    }
    return _db.transaction(() async {
      await _requireOpen(campaignId);
      final movements = await _movements(
        campaignId,
        through: day,
        includeVoided: false,
      );
      final book = _cashBalance(movements);
      if (book < -ScaledDecimal.maxCentsScale2 ||
          book > ScaledDecimal.maxCentsScale2) {
        throw StateError('El saldo de libros no cabe en el rango de montos.');
      }
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.cajaVerificaciones)
          .insert(
            CajaVerificacionesCompanion.insert(
              id: id,
              campanaId: campaignId,
              fechaCorte: day,
              saldoObservadoBs: observedCents,
              saldoLibrosBs: book,
              referencia: document,
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    });
  }

  Future<String> recordCompensation({
    required String campaignId,
    required String date,
    required String fromProducerId,
    required String toProducerId,
    required int amountCents,
    required String description,
  }) async {
    final day = _requireDate(date);
    final concept = _requireDescription(description);
    _requireAmount(amountCents);
    if (fromProducerId == toProducerId) {
      throw ArgumentError('Selecciona dos socios distintos.');
    }
    return _db.transaction(() async {
      await _requireOpen(campaignId);
      await _requireMember(campaignId, fromProducerId);
      await _requireMember(campaignId, toProducerId);
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.compensacionesSocios)
          .insert(
            CompensacionesSociosCompanion.insert(
              id: id,
              campanaId: campaignId,
              fecha: day,
              socioOrigenId: fromProducerId,
              socioDestinoId: toProducerId,
              concepto: concept,
              montoBs: amountCents,
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    });
  }

  Future<CajaMovimiento?> findActiveMovementByOrigin(
    CashOriginTable table,
    String originId,
  ) {
    final trimmed = originId.trim();
    if (trimmed.isEmpty) {
      return Future<CajaMovimiento?>.value(null);
    }
    return (_db.select(_db.cajaMovimientos)..where(
          (t) =>
              t.origenTabla.equals(table.code) &
              t.origenId.equals(trimmed) &
              t.anuladoAt.isNull(),
        ))
        .getSingleOrNull();
  }

  Future<void> voidMovement(String movementId, {required String reason}) async {
    final normalizedReason = _requireReason(reason);
    await _db.transaction(() async {
      final row = await (_db.select(
        _db.cajaMovimientos,
      )..where((t) => t.id.equals(movementId))).getSingleOrNull();
      if (row == null) {
        throw StateError('No se encontró el movimiento de caja.');
      }
      await _requireOpen(row.campanaId);
      if (row.anuladoAt != null) {
        throw StateError('El movimiento de caja ya está anulado.');
      }
      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.cajaMovimientos,
      )..where((t) => t.id.equals(movementId))).write(
        CajaMovimientosCompanion(
          motivoAnulacion: Value(normalizedReason),
          anuladoAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );
    });
  }

  Future<void> voidCompensation(
    String compensationId, {
    required String reason,
  }) async {
    final normalizedReason = _requireReason(reason);
    await _db.transaction(() async {
      final row = await (_db.select(
        _db.compensacionesSocios,
      )..where((t) => t.id.equals(compensationId))).getSingleOrNull();
      if (row == null) {
        throw StateError('No se encontró la compensación entre socios.');
      }
      await _requireOpen(row.campanaId);
      if (row.anuladoAt != null) {
        throw StateError('La compensación ya está anulada.');
      }
      final now = AppDatabase.nowMicros();
      await (_db.update(
        _db.compensacionesSocios,
      )..where((t) => t.id.equals(compensationId))).write(
        CompensacionesSociosCompanion(
          motivoAnulacion: Value(normalizedReason),
          anuladoAt: Value(now),
          updatedAt: Value(now),
          syncStatus: const Value('PENDING'),
        ),
      );
    });
  }

  Stream<CashLedgerSnapshot> watchSnapshot(String campaignId) => _db
      .customSelect(
        'SELECT 1',
        readsFrom: {
          _db.cajaMovimientos,
          _db.cajaVerificaciones,
          _db.compensacionesSocios,
          _db.arrastresSaldosSocios,
          _db.campanas,
          _db.campanaLotes,
          _db.productores,
        },
      )
      .watch()
      .asyncMap((_) => getSnapshot(campaignId));

  Future<CashLedgerSnapshot> getSnapshot(
    String campaignId,
  ) => _db.transaction(() async {
    final campaign = await _readCampaign(campaignId);
    final rows = await _movements(campaignId);
    final controls =
        await (_db.select(_db.cajaVerificaciones)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([
                (t) => OrderingTerm.asc(t.fechaCorte),
                (t) => OrderingTerm.asc(t.createdAt),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();
    final transfers =
        await (_db.select(_db.compensacionesSocios)
              ..where((t) => t.campanaId.equals(campaignId))
              ..orderBy([
                (t) => OrderingTerm.asc(t.fecha),
                (t) => OrderingTerm.asc(t.createdAt),
                (t) => OrderingTerm.asc(t.id),
              ]))
            .get();

    final carried = await (_db.select(
      _db.arrastresSaldosSocios,
    )..where((t) => t.campanaDestinoId.equals(campaignId))).get();
    final participants = await listPartners(campaignId);
    final producerIds = {
      ...participants.map((p) => p.id),
      for (final row in rows)
        if (row.productorId != null) row.productorId!,
      for (final row in transfers) ...[row.socioOrigenId, row.socioDestinoId],
      for (final row in carried) row.productorId,
    };
    final producerRows = producerIds.isEmpty
        ? <Productor>[]
        : await (_db.select(_db.productores)
                ..where((t) => t.id.isIn(producerIds))
                ..orderBy([
                  (t) => OrderingTerm.asc(t.nombre),
                  (t) => OrderingTerm.asc(t.id),
                ]))
              .get();
    final partnerTotals = {
      for (final p in producerRows) p.id: _PartnerTotals(p),
    };
    for (final claim in carried) {
      final partner = partnerTotals[claim.productorId]!;
      partner.openingCarry = ScaledDecimal.safeAdd(
        partner.openingCarry,
        claim.saldoBs,
      );
    }
    final origins = {
      for (final row in rows)
        if (row.campanaOrigenId != null) row.campanaOrigenId!,
    };
    final originRows = origins.isEmpty
        ? <Campana>[]
        : await (_db.select(
            _db.campanas,
          )..where((t) => t.id.isIn(origins))).get();
    final originNames = {
      for (final origin in originRows) origin.id: origin.nombre,
    };

    var opening = 0;
    var income = 0;
    var expenses = 0;
    var balance = 0;
    final entries = <CashLedgerEntry>[];
    for (final row in rows) {
      final category = CashCategory.fromCode(row.categoria);
      final signed = _signedAmount(row, category);
      final isVoided = row.anuladoAt != null;
      if (!isVoided) {
        balance = ScaledDecimal.safeAdd(balance, signed);
        if (category.isOpening) {
          opening = ScaledDecimal.safeAdd(opening, signed);
        } else if (category.isOutflow) {
          expenses = ScaledDecimal.safeSubtract(expenses, signed);
        } else {
          income = ScaledDecimal.safeAdd(income, signed);
        }

        final partner = partnerTotals[row.productorId];
        if (partner != null) {
          switch (category) {
            case CashCategory.partnerAdvance ||
                CashCategory.partnerContribution:
              partner.contributions = ScaledDecimal.safeAdd(
                partner.contributions,
                signed,
              );
            case CashCategory.partnerWithdrawalAdvance:
              partner.advanceWithdrawals = ScaledDecimal.safeSubtract(
                partner.advanceWithdrawals,
                signed,
              );
            case CashCategory.partnerRepayment:
              partner.finalPayments = ScaledDecimal.safeSubtract(
                partner.finalPayments,
                signed,
              );
            default:
              break;
          }
        }
      }
      final partner = partnerTotals[row.productorId];
      final originTable = row.origenTabla;
      entries.add(
        CashLedgerEntry(
          id: row.id,
          date: row.fecha,
          category: category,
          description: row.concepto,
          grossCents: row.montoBrutoBs,
          withheldCents: row.retencionBs,
          signedCents: signed,
          balanceCents: balance,
          partnerId: row.productorId,
          partnerName: partner?.producer.nombre,
          originCampaignName: originNames[row.campanaOrigenId],
          origin: originTable == null
              ? null
              : CashMovementOrigin(
                  table: CashOriginTable.fromCode(originTable),
                  id: row.origenId!,
                ),
          voidReason: row.motivoAnulacion,
        ),
      );
    }

    final compensations = <CashPartnerCompensation>[];
    for (final row in transfers) {
      final from = partnerTotals[row.socioOrigenId]!;
      final to = partnerTotals[row.socioDestinoId]!;
      if (row.anuladoAt == null) {
        from.compensationOut = ScaledDecimal.safeAdd(
          from.compensationOut,
          row.montoBs,
        );
        to.compensationIn = ScaledDecimal.safeAdd(
          to.compensationIn,
          row.montoBs,
        );
      }
      compensations.add(
        CashPartnerCompensation(
          id: row.id,
          date: row.fecha,
          fromProducerId: row.socioOrigenId,
          fromProducerName: from.producer.nombre,
          toProducerId: row.socioDestinoId,
          toProducerName: to.producer.nombre,
          description: row.concepto,
          amountCents: row.montoBs,
          voidReason: row.motivoAnulacion,
        ),
      );
    }

    // Both lists are ordered. Consume each entry at most once over all cutoffs.
    var offset = 0;
    var bookAtCutoff = 0;
    final verifications = <CashVerification>[];
    for (final control in controls) {
      while (offset < entries.length &&
          entries[offset].date.compareTo(control.fechaCorte) <= 0) {
        final candidate = entries[offset++];
        if (!candidate.isVoided) {
          bookAtCutoff = candidate.balanceCents;
        }
      }
      verifications.add(
        CashVerification(
          date: control.fechaCorte,
          reference: control.referencia,
          observedCents: control.saldoObservadoBs,
          recordedBookCents: control.saldoLibrosBs,
          bookCents: bookAtCutoff,
        ),
      );
    }
    return CashLedgerSnapshot(
      campaignId: campaignId,
      campaignName: campaign.nombre,
      entries: entries,
      partnerBalances: partnerTotals.values.map((totals) => totals.toBalance()),
      compensations: compensations,
      verifications: verifications,
      openingCents: opening,
      incomeCents: income,
      expenseCents: expenses,
      closingCents: balance,
    );
  });

  Future<List<Productor>> listPartners(String campaignId) async {
    final query =
        _db.select(_db.productores).join([
            innerJoin(
              _db.campanaLotes,
              _db.campanaLotes.productorId.equalsExp(_db.productores.id),
            ),
          ])
          ..where(_db.campanaLotes.campanaId.equals(campaignId))
          ..orderBy([
            OrderingTerm.asc(_db.productores.nombre),
            OrderingTerm.asc(_db.productores.id),
          ]);
    final rows = await query.get();
    return {
      for (final row in rows)
        row.readTable(_db.productores).id: row.readTable(_db.productores),
    }.values.toList(growable: false);
  }

  Future<List<Campana>> listCarryOrigins(String campaignId) async {
    final destination = await _readCampaign(campaignId);
    final origins =
        await (_db.select(_db.campanas)
              ..where(
                (t) =>
                    t.estado.equals(CampanaEstados.cerrada) &
                    t.fechaInicio.isSmallerThanValue(destination.fechaInicio),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.fechaInicio),
                (t) => OrderingTerm.asc(t.nombre),
              ]))
            .get();
    final existingCarries =
        await (_db.select(_db.cajaMovimientos)
              ..where((t) => t.campanaOrigenId.isNotNull() & t.anuladoAt.isNull()))
            .get();
    final used = existingCarries.map((row) => row.campanaOrigenId).toSet();
    return origins
        .where((origin) => !used.contains(origin.id))
        .toList(growable: false);
  }

  Future<Campana> _readCampaign(String id) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (campaign == null) throw StateError('No se encontró la campaña.');
    return campaign;
  }

  Future<Campana> _requireOpen(String id) async {
    final campaign = await _readCampaign(id);
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StateError('La campaña cerrada es de solo lectura.');
    }
    return campaign;
  }

  Future<void> _requireMember(String campaignId, String producerId) async {
    final matching =
        await (_db.select(_db.campanaLotes)
              ..where(
                (t) =>
                    t.campanaId.equals(campaignId) &
                    t.productorId.equals(producerId),
              )
              ..limit(1))
            .getSingleOrNull();
    if (matching == null) {
      throw StateError('El socio no pertenece a esta campaña.');
    }
  }

  Future<void> _validateCarry(
    String originId,
    Campana destination,
    String day,
    int cents,
  ) async {
    final origin = await _readCampaign(originId);
    if (origin.estado != CampanaEstados.cerrada ||
        origin.fechaInicio.compareTo(destination.fechaInicio) >= 0 ||
        day.compareTo(destination.fechaInicio) < 0 ||
        (origin.fechaFin != null && day.compareTo(origin.fechaFin!) < 0)) {
      throw StateError(
        'El arrastre requiere una campaña anterior cerrada y una fecha posterior al cierre.',
      );
    }
    final existing =
        await (_db.select(_db.cajaMovimientos)..where(
              (t) => t.campanaOrigenId.equals(originId) & t.anuladoAt.isNull(),
            ))
            .getSingleOrNull();
    if (existing != null) {
      throw StateError('Ya se registró un arrastre desde esa campaña.');
    }

    final sourceEntries = await _movements(originId, includeVoided: false);
    if (sourceEntries.isNotEmpty &&
        (sourceEntries.last.fecha.compareTo(day) > 0 ||
            cents > _cashBalance(sourceEntries))) {
      throw StateError(
        'El monto o la fecha no coincide con el saldo de la campaña de origen.',
      );
    }
    // Pre-ledger campaigns can use their documented external closing balance.
  }

  Future<List<CajaMovimiento>> _movements(
    String campaignId, {
    String? through,
    bool includeVoided = true,
  }) {
    final query = _db.select(_db.cajaMovimientos)
      ..where(
        (t) =>
            t.campanaId.equals(campaignId) &
            (includeVoided ? const Constant(true) : t.anuladoAt.isNull()) &
            (through == null
                ? const Constant(true)
                : t.fecha.isSmallerOrEqualValue(through)),
      )
      ..orderBy([
        (t) => OrderingTerm.asc(t.fecha),
        (t) => OrderingTerm.asc(t.createdAt),
        (t) => OrderingTerm.asc(t.id),
      ]);
    return query.get();
  }

  static int _signedAmount(CajaMovimiento row, CashCategory category) {
    final net = row.montoBrutoBs - row.retencionBs;
    return category.isOutflow ? -net : net;
  }

  static int _cashBalance(List<CajaMovimiento> movements) => movements.fold(
    0,
    (balance, row) => ScaledDecimal.safeAdd(
      balance,
      _signedAmount(row, CashCategory.fromCode(row.categoria)),
    ),
  );

  static String _requireDate(String raw) {
    final value = raw.trim();
    final date = DateTime.tryParse(value);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
        date == null ||
        date.year < 1 ||
        date.toIso8601String().substring(0, 10) != value) {
      throw ArgumentError('Usa una fecha válida: AAAA-MM-DD.');
    }
    return value;
  }

  static String _requireDescription(String raw) {
    final value = raw.trim();
    if (value.isEmpty || value.runes.length > 240) {
      throw ArgumentError(
        'El concepto o referencia debe tener de 1 a 240 caracteres.',
      );
    }
    return value;
  }

  static String _requireReason(String raw) {
    final value = raw.trim();
    if (value.isEmpty || value.runes.length > 200) {
      throw ArgumentError(
        'El motivo de anulación debe tener de 1 a 200 caracteres.',
      );
    }
    return value;
  }

  static void _requireAmount(int cents) {
    if (cents < 1 || cents > ScaledDecimal.maxCentsScale2) {
      throw ArgumentError(
        'El monto debe ser positivo y estar dentro del rango.',
      );
    }
  }
}

final class _PartnerTotals {
  _PartnerTotals(this.producer);

  final Productor producer;
  int contributions = 0;
  int advanceWithdrawals = 0;
  int finalPayments = 0;
  int compensationIn = 0;
  int compensationOut = 0;
  int openingCarry = 0;

  CashPartnerBalance toBalance() => CashPartnerBalance(
    producerId: producer.id,
    producerName: producer.nombre,
    aporteCents: contributions,
    retiroAnticipoCents: advanceWithdrawals,
    pagoFinalCents: finalPayments,
    openingCarryCents: openingCarry,
    compensationInCents: compensationIn,
    compensationOutCents: compensationOut,
  );
}
