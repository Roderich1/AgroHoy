# AgroHoy — Phase 5

Goal: implement harvest grain sales (`liquidaciones_venta`, `entrega_grano_items`), weighbridge discrepancy & digit-transposition auditing, and dynamic N-producer profitability reporting with automatic yield anomaly alerts.
Route: local workspace, no `git commit`; schema v4 (`ventas.drift` + `database/schema.sql`), exact fixed-point integer/BigInt arithmetic (`ScaledDecimal`), 360px-responsive UI, and local verification.
Checks: `dart run build_runner build --delete-conflicting-outputs`, `flutter analyze`, `flutter test --reporter expanded`.

## Specs

- S1 ([roadmap](../../doc/ROADMAP.md), Phase 5 item 1): Tables `liquidaciones_venta` and `entrega_grano_items` in schema v4 (`ventas.drift` + PostgreSQL `database/schema.sql`) with migrations from v1/v2/v3 -> v4, supporting standalone negative weight adjustments (e.g. `-450 kg`), optional weighbridge `peso_liquido_auditado_kg`, and automatic detection of printed/calculated total discrepancies and adjacent digit transpositions (`43502` vs `43052 kg`).
- S2 (Phase 5 item 2): `VentasPage` (`/inicio/ventas` launched from `CuadreHomePage`), `SaleLiquidationFormSheet` (trips + negative adjustments + ticket photos via `SalePhotoStore` + live audit banner), `SaleLiquidationDetailSheet` (payment status updates, edit/delete, per-trip audit breakdown), and executive per-producer profitability cards (`Hectáreas · TN líquidas · Rendimiento (TN/ha) · Ingreso Bruto · Agroquímicos (Bruto/Neto) · Inoculantes · Margen Bruto tras insumos`) with automatic `±20%` yield anomaly alerts.
- S3 (Phase 5 item 3): Unit, migration, repository, and 360px widget tests reproducing Prolega (5 trips) and Gravetal (8 trips + `-450 kg` adjustment + `43.502` vs `43.052 kg` digit transposition) across multiple producers, plus closed-campaign write guards on `VentasRepository`.

## Tasks

- [x] T1 S1 — Created `lib/core/database/ventas.drift`, mirrored PostgreSQL DDL in `database/schema.sql`, bumped `AppDatabase.schemaVersion` to `4` with `_migrateV3ToV4`, and verified v1/v3 -> v4 upgrades in `test/ventas_schema_migration_test.dart`.
- [x] T2 S1/S2 — Implemented `sale_audit.dart` (`computeGrainTotalCents`, `isDigitTransposition`, `GrainDeliveryAudit`, `SaleLiquidationAudit`), `sale_models.dart`, `producer_profitability.dart` (`CampaignProfitabilityReport`, `computeYieldTonnesPerHaScale4`, `±20%` `YieldAnomalyAlert`), `SalePhotoStore`, and `VentasRepository` with closed-campaign guards.
- [x] T3 S2 — Built `VentasPage`, `SaleLiquidationFormSheet`, `SaleLiquidationDetailSheet`, `ventas_providers.dart`, wired `/inicio/ventas` in `app_router.dart` and `CuadreHomePage`, and wrapped `StatusBadge` text in `Flexible` to eliminate 360px narrow-screen overflow.
- [x] T4 S3 — Added `test/ventas_schema_migration_test.dart`, `test/ventas_repository_test.dart` (Prolega 5 trips + Gravetal 8 trips + `-450 kg` + digit transposition + multi-producer profitability & yield alerts), and `test/ventas_widget_test.dart` (360px). Full suite (`dart run build_runner build`, `flutter analyze`, `flutter test --reporter expanded`) passed with 98 passing tests and exit code 0. No commit.

## Log

- L1 — Phase 5 completed in local workspace without `git commit`. All weights (scale 4 kg = scale 7 tonnes), prices per tonne (scale 4 Bs/TN), hectares (scale 2 ha), yields (scale 4 TN/ha), and monetary totals (scale 2 cents) use exact `int`/`BigInt` arithmetic via `ScaledDecimal`. Verified `dart run build_runner build --delete-conflicting-outputs` (exit 0), `flutter analyze` (`No issues found!`, exit 0), and `flutter test --reporter expanded` (`+98: All tests passed!`, exit 0).
