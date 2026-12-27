import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/database/app_database.dart';
import '../../../core/database/database_provider.dart';
import '../../../core/platform/field_platform_bridge.dart';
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

/// Hostnames for which the user has explicitly authorized sending OCR pages,
/// persisted locally in `<supportDir>/ocr_config.json`.
final ocrConsentedHostsProvider =
    NotifierProvider<OcrConsentedHosts, Set<String>>(OcrConsentedHosts.new);

final class OcrConsentedHosts extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    _hydrate();
    return const <String>{};
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(ocrSettingsStoreProvider).load();
      if (!ref.mounted || saved.consentedHosts.isEmpty) return;
      state = Set<String>.unmodifiable({...state, ...saved.consentedHosts});
    } catch (_) {
      // Keep current in-memory set when storage is unavailable.
    }
  }

  void addHost(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty || state.contains(normalized)) return;
    state = Set<String>.unmodifiable({...state, normalized});
  }
}

/// Remembers upload authorization for [host] in memory and best-effort on disk.
Future<void> rememberOcrHostConsent(WidgetRef ref, String host) async {
  ref.read(ocrConsentedHostsProvider.notifier).addHost(host);
  try {
    await ref.read(ocrSettingsStoreProvider).markHostConsented(host);
  } catch (_) {
    // Keep session authorization active even if private disk write fails.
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

/// Builds bounded campaign vocabulary hints from local SQLite tables to send
/// alongside OCR extraction requests.
Future<ScanExtractionHints?> buildCampaignOcrHints(
  AppDatabase db, {
  required String campaignId,
  required String kind,
}) async {
  final products = <String>[];
  final suppliers = <String>[];
  final producers = <String>[];

  if (kind == 'purchase') {
    final recentRows = await db
        .customSelect(
          '''
          SELECT producto_id
          FROM movimientos_kardex
          WHERE campana_id = ?
          ORDER BY fecha_movimiento DESC, updated_at DESC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    final recentOrder = <String>[];
    final recentSeen = <String>{};
    for (final row in recentRows) {
      final id = row.read<String>('producto_id');
      if (recentSeen.add(id)) {
        recentOrder.add(id);
      }
    }

    final productRows = await db
        .customSelect(
          '''
          SELECT id, nombre_canonico
          FROM productos
          WHERE activo = 1
          ORDER BY nombre_canonico ASC
          ''',
        )
        .get();
    final aliasRows = await db
        .customSelect(
          '''
          SELECT pa.producto_id, pa.alias
          FROM producto_alias pa
          INNER JOIN productos p ON p.id = pa.producto_id
          WHERE p.activo = 1
          ORDER BY pa.alias ASC
          ''',
        )
        .get();

    final canonicalById = <String, String>{};
    final orderedIds = <String>[];
    for (final row in productRows) {
      final id = row.read<String>('id');
      canonicalById[id] = row.read<String>('nombre_canonico');
      orderedIds.add(id);
    }

    final aliasesById = <String, List<String>>{};
    for (final row in aliasRows) {
      final id = row.read<String>('producto_id');
      aliasesById.putIfAbsent(id, () => <String>[]).add(row.read<String>('alias'));
    }

    final emitted = <String>{};
    void appendProduct(String id) {
      if (!emitted.add(id)) return;
      final canonical = canonicalById[id];
      if (canonical == null) return;
      products.add(canonical);
      final aliases = aliasesById[id];
      if (aliases != null) {
        products.addAll(aliases);
      }
    }

    for (final id in recentOrder) {
      appendProduct(id);
    }
    for (final id in orderedIds) {
      appendProduct(id);
    }

    final supplierRows = await db
        .customSelect(
          '''
          SELECT nombre
          FROM proveedores
          ORDER BY nombre ASC
          ''',
        )
        .get();
    for (final row in supplierRows) {
      suppliers.add(row.read<String>('nombre'));
    }
  } else if (kind == 'grain') {
    final plotRows = await db
        .customSelect(
          '''
          SELECT p.nombre AS producer_name, cl.nombre_lote AS plot_name
          FROM campana_lotes cl
          INNER JOIN productores p ON p.id = cl.productor_id
          WHERE cl.campana_id = ?
          ORDER BY p.nombre ASC, cl.nombre_lote ASC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    for (final row in plotRows) {
      final producerName = row.read<String>('producer_name').trim();
      final plotName = row.read<String>('plot_name').trim();
      if (producerName.isNotEmpty) {
        producers.add(producerName);
      }
      if (producerName.isNotEmpty &&
          plotName.isNotEmpty &&
          plotName.toLowerCase() != producerName.toLowerCase()) {
        producers.add('$producerName - $plotName');
      }
    }
  } else if (kind == 'quick_expense') {
    final supplierRows = await db
        .customSelect(
          '''
          SELECT nombre
          FROM proveedores
          ORDER BY nombre ASC
          ''',
        )
        .get();
    for (final row in supplierRows) {
      suppliers.add(row.read<String>('nombre'));
    }
    final producerRows = await db
        .customSelect(
          '''
          SELECT DISTINCT p.nombre AS producer_name
          FROM campana_lotes cl
          INNER JOIN productores p ON p.id = cl.productor_id
          WHERE cl.campana_id = ?
          ORDER BY p.nombre ASC
          ''',
          variables: [Variable.withString(campaignId)],
        )
        .get();
    for (final row in producerRows) {
      producers.add(row.read<String>('producer_name'));
    }
  }

  final hints = ScanExtractionHints(
    products: products,
    suppliers: suppliers,
    producers: producers,
  );
  return hints.isEmpty ? null : hints;
}

/// Optional injected HTTP client for OCR gateway calls (used in tests).
final scanHttpClientProvider = Provider<http.Client?>((ref) => null);

/// Launches the native ML Kit document scanner (injectable in tests).
final documentScannerProvider =
    Provider<Future<List<String>> Function({int maxPages})>((ref) {
      final bridge = ref.watch(fieldPlatformBridgeProvider);
      return ({int maxPages = ScanQueueRepository.maxPages}) =>
          bridge.scanDocument(maxPages: maxPages);
    });

/// In-memory set of OCR job IDs explicitly marked for high-precision mode.
final highPrecisionScanJobsProvider =
    NotifierProvider<HighPrecisionScanJobs, Set<String>>(
      HighPrecisionScanJobs.new,
    );

final class HighPrecisionScanJobs extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void mark(String jobId) {
    if (jobId.trim().isEmpty || state.contains(jobId)) return;
    state = Set<String>.unmodifiable({...state, jobId});
  }

  void clear(String jobId) {
    if (!state.contains(jobId)) return;
    final next = {...state}..remove(jobId);
    state = Set<String>.unmodifiable(next);
  }
}

final scanRuntimeProvider = Provider<ScanQueueProcessor?>((ref) {
  final origin = ref.watch(scanOriginProvider);
  final token = ref.watch(scanSessionProvider);
  if (origin == null || token == null) return null;
  final db = ref.watch(appDatabaseProvider);
  final bridge = ref.watch(fieldPlatformBridgeProvider);
  final injectedClient = ref.watch(scanHttpClientProvider);
  var active = true;
  bool inForeground() {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  final scanner = HttpInvoiceScannerService(
    baseUri: origin,
    client: injectedClient,
    sessionToken: () async => active ? token : null,
  );
  final worker = ScanQueueProcessor(
    ref.watch(scanQueueProvider),
    canRun: () => active && inForeground(),
    loadHints: (campaignId, kind) =>
        buildCampaignOcrHints(db, campaignId: campaignId, kind: kind),
    isHighPrecisionJob: (jobId) =>
        ref.read(highPrecisionScanJobsProvider).contains(jobId),
    extractWithOptions: (kind, pages, {hints, highPrecision = false}) =>
        scanner.extract(
          kind: kind,
          pages: pages,
          hints: hints,
          highPrecision: highPrecision,
        ),
    onJobFinished: (jobId) {
      if (active) {
        ref.read(highPrecisionScanJobsProvider.notifier).clear(jobId);
      }
    },
    onUnauthorized: () {
      if (active) ref.read(scanSessionProvider.notifier).end();
    },
    onJobCompleted: (campaignId, kind, extraction) {
      if (!active) return;
      final title = switch (kind) {
        'purchase' => 'Nota de compra lista para revisar',
        'grain' => 'Boleta de soya lista para revisar',
        'quick_expense' => 'Gasto rápido listo para revisar',
        _ => 'Comprobante listo para revisar',
      };
      final detailParts = <String>[
        for (final candidate in [
          extraction.header['supplier'],
          extraction.header['number'],
          extraction.header['industry'],
        ])
          if (candidate != null && candidate.trim().isNotEmpty) candidate.trim(),
      ];
      final body = detailParts.isEmpty
          ? 'Toca para revisar y confirmar el comprobante.'
          : '${detailParts.take(2).join(' · ')} — Toca para revisar.';
      unawaited(
        bridge.showLocalNotification(
          id: 2101,
          title: title,
          body: body,
          action: 'open_ocr_review',
        ),
      );
    },
  );
  Future<void> poll() async {
    try {
      await worker.drain();
    } catch (_) {
      // The next foreground tick can recover a leased job. Do not log documents.
    }
  }

  final networkSub = bridge.onNetworkAvailable.listen((_) {
    unawaited(() async {
      try {
        await ref.read(scanQueueProvider).releasePendingBackoff();
      } catch (_) {
        // Proceed to poll even if backoff reset fails.
      }
      if (active) await poll();
    }());
  });
  final lifecycle = AppLifecycleListener(onResume: () => unawaited(poll()));
  final timer = Timer.periodic(
    const Duration(seconds: 15),
    (_) => unawaited(poll()),
  );
  unawaited(poll());
  ref.onDispose(() {
    active = false;
    unawaited(networkSub.cancel());
    lifecycle.dispose();
    timer.cancel();
    scanner.close();
  });
  return worker;
});
