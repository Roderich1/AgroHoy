# Contexto del Proyecto y Problema Real

## El Problema que Resuelve
En operaciones agrícolas compartidas (múltiples productores trabajando lotes de distintas hectáreas en una misma campaña), las compras de agroquímicos se hacen de forma centralizada en notas de venta, pero las aplicaciones y liquidaciones se cobran por separado a cada productor.

Cuando esto se lleva en cuadernos, fotos de facturas y hojas de Excel:
- Se pierden saldos iniciales de campañas anteriores o se descuentan mal.
- Una misma factura mezcla insumos de esta campaña, reservas para la próxima campaña y productos prestados/comprados para terceros.
- El mismo producto se compra a distintos precios en distintas fechas (y en USD o BOB).
- Errores simples de fórmula en Excel (como omitir una fila al insertar un producto) generan desfases de miles de bolivianos.
- Reconstruir el cuadre final entre Facturas vs. Planillas vs. Sobrante en Depósito toma horas.

## Usuarios y Escala
- **Administrador / Productor Líder:** Registra notas de compra, gestiona bodega común, clona recetas de fumigación a cada productor, realiza conteo físico de cierre y genera liquidaciones.
- **Escala:** Soporta desde 1 hasta N productores por campaña, cada uno con 1 o más lotes y hectáreas independientes.

## Flujo Operativo Principal (4 Pilares)
1. **Bodega y Compras:** Registrar notas de venta (con foto adjunta), validar que `SUM(ítems) == total_nota`, marcar ítems `POR_RECOGER`, registrar devoluciones y etiquetar líneas fuera de campaña (`CAMPANA_FUTURA` o `TERCERO_POR_COBRAR`).
2. **Aplicaciones en Campo:** Crear una fumigada (ej. Herbicida, 1er Fungicida, Secante) usando `DOSIS_HA` o `CANTIDAD_FIJA`, con opción de **clonar la receta** a otros productores escalando automáticamente por sus hectáreas y pudiendo activar/desactivar productos puntuales.
3. **Motor de Costeo por Capas (FIFO + Prepagado):** Al guardar una aplicación, el sistema descuenta automáticamente de los lotes de stock disponibles (priorizando lotes prepagados del productor si existen, y luego FIFO por fecha), permitiendo que una sola línea agronómica combine precios de distintas facturas.
4. **Cierre y Conciliación Automática:** Al ingresar el conteo físico de sobrantes en depósito, la app muestra en vivo:
   - **Cuadre Físico:** Disponible vs. Aplicado vs. Sobrante Físico (con alertas de desvío).
   - **Puente Financiero (Caja):** Facturas Netas de Campaña vs. Cobros Netos a Productores + Valor del Sobrante en Depósito.
   - **Arrastre de Campaña:** Un botón convierte los sobrantes físicos en `lotes_stock` (`es_prepagado = true`) para la campaña siguiente.
