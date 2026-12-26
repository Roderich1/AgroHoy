import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../domain/cloud_sync_gateway.dart';

/// HTTPS transport for the scoped revision RPC and private receipt bucket.
/// The caller provides an account-bound token reader and owns injected clients.
/// Do not connect this port to the timestamp-based, workspace-global engine.
final class SupabaseCloudSyncGateway implements CloudSyncGateway {
  factory SupabaseCloudSyncGateway({
    required CloudSyncScope scope,
    required Uri baseUri,
    required String publishableKey,
    required Future<String?> Function() accessToken,
    http.Client? client,
    Duration timeout = const Duration(seconds: 15),
  }) {
    if (baseUri.scheme != 'https' ||
        !baseUri.hasAuthority ||
        baseUri.host.isEmpty ||
        baseUri.authority.contains('@') ||
        !(baseUri.path.isEmpty || baseUri.path == '/') ||
        baseUri.hasQuery ||
        baseUri.hasFragment ||
        !_uuid.hasMatch(scope.organizationId) ||
        !_uuid.hasMatch(scope.campaignId) ||
        publishableKey.length > 256 ||
        !_publishable.hasMatch(publishableKey) ||
        timeout <= Duration.zero) {
      _fail(CloudSyncFailure.invalidRequest);
    }
    return SupabaseCloudSyncGateway._(
      scope,
      baseUri,
      publishableKey,
      accessToken,
      client ?? http.Client(),
      client == null,
      timeout,
    );
  }

  SupabaseCloudSyncGateway._(
    this.scope,
    this._origin,
    this._publishableKey,
    this._accessToken,
    this._client,
    this._ownsClient,
    this._timeout,
  );

  @override
  final CloudSyncScope scope;
  final Uri _origin;
  final String _publishableKey;
  final Future<String?> Function() _accessToken;
  final http.Client _client;
  final bool _ownsClient;
  final Duration _timeout;
  bool _closed = false;

  static const _scopeOrg = 'p_org';
  static const _scopeCampaign = 'p_campaign';
  static const _bucket = 'agrohoy-sync-receipts';
  static const _maximumPage = 100;
  static const _payloadBytes = 16 * 1024;
  static const _jsonResponseBytes = 2 * 1024 * 1024;
  static const _objectReplyBytes = 4096;
  static const _maximumScalar = 9007199254740991;

  static const maximumReceiptBytes = 6 * 1024 * 1024;
  static const receiptContentTypes = {'image/jpeg', 'image/png'};

  static final _maxRevision = BigInt.parse('9223372036854775807');
  static final _decimal = RegExp(r'^(0|[1-9][0-9]{0,18})$');
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _sha256 = RegExp(r'^[0-9a-f]{64}$');
  static final _publishable = RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$');
  static final _jwt = RegExp(
    r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
  );
  static final _columnKey = RegExp(r'^[a-z][a-z0-9_]{0,62}$');

  static const _ledgerTable = 'movimientos_kardex';
  static const _receiptTables = {
    'notas_compra',
    'liquidaciones_venta',
    'apuntes_campo',
  };
  static const _tables = {
    'campanas',
    'productores',
    'campana_lotes',
    'campana_etapas',
    'proveedores',
    'productos',
    'producto_alias',
    ..._receiptTables,
    'nota_compra_items',
    'lotes_stock',
    'aplicaciones',
    'aplicacion_items',
    'aplicacion_item_consumos',
    'siembra_tratamientos',
    'siembra_tratamiento_items',
    _ledgerTable,
    'conteos_fisicos',
    'tercero_abonos',
    'entrega_grano_items',
    'costos_operativos',
    'costos_operativos_repartos',
    'caja_movimientos',
    'caja_verificaciones',
    'compensaciones_socios',
    'arrastres_saldos_socios',
  };
  static const _localColumns = {
    'id',
    'sync_status',
    'updated_at',
    'foto_url',
    'foto_boleta_url',
    'local_path',
  };

  /// No injected client is closed here: its owner may use it elsewhere.
  void close() {
    if (!_closed && _ownsClient) _client.close();
    _closed = true;
  }

