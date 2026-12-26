import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';

/// Persists compressed quick field note photos (`max 1600×1600`, JPEG q`78`)
/// inside `<supportDir>/field_note_photos/`.
class FieldNotePhotoStore {
  FieldNotePhotoStore({Future<Directory> Function()? supportDirectoryProvider})
    : _supportDirectoryProvider =
          supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const String bucketName = 'field_note_photos';
  static const int maxDimension = 1600;
  static const int jpegQuality = 78;

  final Future<Directory> Function() _supportDirectoryProvider;

  Future<String> saveCompressed(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw StateError('No se encontró la foto seleccionada.');
    }
    final rawBytes = await source.readAsBytes();
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      throw StateError('No se pudo leer el formato de la imagen.');
    }
    final oriented = img.bakeOrientation(decoded);
    final img.Image resized;
    if (oriented.width > maxDimension || oriented.height > maxDimension) {
      resized = oriented.width >= oriented.height
          ? img.copyResize(oriented, width: maxDimension)
          : img.copyResize(oriented, height: maxDimension);
    } else {
      resized = oriented;
    }
    final encoded = img.encodeJpg(resized, quality: jpegQuality);
    final supportDir = await _supportDirectoryProvider();
    final bucketDir = Directory.fromUri(
      Uri.directory(supportDir.path).resolve('$bucketName/'),
    );
    await bucketDir.create(recursive: true);
    final target = File.fromUri(
      bucketDir.uri.resolve('${AppDatabase.newId()}.jpg'),
    );
    await target.writeAsBytes(encoded, flush: true);
    return target.path;
  }
}
