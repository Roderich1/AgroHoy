import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_ledger_page.dart';
import 'package:agrohoy/features/caja_comun/presentation/cash_movement_form_sheet.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_cost_form_sheet.dart';
import 'package:agrohoy/features/costos_operativos/presentation/operating_costs_page.dart';
import 'package:agrohoy/features/ocr/data/ocr_settings_store.dart';
import 'package:agrohoy/features/ocr/data/scan_queue_repository.dart';
import 'package:agrohoy/features/ocr/domain/scan_extraction.dart';
import 'package:agrohoy/features/ocr/presentation/scan_queue_sheet.dart';
import 'package:agrohoy/features/ocr/presentation/scan_review_evidence.dart';
import 'package:agrohoy/features/ocr/presentation/scan_runtime.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart' as sqlite;

Map<String, Object?> _quickExpenseJson({
  String? number = 'R-45',
  String? supplier = 'Transportes Sur',
  String? date = '2026-06-12',
  String? currency = 'BOB',
  String? exchangeRate,
  String? total = '1200.00',
  String? notes = 'Flete soya',
  List<Map<String, String?>>? lines,
  List<String> uncertain = const <String>[],
}) {
  return {
    'kind': 'quick_expense',
    'header': {
      for (final key in ScanExtraction.headerKeys) key: null,
      'number': number,
      'supplier': supplier,
      'date': date,
      'currency': currency,
      'exchangeRate': exchangeRate,
      'total': total,
      'notes': notes,
    },
    'lines':
        lines ??
        <Map<String, String?>>[
          {
            for (final key in ScanExtraction.lineKeys) key: null,
            'label': 'Flete grano',
            'quantity': '12',
            'unitPrice': '100',
            'subtotal': '1200.00',
            'currency': currency,
          },
        ],
    'uncertain': uncertain,
  };
}

Uint8List _tinyJpeg() =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 8)));

ScanPageInput _page(String letter) =>
    ScanPageInput(_tinyJpeg(), List.filled(64, letter).join());

