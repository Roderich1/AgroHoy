-- Genuine v1 SQLite DDL snapshot extracted from lib/core/database/schema.drift before v2 changes.
CREATE TABLE campanas (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    nombre TEXT NOT NULL UNIQUE CHECK (length(nombre) <= 120),
    estado TEXT NOT NULL DEFAULT 'ACTIVA' CHECK (estado IN ('PLANIFICADA', 'ACTIVA', 'CERRADA')),
    fecha_inicio TEXT NOT NULL,
    fecha_fin TEXT,
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE TABLE productores (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    nombre TEXT NOT NULL CHECK (length(nombre) <= 120),
    telefono TEXT CHECK (length(telefono) <= 40),
    activo INTEGER NOT NULL DEFAULT 1 CHECK (activo IN (0, 1)),
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE TABLE campana_lotes (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    productor_id TEXT NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    nombre_lote TEXT NOT NULL DEFAULT 'Principal' CHECK (length(nombre_lote) <= 100),
    hectareas INTEGER NOT NULL CHECK (hectareas > 0) CHECK (hectareas BETWEEN -9999999999 AND 9999999999),
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    UNIQUE (campana_id, productor_id, nombre_lote)
) STRICT;

CREATE TABLE proveedores (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    nombre TEXT NOT NULL UNIQUE CHECK (length(nombre) <= 150),
    telefono TEXT CHECK (length(telefono) <= 40),
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE TABLE productos (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    nombre_canonico TEXT NOT NULL UNIQUE CHECK (length(nombre_canonico) <= 150),
    unidad TEXT NOT NULL CHECK (unidad IN ('L', 'kg', 'und', 'g', 'ml')),
    categoria TEXT NOT NULL CHECK (categoria IN ('HERBICIDA', 'FUNGICIDA', 'INSECTICIDA', 'COADYUVANTE', 'ABONO_FOLIAR', 'INOCULANTE', 'SECANTE', 'OTRO')),
    activo INTEGER NOT NULL DEFAULT 1 CHECK (activo IN (0, 1)),
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE TABLE producto_alias (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE CASCADE,
    alias TEXT NOT NULL UNIQUE CHECK (length(alias) <= 150)
) STRICT;

CREATE TABLE notas_compra (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    proveedor_id TEXT NOT NULL REFERENCES proveedores(id) ON DELETE RESTRICT,
    nro_nota TEXT NOT NULL CHECK (length(nro_nota) <= 60),
    fecha TEXT NOT NULL,
    moneda TEXT NOT NULL DEFAULT 'BOB' CHECK (moneda IN ('BOB', 'USD')),
    tipo_cambio INTEGER NOT NULL DEFAULT 10000 CHECK (tipo_cambio > 0) CHECK (tipo_cambio BETWEEN -9999999999 AND 9999999999),
    total_declarado_bs INTEGER NOT NULL CHECK (total_declarado_bs >= 0) CHECK (total_declarado_bs BETWEEN -99999999999999 AND 99999999999999),
    descuento_global_bs INTEGER NOT NULL DEFAULT 0 CHECK (descuento_global_bs BETWEEN -99999999999999 AND 99999999999999),
    foto_url TEXT,
    observaciones TEXT,
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    UNIQUE (proveedor_id, nro_nota)
) STRICT;

CREATE TABLE nota_compra_items (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    nota_compra_id TEXT NOT NULL REFERENCES notas_compra(id) ON DELETE CASCADE,
    producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    cantidad_comprada INTEGER NOT NULL CHECK (cantidad_comprada > 0) CHECK (cantidad_comprada BETWEEN -999999999999 AND 999999999999),
    cantidad_devuelta INTEGER NOT NULL DEFAULT 0 CHECK (cantidad_devuelta >= 0) CHECK (cantidad_devuelta BETWEEN -999999999999 AND 999999999999),
    precio_unit_orig INTEGER NOT NULL CHECK (precio_unit_orig >= 0) CHECK (precio_unit_orig BETWEEN -999999999999 AND 999999999999),
    precio_unit_bs INTEGER NOT NULL CHECK (precio_unit_bs >= 0) CHECK (precio_unit_bs BETWEEN -999999999999 AND 999999999999),
    subtotal_neto_bs INTEGER GENERATED ALWAYS AS (
                            ((cantidad_comprada - cantidad_devuelta) / 1000000) * precio_unit_bs + (((cantidad_comprada - cantidad_devuelta) % 1000000) * precio_unit_bs + 500000) / 1000000
                        ) STORED CHECK (subtotal_neto_bs BETWEEN 0 AND 99999999999999),
    destino TEXT NOT NULL DEFAULT 'CAMPANA_ACTUAL' CHECK (destino IN ('CAMPANA_ACTUAL', 'CAMPANA_FUTURA', 'TERCERO_POR_COBRAR', 'SIEMBRA_INOCULANTE')),
    campana_destino_id TEXT REFERENCES campanas(id) ON DELETE RESTRICT,
    tercero_nombre TEXT CHECK (length(tercero_nombre) <= 120),
    estado_entrega TEXT NOT NULL DEFAULT 'RECIBIDO' CHECK (estado_entrega IN ('RECIBIDO', 'POR_RECOGER', 'DEVUELTO')),
    observaciones TEXT,
    CHECK (cantidad_devuelta <= cantidad_comprada),
    CHECK (
        (destino <> 'TERCERO_POR_COBRAR') OR (tercero_nombre IS NOT NULL AND LENGTH(TRIM(tercero_nombre)) > 0)
    )
) STRICT;

CREATE TABLE lotes_stock (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    nota_compra_item_id TEXT REFERENCES nota_compra_items(id) ON DELETE RESTRICT,
    es_prepagado INTEGER NOT NULL DEFAULT 0 CHECK (es_prepagado IN (0, 1)),
    propietario_productor_id TEXT REFERENCES productores(id) ON DELETE RESTRICT,
    cantidad_inicial INTEGER NOT NULL CHECK (cantidad_inicial > 0) CHECK (cantidad_inicial BETWEEN -999999999999 AND 999999999999),
    cantidad_disponible INTEGER NOT NULL CHECK (cantidad_disponible >= 0) CHECK (cantidad_disponible BETWEEN -999999999999 AND 999999999999),
    costo_unit_bs INTEGER NOT NULL CHECK (costo_unit_bs >= 0) CHECK (costo_unit_bs BETWEEN -999999999999 AND 999999999999),
    fecha_ingreso TEXT NOT NULL,
    observaciones TEXT,
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    CHECK (cantidad_disponible <= cantidad_inicial)
) STRICT;

CREATE TABLE aplicaciones (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    campana_lote_id TEXT NOT NULL REFERENCES campana_lotes(id) ON DELETE RESTRICT,
    orden_etapa INTEGER NOT NULL CHECK (orden_etapa > 0) CHECK (orden_etapa BETWEEN -32768 AND 32767),
    nombre_etapa TEXT NOT NULL CHECK (length(nombre_etapa) <= 120),
    hectareas_aplicadas INTEGER NOT NULL CHECK (hectareas_aplicadas > 0) CHECK (hectareas_aplicadas BETWEEN -9999999999 AND 9999999999),
    fecha_aplicacion TEXT NOT NULL,
    observaciones TEXT,
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE TABLE aplicacion_items (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    aplicacion_id TEXT NOT NULL REFERENCES aplicaciones(id) ON DELETE CASCADE,
    producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    modo_calculo TEXT NOT NULL DEFAULT 'DOSIS_HA' CHECK (modo_calculo IN ('DOSIS_HA', 'CANTIDAD_FIJA')),
    dosis_ha INTEGER CHECK (dosis_ha IS NULL OR dosis_ha >= 0) CHECK (dosis_ha BETWEEN -999999999999 AND 999999999999),
    cantidad_aplicada INTEGER NOT NULL CHECK (cantidad_aplicada > 0) CHECK (cantidad_aplicada BETWEEN -999999999999 AND 999999999999),
    observaciones TEXT
) STRICT;

CREATE TABLE aplicacion_item_consumos (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    aplicacion_item_id TEXT NOT NULL REFERENCES aplicacion_items(id) ON DELETE CASCADE,
    lote_stock_id TEXT NOT NULL REFERENCES lotes_stock(id) ON DELETE RESTRICT,
    cantidad_consumida INTEGER NOT NULL CHECK (cantidad_consumida > 0) CHECK (cantidad_consumida BETWEEN -999999999999 AND 999999999999),
    costo_unit_bs INTEGER NOT NULL CHECK (costo_unit_bs >= 0) CHECK (costo_unit_bs BETWEEN -999999999999 AND 999999999999),
    es_prepagado INTEGER NOT NULL DEFAULT 0 CHECK (es_prepagado IN (0, 1)),
    costo_bruto_bs INTEGER GENERATED ALWAYS AS (
                            ((cantidad_consumida) / 1000000) * costo_unit_bs + (((cantidad_consumida) % 1000000) * costo_unit_bs + 500000) / 1000000
                        ) STORED CHECK (costo_bruto_bs BETWEEN 0 AND 99999999999999),
    costo_neto_cobrar_bs INTEGER GENERATED ALWAYS AS (
                            CASE WHEN es_prepagado THEN 0
                                 ELSE ((cantidad_consumida) / 1000000) * costo_unit_bs + (((cantidad_consumida) % 1000000) * costo_unit_bs + 500000) / 1000000
                            END
                        ) STORED CHECK (costo_neto_cobrar_bs BETWEEN 0 AND 99999999999999),
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE TABLE movimientos_kardex (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    lote_stock_id TEXT REFERENCES lotes_stock(id) ON DELETE RESTRICT,
    tipo TEXT NOT NULL CHECK (tipo IN ('SALDO_INICIAL', 'COMPRA', 'DEVOLUCION', 'APLICACION', 'PRESTAMO_TERCERO', 'AJUSTE_CONTEO')),
    cantidad_signed INTEGER NOT NULL CHECK (cantidad_signed BETWEEN -999999999999 AND 999999999999),
    costo_unit_bs INTEGER NOT NULL DEFAULT 0 CHECK (costo_unit_bs BETWEEN -999999999999 AND 999999999999),
    referencia_tabla TEXT CHECK (length(referencia_tabla) <= 60),
    referencia_id TEXT,
    fecha_movimiento INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    observaciones TEXT
) STRICT;

CREATE TABLE conteos_fisicos (
    id TEXT NOT NULL PRIMARY KEY,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    producto_id TEXT NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    fecha_conteo TEXT NOT NULL,
    cantidad_teorica INTEGER NOT NULL CHECK (cantidad_teorica BETWEEN -999999999999 AND 999999999999),
    cantidad_fisica INTEGER NOT NULL CHECK (cantidad_fisica >= 0) CHECK (cantidad_fisica BETWEEN -999999999999 AND 999999999999),
    desvio INTEGER GENERATED ALWAYS AS (cantidad_fisica - cantidad_teorica) STORED,
    valor_unit_ref_bs INTEGER NOT NULL DEFAULT 0 CHECK (valor_unit_ref_bs BETWEEN -999999999999 AND 999999999999),
    traspasado_campana_id TEXT REFERENCES campanas(id),
    observaciones TEXT,
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000)
) STRICT;

CREATE INDEX idx_lotes_stock_fifo
    ON lotes_stock (campana_id, producto_id, es_prepagado DESC, fecha_ingreso ASC)
    WHERE cantidad_disponible > 0;

CREATE INDEX idx_consumos_item ON aplicacion_item_consumos (aplicacion_item_id);

CREATE INDEX idx_consumos_lote ON aplicacion_item_consumos (lote_stock_id);

CREATE INDEX idx_kardex_campana_prod ON movimientos_kardex (campana_id, producto_id, fecha_movimiento);

CREATE VIEW v_liquidacion_productor AS
WITH areas AS (
    SELECT campana_id, productor_id, SUM(hectareas) AS hectareas_totales
    FROM campana_lotes GROUP BY campana_id, productor_id
), costs AS (
    SELECT cl.campana_id, cl.productor_id, SUM(aic.costo_bruto_bs) AS gross,
           SUM(aic.costo_neto_cobrar_bs) AS net
    FROM campana_lotes cl
    JOIN aplicaciones a ON a.campana_lote_id = cl.id AND a.campana_id = cl.campana_id
    JOIN aplicacion_items ai ON ai.aplicacion_id = a.id
    JOIN aplicacion_item_consumos aic ON aic.aplicacion_item_id = ai.id
    GROUP BY cl.campana_id, cl.productor_id
)
SELECT c.id AS campana_id, c.nombre AS campana, p.id AS productor_id,
       p.nombre AS productor, areas.hectareas_totales,
       COALESCE(costs.gross, 0) AS costo_bruto_bs,
       COALESCE(costs.gross - costs.net, 0) AS descuento_prepagado_bs,
       COALESCE(costs.net, 0) AS saldo_neto_pagar_bs
FROM areas JOIN campanas c ON c.id = areas.campana_id
JOIN productores p ON p.id = areas.productor_id
LEFT JOIN costs ON costs.campana_id = areas.campana_id AND costs.productor_id = areas.productor_id;

CREATE VIEW v_cuadre_fisico_campana AS
WITH layered AS (
    SELECT *,
           (cantidad_disponible / 1000000) * costo_unit_bs AS whole,
           ((cantidad_disponible % 1000000) * costo_unit_bs) / 1000000 AS partial,
           ((cantidad_disponible % 1000000) * costo_unit_bs) % 1000000 AS remainder
    FROM lotes_stock
)
SELECT ls.campana_id, pr.id AS producto_id, pr.nombre_canonico AS producto,
       pr.unidad,
       SUM(CASE WHEN ls.nota_compra_item_id IS NULL THEN ls.cantidad_inicial ELSE 0 END) AS stock_inicial,
       SUM(CASE WHEN ls.nota_compra_item_id IS NOT NULL THEN ls.cantidad_inicial ELSE 0 END) AS compras_recibidas,
       SUM(ls.cantidad_inicial) AS total_disponible,
       SUM(ls.cantidad_inicial - ls.cantidad_disponible) AS total_aplicado,
       SUM(ls.cantidad_disponible) AS sobrante_teorico,
       SUM(ls.whole) + SUM(ls.partial) + (SUM(ls.remainder) + 500000) / 1000000 AS valor_sobrante_teorico_bs
FROM layered ls JOIN productos pr ON pr.id = ls.producto_id
GROUP BY ls.campana_id, pr.id, pr.nombre_canonico, pr.unidad;

CREATE VIEW v_auditoria_notas_compra AS
SELECT
    nc.id,
    nc.campana_id,
    prov.nombre                             AS proveedor,
    nc.nro_nota,
    nc.fecha,
    nc.total_declarado_bs,
    COALESCE(SUM(nci.subtotal_neto_bs), 0) - nc.descuento_global_bs AS total_calculado_bs,
    nc.total_declarado_bs - (COALESCE(SUM(nci.subtotal_neto_bs), 0) - nc.descuento_global_bs) AS diferencia_bs
FROM notas_compra nc
JOIN proveedores prov          ON prov.id = nc.proveedor_id
LEFT JOIN nota_compra_items nci ON nci.nota_compra_id = nc.id
GROUP BY nc.id, nc.campana_id, prov.nombre, nc.nro_nota, nc.fecha, nc.total_declarado_bs, nc.descuento_global_bs;
