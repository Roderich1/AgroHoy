# AgroHoy Patch `v1.1.1+9` — AppBar `Etapas`, Protección `Siembra / Inoc.`, Saldo Inicial y Clonación Versátil

## Objetivo
- Mantener `AppDatabase.currentSchemaVersion = 12` (cero cambios Drift) y cero dependencias nuevas.
- **Bloque 1**: Botón `Etapas` en `AppBar` de `AplicacionesPage` (sin `Semilla`), quitar `Etapas` de los chips de `CropStageBoard`, proteger `Siembra / Inoc.` contra eliminación (`campana_etapas_repository.dart` + `manage_stages_sheet.dart`), acceso `Resumen y reporte de semilla` dentro de la etapa `Siembra / Inoc.`, y visibilidad de saldo inicial prepagado común + lotes bloqueados de otros socios en `LotAllocationPickerSheet`.
- **Bloque 2**: Clonación versátil en `AplicacionCloneService`, `AplicacionesRepository` y `CloneApplicationSheet` (`customItems`, cambio de etapa permitiendo lote origen, observaciones opcionales, `FieldDateChips`, `+ Agregar producto`, reparto manual a 1 lote, badge `Ya aplicado`, `Seleccionar pendientes`, y disponibilidad de stock en vivo).
- **Bloque 3**: `pubspec.yaml` (`1.1.1+9`), `doc/DOMAIN_RULES.md`, `README.md`, `doc/GUIA_PRUEBA_APP.md`, actualizar `test/seed_treatment_widget_test.dart`, crear `test/patch_v1_1_1_clone_and_stages_ux_test.dart`, y correr gates secuenciales + APKs QA `v1.1.1` + `:app:verifyReleaseSigning` (`8/8`).

## Restricciones
- 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto, sin secretos/keystores.
- `ScaledDecimal` / `int` / `BigInt` (cero `double` en lógica monetaria/cantidades).
- `movimientos_kardex` 100% append-only (cero `DELETE`).
- Objetivos táctiles `>= 48 dp` y cero overflows a `360×800`.

## Checklist
- [x] **Paso 0** — Crear archivo de seguimiento.
- [x] **Bloque 1** — AppBar `Etapas`, protección `Siembra / Inoc.`, botón semilla en etapa, `LotSelectionCatalog` + `LotAllocationPickerSheet` (`flutter analyze --no-pub`: `0 issues`).
- [x] **Bloque 2** — `AplicacionCloneService` / `AplicacionesRepository` / `CloneApplicationSheet` (`flutter analyze --no-pub`: `0 issues`).
- [x] **Bloque 3** — Docs, versión `1.1.1+9`, tests (`284/284`) y empaquetado QA `v1.1.1`.

## Evidencia de Cierre
- `flutter analyze --no-pub`: exit `0` (`No issues found! (ran in 3.5s)`)
- `flutter test --no-pub --reporter expanded`: exit `0` (`+284: All tests passed!`)
- `node --test server/ocr_proxy.test.mjs`: exit `0` (`pass 6`, `fail 0`)
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0`
- `flutter build apk --debug --no-pub`: exit `0`
- `build/qa/AgroHoy-qa-v1.1.1-arm64.apk`: `107 570 987` bytes · SHA-256 `99bc6c100d42235bfadd7dffd91cd7bad6f4559bff88091a0b728da1e41ba6b5` (V2 Debug verified via `apksigner`)
- `build/qa/AgroHoy-qa-v1.1.1-universal.apk`: `184 438 714` bytes · SHA-256 `cc7ff8b0ca559227018a88658ba74878a301b4242b3c50698544b0bfd41f838e` (V2 Debug verified via `apksigner`)
- `scripts/test-android-signing.ps1`: exit `0` (**8/8 PASS**)
