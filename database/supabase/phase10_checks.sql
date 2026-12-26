-- Run after phase10_sync.sql in a disposable Supabase database. No fixture commits.
BEGIN;

INSERT INTO agrohoy_sync_private.scopes (org_id, campaign_id) VALUES
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');

INSERT INTO agrohoy_sync_private.members (org_id, campaign_id, user_id, access_role) VALUES
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '33333333-3333-4333-8333-333333333333', 'operador'),
  ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '44444444-4444-4444-8444-444444444444', 'productor_lectura'),
  ('22222222-2222-4222-8222-222222222222', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', '55555555-5555-4555-8555-555555555555', 'admin');

DO $checks$
BEGIN
  IF pg_catalog.has_function_privilege('anon', 'public.agrohoy_sync_pull(uuid,uuid,bigint,integer)', 'EXECUTE')
     OR pg_catalog.has_function_privilege('anon', 'public.agrohoy_sync_push(uuid,uuid,uuid,text,uuid,bigint,boolean,jsonb)', 'EXECUTE')
     OR pg_catalog.has_schema_privilege('authenticated', 'agrohoy_sync_private', 'USAGE') THEN
    RAISE EXCEPTION 'Anonymous RPC or raw authenticated table access is enabled';
  END IF;
END
$checks$;

SET LOCAL ROLE authenticated;

DO $checks$
DECLARE
  org constant uuid := '11111111-1111-4111-8111-111111111111';
  campaign constant uuid := 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  other_org constant uuid := '22222222-2222-4222-8222-222222222222';
  other_campaign constant uuid := 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  operator_id constant text := '33333333-3333-4333-8333-333333333333';
  reader_id constant text := '44444444-4444-4444-8444-444444444444';
  admin_id constant text := '55555555-5555-4555-8555-555555555555';
  row_id constant uuid := '66666666-6666-4666-8666-666666666666';
  ledger_id constant uuid := '77777777-7777-4777-8777-777777777777';
  receipt_id constant uuid := '88888888-8888-4888-8888-888888888888';
  m1 constant uuid := '99999999-9999-4999-8999-999999999991';
  m2 constant uuid := '99999999-9999-4999-8999-999999999992';
  m3 constant uuid := '99999999-9999-4999-8999-999999999993';
  m4 constant uuid := '99999999-9999-4999-8999-999999999994';
  m5 constant uuid := '99999999-9999-4999-8999-999999999995';
  m6 constant uuid := '99999999-9999-4999-8999-999999999996';
  m7 constant uuid := '99999999-9999-4999-8999-999999999997';
  m8 constant uuid := '99999999-9999-4999-8999-999999999998';
  m9 constant uuid := '99999999-9999-4999-8999-999999999999';
  m10 constant uuid := '99999999-9999-4999-8999-999999999910';
  m11 constant uuid := '99999999-9999-4999-8999-999999999911';
  m12 constant uuid := '99999999-9999-4999-8999-999999999912';
  m13 constant uuid := '99999999-9999-4999-8999-999999999913';
  cost_id constant uuid := '71111111-1111-4111-8111-111111111111';
  cash_id constant uuid := '72222222-2222-4222-8222-222222222222';
  note_id constant uuid := '73333333-3333-4333-8333-333333333333';
  stage_id constant uuid := '74444444-4444-4444-8444-444444444444';
  bucket constant text := 'agrohoy-sync-receipts';
  key_name constant text := org::text || '/' || campaign::text || '/' || repeat('a', 64);
  foreign_key_name constant text := other_org::text || '/' || other_campaign::text || '/' || repeat('a', 64);
  created jsonb;
  result jsonb;
  invalid_payload jsonb;
  feed_before_rejection jsonb;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{}', true);
  BEGIN
    PERFORM public.agrohoy_sync_pull(org, campaign);
    RAISE EXCEPTION 'Unauthenticated pull unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub', operator_id, true);
  BEGIN
    PERFORM public.agrohoy_sync_pull(other_org, other_campaign);
    RAISE EXCEPTION 'Cross-organization pull unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM public.agrohoy_sync_push(org, other_campaign, m1, 'lotes_stock', row_id, NULL, false, '{}');
    RAISE EXCEPTION 'Cross-campaign push unexpectedly succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  created := public.agrohoy_sync_push(org, campaign, m1, 'lotes_stock', row_id, NULL, false, '{"cantidad_disponible":2970000}');
  IF created IS DISTINCT FROM jsonb_build_object('status', 'applied', 'change', jsonb_build_object(
       'table','lotes_stock','id',row_id,'revision','1','deleted',false,'payload','{"cantidad_disponible":2970000}'::jsonb)) THEN
    RAISE EXCEPTION 'Unexpected first write: %', created;
  END IF;
  IF public.agrohoy_sync_push(org, campaign, m1, 'lotes_stock', row_id, NULL, false, '{"cantidad_disponible":2970000}') IS DISTINCT FROM created THEN
    RAISE EXCEPTION 'Identical retry changed result';
  END IF;
  BEGIN
    PERFORM public.agrohoy_sync_push(org, campaign, m1, 'lotes_stock', row_id, NULL, false, '{"cantidad_disponible":2930000}');
    RAISE EXCEPTION 'Different payload reused an accepted mutation ID';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;

  result := public.agrohoy_sync_push(org, campaign, m2, 'lotes_stock', row_id, NULL, false, '{}');
  IF result IS DISTINCT FROM jsonb_build_object('status','conflict','change',created->'change') THEN
    RAISE EXCEPTION 'CAS with null revision replaced existing data: %', result;
  END IF;
  result := public.agrohoy_sync_push(org, campaign, m3, 'lotes_stock', row_id, 1, false, '{"cantidad_disponible":2120000}');
  IF result #>> '{change,revision}' IS DISTINCT FROM '2' OR result #>> '{change,payload,cantidad_disponible}' IS DISTINCT FROM '2120000' THEN
    RAISE EXCEPTION 'CAS at current revision failed: %', result;
  END IF;
  IF public.agrohoy_sync_push(org, campaign, m2, 'lotes_stock', row_id, NULL, false, '{}') #>> '{change,revision}' IS DISTINCT FROM '1' THEN
    RAISE EXCEPTION 'Retry of conflict did not preserve original result';
  END IF;

  created := public.agrohoy_sync_push(org, campaign, m4, 'movimientos_kardex', ledger_id, NULL, false, '{"cantidad":-850000}');
  IF created #>> '{change,revision}' IS DISTINCT FROM '3' THEN RAISE EXCEPTION 'Ledger insertion failed'; END IF;
  IF public.agrohoy_sync_push(org, campaign, m5, 'movimientos_kardex', ledger_id, 3, false, '{"cantidad":-860000}') #>> '{status}' IS DISTINCT FROM 'conflict'
     OR public.agrohoy_sync_push(org, campaign, m6, 'movimientos_kardex', ledger_id, 3, true, NULL) #>> '{status}' IS DISTINCT FROM 'conflict' THEN
    RAISE EXCEPTION 'Ledger update or deletion accepted';
  END IF;
  IF public.agrohoy_sync_push(org, campaign, m4, 'movimientos_kardex', ledger_id, NULL, false, '{"cantidad":-850000}') IS DISTINCT FROM created THEN
    RAISE EXCEPTION 'Ledger replay was not idempotent';
  END IF;

  feed_before_rejection := public.agrohoy_sync_pull(org, campaign, 0, 100);
  FOREACH invalid_payload IN ARRAY ARRAY[
    '{"foto_url":"/private/receipt.png"}'::jsonb, '{"local_path":"/private/receipt.png"}',
    '{"foto_boleta_url":"/private/receipt.png"}', '{"sync_status":"PENDING"}',
    '{"id":"11111111-1111-4111-8111-111111111111"}', '{"updated_at":5}',
    '{"nested":{"value":5}}', '{"cantidad":1.5}', '{"cantidad":9007199254740992}',
    jsonb_build_object('photo_key', foreign_key_name),
    jsonb_build_object('campana_id', other_campaign)
  ] LOOP
    BEGIN
      PERFORM public.agrohoy_sync_push(org, campaign, m7, 'notas_compra', receipt_id, NULL, false, invalid_payload);
      RAISE EXCEPTION 'Unsupported payload was accepted: %', invalid_payload;
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
  END LOOP;
  BEGIN
    PERFORM public.agrohoy_sync_push(org, campaign, m7, 'scan_jobs', receipt_id, NULL, false, '{}');
    RAISE EXCEPTION 'Local-only table accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.agrohoy_sync_push(org, campaign, m7, 'scan_pages', receipt_id, NULL, false, '{}');
    RAISE EXCEPTION 'Local-only scan_pages table accepted';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  BEGIN
    PERFORM public.agrohoy_sync_push(org, campaign, m12, 'apuntes_campo', note_id, NULL, false, '{"foto_url":"/private/note.jpg"}');
    RAISE EXCEPTION 'Local device path accepted on apuntes_campo';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
  IF public.agrohoy_sync_pull(org, campaign, 0, 100) IS DISTINCT FROM feed_before_rejection THEN
    RAISE EXCEPTION 'A rejected mutation changed visible rows or their revisions';
  END IF;
  result := public.agrohoy_sync_push(org, campaign, m7, 'notas_compra', receipt_id, NULL, false, jsonb_build_object('photo_key', key_name));
  IF result #>> '{change,payload,photo_key}' IS DISTINCT FROM key_name THEN RAISE EXCEPTION 'Valid photo key rejected'; END IF;
  result := public.agrohoy_sync_push(org, campaign, m10, 'costos_operativos', cost_id, NULL, false, '{"campana_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","total_bs":50000}');
  IF result #>> '{status}' IS DISTINCT FROM 'applied' THEN RAISE EXCEPTION 'costos_operativos push rejected: %', result; END IF;
  result := public.agrohoy_sync_push(org, campaign, m11, 'caja_movimientos', cash_id, NULL, false, '{"campana_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","monto_bruto_bs":120000}');
  IF result #>> '{status}' IS DISTINCT FROM 'applied' THEN RAISE EXCEPTION 'caja_movimientos push rejected: %', result; END IF;
  result := public.agrohoy_sync_push(org, campaign, m12, 'apuntes_campo', note_id, NULL, false, jsonb_build_object('campana_id', campaign, 'photo_key', key_name));
  IF result #>> '{change,payload,photo_key}' IS DISTINCT FROM key_name THEN RAISE EXCEPTION 'apuntes_campo valid photo key rejected: %', result; END IF;
  result := public.agrohoy_sync_push(org, campaign, m13, 'campana_etapas', stage_id, NULL, false, jsonb_build_object('campana_id', campaign, 'orden', 2, 'nombre', 'Herbicida', 'es_siembra', 0));
  IF result #>> '{status}' IS DISTINCT FROM 'applied' THEN RAISE EXCEPTION 'campana_etapas push rejected: %', result; END IF;
  result := public.agrohoy_sync_push(org, campaign, m8, 'lotes_stock', row_id, 2, true, NULL);
  IF result IS DISTINCT FROM jsonb_build_object('status','applied','change',jsonb_build_object(
       'table','lotes_stock','id',row_id,'revision','9','deleted',true,'payload',NULL)) THEN
    RAISE EXCEPTION 'Tombstone not recorded correctly: %', result;
  END IF;
  IF public.agrohoy_sync_push(org, campaign, m9, 'lotes_stock', row_id, 9, false, '{}') #>> '{status}' IS DISTINCT FROM 'conflict' THEN
    RAISE EXCEPTION 'Tombstone resurrected';
  END IF;
  result := public.agrohoy_sync_pull(org, campaign, 0, 2);
  IF result #>> '{changes,0,id}' IS DISTINCT FROM ledger_id::text
     OR result #>> '{changes,1,id}' IS DISTINCT FROM receipt_id::text
     OR result->'cursor' IS DISTINCT FROM '"4"'::jsonb
     OR result->'has_more' IS DISTINCT FROM 'true'::jsonb THEN
    RAISE EXCEPTION 'First page incorrect: %', result;
  END IF;
  result := public.agrohoy_sync_pull(org, campaign, 8, 2);
  IF result #> '{changes,0,deleted}' IS DISTINCT FROM 'true'::jsonb
     OR result->'cursor' IS DISTINCT FROM '"9"'::jsonb
     OR result->'has_more' IS DISTINCT FROM 'false'::jsonb THEN
    RAISE EXCEPTION 'Second page incorrect: %', result;
  END IF;
  IF public.agrohoy_sync_pull(org, campaign, 9, 2) IS DISTINCT FROM '{"changes":[],"cursor":"9","has_more":false}'::jsonb THEN
    RAISE EXCEPTION 'An empty page changed a nonzero cursor';
  END IF;

  INSERT INTO storage.objects (bucket_id, name) VALUES (bucket, key_name);
  IF (SELECT count(*) FROM storage.objects WHERE bucket_id = bucket AND name = key_name) <> 1 THEN
    RAISE EXCEPTION 'Authorized photo read failed';
  END IF;
  BEGIN
    INSERT INTO storage.objects (bucket_id, name) VALUES (bucket, foreign_key_name);
    RAISE EXCEPTION 'Cross-scope photo upload succeeded';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  UPDATE storage.objects SET name = key_name || '/changed' WHERE bucket_id = bucket AND name = key_name;
  IF FOUND THEN RAISE EXCEPTION 'Operator could overwrite a receipt'; END IF;
  DELETE FROM storage.objects WHERE bucket_id = bucket AND name = key_name;
  IF FOUND THEN RAISE EXCEPTION 'Operator could delete a receipt'; END IF;

  PERFORM set_config('request.jwt.claim.sub', reader_id, true);
  result := public.agrohoy_sync_pull(org, campaign, 0, 2);
  IF result IS DISTINCT FROM '{"changes":[],"cursor":"0","has_more":false}'::jsonb THEN
    RAISE EXCEPTION 'Unassigned reader saw records: %', result;
  END IF;
  IF EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = bucket AND name = key_name) THEN
    RAISE EXCEPTION 'Reader accessed private object without attachment ACL';
  END IF;
  BEGIN
    PERFORM public.agrohoy_sync_push(org, campaign, m9, 'lotes_stock', row_id, 8, false, '{}');
    RAISE EXCEPTION 'Read-only producer could write';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub', admin_id, true);
  IF public.agrohoy_sync_pull(other_org, other_campaign) IS DISTINCT FROM '{"changes":[],"cursor":"0","has_more":false}'::jsonb THEN
    RAISE EXCEPTION 'Separate scope inherited revisions or rows';
  END IF;
  BEGIN
    PERFORM public.agrohoy_sync_push(other_org, other_campaign, m1, 'lotes_stock', row_id, NULL, false, '{"cantidad_disponible":2970000}');
    RAISE EXCEPTION 'Mutation ID incorrectly replayed across actors and scopes';
  EXCEPTION WHEN invalid_parameter_value THEN NULL;
  END;
