# AgroHoy Release `v1.2.0+11` — Formularios Compactos, Hoja Editora de Ítems, Barras Fijas y Buscadores

Estado: **Completado**  
Esquema Drift: **`v12`** (sin cambios de esquema)  
Dependencias nuevas: **0**  
Modo: **100% offline (`--no-pub`)**, sin `git commit`, sin despliegue remoto ni secretos.

## Alcance

### Bloque 1 — Compras: Cards Compactas + Hoja Editora (`Guardar y agregar otro`) + Barra Fija
- [x] `lib/features/compras/presentation/purchase_item_editor_sheet.dart` (`PurchaseItemDraftData`, `PurchaseItemEditorAction`, `PurchaseItemEditorResult`, `showPurchaseItemEditorSheet`).
- [x] Refactorizar `purchase_line_editor_card.dart` (`_CompactPurchaseLineCard` + `_PurchaseStickySummaryBar`).
- [x] Refactorizar `purchase_form_sheet.dart` (lista compacta basada en valores, `+ Agregar ítem`, bucle `Guardar y agregar otro`, soporte OCR `Revisar`, cabecera colapsable, barra fija tocable).
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 2 — Aplicaciones, Tratamiento de Semilla y Clonación
- [x] Extender `application_item_editor_sheet.dart` y `seed_treatment_item_editor_sheet.dart` (`allowAddAnother`, `onCommitAddAnother`, `allowRemove`, `allowManualLotPicking`, `areaScale2`/`basis`/`plotId` nullable).
- [x] Refactorizar `application_form_sheet.dart` + `application_line_editor_card.dart` (cards compactas + barra fija).
- [x] Refactorizar `seed_treatment_form.dart` + `seed_treatment_form_cards.dart` (cards compactas + barra fija).
- [x] Refactorizar `clone_application_sheet.dart` (cards compactas + barra fija).
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 3 — Buscadores Rápidos y Resumen en `Aplicaciones` y `Bodega`
- [x] `application_models.dart` + `aplicaciones_repository.dart` (`productNames` en `ApplicationSummary`) + buscador en `aplicaciones_page.dart` (`Lista`).
- [x] Buscador en `bodega_page.dart` conectado a `bodega_stock_section.dart` (filtro por nombre/alias/categoría/obs + promedio ponderado `BigInt` + desglose de capas) y `bodega_kardex_section.dart`.
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 4 — Pruebas, Documentación y Empaquetado QA `v1.2.0+11`
- [x] `pubspec.yaml` → `1.2.0+11`, `README.md`, `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar widget tests afectados y crear `test/release_v1_2_0_compact_forms_and_search_test.dart`.
- [x] Gates secuenciales:
  - `flutter analyze --no-pub` → código `0`, `No issues found! (ran in 4.0s)`
  - `flutter test --no-pub --reporter expanded` → código `0`, `293/293 All tests passed!` (`37s`)
  - `node --test server/ocr_proxy.test.mjs` → código `0`, `6/6` passed (`202.5697ms`)
  - `flutter build apk --debug --split-per-abi --no-pub` → código `0` (`37s`)
  - `flutter build apk --debug --no-pub` → código `0` (`21s`)
  - Copiar y verificar `build/qa/AgroHoy-qa-v1.2.0-arm64.apk` y `build/qa/AgroHoy-qa-v1.2.0-universal.apk` (`apksigner verify --print-certs`, firma V2 `Android Debug`, digest `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
    - `build\qa\AgroHoy-qa-v1.2.0-arm64.apk` · `107709959` bytes · SHA-256: `477a4fe000f69d9e2784bc5ac9a7187dd708fc62867faed698fdad709345d1ce`
    - `build\qa\AgroHoy-qa-v1.2.0-universal.apk` · `184577686` bytes · SHA-256: `3e3c690cda459f6d366e624f158c2cce0c939efc8f7667e68f77c1b10e4fdc48`
  - `scripts/test-android-signing.ps1` → código `0`, **8/8 PASS** (directorio temporal eliminado)
  - `git status --short` (sin `git commit`).
