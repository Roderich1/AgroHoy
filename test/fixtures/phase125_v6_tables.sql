-- The three actual v6 table definitions replaced by v7.

CREATE TABLE costos_operativos (
    id TEXT NOT NULL PRIMARY KEY,
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha TEXT NOT NULL,
    categoria TEXT NOT NULL CHECK (categoria IN (
        'SEMILLA', 'VENTA_SEMILLA_TERCERO', 'ABONO_BASE', 'FLETE_INSUMOS',
        'FLETE_GRANO', 'COSECHA', 'MAQUINARIA', 'DIESEL'
    )),
    detalle TEXT NOT NULL CHECK (length(trim(detalle)) BETWEEN 1 AND 200),
    cantidad INTEGER NOT NULL CHECK (cantidad BETWEEN 1 AND 999999999999),
    precio_unitario_bs INTEGER NOT NULL CHECK (precio_unitario_bs BETWEEN 1 AND 999999999999),
    bruto_bs INTEGER NOT NULL CHECK (bruto_bs BETWEEN 1 AND 99999999999999),
    descuento_diesel_bs INTEGER NOT NULL DEFAULT 0 CHECK (descuento_diesel_bs >= 0 AND descuento_diesel_bs <= bruto_bs),
    total_bs INTEGER NOT NULL CHECK (total_bs = bruto_bs - descuento_diesel_bs),
    referencia TEXT CHECK (length(trim(referencia)) BETWEEN 1 AND 120),
    base_reparto TEXT NOT NULL CHECK (base_reparto IN ('DIRECTO', 'IGUAL', 'HECTAREAS', 'PONDERADO')),
    motivo_anulacion TEXT CHECK (length(trim(motivo_anulacion)) BETWEEN 1 AND 200),
    anulado_at INTEGER,
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    CHECK (descuento_diesel_bs = 0 OR (categoria = 'COSECHA' AND referencia IS NOT NULL)),
    CHECK ((motivo_anulacion IS NULL) = (anulado_at IS NULL))
) STRICT;

CREATE TABLE caja_movimientos (
    id TEXT NOT NULL PRIMARY KEY,
    campana_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    fecha TEXT NOT NULL CHECK (length(fecha) = 10 AND date(fecha, '+0 days') IS fecha),
    categoria TEXT NOT NULL CHECK (categoria IN (
      'PAGO_INDUSTRIA', 'DEVOLUCION_PROVEEDOR', 'INTERES_BANCARIO', 'RECUPERACION_PRESTAMO',
      'INGRESO_OTRO', 'GASTO_AGRICOLA', 'GASTO_PERSONAL', 'PRESTAMO_TERCERO',
      'EGRESO_OTRO', 'ANTICIPO_SOCIO', 'PAGO_SOCIO', 'ARRASTRE_CAMPANA'
    )),
    concepto TEXT NOT NULL CHECK (length(trim(concepto)) BETWEEN 1 AND 240),
    monto_bruto_bs INTEGER NOT NULL CHECK (monto_bruto_bs BETWEEN 1 AND 99999999999999),
    retencion_bs INTEGER NOT NULL DEFAULT 0 CHECK (retencion_bs >= 0 AND retencion_bs < monto_bruto_bs),
    productor_id TEXT REFERENCES productores(id) ON DELETE RESTRICT,
    campana_origen_id TEXT UNIQUE REFERENCES campanas(id) ON DELETE RESTRICT,
    created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER) * 1000000),
    sync_status TEXT NOT NULL DEFAULT 'PENDING' CHECK (sync_status IN ('PENDING', 'SYNCED', 'ERROR')),
    CHECK (categoria = 'INTERES_BANCARIO' OR retencion_bs = 0),
    CHECK ((categoria IN ('ANTICIPO_SOCIO', 'PAGO_SOCIO')) = (productor_id IS NOT NULL)),
    CHECK ((categoria = 'ARRASTRE_CAMPANA') = (campana_origen_id IS NOT NULL)),
    CHECK (campana_origen_id IS NULL OR campana_origen_id <> campana_id)
) STRICT;

CREATE TABLE scan_jobs (
    id TEXT NOT NULL PRIMARY KEY,
    campaign_id TEXT NOT NULL REFERENCES campanas(id) ON DELETE RESTRICT,
    kind TEXT NOT NULL CHECK (kind IN ('purchase', 'grain')),
    state TEXT NOT NULL CHECK (state IN ('PENDIENTE_RED', 'PROCESANDO', 'LISTO_REVISION', 'CONFIRMADO', 'ERROR')),
    upload_consented_at INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    available_at INTEGER NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    lease_token TEXT,
    lease_until INTEGER,
    result_json TEXT CHECK (length(result_json) <= 524288),
    error_code TEXT CHECK (length(error_code) <= 32),
    record_id TEXT,
    CHECK ((state = 'PROCESANDO') = (lease_token IS NOT NULL)),
    CHECK ((state = 'PROCESANDO') = (lease_until IS NOT NULL)),
    CHECK ((state IN ('LISTO_REVISION', 'CONFIRMADO')) = (result_json IS NOT NULL)),
    CHECK ((state = 'ERROR') = (error_code IS NOT NULL)),
    CHECK ((state = 'CONFIRMADO') = (record_id IS NOT NULL)),
    UNIQUE (kind, record_id)
) STRICT;

CREATE INDEX idx_costos_operativos_campana ON costos_operativos(campana_id, fecha, created_at, id);

CREATE INDEX idx_caja_movimientos_campana_fecha ON caja_movimientos (campana_id, fecha, created_at, id);

CREATE INDEX idx_scan_jobs_available ON scan_jobs (state, available_at, created_at);

CREATE INDEX idx_scan_jobs_campaign ON scan_jobs (campaign_id, created_at);
