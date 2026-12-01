-- B-23 manual AI provider (docs/design/TFAI_B23_Manual_Provider_Spec.md M-01…M-08).
-- Executed by tfai_migrator; functions owned by tfai_svc. The patched functions are copies of their latest
-- definitions (S03R provider policy; B-19 run start and result; B-17 provider switch) with the B-23 rules.

ALTER TABLE public.tfai_provider_policy DROP CONSTRAINT tfai_provider_policy_allowed_providers_check;
ALTER TABLE public.tfai_provider_policy ADD CONSTRAINT tfai_provider_policy_allowed_providers_check
  CHECK (allowed_providers <@ ARRAY['MOCK_A', 'MOCK_B', 'MANUAL', 'OPENAI', 'CLAUDE']::text[]);
ALTER TABLE public.tfai_task_run DROP CONSTRAINT tfai_task_run_provider_check;
ALTER TABLE public.tfai_task_run ADD CONSTRAINT tfai_task_run_provider_check
  CHECK (provider IN ('MOCK_A', 'MOCK_B', 'MANUAL'));  -- paid providers still never reach a run
ALTER TABLE public.tfai_task_run ADD COLUMN response_source_id uuid UNIQUE;
ALTER TABLE public.tfai_task_run ADD CONSTRAINT tfai_task_run_response_source_fk
  FOREIGN KEY (company_id, response_source_id) REFERENCES public.tfai_source_record (company_id, id);
ALTER TABLE public.tfai_task_run ADD CONSTRAINT tfai_task_run_response_source_manual
  CHECK (response_source_id IS NULL OR provider = 'MANUAL');
