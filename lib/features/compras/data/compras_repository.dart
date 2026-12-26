import 'package:drift/drift.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/data/cash_ledger_repository.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../campanas/domain/campana_models.dart';
import '../domain/invoice_discrepancy.dart';
import '../domain/purchase_draft.dart';

export '../domain/purchase_draft.dart';

part 'purchase_repository_internal_models.dart';

/// Typed Drift repository for suppliers, purchase notes, line-level items,
/// pickup confirmations, returns, and atomic stock/kardex ledger posting.
class ComprasRepository {
  ComprasRepository(this._db);

  final AppDatabase _db;

  static const int _maxExchangeRateScale4 = 9999999999;

  /// Returns the most recent usable original price at scale 4, without
  /// converting currency or borrowing a price from a different campaign.
  Future<int?> latestPurchaseUnitPrice({
    required String campaignId,
    required String productId,
    required String currency,
  }) async {
    final items = _db.notaCompraItems;
    final notes = _db.notasCompra;
    final query =
        _db.selectOnly(items).join([
            innerJoin(
              notes,
              notes.id.equalsExp(items.notaCompraId),
              useColumns: false,
            ),
          ])
          ..addColumns([items.precioUnitOrig])
          ..where(
            notes.campanaId.equals(campaignId) &
                notes.anuladoAt.isNull() &
                items.moneda.equals(currency) &
                items.productoId.equals(productId) &
                items.cantidadComprada.isBiggerThan(items.cantidadDevuelta),
          )
          ..orderBy([
            OrderingTerm.desc(notes.fecha),
            OrderingTerm.desc(items.updatedAt),
            OrderingTerm.asc(items.id),
          ])
          ..limit(1);
    return (await query.getSingleOrNull())?.read(items.precioUnitOrig);
  }

  /// Returns the most recent USD exchange rate (scale 4) from a non-voided
  /// note in [campaignId] whose header or any item uses `USD`.
  Future<int?> latestUsdExchangeRate(String campaignId) async {
    final row = await _db
        .customSelect(
          '''
SELECT nc.tipo_cambio AS tipo_cambio
FROM notas_compra nc
WHERE nc.campana_id = ?
  AND nc.anulado_at IS NULL
  AND nc.tipo_cambio > 0
  AND (
    nc.moneda = 'USD'
    OR EXISTS (
      SELECT 1
      FROM nota_compra_items nci
      WHERE nci.nota_compra_id = nc.id AND nci.moneda = 'USD'
    )
  )
ORDER BY nc.fecha DESC, nc.created_at DESC, nc.id DESC
LIMIT 1
''',
          variables: [Variable.withString(campaignId)],
          readsFrom: {_db.notasCompra, _db.notaCompraItems},
        )
        .getSingleOrNull();
    return row?.read<int>('tipo_cambio');
  }

