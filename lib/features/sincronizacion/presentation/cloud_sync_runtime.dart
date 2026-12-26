import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/database/database_provider.dart';
import '../data/scoped_cloud_sync_service.dart';
import '../data/supabase_cloud_sync_gateway.dart';
import '../domain/cloud_sync_gateway.dart';
import '../domain/sync_models.dart';

/// Optional compile-time defaults. Tokens are NEVER embedded or persisted.
const String kDefaultSupabaseOrigin = String.fromEnvironment(
  'AGROHOY_SUPABASE_ORIGIN',
);
const String kDefaultSupabasePublishableKey = String.fromEnvironment(
  'AGROHOY_SUPABASE_PUBLISHABLE_KEY',
);

final RegExp _uuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final RegExp _publishablePattern = RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$');
final RegExp _jwtPattern = RegExp(
  r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
);

/// Validates in-memory cloud session inputs and returns a plain Spanish error
/// message when invalid, or `null` when valid.
String? validateCloudSyncSessionInput({
  required String origin,
  required String publishableKey,
  required String accessToken,
  required String organizationId,
}) {
  final trimmedOrigin = origin.trim();
  final uri = Uri.tryParse(trimmedOrigin);
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      !(uri.path.isEmpty || uri.path == '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    return 'El origen debe ser una URL HTTPS válida sin rutas ni parámetros.';
  }
  final trimmedKey = publishableKey.trim();
  if (!_publishablePattern.hasMatch(trimmedKey) || trimmedKey.length > 256) {
    return 'La clave pública debe comenzar con sb_publishable_.';
  }
  final trimmedOrg = organizationId.trim().toLowerCase();
  if (!_uuidPattern.hasMatch(trimmedOrg)) {
    return 'El ID de organización debe ser un UUID válido.';
  }
  final trimmedToken = accessToken.trim();
  if (trimmedToken.isEmpty ||
      trimmedToken.length > 8192 ||
      !_jwtPattern.hasMatch(trimmedToken)) {
    return 'El token JWT de sesión no tiene un formato válido.';
  }
  try {
    final claims = jsonDecode(
      utf8.decode(
        base64Url.decode(base64Url.normalize(trimmedToken.split('.')[1])),
      ),
    );
    if (claims is! Map<String, Object?> || claims['role'] != 'authenticated') {
      return 'El token JWT debe pertenecer a un usuario autenticado.';
    }
  } catch (_) {
    return 'No se pudo leer el contenido del token JWT.';
  }
  return null;
}

/// Extracts the `sub` claim from a validated JWT to identify the local
/// binding owner without storing the raw token in SQLite.
String extractAccountIdFromJwt(String token) {
  try {
    final claims = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(token.split('.')[1]))),
    );
    if (claims is Map<String, Object?>) {
      final sub = claims['sub'];
      if (sub is String && sub.trim().isNotEmpty) {
        return sub.trim();
      }
    }
  } catch (_) {
    // Fall back to empty sentinel below.
  }
  return 'authenticated-user';
}

/// Strictly in-memory cloud session configuration. Never written to disk,
/// SQLite, logs, or APK assets.
@immutable
final class CloudSyncSessionConfig {
  const CloudSyncSessionConfig({
    required this.origin,
    required this.publishableKey,
    required this.accessToken,
    required this.accountId,
    required this.organizationId,
    this.boundCampaignId,
    this.roleLabel = 'operador',
  });

  final Uri origin;
  final String publishableKey;
  final String accessToken;
  final String accountId;
  final String organizationId;
  final String? boundCampaignId;
  final String roleLabel;

  CloudSyncScope? get scope {
    final campaignId = boundCampaignId;
    if (campaignId == null || campaignId.isEmpty) return null;
    return CloudSyncScope(
      organizationId: organizationId,
      campaignId: campaignId,
    );
  }

  CloudSyncSessionConfig copyWith({
    String? boundCampaignId,
    bool clearBoundCampaign = false,
  }) {
    return CloudSyncSessionConfig(
      origin: origin,
      publishableKey: publishableKey,
      accessToken: accessToken,
      accountId: accountId,
      organizationId: organizationId,
      boundCampaignId: clearBoundCampaign
          ? null
          : (boundCampaignId ?? this.boundCampaignId),
      roleLabel: roleLabel,
    );
  }
}

@immutable
final class CloudSyncRuntimeState {
  const CloudSyncRuntimeState({
    this.session,
    this.isSyncing = false,
    this.isOnline = false,
    this.lastReport,
    this.lastError,
  });

  final CloudSyncSessionConfig? session;
  final bool isSyncing;
  final bool isOnline;
  final SyncReport? lastReport;
  final String? lastError;

  bool get isConfigured => session != null;
  bool get hasBoundCampaign => session?.scope != null;

