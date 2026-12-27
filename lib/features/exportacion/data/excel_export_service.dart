import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/utils/scaled_decimal.dart';
import '../../ventas/domain/producer_profitability.dart';
import '../../ventas/domain/sale_audit.dart';
import '../domain/export_models.dart';
import 'excel_theme_builder.dart';

/// Generates dynamic-formula `.xlsx` workbooks per producer and per campaign
/// without omitting rows from subtotals.
class ExcelExportService {
  ExcelExportService({Future<Directory> Function()? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const String sheetPlanilla = 'Planilla Detallada';
  static const String sheetResumen = 'Resumen';
  static const String sheetAnexoNotas = 'Anexo de Notas';

  static const String sheetTableroEjecutivo = 'Tablero Ejecutivo';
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
    const detailLastCol = 11;
    ExcelThemeBuilder.applyTitleBanner(
      detailSheet,
      row: 0,
      lastCol: detailLastCol,
      title: 'AgroHoy - Planilla Detallada de Productor',
    );
    _setMetaPair(detailSheet, 1, 0, 'Campaña', snapshot.campaign.nombre);
    _setMetaPair(detailSheet, 1, 3, 'Fecha emisión', snapshot.generatedDateIso);

    _setMetaPair(detailSheet, 2, 0, 'Productor', snapshot.producer.nombre);
    _setMetaNumberPair(
      detailSheet,
      2,
      3,
      'Hectáreas',
      _scaleToNum(snapshot.totalHectareasScale2, 2),
      numberFormat: ExcelThemeBuilder.decimal2Format,
    );

    _setMetaPair(
      detailSheet,
      3,
      0,
      'Lotes',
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
    final detailHeaderAlign = <int, HorizontalAlign>{
      0: HorizontalAlign.Center,
      1: HorizontalAlign.Left,
      2: HorizontalAlign.Left,
      3: HorizontalAlign.Left,
      4: HorizontalAlign.Center,
      5: HorizontalAlign.Right,
      6: HorizontalAlign.Right,
      7: HorizontalAlign.Right,
      8: HorizontalAlign.Right,
      9: HorizontalAlign.Right,
      10: HorizontalAlign.Right,
      11: HorizontalAlign.Left,
    };
    ExcelThemeBuilder.applyTableHeaders(
      detailSheet,
      row: 4,
      headers: headers,
      alignments: detailHeaderAlign,
    );

    var rowIdx = 5; // 0-based -> Excel row 6
    final foliarStartRow = rowIdx + 1;
    if (snapshot.foliarLines.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        detailSheet,
        row: rowIdx,
        startCol: 0,
        endCol: detailLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        detailSheet,
        rowIdx,
        0,
        '-',
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Center,
        ),
      );
      _setText(
        detailSheet,
        rowIdx,
        3,
        'Sin aplicaciones foliares',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      for (var col = 5; col <= 10; col++) {
        _setNumber(
          detailSheet,
          rowIdx,
          col,
          0,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: false,
            align: HorizontalAlign.Right,
            numberFormat: col >= 9
                ? ExcelThemeBuilder.currencyFormat
                : ExcelThemeBuilder.decimal4Format,
          ),
        );
      }
      rowIdx++;
    } else {
      for (var i = 0; i < snapshot.foliarLines.length; i++) {
        final line = snapshot.foliarLines[i];
        final isAlt = i.isOdd;
        final excelRow = rowIdx + 1;
        _writeProducerLineRow(
          detailSheet,
          rowIdx: rowIdx,
          excelRow: excelRow,
          isAlt: isAlt,
          col1Text: '${line.stageOrder}. ${line.stageName}',
          line: line,
        );
        rowIdx++;
      }
    }
    final foliarEndRow = rowIdx; // inclusive 1-based Excel row
    final foliarSubtotalRowIdx = rowIdx;
    final foliarSubtotalExcelRow = foliarSubtotalRowIdx + 1;
    ExcelThemeBuilder.styleRowRange(
      detailSheet,
      row: foliarSubtotalRowIdx,
      startCol: 0,
      endCol: detailLastCol,
      style: ExcelThemeBuilder.subtotalStyle(),
    );
    _setText(
      detailSheet,
      foliarSubtotalRowIdx,
      3,
      'Subtotal Agroquímicos Foliares',
      style: ExcelThemeBuilder.subtotalStyle(),
    );
    for (final colLetter in <String>['F', 'G', 'H', 'J', 'K']) {
      final colIdx = _colIndex(colLetter);
      _setFormula(
        detailSheet,
        foliarSubtotalRowIdx,
        colIdx,
        '=SUM($colLetter$foliarStartRow:$colLetter$foliarEndRow)',
        style: ExcelThemeBuilder.subtotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: colIdx >= 9
              ? ExcelThemeBuilder.currencyFormat
              : ExcelThemeBuilder.decimal4Format,
        ),
      );
    }
    rowIdx++;

    rowIdx++; // blank separator
    final inocTitleRow = rowIdx;
    ExcelThemeBuilder.styleRowRange(
      detailSheet,
      row: inocTitleRow,
      startCol: 0,
      endCol: detailLastCol,
      style: ExcelThemeBuilder.sectionTitleStyle(),
    );
    _setText(
      detailSheet,
      inocTitleRow,
      0,
      'Inoculantes / Tratamiento de Semilla',
      style: ExcelThemeBuilder.sectionTitleStyle(),
    );
    detailSheet.setRowHeight(inocTitleRow, 22);
    rowIdx++;