  Future<String> createSupplier({required String name, String? phone}) async {
    final normalizedName = _requireNonBlank(
      name,
      fieldName: 'name',
      maxLength: 150,
    );
    final normalizedPhone = _normalizeOptional(
      phone,
      fieldName: 'phone',
      maxLength: 40,
    );
    return _db.transaction(() async {
      final id = AppDatabase.newId();
      final now = AppDatabase.nowMicros();
      await _db
          .into(_db.proveedores)
          .insert(
            ProveedoresCompanion.insert(
              id: id,
              syncStatus: const Value('PENDING'),
              nombre: normalizedName,
              telefono: Value(normalizedPhone),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      return id;
    });
  }

  Future<void> updateSupplier(
    String supplierId, {
    required String name,
    String? phone,
  }) async {
    final normalizedName = _requireNonBlank(
      name,
      fieldName: 'name',
      maxLength: 150,
    );
    final normalizedPhone = _normalizeOptional(
      phone,
      fieldName: 'phone',
      maxLength: 40,
    );
    await _db.transaction(() async {
      final now = AppDatabase.nowMicros();
      final updated =
          await (_db.update(
            _db.proveedores,
          )..where((t) => t.id.equals(supplierId))).write(
            ProveedoresCompanion(
              nombre: Value(normalizedName),
              telefono: Value(normalizedPhone),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
            ),
          );
      if (updated == 0) {
        throw StateError('Supplier not found: $supplierId');
      }
    });
  }

  Future<void> deleteSupplier(String id) async {
    await _db.transaction(() async {
      final deleted = await (_db.delete(
        _db.proveedores,
      )..where((t) => t.id.equals(id))).go();
      if (deleted == 0) {
        throw StateError('Supplier not found: $id');
      }
    });
  }

  Stream<List<Proveedor>> watchSuppliers() {
    final statement = _db.select(_db.proveedores)
      ..orderBy([(t) => OrderingTerm.asc(t.nombre)]);
    return statement.watch();
  }

  /// Records the same purchase as [createPurchase], with optional cash posting.
  Future<PurchaseSaveResult> createPurchaseNote(
    PurchaseDraft draft, {
    bool registerInCashLedger = false,
  }) => createPurchase(draft, registerInCashLedger: registerInCashLedger);

  /// Cash is posted only when the operator confirms the note was paid.
  Future<PurchaseSaveResult> createPurchase(
    PurchaseDraft draft, {
    bool registerInCashLedger = false,
  }) async {
    final header = _validateHeader(draft);
    final preview = PurchaseDraft.calculatePreview(draft);
    final normalizedLines = draft.lines
        .map(
          (line) => _validateDraftLine(
            line,
            defaultCurrency: header.currency,
          ),
        )
        .toList(growable: false);
    if (registerInCashLedger && preview.netCents <= 0) {
      throw ArgumentError(
        'El total neto pagado debe ser mayor a 0 para registrarlo en Caja Común.',
      );
    }

    return _db.transaction(() async {
      await _assertCampaignOpen(header.campaignId);
      final noteId = AppDatabase.newId();
      final now = AppDatabase.nowMicros();

      await _db
          .into(_db.notasCompra)
          .insert(
            NotasCompraCompanion.insert(
              id: noteId,
              syncStatus: const Value('PENDING'),
              campanaId: header.campaignId,
              proveedorId: header.supplierId,
              nroNota: header.number,
              fecha: header.date,
              moneda: Value(header.currency),
              tipoCambio: Value(header.exchangeRate),
              totalDeclaradoBs: header.declaredCents,
              descuentoGlobalBs: Value(header.discountCents),
              fotoUrl: Value(header.photoPath),
              observaciones: Value(header.notes),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );

      for (var i = 0; i < normalizedLines.length; i++) {
        await _insertItemWithOptionalStock(
          noteId: noteId,
          campaignId: header.campaignId,
          noteDate: header.date,
          line: normalizedLines[i],
          unitPriceBs: preview.lines[i].unitPriceBs,
          now: now,
        );
      }

      if (registerInCashLedger) {
        await CashLedgerRepository(_db).recordMovement(
          campaignId: header.campaignId,
          category: CashCategory.agriculturalExpense,
          date: header.date,
          description: 'Pago de nota de compra ${header.number}',
          grossCents: preview.netCents,
          origin: CashMovementOrigin(
            table: CashOriginTable.purchaseNote,
            id: noteId,
          ),
        );
      }

      return PurchaseSaveResult(
        noteId: noteId,
        calculatedCents: preview.calculatedCents,
        grossCents: preview.grossCents,
        netCents: preview.netCents,
        hasDiscrepancy: preview.hasDiscrepancy,
      );
    });
  }

  Future<PurchaseSaveResult> updatePurchase(
    String noteId,
    PurchaseDraft draft,
  ) async {
    final header = _validateHeader(draft);
    final preview = PurchaseDraft.calculatePreview(draft);

    return _db.transaction(() async {
      final existing = await _loadNoteState(noteId);
      _assertNoteNotVoided(existing.note);
      await _assertCampaignOpen(existing.note.campanaId);
      if (header.campaignId != existing.note.campanaId) {
        await _assertCampaignOpen(header.campaignId);
      }
      final normalizedLines = draft.lines
          .map(
            (line) => _validateDraftLine(
              line,
              defaultCurrency: header.currency,
              allowDevuelto: existing.isPosted,
            ),
          )
          .toList(growable: false);
      final now = AppDatabase.nowMicros();

      if (existing.isPosted) {
        _assertPostedHeaderUpdateSafe(
          existing: existing,
          header: header,
          lines: normalizedLines,
        );

        final updated =
            await (_db.update(
              _db.notasCompra,
            )..where((t) => t.id.equals(noteId))).write(
              NotasCompraCompanion(
                proveedorId: Value(header.supplierId),
                nroNota: Value(header.number),
                fecha: Value(header.date),
                totalDeclaradoBs: Value(header.declaredCents),
                descuentoGlobalBs: Value(header.discountCents),
                fotoUrl: Value(header.photoPath),
                observaciones: Value(header.notes),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
              ),
            );
        if (updated == 0) {
          throw StateError('Purchase note not found: $noteId');
        }

        final totals = _calculatePersistedNoteTotals(
          items: existing.items,
          discountCents: header.discountCents,
        );
        return PurchaseSaveResult(
          noteId: noteId,
          calculatedCents: totals.grossCents,
          grossCents: totals.grossCents,
          netCents: totals.netCents,
          hasDiscrepancy: hasInvoiceDiscrepancy(
            declaredCents: header.declaredCents,
            calculatedCents: totals.grossCents,
          ),
        );
      }

      final updated =
          await (_db.update(
            _db.notasCompra,
          )..where((t) => t.id.equals(noteId))).write(
            NotasCompraCompanion(
              campanaId: Value(header.campaignId),
              proveedorId: Value(header.supplierId),
              nroNota: Value(header.number),
              fecha: Value(header.date),
              moneda: Value(header.currency),
              tipoCambio: Value(header.exchangeRate),
              totalDeclaradoBs: Value(header.declaredCents),
              descuentoGlobalBs: Value(header.discountCents),
              fotoUrl: Value(header.photoPath),
              observaciones: Value(header.notes),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
            ),
          );
      if (updated == 0) {
        throw StateError('Purchase note not found: $noteId');
      }

      await (_db.delete(
        _db.notaCompraItems,
      )..where((t) => t.notaCompraId.equals(noteId))).go();

      for (var i = 0; i < normalizedLines.length; i++) {
        await _insertItemWithOptionalStock(
          noteId: noteId,
          campaignId: header.campaignId,
          noteDate: header.date,
          line: normalizedLines[i],
          unitPriceBs: preview.lines[i].unitPriceBs,
          now: now,
        );
      }

      return PurchaseSaveResult(
        noteId: noteId,
        calculatedCents: preview.calculatedCents,
        grossCents: preview.grossCents,
        netCents: preview.netCents,
        hasDiscrepancy: preview.hasDiscrepancy,
      );
    });
  }

  /// Updates header metadata on a purchase note without modifying its lines or
  /// stock/kardex ledger entries.
  Future<PurchaseSaveResult> updatePurchaseHeader(
    String noteId, {
    String? supplierId,
    String? number,
    String? date,
    int? declaredCents,
    int? discountCents,
    String? photoPath,
    bool clearPhotoPath = false,
    String? notes,
    bool clearNotes = false,
  }) async {
    return _db.transaction(() async {
      final existing = await _loadNoteState(noteId);
      _assertNoteNotVoided(existing.note);
      await _assertCampaignOpen(existing.note.campanaId);
      final note = existing.note;

      final nextSupplierId = supplierId != null
          ? _requireNonBlank(supplierId, fieldName: 'supplierId')
          : note.proveedorId;
      final nextNumber = number != null
          ? _requireNonBlank(number, fieldName: 'number', maxLength: 60)
          : note.nroNota;
      final nextDate = date != null
          ? normalizeCanonicalIsoDate(date, fieldName: 'date')
          : note.fecha;
      final nextDeclaredCents = declaredCents ?? note.totalDeclaradoBs;
      if (nextDeclaredCents < 0 ||
          nextDeclaredCents > ScaledDecimal.maxCentsScale2) {
        throw RangeError.range(
          nextDeclaredCents,
          0,
          ScaledDecimal.maxCentsScale2,
          'declaredCents',
        );
      }
      final nextDiscountCents = discountCents ?? note.descuentoGlobalBs;
      if (nextDiscountCents < 0 ||
          nextDiscountCents > ScaledDecimal.maxCentsScale2) {
        throw RangeError.range(
          nextDiscountCents,
          0,
          ScaledDecimal.maxCentsScale2,
          'discountCents',
        );
      }
      final nextPhotoPath = clearPhotoPath
          ? null
          : (photoPath != null
                ? _normalizeOptional(photoPath, fieldName: 'photoPath')
                : note.fotoUrl);
      final nextNotes = clearNotes
          ? null
          : (notes != null
                ? _normalizeOptional(notes, fieldName: 'notes')
                : note.observaciones);

      final now = AppDatabase.nowMicros();
      final updated =
          await (_db.update(
            _db.notasCompra,
          )..where((t) => t.id.equals(noteId))).write(
            NotasCompraCompanion(
              proveedorId: Value(nextSupplierId),
              nroNota: Value(nextNumber),
              fecha: Value(nextDate),
              totalDeclaradoBs: Value(nextDeclaredCents),
              descuentoGlobalBs: Value(nextDiscountCents),
              fotoUrl: Value(nextPhotoPath),
              observaciones: Value(nextNotes),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
            ),
          );
      if (updated == 0) {
        throw StateError('Purchase note not found: $noteId');
      }

      final totals = _calculatePersistedNoteTotals(
        items: existing.items,
        discountCents: nextDiscountCents,
      );
      return PurchaseSaveResult(
        noteId: noteId,
        calculatedCents: totals.grossCents,
        grossCents: totals.grossCents,
        netCents: totals.netCents,
        hasDiscrepancy: hasInvoiceDiscrepancy(
          declaredCents: nextDeclaredCents,
          calculatedCents: totals.grossCents,
        ),
      );
    });
  }

  Future<void> deletePurchase(
    String noteId, {
    bool voidLinkedCashMovement = false,
  }) async {
    await _db.transaction(() async {
      final existing = await _loadNoteState(noteId);
      _assertNoteNotVoided(existing.note);
      await _assertCampaignOpen(existing.note.campanaId);
      if (existing.isPosted) {
        throw StateError(
          'Cannot delete a posted or stock-backed purchase note: $noteId',
        );
      }
      final cashRepo = CashLedgerRepository(_db);
      final linked = await cashRepo.findActiveMovementByOrigin(
        CashOriginTable.purchaseNote,
        noteId,
      );
      if (linked != null) {
        if (!voidLinkedCashMovement) {
          throw StateError(
            'No se puede eliminar esta nota porque tiene un asiento activo en Caja Común. '
            'Anúlalo primero o confirma la anulación conjunta.',
          );
        }
        await cashRepo.voidMovement(
          linked.id,
          reason: 'Nota de compra eliminada (${existing.note.nroNota})',
        );
      }
      final deleted = await (_db.delete(
        _db.notasCompra,
      )..where((t) => t.id.equals(noteId))).go();
      if (deleted == 0) {
        throw StateError('Purchase note not found: $noteId');
      }
    });
  }

  /// Reads a single [PurchaseNoteSummary] using a one-shot query.
  Future<PurchaseNoteSummary?> getPurchaseNoteSummary(String noteId) async {
    final query =
        _db.select(_db.notasCompra).join([
            innerJoin(
              _db.proveedores,
              _db.proveedores.id.equalsExp(_db.notasCompra.proveedorId),
            ),
            leftOuterJoin(
              _db.notaCompraItems,
              _db.notaCompraItems.notaCompraId.equalsExp(_db.notasCompra.id),
            ),
            leftOuterJoin(
              _db.productos,
              _db.productos.id.equalsExp(_db.notaCompraItems.productoId),
            ),
            leftOuterJoin(
              _db.productoAlias,
              _db.productoAlias.productoId.equalsExp(_db.productos.id),
            ),
          ])
          ..where(_db.notasCompra.id.equals(noteId));
    final rows = await query.get();
    final summaries = _mapPurchaseNoteSummaries(rows);
    return summaries.isEmpty ? null : summaries.first;
  }

  Stream<List<PurchaseNoteSummary>> watchPurchaseNotes(String campaignId) {
    final query =
        _db.select(_db.notasCompra).join([
            innerJoin(
              _db.proveedores,
              _db.proveedores.id.equalsExp(_db.notasCompra.proveedorId),
            ),
            leftOuterJoin(
              _db.notaCompraItems,
              _db.notaCompraItems.notaCompraId.equalsExp(_db.notasCompra.id),
            ),
            leftOuterJoin(
              _db.productos,
              _db.productos.id.equalsExp(_db.notaCompraItems.productoId),
            ),
            leftOuterJoin(
              _db.productoAlias,
              _db.productoAlias.productoId.equalsExp(_db.productos.id),
            ),
          ])
          ..where(_db.notasCompra.campanaId.equals(campaignId))
          ..orderBy([
            OrderingTerm.desc(_db.notasCompra.fecha),
            OrderingTerm.desc(_db.notasCompra.nroNota),
            OrderingTerm.asc(_db.notasCompra.id),
          ]);

    return query.watch().map(_mapPurchaseNoteSummaries);
  }

  List<PurchaseNoteSummary> _mapPurchaseNoteSummaries(List<TypedResult> rows) {
    final grouped = <String, _PurchaseNoteGroupBuilder>{};
    for (final row in rows) {
      final note = row.readTable(_db.notasCompra);
      final supplier = row.readTable(_db.proveedores);
      final item = row.readTableOrNull(_db.notaCompraItems);
      final product = row.readTableOrNull(_db.productos);
      final alias = row.readTableOrNull(_db.productoAlias);
      final builder = grouped.putIfAbsent(
        note.id,
        () => _PurchaseNoteGroupBuilder(note: note, supplier: supplier),
      );
      if (item != null) {
        builder.itemsById[item.id] = item;
        final thirdParty = item.terceroNombre?.trim();
        if (thirdParty != null && thirdParty.isNotEmpty) {
          builder.searchTerms.add(thirdParty);
        }
        final itemNotes = item.observaciones?.trim();
        if (itemNotes != null && itemNotes.isNotEmpty) {
          builder.searchTerms.add(itemNotes);
        }
      }
      final canonical = product?.nombreCanonico.trim();
      if (canonical != null && canonical.isNotEmpty) {
        builder.searchTerms.add(canonical);
      }
      final aliasText = alias?.alias.trim();
      if (aliasText != null && aliasText.isNotEmpty) {
        builder.searchTerms.add(aliasText);
      }
    }

    return grouped.values
        .map((builder) {
          final items = builder.itemsById.values.toList(growable: false);
          final totals = _calculatePersistedNoteTotals(
            items: items,
            discountCents: builder.note.descuentoGlobalBs,
          );
          final hasUsdLine =
              builder.note.moneda == PurchaseCurrencies.usd ||
              items.any((item) => item.moneda == PurchaseCurrencies.usd);
          return PurchaseNoteSummary(
            note: builder.note,
            supplier: builder.supplier,
            calculatedCents: totals.grossCents,
            grossCents: totals.grossCents,
            netCents: totals.netCents,
            hasDiscrepancy: hasInvoiceDiscrepancy(
              declaredCents: builder.note.totalDeclaradoBs,
              calculatedCents: totals.grossCents,
            ),
            searchableText: builder.searchTerms.join(' '),
            hasUsdLine: hasUsdLine,
          );
        })
        .toList(growable: false);
  }

  Future<List<NotaCompraItem>> getItems(String noteId) {
    final query = _db.select(_db.notaCompraItems)
      ..where((t) => t.notaCompraId.equals(noteId))
      ..orderBy([(t) => OrderingTerm.asc(t.id)]);
    return query.get();
  }

  Future<void> voidPurchaseNote(
    String noteId, {
    required String reason,
    bool voidLinkedCashMovement = false,
  }) async {
    final cleanReason = _requireNonBlank(
      reason,
      fieldName: 'reason',
      maxLength: 200,
    );
    await _db.transaction(() async {
      final existing = await _loadNoteState(noteId);
      final note = existing.note;
      await _assertCampaignOpen(note.campanaId);
      if (note.anuladoAt != null) {
        throw StateError('Esta nota de compra ya está anulada.');
      }

      final itemIds = existing.items
          .map((item) => item.id)
          .toList(growable: false);
      if (itemIds.isNotEmpty) {
        final payment =
            await (_db.select(_db.terceroAbonos)
                  ..where((t) => t.notaCompraItemId.isIn(itemIds))
                  ..limit(1))
                .getSingleOrNull();
        if (payment != null) {
          throw StateError(
            'No se puede anular esta nota porque tiene abonos de terceros registrados.',
          );
        }

        final linkedLots = await (_db.select(
          _db.lotesStock,
        )..where((t) => t.notaCompraItemId.isIn(itemIds))).get();
        final consumedMessage = await _findConsumedLotUsage(
          linkedLots.map((lot) => lot.id).toList(growable: false),
        );
        if (consumedMessage != null) {
          throw StateError(consumedMessage);
        }

        final cashRepo = CashLedgerRepository(_db);
        final linkedCash = await cashRepo.findActiveMovementByOrigin(
          CashOriginTable.purchaseNote,
          noteId,
        );
        if (linkedCash != null) {
          if (!voidLinkedCashMovement) {
            throw StateError(
              'No se puede anular esta nota porque tiene un asiento activo en Caja Común. '
              'Anúlalo primero o confirma la anulación conjunta.',
            );
          }
          await cashRepo.voidMovement(
            linkedCash.id,
            reason: 'Nota de compra anulada (${note.nroNota}): $cleanReason',
          );
        }

        final now = AppDatabase.nowMicros();
        for (final lot in linkedLots) {
          if (lot.cantidadDisponible <= 0) {
            continue;
          }
          await (_db.update(
            _db.lotesStock,
          )..where((t) => t.id.equals(lot.id))).write(
            LotesStockCompanion(
              cantidadDisponible: const Value(0),
              syncStatus: const Value('PENDING'),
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
                  campanaId: note.campanaId,
                  productoId: lot.productoId,
                  loteStockId: Value(lot.id),
                  tipo: 'DEVOLUCION',
                  cantidadSigned: -lot.cantidadDisponible,
                  costoUnitBs: Value(lot.costoUnitBs),
                  referenciaTabla: const Value('nota_compra_items'),
                  referenciaId: Value(lot.notaCompraItemId),
                  fechaMovimiento: Value(now),
                  observaciones: Value('ANULACION_NOTA: $cleanReason'),
                ),
              );
        }

        for (final item in existing.items) {
          await (_db.update(
            _db.notaCompraItems,
          )..where((t) => t.id.equals(item.id))).write(
            NotaCompraItemsCompanion(
              cantidadDevuelta: Value(item.cantidadComprada),
              estadoEntrega: const Value(PurchaseDeliveryStates.devuelto),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
            ),
          );
        }

        await (_db.update(
          _db.notasCompra,
        )..where((t) => t.id.equals(noteId))).write(
          NotasCompraCompanion(
            motivoAnulacion: Value(cleanReason),
            anuladoAt: Value(now),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );
      } else {
        final cashRepo = CashLedgerRepository(_db);
        final linkedCash = await cashRepo.findActiveMovementByOrigin(
          CashOriginTable.purchaseNote,
          noteId,
        );
        if (linkedCash != null) {
          if (!voidLinkedCashMovement) {
            throw StateError(
              'No se puede anular esta nota porque tiene un asiento activo en Caja Común. '
              'Anúlalo primero o confirma la anulación conjunta.',
            );
          }
          await cashRepo.voidMovement(
            linkedCash.id,
            reason: 'Nota de compra anulada (${note.nroNota}): $cleanReason',
          );
        }
        final now = AppDatabase.nowMicros();
        await (_db.update(
          _db.notasCompra,
        )..where((t) => t.id.equals(noteId))).write(
          NotasCompraCompanion(
            motivoAnulacion: Value(cleanReason),
            anuladoAt: Value(now),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );
      }
    });
  }

  /// Maps each `nota_compra_items.id` in [noteId] whose stock lot has already
  /// been consumed in an application to a human-readable Spanish explanation.
  Future<Map<String, String>> getConsumedItemReasons(String noteId) async {
    final items = await getItems(noteId);
    if (items.isEmpty) {
      return const <String, String>{};
    }
    final itemIds = items.map((i) => i.id).toList(growable: false);
    final lots = await (_db.select(
      _db.lotesStock,
    )..where((t) => t.notaCompraItemId.isIn(itemIds))).get();
    if (lots.isEmpty) {
      return const <String, String>{};
    }
    final itemByLot = <String, String>{
      for (final lot in lots)
        if (lot.notaCompraItemId != null) lot.id: lot.notaCompraItemId!,
    };
    final result = <String, String>{};
    for (final entry in itemByLot.entries) {
      final itemId = entry.value;
      if (result.containsKey(itemId)) {
        continue;
      }
      final reason = await _findConsumedLotUsage([entry.key]);
      if (reason != null) {
        result[itemId] = reason;
      }
    }
    return Map<String, String>.unmodifiable(result);
  }

  /// Returns `nota_compra_items.id` values in [noteId] that have recorded
  /// `tercero_abonos` payments.
  Future<Set<String>> getItemIdsWithThirdPartyPayments(String noteId) async {
    final items = await getItems(noteId);
    if (items.isEmpty) {
      return const <String>{};
    }
    final itemIds = items.map((i) => i.id).toList(growable: false);
    final payments = await (_db.select(
      _db.terceroAbonos,
    )..where((t) => t.notaCompraItemId.isIn(itemIds))).get();
    return Set<String>.unmodifiable(
      payments.map((payment) => payment.notaCompraItemId),
    );
  }

  Future<String> addPurchaseItem(
    String noteId,
    PurchaseLineDraft line, {
    int? exchangeRate,
  }) async {
    return _db.transaction(() async {
      final existing = await _loadNoteState(noteId);
      final note = existing.note;
      _assertNoteNotVoided(note);
      await _assertCampaignOpen(note.campanaId);
      final normalizedLine = _validateDraftLine(
        line,
        defaultCurrency: note.moneda,
      );
      final effectiveRate = exchangeRate ?? note.tipoCambio;
      if (effectiveRate <= 0 || effectiveRate > _maxExchangeRateScale4) {
        throw RangeError.range(
          effectiveRate,
          1,
          _maxExchangeRateScale4,
          'exchangeRate',
        );
      }
      final priceBs = PurchaseDraft.unitPriceBs(
        unitPriceOriginal: normalizedLine.unitPriceOriginal,
        currency: normalizedLine.currency,
        exchangeRate: effectiveRate,
      );
      final now = AppDatabase.nowMicros();
      if (exchangeRate != null && exchangeRate != note.tipoCambio) {
        await (_db.update(
          _db.notasCompra,
        )..where((t) => t.id.equals(note.id))).write(
          NotasCompraCompanion(
            tipoCambio: Value(effectiveRate),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );
      }
      return _insertItemWithOptionalStock(
        noteId: note.id,
        campaignId: note.campanaId,
        noteDate: note.fecha,
        line: normalizedLine,
        unitPriceBs: priceBs,
        now: now,
      );
    });
  }

  Future<void> updatePurchaseItem(
    String itemId,
    PurchaseLineDraft line, {
    int? exchangeRate,
  }) async {
    await _db.transaction(() async {
      final item = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.id.equals(itemId))).getSingleOrNull();
      if (item == null) {
        throw StateError('Purchase item not found: $itemId');
      }
      final note = await (_db.select(
        _db.notasCompra,
      )..where((t) => t.id.equals(item.notaCompraId))).getSingle();
      _assertNoteNotVoided(note);
      await _assertCampaignOpen(note.campanaId);

      if (item.cantidadDevuelta > 0) {
        throw StateError(
          'No se puede editar un ítem que ya tiene devoluciones registradas.',
        );
      }
      final payment =
          await (_db.select(_db.terceroAbonos)
                ..where((t) => t.notaCompraItemId.equals(item.id))
                ..limit(1))
              .getSingleOrNull();
      if (payment != null) {
        throw StateError(
          'No se puede editar un ítem que ya tiene abonos de terceros registrados.',
        );
      }

      final linkedLots = await (_db.select(
        _db.lotesStock,
      )..where((t) => t.notaCompraItemId.equals(item.id))).get();
      final consumedMessage = await _findConsumedLotUsage(
        linkedLots.map((lot) => lot.id).toList(growable: false),
      );
      if (consumedMessage != null) {
        throw StateError(consumedMessage);
      }

      final normalizedLine = _validateDraftLine(
        line,
        defaultCurrency: note.moneda,
      );
      final effectiveRate = exchangeRate ?? note.tipoCambio;
      if (effectiveRate <= 0 || effectiveRate > _maxExchangeRateScale4) {
        throw RangeError.range(
          effectiveRate,
          1,
          _maxExchangeRateScale4,
          'exchangeRate',
        );
      }
      final priceBs = PurchaseDraft.unitPriceBs(
        unitPriceOriginal: normalizedLine.unitPriceOriginal,
        currency: normalizedLine.currency,
        exchangeRate: effectiveRate,
      );
      final now = AppDatabase.nowMicros();

      if (exchangeRate != null && exchangeRate != note.tipoCambio) {
        await (_db.update(
          _db.notasCompra,
        )..where((t) => t.id.equals(note.id))).write(
          NotasCompraCompanion(
            tipoCambio: Value(effectiveRate),
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
          ),
        );
      }

      for (final oldLot in linkedLots) {
        if (oldLot.cantidadDisponible <= 0) {
          continue;
        }
        await (_db.update(
          _db.lotesStock,
        )..where((t) => t.id.equals(oldLot.id))).write(
          LotesStockCompanion(
            cantidadDisponible: const Value(0),
            syncStatus: const Value('PENDING'),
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
                campanaId: note.campanaId,
                productoId: oldLot.productoId,
                loteStockId: Value(oldLot.id),
                tipo: 'DEVOLUCION',
                cantidadSigned: -oldLot.cantidadDisponible,
                costoUnitBs: Value(oldLot.costoUnitBs),
                referenciaTabla: const Value('nota_compra_items'),
                referenciaId: Value(item.id),
                fechaMovimiento: Value(now),
                observaciones: const Value('REVERSA_EDICION_ITEM'),
              ),
            );
      }

      final updated =
          await (_db.update(
            _db.notaCompraItems,
          )..where((t) => t.id.equals(itemId))).write(
            NotaCompraItemsCompanion(
              productoId: Value(normalizedLine.productId),
              cantidadComprada: Value(normalizedLine.quantity),
              precioUnitOrig: Value(normalizedLine.unitPriceOriginal),
              precioUnitBs: Value(priceBs),
              moneda: Value(normalizedLine.currency),
              destino: Value(normalizedLine.destination),
              campanaDestinoId: Value(normalizedLine.destinationCampaignId),
              terceroNombre: Value(normalizedLine.thirdPartyName),
              estadoEntrega: Value(normalizedLine.deliveryState),
              observaciones: Value(normalizedLine.notes),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
            ),
          );
      if (updated == 0) {
        throw StateError('Purchase item not found: $itemId');
      }

      if (_createsCampaignStock(normalizedLine.destination) &&
          normalizedLine.deliveryState == PurchaseDeliveryStates.recibido) {
        await _createStockLotAndPurchaseKardex(
          campaignId: note.campanaId,
          productId: normalizedLine.productId,
          itemId: itemId,
          quantity: normalizedLine.quantity,
          unitCostBs: priceBs,
          date: note.fecha,
          notes: normalizedLine.notes,
          now: now,
        );
      }
    });
  }

  Future<void> deletePurchaseItem(String itemId) async {
    await _db.transaction(() async {
      final item = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.id.equals(itemId))).getSingleOrNull();
      if (item == null) {
        throw StateError('Purchase item not found: $itemId');
      }
      final note = await (_db.select(
        _db.notasCompra,
      )..where((t) => t.id.equals(item.notaCompraId))).getSingle();
      _assertNoteNotVoided(note);
      await _assertCampaignOpen(note.campanaId);
      await _assertItemEditable(item);
      final siblings = await getItems(note.id);
      if (siblings.length <= 1) {
        throw StateError(
          'La nota debe conservar al menos 1 línea. Elimina o anula la nota completa.',
        );
      }

      final deleted = await (_db.delete(
        _db.notaCompraItems,
      )..where((t) => t.id.equals(itemId))).go();
      if (deleted == 0) {
        throw StateError('Purchase item not found: $itemId');
      }
    });
  }

  Stream<List<PurchaseLineSummary>> watchPendingPickup(String campaignId) {
    return _watchLines(
      campaignId: campaignId,
      filter: _db.notaCompraItems.estadoEntrega.equals(
        PurchaseDeliveryStates.porRecoger,
      ),
      orderBy: [
        OrderingTerm.desc(_db.notasCompra.fecha),
        OrderingTerm.asc(_db.notasCompra.nroNota),
        OrderingTerm.asc(_db.productos.nombreCanonico),
        OrderingTerm.asc(_db.notaCompraItems.id),
      ],
    );
  }

  Stream<List<PurchaseLineSummary>> watchReturns(String campaignId) {
    return _watchLines(
      campaignId: campaignId,
      filter:
          _db.notaCompraItems.cantidadDevuelta.isBiggerThanValue(0) |
          _db.notaCompraItems.estadoEntrega.equals(
            PurchaseDeliveryStates.devuelto,
          ),
      orderBy: [
        OrderingTerm.desc(_db.notasCompra.fecha),
        OrderingTerm.asc(_db.notasCompra.nroNota),
        OrderingTerm.asc(_db.productos.nombreCanonico),
        OrderingTerm.asc(_db.notaCompraItems.id),
      ],
    );
  }

  Stream<List<PurchaseLineSummary>> watchThirdPartyReceivables(
    String campaignId,
  ) {
    return _watchLines(
      campaignId: campaignId,
      filter: _db.notaCompraItems.destino.equals(
        PurchaseDestinations.terceroPorCobrar,
      ),
      orderBy: [
        OrderingTerm.desc(_db.notasCompra.fecha),
        OrderingTerm.asc(_db.notaCompraItems.terceroNombre),
        OrderingTerm.asc(_db.productos.nombreCanonico),
        OrderingTerm.asc(_db.notaCompraItems.id),
      ],
    );
  }

  Future<void> markItemAsReceived(String itemId, {String? receivedDate}) async {
    final normalizedDate = receivedDate != null
        ? normalizeCanonicalIsoDate(receivedDate, fieldName: 'receivedDate')
        : null;

    await _db.transaction(() async {
      await _markItemAsReceivedInTx(itemId, normalizedDate: normalizedDate);
    });
  }

  /// Marks multiple pending `POR_RECOGER` purchase items as `RECIBIDO` inside
  /// a single atomic transaction, generating append-only stock lots and Kardex
  /// entries. Returns how many items actually transitioned to `RECIBIDO`.
  Future<int> markItemsAsReceived(
    List<String> itemIds, {
    String? receivedDate,
  }) async {
    final normalizedDate = receivedDate != null
        ? normalizeCanonicalIsoDate(receivedDate, fieldName: 'receivedDate')
        : null;
    final uniqueIds = <String>[
      for (final id in itemIds.toSet())
        if (id.trim().isNotEmpty) id.trim(),
    ];
    if (uniqueIds.isEmpty) {
      return 0;
    }

    return _db.transaction(() async {
      var receivedCount = 0;
      for (final itemId in uniqueIds) {
        final transitioned = await _markItemAsReceivedInTx(
          itemId,
          normalizedDate: normalizedDate,
        );
        if (transitioned) {
          receivedCount++;
        }
      }
      return receivedCount;
    });
  }

  Future<bool> _markItemAsReceivedInTx(
    String itemId, {
    String? normalizedDate,
  }) async {
    final item = await (_db.select(
      _db.notaCompraItems,
    )..where((t) => t.id.equals(itemId))).getSingleOrNull();
    if (item == null) {
      throw StateError('Purchase item not found: $itemId');
    }
    final note = await (_db.select(
      _db.notasCompra,
    )..where((t) => t.id.equals(item.notaCompraId))).getSingle();
    _assertNoteNotVoided(note);
    await _assertCampaignOpen(note.campanaId);

    if (item.estadoEntrega == PurchaseDeliveryStates.recibido) {
      return false;
    }
    if (item.estadoEntrega == PurchaseDeliveryStates.devuelto) {
      throw StateError(
        'Cannot mark a fully returned item as received: $itemId',
      );
    }

    final remaining = ScaledDecimal.safeSubtract(
      item.cantidadComprada,
      item.cantidadDevuelta,
      minValue: 0,
      maxValue: ScaledDecimal.maxQuantityScale4,
    );
    if (remaining <= 0) {
      throw StateError('No remaining quantity to receive for item: $itemId');
    }

    final effectiveDate = normalizedDate ?? note.fecha;
    final now = AppDatabase.nowMicros();

    final updated =
        await (_db.update(_db.notaCompraItems)..where(
              (t) =>
                  t.id.equals(itemId) &
                  t.estadoEntrega.equals(PurchaseDeliveryStates.porRecoger),
            ))
            .write(
              NotaCompraItemsCompanion(
                estadoEntrega: const Value(PurchaseDeliveryStates.recibido),
                syncStatus: const Value('PENDING'),
                updatedAt: Value(now),
              ),
            );
    if (updated == 0) {
      throw StateError('Purchase item state changed concurrently: $itemId');
    }

    if (_createsCampaignStock(item.destino)) {
      final existingOpenLot =
          await (_db.select(_db.lotesStock)..where(
                (t) =>
                    t.notaCompraItemId.equals(itemId) &
                    t.cantidadDisponible.isBiggerThanValue(0),
              ))
              .getSingleOrNull();
      if (existingOpenLot != null) {
        throw StateError(
          'POR_RECOGER ${item.destino} item already has a linked stock lot (${existingOpenLot.id}): $itemId',
        );
      }
      await _createStockLotAndPurchaseKardex(
        campaignId: note.campanaId,
        productId: item.productoId,
        itemId: itemId,
        quantity: remaining,
        unitCostBs: item.precioUnitBs,
        date: effectiveDate,
        notes: item.observaciones,
        now: now,
      );
    }
    return true;
  }

  Future<void> registerReturn(String itemId, {required int quantity}) async {
    if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        quantity,
        1,
        ScaledDecimal.maxQuantityScale4,
        'quantity',
      );
    }

    await _db.transaction(() async {
      final item = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.id.equals(itemId))).getSingleOrNull();
      if (item == null) {
        throw StateError('Purchase item not found: $itemId');
      }
      final note = await (_db.select(
        _db.notasCompra,
      )..where((t) => t.id.equals(item.notaCompraId))).getSingle();
      _assertNoteNotVoided(note);
      await _assertCampaignOpen(note.campanaId);

      final remainingPurchased = ScaledDecimal.safeSubtract(
        item.cantidadComprada,
        item.cantidadDevuelta,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      if (quantity > remainingPurchased) {
        throw StateError(
          'Requested return ($quantity) exceeds remaining purchased quantity ($remainingPurchased)',
        );
      }

      final newReturned = ScaledDecimal.safeAdd(
        item.cantidadDevuelta,
        quantity,
        minValue: 0,
        maxValue: item.cantidadComprada,
      );
      final nextState = newReturned == item.cantidadComprada
          ? PurchaseDeliveryStates.devuelto
          : item.estadoEntrega;
      final now = AppDatabase.nowMicros();

      final stockLot = await _findActiveLotForItem(itemId);
      final isCurrentCampaignReceived =
          item.destino == PurchaseDestinations.campanaActual &&
          item.estadoEntrega == PurchaseDeliveryStates.recibido;
      final isSeedReceived =
          item.destino == PurchaseDestinations.siembraInoculante &&
          item.estadoEntrega == PurchaseDeliveryStates.recibido;
      if (isCurrentCampaignReceived && stockLot == null) {
        throw StateError(
          'Missing stock lot for received current-campaign purchase item: $itemId',
        );
      }
      if (!isCurrentCampaignReceived && !isSeedReceived && stockLot != null) {
        throw StateError(
          'Unexpected stock lot (${stockLot.id}) for ${item.destino}/${item.estadoEntrega} purchase item: $itemId',
        );
      }
      if (stockLot != null) {
        if (quantity > stockLot.cantidadDisponible) {
          throw StateError(
            'Requested return ($quantity) exceeds available lot stock (${stockLot.cantidadDisponible})',
          );
        }
        final nextAvailable = ScaledDecimal.safeSubtract(
          stockLot.cantidadDisponible,
          quantity,
          minValue: 0,
          maxValue: stockLot.cantidadInicial,
        );
        final lotUpdated =
            await (_db.update(_db.lotesStock)..where(
                  (t) =>
                      t.id.equals(stockLot.id) &
                      t.cantidadDisponible.equals(stockLot.cantidadDisponible),
                ))
                .write(
                  LotesStockCompanion(
                    cantidadDisponible: Value(nextAvailable),
                    syncStatus: const Value('PENDING'),
                    updatedAt: Value(now),
                  ),
                );
        if (lotUpdated == 0) {
          throw StateError('Stock lot changed concurrently: ${stockLot.id}');
        }
      }

      final existingNotes = item.observaciones?.trim();
      final kardexNotes = stockLot != null
          ? item.observaciones
          : (existingNotes == null || existingNotes.isEmpty
                ? 'DEVOLUCION_SIN_LOTE: sin ajuste de bodega'
                : 'DEVOLUCION_SIN_LOTE: sin ajuste de bodega | $existingNotes');
      await _db
          .into(_db.movimientosKardex)
          .insert(
            MovimientosKardexCompanion.insert(
              id: AppDatabase.newId(),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              campanaId: note.campanaId,
              productoId: item.productoId,
              loteStockId: Value(stockLot?.id),
              tipo: 'DEVOLUCION',
              cantidadSigned: -quantity,
              costoUnitBs: Value(item.precioUnitBs),
              referenciaTabla: const Value('nota_compra_items'),
              referenciaId: Value(item.id),
              fechaMovimiento: Value(now),
              observaciones: Value(kardexNotes),
            ),
          );

      final itemUpdated =
          await (_db.update(_db.notaCompraItems)..where(
                (t) =>
                    t.id.equals(itemId) &
                    t.cantidadDevuelta.equals(item.cantidadDevuelta),
              ))
              .write(
                NotaCompraItemsCompanion(
                  cantidadDevuelta: Value(newReturned),
                  estadoEntrega: Value(nextState),
                  syncStatus: const Value('PENDING'),
                  updatedAt: Value(now),
                ),
              );
      if (itemUpdated == 0) {
        throw StateError('Purchase item changed concurrently: $itemId');
      }
    });
  }

  /// Reverts a previously registered partial or total return on [itemId]
  /// using an append-only positive `DEVOLUCION` row in `movimientos_kardex`.
  ///
  /// Does not modify `caja_movimientos` automatically.
  Future<void> revertReturn(
    String itemId, {
    required int quantity,
    required String reason,
    String? restoreDeliveryState,
  }) async {
    if (quantity <= 0 || quantity > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        quantity,
        1,
        ScaledDecimal.maxQuantityScale4,
        'quantity',
      );
    }
    final cleanReason = _requireNonBlank(
      reason,
      fieldName: 'reason',
      maxLength: 200,
    );
    if (restoreDeliveryState != null &&
        restoreDeliveryState != PurchaseDeliveryStates.recibido &&
        restoreDeliveryState != PurchaseDeliveryStates.porRecoger) {
      throw ArgumentError.value(
        restoreDeliveryState,
        'restoreDeliveryState',
        'Must be RECIBIDO or POR_RECOGER',
      );
    }

    await _db.transaction(() async {
      final item = await (_db.select(
        _db.notaCompraItems,
      )..where((t) => t.id.equals(itemId))).getSingleOrNull();
      if (item == null) {
        throw StateError('Purchase item not found: $itemId');
      }
      final note = await (_db.select(
        _db.notasCompra,
      )..where((t) => t.id.equals(item.notaCompraId))).getSingle();
      _assertNoteNotVoided(note);
      await _assertCampaignOpen(note.campanaId);

      if (item.cantidadDevuelta <= 0 || quantity > item.cantidadDevuelta) {
        throw StateError(
          'La cantidad a revertir supera lo devuelto actualmente en esta línea.',
        );
      }

      final newReturned = ScaledDecimal.safeSubtract(
        item.cantidadDevuelta,
        quantity,
        minValue: 0,
        maxValue: item.cantidadComprada,
      );
      final stockLot = await _findActiveLotForItem(itemId);
      final now = AppDatabase.nowMicros();

      if (stockLot != null) {
        final nextAvailableBig =
            BigInt.from(stockLot.cantidadDisponible) + BigInt.from(quantity);
        if (nextAvailableBig > BigInt.from(stockLot.cantidadInicial)) {
          throw StateError(
            'La reversa supera la cantidad inicial del lote de stock.',
          );
        }
        final nextAvailable = ScaledDecimal.safeAdd(
          stockLot.cantidadDisponible,
          quantity,
          minValue: 0,
          maxValue: stockLot.cantidadInicial,
        );
        final lotUpdated =
            await (_db.update(_db.lotesStock)..where(
                  (t) =>
                      t.id.equals(stockLot.id) &
                      t.cantidadDisponible.equals(stockLot.cantidadDisponible),
                ))
                .write(
                  LotesStockCompanion(
                    cantidadDisponible: Value(nextAvailable),
                    syncStatus: const Value('PENDING'),
                    updatedAt: Value(now),
                  ),
                );
        if (lotUpdated == 0) {
          throw StateError('Stock lot changed concurrently: ${stockLot.id}');
        }
      }

      final kardexNotes = stockLot != null
          ? 'REVERSA_DEVOLUCION: $cleanReason'
          : 'REVERSA_DEVOLUCION_SIN_LOTE: $cleanReason';
      await _db
          .into(_db.movimientosKardex)
          .insert(
            MovimientosKardexCompanion.insert(
              id: AppDatabase.newId(),
              syncStatus: const Value('PENDING'),
              updatedAt: Value(now),
              campanaId: note.campanaId,
              productoId: item.productoId,
              loteStockId: Value(stockLot?.id),
              tipo: 'DEVOLUCION',
              cantidadSigned: quantity,
              costoUnitBs: Value(item.precioUnitBs),
              referenciaTabla: const Value('nota_compra_items'),
              referenciaId: Value(item.id),
              fechaMovimiento: Value(now),
              observaciones: Value(kardexNotes),
            ),
          );

      final String nextState;
      if (item.estadoEntrega == PurchaseDeliveryStates.devuelto &&
          newReturned < item.cantidadComprada) {
        if (stockLot != null) {
          nextState = PurchaseDeliveryStates.recibido;
        } else if (_createsCampaignStock(item.destino)) {
          nextState = PurchaseDeliveryStates.porRecoger;
        } else {
          nextState = restoreDeliveryState ?? PurchaseDeliveryStates.recibido;
        }
      } else {
        nextState = item.estadoEntrega;
      }

      final itemUpdated =
          await (_db.update(_db.notaCompraItems)..where(
                (t) =>
                    t.id.equals(itemId) &
                    t.cantidadDevuelta.equals(item.cantidadDevuelta),
              ))
              .write(
                NotaCompraItemsCompanion(
                  cantidadDevuelta: Value(newReturned),
                  estadoEntrega: Value(nextState),
                  syncStatus: const Value('PENDING'),
                  updatedAt: Value(now),
                ),
              );
      if (itemUpdated == 0) {
        throw StateError('Purchase item changed concurrently: $itemId');
      }
    });
  }

  /// Resolves the active `lotes_stock` row for [itemId], excluding historical
  /// lots that were closed by `REVERSA_EDICION_ITEM` or `ANULACION_NOTA:` in
  /// `movimientos_kardex` so v1.0.3 edits never hijack return/revert ops.
  Future<LoteStock?> _findActiveLotForItem(String itemId) async {
    final linkedLots =
        await (_db.select(_db.lotesStock)
              ..where((t) => t.notaCompraItemId.equals(itemId))
              ..orderBy([
                (t) => OrderingTerm.desc(t.createdAt),
                (t) => OrderingTerm.desc(t.id),
              ]))
            .get();
    if (linkedLots.isEmpty) {
      return null;
    }
    final lotIds = linkedLots.map((lot) => lot.id).toList(growable: false);
    final reversalRows =
        await (_db.select(_db.movimientosKardex)..where(
              (t) =>
                  t.loteStockId.isIn(lotIds) &
                  t.tipo.equals('DEVOLUCION') &
                  (t.observaciones.equals('REVERSA_EDICION_ITEM') |
                      t.observaciones.like('ANULACION_NOTA:%')),
            ))
            .get();
    final reversedLotIds = <String>{
      for (final row in reversalRows)
        if (row.loteStockId != null) row.loteStockId!,
    };
    for (final lot in linkedLots) {
      if (!reversedLotIds.contains(lot.id)) {
        return lot;
      }
    }
    return null;
  }

  Stream<List<PurchaseLineSummary>> _watchLines({
    required String campaignId,
    required Expression<bool> filter,
    required List<OrderingTerm> orderBy,
  }) {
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
                filter,
          )
          ..orderBy(orderBy);

    return query.watch().map(
      (rows) => rows
          .map(
            (row) => PurchaseLineSummary(
              note: row.readTable(_db.notasCompra),
              item: row.readTable(_db.notaCompraItems),
              product: row.readTable(_db.productos),
              supplier: row.readTable(_db.proveedores),
            ),
          )
          .toList(growable: false),
    );
  }

  Future<String> _insertItemWithOptionalStock({
    required String noteId,
    required String campaignId,
    required String noteDate,
    required _NormalizedLineDraft line,
    required int unitPriceBs,
    required int now,
  }) async {
    final itemId = AppDatabase.newId();
    await _db
        .into(_db.notaCompraItems)
        .insert(
          NotaCompraItemsCompanion.insert(
            id: itemId,
            syncStatus: const Value('PENDING'),
            updatedAt: Value(now),
            notaCompraId: noteId,
            productoId: line.productId,
            cantidadComprada: line.quantity,
            precioUnitOrig: line.unitPriceOriginal,
            precioUnitBs: unitPriceBs,
            moneda: Value(line.currency),
            destino: Value(line.destination),
            campanaDestinoId: Value(line.destinationCampaignId),
            terceroNombre: Value(line.thirdPartyName),
            estadoEntrega: Value(line.deliveryState),
            observaciones: Value(line.notes),
          ),
        );

    if (_createsCampaignStock(line.destination) &&
        line.deliveryState == PurchaseDeliveryStates.recibido) {
      await _createStockLotAndPurchaseKardex(
        campaignId: campaignId,
        productId: line.productId,
        itemId: itemId,
        quantity: line.quantity,
        unitCostBs: unitPriceBs,
        date: noteDate,
        notes: line.notes,
        now: now,
      );
    }

    return itemId;
  }

  Future<void> _createStockLotAndPurchaseKardex({
    required String campaignId,
    required String productId,
    required String itemId,
    required int quantity,
    required int unitCostBs,
    required String date,
    required String? notes,
    required int now,
  }) async {
    final lotId = AppDatabase.newId();
    await _db
        .into(_db.lotesStock)
        .insert(
          LotesStockCompanion.insert(
            id: lotId,
            syncStatus: const Value('PENDING'),
            campanaId: campaignId,
            productoId: productId,
            notaCompraItemId: Value(itemId),
            esPrepagado: const Value(0),
            propietarioProductorId: const Value(null),
            cantidadInicial: quantity,
            cantidadDisponible: quantity,
            costoUnitBs: unitCostBs,
            fechaIngreso: date,
            observaciones: Value(notes),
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
            campanaId: campaignId,
            productoId: productId,
            loteStockId: Value(lotId),
            tipo: 'COMPRA',
            cantidadSigned: quantity,
            costoUnitBs: Value(unitCostBs),
            referenciaTabla: const Value('nota_compra_items'),
            referenciaId: Value(itemId),
            fechaMovimiento: Value(now),
            observaciones: Value(notes),
          ),
        );
  }

  Future<_NotePostingState> _loadNoteState(String noteId) async {
    final note = await (_db.select(
      _db.notasCompra,
    )..where((t) => t.id.equals(noteId))).getSingleOrNull();
    if (note == null) {
      throw StateError('Purchase note not found: $noteId');
    }

    final items = await getItems(noteId);
    if (items.isEmpty) {
      return _NotePostingState(note: note, items: items, isPosted: false);
    }

    final itemIds = items.map((item) => item.id).toList(growable: false);
    final linkedLots = await (_db.select(
      _db.lotesStock,
    )..where((t) => t.notaCompraItemId.isIn(itemIds))).get();
    final linkedKardex =
        await (_db.select(_db.movimientosKardex)..where(
              (t) =>
                  t.referenciaTabla.equals('nota_compra_items') &
                  t.referenciaId.isIn(itemIds),
            ))
            .get();

    final linkedPayment =
        await (_db.select(_db.terceroAbonos)
              ..where((t) => t.notaCompraItemId.isIn(itemIds))
              ..limit(1))
            .getSingleOrNull();
    final hasPostedItem = items.any(
      (item) =>
          item.estadoEntrega != PurchaseDeliveryStates.porRecoger ||
          item.cantidadDevuelta > 0,
    );

    return _NotePostingState(
      note: note,
      items: items,
      isPosted:
          linkedLots.isNotEmpty ||
          linkedKardex.isNotEmpty ||
          linkedPayment != null ||
          hasPostedItem,
    );
  }

  Future<void> _assertItemEditable(NotaCompraItem item) async {
    final payment =
        await (_db.select(_db.terceroAbonos)
              ..where((t) => t.notaCompraItemId.equals(item.id))
              ..limit(1))
            .getSingleOrNull();
    if (payment != null) {
      throw StateError(
        'Cannot modify or delete a purchase item with third-party payments: ${item.id}',
      );
    }
    if (item.estadoEntrega != PurchaseDeliveryStates.porRecoger ||
        item.cantidadDevuelta > 0) {
      throw StateError(
        'Cannot modify or delete a received/returned purchase item: ${item.id}',
      );
    }
    final linkedLot = await (_db.select(
      _db.lotesStock,
    )..where((t) => t.notaCompraItemId.equals(item.id))).getSingleOrNull();
    if (linkedLot != null) {
      throw StateError(
        'Cannot modify or delete a stock-backed purchase item: ${item.id}',
      );
    }
    final linkedKardex =
        await (_db.select(_db.movimientosKardex)..where(
              (t) =>
                  t.referenciaTabla.equals('nota_compra_items') &
                  t.referenciaId.equals(item.id),
            ))
            .get();
    if (linkedKardex.isNotEmpty) {
      throw StateError(
        'Cannot modify or delete a purchase item with kardex history: ${item.id}',
      );
    }
  }

  void _assertPostedHeaderUpdateSafe({
    required _NotePostingState existing,
    required _NormalizedHeader header,
    required List<_NormalizedLineDraft> lines,
  }) {
    final note = existing.note;
    if (header.campaignId != note.campanaId ||
        header.currency != note.moneda ||
        header.exchangeRate != note.tipoCambio) {
      throw StateError(
        'Cannot change campaign, currency, or exchange rate on a posted purchase note: ${note.id}',
      );
    }
    if (lines.length != existing.items.length) {
      throw StateError(
        'Cannot add or remove lines on a posted purchase note: ${note.id}',
      );
    }
    for (var i = 0; i < existing.items.length; i++) {
      final item = existing.items[i];
      final line = lines[i];
      if (line.productId != item.productoId ||
          line.quantity != item.cantidadComprada ||
          line.unitPriceOriginal != item.precioUnitOrig ||
          line.currency != item.moneda ||
          line.destination != item.destino ||
          line.deliveryState != item.estadoEntrega ||
          line.destinationCampaignId != item.campanaDestinoId ||
          line.thirdPartyName != item.terceroNombre ||
          line.notes != item.observaciones) {
        throw StateError(
          'Cannot redefine posted line items on purchase note ${note.id}; use registerReturn for stock adjustments.',
        );
      }
    }
  }

  _PersistedNoteTotals _calculatePersistedNoteTotals({
    required List<NotaCompraItem> items,
    required int discountCents,
  }) {
    var grossSubtotalCents = 0;
    var netSubtotalCents = 0;
    for (final item in items) {
      final grossLineCents = PurchaseDraft.lineSubtotalCents(
        netQuantity: item.cantidadComprada,
        unitPriceBs: item.precioUnitBs,
      );
      grossSubtotalCents = ScaledDecimal.safeAdd(
        grossSubtotalCents,
        grossLineCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );

      final netQuantity = ScaledDecimal.safeSubtract(
        item.cantidadComprada,
        item.cantidadDevuelta,
        minValue: 0,
        maxValue: ScaledDecimal.maxQuantityScale4,
      );
      final netLineCents =
          item.subtotalNetoBs ??
          PurchaseDraft.lineSubtotalCents(
            netQuantity: netQuantity,
            unitPriceBs: item.precioUnitBs,
          );
      netSubtotalCents = ScaledDecimal.safeAdd(
        netSubtotalCents,
        netLineCents,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
    }
    final grossCents = ScaledDecimal.safeSubtract(
      grossSubtotalCents,
      discountCents,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    final netCents = ScaledDecimal.safeSubtract(
      netSubtotalCents,
      discountCents,
      minValue: -ScaledDecimal.maxCentsScale2,
      maxValue: ScaledDecimal.maxCentsScale2,
    );
    return _PersistedNoteTotals(grossCents: grossCents, netCents: netCents);
  }

  _NormalizedHeader _validateHeader(PurchaseDraft draft) {
    final campaignId = _requireNonBlank(
      draft.campaignId,
      fieldName: 'campaignId',
    );
    final supplierId = _requireNonBlank(
      draft.supplierId,
      fieldName: 'supplierId',
    );
    final number = _requireNonBlank(
      draft.number,
      fieldName: 'number',
      maxLength: 60,
    );
    final date = normalizeCanonicalIsoDate(draft.date, fieldName: 'date');
    final currency = draft.currency.trim().toUpperCase();
    if (!PurchaseCurrencies.values.contains(currency)) {
      throw ArgumentError.value(
        draft.currency,
        'currency',
        'Must be BOB or USD',
      );
    }
    if (draft.exchangeRate <= 0 ||
        draft.exchangeRate > _maxExchangeRateScale4) {
      throw RangeError.range(
        draft.exchangeRate,
        1,
        _maxExchangeRateScale4,
        'exchangeRate',
      );
    }
    if (draft.declaredCents < 0 ||
        draft.declaredCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        draft.declaredCents,
        0,
        ScaledDecimal.maxCentsScale2,
        'declaredCents',
      );
    }
    if (draft.discountCents < 0 ||
        draft.discountCents > ScaledDecimal.maxCentsScale2) {
      throw RangeError.range(
        draft.discountCents,
        0,
        ScaledDecimal.maxCentsScale2,
        'discountCents',
      );
    }

    return _NormalizedHeader(
      campaignId: campaignId,
      supplierId: supplierId,
      number: number,
      date: date,
      currency: currency,
      exchangeRate: draft.exchangeRate,
      declaredCents: draft.declaredCents,
      discountCents: draft.discountCents,
      photoPath: _normalizeOptional(draft.photoPath, fieldName: 'photoPath'),
      notes: _normalizeOptional(draft.notes, fieldName: 'notes'),
    );
  }

  _NormalizedLineDraft _validateDraftLine(
    PurchaseLineDraft line, {
    required String defaultCurrency,
    bool allowDevuelto = false,
  }) {
    final productId = _requireNonBlank(line.productId, fieldName: 'productId');
    final currency = (line.currency ?? defaultCurrency).trim().toUpperCase();
    if (!PurchaseCurrencies.values.contains(currency)) {
      throw ArgumentError.value(
        line.currency ?? defaultCurrency,
        'currency',
        'Must be BOB or USD',
      );
    }
    if (line.quantity <= 0 || line.quantity > ScaledDecimal.maxQuantityScale4) {
      throw RangeError.range(
        line.quantity,
        1,
        ScaledDecimal.maxQuantityScale4,
        'quantity',
      );
    }
    if (line.unitPriceOriginal < 0 ||
        line.unitPriceOriginal > ScaledDecimal.maxPriceScale4) {
      throw RangeError.range(
        line.unitPriceOriginal,
        0,
        ScaledDecimal.maxPriceScale4,
        'unitPriceOriginal',
      );
    }
    final destination = line.destination.trim();
    if (!PurchaseDestinations.values.contains(destination)) {
      throw ArgumentError.value(
        line.destination,
        'destination',
        'Invalid purchase line destination',
      );
    }
    final deliveryState = line.deliveryState.trim();
    final isAllowedState =
        deliveryState == PurchaseDeliveryStates.recibido ||
        deliveryState == PurchaseDeliveryStates.porRecoger ||
        (allowDevuelto && deliveryState == PurchaseDeliveryStates.devuelto);
    if (!isAllowedState) {
      throw ArgumentError.value(
        line.deliveryState,
        'deliveryState',
        'Draft line deliveryState must be RECIBIDO or POR_RECOGER',
      );
    }

    final thirdPartyName = _normalizeOptional(
      line.thirdPartyName,
      fieldName: 'thirdPartyName',
      maxLength: 120,
    );
    if (destination == PurchaseDestinations.terceroPorCobrar &&
        thirdPartyName == null) {
      throw ArgumentError.value(
        line.thirdPartyName,
        'thirdPartyName',
        'Non-blank thirdPartyName is required for TERCERO_POR_COBRAR',
      );
    }

    return _NormalizedLineDraft(
      productId: productId,
      quantity: line.quantity,
      unitPriceOriginal: line.unitPriceOriginal,
      currency: currency,
      destination: destination,
      deliveryState: deliveryState,
      destinationCampaignId: _normalizeOptional(
        line.destinationCampaignId,
        fieldName: 'destinationCampaignId',
      ),
      thirdPartyName: destination == PurchaseDestinations.terceroPorCobrar
          ? thirdPartyName
          : null,
      notes: _normalizeOptional(line.notes, fieldName: 'notes'),
    );
  }

  void _assertNoteNotVoided(NotaCompra note) {
    if (note.anuladoAt != null) {
      throw StateError(
        'Esta nota de compra fue anulada (${note.nroNota}) y no admite cambios.',
      );
    }
  }

  Future<String?> _findConsumedLotUsage(List<String> lotIds) async {
    if (lotIds.isEmpty) {
      return null;
    }
    final placeholders = List<String>.filled(lotIds.length, '?').join(', ');
    final sql = '''
SELECT
  a.nombre_etapa AS stage_name,
  p.nombre AS producer_name
FROM aplicacion_item_consumos aic
INNER JOIN aplicacion_items ai ON ai.id = aic.aplicacion_item_id
INNER JOIN aplicaciones a ON a.id = ai.aplicacion_id
INNER JOIN campana_lotes cl ON cl.id = a.campana_lote_id
INNER JOIN productores p ON p.id = cl.productor_id
WHERE aic.lote_stock_id IN ($placeholders)
LIMIT 1
''';
    final row = await _db
        .customSelect(
          sql,
          variables: lotIds.map(Variable.withString).toList(growable: false),
        )
        .getSingleOrNull();
    if (row == null) {
      return null;
    }
    final stageName = row.read<String>('stage_name');
    final producerName = row.read<String>('producer_name');
    return 'Este ítem ya fue usado en la aplicación "$stageName" ($producerName). '
        'Anula primero esa línea en Aplicaciones para poder modificar o anular esta compra.';
  }

  Future<void> _assertCampaignOpen(String campaignId) async {
    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('Campaign not found: $campaignId');
    }
    if (campaign.estado == CampanaEstados.cerrada) {
      throw StateError(
        'Closed campaign does not allow purchase modifications: $campaignId',
      );
    }
  }

  bool _createsCampaignStock(String destination) {
    return destination == PurchaseDestinations.campanaActual ||
        destination == PurchaseDestinations.siembraInoculante;
  }

  String _requireNonBlank(
    String value, {
    required String fieldName,
    int? maxLength,
  }) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(value, fieldName, 'Must not be blank');
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw ArgumentError.value(
        value,
        fieldName,
        'Must be at most $maxLength characters',
      );
    }
    return trimmed;
  }

  String? _normalizeOptional(
    String? value, {
    required String fieldName,
    int? maxLength,
  }) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    if (maxLength != null && trimmed.length > maxLength) {
      throw ArgumentError.value(
        value,
        fieldName,
        'Must be at most $maxLength characters',
      );
    }
    return trimmed;
  }
}
