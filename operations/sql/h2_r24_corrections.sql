-- REV-024 corrections (TFAI-MVP-REV-CHATGPT-024): H2I-B07 (the channel key the Worker proves its OAuth grant with),
-- H2I-B02 (source, destination and root creation under the export and registry locks; completion and custody transfer
-- serialized with the registry), H2I-B03 (the exact client configuration recorded with the operation). The channel
-- entry steps are in api/sql/r24_api_dispatch.sql. Executed by tfai_migrator; functions are owned by tfai_svc.

-- every instance transition serializes against the runtime write fence (this one included)
SELECT pg_advisory_xact_lock(public.tfai_backup_lock_key());

-- schema head 4: the Worker's bound MCP call carries the grant proof (tfai_api_call_bound with five arguments)
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 4;
UPDATE public.tfai_instance SET schema_head = 4;

-- H2I-B07: the key shared by the Worker (secret TFAI_CHANNEL_KEY) and the database; only tfai_svc reads it. The
-- Operator sets it (tfai_channel_key); the runtime login can neither read nor change it.
CREATE TABLE public.tfai_channel_key (
  id integer PRIMARY KEY CHECK (id = 1),
  key bytea NOT NULL CHECK (length(key) = 32),
  set_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  fingerprint text NOT NULL CHECK (fingerprint ~ '^[0-9a-f]{12}$')
);
-- every proof is used once
CREATE TABLE public.tfai_channel_nonce (
  nonce text PRIMARY KEY CHECK (nonce ~ '^[0-9a-f]{32,64}$'),
  seen_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX tfai_channel_nonce_seen_at ON public.tfai_channel_nonce (seen_at);
REVOKE ALL ON public.tfai_channel_key, public.tfai_channel_nonce FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON public.tfai_channel_key TO tfai_svc;
GRANT SELECT, INSERT, DELETE ON public.tfai_channel_nonce TO tfai_svc;

-- H2I-B03: the hash of each OAuth client file the command constructs its clients from
ALTER TABLE public.tfai_op_operation ADD COLUMN client_files jsonb NOT NULL DEFAULT '{}'::jsonb;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- HMAC-SHA256 (RFC 2104) with the core sha256(); no extension
CREATE FUNCTION public.tfai_hmac_sha256(p_key bytea, p_msg bytea) RETURNS bytea
LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k bytea := CASE WHEN length(p_key) > 64 THEN sha256(p_key) ELSE p_key END;
  ipad bytea;
  opad bytea;
  i integer;
BEGIN
  k := k || decode(repeat('00', 64 - length(k)), 'hex');
  ipad := k;
  opad := k;
  FOR i IN 0..63 LOOP
    ipad := set_byte(ipad, i, get_byte(k, i) # 54);
    opad := set_byte(opad, i, get_byte(k, i) # 92);
  END LOOP;
  RETURN sha256(opad || sha256(ipad || p_msg));
END
$fn$;

CREATE FUNCTION public.tfai_op_channel_key_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_hex text := lower(coalesce(p->>'key_hex', ''));
  v_fp text;
  v_rotated boolean;
BEGIN
  IF v_hex !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'E-CHANNEL-KEY-INPUT' USING ERRCODE = 'TFA01'; END IF;
  v_fp := left(encode(sha256(convert_to('tfai-channel-key:' || v_hex, 'UTF8')), 'hex'), 12);
  v_rotated := EXISTS (SELECT 1 FROM public.tfai_channel_key);
  IF v_rotated AND coalesce(p->>'rotate', '') <> 'true' THEN
    RAISE EXCEPTION 'E-CHANNEL-KEY-SET: a key is set; pass --rotate to replace it' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_channel_key (id, key, fingerprint) VALUES (1, decode(v_hex, 'hex'), v_fp)
  ON CONFLICT (id) DO UPDATE SET key = EXCLUDED.key, set_at = clock_timestamp(), fingerprint = EXCLUDED.fingerprint;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'CHANNEL_KEY_SET', 'instance:1',
          jsonb_build_object('fingerprint', v_fp, 'rotated', v_rotated));
  RETURN jsonb_build_object('fingerprint', v_fp, 'rotated', v_rotated);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_hmac_sha256(bytea, bytea), public.tfai_op_channel_key_set(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_op_channel_key_set(jsonb) TO tfai_migrator;

-- ---------------------------------------------------------------- H2I-B03 exact client configuration
CREATE OR REPLACE FUNCTION public.tfai_op_operation_open(p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_paths text[];
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_scoped boolean := p ? 'company_id' OR p ? 'batch_id' OR p ? 'export_id';
  k text;
  d public.tfai_compliance_event;
  v_latest bigint;
  v_acct text := lower(btrim(coalesce(p->>'google_account', '')));
  v_projects jsonb := coalesce(p->'client_projects', '{}'::jsonb);
  v_files jsonb := coalesce(p->'client_files', '{}'::jsonb);
  v_id uuid;
BEGIN
  IF jsonb_typeof(p->'paths') IS DISTINCT FROM 'array' OR jsonb_array_length(p->'paths') = 0
     OR jsonb_typeof(v_projects) <> 'object' OR jsonb_typeof(v_files) <> 'object'
     OR EXISTS (SELECT 1 FROM jsonb_each(v_projects) x WHERE x.key NOT IN ('reader', 'writer')
                                                          OR jsonb_typeof(x.value) <> 'string')
     OR EXISTS (SELECT 1 FROM jsonb_each_text(v_files) x WHERE x.key NOT IN ('reader', 'writer')
                                                            OR x.value !~ '^[0-9a-f]{64}$') THEN
    RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT array_agg(DISTINCT x ORDER BY x) INTO v_paths FROM jsonb_array_elements_text(p->'paths') x;
  IF v_cid IS NULL AND p ? 'batch_id' THEN
    SELECT company_id INTO v_cid FROM public.tfai_source_batch WHERE id = public.tfai_uuid(p->>'batch_id');
  END IF;
  IF v_cid IS NULL AND p ? 'export_id' THEN
    SELECT company_id INTO v_cid FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  END IF;
  FOREACH k IN ARRAY v_paths LOOP  -- refuses an unusable path first (before any not-found)
    PERFORM public.tfai_op_compliance_check(jsonb_build_object('path', k, 'company_id', v_cid,
                                                               'setup', coalesce(p->>'setup', '')));
  END LOOP;
  IF v_scoped AND (v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid)) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  SELECT max(id) INTO v_latest FROM public.tfai_compliance_event;
  SELECT * INTO d FROM public.tfai_compliance_event WHERE kind = 'DECIDE' ORDER BY id DESC LIMIT 1;
  IF d.id IS NOT NULL THEN
    IF v_acct IS DISTINCT FROM d.google_account THEN
      RAISE EXCEPTION 'E-COMPLIANCE-CONFIG: TFAI_DRIVE_ACCOUNT is not the Google account of the compliance decision'
        USING ERRCODE = 'TFA01';
    END IF;
    FOR k IN SELECT x.key FROM jsonb_each_text(v_projects) x WHERE NOT d.cloud_project_ids ? x.value ORDER BY 1 LOOP
      RAISE EXCEPTION 'E-COMPLIANCE-CONFIG: the % OAuth client''s project is not in the compliance decision', k
        USING ERRCODE = 'TFA01';
    END LOOP;
  END IF;
  DELETE FROM public.tfai_op_operation_txn WHERE bound_at < clock_timestamp() - interval '1 day';
  INSERT INTO public.tfai_op_operation (company_id, paths, compliance_event_id, decision_id, google_account,
                                        client_projects, client_files)
  VALUES (CASE WHEN v_scoped THEN v_cid END, v_paths, v_latest, d.id, v_acct, v_projects, v_files)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('operation_id', v_id, 'company_id', CASE WHEN v_scoped THEN v_cid END,
                            'paths', to_jsonb(v_paths), 'compliance_event_id', v_latest, 'decision_id', d.id,
                            'google_account', d.google_account,
                            'cloud_project_ids', coalesce(d.cloud_project_ids, '[]'::jsonb));
END
$fn$;

-- ---------------------------------------------------------------- H2I-B02 locks before external writes
-- the registry lock (shared) for a runtime transaction (custody transfer): a root registration waits for it, and it
-- sees every registration committed before it
CREATE FUNCTION public.tfai_registry_read_lock() RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT pg_advisory_xact_lock_shared(public.tfai_root_lock_key())
$fn$;

-- before the destination folder is created: the export lock and the registry lock (shared, held to the end of the
-- transaction that creates and binds it), then the company's current EXPORTS root, which the folder is created under
CREATE FUNCTION public.tfai_op_export_destination_prepare(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  r public.tfai_drive_root;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  IF EXISTS (SELECT 1 FROM public.tfai_export_destination WHERE export_id = x.id) THEN
    RAISE EXCEPTION 'E-EXPORT-DESTINATION-BOUND' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO r FROM public.tfai_drive_root WHERE company_id = x.company_id AND role = 'EXPORTS' AND valid_to IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-ROOT-MISSING' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('folder_id', r.folder_id, 'root_version', r.root_version);
END
$fn$;

-- the first step of an upload transaction: the export lock and the registry lock (shared, to its end)
CREATE FUNCTION public.tfai_op_export_lock(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  RETURN jsonb_build_object('export_id', x.id);
END
$fn$;

-- before the EXPORTS root folder is created: the registry lock (exclusive, held to the end of the transaction that
-- creates and registers it) and no current EXPORTS root of the company
CREATE FUNCTION public.tfai_op_export_root_prepare(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
BEGIN
  IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(public.tfai_root_lock_key());
  IF EXISTS (SELECT 1 FROM public.tfai_drive_root WHERE company_id = v_cid AND role = 'EXPORTS' AND valid_to IS NULL) THEN
    RAISE EXCEPTION 'E-EXPORT-ROOT-EXISTS' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('company_id', v_cid);
END
$fn$;

-- before a source item is uploaded, inside the upload transaction: the export lock, the registry lock (shared) and
-- the company's identity lock (a recovery or verification commit waits), then the full verifier contract on the copy
-- just read (M1 = M2 with live chains, not trashed, one parent, size and checksums), the active binding's file, under
-- the company's current PROCESSED root, with exactly the frozen bytes
CREATE OR REPLACE FUNCTION public.tfai_op_export_source_check(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  i public.tfai_export_item;
  b public.tfai_custody_binding;
  f jsonb := p->'observed';
  v_reason text;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || x.company_id, 0));
  SELECT * INTO i FROM public.tfai_export_item WHERE export_id = x.id AND item = coalesce(p->>'item', '');
  IF NOT FOUND OR i.state <> 'EXPORTABLE' OR i.source_id IS NULL THEN
    RAISE EXCEPTION 'E-EXPORT-ITEM' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT public.tfai_verify_file_ok(f) THEN RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO b FROM public.tfai_custody_binding WHERE company_id = x.company_id AND source_id = i.source_id
   ORDER BY binding_no DESC LIMIT 1;
  v_reason := public.tfai_verify_file_reason(f);
  IF v_reason = '' AND f->>'file_id' IS DISTINCT FROM b.copy_file_id THEN v_reason := 'E-EXPORT-SOURCE-FILE'; END IF;
  IF v_reason = '' AND public.tfai_chain_root_version(x.company_id, 'PROCESSED', f->'m1'->'chain') IS DISTINCT FROM (
       SELECT d.root_version FROM public.tfai_drive_root d WHERE d.company_id = x.company_id AND d.role = 'PROCESSED'
          AND d.valid_to IS NULL) THEN
    v_reason := 'E-EXPORT-SOURCE-CHAIN';
  END IF;
  IF v_reason = '' AND (f->>'sha256' <> i.expected_sha256 OR (f->>'bytes_read')::bigint <> i.expected_size) THEN
    v_reason := 'E-EXPORT-SOURCE-CHANGED';
  END IF;
  IF v_reason <> '' THEN RAISE EXCEPTION '%', v_reason USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('item', i.item, 'ok', true);
END
$fn$;

-- §8.3 completion under the export lock and the registry lock (shared, to its commit): a registration waits for it
CREATE OR REPLACE FUNCTION public.tfai_op_export_finalize(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  v_exec uuid := public.tfai_uuid(p->>'execution_id');
  v_uid integer;
  v_items jsonb;
  v_result text;
  v_manifest jsonb;
  v_id uuid;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));  -- one step per export at a time
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  IF v_exec IS NULL THEN RAISE EXCEPTION 'E-EXPORT-INPUT' USING ERRCODE = 'TFA01'; END IF;
  v_uid := public.tfai_export_actor(x.company_id, p->>'owner_email');
  SELECT jsonb_agg(jsonb_build_object(
           'item', q.item, 'source_id', q.source_id, 'referenced', q.referenced, 'expected_sha256', q.expected_sha256,
           'expected_size', q.expected_size, 'result', q.result, 'state', q.integrity_state, 'custody', q.custody_state,
           'readback_id', q.rb, 'generation', rb.generation, 'dest_file_id', rb.dest_file_id)
         ORDER BY q.item = 'PACKAGE' DESC, q.item)
    INTO v_items
    FROM (SELECT i.*, public.tfai_export_readback_current(i.export_id, i.item, v_exec) rb,
                 CASE WHEN i.state = 'NOT_EXPORTABLE' THEN 'NOT_EXPORTABLE'
                      WHEN public.tfai_export_readback_current(i.export_id, i.item, v_exec) IS NOT NULL THEN 'READ_BACK'
                      ELSE 'MISSING' END result
            FROM public.tfai_export_item i WHERE i.export_id = x.id) q
    LEFT JOIN public.tfai_export_readback rb ON rb.id = q.rb;
  v_result := CASE
    WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_items) i WHERE i->>'result' = 'MISSING') THEN 'INCOMPLETE'
    WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_items) i WHERE (i->>'referenced')::boolean
                                                                  AND i->>'result' <> 'READ_BACK')
      THEN 'INVENTORY_REPORT_COMPLETE'
    ELSE 'EVIDENCE_PACKAGE_COMPLETE' END;
  v_manifest := jsonb_build_object(
    'export_id', x.id, 'company_id', x.company_id, 'opened_at', x.opened_at, 'label', x.label,
    'package_sha256', x.package_sha256, 'execution_id', v_exec, 'result', v_result,
    'destination', (SELECT jsonb_build_object('folder_id', d.folder_id, 'exports_root_version', d.exports_root_version)
                      FROM public.tfai_export_destination d WHERE d.export_id = x.id),
    'items', v_items);
  INSERT INTO public.tfai_export_completion (company_id, export_id, execution_id, result, manifest, manifest_sha256,
                                             finalized_by_id)
  VALUES (x.company_id, x.id, v_exec, v_result, v_manifest, public.tfai_sha256_text(v_manifest::text), v_uid)
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (x.company_id, v_uid, 'OPERATOR', 'EXPORT_FINALIZED', 'export:' || x.id,
          jsonb_build_object('result', v_result, 'completion_id', v_id,
                             'manifest_sha256', public.tfai_sha256_text(v_manifest::text)));
  RETURN jsonb_build_object('completion_id', v_id, 'result', v_result, 'manifest_sha256',
                            public.tfai_sha256_text(v_manifest::text), 'manifest', v_manifest);
