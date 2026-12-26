# AgroHoy — Phase 1
Delivery: ask-on-risk; no Git repository present at intake. Forecast: ~1,600 authored lines, excluding generated output.
Verification: `dart run build_runner build --delete-conflicting-outputs`, `flutter analyze`, `flutter test`. Use `git diff --no-index` against each block baseline; this workspace has no Git metadata. No commits.

## Specs

S1. “Estructura de carpetas y dependencias (`pubspec.yaml`)”: Android and iOS; Feature-First/Clean Architecture; `drift`, `sqlite3_flutter_libs`, `path_provider`, `flutter_riverpod`, `go_router`, `uuid`, `intl`, `excel` / `pdf`, `image_picker`; six feature folders and the shared core.
S2. “Traduce fielmente `database/schema.sql` a tablas de Drift con UUID v4 generados en cliente, claves foráneas activas (`PRAGMA foreign_keys = ON`) y columnas `sync_status` (`PENDING`, `SYNCED`, `ERROR`) + `updated_at`”.
S3. “Caso multi-precio (20 L a 80 Bs + 24 L a 92 Bs = 3.808 Bs en una sola fila).” “Caso stock prepagado parcial (ej. 297 kg aplicados con 85 kg prepagados -> bruto 297 kg, neto a cobrar 212 kg).” Owner prepaid, optional common prepaid, then paid FIFO; stock allocation and Kardex atomic.
S4. “Caso escalamiento a 4+ productores en una misma campaña y cuadre financiero exacto.” Clone `DOSIS_HA` quantities based on target area; preserve absolute `CANTIDAD_FIJA` quantities.
S5. “Inicio (Cuadre)”, “Compras”, “Aplicaciones”, “Bodega”, “Productores”; functional Material 3 offline CRUD for campaigns, growers, plots and catalogue with aliases.
S6. “`dart run build_runner build` y `flutter test` pasen sin errores.” Read and honor local domain documents; validate invoice discrepancies above Bs 0.50.

S7. Move `doc/AGENTS.md` to `AGENTS.md`, correct `docs/` to `doc/`, delete `antigravity-worker.md`, replace PostgreSQL `SUM(DISTINCT cl.hectareas)` with a plot-area CTE, and change the Drift generated-cost branch from `THEN 0.00` to `THEN 0`.

## Tasks

- [x] T1 S1–S2: Android/iOS and feature-directory scaffold plus SQLite mirror, inline and independently verified; no Git metadata. Concrete routing, theme and feature behavior remain T3.
- [x] T5 S7: Block 1, cleanup and schema corrections; Hydrogen High wrote the scoped change, Codex verified it and ran all checks. No commit.
- [x] T2 S3–S4, S6: Block 2, precision, atomic FIFO, clone, invoice validation and acceptance tests; Hydrogen High wrote, Neon High reviewed and Codex verified. Risk: item 4 (atomic inventory and clone writes). No commit.
- [x] T3 S5: Block 3, offline CRUD and Material 3 navigation; Hydrogen High wrote and Codex verified the candidate, widget tests and repository probe. No commit.
- [x] T4 S6: final generation, analysis and full Flutter suite all exited 0; no commits.

## Log

L1 — User request (original prose, Markdown escapes normalized):

Actúa como un Arquitecto Senior de Flutter y especialista en sistemas Offline-First e inventario/ERP.

Antes de escribir código, lee obligatoriamente:
1. `AGENTS.md`
2. `docs/PROJECT_CONTEXT.md`
3. `docs/DOMAIN_RULES.md`
4. `database/schema.sql`

Tu objetivo es sentar las bases sólidas del proyecto móvil en Flutter (Android/iOS) siguiendo arquitectura Feature-First + Clean Architecture, con persistencia local Offline-First en Drift (SQLite) y Riverpod para gestión de estado.

