import 'dart:io';

import 'package:agrohoy/core/database/app_database.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _RawSqliteDb extends GeneratedDatabase {
  _RawSqliteDb(super.e);

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];
}

String _loadV1SchemaSql() {
  return File('test/fixtures/schema_v1.sql').readAsStringSync();
}

const String _seedHappyPathV1Sql = '''
INSERT INTO campanas (id, nombre, estado, fecha_inicio)
VALUES ('camp-1', 'Invierno 2026', 'ACTIVA', '2026-05-01');

INSERT INTO productores (id, nombre, telefono)
VALUES
  ('prod-1', 'Juan Perez', '70000001'),
  ('prod-2', 'Maria Lopez', '70000002');

INSERT INTO campana_lotes (id, campana_id, productor_id, nombre_lote, hectareas)
VALUES
  ('cl-1', 'camp-1', 'prod-1', 'Lote Norte', 1000),
  ('cl-2', 'camp-1', 'prod-2', 'Lote Sur', 2000);

INSERT INTO proveedores (id, nombre, telefono)
VALUES ('prov-1', 'Agropecuaria Central', '33001122');

INSERT INTO productos (id, nombre_canonico, unidad, categoria)
VALUES
  ('p-1', 'Glifosato 480 SL', 'L', 'HERBICIDA'),
  ('p-2', 'Atrazina 500 SC', 'L', 'HERBICIDA');

INSERT INTO producto_alias (id, producto_id, alias)
VALUES ('alias-1', 'p-1', 'Roundup Full');

INSERT INTO notas_compra (
  id, campana_id, proveedor_id, nro_nota, fecha, moneda, tipo_cambio,
  total_declarado_bs, descuento_global_bs
)
VALUES ('nc-1', 'camp-1', 'prov-1', 'F-001', '2026-05-02', 'BOB', 10000, 50000, 0);

INSERT INTO nota_compra_items (
  id, nota_compra_id, producto_id, cantidad_comprada, cantidad_devuelta,
  precio_unit_orig, precio_unit_bs, destino, estado_entrega
)
VALUES (
  'nci-1', 'nc-1', 'p-1', 500000, 100000, 100000, 100000, 'CAMPANA_ACTUAL', 'RECIBIDO'
);

INSERT INTO lotes_stock (
  id, campana_id, producto_id, nota_compra_item_id, es_prepagado,
  propietario_productor_id, cantidad_inicial, cantidad_disponible,
  costo_unit_bs, fecha_ingreso
)
VALUES
  ('lot-prepaid', 'camp-1', 'p-1', NULL, 1, 'prod-1', 200000, 150000, 80000, '2026-04-30'),
  ('lot-common', 'camp-1', 'p-1', 'nci-1', 0, NULL, 500000, 250000, 100000, '2026-05-02');

INSERT INTO aplicaciones (
  id, campana_id, campana_lote_id, orden_etapa, nombre_etapa,
  hectareas_aplicadas, fecha_aplicacion
)
VALUES
  ('app-1', 'camp-1', 'cl-1', 1, 'Herbicida Pre-siembra', 1000, '2026-05-05'),
  ('app-2', 'camp-1', 'cl-2', 1, 'Herbicida Pre-siembra', 2000, '2026-05-06');

INSERT INTO aplicacion_items (
  id, aplicacion_id, producto_id, modo_calculo, dosis_ha, cantidad_aplicada, observaciones
)
VALUES
  ('ai-active-prepaid', 'app-1', 'p-1', 'CANTIDAD_FIJA', NULL, 50000, 'Aplicacion prepagada'),
  ('ai-active-paid', 'app-2', 'p-1', 'CANTIDAD_FIJA', NULL, 150000, 'Aplicacion pagada'),
  ('ai-annulled', 'app-2', 'p-1', 'CANTIDAD_FIJA', NULL, 50000, 'Item anulado legado');

INSERT INTO aplicacion_item_consumos (
  id, aplicacion_item_id, lote_stock_id, cantidad_consumida, costo_unit_bs, es_prepagado
)
VALUES
  ('aic-1', 'ai-active-prepaid', 'lot-prepaid', 50000, 80000, 1),
  ('aic-2', 'ai-active-paid', 'lot-common', 150000, 100000, 0),
  ('aic-annulled', 'ai-annulled', 'lot-common', 50000, 100000, 0);

INSERT INTO movimientos_kardex (
  id, campana_id, producto_id, lote_stock_id, tipo, cantidad_signed,
  costo_unit_bs, referencia_tabla, referencia_id, fecha_movimiento, observaciones
)
VALUES
  ('mk-1', 'camp-1', 'p-1', 'lot-prepaid', 'SALDO_INICIAL', 200000, 80000, 'lotes_stock', 'lot-prepaid', 1000, 'Saldo inicial'),
  ('mk-2', 'camp-1', 'p-1', 'lot-common', 'COMPRA', 500000, 100000, 'nota_compra_items', 'nci-1', 2000, 'Compra F-001'),
  ('mk-3', 'camp-1', 'p-1', 'lot-common', 'DEVOLUCION', -100000, 100000, 'nota_compra_items', 'nci-1', 3000, 'Devolucion post-recepcion'),
  ('mk-4', 'camp-1', 'p-1', 'lot-prepaid', 'APLICACION', -50000, 80000, 'aplicacion_items', 'ai-active-prepaid', 4000, NULL),
  ('mk-5', 'camp-1', 'p-1', 'lot-common', 'APLICACION', -150000, 100000, 'aplicacion_items', 'ai-active-paid', 5000, NULL),
  ('mk-6', 'camp-1', 'p-1', NULL, 'APLICACION', 0, 0, 'aplicacion_items', 'ai-annulled', 6000, 'ANULACION_ITEM');

INSERT INTO conteos_fisicos (
  id, campana_id, producto_id, fecha_conteo, cantidad_teorica, cantidad_fisica, valor_unit_ref_bs
)
VALUES ('cf-1', 'camp-1', 'p-1', '2026-05-10', 400000, 400000, 100000);
''';

