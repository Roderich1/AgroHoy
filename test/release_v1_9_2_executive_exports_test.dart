import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/third_party_payments_repository.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/custom_export_service.dart';
import 'package:agrohoy/features/exportacion/data/excel_export_service.dart';
import 'package:agrohoy/features/exportacion/data/export_data_repository.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/data/integral_report_export_service.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/exportacion/domain/integral_report_data.dart';
import 'package:agrohoy/features/exportacion/presentation/export_backup_page.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:drift/native.dart';
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_text_extraction.dart';

final class _RecordingShareService extends FileShareService {
  final List<String> sharedPaths = <String>[];

  @override
  Future<void> shareFile(
    String filePath, {
    String? subject,
    String? text,
  }) async {
    sharedPaths.add(filePath);
  }
}

Future<({
  String campaignId,
  String producerId,
  String thirdPartyItemId,
  String cashEntryId,
})> _seedCampaign(AppDatabase db) async {
  final campanasRepo = CampanasRepository(db);
  final catalogoRepo = CatalogoRepository(db);
  final comprasRepo = ComprasRepository(db);
  final invRepo = InventarioRepository(db);
  final appRepo = AplicacionesRepository(db);
  final cashRepo = CashLedgerRepository(db);
  final costRepo = OperatingCostsRepository(db);

  final campaignId = await campanasRepo.createCampana(
    nombre: 'Invierno 2026 Ñ',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-06-01',
  );
  final producerId = await campanasRepo.createProductor(nombre: 'Iñaki Áñez');
  final plotId = await campanasRepo.createLote(
    campanaId: campaignId,
    productorId: producerId,
    nombreLote: 'Lote Norte',
    hectareasScale2: 2000,
  );
  final glifoId = await catalogoRepo.createProducto(
    nombreCanonico: 'Glifosato 480',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  final supplierId = await comprasRepo.createSupplier(name: 'Agro Ñuflo');

  await invRepo.createInitialBalance(
    campaignId: campaignId,
    productId: glifoId,
    quantity: 100000,
    unitCost: 700000,
    date: '2026-06-01',
  );

  // June purchase
  final juneNote = await comprasRepo.createPurchase(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'NV-JUN-01',
      date: '2026-06-05',
      currency: PurchaseCurrencies.bob,
      exchangeRate: 10000,
      declaredCents: 160000,
      lines: [
        PurchaseLineDraft(
          productId: glifoId,
          quantity: 200000,
          unitPriceOriginal: 800000,
          destination: PurchaseDestinations.campanaActual,
        ),
      ],
    ),
  );
  expect(juneNote.noteId, isNotEmpty);

  // July purchase (includes third-party line for receipt test)
  final julyNote = await comprasRepo.createPurchase(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'NV-JUL-02',
      date: '2026-07-15',
      currency: PurchaseCurrencies.bob,
      exchangeRate: 10000,
      declaredCents: 180000,
      lines: [
        PurchaseLineDraft(
          productId: glifoId,
          quantity: 100000,
          unitPriceOriginal: 900000,
          destination: PurchaseDestinations.campanaActual,
        ),
        PurchaseLineDraft(
          productId: glifoId,
          quantity: 100000,
          unitPriceOriginal: 900000,
          destination: PurchaseDestinations.terceroPorCobrar,
          thirdPartyName: 'Peña Tercero',
        ),
      ],
    ),
  );
  final julyItems = await comprasRepo.getItems(julyNote.noteId);
  final tpItem = julyItems.singleWhere(
    (i) => i.destino == PurchaseDestinations.terceroPorCobrar,
  );

  // Applications in June & July
  await appRepo.createApplication(
    ApplicationDraft(
      campaignId: campaignId,
      plotId: plotId,
      stageOrder: 1,
      stageName: 'Herbicida',
      area: 2000,
      date: '2026-06-05',
      items: [
        ApplicationItemDraft(
          productId: glifoId,
          value: 500000,
          mode: ApplicationCalculationModes.dosisHa,
          allowCommonPrepaid: true,
        ),
      ],
    ),
  );
  await appRepo.createApplication(
    ApplicationDraft(
      campaignId: campaignId,
      plotId: plotId,
      stageOrder: 2,
      stageName: 'Desecación',
      area: 2000,
      date: '2026-07-15',
      items: [
        ApplicationItemDraft(
          productId: glifoId,
          value: 500000,
          mode: ApplicationCalculationModes.dosisHa,
          allowCommonPrepaid: true,
        ),
      ],
    ),
  );

  // Cash entries in June & July (including '=1+1' formula-like description)
  await cashRepo.recordMovement(
    campaignId: campaignId,
    date: '2026-06-05',
    category: CashCategory.otherIncome,
    description: 'Ingreso junio',
    grossCents: 50000,
  );
  final julyCashId = await cashRepo.recordMovement(
    campaignId: campaignId,
    date: '2026-07-15',
    category: CashCategory.agriculturalExpense,
    description: '=1+1 gasto julio',
    grossCents: 12500,
  );

  // Operating costs in June & July
  await costRepo.save(
    OperatingCostDraft(
      campaignId: campaignId,
      date: '2026-06-05',
      kind: OperatingCostKind.machinery,
      detail: 'Flete junio',
      quantityScale4: 10000,
      unitPriceScale4: 2000000,
      allocationBasis: OperatingAllocationBasis.direct,
      producerIds: {producerId},
    ),
  );
  await costRepo.save(
    OperatingCostDraft(
      campaignId: campaignId,
      date: '2026-07-15',
      kind: OperatingCostKind.diesel,
      detail: 'Diésel julio',
      quantityScale4: 10000,
      unitPriceScale4: 3500000,
      allocationBasis: OperatingAllocationBasis.direct,
      producerIds: {producerId},
    ),
  );

  return (
    campaignId: campaignId,
    producerId: producerId,
    thirdPartyItemId: tpItem.id,
    cashEntryId: julyCashId,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Excel corporate design applies styles, borders, formats, column widths, and Tablero Ejecutivo formulas',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final seeded = await _seedCampaign(db);

      final repo = ExportDataRepository(db);
      final excelService = ExcelExportService();
      final producerSnap = await repo.loadProducerSnapshot(
        campaignId: seeded.campaignId,
        producerId: seeded.producerId,
        generatedDateIso: '2026-07-20',
      );
      final campaignSnap = await repo.loadCampaignSnapshot(
        campaignId: seeded.campaignId,
        generatedDateIso: '2026-07-20',
      );

      final prodBook = Excel.decodeBytes(
        excelService.buildProducerWorkbookBytes(producerSnap),
      );
      final planilla = prodBook.tables[ExcelExportService.sheetPlanilla]!;
      expect(
        planilla.cell(CellIndex.indexByString('A1')).cellStyle?.backgroundColor,
        isNot(ExcelColor.none),
      );
      expect(
        planilla.cell(CellIndex.indexByString('A5')).cellStyle?.backgroundColor,
        isNot(ExcelColor.none),
      );
      expect(
        planilla.cell(CellIndex.indexByString('J6')).cellStyle?.numberFormat.formatCode,
        '#,##0.00',
      );
      expect(
        planilla.cell(CellIndex.indexByString('A5')).cellStyle?.topBorder.borderStyle,
        isNotNull,
      );
      expect(planilla.getColumnWidth(3), greaterThan(10));

      final campBook = Excel.decodeBytes(
        excelService.buildCampaignWorkbookBytes(campaignSnap),
      );
      expect(
        campBook.tables.keys.first,
        ExcelExportService.sheetTableroEjecutivo,
      );
      final dashboard =
          campBook.tables[ExcelExportService.sheetTableroEjecutivo]!;
      expect(
        dashboard.cell(CellIndex.indexByString('A1')).cellStyle?.backgroundColor,
        isNot(ExcelColor.none),
      );
      expect(
        dashboard.cell(CellIndex.indexByString('B6')).value,
        isA<FormulaCellValue>(),
      );
      expect(
        (dashboard.cell(CellIndex.indexByString('B6')).value as FormulaCellValue)
            .formula,
        contains(ExcelExportService.sheetCuadreFisico),
      );
      expect(
        (dashboard.cell(CellIndex.indexByString('B8')).value as FormulaCellValue)
            .formula,
        contains(ExcelExportService.sheetPuenteFinanciero),
      );
      expect(
        (dashboard.cell(CellIndex.indexByString('B11')).value as FormulaCellValue)
            .formula,
        contains(ExcelExportService.sheetCuentasCobrar),
      );
      expect(
        (dashboard.cell(CellIndex.indexByString('B14')).value as FormulaCellValue)
            .formula,
        contains(ExcelExportService.sheetVentasMargenes),
      );
      expect(dashboard.getColumnWidth(0), greaterThan(10));

      final integralBook = Excel.decodeBytes(
        IntegralReportExportService().buildExcel(
          IntegralReportData(
            title: 'Resumen Ejecutivo',
            campaignName: 'Invierno 2026 Ñ',
            fileStem: 'exec_test',
            sections: [
              IntegralReportSection(
                title: 'Resumen',
                headers: const ['Concepto', 'Importe (Bs)'],
                rows: const [
                  [IntegralReportText('Total Ingresos'), IntegralReportMoney(125050)],
                ],
              ),
            ],
          ),
        ),
      );
      final intSheet = integralBook.tables['01 Resumen']!;
      expect(
        intSheet.cell(CellIndex.indexByString('A1')).cellStyle?.backgroundColor,
        isNot(ExcelColor.none),
      );
      expect(
        intSheet.cell(CellIndex.indexByString('B7')).cellStyle?.numberFormat.formatCode,
        '#,##0.00',
      );
      expect(intSheet.getColumnWidth(0), greaterThan(10));
    },
  );

  test(
    'executive PDFs preserve Unicode and embed exactly 2 Roboto fonts (settlement, integral, cash & third-party receipts)',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final seeded = await _seedCampaign(db);

      final tpRepo = ThirdPartyPaymentsRepository(db);
      final paymentId = await tpRepo.registerPayment(
        itemId: seeded.thirdPartyItemId,
        date: '2026-07-18',
        amountCents: 45000,
        notes: 'Abono inicial Ñ',
      );
      final tpAccounts = await tpRepo.watchAccounts(seeded.campaignId).first;
      final tpAccount = tpAccounts.firstWhere(
        (a) => a.item.id == seeded.thirdPartyItemId,
      );
      final payment = tpAccount.payments.firstWhere((p) => p.id == paymentId);

      final cashSnapshot = await CashLedgerRepository(
        db,
      ).getSnapshot(seeded.campaignId);
      final cashEntry = cashSnapshot.entries.firstWhere(
        (e) => e.id == seeded.cashEntryId,
      );
      final producerSnap = await ExportDataRepository(db).loadProducerSnapshot(
        campaignId: seeded.campaignId,
        producerId: seeded.producerId,
        generatedDateIso: '2026-07-20',
      );

      final pdfService = PdfExportService();
      final docs = <String, Uint8List>{
        'settlement': await pdfService.buildProducerSettlementPdfBytes(
          producerSnap,
          compress: false,
        ),
        'cash': await pdfService.buildCashMovementReceiptPdfBytes(
          campaignName: 'Invierno 2026 Ñ',
          entry: cashEntry,
          compress: false,
        ),
        'third_party': await pdfService.buildThirdPartyPaymentReceiptPdfBytes(
          account: tpAccount,
          payment: payment,
          compress: false,
        ),
        'integral': await IntegralReportExportService().buildPdf(
          IntegralReportData(
            title: 'Informe Ejecutivo Ñ',
            campaignName: 'Campaña Invierno 2026 Ñ',
            fileStem: 'exec_pdf',
            sections: [
              IntegralReportSection(
                title: 'Resumen',
                headers: const ['Concepto', 'Importe (Bs)'],
                rows: const [
                  [IntegralReportText('Total general'), IntegralReportMoney(98765)],
                ],
              ),
            ],
          ),
          compress: false,
        ),
      };

      for (final entry in docs.entries) {
        final pdfText = latin1.decode(entry.value, allowInvalid: true);
        expect(pdfText, startsWith('%PDF-'), reason: entry.key);
        final embeddedFonts = RegExp(r'/FontFile2\s+(\d+) 0 R\b')
            .allMatches(pdfText)
            .map((m) => m[1])
            .toSet();
        expect(embeddedFonts, hasLength(2), reason: entry.key);
        final extracted = readEmbeddedFontTextRuns(pdfText).join(' ');
        expect(extracted, contains('Ñ'), reason: entry.key);
      }
    },
  );

  test(
    'CustomExportService filters modules/dates for .xlsx, .pdf, and UTF-8 BOM formula-safe .csv',
    () async {
      final supportDir = Directory.systemTemp.createTempSync('agrohoy_v192_');
      addTearDown(() {
        if (supportDir.existsSync()) {
          supportDir.deleteSync(recursive: true);
        }
      });

      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final seeded = await _seedCampaign(db);

      final service = CustomExportService(
        db,
        supportDirectoryProvider: () async => supportDir,
      );

      // .xlsx filtered to July with only compras + cajaComun
      final xlsxFile = await service.exportToFile(
        CustomExportRequest(
          campaignId: seeded.campaignId,
          format: CustomExportFormat.xlsx,
          modules: const {
            CustomExportModule.compras,
            CustomExportModule.cajaComun,
          },
          fromDateIso: '2026-07-01',
        ),
      );
      final decodedBook = Excel.decodeBytes(xlsxFile.readAsBytesSync());
      expect(
        decodedBook.tables.keys,
        ['01 Resumen de selección', '02 Compras', '03 Caja común'],
      );
      final comprasText = decodedBook.tables['02 Compras']!.rows
          .expand((r) => r)
          .map((c) => c?.value?.toString() ?? '')
          .join(' ');
      expect(comprasText, contains('NV-JUL-02'));
      expect(comprasText, isNot(contains('NV-JUN-01')));

      // .pdf custom
      final pdfFile = await service.exportToFile(
        CustomExportRequest(
          campaignId: seeded.campaignId,
          format: CustomExportFormat.pdf,
          modules: const {CustomExportModule.cajaComun},
          fromDateIso: '2026-07-01',
        ),
      );
      final pdfHeader = latin1.decode(
        pdfFile.readAsBytesSync().take(5).toList(),
      );
      expect(pdfHeader, '%PDF-');

      // .csv with UTF-8 BOM & formula neutralization on free text (not negative money)
      final csvFile = await service.exportToFile(
        CustomExportRequest(
          campaignId: seeded.campaignId,
          format: CustomExportFormat.csv,
          modules: const {
            CustomExportModule.compras,
            CustomExportModule.cajaComun,
          },
          fromDateIso: '2026-07-01',
        ),
      );
      final csvBytes = csvFile.readAsBytesSync();
      expect(csvBytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      final csvContent = utf8.decode(csvBytes.sublist(3));
      expect(csvContent, contains('NV-JUL-02'));
      expect(csvContent, isNot(contains('NV-JUN-01')));
      expect(csvContent, contains("'=1+1 gasto julio"));
      expect(csvContent, contains('-125.00'));
      expect(csvContent, isNot(contains("'-125.00")));

      final recent = await service.listRecentExports(limit: 5);
      expect(recent.length, 3);
    },
  );

  for (final brightness in <Brightness>[Brightness.light, Brightness.dark]) {
    testWidgets(
      'ExportBackupPage custom CSV flow and recent exports share work at 360x800 (${brightness.name})',
      (WidgetTester tester) async {
        final supportDir = Directory.systemTemp.createTempSync(
          'agrohoy_v192_ui_${brightness.name}_',
        );
        addTearDown(() {
          if (supportDir.existsSync()) {
            supportDir.deleteSync(recursive: true);
          }
        });

        final db = AppDatabase(NativeDatabase.memory());
        final share = _RecordingShareService();
        late String campId;

        await tester.runAsync(() async {
          final seeded = await _seedCampaign(db);
          campId = seeded.campaignId;
        });

        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                backupSupportDirProvider.overrideWithValue(
                  () async => supportDir,
                ),
                localBackupServiceProvider.overrideWithValue(
                  LocalBackupService(
                    supportDirectoryProvider: () async => supportDir,
                  ),
                ),
                fileShareServiceProvider.overrideWithValue(share),
              ],
              child: MaterialApp(
                theme: brightness == Brightness.light
                    ? AppTheme.light()
                    : AppTheme.dark(),
                home: ExportBackupPage(initialCampaignId: campId),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final configBtn = find.text('Configurar exportación a medida');
          await tester.scrollUntilVisible(
            configBtn,
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          final configButtonWidget = find.ancestor(
            of: configBtn,
            matching: find.byWidgetPredicate((w) => w is FilledButton),
          );
          expect(
            tester.getSize(configButtonWidget.first).height,
            greaterThanOrEqualTo(48),
          );
          await tester.tap(configBtn);
          await tester.pumpAndSettle();

          await tester.tap(find.text('CSV (.csv)'));
          await tester.pumpAndSettle();

          final generateBtn = find.text('Generar y guardar');
          await Scrollable.ensureVisible(
            tester.element(generateBtn),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(generateBtn);

          for (var i = 0; i < 80; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump();
            if (find
                .textContaining('Reporte generado:')
                .evaluate()
                .isNotEmpty) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 100)),
              );
              await tester.pumpAndSettle();
              break;
            }
          }

          final recentTitle = find.text('Exportaciones recientes');
          await tester.scrollUntilVisible(
            recentTitle,
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pumpAndSettle();
          expect(recentTitle, findsOneWidget);
          ScaffoldMessenger.of(
            tester.element(recentTitle),
          ).hideCurrentSnackBar();
          await tester.pumpAndSettle();
          final shareRecentBtn = find.widgetWithText(
            OutlinedButton,
            'Compartir',
          );
          await Scrollable.ensureVisible(
            tester.element(shareRecentBtn.first),
            alignment: 0.5,
          );
          await tester.pumpAndSettle();
          await tester.tap(shareRecentBtn.first);
          await tester.pumpAndSettle();

          expect(share.sharedPaths, hasLength(1));
          expect(share.sharedPaths.single, endsWith('.csv'));
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
          tester.view.reset();
        }
      },
    );
  }
}
