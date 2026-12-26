# AgroHoy Release `v1.4.1+18` — UX Field Speed

## Restricciones obligatorias
- **100% offline (`--no-pub`)**, **sin `git commit`**, **sin despliegue remoto**, **sin secretos/keystores**.
- Mantener `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift) y **0 dependencias nuevas** en `pubspec.yaml`.
- Aritmética exacta con `ScaledDecimal` / `int` / `BigInt` (cero `double` en lógica monetaria o cantidades).
- Objetivos táctiles `>= 48 dp`, cero overflows a `360×800` en modo claro y oscuro, y `:app:verifyReleaseSigning` intacto.
- Comandos Flutter/Gradle estrictamente secuenciales en Windows PowerShell 5.1.

## Bloque 1 — Stock en Vivo y Productos Recientes en el Punto de Decisión
- [x] `inventario_repository.dart` (`watchRecentCampaignProductIds`) y `bodega_providers.dart` (`recentCampaignProductIdsProvider`).
- [x] `product_picker_sheet.dart`: parámetro opcional `campaignId`, badge `Disp: X` / `Sin stock` y franja horizontal `Usados recientemente`.
- [x] Conectar `campaignId` en `ApplicationItemEditorSheet`, `SeedTreatmentItemEditorSheet`, `CloneApplicationSheet`, `PurchaseItemEditorSheet`, `PurchaseDetailSheet` e `InitialBalanceFormSheet`.
- [x] Indicador de stock en vivo con `_stockCheckSeq` en `ApplicationItemEditorSheet` y `SeedTreatmentItemEditorSheet` (widget compartido `LiveStockAvailabilityBanner` en `application_ui.dart`).

## Bloque 2 — Aceleradores de Carga en Compras (`Último TC`, `Usar calculado`, `Repetir nota`)
- [x] `compras_repository.dart`: `latestUsdExchangeRate(campaignId)`.
- [x] `purchase_form_sheet.dart`: `PurchaseRepeatTemplate`, `PurchaseRepeatItemTemplate`, `repeatFrom`, precarga silenciosa de último TC (`isDirty == false`) y botón `Usar calculado`.
- [x] `purchase_detail_sheet.dart`: acción `Repetir nota` (`>= 48 dp`) que cierra el detalle y abre `showPurchaseFormSheet(..., repeatFrom: template)`.

## Bloque 3 — Apuntes → Fumigada + `Actividad reciente` en `Hoy`
- [x] `application_form_sheet.dart`: parámetros opcionales `initialDate` y `initialNotes` con línea base de `DirtyFormGuard`.
- [x] `field_notes_inbox_page.dart`: botón `Fumigada`, archivado al guardar y `SnackBar` de `5 s` con `Deshacer`.
- [x] `grouped_menu_card.dart`: truncado seguro `maxLines: 1, overflow: TextOverflow.ellipsis`.
- [x] `cuadre_home_page.dart`: `_RecentActivitySection` (últimos 4 registros ordenados con navegación directa a detalle).

## Bloque 4 — Pruebas, Documentación y APK QA `v1.4.1+18`
- [x] Actualizar `pubspec.yaml` a `1.4.1+18`, `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Crear `test/release_v1_4_1_ux_field_speed_test.dart` (`360×800`).
- [x] Ejecutar `flutter analyze --no-pub` (`0 issues`).
- [x] Ejecutar `flutter test --no-pub --reporter expanded` (todo en verde).
- [x] Ejecutar `node --test server/ocr_proxy.test.mjs` (`6/6`).
- [x] Compilar `flutter build apk --debug --split-per-abi --no-pub` y `flutter build apk --debug --no-pub`.
- [x] Publicar y verificar `build/qa/AgroHoy-qa-v1.4.1-arm64.apk` y `build/qa/AgroHoy-qa-v1.4.1-universal.apk` con `apksigner` y SHA-256.
- [x] Registrar tamaños, SHA-256 y conteo final de pruebas en `doc/GUIA_PRUEBA_APP.md` y `README.md`.
- [x] Ejecutar `scripts/test-android-signing.ps1` (`8/8 PASS`).
- [x] Verificar `git status --short` (sin `git commit`).

## Registro de cierre
- `flutter analyze --no-pub`: exit `0`, `No issues found! (ran in 3.5s)`.
- `flutter test --no-pub --reporter expanded test/release_v1_4_1_ux_field_speed_test.dart`: exit `0`, `00:03 +5: All tests passed!`.
- `flutter test --no-pub --reporter expanded`: exit `0`, `00:52 +331: All tests passed!`.
- `node --test server/ocr_proxy.test.mjs`: exit `0`, `tests 6, pass 6, fail 0`.
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0` (`34.7s`).
- `flutter build apk --debug --no-pub`: exit `0` (`15.3s`).
- `build\qa\AgroHoy-qa-v1.4.1-arm64.apk`: `107812307` bytes, SHA-256 `c46bcd750ef498c628962e6d5435016797401781bbc08199c87521912220987e` (`apksigner verify --print-certs`: V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `build\qa\AgroHoy-qa-v1.4.1-universal.apk`: `184680034` bytes, SHA-256 `5bfc558dca0985972804a34aad05edd10e9b6891bb7415d48b933e2b21ad1d57` (`apksigner verify --print-certs`: V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`).
- `scripts\test-android-signing.ps1`: exit `0`, `8/8 PASS` (scratch temporal eliminado en `finally`).