Future<void> _seedCampaignProductAndSupplier(
  AppDatabase db, {
  String campaignId = 'camp-1',
  String producerId = 'prod-1',
  String supplierId = 'prov-1',
  String productId = 'p-1',
}) async {
  await db
      .into(db.campanas)
      .insert(
        CampanasCompanion.insert(
          id: campaignId,
          nombre: 'Campana $campaignId',
          fechaInicio: '2026-05-01',
        ),
      );
  await db
      .into(db.productores)
      .insert(
        ProductoresCompanion.insert(
          id: producerId,
          nombre: 'Productor $producerId',
        ),
      );
  await db
      .into(db.campanaLotes)
      .insert(
        CampanaLotesCompanion.insert(
          id: 'cl-$producerId',
          campanaId: campaignId,
          productorId: producerId,
          hectareas: 1000,
        ),
      );
  await db
      .into(db.proveedores)
      .insert(
        ProveedoresCompanion.insert(
          id: supplierId,
          nombre: 'Proveedor $supplierId',
        ),
      );
  await db
      .into(db.productos)
      .insert(
        ProductosCompanion.insert(
          id: productId,
          nombreCanonico: 'Producto $productId',
          unidad: 'L',
          categoria: 'HERBICIDA',
        ),
      );
}

void main() {
  test('migrates v1 fixture to v7, preserves data/FKs, backfills ANULADO, and updates views and FIFO index', () async {
    final v1Sql = _loadV1SchemaSql();
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('PRAGMA foreign_keys = ON;');
          rawDb.execute(v1Sql);
          rawDb.execute(_seedHappyPathV1Sql);
          rawDb.execute('PRAGMA user_version = 1;');
        },
      ),
    );

    try {
      final versionRow = await db
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(versionRow.read<int>('user_version'), 12);

      final v3Tables = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' "
            "AND name IN ('siembra_tratamientos', 'siembra_tratamiento_items')",
          )
          .get();
      expect(v3Tables, hasLength(2));

      final fkRow = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(fkRow.read<int>('foreign_keys'), 1);

      final fkViolations = await db
          .customSelect('PRAGMA foreign_key_check')
          .get();
      expect(fkViolations, isEmpty);

      // Verify data retention across core tables and references.
      expect(await db.select(db.campanas).get(), hasLength(1));
      expect(await db.select(db.productores).get(), hasLength(2));
      expect(await db.select(db.campanaLotes).get(), hasLength(2));
      expect(await db.select(db.proveedores).get(), hasLength(1));
      expect(await db.select(db.productos).get(), hasLength(2));
      expect(await db.select(db.productoAlias).get(), hasLength(1));
      expect(await db.select(db.notasCompra).get(), hasLength(1));
      expect(await db.select(db.notaCompraItems).get(), hasLength(1));
      expect(await db.select(db.lotesStock).get(), hasLength(2));
      expect(await db.select(db.aplicaciones).get(), hasLength(2));
      expect(await db.select(db.conteosFisicos).get(), hasLength(1));

      // Verify estado backfill and untouched costs / Kardex rows.
      final items = await (db.select(
        db.aplicacionItems,
      )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
      final stateById = {for (final item in items) item.id: item.estado};
      expect(stateById['ai-active-paid'], 'ACTIVO');
      expect(stateById['ai-active-prepaid'], 'ACTIVO');
      expect(stateById['ai-annulled'], 'ANULADO');

      final consumos = await db.select(db.aplicacionItemConsumos).get();
      expect(consumos, hasLength(3));
      final annulledConsumo = consumos.firstWhere(
        (c) => c.id == 'aic-annulled',
      );
      expect(annulledConsumo.costoBrutoBs, 5000);
      expect(annulledConsumo.costoNetoCobrarBs, 5000);

      final kardex = await db.select(db.movimientosKardex).get();
      expect(kardex, hasLength(6));
      expect(
        kardex.any(
          (m) =>
              m.id == 'mk-6' &&
              m.loteStockId == null &&
              m.cantidadSigned == 0 &&
              m.observaciones == 'ANULACION_ITEM',
        ),
        isTrue,
      );

      // Verify recreated v2 views.
      final liquidaciones = await (db.select(
        db.vLiquidacionProductor,
      )..orderBy([(t) => OrderingTerm.asc(t.productorId)])).get();
      expect(liquidaciones, hasLength(2));
      expect(liquidaciones[0].productorId, 'prod-1');
      expect(liquidaciones[0].costoBrutoBs, 4000);
      expect(liquidaciones[0].descuentoPrepagadoBs, 4000);
      expect(liquidaciones[0].saldoNetoPagarBs, 0);
      // prod-2 must exclude ai-annulled (5000) and report only ai-active-paid (15000).
      expect(liquidaciones[1].productorId, 'prod-2');
      expect(liquidaciones[1].costoBrutoBs, 15000);
      expect(liquidaciones[1].descuentoPrepagadoBs, 0);
      expect(liquidaciones[1].saldoNetoPagarBs, 15000);

      final cuadre = await db.select(db.vCuadreFisicoCampana).getSingle();
      expect(cuadre.campanaId, 'camp-1');
      expect(cuadre.productoId, 'p-1');
      expect(cuadre.stockInicial, 200000);
      expect(cuadre.comprasRecibidas, 500000);
      expect(cuadre.totalDevuelto, 100000);
      expect(cuadre.comprasNetas, 400000);
      expect(cuadre.totalDisponible, 600000);
      expect(cuadre.totalAplicado, 200000);
      expect(cuadre.sobranteTeorico, 400000);
      expect(cuadre.valorSobranteTeoricoBs, 37000);

      final audit = await db.select(db.vAuditoriaNotasCompra).getSingle();
      expect(audit.totalDeclaradoBs, 50000);
      expect(audit.totalBrutoCalculadoBs, 50000);
      expect(audit.totalNetoCalculadoBs, 40000);
      expect(audit.totalCalculadoBs, 40000);
      expect(audit.diferenciaBs, 0);

      // Verify idx_lotes_stock_fifo survived/rebuilt after TableMigration(lotesStock).
      final indexRow = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'idx_lotes_stock_fifo'",
          )
          .getSingleOrNull();
      expect(indexRow, isNotNull);

      // Verify new lotes_stock CHECK is active post-migration.
      await expectLater(
        () => db.customStatement('''
            INSERT INTO lotes_stock (
              id, campana_id, producto_id, nota_compra_item_id, es_prepagado,
              propietario_productor_id, cantidad_inicial, cantidad_disponible,
              costo_unit_bs, fecha_ingreso
            )
            VALUES ('lot-bad', 'camp-1', 'p-1', NULL, 0, 'prod-1', 10000, 10000, 10000, '2026-05-03')
          '''),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );
    } finally {
      await db.close();
    }
  });

  test('aborts v1->v2 migration on illegal preexisting private paid lot and preserves original v1 DB', () async {
    final tempDir = Directory.systemTemp.createTempSync(
      'agrohoy_v2_abort_test_',
    );
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final dbFile = File('${tempDir.path}/legacy_invalid_v1.sqlite');
    final v1Sql = _loadV1SchemaSql();

    final db = AppDatabase(
      NativeDatabase(
        dbFile,
        setup: (rawDb) {
          rawDb.execute('PRAGMA foreign_keys = ON;');
          rawDb.execute(v1Sql);
          rawDb.execute('''
              INSERT INTO campanas (id, nombre, estado, fecha_inicio)
              VALUES ('camp-1', 'Invierno 2026', 'ACTIVA', '2026-05-01');
              INSERT INTO productores (id, nombre)
              VALUES ('prod-1', 'Juan Perez');
              INSERT INTO productos (id, nombre_canonico, unidad, categoria)
              VALUES ('p-1', 'Glifosato 480 SL', 'L', 'HERBICIDA');
              INSERT INTO lotes_stock (
                id, campana_id, producto_id, nota_compra_item_id, es_prepagado,
                propietario_productor_id, cantidad_inicial, cantidad_disponible,
                costo_unit_bs, fecha_ingreso
              )
              VALUES ('lot-invalid-1', 'camp-1', 'p-1', NULL, 0, 'prod-1', 100000, 100000, 50000, '2026-05-01');
              PRAGMA user_version = 1;
            ''');
        },
      ),
    );

    try {
      await expectLater(
        () => db.customSelect('SELECT 1').get(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('lotes_stock'),
              contains('es_prepagado = 0'),
              contains('propietario_productor_id'),
              contains('lot-invalid-1'),
            ),
          ),
        ),
      );
    } finally {
      await db.close();
    }

    final inspector = _RawSqliteDb(NativeDatabase(dbFile));
    try {
      final versionRow = await inspector
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(versionRow.read<int>('user_version'), 1);

      final lotRow = await inspector
          .customSelect(
            "SELECT id, es_prepagado, propietario_productor_id FROM lotes_stock WHERE id = 'lot-invalid-1'",
          )
          .getSingle();
      expect(lotRow.read<int>('es_prepagado'), 0);
      expect(lotRow.read<String?>('propietario_productor_id'), 'prod-1');

      final columns = await inspector
          .customSelect("PRAGMA table_info('aplicacion_items')")
          .get();
      expect(
        columns.any((row) => row.read<String>('name') == 'estado'),
        isFalse,
      );

      final cuadreView = await inspector
          .customSelect(
            "SELECT sql FROM sqlite_master WHERE type = 'view' AND name = 'v_cuadre_fisico_campana'",
          )
          .getSingle();
      expect(cuadreView.read<String>('sql'), isNot(contains('total_devuelto')));
    } finally {
      await inspector.close();
    }
  });

  test('fails in beforeOpen when foreign_key_check finds violations', () async {
    final tempDir = Directory.systemTemp.createTempSync('agrohoy_v2_fk_test_');
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final dbFile = File('${tempDir.path}/corrupt_fk.sqlite');
    final cleanDb = AppDatabase(NativeDatabase(dbFile));
    try {
      await cleanDb.customSelect('SELECT 1').get();
    } finally {
      await cleanDb.close();
    }

    final corruptDb = AppDatabase(
      NativeDatabase(
        dbFile,
        setup: (rawDb) {
          rawDb.execute('PRAGMA foreign_keys = OFF;');
          rawDb.execute('''
            INSERT INTO producto_alias (id, producto_id, alias)
            VALUES ('bad-alias', 'missing-product-id', 'Fantasma');
          ''');
        },
      ),
    );

    try {
      await expectLater(
        () => corruptDb.customSelect('SELECT 1').get(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Foreign key constraint violation'),
          ),
        ),
      );
    } finally {
      await corruptDb.close();
    }
  });

  test('rejects unsupported upgrade path explicitly', () async {
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('PRAGMA user_version = 13;');
        },
      ),
    );

    try {
      await expectLater(
        () => db.customSelect('SELECT 1').get(),
        throwsA(isA<UnsupportedError>()),
      );
    } finally {
      await db.close();
    }
  });

  test(
    'regression: post-receipt return shows applied=0 and invoice difference=0',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      try {
        await _seedCampaignProductAndSupplier(db);

        await db
            .into(db.notasCompra)
            .insert(
              NotasCompraCompanion.insert(
                id: 'nc-1',
                campanaId: 'camp-1',
                proveedorId: 'prov-1',
                nroNota: 'F-100',
                fecha: '2026-05-02',
                totalDeclaradoBs: 50000,
              ),
            );
        await db
            .into(db.notaCompraItems)
            .insert(
              NotaCompraItemsCompanion.insert(
                id: 'nci-1',
                notaCompraId: 'nc-1',
                productoId: 'p-1',
                cantidadComprada: 500000,
                cantidadDevuelta: const Value(100000),
                precioUnitOrig: 100000,
                precioUnitBs: 100000,
                destino: const Value('CAMPANA_ACTUAL'),
                estadoEntrega: const Value('RECIBIDO'),
              ),
            );
        await db
            .into(db.lotesStock)
            .insert(
              LotesStockCompanion.insert(
                id: 'lot-1',
                campanaId: 'camp-1',
                productoId: 'p-1',
                notaCompraItemId: const Value('nci-1'),
                cantidadInicial: 500000,
                cantidadDisponible: 400000,
                costoUnitBs: 100000,
                fechaIngreso: '2026-05-02',
              ),
            );
        await db
            .into(db.movimientosKardex)
            .insert(
              MovimientosKardexCompanion.insert(
                id: 'mk-compra',
                campanaId: 'camp-1',
                productoId: 'p-1',
                loteStockId: const Value('lot-1'),
                tipo: 'COMPRA',
                cantidadSigned: 500000,
                costoUnitBs: const Value(100000),
                referenciaTabla: const Value('nota_compra_items'),
                referenciaId: const Value('nci-1'),
              ),
            );
        await db
            .into(db.movimientosKardex)
            .insert(
              MovimientosKardexCompanion.insert(
                id: 'mk-dev',
                campanaId: 'camp-1',
                productoId: 'p-1',
                loteStockId: const Value('lot-1'),
                tipo: 'DEVOLUCION',
                cantidadSigned: -100000,
                costoUnitBs: const Value(100000),
                referenciaTabla: const Value('nota_compra_items'),
                referenciaId: const Value('nci-1'),
              ),
            );

        final cuadre = await db.select(db.vCuadreFisicoCampana).getSingle();
        expect(cuadre.stockInicial, 0);
        expect(cuadre.comprasRecibidas, 500000);
        expect(cuadre.totalDevuelto, 100000);
        expect(cuadre.comprasNetas, 400000);
        expect(cuadre.totalDisponible, 400000);
        expect(cuadre.totalAplicado, 0);
        expect(cuadre.sobranteTeorico, 400000);
        expect(cuadre.valorSobranteTeoricoBs, 40000);

        final audit = await db.select(db.vAuditoriaNotasCompra).getSingle();
        expect(audit.totalDeclaradoBs, 50000);
        expect(audit.totalBrutoCalculadoBs, 50000);
        expect(audit.totalNetoCalculadoBs, 40000);
        expect(audit.totalCalculadoBs, 40000);
        expect(audit.diferenciaBs, 0);
      } finally {
        await db.close();
      }
    },
  );

  test('regression: pre-receipt return plus partial receipt does not double-subtract returned quantity', () async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      await _seedCampaignProductAndSupplier(db);

      await db
          .into(db.notasCompra)
          .insert(
            NotasCompraCompanion.insert(
              id: 'nc-1',
              campanaId: 'camp-1',
              proveedorId: 'prov-1',
              nroNota: 'F-101',
              fecha: '2026-05-02',
              totalDeclaradoBs: 50000,
            ),
          );
      await db
          .into(db.notaCompraItems)
          .insert(
            NotaCompraItemsCompanion.insert(
              id: 'nci-1',
              notaCompraId: 'nc-1',
              productoId: 'p-1',
              cantidadComprada: 500000,
              cantidadDevuelta: const Value(100000),
              precioUnitOrig: 100000,
              precioUnitBs: 100000,
              destino: const Value('CAMPANA_ACTUAL'),
              estadoEntrega: const Value('RECIBIDO'),
            ),
          );
      // Pre-receipt return had lote_stock_id = NULL; subsequent receipt created a 40 L lot.
      await db
          .into(db.movimientosKardex)
          .insert(
            MovimientosKardexCompanion.insert(
              id: 'mk-pre-dev',
              campanaId: 'camp-1',
              productoId: 'p-1',
              loteStockId: const Value(null),
              tipo: 'DEVOLUCION',
              cantidadSigned: -100000,
              costoUnitBs: const Value(100000),
              referenciaTabla: const Value('nota_compra_items'),
              referenciaId: const Value('nci-1'),
              observaciones: const Value(
                'DEVOLUCION_SIN_LOTE: sin ajuste de bodega',
              ),
            ),
          );
      await db
          .into(db.lotesStock)
          .insert(
            LotesStockCompanion.insert(
              id: 'lot-partial',
              campanaId: 'camp-1',
              productoId: 'p-1',
              notaCompraItemId: const Value('nci-1'),
              cantidadInicial: 400000,
              cantidadDisponible: 400000,
              costoUnitBs: 100000,
              fechaIngreso: '2026-05-03',
            ),
          );
      await db
          .into(db.movimientosKardex)
          .insert(
            MovimientosKardexCompanion.insert(
              id: 'mk-partial-rec',
              campanaId: 'camp-1',
              productoId: 'p-1',
              loteStockId: const Value('lot-partial'),
              tipo: 'COMPRA',
              cantidadSigned: 400000,
              costoUnitBs: const Value(100000),
              referenciaTabla: const Value('nota_compra_items'),
              referenciaId: const Value('nci-1'),
            ),
          );

      final cuadre = await db.select(db.vCuadreFisicoCampana).getSingle();
      expect(cuadre.comprasRecibidas, 400000);
      expect(cuadre.totalDevuelto, 0);
      expect(cuadre.comprasNetas, 400000);
      expect(cuadre.totalDisponible, 400000);
      expect(cuadre.totalAplicado, 0);
      expect(cuadre.sobranteTeorico, 400000);

      final audit = await db.select(db.vAuditoriaNotasCompra).getSingle();
      expect(audit.totalBrutoCalculadoBs, 50000);
      expect(audit.totalNetoCalculadoBs, 40000);
      expect(audit.totalCalculadoBs, 40000);
      expect(audit.diferenciaBs, 0);
    } finally {
      await db.close();
    }
  });

  test('regression: gross vs net audit with discount, fractional rounding, and remainder sum in cuadre', () async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      await _seedCampaignProductAndSupplier(db);
      await db
          .into(db.productos)
          .insert(
            ProductosCompanion.insert(
              id: 'p-2',
              nombreCanonico: 'Producto p-2',
              unidad: 'L',
              categoria: 'FUNGICIDA',
            ),
          );

      // Gross: round(1.5 * 33.3333) = 5000 cents + 2.0 * 10.00 = 2000 cents - 1500 discount = 5500.
      // Net: round(1.0 * 33.3333) = 3333 cents + 2000 cents - 1500 discount = 3833.
      await db
          .into(db.notasCompra)
          .insert(
            NotasCompraCompanion.insert(
              id: 'nc-1',
              campanaId: 'camp-1',
              proveedorId: 'prov-1',
              nroNota: 'F-200',
              fecha: '2026-05-02',
              totalDeclaradoBs: 5500,
              descuentoGlobalBs: const Value(1500),
            ),
          );
      await db
          .into(db.notaCompraItems)
          .insert(
            NotaCompraItemsCompanion.insert(
              id: 'nci-1',
              notaCompraId: 'nc-1',
              productoId: 'p-1',
              cantidadComprada: 15000,
              cantidadDevuelta: const Value(5000),
              precioUnitOrig: 333333,
              precioUnitBs: 333333,
            ),
          );
      await db
          .into(db.notaCompraItems)
          .insert(
            NotaCompraItemsCompanion.insert(
              id: 'nci-2',
              notaCompraId: 'nc-1',
              productoId: 'p-2',
              cantidadComprada: 20000,
              precioUnitOrig: 100000,
              precioUnitBs: 100000,
            ),
          );

      final audit = await db.select(db.vAuditoriaNotasCompra).getSingle();
      expect(audit.totalBrutoCalculadoBs, 5500);
      expect(audit.totalNetoCalculadoBs, 3833);
      expect(audit.totalCalculadoBs, 3833);
      expect(audit.diferenciaBs, 0);

      // Two lots with 3.33 cents each (remainder 330000 each -> sum 660000 -> rounds to 7 cents total).
      await db
          .into(db.lotesStock)
          .insert(
            LotesStockCompanion.insert(
              id: 'lot-rem-1',
              campanaId: 'camp-1',
              productoId: 'p-1',
              esPrepagado: const Value(1),
              cantidadInicial: 10000,
              cantidadDisponible: 10000,
              costoUnitBs: 333,
              fechaIngreso: '2026-05-01',
            ),
          );
      await db
          .into(db.lotesStock)
          .insert(
            LotesStockCompanion.insert(
              id: 'lot-rem-2',
              campanaId: 'camp-1',
              productoId: 'p-1',
              esPrepagado: const Value(1),
              cantidadInicial: 10000,
              cantidadDisponible: 10000,
              costoUnitBs: 333,
              fechaIngreso: '2026-05-02',
            ),
          );

      final cuadre = await db.select(db.vCuadreFisicoCampana).getSingle();
      expect(cuadre.valorSobranteTeoricoBs, 7);
    } finally {
      await db.close();
    }
  });

  test('direct SQL CHECK constraints enforce lotes_stock prepaid/owner and aplicacion_items estado', () async {
    final db = AppDatabase(NativeDatabase.memory());
    try {
      await _seedCampaignProductAndSupplier(db);

      // Illegal private paid lot via direct SQL must fail.
      await expectLater(
        () => db.customStatement('''
            INSERT INTO lotes_stock (
              id, campana_id, producto_id, nota_compra_item_id, es_prepagado,
              propietario_productor_id, cantidad_inicial, cantidad_disponible,
              costo_unit_bs, fecha_ingreso
            )
            VALUES ('lot-illegal', 'camp-1', 'p-1', NULL, 0, 'prod-1', 10000, 10000, 10000, '2026-05-01')
          '''),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );

      // Valid lot combinations succeed.
      await db.customStatement('''
          INSERT INTO lotes_stock (
            id, campana_id, producto_id, nota_compra_item_id, es_prepagado,
            propietario_productor_id, cantidad_inicial, cantidad_disponible,
            costo_unit_bs, fecha_ingreso
          )
          VALUES
            ('lot-priv-prep', 'camp-1', 'p-1', NULL, 1, 'prod-1', 10000, 10000, 10000, '2026-05-01'),
            ('lot-comm-prep', 'camp-1', 'p-1', NULL, 1, NULL, 10000, 10000, 10000, '2026-05-01'),
            ('lot-comm-paid', 'camp-1', 'p-1', NULL, 0, NULL, 10000, 10000, 10000, '2026-05-01')
        ''');

      // Updating private lot to non-prepaid must fail.
      await expectLater(
        () => db.customStatement(
          "UPDATE lotes_stock SET es_prepagado = 0 WHERE id = 'lot-priv-prep'",
        ),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );

      // aplicacion_items.estado default + CHECK validation.
      await db
          .into(db.aplicaciones)
          .insert(
            AplicacionesCompanion.insert(
              id: 'app-1',
              campanaId: 'camp-1',
              campanaLoteId: 'cl-prod-1',
              ordenEtapa: 1,
              nombreEtapa: 'Herbicida',
              hectareasAplicadas: 1000,
              fechaAplicacion: '2026-05-05',
            ),
          );

      await db.customStatement('''
          INSERT INTO aplicacion_items (
            id, aplicacion_id, producto_id, cantidad_aplicada
          )
          VALUES ('ai-default', 'app-1', 'p-1', 10000)
        ''');
      final insertedDefault = await (db.select(
        db.aplicacionItems,
      )..where((t) => t.id.equals('ai-default'))).getSingle();
      expect(insertedDefault.estado, 'ACTIVO');

      await db.customStatement(
        "UPDATE aplicacion_items SET estado = 'ANULADO' WHERE id = 'ai-default'",
      );
      final updatedAnulado = await (db.select(
        db.aplicacionItems,
      )..where((t) => t.id.equals('ai-default'))).getSingle();
      expect(updatedAnulado.estado, 'ANULADO');

      await expectLater(
        () => db.customStatement('''
            INSERT INTO aplicacion_items (
              id, aplicacion_id, producto_id, cantidad_aplicada, estado
            )
            VALUES ('ai-bad', 'app-1', 'p-1', 10000, 'INVALIDO')
          '''),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );
    } finally {
      await db.close();
    }
  });

  test('migrates v2 database to v7 additively, preserves history and legacy no-lot seed receipts without backfilling stock, and enforces seed constraints', () async {
    final v1Sql = _loadV1SchemaSql();
    final db = AppDatabase(
      NativeDatabase.memory(
        setup: (rawDb) {
          rawDb.execute('PRAGMA foreign_keys = ON;');
          rawDb.execute(v1Sql);
          rawDb.execute(_seedHappyPathV1Sql);
          // Upgrade v1 fixture DDL to genuine v2 state before running v2->v3.
          rawDb.execute('''
              ALTER TABLE aplicacion_items
              ADD COLUMN estado TEXT NOT NULL DEFAULT 'ACTIVO'
              CHECK (estado IN ('ACTIVO', 'ANULADO'));
            ''');
          rawDb.execute('''
              UPDATE aplicacion_items
              SET estado = 'ANULADO'
              WHERE id = 'ai-annulled';
            ''');
          rawDb.execute('''
              INSERT INTO productos (id, nombre_canonico, unidad, categoria)
              VALUES ('p-seed', 'Inoculante Legado', 'L', 'INOCULANTE');
              INSERT INTO nota_compra_items (
                id, nota_compra_id, producto_id, cantidad_comprada, cantidad_devuelta,
                precio_unit_orig, precio_unit_bs, destino, estado_entrega
              )
              VALUES (
                'nci-legacy-seed', 'nc-1', 'p-seed', 50000, 0, 1200000, 1200000, 'SIEMBRA_INOCULANTE', 'RECIBIDO'
              );
            ''');
          rawDb.execute('PRAGMA user_version = 2;');
        },
      ),
    );

    try {
      final versionRow = await db
          .customSelect('PRAGMA user_version')
          .getSingle();
      expect(versionRow.read<int>('user_version'), 12);

      final fkViolations = await db
          .customSelect('PRAGMA foreign_key_check')
          .get();
      expect(fkViolations, isEmpty);

      // Legacy SIEMBRA_INOCULANTE receipt without stock lot must NOT be silently backfilled.
      final lots = await db.select(db.lotesStock).get();
      expect(lots, hasLength(2));
      expect(lots.any((l) => l.notaCompraItemId == 'nci-legacy-seed'), isFalse);

      final v3Indexes = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND name IN ('idx_siembra_tratamientos_campana', 'idx_siembra_tratamiento_items_trat')",
          )
          .get();
      expect(v3Indexes, hasLength(2));

      // Verify v3 CHECK & UNIQUE constraints on siembra_tratamientos and siembra_tratamiento_items.
      await expectLater(
        () => db.customStatement('''
            INSERT INTO siembra_tratamientos (
              id, campana_id, campana_lote_id, aplicacion_id, bolsas_semilla, peso_bolsa_kg
            )
            VALUES ('st-bad-bags', 'camp-1', 'cl-1', 'app-1', 0, 500000)
          '''),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );

      await db.customStatement('''
          INSERT INTO siembra_tratamientos (
            id, campana_id, campana_lote_id, aplicacion_id, bolsas_semilla, peso_bolsa_kg
          )
          VALUES ('st-1', 'camp-1', 'cl-1', 'app-1', 44, 500000)
        ''');

      await expectLater(
        () => db.customStatement('''
            INSERT INTO siembra_tratamiento_items (
              id, siembra_tratamiento_id, aplicacion_item_id, modo_calculo, dosis_tn_semilla
            )
            VALUES ('sti-bad-mode', 'st-1', 'ai-active-prepaid', 'DOSIS_HA', 2000000)
          '''),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );

      await expectLater(
        () => db.customStatement('''
            INSERT INTO siembra_tratamiento_items (
              id, siembra_tratamiento_id, aplicacion_item_id, modo_calculo, dosis_tn_semilla
            )
            VALUES ('sti-bad-dose', 'st-1', 'ai-active-prepaid', 'DOSIS_TN_SEMILLA', 0)
          '''),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('constraint failed'),
          ),
        ),
      );
    } finally {
      await db.close();
    }
  });
}
