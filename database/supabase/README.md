# Phase 10 staging relay

`phase10_sync.sql` installs a private PostgreSQL/Supabase relay, **not** the AgroHoy domain schema. The relay stores exact SQLite-scaled row snapshots and tombstones; it never writes `database/schema.sql` tables, applies stock mutations, or reconciles balances independently. It is not wired to the legacy mobile sync engine and must not be activated against production data.

## Access and wire contract

- A trusted provisioning service creates a `(org_id, campaign_id)` scope and binds its members to Supabase Auth user UUIDs. Mobile callers cannot manage memberships or row grants. Roles and scope are checked server-side rather than accepted from payloads.
- `admin` and `operador` can read/write the invited campaign. `productor_lectura` can read only rows explicitly assigned in `agrohoy_sync_private.visible_records`; they cannot mutate records or access the receipt bucket. Anonymous sessions cannot invoke the RPCs. The relay tables have RLS enabled and are not exposed to clients.
- `agrohoy_sync_pull(p_org, p_campaign, p_after, p_limit)` returns `{changes, cursor, has_more}`. Page size is 1–100, and `cursor` remains unchanged on an empty page. The cursor and each change's `revision` are decimal strings. A change has `{table, id, revision, deleted, payload}`. This is a feed of the latest row states, not a history of every edit; retain the cursor per authorized account and campaign and advance it only after durable local application.
- `agrohoy_sync_push(p_org, p_campaign, p_mutation_id, p_table, p_record_id, p_base_revision, p_deleted, p_payload)` returns `{status, change}`. Use a stable mutation UUID when retrying the same request. Different inputs or actors cannot reuse it. Use SQL/JSON null for the base revision on creation and the last acknowledged revision for compare-and-swap updates and deletes. A conflict returns the row observed on the first attempt (or null when absent). Apply the current pull state before deciding how to resolve a conflict. Tombstones cannot be reused; use a new record UUID for a genuinely new record. Kardex insertions are immutable; only replay of the same mutation is treated as applied.
- Wire payloads are flat JSON objects: lowercase SQL column names with at most 64 keys, at most 16 KiB after PostgreSQL JSONB serialization, and byte-bounded strings (4096), JSON null, or exact signed integers within ±9,007,199,254,740,991. Scaled decimals and SQLite integer flags travel as integers. Local ID/sync metadata and raw receipt paths are rejected. `campanas` must match the scope's campaign UUID; a non-null `campana_id` must match when present. Local-only scan tables are not transported.

## Receipt storage

The private `agrohoy-sync-receipts` bucket accepts JPEG/PNG objects up to 6 MiB. `admin` and `operador` in the scope can upload new objects and read them, but cannot update or delete them. The canonical key is `<organization UUID>/<campaign UUID>/<64 lowercase hex characters>`; the last component is the SHA-256 of the bytes. The app must verify the digest before caching a downloaded receipt.

All 26 tables listed in `SyncInfrastructure.syncedTables` are accepted by `agrohoy_sync_push` (including v6–v8 additions: `costos_operativos`, `costos_operativos_repartos`, `caja_movimientos`, `caja_verificaciones`, `compensaciones_socios`, `arrastres_saldos_socios`, and `apuntes_campo`). Local OCR tables (`scan_jobs`, `scan_pages`) remain excluded. Only `notas_compra` (`foto_url`), `liquidaciones_venta` (`foto_boleta_url`), and `apuntes_campo` (`foto_url`) accept the opaque `photo_key` field on the wire; local filesystem paths are always stripped and rejected by both client and server.

## Phase 14 local closure

Phase 14 adds the isolated `ScopedCloudSyncService` coordinator (per `(account_id, org_id, campaign_id)` binding), durable revision/conflict/photo-cache local tables (`sync_scope_bindings`, `sync_record_revisions`, `sync_conflict_log`, `sync_photo_cache`), in-memory session configuration (`cloud_sync_runtime.dart`), and `SyncDiagnosticsPage` (`/inicio/sincronizacion`). The legacy timestamp-based `SyncEngine` remains intentionally decoupled from `SupabaseCloudSyncGateway`.

Note on SQL execution: the v6–v8 parity edits in `phase10_sync.sql` and `phase10_checks.sql` were statically verified in Phase 14 because neither `psql` nor `@electric-sql/pglite` is installed in this Windows workspace. Run both scripts against a disposable PostgreSQL/PGlite or staging Supabase database before production activation.

## Local verification and activation gate

Apply the migration once to a **disposable** Supabase database with the standard Auth and Storage schemas/roles available. `phase10_checks.sql` creates synthetic fixtures and rolls them back. For an already configured local PostgreSQL connection:

```sh
psql -v ON_ERROR_STOP=1 -f database/supabase/phase10_sync.sql
psql -v ON_ERROR_STOP=1 -f database/supabase/phase10_checks.sql
```

The SQL regression script passed in an in-process PostgreSQL/PGlite fixture with stub Auth/Storage schemas and deliberately broad pre-existing object policies. The fixture checks SQL authorization, record grants, revision pagination, CAS, no resurrection, mutation replay, ledger immutability and receipt metadata policies. This does not verify hosted API grants, real JWT validation, upload/file-size/content enforcement, API serialization, multi-session commit ordering or cross-device behavior. See [Supabase function security](https://supabase.com/docs/guides/database/functions#function-privileges), [RLS](https://supabase.com/docs/guides/database/postgres/row-level-security), and [Storage access control](https://supabase.com/docs/guides/storage/security/access-control).

Before activation, validate cross-record ownership and foreign-key relationships, project changes in dependency order without replaying Kardex effects, test concurrent sessions/out-of-order commits, and exercise two isolated devices against real Auth and Storage. A reader granted an existing record behind their cursor must reset and resnapshot; membership or assignment revocation must also invalidate previously cached rows when detected, since an old grant cannot be revoked on a device that remains offline. A trusted enrollment/ACL change workflow and its tests are required before assigning production readers. Do not expose `agrohoy_sync_private` through the API or ship service credentials to the app.
