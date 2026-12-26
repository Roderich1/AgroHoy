# AgroHoy — Phase 3
Goal: migrate local storage safely and deliver the offline applications workflow.
Route: sequential blocks; Antigravity Neon High exploration / Hydrogen High edits, Codex local verification. No commits; forecast ~3,500 authored lines.
Checks: baseline diff, `dart run build_runner build`, `flutter analyze`, `flutter test --reporter expanded`.

## Specs

S1. Initialize Git without a commit; validate Flutter/Dart/SQLite/photo exclusions. Correct `v_cuadre_fisico_campana` (net physical stock, real returns, active consumption) and `v_auditoria_notas_compra` (gross paper audit vs. net financial total) in both SQL schemas and their consumers.
S2. Versioned Drift v1→v2 with FK preservation, `CHECK (es_prepagado = 1 OR propietario_productor_id IS NULL)`, and `aplicacion_items.estado` (`ACTIVO` / `ANULADO`). Preserve legacy reversal history and test migration.
S3. `tryParseLocale` accepts regional input such as `1.484,82`, `1,484.82`, `Bs 80,04`; strict parsing remains unchanged.
S4. Reactive costed application list/detail, real-lot provenance, eligible-lot queries; shared FIFO preview; transactional save, adjustment, cloning, and shortage settlement. Required integration scenarios below.
S5. Material 3 Applications and Bodega actions with 48 dp targets, responsive sheets, clone preview, and requested widget coverage.
S6. Verify each block independently and final commands, no warnings, no commits.

## Tasks

- [x] T1 S1–S3 — Block 1 verified: schema, migration, audit, regional input. Risk items 1 and 3. No commit.
- [x] T2 S4 — Block 2 verified: application domain, queries and transaction boundaries; delegated via Hydrogen High. Risk item 4.
- [x] T3 S5 — Block 3 verified: offline Applications UI and Bodega settlement, delegated via Hydrogen High across disjoint surfaces; 7 new widget tests pass.
- [x] T4 S6 — staged diff and workspace verification passed: generation 0, analyze 0, 57 tests passed, no warnings or commits. Engram mirror pending.

## Log

L1 — User request, verbatim:

Actúa como orquestador y revisor usando `antigravity-worker` (o el flujo equivalente delegando la exploración e implementación a `agy -p --mode=accept-edits` si la skill no está instalada) y valida cada bloque con `git diff` (o `git diff --no-index` si aún no existe historial Git), `flutter analyze` y `flutter test`. No uses subagentes con `gpt-6.1-luna`.

Antes de escribir código, lee obligatoriamente:
1. `AGENTS.md`
2. `doc/PROJECT_CONTEXT.md`
3. `doc/DOMAIN_RULES.md`
4. `doc/ROADMAP.md` (si ya existe en el repo)
5. `database/schema.sql` y `lib/core/database/schema.drift`
6. `lib/core/database/app_database.dart` y `lib/core/utils/scaled_decimal.dart`
7. `lib/features/inventario/domain/stock_allocation_plan.dart`, `lib/features/inventario/data/stock_allocation_service.dart`, `lib/features/inventario/data/stock_allocation_adjustments.dart` y `lib/features/inventario/data/pending_shortages_repository.dart`
8. `lib/features/aplicaciones/data/aplicacion_clone_service.dart` y `lib/features/aplicaciones/presentation/aplicaciones_page.dart`
9. `lib/features/compras/data/compras_repository.dart` y `lib/features/compras/domain/invoice_discrepancy.dart`
10. `odd/tasks/agrohoy-phase-1.md` y `odd/tasks/agrohoy-phase-2.md`

Crea el archivo de seguimiento `odd/tasks/agrohoy-phase-3.md` antes de editar código. Ejecuta el trabajo en 3 bloques secuenciales y verifica que `flutter analyze` y `flutter test` pasen con código 0 al cerrar cada bloque. No hagas `git commit` automáticamente.

---

### Bloque 1 — Integridad de Esquema, Migración Drift v2 y Ajustes de Dominio

1. **Control de versiones (no destructivo):**
   - Comprueba si existe `.git`. Si no existe, inicializa `git init` verificando `.gitignore` para Flutter/Dart/SQLite/fotos locales, sin ejecutar `git commit` hasta que yo lo confirme.
