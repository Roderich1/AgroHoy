import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/database/database_provider.dart';
import '../data/backup_file_picker_service.dart';
import '../data/custom_export_service.dart';
import '../data/excel_export_service.dart';
import '../data/export_data_repository.dart';
import '../data/file_share_service.dart';
import '../data/integral_report_export_service.dart';
import '../data/local_backup_service.dart';
import '../data/pdf_export_service.dart';
import '../domain/backup_freshness.dart';
import '../domain/custom_export_models.dart';

export '../domain/backup_freshness.dart';
export '../domain/custom_export_models.dart';

final backupSupportDirProvider = Provider<Future<Directory> Function()>((ref) {
  return getApplicationSupportDirectory;
});

final backupClockProvider = Provider<DateTime Function()>((ref) {
  return DateTime.now;
});

final exportDataRepositoryProvider = Provider<ExportDataRepository>((ref) {
  return ExportDataRepository(ref.watch(appDatabaseProvider));
});

final excelExportServiceProvider = Provider<ExcelExportService>((ref) {
  return ExcelExportService(
    supportDirectoryProvider: ref.watch(backupSupportDirProvider),
  );
});

final pdfExportServiceProvider = Provider<PdfExportService>((ref) {
  return PdfExportService(
    supportDirectoryProvider: ref.watch(backupSupportDirProvider),
  );
});

final integralReportExportServiceProvider =
    Provider<IntegralReportExportService>((ref) {
      return IntegralReportExportService(
        supportDirectoryProvider: ref.watch(backupSupportDirProvider),
      );
    });

final customExportServiceProvider = Provider<CustomExportService>((ref) {
  return CustomExportService(
    ref.watch(appDatabaseProvider),
    supportDirectoryProvider: ref.watch(backupSupportDirProvider),
    integralExporter: ref.watch(integralReportExportServiceProvider),
    clock: ref.watch(backupClockProvider),
  );
});

final recentExportsProvider =
    FutureProvider.autoDispose<List<ExportedFileSummary>>((ref) async {
      final service = ref.watch(customExportServiceProvider);
      try {
        return await service.listRecentExports(limit: 5);
      } on MissingPluginException {
        return const <ExportedFileSummary>[];
      } catch (_) {
        return const <ExportedFileSummary>[];
      }
    });

final localBackupServiceProvider = Provider<LocalBackupService>((ref) {
  return LocalBackupService(
    supportDirectoryProvider: ref.watch(backupSupportDirProvider),
  );
});

final backupFreshnessProvider = FutureProvider.autoDispose
    .family<BackupFreshnessStatus, String>((ref, campaignId) async {
      final db = ref.watch(appDatabaseProvider);
      final backupService = ref.watch(localBackupServiceProvider);
      final now = ref.read(backupClockProvider)();

      var recordCount = 0;
      if (campaignId.trim().isNotEmpty) {
        final row = await db
            .customSelect(
              '''
              SELECT
                (SELECT COUNT(*) FROM notas_compra WHERE campana_id = ?) +
                (SELECT COUNT(*) FROM aplicaciones WHERE campana_id = ?) +
                (SELECT COUNT(*) FROM liquidaciones_venta WHERE campana_id = ?) +
                (SELECT COUNT(*) FROM caja_movimientos WHERE campana_id = ?) +
                (SELECT COUNT(*) FROM costos_operativos WHERE campana_id = ?) AS total_count
              ''',
              variables: [
                Variable.withString(campaignId),
                Variable.withString(campaignId),
                Variable.withString(campaignId),
                Variable.withString(campaignId),
                Variable.withString(campaignId),
              ],
              readsFrom: {
                db.notasCompra,
                db.aplicaciones,
                db.liquidacionesVenta,
                db.cajaMovimientos,
                db.costosOperativos,
              },
            )
            .getSingle();
        recordCount = row.read<int>('total_count');
      }

      List<File> files;
      try {
        files = await backupService.listLocalBackups();
      } on MissingPluginException {
        return BackupFreshnessStatus(
          level: BackupFreshnessLevel.none,
          campaignRecordCount: recordCount,
        );
      } catch (_) {
        return BackupFreshnessStatus(
          level: BackupFreshnessLevel.none,
          campaignRecordCount: recordCount,
        );
      }

      final summaries = <LocalBackupSummary>[];
      for (final file in files) {
        try {
          final modifiedAt = file.lastModifiedSync();
          final sizeBytes = file.lengthSync();
          final parts = file.path.split(RegExp(r'[/\\]'));
          summaries.add(
            LocalBackupSummary(
              path: file.path,
              fileName: parts.isEmpty ? file.path : parts.last,
              modifiedAt: modifiedAt,
              sizeBytes: sizeBytes,
            ),
          );
        } catch (_) {
          // Skip unreadable files.
        }
      }

      return computeBackupFreshness(
        backups: summaries,
        campaignRecordCount: recordCount,
        now: now,
      );
    });

final fileShareServiceProvider = Provider<FileShareService>((ref) {
  return const FileShareService();
});

final backupFilePickerServiceProvider = Provider<BackupFilePickerService>((ref) {
  return const BackupFilePickerService();
});
