import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/purchase_draft.dart';
import '../domain/third_party_payment_models.dart';

export '../domain/third_party_payment_models.dart';

/// Typed Drift repository for actual BOB payments (`tercero_abonos`) recorded
/// against `TERCERO_POR_COBRAR` purchase line items.
class ThirdPartyPaymentsRepository {
  ThirdPartyPaymentsRepository(this._db);

  final AppDatabase _db;

  /// Watches all `TERCERO_POR_COBRAR` accounts for [campaignId], including held
  /// (`POR_RECOGER`) lines and lines reduced by later purchase returns.
  ///
  /// Returns an empty list for blank or unknown campaign IDs.
  Stream<List<ThirdPartyAccount>> watchAccounts(String campaignId) {
    final normalizedCampaignId = campaignId.trim();
    if (normalizedCampaignId.isEmpty) {
      return Stream.value(const <ThirdPartyAccount>[]);
    }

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
            leftOuterJoin(
              _db.terceroAbonos,
              _db.terceroAbonos.notaCompraItemId.equalsExp(
                _db.notaCompraItems.id,
              ),
            ),
          ])
          ..where(
            _db.notasCompra.campanaId.equals(normalizedCampaignId) &
                _db.notasCompra.anuladoAt.isNull() &
                _db.notaCompraItems.destino.equals(
                  PurchaseDestinations.terceroPorCobrar,
                ),
          )
          ..orderBy([
            OrderingTerm.desc(_db.notasCompra.fecha),
            OrderingTerm.asc(_db.notaCompraItems.terceroNombre),
            OrderingTerm.asc(_db.productos.nombreCanonico),
            OrderingTerm.asc(_db.notaCompraItems.id),
            OrderingTerm.desc(_db.terceroAbonos.fechaAbono),
            OrderingTerm.desc(_db.terceroAbonos.createdAt),
            OrderingTerm.desc(_db.terceroAbonos.id),
          ]);

    return query.watch().map((rows) {
      final grouped = <String, _ThirdPartyAccountBuilder>{};
      for (final row in rows) {
        final item = row.readTable(_db.notaCompraItems);
        final note = row.readTable(_db.notasCompra);
        final product = row.readTable(_db.productos);
        final supplier = row.readTable(_db.proveedores);
        final payment = row.readTableOrNull(_db.terceroAbonos);

        final builder = grouped.putIfAbsent(
          item.id,
          () => _ThirdPartyAccountBuilder(
            note: note,
            item: item,
            product: product,
            supplier: supplier,
          ),
        );
        if (payment != null) {
          builder.addPayment(payment);
        }
      }

      return grouped.values
          .map((builder) => builder.build())
          .toList(growable: false);
    });
  }

  /// Watches individual payment rows recorded for [itemId], newest first.
  Stream<List<TerceroAbono>> watchPaymentsForItem(String itemId) {
    final normalizedItemId = itemId.trim();
    if (normalizedItemId.isEmpty) {
      return Stream.value(const <TerceroAbono>[]);
    }

    final query = _db.select(_db.terceroAbonos)
      ..where((t) => t.notaCompraItemId.equals(normalizedItemId))
      ..orderBy([
        (t) => OrderingTerm.desc(t.fechaAbono),
        (t) => OrderingTerm.desc(t.createdAt),
        (t) => OrderingTerm.desc(t.id),
      ]);
    return query.watch();
  }

  /// Records a payment using the same path as [registerPayment].
  Future<String> recordPayment({
    required String itemId,
    required String date,
    required int amountCents,
    String? notes,
    bool registerInCashLedger = false,
  }) => registerPayment(
    itemId: itemId,
    date: date,
    amountCents: amountCents,
    notes: notes,
    registerInCashLedger: registerInCashLedger,
  );

  /// Records an actual received BOB payment row for a `TERCERO_POR_COBRAR`
  /// purchase item inside an atomic transaction.
  ///
  /// Never modifies `lotes_stock`, `movimientos_kardex`, or purchase items.
  Future<String> registerPayment({
    required String itemId,
    required String date,
    required int amountCents,
    String? notes,
    bool registerInCashLedger = false,
  }) async {
    final normalizedItemId = _requireNonBlank(itemId, fieldName: 'itemId');
    final normalizedDate = normalizeCanonicalIsoDate(date, fieldName: 'date');
    if (amountCents <= 0 || amountCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        amountCents,
        1,
        ScaledDecimal.maxCentsScale2,
        'amountCents',
      );
    }
    final normalizedNotes = _normalizeOptional(notes);

    return _db.transaction(() async {
      final item = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.id.equals(normalizedItemId))).getSingleOrNull();
      if (item == null) {
        throw StateError('Purchase item not found: $normalizedItemId');
      }
      if (item.destino != PurchaseDestinations.terceroPorCobrar) {
        throw StateError(
          'Purchase item is not TERCERO_POR_COBRAR (${item.destino}): '
          '$normalizedItemId',
        );
      }

      final note = await (_db.select(
        _db.notasCompra,
      )..where((t) => t.id.equals(item.notaCompraId))).getSingleOrNull();
      if (note == null) {
        throw StateError('Purchase note not found: ${item.notaCompraId}');
      }
      if (note.anuladoAt != null) {
        throw StateError(
          'No se pueden registrar abonos sobre una nota de compra anulada.',
        );
      }

      final campaign = await (_db.select(
        _db.campanas,
      )..where((t) => t.id.equals(note.campanaId))).getSingleOrNull();
      if (campaign == null) {
        throw StateError('Campaign not found: ${note.campanaId}');
      }
      if (campaign.estado == CampanaEstados.cerrada) {
        throw StateError(
          'Closed campaign does not allow third-party payments: ${campaign.id}',
        );
      }

      final existingPayments = await (_db.select(
        _db.terceroAbonos,
      )..where((t) => t.notaCompraItemId.equals(normalizedItemId))).get();
      var collectedCents = 0;
      for (final payment in existingPayments) {
        collectedCents = ScaledDecimal.safeAdd(
          collectedCents,
          payment.montoBs,
          minValue: 0,
          maxValue: ScaledDecimal.maxCentsScale2,
        );
      }

      final owedCents = computeThirdPartyLineOwedCents(item);
      final netBalanceCents = ScaledDecimal.safeSubtract(
        owedCents,
        collectedCents,
        minValue: -ScaledDecimal.maxCentsScale2,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      if (netBalanceCents <= 0) {
        throw StateError(
          'Third-party item has no remaining balance to collect '
          '(owed=$owedCents, collected=$collectedCents): $normalizedItemId',
        );
      }
      if (amountCents > netBalanceCents) {
        throw StateError(
          'Payment ($amountCents) exceeds remaining third-party balance '
          '($netBalanceCents): $normalizedItemId',
        );
      }

      final paymentId = AppDatabase.newId();
      final now = AppDatabase.nowMicros();

      await _db
          .into(_db.terceroAbonos)
          .insert(
            TerceroAbonosCompanion.insert(
              id: paymentId,
              syncStatus: const Value('PENDING'),
              notaCompraItemId: normalizedItemId,
              fechaAbono: normalizedDate,
              montoBs: amountCents,
              observaciones: Value(normalizedNotes),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );

      if (registerInCashLedger) {
        await CashLedgerRepository(_db).recordMovement(
          campaignId: campaign.id,
          category: CashCategory.loanRepayment,
          date: normalizedDate,
          description: 'Cobro a tercero por nota ${note.nroNota}',
          grossCents: amountCents,
          origin: CashMovementOrigin(
            table: CashOriginTable.thirdPartyPayment,
            id: paymentId,
          ),
        );
      }

      return paymentId;
    });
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

class _ThirdPartyAccountBuilder {
  _ThirdPartyAccountBuilder({
    required this.note,
    required this.item,
    required this.product,
    required this.supplier,
  });

  final NotaCompra note;
  final NotaCompraItem item;
  final Producto product;
  final Proveedor supplier;
  final List<TerceroAbono> payments = <TerceroAbono>[];
  int collectedCents = 0;

  void addPayment(TerceroAbono payment) {
    payments.add(payment);
    collectedCents = ScaledDecimal.safeAdd(
      collectedCents,
      payment.montoBs,
      minValue: 0,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
  }

  ThirdPartyAccount build() {
    return ThirdPartyAccount(
      note: note,
      item: item,
      product: product,
      supplier: supplier,
      owedCents: computeThirdPartyLineOwedCents(item),
      collectedCents: collectedCents,
      payments: payments,
    );
  }
}
