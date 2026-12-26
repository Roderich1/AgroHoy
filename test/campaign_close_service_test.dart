import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicacion_clone_service.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/conciliacion/data/campaign_close_service.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/data/stock_allocation_service.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'blocks closure when any product with stock or movement is uncounted (including 0 theoretical), stale, or has open PENDIENTE_FACTURA',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanasRepo = CampanasRepository(db);
      final catalogoRepo = CatalogoRepository(db);
      final inventarioRepo = InventarioRepository(db);
      final aplicacionesRepo = AplicacionesRepository(db);
      final conciliacionRepo = ConciliacionRepository(db);
      final closeService = CampaignCloseService(db);

      final campId = await campanasRepo.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final prodId = await campanasRepo.createProductor(nombre: 'Productor 1');
      final plotId = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodId,
        nombreLote: 'Lote Norte',
        hectareasScale2: 1000, // 10.00 ha
      );

      final consumedProductId = await catalogoRepo.createProducto(
        nombreCanonico: 'Paraquat 200 SL',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final stockedProductId = await catalogoRepo.createProducto(
        nombreCanonico: 'Glifosato 480 SL',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );

      // Consumed product: 10 L initial -> 10 L applied -> 0 L theoretical remaining.
      await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: consumedProductId,
        quantity: 100000,
        unitCost: 500000,
        date: '2026-05-02',
      );
      await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: stockedProductId,
        quantity: 200000,
        unitCost: 800000,
        date: '2026-05-02',
      );

      await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotId,
          stageOrder: 1,
          stageName: 'Desecación',
          area: 1000,
          date: '2026-05-05',
          items: [
            ApplicationItemDraft(
              productId: consumedProductId,
              value: 100000,
              mode: ApplicationCalculationModes.cantidadFija,
              allowCommonPrepaid: true,
            ),
            // Pending invoice shortage on stockedProductId (10 L extra).
            ApplicationItemDraft(
              productId: stockedProductId,
              value: 300000,
              mode: ApplicationCalculationModes.cantidadFija,
              allowCommonPrepaid: true,
              shortagePolicy: StockShortagePolicy.pendingInvoice,
            ),
          ],
        ),
      );

      final preview1 = await closeService.loadClosePreview(campId);
      expect(preview1.hasBlockingIssues, isTrue);
      expect(preview1.openPendingShortages, hasLength(1));
      expect(preview1.uncountedProducts, hasLength(2));

      // Cannot close while PENDIENTE_FACTURA is open.
      await expectLater(
        closeService.closeCampaignAndCarryOver(
          CampaignCloseRequest(
            closingCampaignId: campId,
            closeDate: '2026-08-31',
            nextCampaign: const CreateNextCampaign(
              nombre: 'Verano 2026',
              fechaInicio: '2026-09-01',
            ),
          ),
        ),
        throwsA(isA<CampaignCloseValidationException>()),
      );

      // Settle pending shortage via a new purchase lot so no open shortage remains.
      final supplierId = await ComprasRepository(
        db,
      ).createSupplier(name: 'Agro Test');
      await ComprasRepository(db).createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-100',
          date: '2026-05-06',
          currency: PurchaseCurrencies.bob,
          exchangeRate: 10000,
          declaredCents: 120000,
          lines: [
            PurchaseLineDraft(
              productId: stockedProductId,
              quantity: 150000,
              unitPriceOriginal: 800000,
            ),
          ],
        ),
      );
      final lotRows = await db.select(db.lotesStock).get();
      final purchasedLot = lotRows.firstWhere(
        (l) => l.productoId == stockedProductId && l.esPrepagado == 0,
      );
      final openPending = preview1.openPendingShortages.single;
      await StockAllocationService(db).settlePendingShortage(
        movementId: openPending.movementId,
        targetLotId: purchasedLot.id,
      );

      // Count stockedProductId (5 L), leave consumedProductId (0 theoretical) UNCOUNTED.
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: stockedProductId,
        date: '2026-08-30',
        physicalQuantity: 50000,
        referenceUnitCost: 800000,
      );

      await expectLater(
        closeService.closeCampaignAndCarryOver(
          CampaignCloseRequest(
            closingCampaignId: campId,
            closeDate: '2026-08-31',
            nextCampaign: const CreateNextCampaign(
              nombre: 'Verano 2026',
              fechaInicio: '2026-09-01',
            ),
          ),
        ),
        throwsA(isA<CampaignCloseValidationException>()),
      );

      // Now explicitly count consumedProductId as 0 -> preview clears uncounted blocker.
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: consumedProductId,
        date: '2026-08-30',
        physicalQuantity: 0,
        referenceUnitCost: 0,
      );

      final preview2 = await closeService.loadClosePreview(campId);
      expect(preview2.hasBlockingIssues, isFalse);
      expect(preview2.uncountedProducts, isEmpty);

      // Mutate stock after count -> stale count blocks closure.
      await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: consumedProductId,
        quantity: 10000,
        unitCost: 500000,
        date: '2026-08-31',
      );
      final previewStale = await closeService.loadClosePreview(campId);
      expect(previewStale.staleProducts, hasLength(1));
      await expectLater(
        closeService.closeCampaignAndCarryOver(
          CampaignCloseRequest(
            closingCampaignId: campId,
            closeDate: '2026-08-31',
            nextCampaign: const CreateNextCampaign(
              nombre: 'Verano 2026',
              fechaInicio: '2026-09-01',
            ),
          ),
        ),
        throwsA(isA<CampaignCloseValidationException>()),
      );

      // Nothing was persisted for Verano 2026 and Invierno 2026 remains ACTIVA.
      final campaigns = await db.select(db.campanas).get();
      expect(campaigns, hasLength(1));
      expect(campaigns.single.estado, CampanaEstados.activa);
    },
  );

  test(
    'validates deviation allocations strictly and rolls back atomically on failure',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanasRepo = CampanasRepository(db);
      final catalogoRepo = CatalogoRepository(db);
      final inventarioRepo = InventarioRepository(db);
      final conciliacionRepo = ConciliacionRepository(db);
      final closeService = CampaignCloseService(db);

      final campId = await campanasRepo.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final prodA = await campanasRepo.createProductor(nombre: 'Productor A');
      final productId = await catalogoRepo.createProducto(
        nombreCanonico: 'Benzoato 20%',
        unidad: 'kg',
        categoria: 'INSECTICIDA',
      );
      final lotPrivate = await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: productId,
        quantity: 50000, // 5 kg
        unitCost: 1500000,
        date: '2026-05-01',
        ownerProducerId: prodA,
      );
      final lotCommon = await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: productId,
        quantity: 50000, // 5 kg
        unitCost: 1600000,
        date: '2026-05-02',
      );

      // Physical = 7 kg vs theoretical = 10 kg -> shortage 3 kg (30000).
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: productId,
        date: '2026-08-30',
        physicalQuantity: 70000,
        referenceUnitCost: 1550000,
      );

      // Missing resolution fails.
      await expectLater(
        closeService.closeCampaignAndCarryOver(
          CampaignCloseRequest(
            closingCampaignId: campId,
            closeDate: '2026-08-31',
            nextCampaign: const CreateNextCampaign(
              nombre: 'Verano 2026',
              fechaInicio: '2026-09-01',
            ),
          ),
        ),
        throwsA(isA<CampaignCloseValidationException>()),
      );

      // Under-allocated (2 kg != 3 kg) fails.
      await expectLater(
        closeService.closeCampaignAndCarryOver(
          CampaignCloseRequest(
            closingCampaignId: campId,
            closeDate: '2026-08-31',
            nextCampaign: const CreateNextCampaign(
              nombre: 'Verano 2026',
              fechaInicio: '2026-09-01',
            ),
            deviationResolutions: [
              ProductDeviationResolution(
                productId: productId,
                shortageDeductions: [
                  LotShortageDeduction(lotId: lotCommon, quantityScale4: 20000),
                ],
              ),
            ],
          ),
        ),
        throwsA(isA<CampaignCloseValidationException>()),
      );

      // Duplicate lot fails.
      await expectLater(
        closeService.closeCampaignAndCarryOver(
          CampaignCloseRequest(
            closingCampaignId: campId,
            closeDate: '2026-08-31',
            nextCampaign: const CreateNextCampaign(
              nombre: 'Verano 2026',
              fechaInicio: '2026-09-01',
            ),
            deviationResolutions: [
              ProductDeviationResolution(
                productId: productId,
                shortageDeductions: [
                  LotShortageDeduction(lotId: lotPrivate, quantityScale4: 15000),
                  LotShortageDeduction(lotId: lotPrivate, quantityScale4: 15000),
                ],
              ),
            ],
          ),
        ),
        throwsA(isA<CampaignCloseValidationException>()),
      );

      // No partial writes occurred.
      final kardexRows = await db.select(db.movimientosKardex).get();
      expect(
        kardexRows.where((m) => m.tipo == KardexMovementTypes.ajusteConteo),
        isEmpty,
      );
      expect(await db.select(db.campanas).get(), hasLength(1));
    },
  );

  test(
    'activates existing PLANIFICADA campaign, preserves matched layer ownership, transfers only RECIBIDO CAMPANA_FUTURA, and enforces write guards after close',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanasRepo = CampanasRepository(db);
      final catalogoRepo = CatalogoRepository(db);
      final inventarioRepo = InventarioRepository(db);
      final comprasRepo = ComprasRepository(db);
      final aplicacionesRepo = AplicacionesRepository(db);
      final cloneService = AplicacionCloneService(db);
      final seedRepo = SeedTreatmentRepository(db);
      final conciliacionRepo = ConciliacionRepository(db);
      final thirdPartyRepo = ThirdPartyPaymentsRepository(db);
      final closeService = CampaignCloseService(db);

      final campCurrent = await campanasRepo.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final campNext = await campanasRepo.createCampana(
        nombre: 'Verano 2026/2027',
        estado: CampanaEstados.planificada,
        fechaInicio: '2026-09-01',
      );
      final producerId = await campanasRepo.createProductor(nombre: 'Carlos');
      final producerB = await campanasRepo.createProductor(nombre: 'María');
      final plotId = await campanasRepo.createLote(
        campanaId: campCurrent,
        productorId: producerId,
        nombreLote: 'Lote 1',
        hectareasScale2: 2000,
      );
      final plotB = await campanasRepo.createLote(
        campanaId: campCurrent,
        productorId: producerB,
        nombreLote: 'Lote 2',
        hectareasScale2: 1000,
      );

      final supplierId = await comprasRepo.createSupplier(name: 'Agro Salinas');
      final productA = await catalogoRepo.createProducto(
        nombreCanonico: 'Coadyuvante',
        unidad: 'L',
        categoria: 'COADYUVANTE',
      );
      final productFuture = await catalogoRepo.createProducto(
        nombreCanonico: 'Glifosato Reserva',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final productInoc = await catalogoRepo.createProducto(
        nombreCanonico: 'Bellator',
        unidad: 'L',
        categoria: 'INOCULANTE',
      );

      await inventarioRepo.createInitialBalance(
        campaignId: campCurrent,
        productId: productA,
        quantity: 120000, // 12 L
        unitCost: 500000, // Bs 50
        date: '2026-05-01',
        ownerProducerId: producerId,
      );
      await inventarioRepo.createInitialBalance(
        campaignId: campCurrent,
        productId: productInoc,
        quantity: 50000,
        unitCost: 1000000,
        date: '2026-05-01',
      );

      final purchaseRes = await comprasRepo.createPurchase(
        PurchaseDraft(
          campaignId: campCurrent,
          supplierId: supplierId,
          number: 'NV-200',
          date: '2026-06-15',
          currency: PurchaseCurrencies.bob,
          exchangeRate: 10000,
          declaredCents: 185000,
          lines: [
            // Future received -> must transfer to next campaign as es_prepagado = 0.
            PurchaseLineDraft(
              productId: productFuture,
              quantity: 100000, // 10 L
              unitPriceOriginal: 850000, // Bs 85
              destination: PurchaseDestinations.campanaFutura,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
            // Future pending pickup -> must NOT enter next campaign stock.
            PurchaseLineDraft(
              productId: productFuture,
              quantity: 50000,
              unitPriceOriginal: 850000,
              destination: PurchaseDestinations.campanaFutura,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
            // Third-party item for guard verification after close.
            PurchaseLineDraft(
              productId: productA,
              quantity: 50000,
              unitPriceOriginal: 500000,
              destination: PurchaseDestinations.terceroPorCobrar,
              thirdPartyName: 'Ing. Rojas',
            ),
          ],
        ),
      );
      final purchaseItems = await comprasRepo.getItems(purchaseRes.noteId);
      final thirdPartyItem = purchaseItems.firstWhere(
        (i) => i.destino == PurchaseDestinations.terceroPorCobrar,
      );
      final futureReceivedItem = purchaseItems.firstWhere(
        (i) =>
            i.destino == PurchaseDestinations.campanaFutura &&
            i.estadoEntrega == PurchaseDeliveryStates.recibido,
      );

      final appId = await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campCurrent,
          plotId: plotId,
          stageOrder: 1,
          stageName: 'Fumigada',
          area: 2000,
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: productA,
              value: 20000, // 2 L -> 10 L remaining
              mode: ApplicationCalculationModes.cantidadFija,
            ),
          ],
        ),
      );
      final appItem = (await db.select(db.aplicacionItems).get()).single;
      final consumption = (await db.select(
        db.aplicacionItemConsumos,
      ).get()).single;

      final seedId = await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campCurrent,
          plotId: plotId,
          date: '2026-05-03',
          bagCount: 10,
          bagWeightKg: 500000, // 50 kg -> 0.5 tn
          lines: [
            SeedTreatmentLineDraft(
              productId: productInoc,
              dosePerTonneScale6: 2000000, // 2 L/tn -> 1 L
              allowCommonPrepaid: true,
            ),
          ],
        ),
      );
      final seedItems = await (db.select(
        db.siembraTratamientoItems,
      )..where((t) => t.siembraTratamientoId.equals(seedId))).get();
      final seedAppItemId = seedItems.single.aplicacionItemId;

      // Exact matched counts (no deviations).
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campCurrent,
        productId: productA,
        date: '2026-08-30',
        physicalQuantity: 100000, // 10 L
        referenceUnitCost: 500000,
      );
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campCurrent,
        productId: productInoc,
        date: '2026-08-30',
        physicalQuantity: 40000, // 4 L
        referenceUnitCost: 1000000,
      );

      final result = await closeService.closeCampaignAndCarryOver(
        CampaignCloseRequest(
          closingCampaignId: campCurrent,
          closeDate: '2026-08-31',
          nextCampaign: UseExistingNextCampaign(campaignId: campNext),
        ),
      );

      expect(result.closedCampaignId, campCurrent);
      expect(result.nextCampaignId, campNext);
      expect(result.adjustmentMovementCount, 0);
      expect(result.carriedOverPrepaidLotCount, 2);
      // 10 * 50 + 4 * 100 = 500 + 400 = 900.00 Bs (90000 cents)
      expect(result.carriedOverPrepaidValueCents, 90000);
      expect(result.transferredFutureLotCount, 1);
      // 10 * 85 = 850.00 Bs (85000 cents)
      expect(result.transferredFutureValueCents, 85000);
      expect(result.linkedCountRowCount, 2);

      final closedCampaign = await (db.select(
        db.campanas,
      )..where((t) => t.id.equals(campCurrent))).getSingle();
      expect(closedCampaign.estado, CampanaEstados.cerrada);
      expect(closedCampaign.fechaFin, '2026-08-31');

      final activeNext = await (db.select(
        db.campanas,
      )..where((t) => t.id.equals(campNext))).getSingle();
      expect(activeNext.estado, CampanaEstados.activa);

      final nextLots = await (db.select(
        db.lotesStock,
      )..where((t) => t.campanaId.equals(campNext))).get();
      expect(nextLots, hasLength(3));

      final carriedPrivate = nextLots.singleWhere(
        (l) => l.productoId == productA,
      );
      expect(carriedPrivate.esPrepagado, 1);
      expect(carriedPrivate.notaCompraItemId, isNull);
      expect(carriedPrivate.propietarioProductorId, producerId);
      expect(carriedPrivate.cantidadDisponible, 100000);
      expect(carriedPrivate.costoUnitBs, 500000);

      final futureLot = nextLots.singleWhere(
        (l) => l.productoId == productFuture,
      );
      expect(futureLot.esPrepagado, 0);
      expect(futureLot.notaCompraItemId, futureReceivedItem.id);
      expect(futureLot.propietarioProductorId, isNull);
      expect(futureLot.cantidadDisponible, 100000);
      expect(futureLot.costoUnitBs, 850000);

      final updatedFutureItem = await (db.select(
        db.notaCompraItems,
      )..where((t) => t.id.equals(futureReceivedItem.id))).getSingle();
      expect(updatedFutureItem.campanaDestinoId, campNext);

      final counts = await (db.select(db.conteosFisicos)
            ..where((t) => t.campanaId.equals(campCurrent))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();
      expect(counts.every((c) => c.traspasadoCampanaId == campNext), isTrue);

      // Verify closed-campaign write guards across every repository.
      await expectLater(
        campanasRepo.updateCampana(
          id: campCurrent,
          nombre: 'Hack',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        ),
        throwsStateError,
      );
      await expectLater(campanasRepo.deleteCampana(campCurrent), throwsStateError);
      await expectLater(
        campanasRepo.createLote(
          campanaId: campCurrent,
          productorId: producerB,
          nombreLote: 'Nuevo',
          hectareasScale2: 500,
        ),
        throwsStateError,
      );
      await expectLater(
        campanasRepo.updateLote(
          id: plotId,
          campanaId: campCurrent,
          productorId: producerId,
          nombreLote: 'Editado',
          hectareasScale2: 2000,
        ),
        throwsStateError,
      );
      await expectLater(campanasRepo.deleteLote(plotB), throwsStateError);
      await expectLater(
        inventarioRepo.createInitialBalance(
          campaignId: campCurrent,
          productId: productA,
          quantity: 10000,
          unitCost: 500000,
          date: '2026-09-01',
        ),
        throwsStateError,
      );
      await expectLater(
        comprasRepo.createPurchase(
          PurchaseDraft(
            campaignId: campCurrent,
            supplierId: supplierId,
            number: 'NV-CLOSED',
            date: '2026-09-01',
            currency: PurchaseCurrencies.bob,
            exchangeRate: 10000,
            declaredCents: 1000,
            lines: [
              PurchaseLineDraft(
                productId: productA,
                quantity: 10000,
                unitPriceOriginal: 100000,
              ),
            ],
          ),
        ),
        throwsStateError,
      );
      await expectLater(
        comprasRepo.registerReturn(futureReceivedItem.id, quantity: 10000),
        throwsStateError,
      );
      await expectLater(
        thirdPartyRepo.registerPayment(
          itemId: thirdPartyItem.id,
          date: '2026-09-01',
          amountCents: 1000,
        ),
        throwsStateError,
      );
      await expectLater(
        conciliacionRepo.recordPhysicalCount(
          campaignId: campCurrent,
          productId: productA,
          date: '2026-09-01',
          physicalQuantity: 100000,
          referenceUnitCost: 500000,
        ),
        throwsStateError,
      );
      await expectLater(
        aplicacionesRepo.createApplication(
          ApplicationDraft(
            campaignId: campCurrent,
            plotId: plotId,
            stageOrder: 2,
            stageName: 'Tardía',
            area: 2000,
            date: '2026-09-01',
            items: [
              ApplicationItemDraft(productId: productA, value: 10000),
            ],
          ),
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );
      await expectLater(
        aplicacionesRepo.addItem(
          appId,
          ApplicationItemDraft(productId: productA, value: 10000),
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );
      await expectLater(
        aplicacionesRepo.reverseItem(appItem.id),
        throwsA(isA<StockAllocationValidationException>()),
      );
      await expectLater(
        aplicacionesRepo.reassignConsumption(
          consumptionId: consumption.id,
          targetLotId: carriedPrivate.id,
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );
      await expectLater(
        cloneService.clone(
          sourceApplicationId: appId,
          targetPlotIds: [plotB],
        ),
        throwsA(isA<ApplicationCloneValidationException>()),
      );
      await expectLater(
        seedRepo.reverseItem(seedAppItemId),
        throwsA(isA<StockAllocationValidationException>()),
      );
    },
  );
}
