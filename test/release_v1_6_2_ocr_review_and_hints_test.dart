import 'dart:convert';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/photo_viewer_dialog.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_movement_form_sheet.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/compras/data/purchase_photo_store.dart';
import 'package:agrohoy/features/compras/presentation/compras_providers.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_cost_form_sheet.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:agrohoy/features/ocr/data/scan_image_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:agrohoy/features/ventas/presentation/sale_liquidation_form_sheet.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

import 'scan_extraction_test.dart' show extractionJson;

Uint8List _makeJpeg({int r = 20, int g = 80, int b = 140}) {
  final canvas = img.Image(width: 24, height: 18);
  img.fill(canvas, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodeJpg(canvas));
}

ScanExtraction _makeExtraction({
  required String kind,
  Map<String, String?> headerOverrides = const {},
  List<Map<String, String?>> lines = const [],
  List<String> uncertain = const [],
}) {
  return ScanExtraction.fromJson({
    'kind': kind,
    'header': {
      for (final key in ScanExtraction.headerKeys) key: null,
      ...headerOverrides,
    },
    'lines': [
      for (final row in lines)
        {
          for (final key in ScanExtraction.lineKeys) key: null,
          ...row,
        },
    ],
    'uncertain': uncertain,
  });
}

class _NoOpPurchasePhotoStore extends PurchasePhotoStore {
  @override
  Future<String> persistJpegBytes(Uint8List bytes) async =>
      'test_noop_photo.jpg';

  @override
  Future<void> deleteIfManaged(String? path) async {}
}

