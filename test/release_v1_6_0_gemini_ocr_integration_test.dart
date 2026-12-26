import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/main.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/purchase_photo_store.dart';
import 'package:agrohoy/features/compras/presentation/compras_providers.dart';
import 'package:agrohoy/features/compras/presentation/purchase_form_sheet.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:agrohoy/features/ocr/data/ocr_settings_store.dart';
import 'package:agrohoy/features/ocr/data/scan_image_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:agrohoy/features/ventas/data/sale_photo_store.dart';
import 'package:agrohoy/features/ventas/presentation/sale_liquidation_form_sheet.dart';
import 'package:agrohoy/features/ventas/presentation/ventas_providers.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

Uint8List _tinyJpeg() =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: 24, height: 24)));

/// Test-only subclass avoiding async `dart:io` deadlocks inside fake-async
/// `testWidgets` when saving from `PurchaseFormSheet`.
final class _SyncPurchasePhotoStore extends PurchasePhotoStore {
  _SyncPurchasePhotoStore({required this.rootDir})
    : super(supportDirectoryProvider: () async => rootDir);

  final Directory rootDir;
  int _seq = 0;

  @override
  Future<String> persistJpegBytes(Uint8List bytes) async {
    final dir = Directory('${rootDir.path}/purchase_photos');
    dir.createSync(recursive: true);
    final file = File('${dir.path}/scan-${_seq++}.jpg');
    file.writeAsBytesSync(bytes, flush: true);
    return file.path;
  }
}

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
}

