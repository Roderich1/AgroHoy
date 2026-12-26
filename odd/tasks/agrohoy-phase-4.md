# AgroHoy — Phase 4
Goal: complete offline seed treatment, physical reconciliation, financial bridge and campaign carryover.
Route: local workspace, no commits; Antigravity bounded delegation and local validation. Forecast: ~4,000 authored lines across five units (advisory).
Checks: `dart run build_runner build`, `flutter analyze`, `flutter test --reporter expanded`.

## Specs

- S1 ([roadmap](../../doc/ROADMAP.md), item 1): “Tratamiento de Semilla / Inoculantes (`DOSIS_TN_SEMILLA`)”; “`bolsas_semilla`, `peso_bolsa_kg`, `tn_semilla` derivada”; “usando las mismas capas `lotes_stock` y devoluciones”, “separando subtotal foliar vs. subtotal inoculantes”; “conciliación automática de bolsas/toneladas vs. litros netos retenidos por campaña”.
- S2 (roadmap item 2): “cargar sobrante real por producto, calcular desvío (`físico - teórico`) y valorizar con semáforo de alertas”; “Inicial + Compras Netas − Aplicado vs. Sobrante Físico”.
- S3 (roadmap item 2 and DOMAIN_RULES §5): “Egreso Neto Campaña (`CAMPANA_ACTUAL`, sin terceros ni campaña futura) vs. Cobros Netos a Productores + Valor del Sobrante Físico = Diferencia de Caja (`%`)”; “`POR_RECOGER`, faltantes `PENDIENTE_FACTURA`, stock `CAMPANA_FUTURA` y cuentas `TERCERO_POR_COBRAR` (con registro de abonos/pagos de terceros)”.
- S4 (roadmap item 3): “Cerrar campaña y abrir siguiente”; “Bloquea modificaciones sobre la campaña cerrada (`estado = CERRADA`)”; “Convierte cada sobrante físico validado en un `lote_stock` inicial (`es_prepagado = 1`) en la nueva campaña (común o con `propietario_productor_id`)”; “Traslada automáticamente los ítems comprados con `destino = CAMPANA_FUTURA` como stock activo de la nueva campaña”.
- S5 (roadmap item 4): “3+ productores, compras mixtas, devoluciones, inoculantes por `L/TN`, prepagado parcial, conteo físico con desvío y arrastre a nueva campaña con cuadre exacto al centavo”.

## Tasks

- [x] T1 S2 — Physical count records and live dashboard; stock and Kardex unchanged. Hydrogen High with repository and 360 px widget proofs.
- [x] T2 S1 — Seed treatment with an explicit DOSIS_TN_SEMILLA overlay, exact bag/tonne arithmetic and v3 migration. Hydrogen High; risks 1 and 3. PostgreSQL definitions mirrored but not executed against a server.
- [x] T3 S3 — Exact cash bridge, operational summaries and third-party BOB payments. Hydrogen High on disjoint surfaces; risk item 4, covered by DB and 360 px widget tests.
- [x] T4 S4 — Confirmed deviation policy implemented in `CampaignCloseService` (`closeCampaignAndCarryOver`): atomic Drift transaction validating explicit counts (distinguishing `0` from uncounted), stale counts and open `PENDIENTE_FACTURA` shortages; manual lot/owner shortage deductions & reference-cost surplus allocations with `AJUSTE_CONTEO` Kardex before carryover; campaign lock (`CERRADA`) + write guards across all campaign repositories; prepaid carryover (`es_prepagado = 1`, `SALDO_INICIAL`), `conteos_fisicos.traspasado_campana_id` linking, `CAMPANA_FUTURA` (`RECIBIDO`) transfer (`es_prepagado = 0`, `COMPRA`), and 4-step `CampaignCloseWizardSheet` from `CuadreHomePage` with 1-tap pre-fill on single common lots.
- [x] T5 S5 — End-to-end carryover test (`test/campaign_close_e2e_test.dart`), service/guard tests (`test/campaign_close_service_test.dart`), and 360px wizard widget test (`test/campaign_close_wizard_widget_test.dart`) added and verified; `dart run build_runner build`, `flutter analyze`, and `flutter test --reporter expanded` (92 passing tests) all exited 0. No commit.

## Log

L1 — “Analiza el roadmap y continua con la siguiente fase”

L2 — Phase 3 evidence in `odd/tasks/agrohoy-phase-3.md` (57 passing tests, no commit). Phase 4 is next; roadmap status was stale. Existing schemas already provide `conteos_fisicos`, stored variance, capture-time reference price and transfer marker. A count is an observation and does not silently adjust FIFO or Kardex. Engram mirror pending (`unknown_project`).

L3 — Neon High mapped immutable seed-treatment records, stock receipt/return seams and campaign write paths. Use an additive v3 overlay with explicit `DOSIS_TN_SEMILLA` linked to the shared allocation ledger, not a fake hectare dose. Legacy seed receipts without lots are not backfilled. Read-only historic counts remain available. A scale-4 kg weight is scale-7 tonnes without rounding; allocate on a single rounding at quantity scale 4.

L4 — The cash bridge follows DOMAIN_RULES §5, values the latest observed counts only, and makes an incomplete valuation explicit. Third-party payments are transactional and alter outstanding receivables without changing inventory or producer cash recovery. An item with payments cannot be edited away; returning merchandise after a collection exposes credit without deleting the payment.

L5 — Git no-index diffs reviewed. Stage and workspace both passed generation, analyzer and 87 tests, including v1→v3 and v2→v3 migration, 360 px counts/seed/collection, exact multi-price/prepaid/returns, and guard against adding a foliar item onto a seed treatment. Independent Neon High inspected v3 migration/FK integrity and atomic collection; partial collections were verified as the requested abonos. A separate narrowly scoped counts/bridge reviewer timed out without a usable verdict; functional tests passed. Native RDD was globally off, and read-only native assessment was unassessable with the unborn branch/untracked files. No Git commit, no PostgreSQL server run, no device builds; Engram mirror pending.

L6 — Confirmed deviation policy and Phase 4 closure completed: `CampaignCloseService` executes validation, `AJUSTE_CONTEO` movements, `CERRADA` status lock, next-campaign creation/activation, `es_prepagado = 1` + `SALDO_INICIAL` carryover, `conteos_fisicos.traspasado_campana_id` linking, and `CAMPANA_FUTURA` (`RECIBIDO`) transfer inside one Drift transaction without mutating closing `lotes_stock.cantidad_disponible` (preserving historical `v_cuadre_fisico_campana` integrity). Closed-campaign write guards enforced across `CampanasRepository`, `ComprasRepository`, `InventarioRepository`, `StockAllocationService`, `AplicacionesRepository`, `AplicacionCloneService`, `SeedTreatmentRepository`, `ConciliacionRepository`, and `ThirdPartyPaymentsRepository`. 4-step `CampaignCloseWizardSheet` wired into `CuadreHomePage` with 1-tap confirmation for single common lots. Full verification passed (`dart run build_runner build`, `flutter analyze`, `flutter test --reporter expanded`: 92 passing tests, exit code 0). No `git commit`.
