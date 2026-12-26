import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:agrohoy/features/exportacion/domain/export_models.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _LegacyV5Database extends AppDatabase {
  _LegacyV5Database(super.executor);

  @override
  int get schemaVersion => 5;
}

const _phase11Tables = {
  'costos_operativos',
  'costos_operativos_repartos',
  'caja_movimientos',
  'caja_verificaciones',
  'compensaciones_socios',
};

void main() {
  test('restores a v5 backup and additively migrates it to v7', () async {
    final root = await Directory.systemTemp.createTemp('agrohoy-v6-test-');
    addTearDown(() => root.delete(recursive: true));
    final source = File.fromUri(root.uri.resolve('legacy.sqlite'));
    final target = Directory.fromUri(root.uri.resolve('restored/'));
    final legacy = _LegacyV5Database(
      NativeDatabase(source, setup: (raw) {
        raw.execute(File('test/fixtures/schema_v1.sql').readAsStringSync());
        raw.execute('''
          INSERT INTO campanas (id, nombre, estado, fecha_inicio)
          VALUES ('legacy-campaign', 'Invierno anterior', 'ACTIVA', '2025-04-01');
          PRAGMA user_version = 1;
        ''');
      }),
    );
    final backups = LocalBackupService(supportDirectoryProvider: () async => target);
    late File zip;
    try {
      final before = await legacy.customSelect('PRAGMA user_version').getSingle();
      expect(before.read<int>('user_version'), 5);
      final originalNames = await legacy.customSelect(
        "SELECT name FROM sqlite_master WHERE type='table'",
      ).get();
      expect(originalNames.map((r) => r.read<String>('name')).toSet().intersection(_phase11Tables), isEmpty);
      final backup = await backups.createBackupZip(db: legacy);
      zip = File(backup.zipPath);
    } finally {
      await legacy.close();
    }
    expect((await backups.validateBackupZip(zip)).schemaVersion, 5);
    await backups.restoreFromBackupZip(zipFile: zip, closeActiveDatabase: () async {});

    final db = AppDatabase(NativeDatabase(File.fromUri(target.uri.resolve(LocalBackupService.databaseFileName))));
    try {
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 12);
      expect((await db.select(db.campanas).getSingle()).nombre, 'Invierno anterior');
      final tables = await db.customSelect("SELECT name FROM sqlite_master WHERE type='table'").get();
      expect(tables.map((r) => r.read<String>('name')), containsAll(_phase11Tables));
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      expect((await db.customSelect('PRAGMA foreign_keys').getSingle()).read<int>('foreign_keys'), 1);
    } finally {
      await db.close();
    }
  });

  test('does not validate a v6 archive that omits financial tables', () async {
    final root = await Directory.systemTemp.createTemp('agrohoy-invalid-v6-');
    addTearDown(() => root.delete(recursive: true));
    final source = File.fromUri(root.uri.resolve('broken.sqlite'));
    final db = AppDatabase(NativeDatabase(source));
    try {
      await db.customStatement('DROP TABLE IF EXISTS caja_verificaciones');
      await db.customStatement('PRAGMA user_version=6');
    } finally {
      await db.close();
    }
    final raw = await source.readAsBytes();
    final zip = File.fromUri(root.uri.resolve('broken.zip'));
    await zip.writeAsBytes(ZipEncoder().encode(Archive()..addFile(ArchiveFile(LocalBackupService.databaseFileName, raw.length, raw)))!);
    final service = LocalBackupService(supportDirectoryProvider: () async => root);
    final validation = await service.validateBackupZip(zip);
    expect(validation.isValid, isFalse);
    expect(validation.errorMessage, contains('caja_verificaciones'));
    await expectLater(service.restoreFromBackupZip(zipFile: zip, closeActiveDatabase: () async => fail('An invalid archive must not close the active database.')), throwsA(isA<BackupValidationException>()));
  });
}
