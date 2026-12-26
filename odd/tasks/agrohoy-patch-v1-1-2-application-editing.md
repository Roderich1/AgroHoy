# AgroHoy Patch `v1.1.2+10` — Edición Segura y Anulación Completa de Aplicaciones y Tratamientos

Estado: **Completado**  
Esquema Drift: **`v12`** (sin cambios de esquema)  
Dependencias nuevas: **0**  
Modo: **100% offline (`--no-pub`)**, sin `git commit`, sin despliegue remoto ni secretos.

## Alcance

### Bloque 1 — Repositorios de Edición Segura, Anulación Completa y Coherencia Visual
- [x] `AplicacionesRepository.updateApplicationHeader` (recálculo atómico de ítems activos `DOSIS_HA` al cambiar hectáreas, preservando `CANTIDAD_FIJA`, prepagado común y faltante pendiente).
- [x] `AplicacionesRepository.replaceItem` (reversa append-only + registro atómico con `DOSIS_HA`/`CANTIDAD_FIJA`, `allowCommonPrepaid`, `shortagePolicy`, `manualAllocations`).
- [x] `AplicacionesRepository.voidApplication` (reversa idempotente de todos los ítems activos).
- [x] `SeedTreatmentRepository.updateTreatmentHeader` (recálculo atómico de ítems activos `DOSIS_TN_SEMILLA` al cambiar masa de semilla, preservando `CANTIDAD_FIJA`, prepagado común y faltante pendiente).
- [x] `SeedTreatmentRepository.addItem`, `replaceItem`, `voidTreatment`.
- [x] Coherencia de anulados en `CropStageBoard` (`activeItemCount == 0` vuelve a `Falta cargar`), `AplicacionesPage` (badge `Anulada`), y `SeedTreatmentsSheet` (badge `Anulado`).
- [x] Verificación: `flutter analyze --no-pub` (`0 issues`).

### Bloque 2 — Editores Reutilizables de Ítem y Edición Completa en Hojas de Detalle
- [x] `lib/features/aplicaciones/presentation/application_item_editor_sheet.dart`.
- [x] `lib/features/aplicaciones/presentation/seed_treatment_item_editor_sheet.dart` (dosis equivalente/TN con aritmética exacta `BigInt`).
- [x] `ApplicationDetailSheet`: edición de cabecera (`_EditApplicationHeaderSheet`), `Anular aplicación`, tap-to-edit / `Editar` en ítems activos, `ExpansionTile` `Desglose de lotes (N)`, `+ Agregar insumo`, historial colapsado `Historial de cambios / anulados (N)` y `SingleChildScrollView` determinista.
- [x] `SeedTreatmentDetail`: edición de cabecera (`_EditSeedTreatmentHeaderSheet`), `Anular tratamiento`, tap-to-edit / `Editar` en ítems activos, `ExpansionTile` `Desglose de lotes (N)`, `+ Agregar insumo`, historial colapsado `Historial de cambios / anulados (N)` y `SingleChildScrollView` determinista.
- [x] Verificación: `flutter analyze --no-pub` (`0 issues`).

### Bloque 3 — Pruebas, Documentación y Empaquetado QA `v1.1.2+10`
- [x] `pubspec.yaml` → `1.1.2+10`.
- [x] Actualizar `doc/DOMAIN_RULES.md`, `README.md`, `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar `test/application_detail_widget_test.dart` (adaptado a `Desglose de lotes (2)` y `Historial de cambios / anulados (1)`).
- [x] Crear `test/patch_v1_1_2_application_editing_test.dart` (5 suites).
- [x] Gates secuenciales:
  - `flutter analyze --no-pub` → `No issues found!` (exit `0`).
  - `flutter test --no-pub --reporter expanded` → `289/289 All tests passed!` (exit `0`).
  - `node --test server/ocr_proxy.test.mjs` → `6/6 pass` (exit `0`).
  - `flutter build apk --debug --split-per-abi --no-pub` + `flutter build apk --debug --no-pub` (exit `0`).
  - `build/qa/AgroHoy-qa-v1.1.2-arm64.apk`: `107 664 075` bytes · SHA-256: `2f6d28e18fa8249d128f9dbc850f881c86466bdd7628ce9aed3456c144c413ff` (V2 Android Debug verificado con `apksigner`).
  - `build/qa/AgroHoy-qa-v1.1.2-universal.apk`: `184 531 806` bytes · SHA-256: `3563f1189ffbaec776d6e817efc5db3594487cb235a0b83393ce53f21df843ab` (V2 Android Debug verificado con `apksigner`).
  - `scripts/test-android-signing.ps1` → `8/8 PASS` (exit `0`).
  - Sin `git commit`.
