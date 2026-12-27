# AgroHoy Release `v1.8.1+29` — Copiloto de Campaña

## Estado
- **Esquema Drift:** `AppDatabase.currentSchemaVersion = 12` (sin cambios)
- **Dependencias nuevas (`pubspec.yaml` / Gradle / `server/ocr_proxy.mjs`):** `0`
- **Modo:** 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto
- **Firma release:** `:app:verifyReleaseSigning` intacto (`8/8 PASS`)

## Bloques

### Bloque 1 — Endpoint `POST /v1/assistant/ask` en `server/ocr_proxy.mjs`
- [x] Constantes, `buildAssistantPrompt`, `geminiAssistantSchema`, `normalizeAssistantAnswer`, `isValidAssistantAnswer`
- [x] `createGeminiAssistant` (reintento `429`/`503`, filtro `thought`, `x-goog-api-key`, sin fugas)
- [x] Ruta `POST /v1/assistant/ask` (`401`, `400`, `413`, `501`, `200`, `no-store`) y `assistant: true` condicional en `GET /v1/health`
- [x] Arranque CLI Gemini + actualización de `server/README.md` y pruebas en `server/ocr_proxy.test.mjs` (**17/17 PASS**)

### Bloque 2 — `CampaignSnapshotBuilder` Determinista y Transporte HTTP
- [x] `lib/features/asistente/domain/campaign_assistant_models.dart`
- [x] `lib/features/asistente/data/campaign_snapshot_builder.dart` (solo consultas one-shot, cero `double`)
- [x] `HttpInvoiceScannerService.askAssistant` en `lib/features/ocr/data/http_invoice_scanner_service.dart`
- [x] `lib/features/asistente/presentation/campaign_assistant_providers.dart`

### Bloque 3 — Hoja `CampaignAssistantSheet` y Acceso desde `Hoy`
- [x] Helper público `showOcrConnectionDialog` en `lib/features/ocr/presentation/scan_queue_sheet.dart`
- [x] `lib/features/asistente/presentation/campaign_assistant_sheet.dart` (modo conectado + chips + voz + resumen offline)
- [x] Ítem `Pregúntale a AgroHoy` en `GroupedMenuCard` de `cuadre_home_page.dart`

### Bloque 4 — Pruebas, Documentación y APKs QA `v1.8.1+29`
- [x] Bump `pubspec.yaml` a `version: 1.8.1+29`
- [x] `test/release_v1_8_1_campaign_copilot_test.dart` (`360×800`, claro y oscuro) — **4/4 PASS** (`1s`)
- [x] `flutter analyze --no-pub` — `No issues found! (ran in 3.9s)`
- [x] `flutter test --no-pub --reporter expanded` — **395/395 PASS** (`52s`)
- [x] `node --test server/ocr_proxy.test.mjs` — **17/17 PASS** (`281.1738ms`)
- [x] `flutter build apk --debug --split-per-abi --no-pub` (`38.9s`) + `flutter build apk --debug --no-pub` (`18.0s`)
- [x] Copia a `build/qa/` y verificación `apksigner verify --print-certs` (V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build/qa/AgroHoy-qa-v1.8.1-arm64.apk` · `109 830 389` bytes · SHA-256 `f15d0097a406ac74d75c6181267227b8665e45a73f468935a083260b8779f03c`
  - `build/qa/AgroHoy-qa-v1.8.1-universal.apk` · `186 698 120` bytes · SHA-256 `b6255108dfb44158c0ac7206e8c12158151612946ac0c386d1277ad9bb91d146`
- [x] `scripts/test-android-signing.ps1` (`-GradleHome`, `-JavaHome`, `-ScratchDirectory`) — **8/8 PASS** (`42s`)
- [x] Actualizar `README.md`, `server/README.md`, `doc/GUIA_PRUEBA_APP.md` y este archivo
