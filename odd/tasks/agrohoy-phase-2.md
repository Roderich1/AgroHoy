# AgroHoy — Phase 2
Goal: extend the application stock ledger and deliver offline purchases, initial balances, and warehouse/purchase screens. Sequential delegated blocks; no commits.
Verification: review `git diff --no-index` per block, run `flutter analyze` and `flutter test` per block; final `dart run build_runner build` as well. No Git metadata present. Forecast: ~3,000–5,000 authored lines.

## Specs

- S1. `reassignConsumption`, `reverseItem`, `settlePendingShortage`, and remaining `PENDIENTE_FACTURA` by campaign/product. No private bought stock. Preserve atomic quantities, costs, and immutable Kardex history.
- S2. Optional `includedItemIds`, `fechaAplicacion`, and `targetAreaOverrides` on clone. Scale dose only. Add Phase 1 regressions requested in Block 1.
- S3. `ComprasRepository` / `ComprasService`: offline suppliers, notes and items, exact USD → BOB and strict non-blocking `> 0.50 Bs` discrepancy, receipt/return rules for all destinations and receivables.
- S4. `InventarioRepository`: initial prepaid balances and typed campaign/product stock and Kardex queries. Add `test/compras_bodega_test.dart` with all requested scenarios.
- S5. Purchase and Warehouse Material 3 screens per the original request, durable local photos, widget coverage.
- S6. Sequential diff/analyze/test and warning-free final generation; no commits; Engram and final log.

## Tasks

- [x] T1 S1–S2 — Block 1. Hydrogen High staged writer; Codex independent diff, functional and combined-ledger verification. Risk items 1 and 4. No commit.
- [x] T2 S3–S4 — Block 2 verified. Risk items 1 and 4 (purchase ledger, returns, and balances). Hydrogen High staged writer; Codex checked evidence.
- [x] T3 S5 — Block 3 verified. Separate Hydrogen High writers for Purchases and Warehouse; Codex reviewed the combined diff and widget tests.
- [x] T4 S6 — independent Neon High ledger review, targeted correction and recheck complete. Final generation, analysis and 29 tests passed. No commits.

## Log

L1 — User request (verbatim):

Actúa como orquestador y revisor usando la skill `antigravity-worker` (delega la exploración e implementación a `agy -p --mode=accept-edits` y valida cada bloque con `git diff`, `flutter analyze` y `flutter test`). No uses subagentes con `gpt-6.1-luna`.

Antes de escribir código, lee `AGENTS.md`, `doc/PROJECT_CONTEXT.md`, `doc/DOMAIN_RULES.md`, `database/schema.sql`, `lib/core/database/schema.drift` y `odd/tasks/agrohoy-phase-1.md`. Crea el documento de seguimiento `odd/tasks/agrohoy-phase-2.md` antes de editar código.

Ejecuta el trabajo en 3 bloques secuenciales y verifica que `flutter analyze` y `flutter test` pasen al cerrar cada bloque:

### Bloque 1 — Ajustes y refuerzos al motor de Fase 1
1. En `lib/features/inventario/data/stock_allocation_service.dart`, implementa dentro de transacciones atómicas de Drift:
   - `reassignConsumption`: reasigna un `AplicacionItemConsumo` existente a otro `LoteStock` elegible (devolviendo `cantidad_disponible` al lote anterior, descontando del nuevo, actualizando el consumo y registrando los movimientos compensatorios en `movimientos_kardex`).
   - `reverseItem`: anula un `AplicacionItem` restaurando `cantidad_disponible` en los lotes consumidos y registrando los contra-asientos en `movimientos_kardex`.
   - `settlePendingShortage`: liquida un consumo pendiente de factura (`movimientos_kardex` con `lote_stock_id IS NULL`) contra un `LoteStock` real disponible, creando el `AplicacionItemConsumo` correspondiente, descontando el lote y registrando el movimiento en Kardex.
2. Agrega una consulta en el módulo de inventario que reporte los faltantes `PENDIENTE_FACTURA` (`lote_stock_id IS NULL`) por campaña y producto, para que no queden invisibles frente a `v_cuadre_fisico_campana`.
3. En `lib/features/aplicaciones/data/aplicacion_clone_service.dart`, amplía `clone()` con parámetros opcionales:
   - `Set<String>? includedItemIds` para activar/desactivar productos puntuales de la receta al clonar.
   - `String? fechaAplicacion` y `Map<String, int>? targetAreaOverrides` para sobreescribir fecha o hectáreas aplicadas por lote destino.
