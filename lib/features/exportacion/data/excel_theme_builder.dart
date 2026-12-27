import 'package:excel/excel.dart';

/// Shared corporate styling palette and layout helpers for AgroHoy `.xlsx`
/// exports built on `package:excel/excel.dart` (`4.0.6`).
final class ExcelThemeBuilder {
  ExcelThemeBuilder._();

  // Corporate palette (8-char ARGB hex strings for reliable XML round-trip).
  static final ExcelColor navyBanner = ExcelColor.fromHexString('FF1E3A8A');
  static final ExcelColor slateHeader = ExcelColor.fromHexString('FF1E4E8C');
  static final ExcelColor white = ExcelColor.fromHexString('FFFFFFFF');
  static final ExcelColor zebraBg = ExcelColor.fromHexString('FFF8FAFC');
  static final ExcelColor metaLabelBg = ExcelColor.fromHexString('FFF1F5F9');
  static final ExcelColor subtotalBg = ExcelColor.fromHexString('FFE2E8F0');
  static final ExcelColor totalBg = ExcelColor.fromHexString('FFDBEAFE');
  static final ExcelColor inkDark = ExcelColor.fromHexString('FF0F172A');
  static final ExcelColor mutedInk = ExcelColor.fromHexString('FF475569');
  static final ExcelColor borderColor = ExcelColor.fromHexString('FFCBD5E1');
  static final ExcelColor borderAccent = ExcelColor.fromHexString('FF1E3A8A');
  static final ExcelColor positiveBg = ExcelColor.fromHexString('FFDCFCE7');
  static final ExcelColor positiveFg = ExcelColor.fromHexString('FF166534');
  static final ExcelColor negativeBg = ExcelColor.fromHexString('FFFEE2E2');
  static final ExcelColor negativeFg = ExcelColor.fromHexString('FF991B1B');

  // Number formats.
  static const NumFormat currencyFormat = NumFormat.standard_4; // #,##0.00
  static const NumFormat decimal2Format = NumFormat.standard_4; // #,##0.00
  static final NumFormat decimal4Format = NumFormat.custom(
    formatCode: '#,##0.0000',
  );
  static const NumFormat intFormat = NumFormat.standard_3; // #,##0

  // Reusable borders.
  static final Border thinBorder = Border(
    borderStyle: BorderStyle.Thin,
    borderColorHex: borderColor,
  );
  static final Border totalTopBorder = Border(
    borderStyle: BorderStyle.Medium,
    borderColorHex: borderAccent,
  );
  static final Border totalBottomBorder = Border(
    borderStyle: BorderStyle.Double,
    borderColorHex: borderAccent,
  );
  static final Border subtotalEdgeBorder = Border(
    borderStyle: BorderStyle.Thin,
    borderColorHex: mutedInk,
  );

  static CellStyle titleBannerStyle({int fontSize = 13}) {
    return CellStyle(
      bold: true,
      fontSize: fontSize,
      fontColorHex: white,
      backgroundColorHex: navyBanner,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
    );
  }

  static CellStyle sectionTitleStyle({int fontSize = 11}) {
    return CellStyle(
      bold: true,
      fontSize: fontSize,
      fontColorHex: navyBanner,
      backgroundColorHex: metaLabelBg,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      topBorder: totalTopBorder,
      bottomBorder: thinBorder,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
    );
  }

  static CellStyle metaLabelStyle() {
    return CellStyle(
      bold: true,
      fontColorHex: inkDark,
      backgroundColorHex: metaLabelBg,
      horizontalAlign: HorizontalAlign.Left,
      verticalAlign: VerticalAlign.Center,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
    );
  }

  static CellStyle metaValueStyle({
    HorizontalAlign align = HorizontalAlign.Left,
    NumFormat? numberFormat,
  }) {
    return CellStyle(
      fontColorHex: inkDark,
      backgroundColorHex: white,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
      numberFormat: numberFormat ?? NumFormat.standard_0,
    );
  }

  static CellStyle tableHeaderStyle({
    HorizontalAlign align = HorizontalAlign.Center,
  }) {
    return CellStyle(
      bold: true,
      fontColorHex: white,
      backgroundColorHex: slateHeader,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      textWrapping: TextWrapping.WrapText,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
    );
  }

  static CellStyle dataStyle({
    required bool isAlternate,
    HorizontalAlign align = HorizontalAlign.Left,
    NumFormat? numberFormat,
    bool wrap = false,
    bool bold = false,
  }) {
    return CellStyle(
      bold: bold,
      fontColorHex: inkDark,
      backgroundColorHex: isAlternate ? zebraBg : white,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      textWrapping: wrap ? TextWrapping.WrapText : null,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
      numberFormat: numberFormat ?? NumFormat.standard_0,
    );
  }