  @override
  Future<CloudSyncPage> pull({
    required BigInt after,
    int limit = _maximumPage,
  }) async {
    if (after < BigInt.zero ||
        after > _maxRevision ||
        limit < 1 ||
        limit > _maximumPage) {
      _fail(CloudSyncFailure.invalidRequest);
    }
    final page = await _rpc('agrohoy_sync_pull', {
      'p_after': after.toString(),
      'p_limit': limit,
    });

    final rawChanges = page['changes'];
    final hasMore = page['has_more'];
    if (rawChanges is! List<Object?> ||
        rawChanges.length > limit ||
        hasMore is! bool) {
      _fail(CloudSyncFailure.protocol);
    }
    var last = after;
    final changes = <CloudSyncChange>[];
    for (final raw in rawChanges) {
      final change = _change(raw);
      if (change.revision <= last) _fail(CloudSyncFailure.protocol);
      last = change.revision;
      changes.add(change);
    }
    final cursor = _revision(page['cursor']);
    if (cursor != last || (hasMore && changes.length != limit)) {
      _fail(CloudSyncFailure.protocol);
    }
    return CloudSyncPage(changes: changes, cursor: cursor, hasMore: hasMore);
  }

  @override
  Future<CloudSyncPushResult> push(CloudSyncMutation mutation) async {
    const invalid = CloudSyncFailure.invalidRequest;
    final base = mutation.baseRevision;
    if (!_uuid.hasMatch(mutation.mutationId) ||
        (base != null && (base <= BigInt.zero || base > _maxRevision)) ||
        (mutation.table == _ledgerTable && base != null)) {
      _fail(invalid);
    }
    _validateRecord(mutation.table, mutation.id, mutation.deleted, invalid);
    final payload = _payload(
      mutation.table,
      mutation.deleted,
      mutation.payload,
      invalid,
    );
    final result = await _rpc('agrohoy_sync_push', {
      'p_mutation_id': mutation.mutationId,
      'p_table': mutation.table,
      'p_record_id': mutation.id,
      'p_base_revision': base?.toString(),
      'p_deleted': mutation.deleted,
      'p_payload': payload,
    });

    final status = switch (result['status']) {
      'applied' => CloudSyncPushStatus.applied,
      'conflict' => CloudSyncPushStatus.conflict,
      _ => _fail(CloudSyncFailure.protocol),
    };
    if (!result.containsKey('change')) _fail(CloudSyncFailure.protocol);
    final raw = result['change'];
    final change = raw == null ? null : _change(raw);
    if ((change != null &&
            (change.table != mutation.table || change.id != mutation.id)) ||
        (status == CloudSyncPushStatus.applied &&
            (change == null ||
                change.deleted != mutation.deleted ||
                (base != null && change.revision <= base)))) {
      _fail(CloudSyncFailure.protocol);
    }
    return CloudSyncPushResult(status: status, change: change);
  }

  @override
  Future<String> uploadReceipt(
    Uint8List bytes, {
    required String contentType,
  }) async {
    if (bytes.length > maximumReceiptBytes) _fail(CloudSyncFailure.tooLarge);
    if (bytes.isEmpty || !receiptContentTypes.contains(contentType)) {
      _fail(CloudSyncFailure.invalidRequest);
    }
    final body = Uint8List.fromList(bytes);
    final key =
        '${scope.organizationId}/${scope.campaignId}/${sha256.convert(body)}';
    final response = await _send(
      'POST',
      ['storage', 'v1', 'object', _bucket, ...key.split('/')],
      body: body,
      headers: {'content-type': contentType, 'x-upsert': 'false'},
      byteLimit: _objectReplyBytes,
      acceptDuplicate: true,
    );
    if (response.status == 400 || response.status == 409) {
      if (response.status == 400 && !_isDuplicateResponse(response.bytes)) {
        _fail(CloudSyncFailure.rejected);
      }
      await downloadReceipt(key);
    }
    return key;
  }

