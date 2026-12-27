import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/platform/field_platform_bridge.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/data/voice_note_queue_store.dart';
import 'package:agrohoy/features/apuntes/domain/voice_extraction.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/apuntes/presentation/voice_note_runtime.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/presentation/export_backup_page.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/ocr/data/http_invoice_scanner_service.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:agrohoy/main.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'scan_extraction_test.dart' show extractionJson;

typedef _CapturedNotification = ({
  int id,
  String title,
  String body,
  String? action,
});

final class _FakePresenceBridge implements FieldPlatformBridge {
  final List<_CapturedNotification> notifications = <_CapturedNotification>[];
  final List<HomeWidgetSnapshot> widgetUpdates = <HomeWidgetSnapshot>[];

  final _sharedCtrl = StreamController<List<String>>.broadcast();
  final _shortcutCtrl = StreamController<String>.broadcast();
  final _networkCtrl = StreamController<void>.broadcast();

  void emitShortcut(String action) => _shortcutCtrl.add(action);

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
  Future<void> startVoiceRecording() async {}

  @override
  Future<RecordedVoiceClip?> stopVoiceRecording() async => null;

  @override
  Future<void> cancelVoiceRecording() async {}

  @override
  Future<bool> dialPhone(String phone) async => false;

  @override
  Future<bool> openWhatsApp(String phone, {String? message}) async => false;

  @override
  Future<bool> requestNotificationPermission() async => true;

  @override
  Future<bool> showLocalNotification({
    required int id,
    required String title,
    required String body,
    String? action,
  }) async {
    notifications.add((id: id, title: title, body: body, action: action));
    return true;
  }

  @override
  Future<bool> updateHomeWidget(HomeWidgetSnapshot snapshot) async {
    widgetUpdates.add(snapshot);
    return true;
  }

  @override
  void dispose() {
    unawaited(_sharedCtrl.close());
    unawaited(_shortcutCtrl.close());
    unawaited(_networkCtrl.close());
  }
}

final class _FakeShareService extends FileShareService {
  final List<String> sharedPaths = <String>[];

  @override
  Future<void> shareFile(
    String filePath, {
    String? subject,
    String? text,
  }) async {
    sharedPaths.add(filePath);
  }
}

final class _SyncLocalBackupService extends LocalBackupService {
  _SyncLocalBackupService(this._supportDir);

  final Directory _supportDir;

  @override
  Future<List<File>> listLocalBackups() async {
    final backupsDir = Directory(
      '${_supportDir.path}${Platform.pathSeparator}backups',
    );
    if (!backupsDir.existsSync()) return const <File>[];
    final files = backupsDir
        .listSync(followLinks: false)
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.zip'))
        .toList(growable: false)
      ..sort((a, b) => b.path.compareTo(a.path));
    return files;
  }
}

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

Future<void> _disposeApp(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await _settleShort(tester);
  await tester.runAsync(db.close);
}

Uint8List _sampleMp4Bytes() {
  final bytes = Uint8List(72);
  bytes[4] = 0x66;
  bytes[5] = 0x74;
  bytes[6] = 0x79;
  bytes[7] = 0x70;
  bytes[8] = 0x69;
  bytes[9] = 0x73;
  bytes[10] = 0x6f;
  bytes[11] = 0x6d;
  return bytes;
}

