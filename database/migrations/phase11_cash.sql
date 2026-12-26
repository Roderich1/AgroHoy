-- HISTORIC SNAPSHOT (Phase 11): superseded by database/schema.sql (active v9 source of truth).
-- Phase 11 cash/partner schema mirror. Requires existing campaigns and producers.
CREATE TABLE caja_movimientos (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha DATE NOT NULL,
    categoria TEXT NOT NULL CHECK (categoria IN (
      'PAGO_INDUSTRIA', 'DEVOLUCION_PROVEEDOR', 'INTERES_BANCARIO', 'RECUPERACION_PRESTAMO',
      'INGRESO_OTRO', 'GASTO_AGRICOLA', 'GASTO_PERSONAL', 'PRESTAMO_TERCERO',
      'EGRESO_OTRO', 'ANTICIPO_SOCIO', 'PAGO_SOCIO', 'ARRASTRE_CAMPANA'
    )),
    concepto TEXT NOT NULL CHECK (length(trim(concepto)) BETWEEN 1 AND 240),
    monto_bruto_bs NUMERIC(14, 2) NOT NULL CHECK (monto_bruto_bs > 0),
    retencion_bs NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (retencion_bs >= 0 AND retencion_bs < monto_bruto_bs),
    productor_id UUID REFERENCES productores(id) ON DELETE RESTRICT,
    campana_origen_id UUID UNIQUE REFERENCES campanas(id) ON DELETE RESTRICT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    CHECK (categoria = 'INTERES_BANCARIO' OR retencion_bs = 0),
    CHECK ((categoria IN ('ANTICIPO_SOCIO', 'PAGO_SOCIO')) = (productor_id IS NOT NULL)),
    CHECK ((categoria = 'ARRASTRE_CAMPANA') = (campana_origen_id IS NOT NULL)),
    CHECK (campana_origen_id IS NULL OR campana_origen_id <> campana_id)
);

CREATE TABLE caja_verificaciones (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha_corte DATE NOT NULL,
    saldo_observado_bs NUMERIC(14, 2) NOT NULL,
    saldo_libros_bs NUMERIC(14, 2) NOT NULL,
    referencia TEXT NOT NULL CHECK (length(trim(referencia)) BETWEEN 1 AND 240),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR'))
);

CREATE TABLE compensaciones_socios (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    campana_id UUID NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha DATE NOT NULL,
    socio_origen_id UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    socio_destino_id UUID NOT NULL REFERENCES productores(id) ON DELETE RESTRICT,
    concepto TEXT NOT NULL CHECK (length(trim(concepto)) BETWEEN 1 AND 240),
    monto_bs NUMERIC(14, 2) NOT NULL CHECK (monto_bs > 0),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    CHECK (socio_origen_id <> socio_destino_id)
);

CREATE INDEX idx_caja_movimientos_campana_fecha ON caja_movimientos (campana_id, fecha, created_at, id);
CREATE INDEX idx_caja_verificaciones_campana_fecha ON caja_verificaciones (campana_id, fecha_corte, created_at, id);
CREATE INDEX idx_compensaciones_socios_campana_fecha ON compensaciones_socios (campana_id, fecha, created_at, id);
