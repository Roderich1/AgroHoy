import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../compras/data/third_party_payments_repository.dart';
import '../domain/export_models.dart';

/// Generates executive A4 PDF settlement receipts per producer and individual
/// vouchers for cash ledger movements and third-party payments.
class PdfExportService {
  PdfExportService({Future<Directory> Function()? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDirectoryProvider;

  static const PdfColor _navyHeader = PdfColor.fromInt(0xFF1E3A8A);
  static const PdfColor _slateTotal = PdfColor.fromInt(0xFF0F172A);
  static const PdfColor _mutedText = PdfColor.fromInt(0xFF475569);
  static const PdfColor _zebraBg = PdfColor.fromInt(0xFFF8FAFC);
  static const PdfColor _subtotalBg = PdfColor.fromInt(0xFFEEF2FF);
  static const PdfColor _highlightBg = PdfColor.fromInt(0xFFDBEAFE);
  static const PdfColor _cardBg = PdfColor.fromInt(0xFFF8FAFC);
  static const PdfColor _borderColor = PdfColor.fromInt(0xFFCBD5E1);
  static const PdfColor _positiveBg = PdfColor.fromInt(0xFFDCFCE7);
  static const PdfColor _positiveFg = PdfColor.fromInt(0xFF166534);
  static const PdfColor _negativeBg = PdfColor.fromInt(0xFFFEE2E2);
  static const PdfColor _negativeFg = PdfColor.fromInt(0xFF991B1B);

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
    final plotsText = snapshot.plotNames.isEmpty
        ? 'Principal'
        : snapshot.plotNames.join(', ');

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
          _executiveBanner(
            title: 'COMPROBANTE DE LIQUIDACIÓN POR PRODUCTOR',
            subtitle: 'AgroHoy',
            trailingLabel: 'Fecha: ${snapshot.generatedDateIso}',
          ),
          pw.SizedBox(height: 10),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: pw.BoxDecoration(
              color: _cardBg,
              border: pw.Border.all(color: _borderColor, width: 0.7),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  children: [
                    pw.Expanded(
                      child: pw.Text(
                        'Campaña: ${snapshot.campaign.nombre}',
                        style: pw.TextStyle(
                          fontSize: 10,
                          fontWeight: pw.FontWeight.bold,
                          color: _slateTotal,
                        ),
                      ),
                    ),
                    pw.SizedBox(width: 12),
                    pw.Text(
                      'Superficie: $areaText ha',
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: _navyHeader,
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 3),
                pw.Text(
                  'Productor: ${snapshot.producer.nombre}',
                  style: const pw.TextStyle(fontSize: 10, color: _slateTotal),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  'Lotes: $plotsText',
                  style: const pw.TextStyle(fontSize: 9, color: _mutedText),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Row(
            children: [
              pw.Expanded(
                child: _kpiCard(
                  'Costo Bruto',
                  'Bs ${_fmtBs(snapshot.totalGrossCents)}',
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                child: _kpiCard(
                  'Descuento Prepagado',
                  'Bs ${_fmtBs(snapshot.prepaidDiscountCents)}',
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                child: _kpiCard(
                  'Neto a Pagar',
                  'Bs ${_fmtBs(snapshot.totalNetCents)}',
                  highlight: true,
                ),
              ),
              pw.SizedBox(width: 8),
              pw.Expanded(
                child: _kpiCard(
                  'Costo Neto / ha',
                  'Bs ${_fmtBs(snapshot.netCostPerHaCents)}/ha',
                ),
              ),
            ],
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
              style: const pw.TextStyle(fontSize: 9, color: _mutedText),
            )
          else
            _buildLinesTable(snapshot.foliarLines),
          pw.SizedBox(height: 6),
          _subtotalStrip(
            'Subtotal Foliares: Bruto Bs ${_fmtBs(snapshot.foliarGrossCents)} | Neto Bs ${_fmtBs(snapshot.foliarNetCents)}',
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
              style: const pw.TextStyle(fontSize: 9, color: _mutedText),
            )
          else
            _buildLinesTable(snapshot.inoculantLines),
          pw.SizedBox(height: 6),
          _subtotalStrip(
            'Subtotal Inoculantes: Bruto Bs ${_fmtBs(snapshot.inoculantGrossCents)} | Neto Bs ${_fmtBs(snapshot.inoculantNetCents)}',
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
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              decoration: pw.BoxDecoration(
                color: _cardBg,
                border: pw.Border.all(color: _borderColor, width: 0.7),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
              ),
              child: pw.Text(
                'Cosecha líquida: ${ScaledDecimal.format(snapshot.profitabilityRow!.liquidKgScale4, scale: 7, trimTrailingZeros: true)} TN | '
                'Ingreso Bruto: Bs ${_fmtBs(snapshot.profitabilityRow!.grossRevenueCents)} | '
                'Margen Bruto tras Insumos: Bs ${_fmtBs(snapshot.profitabilityRow!.grossMarginAfterGrossInputsCents)}',
                style: const pw.TextStyle(fontSize: 9, color: _slateTotal),
              ),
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

  pw.Widget _executiveBanner({
    required String title,
    required String subtitle,
    required String trailingLabel,
    String? trailingSecondary,
  }) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: const pw.BoxDecoration(
        color: _navyHeader,
        borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  subtitle,
                  style: const pw.TextStyle(
                    fontSize: 8.5,
                    color: PdfColors.white,
                  ),
                ),
                pw.SizedBox(height: 2),
                pw.Text(
                  title,
                  style: pw.TextStyle(
                    fontSize: 13,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.white,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(width: 12),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                trailingLabel,
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white,
                ),
              ),
              if (trailingSecondary != null)
                pw.Text(
                  trailingSecondary,
                  style: const pw.TextStyle(
                    fontSize: 8,
                    color: PdfColors.white,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  pw.Widget _kpiCard(String label, String value, {bool highlight = false}) {
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: pw.BoxDecoration(
        color: highlight ? _highlightBg : PdfColors.white,
        border: pw.Border.all(
          color: highlight ? _navyHeader : _borderColor,
          width: highlight ? 1.0 : 0.7,
        ),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            label,
            style: const pw.TextStyle(fontSize: 7.5, color: _mutedText),
          ),
          pw.SizedBox(height: 3),
          pw.Text(
            value,
            style: pw.TextStyle(
              fontSize: 9.5,
              fontWeight: pw.FontWeight.bold,
              color: highlight ? _navyHeader : _slateTotal,
            ),
          ),
        ],
      ),
    );
  }

  pw.Widget _subtotalStrip(String text) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: pw.BoxDecoration(
        color: _subtotalBg,
        border: pw.Border.all(color: _borderColor, width: 0.6),
        borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
      ),
      child: pw.Text(
        text,
        textAlign: pw.TextAlign.right,
        style: pw.TextStyle(
          fontSize: 9,
          fontWeight: pw.FontWeight.bold,
          color: _slateTotal,
        ),
      ),
    );
  }

  pw.Widget _buildLinesTable(List<ProducerExportLine> lines) {
    final rows = <List<String>>[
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

    const headers = <String>[
      'Fecha',
      'Etapa / Producto',
      'Aplicado',
      'Prepag.',
      'Cobrar',
      'Bruto Bs',
      'Neto Bs',
    ];
    const alignments = <int, pw.Alignment>{
      0: pw.Alignment.centerLeft,
      1: pw.Alignment.centerLeft,
      2: pw.Alignment.centerRight,
      3: pw.Alignment.centerRight,
      4: pw.Alignment.centerRight,
      5: pw.Alignment.centerRight,
      6: pw.Alignment.centerRight,
    };

    return pw.TableHelper.fromTextArray(
      headers: headers,
      data: rows,
      headerCount: 1,
      headerStyle: pw.TextStyle(
        fontSize: 8,
        fontWeight: pw.FontWeight.bold,
        color: PdfColors.white,
      ),
      headerDecoration: const pw.BoxDecoration(color: _navyHeader),
      rowDecoration: const pw.BoxDecoration(color: PdfColors.white),
      oddRowDecoration: const pw.BoxDecoration(color: _zebraBg),
      cellStyle: const pw.TextStyle(fontSize: 7.5, color: _slateTotal),
      cellPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4.5),
      headerPadding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5.5),
      cellAlignments: alignments,
      headerAlignments: alignments,
      border: pw.TableBorder.all(color: _borderColor, width: 0.5),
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

  /// Builds a clean A4 Unicode PDF receipt for an individual common cash
  /// ledger movement (`COMPROBANTE DE CAJA COMÚN`).
  Future<Uint8List> buildCashMovementReceiptPdfBytes({
    required String campaignName,
    required CashLedgerEntry entry,
    String? generatedDateIso,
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
    final issueDate = generatedDateIso ?? entry.date;
    final isPositive = entry.signedCents >= 0;
    final sign = isPositive ? '+' : '';
    final flowLabel = isPositive ? 'INGRESO' : 'EGRESO';

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _executiveBanner(
              title: 'COMPROBANTE DE CAJA COMÚN',
              subtitle: 'AgroHoy · $flowLabel · ${entry.category.label}',
              trailingLabel: 'Fecha mov.: ${entry.date}',
              trailingSecondary: 'Emitido: $issueDate',
            ),
            pw.SizedBox(height: 10),
            pw.Text(
              'Campaña: $campaignName',
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: _slateTotal,
              ),
            ),
            if (entry.isVoided) ...[
              pw.SizedBox(height: 10),
              pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  color: _negativeBg,
                  border: pw.Border.all(color: _negativeFg),
                  borderRadius: const pw.BorderRadius.all(
                    pw.Radius.circular(4),
                  ),
                ),
                child: pw.Text(
                  'MOVIMIENTO ANULADO · Motivo: ${entry.voidReason ?? ''}',
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: _negativeFg,
                  ),
                ),
              ),
            ],
            pw.SizedBox(height: 14),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              decoration: pw.BoxDecoration(
                color: isPositive ? _positiveBg : _negativeBg,
                border: pw.Border.all(
                  color: isPositive ? _positiveFg : _negativeFg,
                  width: 0.9,
                ),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Impacto neto en caja ($flowLabel)',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      color: isPositive ? _positiveFg : _negativeFg,
                    ),
                  ),
                  pw.Text(
                    '$sign Bs ${_fmtBs(entry.signedCents)}',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: isPositive ? _positiveFg : _negativeFg,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: _borderColor, width: 0.7),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
                color: _cardBg,
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  _receiptRow('Concepto / Detalle', entry.description),
                  if (entry.partnerName != null &&
                      entry.partnerName!.trim().isNotEmpty) ...[
                    pw.SizedBox(height: 6),
                    _receiptRow('Socio', entry.partnerName!.trim()),
                  ],
                  if (entry.originCampaignName != null &&
                      entry.originCampaignName!.trim().isNotEmpty) ...[
                    pw.SizedBox(height: 6),
                    _receiptRow(
                      'Campaña de origen',
                      entry.originCampaignName!.trim(),
                    ),
                  ],
                  pw.SizedBox(height: 10),
                  pw.Divider(color: _borderColor),
                  pw.SizedBox(height: 8),
                  _receiptRow(
                    'Monto bruto',
                    'Bs ${_fmtBs(entry.grossCents)}',
                  ),
                  if (entry.withheldCents > 0) ...[
                    pw.SizedBox(height: 4),
                    _receiptRow(
                      'Retención',
                      'Bs ${_fmtBs(entry.withheldCents)}',
                    ),
                  ],
                  pw.SizedBox(height: 6),
                  _receiptRow(
                    'Impacto neto en caja',
                    '$sign Bs ${_fmtBs(entry.signedCents)}',
                    bold: true,
                  ),
                  pw.SizedBox(height: 4),
                  _receiptRow(
                    'Saldo posterior registrado',
                    'Bs ${_fmtBs(entry.balanceCents)}',
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
              children: [
                _signatureBox('Entregué conforme'),
                _signatureBox(
                  entry.partnerName != null &&
                          entry.partnerName!.trim().isNotEmpty
                      ? 'Recibí conforme\n${entry.partnerName!.trim()}'
                      : 'Recibí conforme',
                ),
              ],
            ),
            pw.SizedBox(height: 18),
            pw.Text(
              'AgroHoy · Ref. ${entry.id}',
              textAlign: pw.TextAlign.right,
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  /// Writes a cash movement PDF receipt under `<supportDir>/exports/` and
  /// returns the generated [File].
  Future<File> exportCashMovementReceiptPdfFile({
    required String campaignName,
    required CashLedgerEntry entry,
    String? generatedDateIso,
  }) async {
    final bytes = await buildCashMovementReceiptPdfBytes(
      campaignName: campaignName,
      entry: entry,
      generatedDateIso: generatedDateIso,
    );
    final dir = await _ensureExportsDir();
    final safeDate = _sanitizeFilePart(entry.date);
    final safeCategory = _sanitizeFilePart(entry.category.code);
    final shortId = entry.id.length > 8 ? entry.id.substring(0, 8) : entry.id;
    final file = File(
      '${dir.path}${Platform.pathSeparator}comprobante_caja_${safeCategory}_${safeDate}_$shortId.pdf',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Builds a clean A4 Unicode PDF receipt for a single third-party payment
  /// (`RECIBO DE ABONO DE TERCERO`).
  Future<Uint8List> buildThirdPartyPaymentReceiptPdfBytes({
    required ThirdPartyAccount account,
    required TerceroAbono payment,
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
    final thirdParty = account.thirdPartyName.trim().isEmpty
        ? 'Tercero'
        : account.thirdPartyName.trim();
    final supplier = account.supplier?.nombre.trim() ?? '';

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _executiveBanner(
              title: 'RECIBO DE ABONO DE TERCERO',
              subtitle:
                  'AgroHoy · Nota ${account.note.nroNota}${supplier.isNotEmpty ? ' · $supplier' : ''}',
              trailingLabel: 'Fecha abono: ${payment.fechaAbono}',
            ),
            pw.SizedBox(height: 12),
            pw.Container(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 12,
              ),
              decoration: pw.BoxDecoration(
                color: _positiveBg,
                border: pw.Border.all(color: _positiveFg, width: 0.9),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Monto recibido ($thirdParty)',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                      color: _positiveFg,
                    ),
                  ),
                  pw.Text(
                    'Bs ${_fmtBs(payment.montoBs)}',
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: _positiveFg,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 14),
            pw.Container(
              padding: const pw.EdgeInsets.all(14),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(color: _borderColor, width: 0.7),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(5)),
                color: _cardBg,
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  _receiptRow('Tercero', thirdParty),
                  pw.SizedBox(height: 6),
                  _receiptRow(
                    'Producto',
                    '${account.product.nombreCanonico} (${_fmtQty(account.remainingQuantity)} ${account.product.unidad})',
                  ),
                  pw.SizedBox(height: 6),
                  _receiptRow(
                    'Monto del abono',
                    'Bs ${_fmtBs(payment.montoBs)}',
                    bold: true,
                  ),
                  if (payment.observaciones != null &&
                      payment.observaciones!.trim().isNotEmpty) ...[
                    pw.SizedBox(height: 6),
                    _receiptRow(
                      'Observaciones',
                      payment.observaciones!.trim(),
                    ),
                  ],
                  pw.SizedBox(height: 10),
                  pw.Divider(color: _borderColor),
                  pw.SizedBox(height: 8),
                  _receiptRow(
                    'Total adeudado',
                    'Bs ${_fmtBs(account.owedCents)}',
                  ),
                  pw.SizedBox(height: 4),
                  _receiptRow(
                    'Total cobrado acumulado',
                    'Bs ${_fmtBs(account.collectedCents)}',
                  ),
                  pw.SizedBox(height: 4),
                  _receiptRow(
                    account.hasCredit ? 'Crédito a favor' : 'Saldo pendiente',
                    'Bs ${_fmtBs(account.hasCredit ? account.creditCents : account.outstandingCents)}',
                    bold: true,
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
              children: [
                _signatureBox('Entregué conforme\n$thirdParty'),
                _signatureBox('Recibí conforme'),
              ],
            ),
            pw.SizedBox(height: 18),
            pw.Text(
              'AgroHoy · Ref. ${payment.id}',
              textAlign: pw.TextAlign.right,
              style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600),
            ),
          ],
        ),
      ),
    );
    return doc.save();
  }

  /// Writes a third-party payment PDF receipt under `<supportDir>/exports/`.
  Future<File> exportThirdPartyPaymentReceiptPdfFile({
    required ThirdPartyAccount account,
    required TerceroAbono payment,
  }) async {
    final bytes = await buildThirdPartyPaymentReceiptPdfBytes(
      account: account,
      payment: payment,
    );
    final dir = await _ensureExportsDir();
    final safeDate = _sanitizeFilePart(payment.fechaAbono);
    final safeThirdParty = _sanitizeFilePart(account.thirdPartyName);
    final shortId = payment.id.length > 8
        ? payment.id.substring(0, 8)
        : payment.id;
    final file = File(
      '${dir.path}${Platform.pathSeparator}recibo_abono_${safeThirdParty}_${safeDate}_$shortId.pdf',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  Future<Directory> _ensureExportsDir() async {
    final support = await _supportDirectoryProvider();
    final dir = Directory('${support.path}${Platform.pathSeparator}exports');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  pw.Widget _receiptRow(String label, String value, {bool bold = false}) {
    return pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Expanded(
          flex: 2,
          child: pw.Text(
            label,
            style: const pw.TextStyle(fontSize: 9.5, color: _mutedText),
          ),
        ),
        pw.SizedBox(width: 12),
        pw.Expanded(
          flex: 3,
          child: pw.Text(
            value,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: bold ? 11 : 9.5,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: _slateTotal,
            ),
          ),
        ),
      ],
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
            style: const pw.TextStyle(fontSize: 8, color: _slateTotal),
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
