# AgroHoy Release `v1.8.0+28` — Presencia Android y Semáforo de Respaldo

## Estado
- **Esquema Drift:** `AppDatabase.currentSchemaVersion = 12` (sin cambios)
- **Dependencias nuevas (`pubspec.yaml` / `build.gradle.kts`):** `0`
- **Modo:** 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto
- **Firma release:** `:app:verifyReleaseSigning` intacto (`8/8 PASS`)

## Bloques

### Bloque 1 — Notificaciones Locales Nativas Android + Widget de Escritorio 4×2
- [x] `android/app/src/main/AndroidManifest.xml` (`POST_NOTIFICATIONS` + receiver `AgroHoyHomeWidgetProvider`)
- [x] Recursos XML del widget (`strings.xml`, `drawable/agrohoy_widget_bg.xml`, `drawable/agrohoy_widget_btn_bg.xml`, `layout/agrohoy_home_widget.xml`, `xml/agrohoy_home_widget_info.xml`)
- [x] `android/app/src/main/kotlin/dev/agrohoy/agrohoy/AgroHoyHomeWidgetProvider.kt`
- [x] `android/app/src/main/kotlin/dev/agrohoy/agrohoy/MainActivity.kt` (`requestNotificationPermission`, `showLocalNotification`, `updateHomeWidget`)

### Bloque 2 — Puente Flutter, Avisos Automáticos OCR/Voz y Coordinador del Widget
- [x] `lib/core/platform/field_platform_bridge.dart` (`HomeWidgetSnapshot`, 3 métodos + helper de permiso 1 vez por sesión)
- [x] `lib/features/ocr/data/scan_queue_processor.dart` (`onJobCompleted`) + `scan_runtime.dart`
- [x] `lib/features/apuntes/presentation/voice_note_runtime.dart` (notificación al drenar cola)
- [x] `lib/core/routing/app_shell.dart` (`open_ocr_review`, `open_voice_inbox`)
- [x] Solicitud amable única en `ScanQueueSheet._enqueue` y `QuickNoteSheet._queueOfflineClip`
- [x] `lib/features/conciliacion/presentation/home_widget_sync.dart` + `lib/main.dart`
- [x] Actualizar fake bridges en tests `v1.7.0`, `v1.7.1`, `v1.7.2`

### Bloque 3 — Semáforo de Respaldo Local (`.zip`) en `ExportBackupPage` y `Hoy`
- [x] `lib/features/exportacion/domain/backup_freshness.dart`
- [x] `lib/features/exportacion/presentation/exportacion_providers.dart` (`backupSupportDirProvider`, `backupClockProvider`, `backupFreshnessProvider`)
- [x] `lib/features/conciliacion/presentation/cuadre_home_page.dart` (`_PendingInboxSection`)
- [x] `lib/features/exportacion/presentation/export_backup_page.dart` (`Estado del respaldo local` + últimos 3 `.zip` compartibles)

### Bloque 4 — Pruebas, Documentación y APKs QA `v1.8.0+28`
- [x] Bump `pubspec.yaml` a `version: 1.8.0+28`
- [x] `test/release_v1_8_0_android_presence_and_backup_guard_test.dart` (`360×800`, claro y oscuro) — **7/7 PASS** (`2s`)
- [x] `flutter analyze --no-pub` — `No issues found! (ran in 3.4s)`
- [x] `flutter test --no-pub --reporter expanded` — **391/391 PASS** (`51s`)
- [x] `node --test server/ocr_proxy.test.mjs` — **15/15 PASS** (`324.9782ms`)
- [x] `flutter build apk --debug --split-per-abi --no-pub` (`46.3s`) + `flutter build apk --debug --no-pub` (`18.6s`)
- [x] Copia a `build/qa/` y verificación `apksigner verify --print-certs` (V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build/qa/AgroHoy-qa-v1.8.0-arm64.apk` · `109 780 797` bytes · SHA-256 `ee677d2d3cf985deaf7fd4d9e98112bc8c03578b0b512176d24c02697c027ead`
  - `build/qa/AgroHoy-qa-v1.8.0-universal.apk` · `186 648 528` bytes · SHA-256 `f4768e74b74e5c6f7045de3369f99e8942b952077f6dabd46788015b7977715b`
- [x] `scripts/test-android-signing.ps1` (`-GradleHome`, `-JavaHome`, `-ScratchDirectory`; sin parámetro `-NonInteractive`) — **8/8 PASS** (`43s`)
- [x] Actualizar `README.md`, `doc/GUIA_PRUEBA_APP.md` y este archivo
