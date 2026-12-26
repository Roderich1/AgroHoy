import 'dart:io';
import 'dart:typed_data';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:agrohoy/features/exportacion/data/local_backup_service.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  test('a restored v6 ZIP migrates to v7 and preserves money, allocations and scan pages', () async {
    final directory = await Directory.systemTemp.createTemp(
      'agrohoy-v7-migrate-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('legacy.sqlite'));
    final seed = AppDatabase(NativeDatabase(file));
    try {
      await seed.customSelect('PRAGMA user_version').getSingle();
    } finally {
      await seed.close();
    }

    final raw = sqlite.sqlite3.open(file.path);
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
          VALUES ('camp', 'Histórica', 'ACTIVA', '2026-05-01');
        INSERT INTO productores (id, nombre) VALUES ('partner', 'Ana');
        INSERT INTO costos_operativos
          (id, campana_id, fecha, categoria, detalle, cantidad, precio_unitario_bs,
           bruto_bs, total_bs, base_reparto, created_at, updated_at)
          VALUES ('cost', 'camp', '2026-05-03', 'SEMILLA', 'Compra antigua', 250000,
            8000000, 2000000, 2000000, 'DIRECTO', 42, 43);
        INSERT INTO costos_operativos_repartos
          (id, costo_id, productor_id, peso, monto_bs, created_at, updated_at)
          VALUES ('split', 'cost', 'partner', 1, 2000000, 42, 43);
        INSERT INTO caja_movimientos
          (id, campana_id, fecha, categoria, concepto, monto_bruto_bs, productor_id, created_at, updated_at)
          VALUES ('cash', 'camp', '2026-05-04', 'ANTICIPO_SOCIO', 'Aporte antiguo', 123456, 'partner', 45, 46);
        INSERT INTO scan_jobs
          (id, campaign_id, kind, state, upload_consented_at, created_at, updated_at, available_at)
          VALUES ('scan', 'camp', 'purchase', 'PENDIENTE_RED', 1, 1, 1, 1);
        PRAGMA user_version = 6;
      ''');
      raw.execute('INSERT INTO scan_pages VALUES (?, ?, ?, ?)', [
        'scan',
        0,
        Uint8List.fromList([42]),
        'a' * 64,
      ]);
      expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    } finally {
      raw.close();
    }

    final zip = File.fromUri(directory.uri.resolve('legacy.zip'));
    final bytes = await file.readAsBytes();
    final archive = Archive()
      ..addFile(
        ArchiveFile(LocalBackupService.databaseFileName, bytes.length, bytes),
      );
    await zip.writeAsBytes(ZipEncoder().encode(archive)!);
    final restored = Directory.fromUri(directory.uri.resolve('restored/'));
    final service = LocalBackupService(
      supportDirectoryProvider: () async => restored,
    );
    expect((await service.validateBackupZip(zip)).schemaVersion, 6);
    await service.restoreFromBackupZip(
      zipFile: zip,
      closeActiveDatabase: () async {},
    );

    final db = AppDatabase(
      NativeDatabase(
        File.fromUri(restored.uri.resolve(LocalBackupService.databaseFileName)),
      ),
    );
    try {
      final version = await db.customSelect('PRAGMA user_version').getSingle();
      expect(version.read<int>('user_version'), 12);
      final cost = await db
          .customSelect('SELECT * FROM costos_operativos')
          .getSingle();
      expect(cost.data, containsPair('total_bs', 2000000));
      expect(cost.data, containsPair('precio_unitario_orig', 8000000));
      expect(cost.data, containsPair('modo_registro', 'CANTIDAD_PRECIO'));
      expect(cost.data, containsPair('moneda', 'BOB'));
      expect(cost.data, containsPair('tipo_cambio', 10000));
      expect(cost.data, containsPair('unidad', 'bolsa'));
      expect(cost.data, containsPair('estado_cobro', null));
      final split = await db.select(db.costosOperativosRepartos).getSingle();
      expect(split.costoId, 'cost');
      expect(split.montoBs, 2000000);
      final cash = await db
          .customSelect('SELECT * FROM caja_movimientos')
          .getSingle();
      expect(cash.data, containsPair('categoria', 'ANTICIPO_SOCIO'));
      expect(cash.data, containsPair('monto_bruto_bs', 123456));
      expect(cash.data, containsPair('origen_id', null));
      expect((await db.select(db.scanPages).getSingle()).bytes, [42]);
      expect((await db.select(db.scanJobs).getSingle()).kind, 'purchase');
      await db.customStatement(
        "UPDATE scan_jobs SET kind='quick_expense' WHERE id='scan'",
      );
      expect((await db.select(db.scanJobs).getSingle()).kind, 'quick_expense');
      final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(fk.read<int>('foreign_keys'), 1);
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    } finally {
      await db.close();
    }
  });
}
