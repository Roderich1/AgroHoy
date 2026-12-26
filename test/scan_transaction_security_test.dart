import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'rejects wrong-kind and wrong-campaign writes and confirms only once',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      for (final id in ['a', 'b']) {
        await db
            .into(db.campanas)
            .insert(
              CampanasCompanion.insert(
                id: id,
                nombre: id,
                fechaInicio: '2026-12-18',
              ),
            );
      }
      final q = ScanQueueRepository(db);
      final id = await q.enqueue(
        campaignId: 'a',
        kind: 'purchase',
        pages: [
          ScanPageInput(Uint8List.fromList([255, 216, 255, 217]), 'a' * 64),
        ],
      );
      await q.complete((await q.claimNext())!, '{"kind":"purchase"}');
      await expectLater(
        q.confirm(id, () async {
          await db
              .into(db.liquidacionesVenta)
              .insert(
                LiquidacionesVentaCompanion.insert(
                  id: 'wrong-kind',
                  campanaId: 'a',
                  industria: 'fixture',
                  precioTnBs: 100,
                  totalImpresoBs: 100,
                ),
              );
          return 'wrong-kind';
        }),
        throwsA(
          isA<ScanQueueException>().having(
            (e) => e.code,
            'code',
            'invalid_record',
          ),
        ),
      );
      expect(await db.select(db.liquidacionesVenta).get(), isEmpty);
      expect((await q.getJob(id))!.state, ScanJobStates.review);
      // The callback's partial side effects must also roll back when the returned record is missing.
      await expectLater(
        q.confirm(id, () async {
          await db.customStatement(
            "INSERT INTO proveedores (id,nombre) VALUES ('partial','Partial')",
          );
          return 'missing';
        }),
        throwsA(
          isA<ScanQueueException>().having(
            (e) => e.code,
            'code',
            'invalid_record',
          ),
        ),
      );
      expect(
        await db
            .customSelect("SELECT id FROM proveedores WHERE id='partial'")
            .get(),
        isEmpty,
      );
      final grain = await q.enqueue(
        campaignId: 'a',
        kind: 'grain',
        pages: [
          ScanPageInput(Uint8List.fromList([255, 216, 255, 217]), 'b' * 64),
        ],
      );
      await q.complete((await q.claimNext())!, '{"kind":"grain"}');
      await expectLater(
        q.confirm(grain, () async {
          await db
              .into(db.liquidacionesVenta)
              .insert(
                LiquidacionesVentaCompanion.insert(
                  id: 'wrong-campaign',
                  campanaId: 'b',
                  industria: 'fixture',
                  precioTnBs: 100,
                  totalImpresoBs: 100,
                ),
              );
          return 'wrong-campaign';
        }),
        throwsA(
          isA<ScanQueueException>().having(
            (e) => e.code,
            'code',
            'invalid_record',
          ),
        ),
      );
      expect(await db.select(db.liquidacionesVenta).get(), isEmpty);
      expect((await q.getJob(grain))!.state, ScanJobStates.review);
      var callbacks = 0;
      Future<String?> save() async {
        try {
          return await q.confirm(grain, () async {
            callbacks++;
            await db
                .into(db.liquidacionesVenta)
                .insert(
                  LiquidacionesVentaCompanion.insert(
                    id: 'valid',
                    campanaId: 'a',
                    industria: 'fixture',
                    precioTnBs: 100,
                    totalImpresoBs: 100,
                  ),
                );
            return 'valid';
          });
        } on ScanQueueException catch (e) {
          expect(e.code, 'not_ready_for_review');
          return null;
        }
      }

      expect(
        (await Future.wait([save(), save()])).whereType<String>().toList(),
        ['valid'],
      );
      expect(callbacks, 1);
      expect(await db.select(db.liquidacionesVenta).get(), hasLength(1));
      expect((await q.getJob(grain))!.state, ScanJobStates.confirmed);
    },
  );
  test(
    'rejects malformed authorization without sending and classifies safe retry',
    () async {
      var sends = 0;
      final bytes = Uint8List.fromList([255, 216, 255, 217]);
      final invalid = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://fixture.invalid'),
        sessionToken: () async => 'fake\r\nInjected: yes',
        client: MockClient((r) async {
          sends++;
          return http.Response('', 200);
        }),
      );
      await expectLater(
        invalid.extract(kind: 'purchase', pages: [bytes]),
        throwsA(
          isA<ScanTransportException>().having(
            (e) => e.code,
            'code',
            'authentication_required',
          ),
        ),
      );
      expect(sends, 0);
      for (final status in [401, 429, 503]) {
        final client = HttpInvoiceScannerService(
          baseUri: Uri.parse('https://fixture.invalid'),
          sessionToken: () async => 'fake-token',
          client: MockClient((r) async {
            sends++;
            expect(r.url.path, '/v1/scan/extract');
            expect(r.followRedirects, isFalse);
            expect(r.headers['authorization'], 'Bearer fake-token');
            return http.Response('private upstream secret', status);
          }),
        );
        await expectLater(
          client.extract(kind: 'grain', pages: [bytes]),
          throwsA(
            isA<ScanTransportException>()
                .having((e) => e.retryable, 'retryable', status != 401)
                .having(
                  (e) => e.toString().contains('secret'),
                  'safe error',
                  false,
                ),
          ),
        );
      }
      expect(sends, 3);
      expect(
        () => HttpInvoiceScannerService(
          baseUri: Uri.parse('http://example.invalid'),
          sessionToken: () async => 'fake-token',
        ),
        throwsArgumentError,
      );
    },
  );
}