4. En la validación de lotes comprados (`es_prepagado == 0`), exige `propietario_productor_id == null` para evitar lotes no prepagados privados ambiguos.
5. Agrega pruebas unitarias en `test/domain_engine_test.dart` cubriendo reasignación de lote, reversión de ítem, liquidación de faltante pendiente y clonación con productos filtrados.

### Bloque 2 — Motor de Compras, Devoluciones y Saldos Iniciales (Fase 2 — Dominio y Datos)
1. En `lib/features/compras/` (Clean Architecture: `domain/`, `data/`), implementa `ComprasRepository` / `ComprasService` con transacciones atómicas y `ScaledDecimal` (cero `double`):
   - CRUD offline de **Proveedores** (`proveedores`) y **Notas de Compra + Ítems** (`notas_compra`, `nota_compra_items`).
   - Conversión exacta `USD -> BOB` (`precio_unit_bs = precio_unit_orig * tipo_cambio`, escala 4) y cálculo de discrepancia usando `hasInvoiceDiscrepancy` (`|total_declarado_bs - total_calculado_bs| > 0.50 Bs`) sin bloquear el guardado.
   - Reglas estrictas por línea de factura:
     - `destino == 'CAMPANA_ACTUAL'` y `estado_entrega == 'RECIBIDO'`: crea `LoteStock` (`es_prepagado = 0`, `propietario_productor_id = null`) + movimiento `COMPRA` positivo en `movimientos_kardex`.
     - `estado_entrega == 'POR_RECOGER'`: NO crea `LoteStock` hasta invocar `markItemAsReceived()`, que cambia el estado a `RECIBIDO` y crea el lote + entrada en Kardex atómicamente.
     - `destino == 'CAMPANA_FUTURA'` o `'SIEMBRA_INOCULANTE'`: guarda la línea sin crear stock activo de la campaña actual.
     - `destino == 'TERCERO_POR_COBRAR'`: exige `tercero_nombre` no vacío, no entra a inventario y alimenta la consulta de Cuentas por Cobrar.
   - `registerReturn`: registra devoluciones parciales o totales (`cantidad_devuelta <= cantidad_comprada`), descuenta `cantidad_disponible` del `LoteStock` si el ítem ya fue recibido (rechazando si supera el disponible) y registra movimiento `DEVOLUCION` negativo en `movimientos_kardex`.
2. En `lib/features/inventario/`, implementa `InventarioRepository` para:
   - Crear **Saldos Iniciales / Prepagados** (`nota_compra_item_id = null`, `es_prepagado = 1`, `propietario_productor_id` opcional) + movimiento `SALDO_INICIAL` en `movimientos_kardex`.
   - Consultar capas de `lotes_stock` por campaña/producto (prepagado propio, prepagado común y comprado FIFO) e historial de `movimientos_kardex` filtrable.
3. Escribe pruebas unitarias en `test/compras_bodega_test.dart` cubriendo: nota mixta con los 4 destinos en una misma factura, conversión USD->BOB con alerta > 0.50 Bs, paso `POR_RECOGER -> RECIBIDO`, devolución parcial con ajuste de lote/Kardex y alta de saldo inicial prepagado.

### Bloque 3 — UI completa de Compras y Bodega (Material 3, uso rápido en campo)
1. **Pestaña Compras (`lib/features/compras/presentation/`):**
   - Gestión de proveedores y listado de notas de compra de la campaña activa con alerta visual clara cuando la diferencia supera `0,50 Bs`.
   - Formulario rápido de Nota de Compra con foto adjunta vía `image_picker` (guardando ruta local en `foto_url`), selector `BOB`/`USD` + tipo de cambio, descuento global y carga de múltiples ítems buscando productos por nombre canónico o alias, con selector de `destino` y `estado_entrega`.
   - Sub-vistas o pestañas internas para: **Notas**, **Por Recoger** (con botón directo para marcar recibido), **Devoluciones** y **Terceros por Cobrar**.
