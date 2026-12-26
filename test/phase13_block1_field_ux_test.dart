import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:agrohoy/core/widgets/collapsible_details_section.dart';
import 'package:agrohoy/core/widgets/field_date_chips.dart';
import 'package:agrohoy/features/apuntes/data/field_notes_repository.dart';
import 'package:agrohoy/features/apuntes/presentation/field_notes_inbox_page.dart';
import 'package:agrohoy/features/apuntes/presentation/quick_note_sheet.dart';
import 'package:agrohoy/features/caja_comun/data/cash_ledger_repository.dart';
import 'package:agrohoy/features/caja_comun/domain/cash_ledger.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/costos_operativos/data/operating_costs_repository.dart';
import 'package:agrohoy/features/costos_operativos/domain/operating_cost_models.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Drift v8 migration & field_note_photos backup', () {
    test('migrates v1 and v7 databases to v8 preserving records', () async {
      final dir = await Directory.systemTemp.createTemp('agrohoy-p13-v8-');
      addTearDown(() => dir.delete(recursive: true));

      // v1 -> v8
      final v1File = File.fromUri(dir.uri.resolve('v1.sqlite'));
      final v1Db = AppDatabase(
        NativeDatabase(
          v1File,
          setup: (raw) {
            raw.execute(File('test/fixtures/schema_v1.sql').readAsStringSync());
            raw.execute('''
              INSERT INTO campanas (id, nombre, estado, fecha_inicio)
                VALUES ('c1', 'V1 Camp', 'ACTIVA', '2025-05-01');
              PRAGMA user_version = 1;
            ''');
          },
        ),
      );
      try {
        final v = await v1Db.customSelect('PRAGMA user_version').getSingle();
        expect(v.read<int>('user_version'), 12);
        expect((await v1Db.select(v1Db.campanas).getSingle()).nombre, 'V1 Camp');
        expect(await v1Db.select(v1Db.apuntesCampo).get(), isEmpty);
      } finally {
        await v1Db.close();
      }

      // v7 -> v8 (seed real v8, downgrade table & user_version to 7, reopen)
      final v7File = File.fromUri(dir.uri.resolve('v7.sqlite'));
      final seed = AppDatabase(NativeDatabase(v7File));
      try {
        await CampanasRepository(seed).createCampana(
          nombre: 'V7 Camp',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
      } finally {
        await seed.close();
      }

      final raw = sqlite.sqlite3.open(v7File.path);
      try {
        raw.execute('''
          DROP TABLE IF EXISTS apuntes_campo;
          PRAGMA user_version = 7;
        ''');
      } finally {
        raw.close();
      }

      final migrated = AppDatabase(NativeDatabase(v7File));
      try {
        final v = await migrated.customSelect('PRAGMA user_version').getSingle();
        expect(v.read<int>('user_version'), 12);
        expect(
          (await migrated.select(migrated.campanas).getSingle()).nombre,
          'V7 Camp',
        );
        expect(await migrated.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      } finally {
        await migrated.close();
      }
    });

    test('LocalBackupService backs up and rebases field_note_photos', () async {
      final root = await Directory.systemTemp.createTemp('agrohoy-p13-bk-');
      addTearDown(() => root.delete(recursive: true));
      final sourceDir = Directory.fromUri(root.uri.resolve('src/'));
      final targetDir = Directory.fromUri(root.uri.resolve('dst/'));
      final photoDir = Directory.fromUri(
        sourceDir.uri.resolve('field_note_photos/'),
      );
      await photoDir.create(recursive: true);
      final photoFile = File.fromUri(photoDir.uri.resolve('nota-1.jpg'));
      await photoFile.writeAsBytes([0xff, 0xd8, 0xff, 0xd9]);

      final db = AppDatabase(
        NativeDatabase(File.fromUri(sourceDir.uri.resolve('agrohoy.sqlite'))),
      );
      final backupSrc = LocalBackupService(
        supportDirectoryProvider: () async => sourceDir,
      );
      late File zip;
      try {
        final campId = await CampanasRepository(db).createCampana(
          nombre: 'Invierno 2026',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        await FieldNotesRepository(db).createNote(
          campaignId: campId,
          date: '2026-06-01',
          note: 'Flete rápido',
          estimatedAmountCents: 35000,
          photoPath: photoFile.path,
        );
        final exported = await backupSrc.createBackupZip(db: db);
        zip = File(exported.zipPath);
        expect(exported.photoCount, 1);
      } finally {
        await db.close();
      }

      final backupDst = LocalBackupService(
        supportDirectoryProvider: () async => targetDir,
      );
      final validation = await backupDst.validateBackupZip(zip);
      expect(validation.isValid, isTrue);
      expect(validation.schemaVersion, 12);
      await backupDst.restoreFromBackupZip(
        zipFile: zip,
        closeActiveDatabase: () async {},
      );

      final restoredDb = AppDatabase(
        NativeDatabase(
          File.fromUri(
            targetDir.uri.resolve(LocalBackupService.databaseFileName),
          ),
        ),
      );
      try {
        final notes = await restoredDb.select(restoredDb.apuntesCampo).get();
        expect(notes, hasLength(1));
        expect(notes.single.fotoUrl, isNotNull);
        expect(File(notes.single.fotoUrl!).existsSync(), isTrue);
        expect(
          notes.single.fotoUrl!.replaceAll('\\', '/'),
          contains('/dst/field_note_photos/nota-1.jpg'),
        );
      } finally {
        await restoredDb.close();
      }
    });
  });

  group('FieldDateChips & CollapsibleDetailsSection', () {
    testWidgets('selects Hoy, Ayer, and toggles CollapsibleDetailsSection', (
      tester,
    ) async {
      final controller = TextEditingController(text: '2026-06-01');
      addTearDown(controller.dispose);
      final fixedNow = DateTime(2026, 6, 15);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  FieldDateChips(
                    controller: controller,
                    clock: () => fixedNow,
                  ),
                  const SizedBox(height: 12),
                  const CollapsibleDetailsSection(
                    children: [Text('Detalle opcional visible')],
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Hoy'));
      await tester.pumpAndSettle();
      expect(controller.text, '2026-06-15');

      await tester.tap(find.text('Ayer'));
      await tester.pumpAndSettle();
      expect(controller.text, '2026-06-14');

      expect(find.text('Detalle opcional visible'), findsNothing);
      await tester.tap(find.text('+ Más detalles'));
      await tester.pumpAndSettle();
      expect(find.text('Detalle opcional visible'), findsOneWidget);
    });
  });

  group('FieldNotesRepository & UI conversion flows', () {
    test('enforces single conversion, discard, and closed campaign guard', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final campaigns = CampanasRepository(db);
      final campId = await campaigns.createCampana(
        nombre: 'Invierno 2026',
        estado: CampanaEstados.activa,
        fechaInicio: '2026-05-01',
      );
      final closedId = await campaigns.createCampana(
        nombre: 'Cerrada 2025',
        estado: CampanaEstados.cerrada,
        fechaInicio: '2025-05-01',
      );
      final prodId = await campaigns.createProductor(nombre: 'Ana');
      await campaigns.createLote(
        campanaId: campId,
        productorId: prodId,
        nombreLote: 'Lote 1',
        hectareasScale2: 1000,
      );
      final repo = FieldNotesRepository(db);

      await expectLater(
        repo.createNote(
          campaignId: closedId,
          date: '2025-06-01',
          note: 'Bloqueado',
        ),
        throwsStateError,
      );

      final n1 = await repo.createNote(
        campaignId: campId,
        date: '2026-06-10',
        note: 'Pago chofer',
        estimatedAmountCents: 25000,
      );
      final costId = await repo.convertNote(
        noteId: n1,
        destinationType: FieldNoteDestinations.costoOperativo,
        saveDestination: () => OperatingCostsRepository(db).save(
          OperatingCostDraft(
            campaignId: campId,
            date: '2026-06-10',
            kind: OperatingCostKind.grainFreight,
            detail: 'Pago chofer',
            recordingMode: OperatingCostRecordingMode.directAmount,
            originalUnitPriceScale4: 2500000,
            allocationBasis: OperatingAllocationBasis.direct,
            producerIds: {prodId},
          ),
        ),
      );
      expect(costId, isNotEmpty);
      await expectLater(
        repo.convertNote(
          noteId: n1,
          destinationType: FieldNoteDestinations.caja,
          saveDestination: () => CashLedgerRepository(db).recordMovement(
            campaignId: campId,
            category: CashCategory.agriculturalExpense,
            date: '2026-06-10',
            description: 'Doble intento',
            grossCents: 25000,
          ),
        ),
        throwsStateError,
      );

      final n2 = await repo.createNote(
        campaignId: campId,
        date: '2026-06-11',
        note: 'Para caja',
        estimatedAmountCents: 10000,
      );
      await repo.convertNote(
        noteId: n2,
        destinationType: FieldNoteDestinations.caja,
        saveDestination: () => CashLedgerRepository(db).recordMovement(
          campaignId: campId,
          category: CashCategory.agriculturalExpense,
          date: '2026-06-11',
          description: 'Para caja',
          grossCents: 10000,
        ),
      );

      final n3 = await repo.createNote(
        campaignId: campId,
        date: '2026-06-12',
        note: 'Para compra',
      );
      final compras = ComprasRepository(db);
      final supplierId = await compras.createSupplier(name: 'Prov');
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: 'prod-1',
              nombreCanonico: 'Glifosato',
              unidad: 'L',
              categoria: 'HERBICIDA',
            ),
          );
      await repo.convertNote(
        noteId: n3,
        destinationType: FieldNoteDestinations.compra,
        saveDestination: () async => (await compras.createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-1',
            date: '2026-06-12',
            declaredCents: 8000,
            lines: const [
              PurchaseLineDraft(
                productId: 'prod-1',
                quantity: 10000,
                unitPriceOriginal: 800000,
              ),
            ],
          ),
        )).noteId,
      );

      final n4 = await repo.createNote(
        campaignId: campId,
        date: '2026-06-13',
        note: 'Descartar',
      );
      await repo.discardNote(n4);
      expect(await repo.watchPendingNotes(campId).first, isEmpty);
    });

    testWidgets(
      'creates quick note and converts it to Operating Cost and Cash at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        final db = AppDatabase(NativeDatabase.memory());
        try {
          late String campId;
          await tester.runAsync(() async {
            final campaigns = CampanasRepository(db);
            campId = await campaigns.createCampana(
              nombre: 'Invierno 2026',
              estado: CampanaEstados.activa,
              fechaInicio: '2026-05-01',
            );
            final prodId = await campaigns.createProductor(nombre: 'Ana');
            await campaigns.createLote(
              campanaId: campId,
              productorId: prodId,
              nombreLote: 'Lote 1',
              hectareasScale2: 1000,
            );
          });

          await tester.pumpWidget(
            ProviderScope(
              overrides: [appDatabaseProvider.overrideWithValue(db)],
              child: MaterialApp(
                theme: AppTheme.light(),
                home: FieldNotesInboxPage(initialCampaignId: campId),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Create first quick note -> Operating Cost
          await tester.tap(
            find.widgetWithText(FloatingActionButton, 'Nuevo apunte'),
          );
          await tester.pumpAndSettle();
          expect(find.byType(QuickNoteSheet), findsOneWidget);
          await tester.enterText(
            find.widgetWithText(TextFormField, '¿Qué pasó?'),
            'Flete rápido 1',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Monto estimado en Bs (opcional)'),
            '450',
          );
          final saveBtn = find.widgetWithText(FilledButton, 'Guardar apunte');
          await tester.ensureVisible(saveBtn);
          await tester.tap(saveBtn);
          await tester.pumpAndSettle();

          expect(find.text('Flete rápido 1'), findsOneWidget);
          await tester.tap(find.text('→ Costo Operativo'));
          await tester.pumpAndSettle();
          final saveCost = find.widgetWithText(FilledButton, 'Guardar costo');
          await tester.ensureVisible(saveCost);
          await tester.tap(saveCost);
          await tester.pumpAndSettle();

          // Create second quick note -> Cash Movement
          await tester.tap(
            find.widgetWithText(FloatingActionButton, 'Nuevo apunte'),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextFormField, '¿Qué pasó?'),
            'Gasto menor caja',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Monto estimado en Bs (opcional)'),
            '120',
          );
          final saveBtn2 = find.widgetWithText(FilledButton, 'Guardar apunte');
          await tester.ensureVisible(saveBtn2);
          await tester.tap(saveBtn2);
          await tester.pumpAndSettle();

          await tester.tap(find.text('→ Caja Común'));
          await tester.pumpAndSettle();
          final saveMove = find.widgetWithText(
            FilledButton,
            'Guardar movimiento',
          );
          await tester.ensureVisible(saveMove);
          await tester.tap(saveMove);
          await tester.pumpAndSettle();

          expect(find.text('Todo al día'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.runAsync(() async {
            expect(
              await OperatingCostsRepository(db).watchEntries(campId).first,
              hasLength(1),
            );
            expect(
              (await CashLedgerRepository(db).getSnapshot(campId)).entries,
              hasLength(1),
            );
          });
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await tester.runAsync(db.close);
          tester.view.reset();
        }
      },
    );
  });
}
