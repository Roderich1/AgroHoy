import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/platform/field_platform_bridge.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/apuntes/data/voice_note_queue_store.dart';
import 'package:agrohoy/features/apuntes/domain/voice_extraction.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/apuntes/presentation/quick_note_sheet.dart';
import 'package:agrohoy/features/apuntes/presentation/voice_note_runtime.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uint8List _sampleMp4Bytes() {
  final bytes = Uint8List(72);
  bytes[4] = 0x66; // f
  bytes[5] = 0x74; // t
  bytes[6] = 0x79; // y
  bytes[7] = 0x70; // p
  bytes[8] = 0x69; // i
  bytes[9] = 0x73; // s
  bytes[10] = 0x6f; // o
  bytes[11] = 0x6d; // m
  return bytes;
}

const _sampleVoiceJson = <String, Object?>{
  'transcript': 'Le pagué 350 bolivianos al chofer del flete ayer',
  'summary': 'Pago flete chofer Bs 350',
  'suggestedIntent': 'operating_cost',
  'date': '2026-04-11',
  'amount': '350.00',
  'currency': 'BOB',
  'party': 'Chofer flete',
  'plotHint': null,
  'productHint': null,
  'quantityHint': null,
  'uncertain': <String>[],
};

final class _FakeVoiceBridge implements FieldPlatformBridge {
  _FakeVoiceBridge({this.clipToReturn, this.denyPermission = false});

  final RecordedVoiceClip? clipToReturn;
  final bool denyPermission;

  final _sharedCtrl = StreamController<List<String>>.broadcast();
  final _shortcutCtrl = StreamController<String>.broadcast();
  final _networkCtrl = StreamController<void>.broadcast();

  void emitNetworkAvailable() => _networkCtrl.add(null);

  @override
  Stream<List<String>> get onSharedImages => _sharedCtrl.stream;

  @override
  Stream<String> get onShortcutAction => _shortcutCtrl.stream;

  @override
  Stream<void> get onNetworkAvailable => _networkCtrl.stream;

  @override
  Future<List<String>> consumeInitialSharedImages() async => const <String>[];

  @override
  Future<String?> consumeInitialShortcutAction() async => null;

  @override
  Future<List<String>> scanDocument({int maxPages = 10}) async =>
      const <String>[];

  @override
  Future<void> startVoiceRecording() async {
    if (denyPermission) {
      throw const VoicePermissionDeniedException();
    }
  }

