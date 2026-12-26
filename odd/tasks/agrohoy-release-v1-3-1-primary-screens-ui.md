# AgroHoy Release `v1.3.1+14` — Rediseño Visual de Pantallas Principales (`Hoy`, `Compras`, `Aplicaciones`, `Bodega`)

Estado: **Completado**  
Esquema Drift: **`v12`** (sin cambios de esquema)  
Dependencias nuevas: **0**  
Modo: **100% offline (`--no-pub`)**, sin `git commit`, sin despliegue remoto ni secretos.

## Alcance

### Bloque 1 — Pantalla `Hoy` (`cuadre_home_page.dart`)
- [x] `CampaignAppBarTitle` en `AppBar.title`, eliminar `DropdownButtonFormField` y FAB duplicado `CampaignQuickActions` (manteniendo `campaign_quick_actions.dart` en disco).
- [x] Tarjeta Hero con degradado azul (`#1E4E8C → #153866` claro / `#1A365D → #102442` oscuro), `moneyHeroStyle`, `Por cobrar` translúcido con chevron, conservando estados reales `'Cargando...'` / `'No disponible'` + `'Reintentar'`.
- [x] `SectionHeader` + `_QuickTileButton` con `SoftIconBox` + fila compacta `'+ Apunte rápido (5 seg)'`.
- [x] `GroupedMenuCard` único con las 7 herramientas (`Cierre y conteos físicos` cuando hay campaña).

### Bloque 2 — Pantalla `Compras` (`compras_page.dart`)
- [x] `CampaignAppBarTitle` en `AppBar.title`, `AppSearchFilterBar` con bottom sheet **`Filtros`** en `Notas` (badge + chip removible; sin fila fija de `ChoiceChip`).
- [x] Tarjetas livianas de 2 líneas + cifra rey en `_NotasTab` (sin badge `'Cuadrada'`; solo `StatusBadge` en `Discrepancia > 0.50 Bs` o `Anulada`).
- [x] Limpieza tipográfica en `_PorRecogerTab`, `_DevolucionesTab` y `_TercerosPorCobrarTab` manteniendo todas sus acciones.

### Bloque 3 — Pantallas `Aplicaciones` y `Bodega`
- [x] `AplicacionesPage`: `CampaignAppBarTitle`, `AppSearchFilterBar` + bottom sheet **`Filtros`** (`Productor`, `Lote`, `Etapa`) en `Lista`, tarjetas compactas sin bloque de 4 métricas.
- [x] `CropStageBoard`: barra lateral izquierda de `4 dp` verde/ámbar y subtítulo limpio.
- [x] `BodegaPage` / `BodegaStockSection` / `BodegaKardexSection`: `CampaignAppBarTitle`, `AppSearchFilterBar` + bottom sheet **`Filtros`** (`Producto`, `Tipo` con `filterableValues`) en `Movimientos`, resumen superior `X productos · Valor en bodega: Bs ...`, y `SoftIconBox` direccional en movimientos.

### Bloque 4 — Pruebas, Documentación y Empaquetado QA `v1.3.1+14`
- [x] `pubspec.yaml` → `1.3.1+14`, `README.md`, `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar `test/phase12_field_actions_test.dart`, `test/patch_v1_0_4_compras_ux_test.dart`, `test/bodega_widget_test.dart`, `test/application_form_widget_test.dart`, `test/patch_v1_0_1_regression_test.dart` y `test/scan_queue_widget_test.dart`.
- [x] Crear `test/release_v1_3_1_primary_screens_ui_test.dart` (`360×800`, claro y oscuro).
- [x] Gates secuenciales:
  - `flutter analyze --no-pub` → código `0`, `No issues found! (ran in 3.7s)`
  - `flutter test --no-pub --reporter expanded` → código `0`, `308/308 All tests passed!` (`49s`)
  - `node --test server/ocr_proxy.test.mjs` → código `0`, `6/6` passed (`203.9954ms`)
  - `flutter build apk --debug --split-per-abi --no-pub` → código `0` (`37s`)
  - `flutter build apk --debug --no-pub` → código `0` (`20s`)
  - Copiar y verificar `build/qa/AgroHoy-qa-v1.3.1-arm64.apk` y `build/qa/AgroHoy-qa-v1.3.1-universal.apk` (`apksigner verify --print-certs`, firma V2 `Android Debug`, digest `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
    - `build\qa\AgroHoy-qa-v1.3.1-arm64.apk` · `107744659` bytes · SHA-256: `cc2e0b857ee965f9dac3470af4209a99a42fd1764af085b6844e5ebd8dab1b63`
    - `build\qa\AgroHoy-qa-v1.3.1-universal.apk` · `184612390` bytes · SHA-256: `37bbf656463b7b23d88bbe45d472e398b43f09ddfa8c78b92910905540d7dbc0`
  - `scripts/test-android-signing.ps1` → código `0`, **8/8 PASS** (`43s`, scratch temporal eliminado)
  - `git status --short` (sin `git commit`).