void main() {
  group('ScanExtraction quick_expense audit', () {
    test('total-only receipt with empty lines passes without warnings', () {
      final extraction = ScanExtraction.fromJson(
        _quickExpenseJson(
          total: '450.75',
          lines: const <Map<String, String?>>[],
        ),
      );
      expect(extraction.audit(), isEmpty);
    });

    test('itemized receipt validates exact line math and flags mismatches', () {
      final valid = ScanExtraction.fromJson(_quickExpenseJson());
      expect(valid.audit(), isEmpty);

      final mismatched = ScanExtraction.fromJson(
        _quickExpenseJson(
          total: '1250.00',
          lines: [
            {
              for (final key in ScanExtraction.lineKeys) key: null,
              'label': 'Flete grano',
              'quantity': '12',
              'unitPrice': '100',
              'subtotal': '1199.00',
              'currency': 'BOB',
            },
          ],
        ),
      );
      final warnings = mismatched.audit();
      expect(warnings.keys, containsAll(['lines.0.subtotal', 'header.total']));
    });

    test('USD receipt with exchange rate and mixed-currency lines audits exactly', () {
      final extraction = ScanExtraction.fromJson(
        _quickExpenseJson(
          currency: 'USD',
          exchangeRate: '6.96',
          total: '200.00',
          lines: [
            {
              for (final key in ScanExtraction.lineKeys) key: null,
              'label': 'Cosecha',
              'quantity': '1',
              'unitPrice': '100',
              'subtotal': '100.00',
              'currency': 'USD',
            },
            {
              for (final key in ScanExtraction.lineKeys) key: null,
              'label': 'Diésel local',
              'quantity': '1',
              'unitPrice': '696',
              'subtotal': '696.00',
              'currency': 'BOB',
            },
          ],
        ),
      );
      expect(extraction.audit(), isEmpty);
    });
  });

  group('ScanQueueRepository quick_expense & v6->v7 migration', () {
    test('migrates real v6 scan_jobs table to v7 and enqueues quick_expense', () async {
      final dir = await Directory.systemTemp.createTemp('agrohoy-p125-ocr-v6-');
      addTearDown(() => dir.delete(recursive: true));
      final dbFile = File.fromUri(dir.uri.resolve('v6.sqlite'));
      final seed = AppDatabase(NativeDatabase(dbFile));
      try {
        await seed.customSelect('PRAGMA user_version').getSingle();
      } finally {
        await seed.close();
      }

      final raw = sqlite.sqlite3.open(dbFile.path);
      try {
        raw.execute('''
          PRAGMA foreign_keys = OFF;
          DROP TABLE IF EXISTS apuntes_campo;
          DROP TABLE IF EXISTS arrastres_saldos_socios;
          DROP TABLE scan_jobs;
          DROP TABLE caja_movimientos;
          DROP TABLE costos_operativos;
        ''');
        raw.execute(
          File('test/fixtures/phase125_v6_tables.sql').readAsStringSync(),
        );
        raw.execute('''
          INSERT INTO campanas (id, nombre, estado, fecha_inicio)
            VALUES ('camp-v6', 'Verano 2026', 'ACTIVA', '2026-01-01');
          PRAGMA user_version = 6;
        ''');
      } finally {
        raw.close();
      }

      final db = AppDatabase(NativeDatabase(dbFile));
      try {
        final version = await db
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(version.read<int>('user_version'), 12);
        final queue = ScanQueueRepository(db);
        final id = await queue.enqueue(
          campaignId: 'camp-v6',
          kind: 'quick_expense',
          pages: [_page('c')],
        );
        final job = await queue.getJob(id);
        expect(job?.kind, 'quick_expense');
        expect(job?.state, ScanJobStates.pending);
      } finally {
        await db.close();
      }
    });

    test('confirm commits atomically to OperatingCostsRepository and CashLedgerRepository and rolls back on failure', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final campaigns = CampanasRepository(db);
      final campaignId = await campaigns.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final otherCampaignId = await campaigns.createCampana(
        nombre: 'Otra campaña',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-06-01',
      );
      final producerId = await campaigns.createProductor(nombre: 'Ana');
      await campaigns.createLote(
        campanaId: campaignId,
        productorId: producerId,
        nombreLote: 'Norte',
        hectareasScale2: 1000,
      );
      await campaigns.createLote(
        campanaId: otherCampaignId,
        productorId: producerId,
        nombreLote: 'Sur',
        hectareasScale2: 1000,
      );

      final queue = ScanQueueRepository(db);
      final costRepo = OperatingCostsRepository(db);
      final cashRepo = CashLedgerRepository(db);

      Future<String> enqueueReady(String hash) async {
        final id = await queue.enqueue(
          campaignId: campaignId,
          kind: 'quick_expense',
          pages: [_page(hash)],
        );
        final claim = (await queue.claimNext())!;
        await queue.complete(claim, jsonEncode(_quickExpenseJson()));
        return id;
      }

      // 1. Confirm into OperatingCostsRepository
      final costJobId = await enqueueReady('a');
      final costId = await queue.confirm(
        costJobId,
        () => costRepo.save(
          OperatingCostDraft(
            campaignId: campaignId,
            date: '2026-06-12',
            kind: OperatingCostKind.grainFreight,
            detail: 'Flete OCR',
            quantityScale4: 120000,
            originalUnitPriceScale4: 1000000,
            allocationBasis: OperatingAllocationBasis.direct,
            producerIds: {producerId},
          ),
        ),
      );
      final costJob = (await queue.getJob(costJobId))!;
      expect(costJob.state, ScanJobStates.confirmed);
      expect(costJob.recordId, costId);

      // 2. Confirm into CashLedgerRepository
      final cashJobId = await enqueueReady('b');
      final movementId = await queue.confirm(
        cashJobId,
        () => cashRepo.recordMovement(
          campaignId: campaignId,
          category: CashCategory.agriculturalExpense,
          date: '2026-06-12',
          description: 'Flete OCR caja',
          grossCents: 120000,
        ),
      );
      final cashJob = (await queue.getJob(cashJobId))!;
      expect(cashJob.state, ScanJobStates.confirmed);
      expect(cashJob.recordId, movementId);

      // 3. Rollback on injected exception & reject wrong-campaign record
      final failJobId = await enqueueReady('d');
      await expectLater(
        queue.confirm(failJobId, () async {
          await cashRepo.recordMovement(
            campaignId: campaignId,
            category: CashCategory.agriculturalExpense,
            date: '2026-06-12',
            description: 'Debe revertirse',
            grossCents: 5000,
          );
          throw StateError('Fallo simulado');
        }),
        throwsStateError,
      );
      expect((await queue.getJob(failJobId))?.state, ScanJobStates.review);
      expect((await cashRepo.getSnapshot(campaignId)).entries, hasLength(1));

      await expectLater(
        queue.confirm(
          failJobId,
          () => cashRepo.recordMovement(
            campaignId: otherCampaignId,
            category: CashCategory.agriculturalExpense,
            date: '2026-06-12',
            description: 'Campaña incorrecta',
            grossCents: 5000,
          ),
        ),
        throwsA(
          isA<ScanQueueException>().having(
            (e) => e.code,
            'code',
            'invalid_record',
          ),
        ),
      );
      expect((await queue.getJob(failJobId))?.state, ScanJobStates.review);
      expect((await cashRepo.getSnapshot(otherCampaignId)).entries, isEmpty);
    });
  });

  group('OCR connection config & quick_expense UI flows at 360px', () {
    void setMobileViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
    }

    Future<void> disposeWidget(WidgetTester tester, AppDatabase db) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
      tester.view.reset();
    }

    testWidgets(
      'ScanQueueSheet validates HTTPS origin, updates session in memory, and disconnects',
      (tester) async {
        setMobileViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        final tempDir = Directory.systemTemp.createTempSync('agrohoy-p125-ocr-');
        addTearDown(() {
          if (tempDir.existsSync()) {
            tempDir.deleteSync(recursive: true);
          }
        });
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            ocrSettingsSupportDirProvider.overrideWithValue(
              () async => tempDir,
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
                    kind: 'quick_expense',
                    onReview: (_, _) async => false,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Solo offline (en cola)'), findsOneWidget);
          final configBtn = find.widgetWithText(
            OutlinedButton,
            'Configurar conexión OCR',
          );
          expect(tester.getSize(configBtn).height, greaterThanOrEqualTo(48));
          await tester.tap(configBtn);
          await tester.pumpAndSettle();

          // Reject non-HTTPS URL cleanly
          await tester.enterText(
            find.widgetWithText(TextField, 'URL HTTPS del servidor OCR'),
            'http://insecure.example.com',
          );
          await tester.enterText(
            find.widgetWithText(TextField, 'Token de operador del servidor OCR'),
            'fixture-session-token-12345678901234567890',
          );
          await tester.tap(
            find.widgetWithText(FilledButton, 'Guardar y conectar'),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('URL HTTPS válida'), findsOneWidget);

          // Accept valid HTTPS origin + session token
          await tester.enterText(
            find.widgetWithText(TextField, 'URL HTTPS del servidor OCR'),
            'https://ocr.agrohoy.test',
          );
          await tester.tap(
            find.widgetWithText(FilledButton, 'Guardar y conectar'),
          );
          await tester.pumpAndSettle();

          expect(find.text('Conectado'), findsOneWidget);
          expect(find.text('Servidor OCR: ocr.agrohoy.test'), findsOneWidget);
          expect(
            container.read(scanOriginProvider)?.host,
            'ocr.agrohoy.test',
          );
          expect(container.read(scanSessionProvider), isNotNull);

          // Disconnect clears in-memory session token
          await tester.tap(find.widgetWithText(TextButton, 'Desconectar'));
          await tester.pumpAndSettle();
          expect(find.text('Solo offline (en cola)'), findsOneWidget);
          expect(container.read(scanSessionProvider), isNull);
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, db);
        }
      },
    );

    testWidgets(
      'quick_expense scan confirms into OperatingCostFormSheet and CashMovementFormSheet atomically',
      (tester) async {
        setMobileViewport(tester);
        final db = AppDatabase(NativeDatabase.memory());
        try {
          late String campaignId;
          late String jobCostId;
          late String jobCashId;

          await tester.runAsync(() async {
            final campaigns = CampanasRepository(db);
            campaignId = await campaigns.createCampana(
              nombre: 'Invierno 2026',
              estado: CampanaEstados.activa,
              fechaInicio: '2026-05-01',
            );
            final producer = await campaigns.createProductor(nombre: 'Ana');
            await campaigns.createLote(
              campanaId: campaignId,
              productorId: producer,
              nombreLote: 'Lote 1',
              hectareasScale2: 1000,
            );
            final queue = ScanQueueRepository(db);
            jobCostId = await queue.enqueue(
              campaignId: campaignId,
              kind: 'quick_expense',
              pages: [_page('1')],
            );
            final claim1 = (await queue.claimNext())!;
            await queue.complete(
              claim1,
              jsonEncode(_quickExpenseJson(notes: 'Flete OCR costo')),
            );

            jobCashId = await queue.enqueue(
              campaignId: campaignId,
              kind: 'quick_expense',
              pages: [_page('2')],
            );
            final claim2 = (await queue.claimNext())!;
            await queue.complete(
              claim2,
              jsonEncode(
                _quickExpenseJson(
                  supplier: 'Estación Sur',
                  total: '350.00',
                  notes: 'Diésel OCR caja',
                  lines: const <Map<String, String?>>[],
                ),
              ),
            );
          });

          // 1. From OperatingCostsPage -> save as Operating Cost
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: OperatingCostsPage(initialCampaignId: campaignId),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Escanear gasto rápido'));
          await tester.pumpAndSettle();
          final reviewBadge = find.text('Listo para revisar').first;
          await tester.ensureVisible(reviewBadge);
          await tester.pumpAndSettle();
          await tester.tap(reviewBadge);
          await tester.pumpAndSettle();

          expect(find.byType(ScanReviewEvidence), findsOneWidget);
          await tester.tap(
            find.widgetWithText(FilledButton, 'Guardar como Costo Operativo'),
          );
          await tester.pumpAndSettle();

          expect(find.byType(OperatingCostFormSheet), findsOneWidget);
          expect(find.byType(ScanReviewEvidence), findsOneWidget);
          final saveCost = find.widgetWithText(FilledButton, 'Guardar costo');
          await tester.ensureVisible(saveCost);
          await tester.pumpAndSettle();
          await tester.tap(saveCost);
          await tester.pumpAndSettle();

          // Close the queue sheet and unmount cleanly before opening CashLedgerPage
          await tester.tap(find.byTooltip('Cerrar'));
          await tester.pumpAndSettle();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();

          // 2. From CashLedgerPage -> save as Cash Movement
          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: CashLedgerPage(initialCampaignId: campaignId),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Escanear gasto rápido'));
          await tester.pumpAndSettle();
          final cashReviewBadge = find.text('Listo para revisar').first;
          await tester.ensureVisible(cashReviewBadge);
          await tester.pumpAndSettle();
          await tester.tap(cashReviewBadge);
          await tester.pumpAndSettle();

          await tester.tap(
            find.widgetWithText(FilledButton, 'Guardar como Movimiento de Caja'),
          );
          await tester.pumpAndSettle();

          expect(find.byType(CashMovementFormSheet), findsOneWidget);
          expect(find.byType(ScanReviewEvidence), findsOneWidget);
          final saveMove = find.widgetWithText(
            FilledButton,
            'Guardar movimiento',
          );
          await tester.ensureVisible(saveMove);
          await tester.pumpAndSettle();
          await tester.tap(saveMove);
          await tester.pumpAndSettle();

          late ScanJob? costJob;
          late ScanJob? cashJob;
          await tester.runAsync(() async {
            final queue = ScanQueueRepository(db);
            costJob = await queue.getJob(jobCostId);
            cashJob = await queue.getJob(jobCashId);
          });
          expect(
            {costJob?.state, cashJob?.state},
            everyElement(ScanJobStates.confirmed),
          );
          expect(costJob?.recordId, isNotNull);
          expect(cashJob?.recordId, isNotNull);
          expect(tester.takeException(), isNull);
        } finally {
          await disposeWidget(tester, db);
        }
      },
    );
  });
}
