# AgroHoy — Phase 10
Goal: authenticated, revision-based offline-first sync and private receipt attachments.
Route: Codex only; local implementation/fixtures, no Supabase deployment or real data transfer, no commits.
Verification: focused Flutter tests, full Flutter suite/analyzer, backend SQL/policy verification where local prerequisites are available.

## Specs

- S1 — Roadmap: “Reemplazar OfflineRemoteSyncGateway por un cliente autenticado contra PostgreSQL/Supabase con control de acceso por organización/campaña (admin, operador, productor_lectura).”
- S2 — Roadmap: “Subir fotos a Object Storage y mapear local_path ↔ remote_key en el payload sincronizado para que el dispositivo B descargue y cachee las imágenes locales automáticamente.”
- S3 — Roadmap: “Reemplazar la comparación por reloj local (DateTime.now()) por timestamps asignados por el servidor o reloj híbrido (HLC) para evitar que un teléfono con hora desfasada pise cambios válidos.”
- S4 — Roadmap: “Mantener el Kardex (movimientos_kardex) como fuente de verdad append-only para reconciliar lotes_stock.”
- S5 — Roadmap: “Indicador claro en cabecera: Sin conexión · N cambios pendientes · Sincronizado, con pantalla de diagnóstico para resolver conflictos puntuales si aparecen.”
- S6 — User approved starting Phase 10 locally while Phase 9 production acceptance remains pending; no live Supabase session, project, deployment or data transfer authorized.

## Tasks

- [x] T1 S1/S3/S4 — Codex parallel, verified in local PostgreSQL/PGlite: private revision relay, scoped ACLs, incremental feed and idempotent append-only semantics. Risk items 2/4. No hosted verification.
- [x] T2 S1/S2/S3 — Codex parallel, verified with 12 mocked-HTTP tests: authenticated REST adapter, scoped revision protocol and bounded private object upload/download. Not wired to the production provider. Risk item 2.
- [x] T3 S4 — Inline while T1/T2 ran: block incoming and outgoing Kardex deletes in the existing engine, preserve the diagnostic and leave inventory reconciliation unchanged. Two regressions went RED → GREEN. Risk item 3.
- [x] T4 S1/S2/S3/S5 — Closed locally in Phase 14 (`odd/tasks/agrohoy-phase-14-cloud-sync-closure.md`): persisted scoped local tables (`sync_scope_bindings`, `sync_record_revisions`, `sync_conflict_log`, `sync_photo_cache`), `ScopedCloudSyncService` decoupled from legacy `SyncEngine`, in-memory session runtime (`cloud_sync_runtime.dart`), and `SyncDiagnosticsPage` (`/inicio/sincronizacion`).
- [x] T5 S1–S6 — Local multi-device and RBAC verification completed in Phase 14 against `InMemoryCloudSyncRelay` (two independent in-memory Drift DBs, photos verified via SHA-256, lost-ACK idempotency, concurrent `lotes_stock` convergence + `oversoldLot`, scope isolation, and `productor_lectura` RBAC). **Hosted Supabase deployment, live Auth/Storage verification, and real SQL execution of updated `phase10_sync.sql`/`phase10_checks.sql` remain separately gated on authorization and PostgreSQL/PGlite availability.**

## Log

L1 — “MUY SI TERMINO LA fase 9 empieza y termina la fase 10”

L2 — “empieza la fase numero 10m”

L3 — CodeGraph and a read-only Codex map confirmed unsafe legacy timestamp ordering, ledger delete gaps, and raw local photo paths in legacy sync. Local implementation does not reuse the old raw rows as direct PostgREST values. The new protocol uses per-organization/campaign serialized revisions, UUID idempotency, and session-scoped permissions; it stays disconnected from the old engine until local isolation is proven. Production checks still require authorization. Engram mirror pending.

L4 — PostgreSQL/PGlite applied the private SQL relay and passed `phase10_checks.sql` with stubbed Auth and Storage and broad competing Storage policies. The 20 focused Flutter tests passed with the new transport and existing engine. No database was deployed, no credentials or user data were used, and no commits were made. Native review was off; native assessment did not have an assessable tracked Git base.

L5 — Activation boundary: do not feed the global legacy database into the authenticated transport. Bind data, outbox, cursors and cached receipts to an approved account/organization/campaign; validate cross-record ownership and project Drift changes in dependency order. Use both the server revision and a separate local edit generation. Never include a device path on the cloud wire. Re-snapshot when grants expand and invalidate affected local data once revocation is known. Do not infer ownership of existing offline records from login alone.

L6 — `flutter analyze --no-pub`: exit 0, no issues. `flutter test --no-pub --reporter expanded`: exit 0, 164 tests passed. Independent Codex verification reproduced stale CAS, pagination, unchanged feed on foreign-campaign rejection, no resurrection and empty cursor behavior locally. No release or deployment verification; T4 and T5 remain open. Real Phase 9 acceptance is unchanged.

L7 — Phase 14 closed T4 and T5 locally with strict isolation between legacy `SyncEngine` and `ScopedCloudSyncService` (`flutter analyze --no-pub`: 0 issues; `flutter test --no-pub --reporter expanded`: +240 passed; `node --test server/ocr_proxy.test.mjs`: 6/6 passed). Real hosted Supabase deployment, live Auth/Storage checks, and PostgreSQL/PGlite execution of the updated v6–v8 `phase10_sync.sql`/`phase10_checks.sql` remain pending explicit authorization/runner.
