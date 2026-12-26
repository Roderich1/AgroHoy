-- =============================================================================
-- SISTEMA DE GESTIÓN DE INSUMOS Y LIQUIDACIÓN AGRÍCOLA
-- Motor: PostgreSQL 15+
-- Modelo: Multi-productor + Capas de Stock (Inventory Lots / FIFO) + Kardex
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- -----------------------------------------------------------------------------
-- 1. TIPOS ENUMERADOS (DOMINIO)
-- -----------------------------------------------------------------------------
CREATE TYPE estado_campana AS ENUM ('PLANIFICADA', 'ACTIVA', 'CERRADA');
CREATE TYPE unidad_medida AS ENUM ('L', 'kg', 'und', 'g', 'ml');
CREATE TYPE categoria_producto AS ENUM (
    'HERBICIDA', 'FUNGICIDA', 'INSECTICIDA', 'COADYUVANTE',
    'ABONO_FOLIAR', 'INOCULANTE', 'SECANTE', 'OTRO'
);
CREATE TYPE moneda_tipo AS ENUM ('BOB', 'USD');
CREATE TYPE destino_compra_item AS ENUM (
    'CAMPANA_ACTUAL',      -- Entra al stock disponible de la campaña activa
    'CAMPANA_FUTURA',      -- Reservado para campaña siguiente (ej. Glifosato Verano 26/27)
    'TERCERO_POR_COBRAR',  -- Cuenta por cobrar a tercero (ej. Oberon que debe el ingeniero)
    'SIEMBRA_INOCULANTE'   -- Rubro separado de las fumigadas foliares
);
CREATE TYPE estado_entrega_item AS ENUM ('RECIBIDO', 'POR_RECOGER', 'DEVUELTO');
CREATE TYPE estado_aplicacion_item AS ENUM ('ACTIVO', 'ANULADO');
CREATE TYPE modo_calculo_item AS ENUM ('DOSIS_HA', 'CANTIDAD_FIJA');
CREATE TYPE modo_calculo_siembra AS ENUM ('DOSIS_TN_SEMILLA', 'CANTIDAD_FIJA');
CREATE TYPE tipo_movimiento_kardex AS ENUM (
    'SALDO_INICIAL', 'COMPRA', 'DEVOLUCION', 'APLICACION',
    'PRESTAMO_TERCERO', 'AJUSTE_CONTEO'
);