2. **Correcciones sincronizadas en `database/schema.sql` y `lib/core/database/schema.drift`:**
   - **`v_cuadre_fisico_campana`:** Corrige el bug donde `total_aplicado` se calculaba como `SUM(ls.cantidad_inicial - ls.cantidad_disponible)` (lo que infla el consumo cuando hay devoluciones post-recepción). Usa **CTEs separadas** agrupadas por `(campana_id, producto_id)` para evitar duplicación de filas por joins:
     - `stock`: `stock_inicial`, `compras_recibidas`, `sobrante_teorico` y `valor_sobrante_teorico_bs` (conservando la aritmética entera partida sin overflow).
     - `aplicado`: `total_aplicado` desde `SUM(aplicacion_item_consumos.cantidad_consumida)` (consumos activos).
     - `devuelto`: `total_devuelto` desde `SUM(-cantidad_signed)` en `movimientos_kardex` donde `tipo = 'DEVOLUCION' AND lote_stock_id IS NOT NULL` (las devoluciones sin lote `DEVOLUCION_SIN_LOTE` no afectan el stock físico).
     - Expón también `compras_netas` (`compras_recibidas - total_devuelto`) y `total_disponible` neto físico (`stock_inicial + compras_recibidas - total_devuelto`), manteniendo la invariante `stock_inicial + compras_recibidas - total_devuelto - total_aplicado = sobrante_teorico`.
   - **`v_auditoria_notas_compra`:** Separa la auditoría contra el papel original del neto financiero tras devoluciones:
     - Expón `total_bruto_calculado_bs` (suma de `cantidad_comprada * precio_unit_bs` redondeada con la misma fórmula entera partida, menos `nc.descuento_global_bs`) para compararlo contra `nc.total_declarado_bs` en `diferencia_bs`.
     - Expón `total_neto_calculado_bs` (`SUM(nci.subtotal_neto_bs) - nc.descuento_global_bs`) para conciliación financiera posterior a devoluciones.
     - Revisa `compras_repository.dart`, `invoice_discrepancy.dart` y las pantallas de Compras para alinearlas con la separación bruto vs. neto y documentar que `descuento_global_bs` es solo para descuentos comerciales (no para devoluciones).
   - **`lotes_stock`:** Agrega la restricción SQL `CHECK (es_prepagado = 1 OR propietario_productor_id IS NULL)` en SQLite (y `CHECK (es_prepagado = TRUE OR propietario_productor_id IS NULL)` en PostgreSQL).
   - **`aplicacion_items`:** Agrega columna `estado` (`TEXT NOT NULL DEFAULT 'ACTIVO' CHECK (estado IN ('ACTIVO', 'ANULADO'))`).
     - En `reverseItem(String itemId)`, además de restaurar lotes, eliminar consumos activos y escribir `ANULACION_ITEM` en el Kardex, actualiza `aplicacion_items.estado = 'ANULADO'`, `updated_at = now` y `sync_status = 'PENDING'`.
     - En `AplicacionCloneService.clone(...)`, excluye automáticamente los ítems con `estado == 'ANULADO'`.
3. **Migración versionada en `lib/core/database/app_database.dart`:**
   - Incrementa `schemaVersion` (de 1 a 2) e implementa `MigrationStrategy` con `onCreate` y `onUpgrade` (manejando `PRAGMA foreign_keys = OFF/ON` si SQLite requiere reconstruir `lotes_stock` para añadir el `CHECK`, añadiendo `estado` en `aplicacion_items`, y recreando las vistas corregidas sin perder datos existentes).
4. **Helper de parseo regional en `lib/core/utils/scaled_decimal.dart`:**
   - Mantén intacto el comportamiento estricto de `ScaledDecimal.parse` / `tryParse` y agrega un helper explícito para entrada UI (ej. `tryParseLocale`) que normalice cadenas con separador de miles en formato ES/BO (`1.484,82`, `1,484.82`, prefijo `Bs` y espacios) hacia enteros escalados sin usar `double`.
5. **Tests obligatorios del Bloque 1:**
   - `v_cuadre_fisico_campana` tras compra de 50 L, devolución post-recepción de 10 L y 0 aplicaciones reales → `total_aplicado == 0`, `total_devuelto == 10`, `sobrante_teorico == 40`.
   - `v_cuadre_fisico_campana` con devolución pre-recepción (`POR_RECOGER`, `DEVOLUCION_SIN_LOTE`) + recepción parcial posterior → sin doble resta.
   - `v_auditoria_notas_compra` sobre una nota cuadrada en papel con devolución parcial posterior → `diferencia_bs == 0` en auditoría bruta y neto reducido correctamente.
   - `CHECK` de `lotes_stock` rechazando SQL directo con `es_prepagado = 0` y `propietario_productor_id != null`.
   - `reverseItem` marcando `estado == 'ANULADO'` y `AplicacionCloneService` excluyendo ítems anulados.
   - Test de migración de DB v1 -> v2 preservando filas, relaciones FK y vistas.
   - Tests unitarios de `tryParseLocale` (`1.484,82`, `1,484.82`, `Bs 80,04`, entradas inválidas).

