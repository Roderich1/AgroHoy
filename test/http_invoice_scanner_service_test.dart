import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'scan_extraction_test.dart' show extractionJson;

void main() {
  final pages = [
    Uint8List.fromList([255, 216, 255, 224, 255, 217]),
  ];
  final endpoint = Uri.parse('https://ocr.example.test/existing');
  const secret = 'test-session-no-real-credential';

  test('posts ordered JPEGs to the fixed route using bearer auth, without redirects', () async {
    final response = extractionJson('purchase');
    final scanner = HttpInvoiceScannerService(
      baseUri: endpoint,
      sessionToken: () async => secret,
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(
          request.url,
          Uri.parse('https://ocr.example.test/v1/scan/extract'),
        );
        expect(request.headers['authorization'], 'Bearer $secret');
        expect(request.followRedirects, false);
        expect(jsonDecode(request.body), {
          'kind': 'purchase',
          'pages': [
            {'jpeg': base64Encode(pages.single)},
          ],
        });
        return http.Response(
          jsonEncode(response),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    addTearDown(scanner.close);
    expect(
      (await scanner.extract(kind: 'purchase', pages: pages)).toJson(),
      response,
    );
  });

  test('never dispatches without a session and refuses cleartext non-loopback URLs', () async {
    expect(
      () => HttpInvoiceScannerService(
        baseUri: Uri.parse('http://ocr.example.test'),
        sessionToken: () async => secret,
      ),
      throwsArgumentError,
    );
    final scanner = HttpInvoiceScannerService(
      baseUri: endpoint,
      sessionToken: () async => null,
      client: MockClient((_) async => fail('Unauthorized dispatch')),
    );
    addTearDown(scanner.close);
    await expectLater(
      scanner.extract(kind: 'purchase', pages: pages),
      throwsA(
        isA<ScanTransportException>().having(
          (e) => e.code,
          'code',
          'authentication_required',
        ),
      ),
    );
  });

  test(
    'maps private HTTP/network failures without exposing response content',
    () async {
      var status = 429;
      final scanner = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => secret,
        client: MockClient((_) async => http.Response(secret, status)),
      );
      addTearDown(scanner.close);
      for (final (statusCode, code, retry) in [
        (429, 'rate_limited', true),
        (401, 'unauthorized', false),
        (302, 'unexpected_status', false),
        (503, 'unavailable', true),
      ]) {
        status = statusCode;
        await expectLater(
          scanner.extract(kind: 'purchase', pages: pages),
          throwsA(
            isA<ScanTransportException>()
                .having((e) => e.code, 'code', code)
                .having((e) => e.retryable, 'retryable', retry)
                .having(
                  (e) => e.toString(),
                  'private details',
                  isNot(contains(secret)),
                ),
          ),
        );
      }
    },
  );

  test(
    'rejects a response for the wrong kind and responses over the byte limit',
    () async {
      String body = jsonEncode(extractionJson('grain'));
      final scanner = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => secret,
        client: MockClient(
          (_) async => http.Response(
            body,
            200,
            headers: {'content-type': 'application/json'},
          ),
        ),
      );
      addTearDown(scanner.close);
      for (final next in [body, ' ' * (512 * 1024 + 1)]) {
        body = next;
        await expectLater(
          scanner.extract(kind: 'purchase', pages: pages),
          throwsA(
            isA<ScanTransportException>().having(
              (e) => e.code,
              'code',
              'invalid_response',
            ),
          ),
        );
      }
    },
  );
  test('times out authorization without sending a later request', () async {
    final session = Completer<String?>();
    var requests = 0;
    final scanner = HttpInvoiceScannerService(
      baseUri: endpoint,
      sessionToken: () => session.future,
      timeout: Duration.zero,
      client: MockClient((_) async {
        requests++;
        return http.Response('', 503);
      }),
    );
    addTearDown(scanner.close);
    await expectLater(
      scanner.extract(kind: 'purchase', pages: pages),
      throwsA(
        isA<ScanTransportException>().having(
          (error) => error.code,
          'code',
          'timeout',
        ),
      ),
    );
    session.complete(secret);
    await Future<void>.delayed(Duration.zero);
    expect(requests, 0);
  });

  test(
    'marks an interrupted network request retryable without raw client errors',
    () async {
      final scanner = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => secret,
        client: MockClient((_) async => throw http.ClientException(secret)),
      );
      addTearDown(scanner.close);
      await expectLater(
        scanner.extract(kind: 'purchase', pages: pages),
        throwsA(
          isA<ScanTransportException>()
              .having((error) => error.code, 'code', 'network')
              .having((error) => error.retryable, 'retryable', true)
              .having(
                (error) => error.toString(),
                'private details',
                isNot(contains(secret)),
              ),
        ),
      );
    },
  );
}
