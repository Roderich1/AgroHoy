# AgroHoy Release `v1.3.2+15` — Secondary Screens & Detail Sheets UI Redesign

**Estado:** Completado

## Restricciones obligatorias
- **100% offline (`--no-pub`)**, **sin `git commit`**, **sin despliegue remoto**, **sin secretos/keystores**.
- Mantener `AppDatabase.currentSchemaVersion = 12` (cero cambios de esquema Drift) y **0 dependencias nuevas** en `pubspec.yaml`.
- Aritmética exacta con `ScaledDecimal` / `int` / `BigInt` (cero `double` en lógica monetaria o de cantidades).
- Objetivos táctiles `>= 48 dp`, cero overflows a `360×800` en modo claro y oscuro, y `:app:verifyReleaseSigning` intacto.
- Comandos Flutter/Gradle estrictamente secuenciales en Windows PowerShell 5.1.

## Bloque 1 — `Productores`, `Libreta del Socio` y `Catálogo`
- [x] `lib/features/campanas/presentation/productores_hub_page.dart`: `AppSearchFilterBar`, `SoftIconBox`, jerarquía limpia en Productores/Campañas/Lotes (sin badge `Activo` redundante, encabezados con `Wrap` para cero overflow a `360 px`), tap-to-open y botones `48 dp`.
- [x] `lib/features/campanas/presentation/producer_notebook_page.dart`: `CampaignAppBarTitle` en `AppBar`, tarjeta resumen Hero con `AppTheme.moneyHeroStyle` + fila `Hectáreas` / `TN vendidas` / `Rendimiento`, bloques `_NotebookBlockCard` refinados con montos tabulares y divisores finos.
- [x] `lib/features/catalogo/presentation/catalogo_page.dart`: `AppSearchFilterBar`, `_ProductoCard` con `SoftIconBox` por categoría, fila 1 nombre + unidad, fila 2 categoría (badge `Inactivo` solo si inactivo), alias limpios y tap-to-edit.

## Bloque 2 — Pantallas Económicas (`Ventas`, `Caja Común` y `Costos Operativos`)
- [x] `lib/features/ventas/presentation/ventas_page.dart`: `CampaignAppBarTitle` en `AppBar`, `SectionHeader`, números tabulares, `SoftIconBox` en tarjetas de rentabilidad y liquidaciones, preservando alertas y etiquetas probadas.
- [x] `lib/features/caja_comun/presentation/cash_ledger_page.dart`: `CampaignAppBarTitle` en `AppBar`, tarjeta Hero de saldo disponible estilo `Hoy`, `SoftIconBox` direccional en movimientos, `SectionHeader` y números tabulares en Socios/Verificaciones.
- [x] `lib/features/costos_operativos/presentation/operating_costs_page.dart`: `CampaignAppBarTitle` en `AppBar`, `SectionHeader`, `SoftIconBox` por categoría, monto tabular a la derecha, badge solo para anulado/pendiente.

## Bloque 3 — `Cierre y conteos físicos`, `Exportar y respaldo` y Sheets de Detalle
- [x] `lib/features/conciliacion/presentation/campaign_closing_hub_page.dart`: `CampaignAppBarTitle`, `SectionHeader`, `SoftIconBox` y números tabulares.
- [x] `lib/features/exportacion/presentation/export_backup_page.dart`: `CampaignAppBarTitle`, `SectionHeader` + `SoftIconBox`, selector de productor interno intacto y botones `>= 48 dp` con textos verificados.
- [x] Sheets de detalle (`purchase_detail_sheet.dart`, `application_detail_sheet.dart`, `seed_treatment_detail.dart`, `seed_treatments_sheet.dart`, `sale_liquidation_detail_sheet.dart`): `showDragHandle: true`, padding superior limpio, `SectionHeader` y divisores suaves `outlineVariant` sin alterar acciones existentes.

## Bloque 4 — Pruebas, Documentación y APK QA `v1.3.2+15`
- [x] Actualizar `pubspec.yaml` a `1.3.2+15`, `README.md` y `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar `test/phase13_block2_home_and_notebook_test.dart`, `test/campaign_close_wizard_widget_test.dart` y `test/physical_counts_widget_test.dart`; crear `test/release_v1_3_2_secondary_screens_ui_test.dart` (`360×800`, claro y oscuro).
- [x] Ejecutar `flutter analyze --no-pub` (`exit 0`, `No issues found!`).
- [x] Ejecutar `flutter test --no-pub --reporter expanded` (`exit 0`, `316: All tests passed!`).
- [x] Ejecutar `node --test server/ocr_proxy.test.mjs` (`exit 0`, `6/6 pass`).
- [x] Compilar `flutter build apk --debug --split-per-abi --no-pub` (`33.4s`) y `flutter build apk --debug --no-pub` (`15.4s`).
- [x] Publicar y verificar `build/qa/AgroHoy-qa-v1.3.2-arm64.apk` y `build/qa/AgroHoy-qa-v1.3.2-universal.apk` con `apksigner` (`EXIT=0`) y SHA-256.
- [x] Registrar tamaños, SHA-256 y conteo final de pruebas en `doc/GUIA_PRUEBA_APP.md` y `README.md`.
- [x] Ejecutar `scripts/test-android-signing.ps1` (`8/8 PASS`).
- [x] Verificar `git status --short` (sin `git commit`).

## Registro de cierre
- `flutter analyze --no-pub`: `No issues found! (ran in 4.0s)` (exit `0`).
- `flutter test --no-pub --reporter expanded`: `00:39 +316: All tests passed!` (exit `0`).
- `node --test server/ocr_proxy.test.mjs`: `tests 6, pass 6, fail 0` (exit `0`).
- `flutter build apk --debug --split-per-abi --no-pub`: exit `0` (`33.4s`).
- `flutter build apk --debug --no-pub`: exit `0` (`15.4s`).
- `build/qa/AgroHoy-qa-v1.3.2-arm64.apk`: `107744163` bytes · SHA-256 `11990047c24642ddd64cd2980f0347c14bcced907f796864e5ceb4cd7362c12b` · `apksigner` V2 Android Debug `EXIT=0`.
- `build/qa/AgroHoy-qa-v1.3.2-universal.apk`: `184611894` bytes · SHA-256 `5cfc7587d09300c219df45058c7ce69f4842d3465992381dca6f71c5433f69ca` · `apksigner` V2 Android Debug `EXIT=0`.
- `scripts/test-android-signing.ps1`: `8/8 PASS` (exit `0`).