2. **Pestaña Bodega (`lib/features/inventario/presentation/`):**
   - Resumen de stock actual por producto con desglose expandible de sus capas (`lotes_stock`: precio unitario, fecha, saldo disponible y etiqueta de Prepagado / Comprado) + alerta si hay faltantes `PENDIENTE_FACTURA`.
   - Formulario para registrar **Saldo Inicial / Prepagado** (bodega común o asignado a un productor).
   - Visor de **Kardex** filtrable por producto y tipo de movimiento.
3. Actualiza las pruebas de widgets para verificar el acceso y renderizado de las nuevas pantallas de Compras y Bodega.

### Cierre obligatorio
- Ejecuta `dart run build_runner build`, `flutter analyze` y `flutter test` hasta que todo termine con código 0 y cero advertencias.
- Actualiza `odd/tasks/agrohoy-phase-2.md` y guarda las decisiones clave en Engram.
- No hagas `git commit`; entrégame al final el resumen de archivos modificados y los resultados de `flutter analyze` y `flutter test`.


L2 — Engram project recovery returned `unknown_project`; local tracking remains authoritative. The installed skill was removed in Phase 1 as requested; use its previously reviewed Antigravity workflow in an isolated profile (no MCP/plugins), pinned Gemini 4 models, scoped staged files and Codex verification. No global settings changes.
L3 — Block 1 baseline: independent paid-private FIFO probe failed as expected (the old planner admitted a private paid lot). The bounded Neon High exploration reached its print deadline without a verdict. Mandatory documents and schema were checked directly; delegated Hydrogen High implementation proceeded with the narrowed verified ledger contract.

L4 — Block 1 verified. Kept the agronomic item and immutable Kardex on reversal; active consumption rows are removed from settlement, and an explicit zero-quantity reversal marker prevents double reversal. Pending settlement uses positive null-lot offsets and a new real-lot debit. Corrected a test fixture that had introduced its target prepaid layer before paid FIFO was exercised. Reviewed `git diff --no-index`; the domain suite passed 12 tests; workspace `flutter analyze` and `flutter test` exited 0 (16 tests). An independent temporary combined settle/reassign/reverse probe also restored both lot balances and net-zero Kardex.

L5 — Block 2 verified. Baseline RED confirmed missing offline repositories. Corrected two unsupported Drift `rowid` references and made receipt/return reject inconsistent legacy lot links instead of mutating them. Reviewed `git diff --no-index`; eight focused database tests passed. Workspace `flutter analyze` had no issues and all 24 tests passed. Posted stock-backed notes protect ledger history; editable header metadata stays separate.

L6 — Block 3 verified. Phase 1 UI failed the baseline probe because it had no `Por Recoger` panel. The integrated widget tests cover purchase tabs, supplier access, non-blocking discrepancies, receipt, alias lookup, picker cancellation, stock layers, a pending shortage without a layer, Kardex filtering and the initial-balance form. A 26px overflow was fixed with wrapping Bodega badges; the purchase test was corrected to scroll and hit the actual button rather than its inner label. A separate filesystem probe proved a photo copied into app support survives source removal; device camera pick was not exercised.

L7 — Integration review found a pending purchase return had no audit event; it now posts a negative null-lot `DEVOLUCION_SIN_LOTE` without affecting physical availability. A separate probe showed a later receipt adds only the remainder to physical stock. For physical tally, use real-lot movements/available stock; null-lot movements are non-physical. Another probe passed the cross-block purchase receipt → pending settlement → item reversal → subsequent return flow. Candidate and workspace suites passed all 29 tests; workspace `dart run build_runner build`, `flutter analyze`, and `flutter test --reporter expanded` each exited 0 without warnings. No Git initialization or commits.

L8 — Scoped Neon High review flagged divergence when adding physical and non-physical Kardex movements together. Hydrogen High added the “Sin ajuste de bodega” distinction, documented the accounting rule and pinned the exact 5 L ordered / 2 L returned before pickup / 3 L physically received case. Codex reviewed the correction diff and reran generation, analyzer and all 29 tests: all exited 0 without warnings. No device camera or native builds were exercised. Engram mirror remains pending: `unknown_project`.
