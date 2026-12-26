-- AgroHoy Phase 10: standalone, private staging relay. Apply once in isolation.
BEGIN;

CREATE SCHEMA agrohoy_sync_private;
REVOKE ALL ON SCHEMA agrohoy_sync_private FROM PUBLIC, anon, authenticated;

CREATE TABLE agrohoy_sync_private.scopes (
  org_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  revision bigint NOT NULL DEFAULT 0 CHECK (revision >= 0),
  PRIMARY KEY (org_id, campaign_id)
);

CREATE TABLE agrohoy_sync_private.members (
  org_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  user_id uuid NOT NULL,
  access_role text NOT NULL CHECK (access_role IN ('admin', 'operador', 'productor_lectura')),
  PRIMARY KEY (org_id, campaign_id, user_id),
  FOREIGN KEY (org_id, campaign_id) REFERENCES agrohoy_sync_private.scopes
);

CREATE TABLE agrohoy_sync_private.records (
  org_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  table_name text NOT NULL,
  record_id uuid NOT NULL,
  revision bigint NOT NULL CHECK (revision > 0),
  deleted boolean NOT NULL,
  payload jsonb,
  PRIMARY KEY (org_id, campaign_id, table_name, record_id),
  UNIQUE (org_id, campaign_id, revision),
  FOREIGN KEY (org_id, campaign_id) REFERENCES agrohoy_sync_private.scopes,
  CHECK ((deleted AND payload IS NULL) OR (NOT deleted AND jsonb_typeof(payload) IS NOT DISTINCT FROM 'object')),
  CHECK (table_name <> 'movimientos_kardex' OR NOT deleted)
);

CREATE TABLE agrohoy_sync_private.visible_records (
  org_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  user_id uuid NOT NULL,
  table_name text NOT NULL,
  record_id uuid NOT NULL,
  PRIMARY KEY (org_id, campaign_id, user_id, table_name, record_id),
  FOREIGN KEY (org_id, campaign_id, user_id) REFERENCES agrohoy_sync_private.members ON DELETE CASCADE,
  FOREIGN KEY (org_id, campaign_id, table_name, record_id) REFERENCES agrohoy_sync_private.records
);

CREATE TABLE agrohoy_sync_private.mutations (
  mutation_id uuid PRIMARY KEY,
  org_id uuid NOT NULL,
  campaign_id uuid NOT NULL,
  user_id uuid NOT NULL,
  request jsonb NOT NULL,
  response jsonb,
  FOREIGN KEY (org_id, campaign_id) REFERENCES agrohoy_sync_private.scopes
);

ALTER TABLE agrohoy_sync_private.scopes ENABLE ROW LEVEL SECURITY;
ALTER TABLE agrohoy_sync_private.members ENABLE ROW LEVEL SECURITY;
ALTER TABLE agrohoy_sync_private.records ENABLE ROW LEVEL SECURITY;
ALTER TABLE agrohoy_sync_private.visible_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE agrohoy_sync_private.mutations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA agrohoy_sync_private FROM PUBLIC, anon, authenticated;

CREATE FUNCTION agrohoy_sync_private.guard_ledger_change()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $function$
BEGIN
  RAISE EXCEPTION 'Kardex records are append-only' USING ERRCODE = '23514';
END;
$function$;

CREATE TRIGGER guard_ledger_change
BEFORE UPDATE OR DELETE ON agrohoy_sync_private.records
FOR EACH ROW WHEN (OLD.table_name = 'movimientos_kardex')
EXECUTE FUNCTION agrohoy_sync_private.guard_ledger_change();

CREATE FUNCTION agrohoy_sync_private.receipt_key_valid(p_org uuid, p_campaign uuid, p_name text)
RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = ''
AS $function$
  SELECT pg_catalog.length(p_name) = 138
    AND pg_catalog.substr(p_name, 1, 74) = p_org::text || '/' || p_campaign::text || '/'
    AND pg_catalog.substr(p_name, 75, 64) COLLATE pg_catalog."C" ~ '^[0-9a-f]{64}$';
$function$;

CREATE FUNCTION agrohoy_sync_private.wire_change(p_row agrohoy_sync_private.records)
RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = ''
AS $function$
  SELECT pg_catalog.jsonb_build_object(
    'table', (p_row).table_name, 'id', (p_row).record_id, 'revision', (p_row).revision::text,
    'deleted', (p_row).deleted, 'payload', (p_row).payload
  );
