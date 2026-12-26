# AgroHoy Release `v1.5.0+20` — Final UX/UI Polish

- **Versión:** `1.5.0+20`
- **Esquema Drift:** `v12` (sin cambios de esquema)
- **Dependencias nuevas:** `0` (100 % offline `--no-pub`)
- **Restricciones:** Sin `git commit`, sin despliegue remoto, sin secretos/keystores, aritmética exacta `ScaledDecimal` / `int` / `BigInt` (cero `double` en dinero/cantidades/rendimientos/gráficos), objetivos táctiles `≥ 48 dp`, diseño responsive a `360×800` en claro y oscuro, `:app:verifyReleaseSigning` intacto.

## Bloque 1 — Visor de Fotos con Zoom, `FieldDateChips` Global, `DirtyFormGuard` Completo y Cero Errores Crudos
- [x] Crear `lib/core/widgets/photo_viewer_dialog.dart` (`showPhotoViewerDialog`) y conectar miniaturas en `purchase_detail_sheet.dart`, `sale_liquidation_detail_sheet.dart` y `field_notes_inbox_page.dart`.
- [x] Extender `FieldDateChips` (retrocompatible: `required`, `allowClear`, `validator`, `errorText`) y migrar 6 formularios secundarios (`campana_form_sheet.dart`, `purchase_detail_sheet.dart`, `third_party_payment_sheet.dart`, `physical_count_sheet.dart`, `initial_balance_form_sheet.dart`, `campaign_close_wizard_sheet.dart`).
- [x] Envolver con `DirtyFormGuard` + `closeFormSheet` (sin `discardResult: false` / `popResult: false`) los 4 editores de ítem (`purchase_item_editor_sheet.dart`, `application_item_editor_sheet.dart`, `seed_treatment_item_editor_sheet.dart`, `sale_trip_editor_sheet.dart`) y `campaign_close_wizard_sheet.dart`.
- [x] Eliminar las 5 fugas residuales de `error.toString()` / `$error` (`purchase_form_sheet.dart`, `purchase_detail_sheet.dart`, `return_item_dialog.dart`, `export_backup_page.dart`).
- [x] Gate Bloque 1: `flutter analyze --no-pub` (`No issues found!`, exit `0`) y pruebas enfocadas (`7/7` pass).

## Bloque 2 — Buscadores en Listas Económicas y Atajos Operativos de Campo
- [x] Agregar `AppSearchFilterBar` con filtros y chips removibles en `CashLedgerPage` (`Movimientos`), `OperatingCostsPage` y `VentasPage` (`Liquidaciones`, incluyendo `guideNumbers` y `vehiclePlates` en `SaleLiquidationSummary`).
- [x] Agregar `Ver movimientos` en `BodegaStockSection` / `BodegaPage`.
- [x] Implementar `ComprasRepository.markItemsAsReceived` transaccional (reutilizando `_markItemAsReceivedInTx`) y botón `Recibir todos` en `ComprasPage → Por Recoger`.
- [x] Mejorar `ProducerNotebookPage` con `Anotar pago / anticipo` (`initialPartnerId` + normalización legacy de `CashCategory.partnerAdvance` → `CashCategory.partnerWithdrawalAdvance` en `CashMovementFormSheet`) y vista previa para WhatsApp (`Copiar` / `Enviar`).
- [x] Gate Bloque 2: `flutter analyze --no-pub` (`No issues found!`, exit `0`) y pruebas enfocadas (`9/9` pass).

## Bloque 3 — Visualización Nativa en Rentabilidad y Unificación de Tokens UI
- [x] Gráficos nativos con aritmética 100 % entera en `VentasPage → Rentabilidad` (`_CampaignCompositionBar` con leyenda `Flexible` sin overflow a `360 px` + `_YieldComparisonBar` comparando `TN/ha` vs. máximo y promedio de campaña).
- [x] Centralizar `AppTheme.heroGradient(context)` y usarlo en `cuadre_home_page.dart` y `cash_ledger_page.dart`.
- [x] Unificar `ApplicationStatusBadge` (delegando a `StatusBadge`) y reemplazar `_BodegaStatusBadge` por `StatusBadge`.
- [x] Quitar `SnackBarBehavior.fixed` en `application_form_sheet.dart` y reemplazar `Colors.amberAccent` en `scan_queue_sheet.dart` (`context.semanticColors.warningFg`).
- [x] Gate Bloque 3: `flutter analyze --no-pub` (`No issues found!`, exit `0`) y pruebas enfocadas (`9/9` pass).

