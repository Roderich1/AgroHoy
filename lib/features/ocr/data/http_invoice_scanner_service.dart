import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../domain/scan_extraction.dart';

/// A safe error category for the durable queue; never contains response bodies,
/// endpoint details, images or credentials.
final class ScanTransportException implements Exception {
  const ScanTransportException(this.code, {this.retryable = false});

  final String code;
  final bool retryable;

  @override
  String toString() => 'ScanTransportException($code)';
}

/// Health check payload returned by `GET /v1/health` on the OCR gateway.
final class OcrHealthStatus {
  const OcrHealthStatus({required this.provider, required this.model});

  final String provider;
  final String model;
}

/// Sends photos only to the configured OCR gateway. The session credential is
/// obtained at request time; the upstream model's key never belongs here.
final class HttpInvoiceScannerService {
  HttpInvoiceScannerService({
    required Uri baseUri,
    required this._sessionToken,
    http.Client? client,
    this._timeout = const Duration(seconds: 55),
  }) : _endpoint = _extractUri(baseUri, allowFixtureLoopback: client != null),
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const maxPages = 10;
  static const maxPageBytes = 1024 * 1024;
  static const _maxResponseBytes = 512 * 1024;
  static const _maxHealthBytes = 16 * 1024;
  static const _healthTimeout = Duration(seconds: 15);
  static final _bearerPattern = RegExp(r'^[A-Za-z0-9._~+/-]+=*$');

  final Uri _endpoint;
  final Future<String?> Function() _sessionToken;
  final http.Client _client;
  final bool _ownsClient;
  final Duration _timeout;

  /// Probes the authenticated `GET /v1/health` endpoint on the OCR gateway.
  Future<OcrHealthStatus> checkHealth() {
    final abort = Completer<void>();
    return _checkHealth(abort).timeout(
      _healthTimeout,
      onTimeout: () {
        abort.complete();
        throw const ScanTransportException('timeout', retryable: true);
      },
    );
  }

  Future<OcrHealthStatus> _checkHealth(Completer<void> abort) async {
    final token = await _readValidToken(abort);
    final healthUri = _endpoint.replace(path: '/v1/health');
    final request =
        http.AbortableRequest('GET', healthUri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll({
            'authorization': 'Bearer $token',
            'accept': 'application/json',
          });
    try {
      final response = await _client.send(request);
      if (abort.isCompleted) {
        await _drop(response);
        throw const ScanTransportException('timeout', retryable: true);
      }
      if (response.statusCode != 200) {
        await _drop(response);
        throw _classifyStatus(response.statusCode);
      }
      final mime = response.headers['content-type']?.split(';').first.trim();
      if (mime?.toLowerCase() != 'application/json' ||
          (response.contentLength ?? 0) > _maxHealthBytes) {
        await _drop(response);
        throw const ScanTransportException('invalid_response');
      }
      final output = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (chunk.length > _maxHealthBytes - output.length) {
          throw const ScanTransportException('invalid_response');
        }
        output.add(chunk);
      }
      final decoded = jsonDecode(utf8.decode(output.takeBytes()));
      if (decoded is! Map<String, Object?> || decoded['ok'] != true) {
        throw const ScanTransportException('invalid_response');
      }
      final provider = decoded['provider'];
      final model = decoded['model'];
      if (provider is! String ||
          provider.trim().isEmpty ||
          model is! String ||
          model.trim().isEmpty) {
        throw const ScanTransportException('invalid_response');
      }
      return OcrHealthStatus(provider: provider.trim(), model: model.trim());
    } on http.RequestAbortedException {
      throw const ScanTransportException('timeout', retryable: true);
    } on http.ClientException {
      throw const ScanTransportException('network', retryable: true);
    } on FormatException {
      throw const ScanTransportException('invalid_response');
    }
  }

  Future<ScanExtraction> extract({
    required String kind,
    required List<Uint8List> pages,
  }) {
    if (!ScanExtraction.kinds.contains(kind) ||
        pages.isEmpty ||
        pages.length > maxPages ||
        pages.any((page) => !_validPage(page))) {
      throw const ScanTransportException('invalid_request');
    }

    final abort = Completer<void>();
    return _send(kind, pages, abort).timeout(
      _timeout,
      onTimeout: () {
        abort.complete();
        throw const ScanTransportException('timeout', retryable: true);
      },
    );
  }