END
$checks$;

RESET ROLE;
DO $checks$
BEGIN
  BEGIN
    UPDATE agrohoy_sync_private.records SET payload = '{"cantidad":5}'::jsonb
    WHERE table_name = 'movimientos_kardex' AND record_id = '77777777-7777-4777-8777-777777777777';
    RAISE EXCEPTION 'Direct update bypassed ledger immutability';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
  BEGIN
    DELETE FROM agrohoy_sync_private.records
    WHERE table_name = 'movimientos_kardex' AND record_id = '77777777-7777-4777-8777-777777777777';
    RAISE EXCEPTION 'Direct delete bypassed ledger immutability';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END
$checks$;

SET LOCAL ROLE anon;
DO $checks$
BEGIN
  IF EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = 'agrohoy-sync-receipts') THEN
    RAISE EXCEPTION 'Anonymous role accessed the private receipt bucket';
  END IF;
END
$checks$;

RESET ROLE;
INSERT INTO agrohoy_sync_private.visible_records (org_id, campaign_id, user_id, table_name, record_id)
VALUES ('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        '44444444-4444-4444-8444-444444444444', 'movimientos_kardex', '77777777-7777-4777-8777-777777777777');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-8444-444444444444', true);
DO $checks$
DECLARE
  result jsonb := public.agrohoy_sync_pull('11111111-1111-4111-8111-111111111111', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
BEGIN
  IF jsonb_array_length(result->'changes') <> 1 OR result #>> '{changes,0,table}' IS DISTINCT FROM 'movimientos_kardex' THEN
    RAISE EXCEPTION 'Read-only explicit row grant did not isolate other rows: %', result;
  END IF;
END
$checks$;

RESET ROLE;
ROLLBACK;