END
$fn$;

-- FC-10.08 with §8.3: custody transfer needs a current evidence package, decided under the registry lock (shared, to
-- its commit), taken before its insert
CREATE OR REPLACE FUNCTION public.tfai_tool_custody_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_status text := coalesce(p->>'status', '');
  v_ev uuid := public.tfai_uuid(p->>'evidence_source_id');
  v_export uuid := public.tfai_uuid(p->>'export_id');
  v_gap text := left(btrim(coalesce(p->>'gap', '')), 1000);
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('RAISE_EXCEPTION');
  IF v_status NOT IN ('COMPLETE', 'INCOMPLETE') THEN RAISE EXCEPTION 'E-INPUT-STATUS' USING ERRCODE = 'TFA01'; END IF;
  IF v_status = 'COMPLETE' THEN
    PERFORM public.tfai_require('MANAGE_SETTINGS');  -- the Owner attests completeness, authority checked now
    PERFORM 1 FROM public.tfai_source_record WHERE id = v_ev;
    IF v_ev IS NULL OR NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
    PERFORM public.tfai_registry_read_lock();  -- REV-024 H2I-B02: a registration waits for this transfer
    IF v_export IS NULL OR NOT public.tfai_export_package_current(public.tfai_ctx_company_id(), v_export) THEN
      RAISE EXCEPTION 'E-EXPORT-INCOMPLETE' USING ERRCODE = 'TFA01';  -- a report or a disposition never satisfies it
    END IF;
  ELSIF v_gap = '' THEN
    RAISE EXCEPTION 'E-INPUT-GAP' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_custody_event (company_id, status, evidence_source_id, export_id, gap_text, actor_id)
  VALUES (public.tfai_ctx_company_id(), v_status, CASE WHEN v_status = 'COMPLETE' THEN v_ev END,
          CASE WHEN v_status = 'COMPLETE' THEN v_export END, public.tfai_mask_digits(v_gap), public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('CUSTODY_' || v_status, 'company:' || public.tfai_ctx_company_id(),
                            jsonb_build_object('custody_event_id', v_id, 'export_id', v_export));
  RETURN jsonb_build_object('custody_event_id', v_id, 'status', v_status, 'export_id', v_export);
END
$fn$;

-- the same rule in the database for any insert path
CREATE OR REPLACE FUNCTION public.tfai_gate_custody_export() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_registry_read_lock();
  IF NEW.export_id IS NULL OR NOT public.tfai_export_package_current(NEW.company_id, NEW.export_id) THEN
    RAISE EXCEPTION 'E-EXPORT-INCOMPLETE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_registry_read_lock(), public.tfai_op_export_destination_prepare(jsonb),
  public.tfai_op_export_root_prepare(jsonb), public.tfai_op_export_lock(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_registry_read_lock() TO tfai_app, tfai_migrator;
GRANT EXECUTE ON FUNCTION public.tfai_op_export_destination_prepare(jsonb), public.tfai_op_export_root_prepare(jsonb),
  public.tfai_op_export_lock(jsonb) TO tfai_migrator;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