    final inocStartRow = rowIdx + 1;
    if (snapshot.inoculantLines.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        detailSheet,
        row: rowIdx,
        startCol: 0,
        endCol: detailLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        detailSheet,
        rowIdx,
        0,
        '-',
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Center,
        ),
      );
      _setText(
        detailSheet,
        rowIdx,
        3,
        'Sin tratamientos de semilla',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      for (var col = 5; col <= 10; col++) {
        _setNumber(
          detailSheet,
          rowIdx,
          col,
          0,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: false,
            align: HorizontalAlign.Right,
            numberFormat: col >= 9
                ? ExcelThemeBuilder.currencyFormat
                : ExcelThemeBuilder.decimal4Format,
          ),
        );
      }
      rowIdx++;
    } else {
      for (var i = 0; i < snapshot.inoculantLines.length; i++) {
        final line = snapshot.inoculantLines[i];
        final isAlt = i.isOdd;
        final excelRow = rowIdx + 1;
        _writeProducerLineRow(
          detailSheet,
          rowIdx: rowIdx,
          excelRow: excelRow,
          isAlt: isAlt,
          col1Text: line.seedBasisLabel ?? line.stageName,
          line: line,
        );
        rowIdx++;
      }
    }
    final inocEndRow = rowIdx;
    final inocSubtotalRowIdx = rowIdx;
    final inocSubtotalExcelRow = inocSubtotalRowIdx + 1;
    ExcelThemeBuilder.styleRowRange(
      detailSheet,
      row: inocSubtotalRowIdx,
      startCol: 0,
      endCol: detailLastCol,
      style: ExcelThemeBuilder.subtotalStyle(),
    );
    _setText(
      detailSheet,
      inocSubtotalRowIdx,
      3,
      'Subtotal Inoculantes',
      style: ExcelThemeBuilder.subtotalStyle(),
    );
    for (final colLetter in <String>['F', 'G', 'H', 'J', 'K']) {
      final colIdx = _colIndex(colLetter);
      _setFormula(
        detailSheet,
        inocSubtotalRowIdx,
        colIdx,
        '=SUM($colLetter$inocStartRow:$colLetter$inocEndRow)',
        style: ExcelThemeBuilder.subtotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: colIdx >= 9
              ? ExcelThemeBuilder.currencyFormat
              : ExcelThemeBuilder.decimal4Format,
        ),
      );
    }
    rowIdx++;

    rowIdx++;
    ExcelThemeBuilder.styleRowRange(
      detailSheet,
      row: rowIdx,
      startCol: 0,
      endCol: detailLastCol,
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setText(
      detailSheet,
      rowIdx,
      3,
      'TOTAL GENERAL PRODUCTOR',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setFormula(
      detailSheet,
      rowIdx,
      9,
      '=J$foliarSubtotalExcelRow+J$inocSubtotalExcelRow',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      detailSheet,
      rowIdx,
      10,
      '=K$foliarSubtotalExcelRow+K$inocSubtotalExcelRow',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    detailSheet.setRowHeight(rowIdx, 24);
    ExcelThemeBuilder.autoFitColumns(
      detailSheet,
      skipRows: {0, inocTitleRow},
    );

    // ---- Sheet 2: Resumen ----
    const summaryLastCol = 3;
    ExcelThemeBuilder.applyTitleBanner(
      summarySheet,
      row: 0,
      lastCol: summaryLastCol,
      title: 'AgroHoy - Resumen de Liquidación',
    );
    _setMetaPair(summarySheet, 1, 0, 'Campaña', snapshot.campaign.nombre);
    _setMetaPair(summarySheet, 2, 0, 'Productor', snapshot.producer.nombre);
    _setMetaNumberPair(
      summarySheet,
      3,
      0,
      'Hectáreas Totales',
      _scaleToNum(snapshot.totalHectareasScale2, 2),
      numberFormat: ExcelThemeBuilder.decimal2Format,
    );
    _setMetaPair(summarySheet, 4, 0, 'Fecha Emisión', snapshot.generatedDateIso);

    ExcelThemeBuilder.applyTableHeaders(
      summarySheet,
      row: 5,
      headers: const <String>[
        'Rubro',
        'Bruto (Bs)',
        'Neto a Cobrar (Bs)',
        'Descuento Prepagado (Bs)',
      ],
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Left,
        1: HorizontalAlign.Right,
        2: HorizontalAlign.Right,
        3: HorizontalAlign.Right,
      },
    );

    const quotedDetail = "'$sheetPlanilla'";
    _setText(
      summarySheet,
      6,
      0,
      'Agroquímicos Foliares',
      style: ExcelThemeBuilder.dataStyle(isAlternate: false),
    );
    _setFormula(
      summarySheet,
      6,
      1,
      '=$quotedDetail!J$foliarSubtotalExcelRow',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: false,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      summarySheet,
      6,
      2,
      '=$quotedDetail!K$foliarSubtotalExcelRow',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: false,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      summarySheet,
      6,
      3,
      '=B7-C7',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: false,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );

    _setText(
      summarySheet,
      7,
      0,
      'Inoculantes / Semilla',
      style: ExcelThemeBuilder.dataStyle(isAlternate: true),
    );
    _setFormula(
      summarySheet,
      7,
      1,
      '=$quotedDetail!J$inocSubtotalExcelRow',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: true,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      summarySheet,
      7,
      2,
      '=$quotedDetail!K$inocSubtotalExcelRow',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: true,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      summarySheet,
      7,
      3,
      '=B8-C8',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: true,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );

    _setText(
      summarySheet,
      8,
      0,
      'TOTAL INSUMOS',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setFormula(
      summarySheet,
      8,
      1,
      '=SUM(B7:B8)',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      summarySheet,
      8,
      2,
      '=SUM(C7:C8)',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      summarySheet,
      8,
      3,
      '=B9-C9',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );

    _setText(
      summarySheet,
      10,
      0,
      'Costo Neto por Hectárea (Bs/ha)',
      style: ExcelThemeBuilder.subtotalStyle(),
    );
    _setFormula(
      summarySheet,
      10,
      1,
      '=IF(B4>0,ROUND(C9/B4,2),0)',
      style: ExcelThemeBuilder.subtotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );

    final profitRow = snapshot.profitabilityRow;
    if (profitRow != null && profitRow.liquidKgScale4 > 0) {
      ExcelThemeBuilder.styleRowRange(
        summarySheet,
        row: 12,
        startCol: 0,
        endCol: summaryLastCol,
        style: ExcelThemeBuilder.sectionTitleStyle(),
      );
      _setText(
        summarySheet,
        12,
        0,
        'Cosecha y Rentabilidad',
        style: ExcelThemeBuilder.sectionTitleStyle(),
      );
      _setText(
        summarySheet,
        13,
        0,
        'Toneladas Líquidas (TN)',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setNumber(
        summarySheet,
        13,
        1,
        _scaleToNum(profitRow.liquidKgScale4, 7),
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.decimal4Format,
        ),
      );
      _setText(
        summarySheet,
        14,
        0,
        'Rendimiento (TN/ha)',
        style: ExcelThemeBuilder.dataStyle(isAlternate: true),
      );
      _setFormula(
        summarySheet,
        14,
        1,
        '=IF(B4>0,ROUND(B14/B4,4),0)',
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: true,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.decimal4Format,
        ),
      );
      _setText(
        summarySheet,
        15,
        0,
        'Ingreso Bruto Venta (Bs)',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setNumber(
        summarySheet,
        15,
        1,
        _scaleToNum(profitRow.grossRevenueCents, 2),
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
      );
      _setText(
        summarySheet,
        16,
        0,
        'Margen Bruto tras Insumos (Bs)',
        style: ExcelThemeBuilder.grandTotalStyle(),
      );
      _setFormula(
        summarySheet,
        16,
        1,
        '=B16-B9',
        style: ExcelThemeBuilder.grandTotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
      );
    }
    ExcelThemeBuilder.autoFitColumns(summarySheet, skipRows: const {0, 12});

    // ---- Sheet 3: Anexo de Notas ----
    const annexLastCol = 9;
    ExcelThemeBuilder.applyTitleBanner(
      annexSheet,
      row: 0,
      lastCol: annexLastCol,
      title: 'Anexo de Notas y Capas Consumidas (${snapshot.producer.nombre})',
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
    ExcelThemeBuilder.applyTableHeaders(
      annexSheet,
      row: 2,
      headers: annexHeaders,
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Center,
        1: HorizontalAlign.Left,
        2: HorizontalAlign.Left,
        3: HorizontalAlign.Left,
        4: HorizontalAlign.Center,
        5: HorizontalAlign.Center,
        6: HorizontalAlign.Right,
        7: HorizontalAlign.Right,
        8: HorizontalAlign.Right,
        9: HorizontalAlign.Right,
      },
    );

    var annexRowIdx = 3; // Excel row 4
    final annexStartRow = annexRowIdx + 1;
    if (snapshot.noteAnnexLines.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        annexSheet,
        row: annexRowIdx,
        startCol: 0,
        endCol: annexLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        annexSheet,
        annexRowIdx,
        0,
        '-',
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Center,
        ),
      );
      _setText(
        annexSheet,
        annexRowIdx,
        3,
        'Sin consumos registrados',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setNumber(
        annexSheet,
        annexRowIdx,
        8,
        0,
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.decimal4Format,
        ),
      );
      _setNumber(
        annexSheet,
        annexRowIdx,
        9,
        0,
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
      );
      annexRowIdx++;
    } else {
      for (var i = 0; i < snapshot.noteAnnexLines.length; i++) {
        final line = snapshot.noteAnnexLines[i];
        final isAlt = i.isOdd;
        _setText(
          annexSheet,
          annexRowIdx,
          0,
          line.date,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        _setText(
          annexSheet,
          annexRowIdx,
          1,
          line.noteNumber,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          annexSheet,
          annexRowIdx,
          2,
          line.supplierName,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          annexSheet,
          annexRowIdx,
          3,
          line.productName,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          annexSheet,
          annexRowIdx,
          4,
          line.unit,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        _setText(
          annexSheet,
          annexRowIdx,
          5,
          line.currency,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        _setNumber(
          annexSheet,
          annexRowIdx,
          6,
          _scaleToNum(line.exchangeRateScale4, 4),
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.decimal4Format,
          ),
        );
        _setNumber(
          annexSheet,
          annexRowIdx,
          7,
          _scaleToNum(line.unitPriceBsScale4, 4),
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.decimal4Format,
          ),
        );
        _setNumber(
          annexSheet,
          annexRowIdx,
          8,
          _scaleToNum(line.consumedQtyScale4, 4),
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.decimal4Format,
          ),
        );
        _setNumber(
          annexSheet,
          annexRowIdx,
          9,
          _scaleToNum(line.grossCents, 2),
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.currencyFormat,
          ),
        );
        annexRowIdx++;
      }
    }
    final annexEndRow = annexRowIdx;
    ExcelThemeBuilder.styleRowRange(
      annexSheet,
      row: annexRowIdx,
      startCol: 0,
      endCol: annexLastCol,
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setText(
      annexSheet,
      annexRowIdx,
      3,
      'TOTAL ANEXO',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setFormula(
      annexSheet,
      annexRowIdx,
      9,
      '=SUM(J$annexStartRow:J$annexEndRow)',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    ExcelThemeBuilder.autoFitColumns(annexSheet, skipRows: const {0});

    final bytes = excel.save();
    if (bytes == null) {
      throw StateError('No se pudo generar el archivo Excel del productor.');
    }
    return Uint8List.fromList(bytes);
  }

  /// Builds the 5-sheet `.xlsx` general campaign workbook (`Tablero Ejecutivo`
  /// plus the 4 detailed sheets with exact formula coordinates).
  Uint8List buildCampaignWorkbookBytes(CampaignExportSnapshot snapshot) {
    final excel = Excel.createExcel();
    excel.rename('Sheet1', sheetTableroEjecutivo);

    final dashboardSheet = excel[sheetTableroEjecutivo];
    final cuadreSheet = excel[sheetCuadreFisico];
    final bridgeSheet = excel[sheetPuenteFinanciero];
    final thirdPartySheet = excel[sheetCuentasCobrar];
    final salesSheet = excel[sheetVentasMargenes];

    // ---- Sheet 1: Cuadre Físico ----
    const cuadreLastCol = 13;
    ExcelThemeBuilder.applyTitleBanner(
      cuadreSheet,
      row: 0,
      lastCol: cuadreLastCol,
      title: 'Cuadre Físico de Campaña - ${snapshot.campaign.nombre}',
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
    ExcelThemeBuilder.applyTableHeaders(
      cuadreSheet,
      row: 2,
      headers: cuadreHeaders,
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Left,
        1: HorizontalAlign.Center,
        2: HorizontalAlign.Right,
        3: HorizontalAlign.Right,
        4: HorizontalAlign.Right,
        5: HorizontalAlign.Right,
        6: HorizontalAlign.Right,
        7: HorizontalAlign.Right,
        8: HorizontalAlign.Right,
        9: HorizontalAlign.Right,
        10: HorizontalAlign.Right,
        11: HorizontalAlign.Right,
        12: HorizontalAlign.Right,
        13: HorizontalAlign.Right,
      },
    );

    var cuadreRowIdx = 3; // Excel row 4
    final cuadreStartRow = cuadreRowIdx + 1;
    if (snapshot.physicalItems.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        cuadreSheet,
        row: cuadreRowIdx,
        startCol: 0,
        endCol: cuadreLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        cuadreSheet,
        cuadreRowIdx,
        0,
        'Sin movimientos de stock',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      for (var col = 2; col <= 13; col++) {
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          col,
          0,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: false,
            align: HorizontalAlign.Right,
            numberFormat: col >= 11
                ? ExcelThemeBuilder.currencyFormat
                : ExcelThemeBuilder.decimal4Format,
          ),
        );
      }
      cuadreRowIdx++;
    } else {
      for (var i = 0; i < snapshot.physicalItems.length; i++) {
        final item = snapshot.physicalItems[i];
        final isAlt = i.isOdd;
        final r = cuadreRowIdx + 1;
        _setText(
          cuadreSheet,
          cuadreRowIdx,
          0,
          item.productName,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          cuadreSheet,
          cuadreRowIdx,
          1,
          item.unit,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        final qtyStyle = ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.decimal4Format,
        );
        final moneyStyle = ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        );
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          2,
          _scaleToNum(item.initialStock, 4),
          style: qtyStyle,
        );
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          3,
          _scaleToNum(item.receivedPurchases, 4),
          style: qtyStyle,
        );
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          4,
          _scaleToNum(item.returnedQuantity, 4),
          style: qtyStyle,
        );
        _setFormula(cuadreSheet, cuadreRowIdx, 5, '=D$r-E$r', style: qtyStyle);
        _setFormula(cuadreSheet, cuadreRowIdx, 6, '=C$r+F$r', style: qtyStyle);
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          7,
          _scaleToNum(item.totalApplied, 4),
          style: qtyStyle,
        );
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          8,
          _scaleToNum(item.liveTheoreticalQuantity, 4),
          style: qtyStyle,
        );
        if (item.isCounted) {
          _setNumber(
            cuadreSheet,
            cuadreRowIdx,
            9,
            _scaleToNum(item.physicalQuantity!, 4),
            style: qtyStyle,
          );
          _setFormula(
            cuadreSheet,
            cuadreRowIdx,
            10,
            '=J$r-I$r',
            style: qtyStyle,
          );
          _setNumber(
            cuadreSheet,
            cuadreRowIdx,
            11,
            _scaleToNum(item.referenceUnitCost ?? 0, 4),
            style: qtyStyle,
          );
          _setFormula(
            cuadreSheet,
            cuadreRowIdx,
            12,
            '=ROUND(J$r*L$r,2)',
            style: moneyStyle,
          );
        } else {
          _setText(
            cuadreSheet,
            cuadreRowIdx,
            9,
            'Sin contar',
            style: ExcelThemeBuilder.dataStyle(
              isAlternate: isAlt,
              align: HorizontalAlign.Center,
            ),
          );
          _setNumber(cuadreSheet, cuadreRowIdx, 10, 0, style: qtyStyle);
          _setNumber(cuadreSheet, cuadreRowIdx, 11, 0, style: qtyStyle);
          _setNumber(cuadreSheet, cuadreRowIdx, 12, 0, style: moneyStyle);
        }
        _setNumber(
          cuadreSheet,
          cuadreRowIdx,
          13,
          _scaleToNum(item.liveTheoreticalValueCents, 2),
          style: moneyStyle,
        );
        cuadreRowIdx++;
      }
    }
    final cuadreEndRow = cuadreRowIdx;
    final cuadreTotalRowIdx = cuadreRowIdx;
    final cuadreTotalExcelRow = cuadreTotalRowIdx + 1;
    ExcelThemeBuilder.styleRowRange(
      cuadreSheet,
      row: cuadreTotalRowIdx,
      startCol: 0,
      endCol: cuadreLastCol,
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setText(
      cuadreSheet,
      cuadreTotalRowIdx,
      0,
      'TOTALES',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setFormula(
      cuadreSheet,
      cuadreTotalRowIdx,
      12,
      '=SUM(M$cuadreStartRow:M$cuadreEndRow)',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setFormula(
      cuadreSheet,
      cuadreTotalRowIdx,
      13,
      '=SUM(N$cuadreStartRow:N$cuadreEndRow)',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    ExcelThemeBuilder.autoFitColumns(cuadreSheet, skipRows: const {0});

    // ---- Sheet 2: Puente Financiero ----
    const bridgeLastCol = 4;
    ExcelThemeBuilder.applyTitleBanner(
      bridgeSheet,
      row: 0,
      lastCol: bridgeLastCol,
      title: 'Puente Financiero y Liquidaciones - ${snapshot.campaign.nombre}',
    );
    const prodHeaders = <String>[
      'Productor',
      'Hectáreas',
      'Costo Bruto (Bs)',
      'Descuento Prepagado (Bs)',
      'Saldo Neto a Pagar (Bs)',
    ];
    ExcelThemeBuilder.applyTableHeaders(
      bridgeSheet,
      row: 2,
      headers: prodHeaders,
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Left,
        1: HorizontalAlign.Right,
        2: HorizontalAlign.Right,
        3: HorizontalAlign.Right,
        4: HorizontalAlign.Right,
      },
    );

    var bridgeRowIdx = 3; // Excel row 4
    final prodStartRow = bridgeRowIdx + 1;
    if (snapshot.producerSettlements.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        bridgeSheet,
        row: bridgeRowIdx,
        startCol: 0,
        endCol: bridgeLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        bridgeSheet,
        bridgeRowIdx,
        0,
        'Sin productores',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      for (var col = 1; col <= 4; col++) {
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          col,
          0,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: false,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.currencyFormat,
          ),
        );
      }
      bridgeRowIdx++;
    } else {
      for (var i = 0; i < snapshot.producerSettlements.length; i++) {
        final row = snapshot.producerSettlements[i];
        final isAlt = i.isOdd;
        _setText(
          bridgeSheet,
          bridgeRowIdx,
          0,
          row.productor,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        final numStyle = ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        );
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          1,
          _scaleToNum(row.hectareasTotales ?? 0, 2),
          style: numStyle,
        );
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          2,
          _scaleToNum(row.costoBrutoBs, 2),
          style: numStyle,
        );
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          3,
          _scaleToNum(row.descuentoPrepagadoBs, 2),
          style: numStyle,
        );
        _setNumber(
          bridgeSheet,
          bridgeRowIdx,
          4,
          _scaleToNum(row.saldoNetoPagarBs, 2),
          style: numStyle,
        );
        bridgeRowIdx++;
      }
    }
    final prodEndRow = bridgeRowIdx;
    final prodTotalRowIdx = bridgeRowIdx;
    final prodTotalExcelRow = prodTotalRowIdx + 1;
    ExcelThemeBuilder.styleRowRange(
      bridgeSheet,
      row: prodTotalRowIdx,
      startCol: 0,
      endCol: bridgeLastCol,
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setText(
      bridgeSheet,
      prodTotalRowIdx,
      0,
      'TOTAL PRODUCTORES',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    for (final colLetter in <String>['B', 'C', 'D', 'E']) {
      _setFormula(
        bridgeSheet,
        prodTotalRowIdx,
        _colIndex(colLetter),
        '=SUM($colLetter$prodStartRow:$colLetter$prodEndRow)',
        style: ExcelThemeBuilder.grandTotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
      );
    }

    final summaryStartIdx = prodTotalRowIdx + 2;
    final egresoExcelRow = summaryStartIdx + 2;
    final cobrosExcelRow = summaryStartIdx + 3;
    final sobranteExcelRow = summaryStartIdx + 4;
    final recupExcelRow = summaryStartIdx + 5;
    final diffExcelRow = summaryStartIdx + 6;

    ExcelThemeBuilder.styleRowRange(
      bridgeSheet,
      row: summaryStartIdx,
      startCol: 0,
      endCol: 1,
      style: ExcelThemeBuilder.sectionTitleStyle(),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx,
      0,
      'Puente Financiero (Caja)',
      style: ExcelThemeBuilder.sectionTitleStyle(),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx + 1,
      0,
      'Egreso Neto Campaña (Bs)',
      style: ExcelThemeBuilder.dataStyle(isAlternate: false),
    );
    _setNumber(
      bridgeSheet,
      summaryStartIdx + 1,
      1,
      _scaleToNum(snapshot.cashBridge.netCampaignOutflowCents, 2),
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: false,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx + 2,
      0,
      'Cobros Netos a Productores (Bs)',
      style: ExcelThemeBuilder.dataStyle(isAlternate: true),
    );
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 2,
      1,
      '=E$prodTotalExcelRow',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: true,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx + 3,
      0,
      'Valor del Sobrante Físico (Bs)',
      style: ExcelThemeBuilder.dataStyle(isAlternate: false),
    );
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 3,
      1,
      "='$sheetCuadreFisico'!M$cuadreTotalExcelRow",
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: false,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx + 4,
      0,
      'Recuperación Total (Bs)',
      style: ExcelThemeBuilder.subtotalStyle(),
    );
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 4,
      1,
      '=B$cobrosExcelRow+B$sobranteExcelRow',
      style: ExcelThemeBuilder.subtotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx + 5,
      0,
      'Diferencia de Caja (Bs)',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 5,
      1,
      '=B$recupExcelRow-B$egresoExcelRow',
      style: ExcelThemeBuilder.grandTotalStyle(
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      ),
    );
    _setText(
      bridgeSheet,
      summaryStartIdx + 6,
      0,
      'Diferencia (%)',
      style: ExcelThemeBuilder.dataStyle(isAlternate: true),
    );
    _setFormula(
      bridgeSheet,
      summaryStartIdx + 6,
      1,
      '=IF(B$egresoExcelRow>0,ROUND(B$diffExcelRow/B$egresoExcelRow*100,2),0)',
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: true,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.decimal2Format,
      ),
    );
    ExcelThemeBuilder.autoFitColumns(
      bridgeSheet,
      skipRows: {0, summaryStartIdx},
    );

    // ---- Sheet 3: Cuentas por Cobrar ----
    const tpLastCol = 10;
    ExcelThemeBuilder.applyTitleBanner(
      thirdPartySheet,
      row: 0,
      lastCol: tpLastCol,
      title: 'Cuentas por Cobrar a Terceros - ${snapshot.campaign.nombre}',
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
    ExcelThemeBuilder.applyTableHeaders(
      thirdPartySheet,
      row: 2,
      headers: tpHeaders,
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Center,
        1: HorizontalAlign.Left,
        2: HorizontalAlign.Left,
        3: HorizontalAlign.Left,
        4: HorizontalAlign.Left,
        5: HorizontalAlign.Center,
        6: HorizontalAlign.Right,
        7: HorizontalAlign.Right,
        8: HorizontalAlign.Right,
        9: HorizontalAlign.Right,
        10: HorizontalAlign.Center,
      },
    );

    var tpRowIdx = 3;
    final tpStartRow = tpRowIdx + 1;
    if (snapshot.thirdPartyAccounts.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        thirdPartySheet,
        row: tpRowIdx,
        startCol: 0,
        endCol: tpLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        thirdPartySheet,
        tpRowIdx,
        0,
        '-',
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: false,
          align: HorizontalAlign.Center,
        ),
      );
      _setText(
        thirdPartySheet,
        tpRowIdx,
        3,
        'Sin cuentas por cobrar',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      final moneyStyle = ExcelThemeBuilder.dataStyle(
        isAlternate: false,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      );
      _setNumber(thirdPartySheet, tpRowIdx, 7, 0, style: moneyStyle);
      _setNumber(thirdPartySheet, tpRowIdx, 8, 0, style: moneyStyle);
      _setFormula(
        thirdPartySheet,
        tpRowIdx,
        9,
        '=H${tpRowIdx + 1}-I${tpRowIdx + 1}',
        style: moneyStyle,
      );
      tpRowIdx++;
    } else {
      for (var i = 0; i < snapshot.thirdPartyAccounts.length; i++) {
        final account = snapshot.thirdPartyAccounts[i];
        final isAlt = i.isOdd;
        final r = tpRowIdx + 1;
        final moneyStyle = ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          0,
          account.note.fecha,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          1,
          account.note.nroNota,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          2,
          account.supplier?.nombre ?? '',
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          3,
          account.thirdPartyName,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          4,
          account.product.nombreCanonico,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          5,
          account.product.unidad,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        _setNumber(
          thirdPartySheet,
          tpRowIdx,
          6,
          _scaleToNum(account.remainingQuantity, 4),
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.decimal4Format,
          ),
        );
        _setNumber(
          thirdPartySheet,
          tpRowIdx,
          7,
          _scaleToNum(account.owedCents, 2),
          style: moneyStyle,
        );
        _setNumber(
          thirdPartySheet,
          tpRowIdx,
          8,
          _scaleToNum(account.collectedCents, 2),
          style: moneyStyle,
        );
        _setFormula(
          thirdPartySheet,
          tpRowIdx,
          9,
          '=H$r-I$r',
          style: moneyStyle,
        );
        _setText(
          thirdPartySheet,
          tpRowIdx,
          10,
          account.item.estadoEntrega,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        tpRowIdx++;
      }
    }
    final tpEndRow = tpRowIdx;
    final tpTotalExcelRow = tpRowIdx + 1;
    ExcelThemeBuilder.styleRowRange(
      thirdPartySheet,
      row: tpRowIdx,
      startCol: 0,
      endCol: tpLastCol,
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setText(
      thirdPartySheet,
      tpRowIdx,
      3,
      'TOTAL TERCEROS',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    for (final colLetter in <String>['H', 'I', 'J']) {
      _setFormula(
        thirdPartySheet,
        tpRowIdx,
        _colIndex(colLetter),
        '=SUM($colLetter$tpStartRow:$colLetter$tpEndRow)',
        style: ExcelThemeBuilder.grandTotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
      );
    }
    ExcelThemeBuilder.autoFitColumns(thirdPartySheet, skipRows: const {0});

    // ---- Sheet 4: Ventas de Soya y Márgenes ----
    const salesLastCol = 10;
    ExcelThemeBuilder.applyTitleBanner(
      salesSheet,
      row: 0,
      lastCol: salesLastCol,
      title:
          'Ventas de Soya y Rentabilidad por Productor - ${snapshot.campaign.nombre}',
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
    ExcelThemeBuilder.applyTableHeaders(
      salesSheet,
      row: 2,
      headers: salesHeaders,
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Left,
        1: HorizontalAlign.Right,
        2: HorizontalAlign.Right,
        3: HorizontalAlign.Right,
        4: HorizontalAlign.Right,
        5: HorizontalAlign.Right,
        6: HorizontalAlign.Right,
        7: HorizontalAlign.Right,
        8: HorizontalAlign.Right,
        9: HorizontalAlign.Right,
        10: HorizontalAlign.Center,
      },
    );

    var salesRowIdx = 3;
    final salesStartRow = salesRowIdx + 1;
    final profitRows = snapshot.profitabilityReport.rows;
    if (profitRows.isEmpty) {
      ExcelThemeBuilder.styleRowRange(
        salesSheet,
        row: salesRowIdx,
        startCol: 0,
        endCol: salesLastCol,
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      _setText(
        salesSheet,
        salesRowIdx,
        0,
        'Sin productores en campaña',
        style: ExcelThemeBuilder.dataStyle(isAlternate: false),
      );
      for (var col = 1; col <= 9; col++) {
        _setNumber(
          salesSheet,
          salesRowIdx,
          col,
          0,
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: false,
            align: HorizontalAlign.Right,
            numberFormat: ExcelThemeBuilder.currencyFormat,
          ),
        );
      }
      salesRowIdx++;
    } else {
      for (var i = 0; i < profitRows.length; i++) {
        final row = profitRows[i];
        final isAlt = i.isOdd;
        final r = salesRowIdx + 1;
        final moneyStyle = ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        );
        final dec4Style = ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.decimal4Format,
        );
        _setText(
          salesSheet,
          salesRowIdx,
          0,
          row.producerName,
          style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          1,
          _scaleToNum(row.hectareasScale2, 2),
          style: moneyStyle,
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          2,
          _scaleToNum(row.liquidKgScale4, 7),
          style: dec4Style,
        );
        _setFormula(
          salesSheet,
          salesRowIdx,
          3,
          '=IF(B$r>0,ROUND(C$r/B$r,4),0)',
          style: dec4Style,
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          4,
          _scaleToNum(row.grossRevenueCents, 2),
          style: moneyStyle,
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          5,
          _scaleToNum(row.foliarGrossCents, 2),
          style: moneyStyle,
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          6,
          _scaleToNum(row.foliarNetCents, 2),
          style: moneyStyle,
        );
        _setNumber(
          salesSheet,
          salesRowIdx,
          7,
          _scaleToNum(row.inoculantGrossCents, 2),
          style: moneyStyle,
        );
        _setFormula(
          salesSheet,
          salesRowIdx,
          8,
          '=E$r-F$r-H$r',
          style: moneyStyle,
        );
        _setFormula(
          salesSheet,
          salesRowIdx,
          9,
          '=IF(B$r>0,ROUND(I$r/B$r,2),0)',
          style: moneyStyle,
        );
        _setText(
          salesSheet,
          salesRowIdx,
          10,
          _yieldStatusLabel(row.yieldAnomalyStatus),
          style: ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Center,
          ),
        );
        salesRowIdx++;
      }
    }
    final salesEndRow = salesRowIdx;
    final salesTotalExcelRow = salesRowIdx + 1;
    ExcelThemeBuilder.styleRowRange(
      salesSheet,
      row: salesRowIdx,
      startCol: 0,
      endCol: salesLastCol,
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    _setText(
      salesSheet,
      salesRowIdx,
      0,
      'TOTAL CAMPAÑA',
      style: ExcelThemeBuilder.grandTotalStyle(),
    );
    for (final colLetter in <String>['B', 'C', 'E', 'F', 'G', 'H', 'I']) {
      _setFormula(
        salesSheet,
        salesRowIdx,
        _colIndex(colLetter),
        '=SUM($colLetter$salesStartRow:$colLetter$salesEndRow)',
        style: ExcelThemeBuilder.grandTotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: colLetter == 'C'
              ? ExcelThemeBuilder.decimal4Format
              : ExcelThemeBuilder.currencyFormat,
        ),
      );
    }

    var liqRowIdx = salesRowIdx + 2;
    final liqTitleRow = liqRowIdx;
    ExcelThemeBuilder.styleRowRange(
      salesSheet,
      row: liqTitleRow,
      startCol: 0,
      endCol: 8,
      style: ExcelThemeBuilder.sectionTitleStyle(),
    );
    _setText(
      salesSheet,
      liqTitleRow,
      0,
      'Liquidaciones de Venta',
      style: ExcelThemeBuilder.sectionTitleStyle(),
    );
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
    ExcelThemeBuilder.applyTableHeaders(
      salesSheet,
      row: liqRowIdx,
      headers: liqHeaders,
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Left,
        1: HorizontalAlign.Center,
        2: HorizontalAlign.Center,
        3: HorizontalAlign.Right,
        4: HorizontalAlign.Right,
        5: HorizontalAlign.Right,
        6: HorizontalAlign.Right,
        7: HorizontalAlign.Right,
        8: HorizontalAlign.Center,
      },
    );
    liqRowIdx++;
    for (var i = 0; i < snapshot.saleLiquidations.length; i++) {
      final summary = snapshot.saleLiquidations[i];
      final isAlt = i.isOdd;
      final r = liqRowIdx + 1;
      final moneyStyle = ExcelThemeBuilder.dataStyle(
        isAlternate: isAlt,
        align: HorizontalAlign.Right,
        numberFormat: ExcelThemeBuilder.currencyFormat,
      );
      _setText(
        salesSheet,
        liqRowIdx,
        0,
        summary.liquidation.industria,
        style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
      );
      _setText(
        salesSheet,
        liqRowIdx,
        1,
        GrainTypes.label(summary.liquidation.grano),
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Center,
        ),
      );
      _setText(
        salesSheet,
        liqRowIdx,
        2,
        SalePaymentStates.label(summary.liquidation.estadoPago),
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Center,
        ),
      );
      _setInt(
        salesSheet,
        liqRowIdx,
        3,
        summary.audit.tripCount,
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.intFormat,
        ),
      );
      _setNumber(
        salesSheet,
        liqRowIdx,
        4,
        _scaleToNum(summary.audit.totalLiquidKgScale4, 7),
        style: ExcelThemeBuilder.dataStyle(
          isAlternate: isAlt,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.decimal4Format,
        ),
      );
      _setNumber(
        salesSheet,
        liqRowIdx,
        5,
        _scaleToNum(summary.audit.calculatedTotalCents, 2),
        style: moneyStyle,
      );
      _setNumber(
        salesSheet,
        liqRowIdx,
        6,
        _scaleToNum(summary.audit.printedTotalCents, 2),
        style: moneyStyle,
      );
      _setFormula(
        salesSheet,
        liqRowIdx,
        7,
        '=G$r-F$r',
        style: moneyStyle,
      );
      _setText(
        salesSheet,
        liqRowIdx,
        8,
        summary.audit.hasDiscrepancy ? 'Con alertas' : 'OK',
        style: ExcelThemeBuilder.semanticStyle(
          isPositive: !summary.audit.hasDiscrepancy,
          align: HorizontalAlign.Center,
          bold: true,
        ),
      );
      liqRowIdx++;
    }
    ExcelThemeBuilder.autoFitColumns(salesSheet, skipRows: {0, liqTitleRow});

    // ---- Sheet 0: Tablero Ejecutivo ----
    ExcelThemeBuilder.applyTitleBanner(
      dashboardSheet,
      row: 0,
      lastCol: 3,
      title: 'AgroHoy - Tablero Ejecutivo de Campaña',
      fontSize: 14,
      rowHeight: 30,
    );
    _setMetaPair(dashboardSheet, 1, 0, 'Campaña', snapshot.campaign.nombre);
    _setMetaPair(dashboardSheet, 1, 2, 'Estado', snapshot.campaign.estado);
    _setMetaPair(
      dashboardSheet,
      2,
      0,
      'Fecha de corte',
      snapshot.generatedDateIso,
    );
    _setMetaPair(
      dashboardSheet,
      2,
      2,
      'Productores',
      '${snapshot.producerSettlements.length}',
    );

    ExcelThemeBuilder.applyTableHeaders(
      dashboardSheet,
      row: 4,
      headers: const <String>[
        'Indicador Clave',
        'Valor',
        'Unidad / Moneda',
        'Origen',
      ],
      alignments: const <int, HorizontalAlign>{
        0: HorizontalAlign.Left,
        1: HorizontalAlign.Right,
        2: HorizontalAlign.Center,
        3: HorizontalAlign.Left,
      },
    );

    final kpiRows = <({
      String label,
      String? formula,
      double? numericValue,
      String unit,
      String source,
      NumFormat format,
      CellStyle? valueStyle,
      bool isTotal,
    })>[
      (
        label: 'Valor Físico en Bodega',
        formula: "='$sheetCuadreFisico'!M$cuadreTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetCuadreFisico,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Valor Teórico en Bodega',
        formula: "='$sheetCuadreFisico'!N$cuadreTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetCuadreFisico,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Egreso Neto de Campaña',
        formula: "='$sheetPuenteFinanciero'!B$egresoExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetPuenteFinanciero,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Cobros Netos a Productores',
        formula: "='$sheetPuenteFinanciero'!E$prodTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetPuenteFinanciero,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Diferencia de Caja',
        formula: "='$sheetPuenteFinanciero'!B$diffExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetPuenteFinanciero,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Saldo por Cobrar a Terceros',
        formula: "='$sheetCuentasCobrar'!J$tpTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetCuentasCobrar,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Hectáreas Sembradas',
        formula: "='$sheetVentasMargenes'!B$salesTotalExcelRow",
        numericValue: null,
        unit: 'ha',
        source: sheetVentasMargenes,
        format: ExcelThemeBuilder.decimal2Format,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Toneladas Líquidas Vendidas',
        formula: "='$sheetVentasMargenes'!C$salesTotalExcelRow",
        numericValue: null,
        unit: 'TN',
        source: sheetVentasMargenes,
        format: ExcelThemeBuilder.decimal4Format,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Ingreso Bruto de Cosecha',
        formula: "='$sheetVentasMargenes'!E$salesTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetVentasMargenes,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Costo Agroquímicos + Inoculantes',
        formula:
            "='$sheetVentasMargenes'!F$salesTotalExcelRow+'$sheetVentasMargenes'!H$salesTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetVentasMargenes,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: null,
        isTotal: false,
      ),
      (
        label: 'Margen Bruto de Campaña',
        formula: "='$sheetVentasMargenes'!I$salesTotalExcelRow",
        numericValue: null,
        unit: 'Bs',
        source: sheetVentasMargenes,
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: ExcelThemeBuilder.grandTotalStyle(
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
        isTotal: true,
      ),
      (
        label: 'Margen Neto Real (incl. costos operativos)',
        formula: null,
        numericValue: _scaleToNum(
          snapshot.profitabilityReport.totalRealNetMarginCents,
          2,
        ),
        unit: 'Bs',
        source: 'Rentabilidad integral',
        format: ExcelThemeBuilder.currencyFormat,
        valueStyle: ExcelThemeBuilder.semanticStyle(
          isPositive:
              snapshot.profitabilityReport.totalRealNetMarginCents >= 0,
          align: HorizontalAlign.Right,
          numberFormat: ExcelThemeBuilder.currencyFormat,
        ),
        isTotal: false,
      ),
    ];

    for (var i = 0; i < kpiRows.length; i++) {
      final kpi = kpiRows[i];
      final targetRow = 5 + i;
      final isAlt = i.isOdd;
      final labelStyle = kpi.isTotal
          ? ExcelThemeBuilder.grandTotalStyle()
          : ExcelThemeBuilder.dataStyle(isAlternate: isAlt, bold: true);
      final unitStyle = kpi.isTotal
          ? ExcelThemeBuilder.grandTotalStyle(align: HorizontalAlign.Center)
          : ExcelThemeBuilder.dataStyle(
              isAlternate: isAlt,
              align: HorizontalAlign.Center,
            );
      final sourceStyle = kpi.isTotal
          ? ExcelThemeBuilder.grandTotalStyle()
          : ExcelThemeBuilder.dataStyle(isAlternate: isAlt);
      final valStyle =
          kpi.valueStyle ??
          ExcelThemeBuilder.dataStyle(
            isAlternate: isAlt,
            align: HorizontalAlign.Right,
            numberFormat: kpi.format,
          );

      _setText(dashboardSheet, targetRow, 0, kpi.label, style: labelStyle);
      if (kpi.formula != null) {
        _setFormula(dashboardSheet, targetRow, 1, kpi.formula!, style: valStyle);
      } else {
        _setNumber(
          dashboardSheet,
          targetRow,
          1,
          kpi.numericValue ?? 0,
          style: valStyle,
        );
      }
      _setText(dashboardSheet, targetRow, 2, kpi.unit, style: unitStyle);
      _setText(dashboardSheet, targetRow, 3, kpi.source, style: sourceStyle);
    }
    ExcelThemeBuilder.autoFitColumns(dashboardSheet, skipRows: const {0});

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

  static void _writeProducerLineRow(
    Sheet sheet, {
    required int rowIdx,
    required int excelRow,
    required bool isAlt,
    required String col1Text,
    required ProducerExportLine line,
  }) {
    final qtyStyle = ExcelThemeBuilder.dataStyle(
      isAlternate: isAlt,
      align: HorizontalAlign.Right,
      numberFormat: ExcelThemeBuilder.decimal4Format,
    );
    final moneyStyle = ExcelThemeBuilder.dataStyle(
      isAlternate: isAlt,
      align: HorizontalAlign.Right,
      numberFormat: ExcelThemeBuilder.currencyFormat,
    );
    _setText(
      sheet,
      rowIdx,
      0,
      line.date,
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: isAlt,
        align: HorizontalAlign.Center,
      ),
    );
    _setText(
      sheet,
      rowIdx,
      1,
      col1Text,
      style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
    );
    _setText(
      sheet,
      rowIdx,
      2,
      line.plotName,
      style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
    );
    _setText(
      sheet,
      rowIdx,
      3,
      line.productName,
      style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt),
    );
    _setText(
      sheet,
      rowIdx,
      4,
      line.unit,
      style: ExcelThemeBuilder.dataStyle(
        isAlternate: isAlt,
        align: HorizontalAlign.Center,
      ),
    );
    _setNumber(
      sheet,
      rowIdx,
      5,
      _scaleToNum(line.appliedQtyScale4, 4),
      style: qtyStyle,
    );
    _setNumber(
      sheet,
      rowIdx,
      6,
      _scaleToNum(line.prepaidQtyScale4, 4),
      style: qtyStyle,
    );
    _setFormula(sheet, rowIdx, 7, '=F$excelRow-G$excelRow', style: qtyStyle);
    _setNumber(
      sheet,
      rowIdx,
      8,
      _scaleToNum(line.effectiveUnitCostScale4, 4),
      style: qtyStyle,
    );
    _setNumber(
      sheet,
      rowIdx,
      9,
      _scaleToNum(line.grossCents, 2),
      style: moneyStyle,
    );
    _setNumber(
      sheet,
      rowIdx,
      10,
      _scaleToNum(line.netCents, 2),
      style: moneyStyle,
    );
    _setText(
      sheet,
      rowIdx,
      11,
      line.lotBreakdownLabel,
      style: ExcelThemeBuilder.dataStyle(isAlternate: isAlt, wrap: true),
    );
  }

  static void _setMetaPair(
    Sheet sheet,
    int row,
    int labelCol,
    String label,
    String value,
  ) {
    _setText(
      sheet,
      row,
      labelCol,
      label,
      style: ExcelThemeBuilder.metaLabelStyle(),
    );
    _setText(
      sheet,
      row,
      labelCol + 1,
      value,
      style: ExcelThemeBuilder.metaValueStyle(),
    );
  }

  static void _setMetaNumberPair(
    Sheet sheet,
    int row,
    int labelCol,
    String label,
    double value, {
    required NumFormat numberFormat,
  }) {
    _setText(
      sheet,
      row,
      labelCol,
      label,
      style: ExcelThemeBuilder.metaLabelStyle(),
    );
    _setNumber(
      sheet,
      row,
      labelCol + 1,
      value,
      style: ExcelThemeBuilder.metaValueStyle(
        align: HorizontalAlign.Right,
        numberFormat: numberFormat,
      ),
    );
  }

  static void _setText(
    Sheet sheet,
    int row,
    int col,
    String value, {
    CellStyle? style,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = TextCellValue(value);
    if (style != null) {
      cell.cellStyle = style;
    }
  }

  static void _setNumber(
    Sheet sheet,
    int row,
    int col,
    double value, {
    CellStyle? style,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = DoubleCellValue(value);
    if (style != null) {
      cell.cellStyle = style;
    }
  }

  static void _setInt(
    Sheet sheet,
    int row,
    int col,
    int value, {
    CellStyle? style,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = IntCellValue(value);
    if (style != null) {
      cell.cellStyle = style;
    }
  }

  static void _setFormula(
    Sheet sheet,
    int row,
    int col,
    String formula, {
    CellStyle? style,
  }) {
    final cell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
    );
    cell.value = FormulaCellValue(formula);
    if (style != null) {
      cell.cellStyle = style;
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
