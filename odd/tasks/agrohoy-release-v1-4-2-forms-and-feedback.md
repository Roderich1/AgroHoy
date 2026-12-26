# AgroHoy Release `v1.4.2+19` — Forms & Feedback

## Restricciones obligatorias
- **100% offline (`--no-pub`)**, **sin `git commit`**, **sin despliegue remoto**, **sin secretos/keystores**.
- Mantener `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift) y **0 dependencias nuevas** en `pubspec.yaml`.
- Aritmética exacta con `ScaledDecimal` / `int` / `BigInt` (cero `double` en lógica monetaria, pesos o rendimientos).
- Objetivos táctiles `>= 48 dp`, cero overflows a `360×800` en modo claro y oscuro, y `:app:verifyReleaseSigning` intacto.
- Comandos Flutter/Gradle estrictamente secuenciales en Windows PowerShell 5.1.

## Bloque 1 — `SaleLiquidationFormSheet`: Viajes Compactos + Hoja Editora + Barra Fija de Auditoría
- [x] Crear `lib/features/ventas/presentation/sale_trip_editor_sheet.dart` (`SaleTripDraftData`, `showSaleTripEditorSheet`, `Guardar y agregar otro`, auditoría instantánea de balanza y `+ Más detalles`).
- [x] Refactorizar `sale_liquidation_form_sheet.dart` con cabecera progresiva, cards compactas de viaje, `Agregar viaje` / `Agregar ajuste` y barra fija inferior de auditoría con rendimiento `TN/ha` (`ScaledDecimal.formatYieldTonnesPerHa`).

## Bloque 2 — Formularios Progresivos en Costos Operativos y Caja Común
- [x] `operating_cost_form_sheet.dart`: `initialKind`/`initialDieselDeductionCents`, mover `Descuento de diésel (Bs, opcional)` / referencia / base de reparto / productores a `+ Más detalles` y franja de resumen neto en vivo.
- [x] `cash_movement_form_sheet.dart`: `initialCategory`/`initialWithheldCents`, mover `Retención RC-IVA (Bs, opcional)` + `Estimar 13% RC-IVA` a `+ Más detalles` y franja de resumen bruto/retención/neto en vivo.

## Bloque 3 — Confirmaciones Accionables (`Ver`) y Micro-feedback Háptico
- [x] Crear `lib/core/widgets/field_feedback.dart` (`triggerSuccessHaptic`, `triggerWarningHaptic`) y conectarlo en guardados, anulaciones y descartes.
- [x] Agregar `SnackBarAction('Ver')` en `showApplicationForm`, `showPurchaseFormSheet` (con `ComprasRepository.getPurchaseNoteSummary` one-shot y sin `discardResult`/`popResult` `bool` obsoletos) y `showSaleLiquidationFormSheet` usando `rootNavigator` seguro (`mounted` verificado antes de `.context`).

## Bloque 4 — Pruebas, Documentación y APK QA `v1.4.2+19`
- [x] Actualizar `test/ventas_widget_test.dart` y `test/phase11_ui_widget_test.dart`.
- [x] Crear `test/release_v1_4_2_forms_and_feedback_test.dart` (`360×800`, claro y oscuro).
- [x] Actualizar `pubspec.yaml` (`1.4.2+19`), `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Ejecutar `flutter analyze --no-pub` (`0 issues`).
- [x] Ejecutar `flutter test --no-pub --reporter expanded` (todo en verde).
- [x] Ejecutar `node --test server/ocr_proxy.test.mjs` (`6/6`).
- [x] Compilar `flutter build apk --debug --split-per-abi --no-pub` y `flutter build apk --debug --no-pub`.
- [x] Publicar y verificar `build/qa/AgroHoy-qa-v1.4.2-arm64.apk` y `build/qa/AgroHoy-qa-v1.4.2-universal.apk` con `apksigner` y SHA-256.
- [x] Registrar tamaños, SHA-256 y conteo final de pruebas en `doc/GUIA_PRUEBA_APP.md` y `README.md`.
- [x] Ejecutar `scripts/test-android-signing.ps1` (`8/8 PASS`).
- [x] Verificar `git status --short` (sin `git commit`).

## Registro de cierre
- `flutter analyze --no-pub`: exit `0`, `No issues found! (ran in 3.4s)`.
- `flutter test --no-pub --reporter expanded`: exit `0`, `00:53 +334: All tests passed!`.
- `node --test server/ocr_proxy.test.mjs`: exit `0`, `tests 6, suites 0, pass 6, fail 0`.
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0` (`34.7s`).
- `flutter build apk --debug --no-pub`: exit `0` (`18.0s`).
- `build\qa\AgroHoy-qa-v1.4.2-arm64.apk`: `107848179` bytes, SHA-256 `759735011cf61d251e6d8b56069b12af0a40ea0c57eabed2faf7278a5146519d` (`apksigner verify --print-certs`: V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `build\qa\AgroHoy-qa-v1.4.2-universal.apk`: `184715910` bytes, SHA-256 `8136e9eb1983c59b227f8849eb0d694a3c24db298798aaee6ed25bd5485149d2` (`apksigner verify --print-certs`: V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `scripts\test-android-signing.ps1`: exit `0`, `8/8 PASS` (scratch temporal eliminado en `finally`).
