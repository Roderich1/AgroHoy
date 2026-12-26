# AgroHoy — Phase 15 (Release Candidate v1.0.0)
Objective: ship Bolivian soy base catalog quick-start seed, 3-step guided onboarding on `Hoy`, full Drift v8 end-to-end release candidate test, synchronized documentation (`server/README.md`, `README.md`, `doc/GUIA_PRUEBA_APP.md`), and updated Android QA APKs without modifying `AppDatabase.currentSchemaVersion` (v8) or weakening `verifyReleaseSigning`. No `git commit`, no remote deployment, no secrets/keystores stored.

## Specs

- S1 — Plantilla idempotente de catálogo base de soya (`lib/features/catalogo/domain/soy_catalog_seed.dart` + `CatalogoRepository.seedDefaultSoyCatalog()`) con los 25 insumos y 17 alias reales de campaña de soya en Bolivia, más botón accesible **"Cargar catálogo básico de soya"** (`≥ 48 dp`) en `CatalogoPage` con confirmación si ya existen productos.
- S2 — Tarjeta de **Inicio rápido en 3 pasos** en `CuadreHomePage` (`Hoy`) cuando no hay campañas registradas, con check verde automático y acción directa en 1 toque para cargar catálogo base y navegar a `Productores` (`360×800`, claro y oscuro).
- S3 — Test integral E2E sobre Drift v8 (`test/phase15_release_candidate_e2e_test.dart`) + paridad documental completa (`server/README.md`, `README.md`, `doc/GUIA_PRUEBA_APP.md`).
- S4 — APKs QA actualizados (`build/qa/AgroHoy-qa-v1.0.0-arm64.apk` y `build/qa/AgroHoy-qa-v1.0.0-universal.apk`) verificados con `apksigner` y `SHA-256`, validación del guard `:app:verifyReleaseSigning` (`scripts/test-android-signing.ps1`) y los 3 gates finales en verde.

## Tasks

- [x] B1-T1 S1 — Crear `soy_catalog_seed.dart`, `CatalogoRepository.seedDefaultSoyCatalog()` y botón/confirmación en `CatalogoPage`.
- [x] B1-T2 S2 — Implementar tarjeta de Inicio rápido en 3 pasos en `CuadreHomePage` (`Hoy`).
- [x] B1-T3 S1/S2 — Crear `test/soy_catalog_seed_test.dart` y verificar Bloque 1.
- [x] B2-T4 S3 — Crear `test/phase15_release_candidate_e2e_test.dart` cubriendo Drift v8 completo al centavo.
- [x] B2-T5 S3 — Actualizar `server/README.md`, `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] B3-T6 S4 — Compilar APKs QA (`arm64` y `universal`), verificar firma + `SHA-256`, actualizar guía QA y probar `scripts/test-android-signing.ps1`.
- [x] T7 S1–S4 — Ejecutar gates finales secuenciales (`flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`) y registrar resumen final.

## Log

L1 — Inicio de Fase 15 (Release Candidate v1.0.0) en local, sin `git commit`, manteniendo Drift v8 y `verifyReleaseSigning` intacto.
L2 — Cierre de Fase 15 (Release Candidate v1.0.0) en local, sin `git commit`, sin despliegues remotos ni secretos en repo:
- **Bloque 1:** `soy_catalog_seed.dart` (25 productos canónicos + 17 alias de soya en Bolivia), `CatalogoRepository.seedDefaultSoyCatalog()` (transaccional e idempotente), botón/confirmación en `CatalogoPage`, tarjeta **Inicio rápido en 3 pasos** en `CuadreHomePage` (`Hoy`), y `test/soy_catalog_seed_test.dart`.
- **Bloque 2:** `test/phase15_release_candidate_e2e_test.dart` (ciclo completo Drift v8 exacto al centavo incluyendo backup/restore `.zip`, `ProducerNotebook`, WhatsApp, Excel/PDF integral, auditoría de transposición de dígitos y arrastre de stock/caja/socios). Documentación alineada: `server/README.md` (`quick_expense`), `README.md` (`v1.0.0` / Drift `v8` / Fases 1–15 / QA vs Release) y `doc/GUIA_PRUEBA_APP.md`.
- **Bloque 3 (APKs QA + firma):**
  - `build/qa/AgroHoy-qa-v1.0.0-arm64.apk`: `107255011` bytes · SHA-256 `5539a520d3129be05f764f047aa53643d1821ca2b01739b6185cf4629d9e198c` (`apksigner verify`: V2 Android Debug OK)
  - `build/qa/AgroHoy-qa-v1.0.0-universal.apk`: `184122738` bytes · SHA-256 `8938d71b4a2fe13db503a9cdf179de53e18ca541737193337499060b2459247c` (`apksigner verify`: V2 Android Debug OK)
  - `scripts/test-android-signing.ps1` (Gradle 9.3.1 + JDK 21) → exit 0 (**8/8 PASS**, `verifyReleaseSigning` sigue bloqueando release sin fuente explícita).
- **Gates finales secuenciales:**
  1. `flutter analyze --no-pub` → exit 0 (`No issues found! (ran in 3.7s)`)
  2. `flutter test --no-pub --reporter expanded` → exit 0 (`00:27 +244: All tests passed!`)
  3. `node --test server/ocr_proxy.test.mjs` → exit 0 (`tests 6, suites 0, pass 6, fail 0`)
