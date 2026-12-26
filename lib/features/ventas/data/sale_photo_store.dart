import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Persists picked grain liquidation ticket photos into app-private support
/// storage (`sale_photos/`).
class SalePhotoStore {
  SalePhotoStore({
    ImagePicker? picker,
    Future<Directory> Function()? supportDirectoryProvider,
    String Function()? uuidGenerator,
  }) : _picker = picker ?? ImagePicker(),
       _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory,
       _uuidGenerator = uuidGenerator ?? _defaultUuid;

  static const String _subDirectoryName = 'sale_photos';
  static const Set<String> _allowedExtensions = <String>{
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.heic',
    '.heif',
  };
  static final RegExp _safeIdPattern = RegExp(r'^[a-zA-Z0-9_-]+$');

  final ImagePicker _picker;
  final Future<Directory> Function() _supportDirectoryProvider;
  final String Function() _uuidGenerator;

  static String _defaultUuid() => const Uuid().v4();

  static const double maxPhotoDimensionPx = 1600;
  static const int photoCompressionQuality = 78;

  /// Opens the platform image picker with bounded resolution and JPEG quality
  /// compression so weighbridge ticket photos stay lightweight offline.
  Future<XFile?> pickImage(ImageSource source) {
    return _picker.pickImage(
      source: source,
      maxWidth: maxPhotoDimensionPx,
      maxHeight: maxPhotoDimensionPx,
      imageQuality: photoCompressionQuality,
    );
  }

  Future<String> persistPickedImage(XFile pickedFile) async {
    final bytes = await pickedFile.readAsBytes();
    if (bytes.isEmpty) {
      throw StateError('La imagen seleccionada está vacía.');
    }

    final photosDir = await _resolvePhotosDirectory();
    await photosDir.create(recursive: true);

    final id = _uuidGenerator().trim();
    if (!_safeIdPattern.hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid UUID filename segment');
    }

    final extension = _extractSafeExtension(pickedFile);
    final targetFile = File.fromUri(photosDir.uri.resolve('$id$extension'));
    _assertWithinDirectory(targetFile, photosDir);

    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile.path;
  }

  /// Writes processed JPEG [bytes] (e.g. from an OCR scan page) into a new
  /// UUID `.jpg` file inside `sale_photos/` and returns the local path.
  Future<String> persistJpegBytes(Uint8List bytes) async {
    if (bytes.isEmpty) {
      throw StateError('La imagen seleccionada está vacía.');
    }

    final photosDir = await _resolvePhotosDirectory();
    await photosDir.create(recursive: true);

    final id = _uuidGenerator().trim();
    if (!_safeIdPattern.hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid UUID filename segment');
    }

    final targetFile = File.fromUri(photosDir.uri.resolve('$id.jpg'));
    _assertWithinDirectory(targetFile, photosDir);

    await targetFile.writeAsBytes(bytes, flush: true);
    return targetFile.path;
  }

  Future<void> deleteIfManaged(String? photoPath) async {
    final trimmed = photoPath?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return;
    }
    try {
      final photosDir = await _resolvePhotosDirectory();
      final candidate = File(trimmed);
      if (!_isWithinDirectory(candidate, photosDir)) {
        return;
      }
      if (await candidate.exists()) {
        await candidate.delete();
      }
    } catch (_) {
      // Best-effort cleanup; ignore file-system errors.
    }
  }

  Future<Directory> _resolvePhotosDirectory() async {
    final supportDir = await _supportDirectoryProvider();
    final baseUri = Uri.directory(supportDir.path);
    return Directory.fromUri(baseUri.resolve('$_subDirectoryName/'));
  }

  static String _extractSafeExtension(XFile file) {
    final rawName = file.name.trim().isNotEmpty
        ? file.name.trim()
        : file.path.trim();
    final slashSplit = rawName.split(RegExp(r'[/\\]'));
    final baseName = slashSplit.isEmpty ? '' : slashSplit.last;
    final dotIndex = baseName.lastIndexOf('.');
    if (dotIndex <= 0 || dotIndex == baseName.length - 1) {
      return '.jpg';
    }
    final candidate = baseName.substring(dotIndex).toLowerCase();
    return _allowedExtensions.contains(candidate) ? candidate : '.jpg';
  }

  static bool _isWithinDirectory(File file, Directory directory) {
    final fileSegments = file.absolute.uri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final dirSegments = Uri.directory(directory.absolute.path).pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (fileSegments.length <= dirSegments.length) {
      return false;
    }
    for (var i = 0; i < dirSegments.length; i++) {
      if (fileSegments[i] != dirSegments[i]) {
        return false;
      }
    }
    return true;
  }

  static void _assertWithinDirectory(File file, Directory directory) {
    if (!_isWithinDirectory(file, directory)) {
      throw StateError('Resolved photo path escapes application support dir.');
    }
  }
}
