import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/backup_file_picker_service.dart';
import '../data/excel_export_service.dart';
import '../data/export_data_repository.dart';
import '../data/file_share_service.dart';
import '../data/integral_report_export_service.dart';
import '../data/local_backup_service.dart';
import '../data/pdf_export_service.dart';

final exportDataRepositoryProvider = Provider<ExportDataRepository>((ref) {
  return ExportDataRepository(ref.watch(appDatabaseProvider));
});

final excelExportServiceProvider = Provider<ExcelExportService>((ref) {
  return ExcelExportService();
});

final pdfExportServiceProvider = Provider<PdfExportService>((ref) {
  return PdfExportService();
});

final integralReportExportServiceProvider =
    Provider<IntegralReportExportService>((ref) {
      return IntegralReportExportService();
    });

final localBackupServiceProvider = Provider<LocalBackupService>((ref) {
  return LocalBackupService();
});

final fileShareServiceProvider = Provider<FileShareService>((ref) {
  return const FileShareService();
});

final backupFilePickerServiceProvider = Provider<BackupFilePickerService>((ref) {
  return const BackupFilePickerService();
});
