# AgroHoy — Phase 7

Goal: deliver decoupled offline-first photo OCR pre-fill with human review + fuzzy alias matching and an idempotent local-to-cloud synchronization engine (`sync_status`, `updated_at`, UUID idempotency, Kardex-priority `lotes_stock` conflict resolution, photo upload tracking, and discreet top status banner), ready to plug into any remote endpoint/Supabase adapter without hardcoded keys.
Route: local workspace, no `git commit`; client-side offline-first contracts (`InvoiceScannerService`, `RemoteSyncGateway`) with in-memory fake backends (`InMemoryRemoteSyncGateway`, `OfflineInvoiceScannerService`) verified by unit & 360px widget tests.
Checks: `dart run build_runner build`, `dart analyze`, `flutter test --reporter expanded`.

## Specs

- S1 ([roadmap](../../doc/ROADMAP.md), Phase 7 item 1): Decoupled `InvoiceScannerService` (`invoice_scanner_service.dart`) + `OfflineInvoiceScannerService` fallback, `ProductAliasMatcher` (`product_alias_matcher.dart`) normalizing accents/case/punctuation and ranking `productos` + `producto_alias` with Levenshtein + token/containment scoring, and `OcrReviewSheet` (`ocr_review_sheet.dart`) wired into `PurchaseFormSheet` (`Pre-llenar OCR`) for mandatory human confirmation or clean manual fallback with photo attached.
- S2 (Phase 7 item 2): Local-only `SyncInfrastructure` (`sync_cursors`, `sync_tombstones`, `sync_apply_guard`, `sync_photo_uploads`, dirty-tracking & tombstone triggers across all 19 synced tables), `SyncEngine` (`sync_engine.dart`) executing idempotent push (parent→child upserts, child→parent tombstones) and atomic transactional pull (LWW by `updated_at`, append-only `movimientos_kardex`, Kardex-priority recalculation of `lotes_stock.cantidad_disponible` with `oversoldLot` flagging, and deduplicated photo upload tracking), plus `SyncStatusBanner` (`sync_status_banner.dart`) mounted in `AppShell` (`Sin conexión · N cambios pendientes · Sincronizado` + resolved-conflict inspector).
- S3 (Phase 7 item 3): Automated tests verifying idempotent retry after lost ACK, concurrent multi-device `lotes_stock` convergence by Kardex priority, oversold lot clamping, dirty triggers/tombstones/LWW, fuzzy alias matching, offline fallback, and 360px UI flows (`test/sync_engine_test.dart`, `test/ocr_alias_matcher_test.dart`, `test/ocr_and_sync_widget_test.dart`).

## Tasks

- [x] T1 S2 — Created `lib/core/database/sync_infrastructure.dart` and wired `SyncInfrastructure.install(this)` into `AppDatabase.migration.beforeOpen` without breaking schema v4.
- [x] T2 S2 — Implemented `sync_models.dart`, `remote_sync_gateway.dart` (`OfflineRemoteSyncGateway`), `sync_engine.dart` (`SyncEngine`), `in_memory_remote_sync_gateway.dart`, `sync_providers.dart`, and `sync_status_banner.dart` mounted in `AppShell`.
- [x] T3 S1 — Implemented `invoice_scanner_models.dart`, `invoice_scanner_service.dart` (`OfflineInvoiceScannerService`), `product_alias_matcher.dart` (`ProductAliasMatcher`), `ocr_providers.dart`, and `ocr_review_sheet.dart` wired into `PurchaseFormSheet`.
- [x] T4 S3 — Adjusted `AplicacionesPage` empty-filter `Bottom` padding (`72px`) so `Limpiar filtros` never collides with the FAB below `SyncStatusBanner` at `360px`; added `test/sync_engine_test.dart`, `test/ocr_alias_matcher_test.dart`, and `test/ocr_and_sync_widget_test.dart`.
- [x] T5 S3 — Verified `dart run build_runner build` (exit 0), `dart analyze` (`No issues found!`, exit 0), and `flutter test --reporter expanded` (`+114: All tests passed!`, exit 0). No commit.

## Log

- L1 — Phase 7 completed in local workspace without `git commit`. Verified `dart run build_runner build` (exit 0), `dart analyze` (`No issues found!`, exit 0), and `flutter test --reporter expanded` (`+114: All tests passed!`, exit 0).
