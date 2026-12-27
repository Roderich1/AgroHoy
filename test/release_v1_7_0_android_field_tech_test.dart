import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/platform/field_platform_bridge.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/aplicaciones/presentation/application_form_sheet.dart';
import 'package:agrohoy/features/apuntes/data/field_note_photo_store.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_providers.dart';
import 'package:agrohoy/features/apuntes/presentation/quick_note_sheet.dart';
import 'package:agrohoy/features/ocr/data/scan_image_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:agrohoy/main.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;

import 'scan_extraction_test.dart' show extractionJson;

Uint8List _makeJpeg({int r = 20, int g = 80, int b = 160}) {
  final canvas = img.Image(width: 24, height: 18);
  img.fill(canvas, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodeJpg(canvas));
}

final class _FakeFieldPlatformBridge implements FieldPlatformBridge {
  List<String> initialSharedImages = const <String>[];
  String? initialShortcutAction;

  final _sharedCtrl = StreamController<List<String>>.broadcast();
  final _shortcutCtrl = StreamController<String>.broadcast();
  final _networkCtrl = StreamController<void>.broadcast();

  void emitSharedImages(List<String> paths) => _sharedCtrl.add(paths);
  void emitShortcut(String action) => _shortcutCtrl.add(action);
  void emitNetworkAvailable() => _networkCtrl.add(null);

  @override
  Stream<List<String>> get onSharedImages => _sharedCtrl.stream;

  @override
  Stream<String> get onShortcutAction => _shortcutCtrl.stream;

  @override
  Stream<void> get onNetworkAvailable => _networkCtrl.stream;

  @override
  Future<List<String>> consumeInitialSharedImages() async {
    final copy = List<String>.of(initialSharedImages);
    initialSharedImages = const <String>[];
    return copy;
  }

  @override
  Future<String?> consumeInitialShortcutAction() async {
    final value = initialShortcutAction;
    initialShortcutAction = null;
    return value;
  }

  @override
  Future<List<String>> scanDocument({int maxPages = 10}) async {
    throw const DocumentScannerUnavailableException();
  }

  @override
  Future<void> startVoiceRecording() async {
    throw const VoiceRecorderUnavailableException();
  }

  @override
  Future<RecordedVoiceClip?> stopVoiceRecording() async => null;

  @override
  Future<void> cancelVoiceRecording() async {}

  @override
  Future<bool> dialPhone(String phone) async => false;

  @override
  Future<bool> openWhatsApp(String phone, {String? message}) async => false;

  @override
  Future<bool> requestNotificationPermission() async => false;

  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String? action,
  }) async => false;

  @override
  Future<bool> updateHomeWidget(HomeWidgetSnapshot snapshot) async => false;

  @override
  void dispose() {
    unawaited(_sharedCtrl.close());
    unawaited(_shortcutCtrl.close());
    unawaited(_networkCtrl.close());
  }
}

class _SyncTestFieldNotePhotoStore extends FieldNotePhotoStore {
  _SyncTestFieldNotePhotoStore(this.targetDir);

  final Directory targetDir;

  @override
  Future<String> saveCompressed(String sourcePath) async {
    final bytes = File(sourcePath).readAsBytesSync();
    final target = File(
      '${targetDir.path}${Platform.pathSeparator}${AppDatabase.newId()}.jpg',
    );
    target.writeAsBytesSync(bytes, flush: true);
    return target.path;
  }
}

ProcessedScanImage _syncProcessFile(String path) {
  final bytes = File(path).readAsBytesSync();
  final digest = sha256.convert(bytes).toString();
  return ProcessedScanImage(
    bytes: bytes,
    width: 24,
    height: 18,
    sha256Hex: digest,
  );
}