-- -----------------------------------------------------------------------------
-- 2. ENTIDADES MAESTRAS (ESCALABLE A N PRODUCTORES Y N CAMPAÑAS)
-- -----------------------------------------------------------------------------
CREATE TABLE campanas (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nombre          VARCHAR(120) NOT NULL UNIQUE, -- Ej: 'Invierno 2026'
    estado          estado_campana NOT NULL DEFAULT 'ACTIVA',
    fecha_inicio    DATE NOT NULL,
    fecha_fin       DATE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE productores (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nombre          VARCHAR(120) NOT NULL,
    telefono        VARCHAR(40),
    activo          BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Relación N:M entre Campaña y Productor (soporta 3, 15 o 100 productores)
CREATE TABLE campana_lotes (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id      UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    productor_id    UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    nombre_lote     VARCHAR(100) NOT NULL DEFAULT 'Principal',
    hectareas       NUMERIC(10, 2) NOT NULL CHECK (hectareas > 0),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (campana_id, productor_id, nombre_lote)
);

CREATE TABLE campana_etapas (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id      UUID NOT NULL REFERENCES campanas(id) ON DELETE CASCADE,
    orden           SMALLINT NOT NULL CHECK (orden BETWEEN 1 AND 32767),
    nombre          VARCHAR(120) NOT NULL CHECK (length(trim(nombre)) BETWEEN 1 AND 120),
    es_siembra      BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_campana_etapas_campana_orden
    ON campana_etapas (campana_id, orden, id);

CREATE TABLE proveedores (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nombre          VARCHAR(150) NOT NULL UNIQUE, -- Ej: 'Agropecuaria Salinas', 'AgroBig DATA'
    telefono        VARCHAR(40),
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE productos (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nombre_canonico VARCHAR(150) NOT NULL UNIQUE, -- Ej: 'Benzoato al 20%'
    unidad          unidad_medida NOT NULL,
    categoria       categoria_producto NOT NULL,
    activo          BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Unifica nombres comerciales / escritos a mano (ej. 'Kaylar' y 'Hyoga', 'Portento' y 'Benzoato 20%')
CREATE TABLE producto_alias (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    producto_id     UUID NOT NULL REFERENCES productos(id) ON DELETE CASCADE,
    alias           VARCHAR(150) NOT NULL UNIQUE
);

-- -----------------------------------------------------------------------------
-- 3. COMPRAS Y FACTURACIÓN (CLASIFICACIÓN A NIVEL DE LÍNEA)
-- -----------------------------------------------------------------------------
CREATE TABLE notas_compra (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id          UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    proveedor_id        UUID NOT NULL REFERENCES proveedores(id) ON DELETE RESTRICT,
    nro_nota            VARCHAR(60) NOT NULL,
    fecha               DATE NOT NULL,
    moneda              moneda_tipo NOT NULL DEFAULT 'BOB',
    tipo_cambio         NUMERIC(10, 4) NOT NULL DEFAULT 1.0000 CHECK (tipo_cambio > 0),
    total_declarado_bs  NUMERIC(14, 2) NOT NULL CHECK (total_declarado_bs >= 0),
    descuento_global_bs NUMERIC(14, 2) NOT NULL DEFAULT 0,
    foto_url            TEXT,
    observaciones       TEXT,
    motivo_anulacion    TEXT CHECK (motivo_anulacion IS NULL OR length(trim(motivo_anulacion)) BETWEEN 1 AND 200),
    anulado_at          TIMESTAMPTZ,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK ((motivo_anulacion IS NULL) = (anulado_at IS NULL))
);

CREATE UNIQUE INDEX idx_notas_compra_proveedor_nro
    ON notas_compra (proveedor_id, nro_nota)
    WHERE anulado_at IS NULL;

CREATE TABLE nota_compra_items (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    nota_compra_id      UUID NOT NULL REFERENCES notas_compra(id) ON DELETE CASCADE,
    producto_id         UUID NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    cantidad_comprada   NUMERIC(12, 4) NOT NULL CHECK (cantidad_comprada > 0),
    cantidad_devuelta   NUMERIC(12, 4) NOT NULL DEFAULT 0 CHECK (cantidad_devuelta >= 0),
    precio_unit_orig    NUMERIC(12, 4) NOT NULL CHECK (precio_unit_orig >= 0),
    precio_unit_bs      NUMERIC(12, 4) NOT NULL CHECK (precio_unit_bs >= 0),
    moneda              moneda_tipo NOT NULL DEFAULT 'BOB',
    subtotal_neto_bs    NUMERIC(14, 2) GENERATED ALWAYS AS (
                            ROUND((cantidad_comprada - cantidad_devuelta) * precio_unit_bs, 2)
                        ) STORED,
    destino             destino_compra_item NOT NULL DEFAULT 'CAMPANA_ACTUAL',
    campana_destino_id  UUID REFERENCES campanas(id) ON DELETE RESTRICT,
    tercero_nombre      VARCHAR(120), -- Obligatorio si destino = 'TERCERO_POR_COBRAR'
    estado_entrega      estado_entrega_item NOT NULL DEFAULT 'RECIBIDO',
    observaciones       TEXT,
    CHECK (cantidad_devuelta <= cantidad_comprada),
    CHECK (
        (destino <> 'TERCERO_POR_COBRAR') OR (tercero_nombre IS NOT NULL AND LENGTH(TRIM(tercero_nombre)) > 0)
    )
);

-- -----------------------------------------------------------------------------
-- 4. CAPAS DE STOCK (INVENTORY LOTS) — SOPORTA MULTI-PRECIO Y PREPAGADOS
-- -----------------------------------------------------------------------------
-- Cada ítem recibido de factura o sobrante de campaña anterior crea un lote.
-- Permite consumir 20 L a precio P1 + 24 L a precio P2 en una sola aplicación.
CREATE TABLE lotes_stock (
    id                       UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id               UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    producto_id              UUID NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    nota_compra_item_id      UUID REFERENCES nota_compra_items(id) ON DELETE RESTRICT, -- NULL si es saldo inicial
    es_prepagado             BOOLEAN NOT NULL DEFAULT FALSE, -- TRUE = pagado en campaña anterior (cobra 0 Bs)
    propietario_productor_id UUID REFERENCES productores(id) ON DELETE RESTRICT, -- NULL = bodega común
    cantidad_inicial         NUMERIC(12, 4) NOT NULL CHECK (cantidad_inicial > 0),
    cantidad_disponible      NUMERIC(12, 4) NOT NULL CHECK (cantidad_disponible >= 0),
    costo_unit_bs            NUMERIC(12, 4) NOT NULL CHECK (costo_unit_bs >= 0),
    fecha_ingreso            DATE NOT NULL,
    observaciones            TEXT,
    created_at               TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (cantidad_disponible <= cantidad_inicial),
    CHECK (es_prepagado = TRUE OR propietario_productor_id IS NULL)
);

CREATE INDEX idx_lotes_stock_fifo
    ON lotes_stock (campana_id, producto_id, es_prepagado DESC, fecha_ingreso ASC)
    WHERE cantidad_disponible > 0;

-- -----------------------------------------------------------------------------
-- 5. APLICACIONES DE CAMPO Y CONSUMOS POR LOTE (1 FILA AGRONÓMICA -> N LOTES)
-- -----------------------------------------------------------------------------
CREATE TABLE aplicaciones (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id          UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    campana_lote_id     UUID NOT NULL REFERENCES campana_lotes(id) ON DELETE RESTRICT,
    orden_etapa         SMALLINT NOT NULL CHECK (orden_etapa > 0), -- 1: Herbicida, 2: 1er Fung., etc.
    nombre_etapa        VARCHAR(120) NOT NULL,
    hectareas_aplicadas NUMERIC(10, 2) NOT NULL CHECK (hectareas_aplicadas > 0),
    fecha_aplicacion    DATE NOT NULL,
    observaciones       TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Hecho agronómico puro (1 sola fila por producto en la fumigada)
CREATE TABLE aplicacion_items (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    aplicacion_id       UUID NOT NULL REFERENCES aplicaciones(id) ON DELETE CASCADE,
    producto_id         UUID NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    modo_calculo        modo_calculo_item NOT NULL DEFAULT 'DOSIS_HA',
    dosis_ha            NUMERIC(12, 6) CHECK (dosis_ha IS NULL OR dosis_ha >= 0),
    cantidad_aplicada   NUMERIC(12, 4) NOT NULL CHECK (cantidad_aplicada > 0),
    observaciones       TEXT,
    estado              estado_aplicacion_item NOT NULL DEFAULT 'ACTIVO'
);

-- Desglose financiero exacto (ej. 20 L de Lote A + 24 L de Lote B, o parte prepagada + parte nueva)
CREATE TABLE aplicacion_item_consumos (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    aplicacion_item_id  UUID NOT NULL REFERENCES aplicacion_items(id) ON DELETE CASCADE,
    lote_stock_id       UUID NOT NULL REFERENCES lotes_stock(id) ON DELETE RESTRICT,
    cantidad_consumida  NUMERIC(12, 4) NOT NULL CHECK (cantidad_consumida > 0),
    costo_unit_bs       NUMERIC(12, 4) NOT NULL CHECK (costo_unit_bs >= 0),
    es_prepagado        BOOLEAN NOT NULL DEFAULT FALSE,
    costo_bruto_bs      NUMERIC(14, 2) GENERATED ALWAYS AS (
                            ROUND(cantidad_consumida * costo_unit_bs, 2)
                        ) STORED,
    costo_neto_cobrar_bs NUMERIC(14, 2) GENERATED ALWAYS AS (
                            CASE WHEN es_prepagado THEN 0.00
                                 ELSE ROUND(cantidad_consumida * costo_unit_bs, 2)
                            END
                        ) STORED,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_consumos_item ON aplicacion_item_consumos (aplicacion_item_id);
CREATE INDEX idx_consumos_lote ON aplicacion_item_consumos (lote_stock_id);

-- Tratamiento de semilla / inoculantes (overlay sobre aplicaciones e ítems)
CREATE TABLE siembra_tratamientos (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id          UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    campana_lote_id     UUID NOT NULL REFERENCES campana_lotes(id) ON DELETE RESTRICT,
    aplicacion_id       UUID NOT NULL UNIQUE REFERENCES aplicaciones(id) ON DELETE CASCADE,
    bolsas_semilla      INTEGER NOT NULL CHECK (bolsas_semilla > 0),
    peso_bolsa_kg       NUMERIC(12, 4) NOT NULL CHECK (peso_bolsa_kg > 0),
    observaciones       TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE siembra_tratamiento_items (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    siembra_tratamiento_id  UUID NOT NULL REFERENCES siembra_tratamientos(id) ON DELETE CASCADE,
    aplicacion_item_id      UUID NOT NULL UNIQUE REFERENCES aplicacion_items(id) ON DELETE CASCADE,
    modo_calculo            modo_calculo_siembra NOT NULL DEFAULT 'DOSIS_TN_SEMILLA',
    dosis_tn_semilla        NUMERIC(12, 6) CHECK (dosis_tn_semilla IS NULL OR dosis_tn_semilla > 0),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK ((modo_calculo = 'DOSIS_TN_SEMILLA') = (dosis_tn_semilla IS NOT NULL))
);

CREATE INDEX idx_siembra_tratamientos_campana ON siembra_tratamientos (campana_id, campana_lote_id);
CREATE INDEX idx_siembra_tratamiento_items_trat ON siembra_tratamiento_items (siembra_tratamiento_id);

-- -----------------------------------------------------------------------------
-- 6. KARDEX INMUTABLE Y CONTEOS FÍSICOS DE CIERRE
-- -----------------------------------------------------------------------------
CREATE TABLE movimientos_kardex (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id          UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    producto_id         UUID NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    lote_stock_id       UUID REFERENCES lotes_stock(id) ON DELETE RESTRICT,
    tipo                tipo_movimiento_kardex NOT NULL,
    cantidad_signed     NUMERIC(12, 4) NOT NULL, -- Positivo = entrada, Negativo = salida
    costo_unit_bs       NUMERIC(12, 4) NOT NULL DEFAULT 0,
    referencia_tabla    VARCHAR(60),             -- 'nota_compra_items', 'aplicacion_item_consumos', etc.
    referencia_id       UUID,
    fecha_movimiento    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    observaciones       TEXT
);

CREATE INDEX idx_kardex_campana_prod ON movimientos_kardex (campana_id, producto_id, fecha_movimiento);

CREATE TABLE conteos_fisicos (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id          UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    producto_id         UUID NOT NULL REFERENCES productos(id) ON DELETE RESTRICT,
    fecha_conteo        DATE NOT NULL,
    cantidad_teorica    NUMERIC(12, 4) NOT NULL,
    cantidad_fisica     NUMERIC(12, 4) NOT NULL CHECK (cantidad_fisica >= 0),
    desvio              NUMERIC(12, 4) GENERATED ALWAYS AS (cantidad_fisica - cantidad_teorica) STORED,
    valor_unit_ref_bs   NUMERIC(12, 4) NOT NULL DEFAULT 0,
    traspasado_campana_id UUID REFERENCES campanas(id), -- Campaña siguiente a la que se arrastró el sobrante
    observaciones       TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- -----------------------------------------------------------------------------
-- 7. VISTAS DE LIQUIDACIÓN Y CONCILIACIÓN EN TIEMPO REAL
-- -----------------------------------------------------------------------------

-- A) Liquidación exacta por productor y campaña (Bruto vs. Prepagado vs. Neto a Cobrar)
CREATE OR REPLACE VIEW v_liquidacion_productor AS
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
    WHERE ai.estado = 'ACTIVO'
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

-- B) Cuadre físico por producto (Disponible vs. Aplicado vs. Sobrante Teórico)
CREATE OR REPLACE VIEW v_cuadre_fisico_campana AS
WITH stock AS (
    SELECT
        ls.campana_id,
        ls.producto_id,
        SUM(CASE WHEN ls.nota_compra_item_id IS NULL THEN ls.cantidad_inicial ELSE 0 END) AS stock_inicial,
        SUM(CASE WHEN ls.nota_compra_item_id IS NOT NULL THEN ls.cantidad_inicial ELSE 0 END) AS compras_recibidas,
        SUM(ls.cantidad_inicial) AS total_ingresado,
        SUM(ls.cantidad_disponible) AS sobrante_teorico,
        ROUND(SUM(ls.cantidad_disponible * ls.costo_unit_bs), 2) AS valor_sobrante_teorico_bs
    FROM lotes_stock ls
    GROUP BY ls.campana_id, ls.producto_id
),
aplicado AS (
    SELECT
        ls.campana_id,
        ls.producto_id,
        SUM(aic.cantidad_consumida) AS total_aplicado
    FROM aplicacion_item_consumos aic
    JOIN aplicacion_items ai ON ai.id = aic.aplicacion_item_id
    JOIN aplicaciones a ON a.id = ai.aplicacion_id
    JOIN lotes_stock ls ON ls.id = aic.lote_stock_id
    WHERE ai.estado = 'ACTIVO'
      AND a.campana_id = ls.campana_id
      AND ai.producto_id = ls.producto_id
    GROUP BY ls.campana_id, ls.producto_id
),
devuelto AS (
    SELECT
        ls.campana_id,
        ls.producto_id,
        SUM(-mk.cantidad_signed) AS total_devuelto
    FROM movimientos_kardex mk
    JOIN lotes_stock ls ON ls.id = mk.lote_stock_id
    WHERE mk.tipo = 'DEVOLUCION'
      AND mk.lote_stock_id IS NOT NULL
      AND mk.campana_id = ls.campana_id
      AND mk.producto_id = ls.producto_id
    GROUP BY ls.campana_id, ls.producto_id
)
SELECT
    s.campana_id,
    pr.id                                   AS producto_id,
    pr.nombre_canonico                      AS producto,
    pr.unidad,
    s.stock_inicial,
    s.compras_recibidas,
    s.total_ingresado - COALESCE(d.total_devuelto, 0) AS total_disponible,
    COALESCE(ap.total_aplicado, 0)          AS total_aplicado,
    s.sobrante_teorico,
    s.valor_sobrante_teorico_bs,
    COALESCE(d.total_devuelto, 0)           AS total_devuelto,
    s.compras_recibidas - COALESCE(d.total_devuelto, 0) AS compras_netas
FROM stock s
JOIN productos pr ON pr.id = s.producto_id
LEFT JOIN aplicado ap ON ap.campana_id = s.campana_id AND ap.producto_id = s.producto_id
LEFT JOIN devuelto d  ON d.campana_id = s.campana_id  AND d.producto_id = s.producto_id;

-- C) Auditoría de Notas de Compra (detecta diferencias entre papel y suma original de ítems)
-- total_calculado_bs es alias deprecado de total_neto_calculado_bs.
CREATE OR REPLACE VIEW v_auditoria_notas_compra AS
SELECT
    nc.id,
    nc.campana_id,
    prov.nombre                             AS proveedor,
    nc.nro_nota,
    nc.fecha,
    nc.total_declarado_bs,
    COALESCE(SUM(nci.subtotal_neto_bs), 0) - nc.descuento_global_bs AS total_calculado_bs,
    nc.total_declarado_bs - (
        COALESCE(SUM(ROUND(nci.cantidad_comprada * nci.precio_unit_bs, 2)), 0) - nc.descuento_global_bs
    ) AS diferencia_bs,
    COALESCE(SUM(ROUND(nci.cantidad_comprada * nci.precio_unit_bs, 2)), 0) - nc.descuento_global_bs AS total_bruto_calculado_bs,
    COALESCE(SUM(nci.subtotal_neto_bs), 0) - nc.descuento_global_bs AS total_neto_calculado_bs
FROM notas_compra nc
JOIN proveedores prov          ON prov.id = nc.proveedor_id
LEFT JOIN nota_compra_items nci ON nci.nota_compra_id = nc.id
WHERE nc.anulado_at IS NULL
GROUP BY nc.id, nc.campana_id, prov.nombre, nc.nro_nota, nc.fecha, nc.total_declarado_bs, nc.descuento_global_bs;


-- Actual collections on third-party receivables, distinct from inventory cash recovery.
CREATE TABLE tercero_abonos (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sync_status         TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    nota_compra_item_id UUID NOT NULL REFERENCES nota_compra_items(id) ON DELETE RESTRICT,
    fecha_abono         DATE NOT NULL,
    monto_bs            NUMERIC(14, 2) NOT NULL CHECK (monto_bs > 0),
    observaciones       TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_tercero_abonos_item ON tercero_abonos (nota_compra_item_id);

-- -----------------------------------------------------------------------------
-- 8. VENTAS DE GRANO / LIQUIDACIONES DE COSECHA Y ENTREGAS POR PRODUCTOR
-- -----------------------------------------------------------------------------
CREATE TYPE estado_pago_venta AS ENUM ('PENDIENTE', 'PARCIAL', 'PAGADA');

CREATE TABLE liquidaciones_venta (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sync_status         TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    campana_id          UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    industria           VARCHAR(120) NOT NULL,
    acopio              VARCHAR(120),
    cliente             VARCHAR(120),
    grano               VARCHAR(60) NOT NULL DEFAULT 'SOYA',
    fecha_pago          DATE,
    estado_pago         estado_pago_venta NOT NULL DEFAULT 'PENDIENTE',
    precio_tn_bs        NUMERIC(12, 4) NOT NULL CHECK (precio_tn_bs >= 0),
    foto_boleta_url     TEXT,
    total_impreso_bs    NUMERIC(14, 2) NOT NULL,
    observaciones       TEXT,
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE entrega_grano_items (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    liquidacion_venta_id    UUID NOT NULL REFERENCES liquidaciones_venta(id) ON DELETE CASCADE,
    campana_lote_id         UUID NOT NULL REFERENCES campana_lotes(id) ON DELETE RESTRICT,
    productor_id            UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    fecha_ingreso           DATE NOT NULL,
    nro_guia                VARCHAR(60) NOT NULL,
    placa                   VARCHAR(30),
    peso_neto_kg            NUMERIC(12, 4) NOT NULL CHECK (peso_neto_kg <> 0),
    descuento_kg            NUMERIC(12, 4) NOT NULL DEFAULT 0 CHECK (descuento_kg >= 0),
    peso_liquido_kg         NUMERIC(12, 4) NOT NULL,
    precio_unit_bs          NUMERIC(12, 4) NOT NULL CHECK (precio_unit_bs >= 0),
    total_bs                NUMERIC(14, 2) NOT NULL,
    peso_liquido_auditado_kg NUMERIC(12, 4),
    observaciones           TEXT,
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_liquidaciones_venta_campana ON liquidaciones_venta (campana_id, created_at);
CREATE INDEX idx_entrega_grano_liq ON entrega_grano_items (liquidacion_venta_id);
CREATE INDEX idx_entrega_grano_lote_prod ON entrega_grano_items (campana_lote_id, productor_id);

-- 9. OCR privado: espejo estructural. La cola móvil no se sincroniza ni se
-- expone a clientes web; las imágenes no deben subirse a estas tablas.
CREATE TABLE scan_jobs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campaign_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    kind TEXT NOT NULL CHECK (kind IN ('purchase', 'grain', 'quick_expense')),
    state TEXT NOT NULL CHECK (state IN ('PENDIENTE_RED', 'PROCESANDO', 'LISTO_REVISION', 'CONFIRMADO', 'ERROR')),
    upload_consented_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL,
    available_at TIMESTAMPTZ NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    lease_token UUID,
    lease_until TIMESTAMPTZ,
    result_json TEXT CHECK (length(result_json) <= 524288),
    error_code TEXT CHECK (length(error_code) <= 32),
    record_id UUID,
    CHECK ((state = 'PROCESANDO') = (lease_token IS NOT NULL)),
    CHECK ((state = 'PROCESANDO') = (lease_until IS NOT NULL)),
    CHECK ((state IN ('LISTO_REVISION', 'CONFIRMADO')) = (result_json IS NOT NULL)),
    CHECK ((state = 'ERROR') = (error_code IS NOT NULL)),
    CHECK ((state = 'CONFIRMADO') = (record_id IS NOT NULL)),
    UNIQUE (kind, record_id)
);

CREATE TABLE scan_pages (
    job_id UUID NOT NULL REFERENCES scan_jobs(id) ON DELETE CASCADE,
    page_index SMALLINT NOT NULL CHECK (page_index BETWEEN 0 AND 9),
    bytes BYTEA NOT NULL CHECK (octet_length(bytes) BETWEEN 1 AND 1000000),
    sha256_hex TEXT NOT NULL CHECK (sha256_hex ~ '^[0-9a-f]{64}$'),
    PRIMARY KEY (job_id, page_index),
    UNIQUE (job_id, sha256_hex)
);

CREATE INDEX idx_scan_jobs_available ON scan_jobs (state, available_at, created_at);
CREATE INDEX idx_scan_jobs_campaign ON scan_jobs (campaign_id, created_at);
ALTER TABLE scan_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE scan_pages ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON scan_jobs, scan_pages FROM PUBLIC;

-- 10. Costos operativos no agroquímicos y ventas de semilla a terceros (Fase 11).
CREATE TABLE costos_operativos (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id              UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha                   DATE NOT NULL,
    categoria               TEXT NOT NULL CHECK (categoria IN (
        'SEMILLA', 'VENTA_SEMILLA_TERCERO', 'ABONO_BASE', 'FLETE_INSUMOS',
        'FLETE_GRANO', 'COSECHA', 'MAQUINARIA', 'DIESEL'
    )),
    detalle                 TEXT NOT NULL CHECK (length(trim(detalle)) BETWEEN 1 AND 200),
    cantidad                NUMERIC(12, 4) NOT NULL CHECK (cantidad > 0),
    precio_unitario_bs      NUMERIC(12, 4) NOT NULL CHECK (precio_unitario_bs > 0),
    modo_registro           TEXT NOT NULL DEFAULT 'CANTIDAD_PRECIO' CHECK (modo_registro IN ('CANTIDAD_PRECIO', 'MONTO_DIRECTO')),
    unidad                  TEXT NOT NULL DEFAULT 'global' CHECK (unidad IN ('bolsa', 'kg', 'TN', 'ha', 'turril', 'hora', 'global')),
    moneda                  TEXT NOT NULL DEFAULT 'BOB' CHECK (moneda IN ('BOB', 'USD')),
    tipo_cambio             NUMERIC(10, 4) NOT NULL DEFAULT 1.0000 CHECK (tipo_cambio > 0),
    precio_unitario_orig    NUMERIC(12, 4) NOT NULL DEFAULT 1.0000 CHECK (precio_unitario_orig >= 0),
    estado_cobro            TEXT CHECK (estado_cobro IS NULL OR estado_cobro IN ('COBRADO', 'FIADO')),
    tercero_nombre          TEXT CHECK (tercero_nombre IS NULL OR length(trim(tercero_nombre)) BETWEEN 1 AND 120),
    bruto_bs                NUMERIC(14, 2) NOT NULL CHECK (bruto_bs > 0),
    descuento_diesel_bs     NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (descuento_diesel_bs >= 0 AND descuento_diesel_bs <= bruto_bs),
    total_bs                NUMERIC(14, 2) NOT NULL CHECK (total_bs = bruto_bs - descuento_diesel_bs),
    referencia              TEXT CHECK (length(trim(referencia)) BETWEEN 1 AND 120),
    base_reparto            TEXT NOT NULL CHECK (base_reparto IN ('DIRECTO', 'IGUAL', 'HECTAREAS', 'PONDERADO')),
    motivo_anulacion        TEXT CHECK (length(trim(motivo_anulacion)) BETWEEN 1 AND 200),
    anulado_at              TIMESTAMPTZ,
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (descuento_diesel_bs = 0 OR categoria = 'COSECHA'),
    CHECK (modo_registro <> 'MONTO_DIRECTO' OR (cantidad = 1.0000 AND unidad = 'global')),
    CHECK (moneda <> 'BOB' OR tipo_cambio = 1.0000),
    CHECK (categoria = 'VENTA_SEMILLA_TERCERO' OR (estado_cobro IS NULL AND tercero_nombre IS NULL)),
    CHECK (estado_cobro <> 'FIADO' OR tercero_nombre IS NOT NULL),
    CHECK ((motivo_anulacion IS NULL) = (anulado_at IS NULL))
);

CREATE TABLE costos_operativos_repartos (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    costo_id                UUID NOT NULL REFERENCES costos_operativos(id) ON DELETE RESTRICT,
    productor_id            UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    peso                    NUMERIC(12, 4) NOT NULL CHECK (peso > 0),
    monto_bs                NUMERIC(14, 2) NOT NULL CHECK (monto_bs >= 0),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (costo_id, productor_id)
);

CREATE INDEX idx_costos_operativos_campana ON costos_operativos (campana_id, fecha, created_at, id);
CREATE INDEX idx_costos_repartos_productor ON costos_operativos_repartos (productor_id);

-- 11. Caja común, verificaciones y compensaciones entre socios (Fase 11).
CREATE TABLE caja_movimientos (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id              UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha                   DATE NOT NULL,
    categoria               TEXT NOT NULL CHECK (categoria IN (
        'PAGO_INDUSTRIA', 'DEVOLUCION_PROVEEDOR', 'INTERES_BANCARIO', 'RECUPERACION_PRESTAMO',
        'INGRESO_OTRO', 'GASTO_AGRICOLA', 'GASTO_PERSONAL', 'PRESTAMO_TERCERO',
        'EGRESO_OTRO', 'ANTICIPO_SOCIO', 'PAGO_SOCIO', 'ARRASTRE_CAMPANA',
        'SALDO_INICIAL_CAJA', 'APORTE_SOCIO', 'RETIRO_ANTICIPO_SOCIO'
    )),
    concepto                TEXT NOT NULL CHECK (length(trim(concepto)) BETWEEN 1 AND 240),
    monto_bruto_bs          NUMERIC(14, 2) NOT NULL CHECK (monto_bruto_bs > 0),
    retencion_bs            NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (retencion_bs >= 0 AND retencion_bs < monto_bruto_bs),
    productor_id            UUID REFERENCES productores(id) ON DELETE RESTRICT,
    campana_origen_id       UUID REFERENCES campanas(id) ON DELETE RESTRICT,
    origen_tabla            TEXT CHECK (origen_tabla IS NULL OR origen_tabla IN (
        'notas_compra', 'liquidaciones_venta', 'costos_operativos', 'tercero_abonos'
    )),
    origen_id               TEXT,
    motivo_anulacion        TEXT CHECK (motivo_anulacion IS NULL OR length(trim(motivo_anulacion)) BETWEEN 1 AND 200),
    anulado_at              TIMESTAMPTZ,
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (categoria = 'INTERES_BANCARIO' OR retencion_bs = 0),
    CHECK ((categoria IN ('ANTICIPO_SOCIO', 'APORTE_SOCIO', 'RETIRO_ANTICIPO_SOCIO', 'PAGO_SOCIO')) = (productor_id IS NOT NULL)),
    CHECK ((categoria = 'ARRASTRE_CAMPANA') = (campana_origen_id IS NOT NULL)),
    CHECK (campana_origen_id IS NULL OR campana_origen_id <> campana_id),
    CHECK ((origen_tabla IS NULL) = (origen_id IS NULL)),
    CHECK ((motivo_anulacion IS NULL) = (anulado_at IS NULL))
);

CREATE TABLE caja_verificaciones (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id              UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha_corte             DATE NOT NULL,
    saldo_observado_bs      NUMERIC(14, 2) NOT NULL,
    saldo_libros_bs         NUMERIC(14, 2) NOT NULL,
    referencia              TEXT NOT NULL CHECK (length(trim(referencia)) BETWEEN 1 AND 240),
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE compensaciones_socios (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id              UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha                   DATE NOT NULL,
    socio_origen_id         UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    socio_destino_id        UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    concepto                TEXT NOT NULL CHECK (length(trim(concepto)) BETWEEN 1 AND 240),
    monto_bs                NUMERIC(14, 2) NOT NULL CHECK (monto_bs > 0),
    motivo_anulacion        TEXT CHECK (motivo_anulacion IS NULL OR length(trim(motivo_anulacion)) BETWEEN 1 AND 200),
    anulado_at              TIMESTAMPTZ,
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (socio_origen_id <> socio_destino_id),
    CHECK ((motivo_anulacion IS NULL) = (anulado_at IS NULL))
);

CREATE INDEX idx_caja_movimientos_campana_fecha ON caja_movimientos (campana_id, fecha, created_at, id);
CREATE UNIQUE INDEX idx_caja_movimientos_origen ON caja_movimientos (origen_tabla, origen_id)
    WHERE origen_tabla IS NOT NULL AND origen_id IS NOT NULL AND anulado_at IS NULL;
CREATE UNIQUE INDEX idx_caja_movimientos_saldo_inicial ON caja_movimientos (campana_id)
    WHERE categoria = 'SALDO_INICIAL_CAJA' AND anulado_at IS NULL;
CREATE UNIQUE INDEX idx_caja_movimientos_arrastre_origen ON caja_movimientos (campana_origen_id)
    WHERE campana_origen_id IS NOT NULL AND anulado_at IS NULL;
CREATE INDEX idx_caja_verificaciones_campana_fecha ON caja_verificaciones (campana_id, fecha_corte, created_at, id);
CREATE INDEX idx_compensaciones_socios_campana_fecha ON compensaciones_socios (campana_id, fecha, created_at, id);

-- 12. Arrastre contable de socios, sin efecto en caja física.
CREATE TABLE arrastres_saldos_socios (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_origen_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    campana_destino_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    productor_id UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    fecha DATE NOT NULL,
    saldo_bs NUMERIC(14, 2) NOT NULL CHECK (saldo_bs <> 0),
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (campana_origen_id <> campana_destino_id),
    UNIQUE (campana_origen_id, productor_id)
);

CREATE INDEX idx_arrastres_saldos_socios_destino ON arrastres_saldos_socios(campana_destino_id, productor_id);

-- 13. Buzón de apuntes rápidos de campo (Fase 13).
CREATE TABLE apuntes_campo (
    id                      UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id              UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha                   DATE NOT NULL,
    nota                    TEXT NOT NULL CHECK (length(trim(nota)) BETWEEN 1 AND 300),
    monto_estimado_bs       NUMERIC(14, 2) CHECK (monto_estimado_bs IS NULL OR monto_estimado_bs > 0),
    foto_url                TEXT,
    estado                  TEXT NOT NULL DEFAULT 'PENDIENTE' CHECK (estado IN ('PENDIENTE', 'CONVERTIDO', 'DESCARTADO')),
    destino_tipo            TEXT CHECK (destino_tipo IS NULL OR destino_tipo IN ('COMPRA', 'COSTO_OPERATIVO', 'CAJA')),
    destino_id              TEXT,
    sync_status             TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK ((estado = 'CONVERTIDO') = (destino_tipo IS NOT NULL AND destino_id IS NOT NULL))
);

CREATE INDEX idx_apuntes_campo_campana_estado ON apuntes_campo (campana_id, estado, fecha, created_at, id);
