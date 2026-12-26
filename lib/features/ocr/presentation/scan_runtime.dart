import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/database_provider.dart';
import '../data/http_invoice_scanner_service.dart';
import '../data/ocr_settings_store.dart';
import '../data/scan_image_processor.dart';
import '../data/scan_queue_processor.dart';
import '../data/scan_queue_repository.dart';

final scanQueueProvider = Provider<ScanQueueRepository>(
  (ref) => ScanQueueRepository(ref.watch(appDatabaseProvider)),
);

/// Reads and normalizes a local photo file for OCR queueing. Injectable so
/// widget tests can avoid async `dart:io` / `Isolate.run` inside fake-async.
final scanPhotoFileProcessorProvider =
    Provider<Future<ProcessedScanImage> Function(String filePath)>((ref) {
      return (filePath) async {
        final bytes = await File(filePath).readAsBytes();
        return const ScanImageProcessor().process(bytes);
      };
    });

final ocrSettingsStoreProvider = Provider<OcrSettingsStore>(
  (ref) => OcrSettingsStore(
    supportDirectoryProvider: ref.watch(ocrSettingsSupportDirProvider),
  ),
);

/// Injectable connection tester for `_OcrConnectionDialog` so tests can verify
/// success and error UX without making external network requests.
final ocrTestConnectionProvider =
    Provider<Future<OcrHealthStatus> Function(Uri origin, String token)>((ref) {
      return (origin, token) async {
        final scanner = HttpInvoiceScannerService(
          baseUri: origin,
          sessionToken: () async => token,
        );
        try {
          return await scanner.checkHealth();
        } finally {
          scanner.close();
        }
      };
    });

/// Validates a clean HTTPS origin with no path, query, fragment, or userinfo.
Uri? parseOcrOriginUri(String raw) {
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

/// Optional override over `AGROHOY_OCR_ORIGIN`, hydrated best-effort from
/// `<supportDir>/ocr_config.json` (outside SQLite/sync/backups).
final scanOriginOverrideProvider = NotifierProvider<ScanOriginOverride, Uri?>(
  ScanOriginOverride.new,
);

final class ScanOriginOverride extends Notifier<Uri?> {
  bool _hasUserOverride = false;

  @override
  Uri? build() {
    _hydrate();
    return null;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(ocrSettingsStoreProvider).load();
      if (_hasUserOverride || !ref.mounted || saved.origin == null) return;
      state = saved.origin;
    } catch (_) {
      // Silent fallback to environment origin when storage is unavailable.
    }
  }

  void setOrigin(Uri? uri) {
    _hasUserOverride = true;
    state = uri;
  }

  void clear() {
    _hasUserOverride = true;
    state = null;
  }
}

/// Public deployed origin only. Never place an operator token in dart-defines.
final scanOriginProvider = Provider<Uri?>((ref) {
  final override = ref.watch(scanOriginOverrideProvider);
  if (override != null) return override;
  return parseOcrOriginUri(const String.fromEnvironment('AGROHOY_OCR_ORIGIN'));
});

/// Opt-in preference controlling whether the operator token is persisted in
/// local private storage (`ocr_config.json`).
final ocrRememberTokenProvider = NotifierProvider<OcrRememberToken, bool>(
  OcrRememberToken.new,
);

final class OcrRememberToken extends Notifier<bool> {
  bool _hasUserOverride = false;

  @override
  bool build() {
    _hydrate();
    return false;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(ocrSettingsStoreProvider).load();
      if (_hasUserOverride || !ref.mounted) return;
      state = saved.rememberToken;
    } catch (_) {
      // Default to in-memory session only.
    }
  }

  void setRemember(bool remember) {
    _hasUserOverride = true;
    state = remember;
  }
}

/// Runtime operator session token. Only loaded from local private storage if
/// the user explicitly enabled `Recordar token en este teléfono`.
final scanSessionProvider = NotifierProvider<ScanSession, String?>(
  ScanSession.new,
);

final class ScanSession extends Notifier<String?> {
  bool _hasUserOverride = false;

  @override
  String? build() {
    _hydrate();
    return null;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(ocrSettingsStoreProvider).load();
      if (_hasUserOverride || !ref.mounted) return;
      if (saved.rememberToken && saved.token != null) {
        state = saved.token;
      }
    } catch (_) {
      // Default to disconnected session.
    }
  }

  void start(String token) {
    _hasUserOverride = true;
    state = token.trim().isEmpty ? null : token.trim();
  }

  void end() {
    _hasUserOverride = true;
    state = null;
  }
}

/// Updates in-memory OCR providers and persists connection preferences
/// best-effort to `<supportDir>/ocr_config.json`.
Future<void> persistOcrConnection(
  WidgetRef ref, {
  required Uri origin,
  required String token,
  required bool rememberToken,
}) async {
  ref.read(scanOriginOverrideProvider.notifier).setOrigin(origin);
  ref.read(ocrRememberTokenProvider.notifier).setRemember(rememberToken);
  ref.read(scanSessionProvider.notifier).start(token);
  try {
    await ref
        .read(ocrSettingsStoreProvider)
        .save(origin: origin, token: token, rememberToken: rememberToken);
  } catch (_) {
    // Keep active session in memory even if private disk write fails.
  }
}

/// Ends the active OCR session and clears any persisted local token.
Future<void> clearOcrConnection(WidgetRef ref) async {
  ref.read(ocrRememberTokenProvider.notifier).setRemember(false);
  ref.read(scanSessionProvider.notifier).end();
  try {
    await ref.read(ocrSettingsStoreProvider).clearToken();
  } catch (_) {
    // Best-effort cleanup.
  }
}

final scanRuntimeProvider = Provider<ScanQueueProcessor?>((ref) {
  final origin = ref.watch(scanOriginProvider);
  final token = ref.watch(scanSessionProvider);
  if (origin == null || token == null) return null;
  var active = true;
  bool inForeground() {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  final scanner = HttpInvoiceScannerService(
    baseUri: origin,
    sessionToken: () async => active ? token : null,
  );
  final worker = ScanQueueProcessor(
    ref.watch(scanQueueProvider),
    canRun: () => active && inForeground(),
    extract: (kind, pages) => scanner.extract(kind: kind, pages: pages),
    onUnauthorized: () {
      if (active) ref.read(scanSessionProvider.notifier).end();
    },
  );
  Future<void> poll() async {
    try {
      await worker.drain();
    } catch (_) {
      // The next foreground tick can recover a leased job. Do not log documents.
    }
  }

  final lifecycle = AppLifecycleListener(onResume: () => unawaited(poll()));
  final timer = Timer.periodic(
    const Duration(seconds: 15),
    (_) => unawaited(poll()),
  );
  unawaited(poll());
  ref.onDispose(() {
    active = false;
    lifecycle.dispose();
    timer.cancel();
    scanner.close();
  });
  return worker;
});
