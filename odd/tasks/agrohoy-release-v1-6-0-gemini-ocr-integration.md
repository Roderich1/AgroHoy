# AgroHoy Release `v1.6.0+22` — Integración OCR con Gemini

## Objetivo
Conectar la capa OCR existente (cola offline + revisión manual obligatoria + contratos JSON estrictos) con **Gemini (`gemini-2.5-flash`)** de forma nativa sin dependencias externas en Node.js ni Dart, añadir verificación de salud `/v1/health`, persistencia local opt-in del token de operador (fuera de SQLite/respaldos/nube), persistencia directa de fotos escaneadas, auto-emparejamiento conservador de proveedor/producto/lote y bandeja unificada de revisión en `Hoy`.

## Invariantes
- `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift).
- Cero dependencias nuevas en `pubspec.yaml` y en `server/ocr_proxy.mjs`.
- Ejecución 100 % offline (`--no-pub`).
- Sin `git commit`, sin despliegue remoto y sin secretos/keystores/API keys en repo ni APK.
- Aritmética exacta con `ScaledDecimal` / `int` / `BigInt`.
- Objetivos táctiles `>= 48 dp` y diseño responsive a `360×800` (claro y oscuro).
- `:app:verifyReleaseSigning` intacto (`8/8 PASS`).

## Bloques

### Bloque 1 — Gateway OCR Multi-Proveedor con Gemini Nativo + `GET /v1/health`
- [x] Enriquecer `prompt` con contexto agrícola boliviano manteniendo todas las reglas de seguridad.
- [x] Definir `geminiExtractionSchema` compatible con OpenAPI 3.0 (sin `additionalProperties`, sin tipos unión array).
- [x] Exportar `createGeminiExtractor` usando `x-goog-api-key`, `inlineData` y filtrado de partes `thought`.
- [x] Agregar `GET /v1/health` autenticado en `createOcrServer`.
- [x] Selección CLI por `OCR_PROVIDER`, `OCR_HOST`, `PORT` / `OCR_PORT`.
- [x] Actualizar `server/README.md` y ampliar `server/ocr_proxy.test.mjs`.
- [x] Verificación: `node --test server/ocr_proxy.test.mjs` (`9/9 PASS`).

### Bloque 2 — `checkHealth()`, `OcrSettingsStore` Opt-In y Persistencia Directa de Fotos
- [x] `OcrHealthStatus` + `checkHealth()` en `HttpInvoiceScannerService`.
- [x] `OcrSettingsStore` (`<supportDir>/ocr_config.json`, fuera de SQLite/Sync/Backups).
- [x] Cablear carga/guardado/borrado en `scan_runtime.dart` + `ocrTestConnectionProvider` + `scanPhotoFileProcessorProvider`.
- [x] Actualizar `_OcrConnectionDialog` con `Recordar token en este teléfono` y botón `Probar conexión`.
- [x] Agregar `persistJpegBytes(Uint8List)` en `PurchasePhotoStore` y `SalePhotoStore` y cablear en formularios.
- [x] Verificación: `flutter analyze --no-pub` (`0 issues`) + pruebas OCR enfocadas (`10/10 PASS`).

### Bloque 3 — Auto-Emparejamiento Inteligente, Bandeja Unificada en `Hoy` y Nuevos Puntos de Entrada
- [x] Auto-emparejamiento post-frame único y conservador de proveedor/productos en `PurchaseFormSheet` (score `>= 80`, margen `>= 10`, respeta ediciones manuales y `DirtyFormGuard`).
- [x] `_matchPlotForScannedProducer` y botón `Escanear boleta con foto` en `SaleLiquidationFormSheet`.
- [x] Parámetro `openScans` en `/inicio/ventas` -> `VentasPage`.
- [x] `_pendingReviewScansProvider` y selector agrupado en `CuadreHomePage` (navegación directa si todos son del mismo tipo).
- [x] Acción `Escanear foto` en `FieldNotesInboxPage` para apuntes con foto local.
- [x] Verificación: `flutter analyze --no-pub` (`0 issues`) + pruebas OCR/navegación (actualizado label en `phase125_quick_expense_ocr_test.dart`).

### Bloque 4 — Pruebas de Regresión, Documentación y APKs QA `v1.6.0+22`
- [x] Subir `pubspec.yaml` a `version: 1.6.0+22`.
- [x] Crear `test/release_v1_6_0_gemini_ocr_integration_test.dart` (`360×800`, 6/6 pruebas aisladas en verde).
- [x] `flutter analyze --no-pub`: `0 issues` (`3.4s`).
- [x] `flutter test --no-pub --reporter expanded`: **346/346 PASS** (`1m15s`).
- [x] `node --test server/ocr_proxy.test.mjs`: **9/9 PASS** (`234.6ms`).
- [x] APK QA `arm64`: `build\qa\AgroHoy-qa-v1.6.0-arm64.apk` · `107 973 835` bytes · SHA-256: `751fbe8fb15b3f44b72c06ff7c03b7c08a9c55daae56d7a7fde492cad6e4026e` · `apksigner verify --print-certs` OK (V2 Android Debug).
- [x] APK QA `universal`: `build\qa\AgroHoy-qa-v1.6.0-universal.apk` · `184 841 566` bytes · SHA-256: `f8c6e0732b72be4bf65334747595cd166c65e0beb7cd542555b798b17dcaa0fc` · `apksigner verify --print-certs` OK (V2 Android Debug).
- [x] `scripts\test-android-signing.ps1`: **8/8 PASS** (scratch eliminado en `finally`).
- [x] Actualizar `README.md`, `doc/GUIA_PRUEBA_APP.md` y este archivo con métricas finales.
