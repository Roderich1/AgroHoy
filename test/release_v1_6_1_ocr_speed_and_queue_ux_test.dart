import 'dart:convert';
import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/ocr/data/ocr_settings_store.dart';
import 'package:agrohoy/features/ocr/data/scan_image_processor.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _tinyJpeg() =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: 24, height: 24)));

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
}

void main() {
  test(
    'OcrSettingsStore persists consentedHosts across clearToken and excludes file from backup zip',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      final supportDir = Directory.systemTemp.createTempSync(
        'agrohoy-v161-consent-',
      );
      final backupDir = Directory.systemTemp.createTempSync(
        'agrohoy-v161-backup-',
      );
      addTearDown(() async {
        await db.close();
        if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        if (backupDir.existsSync()) backupDir.deleteSync(recursive: true);
      });

      final store = OcrSettingsStore(
        supportDirectoryProvider: () async => supportDir,
      );
      await store.save(
        origin: Uri.parse('https://ocr.agrohoy.test'),
        token: 'fixture-token-12345678901234567890',
        rememberToken: true,
      );
      await store.markHostConsented('OCR.AgroHoy.Test');
      await store.markHostConsented('ocr.agrohoy.test');

      final loaded = await store.load();
      expect(loaded.consentedHosts, {'ocr.agrohoy.test'});
      expect(loaded.rememberToken, isTrue);

      await store.clearToken();
      final afterClear = await store.load();
      expect(afterClear.token, isNull);
      expect(afterClear.rememberToken, isFalse);
      expect(afterClear.origin?.host, 'ocr.agrohoy.test');
      expect(afterClear.consentedHosts, {'ocr.agrohoy.test'});

      final backupService = LocalBackupService(
        supportDirectoryProvider: () async => supportDir,
      );
      final result = await backupService.createBackupZip(
        db: db,
        outputDirectory: backupDir,
      );
      final archive = ZipDecoder().decodeBytes(
        await File(result.zipPath).readAsBytes(),
      );
      expect(
        archive.files.any((f) => f.name.contains(OcrSettingsStore.fileName)),
        isFalse,
      );
    },
  );

  test(
    'ScanQueueRepository preserves exact error codes, returns batch thumbnails, and purges only confirmed history',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final campaignId = await CampanasRepository(db).createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final queue = ScanQueueRepository(db);
      final jpeg = _tinyJpeg();
      final hashA = sha256.convert([1, ...jpeg]).toString();
      final hashB = sha256.convert([2, ...jpeg]).toString();
      final hashC = sha256.convert([3, ...jpeg]).toString();

      final pendingId = await queue.enqueue(
        campaignId: campaignId,
        kind: 'purchase',
        pages: [ScanPageInput(jpeg, hashA)],
      );
      final reviewId = await queue.enqueue(
        campaignId: campaignId,
        kind: 'purchase',
        pages: [ScanPageInput(jpeg, hashB)],
      );
      final errorId = await queue.enqueue(
        campaignId: campaignId,
        kind: 'purchase',
        pages: [ScanPageInput(jpeg, hashC)],
      );

      // Batch thumbnails in a single query.
      final thumbs = await queue.getFirstPageThumbnails([
        pendingId,
        reviewId,
        errorId,
      ]);
      expect(thumbs.keys.toSet(), {pendingId, reviewId, errorId});
      expect(thumbs[reviewId], equals(jpeg));
      expect(await queue.getFirstPageThumbnails(const []), isEmpty);

      // Claim & verify preserved public error codes.
      final c1 = (await queue.claimNext())!;
      expect(await queue.fail(c1, 'network'), isTrue);
      expect((await queue.getJob(c1.job.id))?.errorCode, 'network');

      final c2 = (await queue.claimNext())!;
      expect(await queue.fail(c2, 'invalid_extraction'), isTrue);
      expect(
        (await queue.getJob(c2.job.id))?.errorCode,
        'invalid_extraction',
      );

      final c3 = (await queue.claimNext())!;
      expect(await queue.fail(c3, 'timeout'), isTrue);
      expect((await queue.getJob(c3.job.id))?.errorCode, 'timeout');

      // Seed one CONFIRMED job with a page and move reviewId to LISTO_REVISION.
      final now = AppDatabase.nowMicros();
      final confirmedId = AppDatabase.newId();
      await db
          .into(db.scanJobs)
          .insert(
            ScanJobsCompanion.insert(
              id: confirmedId,
              campaignId: campaignId,
              kind: 'purchase',
              state: ScanJobStates.confirmed,
              recordId: const Value('note-1'),
              resultJson: const Value('{"kind":"purchase"}'),
              uploadConsentedAt: now,
              createdAt: now,
              updatedAt: now,
              availableAt: now,
            ),
          );
      await db
          .into(db.scanPages)
          .insert(
            ScanPagesCompanion.insert(
              jobId: confirmedId,
              pageIndex: 0,
              bytes: jpeg,
              sha256Hex: sha256.convert([9, ...jpeg]).toString(),
            ),
          );
      await (db.update(db.scanJobs)..where((r) => r.id.equals(reviewId))).write(
        const ScanJobsCompanion(
          state: Value(ScanJobStates.review),
          errorCode: Value(null),
          resultJson: Value('{"kind":"purchase"}'),
        ),
      );
      await (db.update(db.scanJobs)..where((r) => r.id.equals(pendingId)))
          .write(
            const ScanJobsCompanion(
              state: Value(ScanJobStates.pending),
              errorCode: Value(null),
              resultJson: Value(null),
            ),
          );

      final purged = await queue.purgeConfirmedHistory(
        campaignId: campaignId,
        kind: 'purchase',
      );
      expect(purged, 1);
      expect(await queue.getJob(confirmedId), isNull);
      expect(await queue.getPages(confirmedId), isEmpty);
      expect((await queue.getJob(reviewId))?.state, ScanJobStates.review);
      expect((await queue.getJob(pendingId))?.state, ScanJobStates.pending);
    },
  );

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets(
      'ScanQueueSheet renders thumbnails, human summaries, timeout error, purge dialog, and remembered consent (${brightness.name}) at 360x800',
      (tester) async {
        _setPhoneViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        final supportDir = Directory.systemTemp.createTempSync(
          'agrohoy-v161-sheet-${brightness.name}-',
        );
        addTearDown(() {
          if (supportDir.existsSync()) supportDir.deleteSync(recursive: true);
        });

        late String campaignId;
        late Uint8List jpeg;
        late String reviewId;
        late String confirmedId;
        await tester.runAsync(() async {
          jpeg = _tinyJpeg();
          campaignId = await CampanasRepository(db).createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final store = OcrSettingsStore(
            supportDirectoryProvider: () async => supportDir,
          );
          await store.save(
            origin: Uri.parse('https://ocr.agrohoy.test'),
            token: 'fixture-token-12345678901234567890',
            rememberToken: true,
            consentedHosts: {'ocr.agrohoy.test'},
          );

          final now = AppDatabase.nowMicros();
          reviewId = AppDatabase.newId();
          await db
              .into(db.scanJobs)
              .insert(
                ScanJobsCompanion.insert(
                  id: reviewId,
                  campaignId: campaignId,
                  kind: 'purchase',
                  state: ScanJobStates.review,
                  resultJson: Value(
                    jsonEncode({
                      'kind': 'purchase',
                      'header': {
                        for (final k in ScanExtraction.headerKeys) k: null,
                        'supplier': 'Agropecuaria Salinas',
                        'number': 'NV-88',
                        'currency': 'BOB',
                        'total': '450.00',
                      },
                      'lines': const [],
                      'uncertain': const [],
                    }),
                  ),
                  uploadConsentedAt: now + 2,
                  createdAt: now + 2,
                  updatedAt: now + 2,
                  availableAt: now + 2,
                ),
              );
          await db
              .into(db.scanPages)
              .insert(
                ScanPagesCompanion.insert(
                  jobId: reviewId,
                  pageIndex: 0,
                  bytes: jpeg,
                  sha256Hex: sha256.convert([10, ...jpeg]).toString(),
                ),
              );

          final errorId = AppDatabase.newId();
          await db
              .into(db.scanJobs)
              .insert(
                ScanJobsCompanion.insert(
                  id: errorId,
                  campaignId: campaignId,
                  kind: 'purchase',
                  state: ScanJobStates.error,
                  errorCode: const Value('timeout'),
                  uploadConsentedAt: now + 1,
                  createdAt: now + 1,
                  updatedAt: now + 1,
                  availableAt: now + 1,
                ),
              );

          confirmedId = AppDatabase.newId();
          await db
              .into(db.scanJobs)
              .insert(
                ScanJobsCompanion.insert(
                  id: confirmedId,
                  campaignId: campaignId,
                  kind: 'purchase',
                  state: ScanJobStates.confirmed,
                  recordId: const Value('note-99'),
                  resultJson: Value(
                    jsonEncode({
                      'kind': 'purchase',
                      'header': {
                        for (final k in ScanExtraction.headerKeys) k: null,
                        'supplier': 'Proveedor Histórico',
                        'total': '100.00',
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

        final seedPage = ProcessedScanImage(
          bytes: jpeg,
          width: 24,
          height: 24,
          sha256Hex: sha256.convert([42, ...jpeg]).toString(),
        );

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(db),
                ocrSettingsSupportDirProvider.overrideWithValue(
                  () async => supportDir,
                ),
                // Prevent background network attempts during widget test.
                scanRuntimeProvider.overrideWithValue(null),
              ],
              child: MaterialApp(
                theme: brightness == Brightness.light
                    ? AppTheme.light()
                    : AppTheme.dark(),
                home: Scaffold(
                  body: ScanQueueSheet(
                    campaignId: campaignId,
                    kind: 'purchase',
                    initialPages: [seedPage],
                    onReview: (_, _) async => false,
                  ),
                ),
              ),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pumpAndSettle();

          // Remembered host consent skips checkbox and enables submit button.
          expect(
            find.text('Envío autorizado para ocr.agrohoy.test'),
            findsOneWidget,
          );
          expect(find.byType(CheckboxListTile), findsNothing);
          final sendBtn = find.widgetWithText(
            FilledButton,
            'Enviar a escanear',
          );
          expect(sendBtn, findsOneWidget);
          expect(tester.widget<FilledButton>(sendBtn).onPressed, isNotNull);
          expect(tester.getSize(sendBtn).height, greaterThanOrEqualTo(48));

          // Rich review card with human summary and no UUID prefix.
          expect(find.text('Listo para revisar'), findsOneWidget);
          expect(
            find.textContaining('Agropecuaria Salinas · Nota NV-88 · Bs 450.00'),
            findsOneWidget,
          );
          expect(
            find.textContaining(RegExp(r'^Escaneo [0-9a-f]{8}')),
            findsNothing,
          );

          // Human timeout error message + retry button.
          expect(
            find.text('El servidor tardó demasiado. Intenta nuevamente.'),
            findsOneWidget,
          );
          expect(find.byTooltip('Reintentar'), findsOneWidget);

          // Clear confirmed history dialog.
          final clearBtn = find.widgetWithText(
            TextButton,
            'Limpiar confirmados',
          );
          await tester.ensureVisible(clearBtn);
          await tester.pumpAndSettle();
          expect(tester.getSize(clearBtn).height, greaterThanOrEqualTo(48));
          await tester.tap(clearBtn);
          await tester.pumpAndSettle();
          expect(find.text('¿Limpiar historial confirmado?'), findsOneWidget);
          await tester.tap(find.widgetWithText(FilledButton, 'Limpiar'));
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 80)),
          );
          await tester.pumpAndSettle();

          await tester.runAsync(() async {
            expect(await db.select(db.scanJobs).get(), hasLength(2));
            expect(
              (await (db.select(db.scanJobs)
                        ..where((r) => r.id.equals(confirmedId)))
                      .getSingleOrNull()),
              isNull,
            );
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
}
