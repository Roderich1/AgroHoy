# Reglas de Negocio y Motor Contable

## 1. Catálogo y Alias
- Todo insumo tiene un único `producto_id` canónico y una `unidad` base (`L`, `kg`, `und`).
- Los nombres comerciales equivalentes (ej. `Kaylar` / `Hyoga`, `Portento` / `Benzoato al 20%`) se registran en `producto_alias` para que sumen al mismo Kardex.

## 2. Reglas de Notas de Compra
- **Moneda por línea (facturas mixtas `BOB` / `USD`, v10):** cada línea de `nota_compra_items` almacena su propia `moneda` (`BOB` o `USD`, heredando `notas_compra.moneda` cuando no se especifica). Si la cabecera **o al menos una línea** está en `USD`, la nota exige y conserva `tipo_cambio > 0`. Las líneas en `BOB` mantienen su `precio_unit_orig` exacto sin multiplicarse por el tipo de cambio; únicamente las líneas en `USD` calculan `precio_unit_bs = precio_unit_orig × tipo_cambio` mediante `ScaledDecimal`. Tanto `lotes_stock.costo_unit_bs` como `nota_compra_items.subtotal_neto_bs` se persisten siempre en bolivianos (`BOB`) exactos al centavo, y la sugerencia de último precio filtra por `nota_compra_items.moneda`.
- **Auditoría automática (Bruto papel vs. Neto financiero):**
  - La auditoría contra la factura en papel compara `total_declarado_bs` contra `total_bruto_calculado_bs` (`SUM(ROUND(cantidad_comprada * precio_unit_bs, 2)) - descuento_global_bs`). Si `|total_declarado_bs - total_bruto_calculado_bs| > 0.50`, mostrar alerta visual de discrepancia antes de confirmar (no bloquear, pero marcar la nota para revisión).
  - Las devoluciones posteriores (`cantidad_devuelta`) reducen `subtotal_neto_bs` y `total_neto_calculado_bs` (`SUM(subtotal_neto_bs) - descuento_global_bs`), sin alterar la auditoría bruta contra el papel original (`diferencia_bs` permanece intacta).
- **`descuento_global_bs` exclusivamente comercial:** Este campo registra únicamente descuentos comerciales otorgados en la nota/factura original. Nunca debe usarse para representar devoluciones ni ajustes posteriores de mercadería (las devoluciones se registran exclusivamente mediante `cantidad_devuelta` / `registerReturn`).
- Los ítems `CAMPANA_ACTUAL` y `SIEMBRA_INOCULANTE` generan un `LoteStock` activo al recibirse. El tratamiento de semilla usa esas capas y mantiene separado su subtotal; las recepciones históricas de semilla sin lote no se convierten automáticamente en existencias.
- Los ítems `POR_RECOGER` aparecen en el tablero de Pendientes y solo generan `LoteStock` al marcarse como recibidos.
- Una devolución fuera de bodega (`lote_stock_id IS NULL`) se registra en el Kardex para auditoría y no afecta el saldo físico de bodega.
- Los ítems `TERCERO_POR_COBRAR` no entran al inventario ni al costo por hectárea; alimentan el módulo de Cuentas por Cobrar.
- **Edición segura de ítems recibidos no consumidos y anulación trazable de notas (v11):**
  - Un ítem `RECIBIDO` puede editarse (`updatePurchaseItem`) únicamente si su lote no tiene consumos en `aplicacion_item_consumos` (foliares o tratamiento de semilla), no tiene devoluciones (`cantidad_devuelta == 0`) ni `tercero_abonos`. La edición pone el lote previo en `cantidad_disponible = 0` registrando una `DEVOLUCION` append-only (`REVERSA_EDICION_ITEM`) en `movimientos_kardex` y, si corresponde, crea el nuevo lote con su `COMPRA`.
  - Una nota `RECIBIDO` sin consumos ni abonos de terceros puede anularse (`voidPurchaseNote`) con motivo obligatorio (`motivo_anulacion`, `anulado_at`): revierte los lotes a `0` vía `DEVOLUCION` (`ANULACION_NOTA`), marca los ítems `DEVUELTO`, opcionalmente anula el asiento vinculado de Caja Común, excluye la nota de auditorías/puentes/exportaciones/pendientes y libera `(proveedor_id, nro_nota)` mediante el índice único parcial `idx_notas_compra_proveedor_nro`. `movimientos_kardex` permanece 100% append-only.