void main() {
  test(
    'HttpInvoiceScannerService.checkHealth validates 200 payload and maps 401',
    () async {
      final okClient = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.path, '/v1/health');
        expect(
          request.headers['authorization'],
          'Bearer fixture-token-12345678901234567890',
        );
        return http.Response(
          jsonEncode({
            'ok': true,
            'provider': 'gemini',
            'model': 'gemini-2.5-flash',
            'kinds': ['purchase', 'grain', 'quick_expense'],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final okScanner = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://ocr.agrohoy.test'),
        sessionToken: () async => 'fixture-token-12345678901234567890',
        client: okClient,
      );
      final status = await okScanner.checkHealth();
      expect(status.provider, 'gemini');
      expect(status.model, 'gemini-2.5-flash');

      final unauthorizedClient = MockClient(
        (_) async => http.Response('{"error":"unauthorized"}', 401),
      );
      final unauthScanner = HttpInvoiceScannerService(
        baseUri: Uri.parse('https://ocr.agrohoy.test'),
        sessionToken: () async => 'wrong-token-12345678901234567890',
        client: unauthorizedClient,
      );
      await expectLater(
        unauthScanner.checkHealth(),
        throwsA(
          isA<ScanTransportException>().having(
            (e) => e.code,
            'code',
            'unauthorized',
          ),
        ),
      );
    },
  );

  testWidgets(
    'OcrSettingsStore opt-in persistence, Probar conexión dialog, and backup exclusion',
    (tester) async {
      _setPhoneViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v160-settings-',
      );
      final backupDir = Directory.systemTemp.createTempSync(
        'agrohoy-v160-backup-',
      );
      addTearDown(() {
        if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        if (backupDir.existsSync()) backupDir.deleteSync(recursive: true);
      });

      final store = OcrSettingsStore(
        supportDirectoryProvider: () async => supportDir,
      );
      await tester.runAsync(() async {
        // Save without rememberToken -> token never written.
        await store.save(
          origin: Uri.parse('https://ocr.agrohoy.test'),
          token: 'secret-token-never-saved',
          rememberToken: false,
        );
        final loadedNoToken = await store.load();
        expect(loadedNoToken.origin?.host, 'ocr.agrohoy.test');
        expect(loadedNoToken.rememberToken, isFalse);
        expect(loadedNoToken.token, isNull);

        // Save with rememberToken -> token persisted only in private ocr_config.json.
        await store.save(
          origin: Uri.parse('https://ocr.agrohoy.test'),
          token: 'fixture-remembered-token-12345678901234',
          rememberToken: true,
        );
        final loadedWithToken = await store.load();
        expect(loadedWithToken.rememberToken, isTrue);
        expect(
          loadedWithToken.token,
          'fixture-remembered-token-12345678901234',
        );

        // Backup zip must NOT include ocr_config.json.
        final backupService = LocalBackupService(
          supportDirectoryProvider: () async => supportDir,
        );
        final backupResult = await backupService.createBackupZip(
          db: db,
          outputDirectory: backupDir,
        );
        final archive = ZipDecoder().decodeBytes(
          await File(backupResult.zipPath).readAsBytes(),
        );
        final entryNames = archive.files.map((f) => f.name).toList();
        expect(
          entryNames.any((name) => name.contains(OcrSettingsStore.fileName)),
          isFalse,
        );
      });

      // Verify Probar conexión UX in _OcrConnectionDialog at 360x800.
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ocrSettingsSupportDirProvider.overrideWithValue(
            () async => supportDir,
          ),
          ocrTestConnectionProvider.overrideWithValue(
            (origin, token) async => const OcrHealthStatus(
              provider: 'gemini',
              model: 'gemini-2.5-flash',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      try {
        await tester.runAsync(() async {
          await CampanasRepository(db).createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: ScanQueueSheet(
                  campaignId: 'none',
                  kind: 'purchase',
                  onReview: (_, _) async => false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Wait for async hydration of ocr_config.json and test connection explicitly.
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Configurar conexión OCR'),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextField, 'URL HTTPS del servidor OCR'),
          'https://ocr.agrohoy.test',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Token de operador del servidor OCR'),
          'fixture-remembered-token-12345678901234',
        );
        final testBtn = find.widgetWithText(OutlinedButton, 'Probar conexión');
        await tester.ensureVisible(testBtn);
        await tester.pumpAndSettle();
        expect(tester.getSize(testBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(testBtn);
        await tester.pumpAndSettle();
        expect(
          find.text('Conectado · Gemini (gemini-2.5-flash)'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    'Auto-matching and direct JPEG persistence in PurchaseFormSheet and SaleLiquidationFormSheet',
    (tester) async {
      _setPhoneViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v160-photos-',
      );
      addTearDown(() {
        if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
      });

      late Campana campaign;
      late List<PlotWithRelations> plots;
      late Uint8List jpegBytes;

      await tester.runAsync(() async {
        jpegBytes = _tinyJpeg();
        final campRepo = CampanasRepository(db);
        final campId = await campRepo.createCampana(
          nombre: 'Invierno 2026',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        campaign = (await campRepo.watchCampanas().first).firstWhere(
          (c) => c.id == campId,
        );
        final anaId = await campRepo.createProductor(nombre: 'Ana Quispe');
        final brunoId = await campRepo.createProductor(nombre: 'Bruno Mendoza');
        await campRepo.createLote(
          campanaId: campaign.id,
          productorId: anaId,
          nombreLote: 'Norte',
          hectareasScale2: 4000,
        );
        await campRepo.createLote(
          campanaId: campaign.id,
          productorId: brunoId,
          nombreLote: 'Sur A',
          hectareasScale2: 2000,
        );
        await campRepo.createLote(
          campanaId: campaign.id,
          productorId: brunoId,
          nombreLote: 'Sur B',
          hectareasScale2: 2500,
        );
        plots = await campRepo.watchLotes().first;

        final catRepo = CatalogoRepository(db);
        final glifId = await catRepo.createProducto(
          nombreCanonico: 'Glifosato 75%',
          unidad: 'kg',
          categoria: 'HERBICIDA',
        );
        await catRepo.createAlias(productoId: glifId, alias: 'Glifosato Max');
        await ComprasRepository(db).createSupplier(name: 'AgroCentro');
      });

      final purchaseStore = PurchasePhotoStore(
        supportDirectoryProvider: () async => supportDir,
      );
      final syncPurchaseStore = _SyncPurchasePhotoStore(rootDir: supportDir);
      final saleStore = SalePhotoStore(
        supportDirectoryProvider: () async => supportDir,
      );

      final purchaseExtraction = ScanExtraction.fromJson({
        'kind': 'purchase',
        'header': {
          for (final k in ScanExtraction.headerKeys) k: null,
          'number': 'FAC-900',
          'supplier': 'agrocentro',
          'date': '2026-05-10',
          'currency': 'BOB',
          'total': '100.00',
        },
        'lines': [
          {
            for (final k in ScanExtraction.lineKeys) k: null,
            'label': 'Glifosato Max',
            'quantity': '2',
            'unitPrice': '50',
            'subtotal': '100.00',
            'currency': 'BOB',
          },
        ],
        'uncertain': const <String>[],
      });

      final grainExtraction = ScanExtraction.fromJson({
        'kind': 'grain',
        'header': {
          for (final k in ScanExtraction.headerKeys) k: null,
          'industry': 'Gravetal',
          'date': '2026-06-15',
          'currency': 'BOB',
          'total': '20000.00',
        },
        'lines': [
          {
            for (final k in ScanExtraction.lineKeys) k: null,
            'guide': 'G-1',
            'producer': 'Ana Quispe',
            'netWeight': '5000',
            'liquidWeight': '5000',
            'unitPrice': '2000',
            'subtotal': '10000.00',
          },
          {
            for (final k in ScanExtraction.lineKeys) k: null,
            'guide': 'G-2',
            'producer': 'Bruno Mendoza',
            'netWeight': '5000',
            'liquidWeight': '5000',
            'unitPrice': '2000',
            'subtotal': '10000.00',
          },
        ],
        'uncertain': const <String>[],
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              purchasePhotoStoreProvider.overrideWithValue(syncPurchaseStore),
              salePhotoStoreProvider.overrideWithValue(saleStore),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: PurchaseFormSheet(
                  campaign: campaign,
                  scanReview: QueuedScanReview(
                    purchaseExtraction,
                    [jpegBytes],
                    (action) async => await action(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Auto-matched supplier and product should show canonical product name.
        expect(find.textContaining('Glifosato 75% (kg)'), findsWidgets);
        final routingCheck = find.text(
          'Verifiqué el destino y la entrega de todas las líneas',
        );
        await tester.ensureVisible(routingCheck);
        await tester.pumpAndSettle();
        await tester.tap(routingCheck);
        await tester.pumpAndSettle();

        final saveBtn = find.widgetWithText(FilledButton, 'Guardar nota');
        await tester.ensureVisible(saveBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBtn);
        await tester.pump();
        await tester.runAsync(() async {
          for (var i = 0; i < 40; i++) {
            final notes = await db.select(db.notasCompra).get();
            if (notes.isNotEmpty) break;
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          final notes = await db.select(db.notasCompra).get();
          expect(notes, hasLength(1));
          expect(notes.single.fotoUrl, isNotNull);
          expect(notes.single.fotoUrl!, endsWith('.jpg'));
          expect(File(notes.single.fotoUrl!).existsSync(), isTrue);

          final directPath = await purchaseStore.persistJpegBytes(jpegBytes);
          expect(directPath, endsWith('.jpg'));
          expect(File(directPath).existsSync(), isTrue);
        });
        await tester.pumpAndSettle();

        // Open SaleLiquidationFormSheet with scan review: Ana (1 plot) matched,
        // Bruno (2 plots) stays ambiguous.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('sale-scope'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              salePhotoStoreProvider.overrideWithValue(saleStore),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: SaleLiquidationFormSheet(
                  campaignId: campaign.id,
                  campaignPlots: plots,
                  scanReview: QueuedScanReview(
                    grainExtraction,
                    [jpegBytes],
                    (action) async => await action(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Ana Quispe'), findsWidgets);
        expect(find.textContaining('Bruno Mendoza'), findsNothing);
        // Opening Bruno's ambiguous trip reveals the raw OCR producer note.
        final brunoTrip = find.textContaining('G-2');
        await tester.ensureVisible(brunoTrip);
        await tester.pumpAndSettle();
        await tester.tap(brunoTrip);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Productor leído: Bruno Mendoza'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Verify direct JPEG persistence on SalePhotoStore.
        await tester.runAsync(() async {
          final savedPath = await saleStore.persistJpegBytes(jpegBytes);
          expect(savedPath, endsWith('.jpg'));
          expect(File(savedPath).existsSync(), isTrue);
        });
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    'Hoy unified OCR inbox routes grain-only review scan directly to VentasPage',
    (tester) async {
      _setPhoneViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v160-grain-',
      );
      addTearDown(() {
        if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
      });

      await tester.runAsync(() async {
        final campRepo = CampanasRepository(db);
        final campId = await campRepo.createCampana(
          nombre: 'Invierno 2026',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final now = AppDatabase.nowMicros();
        await db
            .into(db.scanJobs)
            .insert(
              ScanJobsCompanion.insert(
                id: AppDatabase.newId(),
                campaignId: campId,
                kind: 'grain',
                state: ScanJobStates.review,
                resultJson: Value(
                  jsonEncode({
                    'kind': 'grain',
                    'header': {
                      for (final k in ScanExtraction.headerKeys) k: null,
                      'industry': 'Prolega',
                      'currency': 'BOB',
                    },
                    'lines': const [],
                    'uncertain': const [],
                  }),
                ),
                uploadConsentedAt: now,
                createdAt: now,
                updatedAt: now,
                availableAt: now,
              ),
            );
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              ocrSettingsSupportDirProvider.overrideWithValue(
                () async => supportDir,
              ),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('1 foto escaneada por revisar'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('1 foto escaneada por revisar'));
        await tester.pumpAndSettle();

        expect(find.text('Escaneo de comprobantes'), findsOneWidget);
        expect(find.text('Listo para revisar'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    'Hoy unified OCR inbox shows grouped chooser for mixed review scans',
    (tester) async {
      _setPhoneViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v160-mixed-',
      );
      addTearDown(() {
        if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
      });

      await tester.runAsync(() async {
        final campRepo = CampanasRepository(db);
        final campId = await campRepo.createCampana(
          nombre: 'Invierno 2026',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        final now = AppDatabase.nowMicros();
        for (final kind in ['grain', 'purchase']) {
          await db
              .into(db.scanJobs)
              .insert(
                ScanJobsCompanion.insert(
                  id: AppDatabase.newId(),
                  campaignId: campId,
                  kind: kind,
                  state: ScanJobStates.review,
                  resultJson: Value(
                    jsonEncode({
                      'kind': kind,
                      'header': {
                        for (final k in ScanExtraction.headerKeys) k: null,
                        'currency': 'BOB',
                      },
                      'lines': const [],
                      'uncertain': const [],
                    }),
                  ),
                  uploadConsentedAt: now,
                  createdAt: now,
                  updatedAt: now,
                  availableAt: now,
                ),
              );
        }
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              ocrSettingsSupportDirProvider.overrideWithValue(
                () async => supportDir,
              ),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('2 fotos escaneadas por revisar'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('2 fotos escaneadas por revisar'));
        await tester.pumpAndSettle();

        expect(find.text('Fotos escaneadas por revisar'), findsOneWidget);
        expect(find.text('Notas de compra (1)'), findsOneWidget);
        expect(find.text('Liquidaciones de soya (1)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );

  testWidgets(
    'FieldNotesInboxPage Escanear foto enqueues quick_expense scan job cleanly at 360x800',
    (tester) async {
      _setPhoneViewport(tester);
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v160-notes-',
      );
      addTearDown(() {
        if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
      });

      late Campana campaign;
      late File notePhotoFile;
      await tester.runAsync(() async {
        final jpeg = _tinyJpeg();
        // Also verify real ScanImageProcessor isolate pipeline directly.
        final processed = await const ScanImageProcessor().process(jpeg);
        expect(processed.bytes, isNotEmpty);

        notePhotoFile = File('${supportDir.path}/apunte_nota.jpg');
        notePhotoFile.writeAsBytesSync(jpeg, flush: true);

        final campRepo = CampanasRepository(db);
        final campId = await campRepo.createCampana(
          nombre: 'Invierno 2026',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        campaign = (await campRepo.watchCampanas().first).firstWhere(
          (c) => c.id == campId,
        );
        await FieldNotesRepository(db).createNote(
          campaignId: campaign.id,
          date: '2026-05-12',
          note: 'Foto de recibo de flete',
          photoPath: notePhotoFile.path,
        );
      });

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              ocrSettingsSupportDirProvider.overrideWithValue(
                () async => supportDir,
              ),
              scanPhotoFileProcessorProvider.overrideWithValue((path) async {
                final bytes = File(path).readAsBytesSync();
                return ProcessedScanImage(
                  bytes: bytes,
                  width: 24,
                  height: 24,
                  sha256Hex: sha256.convert(bytes).toString(),
                );
              }),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: FieldNotesInboxPage(initialCampaignId: campaign.id),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final scanBtn = find.widgetWithText(OutlinedButton, 'Escanear foto');
        expect(scanBtn, findsOneWidget);
        expect(tester.getSize(scanBtn).height, greaterThanOrEqualTo(48));
        await tester.ensureVisible(scanBtn);
        await tester.pumpAndSettle();
        await tester.tap(scanBtn);
        await tester.pumpAndSettle();

        expect(find.text('¿Qué tipo de comprobante es?'), findsOneWidget);
        await tester.tap(find.text('Gasto rápido'));
        await tester.pumpAndSettle();

        expect(find.text('Escaneo de comprobantes'), findsOneWidget);
        await tester.runAsync(() async {
          final jobs = await db.select(db.scanJobs).get();
          expect(jobs.any((j) => j.kind == 'quick_expense'), isTrue);
        });
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
        tester.view.reset();
      }
    },
  );
}
