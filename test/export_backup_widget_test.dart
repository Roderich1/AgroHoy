import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/core/database/database_provider.dart';
import 'package:agrohoy/features/aplicaciones/data/aplicaciones_repository.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/conciliacion/presentation/cuadre_home_page.dart';
import 'package:agrohoy/features/exportacion/data/backup_file_picker_service.dart';
import 'package:agrohoy/features/exportacion/data/excel_export_service.dart';
import 'package:agrohoy/features/exportacion/data/file_share_service.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/data/pdf_export_service.dart';
import 'package:agrohoy/features/exportacion/presentation/export_backup_page.dart';
import 'package:agrohoy/features/exportacion/presentation/exportacion_providers.dart';
import 'package:agrohoy/features/inventario/data/inventario_repository.dart';
import 'package:agrohoy/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeShareService extends FileShareService {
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

class _FakeBackupFilePicker extends BackupFilePickerService {
  String? nextPath;

  @override
  Future<String?> pickBackupZipPath() async => nextPath;
}

void main() {
  const narrowSize = Size(360, 800);

  Future<void> scrollAndTap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> pumpUntilFound(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 100; i++) {
      if (finder.evaluate().isNotEmpty) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (i % 10 == 5) {
        final listView = find.byType(ListView);
        if (listView.evaluate().isNotEmpty) {
          await tester.drag(listView.first, const Offset(0, 400));
          await tester.pump();
        }
      }
    }
    fail('Timed out waiting for $finder');
  }

  Future<void> disposeAppAndDb(WidgetTester tester, AppDatabase db) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(db.close);
    tester.view.reset();
  }

  testWidgets(
    'navigates from CuadreHomePage to ExportBackupPage at 360px, exports producer Excel/PDF, campaign Excel, creates local backup zip, and triggers share',
    (WidgetTester tester) async {
      final tempDir = Directory.systemTemp.createTempSync('agrohoy_exp_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final db = AppDatabase(NativeDatabase.memory());
      final fakeShare = _FakeShareService();
      final fakePicker = _FakeBackupFilePicker();

      try {
        await tester.runAsync(() async {
          final campanasRepo = CampanasRepository(db);
          final catalogoRepo = CatalogoRepository(db);
          final inventarioRepo = InventarioRepository(db);
          final aplicacionesRepo = AplicacionesRepository(db);

          final campId = await campanasRepo.createCampana(
            nombre: 'Invierno 2026',
            estado: CampanaEstados.activa,
            fechaInicio: '2026-05-01',
          );
          final prodId = await campanasRepo.createProductor(
            nombre: 'Carlos Mendoza',
          );
          final plotId = await campanasRepo.createLote(
            campanaId: campId,
            productorId: prodId,
            nombreLote: 'Principal',
            hectareasScale2: 2500,
          );
          final glifoId = await catalogoRepo.createProducto(
            nombreCanonico: 'Glifosato 480 SL',
            unidad: 'L',
            categoria: 'HERBICIDA',
          );
          await inventarioRepo.createInitialBalance(
            campaignId: campId,
            productId: glifoId,
            quantity: 250000,
            unitCost: 800000,
            date: '2026-05-01',
          );
          await aplicacionesRepo.createApplication(
            ApplicationDraft(
              campaignId: campId,
              plotId: plotId,
              stageOrder: 1,
              stageName: 'Herbicida',
              area: 2500,
              date: '2026-05-03',
              items: [
                ApplicationItemDraft(
                  productId: glifoId,
                  value: 1000000,
                  mode: ApplicationCalculationModes.dosisHa,
                  allowCommonPrepaid: true,
                ),
              ],
            ),
          );
        });

        tester.view.physicalSize = narrowSize;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              excelExportServiceProvider.overrideWithValue(
                ExcelExportService(supportDirectoryProvider: () async => tempDir),
              ),
              pdfExportServiceProvider.overrideWithValue(
                PdfExportService(supportDirectoryProvider: () async => tempDir),
              ),
              localBackupServiceProvider.overrideWithValue(
                LocalBackupService(supportDirectoryProvider: () async => tempDir),
              ),
              backupFilePickerServiceProvider.overrideWithValue(fakePicker),
              fileShareServiceProvider.overrideWithValue(fakeShare),
            ],
            child: const AgroHoyApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CuadreHomePage), findsOneWidget);
        await scrollAndTap(tester, find.text('Exportar y respaldo'));
        await tester.pumpAndSettle();
        expect(find.byType(ExportBackupPage), findsOneWidget);

        // Producer Excel
        await scrollAndTap(tester, find.text('Exportar Excel (.xlsx)'));
        await pumpUntilFound(
          tester,
          find.textContaining('Excel de Carlos Mendoza generado'),
        );

        // Producer PDF
        await scrollAndTap(tester, find.text('Exportar PDF (.pdf)'));
        await pumpUntilFound(
          tester,
          find.textContaining('PDF de Carlos Mendoza generado'),
        );

        // Campaign General Excel
        await scrollAndTap(tester, find.text('Exportar libro general (.xlsx)'));
        await pumpUntilFound(
          tester,
          find.textContaining('Libro general de Invierno 2026 generado'),
        );

        // Local Backup ZIP
        await scrollAndTap(tester, find.text('Crear respaldo (.zip)'));
        await pumpUntilFound(tester, find.textContaining('Respaldo creado'));
        await tester.scrollUntilVisible(
          find.text('Validar'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Validar'), findsOneWidget);
        expect(find.text('Restaurar'), findsOneWidget);

        // Share last file
        final shareFinder = find.text('Compartir último archivo');
        await tester.scrollUntilVisible(
          shareFinder,
          -250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await scrollAndTap(tester, shareFinder);
        await tester.pumpAndSettle();
        expect(fakeShare.sharedPaths, hasLength(1));
        expect(File(fakeShare.sharedPaths.single).existsSync(), isTrue);

        // Verify touch target >= 48dp on Importar respaldo (.zip)
        final importFinder = find.text('Importar respaldo (.zip)');
        await tester.scrollUntilVisible(
          importFinder,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final importBtn = find.widgetWithText(
          OutlinedButton,
          'Importar respaldo (.zip)',
        );
        expect(importBtn, findsOneWidget);
        expect(tester.getSize(importBtn).height, greaterThanOrEqualTo(48));

        // 1) Picker cancellation -> friendly message, no error dialog
        fakePicker.nextPath = null;
        await scrollAndTap(tester, importFinder);
        await tester.pumpAndSettle();
        expect(
          find.text('Selección cancelada. No se modificó la base local.'),
          findsOneWidget,
        );

        // 2) Corrupt external zip -> Spanish validation error, no confirm dialog
        final corruptExternalZip = File('${tempDir.path}/corrupt_ext.zip')
          ..writeAsBytesSync(<int>[1, 2, 3, 4]);
        fakePicker.nextPath = corruptExternalZip.path;
        await scrollAndTap(tester, importFinder);
        await pumpUntilFound(
          tester,
          find.textContaining('Archivo ZIP corrupto o inválido'),
        );
        expect(find.text('Restaurar ahora'), findsNothing);
      } finally {
        await disposeAppAndDb(tester, db);
      }
    },
  );

  testWidgets(
    'imports valid external .zip backup after confirmation dialog at 360px',
    (WidgetTester tester) async {
      final rootDir = Directory.systemTemp.createTempSync('agrohoy_ext_ui_');
      addTearDown(() {
        if (rootDir.existsSync()) {
          rootDir.deleteSync(recursive: true);
        }
      });

      final supportDir = Directory('${rootDir.path}/support')..createSync();
      final extDir = Directory('${rootDir.path}/downloads')..createSync();
      final liveDbFile = File('${supportDir.path}/agrohoy.sqlite');
      final externalZip = File('${extDir.path}/whatsapp_backup.zip');

      // Prepare external backup containing campaign "Campaña Externa"
      final seedDir = Directory('${rootDir.path}/seed')..createSync();
      final seedDb = AppDatabase(
        NativeDatabase(File('${seedDir.path}/seed.sqlite')),
      );
      await tester.runAsync(() async {
        await CampanasRepository(seedDb).createCampana(
          nombre: 'Campaña Externa',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-06-01',
        );
        await LocalBackupService(
          supportDirectoryProvider: () async => seedDir,
        ).createBackupZip(db: seedDb, targetZipFile: externalZip);
        await seedDb.close();
      });

      // Seed active disk DB with "Campaña Local"
      final initialDiskDb = AppDatabase(NativeDatabase(liveDbFile));
      await tester.runAsync(() async {
        await CampanasRepository(initialDiskDb).createCampana(
          nombre: 'Campaña Local',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );
        await initialDiskDb.close();
      });

      final fakePicker = _FakeBackupFilePicker()..nextPath = externalZip.path;
      tester.view.physicalSize = narrowSize;
      tester.view.devicePixelRatio = 1.0;

      AppDatabase? currentDb;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWith((ref) {
                final created = AppDatabase(NativeDatabase(liveDbFile));
                currentDb = created;
                ref.onDispose(created.close);
                return created;
              }),
              localBackupServiceProvider.overrideWithValue(
                LocalBackupService(
                  supportDirectoryProvider: () async => supportDir,
                ),
              ),
              backupFilePickerServiceProvider.overrideWithValue(fakePicker),
              fileShareServiceProvider.overrideWithValue(_FakeShareService()),
            ],
            child: const MaterialApp(home: ExportBackupPage()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Campaña Local'), findsOneWidget);

        await scrollAndTap(tester, find.text('Importar respaldo (.zip)'));
        await pumpUntilFound(tester, find.text('Restaurar ahora'));

        expect(find.textContaining('whatsapp_backup.zip'), findsOneWidget);
        await tester.tap(find.text('Restaurar ahora'));
        await tester.pump();
        await pumpUntilFound(
          tester,
          find.textContaining('Respaldo externo restaurado (whatsapp_backup.zip'),
        );
        expect(find.textContaining('Campaña Externa'), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        if (currentDb != null) {
          await tester.runAsync(currentDb!.close);
        }
        tester.view.reset();
      }
    },
  );
}
