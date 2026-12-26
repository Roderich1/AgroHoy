import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/conciliacion/data/campaign_close_service.dart';
import 'package:agrohoy/features/conciliacion/data/cash_bridge_repository.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:drift/drift.dart' hide isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'full campaign E2E: 3 producers, mixed BOB/USD purchases, returns, multi-price + cloned foliar apps, DOSIS_TN_SEMILLA inoculants, partial prepaid, third-party abono, deviated counts, close + lock + exact carryover',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanasRepo = CampanasRepository(db);
      final catalogoRepo = CatalogoRepository(db);
      final inventarioRepo = InventarioRepository(db);
      final comprasRepo = ComprasRepository(db);
      final thirdPartyRepo = ThirdPartyPaymentsRepository(db);
      final seedRepo = SeedTreatmentRepository(db);
      final aplicacionesRepo = AplicacionesRepository(db);
      final conciliacionRepo = ConciliacionRepository(db);
      final cashBridgeRepo = CashBridgeRepository(db);
      final closeService = CampaignCloseService(db);

      // 1. Campaign + 3 producers (total 100.00 ha).
      final campId = await campanasRepo.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final prodCarlos = await campanasRepo.createProductor(
        nombre: 'Carlos Mendoza',
      );
      final prodMaria = await campanasRepo.createProductor(
        nombre: 'María Flores',
      );
      final prodJorge = await campanasRepo.createProductor(
        nombre: 'Jorge Paredes',
      );

      final plotCarlos = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodCarlos,
        nombreLote: 'Potrero 1',
        hectareasScale2: 4400, // 44.00 ha
      );
      final plotMaria = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodMaria,
        nombreLote: 'Lote Sur',
        hectareasScale2: 3000, // 30.00 ha
      );
      final plotJorge = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodJorge,
        nombreLote: 'Lote Este',
        hectareasScale2: 2600, // 26.00 ha
      );

      // 2. Catalog products + alias.
      final glifosatoId = await catalogoRepo.createProducto(
        nombreCanonico: 'Glifosato 480 SL',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final benzoatoId = await catalogoRepo.createProducto(
        nombreCanonico: 'Benzoato al 20%',
        unidad: 'kg',
        categoria: 'INSECTICIDA',
      );
      await catalogoRepo.createAlias(productoId: benzoatoId, alias: 'Portento');
      final bellatorId = await catalogoRepo.createProducto(
        nombreCanonico: 'Bellator',
        unidad: 'L',
        categoria: 'INOCULANTE',
      );
      final atrazinaId = await catalogoRepo.createProducto(
        nombreCanonico: 'Atrazina 500 SC',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final oberonId = await catalogoRepo.createProducto(
        nombreCanonico: 'Oberon',
        unidad: 'L',
        categoria: 'INSECTICIDA',
      );

      // 3. Initial prepaid balances (partial private + common prepaid).
      final glifoPrepaidCarlosLot = await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: glifosatoId,
        quantity: 200000, // 20.0000 L Carlos private prepaid @ 70.00 Bs
        unitCost: 700000,
        date: '2026-05-01',
        ownerProducerId: prodCarlos,
      );
      final benzoPrepaidCommonLot = await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: benzoatoId,
        quantity: 100000, // 10.0000 kg common prepaid @ 150.00 Bs
        unitCost: 1500000,
        date: '2026-05-01',
      );
      final benzoPrepaidMariaLot = await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: benzoatoId,
        quantity: 50000, // 5.0000 kg María private prepaid @ 140.00 Bs
        unitCost: 1400000,
        date: '2026-05-01',
        ownerProducerId: prodMaria,
      );
      await inventarioRepo.createInitialBalance(
        campaignId: campId,
        productId: atrazinaId,
        quantity: 1000000, // 100.0000 L common prepaid @ 50.00 Bs
        unitCost: 500000,
        date: '2026-05-01',
      );

      // 4. Mixed purchases (BOB + USD) across all 4 destinations.
      final supplierSalinas = await comprasRepo.createSupplier(
        name: 'Agropecuaria Salinas',
      );
      final supplierBig = await comprasRepo.createSupplier(name: 'AgroBig DATA');

      // Note 1 (BOB): Glifosato 40 L @ 80 Bs + Benzoato 10 kg @ 180 Bs + Oberon 5 L @ 300 Bs (TERCERO_POR_COBRAR)
      final note1 = await comprasRepo.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierSalinas,
          number: 'NV-001100',
          date: '2026-05-03',
          currency: PurchaseCurrencies.bob,
          exchangeRate: 10000,
          declaredCents: 650000, // 3200 + 1800 + 1500 = 6500.00 Bs
          lines: [
            PurchaseLineDraft(
              productId: glifosatoId,
              quantity: 400000, // 40 L @ 80 Bs = 3200.00 Bs
              unitPriceOriginal: 800000,
              destination: PurchaseDestinations.campanaActual,
            ),
            PurchaseLineDraft(
              productId: benzoatoId,
              quantity: 100000, // 10 kg @ 180 Bs = 1800.00 Bs
              unitPriceOriginal: 1800000,
              destination: PurchaseDestinations.campanaActual,
            ),
            PurchaseLineDraft(
              productId: oberonId,
              quantity: 50000, // 5 L @ 300 Bs = 1500.00 Bs
              unitPriceOriginal: 3000000,
              destination: PurchaseDestinations.terceroPorCobrar,
              thirdPartyName: 'Ing. Vargas',
            ),
          ],
        ),
      );
      final note1Items = await comprasRepo.getItems(note1.noteId);
      final oberonThirdPartyItem = note1Items.singleWhere(
        (i) => i.destino == PurchaseDestinations.terceroPorCobrar,
      );

      // Partial third-party payment: Bs 900.00 out of Bs 1500.00.
      await thirdPartyRepo.registerPayment(
        itemId: oberonThirdPartyItem.id,
        date: '2026-05-15',
        amountCents: 90000,
        notes: 'Primer abono',
      );

      // Note 2 (USD @ 6.9600): Glifosato 60 L @ $13.2184 (~92.0001 Bs) -> let's use exact $12.5000 * 6.9600 = 87.0000 Bs/L
      // plus Bellator 12 L @ $20.0000 * 6.9600 = 139.2000 Bs/L (SIEMBRA_INOCULANTE)
      // plus Glifosato 30 L @ $10.0000 * 6.9600 = 69.6000 Bs/L (CAMPANA_FUTURA RECIBIDO)
      // and Glifosato 10 L @ $10.0000 (CAMPANA_FUTURA POR_RECOGER).
      final note2 = await comprasRepo.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierBig,
          number: 'NV-001151',
          date: '2026-05-05',
          currency: PurchaseCurrencies.usd,
          exchangeRate: 69600, // 6.9600
          declaredCents: 967200, // 5220 + 1670.40 + 2088 + 696 = 9674.40 (testing non-blocking discrepancy too)
          lines: [
            PurchaseLineDraft(
              productId: glifosatoId,
              quantity: 600000, // 60 L @ 87.0000 Bs = 5220.00 Bs
              unitPriceOriginal: 125000,
              destination: PurchaseDestinations.campanaActual,
            ),
            PurchaseLineDraft(
              productId: bellatorId,
              quantity: 120000, // 12 L @ 139.2000 Bs = 1670.40 Bs
              unitPriceOriginal: 200000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
            PurchaseLineDraft(
              productId: glifosatoId,
              quantity: 300000, // 30 L @ 69.6000 Bs
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.campanaFutura,
              deliveryState: PurchaseDeliveryStates.recibido,
            ),
            PurchaseLineDraft(
              productId: glifosatoId,
              quantity: 100000, // 10 L POR_RECOGER
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.campanaFutura,
              deliveryState: PurchaseDeliveryStates.porRecoger,
            ),
          ],
        ),
      );
      expect(note2.hasDiscrepancy, isTrue);

      final note2Items = await comprasRepo.getItems(note2.noteId);
      final bellatorPurchaseItem = note2Items.singleWhere(
        (i) => i.destino == PurchaseDestinations.siembraInoculante,
      );
      final futureGlifoReceivedItem = note2Items.singleWhere(
        (i) =>
            i.destino == PurchaseDestinations.campanaFutura &&
            i.estadoEntrega == PurchaseDeliveryStates.recibido,
      );

      // Returns: 2 L of Bellator (with lot) and 5 L of future Glifosato (DEVOLUCION_SIN_LOTE).
      await comprasRepo.registerReturn(bellatorPurchaseItem.id, quantity: 20000);
      await comprasRepo.registerReturn(
        futureGlifoReceivedItem.id,
        quantity: 50000,
      );
      // Net Bellator = 10.0000 L; Net future Glifosato received = 25.0000 L @ 69.60 Bs = 1740.00 Bs (174000 cents).

      // 5. Seed treatments (DOSIS_TN_SEMILLA): 2.00 L/tn Bellator across all 3 producers (total 5.00 tn -> 10.00 L -> 0.00 L left!).
      // Carlos: 44 bags * 50 kg = 2200 kg = 2.2 tn -> 4.4000 L Bellator @ 139.20 = 612.48 Bs (61248 cents)
      // María: 30 bags * 50 kg = 1500 kg = 1.5 tn -> 3.0000 L Bellator @ 139.20 = 417.60 Bs (41760 cents)
      // Jorge: 26 bags * 50 kg = 1300 kg = 1.3 tn -> 2.6000 L Bellator @ 139.20 = 361.92 Bs (36192 cents)
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotCarlos,
          date: '2026-05-06',
          bagCount: 44,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: bellatorId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotMaria,
          date: '2026-05-06',
          bagCount: 30,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: bellatorId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotJorge,
          date: '2026-05-06',
          bagCount: 26,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: bellatorId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );

      // 6. Foliar application on Carlos (multi-price + prepaid partial) + clone to María and Jorge!
      // Stage 1 on Carlos (44 ha):
      // - Glifosato 1.00 L/ha = 44 L -> consumes 20 L Carlos prepaid @ 70 (gross 1400, net 0) + 24 L NV-001100 @ 80 (gross 1920, net 1920).
      // - Atrazina 1.00 L/ha = 44 L -> consumes 44 L common prepaid @ 50 (gross 2200, net 0).
      // - Benzoato 0.10 kg/ha = 4.4 kg -> consumes 4.4 kg common prepaid @ 150 (gross 660, net 0).
      final carlosAppId = await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotCarlos,
          stageOrder: 1,
          stageName: 'Herbicida Preemergente',
          area: 4400,
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: glifosatoId,
              value: 1000000, // 1.00 L/ha
              mode: ApplicationCalculationModes.dosisHa,
            ),
            ApplicationItemDraft(
              productId: atrazinaId,
              value: 1000000,
              mode: ApplicationCalculationModes.dosisHa,
              allowCommonPrepaid: true,
            ),
            ApplicationItemDraft(
              productId: benzoatoId,
              value: 100000, // 0.10 kg/ha
              mode: ApplicationCalculationModes.dosisHa,
              allowCommonPrepaid: true,
            ),
          ],
        ),
      );

      // Clone to María (30 ha) & Jorge (26 ha):
      // María:
      // - Glifosato 30 L: 16 L remaining from NV-001100 @ 80 (1280.00) + 14 L from NV-001151 @ 87 (1218.00) => 2498.00 Bs
      // - Atrazina 30 L: common prepaid @ 50 (gross 1500, net 0)
      // - Benzoato 3.0 kg: María private prepaid @ 140 (gross 420, net 0) -> 2 kg private left!
      // Jorge:
      // - Glifosato 26 L: from NV-001151 @ 87 (2262.00) -> 20 L NV-001151 left!
      // - Atrazina 26 L: common prepaid @ 50 (gross 1300, net 0) -> 0 L Atrazina left!
      // - Benzoato 2.6 kg: common prepaid @ 150 (gross 390, net 0) -> 3.0 kg common prepaid + 10 kg NV-001100 left!
      await aplicacionesRepo.clone(
        sourceApplicationId: carlosAppId,
        targetPlotIds: [plotMaria, plotJorge],
        allowCommonPrepaid: true,
      );

      // Verify exact pre-close settlements & cash bridge.
      final seedReport = await seedRepo.watchCampaignReport(campId).first;
      expect(seedReport.foliarSubtotal.netCents, 668000); // 1920 + 2498 + 2262 = 6680.00 Bs
      expect(seedReport.inoculantSubtotal.netCents, 139200); // 612.48 + 417.60 + 361.92 = 1392.00 Bs

      // 7. Physical counts:
      // - Bellator: theoretical 0 L -> explicitly count 0 L (matched!)
      // - Atrazina: theoretical 0 L -> explicitly count 0 L (matched!)
      // - Benzoato: theoretical 15.0000 kg (2 kg María private @ 140 + 3 kg common prepaid @ 150 + 10 kg NV-001100 @ 180)
      //             count 12.5000 kg -> shortage -2.5000 kg (-25000). Assign 1.0 kg from María private + 1.5 kg from NV-001100!
      // - Glifosato: theoretical 20.0000 L (NV-001151 @ 87 Bs)
      //              count 23.0000 L -> surplus +3.0000 L (+30000). Assign to Bodega común @ 87.00 Bs!
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: bellatorId,
        date: '2026-08-30',
        physicalQuantity: 0,
        referenceUnitCost: 0,
      );
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: atrazinaId,
        date: '2026-08-30',
        physicalQuantity: 0,
        referenceUnitCost: 0,
      );
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: benzoatoId,
        date: '2026-08-30',
        physicalQuantity: 125000, // 12.5000 kg
        referenceUnitCost: 1600000,
      );
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: glifosatoId,
        date: '2026-08-30',
        physicalQuantity: 230000, // 23.0000 L
        referenceUnitCost: 870000,
      );

      // Verify cash bridge completeness before close.
      final cashBridge = await cashBridgeRepo.getSummary(campId);
      expect(cashBridge.isPhysicalCountComplete, isTrue);
      // Net campaign outflow (CAMPANA_ACTUAL 10220.00 + SIEMBRA_INOCULANTE 1392.00): 11612.00 Bs (1161200 cents)
      expect(cashBridge.netCampaignOutflowCents, 1161200);
      // Net producer receivables: 6680.00 + 1392.00 = 8072.00 Bs (807200 cents)
      expect(cashBridge.netProducerReceivablesCents, 807200);
      // Physical surplus value: 12.5 * 160 + 23 * 87 = 2000 + 2001 = 4001.00 Bs (400100 cents)
      expect(cashBridge.physicalSurplusValueCents, 400100);
      expect(cashBridge.totalRecoveryCents, 1207300);
      expect(cashBridge.differenceCents, 46100);

      // Load close preview and resolve deviations manually.
      final preview = await closeService.loadClosePreview(campId);
      expect(preview.hasBlockingIssues, isFalse);
      expect(preview.deviationProducts, hasLength(2));

      final benzoPreview = preview.deviationProducts.singleWhere(
        (p) => p.productId == benzoatoId,
      );
      final glifoPreview = preview.deviationProducts.singleWhere(
        (p) => p.productId == glifosatoId,
      );
      expect(benzoPreview.isShortage, isTrue);
      expect(benzoPreview.absoluteDeviationQuantity, 25000);
      expect(glifoPreview.isSurplus, isTrue);
      expect(glifoPreview.absoluteDeviationQuantity, 30000);

      final benzoPurchasedLot = benzoPreview.openLots.singleWhere(
        (l) => !l.isPrepaid,
      );

      // 8. Execute atomic close & carryover into new campaign Verano 2026/2027.
      final closeResult = await closeService.closeCampaignAndCarryOver(
        CampaignCloseRequest(
          closingCampaignId: campId,
          closeDate: '2026-08-31',
          nextCampaign: const CreateNextCampaign(
            nombre: 'Verano 2026/2027',
            fechaInicio: '2026-09-01',
          ),
          deviationResolutions: [
            ProductDeviationResolution(
              productId: benzoatoId,
              shortageDeductions: [
                LotShortageDeduction(
                  lotId: benzoPrepaidMariaLot, // 2 kg available -> deduct 1.0 kg (1.0 kg left)
                  quantityScale4: 10000,
                  notes: 'Bolsa rota María',
                ),
                LotShortageDeduction(
                  lotId: benzoPurchasedLot.lotId, // 10 kg available -> deduct 1.5 kg (8.5 kg left)
                  quantityScale4: 15000,
                  notes: 'Humedad en depósito',
                ),
              ],
            ),
            ProductDeviationResolution(
              productId: glifosatoId,
              surplusAllocations: [
                const SurplusLotAllocation(
                  ownerProducerId: null,
                  quantityScale4: 30000, // +3.0 L common @ 87.00 Bs
                  unitCostScale4: 870000,
                  notes: 'Sobrante de tambores',
                ),
              ],
            ),
          ],
        ),
      );

      final nextCampId = closeResult.nextCampaignId;
      expect(closeResult.closedCampaignId, campId);
      // 2 shortage AJUSTE_CONTEO + 1 surplus AJUSTE_CONTEO = 3
      expect(closeResult.adjustmentMovementCount, 3);
      // Prepaid carryover lots:
      // - Benzoato María private: 1.0 kg @ 140 = 140.00 Bs (14000)
      // - Benzoato common: 3.0 kg @ 150 = 450.00 Bs (45000)
      // - Benzoato NV-001100: 8.5 kg @ 180 = 1530.00 Bs (153000)
      // - Glifosato NV-001151: 20.0 L @ 87 = 1740.00 Bs (174000)
      // - Glifosato surplus: 3.0 L @ 87 = 261.00 Bs (26100)
      // Total prepaid carryover = 4121.00 Bs (412100 cents), 5 lots.
      expect(closeResult.carriedOverPrepaidLotCount, 5);
      expect(closeResult.carriedOverPrepaidValueCents, 412100);
      // Future campaign received item: 25.0 L Glifosato @ 69.60 Bs = 1740.00 Bs (174000 cents), 1 lot.
      expect(closeResult.transferredFutureLotCount, 1);
      expect(closeResult.transferredFutureValueCents, 174000);
      expect(closeResult.linkedCountRowCount, 4);

      // Verify AJUSTE_CONTEO occurred in closing campaign before SALDO_INICIAL in next campaign.
      final closingAdjustments = await (db.select(db.movimientosKardex)
            ..where(
              (t) =>
                  t.campanaId.equals(campId) &
                  t.tipo.equals(KardexMovementTypes.ajusteConteo),
            ))
          .get();
      expect(closingAdjustments, hasLength(3));

      final nextInitialMovements = await (db.select(db.movimientosKardex)
            ..where(
              (t) =>
                  t.campanaId.equals(nextCampId) &
                  t.tipo.equals(KardexMovementTypes.saldoInicial),
            ))
          .get();
      expect(nextInitialMovements, hasLength(5));
      final maxAdjMicros = closingAdjustments
          .map((m) => m.fechaMovimiento)
          .reduce((a, b) => a > b ? a : b);
      final minNextMicros = nextInitialMovements
          .map((m) => m.fechaMovimiento)
          .reduce((a, b) => a < b ? a : b);
      expect(maxAdjMicros, lessThan(minNextMicros));

      // Verify closing campaign is CERRADA and refuses edits while Carlos's original prepaid lot wasn't touched.
      final closedCampRow = await (db.select(
        db.campanas,
      )..where((t) => t.id.equals(campId))).getSingle();
      expect(closedCampRow.estado, CampanaEstados.cerrada);
      final carlosOldLot = await (db.select(
        db.lotesStock,
      )..where((t) => t.id.equals(glifoPrepaidCarlosLot))).getSingle();
      expect(carlosOldLot.cantidadDisponible, 0);
      expect(
        (await (db.select(db.lotesStock)
                  ..where((t) => t.id.equals(benzoPrepaidCommonLot)))
                .getSingle())
            .cantidadDisponible,
        30000,
      );
      await expectLater(
        comprasRepo.registerReturn(oberonThirdPartyItem.id, quantity: 10000),
        throwsStateError,
      );

      // 9. Verify new campaign stock works end-to-end with FIFO + private prepaid + CAMPANA_FUTURA active stock!
      final nextPlotMaria = await campanasRepo.createLote(
        campanaId: nextCampId,
        productorId: prodMaria,
        nombreLote: 'Lote Sur',
        hectareasScale2: 3000,
      );

      // María applies 11.0000 kg Benzoato in Verano 2026/2027 (allowCommonPrepaid: true):
      // Must consume:
      // 1) 1.0 kg María private prepaid @ 140 (gross 140.00, net 0.00)
      // 2) 3.0 kg common prepaid @ 150 (gross 450.00, net 0.00)
      // 3) 7.0 kg common prepaid from NV-001100 carryover @ 180 (gross 1260.00, net 0.00)
      // And 24.0000 L Glifosato:
      // 1) 20.0 L common prepaid NV-001151 carryover @ 87 (gross 1740.00, net 0.00)
      // 2) 3.0 L common prepaid surplus @ 87 (gross 261.00, net 0.00)
      // 3) 1.0 L active CAMPANA_FUTURA lot @ 69.60 (gross 69.60, net 69.60!)
      final nextAppId = await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: nextCampId,
          plotId: nextPlotMaria,
          stageOrder: 1,
          stageName: 'Desecación Verano',
          area: 3000,
          date: '2026-09-05',
          items: [
            ApplicationItemDraft(
              productId: benzoatoId,
              value: 110000,
              allowCommonPrepaid: true,
            ),
            ApplicationItemDraft(
              productId: glifosatoId,
              value: 240000,
              allowCommonPrepaid: true,
            ),
          ],
        ),
      );
      final nextAppDetail = await aplicacionesRepo.watchDetail(nextAppId).first;
      expect(nextAppDetail, isNotNull);
      // Gross = 1850.00 + 2070.60 = 3920.60 Bs (392060 cents)
      // Net to charge = 69.60 Bs (6960 cents) — exact to the cent!
      expect(nextAppDetail!.summary.grossCents, 392060);
      expect(nextAppDetail.summary.netCents, 6960);
      expect(nextAppDetail.summary.prepaidDiscountCents, 385100);

      final nextCounts = await (db.select(db.conteosFisicos)
            ..where((t) => t.campanaId.equals(campId))
            ..orderBy([(t) => OrderingTerm.asc(t.id)]))
          .get();
      expect(nextCounts.every((c) => c.traspasadoCampanaId == nextCampId), isTrue);
    },
  );

  test(
    'campaign with CAMPANA_ACTUAL + SIEMBRA_INOCULANTE, foliar + seed treatments, '
    'and exact physical count closes with differenceCents == 0',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      final campanasRepo = CampanasRepository(db);
      final catalogoRepo = CatalogoRepository(db);
      final comprasRepo = ComprasRepository(db);
      final seedRepo = SeedTreatmentRepository(db);
      final aplicacionesRepo = AplicacionesRepository(db);
      final conciliacionRepo = ConciliacionRepository(db);
      final cashBridgeRepo = CashBridgeRepository(db);
      final closeService = CampaignCloseService(db);

      final campId = await campanasRepo.createCampana(
        nombre: 'Zafra Simetrica 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-06-01',
      );
      final prodId = await campanasRepo.createProductor(nombre: 'Lucía Vega');
      final plotId = await campanasRepo.createLote(
        campanaId: campId,
        productorId: prodId,
        nombreLote: 'Potrero Único',
        hectareasScale2: 2000, // 20.00 ha
      );
      final supplierId = await comprasRepo.createSupplier(name: 'Agro Norte');
      final foliarId = await catalogoRepo.createProducto(
        nombreCanonico: 'Herbicida Base',
        unidad: 'L',
        categoria: 'HERBICIDA',
      );
      final inocId = await catalogoRepo.createProducto(
        nombreCanonico: 'Inoculante Bio',
        unidad: 'L',
        categoria: 'INOCULANTE',
      );

      await comprasRepo.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-SYM-1',
          date: '2026-06-02',
          declaredCents: 310000,
          lines: [
            // 20 L @ 85 Bs = 1700.00 Bs
            PurchaseLineDraft(
              productId: foliarId,
              quantity: 200000,
              unitPriceOriginal: 850000,
              destination: PurchaseDestinations.campanaActual,
            ),
            // 10 L @ 140 Bs = 1400.00 Bs
            PurchaseLineDraft(
              productId: inocId,
              quantity: 100000,
              unitPriceOriginal: 1400000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );

      // Foliar: 12 L @ 85 = 1020.00 Bs (102000 cents) -> 8 L left
      await aplicacionesRepo.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotId,
          stageOrder: 1,
          stageName: 'Desecación',
          area: 2000,
          date: '2026-06-05',
          items: [
            ApplicationItemDraft(
              productId: foliarId,
              value: 600000, // 0.6 L/ha * 20 ha = 12.0000 L
              mode: ApplicationCalculationModes.dosisHa,
            ),
          ],
        ),
      );

      // Seed treatment: 40 bags * 50 kg = 2.00 tn * 2.0 L/tn = 4.0 L @ 140 = 560.00 Bs -> 6 L left
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotId,
          date: '2026-06-06',
          bagCount: 40,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: inocId,
              dosePerTonneScale6: 2000000,
            ),
          ],
        ),
      );

      // Exact physical counts: 8 L @ 85 (68000) + 6 L @ 140 (84000) = 1520.00 Bs (152000 cents)
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: foliarId,
        date: '2026-08-25',
        physicalQuantity: 80000,
        referenceUnitCost: 850000,
      );
      await conciliacionRepo.recordPhysicalCount(
        campaignId: campId,
        productId: inocId,
        date: '2026-08-25',
        physicalQuantity: 60000,
        referenceUnitCost: 1400000,
      );

      final bridgeBeforeClose = await cashBridgeRepo.getSummary(campId);
      expect(bridgeBeforeClose.isPhysicalCountComplete, isTrue);
      expect(bridgeBeforeClose.netCampaignOutflowCents, 310000); // 1700 + 1400
      expect(bridgeBeforeClose.netProducerReceivablesCents, 158000); // 1020 + 560
      expect(bridgeBeforeClose.physicalSurplusValueCents, 152000); // 680 + 840
      expect(bridgeBeforeClose.totalRecoveryCents, 310000);
      expect(bridgeBeforeClose.differenceCents, 0);
      expect(bridgeBeforeClose.differenceBasisPoints, 0);

      final closeResult = await closeService.closeCampaignAndCarryOver(
        CampaignCloseRequest(
          closingCampaignId: campId,
          closeDate: '2026-08-31',
          nextCampaign: const CreateNextCampaign(
            nombre: 'Zafra Simetrica 2027',
            fechaInicio: '2026-09-01',
          ),
        ),
      );
      expect(closeResult.carriedOverPrepaidLotCount, 2);
      expect(closeResult.carriedOverPrepaidValueCents, 152000);

      final bridgeAfterClose = await cashBridgeRepo.getSummary(campId);
      expect(bridgeAfterClose.differenceCents, 0);
      expect(bridgeAfterClose.differenceBasisPoints, 0);
    },
  );
}
