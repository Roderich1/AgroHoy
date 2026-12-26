# AgroHoy — Phase 11
Objective: complete the integral campaign settlement and common cash ledger locally.
Delivery: Codex, working tree only; no commits or cloud changes. Tests: `flutter test --no-pub` and `flutter analyze --no-pub`.

## Specs

- S1 — “Registro y prorrateo de: semilla en bolsas (y ventas de semilla a terceros), abono base, fletes de insumos y de grano (Bs/TN), cosecha por hectárea menos diésel, trabajos de tractor/maquinaria y turriles de diésel.”
- S2 — “Integración directa en CampaignProfitabilityReport para mostrar Margen Neto Real (no solo tras agroquímicos).”
- S3 — “Registro de ingresos (pagos de industria, devoluciones, intereses bancarios con RC-IVA 13%) y egresos clasificados por campaña y categoría, separando explícitamente gastos agrícolas de gastos personales/familiares y préstamos a terceros.” “Saldo corrido verificable contra el saldo real de cuenta/caja.”
- S4 — “Registro de anticipos en efectivo por socio, fondos de campañas anteriores (ej. saldo arrastrado de Invierno anterior) y compensaciones cruzadas entre socios (deudas internas o grano compartido).”
- S5 — “Exportación Excel/PDF de la Liquidación Integral por Socio y el Cierre de Caja Común.”

## Tasks

- [x] T1 S1 (partial) — Inline: pure exact allocation of an operating cost already expressed in cents, using explicit weights for N producers. No writes to Drift or changes to existing margins. Focused tests: 6 passed.
- [x] T2 S1/S2 — Codex parallel: persist operating charges and allocations offline with campaign/producer validation, then consume them in `CampaignProfitabilityReport` and provide an entry flow. Risk 1/4: persistent financial records and atomic writes.
- [x] T3 S3 — Codex parallel with T2 and T5: dated common-cash movements, classification and verifiable balances. Do not derive cash receipts from amounts due; record the actual documented withholding, with an optional 13% calculation only when confirmed. Risk 1/4.
- [x] T4 S4 — Same cash/partner worker as T3: advances, linked carry-forward and bilateral settlements without treating them as operating profit or recording cash twice. Risk 1/4.
- [x] T5 S5 — Codex parallel: standalone Excel/PDF exporters for immutable observed settlement and cash report snapshots; parent wires the same live report totals into exports.
- [x] T6 S1–S5 — Inline: additive Drift v6 migration and PostgreSQL schema mirror, backup/restore verification, app navigation and Phase 12 cash action, build runner, analysis, full suite and independent verification. Phase 10 cloud integration remains out of scope. Risk 1/4.

## Log

L1 — “muy bien inicia la fase 11”

L2 — Phase 10 local transport remains disconnected. No online dependency is needed for this milestone. T1 takes explicit integer weights because a freight charge can be driven by tonnes while a field operation can be driven by hectares; it must not silently treat either as the default. Operating costs, cash movements and partner balances are separate facts. Engram mirror pending.

L3 — The proration gives remaining cents to the largest fractional shares, breaking ties by stable producer ID. It uses `BigInt` intermediates with the existing monetary limit, rejects negative or missing bases, and never assigns a cent to zero weight. The focused suite initially failed on the missing implementation, then passed all six tests. Allocation is pure, not a posting or an entry flow. No existing schemas or report contracts changed.

L4 — `flutter analyze --no-pub` reported no issues; `flutter test --no-pub --reporter expanded` passed 170 tests. Formatting check passed. No commit or remote operation. T2 is next: persist and validate cost and split snapshots in Drift before feeding the report.

L5 — “muy bien completa la fase 11”

L6 — Phase 12 is already present; its common-cash shortcut is disabled and will be wired to the real entry form. The existing inventory bridge remains a reconciliation of amounts due rather than a cash journal. Production-cost recognition, cash movements and partner claims remain separate. Interest withholding is entered or explicitly estimated from the bank evidence; the app does not determine tax applicability (Law 843 distinguishes cases). Phase 11 stays offline/local; no remote migration or real financial data will be used.

L7 — Phase 11 completed and verified locally offline (no `git commit`):
- Integrated `operatingCostCents`, `seedSaleRevenueCents`, and `realNetMarginCents` into `CampaignProfitabilityReport`, `VentasRepository` (including historical allocations even after plot deletion), and `VentasPage`.
- Implemented `IntegralReportExportService` (`.xlsx` with `NumFormat.standard_4` and literal text cells; Unicode A4 PDF embedding Roboto Regular/Bold once each with repeating table headers) and `integral_report_builder.dart`, wired into `exportacion_providers.dart` and `ExportBackupPage`.
- Built UI screens, sheets, and Riverpod providers for `costos_operativos` and `caja_comun`; added `/inicio/costos` and `/inicio/caja` routes, `CuadreHomePage` shortcuts, and enabled `"Anotar movimiento de caja"` in `CampaignQuickActions` (updated `test/phase12_field_actions_test.dart`).
- Mirrored the 5 Phase 11 tables and indexes in `database/schema.sql` and registered them in `SyncInfrastructure.syncedTables` (guarded trigger installation to existing tables in `sqlite_master` so legacy v4/v5 test databases open cleanly).
- Fixed pre-existing test-file issues exposed during verification: `test/integral_report_export_test.dart` (unique `/FontFile2` font IDs matching `test/pdf_unicode_export_test.dart` and Windows trailing backslash in `Directory.fromUri`), `test/scan_queue_repository_test.dart` (`_SchemaV4` fixture skipping v6 tables/indexes), `test/schema_v2_test.dart` (`PRAGMA user_version = 7`), and scroll helpers in `test/campaign_close_wizard_widget_test.dart` and `test/export_backup_widget_test.dart`.
- Added `test/phase11_ui_widget_test.dart` (360×800).
- Final verification: `flutter analyze --no-pub` exited 0 (`No issues found! (ran in 3.4s)`); `flutter test --no-pub --reporter expanded` exited 0 (`+198: All tests passed!`).