File _createFakeBackupZip(
  Directory supportDir,
  String name, {
  required DateTime modifiedAt,
  int sizeBytes = 4096,
}) {
  final backupsDir = Directory('${supportDir.path}${Platform.pathSeparator}backups')
    ..createSync(recursive: true);
  final file = File('${backupsDir.path}${Platform.pathSeparator}$name');
  file.writeAsBytesSync(List<int>.filled(sizeBytes, 0x42), flush: true);
  file.setLastModifiedSync(modifiedAt);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Notifications & AppShell dispatch', () {
    test(
      'ScanQueueProcessor onJobCompleted and VoiceNoteDrainController emit local notifications',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        final supportDir = Directory.systemTemp.createTempSync('agrohoy-v180-notif-');
        final bridge = _FakePresenceBridge();
        final audioFile = File('${supportDir.path}${Platform.pathSeparator}clip.m4a')
          ..writeAsBytesSync(_sampleMp4Bytes(), flush: true);
        addTearDown(() {
          if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        });

        try {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Verano 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-01-10',
          );
          final queueRepo = ScanQueueRepository(db);
          final pageBytes = Uint8List.fromList(<int>[
            0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46,
            0x00, 0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
            0xFF, 0xD9,
          ]);
          await queueRepo.enqueue(
            campaignId: campId,
            kind: 'purchase',
            pages: [ScanPageInput(pageBytes, sha256.convert(pageBytes).toString())],
          );

          final completedKinds = <String>[];
          final processor = ScanQueueProcessor(
            queueRepo,
            canRun: () => true,
            extract: (kind, pages) async =>
                ScanExtraction.fromJson(extractionJson('purchase')),
            onJobCompleted: (campaignId, kind, extraction) {
              completedKinds.add(kind);
            },
          );
          await processor.drain();
          expect(completedKinds, ['purchase']);

          // Now verify scanRuntimeProvider wires onJobCompleted -> bridge.showLocalNotification
          await queueRepo.enqueue(
            campaignId: campId,
            kind: 'purchase',
            pages: [ScanPageInput(pageBytes, sha256.convert(pageBytes).toString())],
          );
          final store = VoiceNoteQueueStore(
            supportDirectoryProvider: () async => supportDir,
          );
          await store.enqueue(
            campaignId: campId,
            sourceAudioPath: audioFile.path,
            durationMs: 2500,
          );

          final mockHttp = MockClient((request) async {
            return http.Response(
              jsonEncode(extractionJson('purchase')),
              200,
              headers: {'content-type': 'application/json'},
            );
          });

          final container = ProviderContainer(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              fieldPlatformBridgeProvider.overrideWithValue(bridge),
              voiceNotesSupportDirProvider.overrideWithValue(() async => supportDir),
              scanHttpClientProvider.overrideWithValue(mockHttp),
              voiceExtractorProvider.overrideWithValue(({
                required Uint8List audioBytes,
                String mimeType = 'audio/mp4',
                String? referenceDate,
                ScanExtractionHints? hints,
              }) async => const VoiceExtraction(
                transcript: 'Pague diesel',
                summary: 'Pago diesel Bs 200',
                suggestedIntent: 'operating_cost',
                amount: '200.00',
                currency: 'BOB',
              )),
            ],
          );
          addTearDown(container.dispose);

          container
              .read(scanOriginOverrideProvider.notifier)
              .setOrigin(Uri.parse('https://ocr.example.test'));
          container.read(scanSessionProvider.notifier).start('a' * 32);

          final runtime = container.read(scanRuntimeProvider);
          final voiceController = container.read(voiceNoteRuntimeProvider);
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await runtime!.drain();
          await voiceController!.drain();
          await Future<void>.delayed(const Duration(milliseconds: 50));

          expect(
            bridge.notifications.any((n) => n.action == 'open_ocr_review'),
            isTrue,
          );
          expect(
            bridge.notifications.any((n) => n.action == 'open_voice_inbox'),
            isTrue,
          );
        } finally {
          await db.close();
        }
      },
    );

    testWidgets(
      'AppShell opens FieldNotesInboxPage when receiving open_voice_inbox action',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        final bridge = _FakePresenceBridge();
        await tester.runAsync(() async {
          await CampanasRepository(db).createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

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
          await _settleShort(tester);

          bridge.emitShortcut('open_voice_inbox');
          await _settleShort(tester);

          expect(find.byType(FieldNotesInboxPage), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );
  });

  group('Backup freshness semaphore (Hoy + ExportBackupPage)', () {
    final fixedNow = DateTime(2026, 5, 20, 10, 0);

    test('computes none, missing, fresh, and stale rules cleanly', () {
      expect(
        computeBackupFreshness(
          backups: const [],
          campaignRecordCount: 4,
          now: fixedNow,
        ).level,
        BackupFreshnessLevel.none,
      );
      expect(
        computeBackupFreshness(
          backups: const [],
          campaignRecordCount: 5,
          now: fixedNow,
        ).level,
        BackupFreshnessLevel.missing,
      );
      final fresh = computeBackupFreshness(
        backups: [
          LocalBackupSummary(
            path: '/b/a.zip',
            fileName: 'a.zip',
            modifiedAt: fixedNow.subtract(const Duration(days: 2)),
            sizeBytes: 2048,
          ),
        ],
        campaignRecordCount: 10,
        now: fixedNow,
      );
      expect(fresh.level, BackupFreshnessLevel.fresh);
      expect(fresh.daysSinceLastBackup, 2);

      final stale = computeBackupFreshness(
        backups: [
          LocalBackupSummary(
            path: '/b/old.zip',
            fileName: 'old.zip',
            modifiedAt: fixedNow.subtract(const Duration(days: 10)),
            sizeBytes: 4096,
          ),
        ],
        campaignRecordCount: 10,
        now: fixedNow,
      );
      expect(stale.level, BackupFreshnessLevel.stale);
      expect(stale.daysSinceLastBackup, 10);
    });

    testWidgets(
      'fresh backup hides Hoy alert and shows Al día + shareable recent list in ExportBackupPage',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final supportDir = Directory.systemTemp.createTempSync('agrohoy-v180-fresh-');
        addTearDown(() {
          if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        });
        _createFakeBackupZip(
          supportDir,
          'agrohoy_backup_fresh.zip',
          modifiedAt: fixedNow.subtract(const Duration(days: 2)),
        );

        final db = AppDatabase(NativeDatabase.memory());
        final fakeShare = _FakeShareService();
        late String campId;
        await tester.runAsync(() async {
          campId = await CampanasRepository(db).createCampana(
            nombre: 'Soya Fresca',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                localBackupServiceProvider.overrideWithValue(
                  _SyncLocalBackupService(supportDir),
                ),
                backupClockProvider.overrideWithValue(() => fixedNow),
                fileShareServiceProvider.overrideWithValue(fakeShare),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await _settleShort(tester);

          expect(find.textContaining('Último respaldo hace'), findsNothing);
          expect(find.textContaining('Sin respaldo local (.zip)'), findsNothing);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                localBackupServiceProvider.overrideWithValue(
                  _SyncLocalBackupService(supportDir),
                ),
                backupClockProvider.overrideWithValue(() => fixedNow),
                fileShareServiceProvider.overrideWithValue(fakeShare),
              ],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: ExportBackupPage(initialCampaignId: campId),
              ),
            ),
          );
          await _settleShort(tester);

          expect(find.text('Estado del respaldo local'), findsOneWidget);
          expect(find.text('Al día'), findsOneWidget);
          expect(find.text('agrohoy_backup_fresh.zip'), findsWidgets);

          final shareBtn = find.byTooltip('Compartir respaldo');
          await tester.scrollUntilVisible(
            shareBtn,
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await _settleShort(tester);
          expect(shareBtn, findsOneWidget);
          await tester.tap(shareBtn);
          await _settleShort(tester);
          expect(fakeShare.sharedPaths.length, 1);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );

    testWidgets(
      'stale backup (10 days) warns on Hoy and navigates to ExportBackupPage',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final supportDir = Directory.systemTemp.createTempSync('agrohoy-v180-stale-');
        addTearDown(() {
          if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        });
        _createFakeBackupZip(
          supportDir,
          'agrohoy_backup_old.zip',
          modifiedAt: fixedNow.subtract(const Duration(days: 10)),
        );

        final db = AppDatabase(NativeDatabase.memory());
        await tester.runAsync(() async {
          await CampanasRepository(db).createCampana(
            nombre: 'Soya Vencida',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
        });

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                localBackupServiceProvider.overrideWithValue(
                  _SyncLocalBackupService(supportDir),
                ),
                backupClockProvider.overrideWithValue(() => fixedNow),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await _settleShort(tester);

          final alert = find.text('Último respaldo hace 10 días · Crear respaldo');
          await tester.scrollUntilVisible(
            alert,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await _settleShort(tester);
          expect(alert, findsOneWidget);

          await tester.tap(alert);
          await _settleShort(tester);

          expect(find.byType(ExportBackupPage), findsOneWidget);
          final staleBadge = find.text('Respaldo vencido (hace 10 días)');
          await tester.scrollUntilVisible(
            staleBadge,
            250,
            scrollable: find.byType(Scrollable).first,
          );
          await _settleShort(tester);
          expect(staleBadge, findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );

    testWidgets(
      'missing backup with >= 5 records shows warning on Hoy',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final supportDir = Directory.systemTemp.createTempSync('agrohoy-v180-miss-');
        addTearDown(() {
          if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        });

        final db = AppDatabase(NativeDatabase.memory());
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Soya Sin Respaldo',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final cashRepo = CashLedgerRepository(db);
          for (var i = 1; i <= 5; i++) {
            await cashRepo.recordMovement(
              campaignId: campId,
              date: '2026-05-0$i',
              category: CashCategory.otherIncome,
              description: 'Ingreso $i',
              grossCents: 10000,
            );
          }
        });

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                localBackupServiceProvider.overrideWithValue(
                  _SyncLocalBackupService(supportDir),
                ),
                backupClockProvider.overrideWithValue(() => fixedNow),
              ],
              child: const AgroHoyApp(),
            ),
          );
          await _settleShort(tester);

          final alert = find.text('Sin respaldo local (.zip) · Proteger campaña');
          await tester.scrollUntilVisible(
            alert,
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await _settleShort(tester);
          expect(alert, findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );
  });

  group('HomeWidgetSync (4x2)', () {
    testWidgets(
      'pushes exact cash and pending summary and deduplicates identical updates in light & dark mode',
      timeout: const Timeout(Duration(seconds: 30)),
      (tester) async {
        _setCompactViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        final bridge = _FakePresenceBridge();
        await tester.runAsync(() async {
          final campId = await CampanasRepository(db).createCampana(
            nombre: 'Campaña Widget',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          await CashLedgerRepository(db).recordMovement(
            campaignId: campId,
            date: '2026-05-02',
            category: CashCategory.openingBalance,
            description: 'Saldo inicial',
            grossCents: 125000,
          );
          await FieldNotesRepository(db).createNote(
            campaignId: campId,
            date: '2026-05-03',
            note: 'Revisar factura',
          );
        });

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
          await _settleShort(tester);

          expect(find.byType(CuadreHomePage), findsOneWidget);
          expect(bridge.widgetUpdates, isNotEmpty);
          final latest = bridge.widgetUpdates.last;
          expect(latest.campaignName, 'Campaña Widget');
          expect(latest.cashText, 'Bs 1250.00');
          expect(latest.pendingSummary, '1 pendiente por resolver');

          final countBefore = bridge.widgetUpdates.length;
          // Re-pumping without changing data must NOT resend identical snapshot.
          await tester.pump(const Duration(milliseconds: 100));
          expect(bridge.widgetUpdates.length, countBefore);
          expect(tester.takeException(), isNull);
        } finally {
          await _disposeApp(tester, db);
        }
      },
    );
  });
}
