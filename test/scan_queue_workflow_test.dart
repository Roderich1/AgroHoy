import 'dart:convert';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;

void main() {
  test(
    'grain review atomically confirms with the real sales repository',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.campanas)
          .insert(
            CampanasCompanion.insert(
              id: 'grain-campaign',
              nombre: 'Grain fixture',
              fechaInicio: '2026-12-01',
            ),
          );
      await db
          .into(db.productores)
          .insert(
            ProductoresCompanion.insert(
              id: 'producer',
              nombre: 'Producer fixture',
            ),
          );
      await db
          .into(db.campanaLotes)
          .insert(
            CampanaLotesCompanion.insert(
              id: 'plot',
              campanaId: 'grain-campaign',
              productorId: 'producer',
              hectareas: 100,
            ),
          );
      final queue = ScanQueueRepository(db);
      final id = await queue.enqueue(
        campaignId: 'grain-campaign',
        kind: 'grain',
        pages: [
          ScanPageInput(
            image.encodeJpg(image.Image(width: 8, height: 8)),
            List.filled(64, 'b').join(),
          ),
        ],
      );
      final claim = (await queue.claimNext())!;
      await queue.complete(
        claim,
        jsonEncode({
          'kind': 'grain',
          'header': {
            for (final key in ScanExtraction.headerKeys) key: null,
            'industry': 'Fixture',
          },
          'lines': [
            {
              for (final key in ScanExtraction.lineKeys) key: null,
              'guide': 'GR-1',
            },
          ],
          'uncertain': <String>[],
        }),
      );
      expect(await db.select(db.liquidacionesVenta).get(), isEmpty);
      final sale = await queue.confirm(
        id,
        () => VentasRepository(db).createLiquidation(
          const SaleLiquidationDraft(
            campaignId: 'grain-campaign',
            industry: 'Fixture',
            pricePerTonneScale4: 250000,
            printedTotalCents: 5000,
            items: [
              GrainDeliveryItemDraft(
                plotId: 'plot',
                entryDate: '2026-12-18',
                guideNumber: 'GR-1',
                netWeightKgScale4: 20000000,
              ),
            ],
          ),
        ),
      );
      expect((await queue.getJob(id))?.recordId, sale);
      expect((await queue.getJob(id))?.state, 'CONFIRMADO');
      expect((await db.select(db.entregaGranoItems).getSingle()).totalBs, 5000);
      expect(await db.select(db.movimientosKardex).get(), isEmpty);
    },
  );

  test(
    'capture stays private offline and processes only after connection returns',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db
          .into(db.campanas)
          .insert(
            CampanasCompanion.insert(
              id: 'campaign',
              nombre: 'Fixture',
              fechaInicio: '2026-12-01',
            ),
          );
      var now = DateTime.utc(2026, 12, 18);
      var online = false;
      final queue = ScanQueueRepository(db, clock: () => now);
      final job = await queue.enqueue(
        campaignId: 'campaign',
        kind: 'purchase',
        pages: [
          ScanPageInput(
            Uint8List.fromList(
              image.encodeJpg(image.Image(width: 8, height: 8)),
            ),
            List.filled(64, 'a').join(),
          ),
        ],
      );
      final transport = MockClient((request) async {
        expect(
          request.url,
          Uri.parse('https://ocr.example.test/v1/scan/extract'),
        );
        expect(request.headers['authorization'], 'Bearer fixture-token');
        if (!online) throw http.ClientException('simulated offline');
        final input = jsonDecode(request.body) as Map<String, Object?>;
        expect(input['kind'], 'purchase');
        expect(input['pages'], hasLength(1));
        return http.Response(
          jsonEncode({
            'kind': 'purchase',
            'header': {
              for (final key in ScanExtraction.headerKeys) key: null,
              'number': 'A',
            },
            'lines': [
              {
                for (final key in ScanExtraction.lineKeys) key: null,
                'label': 'Insumo',
              },
            ],
            'uncertain': <String>[],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      addTearDown(transport.close);
      final scanner = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://ocr.example.test'),
        sessionToken: () async => 'fixture-token',
        client: transport,
      );
      final processor = ScanQueueProcessor(
        queue,
        canRun: () => true,
        extract: (kind, pages) => scanner.extract(kind: kind, pages: pages),
      );
      await processor.drain();
      expect((await queue.getJob(job))!.state, 'PENDIENTE_RED');
      expect(await db.select(db.notasCompra).get(), isEmpty);
      online = true;
      now = now.add(const Duration(minutes: 1));
      await processor.drain();
      expect((await queue.getJob(job))!.state, 'LISTO_REVISION');
      expect(await db.select(db.notasCompra).get(), isEmpty);
      expect(await db.select(db.movimientosKardex).get(), isEmpty);

      await db
          .into(db.proveedores)
          .insert(
            ProveedoresCompanion.insert(
              id: 'supplier',
              nombre: 'Proveedor de prueba',
            ),
          );
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: 'product',
              nombreCanonico: 'Insumo',
              unidad: 'L',
              categoria: 'OTRO',
            ),
          );
      final record = await queue.confirm(job, () async {
        final purchase = await ComprasRepository(db).createPurchase(
          const PurchaseDraft(
            campaignId: 'campaign',
            supplierId: 'supplier',
            date: '2026-12-18',
            number: 'A',
            declaredCents: 5000,
            lines: [
              PurchaseLineDraft(
                productId: 'product',
                quantity: 20000,
                unitPriceOriginal: 250000,
              ),
            ],
          ),
        );
        return purchase.noteId;
      });
      expect((await queue.getJob(job))!.recordId, record);
      expect((await queue.getJob(job))!.state, 'CONFIRMADO');
      expect(
        (await db.select(db.movimientosKardex).getSingle()).cantidadSigned,
        20000,
      );
      await expectLater(
        queue.confirm(job, () async => fail('cannot post again')),
        throwsA(isA<ScanQueueException>()),
      );
    },
  );
}
