import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/utils/scaled_decimal.dart';
import '../domain/integral_report_data.dart';

/// Exports captured [IntegralReportData] snapshots to `.xlsx` and Unicode PDF
/// files without recalculating totals, balances, or allocations.
class IntegralReportExportService {
  IntegralReportExportService({
    Future<Directory> Function()? supportDirectoryProvider,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectoryProvider;

  static const PdfColor _navyHeader = PdfColor.fromInt(0xFF1E3A8A);
  static const PdfColor _slateText = PdfColor.fromInt(0xFF0F172A);
  static const PdfColor _headerBg = PdfColor.fromInt(0xFFF1F5F9);
  static const PdfColor _borderColor = PdfColor.fromInt(0xFFCBD5E1);

  /// Renders [report] into `.xlsx` bytes preserving exact cents, zero, blanks,
  /// and literal text cells (never turning descriptions into formulas).
  Uint8List buildExcel(IntegralReportData report) {
    final excel = Excel.createExcel();
    final defaultSheet = excel.getDefaultSheet();
    final moneyStyle = CellStyle(numberFormat: NumFormat.standard_4);
    final boldStyle = CellStyle(bold: true);
    final usedNames = <String>{};

    for (var i = 0; i < report.sections.length; i++) {
      final section = report.sections[i];
      final sheetName = _sheetName(i + 1, section.title, usedNames);
      if (i == 0 && defaultSheet != null) {
        excel.rename(defaultSheet, sheetName);
      }
      final sheet = excel[sheetName];

      _setText(sheet, 0, 0, report.title, style: boldStyle);
      _setText(sheet, 1, 0, 'Campaña: ${report.campaignName}');
      final subject = report.subject?.trim();
      if (subject != null && subject.isNotEmpty) {
        _setText(sheet, 2, 0, subject);
      }

      _setText(sheet, 4, 0, section.title, style: boldStyle);
      for (var col = 0; col < section.headers.length; col++) {
        _setText(sheet, 5, col, section.headers[col], style: boldStyle);
      }

      for (var rowIdx = 0; rowIdx < section.rows.length; rowIdx++) {
        final targetRow = 6 + rowIdx;
        final row = section.rows[rowIdx];
        for (var col = 0; col < row.length; col++) {
          final cellValue = row[col];
          switch (cellValue) {
            case IntegralReportText(:final value):
              _setText(sheet, targetRow, col, value);
            case IntegralReportMoney(:final cents):
              if (cents != null) {
                final cell = sheet.cell(
                  CellIndex.indexByColumnRow(
                    columnIndex: col,
                    rowIndex: targetRow,
                  ),
                );
                cell.value = DoubleCellValue(_centsToDouble(cents));
                cell.cellStyle = moneyStyle;
              }
          }
        }
      }
    }

    final bytes = excel.encode();
    if (bytes == null) {
      throw StateError('No se pudo generar el archivo Excel integral.');
    }
    return Uint8List.fromList(bytes);
  }

  /// Renders [report] into an A4 PDF embedding Roboto Regular and Bold once
  /// each and repeating table headers on multi-page sections.
  Future<Uint8List> buildPdf(
    IntegralReportData report, {
    bool compress = true,
  }) async {
    final regular = await rootBundle.load('assets/fonts/Roboto-Regular.ttf');
    final bold = await rootBundle.load('assets/fonts/Roboto-Bold.ttf');
    final doc = pw.Document(
      compress: compress,
      theme: pw.ThemeData.withFont(
        base: pw.Font.ttf(regular),
        bold: pw.Font.ttf(bold),
      ),
    );
    final subject = report.subject?.trim();

    for (final section in report.sections) {
      final moneyColumns = <int>{};
      for (final row in section.rows) {
        for (var col = 0; col < row.length; col++) {
          if (row[col] is IntegralReportMoney) {
            moneyColumns.add(col);
          }
        }
      }

      final alignments = <int, pw.Alignment>{
        for (var col = 0; col < section.headers.length; col++)
          col: moneyColumns.contains(col)
              ? pw.Alignment.centerRight
              : pw.Alignment.centerLeft,
      };

      final data = <List<String>>[
        for (final row in section.rows)
          [
            for (final cell in row)
              switch (cell) {
                IntegralReportText(:final value) => value,
                IntegralReportMoney(:final cents) =>
                  cents == null ? '' : ScaledDecimal.format(cents, scale: 2),
              },
          ],
      ];

      doc.addPage(
        pw.MultiPage(
          pageFormat: section.headers.length > 5
              ? PdfPageFormat.a4.landscape
              : PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(24),
          header: (context) => pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  report.title,
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                    color: _navyHeader,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Campaña: ${report.campaignName}',
                  style: const pw.TextStyle(fontSize: 9, color: _slateText),
                ),
                if (subject != null && subject.isNotEmpty)
                  pw.Text(
                    subject,
                    style: const pw.TextStyle(fontSize: 9, color: _slateText),
                  ),
                pw.SizedBox(height: 4),
                pw.Text(
                  section.title,
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    color: _slateText,
                  ),
                ),
              ],
            ),
          ),
          footer: (context) => pw.Container(
            alignment: pw.Alignment.centerRight,
            margin: const pw.EdgeInsets.only(top: 8),
            child: pw.Text(
              'AgroHoy | Página ${context.pageNumber} de ${context.pagesCount}',
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
            ),
          ),
          build: (context) => <pw.Widget>[
            pw.TableHelper.fromTextArray(
              headers: section.headers,
              data: data,
              headerCount: 1,
              headerStyle: pw.TextStyle(
                fontSize: 8,
                fontWeight: pw.FontWeight.bold,
                color: _slateText,
              ),
              headerDecoration: const pw.BoxDecoration(color: _headerBg),
              cellStyle: const pw.TextStyle(fontSize: 8, color: _slateText),
              cellPadding: const pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: 4,
              ),
              headerPadding: const pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: 5,
              ),
              cellAlignments: alignments,
              headerAlignments: alignments,
              border: pw.TableBorder.all(color: _borderColor, width: 0.5),
            ),
          ],
        ),
      );
    }

    return doc.save();
  }

  /// Writes the Excel workbook inside `<supportDir>/exports/`.
  Future<File> writeExcel(IntegralReportData report) async {
    final bytes = buildExcel(report);
    return _writeExportFile(fileStem: report.fileStem, extension: 'xlsx', bytes: bytes);
  }

  /// Writes the PDF document inside `<supportDir>/exports/`.
  Future<File> writePdf(
    IntegralReportData report, {
    bool compress = true,
  }) async {
    final bytes = await buildPdf(report, compress: compress);
    return _writeExportFile(fileStem: report.fileStem, extension: 'pdf', bytes: bytes);
  }

  Future<File> _writeExportFile({
    required String fileStem,
    required String extension,
    required Uint8List bytes,
  }) async {
    final supportDir = await _supportDirectoryProvider();
    final exportsDir = Directory.fromUri(supportDir.uri.resolve('exports/'));
    if (!await exportsDir.exists()) {
      await exportsDir.create(recursive: true);
    }
    final sanitizedStem = _sanitizeFileStem(fileStem);
    final fileName = 'agrohoy_$sanitizedStem.$extension';
    final file = File.fromUri(exportsDir.uri.resolve(fileName));
    final expectedParent = exportsDir.uri.normalizePath().toFilePath();
    final actualParent = file.parent.uri.normalizePath().toFilePath();
    if (actualParent != expectedParent) {
      throw StateError('Ruta de exportación fuera del directorio permitido.');
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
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

  static double _centsToDouble(int cents) =>
      double.parse(ScaledDecimal.format(cents, scale: 2));

  static String _sheetName(int index, String rawTitle, Set<String> usedNames) {
    final prefix = '${index.toString().padLeft(2, '0')} ';
    final cleaned = rawTitle
        .replaceAll(RegExp(r'[\[\]:*?/\\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final maxTitleLength = 31 - prefix.length;
    var truncated = cleaned.length > maxTitleLength
        ? cleaned.substring(0, maxTitleLength).trim()
        : cleaned;
    if (truncated.isEmpty) {
      truncated = 'Hoja';
    }
    var candidate = '$prefix$truncated';
    var suffix = 2;
    while (!usedNames.add(candidate)) {
      final tag = ' $suffix';
      final baseMax = 31 - prefix.length - tag.length;
      final base = truncated.length > baseMax
          ? truncated.substring(0, baseMax).trim()
          : truncated;
      candidate = '$prefix$base$tag';
      suffix++;
    }
    return candidate;
  }

  static String _sanitizeFileStem(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'reporte' : cleaned;
  }
}
