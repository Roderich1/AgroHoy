import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../compras/domain/third_party_payment_models.dart';
import '../../conciliacion/domain/cash_bridge_summary.dart';
import '../../conciliacion/domain/physical_reconciliation.dart';
import '../../ventas/domain/producer_profitability.dart';
import '../../ventas/domain/sale_models.dart';

/// Single agronomic application or seed-treatment line prepared for producer
/// Excel and PDF settlement exports.
@immutable
class ProducerExportLine {
  const ProducerExportLine({
    required this.date,
    required this.stageOrder,
    required this.stageName,
    required this.plotName,
    required this.productName,
    required this.unit,
    required this.appliedQtyScale4,
    required this.prepaidQtyScale4,
    required this.chargeableQtyScale4,
    required this.effectiveUnitCostScale4,
    required this.grossCents,
    required this.netCents,
    required this.lotBreakdownLabel,
    required this.isSeedTreatment,
    this.seedBasisLabel,
  });

  final String date;
  final int stageOrder;
  final String stageName;
  final String plotName;
  final String productName;
  final String unit;
  final int appliedQtyScale4;
  final int prepaidQtyScale4;
  final int chargeableQtyScale4;

  /// Effective scale-4 unit price for the chargeable portion (or gross weighted
  /// average when fully prepaid).
  final int effectiveUnitCostScale4;
  final int grossCents;
  final int netCents;
  final String lotBreakdownLabel;
  final bool isSeedTreatment;
  final String? seedBasisLabel;
}

/// Invoice/initial-balance provenance line feeding a producer's consumption.
@immutable
class ProducerNoteAnnexLine {
  const ProducerNoteAnnexLine({
    required this.date,
    required this.noteNumber,
    required this.supplierName,
    required this.productName,
    required this.unit,
    required this.currency,
    required this.exchangeRateScale4,
    required this.unitPriceBsScale4,
    required this.consumedQtyScale4,
    required this.grossCents,
    required this.isPrepaid,
  });

  final String date;
  final String noteNumber;
  final String supplierName;
  final String productName;
  final String unit;
  final String currency;
  final int exchangeRateScale4;
  final int unitPriceBsScale4;
  final int consumedQtyScale4;
  final int grossCents;
  final bool isPrepaid;
}

/// Complete immutable snapshot for exporting a single producer's settlement
/// to Excel (3 sheets) or PDF.
@immutable
class ProducerExportSnapshot {
  const ProducerExportSnapshot({
    required this.campaign,
    required this.producer,
    required this.plotNames,
    required this.totalHectareasScale2,
    required this.generatedDateIso,
    required this.foliarLines,
    required this.inoculantLines,
    required this.noteAnnexLines,
    required this.foliarGrossCents,
    required this.foliarNetCents,
    required this.inoculantGrossCents,
    required this.inoculantNetCents,
    required this.totalGrossCents,
    required this.prepaidDiscountCents,
    required this.totalNetCents,
    required this.netCostPerHaCents,
    this.profitabilityRow,
  });

  final Campana campaign;
  final Productor producer;
  final List<String> plotNames;
  final int totalHectareasScale2;
  final String generatedDateIso;
  final List<ProducerExportLine> foliarLines;
  final List<ProducerExportLine> inoculantLines;
  final List<ProducerNoteAnnexLine> noteAnnexLines;
  final int foliarGrossCents;
  final int foliarNetCents;
  final int inoculantGrossCents;
  final int inoculantNetCents;
  final int totalGrossCents;
  final int prepaidDiscountCents;
  final int totalNetCents;
  final int netCostPerHaCents;
  final ProducerProfitabilityRow? profitabilityRow;
}

/// Complete immutable snapshot for exporting the 4-sheet campaign workbook.
@immutable
class CampaignExportSnapshot {
  const CampaignExportSnapshot({
    required this.campaign,
    required this.generatedDateIso,
    required this.physicalItems,
    required this.cashBridge,
    required this.producerSettlements,
    required this.thirdPartyAccounts,
    required this.profitabilityReport,
    required this.saleLiquidations,
  });

  final Campana campaign;
  final String generatedDateIso;
  final List<PhysicalReconciliationItem> physicalItems;
  final CashBridgeSummary cashBridge;
  final List<VLiquidacionProductorData> producerSettlements;
  final List<ThirdPartyAccount> thirdPartyAccounts;
  final CampaignProfitabilityReport profitabilityReport;
  final List<SaleLiquidationSummary> saleLiquidations;
}

/// Thrown when a local `.zip` backup fails structural, schema, or SQLite
/// integrity checks before overwriting local state.
class BackupValidationException implements Exception {
  const BackupValidationException(this.message);

  final String message;

  @override
  String toString() => 'BackupValidationException: $message';
}

/// Result of inspecting and validating a local `.zip` backup file.
@immutable
class BackupValidationResult {
  const BackupValidationResult({
    required this.isValid,
    this.schemaVersion,
    this.integrityStatus,
    this.photoCount = 0,
    this.createdAtUtc,
    this.errorMessage,
  });

  final bool isValid;
  final int? schemaVersion;
  final String? integrityStatus;
  final int photoCount;
  final String? createdAtUtc;
  final String? errorMessage;
}

/// Result returned after creating a local `.zip` backup archive.
@immutable
class BackupExportResult {
  const BackupExportResult({
    required this.zipPath,
    required this.schemaVersion,
    required this.databaseBytes,
    required this.photoCount,
    required this.createdAtUtc,
  });

  final String zipPath;
  final int schemaVersion;
  final int databaseBytes;
  final int photoCount;
  final String createdAtUtc;
}

/// Result returned after restoring the local SQLite database and receipt
/// photos from a validated `.zip` backup.
@immutable
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.schemaVersion,
    required this.restoredPhotoCount,
  });

  final int schemaVersion;
  final int restoredPhotoCount;
}
