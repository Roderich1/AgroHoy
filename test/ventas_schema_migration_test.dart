import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

String _loadV1SchemaSql() {
  return File('test/fixtures/schema_v1.sql').readAsStringSync();
}

const String _seedV1Sql = '''
INSERT INTO campanas (id, nombre, estado, fecha_inicio)
VALUES ('camp-1', 'Invierno 2026', 'ACTIVA', '2026-05-01');

INSERT INTO productores (id, nombre)
VALUES ('prod-1', 'Carlos Mendoza');

INSERT INTO campana_lotes (id, campana_id, productor_id, nombre_lote, hectareas)
VALUES ('cl-1', 'camp-1', 'prod-1', 'Potrero 1', 4400);
''';

void main() {
  test('migrates v1 database to v7 with ventas tables and indexes and no FK violations', () async {
    final v1Sql = _loadV1SchemaSql();
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('PRAGMA foreign_keys = ON;');
          rawDb.execute(v1Sql);
          rawDb.execute(_seedV1Sql);
          rawDb.execute('PRAGMA user_version = 1;');
        },
      ),
    );

    try {
      final versionRow = await db
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(versionRow.read<int>('user_version'), 12);

      final v4Tables = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name IN ('liquidaciones_venta', 'entrega_grano_items')",
          )
          .get();
      expect(v4Tables, hasLength(2));

      final v4Indexes = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND name IN ('idx_liquidaciones_venta_campana', 'idx_entrega_grano_liq', 'idx_entrega_grano_lote_prod')",
          )
          .get();
      expect(v4Indexes, hasLength(3));

      final fkViolations = await db
          .customSelect('PRAGMA foreign_key_check')
          .get();
      expect(fkViolations, isEmpty);

      // Existing campaign & plot preserved.
      expect((await db.select(db.campanas).get()).single.id, 'camp-1');
      expect((await db.select(db.campanaLotes).get()).single.id, 'cl-1');
    } finally {
      await db.close();
    }
  });

  test('migrates v3 database to v7 preserving data and enforcing ventas CHECK and cascade constraints', () async {
    final v1Sql = _loadV1SchemaSql();
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('PRAGMA foreign_keys = ON;');
          rawDb.execute(v1Sql);
          rawDb.execute(_seedV1Sql);
          // Upgrade DDL to genuine v3 state before testing v3 -> v4 upgrade.
          rawDb.execute(
            "ALTER TABLE aplicacion_items ADD COLUMN estado TEXT NOT NULL DEFAULT 'ACTIVO' CHECK (estado IN ('ACTIVO', 'ANULADO'));",
          );
          rawDb.execute('''
            CREATE TABLE siembra_tratamientos (
              id TEXT NOT NULL PRIMARY KEY,
              sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
              updated_at INTEGER NOT NULL DEFAULT 0,
              campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
              campana_lote_id TEXT NOT NULL REFERENCES campana_lotes(id) ON DELETE RESTRICT,
              aplicacion_id TEXT NOT NULL UNIQUE REFERENCES aplicaciones(id) ON DELETE CASCADE,
              bolsas_semilla INTEGER NOT NULL CHECK (bolsas_semilla > 0),
              peso_bolsa_kg INTEGER NOT NULL CHECK (peso_bolsa_kg > 0),
              observaciones TEXT,
              created_at INTEGER NOT NULL DEFAULT 0
            ) STRICT;
          ''');
          rawDb.execute('''
            CREATE TABLE siembra_tratamiento_items (
              id TEXT NOT NULL PRIMARY KEY,
              sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
              updated_at INTEGER NOT NULL DEFAULT 0,
              siembra_tratamiento_id TEXT NOT NULL REFERENCES siembra_tratamientos(id) ON DELETE CASCADE,
              aplicacion_item_id TEXT NOT NULL UNIQUE REFERENCES aplicacion_items(id) ON DELETE CASCADE,
              modo_calculo TEXT NOT NULL DEFAULT 'DOSIS_TN_SEMILLA' CHECK (modo_calculo IN ('DOSIS_TN_SEMILLA')),
              dosis_tn_semilla INTEGER NOT NULL CHECK (dosis_tn_semilla > 0),
              created_at INTEGER NOT NULL DEFAULT 0
            ) STRICT;
          ''');
          rawDb.execute('''
            CREATE TABLE tercero_abonos (
              id TEXT NOT NULL PRIMARY KEY,
              sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
              nota_compra_item_id TEXT NOT NULL REFERENCES nota_compra_items(id) ON DELETE RESTRICT,
              fecha_abono TEXT NOT NULL,
              monto_bs INTEGER NOT NULL CHECK (monto_bs > 0),
              observaciones TEXT,
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0
            ) STRICT;
          ''');
          rawDb.execute('PRAGMA user_version = 3;');
        },
      ),
    );

    try {
      final versionRow = await db
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(versionRow.read<int>('user_version'), 12);

      final liqId = AppDatabase.newId();
      await db
          .into(db.liquidacionesVenta)
          .insert(
            LiquidacionesVentaCompanion.insert(
              id: liqId,
              campanaId: 'camp-1',
              industria: 'Prolega',
              precioTnBs: 25000000,
              totalImpresoBs: 100000,
            ),
          );

      // Rejects zero net weight (`peso_neto_kg <> 0`).
      await expectLater(
        () => db
            .into(db.entregaGranoItems)
            .insert(
              EntregaGranoItemsCompanion.insert(
                id: AppDatabase.newId(),
                liquidacionVentaId: liqId,
                campanaLoteId: 'cl-1',
                productorId: 'prod-1',
                fechaIngreso: '2026-08-20',
                nroGuia: 'G-1',
                pesoNetoKg: 0,
                pesoLiquidoKg: 0,
                precioUnitBs: 25000000,
                totalBs: 0,
              ),
            ),
        throwsA(isA<SqliteException>()),
      );

      // Insert negative adjustment (-450 kg) and verify cascade delete.
      await db
          .into(db.entregaGranoItems)
          .insert(
            EntregaGranoItemsCompanion.insert(
              id: 'item-adj',
              liquidacionVentaId: liqId,
              campanaLoteId: 'cl-1',
              productorId: 'prod-1',
              fechaIngreso: '2026-08-21',
              nroGuia: 'ADJ-1',
              pesoNetoKg: -4500000,
              descuentoKg: const Value(0),
              pesoLiquidoKg: -4500000,
              precioUnitBs: 25000000,
              totalBs: -112500,
            ),
          );
      expect(await db.select(db.entregaGranoItems).get(), hasLength(1));

      await (db.delete(
        db.liquidacionesVenta,
      )..where((t) => t.id.equals(liqId))).go();
      expect(await db.select(db.entregaGranoItems).get(), isEmpty);
    } finally {
      await db.close();
    }
  });
}
