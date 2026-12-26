# AgroHoy Patch v1.0.5 — Creación Inline de Producto y Alias

Tracking file for Patch `v1.0.5+6` (Drift schema remains strictly `v11`; zero new dependencies; offline `--no-pub`; no `git commit`).

## Constraints
- `AppDatabase.currentSchemaVersion = 11` (unchanged; zero `build_runner` required).
- Zero new packages in `pubspec.yaml`.
- Touch targets `>= 48 dp` and zero overflow at `360x800` (including keyboard open).
- `:app:verifyReleaseSigning` intact.
- 100% offline (`--no-pub`), sequential Flutter/Gradle commands, no `git commit`.

## Bloque 1 — Creación Inline desde `ProductPickerSheet`
- [x] Add `CatalogoRepository.getProductoById(String id)`.
- [x] Add `initialName`, `returnCreatedProduct`, `showCreateProductoAndReturn`, and clear uniqueness error message in `producto_form_sheet.dart`.
- [x] Add `initialAlias`, `returnCanonicalProduct`, `showCreateAliasAndReturnProduct`, and clear uniqueness error message in `alias_form_sheet.dart`.
- [x] Upgrade `ProductPickerSheet`:
  - Always-accessible `Nuevo producto` button (`>= 48 dp`) in header.
  - Smart empty state wrapped in `SingleChildScrollView` with `Crear "<query>"`, `Guardar "<query>" como alias`, and `Crear primer producto`.
  - Footer `+ Crear "<query>"` CTA when search returns partial matches without an exact name/alias match.
  - Auto-return active newly created product or canonical product linked to new alias without losing caller form state.
- [x] Bloque 1 verification: `flutter analyze --no-pub` (`No issues found! (ran in 3.6s)`) and `flutter test --no-pub --reporter expanded` (`00:33 +266: All tests passed!`).

## Bloque 2 — Pruebas, Documentación y Empaquetado QA `v1.0.5+6`
- [x] Bump `pubspec.yaml` to `1.0.5+6`.
- [x] Update `README.md` and `doc/GUIA_PRUEBA_APP.md` (manual QA case for inline create & alias).
- [x] Create `test/patch_v1_0_5_inline_catalog_test.dart` (`360x800`):
  1. Create absent product `"Atrazina 90"` inline from `PurchaseFormSheet` preserving note number & auto-selecting `"Atrazina 90 (kg)"`.
  2. Save `"Roundup Full"` as alias of `"Glifosato granulado al 75%"` without duplicating `productos`.
  3. Partial match `"Glifosato"` -> `Nuevo producto` / `+ Crear "Glifosato"` -> create `"Glifosato líquido 48%"` cleanly at `360x800`.
- [x] Sequential closing gates:
  - `flutter analyze --no-pub` -> exit `0` (`No issues found! (ran in 3.9s)`)
  - `flutter test --no-pub --reporter expanded` -> exit `0` (`00:29 +269: All tests passed!`)
  - `node --test server/ocr_proxy.test.mjs` -> exit `0` (`tests 6, pass 6, fail 0`)
  - `flutter build apk --debug --split-per-abi --no-pub` -> exit `0` (`33.1s`)
  - `flutter build apk --debug --no-pub` -> exit `0` (`4.2s`)
  - Copied to `build/qa/AgroHoy-qa-v1.0.5-arm64.apk` and `build/qa/AgroHoy-qa-v1.0.5-universal.apk`
  - `apksigner verify --print-certs` + byte sizes + SHA-256 updated in `doc/GUIA_PRUEBA_APP.md`
  - `scripts/test-android-signing.ps1` -> exit `0` (`8/8 PASS`)

## Evidence Log
- `build/qa/AgroHoy-qa-v1.0.5-arm64.apk`: `107424379` bytes, SHA-256 `e3b425f39d3da4abfcd397ff8579a84baa3f859730790d3c95c82280ba449a6b`, V2 Signer `C=US, O=Android, CN=Android Debug` (cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `build/qa/AgroHoy-qa-v1.0.5-universal.apk`: `184292110` bytes, SHA-256 `e6024335e29055621bbf48a138f0d9a2f1aaa815579b2e25da7ae1c87f188d1f`, V2 Signer `C=US, O=Android, CN=Android Debug` (cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `scripts/test-android-signing.ps1`:
  - `debug/profile ignore unselected file: PASS`
  - `release APK requires explicit source: PASS`
  - `invalid source blocks direct APK packaging: PASS`
  - `malformed selected file blocks bundle signing: PASS`
  - `partial env does not fall back to complete file: PASS`
  - `complete env opens explicit release task gate: PASS`
  - `complete file opens explicit release task gate: PASS`
  - `explicit debug alias is rejected: PASS`