$function$;

-- Private records have no client policies; the RPCs authorize before any access.
-- The STABLE pull query sees one committed snapshot, including the page sentinel.
CREATE FUNCTION public.agrohoy_sync_pull(
  p_org uuid, p_campaign uuid, p_after bigint DEFAULT 0, p_limit integer DEFAULT 100
)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_role text;
  v_response jsonb;
BEGIN
  SELECT m.access_role INTO v_role
  FROM agrohoy_sync_private.members AS m
  WHERE m.org_id = p_org AND m.campaign_id = p_campaign AND m.user_id = v_actor;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Synchronization scope denied' USING ERRCODE = '42501';
  END IF;
  IF p_after IS NULL OR p_after < 0 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'Invalid revision or page size' USING ERRCODE = '22023';
  END IF;

  WITH candidates AS MATERIALIZED (
    SELECT r.revision, agrohoy_sync_private.wire_change(r) AS item
    FROM agrohoy_sync_private.records AS r
    WHERE r.org_id = p_org AND r.campaign_id = p_campaign AND r.revision > p_after
      AND (v_role IN ('admin', 'operador') OR EXISTS (
        SELECT 1 FROM agrohoy_sync_private.visible_records AS v
        WHERE v.org_id = p_org AND v.campaign_id = p_campaign AND v.user_id = v_actor
          AND v.table_name = r.table_name AND v.record_id = r.record_id
      ))
    ORDER BY r.revision
    LIMIT p_limit + 1
  ), page AS (
    SELECT revision, item FROM candidates ORDER BY revision LIMIT p_limit
  )
  SELECT pg_catalog.jsonb_build_object(
    'changes', COALESCE(pg_catalog.jsonb_agg(item ORDER BY revision), '[]'::jsonb),
    'cursor', COALESCE(pg_catalog.max(revision), p_after)::text,
    'has_more', (SELECT pg_catalog.count(*) > p_limit FROM candidates)
  ) INTO v_response FROM page;
  RETURN v_response;
END;
$function$;

