import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/campanas/data/campanas_repository.dart';
import 'package:agrohoy/features/campanas/domain/campana_models.dart';
import 'package:agrohoy/features/catalogo/data/catalogo_repository.dart';
import 'package:agrohoy/features/compras/data/compras_repository.dart';
import 'package:agrohoy/features/compras/data/purchase_photo_store.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/domain/export_models.dart';
import 'package:agrohoy/features/ventas/data/sale_photo_store.dart';
import 'package:agrohoy/features/ventas/data/ventas_repository.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

void main() {
  AppDatabase openDiskDb(File dbFile) {
    return AppDatabase(NativeDatabase(dbFile));
  }

  test(
    'full backup cycle: seed DB + purchase/sale photos -> export zip -> validate integrity -> wipe DB & photos -> restore -> verify data & photos',
    () async {
      final rootDir = await Directory.systemTemp.createTemp('agrohoy_backup_e2e_');
      addTearDown(() async {
        if (await rootDir.exists()) {
          await rootDir.delete(recursive: true);
        }
      });

      final supportDir = Directory('${rootDir.path}/support')..createSync();
      final dbFile = File('${supportDir.path}/agrohoy.sqlite');
      final backupService = LocalBackupService(
        supportDirectoryProvider: () async => supportDir,
      );

      var db = openDiskDb(dbFile);
      late String campId;
      late String savedPurchasePhotoPath;
      late String savedSalePhotoPath;

      try {
        final campanasRepo = CampanasRepository(db);
        final catalogoRepo = CatalogoRepository(db);
        final comprasRepo = ComprasRepository(db);
        final ventasRepo = VentasRepository(db);

        campId = await campanasRepo.createCampana(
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
          nombreLote: 'Potrero 1',
          hectareasScale2: 4400,
        );
        final supplierId = await comprasRepo.createSupplier(name: 'Agro Salinas');
        final productId = await catalogoRepo.createProducto(
          nombreCanonico: 'Glifosato 480 SL',
          unidad: 'L',
          categoria: 'HERBICIDA',
        );

        // Create real photo files in purchase_photos/ and sale_photos/
        final rawImg = File('${rootDir.path}/raw.jpg')
          ..writeAsBytesSync([10, 20, 30, 40]);
        savedPurchasePhotoPath = await PurchasePhotoStore(
          supportDirectoryProvider: () async => supportDir,
          uuidGenerator: () => 'p-photo-1',
        ).persistPickedImage(XFile(rawImg.path));
        savedSalePhotoPath = await SalePhotoStore(
          supportDirectoryProvider: () async => supportDir,
          uuidGenerator: () => 's-photo-1',
        ).persistPickedImage(XFile(rawImg.path));

        await comprasRepo.createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'NV-500',
            date: '2026-05-03',
            currency: PurchaseCurrencies.bob,
            exchangeRate: 10000,
            declaredCents: 160000,
            photoPath: savedPurchasePhotoPath,
            lines: [
              PurchaseLineDraft(
                productId: productId,
                quantity: 200000,
                unitPriceOriginal: 800000,
              ),
            ],
          ),
        );

        await ventasRepo.createLiquidation(
          SaleLiquidationDraft(
            campaignId: campId,
            industry: 'Prolega',
            pricePerTonneScale4: 25000000,
            printedTotalCents: 2500000,
            photoPath: savedSalePhotoPath,
            items: [
              GrainDeliveryItemDraft(
                plotId: plotId,
                entryDate: '2026-08-20',
                guideNumber: 'PR-99',
                netWeightKgScale4: 100000000,
              ),
            ],
          ),
        );

        final exportResult = await backupService.createBackupZip(
          db: db,
          nowUtc: DateTime.utc(2026, 8, 31, 12, 0, 0),
        );
        expect(exportResult.schemaVersion, 12);
        expect(exportResult.photoCount, 2);

        final zipFile = File(exportResult.zipPath);
        expect(zipFile.existsSync(), isTrue);

        final validation = await backupService.validateBackupZip(zipFile);
        expect(validation.isValid, isTrue);
        expect(validation.schemaVersion, 12);
        expect(validation.integrityStatus?.toLowerCase(), 'ok');
        expect(validation.photoCount, 2);

        // Close and wipe DB + photos completely
        await db.close();
        for (final suffix in const <String>['', '-wal', '-shm', '-journal']) {
          final f = File('${dbFile.path}$suffix');
          if (f.existsSync()) {
            f.deleteSync();
          }
        }
        Directory('${supportDir.path}/purchase_photos').deleteSync(recursive: true);
        Directory('${supportDir.path}/sale_photos').deleteSync(recursive: true);

        // Open clean empty DB and verify it has 0 campaigns
        db = openDiskDb(dbFile);
        expect(await db.select(db.campanas).get(), isEmpty);

        // Restore from ZIP
        final restoreResult = await backupService.restoreFromBackupZip(
          zipFile: zipFile,
          closeActiveDatabase: () => db.close(),
        );
        expect(restoreResult.schemaVersion, 12);
        expect(restoreResult.restoredPhotoCount, 2);

        // Reopen restored DB and verify 100% of records + photos + FK integrity
        db = openDiskDb(dbFile);
        final camps = await db.select(db.campanas).get();
        expect(camps, hasLength(1));
        expect(camps.single.id, campId);
        expect(camps.single.nombre, 'Invierno 2026');

        final notes = await db.select(db.notasCompra).get();
        expect(notes, hasLength(1));
        expect(File(notes.single.fotoUrl!).existsSync(), isTrue);

        final sales = await db.select(db.liquidacionesVenta).get();
        expect(sales, hasLength(1));
        expect(File(sales.single.fotoBoletaUrl!).existsSync(), isTrue);

        final fkCheck = await db.customSelect('PRAGMA foreign_key_check').get();
        expect(fkCheck, isEmpty);
      } finally {
        await db.close();
      }
    },
  );

  test(
    'rejects corrupt zip and future schema version without overwriting active local data',
    () async {
      final rootDir = await Directory.systemTemp.createTemp('agrohoy_backup_bad_');
      addTearDown(() async {
        if (await rootDir.exists()) {
          await rootDir.delete(recursive: true);
        }
      });

      final supportDir = Directory('${rootDir.path}/support')..createSync();
      final dbFile = File('${supportDir.path}/agrohoy.sqlite');
      final backupService = LocalBackupService(
        supportDirectoryProvider: () async => supportDir,
      );

      var db = openDiskDb(dbFile);
      try {
        await CampanasRepository(db).createCampana(
          nombre: 'Campaña Intacta',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-05-01',
        );

        // 1) Corrupt zip
        final corruptZip = File('${rootDir.path}/corrupt.zip')
          ..writeAsBytesSync([1, 2, 3, 4, 5, 6]);
        final corruptCheck = await backupService.validateBackupZip(corruptZip);
        expect(corruptCheck.isValid, isFalse);

        await expectLater(
          backupService.restoreFromBackupZip(
            zipFile: corruptZip,
            closeActiveDatabase: () async => fail('Should not close DB on invalid backup'),
          ),
          throwsA(isA<BackupValidationException>()),
        );

        // 2) Unsupported future schema version (user_version = 99)
        final futureDbFile = File('${rootDir.path}/future.sqlite');
        final rawFuture = sq.sqlite3.open(futureDbFile.path);
        rawFuture.execute('CREATE TABLE campanas (id TEXT PRIMARY KEY);');
        rawFuture.execute('CREATE TABLE productores (id TEXT PRIMARY KEY);');
        rawFuture.execute('CREATE TABLE productos (id TEXT PRIMARY KEY);');
        rawFuture.execute('CREATE TABLE lotes_stock (id TEXT PRIMARY KEY);');
        rawFuture.execute('PRAGMA user_version = 99;');
        rawFuture.close();

        final futureArchive = Archive()
          ..addFile(
            ArchiveFile(
              LocalBackupService.databaseFileName,
              futureDbFile.lengthSync(),
              futureDbFile.readAsBytesSync(),
            ),
          );
        final futureZip = File('${rootDir.path}/future.zip')
          ..writeAsBytesSync(ZipEncoder().encode(futureArchive)!);

        final futureCheck = await backupService.validateBackupZip(futureZip);
        expect(futureCheck.isValid, isFalse);
        expect(futureCheck.errorMessage, contains('v99'));

        await expectLater(
          backupService.restoreFromBackupZip(
            zipFile: futureZip,
            closeActiveDatabase: () async => fail('Should not close DB on unsupported schema'),
          ),
          throwsA(isA<BackupValidationException>()),
        );

        // 3) Path traversal entry in zip is rejected safely
        final traversalArchive = Archive()
          ..addFile(
            ArchiveFile('../escape.sqlite', 4, <int>[1, 2, 3, 4]),
          );
        final traversalZip = File('${rootDir.path}/traversal.zip')
          ..writeAsBytesSync(ZipEncoder().encode(traversalArchive)!);
        final traversalCheck = await backupService.validateBackupZip(traversalZip);
        expect(traversalCheck.isValid, isFalse);
        expect(traversalCheck.errorMessage, contains('Ruta insegura'));

        // Original campaign stays untouched
        final existing = await db.select(db.campanas).get();
        expect(existing, hasLength(1));
        expect(existing.single.nombre, 'Campaña Intacta');
      } finally {
        await db.close();
      }
    },
  );

  test(
    'imports and restores external backup .zip outside app support directory with photo rebase',
    () async {
      final rootDir = Directory.systemTemp.createTempSync('agrohoy_ext_bk_');
      addTearDown(() {
        if (rootDir.existsSync()) {
          rootDir.deleteSync(recursive: true);
        }
      });

      final sourceSupport = Directory('${rootDir.path}/source_support')
        ..createSync();
      final downloadsDir = Directory('${rootDir.path}/downloads')
        ..createSync();
      final targetSupport = Directory('${rootDir.path}/target_support')
        ..createSync();

      final sourceDbFile = File('${sourceSupport.path}/agrohoy.sqlite');
      var sourceDb = openDiskDb(sourceDbFile);
      late String campId;
      late File externalZip;
      try {
        final campanas = CampanasRepository(sourceDb);
        final compras = ComprasRepository(sourceDb);
        final catalogo = CatalogoRepository(sourceDb);

        campId = await campanas.createCampana(
          nombre: 'Campaña Externa',
          estado: CampanaEstados.activa,
          fechaInicio: '2026-07-01',
        );
        final supplierId = await compras.createSupplier(name: 'Proveedor Ext');
        final prodId = await catalogo.createProducto(
          nombreCanonico: 'Herbicida Ext',
          unidad: 'L',
          categoria: 'HERBICIDA',
        );
        final rawImg = File('${rootDir.path}/ext.jpg')
          ..writeAsBytesSync(<int>[7, 8, 9]);
        final pUrl = await PurchasePhotoStore(
          supportDirectoryProvider: () async => sourceSupport,
          uuidGenerator: () => 'ext-photo-1',
        ).persistPickedImage(XFile(rawImg.path));

        await compras.createPurchase(
          PurchaseDraft(
            campaignId: campId,
            supplierId: supplierId,
            number: 'EXT-1',
            date: '2026-07-02',
            declaredCents: 80000,
            photoPath: pUrl,
            lines: [
              PurchaseLineDraft(
                productId: prodId,
                quantity: 100000,
                unitPriceOriginal: 800000,
              ),
            ],
          ),
        );

        externalZip = File('${downloadsDir.path}/respaldo_whatsapp.zip');
        final exported = await LocalBackupService(
          supportDirectoryProvider: () async => sourceSupport,
        ).createBackupZip(db: sourceDb, targetZipFile: externalZip);
        expect(File(exported.zipPath).existsSync(), isTrue);
      } finally {
        await sourceDb.close();
      }

      final targetDbFile = File('${targetSupport.path}/agrohoy.sqlite');
      var targetDb = openDiskDb(targetDbFile);
      try {
        final targetBackup = LocalBackupService(
          supportDirectoryProvider: () async => targetSupport,
        );
        final restore = await targetBackup.restoreFromBackupZip(
          zipFile: externalZip,
          closeActiveDatabase: () => targetDb.close(),
        );
        expect(restore.schemaVersion, 12);
        expect(restore.restoredPhotoCount, 1);

        targetDb = openDiskDb(targetDbFile);
        final restoredCamps = await targetDb.select(targetDb.campanas).get();
        expect(restoredCamps, hasLength(1));
        expect(restoredCamps.single.nombre, 'Campaña Externa');
        final notes = await targetDb.select(targetDb.notasCompra).get();
        expect(
          notes.single.fotoUrl!.replaceAll('\\', '/'),
          startsWith(targetSupport.path.replaceAll('\\', '/')),
        );
        expect(File(notes.single.fotoUrl!).existsSync(), isTrue);
        final fks = await targetDb.customSelect('PRAGMA foreign_key_check').get();
        expect(fks, isEmpty);
      } finally {
        await targetDb.close();
      }
    },
  );
}
