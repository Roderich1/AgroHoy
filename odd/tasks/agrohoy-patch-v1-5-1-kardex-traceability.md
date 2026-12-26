# AgroHoy Patch `v1.5.1+21` — Trazabilidad Completa en Bodega → Movimientos

- **Versión:** `1.5.1+21`
- **Esquema Drift:** `v12` (sin cambios de esquema)
- **Dependencias nuevas:** `0` (100 % offline `--no-pub`)
- **Restricciones:** Sin `git commit`, sin despliegue remoto, sin secretos/keystores, aritmética exacta `ScaledDecimal` / `int` / `BigInt` (cero `double` en cantidades o costos), objetivos táctiles `≥ 48 dp`, diseño responsive a `360×800` en claro y oscuro, `:app:verifyReleaseSigning` intacto.

## Bloque 1 — Trazabilidad Enriquecida (`KardexMovementDetail` + `InventarioRepository` + `bodega_providers.dart`)
- [x] Crear `lib/features/inventario/domain/kardex_movement_detail.dart` con getters `isZeroTechnicalMarker`, `primaryContextLine`, `lotProvenanceLine`, `cleanNotes` y `canOpenOrigin`.
- [x] Implementar `InventarioRepository.watchEnrichedKardex` con CTE determinístico para consumos activos, `aplicacion_items` directos y reversiones `ANULACION_ITEM` sin pérdida de contexto ni duplicados.
- [x] Exponer `EnrichedKardexFilterKey` y `enrichedKardexStreamProvider` en `bodega_providers.dart`.
- [x] Gate Bloque 1: `flutter analyze --no-pub` (`No issues found!`, 3.8s).

## Bloque 2 — UI Trazable, Navegación al Origen y Franja Resumen por Producto
- [x] Exponer `showSeedTreatmentDetailSheet` en `lib/features/aplicaciones/presentation/seed_treatments_sheet.dart`.
- [x] Enriquecer `BodegaKardexSection` con búsqueda ampliada, franja resumen `Entradas` / `Salidas` / `Disponible`, tarjeta navegable y sheets de solo lectura para `SALDO_INICIAL` y `AJUSTE_CONTEO`.
- [x] Agregar toggle `Incluir registros técnicos (0)` en `BodegaPage`.
- [x] Gate Bloque 2: `flutter analyze --no-pub` (`No issues found!`, 3.6s) y tests enfocados (`14/14` pass).

## Bloque 3 — Pruebas de Regresión, Documentación y APK QA `v1.5.1+21`
- [x] Actualizar `pubspec.yaml` (`1.5.1+21`), `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Crear `test/patch_v1_5_1_kardex_traceability_test.dart` (`360×800`, claro y oscuro).
- [x] Gates finales secuenciales:
  - [x] `flutter analyze --no-pub` → `No issues found!` (3.6s, exit `0`)
  - [x] `flutter test --no-pub --reporter expanded` → `340/340 All tests passed!` (51s, exit `0`)
  - [x] `node --test server/ocr_proxy.test.mjs` → `6/6 pass` (exit `0`)
  - [x] APK QA `arm64`: `build\qa\AgroHoy-qa-v1.5.1-arm64.apk` · `107922451` bytes · SHA-256 `c6c45e589f1b6e2ea97b4929079f36b21881a3d96d0a4bcf2f397c6aa7ecffb4`
  - [x] APK QA `universal`: `build\qa\AgroHoy-qa-v1.5.1-universal.apk` · `184790178` bytes · SHA-256 `3164e9757dd13dc4bfbeb017aa62a5962b5eeacc180ec250629f301e4ccf4228`
  - [x] `apksigner verify --print-certs` en ambos APKs → `V2 Signer: C=US, O=Android, CN=Android Debug` (exit `0`)
  - [x] `scripts\test-android-signing.ps1` → `8/8 PASS` (exit `0`, scratch eliminado)
  - [x] `git status --short` (sin `git commit`)

## Registro de Verificación
- **Bloque 1:** `flutter analyze --no-pub` (`No issues found!`, 3.8s).
- **Bloque 2:** `flutter analyze --no-pub` (`No issues found!`, 3.6s), `flutter test --no-pub test/bodega_widget_test.dart test/release_v1_2_0_compact_forms_and_search_test.dart test/release_v1_3_1_primary_screens_ui_test.dart test/release_v1_5_0_final_ux_ui_polish_test.dart` (`14/14` pass).
- **Bloque 3 / Cierre:**
  - `flutter analyze --no-pub` → `No issues found!` (3.6s, exit `0`)
  - `flutter test --no-pub --reporter expanded` → `340/340 All tests passed!` (51s, exit `0`)
  - `node --test server/ocr_proxy.test.mjs` → `6/6` pass (exit `0`)
  - `flutter build apk --debug --split-per-abi --no-pub` → `build\qa\AgroHoy-qa-v1.5.1-arm64.apk` (`107922451` bytes, SHA-256 `c6c45e589f1b6e2ea97b4929079f36b21881a3d96d0a4bcf2f397c6aa7ecffb4`)
  - `flutter build apk --debug --no-pub` → `build\qa\AgroHoy-qa-v1.5.1-universal.apk` (`184790178` bytes, SHA-256 `3164e9757dd13dc4bfbeb017aa62a5962b5eeacc180ec250629f301e4ccf4228`)
  - `apksigner verify --print-certs` → `V2 Signer: C=US, O=Android, CN=Android Debug` (exit `0`)
  - `scripts\test-android-signing.ps1` → `8/8 PASS` (exit `0`, scratch eliminado)
