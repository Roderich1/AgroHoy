# AgroHoy Release `v1.6.1+23` — Velocidad OCR y UX de Cola

## Objetivo
Acelerar y estabilizar el gateway OCR de Gemini (`thinkingBudget: 0`, esquemas/prompts por `kind`, sanitización tolerante, reintento transitorio `429`/`503` y soporte opcional de `hints` acotados) y rediseñar `ScanQueueSheet` para ofrecer consentimiento recordado por servidor, feedback en vivo al enviar online, miniaturas en lote, resúmenes legibles sin UUIDs, errores humanos traducidos y limpieza manual del historial confirmado.

## Invariantes
- `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift).
- Cero dependencias nuevas en `pubspec.yaml` y en `server/ocr_proxy.mjs`.
- Ejecución 100 % offline (`--no-pub`).
- Sin `git commit`, sin despliegue remoto y sin secretos/keystores/API keys en repo ni APK.
- Aritmética exacta con `ScaledDecimal` / `int` / `BigInt`.
- Objetivos táctiles `>= 48 dp` y diseño responsive a `360×800` (claro y oscuro).
- `:app:verifyReleaseSigning` intacto (`8/8 PASS`).

## Bloques

### Bloque 1 — Motor Gemini Rápido, Esquemas por Tipo, Sanitización Tolerante, Reintento y `hints`
- [x] `thinkingBudget = 0` (`OCR_GEMINI_THINKING_BUDGET`) + `maxRetries = 1` / `retryDelayMs = 1200` en `createGeminiExtractor`.
- [x] `kindFieldSpec`, `buildGeminiSchema(kind)` y `buildPrompt(kind)` (conservando `untrusted` y `Bolivian`).
- [x] `normalizeModelExtraction(raw, kind)` en los extractores (manteniendo el gate estricto `isValidExtraction` en `createOcrServer`).
- [x] Validación y reenvío de `hints` opcionales en `POST /v1/scan/extract`.
- [x] Actualizar `server/README.md` y ampliar `server/ocr_proxy.test.mjs`.
- [x] Verificación: `node --test server/ocr_proxy.test.mjs` (`13/13 PASS`).

### Bloque 2 — Consentimiento Recordado por Host, Códigos de Error Precisos, Miniaturas en Lote y Limpieza de Confirmados
- [x] `consentedHosts` y `markHostConsented(host)` en `OcrSettingsStore` (`ocr_config.json`, fuera de SQLite/sync/respaldos).
- [x] `ocrConsentedHostsProvider` y `rememberOcrHostConsent` en `scan_runtime.dart`.
- [x] Ampliar `_publicErrorCodes`, agregar `getFirstPageThumbnails` y `purgeConfirmedHistory` en `ScanQueueRepository` (sin alterar `confirm`).
- [x] Verificación: `flutter analyze --no-pub` (`0 issues`) + pruebas de repositorio/workflow/integración OCR (`13/13 PASS`).

### Bloque 3 — Rediseño UX de `ScanQueueSheet`
- [x] Consentimiento recordado por host y botón contextual (`Enviar a escanear` / `Guardar en cola offline`).
- [x] Tarjeta destacada en vivo para `_activeJobId` (`Leyendo comprobante con Gemini…`, `Revisar ahora`, `Reintentar`).
- [x] `SectionHeader` + **`Limpiar confirmados`** con confirmación breve.
- [x] Tarjetas ricas con miniatura `48×48`, `StatusBadge`, resumen humano sin UUID, errores humanos y `formatKardexTimestamp`.
- [x] Verificación: `flutter analyze --no-pub` (`0 issues`) + `phase125_quick_expense_ocr_test.dart` (`ensureVisible` ajustado para tarjetas ricas en `360×800`).

### Bloque 4 — Pruebas de Regresión, Documentación y APKs QA `v1.6.1+23`
- [x] Subir `pubspec.yaml` a `version: 1.6.1+23`.
- [x] Crear `test/release_v1_6_1_ocr_speed_and_queue_ux_test.dart` (`360×800`, claro y oscuro).
- [x] `flutter analyze --no-pub`: **0 issues** (`3.9s`).
- [x] `flutter test --no-pub --reporter expanded`: **350/350 PASS** (`51s`).
- [x] `node --test server/ocr_proxy.test.mjs`: **13/13 PASS** (`288.6ms`).
- [x] APK QA `arm64`: `build\qa\AgroHoy-qa-v1.6.1-arm64.apk` · `107 993 359` bytes · SHA-256: `27fe668ffc62b01d3fd8ed7d6f2dcc05d7698cd4c6c9f6b12462f629de7f3c6f` · `apksigner verify --print-certs` OK (V2 Android Debug).
- [x] APK QA `universal`: `build\qa\AgroHoy-qa-v1.6.1-universal.apk` · `184 861 090` bytes · SHA-256: `f2d3511a0041921f7323a690e49478b05413eec1ee967648189357f9b4de78b5` · `apksigner verify --print-certs` OK (V2 Android Debug).
- [x] `scripts/test-android-signing.ps1` (`-NonInteractive`): **8/8 PASS** (scratch eliminado en `finally`).
- [x] Actualizar `README.md`, `doc/GUIA_PRUEBA_APP.md` y este archivo con métricas finales.