### Entregables de esta Fase 1 (Fundación + Core Engine)
1. **Estructura de carpetas y dependencias (`pubspec.yaml`):**
   - Configura Flutter con `drift`, `sqlite3_flutter_libs`, `path_provider`, `flutter_riverpod`, `go_router`, `uuid`, `intl`, y paquetes para exportación (`excel` / `pdf`) y captura de fotos (`image_picker`).
   - Estructura modular por features:
     - `lib/core/` (database, theme, utils de redondeo decimal, routing)
     - `lib/features/campanas/` (campañas, productores y lotes con hectáreas)
     - `lib/features/catalogo/` (productos y alias)
     - `lib/features/compras/` (notas de compra, ítems, devoluciones, alerta de total, pendientes por recoger y terceros)
     - `lib/features/inventario/` (capas de `lotes_stock`, motor FIFO/prepagado, kardex y conteos físicos)
     - `lib/features/aplicaciones/` (fumigadas, clonación entre productores, modos `DOSIS_HA` / `CANTIDAD_FIJA`)
     - `lib/features/conciliacion/` (cuadre físico, puente financiero y liquidación por productor)

2. **Capa de Datos Local (Drift):**
   - Traduce fielmente `database/schema.sql` a tablas de Drift con UUID v4 generados en cliente, claves foráneas activas (`PRAGMA foreign_keys = ON`) y columnas `sync_status` (`PENDING`, `SYNCED`, `ERROR`) + `updated_at` para futura sincronización con PostgreSQL/Supabase.

3. **Motor de Dominio (Lógica pura + Tests Unitarios obligatorios):**
   - Implementa `StockAllocationService` dentro de transacciones atómicas de Drift:
     - Debe resolver el consumo multi-precio (ej. 44 L consumiendo 20 L de Lote A a P1 + 24 L de Lote B a P2 en un solo `AplicacionItem`).
     - Debe respetar la prioridad de lotes: prepagado del productor -> prepagado común -> stock comprado FIFO.
     - Debe calcular `costo_bruto_bs` y `costo_neto_cobrar_bs` por separado y registrar los movimientos en `movimientos_kardex`.
   - Implementa `AplicacionCloneService` para clonar una fumigada de un productor a otros N productores escalando automáticamente por sus hectáreas.
   - Escribe tests unitarios en `test/` que cubran:
     1) Caso multi-precio (20 L a 80 Bs + 24 L a 92 Bs = 3.808 Bs en una sola fila).
     2) Caso stock prepagado parcial (ej. 297 kg aplicados con 85 kg prepagados -> bruto 297 kg, neto a cobrar 212 kg).
     3) Caso escalamiento a 4+ productores en una misma campaña y cuadre financiero exacto.

4. **UI Base Funcional (Navegación y Primer Flujo):**
   - Crea una interfaz limpia, moderna y pensada para uso rápido en campo (Material 3, modo claro/oscuro, botones grandes y formularios rápidos) con navegación inferior: **Inicio (Cuadre)**, **Compras**, **Aplicaciones**, **Bodega**, **Productores**.
   - Implementa las pantallas CRUD funcionales de Campañas/Productores/Lotes y Catálogo (con alias) para poder probar el flujo real de inmediato.

### Reglas de ejecución
- Primero muéstrame el plan de archivos que vas a crear y confírmame si necesitas alguna decisión de configuración.
- Genera código tipado, limpio, sin placeholders en la lógica del motor FIFO y asegúrate de que `dart run build_runner build` y `flutter test` pasen sin errores.
[name.md](name.md)

L2 — “continua”: requested sources now saved in `doc/` and `database/`. Reviewed those sources before coding. SQL is canonical for declared storage scales, including rounded generated cents. Exact intermediate operations must not round until the schema boundary. The Engram mirror is pending if the project is not registered.

L3 — T1: Flutter scaffold created; all requested pub packages resolved. RDD globally off. Drift generation, Flutter analysis, two local database tests, and full 3-test suite passed. Native Android/iOS builds not run. SQL Drift mirror corrects hectares aggregation by plot rather than by distinct area. The unimplemented FIFO test produced a missing-service RED and was not left in the default suite. T2/T3 are disjoint independent units after the shared DB; the runtime rejected the required gpt-6.1-luna writer. No independent writer was launched. Engram mirror remains pending (unknown project); no Git repository or commits.

