# AgroHoy — Patch v1.0.1
Objective: ship field operational fixes (Points 1–4 + Drift `v8 → v9`), technical bug fixes (Points 5–7), repo hygiene, and full regression coverage — locally, with no `git commit`, no remote deployment, no secrets/keystores stored, zero `double` in monetary/quantity logic, touch targets `≥ 48 dp`, and responsive `360×800` UI.

## Specs

- S1 — Migración Drift `v8 → v9` (`caja_movimientos` y `compensaciones_socios`: `motivo_anulacion`, `anulado_at`, `CHECK` pareado e índices únicos parciales excluyendo anulados), espejo en `database/schema.sql` y validación `v8`/`v9` en `LocalBackupService`.
- S2 — Punto 1: anulación trazable en Caja Común (`voidMovement`, `voidCompensation`, exclusión de cálculos/unicidad/reportes, UI `Anular` con motivo y visualización tachada).
- S3 — Punto 2: cobro de semilla fiada (`OperatingCostsRepository.markSeedReceivableCollected` con opción atómica de caja + UI `Marcar cobrado` con `FieldDateChips` en `OperatingCostsPage`).
- S4 — Punto 3: coherencia de asientos en Caja Común al marcar `PAGADA` (`VentasRepository.updatePaymentStatus(..., registerInCashLedger:)`) y bloqueo/anulación conjunta en `deleteLiquidation` y `deletePurchase` + hojas de detalle.
- S5 — Punto 4: tarjeta `Por cobrar` en `Hoy` sumando `TERCERO_POR_COBRAR` + semilla `FIADO` + préstamos de caja (`PRESTAMO_TERCERO − RECUPERACION_PRESTAMO` ≥ 0 con `BigInt`) y diálogo de desglose.
- S6 — Punto 5: filtrado estricto por UUID (`partnerId`, `fromProducerId`, `toProducerId`) y exclusión de anulados en `ProducerNotebookRepository`.
- S7 — Punto 6: guard de FK externa en `ScopedCloudSyncService._applyPulledUpsert` para `caja_movimientos.campana_origen_id` y `conteos_fisicos.traspasado_campana_id`.
- S8 — Punto 7: limpieza de las 7 tablas `sync_*` y reset de `sync_apply_guard = 0` en `LocalBackupService.restoreFromBackupZip`; higiene (`.gitignore`, `pubspec.yaml` `1.0.1+2`, headers en `phase11_*.sql`, `doc/DOMAIN_RULES.md`) y pruebas de regresión.

## Tasks

- [x] B1-T1 S1 — Migración Drift `v8 → v9`, `schema.sql` y validación en `LocalBackupService`.
- [x] B1-T2 S2 — Anulación trazable en `CashLedgerRepository`, `cash_ledger.dart`, `cash_ledger_page.dart` y `integral_report_builder.dart`.
- [x] B1-T3 S3 — `markSeedReceivableCollected` y botón `Marcar cobrado` en `OperatingCostsPage`.
- [x] B1-T4 S4 — Coherencia de caja al cobrar/borrar en `VentasRepository`, `ComprasRepository` y hojas de detalle.
- [x] B1-T5 S5 — `Por cobrar` completo con préstamos de caja y desglose en `CuadreHomePage`.
- [x] B2-T6 S6/S7/S8 — Puntos 5, 6 y 7 (`producer_notebook_repository.dart`, `scoped_cloud_sync_service.dart`, `local_backup_service.dart`).
- [x] B3-T7 S8 — Higiene (`.gitignore`, `pubspec.yaml`, `phase11_*.sql`, `doc/DOMAIN_RULES.md`) y actualización de tests de versión v9.
- [x] B3-T8 S1–S8 — Crear `test/patch_v1_0_1_regression_test.dart`.
- [x] T9 S1–S8 — Gates finales secuenciales (`build_runner`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`).

## Log

L1 — Inicio de Patch v1.0.1 en local, sin `git commit`.
L2 — Cierre de Patch v1.0.1 en local (sin `git commit`). Correcciones finales aplicadas tras verificación:
- `lib/core/database/app_database.dart`: `_migrateToV7` ahora incluye `motivoAnulacion` y `anuladoAt` al alterar `caja_movimientos` desde `v6`, y `_migrateToV9` altera `caja_movimientos` solo cuando `from >= 7` (evitando doble reconstrucción y corrigiendo el error `no such column: "motivo_anulacion"` en migraciones `v6 → v9`).
- `lib/features/costos_operativos/presentation/operating_costs_page.dart`: corregido uso de `FieldDateChips` con `TextEditingController` y extraído `_CollectSeedDialog` (`StatefulWidget`) para evitar `dispose()` prematuro durante la animación de salida del diálogo.
- `lib/features/caja_comun/presentation/cash_ledger_page.dart`: extraído `_VoidCashReasonDialog` (`StatefulWidget`) para evitar el error `A TextEditingController was used after being disposed.` al cerrar el diálogo de anulación.
- `test/patch_v1_0_1_regression_test.dart` y `test/ventas_widget_test.dart`: ajustado scroll vertical en `TabBarView`/`BottomSheet` y normalización de separadores de ruta en Windows.
- Gates finales secuenciales:
  1. `dart run build_runner build` → exit `0` (`Built with build_runner/aot in 9s; wrote 356 outputs.`)
  2. `flutter analyze --no-pub` → exit `0` (`No issues found! (ran in 4.0s)`)
  3. `flutter test --no-pub --reporter expanded` → exit `0` (`00:29 +251: All tests passed!`)
  4. `node --test server/ocr_proxy.test.mjs` → exit `0` (`tests 6, pass 6, fail 0, duration_ms 141.1636`)
