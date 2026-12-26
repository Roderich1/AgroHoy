import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../ventas/domain/producer_profitability.dart';
import '../../ventas/domain/sale_audit.dart';
import '../domain/export_models.dart';

/// Generates dynamic-formula `.xlsx` workbooks per producer and per campaign
/// without omitting rows from subtotals.
class ExcelExportService {
  ExcelExportService({Future<Directory> Function()? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const String sheetPlanilla = 'Planilla Detallada';
  static const String sheetResumen = 'Resumen';
  static const String sheetAnexoNotas = 'Anexo de Notas';

  static const String sheetCuadreFisico = 'Cuadre Físico';
  static const String sheetPuenteFinanciero = 'Puente Financiero';
  static const String sheetCuentasCobrar = 'Cuentas por Cobrar';
  static const String sheetVentasMargenes = 'Ventas de Soya y Márgenes';

  final Future<Directory> Function() _supportDirectoryProvider;

  /// Builds the 3-sheet `.xlsx` workbook for a single producer.
  Uint8List buildProducerWorkbookBytes(ProducerExportSnapshot snapshot) {
    final excel = Excel.createExcel();
    excel.rename('Sheet1', sheetPlanilla);

    final detailSheet = excel[sheetPlanilla];
    final summarySheet = excel[sheetResumen];
    final annexSheet = excel[sheetAnexoNotas];

    // ---- Sheet 1: Planilla Detallada ----
    _setText(detailSheet, 0, 0, 'AgroHoy - Planilla Detallada de Productor', bold: true);
    _setText(detailSheet, 1, 0, 'Campaña');
    _setText(detailSheet, 1, 1, snapshot.campaign.nombre);
    _setText(detailSheet, 1, 3, 'Fecha emisión');
    _setText(detailSheet, 1, 4, snapshot.generatedDateIso);

    _setText(detailSheet, 2, 0, 'Productor');
    _setText(detailSheet, 2, 1, snapshot.producer.nombre);
    _setText(detailSheet, 2, 3, 'Hectáreas');
    _setNumber(detailSheet, 2, 4, _scaleToNum(snapshot.totalHectareasScale2, 2));

    _setText(detailSheet, 3, 0, 'Lotes');
    _setText(
      detailSheet,
      3,
      1,
      snapshot.plotNames.isEmpty ? 'Principal' : snapshot.plotNames.join(', '),
    );

    const headers = <String>[
      'Fecha',
      'Etapa',
      'Lote',
      'Producto',
      'Unidad',
      'Cant. Aplicada',
      'Stock Prepagado',
      'Cant. a Cobrar',
      'Precio (Bs)',
      'Bruto (Bs)',
      'Neto (Bs)',
      'Desglose de Lotes',
    ];
    for (var col = 0; col < headers.length; col++) {
      _setText(detailSheet, 4, col, headers[col], bold: true);
    }

    var rowIdx = 5; // 0-based -> Excel row 6
    final foliarStartRow = rowIdx + 1;
    if (snapshot.foliarLines.isEmpty) {
      _setText(detailSheet, rowIdx, 0, '-');
      _setText(detailSheet, rowIdx, 3, 'Sin aplicaciones foliares');
      for (var col = 5; col <= 10; col++) {
        _setNumber(detailSheet, rowIdx, col, 0);
      }
      rowIdx++;
    } else {
      for (final line in snapshot.foliarLines) {
        final excelRow = rowIdx + 1;
        _setText(detailSheet, rowIdx, 0, line.date);
        _setText(
          detailSheet,
          rowIdx,
          1,
          '${line.stageOrder}. ${line.stageName}',
        );
        _setText(detailSheet, rowIdx, 2, line.plotName);
        _setText(detailSheet, rowIdx, 3, line.productName);
        _setText(detailSheet, rowIdx, 4, line.unit);
        _setNumber(detailSheet, rowIdx, 5, _scaleToNum(line.appliedQtyScale4, 4));
        _setNumber(detailSheet, rowIdx, 6, _scaleToNum(line.prepaidQtyScale4, 4));
        _setFormula(detailSheet, rowIdx, 7, '=F$excelRow-G$excelRow');
        _setNumber(
          detailSheet,
          rowIdx,
          8,
          _scaleToNum(line.effectiveUnitCostScale4, 4),
        );
        _setNumber(detailSheet, rowIdx, 9, _scaleToNum(line.grossCents, 2));
        _setNumber(detailSheet, rowIdx, 10, _scaleToNum(line.netCents, 2));
        _setText(detailSheet, rowIdx, 11, line.lotBreakdownLabel);
        rowIdx++;
      }
    }
    final foliarEndRow = rowIdx; // inclusive 1-based Excel row
    final foliarSubtotalRowIdx = rowIdx;
    final foliarSubtotalExcelRow = foliarSubtotalRowIdx + 1;
    _setText(
      detailSheet,
      foliarSubtotalRowIdx,
      3,
      'Subtotal Agroquímicos Foliares',
      bold: true,
    );
    for (final colLetter in <String>['F', 'G', 'H', 'J', 'K']) {
      final colIdx = _colIndex(colLetter);
      _setFormula(
        detailSheet,
        foliarSubtotalRowIdx,
        colIdx,
        '=SUM($colLetter$foliarStartRow:$colLetter$foliarEndRow)',
        bold: true,
      );
    }
    rowIdx++;

    rowIdx++; // blank separator
    _setText(
      detailSheet,
      rowIdx,
      0,
      'Inoculantes / Tratamiento de Semilla',
      bold: true,
    );
    rowIdx++;

    final inocStartRow = rowIdx + 1;
    if (snapshot.inoculantLines.isEmpty) {
      _setText(detailSheet, rowIdx, 0, '-');
      _setText(detailSheet, rowIdx, 3, 'Sin tratamientos de semilla');
      for (var col = 5; col <= 10; col++) {
        _setNumber(detailSheet, rowIdx, col, 0);
      }
      rowIdx++;
    } else {
      for (final line in snapshot.inoculantLines) {
        final excelRow = rowIdx + 1;
        _setText(detailSheet, rowIdx, 0, line.date);
        _setText(
          detailSheet,
          rowIdx,
          1,
          line.seedBasisLabel ?? line.stageName,
        );
        _setText(detailSheet, rowIdx, 2, line.plotName);
        _setText(detailSheet, rowIdx, 3, line.productName);
        _setText(detailSheet, rowIdx, 4, line.unit);
        _setNumber(detailSheet, rowIdx, 5, _scaleToNum(line.appliedQtyScale4, 4));
        _setNumber(detailSheet, rowIdx, 6, _scaleToNum(line.prepaidQtyScale4, 4));
        _setFormula(detailSheet, rowIdx, 7, '=F$excelRow-G$excelRow');
        _setNumber(
          detailSheet,
          rowIdx,
          8,
          _scaleToNum(line.effectiveUnitCostScale4, 4),
        );
        _setNumber(detailSheet, rowIdx, 9, _scaleToNum(line.grossCents, 2));
        _setNumber(detailSheet, rowIdx, 10, _scaleToNum(line.netCents, 2));
        _setText(detailSheet, rowIdx, 11, line.lotBreakdownLabel);
        rowIdx++;
      }
    }
    final inocEndRow = rowIdx;
    final inocSubtotalRowIdx = rowIdx;
    final inocSubtotalExcelRow = inocSubtotalRowIdx + 1;
    _setText(
      detailSheet,
      inocSubtotalRowIdx,
      3,
      'Subtotal Inoculantes',
      bold: true,
    );
    for (final colLetter in <String>['F', 'G', 'H', 'J', 'K']) {
      final colIdx = _colIndex(colLetter);
      _setFormula(
        detailSheet,
        inocSubtotalRowIdx,
        colIdx,
        '=SUM($colLetter$inocStartRow:$colLetter$inocEndRow)',
        bold: true,
      );
    }
    rowIdx++;

    rowIdx++;
    _setText(detailSheet, rowIdx, 3, 'TOTAL GENERAL PRODUCTOR', bold: true);
    _setFormula(
      detailSheet,
      rowIdx,
      9,
      '=J$foliarSubtotalExcelRow+J$inocSubtotalExcelRow',
      bold: true,
    );
    _setFormula(
      detailSheet,
      rowIdx,
      10,
      '=K$foliarSubtotalExcelRow+K$inocSubtotalExcelRow',
      bold: true,
    );

    // ---- Sheet 2: Resumen ----
    _setText(summarySheet, 0, 0, 'AgroHoy - Resumen de Liquidación', bold: true);
    _setText(summarySheet, 1, 0, 'Campaña');
    _setText(summarySheet, 1, 1, snapshot.campaign.nombre);
    _setText(summarySheet, 2, 0, 'Productor');
    _setText(summarySheet, 2, 1, snapshot.producer.nombre);
    _setText(summarySheet, 3, 0, 'Hectáreas Totales');
    _setNumber(summarySheet, 3, 1, _scaleToNum(snapshot.totalHectareasScale2, 2));
    _setText(summarySheet, 4, 0, 'Fecha Emisión');
    _setText(summarySheet, 4, 1, snapshot.generatedDateIso);

    _setText(summarySheet, 5, 0, 'Rubro', bold: true);
    _setText(summarySheet, 5, 1, 'Bruto (Bs)', bold: true);
    _setText(summarySheet, 5, 2, 'Neto a Cobrar (Bs)', bold: true);
    _setText(summarySheet, 5, 3, 'Descuento Prepagado (Bs)', bold: true);

    const quotedDetail = "'$sheetPlanilla'";
    _setText(summarySheet, 6, 0, 'Agroquímicos Foliares');
    _setFormula(summarySheet, 6, 1, '=$quotedDetail!J$foliarSubtotalExcelRow');
    _setFormula(summarySheet, 6, 2, '=$quotedDetail!K$foliarSubtotalExcelRow');
    _setFormula(summarySheet, 6, 3, '=B7-C7');

    _setText(summarySheet, 7, 0, 'Inoculantes / Semilla');
    _setFormula(summarySheet, 7, 1, '=$quotedDetail!J$inocSubtotalExcelRow');
    _setFormula(summarySheet, 7, 2, '=$quotedDetail!K$inocSubtotalExcelRow');
    _setFormula(summarySheet, 7, 3, '=B8-C8');

    _setText(summarySheet, 8, 0, 'TOTAL INSUMOS', bold: true);
    _setFormula(summarySheet, 8, 1, '=SUM(B7:B8)', bold: true);
    _setFormula(summarySheet, 8, 2, '=SUM(C7:C8)', bold: true);
    _setFormula(summarySheet, 8, 3, '=B9-C9', bold: true);

    _setText(summarySheet, 10, 0, 'Costo Neto por Hectárea (Bs/ha)', bold: true);
    _setFormula(summarySheet, 10, 1, '=IF(B4>0,ROUND(C9/B4,2),0)', bold: true);

    final profitRow = snapshot.profitabilityRow;
    if (profitRow != null && profitRow.liquidKgScale4 > 0) {
      _setText(summarySheet, 12, 0, 'Cosecha y Rentabilidad', bold: true);
      _setText(summarySheet, 13, 0, 'Toneladas Líquidas (TN)');
      _setNumber(
        summarySheet,
        13,
        1,
        _scaleToNum(profitRow.liquidKgScale4, 7),
      );
      _setText(summarySheet, 14, 0, 'Rendimiento (TN/ha)');
      _setFormula(summarySheet, 14, 1, '=IF(B4>0,ROUND(B14/B4,4),0)');
      _setText(summarySheet, 15, 0, 'Ingreso Bruto Venta (Bs)');
      _setNumber(summarySheet, 15, 1, _scaleToNum(profitRow.grossRevenueCents, 2));
      _setText(summarySheet, 16, 0, 'Margen Bruto tras Insumos (Bs)', bold: true);
      _setFormula(summarySheet, 16, 1, '=B16-B9', bold: true);
    }

    // ---- Sheet 3: Anexo de Notas ----
    _setText(
      annexSheet,
      0,
      0,
      'Anexo de Notas y Capas Consumidas (${snapshot.producer.nombre})',
      bold: true,
    );
    const annexHeaders = <String>[
      'Fecha',
      'Nro. Nota / Origen',
      'Proveedor',
      'Producto',
      'Unidad',
      'Moneda',
      'Tipo Cambio',
      'Precio Unit. (Bs)',
      'Cant. Consumida',
      'Importe Bruto (Bs)',
    ];
    for (var col = 0; col < annexHeaders.length; col++) {
      _setText(annexSheet, 2, col, annexHeaders[col], bold: true);
    }

    var annexRowIdx = 3; // Excel row 4
    final annexStartRow = annexRowIdx + 1;
    if (snapshot.noteAnnexLines.isEmpty) {
      _setText(annexSheet, annexRowIdx, 0, '-');
      _setText(annexSheet, annexRowIdx, 3, 'Sin consumos registrados');
      _setNumber(annexSheet, annexRowIdx, 8, 0);
      _setNumber(annexSheet, annexRowIdx, 9, 0);
      annexRowIdx++;
    } else {
      for (final line in snapshot.noteAnnexLines) {
        _setText(annexSheet, annexRowIdx, 0, line.date);
        _setText(annexSheet, annexRowIdx, 1, line.noteNumber);
        _setText(annexSheet, annexRowIdx, 2, line.supplierName);
        _setText(annexSheet, annexRowIdx, 3, line.productName);
        _setText(annexSheet, annexRowIdx, 4, line.unit);
        _setText(annexSheet, annexRowIdx, 5, line.currency);
        _setNumber(
          annexSheet,
          annexRowIdx,
          6,
          _scaleToNum(line.exchangeRateScale4, 4),
        );
        _setNumber(
          annexSheet,
          annexRowIdx,
          7,
          _scaleToNum(line.unitPriceBsScale4, 4),
        );
        _setNumber(
          annexSheet,
          annexRowIdx,
          8,
          _scaleToNum(line.consumedQtyScale4, 4),
        );
        _setNumber(annexSheet, annexRowIdx, 9, _scaleToNum(line.grossCents, 2));
        annexRowIdx++;
      }
    }
    final annexEndRow = annexRowIdx;
    _setText(annexSheet, annexRowIdx, 3, 'TOTAL ANEXO', bold: true);
    _setFormula(
      annexSheet,
      annexRowIdx,
      9,
      '=SUM(J$annexStartRow:J$annexEndRow)',
      bold: true,
    );

    final bytes = excel.save();
    if (bytes == null) {
      throw StateError('No se pudo generar el archivo Excel del productor.');
    }
    return Uint8List.fromList(bytes);
  }

  /// Builds the 4-sheet `.xlsx` general campaign workbook.
  Uint8List buildCampaignWorkbookBytes(CampaignExportSnapshot snapshot) {
    final excel = Excel.createExcel();
    excel.rename('Sheet1', sheetCuadreFisico);

    final cuadreSheet = excel[sheetCuadreFisico];
    final bridgeSheet = excel[sheetPuenteFinanciero];
    final thirdPartySheet = excel[sheetCuentasCobrar];
    final salesSheet = excel[sheetVentasMargenes];

    // ---- Sheet 1: Cuadre Físico ----
    _setText(
      cuadreSheet,
      0,
      0,
      'Cuadre Físico de Campaña - ${snapshot.campaign.nombre}',
      bold: true,
    );
    const cuadreHeaders = <String>[
      'Producto',
      'Unidad',
      'Stock Inicial',
      'Compras Recibidas',
      'Devoluciones',
      'Compras Netas',
      'Total Disponible',
      'Aplicado',
      'Sobrante Teórico',
      'Conteo Físico',
      'Desvío',
      'Precio Ref. (Bs)',
      'Valor Físico (Bs)',
      'Valor Teórico (Bs)',
    ];
    for (var col = 0; col < cuadreHeaders.length; col++) {
      _setText(cuadreSheet, 2, col, cuadreHeaders[col], bold: true);
    }

    var cuadreRowIdx = 3; // Excel row 4
    final cuadreStartRow = cuadreRowIdx + 1;
    if (snapshot.physicalItems.isEmpty) {
      _setText(cuadreSheet, cuadreRowIdx, 0, 'Sin movimientos de stock');
      for (var col = 2; col <= 13; col++) {
        _setNumber(cuadreSheet, cuadreRowIdx, col, 0);
      }
      cuadreRowIdx++;
    } else {
      for (final item in snapshot.physicalItems) {
        final r = cuadreRowIdx + 1;
        _setText(cuadreSheet, cuadreRowIdx, 0, item.productName);
        _setText(cuadreSheet, cuadreRowIdx, 1, item.unit);
        _setNumber(cuadreSheet, cuadreRowIdx, 2, _scaleToNum(item.initialStock, 4));
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          3,
          _scaleToNum(item.receivedPurchases, 4),
        );
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          4,
          _scaleToNum(item.returnedQuantity, 4),
        );
        _setFormula(cuadreSheet, cuadreRowIdx, 5, '=D$r-E$r');
        _setFormula(cuadreSheet, cuadreRowIdx, 6, '=C$r+F$r');
        _setNumber(cuadreSheet, cuadreRowIdx, 7, _scaleToNum(item.totalApplied, 4));
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          8,
          _scaleToNum(item.liveTheoreticalQuantity, 4),
        );
        if (item.isCounted) {
          _setNumber(
            cuadreSheet,
            cuadreRowIdx,
            9,
            _scaleToNum(item.physicalQuantity!, 4),
          );
          _setFormula(cuadreSheet, cuadreRowIdx, 10, '=J$r-I$r');
          _setNumber(
            cuadreSheet,
            cuadreRowIdx,
            11,
            _scaleToNum(item.referenceUnitCost ?? 0, 4),
          );
          _setFormula(cuadreSheet, cuadreRowIdx, 12, '=ROUND(J$r*L$r,2)');
        } else {
          _setText(cuadreSheet, cuadreRowIdx, 9, 'Sin contar');
          _setNumber(cuadreSheet, cuadreRowIdx, 10, 0);
          _setNumber(cuadreSheet, cuadreRowIdx, 11, 0);
          _setNumber(cuadreSheet, cuadreRowIdx, 12, 0);
        }
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          13,
          _scaleToNum(item.liveTheoreticalValueCents, 2),
        );
        cuadreRowIdx++;
      }
    }
    final cuadreEndRow = cuadreRowIdx;
    final cuadreTotalRowIdx = cuadreRowIdx;
    final cuadreTotalExcelRow = cuadreTotalRowIdx + 1;
    _setText(cuadreSheet, cuadreTotalRowIdx, 0, 'TOTALES', bold: true);
    _setFormula(
      cuadreSheet,
      cuadreTotalRowIdx,
      12,
      '=SUM(M$cuadreStartRow:M$cuadreEndRow)',
      bold: true,
    );
    _setFormula(
      cuadreSheet,
      cuadreTotalRowIdx,
      13,
      '=SUM(N$cuadreStartRow:N$cuadreEndRow)',
      bold: true,
    );

    // ---- Sheet 2: Puente Financiero ----
    _setText(
      bridgeSheet,
      0,
      0,
      'Puente Financiero y Liquidaciones - ${snapshot.campaign.nombre}',
      bold: true,
    );
    const prodHeaders = <String>[
      'Productor',
      'Hectáreas',
      'Costo Bruto (Bs)',
      'Descuento Prepagado (Bs)',
      'Saldo Neto a Pagar (Bs)',
    ];
    for (var col = 0; col < prodHeaders.length; col++) {
      _setText(bridgeSheet, 2, col, prodHeaders[col], bold: true);
    }

    var bridgeRowIdx = 3; // Excel row 4
    final prodStartRow = bridgeRowIdx + 1;
    if (snapshot.producerSettlements.isEmpty) {
      _setText(bridgeSheet, bridgeRowIdx, 0, 'Sin productores');
      for (var col = 1; col <= 4; col++) {
        _setNumber(bridgeSheet, bridgeRowIdx, col, 0);
      }
      bridgeRowIdx++;
    } else {
      for (final row in snapshot.producerSettlements) {
        _setText(bridgeSheet, bridgeRowIdx, 0, row.productor);
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          1,
          _scaleToNum(row.hectareasTotales ?? 0, 2),
        );
        _setNumber(bridgeSheet, bridgeRowIdx, 2, _scaleToNum(row.costoBrutoBs, 2));
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          3,
          _scaleToNum(row.descuentoPrepagadoBs, 2),
        );
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          4,
          _scaleToNum(row.saldoNetoPagarBs, 2),
        );
        bridgeRowIdx++;
      }
    }
    final prodEndRow = bridgeRowIdx;
    final prodTotalRowIdx = bridgeRowIdx;
    final prodTotalExcelRow = prodTotalRowIdx + 1;
    _setText(bridgeSheet, prodTotalRowIdx, 0, 'TOTAL PRODUCTORES', bold: true);
    for (final colLetter in <String>['B', 'C', 'D', 'E']) {
      _setFormula(
        bridgeSheet,
        prodTotalRowIdx,
        _colIndex(colLetter),
        '=SUM($colLetter$prodStartRow:$colLetter$prodEndRow)',
        bold: true,
      );
    }

    final summaryStartIdx = prodTotalRowIdx + 2;
    final egresoExcelRow = summaryStartIdx + 2;
    final cobrosExcelRow = summaryStartIdx + 3;
    final sobranteExcelRow = summaryStartIdx + 4;
    final recupExcelRow = summaryStartIdx + 5;
    final diffExcelRow = summaryStartIdx + 6;

    _setText(bridgeSheet, summaryStartIdx, 0, 'Puente Financiero (Caja)', bold: true);
    _setText(bridgeSheet, summaryStartIdx + 1, 0, 'Egreso Neto Campaña (Bs)');
    _setNumber(
      bridgeSheet,
      summaryStartIdx + 1,
      1,
      _scaleToNum(snapshot.cashBridge.netCampaignOutflowCents, 2),
    );
    _setText(bridgeSheet, summaryStartIdx + 2, 0, 'Cobros Netos a Productores (Bs)');
    _setFormula(bridgeSheet, summaryStartIdx + 2, 1, '=E$prodTotalExcelRow');
    _setText(bridgeSheet, summaryStartIdx + 3, 0, 'Valor del Sobrante Físico (Bs)');
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 3,
      1,
      "='$sheetCuadreFisico'!M$cuadreTotalExcelRow",
    );
    _setText(bridgeSheet, summaryStartIdx + 4, 0, 'Recuperación Total (Bs)', bold: true);
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 4,
      1,
      '=B$cobrosExcelRow+B$sobranteExcelRow',
      bold: true,
    );
    _setText(bridgeSheet, summaryStartIdx + 5, 0, 'Diferencia de Caja (Bs)', bold: true);
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 5,
      1,
      '=B$recupExcelRow-B$egresoExcelRow',
      bold: true,
    );
    _setText(bridgeSheet, summaryStartIdx + 6, 0, 'Diferencia (%)');
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 6,
      1,
      '=IF(B$egresoExcelRow>0,ROUND(B$diffExcelRow/B$egresoExcelRow*100,2),0)',
    );

    // ---- Sheet 3: Cuentas por Cobrar ----
    _setText(
      thirdPartySheet,
      0,
      0,
      'Cuentas por Cobrar a Terceros - ${snapshot.campaign.nombre}',
      bold: true,
    );
    const tpHeaders = <String>[
      'Fecha',
      'Nro. Nota',
      'Proveedor',
      'Tercero',
      'Producto',
      'Unidad',
      'Cant. Neta',
      'Facturado Neto (Bs)',
      'Abonado (Bs)',
      'Saldo Pendiente (Bs)',
      'Estado Entrega',
    ];
    for (var col = 0; col < tpHeaders.length; col++) {
      _setText(thirdPartySheet, 2, col, tpHeaders[col], bold: true);
    }

    var tpRowIdx = 3;
    final tpStartRow = tpRowIdx + 1;
    if (snapshot.thirdPartyAccounts.isEmpty) {
      _setText(thirdPartySheet, tpRowIdx, 0, '-');
      _setText(thirdPartySheet, tpRowIdx, 3, 'Sin cuentas por cobrar');
      _setNumber(thirdPartySheet, tpRowIdx, 7, 0);
      _setNumber(thirdPartySheet, tpRowIdx, 8, 0);
      _setFormula(
        thirdPartySheet,
        tpRowIdx,
        9,
        '=H${tpRowIdx + 1}-I${tpRowIdx + 1}',
      );
      tpRowIdx++;
    } else {
      for (final account in snapshot.thirdPartyAccounts) {
        final r = tpRowIdx + 1;
        _setText(thirdPartySheet, tpRowIdx, 0, account.note.fecha);
        _setText(thirdPartySheet, tpRowIdx, 1, account.note.nroNota);
        _setText(thirdPartySheet, tpRowIdx, 2, account.supplier?.nombre ?? '');
        _setText(thirdPartySheet, tpRowIdx, 3, account.thirdPartyName);
        _setText(thirdPartySheet, tpRowIdx, 4, account.product.nombreCanonico);
        _setText(thirdPartySheet, tpRowIdx, 5, account.product.unidad);
        _setNumber(
          thirdPartySheet,
          tpRowIdx,
          6,
          _scaleToNum(account.remainingQuantity, 4),
        );
        _setNumber(
          thirdPartySheet,
          tpRowIdx,
          7,
          _scaleToNum(account.owedCents, 2),
        );
        _setNumber(
          thirdPartySheet,
          tpRowIdx,
          8,
          _scaleToNum(account.collectedCents, 2),
        );
        _setFormula(thirdPartySheet, tpRowIdx, 9, '=H$r-I$r');
        _setText(thirdPartySheet, tpRowIdx, 10, account.item.estadoEntrega);
        tpRowIdx++;
      }
    }
    final tpEndRow = tpRowIdx;
    _setText(thirdPartySheet, tpRowIdx, 3, 'TOTAL TERCEROS', bold: true);
    for (final colLetter in <String>['H', 'I', 'J']) {
      _setFormula(
        thirdPartySheet,
        tpRowIdx,
        _colIndex(colLetter),
        '=SUM($colLetter$tpStartRow:$colLetter$tpEndRow)',
        bold: true,
      );
    }

    // ---- Sheet 4: Ventas de Soya y Márgenes ----
    _setText(
      salesSheet,
      0,
      0,
      'Ventas de Soya y Rentabilidad por Productor - ${snapshot.campaign.nombre}',
      bold: true,
    );
    const salesHeaders = <String>[
      'Productor',
      'Hectáreas',
      'TN Líquidas',
      'Rendimiento (TN/ha)',
      'Ingreso Bruto (Bs)',
      'Agroquímicos Bruto (Bs)',
      'Agroquímicos Neto (Bs)',
      'Inoculantes (Bs)',
      'Margen Bruto (Bs)',
      'Margen / ha (Bs)',
      'Estado Rendimiento',
    ];
    for (var col = 0; col < salesHeaders.length; col++) {
      _setText(salesSheet, 2, col, salesHeaders[col], bold: true);
    }

    var salesRowIdx = 3;
    final salesStartRow = salesRowIdx + 1;
    final profitRows = snapshot.profitabilityReport.rows;
    if (profitRows.isEmpty) {
      _setText(salesSheet, salesRowIdx, 0, 'Sin productores en campaña');
      for (var col = 1; col <= 9; col++) {
        _setNumber(salesSheet, salesRowIdx, col, 0);
      }
      salesRowIdx++;
    } else {
      for (final row in profitRows) {
        final r = salesRowIdx + 1;
        _setText(salesSheet, salesRowIdx, 0, row.producerName);
        _setNumber(
          salesSheet,
          salesRowIdx,
          1,
          _scaleToNum(row.hectareasScale2, 2),
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          2,
          _scaleToNum(row.liquidKgScale4, 7),
        );
        _setFormula(salesSheet, salesRowIdx, 3, '=IF(B$r>0,ROUND(C$r/B$r,4),0)');
        _setNumber(
          salesSheet,
          salesRowIdx,
          4,
          _scaleToNum(row.grossRevenueCents, 2),
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          5,
          _scaleToNum(row.foliarGrossCents, 2),
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          6,
          _scaleToNum(row.foliarNetCents, 2),
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          7,
          _scaleToNum(row.inoculantGrossCents, 2),
        );
        _setFormula(salesSheet, salesRowIdx, 8, '=E$r-F$r-H$r');
        _setFormula(salesSheet, salesRowIdx, 9, '=IF(B$r>0,ROUND(I$r/B$r,2),0)');
        _setText(
          salesSheet,
          salesRowIdx,
          10,
          _yieldStatusLabel(row.yieldAnomalyStatus),
        );
        salesRowIdx++;
      }
    }
    final salesEndRow = salesRowIdx;
    _setText(salesSheet, salesRowIdx, 0, 'TOTAL CAMPAÑA', bold: true);
    for (final colLetter in <String>['B', 'C', 'E', 'F', 'G', 'H', 'I']) {
      _setFormula(
        salesSheet,
        salesRowIdx,
        _colIndex(colLetter),
        '=SUM($colLetter$salesStartRow:$colLetter$salesEndRow)',
        bold: true,
      );
    }

    var liqRowIdx = salesRowIdx + 2;
    _setText(salesSheet, liqRowIdx, 0, 'Liquidaciones de Venta', bold: true);
    liqRowIdx++;
    const liqHeaders = <String>[
      'Industria',
      'Grano',
      'Estado Pago',
      'Viajes',
      'TN Líquidas',
      'Calculado (Bs)',
      'Impreso (Bs)',
      'Diferencia (Bs)',
      'Auditoría',
    ];
    for (var col = 0; col < liqHeaders.length; col++) {
      _setText(salesSheet, liqRowIdx, col, liqHeaders[col], bold: true);
    }
    liqRowIdx++;
    for (final summary in snapshot.saleLiquidations) {
      final r = liqRowIdx + 1;
      _setText(salesSheet, liqRowIdx, 0, summary.liquidation.industria);
      _setText(
        salesSheet,
        liqRowIdx,
        1,
        GrainTypes.label(summary.liquidation.grano),
      );
      _setText(
        salesSheet,
        liqRowIdx,
        2,
        SalePaymentStates.label(summary.liquidation.estadoPago),
      );
      _setInt(salesSheet, liqRowIdx, 3, summary.audit.tripCount);
      _setNumber(
        salesSheet,
        liqRowIdx,
        4,
        _scaleToNum(summary.audit.totalLiquidKgScale4, 7),
      );
      _setNumber(
        salesSheet,
        liqRowIdx,
        5,
        _scaleToNum(summary.audit.calculatedTotalCents, 2),
      );
      _setNumber(
        salesSheet,
        liqRowIdx,
        6,
        _scaleToNum(summary.audit.printedTotalCents, 2),
      );
      _setFormula(salesSheet, liqRowIdx, 7, '=G$r-F$r');
      _setText(
        salesSheet,
        liqRowIdx,
        8,
        summary.audit.hasDiscrepancy ? 'Con alertas' : 'OK',
      );
      liqRowIdx++;
    }

    final bytes = excel.save();
    if (bytes == null) {
      throw StateError('No se pudo generar el libro Excel de campaña.');
    }
    return Uint8List.fromList(bytes);
  }

  /// Writes the producer `.xlsx` workbook to `<supportDir>/exports/`.
  Future<File> exportProducerWorkbookFile(
    ProducerExportSnapshot snapshot,
  ) async {
    final bytes = buildProducerWorkbookBytes(snapshot);
    final fileName =
        'liquidacion_${_sanitizeFilePart(snapshot.campaign.nombre)}_${_sanitizeFilePart(snapshot.producer.nombre)}.xlsx';
    return _writeExportFile(fileName, bytes);
  }

  /// Writes the campaign general `.xlsx` workbook to `<supportDir>/exports/`.
  Future<File> exportCampaignWorkbookFile(
    CampaignExportSnapshot snapshot,
  ) async {
    final bytes = buildCampaignWorkbookBytes(snapshot);
    final fileName =
        'campana_${_sanitizeFilePart(snapshot.campaign.nombre)}_general.xlsx';
    return _writeExportFile(fileName, bytes);
  }

  Future<File> _writeExportFile(String fileName, Uint8List bytes) async {
    final supportDir = await _supportDirectoryProvider();
    final exportsDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('exports/'),
    );
    await exportsDir.create(recursive: true);
    final file = File.fromUri(exportsDir.uri.resolve(fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static void _setText(
    Sheet sheet,
    int row,
    int col,
    String value, {
    bool bold = false,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = TextCellValue(value);
    if (bold) {
      cell.cellStyle = CellStyle(bold: true);
    }
  }

  static void _setNumber(
    Sheet sheet,
    int row,
    int col,
    double value, {
    bool bold = false,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = DoubleCellValue(value);
    if (bold) {
      cell.cellStyle = CellStyle(bold: true);
    }
  }

  static void _setInt(
    Sheet sheet,
    int row,
    int col,
    int value, {
    bool bold = false,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = IntCellValue(value);
    if (bold) {
      cell.cellStyle = CellStyle(bold: true);
    }
  }

  static void _setFormula(
    Sheet sheet,
    int row,
    int col,
    String formula, {
    bool bold = false,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = FormulaCellValue(formula);
    if (bold) {
      cell.cellStyle = CellStyle(bold: true);
    }
  }

  static int _colIndex(String letter) => letter.codeUnitAt(0) - 65;

  static double _scaleToNum(int raw, int scale) {
    final formatted = ScaledDecimal.format(raw, scale: scale);
    return double.parse(formatted);
  }

  static String _yieldStatusLabel(YieldAnomalyStatus status) {
    switch (status) {
      case YieldAnomalyStatus.noHarvest:
        return 'Sin cosecha';
      case YieldAnomalyStatus.normal:
        return 'Normal';
      case YieldAnomalyStatus.anomalouslyLow:
        return 'Bajo (-20% o más)';
      case YieldAnomalyStatus.anomalouslyHigh:
        return 'Alto (+20% o más)';
    }
  }

  static String _sanitizeFilePart(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'archivo' : cleaned;
  }
}
