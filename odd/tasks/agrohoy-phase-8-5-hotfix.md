# AgroHoy — Phase 8.5 Hotfix

Goal: fix the `SIEMBRA_INOCULANTE` cash-bridge outflow omission, add external `.zip` backup import with field UX polish and Spanish PDF typography fixes, and harden native Android/iOS config, release signing, `README.md`, and split-per-ABI APKs.
Route: local workspace, no `git commit`; sequential execution across 3 blocks with `flutter analyze` and `flutter test` between blocks.
Checks: `flutter analyze`, `flutter test --reporter expanded`, `flutter build apk --release --split-per-abi`.

## Tasks

### Bloque 1 — Bug Contable `SIEMBRA_INOCULANTE` en el Puente Financiero
- [x] B1.1 — Documentar regla simétrica (`CAMPANA_ACTUAL` + `SIEMBRA_INOCULANTE`) en `doc/DOMAIN_RULES.md`.
- [x] B1.2 — Incluir `SIEMBRA_INOCULANTE` en `netCampaignOutflowCents` (`cash_bridge_repository.dart` y `cash_bridge_summary.dart`) manteniendo `BigInt` / `ScaledDecimal`.
- [x] B1.3 — Actualizar y reforzar `test/cash_bridge_repository_test.dart` y `test/campaign_close_e2e_test.dart` (verificando cierre con diferencia `0,00 Bs`).
- [x] B1.4 — Verificar Bloque 1 con `dart analyze lib test` (`No issues found!`) y `flutter test` (`+119: All tests passed!`, código 0).

### Bloque 2 — Restauración de Backups Externos (`.zip`) y Mejoras Rápidas de UX
- [x] B2.1 — Agregar `file_picker` (`^13.6.3`) en `pubspec.yaml` y crear `BackupFilePickerService` + provider.
- [x] B2.2 — Añadir `"Importar respaldo (.zip)"` en `ExportBackupPage`, diálogo de confirmación, manejo amigable de cancelación/errores, indicador de progreso, `SnackBar`s y áreas táctiles ≥ 48 dp.
- [x] B2.3 — Corregir tildes y `ñ` en español en `pdf_export_service.dart` sin romper codificación WinAnsi (`latin1`).
- [x] B2.4 — Actualizar `test/export_excel_pdf_test.dart`, `test/local_backup_restore_test.dart` y `test/export_backup_widget_test.dart`.
- [x] B2.5 — Verificar Bloque 2 con `dart analyze lib test` (`No issues found!`) y `flutter test` (`+121: All tests passed!`, código 0).

### Bloque 3 — Higiene Nativa (Android / iOS), Firma Release y Documentación
- [x] B3.1 — Agregado `<uses-permission android:name="android.permission.INTERNET" />` en `AndroidManifest.xml` y configurada firma condicional leyendo `android/key.properties` con fallback seguro a debug en `android/app/build.gradle.kts`.
- [x] B3.2 — Actualizado `.gitignore` (`android/key.properties`, `*.jks`, `*.keystore`, `sale_photos/`, `.codegraph/`).
- [x] B3.3 — Traducidos permisos `NSCameraUsageDescription` y `NSPhotoLibraryUsageDescription` al español en `ios/Runner/Info.plist`.
- [x] B3.4 — Corregido Dart SDK (`^3.13.2`), agregado `file_picker` y documentado `keytool` / `android/key.properties` / `--split-per-abi` en `README.md`.
- [x] B3.5 — Ejecutado cierre obligatorio (`flutter analyze --no-pub`, `flutter test --reporter expanded`, `flutter build apk --release --split-per-abi`) sin `git commit`.

## Log

- L0 — Tracking file initialized before code edits.
- L1 — Bloque 1 completado: corregida asimetría contable de `SIEMBRA_INOCULANTE` en `CashBridgeRepository`, `CashBridgeSummary` y `doc/DOMAIN_RULES.md`; reforzados `cash_bridge_repository_test.dart` y `campaign_close_e2e_test.dart` verificando diferencia `0,00 Bs`. Verificado: `dart analyze lib test` (`No issues found!`), `flutter test` (`+119: All tests passed!`).
- L2 — Bloque 2 completado: agregado `file_picker: ^13.6.3`, `BackupFilePickerService`, botón `Importar respaldo (.zip)` con validación previa (`validateBackupZip`), diálogo de confirmación, manejo amigable de cancelación/errores, barra de carga y `SnackBar`s en `ExportBackupPage`; restauradas tildes y `ñ` en `pdf_export_service.dart`. Verificado: `dart analyze lib test` (`No issues found!`), `flutter test` (`+121: All tests passed!`).
- L3 — Bloque 3 y cierre completados sin `git commit`:
  - `flutter analyze --no-pub` → código `0` (`No issues found! (ran in 3.2s)`).
  - `flutter test --reporter expanded` → código `0` (`+121: All tests passed!`).
  - `flutter build apk --release --split-per-abi` → código `0`, fallback debug con advertencia esperada (`WARNING: android/key.properties not found; signing release build with debug keystore.`):
    - `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk` (`20.8MB`)
    - `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (`22.9MB`)
    - `build/app/outputs/flutter-apk/app-x86_64-release.apk` (`24.4MB`)
