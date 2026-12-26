import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/utils/scaled_decimal.dart';
import '../domain/export_models.dart';

/// Generates clean A4 PDF settlement receipts per producer suitable for mobile
/// viewing, printing, or WhatsApp sharing.
class PdfExportService {
  PdfExportService({Future<Directory> Function()? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectoryProvider;

  static const PdfColor _navyHeader = PdfColor.fromInt(0xFF1E3A8A);
  static const PdfColor _slateTotal = PdfColor.fromInt(0xFF0F172A);
  static const PdfColor _tableHeaderBg = PdfColor.fromInt(0xFFF1F5F9);

  /// Builds the PDF document bytes for [snapshot].
  Future<Uint8List> buildProducerSettlementPdfBytes(
    ProducerExportSnapshot snapshot, {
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
    final areaText = ScaledDecimal.formatHectares(
      snapshot.totalHectareasScale2,
    );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 10),
          child: pw.Text(
            'AgroHoy | Página ${context.pageNumber} de ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ),
        build: (context) => <pw.Widget>[
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'COMPROBANTE DE LIQUIDACIÓN POR PRODUCTOR',
                      style: pw.TextStyle(
                        fontSize: 14,
                        fontWeight: pw.FontWeight.bold,
                        color: _navyHeader,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      'Campaña: ${snapshot.campaign.nombre}',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      'Productor: ${snapshot.producer.nombre} | Superficie: $areaText ha',
                      style: const pw.TextStyle(fontSize: 10),
                    ),
                    pw.Text(
                      'Lotes: ${snapshot.plotNames.isEmpty ? 'Principal' : snapshot.plotNames.join(', ')}',
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(width: 12),
              pw.Text(
                'Fecha: ${snapshot.generatedDateIso}',
                style: const pw.TextStyle(fontSize: 9),
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey400),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              color: PdfColors.grey100,
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                _kpiBox(
                  'Costo Bruto',
                  'Bs ${_fmtBs(snapshot.totalGrossCents)}',
                ),
                _kpiBox(
                  'Descuento Prepagado',
                  'Bs ${_fmtBs(snapshot.prepaidDiscountCents)}',
                ),
                _kpiBox(
                  'Neto a Pagar',
                  'Bs ${_fmtBs(snapshot.totalNetCents)}',
                  highlight: true,
                ),
                _kpiBox(
                  'Costo Neto / ha',
                  'Bs ${_fmtBs(snapshot.netCostPerHaCents)}/ha',
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            '1. Agroquímicos Foliares',
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: _navyHeader,
            ),
          ),
          pw.SizedBox(height: 6),
          if (snapshot.foliarLines.isEmpty)
            pw.Text(
              'Sin aplicaciones foliares registradas.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            )
          else
            _buildLinesTable(snapshot.foliarLines),
          pw.SizedBox(height: 6),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Subtotal Foliares: Bruto Bs ${_fmtBs(snapshot.foliarGrossCents)} | Neto Bs ${_fmtBs(snapshot.foliarNetCents)}',
              style: pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: _slateTotal,
              ),
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            '2. Inoculantes / Tratamiento de Semilla',
            style: pw.TextStyle(
              fontSize: 11,
              fontWeight: pw.FontWeight.bold,
              color: _navyHeader,
            ),
          ),
          pw.SizedBox(height: 6),
          if (snapshot.inoculantLines.isEmpty)
            pw.Text(
              'Sin tratamientos de semilla registrados.',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            )
          else
            _buildLinesTable(snapshot.inoculantLines),
          pw.SizedBox(height: 6),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'Subtotal Inoculantes: Bruto Bs ${_fmtBs(snapshot.inoculantGrossCents)} | Neto Bs ${_fmtBs(snapshot.inoculantNetCents)}',
              style: pw.TextStyle(
                fontSize: 9,
                fontWeight: pw.FontWeight.bold,
                color: _slateTotal,
              ),
            ),
          ),
          if (snapshot.profitabilityRow != null &&
              snapshot.profitabilityRow!.liquidKgScale4 > 0) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              '3. Cosecha y Margen Bruto',
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: _navyHeader,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Text(
              'Cosecha líquida: ${ScaledDecimal.format(snapshot.profitabilityRow!.liquidKgScale4, scale: 7, trimTrailingZeros: true)} TN | '
              'Ingreso Bruto: Bs ${_fmtBs(snapshot.profitabilityRow!.grossRevenueCents)} | '
              'Margen Bruto tras Insumos: Bs ${_fmtBs(snapshot.profitabilityRow!.grossMarginAfterGrossInputsCents)}',
              style: const pw.TextStyle(fontSize: 9),
            ),
          ],
          pw.SizedBox(height: 36),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
            children: [
              _signatureBox('Administrador / Responsable'),
              _signatureBox('Productor: ${snapshot.producer.nombre}'),
            ],
          ),
        ],
      ),
    );

    return doc.save();
  }

  /// Writes the producer `.pdf` file to `<supportDir>/exports/`.
  Future<File> exportProducerSettlementPdfFile(
    ProducerExportSnapshot snapshot,
  ) async {
    final bytes = await buildProducerSettlementPdfBytes(snapshot);
    final fileName =
        'liquidacion_${_sanitizeFilePart(snapshot.campaign.nombre)}_${_sanitizeFilePart(snapshot.producer.nombre)}.pdf';
    final supportDir = await _supportDirectoryProvider();
    final exportsDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('exports/'),
    );
    await exportsDir.create(recursive: true);
    final file = File.fromUri(exportsDir.uri.resolve(fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  pw.Widget _kpiBox(String label, String value, {bool highlight = false}) {
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: 10,
            fontWeight: pw.FontWeight.bold,
            color: highlight ? _navyHeader : _slateTotal,
          ),
        ),
      ],
    );
  }

  pw.Widget _buildLinesTable(List<ProducerExportLine> lines) {
    final rows = <List<String>>[
      <String>[
        'Fecha',
        'Etapa / Producto',
        'Aplicado',
        'Prepag.',
        'Cobrar',
        'Bruto Bs',
        'Neto Bs',
      ],
      ...lines.map(
        (line) => <String>[
          line.date,
          '${line.stageName} - ${line.productName}\n(${line.lotBreakdownLabel})',
          '${_fmtQty(line.appliedQtyScale4)} ${line.unit}',
          '${_fmtQty(line.prepaidQtyScale4)} ${line.unit}',
          '${_fmtQty(line.chargeableQtyScale4)} ${line.unit}',
          _fmtBs(line.grossCents),
          _fmtBs(line.netCents),
        ],
      ),
    ];

    return pw.TableHelper.fromTextArray(
      data: rows,
      headerStyle: pw.TextStyle(
        fontSize: 8,
        fontWeight: pw.FontWeight.bold,
        color: _navyHeader,
      ),
      cellStyle: const pw.TextStyle(fontSize: 7.5, color: _slateTotal),
      headerDecoration: const pw.BoxDecoration(color: _tableHeaderBg),
      cellAlignment: pw.Alignment.centerLeft,
      columnWidths: const {
        0: pw.FlexColumnWidth(1.3),
        1: pw.FlexColumnWidth(3.5),
        2: pw.FlexColumnWidth(1.1),
        3: pw.FlexColumnWidth(1.1),
        4: pw.FlexColumnWidth(1.1),
        5: pw.FlexColumnWidth(1.1),
        6: pw.FlexColumnWidth(1.1),
      },
    );
  }

  pw.Widget _signatureBox(String caption) {
    return pw.SizedBox(
      width: 200,
      child: pw.Column(
        children: [
          pw.Container(width: 170, height: 1, color: PdfColors.grey700),
          pw.SizedBox(height: 4),
          pw.Text(
            caption,
            textAlign: pw.TextAlign.center,
            style: const pw.TextStyle(fontSize: 8),
          ),
        ],
      ),
    );
  }

  static String _fmtBs(int cents) =>
      ScaledDecimal.format(cents, scale: ScaledDecimal.centsScale);

  static String _fmtQty(int qtyScale4) => ScaledDecimal.format(
    qtyScale4,
    scale: ScaledDecimal.quantityScale,
    trimTrailingZeros: true,
  );

  static String _sanitizeFilePart(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return cleaned.isEmpty ? 'archivo' : cleaned;
  }
}
