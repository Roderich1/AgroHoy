import 'package:file_picker/file_picker.dart';

import '../domain/export_models.dart';

/// Platform file-picker wrapper used to import external `.zip` backups
/// (e.g. from Downloads, Drive, or WhatsApp) in an injectable way.
class BackupFilePickerService {
  const BackupFilePickerService();

  /// Lets the user choose a `.zip` backup file, returning its local file path
  /// or `null` if the user cancels the picker.
  Future<String?> pickBackupZipPath() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: 'Seleccionar respaldo AgroHoy (.zip)',
      type: FileType.custom,
      allowedExtensions: const <String>['zip'],
    );
    if (picked == null) {
      return null;
    }
    final path = picked.path?.trim();
    if (path == null || path.isEmpty) {
      throw const BackupValidationException(
        'No se pudo acceder a la ruta local del archivo seleccionado.',
      );
    }
    return path;
  }
}