  @override
  Future<Uint8List> downloadReceipt(String key) async {
    _validateReceiptKey(key, CloudSyncFailure.invalidRequest);
    final response = await _send('GET', [
      'storage',
      'v1',
      'object',
      'authenticated',
      _bucket,
      ...key.split('/'),
    ], byteLimit: maximumReceiptBytes);
    if (response.bytes.isEmpty ||
        sha256.convert(response.bytes).toString() != key.split('/').last) {
      _fail(CloudSyncFailure.integrity);
    }
    return response.bytes;
  }

  bool _isDuplicateResponse(Uint8List body) {
    try {
      final decoded = _jsonObject(body);
      return decoded['statusCode'] == '409' || decoded['statusCode'] == 409;
    } on CloudSyncException {
      return false;
    }
  }

  Future<Map<String, Object?>> _rpc(
    String function,
    Map<String, Object?> args,
  ) async {
    final body = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          _scopeOrg: scope.organizationId,
          _scopeCampaign: scope.campaignId,
          ...args,
        }),
      ),
    );
    final reply = await _send(
      'POST',
      ['rest', 'v1', 'rpc', function],
      body: body,
      headers: const {
        'accept': 'application/json',
        'content-type': 'application/json',
      },
      byteLimit: _jsonResponseBytes,
    );
    return _jsonObject(reply.bytes);
  }

  Map<String, Object?> _jsonObject(Uint8List bytes) {
    try {
      final Object? decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is Map<String, Object?>) return decoded;
    } on FormatException {
      // Provider error text and invalid data must not cross the boundary.
    }
    _fail(CloudSyncFailure.protocol);
  }

  CloudSyncChange _change(Object? raw) {
    const protocol = CloudSyncFailure.protocol;
    if (raw is! Map<String, Object?> || !raw.containsKey('payload')) {
      _fail(protocol);
    }
    final table = raw['table'];
    final id = raw['id'];
    final deleted = raw['deleted'];
    if (table is! String || id is! String || deleted is! bool) _fail(protocol);
    _validateRecord(table, id, deleted, protocol);
    final revision = _revision(raw['revision']);
    if (revision == BigInt.zero) _fail(protocol);
    return CloudSyncChange(
      table: table,
      id: id,
      revision: revision,
      deleted: deleted,
      payload: _payload(table, deleted, raw['payload'], protocol),
    );
  }

  void _validateRecord(
    String table,
    String id,
    bool deleted,
    CloudSyncFailure failure,
  ) {
    if (!_tables.contains(table) ||
        !_uuid.hasMatch(id) ||
        (table == 'campanas' && id != scope.campaignId) ||
        (table == _ledgerTable && deleted)) {
      _fail(failure);
    }
  }

  Map<String, Object?>? _payload(
    String table,
    bool deleted,
    Object? raw,
    CloudSyncFailure failure,
  ) {
    if (deleted) {
      if (raw != null) _fail(failure);
      return null;
    }
    if (raw is! Map<String, Object?> || raw.length > 64) _fail(failure);

    final result = <String, Object?>{};
    var encodedLength = 2;
    for (final MapEntry(:key, :value) in raw.entries) {
      if (!_columnKey.hasMatch(key) || _localColumns.contains(key)) {
        _fail(failure);
      }
      switch (value) {
        case null:
          break;
        case String():
          if (value.length > 4096 || value.contains('\u0000')) _fail(failure);
          final utf8Bytes = utf8.encode(value);
          if (utf8Bytes.length > 4096 || utf8.decode(utf8Bytes) != value) {
            _fail(failure);
          }
        case int():
          if (value < -_maximumScalar || value > _maximumScalar) _fail(failure);
        default:
          _fail(failure);
      }
      if (key == 'campana_id' && value != null && value != scope.campaignId) {
        _fail(failure);
      }
      if (key == 'photo_key') {
        if (!_receiptTables.contains(table) || value is! String) _fail(failure);
        _validateReceiptKey(value, failure);
      }

      // Match PostgreSQL jsonb text spacing between the same scalar fields.
      encodedLength += key.length + 4 + utf8.encode(jsonEncode(value)).length;
      if (result.isNotEmpty) encodedLength += 2;
      if (encodedLength > _payloadBytes) _fail(failure);
      result[key] = value;
    }
    return result;
  }

  void _validateReceiptKey(String key, CloudSyncFailure failure) {
    if (key.length != 138) _fail(failure);
    final parts = key.split('/');
    if (parts.length != 3 ||
        parts[0] != scope.organizationId ||
        parts[1] != scope.campaignId ||
        !_sha256.hasMatch(parts[2])) {
      _fail(failure);
    }
  }

  BigInt _revision(Object? raw) {
    if (raw is! String || !_decimal.hasMatch(raw)) {
      _fail(CloudSyncFailure.protocol);
    }
    final value = BigInt.parse(raw);
    if (value > _maxRevision) _fail(CloudSyncFailure.protocol);
    return value;
  }

  Future<String> _userToken() async {
    try {
      final token = await _accessToken().timeout(_timeout);
      if (token != null && token.length <= 8192 && _jwt.hasMatch(token)) {
        // This is a local guard against accidental privileged/anon key use,
        // not token verification. The server verifies and authorizes the JWT.
        final data = token.split('.')[1];
        final Object? claims = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(data))),
        );
        if (claims is Map<String, Object?> &&
            claims['role'] == 'authenticated') {
          return token;
        }
      }
    } on TimeoutException {
      _fail(CloudSyncFailure.timeout);
    } catch (_) {
      // Never expose an auth provider exception or echo the original token.
    }
    _fail(CloudSyncFailure.unauthenticated);
  }

  Future<({int status, Uint8List bytes})> _send(
    String method,
    List<String> path, {
    Uint8List? body,
    Map<String, String> headers = const {},
    required int byteLimit,
    bool acceptDuplicate = false,
  }) async {
    if (_closed) _fail(CloudSyncFailure.unavailable);
    final token = await _userToken();
    if (_closed) _fail(CloudSyncFailure.unavailable);

    final abort = Completer<void>();
    var expired = false;
    StreamIterator<List<int>>? iterator;
    final request = http.AbortableRequest(
      method,
      _origin.replace(pathSegments: path),
      abortTrigger: abort.future,
    )..followRedirects = false;
    request.headers.addAll({
      'apikey': _publishableKey,
      'authorization': 'Bearer $token',
      ...headers,
    });
    if (body != null) request.bodyBytes = body;

    Future<({int status, Uint8List bytes})> receive() async {
      final response = await _client.send(request);
      final reader = StreamIterator<List<int>>(response.stream);
      iterator = reader;
      if (expired) {
        _cancel(reader);
        _fail(CloudSyncFailure.timeout);
      }
      final status = response.statusCode;
      if (response.isRedirect || (status >= 300 && status < 400)) {
        _fail(CloudSyncFailure.rejected);
      }
      if (status == 401) _fail(CloudSyncFailure.unauthenticated);
      if (status == 403) _fail(CloudSyncFailure.forbidden);
      if (status == 429 || status >= 500) _fail(CloudSyncFailure.unavailable);
      if (status != 200 &&
          status != 201 &&
          !(acceptDuplicate && (status == 400 || status == 409))) {
        _fail(CloudSyncFailure.rejected);
      }
      if ((response.contentLength ?? 0) > byteLimit) {
        _fail(CloudSyncFailure.tooLarge);
      }
      final bytes = BytesBuilder(copy: false);
      while (await reader.moveNext()) {
        final chunk = reader.current;
        if (chunk.length > byteLimit - bytes.length) {
          _fail(CloudSyncFailure.tooLarge);
        }
        bytes.add(chunk);
      }
      return (status: status, bytes: bytes.takeBytes());
    }

    try {
      return await receive().timeout(
        _timeout,
        onTimeout: () {
          expired = true;
          abort.complete();
          _fail(CloudSyncFailure.timeout);
        },
      );
    } on CloudSyncException {
      rethrow;
    } catch (_) {
      _fail(CloudSyncFailure.unavailable);
    } finally {
      if (iterator case final reader?) _cancel(reader);
      if (!abort.isCompleted) abort.complete();
    }
  }

  static void _cancel(StreamIterator<List<int>> reader) {
    unawaited(reader.cancel().catchError((Object _) {}));
  }

  static Never _fail(CloudSyncFailure failure) =>
      throw CloudSyncException(failure);
}
