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
    this.consentedHosts = const <String>{},
  });

  final Uri? origin;
  final String? token;
  final bool rememberToken;
  final Set<String> consentedHosts;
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
      final rawHosts = decoded['consentedHosts'];
      final consentedHosts = <String>{};
      if (rawHosts is List) {
        for (final entry in rawHosts) {
          if (entry is String && entry.trim().isNotEmpty) {
            consentedHosts.add(entry.trim().toLowerCase());
          }
        }
      }
      return OcrSavedSettings(
        origin: origin,
        token: token,
        rememberToken: rememberToken && token != null,
        consentedHosts: Set<String>.unmodifiable(consentedHosts),
      );
    } catch (_) {
      return const OcrSavedSettings();
    }
  }

  /// Saves [origin] and, only when [rememberToken] is `true` and [token] is
  /// non-empty, persists the operator bearer token locally. When
  /// [rememberToken] is `false`, any previously persisted token is removed.
  /// Existing [consentedHosts] are preserved unless explicitly overridden.
  Future<void> save({
    required Uri origin,
    required String? token,
    required bool rememberToken,
    Set<String>? consentedHosts,
  }) async {
    final existing = consentedHosts == null ? await load() : null;
    final mergedHosts = _normalizeHosts(
      consentedHosts ?? existing!.consentedHosts,
    );
    final cleanToken = token?.trim();
    final shouldPersistToken =
        rememberToken && cleanToken != null && cleanToken.isNotEmpty;
    final payload = <String, Object?>{
      'origin': origin.toString(),
      'rememberToken': shouldPersistToken,
      if (shouldPersistToken) 'token': cleanToken,
      if (mergedHosts.isNotEmpty) 'consentedHosts': mergedHosts,
    };
    final file = await _resolveFile();
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }
    file.writeAsStringSync(jsonEncode(payload), flush: true);
  }

  /// Records that the operator explicitly authorized sending scan pages to
  /// [host] so future uploads to the same host skip repeating the checkbox.
  Future<void> markHostConsented(String host) async {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) {
      return;
    }
    try {
      final current = await load();
      final mergedHosts = _normalizeHosts({
        ...current.consentedHosts,
        normalized,
      });
      final payload = <String, Object?>{
        if (current.origin != null) 'origin': current.origin.toString(),
        'rememberToken': current.rememberToken && current.token != null,
        if (current.rememberToken && current.token != null)
          'token': current.token,
        'consentedHosts': mergedHosts,
      };
      final file = await _resolveFile();
      if (!file.parent.existsSync()) {
        file.parent.createSync(recursive: true);
      }
      file.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // Best-effort local persistence only.
    }
  }

  /// Removes any saved token while preserving the saved HTTPS origin and any
  /// consented hosts.
  Future<void> clearToken() async {
    try {
      final current = await load();
      final file = await _resolveFile();
      final hosts = _normalizeHosts(current.consentedHosts);
      if (current.origin == null && hosts.isEmpty) {
        if (file.existsSync()) {
          file.deleteSync();
        }
        return;
      }
      final payload = <String, Object?>{
        if (current.origin != null) 'origin': current.origin.toString(),
        'rememberToken': false,
        if (hosts.isNotEmpty) 'consentedHosts': hosts,
      };
      if (!file.parent.existsSync()) {
        file.parent.createSync(recursive: true);
      }
      file.writeAsStringSync(jsonEncode(payload), flush: true);
    } catch (_) {
      // Best-effort local cleanup only.
    }
  }

  static List<String> _normalizeHosts(Iterable<String> hosts) {
    final set = <String>{
      for (final h in hosts)
        if (h.trim().isNotEmpty) h.trim().toLowerCase(),
    };
    return set.toList()..sort();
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
