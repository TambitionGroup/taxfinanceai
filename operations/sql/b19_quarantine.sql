-- B-19 restored-instance quarantine and Owner release (FSD 0.3 FC-10.03–10.05, §4.10, §4.11; D1, D4-R)
-- as Architecture H-1 tables and tool functions, plus the freeze guards and the blob inventory used by
-- the startup integrity check (FC-10.04). The restore command (Operator CLI) inserts the quarantine
-- rows; only the company's Owner releases, in one transaction, in the order of FC-10.05 steps 1–5.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

CREATE TABLE public.tfai_company_quarantine (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  backup_id uuid NOT NULL,
  backup_created_at timestamptz NOT NULL,
  restored_at timestamptz NOT NULL,
  state text NOT NULL CHECK (state IN ('QUARANTINED', 'RELEASED')),
  released_by bigint REFERENCES public.auth_user (id),
  released_at timestamptz,
  release_snapshot_id uuid,
  PRIMARY KEY (company_id, backup_id),
  FOREIGN KEY (company_id, release_snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id),
  CHECK ((state = 'RELEASED') = (released_by IS NOT NULL) AND (released_by IS NULL) = (released_at IS NULL)
         AND (released_by IS NULL) = (release_snapshot_id IS NULL))
);
CREATE UNIQUE INDEX tfai_company_quarantine_one_open ON public.tfai_company_quarantine (company_id)
  WHERE state = 'QUARANTINED';
CREATE TABLE public.tfai_release_disposition (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  backup_id uuid NOT NULL,
  proposal_id uuid NOT NULL,
  disposition text NOT NULL CHECK (disposition IN ('POSTED_EXTERNALLY', 'NOT_POSTED')),
  evidence_source_id uuid NOT NULL,
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (company_id, backup_id, proposal_id),
  FOREIGN KEY (company_id, backup_id) REFERENCES public.tfai_company_quarantine (company_id, backup_id),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  FOREIGN KEY (company_id, evidence_source_id) REFERENCES public.tfai_source_record (company_id, id)
);
-- what the release found for each pending proposal (kept with the release)
CREATE TABLE public.tfai_release_check (
  company_id uuid NOT NULL,
  backup_id uuid NOT NULL,
  proposal_id uuid NOT NULL,
  check_kind text NOT NULL CHECK (check_kind IN ('READBACK', 'POSTING_SEARCH')),
  result text NOT NULL CHECK (result IN ('MATCH', 'NO_MATCH', 'MISMATCH', 'DUPLICATE', 'STALE', 'FOUND',
                                         'NOT_FOUND_IN_COVERAGE', 'DISPOSITION_NOT_POSTED', 'DISPOSITION_POSTED_EXTERNALLY')),
  snapshot_id uuid NOT NULL,
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, backup_id, proposal_id, check_kind),
  FOREIGN KEY (company_id, backup_id) REFERENCES public.tfai_company_quarantine (company_id, backup_id),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  FOREIGN KEY (company_id, snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id)
);

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_company_quarantine', 'tfai_release_disposition', 'tfai_release_check'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
END
$do$;
GRANT SELECT ON public.tfai_company_quarantine TO tfai_app;      -- rows only from the restore command
GRANT UPDATE (state, released_by, released_at, release_snapshot_id) ON public.tfai_company_quarantine TO tfai_app;
CREATE POLICY tfai_company_quarantine_app_update ON public.tfai_company_quarantine FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER')
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
CREATE POLICY tfai_company_quarantine_svc_select ON public.tfai_company_quarantine FOR SELECT TO tfai_svc USING (true);
GRANT SELECT ON public.tfai_company_quarantine TO tfai_svc;      -- "is any company still quarantined?"
GRANT SELECT, INSERT ON public.tfai_release_disposition, public.tfai_release_check TO tfai_app;
CREATE POLICY tfai_release_disposition_app_insert ON public.tfai_release_disposition FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
CREATE POLICY tfai_release_check_app_insert ON public.tfai_release_check FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
GRANT SELECT, UPDATE (mode) ON public.tfai_instance TO tfai_svc;  -- leave RESTORED_QUARANTINE after the last release
CREATE POLICY tfai_source_blob_svc_select ON public.tfai_source_blob FOR SELECT TO tfai_svc USING (true);
GRANT SELECT ON public.tfai_source_blob TO tfai_svc;            -- the blob inventory for the startup check