- **Reversa trazable de devoluciones (`revertReturn`, v1.0.4):**
  - Toda reversa parcial o total de una devolución previa inserta un movimiento append-only `tipo = 'DEVOLUCION'` con `cantidad_signed > 0` (`REVERSA_DEVOLUCION: <motivo>` o `REVERSA_DEVOLUCION_SIN_LOTE: <motivo>`), compensando exactamente el `-cantidad` original en `v_cuadre_fisico_campana` y en `ScopedCloudSyncService._reconcileLotWithLedger` sin borrar filas de `movimientos_kardex`.
  - Tanto `registerReturn` como `revertReturn` resuelven el lote vigente del ítem excluyendo lotes históricos cerrados por `REVERSA_EDICION_ITEM` o `ANULACION_NOTA:` (ordenando por `created_at DESC, id DESC`).
  - Cuando un ítem en estado `DEVUELTO` reduce `cantidad_devuelta` por debajo de `cantidad_comprada`, su `estado_entrega` se restaura automáticamente a `RECIBIDO` (si tiene lote vigente) o `POR_RECOGER` (si es de campaña sin lote). No modifica `caja_movimientos` automáticamente.
- **División de líneas por destino dentro de una misma nota (v1.0.4):**
  - Una línea de compra con cantidad `> 0` puede dividirse en dos líneas dentro del mismo formulario conservando producto, moneda (`BOB`/`USD`) y precio unitario original. La línea original se reduce exactamente con `ScaledDecimal.safeSubtract` y la nueva hereda los datos con su propio `destino` (ej. `40 L` almacén + `10 L` `TERCERO_POR_COBRAR`), manteniendo intacto el total calculado de la nota.

## 3. Reglas de Consumo Multi-Precio (Ejemplo Canónico)
**Caso:** Productor aplica `1 L/ha` en `44 ha` = `44 L` totales.
- En bodega existen:
  - `Lote 1` (Factura A): `20 L` disponibles a `80.00 Bs/L`
  - `Lote 2` (Factura B): `50 L` disponibles a `92.00 Bs/L`
- **Resultado esperado:**
  - `AplicacionItem`: 1 fila (`cantidad_aplicada = 44 L`).
  - `AplicacionItemConsumo`:
    - Registro 1: `20 L × 80.00 = 1,600.00 Bs` (`Lote 1` queda en `0 L`).
    - Registro 2: `24 L × 92.00 = 2,208.00 Bs` (`Lote 2` queda en `26 L`).
  - Costo total de la fila: `3,808.00 Bs` (`86.55 Bs/ha`).
- El usuario puede ver el desglose expandiendo la fila y, si lo necesita, reasignar manualmente de qué lote proviene el consumo.

## 4. Prioridad de Consumo Automático
Al consumir `X` cantidad para un productor `P`:
1. Primero: `lotes_stock` con `es_prepagado = true` y `propietario_productor_id = P` (FIFO por `fecha_ingreso`).
2. Segundo: `lotes_stock` con `es_prepagado = true` y `propietario_productor_id IS NULL` (si el usuario habilita usar prepagado común).
3. Tercero: `lotes_stock` con `es_prepagado = false` y `propietario_productor_id IS NULL` (FIFO por `fecha_ingreso`).
4. Si el stock disponible no alcanza: alertar al usuario y permitir registrar un **consumo sin lote / pendiente de factura** (o bloquear según configuración de la campaña) para que el trabajo en campo nunca se detenga.
- **Reparto manual explícito de notas/lotes (alternativa a FIFO, `v1.0.6`):** el usuario puede mantener el modo predeterminado **Automático (FIFO)** o pulsar **`Elegir notas / lotes`** en aplicaciones foliares y tratamientos de semilla para repartir manualmente la cantidad aplicada entre lotes elegibles (ej. `20 kg` de Nota `#100` a `Bs 100/kg` + `30 kg` de Nota `#200` a `Bs 90/kg`). El planificador puro `planManualStockAllocation` aplica las mismas invariantes de campaña, producto, propiedad de prepagado (bloqueando prepagado ajeno y exigiendo opt-in para prepagado común), disponibilidad real y Kardex `movimientos_kardex` 100% append-only. Si la suma asignada es menor a la solicitada, se bloquea en modo `block` o se registra la diferencia como `PENDIENTE_FACTURA:` en modo `pendingInvoice`.

