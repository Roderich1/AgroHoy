# AgroHoy Release `v1.7.0+25` — Android Field Tech (WhatsApp Share, ML Kit Scanner, App Shortcuts y Red Reactiva)

- **Versión:** `1.7.0+25`
- **Esquema local Drift:** `v12` (sin cambios)
- **Dependencias nuevas en `pubspec.yaml`:** `0`
- **Dependencia nativa Android:** `com.google.android.gms:play-services-mlkit-document-scanner:16.0.0-beta1`
- **Modo:** Dart/Flutter `--no-pub`, sin `git commit`, sin despliegues remotos, `:app:verifyReleaseSigning` intacto.

## Bloque 1 — Capa Nativa Android
- [x] Dependencia `play-services-mlkit-document-scanner:16.0.0-beta1` en `android/app/build.gradle.kts`.
- [x] `ACCESS_NETWORK_STATE`, intent filters `ACTION_SEND`/`ACTION_SEND_MULTIPLE` (`image/*`) y metadata de shortcuts en `AndroidManifest.xml`.
- [x] `res/values/strings.xml` y `res/xml/shortcuts.xml` (`scan_purchase`, `quick_note`, `new_application`).
- [x] Puente `dev.agrohoy.agrohoy/field_platform` en `MainActivity.kt` (imágenes compartidas a `cacheDir/shared_incoming`, App Shortcuts, `ConnectivityManager.NetworkCallback` con debounce, y escáner ML Kit `scanDocument` con `scanned_docs`).

## Bloque 2 — Puente Flutter Testeable, Red Reactiva y Escáner ML Kit en `ScanQueueSheet`
- [x] `lib/core/platform/field_platform_bridge.dart` (`FieldPlatformBridge`, `MethodChannelFieldPlatformBridge`, `fieldPlatformBridgeProvider`).
- [x] `scanRuntimeProvider` suscrito a `onNetworkAvailable` + `releasePendingBackoff()` en `ScanQueueRepository` + `documentScannerProvider` y `scanHttpClientProvider`.
- [x] Botón `Escanear documento` en `ScanQueueSheet` con deduplicación, limpieza best-effort y fallback automático a cámara ante `DocumentScannerUnavailableException`.
- [x] Gate Bloque 2 (`flutter analyze --no-pub`: 0 issues; `scan_queue_widget_test.dart` + `phase125_quick_expense_ocr_test.dart`: 9/9 PASS).

## Bloque 3 — Flujo WhatsApp → AgroHoy (`IncomingShareSheet`) y Despacho de App Shortcuts
- [x] `initialPhotoPath` opcional y vista previa en `QuickNoteSheet`.
- [x] `lib/features/ocr/presentation/incoming_share_sheet.dart` (`showIncomingShareSheet`, `resolveOpenCampaign`).
- [x] `AppShell` como `ConsumerStatefulWidget` coordinando eventos iniciales y en vivo (serializados) para imágenes compartidas y App Shortcuts.
- [x] Gate Bloque 3 (`flutter analyze --no-pub`: 0 issues; `widget_test.dart` + `scan_queue_widget_test.dart`: 4/4 PASS).

## Bloque 4 — Pruebas de Regresión, Documentación y APK QA `v1.7.0`
- [x] Bump `pubspec.yaml` a `version: 1.7.0+25`.
- [x] Crear `test/release_v1_7_0_android_field_tech_test.dart` (`360×800`, claro y oscuro) — **7/7 PASS**.
- [x] `flutter analyze --no-pub` — `No issues found!` (`exit 0`, `3.4s`).
- [x] `flutter test --no-pub --reporter expanded` — **367/367 PASS** (`exit 0`, `48s`).
- [x] `node --test server/ocr_proxy.test.mjs` — **13/13 PASS** (`exit 0`, `284.9979ms`).
- [x] APKs QA verificados con `apksigner verify --print-certs` (V2 Android Debug):
  - `build/qa/AgroHoy-qa-v1.7.0-arm64.apk`: `109 642 055` bytes · SHA-256: `f7cc079d14e69da4a9a709e9f3d0e39a62b067c74f660674a74fb0035cb5cde9`
  - `build/qa/AgroHoy-qa-v1.7.0-universal.apk`: `186 509 782` bytes · SHA-256: `6ffd906466e5126644cff337c5bbbe81e54f0b6cb91aea0383c53384f4814a11`
- [x] `scripts/test-android-signing.ps1` (`-NonInteractive`) — **8/8 PASS**.
- [x] Actualizar `README.md` y `doc/GUIA_PRUEBA_APP.md`.
