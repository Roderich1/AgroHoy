import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:agrohoy/features/ocr/data/scan_image_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;

import 'scan_extraction_test.dart' show extractionJson;

void _setCompactViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _settleShort(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

ProcessedScanImage _makeProcessed(Uint8List bytes, String digest) {
  return ProcessedScanImage(
    bytes: bytes,
    width: 100,
    height: 100,
    sha256Hex: digest,
  );
}

Future<({String campaignId, Campana campaign, String prodId})> _seedCampaign(
  AppDatabase db,
) async {
  final campRepo = CampanasRepository(db);
  final catRepo = CatalogoRepository(db);
  final comprasRepo = ComprasRepository(db);

  final campaignId = await campRepo.createCampana(
    nombre: 'Soya OCR v1.9.1',
    estado: CampanaEstados.activa,
    fechaInicio: '2026-01-10',
  );
  final supplierId = await comprasRepo.createSupplier(name: 'AgroTest');
  final prodId = await catRepo.createProducto(
    nombreCanonico: 'Glifosato',
    unidad: 'L',
    categoria: 'HERBICIDA',
  );
  // Prior USD purchase at TC 6.96 to verify auto-prefill on USD scans without TC.
  await comprasRepo.createPurchaseNote(
    PurchaseDraft(
      campaignId: campaignId,
      supplierId: supplierId,
      number: 'USD-PREV',
      date: '2026-01-12',
      currency: PurchaseCurrencies.usd,
      exchangeRate: 69600, // 6.96
      declaredCents: 69600, // Bs 696.00
      lines: [
        PurchaseLineDraft(
          productId: prodId,
          quantity: 100000, // 10 L
          unitPriceOriginal: 100000, // USD 10/L
          currency: PurchaseCurrencies.usd,
          destination: PurchaseDestinations.campanaActual,
          deliveryState: PurchaseDeliveryStates.recibido,
        ),
      ],
    ),
  );

  final campaign = await (db.select(
    db.campanas,
  )..where((t) => t.id.equals(campaignId))).getSingle();
  return (campaignId: campaignId, campaign: campaign, prodId: prodId);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'ScanImageProcessor outputs 2048px and accepts 27MP images cleanly',
    () async {
      const processor = ScanImageProcessor();

      final src2600 = image.encodePng(image.Image(width: 2600, height: 1950));
      final out2048 = await processor.process(src2600);
      expect((out2048.width, out2048.height), (2048, 1536));
      expect(out2048.bytes.length, lessThanOrEqualTo(1000000));

      final src27mp = image.encodePng(image.Image(width: 6000, height: 4500));
      final out27mp = await processor.process(src27mp);
      expect((out27mp.width, out27mp.height), (2048, 1536));
      expect(out27mp.bytes.length, lessThanOrEqualTo(1000000));
    },
  );

  test(
    'HttpInvoiceScannerService.extract sends highPrecision only when true',
    () async {
      final pages = [
        Uint8List.fromList([255, 216, 255, 224, 255, 217]),
      ];
      final seenPayloads = <Map<String, Object?>>[];
      final scanner = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://ocr.example.test'),
        sessionToken: () async => 't' * 32,
        client: MockClient((request) async {
          seenPayloads.add(jsonDecode(request.body) as Map<String, Object?>);
          return http.Response(
            jsonEncode(extractionJson('purchase')),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(scanner.close);

      await scanner.extract(kind: 'purchase', pages: pages);
      await scanner.extract(
        kind: 'purchase',
        pages: pages,
        highPrecision: true,
      );

      expect(seenPayloads[0].containsKey('highPrecision'), isFalse);
      expect(seenPayloads[1]['highPrecision'], isTrue);
    },
  );

  testWidgets(
    'ScanQueueSheet supports preview, reorder, highPrecision enqueue, and ERROR recovery at 360x800 (light & dark)',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      _setCompactViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      late String campaignId;
      late ScanQueueRepository queue;
      late Uint8List pageABytes;
      late Uint8List pageBBytes;
      late Uint8List errPageBytes;
      late String errDigest1;
      late String errDigest2;
      late String errJobEditId;
      late String errJobRetryId;

      await tester.runAsync(() async {
        campaignId = (await _seedCampaign(db)).campaignId;
        queue = ScanQueueRepository(db);
        pageABytes = image.encodeJpg(
          image.Image(width: 80, height: 80)..clear(image.ColorRgb8(240, 20, 20)),
        );
        pageBBytes = image.encodeJpg(
          image.Image(width: 80, height: 80)..clear(image.ColorRgb8(20, 20, 240)),
        );
        errPageBytes = image.encodeJpg(
          image.Image(width: 80, height: 80)..clear(image.ColorRgb8(20, 200, 20)),
        );
        errDigest1 = '1'.padRight(64, 'a');
        errDigest2 = '2'.padRight(64, 'b');

        errJobEditId = await queue.enqueue(
          campaignId: campaignId,
          kind: 'purchase',
          pages: [ScanPageInput(errPageBytes, errDigest1)],
        );
        final claim1 = await queue.claimNext();
        await queue.fail(claim1!, 'invalid_extraction');

        errJobRetryId = await queue.enqueue(
          campaignId: campaignId,
          kind: 'purchase',
          pages: [ScanPageInput(errPageBytes, errDigest2)],
        );
        final claim2 = await queue.claimNext();
        await queue.fail(claim2!, 'invalid_extraction');
      });

      final tempDir = Directory.systemTemp.createTempSync('agrohoy-v191-scan-');
      final fA = File('${tempDir.path}/a.jpg')..writeAsBytesSync(pageABytes);
      final fB = File('${tempDir.path}/b.jpg')..writeAsBytesSync(pageBBytes);
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final pageA = _makeProcessed(pageABytes, 'a'.padRight(64, '0'));
      final pageB = _makeProcessed(pageBBytes, 'b'.padRight(64, '0'));

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          scanRuntimeProvider.overrideWithValue(null),
          documentScannerProvider.overrideWithValue(
            ({int maxPages = 10}) async => [fA.path, fB.path],
          ),
          scanPhotoFileProcessorProvider.overrideWithValue(
            (path) async => path.endsWith('a.jpg') ? pageA : pageB,
          ),
        ],
      );
      addTearDown(container.dispose);

      try {
        // 1) Light mode: capture 2 pages, fullscreen preview, reorder, highPrecision enqueue.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: ScanQueueSheet(
                  campaignId: campaignId,
                  kind: 'purchase',
                  onReview: (_, _) async => false,
                ),
              ),
            ),
          ),
        );
        await _settleShort(tester);

        await tester.tap(find.text('Escanear documento'));
        await _settleShort(tester);
        expect(find.text('Página 1'), findsOneWidget);
        expect(find.text('Página 2'), findsOneWidget);

        // Open fullscreen preview by tapping thumbnail tooltip/InkWell.
        await tester.tap(find.byTooltip('Ampliar página').first);
        await _settleShort(tester);
        expect(find.text('Vista previa'), findsOneWidget);
        expect(find.text('Página 1 / 2'), findsOneWidget);
        await tester.tap(find.byTooltip('Cerrar visor'));
        await _settleShort(tester);

        // Reorder page 1 <-> page 2.
        await tester.tap(find.byTooltip('Bajar página').first);
        await _settleShort(tester);
        expect(find.text('Página 1'), findsOneWidget);
        expect(find.text('Página 2'), findsOneWidget);

        // Enable high precision & consent & enqueue.
        final hpChip = find.text('Alta precisión (notas tachadas o borrosas)');
        await tester.scrollUntilVisible(
          hpChip,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await _settleShort(tester);
        await tester.tap(hpChip);
        await _settleShort(tester);
        final consentBox = find.byType(CheckboxListTile);
        await tester.scrollUntilVisible(
          consentBox,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(consentBox);
        await _settleShort(tester);
        final saveOfflineBtn = find.text('Guardar en cola offline');
        await tester.scrollUntilVisible(
          saveOfflineBtn,
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(saveOfflineBtn);
        await _settleShort(tester);

        final hpJobs = container.read(highPrecisionScanJobsProvider);
        expect(hpJobs, isNotEmpty);

        // Dark mode ERROR recovery: retry with high precision & edit photos.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              key: const ValueKey('dark-scan-app'),
              theme: AppTheme.dark(),
              home: Scaffold(
                body: ScanQueueSheet(
                  campaignId: campaignId,
                  kind: 'purchase',
                  onReview: (_, _) async => false,
                ),
              ),
            ),
          ),
        );
        await _settleShort(tester);

        final retryHpFinder = find.text('Alta precisión').first;
        await tester.scrollUntilVisible(
          retryHpFinder,
          180,
          scrollable: find.byType(Scrollable).first,
        );
        await _settleShort(tester);
        await tester.tap(retryHpFinder);
        await _settleShort(tester);

        final jobAfterRetry = await tester.runAsync(
          () => (db.select(
            db.scanJobs,
          )..where((t) => t.id.equals(errJobRetryId))).getSingleOrNull(),
        );
        final jobEditStillThere = await tester.runAsync(
          () => (db.select(
            db.scanJobs,
          )..where((t) => t.id.equals(errJobEditId))).getSingleOrNull(),
        );
        // Whichever card appeared first was retried into PENDIENTE_RED & marked.
        final retriedJob = jobAfterRetry?.state == ScanJobStates.pending
            ? jobAfterRetry
            : jobEditStillThere;
        expect(retriedJob?.state, ScanJobStates.pending);
        expect(
          container.read(highPrecisionScanJobsProvider),
          contains(retriedJob!.id),
        );

        // Tap 'Editar fotos' on the remaining ERROR job.
        final editPhotosFinder = find.text('Editar fotos').first;
        await tester.ensureVisible(editPhotosFinder);
        await tester.tap(editPhotosFinder);
        await _settleShort(tester);

        final loadedMsgFinder = find.text(
          'Fotos cargadas arriba. Rótalas, recórtalas o agrega una toma más nítida.',
        );
        await tester.scrollUntilVisible(
          loadedMsgFinder,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await _settleShort(tester);
        expect(loadedMsgFinder, findsOneWidget);
        expect(find.text('Página 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _settleShort(tester);
        await tester.runAsync(db.close);
      }
    },
  );

  testWidgets(
    'PurchaseFormSheet scanReview supports bulk delivery toggles and USD x TC suggestion chip',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      _setCompactViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      late Campana campaign;
      await tester.runAsync(() async {
        campaign = (await _seedCampaign(db)).campaign;
      });

      final extraction = ScanExtraction.fromJson({
        'kind': 'purchase',
        'header': {
          'number': 'NV-USD-1',
          'supplier': 'AgroTest',
          'industry': null,
          'date': '2026-01-20',
          'currency': 'USD',
          'exchangeRate': null,
          'total': '100.00',
          'paymentDate': null,
          'notes': null,
        },
        'lines': [
          {
            'label': 'Glifosato',
            'quantity': '5',
            'unitPrice': '10',
            'subtotal': '50.00',
            'currency': 'USD',
            'notes': null,
            'guide': null,
            'plate': null,
            'netWeight': null,
            'discountWeight': null,
            'liquidWeight': null,
            'producer': null,
          },
          {
            'label': 'Glifosato',
            'quantity': '5',
            'unitPrice': '10',
            'subtotal': '50.00',
            'currency': 'USD',
            'notes': null,
            'guide': null,
            'plate': null,
            'netWeight': null,
            'discountWeight': null,
            'liquidWeight': null,
            'producer': null,
          },
        ],
        'uncertain': <String>[],
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [appDatabaseProvider.overrideWithValue(db)],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: PurchaseFormSheet(
                  campaign: campaign,
                  scanReview: QueuedScanReview(
                    extraction,
                    const <Uint8List>[],
                    (persist) => persist(),
                  ),
                ),
              ),
            ),
          ),
        );
        await _settleShort(tester);

        // USD scan without printed TC prefills latest TC 6.96 & shows USD x TC chip.
        final usdChip = find.text('Usar total USD × TC (Bs 696.00)');
        await tester.ensureVisible(usdChip);
        expect(usdChip, findsOneWidget);
        await tester.tap(usdChip);
        await _settleShort(tester);
        expect(find.text('696.00'), findsOneWidget);

        // Bulk delivery toggle: Por recoger -> Recibido -> Por recoger.
        expect(find.textContaining('Por recoger'), findsWidgets);
        final allReceivedBtn = find.text('Todos recibidos');
        await tester.scrollUntilVisible(
          allReceivedBtn,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await _settleShort(tester);
        await tester.tap(allReceivedBtn);
        await _settleShort(tester);
        expect(find.textContaining('Recibido'), findsWidgets);

        await tester.tap(find.text('Todos por recoger'));
        await _settleShort(tester);
        expect(find.textContaining('Por recoger'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await _settleShort(tester);
        await tester.runAsync(db.close);
      }
    },
  );
}