## 5. Puente Financiero de Cierre
- `Egreso Neto Campaña` = Suma de `nota_compra_items` donde `destino IN ('CAMPANA_ACTUAL', 'SIEMBRA_INOCULANTE')` (neto de devoluciones). Ambos destinos conforman el egreso neto de insumos de la campaña actual porque ambos generan `lotes_stock`, consumos en `v_liquidacion_productor` (`netProducerReceivablesCents`) y sobrantes valorizados en `v_cuadre_fisico_campana`; `CAMPANA_FUTURA` y `TERCERO_POR_COBRAR` permanecen excluidos.
- `Recuperación Total` = `SUM(saldo_neto_pagar_bs de todos los productores)` + `Valor del Sobrante Físico en Depósito`.
- `Diferencia de Caja` = `Recuperación Total - Egreso Neto Campaña`.
- `saldo_neto_pagar_bs` representa un importe por cobrar, no un pago efectivamente recibido. Los abonos de terceros se registran aparte en bolivianos y reducen su saldo pendiente; una devolución posterior al cobro puede dejar un crédito sin borrar el abono.
- Cada conteo físico guarda el teórico observado y un precio unitario de referencia explícito. No ajusta las capas FIFO ni el Kardex. Un cero contado no equivale a un producto sin conteo; si falta un conteo para stock disponible o ya no coincide su base teórica, el tablero no muestra un diferencial definitivo.

## 6. Caja común y liquidación del socio
- `SALDO_INICIAL_CAJA` registra dinero existente al comenzar a usar la caja, sin campaña de origen. Se permite un registro por campaña, y se incluye en la apertura, no en los ingresos de operación.
- `ANTICIPO_SOCIO` histórico y `APORTE_SOCIO` son entradas. `RETIRO_ANTICIPO_SOCIO` y `PAGO_SOCIO` son salidas. Los cruces entre socios y el arrastre de sus saldos alteran sus cuentas, no la caja física.
- **Margen técnico del cultivo (con prepagados):** ingresos de cosecha más ventas de semilla, menos costos operativos y el costo **bruto** de foliares e inoculantes. Mide el costo de producir, aunque parte de los insumos ya se hubiera pagado.
- **Saldo neto a liquidar hoy:** se restan solo los insumos **netos** por cobrar; se mantienen los costos operativos y las ventas de semilla, y se agrega el saldo de la cuenta del socio. El saldo de la cuenta incluye aperturas arrastradas, aportes, retiros, pagos finales y cruces. Un saldo positivo favorece al socio; uno negativo indica que debe cubrir esa diferencia. No es un saldo bancario.
- **Registrar también en Caja Común** es opcional. Solo se usa cuando ocurrió el movimiento efectivo, y la operación de origen y su apunte se guardan en la misma transacción. El par `(origen_tabla, origen_id)` es único **entre registros activos (`anulado_at IS NULL`)**. Una corrección del documento no altera por sí sola lo que realmente ingresó o salió de caja; verifica la cuenta y registra la corrección correspondiente. Eliminar una nota de compra o liquidación de venta con un asiento activo en caja exige anular primero ese asiento o confirmar la anulación conjunta.
- **Anulación trazable en Caja Común (v9):** tanto `caja_movimientos` como `compensaciones_socios` nunca se borran físicamente para corregir errores; se anulan con `motivo_anulacion` y `anulado_at`. Las filas anuladas permanecen visibles para trazabilidad pero se excluyen de saldos, verificaciones, cuentas de socios, reportes de cierre y restricciones de unicidad (`SALDO_INICIAL_CAJA`, `ARRASTRE_CAMPANA`, `(origen_tabla, origen_id)`), permitiendo volver a cargar el registro correcto.
- **Cobro de semilla fiada (`VENTA_SEMILLA_TERCERO`):** una venta marcada como `FIADO` puede pasar a `COBRADO` mediante `markSeedReceivableCollected`, saliendo de **Por cobrar** y registrando opcionalmente el ingreso `INGRESO_OTRO` en Caja Común dentro de la misma transacción.
- En el cierre, el efectivo positivo se puede arrastrar a la siguiente campaña una sola vez. Los saldos de socios se trasladan por separado y solo si el socio pertenece al destino. Los socios omitidos permanecen identificados en la campaña de origen.
- Un costo directo se registra como una unidad global. Los montos en USD se convierten con el tipo de cambio indicado y aritmética exacta. La semilla fiada aparece como cuenta por cobrar; no genera ingreso de efectivo automático.
- Los escaneos `quick_expense` (recibos sueltos de flete, cosecha, diésel o gastos de caja) requieren siempre confirmación humana antes de persistirse en `costos_operativos` o `caja_movimientos`, enlazando el `scan_job` en la misma transacción; la URL y el token de sesión OCR viven solo en memoria y nunca se guardan en disco ni en el APK.

