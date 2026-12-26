import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/data/producer_notebook_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/campanas/domain/producer_notebook_summary.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/conciliacion/data/campaign_close_service.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/excel_export_service.dart';
import 'package:agrohoy/features/exportacion/data/export_data_repository.dart';
import 'package:agrohoy/features/exportacion/data/integral_report_builder.dart';
import 'package:agrohoy/features/exportacion/data/integral_report_export_service.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Release Candidate v1.0.0 E2E (Drift v8): soy seed -> 3 producers -> USD/BOB mixed purchase & return -> '
    'quick note to operating cost & cash -> multi-price FIFO app & clone -> inoculants -> '
    'grain sale audit -> notebook & WhatsApp -> integral Excel/PDF -> zip backup/restore -> '
    'campaign close & stock/cash/partner carryover',
    () async {
      final tempDir = Directory.systemTemp.createTempSync('agrohoy_rc15_');
      final restoreDir = Directory.systemTemp.createTempSync('agrohoy_rc15_r_');
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(() async {
        await db.close();
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        if (restoreDir.existsSync()) restoreDir.deleteSync(recursive: true);
      });

      final campanas = CampanasRepository(db);
      final catalogo = CatalogoRepository(db);
      final compras = ComprasRepository(db);
      final terceroRepo = ThirdPartyPaymentsRepository(db);
      final inventario = InventarioRepository(db);
      final aplicaciones = AplicacionesRepository(db);
      final seedRepo = SeedTreatmentRepository(db);
      final fieldNotes = FieldNotesRepository(db);
      final costsRepo = OperatingCostsRepository(db);
      final cashRepo = CashLedgerRepository(db);
      final ventas = VentasRepository(db);
      final conciliacion = ConciliacionRepository(db);
      final closeSvc = CampaignCloseService(db);

      // 1) Base soy catalog seed + alias lookups
      final seedResult = await catalogo.seedDefaultSoyCatalog();
      expect(seedResult.insertedProducts, 25);
      expect(seedResult.insertedAliases, 17);

      final kaylarId =
          (await catalogo.watchCatalogo(query: 'Hyoga').first).single.producto.id;
      final benzoatoId =
          (await catalogo.watchCatalogo(query: 'Portento').first).single.producto.id;
      final paraquatId =
          (await catalogo.watchCatalogo(query: 'Gramason').first).single.producto.id;
      final bellatorId =
          (await catalogo.watchCatalogo(query: 'Bellator').first).single.producto.id;
      final germisprayId =
          (await catalogo.watchCatalogo(query: 'Germispray').first).single.producto.id;
      final germi100Id =
          (await catalogo.watchCatalogo(query: 'Germi-100').first).single.producto.id;

      // 2) Active campaign + 3 producers + plots + planned destination campaign
      final campId = await campanas.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-04-01',
      );
      final marcoId = await campanas.createProductor(nombre: 'Marco');
      final anaId = await campanas.createProductor(nombre: 'Ana');
      final joseId = await campanas.createProductor(nombre: 'José');
      final plotMarco = await campanas.createLote(
        campanaId: campId,
        productorId: marcoId,
        nombreLote: 'Norte Marco',
        hectareasScale2: 2000, // 20.00 ha
      );
      final plotAna = await campanas.createLote(
        campanaId: campId,
        productorId: anaId,
        nombreLote: 'Centro Ana',
        hectareasScale2: 1500, // 15.00 ha
      );
      final plotJose = await campanas.createLote(
        campanaId: campId,
        productorId: joseId,
        nombreLote: 'Sur José',
        hectareasScale2: 1000, // 10.00 ha
      );

      final nextCampId = await campanas.createCampana(
        nombre: 'Verano 26/27',
        estado: CampanaEstados.planificada,
        fechaInicio: '2026-10-01',
      );
      for (final (pid, name, ha) in [
        (marcoId, 'Norte Marco V', 2000),
        (anaId, 'Centro Ana V', 1500),
        (joseId, 'Sur José V', 1000),
      ]) {
        await campanas.createLote(
          campanaId: nextCampId,
          productorId: pid,
          nombreLote: name,
          hectareasScale2: ha,
        );
      }

      // 3) Opening cash balance + Marco prepaid Kaylar + mixed USD x 6.96 purchase
      await cashRepo.recordMovement(
        campaignId: campId,
        category: CashCategory.openingBalance,
        date: '2026-04-01',
        description: 'Saldo inicial caja',
        grossCents: 500000, // Bs 5000.00
      );
      await inventario.createInitialBalance(
        campaignId: campId,
        productId: kaylarId,
        ownerProducerId: marcoId,
        quantity: 100000, // 10 L
        unitCost: 1000000, // 100.00 Bs/L
        date: '2026-04-02',
      );

      final supplierId = await compras.createSupplier(name: 'Agro Centro');
      // 50 L Kaylar @ 15 USD + 3*2 L inoc @ 10 USD + 30 L Paraquat @ 5 USD + 5 kg Benzoato @ 20 USD
      // = 750 + 60 + 150 + 100 = 1060 USD * 6.96 = 7377.60 Bs (737760 cents)
      final mixedNote = await compras.createPurchase(
        PurchaseDraft(
          campaignId: campId,
          supplierId: supplierId,
          number: 'NV-USD-100',
          date: '2026-04-03',
          currency: PurchaseCurrencies.usd,
          exchangeRate: 69600,
          declaredCents: 737760,
          lines: [
            PurchaseLineDraft(
              productId: kaylarId,
              quantity: 500000, // 50 L
              unitPriceOriginal: 150000, // 15 USD (104.40 Bs)
              destination: PurchaseDestinations.campanaActual,
            ),
            PurchaseLineDraft(
              productId: bellatorId,
              quantity: 20000, // 2 L
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
            PurchaseLineDraft(
              productId: germisprayId,
              quantity: 20000,
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
            PurchaseLineDraft(
              productId: germi100Id,
              quantity: 20000,
              unitPriceOriginal: 100000,
              destination: PurchaseDestinations.siembraInoculante,
            ),
            PurchaseLineDraft(
              productId: paraquatId,
              quantity: 300000, // 30 L future
              unitPriceOriginal: 50000,
              destination: PurchaseDestinations.campanaFutura,
            ),
            PurchaseLineDraft(
              productId: benzoatoId,
              quantity: 50000, // 5 kg third party
              unitPriceOriginal: 200000,
              destination: PurchaseDestinations.terceroPorCobrar,
              thirdPartyName: 'Ing. Rojas',
            ),
          ],
        ),
      );
      expect(mixedNote.hasDiscrepancy, isFalse);

      final items = await compras.getItems(mixedNote.noteId);
      final kaylarItem = items.firstWhere((i) => i.productoId == kaylarId);
      await compras.registerReturn(kaylarItem.id, quantity: 50000); // -5 L -> 45 L bought + 10 L prepaid = 55 L

      final thirdPartyItem = items.firstWhere((i) => i.productoId == benzoatoId);
      await terceroRepo.recordPayment(
        itemId: thirdPartyItem.id,
        amountCents: 30000, // Bs 300.00
        date: '2026-04-04',
        registerInCashLedger: true,
      );

      // 4) Quick field note -> atomic conversion to direct USD operating cost + cash ledger
      final noteId = await fieldNotes.createNote(
        campaignId: campId,
        date: '2026-04-05',
        note: 'Trabajo tractor 100 USD',
        estimatedAmountCents: 69600,
      );
      final costId = await fieldNotes.convertNote(
        noteId: noteId,
        destinationType: FieldNoteDestinations.costoOperativo,
        saveDestination: () => costsRepo.save(
          OperatingCostDraft(
            campaignId: campId,
            date: '2026-04-05',
            kind: OperatingCostKind.machinery,
            detail: 'Trabajo tractor',
            recordingMode: OperatingCostRecordingMode.directAmount,
            currency: OperatingCostCurrency.usd,
            exchangeRateScale4: 69600,
            originalUnitPriceScale4: 1000000, // 100 USD -> 696.00 Bs
            allocationBasis: OperatingAllocationBasis.direct,
            producerIds: {marcoId},
          ),
          registerInCashLedger: true,
        ),
      );
      expect(costId, isNotEmpty);
      final convertedNote = await (db.select(
        db.apuntesCampo,
      )..where((t) => t.id.equals(noteId))).getSingle();
      expect(convertedNote.estado, FieldNoteStates.convertido);

      // 5) Multi-price application on Marco (20 L = 10 prepaid + 10 bought) + clone to Ana & Jose
      final marcoAppId = await aplicaciones.createApplication(
        ApplicationDraft(
          campaignId: campId,
          plotId: plotMarco,
          stageOrder: 1,
          stageName: '1.º Fung.',
          area: 2000,
          date: '2026-05-10',
          items: [
            ApplicationItemDraft(
              productId: kaylarId,
              mode: ApplicationCalculationModes.dosisHa,
              value: 1000000, // 1 L/ha -> 20 L
            ),
          ],
        ),
      );
      final marcoApp = (await aplicaciones.watchApplications(campId).first)
          .singleWhere((a) => a.id == marcoAppId);
      expect(marcoApp.grossCents, 204400); // 10*100 + 10*104.40 = 2044.00 Bs
      expect(marcoApp.netCents, 104400); // 10*104.40 = 1044.00 Bs (prepaid excluded)

      await aplicaciones.clone(
        sourceApplicationId: marcoAppId,
        targetPlotIds: [plotAna, plotJose],
      ); // consumes 15 L + 10 L = 25 L -> 10 L Kaylar remaining

      // Seed treatment using Bellator, Germispray, Germi-100: 20 bags * 50 kg = 1 TN * 1 L/TN = 1 L each
      await seedRepo.createTreatment(
        SeedTreatmentDraft(
          campaignId: campId,
          plotId: plotMarco,
          date: '2026-04-08',
          bagCount: 20,
          bagWeightKg: 500000,
          lines: [
            SeedTreatmentLineDraft(productId: bellatorId, dosePerTonneScale6: 1000000),
            SeedTreatmentLineDraft(productId: germisprayId, dosePerTonneScale6: 1000000),
            SeedTreatmentLineDraft(productId: germi100Id, dosePerTonneScale6: 1000000),
          ],
        ),
      );

      // 6) Grain sale liquidation with negative adjustment & digit-transposition audit
      final liqId = await ventas.createLiquidation(
        SaleLiquidationDraft(
          campaignId: campId,
          industry: 'Gravetal',
          grain: GrainTypes.soya,
          pricePerTonneScale4: 30000000, // 3000.00 Bs/TN
          printedTotalCents: 12765600, // 43052 - 500 = 42552 kg -> 42.552 * 3000 = 127656.00 Bs
          paymentState: SalePaymentStates.pagada,
          paymentDate: '2026-08-20',
          items: [
            GrainDeliveryItemDraft(
              plotId: plotMarco,
              producerId: marcoId,
              entryDate: '2026-08-18',
              guideNumber: 'GR-10',
              netWeightKgScale4: 430520000, // 43,052 kg
              discountKgScale4: 0,
              auditedLiquidWeightKgScale4: 435020000, // digit swap 05 vs 50
            ),
            GrainDeliveryItemDraft(
              plotId: plotMarco,
              producerId: marcoId,
              entryDate: '2026-08-19',
              guideNumber: 'AJ-01',
              netWeightKgScale4: -5000000, // -500 kg negative adjustment
              discountKgScale4: 0,
            ),
          ],
        ),
        registerInCashLedger: true,
      );
      final liqSummary = (await ventas.watchLiquidations(campId).first)
          .singleWhere((l) => l.liquidation.id == liqId);
      expect(liqSummary.audit.hasDigitTransposition, isTrue);

      // 7) Producer Notebook + WhatsApp + integral Excel/PDF + .zip backup/restore round-trip
      final notebook = await ProducerNotebookRepository(db).loadSummary(
        campaignId: campId,
        producerId: marcoId,
      );
      expect(notebook.grossRevenueCents, 12765600);
      expect(notebook.operatingCostCents, 69600);
      expect(notebook.netPayableTodayCents - notebook.realNetMarginCents, 100000); // Bs 1000 prepaid benefit
      final wa = buildProducerWhatsAppSummary(notebook);
      expect(wa, contains('Socio: Marco'));
      expect(wa, contains('Margen técnico'));

      final exportRepo = ExportDataRepository(db);
      final prodSnapshot = await exportRepo.loadProducerSnapshot(
        campaignId: campId,
        producerId: marcoId,
      );
      final excelFile = await ExcelExportService(
        supportDirectoryProvider: () async => tempDir,
      ).exportProducerWorkbookFile(prodSnapshot);
      final pdfFile = await PdfExportService(
        supportDirectoryProvider: () async => tempDir,
      ).exportProducerSettlementPdfFile(prodSnapshot);
      expect(excelFile.existsSync(), isTrue);
      expect(pdfFile.existsSync(), isTrue);

      final profReport = await ventas.getCampaignProfitability(campId);
      final profRow = profReport.rows.firstWhere(
        (r) => r.producerId == marcoId,
      );
      final integralData = buildProducerIntegralSettlement(
        campaignName: 'Invierno 2026',
        producerName: 'Marco',
        producerId: marcoId,
        profitability: profRow,
        operatingEntries: await costsRepo.watchEntries(campId).first,
      );
      final integralSvc = IntegralReportExportService(
        supportDirectoryProvider: () async => tempDir,
      );
      expect(integralSvc.buildExcel(integralData), isNotEmpty);

      final backupSvc = LocalBackupService(
        supportDirectoryProvider: () async => tempDir,
      );
      final backupResult = await backupSvc.createBackupZip(db: db);
      final backupZipFile = File(backupResult.zipPath);
      expect(backupZipFile.existsSync(), isTrue);

      final restoreSvc = LocalBackupService(
        supportDirectoryProvider: () async => restoreDir,
      );
      final validation = await restoreSvc.validateBackupZip(backupZipFile);
      expect(validation.isValid, isTrue, reason: validation.errorMessage);
      expect(validation.schemaVersion, 12);
      await restoreSvc.restoreFromBackupZip(
        zipFile: backupZipFile,
        closeActiveDatabase: () async {},
      );
      final restoredFile = File('${restoreDir.path}/agrohoy.sqlite');
      final restoredDb = AppDatabase(NativeDatabase(restoredFile));
      try {
        expect(await restoredDb.select(restoredDb.apuntesCampo).get(), hasLength(1));
        expect(await restoredDb.select(restoredDb.costosOperativos).get(), hasLength(1));
        expect(await restoredDb.select(restoredDb.cajaMovimientos).get(), hasLength(4));
        expect(
          await restoredDb.select(restoredDb.movimientosKardex).get(),
          hasLength((await db.select(db.movimientosKardex).get()).length),
        );
      } finally {
        await restoredDb.close();
      }

      // 8) Physical counts + transactional close with stock/cash/partner carryover
      for (final (prodId, qty, refCost) in [
        (kaylarId, 100000, 1044000), // 10 L left
        (bellatorId, 10000, 696000), // 1 L left
        (germisprayId, 10000, 696000),
        (germi100Id, 10000, 696000),
      ]) {
        await conciliacion.recordPhysicalCount(
          campaignId: campId,
          productId: prodId,
          date: '2026-08-30',
          physicalQuantity: qty,
          referenceUnitCost: refCost,
        );
      }

      final closeResult = await closeSvc.closeCampaignAndCarryOver(
        CampaignCloseRequest(
          closingCampaignId: campId,
          closeDate: '2026-08-31',
          nextCampaign: UseExistingNextCampaign(campaignId: nextCampId),
          carryOverCashBalance: true,
          carryOverPartnerBalances: true,
        ),
      );
      expect(closeResult.carriedOverPrepaidLotCount, 4);
      expect(closeResult.transferredFutureLotCount, 1);
      expect(closeResult.carriedCashCents, 500000 + 30000 - 69600 + 12765600);
      expect(closeResult.carriedPartnerCount, 3);
      expect(closeResult.skippedPartnerNames, isEmpty);

      final closedCampaign = await (db.select(
        db.campanas,
      )..where((t) => t.id.equals(campId))).getSingle();
      expect(closedCampaign.estado, CampanaEstados.cerrada);

      final nextLots = await (db.select(
        db.lotesStock,
      )..where((t) => t.campanaId.equals(nextCampId))).get();
      expect(
        nextLots
            .where((l) => l.productoId == paraquatId && l.esPrepagado == 0)
            .single
            .cantidadDisponible,
        300000,
      );
      expect(
        await (db.select(
          db.arrastresSaldosSocios,
        )..where((t) => t.campanaDestinoId.equals(nextCampId))).get(),
        hasLength(3),
      );
    },
  );
}
