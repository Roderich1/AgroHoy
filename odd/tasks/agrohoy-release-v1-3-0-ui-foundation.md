# AgroHoy Release `v1.3.0+13` — Fundación UI Material 3, `AppShell` Aireado y Kit de Componentes

Estado: **Completado**  
Esquema Drift: **`v12`** (sin cambios de esquema)  
Dependencias nuevas: **0**  
Modo: **100% offline (`--no-pub`)**, sin `git commit`, sin despliegue remoto ni secretos.

## Alcance

### Bloque 1 — Refinamiento de `AppTheme`, `FormSheetScaffold` y `EmptyStateView`
- [x] `lib/core/widgets/soft_icon_box.dart` (`SoftIconBox`).
- [x] `lib/core/theme/app_theme.dart`: paleta refinada claro (`#F1F5F9`, `#FFFFFF`, `#E8EEF5`, `#E2E8F0`, `#7E8FA3`, `#475569`) y oscuro (`#090F1A`, `#121B2E`, `#162238`, `#1E2C45`, `#243247`, `#64748B`), `moneyHeroStyle` (`28 sp`), `bottomSheetTheme` con `showDragHandle: true`, `dialogTheme`, `dividerTheme`, `segmentedButtonTheme`, `tabBarTheme`, `navigationBarTheme` (`height: 68`, `12.5 sp`), botones `≥ 48 dp`. `app_semantic_colors.dart` intacto.
- [x] `lib/core/widgets/form_sheet_scaffold.dart` y `lib/core/widgets/empty_state_view.dart`.
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 2 — Aire Global en `AppShell`, Indicador Compacto de Sync y Kit UI Reutilizable
- [x] `sync_status_banner.dart` (`onlyAlerts = false` + `SyncStatusActionButton` con `48×48` y punto de estado).
- [x] `app_shell.dart` (`SyncStatusBanner(onlyAlerts: true)`) y `cuadre_home_page.dart` (`SyncStatusActionButton` en `AppBar.actions`).
- [x] Kit reutilizable: `section_header.dart`, `grouped_menu_card.dart`, `app_search_filter_bar.dart`, `campaign_app_bar_title.dart`.
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 3 — Pruebas, Documentación y Empaquetado QA `v1.3.0+13`
- [x] `pubspec.yaml` → `1.3.0+13`, `README.md`, `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar `test/theme_palette_test.dart` y `test/ocr_and_sync_widget_test.dart`; `test/phase12_field_theme_test.dart` sin cambios y en verde.
- [x] Crear `test/release_v1_3_0_ui_foundation_test.dart` (`360×800`, claro y oscuro).
- [x] Gates secuenciales:
  - `flutter analyze --no-pub` → código `0`, `No issues found! (ran in 4.3s)`
  - `flutter test --no-pub --reporter expanded` → código `0`, `303/303 All tests passed!` (`50s`)
  - `node --test server/ocr_proxy.test.mjs` → código `0`, `6/6` passed (`247.6922ms`)
  - `flutter build apk --debug --split-per-abi --no-pub` → código `0` (`44s`)
  - `flutter build apk --debug --no-pub` → código `0` (`26s`)
  - Copiar y verificar `build/qa/AgroHoy-qa-v1.3.0-arm64.apk` y `build/qa/AgroHoy-qa-v1.3.0-universal.apk` (`apksigner verify --print-certs`, firma V2 `Android Debug`, digest `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
    - `build\qa\AgroHoy-qa-v1.3.0-arm64.apk` · `107721715` bytes · SHA-256: `63f472ae7d0d479540e788f30467b7a0428a8aa87f4007e0a79092cfb64a4afe`
    - `build\qa\AgroHoy-qa-v1.3.0-universal.apk` · `184589446` bytes · SHA-256: `1f74bee31a250c33d6b0f6a6a36d3222289f87a4c75c34916894585b0f882b0a`
  - `scripts/test-android-signing.ps1` → código `0`, **8/8 PASS** (`54s`, scratch temporal eliminado)
  - `git status --short` (sin `git commit`).
