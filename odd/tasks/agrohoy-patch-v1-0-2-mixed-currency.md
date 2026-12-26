# AgroHoy — Patch v1.0.2 (Mixed-Currency Purchase Invoices)

Objective: support mixed `BOB`/`USD` lines within the same purchase invoice via Drift `v9 → v10` (`nota_compra_items.moneda`), pure `ScaledDecimal`/`int`/`BigInt` arithmetic (zero `double`), live conversion UX at `360×800` (`≥ 48 dp` controls), mixed OCR prefill, regression tests, documentation parity, and offline QA APK packaging (`1.0.2+3`), with no `git commit`, no remote deployment, no secrets/keystores, and `:app:verifyReleaseSigning` intact.

## Specs

- S1 — Drift `v9 → v10`: add `nota_compra_items.moneda TEXT NOT NULL DEFAULT 'BOB' CHECK (moneda IN ('BOB', 'USD'))`, mirror in `database/schema.sql`, migrate safely from `v1..v9` without breaking views + backfill from `notas_compra.moneda`, and validate in `LocalBackupService.validateBackupZip`.
- S2 — Domain & repositories: optional `PurchaseLineDraft.currency` (inherits `draft.currency` when `null`, included in `==`/`hashCode`), per-line conversion in `PurchaseDraft.calculatePreview`, persist `nota_compra_items.moneda` across `ComprasRepository`, keep `tipo_cambio` when header OR any line is `USD`, filter `latestPurchaseUnitPrice` by `items.moneda`, and expose line currency/exchange rate in `ExportDataRepository`.
- S3 — Purchase form UI (`purchase_form_sheet.dart`, `purchase_line_editor_card.dart`): `'Moneda predeterminada *'`, per-line `Bs` / `$us` segmented selector (`≥ 48 dp`), conditional `'Tipo de cambio *'` whenever header OR any line is `USD`, live `Equivale a Bs ...` helper on USD lines, and mixed OCR prefill preserving per-line currencies & prices.
- S4 — Purchase detail UI (`purchase_detail_sheet.dart`): header shows `'Moneda: Mixta BOB/USD (TC ...)'`, `'Moneda: USD (TC ...)'`, or `'Moneda: BOB (Bs)'`, and each item card uses `item.moneda`.
- S5 — Version (`1.0.2+3`), docs (`DOMAIN_RULES.md`, `README.md`, `GUIA_PRUEBA_APP.md`), schema test updates (`v10` / future `11`), and `test/patch_v1_0_2_mixed_currency_test.dart`.
- S6 — Sequential gates (`build_runner`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`), offline QA APKs (`AgroHoy-qa-v1.0.2-arm64.apk`, `AgroHoy-qa-v1.0.2-universal.apk`) verified with `apksigner` + SHA-256, and `scripts/test-android-signing.ps1` (`8/8`).

## Tasks

- [x] B1-T1 S1 — Schema `v10` (`schema.drift`, `schema.sql`, `app_database.dart`, `local_backup_service.dart`).
- [x] B1-T2 S2 — Per-line currency in `purchase_draft.dart`, `purchase_repository_internal_models.dart`, `compras_repository.dart`, `export_data_repository.dart`.
- [x] B2-T3 S3 — Mixed currency controls, conditional exchange rate, live Bs conversion, and OCR prefill in `purchase_form_sheet.dart` / `purchase_line_editor_card.dart`.
- [x] B2-T4 S4 — Mixed currency header & per-item currency display in `purchase_detail_sheet.dart`.
- [x] B3-T5 S5 — Bump `pubspec.yaml` (`1.0.2+3`), update docs, update schema tests to `v10`, and create `test/patch_v1_0_2_mixed_currency_test.dart`.
- [x] B3-T6 S6 — Sequential closing gates, build & verify QA APKs `v1.0.2`, record hashes in `doc/GUIA_PRUEBA_APP.md`, and run `scripts/test-android-signing.ps1`.

## Log

L1 — Started Patch v1.0.2 locally (100% offline, no `git commit`).
L2 — Patch `v1.0.2+3` (Drift `v10`) completed locally (100% offline `--no-pub`, no `git commit`, zero `double` in monetary/quantity logic, `:app:verifyReleaseSigning` intact):
- Fixed 3 `360 dp` horizontal overflows caught by the new widget test: stacked `'Moneda predeterminada *'` above `'Tipo de cambio *'` (`isExpanded: true`, ellipsis), converted per-line currency `Row` to `Wrap` (`Moneda:` + `SegmentedButton` `Bs`/`$us`, `≥ 48 dp`), and converted `_PreviewAuditCard` header `Row` to `Wrap`.
- Updated raw SQL fixture in `test/phase12_recent_inputs_test.dart` to supply `moneda = 'USD'` for `'i3'` and `'BOB'` for other rows.
- Sequential closing gates:
  1. `dart run build_runner build` → exit `0` (`Built with build_runner/aot in 8s; wrote 53 outputs.`)
  2. `flutter analyze --no-pub` → exit `0` (`No issues found! (ran in 4.0s)`)
  3. `flutter test --no-pub --reporter expanded` → exit `0` (`00:34 +256: All tests passed!`)
  4. `node --test server/ocr_proxy.test.mjs` → exit `0` (`tests 6, pass 6, fail 0, duration_ms 205.5209`)
- Offline QA APKs built and verified with `apksigner verify --print-certs` (Android Debug V2, cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build\qa\AgroHoy-qa-v1.0.2-arm64.apk` · `107342479` bytes · SHA-256: `1a5c25635963766644b3442b5b4a30ff7ea33103334aee1b7455c7c7f6e27db1`
  - `build\qa\AgroHoy-qa-v1.0.2-universal.apk` · `184210210` bytes · SHA-256: `b725d116ede41a2c3401974ce5221a36e308c8b469152f8e091e27ffe4c1c960`
- `scripts/test-android-signing.ps1` (`-NoProfile -NonInteractive`) → exit `0` (**8/8 PASS**).
