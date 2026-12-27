# AgroHoy Release `v1.9.2+32` — Reportes Ejecutivos (Excel/PDF/CSV) y Exportación Versátil a Medida

## Estado
- **Esquema Drift:** `AppDatabase.currentSchemaVersion = 12` (sin cambios)
- **Dependencias nuevas (`pubspec.yaml` / Gradle):** `0` (reutiliza `excel: ^4.0.6`, `pdf: ^3.12.0`, `Roboto-Regular.ttf` / `Roboto-Bold.ttf`)
- **Aritmética:** `ScaledDecimal` / `int` / `BigInt` (cero `double` en lógica monetaria/cantidades; solo conversión final a `DoubleCellValue` en `.xlsx`)
- **Consultas nuevas:** 100 % *one-shot* (`get()` / `getSingleOrNull()` / `customSelect(...).get()`)
- **Modo:** 100 % offline (`--no-pub`), sin `git commit`, sin despliegue remoto
- **Firma release:** `:app:verifyReleaseSigning` intacto (**8/8 PASS**)

## Bloques

### Bloque 1 — Sistema de Diseño Corporativo para Excel (`ExcelThemeBuilder`) y `Tablero Ejecutivo`
- [x] Crear `lib/features/exportacion/data/excel_theme_builder.dart` (paleta `#1E3A8A` / `#1E4E8C` / `#F8FAFC` / `#E2E8F0` / `#DBEAFE`, bordes finos `#CBD5E1`, formatos numéricos exactos, `applyTitleBanner`, `applyTableHeaders`, `autoFitColumns`)
- [x] Aplicar `ExcelThemeBuilder` en `ExcelExportService` preservando todas las coordenadas y fórmulas existentes + agregar `sheetTableroEjecutivo = 'Tablero Ejecutivo'` en `buildCampaignWorkbookBytes` (corregido getter a `totalRealNetMarginCents`)
- [x] Aplicar `ExcelThemeBuilder` en `IntegralReportExportService.buildExcel` preservando nombres de hoja, posiciones exactas (`A1`, `A2`, `A3`, `A5`, fila 6, fila 7+) y texto literal (`=1+1`)
- [x] Verificar `test/export_excel_pdf_test.dart`, `test/integral_report_export_test.dart` y `flutter analyze --no-pub` — **6/6 PASS**, `0 issues`

### Bloque 2 — Rediseño Visual Ejecutivo de Todos los PDFs
- [x] Rediseñar `PdfExportService.buildProducerSettlementPdfBytes` (banda superior azul marino `#1E3A8A`, tarjeta de metadatos, 4 KPI cards, tabla zebra con cabecera navy y alineación derecha, preservando todos los tokens y firmas)
- [x] Rediseñar recibos individuales de Caja y Terceros en `PdfExportService` (banda superior navy, monto neto semántico, desglose con bordes suaves)
- [x] Rediseñar `IntegralReportExportService.buildPdf` (banda compacta navy en `header`, tablas con cabecera repetida navy, zebra rows, resaltado de `Total`/`Saldo`, exactamente 2 fuentes embebidas Roboto)
- [x] Verificar `test/export_excel_pdf_test.dart`, `test/integral_report_export_test.dart`, `test/pdf_unicode_export_test.dart` y `flutter analyze --no-pub` — **6/6 PASS**, `0 issues`

### Bloque 3 — Exportador Versátil a Medida (`.xlsx` / `.pdf` / `.csv`) y UX Renovada de `ExportBackupPage`
- [x] Crear `lib/features/exportacion/domain/custom_export_models.dart`
- [x] Crear `lib/features/exportacion/data/custom_export_service.dart` (7 módulos con nombres exactos Drift v12, filtros opcionales fecha/productor, consultas *one-shot*, CSV UTF-8 BOM + neutralización de fórmulas solo en texto libre, `listRecentExports(limit: 5)` sincrónico para `dart:io`)
- [x] Conectar `customExportServiceProvider`, `recentExportsProvider` y `backupSupportDirProvider` en `lib/features/exportacion/presentation/exportacion_providers.dart`
- [x] Renovar `lib/features/exportacion/presentation/export_backup_page.dart` (micro-chips compactos de claridad, tarjeta `Respaldo` arriba del fold de `800 px`, tarjeta `Exportación a medida (Versátil)` + `showCustomExportSheet`, sección `Exportaciones recientes` con `Compartir`, preservando todas las etiquetas existentes)
- [x] Verificar `test/export_backup_widget_test.dart`, `test/release_v1_8_0_android_presence_and_backup_guard_test.dart` y `flutter analyze --no-pub` — **9/9 PASS**

### Bloque 4 — Pruebas de Regresión, Documentación y APK QA `v1.9.2+32`
- [x] Actualizar `pubspec.yaml` (`1.9.2+32`), `README.md` y `doc/GUIA_PRUEBA_APP.md`
- [x] Crear `test/release_v1_9_2_executive_exports_test.dart` (`360×800`, claro y oscuro) — **5/5 PASS**
- [x] `flutter analyze --no-pub` — `No issues found! (ran in 3.5s)` (`exit 0`)
- [x] `flutter test --no-pub --reporter compact` — **406/406 All tests passed!** (`exit 0`, `1m02s`)
- [x] `node --test server/ocr_proxy.test.mjs` — **20/20 PASS** (`exit 0`, `352.3777ms`)
- [x] `flutter build apk --debug --split-per-abi --no-pub` (`41.4s`) + `flutter build apk --debug --no-pub` (`7.6s`)
- [x] Copia y verificación `apksigner verify --print-certs` (V2 Android Debug `dd55ce9692782418e48c00757e85e51628c85f8edcb46af8f3d66c382b66c3dc`):
  - `build/qa/AgroHoy-qa-v1.9.2-arm64.apk` · `109 999 245` bytes · SHA-256 `f3c044424517a280eba06cc4b816c99c3339b24f49b67f1d02475b3dadc4ccba`
  - `build/qa/AgroHoy-qa-v1.9.2-universal.apk` · `186 866 972` bytes · SHA-256 `561d361e6c643978ae60320268b961d6ae9debbd8f2b880fc4131bda20527c72`
- [x] `scripts/test-android-signing.ps1` (`-GradleHome` cached 9.3.1, `-JavaHome jdk-21.0.10`, `-ScratchDirectory $env:TEMP\agrohoy-signing-v192`) — **8/8 PASS** (`exit 0`)
