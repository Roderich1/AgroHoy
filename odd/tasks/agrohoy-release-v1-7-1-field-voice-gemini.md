# AgroHoy Release `v1.7.1+26` — Notas de Voz de Campo con MediaRecorder + Gemini Audio + Cola Offline

- **Versión:** `1.7.1+26`
- **Esquema local Drift:** `v12` (sin cambios)
- **Dependencias nuevas:** `0` (`pubspec.yaml` y `server/ocr_proxy.mjs`)
- **Modo:** Dart/Flutter `--no-pub`, sin `git commit`, sin despliegues remotos, `:app:verifyReleaseSigning` intacto.

## Bloque 1 — Endpoint `POST /v1/voice/extract` con Gemini Audio Nativo (`server/ocr_proxy.mjs`)
- [x] `voiceIntents`, `voiceFieldKeys`, `maxAudioBytes` (2 MiB), `allowedAudioMimeTypes` y validación de cabecera mágica.
- [x] `buildVoicePrompt(referenceDate)`, `geminiVoiceSchema`, `normalizeVoiceExtraction(raw)`, `isValidVoiceExtraction(value)`.
- [x] `createGeminiVoiceExtractor(...)` y ruta `POST /v1/voice/extract` en `createOcrServer` (+ `voice: true` en `/v1/health` solo cuando `extractVoice` existe).
- [x] Arranque CLI conecta `createGeminiVoiceExtractor` cuando `provider === 'gemini'`.
- [x] Actualizar `server/README.md` y ampliar `server/ocr_proxy.test.mjs`.
- [x] Gate Bloque 1 (`node --test server/ocr_proxy.test.mjs`: **15/15 PASS**).

## Bloque 2 — Grabador Nativo Android (`MediaRecorder`) y Transporte + Cola Offline de Voz
- [x] Permiso `RECORD_AUDIO` en `AndroidManifest.xml` y métodos `startVoiceRecording`/`stopVoiceRecording`/`cancelVoiceRecording` en `MainActivity.kt`.
- [x] `RecordedVoiceClip`, `VoiceRecorderUnavailableException`, `VoicePermissionDeniedException` y métodos de voz en `FieldPlatformBridge`.
- [x] `VoiceExtraction`, `HttpInvoiceScannerService.extractVoice`, `VoiceNoteQueueStore` (`<supportDir>/voice_notes/`), `voice_note_runtime.dart` y conexión en `lib/main.dart`.
- [x] Gate Bloque 2 (`flutter analyze --no-pub`: 0 issues; `http_invoice_scanner_service_test.dart` + `release_v1_7_0_android_field_tech_test.dart`: **13/13 PASS**).

## Bloque 3 — UX de Voz en `QuickNoteSheet`, `FieldNotesInboxPage` y `Hoy`
- [x] Grabación/transcripción/cola offline y salto sugerido sin autoguardado en `QuickNoteSheet`.
- [x] Sección `Notas de voz` en `FieldNotesInboxPage` (invisible cuando vacía).
- [x] Alerta en `CuadreHomePage._PendingInboxSection`.
- [x] Gate Bloque 3 (`flutter analyze --no-pub`: 0 issues; `phase13_block2_home_and_notebook_test.dart` + `release_v1_4_0_ux_safety_and_context_test.dart` + `release_v1_4_1_ux_field_speed_test.dart`: **12/12 PASS**).

## Bloque 4 — Pruebas de Regresión, Documentación y APK QA `v1.7.1`
- [x] Bump `pubspec.yaml` a `version: 1.7.1+26`.
- [x] Crear `test/release_v1_7_1_field_voice_gemini_test.dart` (`360×800`, claro y oscuro) — **6/6 PASS**.
- [x] `flutter analyze --no-pub` — `No issues found!` (`exit 0`, `4.2s`).
- [x] `flutter test --no-pub --reporter expanded` — **373/373 PASS** (`exit 0`, `53s`).
- [x] `node --test server/ocr_proxy.test.mjs` — **15/15 PASS** (`exit 0`, `315.6897ms`).
- [x] APKs QA verificados con `apksigner verify --print-certs` (V2 Android Debug):
  - `build/qa/AgroHoy-qa-v1.7.1-arm64.apk`: `109 690 995` bytes · SHA-256: `65247f78595921cb75ec0c67cd8aee374f1f199f6aade8317cd2be91394de513`
  - `build/qa/AgroHoy-qa-v1.7.1-universal.apk`: `186 558 726` bytes · SHA-256: `d0f05a28c4e209cf0a5296c21623c8d9cfeecab5e7a3e879004a35bade4b7490`
- [x] `scripts/test-android-signing.ps1` (`-NonInteractive`) — **8/8 PASS**.
- [x] Actualizar `README.md`, `server/README.md` y `doc/GUIA_PRUEBA_APP.md`.