L4 — Independent environment/storage verifier compared the 14 tables, confirmed FK rejection and the unchanged dump after a rejected insert, and passed 1,005 subtotal probes plus mixed-layer valuation. One bounded correction added missing iOS photo usage descriptions and required module scaffolding; targeted recheck passed. Final build_runner, flutter analyze, and flutter test all exited 0 (2 DB tests + generated Flutter counter test). Platform builds not run. Cleanup of verifier scratch outside the worktree was blocked by host policy.

L5 — User authorized three sequential blocks, explicitly requesting “delega la exploración e implementación de archivos a `agy -p --mode=accept-edits` y valida cada bloque con `git diff`, `flutter analyze` y `flutter test`” and “No intentes usar subagentes con `gpt-6.1-luna`.” Use Antigravity Gemini 4 Neon High to explore and Hydrogen High to implement in a staged copy; Codex reviews diffs and runs checks. Do not initialize Git or commit. Engram recovery/mirror reports `unknown_project`.

L5.1 — User request, Markdown escapes normalized:

Actúa como orquestador y revisor usando la skill `antigravity-worker` (delega la exploración e implementación de archivos a `agy -p --mode=accept-edits` y valida cada bloque con `git diff`, `flutter analyze` y `flutter test`). No intentes usar subagentes con `gpt-6.1-luna`.

Antes de codear, revisa `doc/AGENTS.md`, `doc/PROJECT_CONTEXT.md`, `doc/DOMAIN_RULES.md`, `database/schema.sql`, `lib/core/database/schema.drift` y `odd/tasks/agrohoy-phase-1.md`.

Ejecuta el trabajo en 3 bloques secuenciales, verificando que los tests pasen al terminar cada bloque:

### Bloque 1 — Limpieza y correcciones base
1. Mueve `doc/AGENTS.md` a la raíz como `AGENTS.md` y corrige sus referencias de `docs/` a `doc/` para que coincidan con la carpeta real.
2. Elimina `antigravity-worker.md` de la raíz del repositorio.
3. En `database/schema.sql`, corrige la vista `v_liquidacion_productor` reemplazando `SUM(DISTINCT cl.hectareas)` por una CTE que sume por lote sin colapsar lotes con áreas iguales (igual que en `schema.drift`).
4. En `lib/core/database/schema.drift`, cambia `THEN 0.00` por `THEN 0` en `costo_neto_cobrar_bs`.
5. Verifica con `dart run build_runner build --delete-conflicting-outputs` y `flutter test`.

### Bloque 2 — Motor de dominio y tests obligatorios (T2 de `odd/tasks/agrohoy-phase-1.md`)
1. Implementa utilidades de precisión decimal en `lib/core/utils/` alineadas con las escalas enteras de `schema.drift` (hectáreas y montos: 2 decimales; cantidades/precios/tipo de cambio: 4; dosis: 6), redondeando solo en la frontera de almacenamiento/presentación.
2. En `lib/features/inventario/`, implementa `StockAllocationService` dentro de una transacción atómica de Drift (`db.transaction`) que:
   - Resuelva consumo multi-precio en un solo `AplicacionItem` creando N registros en `aplicacion_item_consumos`.
   - Respete estrictamente el orden de prioridad: 1) prepagado del productor (`es_prepagado = 1` y `propietario_productor_id = P`, FIFO por `fecha_ingreso`), 2) prepagado común (`es_prepagado = 1` y `propietario_productor_id IS NULL`, cuando se habilite), 3) stock comprado (`es_prepagado = 0`, FIFO por `fecha_ingreso`).
   - Descuente `lotes_stock.cantidad_disponible`, calcule `costo_bruto_bs` y `costo_neto_cobrar_bs` por separado y registre cada salida en `movimientos_kardex`.
   - Maneje el caso de stock insuficiente según `doc/DOMAIN_RULES.md`.
