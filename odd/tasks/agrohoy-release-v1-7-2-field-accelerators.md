# AgroHoy Release `v1.7.2+27` — Aceleradores de Campo

## Estado
- **Esquema Drift:** `AppDatabase.currentSchemaVersion = 12` (sin cambios)
- **Dependencias nuevas (`pubspec.yaml`):** `0`
- **Modo:** 100% offline (`--no-pub`), sin `git commit`, sin despliegue remoto
- **Firma release:** `:app:verifyReleaseSigning` intacto (`8/8 PASS`)

## Bloques

### Bloque 1 — Voz → Prellenado Semántico Profundo + Calculadora Inline Exacta
- [x] `lib/core/utils/decimal_expression_evaluator.dart` (BigInt racional exacto, cero `double`)
- [x] `lib/core/widgets/field_decimal_input.dart` (`enableQuickMath = true`, chip `= <resultado>` ≥ 48 dp, `onFieldSubmitted`)
- [x] `lib/features/apuntes/domain/voice_prefill_resolver.dart` (umbral conservador ≥ 80 y ventaja ≥ 10)
- [x] Parámetros opcionales retrocompatibles en `ApplicationFormSheet`, `PurchaseFormSheet`, `CashMovementFormSheet`
- [x] Conexión en `QuickNoteSheet._openSuggestedDestination` (con consultas directas `db.select(...).get()` sin suscripciones de stream en tap handlers)
- [x] Gate: `flutter analyze --no-pub` + tests de Bloque 1 en verde

### Bloque 2 — Búsqueda Global Transversal desde `Hoy`
- [x] `lib/features/conciliacion/presentation/global_search_sheet.dart` (7 módulos de campaña, `SectionHeader` + `GroupedMenuCard`)
- [x] Botón `global-search-button` en `CuadreHomePage` `AppBar.actions`
- [x] Gate: `flutter analyze --no-pub` + tests de Bloque 2 en verde

### Bloque 3 — Llamar / WhatsApp Nativo (`telefono`) + Comprobante PDF Individual 1-Toque
- [x] `android/app/src/main/AndroidManifest.xml` (`<queries>` `ACTION_DIAL` `tel` y `ACTION_VIEW` `https`)
- [x] `android/app/src/main/kotlin/dev/agrohoy/agrohoy/MainActivity.kt` (`dialPhone`, `openWhatsApp`)
- [x] `lib/core/platform/field_platform_bridge.dart` (`normalizeBolivianWhatsAppPhone`, `dialPhone`, `openWhatsApp`) + fake bridges en `test/release_v1_7_0_android_field_tech_test.dart` y `test/release_v1_7_1_field_voice_gemini_test.dart`
- [x] Botones `Llamar` / `Abrir WhatsApp` (≥ 48 dp, solo si `telefono` no vacío) en `ProductoresHubPage`, `ProducerNotebookPage`, `SupplierManagementSheet`
- [x] Recibos PDF Unicode (`buildCashMovementReceiptPdfBytes` / `exportCashMovementReceiptPdfFile`, `buildThirdPartyPaymentReceiptPdfBytes` / `exportThirdPartyPaymentReceiptPdfFile`) en `pdf_export_service.dart`
- [x] Botón `Comprobante PDF` en `CashLedgerPage`, `ComprasPage._TercerosPorCobrarTab`, `ThirdPartyPaymentSheet`
- [x] Gate: `flutter analyze --no-pub` + tests de Bloque 3 en verde

### Bloque 4 — Pruebas, Documentación y APKs QA `v1.7.2+27`
- [x] Bump `pubspec.yaml` a `version: 1.7.2+27`
- [x] `test/release_v1_7_2_field_accelerators_test.dart` (`360×800`, claro y oscuro) — **11/11 PASS** (`2s`)
- [x] `flutter analyze --no-pub` — `No issues found! (ran in 3.5s)`
- [x] `flutter test --no-pub --reporter expanded` — **384/384 PASS** (`52s`)
- [x] `node --test server/ocr_proxy.test.mjs` — **15/15 PASS** (`322.7761ms`)
- [x] `flutter build apk --debug --split-per-abi --no-pub` (`43.7s`) + `flutter build apk --debug --no-pub` (`18.4s`)
- [x] Copia a `build/qa/` y verificación `apksigner verify --print-certs` (V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build/qa/AgroHoy-qa-v1.7.2-arm64.apk` · `109 750 327` bytes · SHA-256 `71f46a1f747241ebd6fe0091f3ee477a8e7d8f59eef0bf64a0a4042ea222350e`
  - `build/qa/AgroHoy-qa-v1.7.2-universal.apk` · `186 618 054` bytes · SHA-256 `f771f1da73fcd7cdda80917a8b1a25f3a196f65434fce36a6837d6fd284f971c`
- [x] `scripts/test-android-signing.ps1` — **8/8 PASS** (`42s`)
- [x] Actualizar `README.md`, `doc/GUIA_PRUEBA_APP.md` y este archivo
