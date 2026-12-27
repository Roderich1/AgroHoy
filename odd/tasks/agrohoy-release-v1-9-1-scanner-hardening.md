# AgroHoy Release `v1.9.1+31` — Blindaje del Escáner OCR (Fase 2)

## Estado
- **Esquema Drift:** `AppDatabase.currentSchemaVersion = 12` (sin cambios)
- **Dependencias nuevas (`pubspec.yaml` / Gradle / `server/ocr_proxy.mjs`):** `0`
- **Modo:** 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto
- **Firma release:** `:app:verifyReleaseSigning` intacto (**8/8 PASS**)

## Bloques

### Bloque 1 — Modo Alta Precisión y Rescate Automático (`server/ocr_proxy.mjs`)
- [x] Parámetro opcional booleano `highPrecision` en `POST /v1/scan/extract` (`400` si no es boolean)
- [x] `highPrecisionThinkingBudget = 1024` (`OCR_GEMINI_HIGH_PRECISION_BUDGET`) + rescate automático 1 vez ante `422 invalid_extraction` cuando `thinkingBudget === 0 && !highPrecision`
- [x] Refinar `buildPrompt('purchase')` (`unitPrice` vs `subtotal`, USD vs Bs, descuentos/entregas)
- [x] Mantener intactos `defaultThinkingBudgetForModel(model)` y `fieldViolations` logging
- [x] Actualizar `server/README.md` y ampliar `server/ocr_proxy.test.mjs` (**20/20 PASS**)

### Bloque 2 — `ScanImageProcessor` (`2048 px` / `64 MP`), Picker y Limpieza Nativa Android
- [x] Subir `maxLongSide` a `2048` y tope de píxeles a `64_000_000` (manteniendo `<= 8192` por lado y `maxOutputBytes = 1000000`)
- [x] Actualizar `test/scan_image_processor_test.dart` (`2600×1950` → `(2048, 1536)`) — **4/4 PASS**
- [x] Downscale nativo en `ImagePicker` (`maxWidth: 2400`, `maxHeight: 2400`, `imageQuality: 92`)
- [x] Agregar `cleanupStaleCacheFiles()` (>24 h en hilo de fondo) en `MainActivity.kt`

### Bloque 3 — UX `ScanQueueSheet`, Aceleradores `PurchaseFormSheet` y Limpieza
- [x] `highPrecision` en `HttpInvoiceScannerService`, `ScanQueueProcessor` y `highPrecisionScanJobsProvider`
- [x] Preview fullscreen, reordenar páginas (`Subir página` / `Bajar página`), chip `Alta precisión` y recuperación de `ERROR` (`Reintentar`, `Alta precisión`, `Editar fotos`) en `ScanQueueSheet`
- [x] `Todos recibidos` / `Todos por recoger` y chip `Usar total USD × TC` en `PurchaseFormSheet`
- [x] Eliminar `lib/features/ocr/presentation/ocr_review_sheet.dart` y `lib/features/ocr/presentation/ocr_providers.dart` + limpiar `test/ocr_and_sync_widget_test.dart`

### Bloque 4 — Pruebas, Documentación y APKs QA `v1.9.1+31`
- [x] Actualizar `pubspec.yaml` (`1.9.1+31`), `README.md`, `server/README.md` y `doc/GUIA_PRUEBA_APP.md`
- [x] Crear `test/release_v1_9_1_scanner_hardening_test.dart` (`360×800`, claro y oscuro) — **4/4 PASS** (`5s`)
- [x] `flutter analyze --no-pub` — `No issues found! (ran in 25.2s)` (`exit 0`)
- [x] `flutter test --no-pub` — **401/401 All tests passed!** (`exit 0`, `57s`)
- [x] `node --test server/ocr_proxy.test.mjs` — **20/20 PASS** (`exit 0`, `322.5218ms`)
- [x] `flutter build apk --debug --split-per-abi --no-pub` (`45.2s`) + `flutter build apk --debug --no-pub` (`4.6s`)
- [x] Copia y verificación `apksigner verify --print-certs` (V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build/qa/AgroHoy-qa-v1.9.1-arm64.apk` · `109 922 657` bytes · SHA-256 `a22b6339166520b9d82dbaca88c1e1bfcd013f74797728b06713e554c852e08f`
  - `build/qa/AgroHoy-qa-v1.9.1-universal.apk` · `186 790 388` bytes · SHA-256 `0aea0f232e3230875ec55d79cb2853580b7825e39624c34dcd448f35d12322df`
- [x] `scripts/test-android-signing.ps1` (`-GradleHome` cached 9.3.1, `-JavaHome jdk-21.0.10`) — **8/8 PASS** (`exit 0`)
