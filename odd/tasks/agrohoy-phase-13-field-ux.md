# AgroHoy — Phase 13 (Field UX)
Objective: refine field usability with the "Campo Limpio" theme, zero-friction form widgets, quick field notes inbox (Drift v8), redesigned "Hoy" home screen, "Libreta del Socio" with WhatsApp share, and "Avance del Cultivo" stage board — locally, with zero `double` in monetary/quantity logic and no `git commit`.

## Specs

- S1 — Paleta "Campo Limpio": modo claro `#F5F7FA` / `#FFFFFF` / `#DCE3EC` / `#1E4E8C` / `#111827`, modo oscuro AAA conservado (`#0B1220` / `#111827` / `#60A5FA` / `#F8FAFC`), montos destacados tabulares `22–26 sp`.
- S2 — Widgets reutilizables `FieldDateChips` (`Hoy` · `Ayer` · `Elegir fecha` ≥ 48 dp) y `CollapsibleDetailsSection` (`+ Más detalles`) integrados en `PurchaseFormSheet`, `OperatingCostFormSheet`, `CashMovementFormSheet` y `SaleLiquidationFormSheet`.
- S3 — Buzón de Apuntes Rápidos (Drift v8 `apuntes_campo`, espejo PostgreSQL, `SyncInfrastructure`, `LocalBackupService` con `field_note_photos/`): captura en 5 segundos (`QuickNoteSheet`) y bandeja con conversión atómica (`→ Nota de Compra`, `→ Costo Operativo`, `→ Caja Común`) o descarte.
- S4 — Nuevo Inicio **"Hoy"** (`CuadreHomePage` + `/inicio/cierre`): billetera principal (Caja disponible / Por cobrar), grilla 2×2 de acciones táctiles grandes + `+ Apunte rápido (5 seg)`, bandeja `"Te falta resolver"` y acceso limpio a cierre/conteos/herramientas.
- S5 — **"Libreta del Socio"** (`/productores/:producerId`): 1 pantalla viva con 4 bloques desplegables, pie fijo (Margen técnico + Saldo final a liquidar hoy) y `Compartir resumen (WhatsApp)` + `Compartir PDF`.
- S6 — **"Avance del Cultivo"** (`CropStageBoard` en `AplicacionesPage`): vista `Por etapa` | `Lista` con contadores, tarjetas aplicadas/pendientes, `Copiar mezcla de [Socio] (escalar a X ha)` preseleccionado en `CloneApplicationSheet`, `Anotar ahora` y soporte `Siembra / Inoc.`.

## Tasks

- [x] B1-T1 S1 — Paleta "Campo Limpio" en `AppTheme` y actualización de `test/theme_palette_test.dart`.
- [x] B1-T2 S2 — `FieldDateChips`, `CollapsibleDetailsSection` e integración en los 4 formularios principales.
- [x] B1-T3 S3 — Drift v8 (`apuntes_campo`), espejo `schema.sql`, `SyncInfrastructure`, `LocalBackupService`, `lib/features/apuntes/` y pruebas del Bloque 1.
- [x] B2-T4 S4 — Nuevo Inicio `"Hoy"` (`CuadreHomePage`) y pantalla dedicada `/inicio/cierre` (`CampaignClosingHubPage`).
- [x] B2-T5 S5 — `"Libreta del Socio"` (`ProducerNotebookPage`), `FileShareService.shareText` (WhatsApp), PDF y pruebas del Bloque 2.
- [x] B3-T6 S6 — `CropStageBoard` en `AplicacionesPage`, preselección en `CloneApplicationSheet` / `ApplicationFormSheet` y pruebas del Bloque 3.
- [x] T7 S1–S6 — Gates finales secuenciales (`build_runner`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`) y actualización de `doc/GUIA_PRUEBA_APP.md`.

## Log

L1 — Inicio de Fase 13 (Field UX) en local, sin `git commit`, manteniendo `ScaledDecimal`/`int`/`BigInt` exactos en toda lógica monetaria y de cantidades.
L2 — Cierre de Fase 13 (Bloques 1, 2 y 3 completados en local, sin `git commit`):
- **Bloque 1:** Paleta "Campo Limpio" (`#F5F7FA` / `#FFFFFF` / `#DCE3EC` / `#1E4E8C` / `#111827`, montos tabulares `22–26 sp`, contraste WCAG preservado), `FieldDateChips`, `CollapsibleDetailsSection` en los 4 formularios principales, Drift v8 (`apuntes_campo`, espejo `database/schema.sql`, `SyncInfrastructure`, `LocalBackupService` con `field_note_photos/`), módulo `lib/features/apuntes/` (`QuickNoteSheet`, `FieldNotesInboxPage`, conversión atómica) y `test/phase13_block1_field_ux_test.dart`.
- **Bloque 2:** Nuevo Inicio `"Hoy"` (`CuadreHomePage` con billetera Caja disponible / Por cobrar, grilla 2×2, `+ Apunte rápido (5 seg)`, bandeja `"Te falta resolver"` y acceso a `/inicio/cierre` `CampaignClosingHubPage`), `"Libreta del Socio"` (`ProducerNotebookPage` en `/productores/:producerId` con 4 bloques desplegables, pie fijo y `Compartir resumen (WhatsApp)` via `FileShareService.shareText` + `Compartir PDF`), y `test/phase13_block2_home_and_notebook_test.dart`.
- **Bloque 3:** Tablero `"Avance del Cultivo"` (`CropStageBoard` en `AplicacionesPage` con `SegmentedButton` `Por etapa` | `Lista`, chips con contador `aplicados/total`, soporte `Siembra / Inoc.`, `Copiar mezcla de [Socio] (escalar a X ha)` con `initialTargetPlotIds` en `CloneApplicationSheet` y `initialPlotId`/`initialStageOrder`/`initialStageName` en `ApplicationFormSheet`). Corrección UX real en 360×800: el `EmptyStateView` con filtros activos ahora usa `SingleChildScrollView(padding: EdgeInsets.only(bottom: 96))` para que el FAB no tape `Limpiar filtros`. Tests adaptados: `test/phase13_block3_crop_stage_board_test.dart`, `test/application_form_widget_test.dart`, `test/seed_treatment_widget_test.dart` y `test/ventas_widget_test.dart`.
- **Gates finales secuenciales:**
  1. `dart run build_runner build` → exit 0 (`Built with build_runner/aot in 15s; wrote 90 outputs.`)
  2. `flutter analyze --no-pub` → exit 0 (`No issues found! (ran in 8.8s)`)
  3. `flutter test --no-pub --reporter expanded` → exit 0 (`00:32 +233: All tests passed!`)
  4. `node --test server/ocr_proxy.test.mjs` → exit 0 (`tests 6, suites 0, pass 6, fail 0`)
