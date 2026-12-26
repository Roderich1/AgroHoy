import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late CampanasRepository campanasRepo;
  late CatalogoRepository catalogoRepo;
  late ComprasRepository comprasRepo;
  late InventarioRepository inventarioRepo;

  late String campaignId;
  late String futureCampaignId;
  late String producerAId;
  late String producerBId;
  late String supplierId;
  late String productAId;
  late String productBId;
  late String productCId;
  late String productDId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    campanasRepo = CampanasRepository(db);
    catalogoRepo = CatalogoRepository(db);
    comprasRepo = ComprasRepository(db);
    inventarioRepo = InventarioRepository(db);

    campaignId = await campanasRepo.createCampana(
      nombre: 'Invierno 2026',
      estado: 'ACTIVA',
      fechaInicio: '2026-05-01',
    );
    futureCampaignId = await campanasRepo.createCampana(
      nombre: 'Verano 26/27',
      estado: 'PLANIFICADA',
      fechaInicio: '2026-11-01',
    );
    producerAId = await campanasRepo.createProductor(nombre: 'Productor A');
    producerBId = await campanasRepo.createProductor(nombre: 'Productor B');
    supplierId = await comprasRepo.createSupplier(
      name: 'Agropecuaria Salinas',
      phone: '70001234',
    );
    productAId = await catalogoRepo.createProducto(
      nombreCanonico: 'Glifosato 480 SL',
      unidad: 'L',
      categoria: 'HERBICIDA',
    );
    productBId = await catalogoRepo.createProducto(
      nombreCanonico: 'Glifosato Reserva',
      unidad: 'L',
      categoria: 'HERBICIDA',
    );
    productCId = await catalogoRepo.createProducto(
      nombreCanonico: 'Oberon',
      unidad: 'L',
      categoria: 'INSECTICIDA',
    );
    productDId = await catalogoRepo.createProducto(
      nombreCanonico: 'Inoculante Soya',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );
  });

  tearDown(() async => db.close());

  test('mixed note with all 4 destinations creates stock lots only for CAMPANA_ACTUAL and SIEMBRA_INOCULANTE', () async {
    final result = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-001',
        date: '2026-05-10',
        declaredCents: 100000,
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 100000, // 10 L
            unitPriceOriginal: 500000, // 50.0000 Bs
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
          PurchaseLineDraft(
            productId: productBId,
            quantity: 200000,
            unitPriceOriginal: 100000,
            destination: PurchaseDestinations.campanaFutura,
            destinationCampaignId: futureCampaignId,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
          PurchaseLineDraft(
            productId: productCId,
            quantity: 50000,
            unitPriceOriginal: 400000,
            destination: PurchaseDestinations.terceroPorCobrar,
            thirdPartyName: '  Ing. Perez  ',
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
          PurchaseLineDraft(
            productId: productDId,
            quantity: 30000,
            unitPriceOriginal: 333333,
            destination: PurchaseDestinations.siembraInoculante,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
        ],
      ),
    );

    final items = await comprasRepo.getItems(result.noteId);
    expect(items, hasLength(4));

    final lots = await db.select(db.lotesStock).get();
    expect(lots, hasLength(2));
    final lotByProduct = {for (final lot in lots) lot.productoId: lot};
    expect(lotByProduct.keys, equals({productAId, productDId}));
    expect(lotByProduct[productAId]!.cantidadInicial, 100000);
    expect(lotByProduct[productAId]!.cantidadDisponible, 100000);
    expect(lotByProduct[productAId]!.esPrepagado, 0);
    expect(lotByProduct[productDId]!.cantidadInicial, 30000);
    expect(lotByProduct[productDId]!.cantidadDisponible, 30000);
    expect(lotByProduct[productDId]!.esPrepagado, 0);

    final kardex = await db.select(db.movimientosKardex).get();
    expect(kardex, hasLength(2));
    expect(
      kardex.every((entry) => entry.tipo == KardexMovementTypes.compra),
      isTrue,
    );
    final kardexByProduct = {
      for (final entry in kardex) entry.productoId: entry,
    };
    expect(kardexByProduct[productAId]!.cantidadSigned, 100000);
    expect(
      kardexByProduct[productAId]!.loteStockId,
      lotByProduct[productAId]!.id,
    );
    expect(kardexByProduct[productDId]!.cantidadSigned, 30000);
    expect(
      kardexByProduct[productDId]!.loteStockId,
      lotByProduct[productDId]!.id,
    );

    final thirdParty = await comprasRepo
        .watchThirdPartyReceivables(campaignId)
        .first;
    expect(thirdParty, hasLength(1));
    expect(thirdParty.single.item.terceroNombre, 'Ing. Perez');
    expect(thirdParty.single.product.id, productCId);
  });

  test('USD conversion 10 units * 1.2345 * 6.9600 = 85.92 Bs vs declared 86.43 Bs flags non-blocking +0.51 alert', () async {
    final draft = PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'FAC-USD-1',
      date: '2026-05-11',
      currency: PurchaseCurrencies.usd,
      exchangeRate: 69600, // 6.9600
      declaredCents: 8643, // 86.43 Bs
      lines: [
        PurchaseLineDraft(
          productId: productAId,
          quantity: 100000, // 10.0000
          unitPriceOriginal: 12345, // 1.2345 USD
        ),
      ],
    );

    final preview = PurchaseDraft.calculatePreview(draft);
    expect(preview.lines.single.unitPriceBs, 85921);
    expect(preview.calculatedCents, 8592);
    expect(preview.discrepancyCents, 51);
    expect(preview.hasDiscrepancy, isTrue);

    final saved = await comprasRepo.createPurchase(draft);
    expect(saved.calculatedCents, 8592);
    expect(saved.hasDiscrepancy, isTrue);

    final summaries = await comprasRepo.watchPurchaseNotes(campaignId).first;
    expect(summaries, hasLength(1));
    expect(summaries.single.calculatedCents, 8592);
    expect(summaries.single.discrepancyCents, 51);
    expect(summaries.single.hasDiscrepancy, isTrue);

    final auditRow = await db.select(db.vAuditoriaNotasCompra).getSingle();
    expect(auditRow.totalBrutoCalculadoBs, 8592);
    expect(auditRow.totalNetoCalculadoBs, 8592);
    expect(auditRow.totalCalculadoBs, 8592);
    expect(auditRow.diferenciaBs, 51);

    // Strict >50 cents check: 50 cents difference does not trigger discrepancy.
    final exactBoundaryPreview = PurchaseDraft.calculatePreview(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-USD-2',
        date: '2026-05-11',
        currency: PurchaseCurrencies.usd,
        exchangeRate: 69600,
        declaredCents: 8642, // +0.50 Bs
        lines: draft.lines,
      ),
    );
    expect(exactBoundaryPreview.discrepancyCents, 50);
    expect(exactBoundaryPreview.hasDiscrepancy, isFalse);
  });

  test('POR_RECOGER -> RECIBIDO is idempotent and creates exactly one stock lot for CAMPANA_ACTUAL only', () async {
    final saved = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-PEND-1',
        date: '2026-05-12',
        declaredCents: 40000,
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 50000, // 5 L
            unitPriceOriginal: 800000, // 80.00 Bs
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.porRecoger,
          ),
          PurchaseLineDraft(
            productId: productBId,
            quantity: 20000,
            unitPriceOriginal: 100000,
            destination: PurchaseDestinations.campanaFutura,
            destinationCampaignId: futureCampaignId,
            deliveryState: PurchaseDeliveryStates.porRecoger,
          ),
        ],
      ),
    );

    expect(await db.select(db.lotesStock).get(), isEmpty);
    final pendingBefore = await comprasRepo
        .watchPendingPickup(campaignId)
        .first;
    expect(pendingBefore, hasLength(2));

    final items = await comprasRepo.getItems(saved.noteId);
    final currentItem = items.firstWhere((i) => i.productoId == productAId);
    final futureItem = items.firstWhere((i) => i.productoId == productBId);

    await comprasRepo.markItemAsReceived(
      currentItem.id,
      receivedDate: '2026-05-15',
    );
    // Calling again is idempotent: no duplicate stock lot or kardex.
    await comprasRepo.markItemAsReceived(
      currentItem.id,
      receivedDate: '2026-05-16',
    );
    await comprasRepo.markItemAsReceived(
      futureItem.id,
      receivedDate: '2026-05-15',
    );

    final lots = await db.select(db.lotesStock).get();
    expect(lots, hasLength(1));
    expect(lots.single.notaCompraItemId, currentItem.id);
    expect(lots.single.fechaIngreso, '2026-05-15');
    expect(lots.single.cantidadInicial, 50000);

    final kardex = await db.select(db.movimientosKardex).get();
    expect(kardex, hasLength(1));
    expect(kardex.single.tipo, KardexMovementTypes.compra);

    expect(await comprasRepo.watchPendingPickup(campaignId).first, isEmpty);
  });

  test('partial return updates net purchased quantity, stock, audit view, and appends negative DEVOLUCION; over-available fails atomically', () async {
    final saved = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-RET-1',
        date: '2026-05-13',
        declaredCents: 80000, // 800.00 Bs
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 100000, // 10 L
            unitPriceOriginal: 800000, // 80.00 Bs
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
        ],
      ),
    );

    final item = (await comprasRepo.getItems(saved.noteId)).single;
    final lot = await db.select(db.lotesStock).getSingle();

    // Partial return of 3 L.
    await comprasRepo.registerReturn(item.id, quantity: 30000);

    final updatedItem = (await comprasRepo.getItems(saved.noteId)).single;
    expect(updatedItem.cantidadComprada, 100000);
    expect(updatedItem.cantidadDevuelta, 30000);
    expect(updatedItem.estadoEntrega, PurchaseDeliveryStates.recibido);
    expect(updatedItem.subtotalNetoBs, 56000); // 7 * 80.00 = 560.00 Bs

    final lotAfterPartial = await db.select(db.lotesStock).getSingle();
    expect(lotAfterPartial.cantidadInicial, 100000);
    expect(lotAfterPartial.cantidadDisponible, 70000);

    final auditAfterPartial = await db
        .select(db.vAuditoriaNotasCompra)
        .getSingle();
    expect(auditAfterPartial.totalBrutoCalculadoBs, 80000);
    expect(auditAfterPartial.totalNetoCalculadoBs, 56000);
    expect(auditAfterPartial.totalCalculadoBs, 56000);
    expect(auditAfterPartial.diferenciaBs, 0);

    final summaryAfterPartial =
        (await comprasRepo.watchPurchaseNotes(campaignId).first).single;
    expect(summaryAfterPartial.grossCents, 80000);
    expect(summaryAfterPartial.calculatedCents, 80000);
    expect(summaryAfterPartial.netCents, 56000);
    expect(summaryAfterPartial.discrepancyCents, 0);
    expect(summaryAfterPartial.hasDiscrepancy, isFalse);

    final returnsList = await comprasRepo.watchReturns(campaignId).first;
    expect(returnsList, hasLength(1));
    expect(returnsList.single.remainingQuantity, 70000);

    final kardexAfterPartial = await inventarioRepo
        .watchKardex(campaignId, type: KardexMovementTypes.devolucion)
        .first;
    expect(kardexAfterPartial, hasLength(1));
    expect(kardexAfterPartial.single.cantidadSigned, -30000);

    // Simulate 5 L consumed from lot so only 2 L remains available while 7 L remains purchased.
    await (db.update(db.lotesStock)..where((t) => t.id.equals(lot.id))).write(
      const LotesStockCompanion(cantidadDisponible: Value(20000)),
    );

    // Returning 4 L (> 2 L available) must fail atomically with zero changes.
    await expectLater(
      comprasRepo.registerReturn(item.id, quantity: 40000),
      throwsA(isA<StateError>()),
    );

    final itemAfterReject = (await comprasRepo.getItems(saved.noteId)).single;
    expect(itemAfterReject.cantidadDevuelta, 30000);
    final lotAfterReject = await db.select(db.lotesStock).getSingle();
    expect(lotAfterReject.cantidadDisponible, 20000);
    final devolucionesAfterReject = await inventarioRepo
        .watchKardex(campaignId, type: KardexMovementTypes.devolucion)
        .first;
    expect(devolucionesAfterReject, hasLength(1));
  });

  test('initial prepaid balance creates prepaid lot and SALDO_INICIAL kardex and respects layer priority', () async {
    final privateLotId = await inventarioRepo.createInitialBalance(
      campaignId: campaignId,
      productId: productAId,
      quantity: 40000,
      unitCost: 750000,
      date: '2026-05-02',
      ownerProducerId: producerAId,
      notes: 'Arrastre campaña anterior',
    );
    final commonPrepaidLotId = await inventarioRepo.createInitialBalance(
      campaignId: campaignId,
      productId: productAId,
      quantity: 30000,
      unitCost: 700000,
      date: '2026-05-01',
    );
    await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-STD-1',
        date: '2026-05-03',
        declaredCents: 16000,
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 20000,
            unitPriceOriginal: 800000,
          ),
        ],
      ),
    );

    final privateLot = await (db.select(
      db.lotesStock,
    )..where((t) => t.id.equals(privateLotId))).getSingle();
    expect(privateLot.notaCompraItemId, isNull);
    expect(privateLot.esPrepagado, 1);
    expect(privateLot.propietarioProductorId, producerAId);

    final initialKardex = await inventarioRepo
        .watchKardex(
          campaignId,
          productId: productAId,
          type: KardexMovementTypes.saldoInicial,
        )
        .first;
    expect(initialKardex, hasLength(2));
    expect(initialKardex.every((entry) => entry.cantidadSigned > 0), isTrue);

    // Producer A order: private prepaid -> common prepaid -> common paid.
    final layersA = await inventarioRepo
        .watchStockLayers(
          campaignId,
          productId: productAId,
          producerId: producerAId,
        )
        .first;
    expect(layersA, hasLength(3));
    expect(layersA[0].id, privateLotId);
    expect(layersA[1].id, commonPrepaidLotId);
    expect(layersA[2].esPrepagado, 0);

    // Producer B with allowCommonPrepaid=false sees only common paid.
    final layersBNoCommon = await inventarioRepo
        .watchStockLayers(
          campaignId,
          productId: productAId,
          producerId: producerBId,
          allowCommonPrepaid: false,
        )
        .first;
    expect(layersBNoCommon, hasLength(1));
    expect(layersBNoCommon.single.esPrepagado, 0);

    // SQL v2 CHECK rejects paid private lots; warehouse overview excludes paid private.
    await expectLater(
      db
          .into(db.lotesStock)
          .insert(
            LotesStockCompanion.insert(
              id: AppDatabase.newId(),
              campanaId: campaignId,
              productoId: productAId,
              esPrepagado: const Value(0),
              propietarioProductorId: Value(producerBId),
              cantidadInicial: 10000,
              cantidadDisponible: 10000,
              costoUnitBs: 900000,
              fechaIngreso: '2026-05-01',
            ),
          ),
      throwsA(
        predicate<Object>(
          (e) => e.toString().contains('CHECK constraint failed'),
        ),
      ),
    );
    final overviewLayers = await inventarioRepo
        .watchStockLayers(campaignId, productId: productAId)
        .first;
    expect(overviewLayers, hasLength(3));
    expect(
      overviewLayers.any(
        (l) => l.esPrepagado == 0 && l.propietarioProductorId != null,
      ),
      isFalse,
    );
  });

  test('requires non-blank third party and rolls back entire mixed invalid draft atomically', () async {
    await expectLater(
      comprasRepo.createPurchase(
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'FAC-INVALID-1',
          date: '2026-05-14',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: productAId,
              quantity: 10000,
              unitPriceOriginal: 500000,
              destination: PurchaseDestinations.campanaActual,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
            PurchaseLineDraft(
              productId: productCId,
              quantity: 10000,
              unitPriceOriginal: 500000,
              destination: PurchaseDestinations.terceroPorCobrar,
              thirdPartyName: '   ',
            ),
          ],
        ),
      ),
      throwsA(isA<ArgumentError>()),
    );

    expect(await db.select(db.notasCompra).get(), isEmpty);
    expect(await db.select(db.notaCompraItems).get(), isEmpty);
    expect(await db.select(db.lotesStock).get(), isEmpty);
    expect(await db.select(db.movimientosKardex).get(), isEmpty);
  });

  test('protects posted notes from deletion/line rewrites while allowing header metadata edits and pre-posted edits', () async {
    // Pre-posted note can be edited, individual items added/updated/deleted, and deleted.
    final draftNote = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'DRAFT-1',
        date: '2026-05-05',
        declaredCents: 5000,
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 10000,
            unitPriceOriginal: 500000,
            deliveryState: PurchaseDeliveryStates.porRecoger,
          ),
        ],
      ),
    );
    final addedItemId = await comprasRepo.addPurchaseItem(
      draftNote.noteId,
      PurchaseLineDraft(
        productId: productBId,
        quantity: 20000,
        unitPriceOriginal: 100000,
        destination: PurchaseDestinations.campanaFutura,
        deliveryState: PurchaseDeliveryStates.porRecoger,
      ),
    );
    await comprasRepo.updatePurchaseItem(
      addedItemId,
      PurchaseLineDraft(
        productId: productBId,
        quantity: 30000,
        unitPriceOriginal: 100000,
        destination: PurchaseDestinations.campanaFutura,
        deliveryState: PurchaseDeliveryStates.porRecoger,
      ),
    );
    await comprasRepo.deletePurchaseItem(addedItemId);
    await comprasRepo.deletePurchase(draftNote.noteId);
    expect(await db.select(db.notasCompra).get(), isEmpty);

    // Posted note blocks deletion and line mutation, allows header metadata update.
    final postedDraft = PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'POSTED-1',
      date: '2026-05-06',
      declaredCents: 5000,
      lines: [
        PurchaseLineDraft(
          productId: productAId,
          quantity: 10000,
          unitPriceOriginal: 500000,
        ),
      ],
    );
    final posted = await comprasRepo.createPurchase(postedDraft);

    await expectLater(
      comprasRepo.deletePurchase(posted.noteId),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      comprasRepo.updatePurchase(
        posted.noteId,
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'POSTED-1',
          date: '2026-05-06',
          declaredCents: 5000,
          lines: [
            PurchaseLineDraft(
              productId: productAId,
              quantity: 20000, // attempted quantity rewrite
              unitPriceOriginal: 500000,
            ),
          ],
        ),
      ),
      throwsA(isA<StateError>()),
    );

    final updatedHeader = await comprasRepo.updatePurchase(
      posted.noteId,
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'POSTED-1',
        date: '2026-05-06',
        declaredCents: 5600,
        photoPath: '/local/receipt.jpg',
        notes: 'Factura corregida en encabezado',
        lines: postedDraft.lines,
      ),
    );
    expect(updatedHeader.calculatedCents, 5000);
    expect(updatedHeader.hasDiscrepancy, isTrue);
    expect(await db.select(db.lotesStock).get(), hasLength(1));
    expect(await db.select(db.movimientosKardex).get(), hasLength(1));
  });

  test('rejects return on legacy RECIBIDO CAMPANA_ACTUAL item without linked lot and keeps record/ledger unchanged', () async {
    final noteId = AppDatabase.newId();
    final itemId = AppDatabase.newId();
    await db
        .into(db.notasCompra)
        .insert(
          NotasCompraCompanion.insert(
            id: noteId,
            campanaId: campaignId,
            proveedorId: supplierId,
            nroNota: 'FAC-LEGACY-1',
            fecha: '2026-05-15',
            totalDeclaradoBs: 40000,
          ),
        );
    await db
        .into(db.notaCompraItems)
        .insert(
          NotaCompraItemsCompanion.insert(
            id: itemId,
            notaCompraId: noteId,
            productoId: productAId,
            cantidadComprada: 50000,
            precioUnitOrig: 800000,
            precioUnitBs: 800000,
            destino: const Value(PurchaseDestinations.campanaActual),
            estadoEntrega: const Value(PurchaseDeliveryStates.recibido),
          ),
        );

    await expectLater(
      comprasRepo.registerReturn(itemId, quantity: 10000),
      throwsA(isA<StateError>()),
    );

    final item = (await comprasRepo.getItems(noteId)).single;
    expect(item.cantidadDevuelta, 0);
    expect(item.estadoEntrega, PurchaseDeliveryStates.recibido);
    expect(await db.select(db.lotesStock).get(), isEmpty);
    expect(await db.select(db.movimientosKardex).get(), isEmpty);
  });

  test('return on POR_RECOGER line creates no stock lot and appends negative null-lot DEVOLUCION linked to item', () async {
    final saved = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-PEND-RET-1',
        date: '2026-05-16',
        declaredCents: 40000,
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 50000, // 5 L
            unitPriceOriginal: 800000, // 80.00 Bs
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.porRecoger,
            notes: 'Entrega pendiente en galpón',
          ),
        ],
      ),
    );

    final item = (await comprasRepo.getItems(saved.noteId)).single;

    await comprasRepo.registerReturn(item.id, quantity: 20000); // 2 L

    expect(await db.select(db.lotesStock).get(), isEmpty);

    final updatedItem = (await comprasRepo.getItems(saved.noteId)).single;
    expect(updatedItem.cantidadDevuelta, 20000);
    expect(updatedItem.estadoEntrega, PurchaseDeliveryStates.porRecoger);

    final kardex = await db.select(db.movimientosKardex).get();
    expect(kardex, hasLength(1));
    expect(kardex.single.tipo, KardexMovementTypes.devolucion);
    expect(kardex.single.cantidadSigned, -20000);
    expect(kardex.single.loteStockId, isNull);
    expect(kardex.single.costoUnitBs, 800000);
    expect(kardex.single.referenciaTabla, 'nota_compra_items');
    expect(kardex.single.referenciaId, item.id);
    expect(
      kardex.single.observaciones,
      'DEVOLUCION_SIN_LOTE: sin ajuste de bodega | Entrega pendiente en galpón',
    );

    await comprasRepo.markItemAsReceived(item.id, receivedDate: '2026-05-18');

    final receivedItem = (await comprasRepo.getItems(saved.noteId)).single;
    expect(receivedItem.cantidadComprada, 50000);
    expect(receivedItem.cantidadDevuelta, 20000);
    expect(receivedItem.estadoEntrega, PurchaseDeliveryStates.recibido);

    final lots = await db.select(db.lotesStock).get();
    expect(lots, hasLength(1));
    final lot = lots.single;
    expect(lot.notaCompraItemId, item.id);
    expect(lot.cantidadInicial, 30000);
    expect(lot.cantidadDisponible, 30000);

    final kardexAfterReceive = await db.select(db.movimientosKardex).get();
    expect(kardexAfterReceive, hasLength(2));

    final auditReturn = kardexAfterReceive.singleWhere(
      (entry) => entry.loteStockId == null,
    );
    expect(auditReturn.tipo, KardexMovementTypes.devolucion);
    expect(auditReturn.cantidadSigned, -20000);

    final lotLinkedKardex = kardexAfterReceive
        .where((entry) => entry.loteStockId != null)
        .toList();
    expect(lotLinkedKardex, hasLength(1));
    expect(lotLinkedKardex.single.tipo, KardexMovementTypes.compra);
    expect(lotLinkedKardex.single.loteStockId, lot.id);
    final lotLinkedPhysicalQty = lotLinkedKardex.fold<int>(
      0,
      (sum, entry) => sum + entry.cantidadSigned,
    );
    expect(lotLinkedPhysicalQty, 30000);
    expect(lotLinkedPhysicalQty, lot.cantidadDisponible);
  });

  test('commercial discount applies to both gross paper audit and net total after partial return', () async {
    final saved = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-DESC-RET-1',
        date: '2026-05-17',
        declaredCents: 75000, // 800.00 - 50.00 commercial discount
        discountCents: 5000,
        lines: [
          PurchaseLineDraft(
            productId: productAId,
            quantity: 100000, // 10 L
            unitPriceOriginal: 800000, // 80.00 Bs
            destination: PurchaseDestinations.campanaActual,
            deliveryState: PurchaseDeliveryStates.recibido,
          ),
        ],
      ),
    );
    expect(saved.grossCents, 75000);
    expect(saved.netCents, 75000);
    expect(saved.calculatedCents, 75000);
    expect(saved.hasDiscrepancy, isFalse);

    final item = (await comprasRepo.getItems(saved.noteId)).single;
    await comprasRepo.registerReturn(item.id, quantity: 30000);

    final summaryAfterReturn =
        (await comprasRepo.watchPurchaseNotes(campaignId).first).single;
    expect(summaryAfterReturn.grossCents, 75000);
    expect(summaryAfterReturn.calculatedCents, 75000);
    expect(summaryAfterReturn.netCents, 51000);
    expect(summaryAfterReturn.discrepancyCents, 0);
    expect(summaryAfterReturn.hasDiscrepancy, isFalse);

    final headerOk = await comprasRepo.updatePurchaseHeader(
      saved.noteId,
      notes: 'Descuento comercial verificado',
    );
    expect(headerOk.grossCents, 75000);
    expect(headerOk.calculatedCents, 75000);
    expect(headerOk.netCents, 51000);
    expect(headerOk.hasDiscrepancy, isFalse);

    final headerBoundary = await comprasRepo.updatePurchaseHeader(
      saved.noteId,
      declaredCents: 75050,
    );
    expect(headerBoundary.hasDiscrepancy, isFalse);

    final headerDiscrepancy = await comprasRepo.updatePurchaseHeader(
      saved.noteId,
      declaredCents: 75051,
    );
    expect(headerDiscrepancy.grossCents, 75000);
    expect(headerDiscrepancy.netCents, 51000);
    expect(headerDiscrepancy.hasDiscrepancy, isTrue);

    final auditRow = await db.select(db.vAuditoriaNotasCompra).getSingle();
    expect(auditRow.totalBrutoCalculadoBs, 75000);
    expect(auditRow.totalNetoCalculadoBs, 51000);
    expect(auditRow.totalCalculadoBs, 51000);
    expect(auditRow.diferenciaBs, 51);
  });

  test('SIEMBRA_INOCULANTE POR_RECOGER -> partial return -> RECIBIDO creates stock at exact net retained and supports post-receipt stock return', () async {
    final saved = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campaignId,
        supplierId: supplierId,
        number: 'FAC-SEED-1',
        date: '2026-05-18',
        declaredCents: 60000,
        lines: [
          PurchaseLineDraft(
            productId: productDId,
            quantity: 50000, // 5.0000 L
            unitPriceOriginal: 1200000, // 120.00 Bs/L
            destination: PurchaseDestinations.siembraInoculante,
            deliveryState: PurchaseDeliveryStates.porRecoger,
          ),
        ],
      ),
    );

    final item = (await comprasRepo.getItems(saved.noteId)).single;
    await comprasRepo.registerReturn(
      item.id,
      quantity: 20000,
    ); // return 2 L before receipt
    expect(await db.select(db.lotesStock).get(), isEmpty);

    await comprasRepo.markItemAsReceived(item.id, receivedDate: '2026-05-19');
    final lotAfterReceive = await db.select(db.lotesStock).getSingle();
    expect(lotAfterReceive.productoId, productDId);
    expect(lotAfterReceive.cantidadInicial, 30000); // exact net retained 3 L
    expect(lotAfterReceive.cantidadDisponible, 30000);

    // Post-receipt return of 1 L debits the linked stock lot.
    await comprasRepo.registerReturn(item.id, quantity: 10000);
    final lotAfterReturn = await db.select(db.lotesStock).getSingle();
    expect(lotAfterReturn.cantidadDisponible, 20000);

    final devoluciones = await inventarioRepo
        .watchKardex(campaignId, type: KardexMovementTypes.devolucion)
        .first;
    expect(devoluciones, hasLength(2));
    expect(
      devoluciones.any(
        (m) =>
            m.loteStockId == lotAfterReceive.id && m.cantidadSigned == -10000,
      ),
      isTrue,
    );
  });

  test('legacy RECIBIDO SIEMBRA_INOCULANTE lacking stock lot preserves no-lot return semantics without backfilling stock', () async {
    final noteId = AppDatabase.newId();
    final itemId = AppDatabase.newId();
    await db
        .into(db.notasCompra)
        .insert(
          NotasCompraCompanion.insert(
            id: noteId,
            campanaId: campaignId,
            proveedorId: supplierId,
            nroNota: 'FAC-SEED-LEGACY',
            fecha: '2026-05-18',
            totalDeclaradoBs: 50000,
          ),
        );
    await db
        .into(db.notaCompraItems)
        .insert(
          NotaCompraItemsCompanion.insert(
            id: itemId,
            notaCompraId: noteId,
            productoId: productDId,
            cantidadComprada: 50000,
            precioUnitOrig: 1000000,
            precioUnitBs: 1000000,
            destino: const Value(PurchaseDestinations.siembraInoculante),
            estadoEntrega: const Value(PurchaseDeliveryStates.recibido),
          ),
        );

    await comprasRepo.registerReturn(itemId, quantity: 10000);

    final item = (await comprasRepo.getItems(noteId)).single;
    expect(item.cantidadDevuelta, 10000);
    expect(item.estadoEntrega, PurchaseDeliveryStates.recibido);
    expect(await db.select(db.lotesStock).get(), isEmpty);

    final kardex = await db.select(db.movimientosKardex).getSingle();
    expect(kardex.tipo, KardexMovementTypes.devolucion);
    expect(kardex.loteStockId, isNull);
    expect(kardex.cantidadSigned, -10000);
    expect(kardex.observaciones, contains('DEVOLUCION_SIN_LOTE'));
  });
}