---

### Bloque 2 — Repositorio, Casos de Uso y Providers de Aplicaciones

1. Mantén Clean Architecture (`domain/` y `data/`) en `lib/features/aplicaciones/` usando exclusivamente `ScaledDecimal` (cero `double` en cantidades, dosis o dinero):
   - **Consultas reactivas (`Stream` / Riverpod):**
     - Listado de aplicaciones de la campaña activa filtrable por productor/lote y etapa (`orden_etapa`, `nombre_etapa`), con totales de `costo_bruto_bs`, `descuento_prepagado_bs`, `saldo_neto_cobrar_bs`, `costo_por_ha` y conteo de ítems activos / pendientes de factura.
     - Detalle de una aplicación con sus `aplicacion_items` (distinguiendo claramente `ACTIVO` y `ANULADO`), y para cada ítem sus consumos `aplicacion_item_consumos` enriquecidos con origen real (`nro_nota` + `proveedor` si viene de factura, o etiqueta `Saldo inicial / Prepagado` + propietario si `nota_compra_item_id IS NULL`).
     - Consulta de `lotes_stock` elegibles para reasignar un consumo o liquidar un faltante `PENDIENTE_FACTURA` (reutilizando `stockLayerPriorityTier` / `validateEligibleStockLayer`).
   - **Vista previa (dry-run) antes de guardar:**
     - Reutiliza `planStockAllocation` (sin duplicar lógica FIFO) para calcular en memoria qué lotes consumirá una nueva línea agronómica (ej. `20 L de Nota A @ 80,00 Bs + 24 L de Nota B @ 92,00 Bs`), cuánto saldrá de prepagado vs. comprado, y si habrá faltante `PENDIENTE_FACTURA`.
   - **Operaciones transaccionales:**
     - Crear cabecera de `aplicaciones` + guardar sus ítems vía `StockAllocationService.recordItem` dentro de una sola transacción cuando se crea una fumigada completa.
     - Agregar ítem a una aplicación existente, reasignar consumo (`reassignConsumption`), anular ítem (`reverseItem`) y clonar aplicación (`AplicacionCloneService.clone`).
     - Exponer acción desde el repositorio/providers de `inventario` para liquidar alertas `PENDIENTE_FACTURA` vía `settlePendingShortage`.
2. **Tests unitarios/integración del Bloque 2:**
   - Preview FIFO multi-precio coincide exactamente con lo persistido al confirmar.
   - Creación atómica de fumigada completa con rollback si falla el último ítem con política `block`.
   - Consulta de proveniencia distingue correctamente `Factura A @ P1` vs `Factura B @ P2` vs `Prepagado`.

---

### Bloque 3 — UI Completa de Aplicaciones, Clonación y Conexión con Bodega

1. **Pestaña Aplicaciones (`lib/features/aplicaciones/presentation/`):**
   - Reemplaza la pantalla base actual (`aplicaciones_page.dart`) por un flujo Material 3 rápido para uso en campo (modo claro/oscuro, botones táctiles >= 48 dp, copy en español consistente con Compras y Bodega, sin overflows en pantallas estrechas):
     - Lista de fumigadas por campaña activa con filtros rápidos por productor/lote y etapa, mostrando costo bruto, descuento prepagado, neto a cobrar, costo/ha y badge si tiene ítems `PENDIENTE_FACTURA`.
     - **Formulario de Aplicación (`application_form_sheet.dart` o equivalente):** elegir lote/productor (soporta `N` productores), etapa (`orden_etapa` y `nombre_etapa`), hectáreas aplicadas (precargadas desde el lote, editables) y fecha.
     - **Carga de Ítems (reutilizando búsqueda por nombre canónico o alias como en Compras):** elegir modo `DOSIS_HA` o `CANTIDAD_FIJA` (aceptando `tryParseLocale`), toggle `allowCommonPrepaid`, selector de política de faltante (`Bloquear` vs. `Dejar pendiente de factura`), y **vista previa en vivo de lotes a consumir** antes de confirmar.
     - **Detalle de Aplicación (`application_detail_sheet.dart` o ruta hija):** cada fila agronómica muestra 1 sola línea limpia (ej. `44,00 L · Bs 3.808,00`), y al expandir despliega el desglose multi-lote (`20,00 L Factura A @ 80,00 + 24,00 L Factura B @ 92,00`). Incluye acciones:
       - **Reasignar lote** (`reassignConsumption`) eligiendo otro lote elegible con confirmación.
       - **Anular ítem** (`reverseItem`) con diálogo de confirmación; ítems anulados quedan visibles en sección atenuada/etiquetada `ANULADO` sin sumar al costo ni poder clonarse.
     - **Asistente de Clonación (`clone_application_sheet.dart`):** desde una fumigada existente, seleccionar 1 o varios lotes/productores destino, activar/desactivar productos puntuales (`includedItemIds`), ajustar fecha (`fechaAplicacion`) y hectáreas por lote destino (`targetAreaOverrides`), ver previsualización de cantidades escaladas (`DOSIS_HA` escalado, `CANTIDAD_FIJA` intacto) y confirmar en un único lote atómico.
