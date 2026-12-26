import 'package:drift/drift.dart';

/// Local-only synchronization metadata installed idempotently on every open.
///
/// These objects never travel to the server and do not change the domain
/// schema version: they only track which local rows still need to be pushed
/// (`sync_status`), which rows were deleted locally (`sync_tombstones`), the
/// last server pull cursor per table (`sync_cursors`), and which receipt photos
/// were already uploaded (`sync_photo_uploads`).
abstract final class SyncInfrastructure {
  /// Synced domain tables in parent -> child foreign-key order.
  ///
  /// Upserts are applied in this order; deletes in reverse order.
  static const List<String> syncedTables = <String>[
    'campanas',
    'productores',
    'campana_lotes',
    'campana_etapas',
    'proveedores',
    'productos',
    'producto_alias',
    'notas_compra',
    'nota_compra_items',
    'lotes_stock',
    'aplicaciones',
    'aplicacion_items',
    'aplicacion_item_consumos',
    'siembra_tratamientos',
    'siembra_tratamiento_items',
    'movimientos_kardex',
    'conteos_fisicos',
    'tercero_abonos',
    'liquidaciones_venta',
    'entrega_grano_items',
    'costos_operativos',
    'costos_operativos_repartos',
    'caja_movimientos',
    'caja_verificaciones',
    'compensaciones_socios',
    'arrastres_saldos_socios',
    'apuntes_campo',
  ];

  /// Append-only ledger tables: an existing local row is never overwritten
  /// by a pulled copy (UUID idempotency).
  static const Set<String> appendOnlyTables = <String>{'movimientos_kardex'};

  static const String _nowMicrosSql =
      "(CAST(strftime('%s', 'now') AS INTEGER) * 1000000)";

  static const String _guardInactiveSql =
      '(SELECT COALESCE(MAX(active), 0) FROM sync_apply_guard) = 0';

  /// Creates local sync tables and change-tracking triggers if missing.
  static Future<void> install(DatabaseConnectionUser db) async {
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_cursors (
        tabla TEXT NOT NULL PRIMARY KEY,
        cursor TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      ) STRICT
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_tombstones (
        tabla TEXT NOT NULL,
        registro_id TEXT NOT NULL,
        deleted_at INTEGER NOT NULL,
        sync_status TEXT NOT NULL DEFAULT 'PENDING'
          CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
        PRIMARY KEY (tabla, registro_id)
      ) STRICT
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_apply_guard (
        id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
        active INTEGER NOT NULL DEFAULT 0 CHECK (active IN (0, 1))
      ) STRICT
    ''');
    await db.customStatement(
      'INSERT OR IGNORE INTO sync_apply_guard (id, active) VALUES (1, 0)',
    );
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_photo_uploads (
        local_path TEXT NOT NULL PRIMARY KEY,
        remote_key TEXT NOT NULL,
        uploaded_at INTEGER NOT NULL
      ) STRICT
    ''');
    // Phase 14 scoped revision-sync state (local-only, never synced).
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_scope_bindings (
        account_id TEXT NOT NULL,
        org_id TEXT NOT NULL,
        campaign_id TEXT NOT NULL,
        last_revision INTEGER NOT NULL DEFAULT 0 CHECK (last_revision >= 0),
        last_synced_at INTEGER,
        state TEXT NOT NULL DEFAULT 'ACTIVE'
          CHECK (state IN ('ACTIVE', 'REVOKED', 'NEEDS_RESNAPSHOT')),
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (account_id, org_id, campaign_id)
      ) STRICT
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_record_revisions (
        org_id TEXT NOT NULL,
        campaign_id TEXT NOT NULL,
        tabla TEXT NOT NULL,
        registro_id TEXT NOT NULL,
        server_revision INTEGER CHECK (server_revision IS NULL OR server_revision > 0),
        local_generation INTEGER NOT NULL DEFAULT 0 CHECK (local_generation >= 0),
        pending_mutation_id TEXT,
        deleted INTEGER NOT NULL DEFAULT 0 CHECK (deleted IN (0, 1)),
        updated_at INTEGER NOT NULL,
        PRIMARY KEY (org_id, campaign_id, tabla, registro_id)
      ) STRICT
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_conflict_log (
        id TEXT NOT NULL PRIMARY KEY,
        org_id TEXT NOT NULL,
        campaign_id TEXT NOT NULL,
        tabla TEXT NOT NULL,
        registro_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        detail TEXT,
        resolved_at INTEGER,
        created_at INTEGER NOT NULL
      ) STRICT
    ''');
    await db.customStatement('''
      CREATE INDEX IF NOT EXISTS idx_sync_conflict_log_scope
      ON sync_conflict_log (org_id, campaign_id, resolved_at, created_at DESC)
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS sync_photo_cache (
        org_id TEXT NOT NULL,
        campaign_id TEXT NOT NULL,
        bucket TEXT NOT NULL
          CHECK (bucket IN ('purchase_photos', 'sale_photos', 'field_note_photos')),
        local_path TEXT NOT NULL,
        remote_key TEXT NOT NULL,
        synced_at INTEGER NOT NULL,
        PRIMARY KEY (org_id, campaign_id, local_path),
        UNIQUE (org_id, campaign_id, remote_key)
      ) STRICT
    ''');

    final existingTableRows = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
        .get();
    final existingTables = existingTableRows
        .map((row) => row.read<String>('name'))
        .toSet();

    for (final table in syncedTables) {
      if (!existingTables.contains(table)) {
        continue;
      }
      // A local edit of an already-synced row re-queues it for push and
      // bumps updated_at when the writer did not.
      await db.customStatement('''
        CREATE TRIGGER IF NOT EXISTS trg_sync_dirty_$table
        AFTER UPDATE ON $table
        FOR EACH ROW
        WHEN OLD.sync_status = 'SYNCED'
          AND NEW.sync_status = 'SYNCED'
          AND $_guardInactiveSql
        BEGIN
          UPDATE $table
          SET sync_status = 'PENDING',
              updated_at = CASE
                WHEN NEW.updated_at = OLD.updated_at
                  THEN MAX(OLD.updated_at + 1, $_nowMicrosSql)
                ELSE NEW.updated_at
              END
          WHERE id = NEW.id;
        END
      ''');
      // Local deletes (including FK cascades) leave a tombstone to push.
      await db.customStatement('''
        CREATE TRIGGER IF NOT EXISTS trg_sync_tombstone_$table
        AFTER DELETE ON $table
        FOR EACH ROW
        WHEN $_guardInactiveSql
        BEGIN
          INSERT OR REPLACE INTO sync_tombstones
            (tabla, registro_id, deleted_at, sync_status)
          VALUES ('$table', OLD.id, $_nowMicrosSql, 'PENDING');
        END
      ''');
    }
  }
}