GRANT UPDATE (response_source_id) ON public.tfai_task_run TO tfai_app;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_tool_provider_policy_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_no int;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  IF (p->>'paid_enabled')::boolean IS TRUE THEN RAISE EXCEPTION 'E-PAID-DISABLED' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p->'allowed_providers') IS DISTINCT FROM 'array' OR jsonb_typeof(p->'allowed_categories') IS DISTINCT FROM 'array'
     OR NOT public.tfai_text_set(p->'allowed_providers') <@ ARRAY['MOCK_A', 'MOCK_B', 'MANUAL', 'OPENAI', 'CLAUDE']
     OR NOT public.tfai_text_set(p->'allowed_categories')
            <@ ARRAY['TRANSACTIONS', 'DESCRIPTIONS', 'COUNTERPARTY_NAMES', 'SOURCE_TEXT', 'AMOUNTS']
     OR coalesce(p->>'max_calls_per_task', '') !~ '^[0-9]{1,3}$'
     OR (p->>'max_calls_per_task')::int NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'E-INPUT-POLICY' USING ERRCODE = 'TFA01';
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_provider_policy;
  INSERT INTO public.tfai_provider_policy (company_id, version_no, allowed_providers, allowed_categories, max_calls_per_task,
                                           actor_id)
  VALUES (public.tfai_ctx_company_id(), v_no, public.tfai_text_set(p->'allowed_providers'),
          public.tfai_text_set(p->'allowed_categories'), (p->>'max_calls_per_task')::int, public.tfai_ctx_user_id());
  PERFORM public.tfai_audit('PROVIDER_POLICY_SET', 'policy:' || v_no,
    jsonb_build_object('providers', p->'allowed_providers', 'categories', p->'allowed_categories'));
  RETURN public.tfai_tool_provider_policy_get(p);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_task_run_start(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_task;
  v public.tfai_skill_version;
  pol public.tfai_provider_policy;
  v_prov text := coalesce(p->>'provider', '');
  v_run uuid := gen_random_uuid();
  v_items jsonb := '{}'::jsonb;
  v_inputs jsonb := '[]'::jsonb;
  v_req jsonb;
  v_ref text;
  v_cats text[];
  v_epoch uuid;
  v_mode text;
  l record;
  cp public.tfai_task_checkpoint;
  v_unverified jsonb := '[]'::jsonb;
  v_reval jsonb := '[]'::jsonb;
  v_why text;
  i int := 0;
  v_now timestamptz;
  v_lease interval;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  SELECT * INTO t FROM public.tfai_task WHERE id = public.tfai_uuid(p->>'task_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF public.tfai_task_recover(t.id) THEN
    SELECT * INTO t FROM public.tfai_task WHERE id = t.id;
  END IF;
  -- FC-08.09: after a switch the pinned provider is the provider of every new run
  SELECT * INTO cp FROM public.tfai_task_checkpoint WHERE task_id = t.id AND version_no = t.checkpoint_version;
  IF cp.version_no IS NOT NULL THEN
    IF v_prov = '' THEN v_prov := cp.pinned->>'provider'; END IF;
    IF v_prov <> cp.pinned->>'provider' THEN RAISE EXCEPTION 'E-POL-PROVIDER' USING ERRCODE = 'TFA01'; END IF;
    SELECT coalesce(jsonb_agg(x->'line_id'), '[]') INTO v_unverified FROM jsonb_array_elements(cp.items) x
     WHERE NOT (x->>'verified')::boolean;
  END IF;
  IF v_prov IN ('OPENAI', 'CLAUDE') THEN RAISE EXCEPTION 'E-PAID-DISABLED' USING ERRCODE = 'TFA01'; END IF;  -- D-05
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = t.skill_version_id;
  IF v.status <> 'ACTIVE' THEN RAISE EXCEPTION 'E-SKILL-INACTIVE' USING ERRCODE = 'TFA01'; END IF;
  pol := public.tfai_policy_current(t.company_id);
  IF pol.version_no IS NULL OR NOT v_prov = ANY (pol.allowed_providers)
     OR (v_prov <> 'MANUAL' AND NOT v_prov = ANY (public.tfai_text_set(v.spec->'providers'))) THEN  -- B-23 M-01
    RAISE EXCEPTION 'E-POL-PROVIDER' USING ERRCODE = 'TFA01';
  END IF;
  v_cats := public.tfai_text_set(v.spec->'data_categories');
  IF NOT v_cats <@ pol.allowed_categories THEN RAISE EXCEPTION 'E-POL-CATEGORY' USING ERRCODE = 'TFA01'; END IF;
  SELECT mode, instance_epoch INTO v_mode, v_epoch FROM public.tfai_instance WHERE id = 1;
  IF v_mode = 'MAINTENANCE' OR public.tfai_company_quarantined(t.company_id) THEN  -- B-19: per company
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';
  END IF;
  IF t.status = 'RUNNING' THEN RAISE EXCEPTION 'E-RUN-ACTIVE' USING ERRCODE = 'TFA01'; END IF;
  IF t.status NOT IN ('READY', 'PAUSED_FOR_HANDOFF') THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF t.budget_calls_used + 1 > t.budget_calls_max THEN RAISE EXCEPTION 'E-BUDGET' USING ERRCODE = 'TFA01'; END IF;
  -- FC-08.07 payload: current company only, permitted categories only, opaque refs, masked text
  FOR l IN SELECT x.* FROM unnest(t.input_line_ids) WITH ORDINALITY u(lid, n)
             JOIN public.tfai_txn_line x ON x.id = u.lid ORDER BY u.n LOOP
    -- an item the checkpoint marked unverified is revalidated before it is used, and recorded
    IF v_unverified ? l.id::text THEN
      v_why := public.tfai_item_check(l.id);
      v_reval := v_reval || jsonb_build_object('line_id', l.id, 'result',
                   CASE WHEN v_why IS NULL THEN 'REVALIDATED' ELSE 'EXCLUDED' END, 'reason', v_why);
      CONTINUE WHEN v_why IS NOT NULL;
    END IF;
    i := i + 1;
    v_ref := 'L' || i;
    v_items := v_items || jsonb_build_object(v_ref, l.id);
    v_inputs := v_inputs || jsonb_strip_nulls(jsonb_build_object('item_ref', v_ref,
      'posted_on', CASE WHEN 'TRANSACTIONS' = ANY (v_cats) THEN to_jsonb(l.posted_on) END,
      'effect', CASE WHEN 'TRANSACTIONS' = ANY (v_cats) THEN to_jsonb(l.effect) END,
      'amount_minor', CASE WHEN 'AMOUNTS' = ANY (v_cats) THEN to_jsonb(l.amount_minor) END,
      'currency', CASE WHEN 'AMOUNTS' = ANY (v_cats) THEN to_jsonb(l.currency) END,
      'description', CASE WHEN 'DESCRIPTIONS' = ANY (v_cats) THEN to_jsonb(public.tfai_mask_digits(l.description)) END));
  END LOOP;
  IF i = 0 THEN RAISE EXCEPTION 'E-INPUT-ITEMS' USING ERRCODE = 'TFA01'; END IF;
  v_req := jsonb_build_object('run_id', v_run,
    'company_ref', left(encode(sha256(convert_to(v_run::text || gen_random_uuid()::text, 'UTF8')), 'hex'), 32),
    'skill_spec_sha256', v.spec_sha256, 'output_schema', v.spec->>'output_schema',
    'inputs', jsonb_build_object('lines', v_inputs));
  IF length(v_req::text) > (v.spec#>>'{budget,max_input_chars}')::int THEN
    RAISE EXCEPTION 'E-BUDGET-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  v_now := public.tfai_clock();
  v_lease := CASE WHEN v_prov = 'MANUAL' THEN interval '30 minutes' ELSE interval '5 minutes' END;  -- B-23 M-03
  INSERT INTO public.tfai_task_run (company_id, id, task_id, provider, epoch, instance_epoch, skill_version_id, skill_spec_sha256,
                                    policy_version_no, initiated_by, initiated_connection, status, started_at, lease_expires_at, company_ref,
                                    payload_sha256, item_map, checkpoint_version, revalidation)
  VALUES (t.company_id, v_run, t.id, v_prov, t.epoch, v_epoch, v.id, v.spec_sha256, pol.version_no, public.tfai_ctx_user_id(),
          public.tfai_ctx_connection_id(),  -- REV-013 port (S03R-07)
          'RUNNING', v_now, v_now + v_lease, v_req->>'company_ref',
          encode(sha256(convert_to(v_req::text, 'UTF8')), 'hex'), v_items, cp.version_no, v_reval);
  UPDATE public.tfai_task SET status = 'RUNNING', current_run_id = v_run, budget_calls_used = budget_calls_used + 1
   WHERE id = t.id;
  PERFORM public.tfai_audit('RUN_STARTED', 'task:' || t.id,
                            jsonb_build_object('run_id', v_run, 'provider', v_prov, 'items', i, 'policy_version_no', pol.version_no));
  RETURN jsonb_build_object('run_id', v_run, 'task_id', t.id, 'epoch', t.epoch,
    'lease_expires_at', v_now + v_lease, 'request', v_req,
    'checkpoint_version', cp.version_no, 'revalidation', v_reval);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_task_switch_provider(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_task;
  v public.tfai_skill_version;
  pol public.tfai_provider_policy;
  r public.tfai_task_run;
  v_prov text := coalesce(p->>'provider', '');
  v_epoch uuid;
  v_from text;
  v_items jsonb;
BEGIN
  PERFORM public.tfai_require('ACTIVATE_SKILL');
  SELECT * INTO t FROM public.tfai_task WHERE id = public.tfai_uuid(p->>'task_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF v_prov IN ('OPENAI', 'CLAUDE') THEN RAISE EXCEPTION 'E-PAID-DISABLED' USING ERRCODE = 'TFA01'; END IF;  -- D-05
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = t.skill_version_id;
  pol := public.tfai_policy_current(t.company_id);
  IF pol.version_no IS NULL OR NOT v_prov = ANY (pol.allowed_providers)
     OR (v_prov <> 'MANUAL' AND NOT v_prov = ANY (public.tfai_text_set(v.spec->'providers'))) THEN  -- B-23 M-08
    RAISE EXCEPTION 'E-POL-PROVIDER' USING ERRCODE = 'TFA01';  -- nothing changed
  END IF;
  PERFORM public.tfai_task_recover(t.id);
  SELECT * INTO t FROM public.tfai_task WHERE id = t.id;
  IF t.status NOT IN ('READY', 'RUNNING', 'PAUSED_FOR_HANDOFF') THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- the task is finished
  END IF;
  SELECT x.provider INTO v_from FROM public.tfai_task_run x WHERE x.task_id = t.id ORDER BY x.started_at DESC, x.id LIMIT 1;
  IF t.status = 'RUNNING' THEN  -- first terminalize the running run, then move the epoch
    SELECT * INTO r FROM public.tfai_task_run WHERE id = t.current_run_id;
    PERFORM public.tfai_run_end(r.id, 'REJECTED_STALE', 'SWITCHED', 'SWITCHED');
  END IF;
  SELECT instance_epoch INTO v_epoch FROM public.tfai_instance WHERE id = 1;
  SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', u.lid, 'verified', public.tfai_item_check(u.lid) IS NULL,
                                               'reason', public.tfai_item_check(u.lid)) ORDER BY u.n), '[]')
    INTO v_items FROM unnest(t.input_line_ids) WITH ORDINALITY u(lid, n);
  INSERT INTO public.tfai_task_checkpoint (company_id, task_id, version_no, epoch, pinned, items, created_by)
  VALUES (t.company_id, t.id, t.checkpoint_version + 1, t.epoch + 1,
          jsonb_build_object('provider', v_prov, 'from_provider', v_from, 'skill_version_id', v.id,
                             'skill_spec_sha256', v.spec_sha256, 'policy_version_no', pol.version_no,
                             'instance_epoch', v_epoch, 'budget_calls_used', t.budget_calls_used,
                             'budget_calls_max', t.budget_calls_max),
          v_items, public.tfai_ctx_user_id());
  UPDATE public.tfai_task SET status = 'PAUSED_FOR_HANDOFF', epoch = epoch + 1, checkpoint_version = checkpoint_version + 1,
         current_run_id = NULL
   WHERE id = t.id;
  PERFORM public.tfai_audit('TASK_PROVIDER_SWITCHED', 'task:' || t.id,
    jsonb_build_object('from', v_from, 'to', v_prov, 'epoch', t.epoch + 1, 'terminalized_run_id', r.id,
                       'unverified', (SELECT count(*) FROM jsonb_array_elements(v_items) x WHERE NOT (x->>'verified')::boolean)));
  RETURN public.tfai_task_json(t.id);
END
$fn$;

CREATE FUNCTION public.tfai_run_result_core(p jsonb, p_source uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
  t public.tfai_task;
  v public.tfai_skill_version;
  pol public.tfai_provider_policy;
  v_epoch uuid;
  v_mode text;
  v_reason text;
  d jsonb;
  ids jsonb := '[]'::jsonb;
  v_cp jsonb;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07
  SELECT * INTO r FROM public.tfai_task_run WHERE id = public.tfai_uuid(p->>'run_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO t FROM public.tfai_task WHERE id = r.task_id FOR UPDATE;
  SELECT * INTO r FROM public.tfai_task_run WHERE id = r.id;
  v_cp := jsonb_build_object('checkpoint_version', r.checkpoint_version, 'revalidation', r.revalidation);
  -- §4.9: any write carrying an old epoch (or a run of an old epoch) is E-EPOCH-STALE
  IF coalesce(p->>'epoch', '') !~ '^[0-9]{1,9}$' OR (p->>'epoch')::int <> t.epoch OR r.epoch <> t.epoch THEN
    RAISE EXCEPTION 'E-EPOCH-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF r.status <> 'RUNNING' OR t.current_run_id IS DISTINCT FROM r.id THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF (r.provider = 'MANUAL') <> (p_source IS NOT NULL) THEN  -- B-23 M-04: each result path takes its own runs
    RAISE EXCEPTION 'E-RUN-MANUAL' USING ERRCODE = 'TFA01';
  END IF;
  IF p_source IS NOT NULL THEN  -- M-07 lineage; the unique key makes one response serve one run (M-05 f)
    BEGIN
      UPDATE public.tfai_task_run SET response_source_id = p_source WHERE id = r.id;
    EXCEPTION WHEN unique_violation THEN
      RAISE EXCEPTION 'E-RUN-MANUAL-SOURCE' USING ERRCODE = 'TFA01';
    END;
    PERFORM public.tfai_audit('RUN_MANUAL_RESPONSE', 'task:' || t.id, jsonb_build_object('run_id', r.id, 'source_id', p_source));
  END IF;
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- strict: at the boundary the run is ABANDONED
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED') || v_cp;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                  WHERE m.company_id = r.company_id AND m.user_id = r.initiated_by AND m.status = 'ACTIVE' AND u.is_active) THEN
    v_reason := 'INITIATOR';
  ELSIF public.tfai_ctx_user_id() <> r.initiated_by
        OR public.tfai_ctx_connection_id() IS DISTINCT FROM r.initiated_connection THEN  -- REV-013 port
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';  -- only the initiating user relays a live run (S03R-07)
  END IF;
  SELECT mode, instance_epoch INTO v_mode, v_epoch FROM public.tfai_instance WHERE id = 1;
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = r.skill_version_id;
  pol := public.tfai_policy_current(r.company_id);
  v_reason := coalesce(v_reason,
    CASE WHEN v_epoch <> r.instance_epoch THEN 'INSTANCE_EPOCH'
         WHEN v_mode = 'MAINTENANCE' OR public.tfai_company_quarantined(r.company_id) THEN 'QUARANTINE'
         WHEN v.status <> 'ACTIVE' OR v.spec_sha256 <> r.skill_spec_sha256 THEN 'SKILL_VERSION'
         WHEN pol.version_no IS NULL OR NOT r.provider = ANY (pol.allowed_providers)
              OR NOT public.tfai_text_set(v.spec->'data_categories') <@ pol.allowed_categories THEN 'POLICY' END);
  IF v_reason IS NOT NULL THEN
    PERFORM public.tfai_run_end(r.id, 'REJECTED_STALE', NULL, v_reason);
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'REJECTED_STALE', 'reason', v_reason) || v_cp;
  END IF;
  IF p ? 'error' THEN  -- provider error: no partial result
    PERFORM public.tfai_run_end(r.id, 'FAILED',
      CASE WHEN p->>'error' = 'E-PROVIDER-UNAVAILABLE' THEN 'PROVIDER_UNAVAILABLE' ELSE 'PROVIDER_ERROR' END, 'PROVIDER');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'PROVIDER') || v_cp;
  END IF;
  IF NOT public.tfai_skill_output_valid(p->'output', r.item_map, cardinality(t.input_line_ids)) THEN
    PERFORM public.tfai_run_end(r.id, 'FAILED', 'SKILL_OUTPUT_INVALID', 'SCHEMA');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'SKILL_OUTPUT_INVALID') || v_cp;
  END IF;
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- S03R-07: rechecked at the write boundary
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED');
  END IF;
  FOR d IN SELECT * FROM jsonb_array_elements(p->'output'->'drafts') LOOP
    ids := ids || to_jsonb(public.tfai_skill_write_draft(r, d));
  END LOOP;
  UPDATE public.tfai_task_run SET response_sha256 = encode(sha256(convert_to((p->'output')::text, 'UTF8')), 'hex')
   WHERE id = r.id;
  PERFORM public.tfai_run_end(r.id, 'SUCCEEDED', NULL, NULL);
  RETURN jsonb_build_object('run_id', r.id, 'accepted', true, 'run_status', 'SUCCEEDED', 'proposals', ids) || v_cp;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_task_run_result(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  RETURN public.tfai_run_result_core(p, NULL);
END
$fn$;

-- B-23 M-04…M-07: the result of a MANUAL run is a JSON response the initiating user uploaded as a source
-- after the run started, with verbatim text, not used by another run; then the same 08.08 path.
CREATE FUNCTION public.tfai_tool_task_run_result_manual(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
  s record;
  v_out jsonb;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  PERFORM pg_advisory_xact_lock_shared(public.tfai_skill_lock_key(public.tfai_ctx_company_id()));  -- S03R-07 order
  SELECT * INTO r FROM public.tfai_task_run WHERE id = public.tfai_uuid(p->>'run_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.provider <> 'MANUAL' THEN RAISE EXCEPTION 'E-RUN-MANUAL' USING ERRCODE = 'TFA01'; END IF;
  SELECT x.*, tx.body INTO s FROM public.tfai_source_record x
    LEFT JOIN public.tfai_source_text tx ON tx.company_id = x.company_id AND tx.sha256 = x.extracted_text_sha256
   WHERE x.id = public.tfai_uuid(p->>'source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF s.uploaded_by_id <> r.initiated_by OR s.uploaded_at < r.started_at OR s.processing_state <> 'EXTRACTED'
     OR s.extracted_text_sha256 IS DISTINCT FROM s.blob_sha256 OR s.body IS NULL
     OR encode(sha256(convert_to(s.body, 'UTF8')), 'hex') <> s.blob_sha256
     OR EXISTS (SELECT 1 FROM public.tfai_task_run o WHERE o.response_source_id = s.id) THEN
    RAISE EXCEPTION 'E-RUN-MANUAL-SOURCE' USING ERRCODE = 'TFA01';  -- M-05: nothing changes
  END IF;
  BEGIN
    v_out := s.body::jsonb;
  EXCEPTION WHEN OTHERS THEN
    v_out := NULL;  -- M-06: not JSON, the run fails as invalid output
  END;
  IF jsonb_typeof(v_out) IS DISTINCT FROM 'object' THEN v_out := NULL; END IF;
  RETURN public.tfai_run_result_core(jsonb_build_object('run_id', r.id, 'epoch', p->'epoch', 'output', v_out), s.id);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_run_result_core(jsonb, uuid), public.tfai_tool_task_run_result_manual(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_run_result_core(jsonb, uuid), public.tfai_tool_task_run_result_manual(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, description) VALUES
  ('task_run_result_manual', 'tfai_tool_task_run_result_manual', 'DENY_TASK_RUN_RESULT', 'run', 'run_id', false,
   'RUN_ACTIVE_SKILL', false, false,
   'Write the result of a MANUAL run from the JSON response the initiating member uploaded as a source (same guards as task_run_result)');
