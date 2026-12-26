import 'dart:convert';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/aplicaciones/data/seed_treatment_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/conciliacion/data/conciliacion_repository.dart';
import 'package:agrohoy/features/exportacion/data/excel_export_service.dart';
import 'package:agrohoy/features/exportacion/data/export_data_repository.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/native.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_text_extraction.dart';

num _readNumCell(CellValue? value) {
  if (value is IntCellValue) {
    return value.value;
  }
  if (value is DoubleCellValue) {
    return value.value;
  }
  throw StateError('Expected numeric cell value, got $value');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generates valid producer 3-sheet .xlsx, campaign 4-sheet .xlsx with dynamic formulas, and producer .pdf with exact totals', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    final campanasRepo = CampanasRepository(db);
    final catalogoRepo = CatalogoRepository(db);
    final inventarioRepo = InventarioRepository(db);
    final comprasRepo = ComprasRepository(db);
    final thirdPartyRepo = ThirdPartyPaymentsRepository(db);
    final aplicacionesRepo = AplicacionesRepository(db);
    final seedRepo = SeedTreatmentRepository(db);
    final conciliacionRepo = ConciliacionRepository(db);
    final ventasRepo = VentasRepository(db);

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
      hectareasScale2: 2000, // 20.00 ha
    );

    final glifoId = await catalogoRepo.createProducto(
      nombreCanonico: 'Glifosato 480 SL',
      unidad: 'L',
      categoria: 'HERBICIDA',
    );
    final bellatorId = await catalogoRepo.createProducto(
      nombreCanonico: 'Bellator',
      unidad: 'L',
      categoria: 'INOCULANTE',
    );
    final oberonId = await catalogoRepo.createProducto(
      nombreCanonico: 'Oberon',
      unidad: 'L',
      categoria: 'INSECTICIDA',
    );

    // Carlos private prepaid: 10 L @ 70 Bs
    await inventarioRepo.createInitialBalance(
      campaignId: campId,
      productId: glifoId,
      quantity: 100000,
      unitCost: 700000,
      date: '2026-05-01',
      ownerProducerId: prodCarlos,
    );

    final supplierId = await comprasRepo.createSupplier(name: 'Agro Salinas');
    // Multi-price purchase + third party + inoculant
    final note1 = await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supplierId,
        number: 'NV-101',
        date: '2026-05-02',
        currency: PurchaseCurrencies.bob,
        exchangeRate: 10000,
        declaredCents: 370000,
        lines: [
          PurchaseLineDraft(
            productId: glifoId,
            quantity: 200000, // 20 L @ 80 Bs = 1600 Bs
            unitPriceOriginal: 800000,
            destination: PurchaseDestinations.campanaActual,
          ),
          PurchaseLineDraft(
            productId: bellatorId,
            quantity: 100000, // 10 L @ 150 Bs = 1500 Bs
            unitPriceOriginal: 1500000,
            destination: PurchaseDestinations.siembraInoculante,
          ),
          PurchaseLineDraft(
            productId: oberonId,
            quantity: 20000, // 2 L @ 300 Bs = 600 Bs
            unitPriceOriginal: 3000000,
            destination: PurchaseDestinations.terceroPorCobrar,
            thirdPartyName: 'Ing. Vargas',
          ),
        ],
      ),
    );
    await comprasRepo.createPurchase(
      PurchaseDraft(
        campaignId: campId,
        supplierId: supplierId,
        number: 'NV-102',
        date: '2026-05-03',
        currency: PurchaseCurrencies.bob,
        exchangeRate: 10000,
        declaredCents: 368000,
        lines: [
          PurchaseLineDraft(
            productId: glifoId,
            quantity: 400000, // 40 L @ 92 Bs = 3680 Bs
            unitPriceOriginal: 920000,
            destination: PurchaseDestinations.campanaActual,
          ),
        ],
      ),
    );

    final note1Items = await comprasRepo.getItems(note1.noteId);
    final tpItem = note1Items.singleWhere(
      (i) => i.destino == PurchaseDestinations.terceroPorCobrar,
    );
    await thirdPartyRepo.registerPayment(
      itemId: tpItem.id,
      date: '2026-05-10',
      amountCents: 25000, // Bs 250.00 collected -> Bs 350.00 remaining
    );

    // Carlos seed treatment: 44 bags * 50 kg = 2.2 tn * 2 L/tn = 4.4 L Bellator @ 150 Bs = 660.00 Bs
    await seedRepo.createTreatment(
      SeedTreatmentDraft(
        campaignId: campId,
        plotId: plotCarlos,
        date: '2026-05-04',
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

    // Carlos foliar: 44 L Glifosato = 10 L prepaid (700 gross / 0 net) + 20 L NV-101 @ 80 (1600) + 14 L NV-102 @ 92 (1288)
    // Total foliar Carlos: Gross 3588.00 Bs, Net 2888.00 Bs
    // Total Carlos with inoculant: Gross 4248.00 Bs, Prepaid 700.00 Bs, Net 3548.00 Bs
    await aplicacionesRepo.createApplication(
      ApplicationDraft(
        campaignId: campId,
        plotId: plotCarlos,
        stageOrder: 1,
        stageName: 'Herbicida',
        area: 4400,
        date: '2026-05-06',
        items: [
          ApplicationItemDraft(
            productId: glifoId,
            value: 1000000,
            mode: ApplicationCalculationModes.dosisHa,
          ),
        ],
      ),
    );
    await aplicacionesRepo.createApplication(
      ApplicationDraft(
        campaignId: campId,
        plotId: plotMaria,
        stageOrder: 1,
        stageName: 'Herbicida',
        area: 2000,
        date: '2026-05-06',
        items: [
          ApplicationItemDraft(
            productId: glifoId,
            value: 1000000, // 20 L @ 92 = 1840.00 Bs
            mode: ApplicationCalculationModes.dosisHa,
          ),
        ],
      ),
    );

    // Physical counts
    await conciliacionRepo.recordPhysicalCount(
      campaignId: campId,
      productId: glifoId,
      date: '2026-08-30',
      physicalQuantity: 60000, // 6 L
      referenceUnitCost: 920000,
    );
    await conciliacionRepo.recordPhysicalCount(
      campaignId: campId,
      productId: bellatorId,
      date: '2026-08-30',
      physicalQuantity: 56000, // 5.6 L
      referenceUnitCost: 1500000,
    );

    // Harvest sale liquidation
    await ventasRepo.createLiquidation(
      SaleLiquidationDraft(
        campaignId: campId,
        industry: 'Prolega',
        grain: GrainTypes.soya,
        pricePerTonneScale4: 25000000,
        printedTotalCents: 35000000,
        items: [
          GrainDeliveryItemDraft(
            plotId: plotCarlos,
            entryDate: '2026-08-20',
            guideNumber: 'PR-1',
            netWeightKgScale4: 1000000000, // 100 TN -> 250,000.00 Bs
          ),
          GrainDeliveryItemDraft(
            plotId: plotMaria,
            entryDate: '2026-08-20',
            guideNumber: 'PR-2',
            netWeightKgScale4: 400000000, // 40 TN -> 100,000.00 Bs
          ),
        ],
      ),
    );

    final dataRepo = ExportDataRepository(db);
    final producerSnapshot = await dataRepo.loadProducerSnapshot(
      campaignId: campId,
      producerId: prodCarlos,
      generatedDateIso: '2026-08-31',
    );
    expect(producerSnapshot.foliarGrossCents, 358800);
    expect(producerSnapshot.foliarNetCents, 288800);
    expect(producerSnapshot.inoculantGrossCents, 66000);
    expect(producerSnapshot.inoculantNetCents, 66000);
    expect(producerSnapshot.totalGrossCents, 424800);
    expect(producerSnapshot.prepaidDiscountCents, 70000);
    expect(producerSnapshot.totalNetCents, 354800);

    // 1) Decode & verify Producer Excel (3 sheets + dynamic formulas)
    final excelService = ExcelExportService();
    final producerXlsx = excelService.buildProducerWorkbookBytes(
      producerSnapshot,
    );
    final producerBook = Excel.decodeBytes(producerXlsx);
    expect(
      producerBook.tables.keys,
      containsAll(<String>[
        ExcelExportService.sheetPlanilla,
        ExcelExportService.sheetResumen,
        ExcelExportService.sheetAnexoNotas,
      ]),
    );

    final planilla = producerBook.tables[ExcelExportService.sheetPlanilla]!;
    // Row 6 (index 5) is foliar row 1: applied=44, prepaid=10, chargeable formula =F6-G6
    expect(
      _readNumCell(planilla.cell(CellIndex.indexByString('F6')).value),
      44,
    );
    expect(
      _readNumCell(planilla.cell(CellIndex.indexByString('G6')).value),
      10,
    );
    expect(
      (planilla.cell(CellIndex.indexByString('H6')).value as FormulaCellValue)
          .formula,
      '=F6-G6',
    );
    expect(
      _readNumCell(planilla.cell(CellIndex.indexByString('K6')).value),
      2888,
    );
    // Foliar subtotal row (index 6 -> row 7) sums all foliar rows without omission
    expect(
      (planilla.cell(CellIndex.indexByString('K7')).value as FormulaCellValue)
          .formula,
      '=SUM(K6:K6)',
    );

    final resumen = producerBook.tables[ExcelExportService.sheetResumen]!;
    expect(
      (resumen.cell(CellIndex.indexByString('B7')).value as FormulaCellValue)
          .formula,
      "='Planilla Detallada'!J7",
    );
    expect(
      (resumen.cell(CellIndex.indexByString('B9')).value as FormulaCellValue)
          .formula,
      '=SUM(B7:B8)',
    );

    // 2) Decode & verify Campaign Excel (4 sheets + dynamic formulas)
    final campaignSnapshot = await dataRepo.loadCampaignSnapshot(
      campaignId: campId,
      generatedDateIso: '2026-08-31',
    );
    final campaignXlsx = excelService.buildCampaignWorkbookBytes(
      campaignSnapshot,
    );
    final campaignBook = Excel.decodeBytes(campaignXlsx);
    expect(
      campaignBook.tables.keys,
      containsAll(<String>[
        ExcelExportService.sheetCuadreFisico,
        ExcelExportService.sheetPuenteFinanciero,
        ExcelExportService.sheetCuentasCobrar,
        ExcelExportService.sheetVentasMargenes,
      ]),
    );

    final cuadreSheet =
        campaignBook.tables[ExcelExportService.sheetCuadreFisico]!;
    expect(
      (cuadreSheet.cell(CellIndex.indexByString('F4')).value
              as FormulaCellValue)
          .formula,
      '=D4-E4',
    );
    expect(
      (cuadreSheet.cell(CellIndex.indexByString('M6')).value
              as FormulaCellValue)
          .formula,
      '=SUM(M4:M5)',
    );

    final tpSheet = campaignBook.tables[ExcelExportService.sheetCuentasCobrar]!;
    expect(
      (tpSheet.cell(CellIndex.indexByString('J4')).value as FormulaCellValue)
          .formula,
      '=H4-I4',
    );

    final salesSheet =
        campaignBook.tables[ExcelExportService.sheetVentasMargenes]!;
    expect(
      (salesSheet.cell(CellIndex.indexByString('I4')).value as FormulaCellValue)
          .formula,
      '=E4-F4-H4',
    );
    expect(
      (salesSheet.cell(CellIndex.indexByString('E6')).value as FormulaCellValue)
          .formula,
      '=SUM(E4:E5)',
    );

    // 3) Verify Producer PDF (uncompressed text inspection + compressed real save)
    final pdfService = PdfExportService();
    final pdfBytesUncompressed = await pdfService
        .buildProducerSettlementPdfBytes(producerSnapshot, compress: false);
    expect(pdfBytesUncompressed.length, greaterThan(1000));
    final pdfText = latin1.decode(pdfBytesUncompressed, allowInvalid: true);
    expect(pdfText, startsWith('%PDF-'));
    final textRuns = readEmbeddedFontTextRuns(pdfText);
    for (final expectedToken in const <String>[
      'COMPROBANTE',
      'LIQUIDACIÓN',
      'Campaña:',
      'Agroquímicos',
      'Página',
      'Carlos',
      'Mendoza',
      'Invierno',
      '2026',
      '4248.00',
      '700.00',
      '3548.00',
      'Inoculantes',
      'líquida:',
      '245752.00',
    ]) {
      expect(textRuns, contains(expectedToken));
    }

    final pdfBytesCompressed = await pdfService.buildProducerSettlementPdfBytes(
      producerSnapshot,
      compress: true,
    );
    expect(latin1.decode(pdfBytesCompressed.take(5).toList()), '%PDF-');
  });
}
