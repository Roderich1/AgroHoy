# AgroHoy — Phase 8

Goal: field UX polish, incremental list pagination, photo compression, release APK verification (`flutter build apk --release`), `v1.0.0` acceptance smoke test, and `README.md` documentation.
Route: local workspace, no `git commit`; `PaginatedListView`, `AppTheme` (`MaterialTapTargetSize.padded`, 48dp+ touch targets), `PurchasePhotoStore` / `SalePhotoStore` (`1600x1600`, quality `78`), `README.md`, and Android release APK (`build/app/outputs/flutter-apk/app-release.apk`).
Checks: `dart analyze`, `flutter test --reporter expanded`, `flutter build apk --release`.

## Specs

- S1 ([roadmap](../../doc/ROADMAP.md), Phase 8 item 1): Field UX polish (`AppTheme` with `MaterialTapTargetSize.padded` and 48dp+ minimum button sizes), incremental virtualized pagination (`PaginatedListView`, `pageSize = 30`, 48dp+ `"Mostrar más"` footer) on `BodegaKardexSection`, `ComprasPage`, and `AplicacionesPage`, plus bounded photo compression (`maxWidth: 1600, maxHeight: 1600, imageQuality: 78`) in `PurchasePhotoStore` and `SalePhotoStore`.
- S2 (Phase 8 item 2): Verified `AndroidManifest.xml`, `ios/Runner/Info.plist`, and `android/app/build.gradle.kts` (no release keystore in repo), and built release APK (`flutter build apk --release` -> `build/app/outputs/flutter-apk/app-release.apk`, 67.1 MB).
- S3 (Phase 8 item 3): Full `v1.0.0` acceptance smoke test (`test/phase8_smoke_e2e_test.dart`: clean install -> USD/BOB purchases & return -> multi-price app & clone -> inoculant -> physical count -> grain sale -> Excel/PDF export -> campaign close & carryover), pagination/photo compression tests (`test/paginated_list_and_photo_test.dart`), and complete `README.md` build/migration/operations guide.

## Tasks

- [x] T1 S1 — Created `lib/core/widgets/paginated_list_view.dart` and wired it into `BodegaKardexSection`, `ComprasPage`, and `AplicacionesPage`; added `MaterialTapTargetSize.padded` in `AppTheme`.
- [x] T2 S1 — Updated `PurchasePhotoStore.pickImage` and `SalePhotoStore.pickImage` to request `1600x1600` max resolution at JPEG quality `78`.
- [x] T3 S2/S3 — Audited `AndroidManifest.xml`, `Info.plist`, and `android/app/build.gradle.kts`; documented build, migrations, release signing, and field workflow in `README.md`; built `build/app/outputs/flutter-apk/app-release.apk` (`67.1MB`, exit 0).
- [x] T4 S3 — Added `test/phase8_smoke_e2e_test.dart` and `test/paginated_list_and_photo_test.dart`; verified `dart analyze` (`No issues found!`, exit 0), `flutter test --reporter expanded` (`+117: All tests passed!`, exit 0), and `flutter build apk --release` (exit 0). No commit / no git tag created.

## Log

- L1 — Phase 8 completed in local workspace without `git commit`. Verified `dart analyze` (`No issues found!`, exit 0), `flutter test --reporter expanded` (`+117: All tests passed!`, exit 0), and `flutter build apk --release` (`67.1MB`, exit 0).
