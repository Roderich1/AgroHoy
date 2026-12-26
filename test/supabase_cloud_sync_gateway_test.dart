import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:agrohoy/features/sincronizacion/data/supabase_cloud_sync_gateway.dart';
import 'package:agrohoy/features/sincronizacion/domain/cloud_sync_gateway.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _organization = '10000000-0000-4000-8000-000000000001';
const _campaign = '20000000-0000-4000-8000-000000000002';
const _otherCampaign = '20000000-0000-4000-8000-000000000003';
const _id = '30000000-0000-4000-8000-000000000003';
const _mutationId = '40000000-0000-4000-8000-000000000004';
const _scope = CloudSyncScope(
  organizationId: _organization,
  campaignId: _campaign,
);
const _publishable = 'sb_publishable_synthetic_fixture';
const _bucket = 'agrohoy-sync-receipts';
const _photoDigest =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
const _photoKey = '$_organization/$_campaign/$_photoDigest';
final _photoBytes = Uint8List.fromList([97, 98, 99]);
final _uri = Uri.parse('https://example.invalid');

String _token(String role) => [
  base64Url.encode(utf8.encode('{"alg":"HS256"}')).replaceAll('=', ''),
  base64Url.encode(utf8.encode(jsonEncode({'role': role}))).replaceAll('=', ''),
  'synthetic_fixture_signature',
].join('.');

SupabaseCloudSyncGateway _gateway(
  http.Client client, {
  Future<String?> Function()? accessToken,
  Duration timeout = const Duration(seconds: 15),
}) {
  final gateway = SupabaseCloudSyncGateway(
    scope: _scope,
    baseUri: _uri,
    publishableKey: _publishable,
    accessToken: accessToken ?? () async => _token('authenticated'),
    client: client,
    timeout: timeout,
  );
  addTearDown(gateway.close);
  addTearDown(client.close);
  return gateway;
}

