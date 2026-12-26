# AgroHoy Patch v1.0.6 — Tap-to-Edit UX, Saldo Inicial y Reparto Manual de Notas/Lotes

Tracking file for Patch `v1.0.6+7` (Drift schema remains strictly `v11`; zero new dependencies; offline `--no-pub`; no `git commit`).

## Constraints
- `AppDatabase.currentSchemaVersion = 11` (unchanged; zero `build_runner` required).
- Zero new packages in `pubspec.yaml`.
- `ScaledDecimal` / `int` / `BigInt` only (zero `double` in monetary or quantity logic).
- `movimientos_kardex` strictly append-only (zero `DELETE`).
- Touch targets `>= 48 dp` and zero overflow at `360x800`.
- Dedicated `StatefulWidget` / `ConsumerStatefulWidget` sheets disposing all `TextEditingController`s in `State.dispose()`.
- `:app:verifyReleaseSigning` intact.
- 100% offline (`--no-pub`), sequential Flutter/Gradle commands, no `git commit`.

## Bloque 1 — Tap-to-Edit Consistente + Selector Unificado en Saldo Inicial
- [x] `CatalogoPage._ProductoCard`: wrapped `Card` body in `InkWell(onTap: onEditProducto)` (`clipBehavior: Clip.antiAlias`), preserving buttons and alias chips.
- [x] `SupplierManagementSheet`: added `onTap` on supplier `ListTile` (`clipBehavior: Clip.antiAlias` on `Card`), fixed `1.5 px` header overflow at `360 dp`.
- [x] `PurchaseDetailSheet`: wrapped header summary `Card` and `_DetailItemCard` in `InkWell` when editable/mutable (`clipBehavior: Clip.antiAlias`).
- [x] `FormSheetScaffold`: changed cancel/close `pop(false)` to `pop()` so typed modal sheets (`<String>`, `<Producto>`) never crash on cancel.
- [x] `BodegaPage`: removed empty-catalog block before opening Saldo Inicial.
- [x] `InitialBalanceFormSheet`: replaced search + dropdown with `showProductPickerSheet`, kept `catalogItems`/`producers` optional for backwards compatibility, added `ScaledDecimal.tryParseLocale`.
- [x] Bloque 1 verification: `flutter analyze --no-pub` (`No issues found! (ran in 108.2s)`) and `flutter test --no-pub --reporter expanded` (`00:22 +269: All tests passed!`).

## Bloque 2 — FIFO Predeterminado + Selección Manual de Notas/Lotes
- [x] `stock_allocation_plan.dart`: added `ManualLotAllocation` and pure `planManualStockAllocation(...)`.
- [x] `stock_allocation_service.dart`: added optional `manualAllocations` in `recordItem(...)`.
- [x] `application_draft.dart`, `application_models.dart`, `aplicaciones_repository.dart`: added `manualAllocations`, provenance fields on `ApplicationLotOption`, `listSelectableLots(...)`, and propagated across `preview`, `createApplication`, `addItem`.
- [x] `seed_treatment_models.dart`, `seed_treatment_repository.dart`: propagated `manualAllocations` and exposed `listSelectableLots(...)`.
- [x] Created `lot_allocation_picker_sheet.dart` (`>= 48 dp`, `Usar máx`, live assigned status + exact `ScaledDecimal` cost, `Usar automático (FIFO)`, `Confirmar reparto`, and reusable `LotAllocationOriginSection`).
- [x] Wired manual lot controls into `ApplicationFormSheet` / `_ApplicationLineEditorCard` and `SeedTreatmentFormSheet` / `_SeedLineEditorCard` (clearing manual allocations on product/plot change or `allowCommonPrepaid == false`).
- [x] Bloque 2 verification: `flutter analyze --no-pub` (`No issues found! (ran in 3.6s)`) and `flutter test --no-pub --reporter expanded` (`00:24 +269: All tests passed!`).

## Bloque 3 — Pruebas, Documentación y Empaquetado QA `v1.0.6+7`
- [x] Bump `pubspec.yaml` to `1.0.6+7`.
- [x] Update `doc/DOMAIN_RULES.md`, `README.md`, and `doc/GUIA_PRUEBA_APP.md`.
- [x] Create `test/patch_v1_0_6_ux_and_manual_lots_test.dart` (5 suites passing).
- [x] Sequential closing gates:
  - `flutter analyze --no-pub` -> exit `0` (`No issues found! (ran in 3.4s)`)
  - `flutter test --no-pub --reporter expanded` -> exit `0` (`00:33 +274: All tests passed!`)
  - `node --test server/ocr_proxy.test.mjs` -> exit `0` (`tests 6, pass 6, fail 0`)
  - `flutter build apk --debug --split-per-abi --no-pub` -> exit `0` (`38.9s`)
  - `flutter build apk --debug --no-pub` -> exit `0` (`6.9s`)
  - Copied to `build/qa/AgroHoy-qa-v1.0.6-arm64.apk` and `build/qa/AgroHoy-qa-v1.0.6-universal.apk`
  - `apksigner verify --print-certs` + byte sizes + SHA-256 updated in `doc/GUIA_PRUEBA_APP.md`
  - `scripts/test-android-signing.ps1` -> exit `0` (`8/8 PASS`)

## Evidence Log
- `build/qa/AgroHoy-qa-v1.0.6-arm64.apk`: `107455759` bytes, SHA-256 `984e0ff85453e5520a1c28fb02762267ba0be34b26da791825e1fd2036237428`, V2 Signer `C=US, O=Android, CN=Android Debug` (cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `build/qa/AgroHoy-qa-v1.0.6-universal.apk`: `184323486` bytes, SHA-256 `cb51a28f8ec57b4f6d40dd4725fec6168e83d1bf90d698df1fc8191bba5a0b84`, V2 Signer `C=US, O=Android, CN=Android Debug` (cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `scripts/test-android-signing.ps1`:
  - `debug/profile ignore unselected file: PASS`
  - `release APK requires explicit source: PASS`
  - `invalid source blocks direct APK packaging: PASS`
  - `malformed selected file blocks bundle signing: PASS`
  - `partial env does not fall back to complete file: PASS`
  - `complete env opens explicit release task gate: PASS`
  - `complete file opens explicit release task gate: PASS`
  - `explicit debug alias is rejected: PASS`