-- quarantine allowlist of the call contract (§4.11): everything else is E-QUAR-FROZEN while quarantined
ALTER TABLE public.tfai_tool ADD COLUMN quarantine_allowed boolean NOT NULL DEFAULT false;
UPDATE public.tfai_tool SET quarantine_allowed = true
 WHERE name IN ('source_register', 'source_transition', 'source_download', 'statement_import', 'snapshot_import',
                'readback_evaluate', 'exception_raise', 'exception_resolve', 'ledger_designate', 'task_get');

INSERT INTO public.tfai_exception_subject VALUES ('PROPOSAL') ON CONFLICT DO NOTHING;
INSERT INTO public.tfai_evidence_ref_key VALUES ('backup_id'), ('rows'), ('disposition') ON CONFLICT DO NOTHING;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_company_quarantined(p_company uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_company_quarantine WHERE company_id = p_company AND state = 'QUARANTINED')
$fn$;

-- FC-10.04 inventory of registered blobs (keys and hashes only) for the runtime start check
CREATE FUNCTION public.tfai_op_blob_inventory() RETURNS TABLE (storage_key text, sha256 text, size_bytes bigint)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT b.storage_key::text, b.sha256::text, b.size_bytes FROM public.tfai_source_blob b ORDER BY b.storage_key
$fn$;

-- the instance leaves RESTORED_QUARANTINE when its last company is released
CREATE FUNCTION public.tfai_instance_release_if_done() RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_company_quarantine WHERE state = 'QUARANTINED') THEN RETURN false; END IF;
  UPDATE public.tfai_instance SET mode = 'NORMAL' WHERE id = 1 AND mode = 'RESTORED_QUARANTINE';
  RETURN FOUND;
END
$fn$;

-- the entry identity is knowable for every row of the snapshot (D2-R); otherwise no check on it is evaluable
CREATE FUNCTION public.tfai_snapshot_identity_complete(p_snapshot uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT s.form <> 'UNSUPPORTED' AND s.entry_identity IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_row r WHERE r.snapshot_id = s.id
                           AND CASE s.entry_identity WHEN 'GROUP_COLUMN' THEN r.entry_group_key IS NULL
                                                     ELSE r.external_key IS NULL END)
    FROM public.tfai_ledger_snapshot s WHERE s.id = p_snapshot
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_not_actionable(p_id uuid) RETURNS text[]
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  c record;
  v record;
  out text[] := '{}';
  v_mode text;
