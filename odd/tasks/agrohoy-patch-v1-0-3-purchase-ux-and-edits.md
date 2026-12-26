# AgroHoy — Patch v1.0.3 (Purchase UX, Safe Item Editing & Traceable Voiding)

Objective: move `+ Agregar línea` to the bottom of `PurchaseFormSheet`, support safe editing of unconsumed received purchase items (append-only Kardex `DEVOLUCION` reversal + new lot/`COMPRA`), add traceable purchase note voiding (`notas_compra.{motivo_anulacion, anulado_at}`, Drift `v10 → v11`, partial unique index `idx_notas_compra_proveedor_nro`), exclude voided notes consistently, update docs & regression tests, and package offline QA APKs `v1.0.3+4` with no `git commit`, no remote deployment, no secrets/keystores, zero `double` in monetary/quantity logic, touch targets `≥ 48 dp`, `360×800` responsive layout, and `:app:verifyReleaseSigning` intact.

## Specs

- S1 — `PurchaseFormSheet` UX: remove top `Agregar línea` button (show `Ítems de la nota (N)`), add full-width `OutlinedButton.icon` (`minimumSize: Size.fromHeight(48)`) below last line card (before `Resumen previo`), and auto-scroll smoothly to the new line via `GlobalKey` + `Scrollable.ensureVisible`.
- S2 — Drift `v10 → v11`: add `motivo_anulacion`, `anulado_at`, and paired `CHECK` to `notas_compra`; replace table-level `UNIQUE (proveedor_id, nro_nota)` with partial unique index `idx_notas_compra_proveedor_nro WHERE anulado_at IS NULL`; update `v_auditoria_notas_compra` (`WHERE nc.anulado_at IS NULL`); mirror in `database/schema.sql`; validate in `LocalBackupService.validateBackupZip`.
- S3 — Safe item edits & traceable note voiding in `ComprasRepository`: `_findConsumedLotUsage` blocking edits/voids with stage+producer message in Spanish; `updatePurchaseItem` (reversing unconsumed lot via `DEVOLUCION` Kardex + creating new lot/`COMPRA`, optional `exchangeRate`); `addPurchaseItem` on open non-voided posted notes; `voidPurchaseNote` (zeroing lots via `DEVOLUCION`, optional joint cash void, marking items `DEVUELTO`, setting `motivo_anulacion`/`anulado_at`); exclude voided notes across `ComprasRepository`, `CashBridgeRepository`, `CampaignCloseService`, `ThirdPartyPaymentsRepository`, `ExportDataRepository`, and `v_auditoria_notas_compra`.
- S4 — UI updates in `ComprasPage` (struck-through voided notes with badge + reason) and `PurchaseDetailSheet` (edit/remove unconsumed items, `En uso en aplicaciones` badge, `Agregar ítem`, `Anular nota` dialog with `StatefulWidget` controller management, voided read-only state).
- S5 — Version (`1.0.3+4`), docs (`DOMAIN_RULES.md`, `README.md`, `GUIA_PRUEBA_APP.md`), schema-version test updates (`v11` / future `12`), and `test/patch_v1_0_3_purchase_edits_test.dart`.
- S6 — Sequential gates (`build_runner`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`), offline QA APKs (`AgroHoy-qa-v1.0.3-arm64.apk`, `AgroHoy-qa-v1.0.3-universal.apk`) verified with `apksigner` + SHA-256, and `scripts/test-android-signing.ps1` (`8/8`).

## Tasks

- [x] B1-T1 S1 — Move `Agregar línea` to bottom of `PurchaseFormSheet` with smooth auto-scroll.
- [x] B1-T2 S2 — Drift `v10 → v11` (`schema.drift`, `schema.sql`, `app_database.dart`, `local_backup_service.dart`).
- [x] B2-T3 S3 — Safe item editing, `voidPurchaseNote`, and voided-note exclusions across repositories.
- [x] B2-T4 S4 — `ComprasPage` and `PurchaseDetailSheet` (`_EditPurchaseItemSheet`, `_VoidPurchaseNoteDialog`).
- [x] B3-T5 S5 — Bump `pubspec.yaml` (`1.0.3+4`), update docs, update schema tests to `v11`, and create `test/patch_v1_0_3_purchase_edits_test.dart`.
- [x] B3-T6 S6 — Sequential closing gates, build & verify QA APKs `v1.0.3`, record hashes in `doc/GUIA_PRUEBA_APP.md`, and run `scripts/test-android-signing.ps1`.

## Log

L1 — Started Patch v1.0.3 locally (100% offline, no `git commit`).
L2 — Patch `v1.0.3+4` (Drift `v11`) completed locally (100% offline `--no-pub`, no `git commit`, zero `double` in monetary/quantity logic, Kardex append-only, `:app:verifyReleaseSigning` intact):
- Fixed unused import warning in `test/patch_v1_0_3_purchase_edits_test.dart`, mounted `PurchaseDetailSheet` via `showPurchaseDetailSheet` in the UI void test so `Navigator.pop()` displays the SnackBar on the parent `Scaffold`, compared `addBtnTop > line1Top` on the same scroll offset, and added `scrollUntilVisible` for `P.U.: Bs 75.00` in `test/patch_v1_0_2_mixed_currency_test.dart`.
- Sequential closing gates:
  1. `dart run build_runner build` → exit `0` (`Built with build_runner/aot in 6s; wrote 2 outputs.`)
  2. `flutter analyze --no-pub` → exit `0` (`No issues found! (ran in 4.1s)`)
  3. `flutter test --no-pub --reporter expanded` → exit `0` (`00:34 +262: All tests passed!`)
  4. `node --test server/ocr_proxy.test.mjs` → exit `0` (`tests 6, pass 6, fail 0, duration_ms 202.6578`)
- Offline QA APKs built and verified with `apksigner verify --print-certs` (Android Debug V2, cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build\qa\AgroHoy-qa-v1.0.3-arm64.apk` · `107385359` bytes · SHA-256: `b737f5ce49dfd5817152508812b58226658f0ec215e8ccfe70f20f90db678311`
  - `build\qa\AgroHoy-qa-v1.0.3-universal.apk` · `184253090` bytes · SHA-256: `c03b5379cc57a0db9de5f73bdde9fe5cec290ccfaf86d8703a657b6d31ef7f0e`
- `scripts/test-android-signing.ps1` (`-NoProfile -NonInteractive`) → exit `0` (**8/8 PASS**).
