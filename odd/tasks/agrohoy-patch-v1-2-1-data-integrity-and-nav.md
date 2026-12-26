# AgroHoy Patch `v1.2.1+12` — Integridad de Datos (`TN/ha`), Estados Reales en `Hoy` y Navegación de Pendientes

Estado: **Completado**  
Esquema Drift: **`v12`** (sin cambios de esquema)  
Dependencias nuevas: **0**  
Modo: **100% offline (`--no-pub`)**, sin `git commit`, sin despliegue remoto ni secretos.

## Alcance

### Bloque 1 — Corrección Crítica de Escala de Rendimiento Agrícola (`TN/ha`)
- [x] Agregar `ScaledDecimal.formatYieldTonnesPerHa(int yieldScale4, {int decimals = 2})` en `lib/core/utils/scaled_decimal.dart`.
- [x] Reemplazar en `ventas_page.dart` (`L284`, `L522`), `producer_notebook_page.dart` (`L247`), `producer_profitability.dart` (`L427–428`) y `producer_notebook_summary.dart` (`L107–110`).
- [x] Auditoría preventiva en todo `lib/` (`excel_export_service.dart` usa fórmulas Excel sobre `TN/ha`).
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 2 — Estados Reales en `Hoy`, Navegación Directa de Pendientes y Pulido de Legibilidad
- [x] `cuadre_home_page.dart`: estados reales `Cargando...` / `No disponible` + `Reintentar` en `_WalletHeroCard` y `_PendingInboxSection` (cero falsos `'Bs 0.00'`).
- [x] `app_router.dart` + `compras_page.dart`: query params `campanaId`, `tab`, `openScans` + `TabController` administrado + apertura automática de `ScanQueueSheet` por token único.
- [x] `app_theme.dart`: `NavigationBarThemeData.labelTextStyle` `fontSize: 11.5` → `12.5`.
- [x] `cuadre_home_page.dart`: `'Gestionar maestros'` → `'Productores y lotes'`.
- [x] `bodega_page.dart` + `bodega_kardex_section.dart`: segmento `'Kardex'` → `'Movimientos'` y encabezado discreto `'Movimientos (Kardex)'`.
- [x] `inventario_repository.dart` + `bodega_kardex_section.dart` + `test/bodega_widget_test.dart`: agregada lista `KardexMovementTypes.filterableValues` (5 tipos operativos, excluyendo `prestamoTercero` del filtro `Tipo` en **Bodega → Movimientos**, manteniendo `KardexMovementTypes.prestamoTercero`, `schema.drift`, `database/schema.sql` y `CashCategory.thirdPartyLoan` intactos).
- [x] Verificación: `flutter analyze --no-pub` (`No issues found!`).

### Bloque 3 — Pruebas de Regresión, Documentación y Empaquetado QA `v1.2.1+12`
- [x] `pubspec.yaml` → `1.2.1+12`, `README.md`, `doc/GUIA_PRUEBA_APP.md`.
- [x] Actualizar `test/bodega_widget_test.dart` y `test/release_v1_2_0_compact_forms_and_search_test.dart` (`'Kardex'` → `'Movimientos'`).
- [x] Crear `test/patch_v1_2_1_data_integrity_and_nav_test.dart` (5/5 pruebas pasando en `1s`).
- [x] Gates secuenciales:
  - `flutter analyze --no-pub` → código `0`, `No issues found! (ran in 6.4s)`
  - `flutter test --no-pub --reporter expanded` → código `0`, `298/298 All tests passed!` (`1m3s`)
  - `node --test server/ocr_proxy.test.mjs` → código `0`, `6/6` passed (`374.7742ms`)
  - `flutter build apk --debug --split-per-abi --no-pub` → código `0` (`32s`)
  - `flutter build apk --debug --no-pub` → código `0` (`18s`)
  - Copiar y verificar `build/qa/AgroHoy-qa-v1.2.1-arm64.apk` y `build/qa/AgroHoy-qa-v1.2.1-universal.apk` (`apksigner verify --print-certs`, firma V2 `Android Debug`, digest `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
    - `build\qa\AgroHoy-qa-v1.2.1-arm64.apk` · `107698723` bytes · SHA-256: `6b0c8534ac27b65b36b3613ebcffa9a4bb70516bbd5475fb06ea5659c2d3f7e3`
    - `build\qa\AgroHoy-qa-v1.2.1-universal.apk` · `184566450` bytes · SHA-256: `8819968c55dcfa8e41325cc65d0fe089bccb812dc70102e1a566193bf52ea6c6`
  - `scripts/test-android-signing.ps1` → código `0`, **8/8 PASS** (`47s`, scratch temporal eliminado)
  - `git status --short` (sin `git commit`).
