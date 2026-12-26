import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// Injectable directory provider for [OcrSettingsStore] so tests do not
/// require platform channels.
final ocrSettingsSupportDirProvider = Provider<Future<Directory> Function()>((
  ref,
) {
  return getApplicationSupportDirectory;
});

/// Snapshot of the locally stored OCR gateway connection preferences.
final class OcrSavedSettings {
  const OcrSavedSettings({
    this.origin,
    this.token,
    this.rememberToken = false,
  });

  final Uri? origin;
  final String? token;
  final bool rememberToken;
}

/// Persists OCR gateway settings in `<supportDir>/ocr_config.json`, outside
/// SQLite, cloud sync, and local `.zip` backups. The operator token is only
/// written to disk when the user explicitly enables [rememberToken].
final class OcrSettingsStore {
  OcrSettingsStore({
    Future<Directory> Function()? supportDirectoryProvider,
  }) : _supportDirectoryProvider =
           supportDirectoryProvider ?? getApplicationSupportDirectory;

  static const String fileName = 'ocr_config.json';

  final Future<Directory> Function() _supportDirectoryProvider;

  Future<File> _resolveFile() async {
    final dir = await _supportDirectoryProvider();
    return File.fromUri(Uri.directory(dir.path).resolve(fileName));
  }

  /// Loads saved settings, returning empty defaults on missing or invalid data.
  Future<OcrSavedSettings> load() async {
    try {
      final file = await _resolveFile();
      if (!file.existsSync()) {
        return const OcrSavedSettings();
      }
      final raw = file.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?>) {
        return const OcrSavedSettings();
      }
      final rawOrigin = decoded['origin'];
      final origin = rawOrigin is String ? _parseHttpsOrigin(rawOrigin) : null;
      final rememberToken = decoded['rememberToken'] == true;
      final rawToken = decoded['token'];
      final token = rememberToken && rawToken is String && rawToken.trim().isNotEmpty
          ? rawToken.trim()
          : null;
      return OcrSavedSettings(
        origin: origin,
        token: token,
        rememberToken: rememberToken && token != null,
      );
    } catch (_) {
      return const OcrSavedSettings();
    }
  }

  /// Saves [origin] and, only when [rememberToken] is `true` and [token] is
  /// non-empty, persists the operator bearer token locally. When
  /// [rememberToken] is `false`, any previously persisted token is removed.
  Future<void> save({
    required Uri origin,
    required String? token,
    required bool rememberToken,
  }) async {
    final cleanToken = token?.trim();
    final shouldPersistToken =
        rememberToken && cleanToken != null && cleanToken.isNotEmpty;
    final payload = <String, Object?>{
      'origin': origin.toString(),
      'rememberToken': shouldPersistToken,
      if (shouldPersistToken) 'token': cleanToken,
    };
    final file = await _resolveFile();
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsStringSync(jsonEncode(payload), flush: true);
  }

  /// Removes any saved token while preserving the saved HTTPS origin, if any.
  Future<void> clearToken() async {
    try {
      final current = await load();
      final file = await _resolveFile();
      if (current.origin == null) {
        if (file.existsSync()) {
          file.deleteSync();
        }
        return;
      }
      final payload = <String, Object?>{
        'origin': current.origin.toString(),
        'rememberToken': false,
      };
      if (!file.parent.existsSync()) {
        file.parent.createSync(recursive: true);
      }
      file.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // Best-effort local cleanup only.
    }
  }

  static Uri? _parseHttpsOrigin(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return uri;
  }
}
