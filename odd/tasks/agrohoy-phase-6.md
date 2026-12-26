# AgroHoy — Phase 6

Goal: deliver professional Excel (`.xlsx`) and PDF (`.pdf`) settlement exports plus integrity-checked local offline `.zip` backup and restore (`agrohoy.sqlite` + `purchase_photos/` + `sale_photos/`).
Route: local workspace, no `git commit`; `excel: ^4.0.6`, `pdf: ^3.12.0`, `archive: ^3.6.1`, `sqlite3: ^3.5.2`, `share_plus: ^13.3.1`; exact `ScaledDecimal` / `int` / `BigInt` monetary and quantity aggregation; 360px-responsive UI and local verification.
Checks: `dart run build_runner build`, `flutter analyze`, `flutter test --reporter expanded`.

## Specs

- S1 ([roadmap](../../doc/ROADMAP.md), Phase 6 item 1): Producer Excel workbook (`.xlsx`) with 3 sheets — *Planilla Detallada* (including `Cant. Aplicada`, `Stock Prepagado`, `Cant. a Cobrar`, `Precio`, `Bruto`, `Neto`, lot breakdown, and *Inoculantes* section), *Resumen*, and *Anexo de Notas* — plus Campaign General Excel workbook with 4 sheets (*Cuadre Físico*, *Puente Financiero*, *Cuentas por Cobrar*, *Ventas de Soya y Márgenes*), using dynamic `FormulaCellValue` formulas with no omitted rows in subtotals.
- S2 (Phase 6 item 2): Clean A4 producer settlement PDF (`pdf_export_service.dart`, `pw.MultiPage`) showing campaign/producer header, emission date, financial totals, prepaid detail, inoculants, harvest/margin summary when present, and signature blocks, wired to native OS sharing via `FileShareService` (`share_plus`).
- S3 (Phase 6 item 3): Offline local backup and restore (`local_backup_service.dart`) exporting a consistent SQLite snapshot via `VACUUM INTO` plus `purchase_photos/` and `sale_photos/` into a `.zip` archive with `manifest.json`, and validating `PRAGMA integrity_check == ok`, schema version (`1..4`), required tables, and `PRAGMA foreign_key_check` BEFORE closing/overwriting the active local database, rebasing stored photo paths on restore.
- S4 (Phase 6 item 4): Automated tests verifying 3-sheet producer `.xlsx`, 4-sheet campaign `.xlsx` dynamic formulas and totals, producer `.pdf` content, full backup/wipe/restore cycle with receipt photos and corrupt/future-schema rejection, and 360px UI navigation (`CuadreHomePage` → `/inicio/exportar` → `ExportBackupPage`).

## Tasks

- [x] T1 S1/S2/S3 — Added `archive: ^3.6.1`, `sqlite3: ^3.5.2`, and `share_plus: ^13.3.1` to `pubspec.yaml`; created `export_models.dart` and `export_data_repository.dart` aggregating producer and campaign snapshots inside Drift transactions without precision loss.
- [x] T2 S1/S2 — Implemented `ExcelExportService` (3-sheet producer `.xlsx` and 4-sheet campaign `.xlsx` with dynamic `FormulaCellValue` formulas), `PdfExportService` (A4 settlement PDF with ASCII-safe text sanitization for Helvetica), and `FileShareService` (`SharePlus`).
- [x] T3 S3 — Implemented `LocalBackupService` (`createBackupZip`, `validateBackupZip`, `restoreFromBackupZip`, `listLocalBackups`) with `VACUUM INTO`, `PRAGMA integrity_check`, `PRAGMA user_version` (`1..4`), required table checks, `PRAGMA foreign_key_check`, and photo path rebasing.
- [x] T4 S2/S3 — Built `ExportBackupPage` and `exportacion_providers.dart`, wired `/inicio/exportar` in `app_router.dart` and `CuadreHomePage`.
- [x] T5 S4 — Added `test/export_excel_pdf_test.dart`, `test/local_backup_restore_test.dart`, and `test/export_backup_widget_test.dart` (360px). Verified `dart run build_runner build` (exit 0), `flutter analyze` (`No issues found!`, exit 0), and `flutter test --reporter expanded` (`+102: All tests passed!`, exit 0). No commit.

## Log

- L1 — Phase 6 completed in local workspace without `git commit`. Verified `dart run build_runner build` (exit 0), `flutter analyze` (`No issues found!`, exit 0), and `flutter test --reporter expanded` (`+102: All tests passed!`, exit 0).
