import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/conciliacion/data/campaign_close_service.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/exportacion/data/excel_export_service.dart';
import 'package:agrohoy/features/exportacion/data/export_data_repository.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('v1.0.0 acceptance smoke test: clean install -> USD/BOB purchases & return -> '
      'multi-price app & clone -> inoculant -> physical count -> grain sale -> '
      'Excel/PDF export -> campaign close & carryover', () async {
    final tempDir = Directory.systemTemp.createTempSync('agrohoy_smoke_');
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(() async {
      await db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final campanas = CampanasRepository(db);
    final catalogo = CatalogoRepository(db);
    final compras = ComprasRepository(db);
    final aplicaciones = AplicacionesRepository(db);
    final seedRepo = SeedTreatmentRepository(db);
    final conciliacion = ConciliacionRepository(db);
    final ventas = VentasRepository(db);
    final exportRepo = ExportDataRepository(db);
    final excelSvc = ExcelExportService(
      supportDirectoryProvider: () async => tempDir,
    );
    final pdfSvc = PdfExportService(
      supportDirectoryProvider: () async => tempDir,
    );
    final closeSvc = CampaignCloseService(db);

    // 1) Campaign, 2 producers, 2 plots
    final campId = await campanas.createCampana(
      nombre: 'Verano 2026',
      estado: CampanaEstados.activa,
      fechaInicio: '2026-11-01',
    );
    final prodA = await campanas.createProductor(nombre: 'Carlos Mendoza');
    final prodB = await campanas.createProductor(nombre: 'María Flores');
    final plotA = await campanas.createLote(
      campanaId: campId,
      productorId: prodA,
      nombreLote: 'Norte',
      hectareasScale2: 2000, // 20.00 ha
    );
    final plotB = await campanas.createLote(
      campanaId: campId,
      productorId: prodB,
      nombreLote: 'Sur',
      hectareasScale2: 1000, // 10.00 ha
    );

    // 2) Products & supplier
    final glifoId = await catalogo.createProducto(
      nombreCanonico: 'Glifosato 480 SL',
      unidad: 'L',
      categoria: 'HERBICIDA',
    );
    final inocId = await catalogo.createProducto(
      nombreCanonico: 'Bradyrhizobium Liquido',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );
    final supplierId = await compras.createSupplier(name: 'Agro Salinas');

    // 3) Purchase in USD (exchange rate 6.96 -> 69600 scale4) + CAMPANA_FUTURA
    final usdNote = await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supplierId,
        number: 'NV-USD-1',
        date: '2026-11-02',
        currency: PurchaseCurrencies.usd,
        exchangeRate: 69600,
        declaredCents: 1044000, // 1500 USD * 6.96 = 10440.00 Bs
        lines: <PurchaseLineDraft>[
          PurchaseLineDraft(
            productId: glifoId,
            quantity: 1000000, // 100 L @ 10 USD (69.60 Bs)
            unitPriceOriginal: 100000,
          ),
          PurchaseLineDraft(
            productId: glifoId,
            quantity: 500000, // 50 L future @ 10 USD
            unitPriceOriginal: 100000,
            destination: PurchaseDestinations.campanaFutura,
          ),
        ],
      ),
    );
    expect(usdNote.hasDiscrepancy, isFalse);

    // Second BOB purchase at higher price + inoculant
    final bobNote = await compras.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supplierId,
        number: 'NV-BOB-2',
        date: '2026-11-03',
        declaredCents: 204000, // 20 L * 90 + 2 L * 120 = 2040.00 Bs
        lines: <PurchaseLineDraft>[
          PurchaseLineDraft(
            productId: glifoId,
            quantity: 200000, // 20 L @ 90.00 Bs
            unitPriceOriginal: 900000,
          ),
          PurchaseLineDraft(
            productId: inocId,
            quantity: 20000, // 2 L @ 120.00 Bs
            unitPriceOriginal: 1200000,
            destination: PurchaseDestinations.siembraInoculante,
          ),
        ],
      ),
    );
    expect(bobNote.hasDiscrepancy, isFalse);

    // Return 10 L from the second purchase -> 100 + 10 = 110 L glifo available
    final bobItems = await compras.getItems(bobNote.noteId);
    final glifoItemBob = bobItems.firstWhere((i) => i.productoId == glifoId);
    await compras.registerReturn(glifoItemBob.id, quantity: 100000);

    // 4) Application on Carlos (105 L -> 100 L @ 69.60 + 5 L @ 90.00) & clone
    final appAId = await aplicaciones.createApplication(
      ApplicationDraft(
        campaignId: campId,
        plotId: plotA,
        stageOrder: 1,
        stageName: 'Desecación',
        area: 2000, // 20 ha
        date: '2026-11-05',
        items: <ApplicationItemDraft>[
          ApplicationItemDraft(
            productId: glifoId,
            value: 5250000, // 5.25 L/ha * 20 ha = 105 L
            mode: ApplicationCalculationModes.dosisHa,
          ),
        ],
      ),
    );
    final apps = await aplicaciones.watchApplications(campId).first;
    final appDetail = apps.singleWhere((a) => a.id == appAId);
    expect(appDetail.grossCents, 741000); // 100*69.60 + 5*90 = 7410.00 Bs

    final smallAppId = await aplicaciones.createApplication(
      ApplicationDraft(
        campaignId: campId,
        plotId: plotA,
        stageOrder: 2,
        stageName: 'Repaso',
        area: 2000,
        date: '2026-11-06',
        items: <ApplicationItemDraft>[
          ApplicationItemDraft(
            productId: glifoId,
            value: 100000, // 0.1 L/ha * 20 ha = 2.0000 L
            mode: ApplicationCalculationModes.dosisHa,
          ),
        ],
      ),
    );
    await aplicaciones.clone(
      sourceApplicationId: smallAppId,
      targetPlotIds: <String>[plotB],
      allowCommonPrepaid: true,
    ); // consumes 0.1 * 10 ha = 1.0000 L -> 2.0000 L remaining

    // 5) Seed treatment (inoculant): 20 bags * 50 kg = 1.0000 tn * 1.0 L/tn = 1.0000 L
    await seedRepo.createTreatment(
      SeedTreatmentDraft(
        campaignId: campId,
        plotId: plotA,
        date: '2026-11-07',
        bagCount: 20,
        bagWeightKg: 500000, // 50 kg -> 1000 kg = 1.0000 tn
        lines: <SeedTreatmentLineDraft>[
          SeedTreatmentLineDraft(
            productId: inocId,
            dosePerTonneScale6: 1000000, // 1.0 L/tn
          ),
        ],
      ),
    );

    // 6) Physical counts (exact match: 2.0000 L glifo, 1.0000 L inoc)
    await conciliacion.recordPhysicalCount(
      campaignId: campId,
      productId: glifoId,
      date: '2026-11-20',
      physicalQuantity: 20000,
      referenceUnitCost: 900000,
    );
    await conciliacion.recordPhysicalCount(
      campaignId: campId,
      productId: inocId,
      date: '2026-11-20',
      physicalQuantity: 10000,
      referenceUnitCost: 1200000,
    );

    // 7) Harvest grain sale
    await ventas.createLiquidation(
      SaleLiquidationDraft(
        campaignId: campId,
        industry: 'Gravetal',
        grain: GrainTypes.soya,
        pricePerTonneScale4: 30000000, // 3000.00 Bs/tn
        printedTotalCents: 6000000, // 20 tn * 3000 = 60,000.00 Bs
        paymentState: SalePaymentStates.pagada,
        paymentDate: '2026-11-25',
        items: <GrainDeliveryItemDraft>[
          GrainDeliveryItemDraft(
            plotId: plotA,
            entryDate: '2026-11-25',
            guideNumber: 'GR-001',
            netWeightKgScale4: 200000000, // 20,000 kg = 20 tn
          ),
        ],
      ),
    );

    // 8) Excel & PDF exports
    final prodSnapshot = await exportRepo.loadProducerSnapshot(
      campaignId: campId,
      producerId: prodA,
    );
    final campSnapshot = await exportRepo.loadCampaignSnapshot(
      campaignId: campId,
    );
    final prodXlsx = await excelSvc.exportProducerWorkbookFile(prodSnapshot);
    final campXlsx = await excelSvc.exportCampaignWorkbookFile(campSnapshot);
    final prodPdf = await pdfSvc.exportProducerSettlementPdfFile(prodSnapshot);
    expect(prodXlsx.existsSync(), isTrue);
    expect(campXlsx.existsSync(), isTrue);
    expect(prodPdf.existsSync(), isTrue);

    // 9) Close campaign & verify carryover (2 L glifo + 1 L inoc prepaid + 50 L future)
    final closeResult = await closeSvc.closeCampaignAndCarryOver(
      CampaignCloseRequest(
        closingCampaignId: campId,
        closeDate: '2026-11-30',
        nextCampaign: const CreateNextCampaign(
          nombre: 'Invierno 2027',
          fechaInicio: '2027-04-01',
        ),
      ),
    );
    expect(closeResult.carriedOverPrepaidLotCount, 2);
    expect(closeResult.transferredFutureLotCount, 1);

    final nextLots = await (db.select(
      db.lotesStock,
    )..where((t) => t.campanaId.equals(closeResult.nextCampaignId))).get();
    final nextGlifoPrepaid = nextLots
        .where((l) => l.productoId == glifoId && l.esPrepagado == 1)
        .single;
    final nextGlifoFuture = nextLots
        .where((l) => l.productoId == glifoId && l.esPrepagado == 0)
        .single;
    expect(nextGlifoPrepaid.cantidadDisponible, 20000); // 2 L
    expect(nextGlifoFuture.cantidadDisponible, 500000); // 50 L
  });
}
