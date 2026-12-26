import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/features/exportacion/data/integral_report_export_service.dart';
import 'package:agrohoy/features/exportacion/domain/integral_report_data.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pdf_text_extraction.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Excel preserves numeric cents, zero, blank and literal descriptions', () {
    final service = IntegralReportExportService();
    final book = Excel.decodeBytes(service.buildExcel(_report()));
    expect(book.tables.keys, ['01 Resumen', '02 Movimientos']);
    final summary = book.tables['01 Resumen']!;
    final ledger = book.tables['02 Movimientos']!;

    expect(_cell(summary, 'A1').value, TextCellValue('Cierre de caja común'));
    expect(_cell(summary, 'A2').value, TextCellValue('Campaña: Caña y maíz'));
    expect(_cell(summary, 'A3').value, TextCellValue('Iñaki Añez'));
    expect(_cell(summary, 'B7').value, DoubleCellValue(-1234.56));
    expect(_cell(summary, 'B7').cellStyle!.numberFormat.formatCode, '#,##0.00');
    expect(_cents(_cell(summary, 'B8').value), 0);
    expect(_cell(summary, 'B9').value, isNull);
    expect(_cell(ledger, 'A7').value, TextCellValue('=1+1'));
    expect(_cents(_cell(ledger, 'B7').value), 10001);
  });

  test('PDF embeds Unicode and repeats headers through a long ledger', () async {
    final bytes = await IntegralReportExportService().buildPdf(
      _report(movementCount: 145),
      compress: false,
    );
    final pdf = latin1.decode(bytes);
    final runs = readEmbeddedFontTextRuns(pdf);
    final text = runs.join(' ');
    final embeddedFontIds = RegExp(r'/FontFile2\s+(\d+) 0 R\b')
        .allMatches(pdf)
        .map((match) => match[1])
        .toSet();
    expect(embeddedFontIds, hasLength(2));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf).length, greaterThan(1));
    expect(runs.where((run) => run == 'Descripción').length, greaterThan(1));
    expect(text, contains('Cierre de caja común'));
    expect(text, contains('Campaña: Caña y maíz'));
    expect(text, contains('Iñaki Añez'));
    expect(text, anyOf(contains('−1234.56'), contains('-1234.56')));
    expect(text, contains('0.00'));
    expect(text, contains('Recepción ñ 144'));
    expect(text, contains('1.44'));
  });

  test('export writes stay in the support exports directory', () async {
    final parent = await Directory.systemTemp.resolveSymbolicLinks();
    final dir = await Directory.systemTemp.createTemp('agrohoy-integral-export-');
    addTearDown(() async {
      final actual = await dir.resolveSymbolicLinks();
      expect(Directory(actual).parent.path.toLowerCase(), parent.toLowerCase());
      expect(dir.uri.pathSegments.where((part) => part.isNotEmpty).last,
          startsWith('agrohoy-integral-export-'));
      await Directory(actual).delete(recursive: true);
    });
    final service = IntegralReportExportService(supportDirectoryProvider: () async => dir);
    final report = _report(fileStem: r'../../CON\caja:/2026');
    final outputDir = Directory('${dir.path}${Platform.pathSeparator}exports');

    final workbook = await service.writeExcel(report);
    final document = await service.writePdf(report);
    expect(workbook.parent.path, outputDir.path);
    expect(document.parent.path, outputDir.path);
    expect(workbook.uri.pathSegments.last, 'agrohoy_con_caja_2026.xlsx');
    expect(document.uri.pathSegments.last, 'agrohoy_con_caja_2026.pdf');
    expect(await workbook.length(), greaterThan(0));
    expect(await document.length(), greaterThan(0));
  });

  test('report snapshots retain copies of headers, rows and sections', () {
    final headers = ['Concepto'];
    final row = <IntegralReportCell>[const IntegralReportText('original')];
    final rows = [row];
    final section = IntegralReportSection(title: 'Resumen', headers: headers, rows: rows);
    final sections = [section];
    final report = IntegralReportData(
      title: 'Liquidación integral', campaignName: 'Caña', fileStem: 'resumen', sections: sections,
    );
    headers.clear();
    row.clear();
    rows.clear();
    sections.clear();
    expect(report.sections.single.headers, ['Concepto']);
    expect((report.sections.single.rows.single.single as IntegralReportText).value, 'original');
    expect(() => report.sections.single.rows.single.clear(), throwsUnsupportedError);
    expect(
      () => IntegralReportSection(title: 'Incorrecto', headers: ['A'], rows: [row]),
      throwsArgumentError,
    );
  });
}

Data _cell(Sheet sheet, String address) => sheet.cell(CellIndex.indexByString(address));

int _cents(CellValue? value) => switch (value) {
  IntCellValue(:final value) => value * 100,
  DoubleCellValue(:final value) => (value * 100).round(),
  _ => throw StateError('The cell is not numeric.'),
};

IntegralReportData _report({int movementCount = 1, String fileStem = 'caja_2026'}) {
  return IntegralReportData(
    title: 'Cierre de caja común',
    campaignName: 'Caña y maíz',
    subject: 'Iñaki Añez',
    fileStem: fileStem,
    sections: [
      IntegralReportSection(
        title: 'Resumen',
        headers: ['Concepto', 'Importe (Bs)'],
        rows: const [
          [IntegralReportText('Saldo calculado'), IntegralReportMoney(-123456)],
          [IntegralReportText('Gasto familiar'), IntegralReportMoney(0)],
          [IntegralReportText('Saldo real no registrado'), IntegralReportMoney(null)],
        ],
      ),
      IntegralReportSection(
        title: 'Movimientos',
        headers: ['Descripción', 'Ingreso (Bs)'],
        rows: [
          const [IntegralReportText('=1+1'), IntegralReportMoney(10001)],
          for (var i = 1; i < movementCount; ++i)
            [IntegralReportText('Recepción ñ $i'), IntegralReportMoney(i)],
        ],
      ),
    ],
  );
}
