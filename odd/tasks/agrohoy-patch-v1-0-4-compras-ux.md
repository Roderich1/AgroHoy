# AgroHoy Patch v1.0.4 — Compras UX

Tracking file for Patch `v1.0.4+5` (Drift schema remains strictly `v11`; zero `.drift` changes; offline `--no-pub`; no `git commit`).

## Constraints
- `AppDatabase.currentSchemaVersion = 11` (unchanged; zero `build_runner` required).
- `ScaledDecimal` / `int` / `BigInt` only (zero `double` in monetary or quantity logic).
- `movimientos_kardex` strictly append-only (zero `DELETE`).
- Touch targets `>= 48 dp` and zero overflow at `360x800`.
- Dedicated `StatefulWidget` / `ConsumerStatefulWidget` dialogs owning and disposing `TextEditingController`s in `State.dispose()`.
- `:app:verifyReleaseSigning` intact.
- 100% offline (`--no-pub`), sequential Flutter/Gradle commands, no `git commit`.

## Bloque 1 — Revertir Devolución
- [x] `ComprasRepository._findActiveLotForItem` excluding `REVERSA_EDICION_ITEM` and `ANULACION_NOTA:%` historical lots, ordered newest `createdAt DESC, id DESC`.
- [x] Update `ComprasRepository.registerReturn` to use `_findActiveLotForItem`.
- [x] Add `ComprasRepository.revertReturn(itemId, quantity, reason, restoreDeliveryState)` (append-only `DEVOLUCION` with positive `cantidadSigned`, optimistic checks, `DEVUELTO` state restoration, no automatic `caja_movimientos` edit).
- [x] Add `showRevertReturnDialog` / `_RevertReturnDialog` in `lib/features/compras/presentation/return_item_dialog.dart`.
- [x] Add `Revertir devolución` button (`>= 48 dp`) in `PurchaseDetailSheet` (`_DetailItemCard`).
- [x] Add `Revertir devolución` button (`>= 48 dp`) in `ComprasPage` (`_DevolucionesTab`).
- [x] Bloque 1 verification: `flutter analyze --no-pub` (`No issues found!`) and `flutter test --no-pub --reporter expanded` (`+262: All tests passed!`).

## Bloque 2 — Buscador, Filtros y Dividir Línea
- [x] Extend `PurchaseNoteSummary` with `searchableText = ''` and `hasUsdLine = false`, populated in `ComprasRepository.watchPurchaseNotes` with deduplicated `itemsById` + product names + aliases + third-party names.
- [x] Add real-time accent-insensitive search bar below campaign selector in `ComprasPage` filtering all 4 tabs (`Notas`, `Por Recoger`, `Devoluciones`, `Terceros por Cobrar`).
- [x] Add horizontal filter chips (`Todas`, `Con diferencia`, `Mixtas / USD`, `Anuladas`) and empty-results state with `Limpiar filtros` in `ComprasPage`.
- [x] Fix `360x800` horizontal overflow (`33 px`) in `ComprasPage` note card header (`Row` -> `Wrap`).
- [x] Add `Dividir` button (`>= 48 dp`, `Icons.call_split`) in `_PurchaseLineEditorCard`.
- [x] Add `_SplitPurchaseLineDialog` and `_splitLine` in `PurchaseFormSheet` (exact `ScaledDecimal.safeSubtract`, inherited product/currency/unit price, live preview, smooth scroll, preserves `scanReview` state).
- [x] Bloque 2 verification: `flutter analyze --no-pub` (`No issues found!`) and `flutter test --no-pub --reporter expanded` (`+262: All tests passed!`).

## Bloque 3 — Tests, Documentación y Empaquetado QA v1.0.4+5
- [x] Bump `pubspec.yaml` to `1.0.4+5`.
- [x] Update `doc/DOMAIN_RULES.md`, `README.md`, and `doc/GUIA_PRUEBA_APP.md`.
- [x] Create `test/patch_v1_0_4_compras_ux_test.dart` covering:
  1. Partial/total `revertReturn` on `RECIBIDO` lot + `v_cuadre_fisico_campana` + `ScopedCloudSyncService`.
  2. `revertReturn` on `POR_RECOGER` (no lot) + previously edited (`v1.0.3`) item + rejections.
  3. Widget test (`360x800`) of `ComprasPage` search/filters + `Revertir devolución` in `Devoluciones` tab and `PurchaseDetailSheet`.
  4. Widget test (`360x800`) of `Dividir` in `PurchaseFormSheet` (`50 L Bellator @ $us 18, TC 6,96 -> 40 L + 10 L Raúl Quispe = Bs 6.264,00`).
- [x] Sequential closing gates:
  - `flutter analyze --no-pub` -> exit `0` (`No issues found! (ran in 175.7s)`)
  - `flutter test --no-pub --reporter expanded` -> exit `0` (`00:34 +266: All tests passed!`)
  - `node --test server/ocr_proxy.test.mjs` -> exit `0` (`tests 6, pass 6, fail 0`)
  - `flutter build apk --debug --split-per-abi --no-pub` -> exit `0` (`41.8s`)
  - `flutter build apk --debug --no-pub` -> exit `0` (`4.4s`)
  - Copied to `build/qa/AgroHoy-qa-v1.0.4-arm64.apk` and `build/qa/AgroHoy-qa-v1.0.4-universal.apk`
  - `apksigner verify --print-certs` + byte sizes + SHA-256 updated in `doc/GUIA_PRUEBA_APP.md`
  - `scripts/test-android-signing.ps1` -> exit `0` (`8/8 PASS`)

## Evidence Log
- `build/qa/AgroHoy-qa-v1.0.4-arm64.apk`: `107419467` bytes, SHA-256 `fb200280b7b97e51033fa019f26d1c6dc58fe4b4cd5932874ddf36b002771ff6`, V2 Signer `C=US, O=Android, CN=Android Debug` (cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `build/qa/AgroHoy-qa-v1.0.4-universal.apk`: `184287194` bytes, SHA-256 `c3bd4275477a5f7459a3e78c00f4a52511c42a60182e05674e15e1c71179d78a`, V2 Signer `C=US, O=Android, CN=Android Debug` (cert SHA-256 `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `scripts/test-android-signing.ps1`:
  - `debug/profile ignore unselected file: PASS`
  - `release APK requires explicit source: PASS`
  - `invalid source blocks direct APK packaging: PASS`
  - `malformed selected file blocks bundle signing: PASS`
  - `partial env does not fall back to complete file: PASS`
  - `complete env opens explicit release task gate: PASS`
  - `complete file opens explicit release task gate: PASS`
  - `explicit debug alias is rejected: PASS`