## 7. Etapas de Campaña (`campana_etapas`) y Semilla en Cantidad Fija (`v12` / `v1.1.0`)
- Cada campaña administra su propia lista ordenada de etapas en `campana_etapas` (`orden BETWEEN 1 AND 32767`, `nombre` `1..120` chars, `es_siembra IN (0, 1)`). Al crear una campaña (o migrar una existente desde `v1..v11`), se siembran las 6 etapas base: `1: Siembra / Inoc.` (`es_siembra = 1`), `2: Herbicida`, `3: 1.º Fung.`, `4: 2.º Fung.`, `5: 3.º Fung.` y `6: Secante`, más cualquier etapa foliar distinta ya registrada en `aplicaciones`.
- Renombrar o reordenar etapas propaga `aplicaciones.nombre_etapa` y `aplicaciones.orden_etapa` atómicamente dentro de la misma transacción (excluyendo registros de `siembra_tratamientos`). No se permite eliminar la etapa de `Siembra / Inoc.`, la última etapa restante ni etapas con aplicaciones foliares asociadas; al eliminar una etapa vacía, las demás se recompactan a `orden = 1..N`.
- `ApplicationFormSheet` selecciona la etapa mediante un desplegable `Etapa *` alimentado exclusivamente por las etapas foliares (`es_siembra = 0`) de la campaña, eliminando la carga manual de `Orden *` y `Nombre de etapa *`.
- `siembra_tratamiento_items` admite tanto `DOSIS_TN_SEMILLA` (requiere `dosis_tn_semilla > 0`) como `CANTIDAD_FIJA` (`dosis_tn_semilla IS NULL`, guardando la cantidad exacta en `aplicacion_items.cantidad_aplicada`). Ambos modos conservan el reparto FIFO y la selección manual de lotes de `v1.0.6`, y el detalle/exportación muestran `Cantidad fija` sin fallar ante valores `NULL`.
- **UX de etapas, visibilidad de saldo inicial y clonación versátil (`v1.1.1`, Drift `v12`):**
  - El acceso a `Gestionar etapas` vive en el `AppBar` de **Aplicaciones** (reemplazando al botón duplicado `Semilla`); el acceso directo al reporte de inoculantes se encuentra dentro de la etapa **`Siembra / Inoc.`** mediante **`Resumen y reporte de semilla`**.
  - La etapa `Siembra / Inoc.` (`es_siembra = 1`) puede renombrarse o reordenarse, pero **nunca** eliminarse (ni desde UI ni desde `CampanaEtapasRepository.deleteStage`).
  - `LotAllocationPickerSheet` expone el interruptor **`Incluir saldo inicial prepagado común`** cuando existe saldo inicial común oculto (recargando los lotes y sincronizando `allowCommonPrepaid = true` al confirmar) y muestra los lotes prepagados de otros socios en una sección atenuada de solo lectura (`Bloqueado: pertenece a [Nombre]`).
  - `AplicacionCloneService.clone` y `CloneApplicationSheet` admiten `customItems` (editar dosis, alternar `DOSIS_HA` ↔ `CANTIDAD_FIJA`, añadir/quitar productos), cambio de `Etapa destino` (permitiendo incluir el **mismo lote origen** cuando la etapa destino difiere de la de origen), observaciones opcionales (`overrideNotes`), reparto manual de notas/lotes al clonar sobre **1** lote destino (bloqueado en multi-lote donde aplica FIFO), `Ya aplicado` / `Seleccionar pendientes` y cálculo en vivo de stock disponible.
  - **Edición segura y anulación completa (parche `v1.1.2+10`):**
    - `AplicacionesRepository.updateApplicationHeader` y `SeedTreatmentRepository.updateTreatmentHeader` ejecutan en una sola transacción atómica (bloqueando campañas cerradas). Cuando cambian `hectareas_aplicadas` o la masa de semilla (`bolsas × peso_bolsa_kg`), solo se recalculan los ítems activos en modo `DOSIS_HA` / `DOSIS_TN_SEMILLA` cuya cantidad derivada cambie, preservando `CANTIDAD_FIJA`, el uso previo de prepagado común y el faltante pendiente (`PENDIENTE_FACTURA:`). Si falta stock con política `block`, toda la transacción hace rollback.
    - `replaceItem` (foliar y semilla) revierte el ítem activo anterior vía `StockAllocationService.reverseItem` (append-only en `movimientos_kardex`, conservando `ANULADO`) y registra el nuevo reemplazo en la misma transacción.
    - `voidApplication` / `voidTreatment` revierten de forma idempotente todos los ítems activos. Una aplicación o tratamiento con `activeItemCount == 0` muestra badge **`Anulada`/`Anulado`** y en **`CropStageBoard`** devuelve el lote a **`Falta cargar`**.
