import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/inventario/data/pending_shortages_repository.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _SeedTestFixture {
  factory _SeedTestFixture.open() {
    return _SeedTestFixture._withDb(AppDatabase(NativeDatabase.memory()));
  }

  _SeedTestFixture._withDb(this.db)
    : compras = ComprasRepository(db),
      inventario = InventarioRepository(db),
      aplicaciones = AplicacionesRepository(db),
      seedTreatments = SeedTreatmentRepository(db),
      pendingShortages = PendingShortagesRepository(db);

  final AppDatabase db;
  final ComprasRepository compras;
  final InventarioRepository inventario;
  final AplicacionesRepository aplicaciones;
  final SeedTreatmentRepository seedTreatments;
  final PendingShortagesRepository pendingShortages;

  Future<String> createCampaign({
    required String name,
    String state = 'ACTIVA',
    String startDate = '2026-04-01',
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.campanas)
        .insert(
          CampanasCompanion.insert(
            id: id,
            nombre: name,
            estado: Value(state),
            fechaInicio: startDate,
          ),
        );
    return id;
  }

  Future<String> createProducer({required String name}) async {
    final id = AppDatabase.newId();
    await db
        .into(db.productores)
        .insert(ProductoresCompanion.insert(id: id, nombre: name));
    return id;
  }

  Future<String> createPlot({
    required String campaignId,
    required String producerId,
    required String name,
    required int areaScale2,
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.campanaLotes)
        .insert(
          CampanaLotesCompanion.insert(
            id: id,
            campanaId: campaignId,
            productorId: producerId,
            nombreLote: Value(name),
            hectareas: areaScale2,
          ),
        );
    return id;
  }

  Future<String> createProduct({
    required String name,
    String unit = 'L',
    String category = 'INOCULANTE',
  }) async {
    final id = AppDatabase.newId();
    await db
        .into(db.productos)
        .insert(
          ProductosCompanion.insert(
            id: id,
            nombreCanonico: name,
            unidad: unit,
            categoria: category,
          ),
        );
    return id;
  }

  Future<String> createSupplier({required String name}) {
    return compras.createSupplier(name: name);
  }

  Future<void> close() => db.close();
}

