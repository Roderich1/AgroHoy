import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'sync_infrastructure.dart';

part 'app_database.g.dart';

@DriftDatabase(
  include: {
    'schema.drift',
    'third_party_payments.drift',
    'ventas.drift',
    'scan_jobs.drift',
    'operating_costs.drift',
    'cash_ledger.drift',
    'partner_carryovers.drift',
    'field_notes.drift',
    'campaign_stages.drift',
  },
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  AppDatabase.local() : this(_openLocal());

  static const currentSchemaVersion = 12;

  static const phase11TableNames = <String>[
    'costos_operativos',
    'costos_operativos_repartos',
    'caja_movimientos',
    'caja_verificaciones',
    'compensaciones_socios',
  ];

  static String newId() => const Uuid().v4();

  static int nowMicros() => DateTime.now().toUtc().microsecondsSinceEpoch;

  static QueryExecutor _openLocal() => LazyDatabase(() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return NativeDatabase.createInBackground(
      File.fromUri(directory.uri.resolve('agrohoy.sqlite')),
    );
  });

  @override
  int get schemaVersion => currentSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      final isSupported = from >= 1 && to <= currentSchemaVersion && from < to;
      if (!isSupported) {
        throw UnsupportedError(
          'Unsupported database schema migration from v$from to v$to.',
        );
      }

      // SQLite ignores PRAGMA foreign_keys changes inside a transaction.
      await customStatement('PRAGMA foreign_keys = OFF');
      try {
        await transaction(() async {
          if (from == 1 && to >= 2) {
            await _migrateV1ToV2(m);
          }
          if (from <= 2 && to >= 3) {
            await _migrateV2ToV3(m);
          }
          if (from <= 3 && to >= 4) {
            await _migrateV3ToV4(m);
          }
          if (from <= 4 && to >= 5) {
            await _migrateV4ToV5(m);
          }
          if (from <= 5 && to >= 6) {
            await _migrateV5ToV6(m);
          }
          if (from < 7 && to >= 7) {
            await _migrateToV7(m, from: from);
          }
          if (from < 8 && to >= 8) {
            await _migrateV7ToV8(m);
          }
          if (from < 9 && to >= 9) {
            await _migrateToV9(m, from: from);
          }
          if (from < 10 && to >= 10) {
            await _migrateToV10(m);
          }
          if (from < 11 && to >= 11) {
            await _migrateToV11(m);
          }
          if (from < 12 && to >= 12) {
            await _migrateToV12(m, from: from);
          }
          await _assertNoForeignKeyViolations();
        });
      } finally {
        await customStatement('PRAGMA foreign_keys = ON');
      }
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await _assertNoForeignKeyViolations();
      await SyncInfrastructure.install(this);
    },
  );

  Future<void> _migrateV1ToV2(Migrator m) async {
    final invalidLots = await customSelect(
      'SELECT id, campana_id, producto_id, propietario_productor_id '
      'FROM lotes_stock '
      'WHERE es_prepagado = 0 AND propietario_productor_id IS NOT NULL',
    ).get();
    if (invalidLots.isNotEmpty) {
      final sampleIds = invalidLots
          .take(5)
          .map((row) => row.read<String>('id'))
          .join(', ');
      throw StateError(
        'Migration v1->v2 aborted: found ${invalidLots.length} illegal '
        'private non-prepaid lot(s) in lotes_stock '
        '(es_prepagado = 0 with propietario_productor_id IS NOT NULL): '
        '[$sampleIds].',
      );
    }

    await customStatement(
      'DROP VIEW IF EXISTS "${vLiquidacionProductor.entityName}"',
    );
    await customStatement(
      'DROP VIEW IF EXISTS "${vCuadreFisicoCampana.entityName}"',
    );
    await customStatement(
      'DROP VIEW IF EXISTS "${vAuditoriaNotasCompra.entityName}"',
    );

    await m.addColumn(aplicacionItems, aplicacionItems.estado);

    await customStatement('''
      UPDATE aplicacion_items
      SET estado = 'ANULADO'
      WHERE EXISTS (
        SELECT 1
        FROM movimientos_kardex mk
        WHERE mk.tipo = 'APLICACION'
          AND mk.lote_stock_id IS NULL
          AND mk.referencia_tabla = 'aplicacion_items'
          AND mk.referencia_id = aplicacion_items.id
          AND mk.cantidad_signed = 0
          AND mk.observaciones = 'ANULACION_ITEM'
      )
    ''');

    await m.alterTable(TableMigration(lotesStock));
    await customStatement(
      'DROP INDEX IF EXISTS "${idxLotesStockFifo.entityName}"',
    );
    await m.createIndex(idxLotesStockFifo);

    await m.createView(vLiquidacionProductor);
    await m.createView(vCuadreFisicoCampana);
    await m.createView(vAuditoriaNotasCompra);
  }

  Future<void> _migrateV2ToV3(Migrator m) async {
    await m.createTable(siembraTratamientos);
    await m.createTable(siembraTratamientoItems);
    await m.createIndex(idxSiembraTratamientosCampana);
    await m.createIndex(idxSiembraTratamientoItemsTrat);
    await m.createTable(terceroAbonos);
    await m.createIndex(idxTerceroAbonosItem);
  }

  Future<void> _migrateV3ToV4(Migrator m) async {
    await m.createTable(liquidacionesVenta);
    await m.createTable(entregaGranoItems);
    await m.createIndex(idxLiquidacionesVentaCampana);
    await m.createIndex(idxEntregaGranoLiq);
    await m.createIndex(idxEntregaGranoLoteProd);
  }

  Future<void> _migrateV4ToV5(Migrator m) async {
    await m.createTable(scanJobs);
    await m.createTable(scanPages);
    await m.createIndex(idxScanJobsAvailable);
    await m.createIndex(idxScanJobsCampaign);
  }

  Future<void> _migrateV5ToV6(Migrator m) async {
    await m.createTable(costosOperativos);
    await m.createTable(costosOperativosRepartos);
    await m.createTable(cajaMovimientos);
    await m.createTable(cajaVerificaciones);
    await m.createTable(compensacionesSocios);
    await m.createIndex(idxCostosOperativosCampana);
    await m.createIndex(idxCostosRepartosProductor);
    await m.createIndex(idxCajaMovimientosCampanaFecha);
    await m.createIndex(idxCajaVerificacionesCampanaFecha);
    await m.createIndex(idxCompensacionesSociosCampanaFecha);
  }

  Future<void> _migrateToV7(Migrator m, {required int from}) async {
    // Older upgrades create missing tables directly from the current definitions.
    // Rebuild only when the old table was already present at the starting version.
    if (from >= 5) await m.alterTable(TableMigration(scanJobs));
    if (from >= 6) {
      final costs = costosOperativos;
      await m.alterTable(
        TableMigration(
          costs,
          newColumns: [
            costs.modoRegistro,
            costs.unidad,
            costs.moneda,
            costs.tipoCambio,
            costs.precioUnitarioOrig,
            costs.estadoCobro,
            costs.terceroNombre,
          ],
          columnTransformer: {
            costs.precioUnitarioOrig: costs.precioUnitarioBs,
            costs.unidad: const CustomExpression<String>("""
            CASE categoria
              WHEN 'SEMILLA' THEN 'bolsa'
              WHEN 'VENTA_SEMILLA_TERCERO' THEN 'bolsa'
              WHEN 'ABONO_BASE' THEN 'kg'
              WHEN 'FLETE_INSUMOS' THEN 'TN'
              WHEN 'FLETE_GRANO' THEN 'TN'
              WHEN 'COSECHA' THEN 'ha'
              WHEN 'MAQUINARIA' THEN 'hora'
              WHEN 'DIESEL' THEN 'turril'
              ELSE 'global'
            END
          """),
          },
        ),
      );
      await m.alterTable(
        TableMigration(
          cajaMovimientos,
          newColumns: [
            cajaMovimientos.origenTabla,
            cajaMovimientos.origenId,
            cajaMovimientos.motivoAnulacion,
            cajaMovimientos.anuladoAt,
          ],
        ),
      );
    }
    await m.createIndex(idxCajaMovimientosOrigen);
    await m.createIndex(idxCajaMovimientosSaldoInicial);
    await m.createTable(arrastresSaldosSocios);
    await m.createIndex(idxArrastresSaldosSociosDestino);
  }

  Future<void> _migrateV7ToV8(Migrator m) async {
    await m.createTable(apuntesCampo);
    await m.createIndex(idxApuntesCampoCampanaEstado);
  }

  Future<void> _migrateToV9(Migrator m, {required int from}) async {
    if (from >= 7) {
      await m.alterTable(
        TableMigration(
          cajaMovimientos,
          newColumns: [
            cajaMovimientos.motivoAnulacion,
            cajaMovimientos.anuladoAt,
          ],
        ),
      );
    }
    if (from >= 6) {
      await m.alterTable(
        TableMigration(
          compensacionesSocios,
          newColumns: [
            compensacionesSocios.motivoAnulacion,
            compensacionesSocios.anuladoAt,
          ],
        ),
      );
    }
    await customStatement(
      'DROP INDEX IF EXISTS "${idxCajaMovimientosOrigen.entityName}"',
    );
    await customStatement(
      'DROP INDEX IF EXISTS "${idxCajaMovimientosSaldoInicial.entityName}"',
    );
    await customStatement(
      'DROP INDEX IF EXISTS "${idxCajaMovimientosArrastreOrigen.entityName}"',
    );
    await m.createIndex(idxCajaMovimientosOrigen);
    await m.createIndex(idxCajaMovimientosSaldoInicial);
    await m.createIndex(idxCajaMovimientosArrastreOrigen);
  }

  Future<void> _migrateToV10(Migrator m) async {
    final columns = await customSelect(
      'PRAGMA table_info(nota_compra_items)',
    ).get();
    final hasMoneda = columns.any(
      (row) => row.read<String>('name') == 'moneda',
    );
    if (!hasMoneda) {
      await m.addColumn(notaCompraItems, notaCompraItems.moneda);
    }
    await customStatement('''
      UPDATE nota_compra_items
      SET moneda = (
        SELECT nc.moneda
        FROM notas_compra nc
        WHERE nc.id = nota_compra_items.nota_compra_id
      )
      WHERE EXISTS (
        SELECT 1
        FROM notas_compra nc
        WHERE nc.id = nota_compra_items.nota_compra_id
      )
    ''');
  }

  Future<void> _migrateToV11(Migrator m) async {
    await customStatement(
      'DROP VIEW IF EXISTS "${vAuditoriaNotasCompra.entityName}"',
    );
    final columns = await customSelect(
      'PRAGMA table_info(notas_compra)',
    ).get();
    final hasVoidColumns = columns.any(
      (row) => row.read<String>('name') == 'motivo_anulacion',
    );
    if (!hasVoidColumns) {
      await m.alterTable(
        TableMigration(
          notasCompra,
          newColumns: [notasCompra.motivoAnulacion, notasCompra.anuladoAt],
        ),
      );
    } else {
      await m.alterTable(TableMigration(notasCompra));
    }
    await customStatement(
      'DROP INDEX IF EXISTS "${idxNotasCompraProveedorNro.entityName}"',
    );
    await m.createIndex(idxNotasCompraProveedorNro);
    await m.createView(vAuditoriaNotasCompra);
  }

  Future<void> _migrateToV12(Migrator m, {required int from}) async {
    if (from >= 2) {
      await m.alterTable(TableMigration(siembraTratamientoItems));
    }
    await m.createTable(campanaEtapas);
    await customStatement(
      'CREATE INDEX IF NOT EXISTS idx_campana_etapas_campana_orden '
      'ON campana_etapas (campana_id, orden, id)',
    );

    const defaultStages = <({int orden, String nombre, int esSiembra})>[
      (orden: 1, nombre: 'Siembra / Inoc.', esSiembra: 1),
      (orden: 2, nombre: 'Herbicida', esSiembra: 0),
      (orden: 3, nombre: '1.º Fung.', esSiembra: 0),
      (orden: 4, nombre: '2.º Fung.', esSiembra: 0),
      (orden: 5, nombre: '3.º Fung.', esSiembra: 0),
      (orden: 6, nombre: 'Secante', esSiembra: 0),
    ];

    final now = nowMicros();
    final campaignRows = await customSelect('SELECT id FROM campanas').get();
    for (final campaignRow in campaignRows) {
      final campaignId = campaignRow.read<String>('id');
      final existingStages = await customSelect(
        'SELECT nombre FROM campana_etapas WHERE campana_id = ?',
        variables: <Variable<Object>>[Variable.withString(campaignId)],
      ).get();
      if (existingStages.isNotEmpty) {
        continue;
      }

      final seededNames = <String>{};
      var nextOrder = 1;
      for (final stage in defaultStages) {
        await customStatement(
          'INSERT INTO campana_etapas '
          '(id, sync_status, updated_at, campana_id, orden, nombre, es_siembra, created_at) '
          "VALUES (?, 'PENDING', ?, ?, ?, ?, ?, ?)",
          <Object?>[
            newId(),
            now,
            campaignId,
            stage.orden,
            stage.nombre,
            stage.esSiembra,
            now,
          ],
        );
        seededNames.add(stage.nombre.trim().toLowerCase());
        nextOrder = stage.orden + 1;
      }

      final appRows = await customSelect(
        '''
        SELECT a.nombre_etapa
        FROM aplicaciones a
        LEFT JOIN siembra_tratamientos st ON st.aplicacion_id = a.id
        WHERE a.campana_id = ?
          AND st.id IS NULL
        ORDER BY a.orden_etapa ASC, a.created_at ASC, a.id ASC
        ''',
        variables: <Variable<Object>>[Variable.withString(campaignId)],
      ).get();
      for (final appRow in appRows) {
        final rawName = appRow.read<String>('nombre_etapa').trim();
        if (rawName.isEmpty) {
          continue;
        }
        final norm = rawName.toLowerCase();
        if (!seededNames.add(norm)) {
          continue;
        }
        await customStatement(
          'INSERT INTO campana_etapas '
          '(id, sync_status, updated_at, campana_id, orden, nombre, es_siembra, created_at) '
          "VALUES (?, 'PENDING', ?, ?, ?, ?, 0, ?)",
          <Object?>[newId(), now, campaignId, nextOrder, rawName, now],
        );
        nextOrder++;
      }
    }
  }

  Future<void> _assertNoForeignKeyViolations() async {
    final violations = await customSelect('PRAGMA foreign_key_check').get();
    if (violations.isEmpty) {
      return;
    }
    final details = violations
        .map(
          (row) =>
              '${row.data['table']}(rowid=${row.data['rowid']}) -> '
              '${row.data['parent']}[fkid=${row.data['fkid']}]',
        )
        .join('; ');
    throw StateError('Foreign key constraint violation(s) detected: $details');
  }
}
