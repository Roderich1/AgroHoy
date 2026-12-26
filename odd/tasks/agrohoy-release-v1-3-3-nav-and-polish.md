# AgroHoy Release `v1.3.3+16` — Icon-Only NavigationBar, `AppSegmentedControl`, Lagging Screens & Final UI Polish

**Estado:** Completado

## Restricciones obligatorias
- **100% offline (`--no-pub`)**, **sin `git commit`**, **sin despliegue remoto**, **sin secretos/keystores**.
- Mantener `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift) y **0 dependencias nuevas** en `pubspec.yaml`.
- Preservar `AppSemanticColors` y contraste de `inputDecorationTheme.enabledBorder` (`test/phase12_field_theme_test.dart`: `>= 7:1` y `>= 3:1`).
- Objetivos táctiles `>= 48 dp`, cero overflows a `360×800` (incluso con `TextScaler.linear(1.3)`) en modo claro y oscuro, y `:app:verifyReleaseSigning` intacto.
- Comandos Flutter/Gradle estrictamente secuenciales en Windows PowerShell 5.1.

## Bloque 1 — Barra Inferior Solo Íconos, `AppSegmentedControl` Suave y Descongestión de Barras
- [x] `lib/core/theme/app_theme.dart`: `navigationBarTheme` (`height: 60`, `alwaysHide`, `iconTheme size: 25`, `StadiumBorder`), elevación sutil en `cardTheme` (solo claro: `0.5`, `shadowColor: 0x140F172A`, borde `0.8`) y `floatingActionButtonTheme` estilizado (`radius 16`, `elevation 2/4`, `w600`).
- [x] `lib/core/routing/app_shell.dart`: `NavigationBar` solo íconos con `tooltip` idéntico a `label` en los 5 destinos (`Inicio`, `Compras`, `Aplicaciones`, `Bodega`, `Productores`).
- [x] `lib/core/widgets/app_segmented_control.dart`: nuevo control segmentado suave con `AnimatedContainer` (`180 ms`), altura táctil `>= 48 dp`, `Semantics(selected, button: true)` y texto en 1 línea.
- [x] Reemplazar `SegmentedButton` en `aplicaciones_page.dart`, `bodega_page.dart` y `productores_hub_page.dart`.
- [x] `cash_ledger_page.dart`: `TabBar` desplazable (`isScrollable: true`, `tabAlignment: TabAlignment.start`).
- [x] `compras_page.dart`: `AppBar.actions` compacto con `Proveedores` sin ícono (`minimumSize: Size(48, 48)`).

## Bloque 2 — Pantallas Rezagadas, Bottom Sheets sin Doble Cabecera y Micro-pulido
- [x] `lib/features/apuntes/presentation/field_notes_inbox_page.dart`: `CampaignAppBarTitle`, `SoftIconBox`, monto tabular a la derecha y divisores finos.
- [x] `lib/features/sincronizacion/presentation/sync_diagnostics_page.dart`: `SectionHeader` y `SoftIconBox` en bloques de estado/sesión/alcance/conflictos, `_CloudSyncSessionSheet` con `showDragHandle: true` y top padding `4`.
- [x] Limpieza de padding superior y `showDragHandle: true` en `manage_stages_sheet.dart` y `lot_allocation_picker_sheet.dart` (con `form_sheet_scaffold.dart` en padding `8` y los 4 sheets de detalle ya en `showDragHandle: true` / padding `4` desde `v1.3.2`).

## Bloque 3 — Pruebas, Documentación y APK QA `v1.3.3+16`
- [x] Actualizar `pubspec.yaml` a `1.3.3+16`, `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar los 8 tests de navegación (`widget_test.dart`, `theme_palette_test.dart`, `patch_v1_2_1_data_integrity_and_nav_test.dart`, `compras_widget_test.dart`, `bodega_widget_test.dart`, `application_form_widget_test.dart`, `bodega_settlement_widget_test.dart`, `third_party_payments_widget_test.dart`) para ubicar destinos vía `find.byTooltip` dentro de `NavigationBar`.
- [x] Crear `test/release_v1_3_3_nav_and_polish_test.dart` (`360×800`, claro, oscuro y `TextScaler.linear(1.3)`).
- [x] Ejecutar `flutter analyze --no-pub` (`exit 0`, `No issues found!`).
- [x] Ejecutar `flutter test --no-pub --reporter expanded` (`exit 0`, `321: All tests passed!`).
- [x] Ejecutar `node --test server/ocr_proxy.test.mjs` (`exit 0`, `6/6 pass`).
- [x] Compilar `flutter build apk --debug --split-per-abi --no-pub` (`36.3s`) y `flutter build apk --debug --no-pub` (`18.8s`).
- [x] Publicar y verificar `build/qa/AgroHoy-qa-v1.3.3-arm64.apk` y `build/qa/AgroHoy-qa-v1.3.3-universal.apk` con `apksigner` (`EXIT=0`) y SHA-256.
- [x] Registrar tamaños, SHA-256 y conteo final de pruebas en `doc/GUIA_PRUEBA_APP.md` y `README.md`.
- [x] Ejecutar `scripts/test-android-signing.ps1` (`8/8 PASS`).
- [x] Verificar `git status --short` (sin `git commit`).

## Registro de cierre
- `flutter analyze --no-pub`: `No issues found! (ran in 4.0s)` (exit `0`).
- `flutter test --no-pub --reporter expanded`: `00:50 +321: All tests passed!` (exit `0`).
- `node --test server/ocr_proxy.test.mjs`: `tests 6, pass 6, fail 0` (exit `0`).
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0` (`36.3s`).
- `flutter build apk --debug --no-pub`: exit `0` (`18.8s`).
- `build/qa/AgroHoy-qa-v1.3.3-arm64.apk`: `107753583` bytes · SHA-256 `dc01686cc146e6c3ad1dc14665a903ebfad0b207cfa2b863620417fc2d87865b` · `apksigner` V2 Android Debug `EXIT=0`.
- `build/qa/AgroHoy-qa-v1.3.3-universal.apk`: `184621310` bytes · SHA-256 `7b4e105a402e90a39ee23bdc3db0fd1256c7c8a3d336c4d7e6c2e2b8a49d6a57` · `apksigner` V2 Android Debug `EXIT=0`.
- `scripts/test-android-signing.ps1`: `8/8 PASS` (exit `0`).