void main() {
  test('creates seed treatment using exact SeedTreatmentBasis, persists DOSIS_TN_SEMILLA overlay without fake DOSIS_HA, uses plot context area only, and hides from foliar list', () async {
    final fixture = _SeedTestFixture.open();
    try {
      final campaignId = await fixture.createCampaign(name: 'Invierno 2026');
      final producerId = await fixture.createProducer(name: 'Productor Uno');
      final plotId = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Lote Principal',
        areaScale2: 4400, // 44.00 ha
      );
      final supplierId = await fixture.createSupplier(name: 'Proveedor A');
      final productAId = await fixture.createProduct(
        name: 'Producto Semilla A',
        unit: 'L',
        category: 'INOCULANTE',
      );
      final productBId = await fixture.createProduct(
        name: 'Producto Semilla B',
        unit: 'kg',
        category: 'OTRO',
      );

      // Purchase A in two lots (2.0 L @ 80 Bs + 5.0 L @ 95 Bs) via SIEMBRA_INOCULANTE.
      await fixture.compras.createPurchase(
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'FAC-S1',
          date: '2026-05-01',
          declaredCents: 16000,
          lines: [
            PurchaseLineDraft(
              productId: productAId,
              quantity: 20000, // 2.0000 L
              unitPriceOriginal: 800000, // 80.00 Bs
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );
      await fixture.compras.createPurchase(
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'FAC-S2',
          date: '2026-05-02',
          declaredCents: 47500,
          lines: [
            PurchaseLineDraft(
              productId: productAId,
              quantity: 50000, // 5.0000 L
              unitPriceOriginal: 950000, // 95.00 Bs
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );
      // Prepaid private lot for B: 1.0000 kg @ 100.00 Bs/kg
      await fixture.inventario.createInitialBalance(
        campaignId: campaignId,
        productId: productBId,
        quantity: 10000,
        unitCost: 1000000,
        date: '2026-04-20',
        ownerProducerId: producerId,
      );

      // 44 bags * 50.0000 kg = 2.2000000 tn
      // Product A dose: 2.000000 L/tn -> 4.4000 L (44000)
      // Product B dose: 0.250000 kg/tn -> 0.5500 kg (5500)
      final draft = SeedTreatmentDraft(
        campaignId: campaignId,
        plotId: plotId,
        date: '2026-05-10',
        bagCount: 44,
        bagWeightKg: 500000,
        notes: 'Tratamiento inicial',
        lines: [
          SeedTreatmentLineDraft(
            productId: productAId,
            dosePerTonneScale6: 2000000,
          ),
          SeedTreatmentLineDraft(
            productId: productBId,
            dosePerTonneScale6: 250000,
          ),
        ],
      );

      final previews = await fixture.seedTreatments.previewTreatment(draft);
      expect(previews, hasLength(2));
      expect(previews[0].quantityScale4, 44000);
      // 2.0 * 80 + 2.4 * 95 = 160 + 228 = 388.00 Bs (38800 cents)
      expect(previews[0].grossCents, 38800);
      expect(previews[0].netCents, 38800);
      expect(previews[1].quantityScale4, 5500);
      // 0.55 * 100 = 55.00 Bs gross, 0.00 net (prepaid)
      expect(previews[1].grossCents, 5500);
      expect(previews[1].netCents, 0);

      // Preview must not persist any rows.
      expect(
        await fixture.db.select(fixture.db.siembraTratamientos).get(),
        isEmpty,
      );
      expect(await fixture.db.select(fixture.db.aplicaciones).get(), isEmpty);

      final treatmentId = await fixture.seedTreatments.createTreatment(draft);

      final list = await fixture.seedTreatments
          .watchTreatments(campaignId)
          .first;
      expect(list, hasLength(1));
      final summary = list.single;
      expect(summary.id, treatmentId);
      expect(summary.bagCount, 44);
      expect(summary.bagWeightKg, 500000);
      expect(summary.tonnesScale7, BigInt.from(22000000));
      expect(summary.plotAreaScale2, 4400);
      expect(summary.grossCents, 44300);
      expect(summary.prepaidDiscountCents, 5500);
      expect(summary.netCents, 38800);
      expect(summary.activeItemCount, 2);
      expect(summary.pendingItemCount, 0);

      await expectLater(
        fixture.aplicaciones.addItem(
          summary.applicationId,
          ApplicationItemDraft(productId: productAId, value: 10000),
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );
      // Verify underlying aplicaciones and aplicacion_items contracts.
      final app = await (fixture.db.select(
        fixture.db.aplicaciones,
      )..where((t) => t.id.equals(summary.applicationId))).getSingle();
      expect(app.hectareasAplicadas, 4400); // actual plot context, not bags/tn

      final appItems = await (fixture.db.select(
        fixture.db.aplicacionItems,
      )..where((t) => t.aplicacionId.equals(summary.applicationId))).get();
      expect(appItems, hasLength(2));
      for (final appItem in appItems) {
        expect(appItem.modoCalculo, ApplicationCalculationModes.cantidadFija);
        expect(appItem.dosisHa, isNull);
      }

      final seedItems = await (fixture.db.select(
        fixture.db.siembraTratamientoItems,
      )..where((t) => t.siembraTratamientoId.equals(treatmentId))).get();
      expect(seedItems, hasLength(2));
      for (final si in seedItems) {
        expect(si.modoCalculo, SeedTreatmentCalculationModes.dosisTnSemilla);
      }

      // Hidden from generic foliar applications list.
      expect(
        await fixture.aplicaciones.watchApplications(campaignId).first,
        isEmpty,
      );

      // Standard producer liquidation view includes seed treatment costs.
      final liq = await (fixture.db.select(
        fixture.db.vLiquidacionProductor,
      )..where((t) => t.campanaId.equals(campaignId))).getSingle();
      expect(liq.costoBrutoBs, 44300);
      expect(liq.descuentoPrepagadoBs, 5500);
      expect(liq.saldoNetoPagarBs, 38800);

      // Detail view returns DOSIS_TN_SEMILLA and multi-lot breakdown.
      final detail = await fixture.seedTreatments
          .watchDetail(treatmentId)
          .first;
      expect(detail, isNotNull);
      expect(detail!.items, hasLength(2));
      final productA = detail.items.singleWhere(
        (item) => item.productId == productAId,
      );
      expect(productA.dosePerTonneScale6, 2000000);
      expect(productA.consumptions, hasLength(2));
    } finally {
      await fixture.close();
    }
  });

  test('exact fractional rounding matches SeedTreatmentBasis and rejects duplicate products, closed campaigns, cross-campaign plots, and rolls back on stock shortage', () async {
    final fixture = _SeedTestFixture.open();
    try {
      final activeCampaignId = await fixture.createCampaign(
        name: 'Activa 2026',
      );
      final closedCampaignId = await fixture.createCampaign(
        name: 'Cerrada 2025',
        state: 'CERRADA',
      );
      final producerId = await fixture.createProducer(name: 'Ana Gómez');
      final activePlotId = await fixture.createPlot(
        campaignId: activeCampaignId,
        producerId: producerId,
        name: 'Lote Activo',
        areaScale2: 1000,
      );
      final closedPlotId = await fixture.createPlot(
        campaignId: closedCampaignId,
        producerId: producerId,
        name: 'Lote Cerrado',
        areaScale2: 1000,
      );
      final supplierId = await fixture.createSupplier(name: 'Prov');
      final productId = await fixture.createProduct(name: 'Producto X');

      // 1.0000 L stock available.
      await fixture.compras.createPurchase(
        PurchaseDraft(
          campaignId: activeCampaignId,
          supplierId: supplierId,
          number: 'FAC-1',
          date: '2026-05-01',
          declaredCents: 10000,
          lines: [
            PurchaseLineDraft(
              productId: productId,
              quantity: 10000,
              unitPriceOriginal: 1000000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );

      // Duplicate product lines rejected.
      await expectLater(
        fixture.seedTreatments.createTreatment(
          SeedTreatmentDraft(
            campaignId: activeCampaignId,
            plotId: activePlotId,
            date: '2026-05-10',
            bagCount: 1,
            bagWeightKg: 125000, // 12.5000 kg -> 0.0125 tn
            lines: [
              SeedTreatmentLineDraft(
                productId: productId,
                dosePerTonneScale6: 1004000,
              ),
              SeedTreatmentLineDraft(
                productId: productId,
                dosePerTonneScale6: 1003999,
              ),
            ],
          ),
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );

      // Closed campaign rejected.
      await expectLater(
        fixture.seedTreatments.createTreatment(
          SeedTreatmentDraft(
            campaignId: closedCampaignId,
            plotId: closedPlotId,
            date: '2026-05-10',
            bagCount: 1,
            bagWeightKg: 500000,
            lines: [
              SeedTreatmentLineDraft(
                productId: productId,
                dosePerTonneScale6: 1000000,
              ),
            ],
          ),
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );

      // Cross-campaign plot rejected.
      await expectLater(
        fixture.seedTreatments.createTreatment(
          SeedTreatmentDraft(
            campaignId: activeCampaignId,
            plotId: closedPlotId,
            date: '2026-05-10',
            bagCount: 1,
            bagWeightKg: 500000,
            lines: [
              SeedTreatmentLineDraft(
                productId: productId,
                dosePerTonneScale6: 1000000,
              ),
            ],
          ),
        ),
        throwsA(isA<StockAllocationValidationException>()),
      );

      // Insufficient stock (requested 2.0000 L > 1.0000 L) rolls back atomically.
      await expectLater(
        fixture.seedTreatments.createTreatment(
          SeedTreatmentDraft(
            campaignId: activeCampaignId,
            plotId: activePlotId,
            date: '2026-05-10',
            bagCount: 20,
            bagWeightKg: 500000, // 1.0 tn
            lines: [
              SeedTreatmentLineDraft(
                productId: productId,
                dosePerTonneScale6: 2000000, // 2.0 L
                shortagePolicy: StockShortagePolicy.block,
              ),
            ],
          ),
        ),
        throwsA(isA<InsufficientStockException>()),
      );

      expect(
        await fixture.db.select(fixture.db.siembraTratamientos).get(),
        isEmpty,
      );
      expect(
        await fixture.db.select(fixture.db.siembraTratamientoItems).get(),
        isEmpty,
      );
      expect(await fixture.db.select(fixture.db.aplicaciones).get(), isEmpty);
      expect(
        await fixture.db.select(fixture.db.aplicacionItems).get(),
        isEmpty,
      );
      final lotAfterRollback = await fixture.db
          .select(fixture.db.lotesStock)
          .getSingle();
      expect(lotAfterRollback.cantidadDisponible, 10000);

      // Exact single-round boundary: 1 bag * 12.5000 kg * 1.004000 = 0.0126 (126).
      final okId = await fixture.seedTreatments.createTreatment(
        SeedTreatmentDraft(
          campaignId: activeCampaignId,
          plotId: activePlotId,
          date: '2026-05-10',
          bagCount: 1,
          bagWeightKg: 125000,
          lines: [
            SeedTreatmentLineDraft(
              productId: productId,
              dosePerTonneScale6: 1004000,
            ),
          ],
        ),
      );
      final detail = await fixture.seedTreatments.watchDetail(okId).first;
      expect(detail!.items.single.quantityScale4, 126);
    } finally {
      await fixture.close();
    }
  });

  test('blocks legacy foliar cloning of seed treatments, supports pending uncosted indication and settlement, reversal, and separates foliar vs inoculant subtotals in campaign report', () async {
    final fixture = _SeedTestFixture.open();
    try {
      final campaignId = await fixture.createCampaign(name: 'Invierno 2026');
      final producerId = await fixture.createProducer(name: 'Carlos Ruiz');
      final plot1Id = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Lote 1',
        areaScale2: 1000, // 10.00 ha
      );
      final plot2Id = await fixture.createPlot(
        campaignId: campaignId,
        producerId: producerId,
        name: 'Lote 2',
        areaScale2: 2000, // 20.00 ha
      );
      final supplierId = await fixture.createSupplier(name: 'AgroSur');
      final foliarProductId = await fixture.createProduct(
        name: 'Producto Foliar',
        unit: 'L',
        category: 'HERBICIDA',
      );
      final seedLiquidProductId = await fixture.createProduct(
        name: 'Producto Semilla L',
        unit: 'L',
        category: 'INOCULANTE',
      );
      final seedPowderProductId = await fixture.createProduct(
        name: 'Producto Semilla g',
        unit: 'g',
        category: 'OTRO',
      );

      await fixture.compras.createPurchase(
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'FAC-MIX',
          date: '2026-05-01',
          declaredCents: 110000,
          lines: [
            PurchaseLineDraft(
              productId: foliarProductId,
              quantity: 100000, // 10 L
              unitPriceOriginal: 500000, // 50 Bs/L
              destination: PurchaseDestinations.campanaActual,
            ),
            PurchaseLineDraft(
              productId: seedLiquidProductId,
              quantity: 50000, // 5 L
              unitPriceOriginal: 1000000, // 100 Bs/L
              destination: PurchaseDestinations.siembraInoculante,
            ),
            PurchaseLineDraft(
              productId: seedPowderProductId,
              quantity: 500000, // 50 g
              unitPriceOriginal: 20000, // 2 Bs/g
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );

      // Return 1 L of seedLiquidProductId -> 4 L net retained in purchase & stock.
      final mixItems = await fixture.compras.getItems(
        (await fixture.compras.watchPurchaseNotes(campaignId).first)
            .single
            .note
            .id,
      );
      final seedLiquidPurchaseItem = mixItems.singleWhere(
        (i) => i.productoId == seedLiquidProductId,
      );
      await fixture.compras.registerReturn(
        seedLiquidPurchaseItem.id,
        quantity: 10000,
      );

      // 1) Create a foliar application: 10 L * 50 Bs = 500.00 Bs.
      final foliarAppId = await fixture.aplicaciones.createApplication(
        ApplicationDraft(
          campaignId: campaignId,
          plotId: plot1Id,
          stageOrder: 1,
          stageName: 'Foliar 1',
          area: 1000,
          date: '2026-05-05',
          items: [
            ApplicationItemDraft(
              productId: foliarProductId,
              mode: ApplicationCalculationModes.dosisHa,
              value: 1000000, // 1.0 L/ha * 10 ha = 10 L
            ),
          ],
        ),
      );
      expect(foliarAppId, isNotEmpty);

      // 2) Create a seed treatment:
      // 50 bags * 50 kg = 2.5 tn
      // seedLiquidProductId: 2.0 L/tn -> 5.0 L requested (4.0 L covered @ 100 Bs = 400.00 Bs, 1.0 L pending uncosted!)
      // seedPowderProductId: 10.0 g/tn -> 25.0 g covered @ 2 Bs = 50.00 Bs
      final treatmentId = await fixture.seedTreatments.createTreatment(
        SeedTreatmentDraft(
          campaignId: campaignId,
          plotId: plot1Id,
          date: '2026-05-06',
          bagCount: 50,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(
              productId: seedLiquidProductId,
              dosePerTonneScale6: 2000000,
              shortagePolicy: StockShortagePolicy.pendingInvoice,
            ),
            SeedTreatmentLineDraft(
              productId: seedPowderProductId,
              dosePerTonneScale6: 10000000,
            ),
          ],
        ),
      );

      final detail = await fixture.seedTreatments
          .watchDetail(treatmentId)
          .first;

      // Guard: legacy foliar clone service must reject cloning a seed treatment!
      await expectLater(
        fixture.aplicaciones.clone(
          sourceApplicationId: detail!.summary.applicationId,
          targetPlotIds: [plot2Id],
        ),
        throwsA(isA<ApplicationCloneValidationException>()),
      );

      // Generic foliar applications list still shows only the foliar application.
      final foliarList = await fixture.aplicaciones
          .watchApplications(campaignId)
          .first;
      expect(foliarList, hasLength(1));
      expect(foliarList.single.id, foliarAppId);

      // Check campaign report before settling pending shortage.
      final reportWithPending = await fixture.seedTreatments
          .watchCampaignReport(campaignId)
          .first;
      expect(reportWithPending.totalBags, 50);
      expect(reportWithPending.totalTonnesScale7, BigInt.from(25000000));
      expect(reportWithPending.foliarSubtotal.applicationCount, 1);
      expect(reportWithPending.foliarSubtotal.grossCents, 50000);
      expect(reportWithPending.foliarSubtotal.netCents, 50000);
      expect(reportWithPending.foliarSubtotal.hasPendingUncosted, isFalse);

      expect(reportWithPending.inoculantSubtotal.applicationCount, 1);
      expect(reportWithPending.inoculantSubtotal.grossCents, 45000); // 400 + 50
      expect(reportWithPending.inoculantSubtotal.netCents, 45000);
      expect(reportWithPending.inoculantSubtotal.pendingItemCount, 1);
      expect(reportWithPending.inoculantSubtotal.hasPendingUncosted, isTrue);

      final liquidRec = reportWithPending.byProduct.singleWhere(
        (r) => r.productId == seedLiquidProductId,
      );
      expect(liquidRec.unit, 'L');
      expect(liquidRec.purchasedGrossQuantityScale4, 50000);
      expect(liquidRec.returnedQuantityScale4, 10000);
      expect(liquidRec.purchasedRetainedQuantityScale4, 40000);
      expect(liquidRec.appliedQuantityScale4, 50000);
      expect(liquidRec.allocatedQuantityScale4, 40000);
      expect(liquidRec.pendingQuantityScale4, 10000);
      expect(liquidRec.netRemainingQuantityScale4, -10000);
      expect(liquidRec.hasPendingUncosted, isTrue);

      final powderRec = reportWithPending.byProduct.singleWhere(
        (r) => r.productId == seedPowderProductId,
      );
      expect(powderRec.unit, 'g');
      expect(powderRec.purchasedRetainedQuantityScale4, 500000);
      expect(powderRec.appliedQuantityScale4, 250000);
      expect(powderRec.netRemainingQuantityScale4, 250000);
      expect(powderRec.hasPendingUncosted, isFalse);

      // Settle pending 1 L against a newly received SIEMBRA_INOCULANTE purchase @ 120 Bs/L.
      final settlePurchase = await fixture.compras.createPurchase(
        PurchaseDraft(
          campaignId: campaignId,
          supplierId: supplierId,
          number: 'FAC-S3',
          date: '2026-05-08',
          declaredCents: 12000,
          lines: [
            PurchaseLineDraft(
              productId: seedLiquidProductId,
              quantity: 10000,
              unitPriceOriginal: 1200000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
          ],
        ),
      );
      final settlePurchaseItem = (await fixture.compras.getItems(
        settlePurchase.noteId,
      )).single;
      final settleLot =
          await (fixture.db.select(
                fixture.db.lotesStock,
              )..where((t) => t.notaCompraItemId.equals(settlePurchaseItem.id)))
              .getSingle();

      final openShortages = await fixture.pendingShortages
          .watchOpenItems(campaignId, productId: seedLiquidProductId)
          .first;
      expect(openShortages, hasLength(1));
      await fixture.pendingShortages.settlePendingShortage(
        movementId: openShortages.single.movementId,
        targetLotId: settleLot.id,
      );

      final reportSettled = await fixture.seedTreatments
          .watchCampaignReport(campaignId)
          .first;
      expect(reportSettled.inoculantSubtotal.hasPendingUncosted, isFalse);
      expect(reportSettled.inoculantSubtotal.netCents, 57000); // 450 + 120
      final liquidSettled = reportSettled.byProduct.singleWhere(
        (r) => r.productId == seedLiquidProductId,
      );
      expect(liquidSettled.purchasedRetainedQuantityScale4, 50000);
      expect(liquidSettled.appliedQuantityScale4, 50000);
      expect(liquidSettled.allocatedQuantityScale4, 50000);
      expect(liquidSettled.pendingQuantityScale4, 0);
      expect(liquidSettled.netRemainingQuantityScale4, 0);
      expect(liquidSettled.appliedNetCents, 52000);

      // Reverse powder item -> stock restored, removed from applied/subtotals.
      final powderDetailItem = detail.items.singleWhere(
        (i) => i.productId == seedPowderProductId,
      );
      await fixture.seedTreatments.reverseItem(
        powderDetailItem.applicationItemId,
      );
      final reportAfterReverse = await fixture.seedTreatments
          .watchCampaignReport(campaignId)
          .first;
      expect(reportAfterReverse.inoculantSubtotal.netCents, 52000);
      final powderAfterReverse = reportAfterReverse.byProduct.singleWhere(
        (r) => r.productId == seedPowderProductId,
      );
      expect(powderAfterReverse.appliedQuantityScale4, 0);
      expect(powderAfterReverse.netRemainingQuantityScale4, 500000);
    } finally {
      await fixture.close();
    }
  });
}
