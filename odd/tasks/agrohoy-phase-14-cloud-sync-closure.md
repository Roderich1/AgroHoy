# AgroHoy — Phase 14 (Cloud Sync Closure)
Objective: achieve full v6–v8 SQL relay parity, scoped local sync state, `ScopedCloudSyncService` coordinator (revision push/pull, opaque photo keys, Kardex-first reconciliation), faithful in-memory relay, multi-device tests (A ↔ B), and diagnostics UI with in-memory session config — locally, with no `git commit`, no Supabase deployment, no persisted credentials/tokens, and without ever coupling legacy `SyncEngine` to `SupabaseCloudSyncGateway`.

## Specs

- S1 — Paridad SQL Supabase (`database/supabase/phase10_sync.sql`, `phase10_checks.sql`, `README.md`) con las 26 tablas de `SyncInfrastructure.syncedTables` (incluyendo v6–v8: `costos_operativos`, `costos_operativos_repartos`, `caja_movimientos`, `caja_verificaciones`, `compensaciones_socios`, `arrastres_saldos_socios`, `apuntes_campo`; excluyendo `scan_jobs` y `scan_pages`). Rutas locales (`foto_url`, `foto_boleta_url`, `local_path`) bloqueadas; clave opaca uniforme `photo_key` permitida en `notas_compra`, `liquidaciones_venta` y `apuntes_campo`.
- S2 — Infraestructura local auxiliar `STRICT` por alcance en `SyncInfrastructure` (sin alterar `AppDatabase.currentSchemaVersion = 8`): `sync_scope_bindings`, `sync_record_revisions`, `sync_conflict_log`, `sync_photo_cache` (buckets `purchase_photos`, `sale_photos`, `field_note_photos`).
- S3 — Coordinador `ScopedCloudSyncService` aislado por `CloudSyncScope(organizationId, campaignId)`: validación estricta de pertenencia al alcance, push ordenado e idempotente (`pending_mutation_id` + `baseRevision`), subida/descarga de fotos sin filtrar rutas locales, pull atómico por revisión con `sync_apply_guard = 1`, `movimientos_kardex` append-only y reconciliación prioritaria de `lotes_stock`.
- S4 — Relay en memoria fiel a `phase10_sync.sql` y pruebas multi-dispositivo (A ↔ B): flujo completo con fotos verificadas por SHA-256, idempotencia tras ACK perdido, convergencia concurrente (normal y `oversoldLot`), aislamiento de campaña/organización y RBAC `productor_lectura`.
- S5 — Runtime de sesión en memoria (`cloud_sync_runtime.dart`), pantalla `SyncDiagnosticsPage` (`/inicio/sincronizacion`, enlazada desde `SyncStatusBanner` y `CampaignClosingHubPage`), y pruebas widget `360×800` en modo claro y oscuro.

## Tasks

- [x] B1-T1 S1 — Actualizar `phase10_sync.sql`, `phase10_checks.sql`, `database/supabase/README.md`, `SupabaseCloudSyncGateway` y `test/supabase_cloud_sync_gateway_test.dart`.
- [x] B1-T2 S2 — Extender `SyncInfrastructure.install` con `sync_scope_bindings`, `sync_record_revisions`, `sync_conflict_log` y `sync_photo_cache`.
- [x] B2-T3 S3 — Implementar `ScopedCloudSyncService` en `lib/features/sincronizacion/data/scoped_cloud_sync_service.dart`.
- [x] B2-T4 S4 — Implementar `test/helpers/in_memory_cloud_sync_relay.dart` fiel al protocolo SQL.
- [x] B3-T5 S5 — Implementar `cloud_sync_runtime.dart`, `SyncDiagnosticsPage`, ruta `/inicio/sincronizacion`, acceso desde `CampaignClosingHubPage` y actualización de `SyncStatusBanner`.
- [x] B3-T6 S4/S5 — Crear `test/phase14_cloud_sync_multi_device_test.dart` y `test/phase14_sync_diagnostics_widget_test.dart`.
- [x] T7 S1–S5 — Ejecutar gates finales secuenciales (`flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`) y actualizar `odd/tasks/agrohoy-phase-10.md` y este archivo.

## Log

L1 — Inicio de Fase 14 en local, sin `git commit`. `psql` y `@electric-sql/pglite` no están instalados en este entorno Windows; la verificación SQL en esta sesión será estática/documentada y la ejecución real queda pendiente de runner PostgreSQL/PGlite.
L2 — Cierre de Fase 14 en local, sin `git commit`, sin despliegue a Supabase y sin persistir tokens/credenciales:
- **Bloque 1:** Paridad de las 26 tablas (`v6–v8`) en `database/supabase/phase10_sync.sql`, `phase10_checks.sql`, `database/supabase/README.md` y `SupabaseCloudSyncGateway` (`photo_key` uniforme en `notas_compra`, `liquidaciones_venta` y `apuntes_campo`; rutas locales bloqueadas; `scan_jobs` y `scan_pages` excluidas). Tablas locales `STRICT` por alcance agregadas de forma idempotente en `SyncInfrastructure` (`sync_scope_bindings`, `sync_record_revisions`, `sync_conflict_log`, `sync_photo_cache`), manteniendo `AppDatabase.currentSchemaVersion = 8`.
- **Bloque 2:** `ScopedCloudSyncService` + `SyncScopeStore` (`lib/features/sincronizacion/data/scoped_cloud_sync_service.dart`) estrictamente desacoplados del `SyncEngine` legacy; relay en memoria fiel (`test/helpers/in_memory_cloud_sync_relay.dart`).
- **Bloque 3:** `cloud_sync_runtime.dart` (sesión estrictamente en memoria), `SyncDiagnosticsPage` (`/inicio/sincronizacion`), acceso desde `CampaignClosingHubPage` y `SyncStatusBanner` (preservando comportamiento offline legacy). Correcciones reales detectadas por tests: `isExpanded: true` en `DropdownButtonFormField` de rol y `_CloudSyncSessionSheet` con ciclo de vida propio en `sync_diagnostics_page.dart`, y `_db.markTablesUpdated(_db.allTables)` en `SyncScopeStore` para reactividad inmediata de `sync_conflict_log`/`sync_scope_bindings`.
- **Gates finales secuenciales:**
  1. `dart run build_runner build` → no requerido (sin cambios en `.drift` ni en `app_database.dart`).
  2. `flutter analyze --no-pub` → exit 0 (`No issues found! (ran in 5.0s)`)
  3. `flutter test --no-pub --reporter expanded` → exit 0 (`00:36 +240: All tests passed!`)
  4. `node --test server/ocr_proxy.test.mjs` → exit 0 (`tests 6, suites 0, pass 6, fail 0`)
