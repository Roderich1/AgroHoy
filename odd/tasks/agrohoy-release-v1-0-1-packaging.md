# AgroHoy — Release v1.0.1 Packaging & Native Identity

Objective: package AgroHoy `v1.0.1+2` (Drift `v9`) locally and 100% offline (`--no-pub`), without `git commit`, without remote deployment, without storing secrets/keystores, without adding dependencies in `pubspec.yaml`, without changing `AppDatabase.currentSchemaVersion` (`v9`), and without modifying `:app:verifyReleaseSigning` in `android/app/build.gradle.kts`.

## Specs

- S1 — Deterministic offline icon generator (`tool/generate_app_icons.dart` using `package:image/image.dart`) producing all Android legacy `mipmap-*/ic_launcher.png`, Android Adaptive Icon (`ic_launcher_foreground.png` + `ic_launcher_background.xml` + `mipmap-anydpi-v26/ic_launcher.xml`), and all 15 iOS `AppIcon.appiconset` RGB PNGs (no alpha channel), each verified by decode + dimensions.
- S2 — Light/dark Android Splash Screen (`#F5F7FA` / `#0B1220` + centered `@mipmap/ic_launcher`), API 26+ safe (`drawable-v26/launch_background.xml` using `<item android:drawable="@mipmap/ic_launcher" />` so adaptive icons never crash `<bitmap>`).
- S3 — Documentation parity in `README.md` (`1.0.1+2`, Drift `v9`, Patch v1.0.1 capabilities, `251` Flutter + `6` OCR tests) and `doc/GUIA_PRUEBA_APP.md` (`v1.0.1` APK refs + manual QA checks for the 4 Patch v1.0.1 flows + exact sizes/SHA-256).
- S4 — Offline QA APK builds (`AgroHoy-qa-v1.0.1-arm64.apk` and `AgroHoy-qa-v1.0.1-universal.apk`), `apksigner verify --print-certs`, `scripts/test-android-signing.ps1` (`8/8`), and sequential closing gates (`flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`).

## Tasks

- [x] B1-T1 S1 — Create and run `tool/generate_app_icons.dart` + Android adaptive icon XMLs; verify all 25 PNGs.
- [x] B1-T2 S2 — Update Android splash screen colors, `launch_background.xml` (`drawable`, `drawable-v21`, `drawable-v26`), and `styles.xml` (`values`, `values-night`).
- [x] B2-T3 S3 — Update `README.md` and `doc/GUIA_PRUEBA_APP.md` to `v1.0.1+2` / Drift `v9`.
- [x] B3-T4 S4 — Build QA APKs offline (`--no-pub`), copy to `build/qa/`, verify with `apksigner`, record byte sizes/SHA-256 in `doc/GUIA_PRUEBA_APP.md`, and run `scripts/test-android-signing.ps1`.
- [x] B3-T5 S4 — Run sequential closing gates (`flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`).

## Log

L1 — Started Release v1.0.1 packaging locally (100% offline, no `git commit`).
L2 — Release `v1.0.1+2` packaging completed locally (100% offline `--no-pub`, no `git commit`, no `pubspec.yaml` dependency changes, `AppDatabase.currentSchemaVersion = 9` intact, `:app:verifyReleaseSigning` intact):
- `dart run tool/generate_app_icons.dart` → exit `0` (`Generated and verified 25 AgroHoy icon PNGs (5 Android legacy, 5 Android adaptive foreground, 15 iOS opaque RGB).`). Visually inspected `mipmap-xxxhdpi/ic_launcher.png`, `ic_launcher_foreground.png`, and `Icon-App-1024x1024@1x.png`.
- Android Adaptive Icon + Splash Screen API 26+ safe (`values/ic_launcher_background.xml`, `mipmap-anydpi-v26/ic_launcher.xml`, `values/colors.xml` `#F5F7FA`, `values-night/colors.xml` `#0B1220`, `drawable/launch_background.xml`, `drawable-v21/launch_background.xml`, `drawable-v26/launch_background.xml`, `values/styles.xml`, `values-night/styles.xml`).
- Docs updated: `README.md`, `doc/GUIA_PRUEBA_APP.md`.
- APKs built offline and verified with `apksigner verify --print-certs` (Android Debug V2, SHA-256 digest `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build\qa\AgroHoy-qa-v1.0.1-arm64.apk` · `107331619` bytes · SHA-256: `db4069ad25062b277aa56e7567299cc35e118dc981e35cc96f789c8111bed31c`
  - `build\qa\AgroHoy-qa-v1.0.1-universal.apk` · `184199346` bytes · SHA-256: `9ccb784852fc343149baef007c74d98433596be576e0986f5c0b85331a16d1b1`
- `scripts/test-android-signing.ps1` (run with `-GradleHome`, `-JavaHome`, `-ScratchDirectory` after canceling the initial promptless hang) → exit `0` (**8/8 PASS**).
- Closing gates (sequential):
  1. `flutter analyze --no-pub` → exit `0` (`No issues found! (ran in 114.9s)`)
  2. `flutter test --no-pub --reporter expanded` → exit `0` (`00:28 +251: All tests passed!`)
  3. `node --test server/ocr_proxy.test.mjs` → exit `0` (`tests 6, pass 6, fail 0, duration_ms 205.1087`)