CREATE FUNCTION public.agrohoy_sync_push(
  p_org uuid, p_campaign uuid, p_mutation_id uuid, p_table text, p_record_id uuid,
  p_base_revision bigint, p_deleted boolean, p_payload jsonb
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_row agrohoy_sync_private.records;
  v_previous agrohoy_sync_private.mutations;
  v_revision bigint;
  v_request jsonb;
  v_response jsonb;
BEGIN
  -- Holding a membership share lock blocks role changes through this commit.
  PERFORM 1 FROM agrohoy_sync_private.members AS m
  WHERE m.org_id = p_org AND m.campaign_id = p_campaign AND m.user_id = v_actor
    AND m.access_role IN ('admin', 'operador')
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Synchronization scope denied' USING ERRCODE = '42501';
  END IF;
  IF p_mutation_id IS NULL OR p_record_id IS NULL OR p_deleted IS NULL
     OR (p_base_revision IS NOT NULL AND p_base_revision < 1)
     OR p_table IS NULL OR p_table NOT IN (
       'campanas', 'productores', 'campana_lotes', 'campana_etapas', 'proveedores', 'productos', 'producto_alias',
       'notas_compra', 'nota_compra_items', 'lotes_stock', 'aplicaciones', 'aplicacion_items',
       'aplicacion_item_consumos', 'siembra_tratamientos', 'siembra_tratamiento_items',
       'movimientos_kardex', 'conteos_fisicos', 'tercero_abonos', 'liquidaciones_venta', 'entrega_grano_items',
       'costos_operativos', 'costos_operativos_repartos', 'caja_movimientos', 'caja_verificaciones',
       'compensaciones_socios', 'arrastres_saldos_socios', 'apuntes_campo'
     )
     OR (p_table = 'campanas' AND p_record_id <> p_campaign) THEN
    RAISE EXCEPTION 'Invalid mutation' USING ERRCODE = '22023';
  END IF;
  IF p_deleted THEN
    IF p_payload IS NOT NULL THEN
      RAISE EXCEPTION 'Tombstones must not carry payloads' USING ERRCODE = '22023';
    END IF;
  ELSE
    IF pg_catalog.jsonb_typeof(p_payload) IS DISTINCT FROM 'object'
       OR pg_catalog.octet_length(p_payload::text) > 16384 THEN
      RAISE EXCEPTION 'Invalid payload object or size' USING ERRCODE = '22023';
    END IF;
    IF (SELECT pg_catalog.count(*) FROM pg_catalog.jsonb_object_keys(p_payload)) > 64 OR EXISTS (
      SELECT 1 FROM pg_catalog.jsonb_each(p_payload) AS f(key, value)
      WHERE f.key COLLATE pg_catalog."C" !~ '^[a-z][a-z0-9_]{0,62}$'
        OR f.key IN ('id', 'sync_status', 'updated_at', 'foto_url', 'foto_boleta_url', 'local_path')
        OR CASE pg_catalog.jsonb_typeof(f.value)
          WHEN 'null' THEN false
          WHEN 'string' THEN pg_catalog.octet_length(f.value #>> '{}') > 4096
          WHEN 'number' THEN (f.value #>> '{}') !~ '^-?(0|[1-9][0-9]*)$'
            OR (f.value #>> '{}')::numeric NOT BETWEEN -9007199254740991 AND 9007199254740991
          ELSE true
        END
    ) THEN
      RAISE EXCEPTION 'Unsupported payload field' USING ERRCODE = '22023';
    END IF;
    IF (p_payload ->> 'campana_id') IS NOT NULL AND (p_payload ->> 'campana_id') <> p_campaign::text THEN
      RAISE EXCEPTION 'Payload campaign disagrees with scope' USING ERRCODE = '22023';
    END IF;
    IF p_table = 'arrastres_saldos_socios'
       AND (p_payload ->> 'campana_destino_id') IS NOT NULL
       AND (p_payload ->> 'campana_destino_id') <> p_campaign::text
       AND (p_payload ->> 'campana_origen_id') IS DISTINCT FROM p_campaign::text THEN
      RAISE EXCEPTION 'Partner carryover disagrees with scope' USING ERRCODE = '22023';
    END IF;
    IF p_payload ? 'photo_key' AND (
      p_table NOT IN ('notas_compra', 'liquidaciones_venta', 'apuntes_campo')
      OR pg_catalog.jsonb_typeof(p_payload -> 'photo_key') IS DISTINCT FROM 'string'
      OR agrohoy_sync_private.receipt_key_valid(p_org, p_campaign, p_payload ->> 'photo_key') IS DISTINCT FROM true
    ) THEN
      RAISE EXCEPTION 'Invalid receipt key' USING ERRCODE = '22023';
    END IF;
  END IF;

  -- A later revision cannot acquire this lock until the earlier commit ends.
  -- Unlike a database sequence, no uncommitted lower revision can appear late.
  PERFORM 1 FROM agrohoy_sync_private.scopes AS s
  WHERE s.org_id = p_org AND s.campaign_id = p_campaign
  FOR UPDATE;

  v_request := pg_catalog.jsonb_build_object(
    'table', p_table, 'id', p_record_id, 'base', p_base_revision,
    'deleted', p_deleted, 'payload', p_payload
  );
  INSERT INTO agrohoy_sync_private.mutations (mutation_id, org_id, campaign_id, user_id, request)
  VALUES (p_mutation_id, p_org, p_campaign, v_actor, v_request)
  ON CONFLICT (mutation_id) DO NOTHING;
  IF NOT FOUND THEN
    SELECT * INTO STRICT v_previous FROM agrohoy_sync_private.mutations AS m
    WHERE m.mutation_id = p_mutation_id;
    IF (v_previous.org_id, v_previous.campaign_id, v_previous.user_id, v_previous.request)
      IS DISTINCT FROM (p_org, p_campaign, v_actor, v_request) THEN
      RAISE EXCEPTION 'Mutation ID already used' USING ERRCODE = '22023';
    END IF;
    RETURN v_previous.response;
  END IF;

  SELECT * INTO v_row FROM agrohoy_sync_private.records AS r
  WHERE r.org_id = p_org AND r.campaign_id = p_campaign AND r.table_name = p_table AND r.record_id = p_record_id;

  IF v_row.revision IS NOT DISTINCT FROM p_base_revision
     AND ((v_row.revision IS NULL AND NOT p_deleted)
       OR (v_row.revision IS NOT NULL AND NOT v_row.deleted AND p_table <> 'movimientos_kardex')) THEN
    UPDATE agrohoy_sync_private.scopes AS s SET revision = s.revision + 1
    WHERE s.org_id = p_org AND s.campaign_id = p_campaign RETURNING s.revision INTO v_revision;

    INSERT INTO agrohoy_sync_private.records (org_id, campaign_id, table_name, record_id, revision, deleted, payload)
    VALUES (p_org, p_campaign, p_table, p_record_id, v_revision, p_deleted, p_payload)
    ON CONFLICT (org_id, campaign_id, table_name, record_id) DO UPDATE
      SET revision = EXCLUDED.revision, deleted = EXCLUDED.deleted, payload = EXCLUDED.payload
    RETURNING * INTO v_row;

    v_response := pg_catalog.jsonb_build_object('status', 'applied', 'change', agrohoy_sync_private.wire_change(v_row));
  ELSE
    v_response := pg_catalog.jsonb_build_object('status', 'conflict', 'change',
      CASE WHEN v_row.revision IS NOT NULL THEN agrohoy_sync_private.wire_change(v_row) END);
  END IF;

  UPDATE agrohoy_sync_private.mutations AS m SET response = v_response WHERE m.mutation_id = p_mutation_id;
  RETURN v_response;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.agrohoy_sync_pull(uuid, uuid, bigint, integer) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.agrohoy_sync_push(uuid, uuid, uuid, text, uuid, bigint, boolean, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agrohoy_sync_pull(uuid, uuid, bigint, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.agrohoy_sync_push(uuid, uuid, uuid, text, uuid, bigint, boolean, jsonb) TO authenticated;

-- A Storage policy helper checks only the caller's authorization for a key.
-- It is intentionally outside the exposed public schema.
CREATE FUNCTION agrohoy_sync_private.can_access_receipt(p_name text)
RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  v_org uuid;
  v_campaign uuid;
  v_actor uuid := auth.uid();
BEGIN
  IF v_actor IS NULL OR p_name IS NULL OR pg_catalog.length(p_name) <> 138 OR
    p_name COLLATE pg_catalog."C" !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/[0-9a-f]{64}$' THEN
    RETURN false;
  END IF;
  v_org := pg_catalog.split_part(p_name, '/', 1)::uuid;
  v_campaign := pg_catalog.split_part(p_name, '/', 2)::uuid;
  RETURN EXISTS (
    SELECT 1 FROM agrohoy_sync_private.members AS m
    WHERE m.org_id = v_org AND m.campaign_id = v_campaign AND m.user_id = v_actor
      AND m.access_role IN ('admin', 'operador')
  );
END;
$function$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA agrohoy_sync_private FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION agrohoy_sync_private.can_access_receipt(text) TO authenticated;

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('agrohoy-sync-receipts', 'agrohoy-sync-receipts', false, 6291456, ARRAY['image/jpeg', 'image/png']);

-- Restrictive companions fence the bucket even when other bucket policies are broad.
CREATE POLICY agrohoy_receipt_access_read ON storage.objects FOR SELECT TO authenticated
USING (bucket_id = 'agrohoy-sync-receipts' AND agrohoy_sync_private.can_access_receipt(name));
CREATE POLICY agrohoy_receipt_bound_read ON storage.objects AS RESTRICTIVE FOR SELECT TO authenticated
USING (bucket_id <> 'agrohoy-sync-receipts' OR agrohoy_sync_private.can_access_receipt(name));
CREATE POLICY agrohoy_receipt_access_insert ON storage.objects FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'agrohoy-sync-receipts' AND agrohoy_sync_private.can_access_receipt(name));
CREATE POLICY agrohoy_receipt_bound_insert ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (bucket_id <> 'agrohoy-sync-receipts' OR agrohoy_sync_private.can_access_receipt(name));
CREATE POLICY agrohoy_receipt_no_update ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
USING (bucket_id <> 'agrohoy-sync-receipts') WITH CHECK (bucket_id <> 'agrohoy-sync-receipts');
CREATE POLICY agrohoy_receipt_no_delete ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
USING (bucket_id <> 'agrohoy-sync-receipts');
CREATE POLICY agrohoy_receipt_no_anon ON storage.objects AS RESTRICTIVE FOR ALL TO anon
USING (bucket_id <> 'agrohoy-sync-receipts') WITH CHECK (bucket_id <> 'agrohoy-sync-receipts');

COMMIT;
