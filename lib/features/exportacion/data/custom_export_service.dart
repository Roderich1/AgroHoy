import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/utils/scaled_decimal.dart';
import '../../caja_comun/domain/cash_ledger.dart';
import '../../costos_operativos/domain/operating_cost_models.dart';
import '../../inventario/data/inventario_repository.dart';
import '../domain/custom_export_models.dart';
import '../domain/integral_report_data.dart';
import 'integral_report_export_service.dart';

/// Builds versatile, filterable campaign exports in `.xlsx`, `.pdf`, and
/// Excel-friendly UTF-8 BOM `.csv` using strictly one-shot SQLite queries and
/// exact `ScaledDecimal` / `int` / `BigInt` arithmetic.
class CustomExportService {
  CustomExportService(
    this._db, {
    Future<Directory> Function()? supportDirectoryProvider,
    IntegralReportExportService? integralExporter,
    DateTime Function()? clock,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory,
       _integralExporter =
           integralExporter ??
           IntegralReportExportService(
             supportDirectoryProvider:
                 supportDirectoryProvider ?? getApplicationSupportDirectory,
           ),
       _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final Future<Directory> Function() _supportDirectoryProvider;
  final IntegralReportExportService _integralExporter;
  final DateTime Function() _clock;

  static const Set<String> _exportExtensions = <String>{'xlsx', 'pdf', 'csv'};

  /// Builds the immutable [IntegralReportData] snapshot matching [request]
  /// without persisting anything to disk.
  Future<IntegralReportData> buildReportData(
    CustomExportRequest request,
  ) async {
    final campaignId = request.campaignId.trim();
    final fromDate = _normalizeOptionalDate(request.fromDateIso);
    final toDate = _normalizeOptionalDate(request.toDateIso);
    final producerId = _normalizeOptionalString(request.producerId);

    final campaign = await (_db.select(
      _db.campanas,
    )..where((t) => t.id.equals(campaignId))).getSingleOrNull();
    if (campaign == null) {
      throw StateError('No se encontró la campaña seleccionada.');
    }

    String producerLabel = 'Todos';
    if (producerId != null) {
      final producer = await (_db.select(
        _db.productores,
      )..where((t) => t.id.equals(producerId))).getSingleOrNull();
      producerLabel = producer?.nombre ?? producerId;
    }

    final summaryRows = <List<IntegralReportCell>>[
      [
        const IntegralReportText('Campaña'),
        IntegralReportText(campaign.nombre),
        const IntegralReportText(''),
      ],
      [
        const IntegralReportText('Rango de fechas'),
        IntegralReportText(_formatDateRange(fromDate, toDate)),
        const IntegralReportText(''),
      ],
      [
        const IntegralReportText('Productor'),
        IntegralReportText(producerLabel),
        const IntegralReportText(''),
      ],
      [
        const IntegralReportText('Módulos incluidos'),
        IntegralReportText(
          CustomExportModule.values
              .where(request.modules.contains)
              .map((m) => m.label)
              .join(', '),
        ),
        const IntegralReportText(''),
      ],
    ];

    final sections = <IntegralReportSection>[];

    for (final module in CustomExportModule.values) {
      if (!request.modules.contains(module)) {
        continue;
      }
      switch (module) {
        case CustomExportModule.compras:
          final result = await _loadComprasSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
        case CustomExportModule.bodegaKardex:
          final result = await _loadBodegaKardexSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
        case CustomExportModule.aplicaciones:
          final result = await _loadAplicacionesSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
            producerId: producerId,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
        case CustomExportModule.costosOperativos:
          final result = await _loadCostosSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
            producerId: producerId,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
        case CustomExportModule.cajaComun:
          final result = await _loadCajaSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
            producerId: producerId,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
        case CustomExportModule.ventasRentabilidad:
          final result = await _loadVentasSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
            producerId: producerId,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
        case CustomExportModule.tercerosCobrar:
          final result = await _loadTercerosSection(
            campaignId: campaignId,
            fromDate: fromDate,
            toDate: toDate,
          );
          sections.add(result.section);
          summaryRows.add(result.summaryRow);
      }
    }

    final summarySection = IntegralReportSection(
      title: 'Resumen de selección',
      headers: const ['Concepto', 'Detalle / Registros', 'Total (Bs)'],
      rows: summaryRows,
    );

    final timestamp = _formatTimestamp(_clock());
    final campaignSlug = _sanitizeFilePart(campaign.nombre);
    final fileStem = 'personalizado_${campaignSlug}_$timestamp';

    return IntegralReportData(
      title: 'Reporte personalizado AgroHoy',
      campaignName: campaign.nombre,
      subject: producerId == null ? null : 'Productor: $producerLabel',
      fileStem: fileStem,
      sections: <IntegralReportSection>[summarySection, ...sections],
    );
  }

  /// Generates RFC 4180 UTF-8 CSV bytes with a leading UTF-8 BOM (`0xEF, 0xBB, 0xBF`)
  /// so Excel in Spanish opens accented characters properly. Free-text cells
  /// starting with formula prefixes (`=`, `+`, `-`, `@`, `\t`, `\r`) are
  /// neutralized with a leading apostrophe; numeric money cells are never
  /// altered so negative monetary amounts stay valid numbers.
  Uint8List buildCsvBytes(IntegralReportData report) {
    final buffer = StringBuffer();
    void writeRow(List<String> fields) {
      buffer.write(fields.map(_escapeCsvField).join(','));
      buffer.write('\r\n');
    }

    writeRow(<String>[_neutralizeCsvText(report.title)]);
    writeRow(<String>[_neutralizeCsvText('Campaña: ${report.campaignName}')]);
    final subject = report.subject?.trim();
    if (subject != null && subject.isNotEmpty) {
      writeRow(<String>[_neutralizeCsvText(subject)]);
    }

    for (final section in report.sections) {
      buffer.write('\r\n');
      writeRow(<String>[_neutralizeCsvText(section.title)]);
      writeRow(section.headers.map(_neutralizeCsvText).toList(growable: false));
      for (final row in section.rows) {
        final cells = <String>[
          for (final cell in row)
            switch (cell) {
              IntegralReportText(:final value) => _neutralizeCsvText(value),
              IntegralReportMoney(:final cents) =>
                cents == null
                    ? ''
                    : ScaledDecimal.format(
                        cents,
                        scale: ScaledDecimal.centsScale,
                      ),
            },
        ];
        writeRow(cells);
      }
    }

    final encoded = utf8.encode(buffer.toString());
    final withBom = Uint8List(3 + encoded.length);
    withBom[0] = 0xEF;
    withBom[1] = 0xBB;
    withBom[2] = 0xBF;
    withBom.setRange(3, withBom.length, encoded);
    return withBom;
  }

  /// Generates and persists the custom export file inside `<supportDir>/exports/`.
  Future<File> exportToFile(CustomExportRequest request) async {
    final report = await buildReportData(request);
    final Uint8List bytes;
    switch (request.format) {
      case CustomExportFormat.xlsx:
        bytes = _integralExporter.buildExcel(report);
      case CustomExportFormat.pdf:
        bytes = await _integralExporter.buildPdf(report);
      case CustomExportFormat.csv:
        bytes = buildCsvBytes(report);
    }

    final supportDir = await _supportDirectoryProvider();
    final exportsDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('exports/'),
    );
    if (!await exportsDir.exists()) {
      await exportsDir.create(recursive: true);
    }
    final fileName =
        'reporte_${_sanitizeFilePart(report.campaignName)}_${_formatTimestamp(_clock())}.${request.format.extension}';
    final file = File.fromUri(exportsDir.uri.resolve(fileName));
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  /// Lists up to [limit] recent `.xlsx`, `.pdf`, and `.csv` files saved under
  /// `<supportDir>/exports/`, newest first.
  Future<List<ExportedFileSummary>> listRecentExports({int limit = 5}) async {
    final supportDir = await _supportDirectoryProvider();
    final exportsDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('exports/'),
    );
    if (!exportsDir.existsSync()) {
      return const <ExportedFileSummary>[];
    }

    final items = <ExportedFileSummary>[];
    for (final entity in exportsDir.listSync(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final name = _baseName(entity.path);
      final dotIdx = name.lastIndexOf('.');
      if (dotIdx <= 0 || dotIdx == name.length - 1) {
        continue;
      }
      final ext = name.substring(dotIdx + 1).toLowerCase();
      if (!_exportExtensions.contains(ext)) {
        continue;
      }
      try {
        final stat = entity.statSync();
        items.add(
          ExportedFileSummary(
            path: entity.path,
            fileName: name,
            extension: ext,
            modifiedAt: stat.modified,
            sizeBytes: stat.size,
          ),
        );
      } catch (_) {
        // Skip unreadable entries.
      }
    }

    items.sort((a, b) {
      final timeCmp = b.modifiedAt.compareTo(a.modifiedAt);
      if (timeCmp != 0) {
        return timeCmp;
      }
      return b.fileName.compareTo(a.fileName);
    });
    if (items.length <= limit) {
      return List<ExportedFileSummary>.unmodifiable(items);
    }
    return List<ExportedFileSummary>.unmodifiable(items.sublist(0, limit));
  }

  Future<_ModuleSectionResult> _loadComprasSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
  }) async {
    final clauses = <String>['nc.campana_id = ?', 'nc.anulado_at IS NULL'];
    final vars = <Variable>[Variable.withString(campaignId)];
    if (fromDate != null) {
      clauses.add('nc.fecha >= ?');
      vars.add(Variable.withString(fromDate));
    }
    if (toDate != null) {
      clauses.add('nc.fecha <= ?');
      vars.add(Variable.withString(toDate));
    }

    final sql = '''
SELECT
  nc.fecha AS fecha,
  nc.nro_nota AS nro_nota,
  prov.nombre AS proveedor,
  pr.nombre_canonico AS producto,
  pr.unidad AS unidad,
  nci.destino AS destino,
  nci.moneda AS moneda,
  (nci.cantidad_comprada - nci.cantidad_devuelta) AS cant_neta,
  COALESCE(nci.subtotal_neto_bs, 0) AS subtotal_bs,
  COALESCE(nc.observaciones, '') AS observaciones
FROM nota_compra_items nci
INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
INNER JOIN proveedores prov ON prov.id = nc.proveedor_id
INNER JOIN productos pr ON pr.id = nci.producto_id
WHERE ${clauses.join(' AND ')}
ORDER BY nc.fecha ASC, nc.nro_nota ASC, LOWER(pr.nombre_canonico) ASC
''';
    final rows = await _db.customSelect(sql, variables: vars).get();

    var totalCents = 0;
    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final subtotal = row.read<int>('subtotal_bs');
      totalCents = ScaledDecimal.safeAdd(
        totalCents,
        subtotal,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final qtyText = ScaledDecimal.format(
        row.read<int>('cant_neta'),
        scale: ScaledDecimal.quantityScale,
        trimTrailingZeros: true,
      );
      final unit = row.read<String>('unidad');
      dataRows.add([
        IntegralReportText(row.read<String>('fecha')),
        IntegralReportText(row.read<String>('nro_nota')),
        IntegralReportText(row.read<String>('proveedor')),
        IntegralReportText(row.read<String>('producto')),
        IntegralReportText('$qtyText $unit'),
        IntegralReportText(row.read<String>('destino')),
        IntegralReportText(row.read<String>('moneda')),
        IntegralReportMoney(subtotal),
      ]);
    }
    dataRows.add([
      const IntegralReportText('Total Compras'),
      IntegralReportText('${rows.length} líneas'),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      IntegralReportMoney(totalCents),
    ]);

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Compras',
        headers: const [
          'Fecha',
          'Nro. Nota',
          'Proveedor',
          'Producto',
          'Cant. Neta',
          'Destino',
          'Moneda',
          'Subtotal (Bs)',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Compras'),
        IntegralReportText('${rows.length} ítems'),
        IntegralReportMoney(totalCents),
      ],
    );
  }

  Future<_ModuleSectionResult> _loadBodegaKardexSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
  }) async {
    final sql = '''
SELECT
  mk.fecha_movimiento AS fecha_mov,
  mk.tipo AS tipo,
  pr.nombre_canonico AS producto,
  pr.unidad AS unidad,
  mk.cantidad_signed AS cant_signed,
  mk.costo_unit_bs AS costo_unit,
  COALESCE(mk.observaciones, '') AS observaciones
FROM movimientos_kardex mk
INNER JOIN productos pr ON pr.id = mk.producto_id
WHERE mk.campana_id = ?
ORDER BY mk.fecha_movimiento ASC, mk.id ASC
''';
    final rows = await _db
        .customSelect(sql, variables: [Variable.withString(campaignId)])
        .get();

    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final dateIso = _microsToIsoDate(row.read<int>('fecha_mov'));
      if (fromDate != null && dateIso.compareTo(fromDate) < 0) {
        continue;
      }
      if (toDate != null && dateIso.compareTo(toDate) > 0) {
        continue;
      }
      final qtyText = ScaledDecimal.format(
        row.read<int>('cant_signed'),
        scale: ScaledDecimal.quantityScale,
        trimTrailingZeros: true,
      );
      final priceText = ScaledDecimal.format(
        row.read<int>('costo_unit'),
        scale: ScaledDecimal.priceScale,
        trimTrailingZeros: true,
      );
      dataRows.add([
        IntegralReportText(dateIso),
        IntegralReportText(_kardexTypeLabel(row.read<String>('tipo'))),
        IntegralReportText(row.read<String>('producto')),
        IntegralReportText('$qtyText ${row.read<String>('unidad')}'),
        IntegralReportText('Bs $priceText'),
        IntegralReportText(row.read<String>('observaciones')),
      ]);
    }

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Bodega y Kardex',
        headers: const [
          'Fecha',
          'Tipo',
          'Producto',
          'Cantidad',
          'Costo Unit.',
          'Observaciones',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Bodega y Kardex'),
        IntegralReportText('${dataRows.length} movimientos'),
        const IntegralReportMoney(null),
      ],
    );
  }

  Future<_ModuleSectionResult> _loadAplicacionesSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
    required String? producerId,
  }) async {
    final clauses = <String>['a.campana_id = ?', "ai.estado = 'ACTIVO'"];
    final vars = <Variable>[Variable.withString(campaignId)];
    if (fromDate != null) {
      clauses.add('a.fecha_aplicacion >= ?');
      vars.add(Variable.withString(fromDate));
    }
    if (toDate != null) {
      clauses.add('a.fecha_aplicacion <= ?');
      vars.add(Variable.withString(toDate));
    }
    if (producerId != null) {
      clauses.add('cl.productor_id = ?');
      vars.add(Variable.withString(producerId));
    }

    final sql = '''
SELECT
  a.fecha_aplicacion AS fecha,
  a.nombre_etapa AS etapa,
  p.nombre AS productor,
  cl.nombre_lote AS lote,
  pr.nombre_canonico AS producto,
  pr.unidad AS unidad,
  ai.cantidad_aplicada AS cantidad,
  COALESCE(SUM(aic.costo_bruto_bs), 0) AS bruto_bs,
  COALESCE(SUM(aic.costo_neto_cobrar_bs), 0) AS neto_bs
FROM aplicacion_items ai
INNER JOIN aplicaciones a ON a.id = ai.aplicacion_id
INNER JOIN campana_lotes cl ON cl.id = a.campana_lote_id
INNER JOIN productores p ON p.id = cl.productor_id
INNER JOIN productos pr ON pr.id = ai.producto_id
LEFT JOIN aplicacion_item_consumos aic ON aic.aplicacion_item_id = ai.id
WHERE ${clauses.join(' AND ')}
GROUP BY ai.id
ORDER BY a.fecha_aplicacion ASC, a.orden_etapa ASC, LOWER(pr.nombre_canonico) ASC
''';
    final rows = await _db.customSelect(sql, variables: vars).get();

    var totalGrossCents = 0;
    var totalNetCents = 0;
    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final gross = row.read<int>('bruto_bs');
      final net = row.read<int>('neto_bs');
      totalGrossCents = ScaledDecimal.safeAdd(
        totalGrossCents,
        gross,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      totalNetCents = ScaledDecimal.safeAdd(
        totalNetCents,
        net,
        minValue: 0,
        maxValue: ScaledDecimal.maxCentsScale2,
      );
      final qtyText = ScaledDecimal.format(
        row.read<int>('cantidad'),
        scale: ScaledDecimal.quantityScale,
        trimTrailingZeros: true,
      );
      dataRows.add([
        IntegralReportText(row.read<String>('fecha')),
        IntegralReportText(row.read<String>('etapa')),
        IntegralReportText(row.read<String>('productor')),
        IntegralReportText(row.read<String>('lote')),
        IntegralReportText(row.read<String>('producto')),
        IntegralReportText('$qtyText ${row.read<String>('unidad')}'),
        IntegralReportMoney(gross),
        IntegralReportMoney(net),
      ]);
    }
    dataRows.add([
      const IntegralReportText('Total Aplicaciones'),
      IntegralReportText('${rows.length} líneas'),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      IntegralReportMoney(totalGrossCents),
      IntegralReportMoney(totalNetCents),
    ]);

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Aplicaciones',
        headers: const [
          'Fecha',
          'Etapa',
          'Productor',
          'Lote',
          'Producto',
          'Cantidad',
          'Bruto (Bs)',
          'Neto (Bs)',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Aplicaciones'),
        IntegralReportText('${rows.length} líneas'),
        IntegralReportMoney(totalNetCents),
      ],
    );
  }

  Future<_ModuleSectionResult> _loadCostosSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
    required String? producerId,
  }) async {
    final clauses = <String>['co.campana_id = ?', 'co.anulado_at IS NULL'];
    final vars = <Variable>[Variable.withString(campaignId)];
    if (fromDate != null) {
      clauses.add('co.fecha >= ?');
      vars.add(Variable.withString(fromDate));
    }
    if (toDate != null) {
      clauses.add('co.fecha <= ?');
      vars.add(Variable.withString(toDate));
    }
    if (producerId != null) {
      clauses.add('r.productor_id = ?');
      vars.add(Variable.withString(producerId));
    }

    final sql = '''
SELECT
  co.fecha AS fecha,
  co.categoria AS categoria,
  co.detalle AS detalle,
  COALESCE(co.referencia, '') AS referencia,
  p.nombre AS productor,
  r.monto_bs AS monto_bs
FROM costos_operativos co
INNER JOIN costos_operativos_repartos r ON r.costo_id = co.id
INNER JOIN productores p ON p.id = r.productor_id
WHERE ${clauses.join(' AND ')}
ORDER BY co.fecha ASC, co.id ASC, LOWER(p.nombre) ASC
''';
    final rows = await _db.customSelect(sql, variables: vars).get();

    var totalCents = 0;
    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final kind = OperatingCostKind.fromCode(row.read<String>('categoria'));
      final amount = row.read<int>('monto_bs');
      final signed = kind.isRevenue ? amount : -amount;
      totalCents = ScaledDecimal.safeAdd(totalCents, signed);
      dataRows.add([
        IntegralReportText(row.read<String>('fecha')),
        IntegralReportText(kind.label),
        IntegralReportText(row.read<String>('detalle')),
        IntegralReportText(row.read<String>('productor')),
        IntegralReportText(row.read<String>('referencia')),
        IntegralReportMoney(signed),
      ]);
    }
    dataRows.add([
      const IntegralReportText('Total Costos Operativos'),
      IntegralReportText('${rows.length} asignaciones'),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      IntegralReportMoney(totalCents),
    ]);

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Costos operativos',
        headers: const [
          'Fecha',
          'Categoría',
          'Detalle',
          'Productor',
          'Referencia',
          'Importe (Bs)',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Costos operativos'),
        IntegralReportText('${rows.length} asignaciones'),
        IntegralReportMoney(totalCents),
      ],
    );
  }

  Future<_ModuleSectionResult> _loadCajaSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
    required String? producerId,
  }) async {
    final clauses = <String>['cm.campana_id = ?', 'cm.anulado_at IS NULL'];
    final vars = <Variable>[Variable.withString(campaignId)];
    if (fromDate != null) {
      clauses.add('cm.fecha >= ?');
      vars.add(Variable.withString(fromDate));
    }
    if (toDate != null) {
      clauses.add('cm.fecha <= ?');
      vars.add(Variable.withString(toDate));
    }
    if (producerId != null) {
      clauses.add('cm.productor_id = ?');
      vars.add(Variable.withString(producerId));
    }

    final sql = '''
SELECT
  cm.fecha AS fecha,
  cm.categoria AS categoria,
  cm.concepto AS concepto,
  COALESCE(p.nombre, '') AS socio,
  cm.monto_bruto_bs AS bruto_bs,
  cm.retencion_bs AS retencion_bs
FROM caja_movimientos cm
LEFT JOIN productores p ON p.id = cm.productor_id
WHERE ${clauses.join(' AND ')}
ORDER BY cm.fecha ASC, cm.created_at ASC, cm.id ASC
''';
    final rows = await _db.customSelect(sql, variables: vars).get();

    var netBalanceCents = 0;
    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final category = CashCategory.fromCode(row.read<String>('categoria'));
      final gross = row.read<int>('bruto_bs');
      final withheld = row.read<int>('retencion_bs');
      final netUnsigned = gross - withheld;
      final signed = category.isOutflow ? -netUnsigned : netUnsigned;
      netBalanceCents = ScaledDecimal.safeAdd(netBalanceCents, signed);
      dataRows.add([
        IntegralReportText(row.read<String>('fecha')),
        IntegralReportText(category.label),
        IntegralReportText(row.read<String>('concepto')),
        IntegralReportText(row.read<String>('socio')),
        IntegralReportMoney(gross),
        IntegralReportMoney(withheld),
        IntegralReportMoney(signed),
      ]);
    }
    dataRows.add([
      const IntegralReportText('Saldo Neto Filtrado'),
      IntegralReportText('${rows.length} movimientos'),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportMoney(null),
      const IntegralReportMoney(null),
      IntegralReportMoney(netBalanceCents),
    ]);

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Caja común',
        headers: const [
          'Fecha',
          'Categoría',
          'Concepto',
          'Socio',
          'Bruto (Bs)',
          'Retención (Bs)',
          'Neto (Bs)',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Caja común'),
        IntegralReportText('${rows.length} movimientos'),
        IntegralReportMoney(netBalanceCents),
      ],
    );
  }

  Future<_ModuleSectionResult> _loadVentasSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
    required String? producerId,
  }) async {
    final clauses = <String>['lv.campana_id = ?'];
    final vars = <Variable>[Variable.withString(campaignId)];
    if (fromDate != null) {
      clauses.add('eg.fecha_ingreso >= ?');
      vars.add(Variable.withString(fromDate));
    }
    if (toDate != null) {
      clauses.add('eg.fecha_ingreso <= ?');
      vars.add(Variable.withString(toDate));
    }
    if (producerId != null) {
      clauses.add('eg.productor_id = ?');
      vars.add(Variable.withString(producerId));
    }

    final sql = '''
SELECT
  eg.fecha_ingreso AS fecha,
  lv.industria AS industria,
  eg.nro_guia AS guia,
  p.nombre AS productor,
  cl.nombre_lote AS lote,
  eg.peso_liquido_kg AS peso_kg,
  eg.total_bs AS total_bs
FROM entrega_grano_items eg
INNER JOIN liquidaciones_venta lv ON lv.id = eg.liquidacion_venta_id
INNER JOIN campana_lotes cl ON cl.id = eg.campana_lote_id
INNER JOIN productores p ON p.id = eg.productor_id
WHERE ${clauses.join(' AND ')}
ORDER BY eg.fecha_ingreso ASC, eg.nro_guia ASC
''';
    final rows = await _db.customSelect(sql, variables: vars).get();

    var totalCents = 0;
    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final total = row.read<int>('total_bs');
      totalCents = ScaledDecimal.safeAdd(totalCents, total);
      final tnText = ScaledDecimal.format(
        row.read<int>('peso_kg'),
        scale: 7,
        trimTrailingZeros: true,
      );
      dataRows.add([
        IntegralReportText(row.read<String>('fecha')),
        IntegralReportText(row.read<String>('industria')),
        IntegralReportText(row.read<String>('guia')),
        IntegralReportText(row.read<String>('productor')),
        IntegralReportText(row.read<String>('lote')),
        IntegralReportText('$tnText TN'),
        IntegralReportMoney(total),
      ]);
    }
    dataRows.add([
      const IntegralReportText('Total Ventas'),
      IntegralReportText('${rows.length} viajes'),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      const IntegralReportText(''),
      IntegralReportMoney(totalCents),
    ]);

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Ventas y rentabilidad',
        headers: const [
          'Fecha',
          'Industria',
          'Nro. Guía',
          'Productor',
          'Lote',
          'Peso Líquido',
          'Total (Bs)',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Ventas y rentabilidad'),
        IntegralReportText('${rows.length} viajes'),
        IntegralReportMoney(totalCents),
      ],
    );
  }

  Future<_ModuleSectionResult> _loadTercerosSection({
    required String campaignId,
    required String? fromDate,
    required String? toDate,
  }) async {
    final clauses = <String>[
      'nc.campana_id = ?',
      'nc.anulado_at IS NULL',
      "nci.destino = 'TERCERO_POR_COBRAR'",
    ];
    final vars = <Variable>[Variable.withString(campaignId)];
    if (fromDate != null) {
      clauses.add('nc.fecha >= ?');
      vars.add(Variable.withString(fromDate));
    }
    if (toDate != null) {
      clauses.add('nc.fecha <= ?');
      vars.add(Variable.withString(toDate));
    }

    final sql = '''
SELECT
  nc.fecha AS fecha,
  nc.nro_nota AS nro_nota,
  COALESCE(nci.tercero_nombre, '') AS tercero,
  pr.nombre_canonico AS producto,
  COALESCE(nci.subtotal_neto_bs, 0) AS adeudado_bs,
  COALESCE(SUM(ta.monto_bs), 0) AS abonado_bs
FROM nota_compra_items nci
INNER JOIN notas_compra nc ON nc.id = nci.nota_compra_id
INNER JOIN productos pr ON pr.id = nci.producto_id
LEFT JOIN tercero_abonos ta ON ta.nota_compra_item_id = nci.id
WHERE ${clauses.join(' AND ')}
GROUP BY nci.id
ORDER BY nc.fecha ASC, nc.nro_nota ASC
''';
    final rows = await _db.customSelect(sql, variables: vars).get();

    var totalOwed = 0;
    var totalPaid = 0;
    var totalPending = 0;
    final dataRows = <List<IntegralReportCell>>[];
    for (final row in rows) {
      final owed = row.read<int>('adeudado_bs');
      final paid = row.read<int>('abonado_bs');
      final pending = owed - paid;
      totalOwed = ScaledDecimal.safeAdd(totalOwed, owed);
      totalPaid = ScaledDecimal.safeAdd(totalPaid, paid);
      totalPending = ScaledDecimal.safeAdd(totalPending, pending);
      dataRows.add([
        IntegralReportText(row.read<String>('fecha')),
        IntegralReportText(row.read<String>('nro_nota')),
        IntegralReportText(row.read<String>('tercero')),
        IntegralReportText(row.read<String>('producto')),
        IntegralReportMoney(owed),
        IntegralReportMoney(paid),
        IntegralReportMoney(pending),
      ]);
    }
    dataRows.add([
      const IntegralReportText('Total Terceros'),
      IntegralReportText('${rows.length} cuentas'),
      const IntegralReportText(''),
      const IntegralReportText(''),
      IntegralReportMoney(totalOwed),
      IntegralReportMoney(totalPaid),
      IntegralReportMoney(totalPending),
    ]);

    return _ModuleSectionResult(
      section: IntegralReportSection(
        title: 'Terceros por cobrar',
        headers: const [
          'Fecha',
          'Nro. Nota',
          'Tercero',
          'Producto',
          'Adeudado (Bs)',
          'Abonado (Bs)',
          'Saldo (Bs)',
        ],
        rows: dataRows,
      ),
      summaryRow: [
        const IntegralReportText('Terceros por cobrar'),
        IntegralReportText('${rows.length} cuentas'),
        IntegralReportMoney(totalPending),
      ],
    );
  }

  static String _neutralizeCsvText(String raw) {
    if (raw.isEmpty) {
      return raw;
    }
    final first = raw[0];
    if (first == '=' ||
        first == '+' ||
        first == '-' ||
        first == '@' ||
        first == '\t' ||
        first == '\r') {
      return "'$raw";
    }
    return raw;
  }

  static String _escapeCsvField(String value) {
    final needsQuoting =
        value.contains(',') ||
        value.contains('"') ||
        value.contains('\n') ||
        value.contains('\r');
    if (!needsQuoting) {
      return value;
    }
    return '"${value.replaceAll('"', '""')}"';
  }

  static String? _normalizeOptionalDate(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  static String? _normalizeOptionalString(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed;
  }

  static String _formatDateRange(String? fromDate, String? toDate) {
    if (fromDate == null && toDate == null) {
      return 'Toda la campaña';
    }
    if (fromDate != null && toDate != null) {
      return '$fromDate al $toDate';
    }
    if (fromDate != null) {
      return 'Desde $fromDate';
    }
    return 'Hasta $toDate';
  }

  static String _microsToIsoDate(int micros) {
    final dt = DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
    return '${dt.year.toString().padLeft(4, '0')}-'
        '${dt.month.toString().padLeft(2, '0')}-'
        '${dt.day.toString().padLeft(2, '0')}';
  }

  static String _formatTimestamp(DateTime dt) {
    return '${dt.year.toString().padLeft(4, '0')}'
        '${dt.month.toString().padLeft(2, '0')}'
        '${dt.day.toString().padLeft(2, '0')}_'
        '${dt.hour.toString().padLeft(2, '0')}'
        '${dt.minute.toString().padLeft(2, '0')}'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  static String _kardexTypeLabel(String type) {
    switch (type) {
      case KardexMovementTypes.saldoInicial:
        return 'Saldo inicial';
      case KardexMovementTypes.compra:
        return 'Compra';
      case KardexMovementTypes.devolucion:
        return 'Devolución';
      case KardexMovementTypes.aplicacion:
        return 'Aplicación';
      case KardexMovementTypes.prestamoTercero:
        return 'Préstamo a tercero';
      case KardexMovementTypes.ajusteConteo:
        return 'Ajuste por conteo';
      default:
        return type;
    }
  }

  static String _baseName(String path) {
    final parts = path.split(RegExp(r'[/\\]'));
    return parts.isEmpty ? path : parts.last;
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

class _ModuleSectionResult {
  const _ModuleSectionResult({required this.section, required this.summaryRow});

  final IntegralReportSection section;
  final List<IntegralReportCell> summaryRow;
}