  @override
  Future<RecordedVoiceClip?> stopVoiceRecording() async => clipToReturn;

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

void main() {
  late Directory tempDir;
  late String sourceAudioPath;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('agrohoy-v171-voice-');
    sourceAudioPath =
        '${tempDir.path}${Platform.pathSeparator}sample_voice.m4a';
    File(sourceAudioPath).writeAsBytesSync(_sampleMp4Bytes(), flush: true);
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test(
    'HttpInvoiceScannerService.extractVoice posts audio, auth, referenceDate, hints, parses amountCentsBob, and maps 501',
    () async {
      final audio = _sampleMp4Bytes();
      final endpoint = Uri.parse('https://ocr.example.test');

      final scanner = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => 'token-voice-123456',
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(
            request.url,
            Uri.parse('https://ocr.example.test/v1/voice/extract'),
          );
          expect(request.followRedirects, isFalse);
          expect(
            request.headers['authorization'],
            'Bearer token-voice-123456',
          );
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect(body['mimeType'], 'audio/mp4');
          expect(body['referenceDate'], '2026-04-12');
          expect(body['hints'], {
            'suppliers': ['Transportes Sur'],
          });
          expect(body['audio'], base64Encode(audio));
          return http.Response(
            jsonEncode(_sampleVoiceJson),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(scanner.close);

      final parsed = await scanner.extractVoice(
        audioBytes: audio,
        referenceDate: '2026-04-12',
        hints: const ScanExtractionHints(suppliers: ['Transportes Sur']),
      );
      expect(parsed.suggestedIntent, 'operating_cost');
      expect(parsed.intentLabel, 'Costo operativo');
      expect(parsed.amountCentsBob, 35000);

      final unsupported = HttpInvoiceScannerService(
        baseUri: endpoint,
        sessionToken: () async => 'token-voice-123456',
        client: MockClient((_) async => http.Response('', 501)),
      );
      addTearDown(unsupported.close);
      await expectLater(
        unsupported.extractVoice(audioBytes: audio),
        throwsA(
          isA<ScanTransportException>().having(
            (e) => e.code,
            'code',
            'voice_not_supported',
          ),
        ),
      );
    },
  );

  test(
    'VoiceNoteQueueStore transitions pending -> ready -> remove and LocalBackupService excludes voice_notes/',
    () async {
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v171-store-',
      );
      addTearDown(() {
        if (supportDir.existsSync()) {
          supportDir.deleteSync(recursive: true);
        }
      });

      final store = VoiceNoteQueueStore(
        supportDirectoryProvider: () async => supportDir,
      );
      final enqueued = await store.enqueue(
        campaignId: 'camp-v',
        sourceAudioPath: sourceAudioPath,
        durationMs: 4200,
      );
      expect(enqueued.state, QueuedVoiceNoteState.pending);
      expect(File(enqueued.audioPath).existsSync(), isTrue);

      final extraction = VoiceExtraction.fromJson(_sampleVoiceJson);
      await store.markReady(enqueued.id, extraction);
      final afterReady = await store.list(campaignId: 'camp-v');
      expect(afterReady.single.state, QueuedVoiceNoteState.ready);
      expect(afterReady.single.extraction?.amountCentsBob, 35000);

      // Verify LocalBackupService excludes voice_notes/ from the .zip archive.
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      await db.into(db.campanas).insert(
        CampanasCompanion.insert(
          id: 'camp-v',
          nombre: 'Backup Test',
          fechaInicio: '2026-04-01',
        ),
      );
      final backupService = LocalBackupService(
        supportDirectoryProvider: () async => supportDir,
      );
      final backupOut = File(
        '${supportDir.path}${Platform.pathSeparator}test_backup.zip',
      );
      await backupService.createBackupZip(db: db, targetZipFile: backupOut);
      final decodedZip = ZipDecoder().decodeBytes(backupOut.readAsBytesSync());
      expect(
        decodedZip.files.any((f) => f.name.contains('voice_notes')),
        isFalse,
      );

      await store.remove(enqueued.id);
      expect(await store.list(campaignId: 'camp-v'), isEmpty);
      expect(File(enqueued.audioPath).existsSync(), isFalse);
    },
  );

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'QuickNoteSheet online voice recording prefills note, Bs 350.00, date, intent banner, and saves (${brightness.name})',
      (tester) async {
        final db = AppDatabase(NativeDatabase.memory());
        final bridge = _FakeVoiceBridge(
          clipToReturn: RecordedVoiceClip(
            path: sourceAudioPath,
            durationMs: 3500,
          ),
        );
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        try {
          await tester.runAsync(() async {
            await db.into(db.campanas).insert(
              CampanasCompanion.insert(
                id: 'camp-online',
                nombre: 'Voz Online',
                fechaInicio: '2026-04-01',
              ),
            );
          });

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                fieldPlatformBridgeProvider.overrideWithValue(bridge),
                voiceExtractorProvider.overrideWithValue(({
                  required Uint8List audioBytes,
                  String mimeType = 'audio/mp4',
                  String? referenceDate,
                  ScanExtractionHints? hints,
                }) async => VoiceExtraction.fromJson(_sampleVoiceJson)),
              ],
              child: MaterialApp(
                theme: brightness == Brightness.light
                    ? AppTheme.light()
                    : AppTheme.dark(),
                home: const Scaffold(
                  body: QuickNoteSheet(campaignId: 'camp-online'),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Grabar voz'));
          await tester.pumpAndSettle();
          expect(find.text('Detener'), findsOneWidget);

          await tester.tap(find.text('Detener'));
          await tester.pumpAndSettle();

          expect(
            find.textContaining('Detectado: Costo operativo'),
            findsOneWidget,
          );
          expect(find.text('Pago flete chofer Bs 350'), findsOneWidget);
          expect(find.text('350.00'), findsOneWidget);
          expect(find.text('Abrir en Costos'), findsOneWidget);

          await tester.ensureVisible(find.text('Guardar apunte'));
          await tester.tap(find.text('Guardar apunte'));
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            final saved = await db.select(db.apuntesCampo).get();
            expect(saved.length, 1);
            expect(saved.single.nota, 'Pago flete chofer Bs 350');
            expect(saved.single.montoEstimadoBs, 35000);
          });
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
        }
      },
    );
  }

  testWidgets(
    'Offline voice note queues pending, alerts Hoy, auto-transcribes on network return, reviews in inbox, and removes clip on save',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v171-flow-',
      );
      final bridge = _FakeVoiceBridge(
        clipToReturn: RecordedVoiceClip(
          path: sourceAudioPath,
          durationMs: 5000,
        ),
      );
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.reset();
        if (supportDir.existsSync()) {
          supportDir.deleteSync(recursive: true);
        }
      });

      try {
        await tester.runAsync(() async {
          await db.into(db.campanas).insert(
            CampanasCompanion.insert(
              id: 'camp-off',
              nombre: 'Voz Offline',
              fechaInicio: '2026-04-01',
            ),
          );
        });

        final offlineContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            voiceNotesSupportDirProvider.overrideWithValue(
              () async => supportDir,
            ),
            fieldPlatformBridgeProvider.overrideWithValue(bridge),
            voiceExtractorProvider.overrideWithValue(null),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: offlineContainer,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () =>
                        showQuickNoteSheet(ctx, campaignId: 'camp-off'),
                    child: const Text('Abrir apunte'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir apunte'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Grabar voz'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Detener'));
        await tester.pumpAndSettle();

        final queued = offlineContainer.read(voiceNoteQueueProvider);
        expect(queued.length, 1);
        expect(queued.single.state, QueuedVoiceNoteState.pending);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        offlineContainer.dispose();

        // Now go online with extractor active and verify Hoy alert -> drain -> inbox review.
        final onlineContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            voiceNotesSupportDirProvider.overrideWithValue(
              () async => supportDir,
            ),
            fieldPlatformBridgeProvider.overrideWithValue(bridge),
            voiceExtractorProvider.overrideWithValue(({
              required Uint8List audioBytes,
              String mimeType = 'audio/mp4',
              String? referenceDate,
              ScanExtractionHints? hints,
            }) async => VoiceExtraction.fromJson(_sampleVoiceJson)),
          ],
        );

        try {
          await tester.runAsync(() async {
            await onlineContainer.read(voiceNoteQueueProvider.notifier).reload();
            final controller = onlineContainer.read(voiceNoteRuntimeProvider);
            expect(controller, isNotNull);
            bridge.emitNetworkAvailable();
            await Future<void>.delayed(const Duration(milliseconds: 120));
          });
          final afterDrain = onlineContainer.read(voiceNoteQueueProvider);
          expect(afterDrain.single.state, QueuedVoiceNoteState.ready);

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: onlineContainer,
              child: MaterialApp(
                key: const ValueKey('hoy-app'),
                theme: AppTheme.light(),
                home: const CuadreHomePage(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.text('1 nota de voz lista para revisar'),
            findsOneWidget,
          );

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: onlineContainer,
              child: MaterialApp(
                key: const ValueKey('inbox-app'),
                theme: AppTheme.light(),
                home: const FieldNotesInboxPage(initialCampaignId: 'camp-off'),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Notas de voz'), findsOneWidget);
          expect(find.text('Lista para revisar'), findsOneWidget);

          await tester.tap(find.text('Revisar'));
          await tester.pumpAndSettle();

          expect(find.byType(QuickNoteSheet), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(QuickNoteSheet),
              matching: find.text('Pago flete chofer Bs 350'),
            ),
            findsOneWidget,
          );

          await tester.ensureVisible(find.text('Guardar apunte'));
          await tester.tap(find.text('Guardar apunte'));
          await tester.pumpAndSettle();

          expect(onlineContainer.read(voiceNoteQueueProvider), isEmpty);
          await tester.runAsync(() async {
            final notes = await db.select(db.apuntesCampo).get();
            expect(notes.length, 1);
          });
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          onlineContainer.dispose();
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
      }
    },
  );

  testWidgets(
    'QuickNoteSheet displays clear Spanish message when microphone permission is denied',
    (tester) async {
      final db = AppDatabase(NativeDatabase.memory());
      final bridge = _FakeVoiceBridge(denyPermission: true);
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
            child: MaterialApp(
              theme: AppTheme.light(),
              home: const Scaffold(
                body: QuickNoteSheet(campaignId: 'camp-perm'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Grabar voz'));
        await tester.pumpAndSettle();

        expect(
          find.text('Permite acceso al micrófono para grabar notas de voz.'),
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
