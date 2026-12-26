# AgroHoy — Phase 12.5
Objective: local financial and OCR polish, with no production deployments or Git commits.
Verification at each block: `dart run build_runner build`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded`, `node --test server/ocr_proxy.test.mjs`.

## Specs

- S1 — “Migración versionada `v6 → v7` en `AppDatabase` (`currentSchemaVersion = 7`) espejada 1:1 en `database/schema.sql` y compatible con `LocalBackupService`”.
- S2 — “Corrige la ambigüedad de `ANTICIPO_SOCIO` sin romper filas legadas”; “Actualiza `CashMovementFormSheet` y `CashLedgerPage` para que los retiros/anticipos a socios y el saldo inicial libre sean obvios y sin confusión de signo.”
- S3 — “Actualiza `OperatingCostFormSheet` y `OperatingCostsPage` para ofrecer el toggle **Por cantidad / Monto total**, selector **BOB / USD + TC**, unidad editable y estado `COBRADO / FIADO` cuando la categoría es venta de semilla a terceros.”
- S4 — “**Margen técnico del cultivo (con prepagados)**” y “**Saldo neto a liquidar hoy (respetando prepagados, anticipos y cruces)**”.
- S5 — “Switch opcional 1-toque `"Registrar también en Caja Común"` (`Compras`, `Ventas`, `Costos Operativos`, `Abonos Terceros`)” y “Cierre de Campaña extendido a Caja Común y Saldos de Socios”.
- S6 — “OCR para Gastos Rápidos (`quick_expense`) y Configuración de Sesión sin Fricción”.

## Tasks

- [x] B1-T1 S1 — Inline: Drift v7 migration, PostgreSQL mirror, legacy upgrades and backup support. RED → GREEN; v6 historical ledger/allocation/scan data preserved. Risk 1/4.
- [x] B1-T2 S2 — Codex parallel: signed cash movements, opening and legacy partner claims. Origin and opening partial uniqueness tested. Risk 1/4.
- [x] B1-T3 S3 — Codex parallel: exact BOB/USD operating entries and seed receivables. Tractor Bs 103,745.00, seed Bs 139,200.00 and harvest Bs 22,856.22 after diesel. Risk 1/4.
- [x] B2-T4 S4/S5 — Integrate settlement/reporting, optional atomic cash links and campaign carry-forward; run only after B1 gates pass. Risk 1/3/4.
- [x] B3-T5 S6 — Extend parser, isolated proxy contract, queue and capture/review; run only after B2 gates pass. Risk 2/4.
- [x] T6 S1–S6 — Independent verification, four final commands, domain-rule and progress documentation.

## Log

L1 — User request (verbatim):

Actúa como Arquitecto Senior de Flutter y Backend/SQLite (Codex only, espacio de trabajo local, sin `git commit`, sin desplegar servicios remotos ni guardar secretos en el repositorio).

Antes de escribir código, lee obligatoriamente:
1. `AGENTS.md` y `doc/DOMAIN_RULES.md`
2. `database/schema.sql` y `lib/core/database/app_database.dart`
3. `lib/core/database/operating_costs.drift`, `lib/core/database/cash_ledger.drift`, `lib/core/database/scan_jobs.drift` y `lib/core/database/sync_infrastructure.dart`
4. `lib/features/caja_comun/domain/cash_ledger.dart`, `lib/features/caja_comun/data/cash_ledger_repository.dart` y `lib/features/caja_comun/presentation/cash_movement_form_sheet.dart`
5. `lib/features/costos_operativos/domain/operating_cost_models.dart`, `lib/features/costos_operativos/data/operating_costs_repository.dart` y `lib/features/costos_operativos/presentation/operating_cost_form_sheet.dart`
6. `lib/features/ventas/domain/producer_profitability.dart`, `lib/features/ventas/data/ventas_repository.dart` y `lib/features/ventas/presentation/ventas_page.dart`
7. `lib/features/conciliacion/domain/campaign_close_models.dart`, `lib/features/conciliacion/data/campaign_close_service.dart` y `lib/features/conciliacion/presentation/campaign_close_wizard_sheet.dart`
8. `lib/features/exportacion/data/integral_report_builder.dart` y `lib/features/exportacion/data/local_backup_service.dart`
9. `lib/features/ocr/domain/scan_extraction.dart`, `lib/features/ocr/data/scan_queue_repository.dart`, `lib/features/ocr/presentation/scan_runtime.dart`, `lib/features/ocr/presentation/scan_queue_sheet.dart` y `server/ocr_proxy.mjs`

Crea el archivo de seguimiento `odd/tasks/agrohoy-phase-12-5-logic-polish.md` antes de editar código. Ejecuta el trabajo en **3 bloques secuenciales** verificando `dart run build_runner build`, `flutter analyze --no-pub`, `flutter test --no-pub --reporter expanded` y `node --test server/ocr_proxy.test.mjs` al cerrar cada bloque correspondiente. Cero `double` en lógica monetaria/cantidades (usar exclusivamente `ScaledDecimal` / `int` / `BigInt`).

---

### Bloque 1 — Migración Drift v6 → v7, Caja Común y Costos Operativos Flexibles (Ajustes 1 y 2)

1. **Migración versionada `v6 → v7` en `AppDatabase` (`currentSchemaVersion = 7`) espejada 1:1 en `database/schema.sql` y compatible con `LocalBackupService`:**
   - Verifica que `v1/v2/v3/v4/v5/v6 → v7` migren sin pérdida de datos y manteniendo `PRAGMA foreign_keys = ON` + `_assertNoForeignKeyViolations()`.

2. **Ajuste 1 — Caja Común (`cash_ledger.drift`, `cash_ledger.dart`, `cash_ledger_repository.dart` y UI):**
   - Corrige la ambigüedad de `ANTICIPO_SOCIO` sin romper filas legadas:
     - Amplía las categorías permitidas en `caja_movimientos`:
       - `SALDO_INICIAL_CAJA` (ingreso de apertura **sin** exigir `campana_origen_id`, para arrancar a usar la app con dinero ya existente en cuenta; máximo 1 por campaña o claramente sumado en `openingCents`).
       - `APORTE_SOCIO` (`isOutflow = false`, requiere `productor_id`: dinero que aporta un socio a la caja común).
       - `RETIRO_ANTICIPO_SOCIO` (`isOutflow = true`, requiere `productor_id`: anticipo o retiro en efectivo que **sale** de caja a cuenta de la campaña del socio).
       - Conserva `ANTICIPO_SOCIO` por compatibilidad hacia atrás (renombrando etiqueta a *"Aporte / anticipo recibido de socio"* o migrando su semántica con claridad) y `PAGO_SOCIO` (*"Liquidación / pago final a socio"*, `isOutflow = true`, requiere `productor_id`).
     - Agrega columnas opcionales de vínculo idempotente en `caja_movimientos` para el Bloque 2:
       - `origen_tabla TEXT CHECK (origen_tabla IS NULL OR origen_tabla IN ('notas_compra', 'liquidaciones_venta', 'costos_operativos', 'tercero_abonos'))`
       - `origen_id TEXT`
       - Índice único parcial: `CREATE UNIQUE INDEX idx_caja_movimientos_origen ON caja_movimientos (origen_tabla, origen_id) WHERE origen_tabla IS NOT NULL AND origen_id IS NOT NULL;`
       - `CHECK ((origen_tabla IS NULL) = (origen_id IS NULL))`
     - Actualiza `CashPartnerBalance` para desglosar claramente: `aporteCents` (incluyendo `APORTE_SOCIO` + `ANTICIPO_SOCIO`), `retiroAnticipoCents` (`RETIRO_ANTICIPO_SOCIO`), `pagoFinalCents` (`PAGO_SOCIO`), `compensationInCents` y `compensationOutCents`, con `balanceCents = (aporteCents - retiroAnticipoCents - pagoFinalCents) + (compensationInCents - compensationOutCents)`.
     - Actualiza `CashMovementFormSheet` y `CashLedgerPage` para que los retiros/anticipos a socios y el saldo inicial libre sean obvios y sin confusión de signo.

3. **Ajuste 2 — Costos Operativos Versátiles (`operating_costs.drift`, `operating_cost_models.dart`, `operating_costs_repository.dart` y UI):**
   - Amplía `costos_operativos` en v7:
     - `modo_registro TEXT NOT NULL DEFAULT 'CANTIDAD_PRECIO' CHECK (modo_registro IN ('CANTIDAD_PRECIO', 'MONTO_DIRECTO'))`
     - `unidad TEXT NOT NULL DEFAULT 'global' CHECK (unidad IN ('bolsa', 'kg', 'TN', 'ha', 'turril', 'hora', 'global'))`
     - `moneda TEXT NOT NULL DEFAULT 'BOB' CHECK (moneda IN ('BOB', 'USD'))`
     - `tipo_cambio INTEGER NOT NULL DEFAULT 10000 CHECK (tipo_cambio > 0 AND tipo_cambio BETWEEN 1 AND 9999999999)`
     - `precio_unitario_orig INTEGER NOT NULL DEFAULT 10000 CHECK (precio_unitario_orig >= 0 AND precio_unitario_orig BETWEEN 0 AND 999999999999)`
     - `estado_cobro TEXT CHECK (estado_cobro IS NULL OR estado_cobro IN ('COBRADO', 'FIADO'))` *(solo aplicable a `VENTA_SEMILLA_TERCERO`)*
     - `tercero_nombre TEXT CHECK (tercero_nombre IS NULL OR length(trim(tercero_nombre)) BETWEEN 1 AND 120)` *(obligatorio cuando `estado_cobro = 'FIADO'`)*
   - Reglas de cálculo exacto (cero `double`):
     - En `MONTO_DIRECTO`: el usuario ingresa solo el monto total (en `BOB` o `USD` × `tipo_cambio`) sin inventar horas/unidades; el sistema almacena `cantidad = 10000` (1,0000 `global`) y `precio_unitario_bs` equivalente exacto para preservar los `CHECK` y el prorrateo.
     - En `CANTIDAD_PRECIO`: soporta `BOB` o `USD` × `tipo_cambio` (`precio_unitario_bs = multiplyAndRescale(precio_unitario_orig, 4, tipo_cambio, 4, targetScale: 4)`) y unidad editable por el usuario (ej. `ABONO_BASE` en `bolsa`, `kg` o `TN`; `SEMILLA` en `bolsa` o `TN`; `COSECHA` en `ha`).
     - Flexibiliza el descuento de diésel en `COSECHA`: mantén `CHECK (descuento_diesel_bs = 0 OR categoria = 'COSECHA')`, pero haz que `referencia` sea **opcional** (no obligatoria).
     - En `VENTA_SEMILLA_TERCERO`: permite marcar `COBRADO` o `FIADO` (con `tercero_nombre`), exponiendo una consulta de cuentas por cobrar de semilla fiada para que no se pierdan deudas como las bolsas de semilla a terceros.
   - Actualiza `OperatingCostFormSheet` y `OperatingCostsPage` para ofrecer el toggle **Por cantidad / Monto total**, selector **BOB / USD + TC**, unidad editable y estado `COBRADO / FIADO` cuando la categoría es venta de semilla a terceros.

4. **Tests obligatorios del Bloque 1:**
   - Migración `v1 → v7` y `v6 → v7` preservando datos, FKs y valores por defecto en filas previas.
   - `SALDO_INICIAL_CAJA` sin campaña previa + `RETIRO_ANTICIPO_SOCIO` restando de caja y del saldo del socio + `APORTE_SOCIO` sumando.
   - Costo operativo en `MONTO_DIRECTO` (ej. trabajo de tractor Bs 103.745), costo en `USD × TC` (ej. semilla 25 TN × 800 USD × 6,96 = Bs 139.200 y cosecha 40,16 ha × 90 USD × 6,96 − Bs 2.300 diésel sin referencia obligatoria), y `VENTA_SEMILLA_TERCERO` en estado `FIADO` con consulta por cobrar.

---

### Bloque 2 — Doble Vista de Liquidación del Socio, Vínculo 1-Toque con Caja y Cierre Completo (Ajustes 3, 4 y 5)

1. **Ajuste 3 — Margen Técnico del Cultivo vs. Saldo Neto a Liquidar Hoy (`producer_profitability.dart`, `ventas_repository.dart`, `integral_report_builder.dart`, `ventas_page.dart`):**
   - Mantén intacto `realNetMarginCents` como **Margen técnico del cultivo** (usa `foliarGrossCents + inoculantGrossCents + operatingCostCents - seedSaleRevenueCents`, útil para evaluar rendimiento real incluyendo insumos prepagados).
   - Agrega en `ProducerProfitabilityRow` (sin romper constructores existentes — parámetros opcionales con defaults seguros):
     - `campaignCashResultCents` = `grossRevenueCents - (foliarNetCents + inoculantNetCents) - operatingCostCents + seedSaleRevenueCents` *(respeta el stock prepagado, nunca lo cobra dos veces)*.
     - `partnerAccountNetCents` = `CashPartnerBalance.balanceCents` del productor en esa campaña (aportes − retiros/anticipos − pagos finales + compensaciones recibidas − compensaciones cedidas).
     - `netPayableTodayCents` = `campaignCashResultCents + partnerAccountNetCents` *(monto real a transferir o cobrar hoy)*.
   - Actualiza `VentasRepository.getCampaignProfitability` (leyendo `CashLedgerRepository.getSnapshot` dentro de la misma consistencia) y `VentasPage` + `IntegralReportBuilder` (Excel y PDF) para mostrar ambos valores con etiquetas inequívocas:
     - **Margen técnico del cultivo (con prepagados)**
     - **Saldo neto a liquidar hoy (respetando prepagados, anticipos y cruces)**

2. **Ajuste 4 — Switch opcional 1-toque `"Registrar también en Caja Común"` (`Compras`, `Ventas`, `Costos Operativos`, `Abonos Terceros`):**
   - Agrega parámetro opcional `bool registerInCashLedger = false` (default `false` para no alterar comportamiento ni tests existentes) en:
     - `ComprasRepository.createPurchaseNote` → si `true`, registra un asiento `GASTO_AGRICOLA` por el monto neto pagado en `caja_movimientos` con `origen_tabla = 'notas_compra'` y `origen_id = noteId` dentro de la **misma transacción**.
     - `VentasRepository.createLiquidation` (solo si `estadoPago == 'PAGADA'`) → si `true`, registra `PAGO_INDUSTRIA` con `origen_tabla = 'liquidaciones_venta'`, `origen_id = liquidationId` dentro de la misma transacción.
     - `OperatingCostsRepository.save` → si `true` (y si es `VENTA_SEMILLA_TERCERO`, solo cuando `estadoCobro == 'COBRADO'`), registra `GASTO_AGRICOLA` o `INGRESO_OTRO` con `origen_tabla = 'costos_operativos'`, `origen_id = costId` dentro de la misma transacción.
     - `ThirdPartyPaymentsRepository.recordPayment` → si `true`, registra `RECUPERACION_PRESTAMO` (o `INGRESO_OTRO`) con `origen_tabla = 'tercero_abonos'`, `origen_id = paymentId` en la misma transacción.
   - Protege contra doble asiento usando el índice único `(origen_tabla, origen_id)` y muestra el switch (apagado por defecto) en `PurchaseFormSheet`, `SaleLiquidationFormSheet` y `OperatingCostFormSheet`.

3. **Ajuste 5 — Cierre de Campaña extendido a Caja Común y Saldos de Socios (`campaign_close_models.dart`, `campaign_close_service.dart`, `campaign_close_wizard_sheet.dart`):**
   - En `CampaignClosePreview`, añade la vista previa de cierre financiero:
     - `closingCashBalanceCents` (saldo corrido actual de `caja_movimientos`).
     - `openPartnerBalances` (lista de productores con `netPayableTodayCents != 0`).
   - En `CampaignCloseService.closeCampaignAndCarryOver`, añade opciones **opcionales** (default `false` para preservar 100% compatibilidad con tests existentes):
     - `bool carryOverCashBalance = false`: si `true` y `closingCashBalanceCents > 0`, inserta atómicamente `ARRASTRE_CAMPANA` en la nueva campaña referenciando `campana_origen_id = closingCampaignId` con fecha >= fecha de cierre (y rechaza con mensaje claro si el saldo es negativo o ya fue arrastrado).
     - `bool carryOverPartnerBalances = false`: si `true`, para cada socio con saldo pendiente que también tenga lote/participación en la nueva campaña (o creando el asiento de apertura correspondiente de socio según el diseño de `caja_movimientos` / `compensaciones_socios` sin alterar la caja física cuando es un saldo por pagar/cobrar), traslada el arrastre con trazabilidad explícita y advierte si algún socio con saldo aún no existe en la campaña destino.
   - Actualiza `CampaignCloseWizardSheet` con una tarjeta/toggle clara en el resumen del cierre para activar estos arrastres.

4. **Tests obligatorios del Bloque 2:**
   - Productor con stock prepagado + costo operativo + retiro/anticipo en caja + compensación bilateral → `realNetMarginCents`, `campaignCashResultCents` y `netPayableTodayCents` exactos al centavo y presentes en `IntegralReportBuilder` (Excel y PDF).
   - Switch `"Registrar también en Caja Común"` en Compra, Venta pagada y Costo Operativo: atomicidad (si falla, hace rollback completo) y rechazo de duplicado sobre el mismo `(origen_tabla, origen_id)`.
   - Cierre de campaña con `carryOverCashBalance: true` arrastrando el saldo de caja atómicamente a la nueva campaña y bloqueando doble arrastre.

---

### Bloque 3 — OCR para Gastos Rápidos (`quick_expense`) y Configuración de Sesión sin Fricción (Ajuste 6)

1. **Extensión de esquema y proxy OCR (`scan_jobs.drift`, `database/schema.sql`, `scan_extraction.dart`, `server/ocr_proxy.mjs`):**
   - Amplía `scan_jobs.kind` a `('purchase', 'grain', 'quick_expense')` en la migración `v7`.
   - En `server/ocr_proxy.mjs`, agrega soporte estricto para `kind = 'quick_expense'` devolviendo `header` (`date`, `supplier` / proveedor o chofer, `currency`, `exchangeRate`, `total`, `notes`) y `lines` opcionales (`label`, `quantity`, `unitPrice`, `subtotal`, `notes`) para recibos sueltos de flete, cosecha, diésel o gastos de caja. Mantén validación estricta JSON schema y cero persistencia de imágenes en el proxy.
   - En `scan_extraction.dart`, añade auditoría determinista con `ScaledDecimal` para `quick_expense` (validación `cantidad * precio == subtotal` y `total` cuando existan) resaltando campos en `uncertain`.

2. **Flujo de revisión y confirmación de `quick_expense` + hoja de conexión OCR (`scan_queue_sheet.dart`, `scan_runtime.dart`):**
   - Permite encolar fotos con `kind = 'quick_expense'` desde la cola de escaneo y, al confirmar una extracción lista, elegir destino:
     - **Guardar como Costo Operativo** (pre-llena `OperatingCostFormSheet`), o
     - **Guardar como Movimiento de Caja** (pre-llena `CashMovementFormSheet`),
     marcando el `scan_job` como `CONFIRMADO` en la misma transacción atómica (o vinculando `record_id` de forma at-most-once como en `purchase` y `grain`).
   - Agrega en `ScanQueueSheet` un botón/diálogo limpio **"Configurar conexión OCR"** en español que permita al usuario ingresar/actualizar en memoria de sesión (sin persistir tokens en disco ni hardcodear claves en el APK) el origen HTTPS del proxy (override opcional sobre `AGROHOY_OCR_ORIGIN`) y su token de sesión, mostrando claramente si está **Conectado** o **Solo offline (en cola)**.

3. **Tests obligatorios del Bloque 3:**
   - `server/ocr_proxy.test.mjs`: prueba nueva para `kind = 'quick_expense'` (extracción válida + rechazo de esquema inválido).
   - Flutter unit/widget tests: encolado y confirmación atómica de `quick_expense` hacia `OperatingCostsRepository` y `CashLedgerRepository`, migración `scan_jobs` v6→v7 y configuración de sesión OCR desde `ScanQueueSheet`.

---

### Cierre Obligatorio
- Ejecuta en orden:
  1. `dart run build_runner build --delete-conflicting-outputs` (o `dart run build_runner build`)
  2. `flutter analyze --no-pub` (debe salir 0, sin issues)
  3. `flutter test --no-pub --reporter expanded` (todas las pruebas existentes + nuevas en verde, exit 0)
  4. `node --test server/ocr_proxy.test.mjs` (todos en verde, exit 0)
- Actualiza `odd/tasks/agrohoy-phase-12-5-logic-polish.md`, `doc/DOMAIN_RULES.md` (reflejando `SALDO_INICIAL_CAJA`, `RETIRO_ANTICIPO_SOCIO` y la distinción Margen Técnico vs. Saldo Neto a Liquidar) y `SyncInfrastructure.syncedTables` si corresponde.
- No hagas `git commit`; muéstrame al final el resumen exacto de archivos creados/modificados y la salida de los 4 comandos de verificación.

L2 — Existing local database is v6. Going directly from a legacy version to v7 and restoring a v6 snapshot are separate paths. No financial write or document will be sent to a live service. Engram mirror pending.

L3 — Block 1 closed: build_runner 0; analyze 0, no issues; Flutter 205 passed; Node proxy 5 passed. In-process PostgreSQL fixture and independent SQLite/exact-money probes passed. Full transcript: \`build/qa/fase12-5-B1-verificado.log\`. v7 already reserves the \`quick_expense\` kind and the partner carry table to avoid a second upgrade number; corresponding workflows are implemented only in their own blocks.

L4 — Blocks 2 & 3 closed and verified locally (no \`git commit\`, no remote deployment, no secrets stored):
- Block 2 verified (already wired in workspace): double settlement view (\`realNetMarginCents\`, \`campaignCashResultCents\`, \`partnerAccountNetCents\`, \`netPayableTodayCents\`) in profitability/ventas/exports; optional \`registerInCashLedger\` atomic link in compras, ventas, costos operativos and tercero_abonos; optional \`carryOverCashBalance\` and \`carryOverPartnerBalances\` in campaign close service & wizard. All 19 Phase 12.5 tests passed.
- Block 3 implemented and verified:
  - \`server/ocr_proxy.mjs\` & \`server/ocr_proxy.test.mjs\`: added \`quick_expense\` kind with strict JSON schema validation, optional \`lines\`, and zero image persistence.
  - \`lib/features/ocr/domain/scan_extraction.dart\` & \`lib/features/ocr/data/scan_queue_repository.dart\`: exact \`ScaledDecimal\`/\`BigInt\` audit for \`quick_expense\` (total-only and itemized/mixed-currency receipts), \`enqueue\` and atomic \`confirm\` against \`costos_operativos\` or \`caja_movimientos\`.
  - \`lib/features/ocr/presentation/scan_runtime.dart\` & \`lib/features/ocr/presentation/scan_queue_sheet.dart\`: in-memory HTTPS origin override (\`parseOcrOriginUri\`, \`scanOriginOverrideProvider\`), clear status badge (\`Conectado\` / \`Solo offline (en cola)\`), and \`_OcrConnectionDialog\` (\`Configurar conexión OCR\`, disposes controllers cleanly on unmount).
  - \`lib/features/ocr/presentation/quick_expense_scan_flow.dart\`, \`operating_cost_form_sheet.dart\`, \`cash_movement_form_sheet.dart\`, \`operating_costs_page.dart\`, \`cash_ledger_page.dart\`: choose destination (\`Guardar como Costo Operativo\` or \`Guardar como Movimiento de Caja\`), pre-fill forms with exact \`ScaledDecimal\` conversion and \`ScanReviewEvidence\`, and commit \`scan_job\` confirmation atomically.
  - Added \`test/phase125_quick_expense_ocr_test.dart\` (7 tests covering audit, v6→v7 migration, atomic confirm/rollback, in-memory OCR connection dialog, and 360px end-to-end flows).
- Updated \`doc/DOMAIN_RULES.md\` Section 6 with \`quick_expense\` OCR human-confirmation & in-memory session rule.
- Final sequential verification (all exit code 0):
  1. \`dart run build_runner build --delete-conflicting-outputs\`: \`Built with build_runner/aot in 8s; wrote 66 outputs.\`
  2. \`flutter analyze --no-pub\`: \`No issues found! (ran in 3.7s)\`
  3. \`flutter test --no-pub --reporter expanded\`: \`00:21 +225: All tests passed!\`
  4. \`node --test server/ocr_proxy.test.mjs\`: \`tests 6, pass 6, fail 0\`