http.Response _jsonResponse(Object? body, [int code = 200]) => http.Response(
  jsonEncode(body),
  code,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _record({
  String revision = '9',
  String table = 'notas_compra',
  String id = _id,
  bool deleted = false,
  Map<String, Object?>? payload = const {'total_declarado_bs': 380800},
}) => {
  'table': table,
  'id': id,
  'revision': revision,
  'deleted': deleted,
  'payload': payload,
};

Matcher _failure(CloudSyncFailure kind) =>
    isA<CloudSyncException>().having((error) => error.failure, 'failure', kind);

void main() {
  test(
    'pull uses scoped, exact server revisions and current credentials',
    () async {
      var tokenRequests = 0;
      var httpRequests = 0;
      final after = BigInt.parse('9223372036854775799');
      const next = '9223372036854775800';
      final gateway = _gateway(
        MockClient((request) async {
          expect(request.url, _uri.resolve('/rest/v1/rpc/agrohoy_sync_pull'));
          expect(request.method, 'POST');
          expect(request.followRedirects, isFalse);
          expect(
            request.headers['authorization'],
            'Bearer ${_token('authenticated')}$tokenRequests',
          );
          expect(request.headers['apikey'], _publishable);
          expect(jsonDecode(request.body), {
            'p_org': _organization,
            'p_campaign': _campaign,
            'p_after': '${httpRequests == 0 ? after : BigInt.parse(next)}',
            'p_limit': 100,
          });
          return _jsonResponse({
            'changes': httpRequests++ == 0 ? [_record(revision: next)] : [],
            'cursor': next,
            'has_more': false,
          });
        }),
        accessToken: () async => '${_token('authenticated')}${++tokenRequests}',
      );

      final first = await gateway.pull(after: after);
      expect(first.cursor, BigInt.parse(next));
      expect(first.changes.single.revision, first.cursor);
      expect(first.changes.single.payload, {'total_declarado_bs': 380800});
      expect(first.hasMore, isFalse);
      final second = await gateway.pull(after: first.cursor);
      expect(second.changes, isEmpty);
      expect(second.cursor, first.cursor);
      expect(tokenRequests, 2);
    },
  );

  test(
    'push passes mutation id and exact base revision; returns a conflict',
    () async {
      final gateway = _gateway(
        MockClient((request) async {
          expect(request.url.path, '/rest/v1/rpc/agrohoy_sync_push');
          expect(request.followRedirects, isFalse);
          expect(jsonDecode(request.body), {
            'p_org': _organization,
            'p_campaign': _campaign,
            'p_mutation_id': _mutationId,
            'p_table': 'notas_compra',
            'p_record_id': _id,
            'p_base_revision': '9007199254740993',
            'p_deleted': false,
            'p_payload': {'total_declarado_bs': 381000, 'photo_key': _photoKey},
          });
          return _jsonResponse({
            'status': 'conflict',
            'change': _record(revision: '9007199254740994'),
          });
        }),
      );

      final result = await gateway.push(
        CloudSyncMutation(
          mutationId: _mutationId,
          table: 'notas_compra',
          id: _id,
          baseRevision: BigInt.parse('9007199254740993'),
          payload: const {'total_declarado_bs': 381000, 'photo_key': _photoKey},
        ),
      );
      expect(result.status, CloudSyncPushStatus.conflict);
      expect(result.change?.revision, BigInt.parse('9007199254740994'));
      expect(result.change?.payload, {'total_declarado_bs': 380800});
    },
  );

  test(
    'an applied tombstone keeps the exact record identity and cursor',
    () async {
      final tombstone = _record(revision: '9', deleted: true, payload: null);
      final gateway = _gateway(
        MockClient((request) async {
          if (request.url.path.endsWith('_push')) {
            expect(jsonDecode(request.body), {
              'p_org': _organization,
              'p_campaign': _campaign,
              'p_mutation_id': _mutationId,
              'p_table': 'notas_compra',
              'p_record_id': _id,
              'p_base_revision': '8',
              'p_deleted': true,
              'p_payload': null,
            });
            return _jsonResponse({'status': 'applied', 'change': tombstone});
          }
          return _jsonResponse({
            'changes': [tombstone],
            'cursor': '9',
            'has_more': true,
          });
        }),
      );

      final after = BigInt.from(8);
      final result = await gateway.push(
        CloudSyncMutation(
          mutationId: _mutationId,
          table: 'notas_compra',
          id: _id,
          baseRevision: after,
          deleted: true,
        ),
      );
      expect(result.status, CloudSyncPushStatus.applied);
      expect(result.change?.id, _id);
      expect(result.change?.deleted, isTrue);
      expect(result.change?.payload, isNull);
      final page = await gateway.pull(after: after, limit: 1);
      expect(page.hasMore, isTrue);
      expect(page.cursor, result.change?.revision);
      expect(page.changes.single.deleted, isTrue);
      expect(page.changes.single.payload, isNull);
    },
  );

  test('malformed or out-of-order feed cannot advance its cursor', () async {
    final malformedPages = <Map<String, Object?>>[
      {
        'changes': [_record(revision: '7'), _record(revision: '6')],
        'cursor': '6',
        'has_more': false,
      },
      {
        'changes': [_record(revision: '5')],
        'cursor': '5',
        'has_more': false,
      },
      {
        'changes': [_record(revision: '6')],
        'cursor': '7',
        'has_more': false,
      },
      {
        'changes': [_record(revision: '06')],
        'cursor': '6',
        'has_more': false,
      },
      {
        'changes': [_record(revision: '9223372036854775808')],
        'cursor': '9223372036854775808',
        'has_more': false,
      },
      {
        'changes': [
          {..._record(), 'revision': 9},
        ],
        'cursor': '9',
        'has_more': false,
      },
      {
        'changes': [_record(table: 'scan_jobs')],
        'cursor': '9',
        'has_more': false,
      },
      {
        'changes': [_record(deleted: true)],
        'cursor': '9',
        'has_more': false,
      },
      {
        'changes': [
          _record(payload: {'total_declarado_bs': 3808.25}),
        ],
        'cursor': '9',
        'has_more': false,
      },
      {
        'changes': [
          _record(
            payload: {
              'photo_key': '$_organization/$_otherCampaign/$_photoDigest',
            },
          ),
        ],
        'cursor': '9',
        'has_more': false,
      },
      {'changes': [], 'cursor': '5', 'has_more': true},
    ];
    for (final malformedPage in malformedPages) {
      final gateway = _gateway(
        MockClient((_) async => _jsonResponse(malformedPage)),
      );
      await expectLater(
        gateway.pull(after: BigInt.from(5)),
        throwsA(_failure(CloudSyncFailure.protocol)),
      );
    }
  });

  test(
    'rejects unsupported upload metadata and invalid limits before I/O',
    () async {
      final gateway = _gateway(
        MockClient((_) async => fail('Unexpected request')),
      );
      for (final payload in <Map<String, Object?>>[
        {'id': _id},
        {'updated_at': 123},
        {'sync_status': 'PENDING'},
        {'foto_url': 'C:/private/image.jpg'},
        {'foto_boleta_url': 'https://example.invalid/file'},
        {'local_path': '/private/image.jpg'},
        {'photo_key': '../file'},
        {'campana_id': _otherCampaign},
        {'total_declarado_bs': 3808.25},
        {
          'observaciones': ['nested'],
        },
      ]) {
        await expectLater(
          gateway.push(
            CloudSyncMutation(
              mutationId: _mutationId,
              table: 'notas_compra',
              id: _id,
              payload: payload,
            ),
          ),
          throwsA(_failure(CloudSyncFailure.invalidRequest)),
        );
      }
      await expectLater(
        gateway.pull(after: BigInt.zero, limit: 101),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
      await expectLater(
        gateway.push(
          const CloudSyncMutation(
            mutationId: _mutationId,
            table: 'movimientos_kardex',
            id: _id,
            deleted: true,
          ),
        ),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
      await expectLater(
        gateway.push(
          const CloudSyncMutation(
            mutationId: _mutationId,
            table: 'productos',
            id: _id,
            payload: {'photo_key': _photoKey},
          ),
        ),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
    },
  );

  test('rejects insecure origins and secrets before using an HTTP client', () {
    final client = MockClient((_) async => fail('Unexpected request'));
    addTearDown(client.close);
    for (final origin in [
      'http://example.invalid',
      'https://identity@example.invalid',
      'https://example.invalid/not-an-origin',
      'https://example.invalid/?',
      'https://example.invalid/#',
    ]) {
      expect(
        () => SupabaseCloudSyncGateway(
          scope: _scope,
          baseUri: Uri.parse(origin),
          publishableKey: _publishable,
          accessToken: () async => null,
          client: client,
        ),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
    }
    for (final key in ['sb_secret_fixture', _token('service_role')]) {
      expect(
        () => SupabaseCloudSyncGateway(
          scope: _scope,
          baseUri: _uri,
          publishableKey: key,
          accessToken: () async => null,
          client: client,
        ),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
    }
  });

  test('authentication failures do not contact a remote endpoint or expose credentials', () async {
    for (final token in [
      null,
      'secret detail',
      'sb_secret_fixture',
      _token('service_role'),
    ]) {
      final gateway = _gateway(
        MockClient((_) async => fail('Unexpected request')),
        accessToken: () async => token,
      );
      await expectLater(
        gateway.pull(after: BigInt.zero),
        throwsA(_failure(CloudSyncFailure.unauthenticated)),
      );
    }
    final failingToken = _gateway(
      MockClient((_) async => fail('Unexpected request')),
      accessToken: () async => throw StateError('secret detail'),
    );
    await expectLater(
      failingToken.pull(after: BigInt.zero),
      throwsA(
        allOf(
          _failure(CloudSyncFailure.unauthenticated),
          predicate(
            (Object error) => !error.toString().contains('secret detail'),
          ),
        ),
      ),
    );
  });

  test('private receipt upload and download stay authenticated and content-addressed', () async {
    var requests = 0;
    final gateway = _gateway(
      MockClient((request) async {
        expect(request.followRedirects, isFalse);
        expect(request.url.host, _uri.host);
        expect(request.url.query, isEmpty);
        expect(
          request.headers['authorization'],
          'Bearer ${_token('authenticated')}',
        );
        if (requests++ == 0) {
          expect(request.method, 'POST');
          expect(request.url.path, '/storage/v1/object/$_bucket/$_photoKey');
          expect(request.headers['x-upsert'], 'false');
          expect(request.headers['content-type'], 'image/jpeg');
          expect(request.bodyBytes, _photoBytes);
          return _jsonResponse({'Key': '$_bucket/$_photoKey'});
        }
        expect(request.method, 'GET');
        expect(
          request.url.path,
          '/storage/v1/object/authenticated/$_bucket/$_photoKey',
        );
        return http.Response.bytes(_photoBytes, 200);
      }),
    );
    expect(
      await gateway.uploadReceipt(_photoBytes, contentType: 'image/jpeg'),
      _photoKey,
    );
    expect(await gateway.downloadReceipt(_photoKey), _photoBytes);
    expect(requests, 2);
  });

  test(
    'only a verified existing object turns a duplicate into upload success',
    () async {
      for (final matching in [true, false]) {
        var requests = 0;
        final gateway = _gateway(
          MockClient((request) async {
            requests++;
            if (request.method == 'POST') {
              return _jsonResponse({
                'statusCode': '409',
                'error': 'Duplicate',
              }, 400);
            }
            expect(request.method, 'GET');
            return http.Response.bytes(
              matching ? _photoBytes : [97, 98, 100],
              200,
            );
          }),
        );
        final upload = gateway.uploadReceipt(
          _photoBytes,
          contentType: 'image/jpeg',
        );
        if (matching) {
          expect(await upload, _photoKey);
        } else {
          await expectLater(
            upload,
            throwsA(_failure(CloudSyncFailure.integrity)),
          );
        }
        expect(requests, 2);
      }
    },
  );

  test(
    'rejects receipt path injection, invalid media, and oversize upload',
    () async {
      final gateway = _gateway(
        MockClient((_) async => fail('Unexpected request')),
      );
      for (final key in [
        'https://other.invalid/$_photoKey',
        '$_organization/$_otherCampaign/$_photoDigest',
        '$_organization/$_campaign/../$_photoDigest',
        '$_organization/$_campaign/%2F$_photoDigest',
      ]) {
        await expectLater(
          gateway.downloadReceipt(key),
          throwsA(_failure(CloudSyncFailure.invalidRequest)),
        );
      }
      await expectLater(
        gateway.uploadReceipt(_photoBytes, contentType: 'text/html'),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
      await expectLater(
        gateway.uploadReceipt(
          Uint8List(6 * 1024 * 1024 + 1),
          contentType: 'image/jpeg',
        ),
        throwsA(_failure(CloudSyncFailure.tooLarge)),
      );
    },
  );

  test('redirects and server errors do not leak provider details', () async {
    for (final (status, kind) in [
      (302, CloudSyncFailure.rejected),
      (401, CloudSyncFailure.unauthenticated),
      (403, CloudSyncFailure.forbidden),
      (500, CloudSyncFailure.unavailable),
    ]) {
      var requests = 0;
      final gateway = _gateway(
        MockClient((request) async {
          requests++;
          expect(request.followRedirects, isFalse);
          return http.Response(
            'secret detail',
            status,
            headers: {'location': 'https://other.invalid/'},
          );
        }),
      );
      await expectLater(
        gateway.pull(after: BigInt.zero),
        throwsA(
          allOf(
            _failure(kind),
            predicate(
              (Object error) =>
                  !error.toString().contains('secret detail') &&
                  !error.toString().contains('other.invalid'),
            ),
          ),
        ),
      );
      expect(requests, 1);
    }
  });

  test(
    'stream byte cap and timeout apply even without Content-Length',
    () async {
      final oversized = _gateway(
        MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.value(Uint8List(6 * 1024 * 1024 + 1)),
            200,
          ),
        ),
      );
      await expectLater(
        oversized.downloadReceipt(_photoKey),
        throwsA(_failure(CloudSyncFailure.tooLarge)),
      );

      final stream = StreamController<List<int>>();
      final hanging = _gateway(
        MockClient.streaming(
          (_, _) async => http.StreamedResponse(stream.stream, 200),
        ),
        timeout: const Duration(milliseconds: 20),
      );
      await expectLater(
        hanging.downloadReceipt(_photoKey),
        throwsA(_failure(CloudSyncFailure.timeout)),
      );
      expect(stream.hasListener, isFalse);
      await stream.close();
    },
  );

  test(
    'accepts v6-v8 synced tables and apuntes_campo photo_key while rejecting local paths and scan_pages',
    () async {
      var rev = 0;
      final gateway = _gateway(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          rev++;
          return _jsonResponse({
            'status': 'applied',
            'change': {
              'table': body['p_table'],
              'id': body['p_record_id'],
              'revision': '$rev',
              'deleted': false,
              'payload': body['p_payload'],
            },
          });
        }),
      );

      for (final (table, payload) in <(String, Map<String, Object?>)>[
        ('campana_etapas', {'campana_id': _campaign, 'orden': 2, 'nombre': 'Herbicida', 'es_siembra': 0}),
        ('costos_operativos', {'campana_id': _campaign, 'total_bs': 50000}),
        ('costos_operativos_repartos', {'monto_bs': 25000}),
        ('caja_movimientos', {'campana_id': _campaign, 'monto_bruto_bs': 1000}),
        ('caja_verificaciones', {'campana_id': _campaign, 'saldo_libros_bs': 1000}),
        ('compensaciones_socios', {'campana_id': _campaign, 'monto_bs': 500}),
        ('arrastres_saldos_socios', {'campana_destino_id': _campaign, 'saldo_bs': 500}),
        ('apuntes_campo', {'campana_id': _campaign, 'nota': 'Diésel', 'photo_key': _photoKey}),
      ]) {
        final result = await gateway.push(
          CloudSyncMutation(
            mutationId: _mutationId,
            table: table,
            id: _id,
            payload: payload,
          ),
        );
        expect(result.status, CloudSyncPushStatus.applied);
      }

      await expectLater(
        gateway.push(
          const CloudSyncMutation(
            mutationId: _mutationId,
            table: 'apuntes_campo',
            id: _id,
            payload: {'campana_id': _campaign, 'foto_url': '/private/note.jpg'},
          ),
        ),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
      await expectLater(
        gateway.push(
          const CloudSyncMutation(
            mutationId: _mutationId,
            table: 'scan_pages',
            id: _id,
            payload: {},
          ),
        ),
        throwsA(_failure(CloudSyncFailure.invalidRequest)),
      );
    },
  );
}
