# AgroHoy Release `v1.1.0+8` — Etapas de Campaña y Semilla en Cantidad Fija

## Objetivo
- **Drift `v11 → v12`**: agregar tabla `campana_etapas` y permitir `CANTIDAD_FIJA` en `siembra_tratamiento_items` (`dosis_tn_semilla` nullable).
- **Paridad total**: `database/schema.sql`, `SyncInfrastructure.syncedTables` (27 tablas), `ScopedCloudSyncService`, `SupabaseCloudSyncGateway`, `database/supabase/phase10_sync.sql`, `database/supabase/phase10_checks.sql`, `LocalBackupService.validateBackupZip`.
- **Tratamiento de semilla**: selector `Dosis / TN` vs `Cantidad fija` manteniendo `manualAllocations` de `v1.0.6`, detalle y exportación PDF/Excel seguros.
- **Gestión de etapas**: `CampanaEtapasRepository`, `ManageStagesSheet`, `CropStageBoard` dinámico y limpieza de `ApplicationFormSheet` (dropdown `Etapa *` sin `Orden *` / `Nombre de etapa *`).
- **Cierre QA `v1.1.0+8`**: versión, documentación, pruebas de regresión y 6 suites nuevas, `flutter analyze`, `flutter test`, `node --test server/ocr_proxy.test.mjs`, APKs QA `arm64`/`universal` con `apksigner` y `SHA-256`, y `scripts/test-android-signing.ps1` `8/8`.

## Restricciones
- 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto, sin secretos/keystores, cero dependencias nuevas en `pubspec.yaml`.
- Cero `double` en lógica monetaria/cantidades (`ScaledDecimal` / `int` / `BigInt`).
- `movimientos_kardex` 100% append-only (cero `DELETE`).
- Objetivos táctiles `>= 48 dp` y cero overflows a `360×800`.
- `:app:verifyReleaseSigning` intacto.

## Bloques
- [x] **Paso 0** — Crear `odd/tasks/agrohoy-release-v1-1-0-stages-and-seed.md`.
- [x] **Bloque 1** — Esquema Drift `v11 → v12`, paridad PostgreSQL, Sync Cloud y Respaldos + `dart run build_runner build --delete-conflicting-outputs` (exit `0`, 407 outputs).
- [x] **Bloque 2** — Tratamiento de semilla: `Dosis / TN` vs `Cantidad fija` + `export_data_repository.dart` + UI (`seed_treatments_sheet.dart`, `seed_treatment_form.dart`, `seed_treatment_form_cards.dart`, `seed_treatment_detail.dart`) + `flutter analyze --no-pub` (`0 issues`).
- [x] **Bloque 3** — `CampanaEtapasRepository`, `campanas_repository.dart`, `application_providers.dart`, `ManageStagesSheet` (dialog stateful para dispose seguro de `TextEditingController`), `CropStageBoard` (`SingleChildScrollView` horizontal + botón `Etapas` + emparejamiento nombre-primero), `ApplicationFormSheet` (dropdown `Etapa *` sin `Orden *` / `Nombre de etapa *`) + `flutter analyze --no-pub` (`0 issues`).
- [x] **Bloque 4** — `pubspec.yaml` (`1.1.0+8`), docs (`DOMAIN_RULES.md`, `README.md`, `GUIA_PRUEBA_APP.md`), actualización de tests existentes (`v11 → v12`, `Etapa *`, `7 cambios pendientes`), `test/release_v1_1_0_stages_and_seed_test.dart` (6 suites) y compuertas de cierre QA.

## Evidencia de Cierre
- `dart run build_runner build --delete-conflicting-outputs`: exit `0` (`Built with build_runner/aot in 13s; wrote 407 outputs.`)
- `flutter analyze --no-pub`: exit `0` (`No issues found! (ran in 3.6s)`)
- `flutter test --no-pub --reporter expanded`: exit `0` (`+280: All tests passed!`)
- `node --test server/ocr_proxy.test.mjs`: exit `0` (`pass 6`, `fail 0`)
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0`
- `flutter build apk --debug --no-pub`: exit `0`
- `build/qa/AgroHoy-qa-v1.1.0-arm64.apk`: `107 518 979` bytes · SHA-256 `996409dce1cb6edd815917f9122d3c7a9e9525a0243ec8c835757647a75ede6f` (V2 Debug verified via `apksigner`)
- `build/qa/AgroHoy-qa-v1.1.0-universal.apk`: `184 386 710` bytes · SHA-256 `360b71d6da4b28f0880321bbe53b594d3b029a4d831ac1cb44f58f9cecf679b0` (V2 Debug verified via `apksigner`)
- `scripts/test-android-signing.ps1`: exit `0` (**8/8 PASS**)
- Nota: `database/supabase/phase10_checks.sql` actualizado en sintaxis/revisiones (no ejecutado contra PostgreSQL local por ausencia de instancia activa).