  static CellStyle subtotalStyle({
    HorizontalAlign align = HorizontalAlign.Left,
    NumFormat? numberFormat,
  }) {
    return CellStyle(
      bold: true,
      fontColorHex: inkDark,
      backgroundColorHex: subtotalBg,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: subtotalEdgeBorder,
      bottomBorder: subtotalEdgeBorder,
      numberFormat: numberFormat ?? NumFormat.standard_0,
    );
  }

  static CellStyle grandTotalStyle({
    HorizontalAlign align = HorizontalAlign.Left,
    NumFormat? numberFormat,
  }) {
    return CellStyle(
      bold: true,
      fontColorHex: inkDark,
      backgroundColorHex: totalBg,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: totalTopBorder,
      bottomBorder: totalBottomBorder,
      numberFormat: numberFormat ?? NumFormat.standard_0,
    );
  }

  static CellStyle semanticStyle({
    required bool isPositive,
    HorizontalAlign align = HorizontalAlign.Right,
    NumFormat? numberFormat,
    bool bold = true,
  }) {
    return CellStyle(
      bold: bold,
      fontColorHex: isPositive ? positiveFg : negativeFg,
      backgroundColorHex: isPositive ? positiveBg : negativeBg,
      horizontalAlign: align,
      verticalAlign: VerticalAlign.Center,
      leftBorder: thinBorder,
      rightBorder: thinBorder,
      topBorder: thinBorder,
      bottomBorder: thinBorder,
      numberFormat: numberFormat ?? NumFormat.standard_0,
    );
  }

  /// Writes a merged navy corporate title banner spanning columns `0..lastCol`.
  static void applyTitleBanner(
    Sheet sheet, {
    required int row,
    required int lastCol,
    required String title,
    double rowHeight = 28,
    int fontSize = 13,
  }) {
    final style = titleBannerStyle(fontSize: fontSize);
    final leadCell = sheet.cell(
      CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: row),
    );
    leadCell.value = TextCellValue(title);
    leadCell.cellStyle = style;

    for (var col = 1; col <= lastCol; col++) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      );
      cell.cellStyle = style;
    }

    if (lastCol > 0) {
      sheet.merge(
        CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: row),
        CellIndex.indexByColumnRow(columnIndex: lastCol, rowIndex: row),
      );
    }
    sheet.setRowHeight(row, rowHeight);
  }

  /// Writes styled slate table headers on [row].
  static void applyTableHeaders(
    Sheet sheet, {
    required int row,
    required List<String> headers,
    Map<int, HorizontalAlign> alignments = const {},
    double rowHeight = 24,
  }) {
    for (var col = 0; col < headers.length; col++) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      );
      cell.value = TextCellValue(headers[col]);
      cell.cellStyle = tableHeaderStyle(
        align: alignments[col] ?? HorizontalAlign.Center,
      );
    }
    sheet.setRowHeight(row, rowHeight);
  }

  /// Applies a full-width background/border style across columns `0..lastCol`.
  static void styleRowRange(
    Sheet sheet, {
    required int row,
    required int startCol,
    required int endCol,
    required CellStyle style,
  }) {
    for (var col = startCol; col <= endCol; col++) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row),
      );
      cell.cellStyle = style;
    }
  }

  /// Calculates optimal column widths across [sheet] and applies them with
  /// [Sheet.setColumnWidth], preventing `###` truncation in Excel/Sheets.
  static void autoFitColumns(
    Sheet sheet, {
    int minWidth = 11,
    int maxWidth = 42,
    int extraPadding = 4,
    Set<int> skipRows = const {0},
  }) {
    final rows = sheet.rows;
    if (rows.isEmpty) {
      return;
    }
    var maxCols = 0;
    for (final row in rows) {
      if (row.length > maxCols) {
        maxCols = row.length;
      }
    }
    if (maxCols == 0) {
      return;
    }

    final widths = List<int>.filled(maxCols, minWidth);
    for (var rowIdx = 0; rowIdx < rows.length; rowIdx++) {
      if (skipRows.contains(rowIdx)) {
        continue;
      }
      final row = rows[rowIdx];
      for (var col = 0; col < row.length; col++) {
        final data = row[col];
        if (data == null) {
          continue;
        }
        final value = data.value;
        final length = switch (value) {
          null => 0,
          TextCellValue(:final value) => _longestLineLength(
            value.toString(),
          ),
          IntCellValue(:final value) => value.toString().length + 2,
          DoubleCellValue(:final value) => value.toStringAsFixed(2).length + 4,
          FormulaCellValue() => 14,
          _ => value.toString().length,
        };
        final candidate = (length + extraPadding).clamp(minWidth, maxWidth);
        if (candidate > widths[col]) {
          widths[col] = candidate;
        }
      }
    }

    for (var col = 0; col < maxCols; col++) {
      sheet.setColumnWidth(col, widths[col].toDouble());
    }
  }

  static int _longestLineLength(String text) {
    var maxLen = 0;
    for (final part in text.split('\n')) {
      final len = part.trim().length;
      if (len > maxLen) {
        maxLen = len;
      }
    }
    return maxLen;
  }
}