  Future<String> _readValidToken(Completer<void> abort) async {
    final String? token;
    try {
      token = await _sessionToken();
    } on Exception {
      throw const ScanTransportException(
        'authentication_required',
        retryable: true,
      );
    }
    if (abort.isCompleted) {
      throw const ScanTransportException('timeout', retryable: true);
    }
    if (token == null ||
        token.length > 4096 ||
        !_bearerPattern.hasMatch(token)) {
      throw const ScanTransportException(
        'authentication_required',
        retryable: true,
      );
    }
    return token;
  }

  Future<ScanExtraction> _send(
    String kind,
    List<Uint8List> pages,
    Completer<void> abort,
  ) async {
    final token = await _readValidToken(abort);
    final request =
        http.AbortableRequest('POST', _endpoint, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll({
            'authorization': 'Bearer $token',
            'content-type': 'application/json; charset=utf-8',
            'accept': 'application/json',
          })
          ..body = jsonEncode({
            'kind': kind,
            'pages': [
              for (final page in pages) {'jpeg': base64Encode(page)},
            ],
          });
    try {
      final response = await _client.send(request);
      if (abort.isCompleted) {
        await _drop(response);
        throw const ScanTransportException('timeout', retryable: true);
      }
      if (response.statusCode != 200) {
        await _drop(response);
        throw _classifyStatus(response.statusCode);
      }
      final mime = response.headers['content-type']?.split(';').first.trim();
      if (mime?.toLowerCase() != 'application/json' ||
          (response.contentLength ?? 0) > _maxResponseBytes) {
        await _drop(response);
        throw const ScanTransportException('invalid_response');
      }
      final output = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (chunk.length > _maxResponseBytes - output.length) {
          throw const ScanTransportException('invalid_response');
        }
        output.add(chunk);
      }
      final decoded = jsonDecode(utf8.decode(output.takeBytes()));
      if (decoded is! Map<String, Object?>) {
        throw const ScanTransportException('invalid_response');
      }
      final extraction = ScanExtraction.fromJson(decoded);
      if (extraction.kind != kind) {
        throw const ScanTransportException('invalid_response');
      }
      return extraction;
    } on http.RequestAbortedException {
      throw const ScanTransportException('timeout', retryable: true);
    } on http.ClientException {
      throw const ScanTransportException('network', retryable: true);
    } on FormatException {
      throw const ScanTransportException('invalid_response');
    }
  }

  static Future<void> _drop(http.StreamedResponse response) =>
      response.stream.listen((_) {}).cancel();

  static bool _validPage(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes.length <= maxPageBytes &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff;

  static ScanTransportException _classifyStatus(int status) {
    if (status == 401 || status == 403) {
      return const ScanTransportException('unauthorized');
    }
    if (status == 408 || status == 504) {
      return const ScanTransportException('timeout', retryable: true);
    }
    if (status == 429) {
      return const ScanTransportException('rate_limited', retryable: true);
    }
    if (status >= 500) {
      return const ScanTransportException('unavailable', retryable: true);
    }
    if (status == 413) return const ScanTransportException('request_too_large');
    if (status == 422) return const ScanTransportException('invalid_response');
    return const ScanTransportException('unexpected_status');
  }

  static Uri _extractUri(Uri value, {required bool allowFixtureLoopback}) {
    final loopback =
        allowFixtureLoopback &&
        value.scheme == 'http' &&
        const {'127.0.0.1', '::1'}.contains(value.host);
    if ((!loopback && value.scheme != 'https') ||
        !value.hasAuthority ||
        value.host.isEmpty ||
        value.userInfo.isNotEmpty ||
        value.hasQuery ||
        value.hasFragment) {
      throw ArgumentError('OCR gateway requires a clean HTTPS URL.');
    }
    return value.replace(path: '/v1/scan/extract');
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