## Bloque 4 — Pruebas de Regresión, Documentación y APK QA `v1.5.0+20`
- [x] Actualizar `pubspec.yaml` (`1.5.0+20`), `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar `test/phase13_block2_home_and_notebook_test.dart` y crear `test/release_v1_5_0_final_ux_ui_polish_test.dart`.
- [x] Gates finales secuenciales:
  - [x] `flutter analyze --no-pub` → `No issues found!`, exit `0`
  - [x] `flutter test --no-pub --reporter expanded` → `338/338 All tests passed!`, exit `0`
  - [x] `node --test server/ocr_proxy.test.mjs` → `6/6 pass`, exit `0`
  - [x] APK QA `arm64`: `build\qa\AgroHoy-qa-v1.5.0-arm64.apk` · `107902855` bytes · SHA-256 `1dc636e529e510a74045392a2302bb057966e521d6f627c08ebbd591b3288db8` (V2 Android Debug verificado con `apksigner`)
  - [x] APK QA `universal`: `build\qa\AgroHoy-qa-v1.5.0-universal.apk` · `184770586` bytes · SHA-256 `32ecd57b767a92569ecb2d75a992a7ebd3b816d3dcd2c8a3760f5becb9fd5720` (V2 Android Debug verificado con `apksigner`)
  - [x] `scripts\test-android-signing.ps1` → `8/8 PASS`, exit `0`
  - [x] `git status --short` (sin `git commit`)

## Registro de Verificación
- **Bloque 1:** `flutter analyze --no-pub` (`No issues found!`, 4.1s), `flutter test --no-pub test/compras_widget_test.dart test/application_form_widget_test.dart test/ventas_widget_test.dart test/campaign_close_e2e_test.dart` (`7/7` pass).
- **Bloque 2:** `flutter analyze --no-pub` (`No issues found!`, 3.5s), `flutter test --no-pub test/phase11_ui_widget_test.dart test/operating_costs_widget_test.dart test/ventas_widget_test.dart test/bodega_widget_test.dart test/compras_widget_test.dart` (`9/9` pass).
- **Bloque 3:** `flutter analyze --no-pub` (`No issues found!`, 3.5s). Tras detectar y corregir overflow de 16 px en la leyenda de `_CampaignCompositionBar` envolviendo el texto en `Flexible`, `flutter test --no-pub test/ventas_widget_test.dart test/theme_palette_test.dart test/phase12_field_theme_test.dart test/bodega_widget_test.dart` (`9/9` pass).
- **Bloque 4 / Cierre:**
  - `flutter analyze --no-pub` → `No issues found!` (4.1s, exit `0`).
  - `flutter test --no-pub --reporter expanded` → `338/338 All tests passed!` (51s, exit `0`).
  - `node --test server/ocr_proxy.test.mjs` → `6/6` pass (exit `0`).
  - `flutter build apk --debug --split-per-abi --no-pub` → `build\qa\AgroHoy-qa-v1.5.0-arm64.apk` (`107902855` bytes, SHA-256 `1dc636e529e510a74045392a2302bb057966e521d6f627c08ebbd591b3288db8`).
  - `flutter build apk --debug --no-pub` → `build\qa\AgroHoy-qa-v1.5.0-universal.apk` (`184770586` bytes, SHA-256 `32ecd57b767a92569ecb2d75a992a7ebd3b816d3dcd2c8a3760f5becb9fd5720`).
  - `apksigner verify --print-certs` en ambos APKs → `V2 Signer: C=US, O=Android, CN=Android Debug` (exit `0`).
  - `scripts\test-android-signing.ps1` → `8/8 PASS` (exit `0`, scratch eliminado).