3. En `lib/features/aplicaciones/`, implementa `AplicacionCloneService` para clonar una aplicación de un productor a N productores escalando cantidades en modo `DOSIS_HA` según las hectáreas del lote destino y conservando intactas las cantidades en modo `CANTIDAD_FIJA`.
4. Agrega validación de discrepancia de facturas (`|total_declarado_bs - total_calculado_bs| > 0.50 Bs`).
5. Escribe tests unitarios en `test/` que cubran y pasen:
   - Caso multi-precio: 44 L consumiendo 20 L a 80 Bs + 24 L a 92 Bs = 3.808,00 Bs en una sola fila.
   - Caso prepagado parcial: 297 kg aplicados con 85 kg prepagados (bruto sobre 297 kg, neto a cobrar solo sobre 212 kg).
   - Caso escalamiento a 4+ productores en una misma campaña con clonación `DOSIS_HA`/`CANTIDAD_FIJA` y cuadre financiero exacto.
   - Alerta de discrepancia de factura > 0.50 Bs.

### Bloque 3 — UI Base y CRUDs offline (T3 de `odd/tasks/agrohoy-phase-1.md`)
1. Crea tema Material 3 (claro/oscuro, botones grandes para uso en campo) en `lib/core/theme/` y navegación con `go_router` en `lib/core/routing/`.
2. Reemplaza el contador demo en `lib/main.dart` por `ProviderScope` (Riverpod) + shell con barra de navegación inferior de 5 pestañas: **Inicio (Cuadre)**, **Compras**, **Aplicaciones**, **Bodega**, **Productores**.
3. Implementa pantallas CRUD funcionales conectadas a Drift (100% offline-first con UUID v4) para:
   - **Campañas, Productores y Lotes** (con hectáreas).
   - **Catálogo de Productos y Alias** (búsqueda y alta de nombres comerciales equivalentes).
4. Actualiza `test/widget_test.dart` para probar la nueva app y navegación real.

### Cierre obligatorio
- Ejecuta `dart run build_runner build --delete-conflicting-outputs`, `flutter analyze` y `flutter test` hasta que todo pase con código 0.
- Actualiza `odd/tasks/agrohoy-phase-1.md` marcando el progreso real y guarda las decisiones clave en Engram.
- No hagas `git commit`; muéstrame al final el resumen de archivos modificados y el resultado de `flutter analyze` y `flutter test`.

L6 — Block 1 is green. Neon High explored without edits; Hydrogen High created/corrected the authorized files and Codex integrated the two requested deletions. A local SQLite harness evaluated the portable view SELECT before and after (44 → 88 ha for equal-sized plots, gross/net unchanged); no live PostgreSQL connection. `git diff --no-index` reviewed; `dart run build_runner build --delete-conflicting-outputs`, `flutter analyze`, and `flutter test` all exited 0 (three tests). The installed build_runner reported that the deletion flag is obsolete and ignored.

L7 — Block 2 first candidate: observed RED for the absent services; the five focused tests and all eight current tests subsequently passed; analysis exited 0. An independent probe also confirmed that a shortage in a later clone rolls back an earlier clone and its stock/Kardex writes. Neon High flagged mixed-owner paid eligibility, but both the explicit requirement and domain rule 4.3 specify purchased FIFO by `es_prepagado = 0`; no new owner filter was added to that tier. A separate inconsistent `DOSIS_HA` amount was reproduced RED and routed for a scoped correction.

L8 — Block 2 is green after the bounded correction. A positive dose and the exact scaled area conversion are now validated before stock writes; the mismatch and whole-batch clone rollback each have a durable regression test. Rechecked the corrected `git diff --no-index`, and `flutter analyze` and `flutter test` exited 0 (10 tests). Pending shortages use a zero-cost, null-lot Kardex entry linked to the agronomic item, never artificial stock.

L9 — Block 3 is green. The staged navigation test first failed because `AgroHoyApp` did not exist. After implementation both widget tests passed (all five destinations and catalog search by alias). A separate in-memory probe created, updated, searched and deleted campaigns, growers, plots, products and aliases; it also checked UUID v4, pending sync state, exact hectares, and FK-restricted deletion. Codex reviewed the block's `git diff --no-index` before integration.

L10 — Final real workspace verification: `dart run build_runner build --delete-conflicting-outputs` exit 0 (obsolete flag ignored); `flutter analyze` exit 0 (no issues); `flutter test --reporter expanded` exit 0 (11 tests: 2 schema, 7 domain, 2 widgets). No Git metadata was created and no commits were made. No PostgreSQL server or mobile binaries were used for these checks. Engram mirror remains pending because the project is not registered.
