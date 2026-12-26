-- HISTORIC SNAPSHOT (Phase 11): superseded by database/schema.sql (active v9 source of truth).
-- Phase 11: operating recognition, independent of cash and inventory movement.
CREATE TABLE costos_operativos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha DATE NOT NULL,
    categoria TEXT NOT NULL CHECK (categoria IN (
        'SEMILLA', 'VENTA_SEMILLA_TERCERO', 'ABONO_BASE', 'FLETE_INSUMOS',
        'FLETE_GRANO', 'COSECHA', 'MAQUINARIA', 'DIESEL'
    )),
    detalle TEXT NOT NULL CHECK (length(trim(detalle)) BETWEEN 1 AND 200),
    cantidad NUMERIC(12, 4) NOT NULL CHECK (cantidad > 0),
    precio_unitario_bs NUMERIC(12, 4) NOT NULL CHECK (precio_unitario_bs > 0),
    bruto_bs NUMERIC(14, 2) NOT NULL CHECK (bruto_bs > 0 AND bruto_bs = ROUND(cantidad * precio_unitario_bs, 2)),
    descuento_diesel_bs NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (descuento_diesel_bs >= 0 AND descuento_diesel_bs <= bruto_bs),
    total_bs NUMERIC(14, 2) NOT NULL CHECK (total_bs = bruto_bs - descuento_diesel_bs),
    referencia TEXT CHECK (length(trim(referencia)) BETWEEN 1 AND 120),
    base_reparto TEXT NOT NULL CHECK (base_reparto IN ('DIRECTO', 'IGUAL', 'HECTAREAS', 'PONDERADO')),
    motivo_anulacion TEXT CHECK (length(trim(motivo_anulacion)) BETWEEN 1 AND 200),
    anulado_at TIMESTAMPTZ,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CHECK (descuento_diesel_bs = 0 OR (categoria = 'COSECHA' AND referencia IS NOT NULL)),
    CHECK ((motivo_anulacion IS NULL) = (anulado_at IS NULL))
);

CREATE TABLE costos_operativos_repartos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    costo_id UUID NOT NULL REFERENCES costos_operativos(id) ON DELETE RESTRICT,
    productor_id UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    peso BIGINT NOT NULL CHECK (peso BETWEEN 1 AND 999999999999),
    monto_bs NUMERIC(14, 2) NOT NULL CHECK (monto_bs >= 0),
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE(costo_id, productor_id)
);

CREATE INDEX idx_costos_operativos_campana ON costos_operativos(campana_id, fecha, created_at, id);
CREATE INDEX idx_costos_repartos_productor ON costos_operativos_repartos(productor_id);