BEGIN
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = p_id;
  IF pr.status <> 'APPROVED_PENDING_POSTING' THEN RETURN ARRAY['NOT_APPROVED']; END IF;
  SELECT * INTO c FROM public.tfai_confirmation WHERE proposal_id = pr.id AND decision = 'APPROVE'
     AND superseded_at IS NULL AND consumed_at IS NULL;
  SELECT * INTO v FROM public.tfai_proposal_version WHERE proposal_id = pr.id AND version_no = pr.current_version_no;
  IF c.id IS NULL OR c.version_no <> pr.current_version_no OR c.content_sha256 <> v.content_sha256 THEN
    out := out || 'CONFIRMATION_NOT_CURRENT'::text;
  ELSIF NOT public.tfai_is_active_member(pr.company_id, c.actor_id)
        OR NOT EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.company_id = pr.company_id AND m.user_id = c.actor_id
                        AND m.status = 'ACTIVE' AND m.role = 'OWNER') THEN
    out := out || 'CONFIRMER_NOT_ACTIVE_OWNER'::text;
  END IF;
  IF c.profile_material_hash IS DISTINCT FROM (public.tfai_profile_current(pr.company_id)).material_hash THEN
    out := out || 'PROFILE_CHANGED'::text;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE superseded_at IS NULL) THEN
    out := out || 'LEDGER_UNDESIGNATED'::text;
  END IF;
  IF (SELECT workspace_state FROM public.tfai_company WHERE id = pr.company_id) <> 'ACTIVE' THEN
    out := out || 'COMPANY_NOT_ACTIVE'::text;
  END IF;
  SELECT mode INTO v_mode FROM public.tfai_instance WHERE id = 1;
  IF v_mode = 'MAINTENANCE' THEN out := out || 'INSTANCE_MAINTENANCE'::text; END IF;
  IF public.tfai_company_quarantined(pr.company_id) THEN out := out || 'QUARANTINED'::text; END IF;  -- B-19 per company
  IF EXISTS (SELECT 1 FROM public.tfai_exception e WHERE e.status = 'OPEN' AND e.risk IN ('HIGH', 'CRITICAL')
               AND e.subject_id = ANY (public.tfai_proposal_subjects(pr.id))) THEN
    out := out || 'OPEN_HIGH_EXCEPTION'::text;
  END IF;
  RETURN out;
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
     OR NOT v_prov = ANY (public.tfai_text_set(v.spec->'providers')) THEN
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
  INSERT INTO public.tfai_task_run (company_id, id, task_id, provider, epoch, instance_epoch, skill_version_id, skill_spec_sha256,
                                    policy_version_no, initiated_by, initiated_connection, status, started_at, lease_expires_at,
                                    company_ref, payload_sha256, item_map, checkpoint_version, revalidation)
  VALUES (t.company_id, v_run, t.id, v_prov, t.epoch, v_epoch, v.id, v.spec_sha256, pol.version_no, public.tfai_ctx_user_id(),
          public.tfai_ctx_connection_id(),
          'RUNNING', v_now, v_now + interval '5 minutes', v_req->>'company_ref',
          encode(sha256(convert_to(v_req::text, 'UTF8')), 'hex'), v_items, cp.version_no, v_reval);
  UPDATE public.tfai_task SET status = 'RUNNING', current_run_id = v_run, budget_calls_used = budget_calls_used + 1
   WHERE id = t.id;
  PERFORM public.tfai_audit('RUN_STARTED', 'task:' || t.id,
                            jsonb_build_object('run_id', v_run, 'provider', v_prov, 'items', i, 'policy_version_no', pol.version_no));
  RETURN jsonb_build_object('run_id', v_run, 'task_id', t.id, 'epoch', t.epoch,
    'lease_expires_at', v_now + interval '5 minutes', 'request', v_req,
    'checkpoint_version', cp.version_no, 'revalidation', v_reval);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_task_run_result(p jsonb) RETURNS jsonb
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
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- strict: at the boundary the run is ABANDONED
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED') || v_cp;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                  WHERE m.company_id = r.company_id AND m.user_id = r.initiated_by AND m.status = 'ACTIVE' AND u.is_active) THEN
    v_reason := 'INITIATOR';
  ELSIF public.tfai_ctx_user_id() <> r.initiated_by
        OR public.tfai_ctx_connection_id() IS DISTINCT FROM r.initiated_connection THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';  -- REV-013: only the initiating session relays a live run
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

CREATE OR REPLACE FUNCTION public.tfai_cascade_exception() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
BEGIN
  -- B-19: the release raises POSSIBLE_UNRECORDED_POSTING and, in the same transaction, invalidates
  -- every actionable approval as RESTORE_RELEASE (FC-10.05 steps 2 and 4); no second invalidation here
  IF NEW.risk IN ('HIGH', 'CRITICAL') AND NEW.code <> 'POSSIBLE_UNRECORDED_POSTING' THEN
    PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(NEW.company_id));  -- S03R-02: wait for approvals
    FOR r IN SELECT id FROM public.tfai_proposal WHERE company_id = NEW.company_id AND status = 'APPROVED_PENDING_POSTING'
              ORDER BY id LOOP
      IF NEW.subject_id = ANY (public.tfai_proposal_subjects(r.id)) THEN
        PERFORM public.tfai_validity_invalidate(r.id, 'EXCEPTION_RAISED', 'exception:' || NEW.id, 'SYSTEM',
                                                NEW.raised_by_id);
      END IF;
    END LOOP;
  END IF;
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_ledger_designate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
  v_map uuid;
  m record;
  prof public.tfai_profile_version;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(public.tfai_ctx_company_id()));  -- S03R-02
  prof := public.tfai_profile_current(public.tfai_ctx_company_id());  -- read after the lock: rewritten below
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  IF public.tfai_company_quarantined(public.tfai_ctx_company_id())
     AND EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE superseded_at IS NULL) THEN
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';  -- §4.11: designation only if none exists
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_proposal WHERE status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')) THEN
    RAISE EXCEPTION 'E-LEDGER-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'readback_key', '') NOT IN ('LEDGER_ENTRY_ID', 'TFAI_REFERENCE_IN_MEMO')
     OR lower(btrim(coalesce(p->>'ledger_identity', ''))) !~ '^[a-z0-9][a-z0-9._:-]{0,119}$'
     OR btrim(coalesce(p->>'system_name', '')) = '' THEN
    RAISE EXCEPTION 'E-INPUT-DESIGNATION' USING ERRCODE = 'TFA01';
  END IF;
  IF p->>'snapshot_mapping_id' IS NOT NULL THEN
    v_map := public.tfai_uuid(p->>'snapshot_mapping_id');
    SELECT * INTO m FROM public.tfai_csv_mapping WHERE id = v_map AND kind = 'LEDGER_SNAPSHOT';
    IF NOT FOUND THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
    IF m.spec->>'entry_identity' = 'EXTERNAL_KEY' AND p->>'readback_key' <> 'LEDGER_ENTRY_ID' THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';  -- EXTERNAL_KEY identity only with entry IDs (D2-R)
    END IF;
  END IF;
  UPDATE public.tfai_ledger_designation SET superseded_at = now() WHERE superseded_at IS NULL;
  INSERT INTO public.tfai_ledger_designation (company_id, system_name, ledger_identity, readback_key, designated_by,
                                              snapshot_mapping_id)
  VALUES (public.tfai_ctx_company_id(), left(btrim(p->>'system_name'), 80), lower(btrim(p->>'ledger_identity')),
          p->>'readback_key', public.tfai_ctx_user_id(), v_map)
  RETURNING id INTO v_id;
  PERFORM public.tfai_profile_write(prof.fields);  -- the designation is part of the material hash
  PERFORM public.tfai_audit('LEDGER_DESIGNATED', 'designation:' || v_id,
                            jsonb_build_object('ledger_identity', lower(btrim(p->>'ledger_identity')), 'snapshot_mapping_id', v_map));
  RETURN jsonb_build_object('designation_id', v_id);