void main() {
  final pageA = _makeJpeg(r: 30, g: 78, b: 140);
  final pageB = _makeJpeg(r: 180, g: 90, b: 30);

  group('Bloque 1 — ScanExtractionHints y buildCampaignOcrHints', () {
    test('sanitizes control chars, trims, truncates to 80, dedupes, caps at 120, omits empty', () {
      const empty = ScanExtractionHints(
        products: ['   ', '\u0000\n\t\u007F'],
      );
      expect(empty.isEmpty, isTrue);
      expect(empty.toSanitizedJson(), isNull);

      final longName = '${'A' * 95}   ';
      final manyProducts = <String>[
        '  Glifo\u0000sato\n 480 SL  ',
        'glifosato 480 sl',
        longName,
        for (var i = 0; i < 130; i++) 'Producto $i',
      ];
      final hints = ScanExtractionHints(
        products: manyProducts,
        suppliers: ['Agro\u0007Sur  ', 'AGROSUR', ''],
      );
      expect(hints.isEmpty, isFalse);
      final json = hints.toSanitizedJson()!;
      expect(json.containsKey('producers'), isFalse);
      expect(json['suppliers'], ['AgroSur']);
      final products = json['products']!;
      expect(products.length, ScanExtractionHints.maxItemsPerList);
      expect(products.first, 'Glifosato 480 SL');
      expect(products[1].length, ScanExtractionHints.maxItemLength);
    });

    test('HttpInvoiceScannerService omits hints when empty and sends sanitized hints when present', () async {
      final endpoint = Uri.parse('https://ocr.example.test');
      final response = extractionJson('purchase');

      final withoutHints = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => 'token-test-1234',
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body.containsKey('hints'), isFalse);
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(withoutHints.close);
      await withoutHints.extract(
        kind: 'purchase',
        pages: [pageA],
        hints: const ScanExtractionHints(products: ['   ']),
      );

      final withHints = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => 'token-test-1234',
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['hints'], {
            'products': ['Glifosato 480 SL'],
            'suppliers': ['AgroSur'],
          });
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(withHints.close);
      await withHints.extract(
        kind: 'purchase',
        pages: [pageA],
        hints: const ScanExtractionHints(
          products: ['Glifosato\n 480 SL', 'glifosato 480 sl'],
          suppliers: ['AgroSur'],
        ),
      );
    });

    test('buildCampaignOcrHints builds prioritized purchase/grain/quick_expense hints and worker forwards or falls back', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);

      await db.into(db.campanas).insert(
        CampanasCompanion.insert(
          id: 'camp-1',
          nombre: 'Invierno 2026',
          fechaInicio: '2026-04-01',
        ),
      );
      await db.into(db.productores).insert(
        ProductoresCompanion.insert(id: 'prod-1', nombre: 'Ana Perez'),
      );
      await db.into(db.campanaLotes).insert(
        CampanaLotesCompanion.insert(
          id: 'lote-1',
          campanaId: 'camp-1',
          productorId: 'prod-1',
          nombreLote: const Value('Norte'),
          hectareas: 100000,
        ),
      );
      await db.into(db.proveedores).insert(
        ProveedoresCompanion.insert(id: 'prov-1', nombre: 'AgroCampo'),
      );
      await db.into(db.productos).insert(
        ProductosCompanion.insert(
          id: 'p-alpha',
          nombreCanonico: 'Alpha Herbicida',
          unidad: 'L',
          categoria: 'HERBICIDA',
        ),
      );
      await db.into(db.productos).insert(
        ProductosCompanion.insert(
          id: 'p-zeta',
          nombreCanonico: 'Zeta Insecticida',
          unidad: 'L',
          categoria: 'INSECTICIDA',
        ),
      );
      await db.into(db.productoAlias).insert(
        ProductoAliasCompanion.insert(
          id: 'al-1',
          productoId: 'p-zeta',
          alias: 'Zetamax',
        ),
      );
      await db.into(db.lotesStock).insert(
        LotesStockCompanion.insert(
          id: 'ls-1',
          campanaId: 'camp-1',
          productoId: 'p-zeta',
          cantidadInicial: 10000,
          cantidadDisponible: 10000,
          costoUnitBs: 100000,
          fechaIngreso: '2026-04-10',
        ),
      );
      await db.into(db.movimientosKardex).insert(
        MovimientosKardexCompanion.insert(
          id: 'mk-1',
          campanaId: 'camp-1',
          loteStockId: const Value('ls-1'),
          productoId: 'p-zeta',
          tipo: 'COMPRA',
          cantidadSigned: 10000,
          costoUnitBs: const Value(100000),
          referenciaId: const Value('ref-1'),
        ),
      );

      final purchaseHints = await buildCampaignOcrHints(
        db,
        campaignId: 'camp-1',
        kind: 'purchase',
      );
      expect(purchaseHints!.products, [
        'Zeta Insecticida',
        'Zetamax',
        'Alpha Herbicida',
      ]);
      expect(purchaseHints.suppliers, ['AgroCampo']);
      expect(purchaseHints.producers, isEmpty);

      final grainHints = await buildCampaignOcrHints(
        db,
        campaignId: 'camp-1',
        kind: 'grain',
      );
      expect(grainHints!.producers, ['Ana Perez', 'Ana Perez - Norte']);
      expect(grainHints.products, isEmpty);

      final expenseHints = await buildCampaignOcrHints(
        db,
        campaignId: 'camp-1',
        kind: 'quick_expense',
      );
      expect(expenseHints!.suppliers, ['AgroCampo']);
      expect(expenseHints.producers, ['Ana Perez']);

      // Forwarded by ScanQueueProcessor.
      final queue = ScanQueueRepository(db);
      await queue.enqueue(
        campaignId: 'camp-1',
        kind: 'purchase',
        pages: [ScanPageInput(pageA, List.filled(64, 'a').join())],
      );
      ScanExtractionHints? receivedHints;
      final processor = ScanQueueProcessor(
        queue,
        canRun: () => true,
        loadHints: (cid, kind) =>
            buildCampaignOcrHints(db, campaignId: cid, kind: kind),
        extractWithHints: (kind, pages, hints) async {
          receivedHints = hints;
          return ScanExtraction.fromJson(extractionJson('purchase'));
        },
      );
      await processor.drain();
      expect(receivedHints?.suppliers, ['AgroCampo']);

      // Silent fallback when loadHints throws.
      await queue.enqueue(
        campaignId: 'camp-1',
        kind: 'grain',
        pages: [ScanPageInput(pageB, List.filled(64, 'b').join())],
      );
      ScanExtractionHints? fallbackHints = const ScanExtractionHints(
        producers: ['sentinel'],
      );
      final fallbackProcessor = ScanQueueProcessor(
        queue,
        canRun: () => true,
        loadHints: (_, _) async => throw StateError('boom'),
        extractWithHints: (kind, pages, hints) async {
          fallbackHints = hints;
          return ScanExtraction.fromJson(extractionJson('grain'));
        },
      );
      await fallbackProcessor.drain();
      expect(fallbackHints, isNull);
    });
  });

  group('Bloque 2 — Visor fullscreen multi-página y botón Ver foto', () {
    testWidgets('showMemoryPhotoViewerDialog navigates pages and has 48x48 close', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMemoryPhotoViewerDialog(
                  context,
                  pages: [pageA, pageB],
                  title: 'Comprobante test',
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Página 1 / 2'), findsOneWidget);
      final closeSize = tester.getSize(find.byTooltip('Cerrar visor'));
      expect(closeSize.width, greaterThanOrEqualTo(48));
      expect(closeSize.height, greaterThanOrEqualTo(48));

      await tester.tap(find.byTooltip('Página siguiente'));
      await tester.pumpAndSettle();
      expect(find.text('Página 2 / 2'), findsOneWidget);

      await tester.tap(find.byTooltip('Cerrar visor'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'all 4 OCR forms show Ver foto button and open fullscreen viewer (${brightness.name})',
        (tester) async {
          final db = AppDatabase(NativeDatabase.memory());
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          try {
            late Campana campaign;
            late PlotWithRelations plot;
            await tester.runAsync(() async {
              await db.into(db.campanas).insert(
                CampanasCompanion.insert(
                  id: 'camp-ui',
                  nombre: 'Verano 2026',
                  fechaInicio: '2026-04-01',
                ),
              );
              await db.into(db.productores).insert(
                ProductoresCompanion.insert(id: 'prod-ui', nombre: 'Carlos'),
              );
              await db.into(db.campanaLotes).insert(
                CampanaLotesCompanion.insert(
                  id: 'lote-ui',
                  campanaId: 'camp-ui',
                  productorId: 'prod-ui',
                  nombreLote: const Value('Sur'),
                  hectareas: 100000,
                ),
              );
              campaign = (await db.select(db.campanas).getSingle());
              final producer = await db.select(db.productores).getSingle();
              final lote = await db.select(db.campanaLotes).getSingle();
              plot = PlotWithRelations(
                lote: lote,
                productor: producer,
                campana: campaign,
              );
            });

            final purchaseReview = QueuedScanReview(
              _makeExtraction(
                kind: 'purchase',
                headerOverrides: {'date': '2026-04-12', 'currency': 'BOB'},
              ),
              [pageA, pageB],
              (persist) => persist(),
            );
            final grainReview = QueuedScanReview(
              _makeExtraction(
                kind: 'grain',
                headerOverrides: {'date': '2026-04-12', 'currency': 'BOB'},
              ),
              [pageA],
              (persist) => persist(),
            );
            final expenseReview = QueuedScanReview(
              _makeExtraction(
                kind: 'quick_expense',
                headerOverrides: {'date': '2026-04-12', 'currency': 'BOB'},
              ),
              [pageA],
              (persist) => persist(),
            );

            final forms = <(String, Widget)>[
              (
                'purchase',
                PurchaseFormSheet(
                  campaign: campaign,
                  scanReview: purchaseReview,
                ),
              ),
              (
                'grain',
                SaleLiquidationFormSheet(
                  campaignId: campaign.id,
                  campaignPlots: [plot],
                  scanReview: grainReview,
                ),
              ),
              (
                'operating_cost',
                OperatingCostFormSheet(
                  campaignId: campaign.id,
                  scanReview: expenseReview,
                ),
              ),
              (
                'cash_movement',
                CashMovementFormSheet(
                  campaignId: campaign.id,
                  scanReview: expenseReview,
                ),
              ),
            ];

            for (final (name, form) in forms) {
              await tester.pumpWidget(
                ProviderScope(
                  overrides: [
                    appDatabaseProvider.overrideWithValue(db),
                    purchasePhotoStoreProvider.overrideWithValue(
                      _NoOpPurchasePhotoStore(),
                    ),
                  ],
                  child: MaterialApp(
                    theme: brightness == Brightness.light
                        ? AppTheme.light()
                        : AppTheme.dark(),
                    home: Scaffold(body: form),
                  ),
                ),
              );
              await tester.pumpAndSettle();

              final verFoto = find.text('Ver foto');
              expect(verFoto, findsOneWidget, reason: 'Missing Ver foto on $name');
              await tester.tap(verFoto);
              await tester.pumpAndSettle();
              expect(
                find.byTooltip('Cerrar visor'),
                findsOneWidget,
                reason: 'Viewer did not open on $name',
              );
              await tester.tap(find.byTooltip('Cerrar visor'));
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: 'Exception on $name');
            }
          } finally {
            await tester.runAsync(db.close);
          }
        },
      );
    }
  });

  group('Bloque 3 — Resaltado OCR por línea/viaje y aprendizaje automático de alias', () {
    testWidgets(
      'PurchaseFormSheet highlights uncertain line, pre-enables smart alias, and persists alias on save',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          late Campana campaign;
          await tester.runAsync(() async {
            await db.into(db.campanas).insert(
              CampanasCompanion.insert(
                id: 'camp-alias',
                nombre: 'Campaña Alias',
                fechaInicio: '2026-04-01',
              ),
            );
            await db.into(db.proveedores).insert(
              ProveedoresCompanion.insert(
                id: 'prov-alias',
                nombre: 'AgroSur',
              ),
            );
            await db.into(db.productos).insert(
              ProductosCompanion.insert(
                id: 'prod-glifo',
                nombreCanonico: 'Glifosato 480 SL',
                unidad: 'L',
                categoria: 'HERBICIDA',
              ),
            );
            campaign = await db.select(db.campanas).getSingle();
          });

          final scanReview = QueuedScanReview(
            _makeExtraction(
              kind: 'purchase',
              headerOverrides: {
                'number': 'FAC-900',
                'supplier': 'AgroSur',
                'date': '2026-04-12',
                'currency': 'BOB',
                'total': '240.00',
              },
              lines: const [
                {
                  'label': 'ROUNDUP FULL MAX',
                  'quantity': '2',
                  'unitPrice': '120',
                  'subtotal': '240.00',
                  'currency': 'BOB',
                },
              ],
              uncertain: const ['lines.0.quantity'],
            ),
            [pageA],
            (persist) => persist(),
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                purchasePhotoStoreProvider.overrideWithValue(
                  _NoOpPurchasePhotoStore(),
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: Scaffold(
                  body: PurchaseFormSheet(
                    campaign: campaign,
                    scanReview: scanReview,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Line card shows warning + read subtotal.
          expect(
            find.textContaining('Cantidad incierta'),
            findsOneWidget,
          );
          expect(
            find.textContaining('Leído: Bs 240.00'),
            findsOneWidget,
          );

          // Open PurchaseItemEditorSheet and pick 'Glifosato 480 SL'.
          await tester.ensureVisible(find.text('ROUNDUP FULL MAX'));
          await tester.tap(find.text('ROUNDUP FULL MAX'));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Buscar producto (nombre o alias) *'));
          await tester.pumpAndSettle();
          await tester.tap(find.textContaining('Glifosato 480 SL').last);
          await tester.pumpAndSettle();

          final aliasCheckbox = find.widgetWithText(
            CheckboxListTile,
            'Guardar nombre leído como alias',
          );
          expect(aliasCheckbox, findsOneWidget);
          expect(tester.widget<CheckboxListTile>(aliasCheckbox).value, isTrue);

          // Save item edit -> warning cleared and 'Guardar alias' badge appears.
          await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
          await tester.pumpAndSettle();
          expect(find.textContaining('Cantidad incierta'), findsNothing);
          expect(find.text('Guardar alias'), findsOneWidget);

          // Confirm scan routing and save purchase note.
          final routingCheckbox = find.widgetWithText(
            CheckboxListTile,
            'Verifiqué el destino y la entrega de todas las líneas',
          );
          await tester.ensureVisible(routingCheckbox);
          await tester.tap(routingCheckbox);
          await tester.pumpAndSettle();

          await tester.tap(find.text('Guardar nota'));
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            final aliases = await db.select(db.productoAlias).get();
            expect(
              aliases.any(
                (a) =>
                    a.productoId == 'prod-glifo' &&
                    a.alias == 'ROUNDUP FULL MAX',
              ),
              isTrue,
            );
          });
          expect(tester.takeException(), isNull);
        } finally {
          await tester.runAsync(db.close);
        }
      },
    );

    testWidgets(
      'SaleLiquidationFormSheet highlights uncertain trip and clears warning after editing',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          late Campana campaign;
          late PlotWithRelations plot;
          await tester.runAsync(() async {
            await db.into(db.campanas).insert(
              CampanasCompanion.insert(
                id: 'camp-sale',
                nombre: 'Campaña Venta',
                fechaInicio: '2026-04-01',
              ),
            );
            await db.into(db.productores).insert(
              ProductoresCompanion.insert(id: 'prod-s', nombre: 'Elena'),
            );
            await db.into(db.campanaLotes).insert(
              CampanaLotesCompanion.insert(
                id: 'lote-s',
                campanaId: 'camp-sale',
                productorId: 'prod-s',
                nombreLote: const Value('Este'),
                hectareas: 100000,
              ),
            );
            campaign = await db.select(db.campanas).getSingle();
            final producer = await db.select(db.productores).getSingle();
            final lote = await db.select(db.campanaLotes).getSingle();
            plot = PlotWithRelations(
              lote: lote,
              productor: producer,
              campana: campaign,
            );
          });

          final scanReview = QueuedScanReview(
            _makeExtraction(
              kind: 'grain',
              headerOverrides: {
                'industry': 'Gravetal',
                'date': '2026-04-12',
                'currency': 'BOB',
                'total': '20000.00',
              },
              lines: const [
                {
                  'guide': 'G-77',
                  'producer': 'Elena',
                  'netWeight': '10000',
                  'discountWeight': '0',
                  'liquidWeight': '10000',
                  'unitPrice': '2000',
                  'subtotal': '20000.00',
                  'currency': 'BOB',
                },
              ],
              uncertain: const ['lines.0.netWeight'],
            ),
            [pageA],
            (persist) => persist(),
          );

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.dark(),
                home: Scaffold(
                  body: SaleLiquidationFormSheet(
                    campaignId: campaign.id,
                    campaignPlots: [plot],
                    scanReview: scanReview,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.textContaining('Peso neto incierto'), findsOneWidget);

          final tripCard = find.textContaining('G-77 · Elena');
          await tester.ensureVisible(tripCard);
          await tester.tap(tripCard);
          await tester.pumpAndSettle();

          await tester.tap(find.widgetWithText(FilledButton, 'Guardar').last);
          await tester.pumpAndSettle();

          expect(find.textContaining('Peso neto incierto'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.runAsync(db.close);
        }
      },
    );
  });

  group('Bloque 3 — _CropDialog a 360×800', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'renders Restablecer bordes without overflow (${brightness.name})',
        (tester) async {
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final processed = ProcessedScanImage(
            bytes: pageA,
            width: 24,
            height: 18,
            sha256Hex: List.filled(64, 'c').join(),
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.light()
                  : AppTheme.dark(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () =>
                        showScanCropDialog(context, image: processed),
                    child: const Text('Recortar'),
                  ),
                ),
              ),
            ),
          );

          await tester.tap(find.text('Recortar'));
          await tester.pumpAndSettle();

          final resetBtn = find.widgetWithText(
            TextButton,
            'Restablecer bordes',
          );
          expect(resetBtn, findsOneWidget);
          expect(tester.getSize(resetBtn).height, greaterThanOrEqualTo(48));

          await tester.tap(resetBtn);
          await tester.pumpAndSettle();
          expect(find.text('Bordes del comprobante'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
