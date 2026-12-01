-- REV-023 corrections (TFAI-MVP-REV-CHATGPT-023): H2I-B08 (fence before binding), H2I-B03 (an Operator operation
-- bound to the compliance record it started under, in every commit), H2I-B02 (the bound EXPORTS generation through
-- readback, completion and transfer; the registry held across an upload), H2I-B05 (a drill execution bound to its
-- deployment before the exercise). The call channel (H2I-B06, H2I-B07, H2J-B01) is in api/sql/r23_api_dispatch.sql.
-- Executed by tfai_migrator; functions are owned by tfai_svc. The lock order is docs/design/TFAI_Lock_Order.json.

-- every instance transition serializes against the runtime write fence (this one included)
SELECT pg_advisory_xact_lock(public.tfai_backup_lock_key());

-- H2I-B03: an Operator operation names the paths and company it is for and the compliance record it started under
-- (the fence token). Every commit transaction of the operation binds to it; the custody triggers require that.
CREATE TABLE public.tfai_op_operation (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  company_id uuid REFERENCES public.tfai_company (id),
  paths text[] NOT NULL CHECK (cardinality(paths) >= 1),
  compliance_event_id bigint REFERENCES public.tfai_compliance_event (id),  -- latest record at start; NULL: none yet
  decision_id bigint REFERENCES public.tfai_compliance_event (id),          -- latest decision at start
  google_account text NOT NULL DEFAULT '',
  client_projects jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE public.tfai_op_operation_txn (
  txid bigint PRIMARY KEY,
  operation_id uuid NOT NULL REFERENCES public.tfai_op_operation (id),
  bound_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX tfai_op_operation_txn_bound_at ON public.tfai_op_operation_txn (bound_at);
-- H2I-B05: the drill execution is its fenced company, bound to the recorded deployment when it is created
CREATE TABLE public.tfai_drill_execution (
  company_id uuid PRIMARY KEY REFERENCES public.tfai_company (id),
  deployment_id bigint NOT NULL REFERENCES public.tfai_deployment (id),
  started_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.tfai_drill_receipt ADD CONSTRAINT tfai_drill_receipt_one_per_execution UNIQUE (company_id);

REVOKE ALL ON public.tfai_op_operation, public.tfai_op_operation_txn, public.tfai_drill_execution FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_op_operation, public.tfai_drill_execution TO tfai_svc;
GRANT SELECT, INSERT, DELETE ON public.tfai_op_operation_txn TO tfai_svc;
CREATE TRIGGER tfai_op_operation_immutable BEFORE UPDATE OR DELETE ON public.tfai_op_operation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_drill_execution_immutable BEFORE UPDATE OR DELETE ON public.tfai_drill_execution
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- H2I-B08 fence first, then the binding
-- Every bound runtime writer takes the shared write fence for its whole transaction first, then reads the mode and
-- validates the binding on a snapshot taken after that lock: a request with an old binding that waited through a
-- deployment transition (exclusive fence) sees the new epoch, schema head and data class and writes nothing.
CREATE FUNCTION public.tfai_bound_write_open(p_binding jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF (SELECT mode FROM public.tfai_instance WHERE id = 1) = 'MAINTENANCE' THEN RETURN 'E-MAINTENANCE'; END IF;
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN 'E-BINDING-MISMATCH'; END IF;
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_dcr_reserve(p_binding jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_day date := (public.tfai_clock() AT TIME ZONE 'UTC')::date;
  v_used integer;
  v_code text := public.tfai_bound_write_open(p_binding);
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  INSERT INTO public.tfai_dcr_day AS d (day, used) VALUES (v_day, 1)
  ON CONFLICT (day) DO UPDATE SET used = d.used + 1 WHERE d.used < 20
  RETURNING d.used INTO v_used;
  IF v_used IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-DCR-LIMIT');
  END IF;
  RETURN jsonb_build_object('ok', true, 'used', v_used, 'day', v_day);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_api_signin_bound(p_binding jsonb, p_provider text, p_subject_sha256 text,
                                                        p_email text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_code text := public.tfai_bound_write_open(p_binding);
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  RETURN public.tfai_api_signin(p_provider, p_subject_sha256, p_email);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_web_login_begin(p_binding jsonb, p_state_sha256 text, p_browser_sha256 text,
                                                       p_nonce text, p_verifier text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_code text := public.tfai_bound_write_open(p_binding);
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  IF coalesce(p_state_sha256, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_browser_sha256, '') !~ '^[0-9a-f]{64}$'
     OR length(coalesce(p_nonce, '')) < 16 OR length(coalesce(p_verifier, '')) < 43 THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT');
  END IF;
  DELETE FROM public.tfai_web_login WHERE created_at < clock_timestamp() - interval '10 minutes';
  INSERT INTO public.tfai_web_login (state_sha256, browser_sha256, nonce, code_verifier)
  VALUES (p_state_sha256, p_browser_sha256, p_nonce, p_verifier);
  RETURN jsonb_build_object('ok', true);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_web_login_take(p_binding jsonb, p_state_sha256 text, p_browser_sha256 text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_web_login;
  v_code text := public.tfai_bound_write_open(p_binding);
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  DELETE FROM public.tfai_web_login WHERE state_sha256 = coalesce(p_state_sha256, '') RETURNING * INTO l;
  IF l.state_sha256 IS NULL OR l.created_at < clock_timestamp() - interval '10 minutes'
     OR l.browser_sha256 IS DISTINCT FROM p_browser_sha256 THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-STATE');
  END IF;
  RETURN jsonb_build_object('ok', true, 'nonce', l.nonce, 'verifier', l.code_verifier);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_web_session_open(p_binding jsonb, p_subject_sha256 text, p_token_sha256 text,
                                                        p_csrf_sha256 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb;
  v_code text := public.tfai_bound_write_open(p_binding);
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  s := public.tfai_api_signin('GOOGLE', p_subject_sha256, '');
  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;
  IF coalesce(p_token_sha256, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_csrf_sha256, '') !~ '^[0-9a-f]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT');
  END IF;
  INSERT INTO public.tfai_web_session (token_sha256, user_id, connection_id, csrf_sha256, deploy_epoch, expires_at)
  VALUES (p_token_sha256, (s->>'user_id')::int, (s->>'connection_id')::uuid, p_csrf_sha256,
          (SELECT deploy_epoch FROM public.tfai_instance WHERE id = 1), clock_timestamp() + interval '8 hours');
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, (s->>'user_id')::int, 'USER', 'WEB_SESSION_OPENED', 'connection:' || (s->>'connection_id'),
          jsonb_build_object('channel', 'APP'));
  RETURN jsonb_build_object('ok', true, 'user_id', s->>'user_id');
END
$fn$;

-- the deployment epoch and the data class change only under the exclusive fence (as the mode does)
CREATE OR REPLACE FUNCTION public.tfai_op_epoch_bump(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  i public.tfai_instance;
  v_floor integer := CASE WHEN coalesce(p->>'floor', '') ~ '^[0-9]{1,9}$' THEN (p->>'floor')::int ELSE 0 END;
  v_new integer;
BEGIN
  PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1 FOR UPDATE;
  IF i.mode <> 'MAINTENANCE' THEN RAISE EXCEPTION 'E-MODE-%', i.mode USING ERRCODE = 'TFA01'; END IF;
  v_new := greatest(i.deploy_epoch, v_floor) + 1;
  UPDATE public.tfai_instance SET deploy_epoch = v_new WHERE id = 1;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'DEPLOY_EPOCH_BUMPED', 'instance:1',
          jsonb_build_object('from', i.deploy_epoch, 'to', v_new, 'floor', v_floor));
  RETURN jsonb_build_object('deploy_epoch', v_new);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_bound_write_open(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_bound_write_open(jsonb) TO tfai_app;

-- ---------------------------------------------------------------- H2I-B03 operation binding
-- Start: every path the operation uses must be usable now (tfai_op_compliance_check rules, the shared compliance
-- lock), the company must be resolved when a scope is named, and the local configuration (the Google account and
-- the OAuth client project of each client the command constructs) must be the latest decision's.
CREATE FUNCTION public.tfai_op_operation_open(p jsonb) RETURNS jsonb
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
  v_id uuid;
BEGIN
  IF jsonb_typeof(p->'paths') IS DISTINCT FROM 'array' OR jsonb_array_length(p->'paths') = 0
     OR jsonb_typeof(v_projects) <> 'object'
     OR EXISTS (SELECT 1 FROM jsonb_each(v_projects) x WHERE x.key NOT IN ('reader', 'writer')
                                                          OR jsonb_typeof(x.value) <> 'string') THEN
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
                                        client_projects)
  VALUES (CASE WHEN v_scoped THEN v_cid END, v_paths, v_latest, d.id, v_acct, v_projects)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('operation_id', v_id, 'company_id', CASE WHEN v_scoped THEN v_cid END,
                            'paths', to_jsonb(v_paths), 'compliance_event_id', v_latest, 'decision_id', d.id,
                            'google_account', d.google_account,
                            'cloud_project_ids', coalesce(d.cloud_project_ids, '[]'::jsonb));
END
$fn$;

-- Each commit transaction of the operation: the compliance lock (shared) to its end, the compliance record still
-- the one the operation started under (a decision or reopen since then makes the operation stale), and its paths
-- still usable for its company; then the transaction is bound to the operation (one operation per transaction).
CREATE FUNCTION public.tfai_op_operation_bind(p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o public.tfai_op_operation;
  k text;
  v_bound uuid;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-compliance', 0));
  SELECT * INTO o FROM public.tfai_op_operation WHERE id = public.tfai_uuid(p->>'operation_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-COMPLIANCE-UNBOUND' USING ERRCODE = 'TFA01'; END IF;
  IF (SELECT max(id) FROM public.tfai_compliance_event) IS DISTINCT FROM o.compliance_event_id THEN
    RAISE EXCEPTION 'E-COMPLIANCE-STALE: the compliance record changed after this operation started'
      USING ERRCODE = 'TFA01';
  END IF;
  IF o.company_id IS NOT NULL THEN
    FOREACH k IN ARRAY o.paths LOOP
      PERFORM public.tfai_compliance_require(k, o.company_id);
    END LOOP;
  END IF;
  INSERT INTO public.tfai_op_operation_txn (txid, operation_id) VALUES (txid_current(), o.id)
  ON CONFLICT (txid) DO NOTHING;
  SELECT operation_id INTO v_bound FROM public.tfai_op_operation_txn WHERE txid = txid_current();
  IF v_bound IS DISTINCT FROM o.id THEN RAISE EXCEPTION 'E-COMPLIANCE-UNBOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('operation_id', o.id, 'compliance_event_id', o.compliance_event_id);
END
$fn$;

-- in the commit trigger: this transaction is bound to a current operation of this company that covers the path
CREATE FUNCTION public.tfai_op_operation_require(p_path text, p_company uuid) RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o public.tfai_op_operation;
BEGIN
  SELECT op.* INTO o FROM public.tfai_op_operation_txn t JOIN public.tfai_op_operation op ON op.id = t.operation_id
   WHERE t.txid = txid_current();
  IF NOT FOUND OR NOT p_path = ANY (o.paths) OR o.company_id IS DISTINCT FROM p_company THEN
    RAISE EXCEPTION 'E-COMPLIANCE-UNBOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF (SELECT max(id) FROM public.tfai_compliance_event) IS DISTINCT FROM o.compliance_event_id THEN
    RAISE EXCEPTION 'E-COMPLIANCE-STALE: the compliance record changed after this operation started'
      USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- the credential paths (reader, export writer) need the bound operation; the independent backup is an attestation
-- of the Owner's own copy and uses no credential of the product
CREATE OR REPLACE FUNCTION public.tfai_gate_compliance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(to_jsonb(NEW)->>'company_id');
BEGIN
  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_sweep_run', 'tfai_custody_binding',
                       'tfai_export_readback', 'tfai_export_destination', 'tfai_export_entry', 'tfai_drive_root') THEN
    PERFORM public.tfai_compliance_require('VERIFIER', v_cid);  -- the read-only client reads every chain
    PERFORM public.tfai_op_operation_require('VERIFIER', v_cid);
  END IF;
  IF TG_TABLE_NAME IN ('tfai_export_destination', 'tfai_export_entry', 'tfai_export_readback')
     OR (TG_TABLE_NAME = 'tfai_drive_root' AND to_jsonb(NEW)->>'role' = 'EXPORTS') THEN
    PERFORM public.tfai_compliance_require('EXPORT_WRITER', v_cid);
    PERFORM public.tfai_op_operation_require('EXPORT_WRITER', v_cid);
  END IF;
  IF TG_TABLE_NAME = 'tfai_backup_attestation' THEN
    PERFORM public.tfai_compliance_require('INDEPENDENT_BACKUP', v_cid);
  END IF;
  RETURN NEW;
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_op_operation_open(jsonb), public.tfai_op_operation_bind(jsonb),
  public.tfai_op_operation_require(text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_op_operation_open(jsonb), public.tfai_op_operation_bind(jsonb),
  public.tfai_op_operation_require(text, uuid) TO tfai_migrator;

-- ---------------------------------------------------------------- H2I-B02 bound EXPORTS generation
-- Current = the item's latest readback, ok, of its latest upload generation, of that entry's file, in the bound
-- destination, read under the EXPORTS root generation the destination was bound under, which is still the
-- company's current one, later than the upload; with p_execution, also from that verifier run.
CREATE OR REPLACE FUNCTION public.tfai_export_readback_current(p_export uuid, p_item text, p_execution uuid)
RETURNS bigint
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT rb.id
    FROM (SELECT * FROM public.tfai_export_readback r WHERE r.export_id = p_export AND r.item = p_item
           ORDER BY r.id DESC LIMIT 1) rb
    JOIN (SELECT * FROM public.tfai_export_entry e WHERE e.export_id = p_export AND e.item = p_item
           ORDER BY e.generation DESC LIMIT 1) en ON en.generation = rb.generation AND en.dest_file_id = rb.dest_file_id
    JOIN public.tfai_export_destination d ON d.export_id = p_export AND d.folder_id = rb.destination_folder_id
   WHERE rb.ok AND rb.read_at > en.uploaded_at
     AND rb.exports_root_version = d.exports_root_version
     AND (p_execution IS NULL OR rb.execution_id = p_execution)
     AND public.tfai_root_versions_current(rb.company_id, jsonb_build_object('EXPORTS', d.exports_root_version))
$fn$;

-- before every upload: under the export lock and the registry lock (shared, held to the end of the transaction
-- that also uploads and records the entry), the bound destination observed live is directly under the company's
-- current EXPORTS root of the generation it was bound under
CREATE OR REPLACE FUNCTION public.tfai_op_export_destination_check(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  d public.tfai_export_destination;
  r public.tfai_drive_root;
  o jsonb := coalesce(p->'observed', '{}'::jsonb);
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  SELECT * INTO d FROM public.tfai_export_destination WHERE export_id = x.id;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-EXPORT-DESTINATION' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO r FROM public.tfai_drive_root WHERE company_id = x.company_id AND role = 'EXPORTS' AND valid_to IS NULL;
  IF NOT FOUND OR r.root_version <> d.exports_root_version THEN
    RAISE EXCEPTION 'E-EXPORT-ROOT-CHANGED' USING ERRCODE = 'TFA01';  -- bound under another root generation
  END IF;
  IF coalesce(o->>'mime_type', '') <> 'application/vnd.google-apps.folder' OR coalesce(o->>'trashed', '') <> 'false'
     OR coalesce(o->>'parent_count', '') <> '1' OR coalesce(o->>'shared_drive', '') <> 'false'
     OR o->'chain'->>0 IS DISTINCT FROM r.folder_id
     OR public.tfai_chain_root_version(x.company_id, 'EXPORTS', o->'chain') IS DISTINCT FROM r.root_version THEN
    RAISE EXCEPTION 'E-EXPORT-DESTINATION-MOVED' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('export_id', x.id, 'folder_id', d.folder_id, 'exports_root_version', r.root_version);
END
$fn$;

-- §8.2 entry: one upload generation of one item into the bound destination, of the bound root generation
CREATE OR REPLACE FUNCTION public.tfai_op_export_entry(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  i public.tfai_export_item;
  d public.tfai_export_destination;
  v_file text := coalesce(p->>'dest_file_id', '');
  v_gen integer;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));  -- one step per export at a time
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  SELECT * INTO i FROM public.tfai_export_item WHERE export_id = x.id AND item = coalesce(p->>'item', '');
  IF NOT FOUND OR i.state <> 'EXPORTABLE' THEN RAISE EXCEPTION 'E-EXPORT-ITEM' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO d FROM public.tfai_export_destination WHERE export_id = x.id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-EXPORT-DESTINATION' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT public.tfai_root_versions_current(x.company_id, jsonb_build_object('EXPORTS', d.exports_root_version)) THEN
    RAISE EXCEPTION 'E-EXPORT-ROOT-CHANGED' USING ERRCODE = 'TFA01';
  END IF;
  IF v_file !~ '^[A-Za-z0-9_-]{1,200}$' OR jsonb_typeof(p->'upload') <> 'object' THEN
    RAISE EXCEPTION 'E-EXPORT-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT coalesce(max(generation), 0) + 1 INTO v_gen FROM public.tfai_export_entry WHERE export_id = x.id AND item = i.item;
  BEGIN
    INSERT INTO public.tfai_export_entry (company_id, export_id, item, generation, dest_file_id, upload)
    VALUES (x.company_id, x.id, i.item, v_gen, v_file, p->'upload');
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'E-EXPORT-ENTRY-DUPLICATE' USING ERRCODE = 'TFA01';  -- one file is one entry
  END;
  RETURN jsonb_build_object('export_id', x.id, 'item', i.item, 'generation', v_gen, 'dest_file_id', v_file);
END
$fn$;

-- §8.2 readback of exactly the entry's file; it counts only under the destination's bound root generation
CREATE OR REPLACE FUNCTION public.tfai_op_export_readback(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  i public.tfai_export_item;
  e public.tfai_export_entry;
  d public.tfai_export_destination;
  r public.tfai_drive_root;
  f jsonb := p->'observed';
  v_exec uuid := public.tfai_uuid(p->>'execution_id');
  v_reason text := '';
  v_id bigint;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));  -- one step per export at a time
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  SELECT * INTO i FROM public.tfai_export_item WHERE export_id = x.id AND item = coalesce(p->>'item', '');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-EXPORT-ITEM' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO e FROM public.tfai_export_entry WHERE export_id = x.id AND item = i.item ORDER BY generation DESC LIMIT 1;
  IF NOT FOUND OR e.generation IS DISTINCT FROM (p->>'generation')::int THEN
    RAISE EXCEPTION 'E-EXPORT-READBACK-STALE' USING ERRCODE = 'TFA01';  -- only the latest upload is read back
  END IF;
  IF v_exec IS NULL OR NOT public.tfai_verify_file_ok(f) THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO d FROM public.tfai_export_destination WHERE export_id = x.id;
  SELECT * INTO r FROM public.tfai_drive_root WHERE company_id = x.company_id AND role = 'EXPORTS' AND valid_to IS NULL;
  IF f->>'file_id' <> e.dest_file_id THEN
    v_reason := 'E-EXPORT-READBACK-FILE';
  END IF;
  -- REV-023 H2I-B02: a destination bound under another generation of the EXPORTS root (the same folder registered
  -- again included) is never read back as current
  IF v_reason = '' AND (r.id IS NULL OR r.root_version IS DISTINCT FROM d.exports_root_version) THEN
    v_reason := 'E-EXPORT-READBACK-GENERATION';
  END IF;
  IF v_reason = '' THEN v_reason := public.tfai_verify_file_reason(f); END IF;
  -- its only parent is the bound destination, whose only parent is the company's current EXPORTS root
  IF v_reason = '' AND (f->'m1'->'chain'->>0 IS DISTINCT FROM d.folder_id
                        OR f->'m1'->'chain'->>1 IS DISTINCT FROM r.folder_id
                        OR public.tfai_chain_root_version(x.company_id, 'EXPORTS', f->'m1'->'chain')
                           IS DISTINCT FROM d.exports_root_version) THEN
    v_reason := 'E-EXPORT-READBACK-CHAIN';
  END IF;
  IF v_reason = '' AND (f->>'sha256' <> i.expected_sha256 OR (f->>'bytes_read')::bigint <> i.expected_size) THEN
    v_reason := 'E-EXPORT-READBACK-BYTES';
  END IF;
  INSERT INTO public.tfai_export_readback (company_id, export_id, item, generation, dest_file_id, destination_folder_id,
                                           exports_root_version, execution_id, ok, reason, observed)
  VALUES (x.company_id, x.id, i.item, e.generation, e.dest_file_id, d.folder_id, r.root_version, v_exec,
          v_reason = '', v_reason, f)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('readback_id', v_id, 'item', i.item, 'generation', e.generation, 'ok', v_reason = '',
                            'reason', v_reason);
END
$fn$;

-- ---------------------------------------------------------------- H2I-B05 drill execution
-- The drill company is the drill execution: it is created on the recorded deployment of the running release (this
-- epoch and contract), before any drill evidence can exist; the receipt certifies only evidence of that company,
-- attested after it was created, on that same deployment, once.
CREATE OR REPLACE FUNCTION public.tfai_op_drill_company(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_cid uuid := gen_random_uuid();
  i public.tfai_instance;
  d public.tfai_deployment;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1;
  SELECT * INTO d FROM public.tfai_deployment ORDER BY id DESC LIMIT 1;
  IF d.id IS NULL OR d.deploy_epoch IS DISTINCT FROM i.deploy_epoch
     OR d.contract_digest IS DISTINCT FROM public.tfai_contract_digest() THEN
    RAISE EXCEPTION 'E-DRILL-DEPLOYMENT: record the deployment of the running release before the drill starts'
      USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_company (id, legal_name, workspace_state, created_by_id, purpose)
  VALUES (v_cid, 'Recovery drill ' || to_char(clock_timestamp() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24MISS"Z"'), 'ACTIVE',
          v_uid, 'RECOVERY_DRILL');
  INSERT INTO public.tfai_membership (company_id, user_id, role, status, identity_assurance)
  VALUES (v_cid, v_uid, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR');
  INSERT INTO public.tfai_drill_execution (company_id, deployment_id) VALUES (v_cid, d.id);
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, v_uid, 'OPERATOR', 'DRILL_COMPANY_CREATED', 'company:' || v_cid,
          jsonb_build_object('deployment_id', d.id, 'release_id', d.release_id));
  RETURN jsonb_build_object('company_id', v_cid, 'deployment_id', d.id, 'release_id', d.release_id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_drill_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_uid integer;
  a public.tfai_backup_attestation;
  i public.tfai_instance;
  d public.tfai_deployment;
  ex public.tfai_drill_execution;
  v_sources uuid[];
  v_rec jsonb;
  v_loss jsonb;
  v_hashes jsonb;
  v_id uuid;
  v_sid uuid;
  v_sha text;
  v_cov text;
  v_receipt uuid;
  o public.tfai_custody_observation;
BEGIN
  IF NOT public.tfai_company_is_drill(v_cid) THEN RAISE EXCEPTION 'E-DRILL-COMPANY' USING ERRCODE = 'TFA01'; END IF;
  SELECT u.id INTO v_uid FROM public.auth_user u JOIN public.tfai_membership m ON m.user_id = u.id
   WHERE m.company_id = v_cid AND m.role = 'OWNER' AND m.status = 'ACTIVE' AND u.is_active
     AND u.username = lower(btrim(coalesce(p->>'owner_email', '')));
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'procedure_version', '') = '' OR coalesce(p->>'release_id', '') = '' THEN
    RAISE EXCEPTION 'E-DRILL-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1;
  SELECT * INTO d FROM public.tfai_deployment ORDER BY id DESC LIMIT 1;
  SELECT * INTO ex FROM public.tfai_drill_execution WHERE company_id = v_cid;
  IF d.id IS NULL OR d.release_id IS DISTINCT FROM p->>'release_id' OR d.deploy_epoch IS DISTINCT FROM i.deploy_epoch
     OR d.contract_digest IS DISTINCT FROM public.tfai_contract_digest() THEN
    RAISE EXCEPTION 'E-DRILL-DEPLOYMENT: the drill runs on the recorded deployment of this release' USING ERRCODE = 'TFA01';
  END IF;
  -- REV-023 H2I-B05: the exercise started on exactly this deployment (an earlier exercise is never recertified)
  IF ex.company_id IS NULL OR ex.deployment_id IS DISTINCT FROM d.id OR ex.started_at <= d.recorded_at THEN
    RAISE EXCEPTION 'E-DRILL-DEPLOYMENT: this drill started on another deployment; run a new drill' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_drill_receipt WHERE company_id = v_cid) THEN
    RAISE EXCEPTION 'E-DRILL-RECORDED: this drill already has its receipt' USING ERRCODE = 'TFA01';
  END IF;
  SELECT array_agg(id ORDER BY id) INTO v_sources FROM public.tfai_source_record
   WHERE company_id = v_cid AND integrity_state = 'VERIFIED';
  IF v_sources IS NULL THEN RAISE EXCEPTION 'E-DRILL-INCOMPLETE: no verified source' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO a FROM public.tfai_backup_attestation WHERE company_id = v_cid ORDER BY attested_at DESC, id DESC LIMIT 1;
  IF NOT FOUND OR a.attested_at <= ex.started_at OR EXISTS (SELECT 1 FROM unnest(v_sources) s WHERE NOT EXISTS (
       SELECT 1 FROM public.tfai_backup_coverage c WHERE c.attestation_id = a.id AND c.source_id = s)) THEN
    RAISE EXCEPTION 'E-DRILL-INCOMPLETE: the backup does not hold every drill source' USING ERRCODE = 'TFA01';
  END IF;
  -- per source: the first loss observed after the attestation, then a recovery of the attested bytes after it
  v_rec := '[]'::jsonb;
  v_loss := '[]'::jsonb;
  FOR v_sid, v_sha, v_cov IN
    SELECT s.id, s.blob_sha256, c.sha256 FROM public.tfai_source_record s
      JOIN public.tfai_backup_coverage c ON c.attestation_id = a.id AND c.source_id = s.id
     WHERE s.id = ANY (v_sources) ORDER BY s.id LOOP
    SELECT obs.* INTO o FROM public.tfai_custody_observation obs
     WHERE obs.source_id = v_sid AND obs.result IN ('DELETED', 'UNAVAILABLE', 'CHANGED') AND obs.observed_at > a.attested_at
     ORDER BY obs.id LIMIT 1;
    IF o.id IS NULL THEN
      RAISE EXCEPTION 'E-DRILL-INCOMPLETE: no loss of a drill source was observed after the backup' USING ERRCODE = 'TFA01';
    END IF;
    SELECT b.receipt_id INTO v_receipt FROM public.tfai_custody_binding b
     WHERE b.source_id = v_sid AND b.kind = 'RECOVERED' AND b.binding_no > o.binding_no AND b.created_at > o.recorded_at
       AND b.copy_sha256 = v_sha
     ORDER BY b.binding_no LIMIT 1;
    IF v_receipt IS NULL OR v_cov IS DISTINCT FROM v_sha OR NOT public.tfai_source_p_recoverable(v_sid) THEN
      RAISE EXCEPTION 'E-DRILL-INCOMPLETE: a drill source was not recovered from the backup after its loss'
        USING ERRCODE = 'TFA01';
    END IF;
    v_rec := v_rec || to_jsonb(v_receipt);
    v_loss := v_loss || to_jsonb(o.id);
    o := NULL;
    v_receipt := NULL;
  END LOOP;
  SELECT jsonb_object_agg(s.id, s.blob_sha256) INTO v_hashes FROM public.tfai_source_record s WHERE s.id = ANY (v_sources);
  INSERT INTO public.tfai_drill_receipt (company_id, recorded_by_id, procedure_version, release_id, instance_uid,
                                         contract_digest, deploy_epoch, backup_attestation_id, manifest_sha256,
                                         recovery_binding_ids, expected_hashes, deployment_id, loss_observation_ids)
  VALUES (v_cid, v_uid, p->>'procedure_version', p->>'release_id', i.instance_uid, public.tfai_contract_digest(),
          i.deploy_epoch, a.id, a.manifest_sha256, v_rec, v_hashes, d.id, v_loss)
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, v_uid, 'OPERATOR', 'DRILL_RECORDED', 'drill:' || v_id, jsonb_build_object('sources', array_length(v_sources, 1)));
  RETURN jsonb_build_object('drill_receipt_id', v_id, 'sources', array_length(v_sources, 1), 'manifest_sha256',
                            a.manifest_sha256, 'recovery_binding_ids', v_rec, 'loss_observation_ids', v_loss,
                            'deployment_id', d.id, 'drill_started_at', ex.started_at);
END
$fn$;

-- admission: the drill's execution is on the admitted deployment (and the data class changes under the fence)
CREATE OR REPLACE FUNCTION public.tfai_op_admit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  i public.tfai_instance;
  d public.tfai_deployment;
  r public.tfai_drill_receipt;
  c public.tfai_compliance_event;
  v_att uuid;
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_bundle text := coalesce(p->>'bundle_sha256', '');
  v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1 FOR UPDATE;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF i.data_class <> 'SYNTHETIC' THEN RAISE EXCEPTION 'E-ADMIT-STATE: already admitted' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'authorization', '') <> 'ADMIT REAL DATA ' || i.instance_uid || ' ' || v_bundle
     OR v_bundle !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-ADMIT-AUTHORIZATION' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO d FROM public.tfai_deployment ORDER BY id DESC LIMIT 1;
  SELECT * INTO r FROM public.tfai_drill_receipt ORDER BY recorded_at DESC, id DESC LIMIT 1;
  SELECT * INTO c FROM public.tfai_compliance_event ORDER BY id DESC LIMIT 1;
  SELECT a.id INTO v_att FROM public.tfai_backup_attestation a
   WHERE a.id = r.backup_attestation_id AND a.company_id = r.company_id
     AND NOT EXISTS (SELECT 1 FROM public.tfai_backup_attestation n
                      WHERE n.company_id = a.company_id AND (n.attested_at, n.id) > (a.attested_at, a.id));
  IF d.id IS DISTINCT FROM (p->>'deployment_id')::bigint OR d.release_id IS DISTINCT FROM p->>'release_id'
     OR d.contract_digest IS DISTINCT FROM public.tfai_contract_digest() OR d.deploy_epoch IS DISTINCT FROM i.deploy_epoch
     OR i.deploy_epoch IS DISTINCT FROM (p->>'deploy_epoch')::int
     OR r.id IS DISTINCT FROM public.tfai_uuid(p->>'drill_receipt_id') OR r.release_id IS DISTINCT FROM d.release_id
     OR r.deploy_epoch IS DISTINCT FROM i.deploy_epoch OR r.contract_digest IS DISTINCT FROM d.contract_digest
     OR r.deployment_id IS DISTINCT FROM d.id OR r.instance_uid IS DISTINCT FROM i.instance_uid
     OR NOT EXISTS (SELECT 1 FROM public.tfai_drill_execution ex WHERE ex.company_id = r.company_id
                                                                   AND ex.deployment_id = d.id)
     OR v_att IS NULL
     OR c.id IS DISTINCT FROM (p->>'compliance_event_id')::bigint OR c.kind IS DISTINCT FROM 'DECIDE'
     OR v_att IS DISTINCT FROM public.tfai_uuid(p->>'backup_attestation_id') THEN
    RAISE EXCEPTION 'E-ADMIT-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_each_text(c.paths) x WHERE x.value NOT IN ('PERMITTED', 'NOT_USED'))
     OR coalesce(c.paths->>'VERIFIER', '') <> 'PERMITTED' THEN
    RAISE EXCEPTION 'E-ADMIT-COMPLIANCE' USING ERRCODE = 'TFA01';  -- UNRESOLVED is never PERMITTED
  END IF;
  INSERT INTO public.tfai_admission (instance_uid, bundle_sha256, review_list_sha256, release_id, deployment_id,
                                     backup_attestation_id, drill_receipt_id, compliance_event_id, deploy_epoch,
                                     contract_digest, admitted_by_id)
  VALUES (i.instance_uid, v_bundle, p->>'review_list_sha256', d.release_id, d.id, v_att, r.id, c.id, i.deploy_epoch,
          d.contract_digest, v_uid)
  RETURNING id INTO v_id;
  UPDATE public.tfai_instance SET data_class = 'REAL' WHERE id = 1;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'REAL_DATA_ADMITTED', 'admission:' || v_id,
          jsonb_build_object('bundle_sha256', v_bundle, 'release_id', d.release_id));
  RETURN jsonb_build_object('admission_id', v_id, 'data_class', 'REAL');
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