END
$fn$;

CREATE FUNCTION public.tfai_quarantine_current() RETURNS public.tfai_company_quarantine
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_company_quarantine WHERE company_id = public.tfai_ctx_company_id() AND state = 'QUARANTINED'
$fn$;

-- FC-10.05 (3): the Owner's evidence-backed disposition for a proposal whose check is unevaluable
CREATE FUNCTION public.tfai_tool_release_disposition_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q public.tfai_company_quarantine;
  pr public.tfai_proposal;
  v_ev uuid := public.tfai_uuid(p->>'evidence_source_id');
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('RELEASE_QUARANTINE');
  q := public.tfai_quarantine_current();
  IF q.company_id IS NULL THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = public.tfai_uuid(p->>'proposal_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF pr.status NOT IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION') THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'disposition', '') NOT IN ('POSTED_EXTERNALLY', 'NOT_POSTED') THEN
    RAISE EXCEPTION 'E-INPUT-DISPOSITION' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM 1 FROM public.tfai_source_record WHERE id = v_ev;
  IF v_ev IS NULL OR NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_release_disposition WHERE backup_id = q.backup_id AND proposal_id = pr.id) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- one disposition per proposal and restore
  END IF;
  INSERT INTO public.tfai_release_disposition (company_id, backup_id, proposal_id, disposition, evidence_source_id, actor_id)
  VALUES (q.company_id, q.backup_id, pr.id, p->>'disposition', v_ev, public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('RELEASE_DISPOSITION_RECORDED', 'proposal:' || pr.id,
                            jsonb_build_object('disposition', p->>'disposition', 'evidence_source_id', v_ev,
                                               'backup_id', q.backup_id));
  RETURN jsonb_build_object('disposition_id', v_id, 'proposal_id', pr.id, 'disposition', p->>'disposition');
END
$fn$;

-- FC-10.05 release, one transaction in the order of steps 1–5 (D4-R); fail closed
CREATE FUNCTION public.tfai_tool_company_release(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q public.tfai_company_quarantine;
  d public.tfai_ledger_designation;
  s public.tfai_ledger_snapshot;
  spec jsonb;
  r record;
  v_earliest date;
  v_complete boolean;
  v_search boolean;
  v_res text;
  v_disp text;
  v_missing int := 0;
  checks jsonb := '[]'::jsonb;
  c record;
BEGIN
  PERFORM public.tfai_require('RELEASE_QUARANTINE');
  SELECT * INTO q FROM public.tfai_company_quarantine
   WHERE company_id = public.tfai_ctx_company_id() AND state = 'QUARANTINED' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  -- a usable fresh snapshot of the current designation's ledger
  SELECT * INTO d FROM public.tfai_ledger_designation WHERE superseded_at IS NULL;
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = public.tfai_uuid(p->>'snapshot_id');
  SELECT min((v.content->>'entry_date')::date) INTO v_earliest
    FROM public.tfai_proposal x JOIN public.tfai_proposal_version v
      ON v.company_id = x.company_id AND v.proposal_id = x.id AND v.version_no = x.current_version_no
   WHERE x.status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION');
  IF d.id IS NULL OR s.id IS NULL OR s.designation_id <> d.id
     OR NOT (s.as_of > q.restored_at AND s.uploaded_at > q.restored_at AND s.source_identity_state <> 'EXACT_DUPLICATE')
     OR s.form = 'UNSUPPORTED' OR s.entry_identity IS NULL
     OR s.coverage_basis NOT IN ('EXPORT_HEADER', 'EVIDENCE_SOURCE')
     OR s.period_start > coalesce(v_earliest, s.period_start) OR s.period_start > (q.backup_created_at AT TIME ZONE 'UTC')::date
     OR s.period_end < (q.restored_at AT TIME ZONE 'UTC')::date THEN
    RAISE EXCEPTION 'E-RELEASE-EVIDENCE' USING ERRCODE = 'TFA01';
  END IF;
  v_complete := public.tfai_snapshot_identity_complete(s.id);
  SELECT m.spec INTO spec FROM public.tfai_csv_mapping m WHERE m.id = s.mapping_id;
  v_search := v_complete AND spec ? 'memo_column';  -- a posting search needs the reference column
  -- (1) proposals pending verification at restore: the readback of this snapshot
  FOR r IN SELECT x.id, (SELECT b.result FROM public.tfai_readback b WHERE b.proposal_id = x.id AND b.snapshot_id = s.id
                           ORDER BY b.evaluated_at DESC LIMIT 1) AS rb
             FROM public.tfai_proposal x
            WHERE x.status = 'POSTED_PENDING_VERIFICATION'
               OR EXISTS (SELECT 1 FROM public.tfai_readback b WHERE b.proposal_id = x.id AND b.snapshot_id = s.id)
            ORDER BY x.id LOOP
    v_res := CASE WHEN r.rb IS NULL OR r.rb = 'UNSUPPORTED' OR NOT v_complete THEN NULL ELSE r.rb END;
    IF v_res IS NULL THEN
      SELECT disposition INTO v_disp FROM public.tfai_release_disposition WHERE backup_id = q.backup_id AND proposal_id = r.id;
      IF v_disp IS NULL THEN v_missing := v_missing + 1; CONTINUE; END IF;
      v_res := 'DISPOSITION_' || v_disp;
      IF v_disp = 'POSTED_EXTERNALLY' THEN
        PERFORM public.tfai_exc_raise_system('POSSIBLE_UNRECORDED_POSTING', 'HIGH', 'PROPOSAL', r.id,
          jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id, 'disposition', v_disp));
      END IF;
    END IF;
    INSERT INTO public.tfai_release_check (company_id, backup_id, proposal_id, check_kind, result, snapshot_id)
    VALUES (q.company_id, q.backup_id, r.id, 'READBACK', v_res, s.id);
    checks := checks || jsonb_build_object('proposal_id', r.id, 'check', 'READBACK', 'result', v_res);
  END LOOP;
  -- (2) approved proposals: search the snapshot for their reference token; never assume absence
  FOR r IN SELECT x.id, 'TFAI-' || x.id || '-v' || x.current_version_no AS token FROM public.tfai_proposal x
            WHERE x.status = 'APPROVED_PENDING_POSTING' ORDER BY x.id LOOP
    IF v_search THEN
      v_res := CASE WHEN EXISTS (SELECT 1 FROM public.tfai_ledger_row l WHERE l.snapshot_id = s.id
                                   AND r.token = ANY (l.memo_tokens)) THEN 'FOUND' ELSE 'NOT_FOUND_IN_COVERAGE' END;
      IF v_res = 'FOUND' THEN  -- raised before any invalidation (step 4)
        PERFORM public.tfai_exc_raise_system('POSSIBLE_UNRECORDED_POSTING', 'HIGH', 'PROPOSAL', r.id,
          jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id,
            'rows', (SELECT jsonb_agg(l.row_no ORDER BY l.row_no) FROM public.tfai_ledger_row l
                      WHERE l.snapshot_id = s.id AND r.token = ANY (l.memo_tokens))));
      END IF;
    ELSE
      SELECT disposition INTO v_disp FROM public.tfai_release_disposition WHERE backup_id = q.backup_id AND proposal_id = r.id;
      IF v_disp IS NULL THEN v_missing := v_missing + 1; CONTINUE; END IF;
      v_res := 'DISPOSITION_' || v_disp;
      IF v_disp = 'POSTED_EXTERNALLY' THEN
        PERFORM public.tfai_exc_raise_system('POSSIBLE_UNRECORDED_POSTING', 'HIGH', 'PROPOSAL', r.id,
          jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id, 'disposition', v_disp));
      END IF;
    END IF;
    INSERT INTO public.tfai_release_check (company_id, backup_id, proposal_id, check_kind, result, snapshot_id)
    VALUES (q.company_id, q.backup_id, r.id, 'POSTING_SEARCH', v_res, s.id);
    checks := checks || jsonb_build_object('proposal_id', r.id, 'check', 'POSTING_SEARCH', 'result', v_res);
  END LOOP;
  -- (3) any unevaluable check without a disposition: refused, nothing kept
  IF v_missing > 0 THEN RAISE EXCEPTION 'E-RELEASE-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  -- (4) every actionable pre-restore confirmation is invalidated (flagged ones included); consumed and
  -- REJECT confirmations and all posting facts stay unchanged (D1)
  FOR c IN SELECT DISTINCT x.id FROM public.tfai_proposal x JOIN public.tfai_confirmation f ON f.proposal_id = x.id
            WHERE x.status = 'APPROVED_PENDING_POSTING' AND f.decision = 'APPROVE' AND f.superseded_at IS NULL
              AND f.consumed_at IS NULL ORDER BY x.id LOOP
    PERFORM public.tfai_validity_invalidate(c.id, 'RESTORE_RELEASE', 'backup:' || q.backup_id, 'USER',
                                            public.tfai_ctx_user_id());
  END LOOP;
  -- (5) released; the instance leaves RESTORED_QUARANTINE with its last company
  UPDATE public.tfai_company_quarantine SET state = 'RELEASED', released_by = public.tfai_ctx_user_id(), released_at = now(),
         release_snapshot_id = s.id
   WHERE company_id = q.company_id AND backup_id = q.backup_id;
  PERFORM public.tfai_audit('COMPANY_RELEASED', 'company:' || q.company_id,
    jsonb_build_object('backup_id', q.backup_id, 'snapshot_id', s.id, 'checks', jsonb_array_length(checks),
                       'instance_normal', public.tfai_instance_release_if_done()));
  RETURN jsonb_build_object('company_id', q.company_id, 'state', 'RELEASED', 'backup_id', q.backup_id,
                            'snapshot_id', s.id, 'checks', checks);