2. **Conexión en Pestaña Bodega (`lib/features/inventario/presentation/`):**
   - En las alertas `PENDIENTE_FACTURA` de Bodega, agrega un botón directo **“Liquidar con lote”** que abra un selector de `lotes_stock` elegibles (cantidad total o parcial, opción `allowCommonPrepaid`) y ejecute `settlePendingShortage`.
3. **Widget tests del Bloque 3:**
   - Alta de aplicación multi-precio (44 L = 20 L @ 80 Bs + 24 L @ 92 Bs) verificando fila única y desglose expandido por factura.
   - Clonación desde la UI hacia múltiples productores desactivando un producto puntual y verificando cantidades escaladas vs. fijas.
   - Reasignación de lote y anulación de ítem desde la UI (confirmando que baja el total y pasa a `ANULADO`).
   - Liquidación de un faltante `PENDIENTE_FACTURA` desde Bodega.

---

### Cierre obligatorio
- Ejecuta `dart run build_runner build`, `flutter analyze` y `flutter test --reporter expanded` hasta que todos terminen con código 0 y cero advertencias.
- Actualiza `odd/tasks/agrohoy-phase-3.md` marcando el progreso real, decisiones y evidencia de pruebas.
- No hagas `git commit`; muéstrame al final el resumen de archivos creados/modificados, resultados de `flutter analyze`/`flutter test`, y si quedó algún ajuste pendiente.


L2 — Git initialized locally with an unborn branch and no commit. Neon High mapped migration and return edges without modifying files. Baseline SQLite probe reproduced both defects with a 50 L purchase and 10 L post-receipt return: applied showed 10 L, paper difference showed Bs 100 incorrectly. Block 1 uses two disjoint writers sharing the specified schema column contract; other blocks wait. Existing Engram lookup reported `unknown_project`.

L3 — Block 1 green. Reviewed per-block diff and reproduced corrected 0 L applied, 40 L physical, 0 gross discrepancy. Gross vs. net audit, SQL ownership CHECK, state/backfill, v1→v2 preservation/abort and locale covered by 44 passing tests; generation/analyze/test exit 0. Migration aborts without rewriting ambiguous private paid rows at v1. The synced PostgreSQL definitions were inspected, not run against a server. No commit.

L4 - Block 2 green in workspace: analyzer clean, 50 tests passed. Observed RED before the repository implementation. Preview and saved FIFO/costs agree; last-item failure rolls back stock and header. Detail groups preserve FIFO priority/date/ID rather than timestamp and random consumption UUIDs. Block 3 uses independent presentation surfaces and one integrated suite. Engram mirror pending (unknown_project).

L5 - Independent Neon High inspections reported no severe blocker in the v2 migration and Block 2 transactional/stock-eligibility boundaries. The actual migration suite is test/schema_v2_test.dart (8 tests passed on a fresh workspace re-run). The Bodega form validates open quantity; the settlement transaction remains authoritative if the balance changes after preview. Block 3 widget RED reproduced missing creation before code, then exposed narrow-screen snackbar hit-testing and detail test visibility on the integrated candidate; corrections are staged before promotion.

L6 - Block 3 and final checks green. Reviewed git diff --no-index over the allowlisted 11-file UI delta; the isolated stage and actual workspace both passed dart run build_runner build, flutter analyze, and flutter test --reporter expanded (57 tests incl. 7 new widget tests; no warnings). Proved 44 L in one line across two invoices for Bs 3808.00, multi-producer clone preserving fixed quantities, reversal as ANULADO with excluded cost and stock restored, and partial/full Bodega settlement. A 360 px dark-theme smoke test also passed in scratch. Scoped create feedback to its own Scaffold and Bodega checks quantity as typed; test assertions follow the scrollable detail and check the saved DB state rather than relying on off-screen widgets. The detail correction worker timed out with no changes; the parent completed the bounded seam correction. Native review mode is globally off; read-only assessment returned unassessable because the branch is unborn and files are untracked, so no native review ran. No commits, PostgreSQL server execution, or Android/iOS device runs.
