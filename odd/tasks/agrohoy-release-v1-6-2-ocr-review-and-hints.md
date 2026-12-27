# AgroHoy Release `v1.6.2+24` — Revisión OCR, Foto en Pantalla Completa y `hints` de Campaña

- **Versión:** `1.6.2+24`
- **Esquema local Drift:** `v12` (sin cambios)
- **Dependencias nuevas:** `0` (Dart y Node.js)
- **Modo:** 100 % offline (`--no-pub`), sin `git commit`, sin despliegues remotos, sin secretos en repositorio ni APK.

## Bloque 1 — Envío Automático de `hints` de Campaña al Gateway OCR
- [x] Modelo inmutable `ScanExtractionHints` con `isEmpty` y `toSanitizedJson()` (`<= 120` elementos/lista, `<= 80` chars, sin caracteres de control `[\u0000-\u001F\u007F]`, deduplicado insensible a mayúsculas, omisión de claves vacías).
- [x] Parámetro opcional `ScanExtractionHints? hints` en `HttpInvoiceScannerService.extract(...)` (retrocompatible; incluye `'hints'` en JSON solo si no es vacío).
- [x] Soporte opcional `loadHints` / `extractWithHints` retrocompatible en `ScanQueueProcessor` (fallback silencioso a `null` si falla).
- [x] Helper testeable `buildCampaignOcrHints(AppDatabase db, {required String campaignId, required String kind})` usando `fecha_movimiento` en `movimientos_kardex` y conexión en `scanRuntimeProvider`.
- [x] Gate Bloque 1 (`flutter analyze --no-pub`: 0 issues; `flutter test --no-pub test/http_invoice_scanner_service_test.dart test/scan_queue_workflow_test.dart`: 8/8 PASS).

## Bloque 2 — Visor Fullscreen Multi-Página y Botón Fijo `Ver foto` en Formularios
- [x] `showMemoryPhotoViewerDialog` en `lib/core/widgets/photo_viewer_dialog.dart` con zoom (`InteractiveViewer` `0.8x–4.5x`), navegación multi-página (`Página X / N`), reinicio de zoom y cierre `48×48`.
- [x] Tap directo + botón `Icons.fullscreen_rounded` (`>= 48×48`) en `ScanPhotoViewer`.
- [x] Parámetro opcional `headerAction` en `FormSheetScaffold`.
- [x] Botón fijo `Ver foto` en cabecera de `PurchaseFormSheet`, `SaleLiquidationFormSheet`, `OperatingCostFormSheet` y `CashMovementFormSheet` cuando `scanReview?.pages.isNotEmpty == true`.
- [x] Gate Bloque 2 (`flutter analyze --no-pub`: 0 issues; `flutter test --no-pub test/scan_queue_widget_test.dart test/phase125_quick_expense_ocr_test.dart`: 9/9 PASS).

## Bloque 3 — Revisión Asistida por Línea/Viaje, Aprendizaje Inteligente de Alias y Pulido de `_CropDialog`
- [x] Helper `ScanReviewEvidence.lineWarnings(extraction, lineIndex)`.
- [x] `PurchaseItemDraftData`: `readSubtotalText` y `ocrWarnings` + resaltado ámbar y chip `'Guardar alias'` en `_CompactPurchaseLineCard`.
- [x] `PurchaseItemEditorSheet`: pre-activación inteligente de `_saveAlias = true` al elegir manualmente un producto cuyo nombre canónico y alias existentes (`watchCatalogo(query: '')`) no coinciden con `_readName` normalizado; limpieza de `ocrWarnings` al guardar.
- [x] `SaleTripDraftData`: `ocrWarnings` + resaltado ámbar en `_CompactTripCard` y limpieza al editar/guardar en `SaleTripEditorSheet`.
- [x] `_CropDialog`: zonas táctiles de esquinas `48×48` de alto contraste, botón `Restablecer bordes` y helper `@visibleForTesting showScanCropDialog`.
- [x] Gate Bloque 3 (`flutter analyze --no-pub`: 0 issues; tests enfocados de compras, ventas y OCR: 15/15 PASS).

## Bloque 4 — Pruebas de Regresión, Documentación y APK QA `v1.6.2`
- [x] Bump `pubspec.yaml` a `version: 1.6.2+24`.
- [x] Crear `test/release_v1_6_2_ocr_review_and_hints_test.dart` (`360×800`, claro y oscuro) — **10/10 PASS**.
- [x] `flutter analyze --no-pub` — `No issues found!` (`exit 0`, `3.4s`).
- [x] `flutter test --no-pub --reporter expanded` — **360/360 PASS** (`exit 0`, `50s`).
- [x] `node --test server/ocr_proxy.test.mjs` — **13/13 PASS** (`exit 0`, `284ms`).
- [x] APKs QA verificados con `apksigner verify --print-certs` (V2 Android Debug):
  - `build/qa/AgroHoy-qa-v1.6.2-arm64.apk`: `108 018 643` bytes · SHA-256: `3c101594ebf91ee4d5c08e50a917b0cedc9aa855a2c21046a5d538062c383a35`
  - `build/qa/AgroHoy-qa-v1.6.2-universal.apk`: `184 886 374` bytes · SHA-256: `c55cf1f8a042869fcaefe7ec2c984fe1dabd6bfa4a590dec4e3530a4cf00848e`
- [x] `scripts/test-android-signing.ps1` (`-NonInteractive`) — **8/8 PASS**.
- [x] Actualizar `README.md` y `doc/GUIA_PRUEBA_APP.md`.