END
$fn$;

CREATE FUNCTION public.tfai_tool_quarantine_status(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('instance_mode', (SELECT mode FROM public.tfai_instance WHERE id = 1),
    'quarantine', (SELECT jsonb_agg(jsonb_build_object('backup_id', q.backup_id, 'restored_at', q.restored_at,
                     'state', q.state, 'released_by', q.released_by, 'released_at', q.released_at,
                     'release_snapshot_id', q.release_snapshot_id) ORDER BY q.restored_at DESC)
                     FROM public.tfai_company_quarantine q),
    'pending', (SELECT coalesce(jsonb_agg(jsonb_build_object('proposal_id', x.id, 'status', x.status,
                  'disposition', (SELECT d.disposition FROM public.tfai_release_disposition d WHERE d.proposal_id = x.id
                                    ORDER BY d.at DESC LIMIT 1)) ORDER BY x.id), '[]')
                  FROM public.tfai_proposal x WHERE x.status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')))
$fn$;

-- ---------------------------------------------------------------- freeze guards (database layer)
-- While its company is quarantined a proposal changes only by readback verification or by an
-- invalidation; no approval, attestation or new proposal is written
CREATE FUNCTION public.tfai_quarantine_proposal_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_company_quarantined(NEW.company_id) THEN RETURN NEW; END IF;
  IF TG_TABLE_NAME <> 'tfai_proposal' OR TG_OP = 'INSERT' THEN  -- confirmations, attestations, new proposals
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';
  END IF;
  IF (NEW.status IS DISTINCT FROM OLD.status
      AND (OLD.status, NEW.status) NOT IN (('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED'),
                                           ('APPROVED_PENDING_POSTING', 'PENDING_APPROVAL')))
     OR NEW.current_version_no <> OLD.current_version_no THEN
    RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_company_quarantined', 'tfai_op_blob_inventory', 'tfai_instance_release_if_done',
                'tfai_snapshot_identity_complete', 'tfai_not_actionable', 'tfai_tool_task_run_start',
                'tfai_tool_task_run_result', 'tfai_tool_ledger_designate', 'tfai_quarantine_current',
                'tfai_tool_release_disposition_record', 'tfai_tool_company_release', 'tfai_tool_quarantine_status') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_quarantine_proposal_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_quarantine_proposal_guard() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_quarantine_proposal_guard BEFORE INSERT OR UPDATE ON public.tfai_proposal
  FOR EACH ROW EXECUTE FUNCTION public.tfai_quarantine_proposal_guard();
CREATE TRIGGER tfai_quarantine_confirmation_guard BEFORE INSERT ON public.tfai_confirmation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_quarantine_proposal_guard();
CREATE TRIGGER tfai_quarantine_attestation_guard BEFORE INSERT ON public.tfai_posting_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_quarantine_proposal_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_quarantine_proposal_guard() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, quarantine_allowed,
                              description) VALUES
  ('release_disposition_record', 'tfai_tool_release_disposition_record', 'DENY_RELEASE_DISPOSITION', 'proposal',
   'proposal_id', false, 'RELEASE_QUARANTINE', true,
   'Owner, while quarantined: record with an evidence source that a pending proposal was or was not recorded in the '
   'ledger, for a release check that cannot be evaluated.'),
  ('company_release', 'tfai_tool_company_release', 'DENY_COMPANY_RELEASE', NULL, NULL, false, 'RELEASE_QUARANTINE', true,
   'Owner: release this company from restore quarantine with a usable fresh ledger snapshot; pending approvals are '
   'invalidated and possible unrecorded entries are flagged.'),
  ('quarantine_status', 'tfai_tool_quarantine_status', 'DENY_QUARANTINE_READ', NULL, NULL, true, NULL, false,
   'Restore quarantine state of this company with its pending proposals and dispositions.');

-- ---------------------------------------------------------------- Operator backup/restore helpers
-- Called only by the backup and restore commands through the Operator's TFAI_BACKUP_DB_URL role
-- (superuser or BYPASSRLS); no grant to any product role. Identifiers are formatted with %I.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_op_table_rows(p_table text) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RETURN QUERY EXECUTE format('SELECT to_jsonb(t) FROM public.%I t', p_table);
END
$fn$;

CREATE FUNCTION public.tfai_op_load_rows(p_table text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  n integer;
BEGIN
  EXECUTE format('INSERT INTO public.%I SELECT * FROM jsonb_populate_recordset(NULL::public.%I, $1)', p_table, p_table)
    USING p_rows;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END
$fn$;

CREATE FUNCTION public.tfai_op_truncate(p_tables text[]) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  EXECUTE 'TRUNCATE ' || (SELECT string_agg(format('public.%I', t), ', ') FROM unnest(p_tables) t);
END
$fn$;

CREATE FUNCTION public.tfai_op_sequences() RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  v_last bigint;
  v_called boolean;
  out jsonb := '{}'::jsonb;
BEGIN
  FOR r IN SELECT sequencename FROM pg_sequences WHERE schemaname = 'public' ORDER BY sequencename LOOP
    EXECUTE format('SELECT last_value, is_called FROM public.%I', r.sequencename) INTO v_last, v_called;
    out := out || jsonb_build_object(r.sequencename, jsonb_build_object('last_value', v_last, 'is_called', v_called));
  END LOOP;
  RETURN out;
END
$fn$;

CREATE FUNCTION public.tfai_op_set_sequences(p jsonb) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  FOR k IN SELECT jsonb_object_keys(p) LOOP
    PERFORM setval(format('public.%I', k)::regclass, (p->k->>'last_value')::bigint, (p->k->>'is_called')::boolean);
  END LOOP;
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_op_table_rows(text), public.tfai_op_load_rows(text, jsonb), public.tfai_op_truncate(text[]),
  public.tfai_op_sequences(), public.tfai_op_set_sequences(jsonb) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