  CloudSyncRuntimeState copyWith({
    CloudSyncSessionConfig? session,
    bool clearSession = false,
    bool? isSyncing,
    bool? isOnline,
    SyncReport? lastReport,
    bool clearReport = false,
    String? lastError,
    bool clearError = false,
  }) {
    return CloudSyncRuntimeState(
      session: clearSession ? null : (session ?? this.session),
      isSyncing: isSyncing ?? this.isSyncing,
      isOnline: isOnline ?? this.isOnline,
      lastReport: clearReport ? null : (lastReport ?? this.lastReport),
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

typedef CloudSyncGatewayFactory =
    CloudSyncGateway Function(
      CloudSyncSessionConfig session,
      CloudSyncScope scope,
    );

/// Injectable gateway factory so tests can supply [InMemoryCloudSyncRelay].
final cloudSyncGatewayFactoryProvider = Provider<CloudSyncGatewayFactory>((
  ref,
) {
  return (session, scope) => SupabaseCloudSyncGateway(
    scope: scope,
    baseUri: session.origin,
    publishableKey: session.publishableKey,
    accessToken: () async => session.accessToken,
  );
});

/// Injectable support directory provider for photo cache storage.
final cloudSyncSupportDirProvider =
    Provider<Future<Directory> Function()>((ref) {
      return getApplicationSupportDirectory;
    });

final syncScopeStoreProvider = Provider<SyncScopeStore>((ref) {
  return SyncScopeStore(ref.watch(appDatabaseProvider));
});

final syncScopeBindingsProvider = StreamProvider<List<SyncScopeBindingRecord>>((
  ref,
) {
  final accountId = ref.watch(
    cloudSyncRuntimeProvider.select((s) => s.session?.accountId),
  );
  return ref.watch(syncScopeStoreProvider).watchBindings(accountId: accountId);
});

final syncConflictLogProvider = StreamProvider<List<SyncConflictLogRecord>>((
  ref,
) {
  final scope = ref.watch(
    cloudSyncRuntimeProvider.select((s) => s.session?.scope),
  );
  return ref
      .watch(syncScopeStoreProvider)
      .watchConflicts(scope: scope, includeResolved: false);
});

final scopedPendingCountProvider = StreamProvider<int>((ref) {
  final scope = ref.watch(
    cloudSyncRuntimeProvider.select((s) => s.session?.scope),
  );
  if (scope == null) {
    return Stream<int>.value(0);
  }
  return ref.watch(syncScopeStoreProvider).watchPendingCountForScope(scope);
});

class CloudSyncRuntimeNotifier extends Notifier<CloudSyncRuntimeState> {
  @override
  CloudSyncRuntimeState build() => const CloudSyncRuntimeState();

  /// Stores a validated session strictly in memory. Never auto-binds any
  /// pre-existing offline campaign.
  void configureSession(CloudSyncSessionConfig session) {
    state = CloudSyncRuntimeState(session: session);
  }

  /// Explicitly binds [campaignId] to the active `(account, organization)`
  /// scope in `sync_scope_bindings`.
  Future<void> bindCampaign(String campaignId) async {
    final current = state.session;
    if (current == null) return;
    final trimmed = campaignId.trim();
    if (!_uuidPattern.hasMatch(trimmed)) {
      state = state.copyWith(
        lastError: 'El ID de campaña seleccionado no es un UUID válido.',
      );
      return;
    }
    final nextSession = current.copyWith(boundCampaignId: trimmed);
    final scope = nextSession.scope!;
    await ref
        .read(syncScopeStoreProvider)
        .bindScope(accountId: current.accountId, scope: scope);
    state = state.copyWith(session: nextSession, clearError: true);
  }

  /// Immediately wipes session credentials and token from memory.
  void signOut() {
    state = const CloudSyncRuntimeState();
  }

  Future<SyncReport> syncNow() async {
    return _run(readOnlyPull: false);
  }

  Future<SyncReport> pullNow() async {
    return _run(readOnlyPull: true);
  }

  Future<SyncReport> _run({required bool readOnlyPull}) async {
    final session = state.session;
    final scope = session?.scope;
    if (session == null || scope == null) {
      return const SyncReport(
        outcome: SyncOutcome.offline,
        errorMessage: 'Configura la sesión y vincula una campaña primero.',
      );
    }
    if (state.isSyncing) {
      return const SyncReport(outcome: SyncOutcome.alreadyRunning);
    }
    state = state.copyWith(isSyncing: true, clearError: true);
    final gateway = ref.read(cloudSyncGatewayFactoryProvider)(session, scope);
    try {
      final service = ScopedCloudSyncService(
        ref.read(appDatabaseProvider),
        gateway,
        accountId: session.accountId,
        supportDirectoryProvider: ref.read(cloudSyncSupportDirProvider),
      );
      final report = readOnlyPull ? await service.pull() : await service.sync();
      state = state.copyWith(
        isSyncing: false,
        isOnline: report.outcome != SyncOutcome.offline,
        lastReport: report,
        lastError: report.errorMessage,
        clearError: report.errorMessage == null,
      );
      return report;
    } catch (_) {
      const msg = 'No se pudo completar la sincronización.';
      const fallback = SyncReport(
        outcome: SyncOutcome.partialFailure,
        errorMessage: msg,
      );
      state = state.copyWith(
        isSyncing: false,
        lastReport: fallback,
        lastError: msg,
      );
      return fallback;
    } finally {
      if (gateway is SupabaseCloudSyncGateway) {
        gateway.close();
      }
    }
  }
}

final cloudSyncRuntimeProvider =
    NotifierProvider<CloudSyncRuntimeNotifier, CloudSyncRuntimeState>(
      CloudSyncRuntimeNotifier.new,
    );
