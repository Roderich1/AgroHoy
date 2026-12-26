# AgroHoy Release `v1.4.0+17` — UX Safety & Global Campaign Context

## Restricciones obligatorias
- **100% offline (`--no-pub`)**, **sin `git commit`**, **sin despliegue remoto**, **sin secretos/keystores**.
- Mantener `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift) y **0 dependencias nuevas** en `pubspec.yaml`.
- Aritmética exacta con `ScaledDecimal` / `int` / `BigInt` (cero `double` en lógica monetaria o cantidades).
- Objetivos táctiles `>= 48 dp`, cero overflows a `360×800` en modo claro y oscuro, y `:app:verifyReleaseSigning` intacto.
- Comandos Flutter/Gradle estrictamente secuenciales en Windows PowerShell 5.1.

## Bloque 1 — Campaña Activa Global Compartida (`selectedCampaignIdProvider`)
- [x] `lib/features/campanas/data/campanas_providers.dart`: `SelectedCampaignNotifier` (`Notifier<String?>`), `selectedCampaignIdProvider` y `resolveSelectedCampaign(candidates, preferredId)`.
- [x] Unificar lectura/escritura en las 11 pantallas: `CuadreHomePage`, `ComprasPage`, `AplicacionesPage`, `BodegaPage`, `VentasPage`, `CashLedgerPage`, `OperatingCostsPage`, `FieldNotesInboxPage`, `CampaignClosingHubPage`, `ExportBackupPage` y `ProducerNotebookPage`.
- [x] Corregido cortocircuito `?? ref.watch(selectedCampaignIdProvider)` en las 9 pantallas con `initialCampaignId` para que siempre queden suscritas a cambios globales.

## Bloque 2 — Protección Contra Pérdida Accidental (`DirtyFormGuard`)
- [x] `lib/core/widgets/dirty_form_guard.dart`: `confirmDiscardChanges`, `closeFormSheet` y `DirtyFormGuard` (`PopScope` con re-entrancy guard).
- [x] `lib/core/widgets/form_sheet_scaffold.dart`: parámetro opcional `onCancel`.
- [x] Integrar en los 7 formularios principales (`PurchaseFormSheet`, `ApplicationFormSheet`, `SeedTreatmentFormSheet`, `CloneApplicationSheet`, `SaleLiquidationFormSheet`, `CashMovementFormSheet`, `OperatingCostFormSheet`) con `_allowPop` al guardar.

## Bloque 3 — `Deshacer` en Apuntes, Pendientes `PENDIENTE_FACTURA` en `Hoy` y Errores Humanos
- [x] `field_notes_repository.dart` (`restoreNote`) y `field_notes_inbox_page.dart` (`SnackBarAction('Deshacer')`).
- [x] `app_router.dart` (`/bodega?campanaId=...&tab=...`), `bodega_page.dart` (`initialCampaignId`/`initialTab`) y `cuadre_home_page.dart` (`pendingShortagesProvider`, sin tope `items.length < 3`).
- [x] `database_error_mapper.dart`: traducción limpia en español para `InsufficientStockException`, `StockAllocationValidationException`, `ApplicationCloneValidationException`, `FormatException`, `RangeError`, y fallback sin texto técnico crudo.

## Bloque 4 — Pruebas, Documentación y APK QA `v1.4.0+17`
- [x] Actualizar `pubspec.yaml` a `1.4.0+17`, `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Crear `test/release_v1_4_0_ux_safety_and_context_test.dart` (`360×800`).
- [x] Ejecutar `flutter analyze --no-pub` (`0 issues`).
- [x] Ejecutar `flutter test --no-pub --reporter expanded` (todo en verde).
- [x] Ejecutar `node --test server/ocr_proxy.test.mjs` (`6/6`).
- [x] Compilar `flutter build apk --debug --split-per-abi --no-pub` y `flutter build apk --debug --no-pub`.
- [x] Publicar y verificar `build/qa/AgroHoy-qa-v1.4.0-arm64.apk` y `build/qa/AgroHoy-qa-v1.4.0-universal.apk` con `apksigner` y SHA-256.
- [x] Registrar tamaños, SHA-256 y conteo final de pruebas en `doc/GUIA_PRUEBA_APP.md` y `README.md`.
- [x] Ejecutar `scripts/test-android-signing.ps1` (`8/8 PASS`).
- [x] Verificar `git status --short` (sin `git commit`).

## Registro de cierre
- `flutter test --no-pub --reporter expanded test/physical_counts_widget_test.dart`: exit `0`, `+3: All tests passed!`.
- `flutter analyze --no-pub`: exit `0`, `No issues found! (ran in 3.6s)`.
- `flutter test --no-pub --reporter expanded`: exit `0`, `00:48 +326: All tests passed!`.
- `node --test server/ocr_proxy.test.mjs`: exit `0`, `tests 6, pass 6, fail 0`.
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0` (`34.5s`).
- `flutter build apk --debug --no-pub`: exit `0` (`18.0s`).
- `build\qa\AgroHoy-qa-v1.4.0-arm64.apk`: `107781883` bytes, SHA-256 `9214c4e5acf63ec855c3ba27e2f5ea3e71603ca2f6ac1f5e0aa6090aebbba360` (`apksigner verify --print-certs`: V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `build\qa\AgroHoy-qa-v1.4.0-universal.apk`: `184649610` bytes, SHA-256 `db1a39f28fa2a8d4a34666bf800027508be91f3c9f01f9ee032ea8be9e2f783f` (`apksigner verify --print-certs`: V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `scripts\test-android-signing.ps1`: exit `0`, `8/8 PASS` (scratch temporal eliminado en `finally`).
