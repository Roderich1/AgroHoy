import 'package:flutter/foundation.dart';

/// Output file formats supported by the versatile custom exporter.
enum CustomExportFormat {
  xlsx('Excel (.xlsx)', 'xlsx'),
  pdf('PDF (.pdf)', 'pdf'),
  csv('CSV (.csv)', 'csv');

  const CustomExportFormat(this.label, this.extension);

  final String label;
  final String extension;
}

/// Selectable campaign modules included in a custom export report.
enum CustomExportModule {
  compras(
    'Compras',
    'Notas no anuladas, proveedores, ítems y subtotales en Bs',
  ),
  bodegaKardex(
    'Bodega y Kardex',
    'Movimientos de inventario con fecha, tipo y cantidades',
  ),
  aplicaciones(
    'Aplicaciones',
    'Fumigadas e insumos activos con costo bruto y neto',
  ),
  costosOperativos(
    'Costos operativos',
    'Trabajos, fletes, semilla y repartos por productor',
  ),
  cajaComun(
    'Caja común',
    'Ingresos, egresos, retenciones y movimientos de socios',
  ),
  ventasRentabilidad(
    'Ventas y rentabilidad',
    'Viajes de grano, entregas y totales por liquidación',
  ),
  tercerosCobrar(
    'Terceros por cobrar',
    'Insumos de terceros, abonos cobrados y saldo pendiente',
  );

  const CustomExportModule(this.label, this.subtitle);

  final String label;
  final String subtitle;

  /// Modules focused strictly on monetary/economic control.
  static const Set<CustomExportModule> economicOnly = <CustomExportModule>{
    CustomExportModule.compras,
    CustomExportModule.costosOperativos,
    CustomExportModule.cajaComun,
    CustomExportModule.ventasRentabilidad,
    CustomExportModule.tercerosCobrar,
  };
}

/// Immutable request specifying scope, format, modules, and optional filters
/// for generating a custom report file.
@immutable
class CustomExportRequest {
  CustomExportRequest({
    required this.campaignId,
    required this.format,
    required Set<CustomExportModule> modules,
    this.fromDateIso,
    this.toDateIso,
    this.producerId,
  }) : modules = Set<CustomExportModule>.unmodifiable(modules) {
    if (campaignId.trim().isEmpty) {
      throw ArgumentError.value(campaignId, 'campaignId', 'Must not be blank');
    }
    if (this.modules.isEmpty) {
      throw ArgumentError.value(
        modules,
        'modules',
        'Select at least one module',
      );
    }
  }

  final String campaignId;
  final CustomExportFormat format;
  final Set<CustomExportModule> modules;
  final String? fromDateIso;
  final String? toDateIso;
  final String? producerId;
}

/// Metadata summary for a previously exported `.xlsx`, `.pdf`, or `.csv` file
/// stored under `<supportDir>/exports/`.
@immutable
class ExportedFileSummary {
  const ExportedFileSummary({
    required this.path,
    required this.fileName,
    required this.extension,
    required this.modifiedAt,
    required this.sizeBytes,
  });

  final String path;
  final String fileName;
  final String extension;
  final DateTime modifiedAt;
  final int sizeBytes;
}