void main() {
  late Directory tempDir;
  late String imgPath1;
  late String imgPath2;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('agrohoy-v170-test-');
    imgPath1 = '${tempDir.path}${Platform.pathSeparator}share_1.jpg';
    imgPath2 = '${tempDir.path}${Platform.pathSeparator}share_2.jpg';
    File(imgPath1).writeAsBytesSync(_makeJpeg(r: 20, g: 80, b: 140), flush: true);
    File(imgPath2).writeAsBytesSync(_makeJpeg(r: 160, g: 90, b: 40), flush: true);
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<AppDatabase> seedCampaign(
    WidgetTester tester, {
    String estado = 'ACTIVA',
  }) async {
    final db = AppDatabase(NativeDatabase.memory());
    await tester.runAsync(() async {
      await db.into(db.campanas).insert(
        CampanasCompanion.insert(
          id: 'camp-1',
          nombre: 'Invierno 2026',
          fechaInicio: '2026-04-01',
          estado: Value(estado),
        ),
      );
    });
    return db;
  }

  group('Share Target (WhatsApp → AgroHoy)', () {
    testWidgets(
      '2 shared images enqueue purchase scan job with 2 pages and open ScanQueueSheet',
      (tester) async {
        final db = await seedCampaign(tester);
        final bridge = _FakeFieldPlatformBridge();
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
                scanPhotoFileProcessorProvider.overrideWithValue(
                  (path) async => _syncProcessFile(path),
                ),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await tester.pumpAndSettle();

          bridge.emitSharedImages([imgPath1, imgPath2]);
          await tester.pumpAndSettle();

          expect(find.text('2 fotos recibidas'), findsOneWidget);
          await tester.tap(find.text('Nota de compra (OCR)'));
          await tester.pumpAndSettle();

          expect(find.byType(ScanQueueSheet), findsOneWidget);
          await tester.runAsync(() async {
            final jobs = await db.select(db.scanJobs).get();
            expect(jobs.length, 1);
            expect(jobs.single.kind, 'purchase');
            final pages = await db.select(db.scanPages).get();
            expect(pages.length, 2);
          });
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
        }
      },
    );

    testWidgets(
      '1 shared image via Apunte rápido pre-attaches photo and persists fotoUrl',
      (tester) async {
        final db = await seedCampaign(tester);
        final bridge = _FakeFieldPlatformBridge();
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
                fieldNotePhotoStoreProvider.overrideWithValue(
                  _SyncTestFieldNotePhotoStore(tempDir),
                ),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await tester.pumpAndSettle();

          bridge.emitSharedImages([imgPath1]);
          await tester.pumpAndSettle();

          expect(find.text('1 foto recibida'), findsOneWidget);
          await tester.tap(find.text('Apunte rápido'));
          await tester.pumpAndSettle();

          expect(find.byType(QuickNoteSheet), findsOneWidget);
          expect(find.text('Quitar foto'), findsOneWidget);

          await tester.enterText(
            find.widgetWithText(TextFormField, '¿Qué pasó?'),
            'Recibo de diésel WhatsApp',
          );
          await tester.ensureVisible(find.text('Guardar apunte'));
          await tester.tap(find.text('Guardar apunte'));
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            final notes = await db.select(db.apuntesCampo).get();
            expect(notes.length, 1);
            expect(notes.single.fotoUrl, isNotNull);
            expect(notes.single.fotoUrl!.endsWith('.jpg'), isTrue);
          });
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
        }
      },
    );
  });

  group('App Shortcuts', () {
    testWidgets(
      'quick_note opens QuickNoteSheet and new_application opens ApplicationFormSheet',
      (tester) async {
        final db = await seedCampaign(tester);
        final bridge = _FakeFieldPlatformBridge();
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await tester.pumpAndSettle();

          bridge.emitShortcut('quick_note');
          await tester.pumpAndSettle();
          expect(find.byType(QuickNoteSheet), findsOneWidget);
          await tester.tap(find.byTooltip('Cerrar'));
          await tester.pumpAndSettle();

          bridge.emitShortcut('new_application');
          await tester.pumpAndSettle();
          expect(find.byType(ApplicationFormSheet), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
        }
      },
    );

    testWidgets(
      'scan_purchase with only a closed campaign shows clear SnackBar',
      (tester) async {
        final db = await seedCampaign(tester, estado: 'CERRADA');
        final bridge = _FakeFieldPlatformBridge();
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await tester.pumpAndSettle();

          bridge.emitShortcut('scan_purchase');
          await tester.pumpAndSettle();

          expect(find.byType(ScanQueueSheet), findsNothing);
          expect(
            find.text(
              'Crea o activa una campaña abierta para usar este acceso directo.',
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
        }
      },
    );
  });

  group('Conectividad reactiva (onNetworkAvailable)', () {
    test(
      'drains PENDIENTE_RED job immediately when network returns without waiting 15s',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final bridge = _FakeFieldPlatformBridge();
        var httpCalls = 0;

        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            fieldPlatformBridgeProvider.overrideWithValue(bridge),
            scanOriginProvider.overrideWithValue(
              Uri.parse('https://ocr.example.test'),
            ),
            scanHttpClientProvider.overrideWithValue(
              MockClient((request) async {
                httpCalls++;
                if (httpCalls == 1) {
                  return http.Response('', 503);
                }
                return http.Response(
                  jsonEncode(extractionJson('purchase')),
                  200,
                  headers: {'content-type': 'application/json'},
                );
              }),
            ),
          ],
        );
        container.read(scanSessionProvider.notifier).start('token-test-123456');
        addTearDown(() async {
          container.dispose();
          await db.close();
        });

        await db.into(db.campanas).insert(
          CampanasCompanion.insert(
            id: 'camp-net',
            nombre: 'Campaña Red',
            fechaInicio: '2026-04-01',
          ),
        );
        final queue = container.read(scanQueueProvider);
        final bytes = _makeJpeg();
        await queue.enqueue(
          campaignId: 'camp-net',
          kind: 'purchase',
          pages: [ScanPageInput(bytes, sha256.convert(bytes).toString())],
        );

        // Start runtime: first poll hits 503 and defers job to PENDIENTE_RED.
        final worker = container.read(scanRuntimeProvider);
        expect(worker, isNotNull);
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(httpCalls, 1);
        final deferred = await db.select(db.scanJobs).getSingle();
        expect(deferred.state, ScanJobStates.pending);

        // Emit network available: must immediately retry without waiting 15s.
        bridge.emitNetworkAvailable();
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(httpCalls, 2);
        final completed = await db.select(db.scanJobs).getSingle();
        expect(completed.state, ScanJobStates.review);
      },
    );
  });

  group('Escáner ML Kit en ScanQueueSheet', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'Escanear documento adds 2 pages and falls back gracefully when unavailable (${brightness.name})',
        (tester) async {
          final db = await seedCampaign(tester);
          var shouldFail = false;
          const pickerChannel = MethodChannel('plugins.flutter.io/image_picker');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            pickerChannel,
            (_) async => null,
          );
          addTearDown(() {
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              pickerChannel,
              null,
            );
          });
          tester.view.physicalSize = const Size(360, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          try {
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  appDatabaseProvider.overrideWithValue(db),
                  scanPhotoFileProcessorProvider.overrideWithValue(
                    (path) async => _syncProcessFile(path),
                  ),
                  documentScannerProvider.overrideWithValue(
                    ({int maxPages = 10}) async {
                      if (shouldFail) {
                        throw const DocumentScannerUnavailableException();
                      }
                      return [imgPath1, imgPath2];
                    },
                  ),
                ],
                child: MaterialApp(
                  theme: brightness == Brightness.light
                      ? AppTheme.light()
                      : AppTheme.dark(),
                  home: Scaffold(
                    body: ScanQueueSheet(
                      campaignId: 'camp-1',
                      kind: 'purchase',
                      onReview: (_, _) async => false,
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            final scanBtn = find.text('Escanear documento');
            expect(scanBtn, findsOneWidget);
            await tester.tap(scanBtn);
            await tester.pumpAndSettle();

            expect(find.text('Página 1'), findsOneWidget);
            expect(find.text('Página 2'), findsOneWidget);

            shouldFail = true;
            await tester.tap(scanBtn);
            await tester.pumpAndSettle();

            expect(
              find.textContaining('Escáner automático no disponible'),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            await tester.runAsync(db.close);
          }
        },
      );
    }
  });
}
