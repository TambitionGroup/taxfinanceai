-- B-17 task checkpoints and the Owner provider switch (FSD 0.3 FC-08.09, 08.10, §4.9; F-05).
-- One transaction with the task locked: a RUNNING run is first terminalized REJECTED_STALE (SWITCHED),
-- then the task pauses for handoff with epoch + 1 and an immutable checkpoint pinning the provider,
-- Skill version and hash, policy version and instance epoch, with each item's verified flag.
-- Unverified items are revalidated before any new run uses them; budgets are never reset; the new
-- provider runs only on an explicit start. Any write carrying an old epoch is E-EPOCH-STALE.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

ALTER TABLE public.tfai_task ADD COLUMN checkpoint_version integer NOT NULL DEFAULT 0 CHECK (checkpoint_version >= 0);
ALTER TABLE public.tfai_task ADD CONSTRAINT tfai_task_epoch_follows_checkpoints CHECK (epoch = checkpoint_version + 1);
GRANT UPDATE (checkpoint_version) ON public.tfai_task TO tfai_app;
ALTER TABLE public.tfai_task_run ADD COLUMN checkpoint_version integer;
ALTER TABLE public.tfai_task_run ADD COLUMN revalidation jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(revalidation) = 'array');

CREATE TABLE public.tfai_task_checkpoint (
  company_id uuid NOT NULL,
  task_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  epoch integer NOT NULL CHECK (epoch > 1),
  pinned jsonb NOT NULL CHECK (jsonb_typeof(pinned) = 'object'),
  items jsonb NOT NULL CHECK (jsonb_typeof(items) = 'array'),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, task_id, version_no),
  FOREIGN KEY (company_id, task_id) REFERENCES public.tfai_task (company_id, id),
  CHECK (epoch = version_no + 1)
);
ALTER TABLE public.tfai_task_run ADD CONSTRAINT tfai_task_run_checkpoint_fk
  FOREIGN KEY (company_id, task_id, checkpoint_version) REFERENCES public.tfai_task_checkpoint (company_id, task_id, version_no);
ALTER TABLE public.tfai_task_checkpoint ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_task_checkpoint FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_task_checkpoint_app_select ON public.tfai_task_checkpoint FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY tfai_task_checkpoint_app_insert ON public.tfai_task_checkpoint FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND created_by = (SELECT public.tfai_ctx_user_id()));
REVOKE ALL ON public.tfai_task_checkpoint FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_task_checkpoint TO tfai_app;  -- immutable

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- an item is usable when its line is still this company's, not a duplicate, and its source carries
-- no open HIGH or CRITICAL exception; NULL when usable, else the reason
CREATE FUNCTION public.tfai_item_check(p_line uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN l.id IS NULL THEN 'LINE_MISSING'
              WHEN l.duplicate_of_id IS NOT NULL THEN 'LINE_DUPLICATE'
              WHEN EXISTS (SELECT 1 FROM public.tfai_exception e WHERE e.subject_type = 'SOURCE' AND e.subject_id = l.source_id
                             AND e.status = 'OPEN' AND e.risk IN ('HIGH', 'CRITICAL')) THEN 'SOURCE_HIGH_EXCEPTION' END
    FROM (SELECT p_line AS id) q LEFT JOIN public.tfai_txn_line l ON l.id = q.id
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_task_json(p_task uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('task_id', t.id, 'skill_version_id', t.skill_version_id, 'status', t.status, 'epoch', t.epoch,
    'current_run_id', t.current_run_id, 'budget_calls_max', t.budget_calls_max, 'budget_calls_used', t.budget_calls_used,
    'input_count', cardinality(t.input_line_ids), 'created_by', t.created_by, 'created_at', t.created_at,
    'checkpoint_version', t.checkpoint_version,
    'checkpoint', (SELECT jsonb_build_object('version_no', c.version_no, 'epoch', c.epoch, 'pinned', c.pinned,
                     'items', c.items, 'created_by', c.created_by, 'at', c.at)
                     FROM public.tfai_task_checkpoint c WHERE c.task_id = t.id AND c.version_no = t.checkpoint_version),
    'runs', (SELECT coalesce(jsonb_agg(jsonb_build_object('run_id', r.id, 'provider', r.provider, 'status', r.status,
               'epoch', r.epoch, 'started_at', r.started_at, 'lease_expires_at', r.lease_expires_at, 'ended_at', r.ended_at,
               'failure_code', r.failure_code, 'initiated_by', r.initiated_by,
               'checkpoint_version', r.checkpoint_version, 'revalidation', r.revalidation,
               'lease_expired', r.status = 'RUNNING' AND public.tfai_clock() >= r.lease_expires_at)
               ORDER BY r.started_at, r.id), '[]') FROM public.tfai_task_run r WHERE r.task_id = t.id))
    FROM public.tfai_task t WHERE t.id = p_task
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
  IF v_mode <> 'NORMAL' THEN RAISE EXCEPTION 'E-QUAR-FROZEN' USING ERRCODE = 'TFA01'; END IF;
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
         WHEN v_mode <> 'NORMAL' THEN 'QUARANTINE'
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

-- FC-08.09 Owner switch, one transaction with the task locked
CREATE FUNCTION public.tfai_tool_task_switch_provider(p jsonb) RETURNS jsonb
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
     OR NOT v_prov = ANY (public.tfai_text_set(v.spec->'providers')) THEN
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

CREATE OR REPLACE FUNCTION public.tfai_task_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.budget_calls_used < OLD.budget_calls_used OR NEW.epoch < OLD.epoch
     OR NEW.budget_calls_used > OLD.budget_calls_used + 1 THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- reserved calls stay counted
  END IF;
  IF NEW.budget_calls_used = OLD.budget_calls_used + 1
     AND NOT (NEW.status = 'RUNNING' AND OLD.status IN ('READY', 'PAUSED_FOR_HANDOFF')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- a reservation only with a new run
  END IF;
  IF NEW.status <> OLD.status AND (OLD.status, NEW.status) NOT IN (('READY', 'RUNNING'), ('PAUSED_FOR_HANDOFF', 'RUNNING'),
       ('RUNNING', 'COMPLETED'), ('RUNNING', 'COMPLETED_WITH_EXCEPTIONS'), ('RUNNING', 'BLOCKED'), ('RUNNING', 'FAILED'),
       ('RUNNING', 'PAUSED_FOR_HANDOFF'))
     -- B-17: a READY task pauses for handoff only through a switch (epoch + 1 with its checkpoint)
     AND NOT (OLD.status = 'READY' AND NEW.status = 'PAUSED_FOR_HANDOFF' AND NEW.epoch = OLD.epoch + 1) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- the epoch moves only with a new checkpoint (and the checkpoint only with the epoch)
CREATE FUNCTION public.tfai_task_handoff_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.epoch IS DISTINCT FROM OLD.epoch OR NEW.checkpoint_version IS DISTINCT FROM OLD.checkpoint_version THEN
    IF NEW.epoch <> OLD.epoch + 1 OR NEW.checkpoint_version <> OLD.checkpoint_version + 1
       OR NEW.status <> 'PAUSED_FOR_HANDOFF' OR NEW.current_run_id IS NOT NULL
       OR NOT EXISTS (SELECT 1 FROM public.tfai_task_checkpoint c WHERE c.company_id = NEW.company_id AND c.task_id = NEW.id
                        AND c.version_no = NEW.checkpoint_version AND c.epoch = NEW.epoch AND c.at = now()) THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_item_check', 'tfai_task_json', 'tfai_tool_task_run_start', 'tfai_tool_task_run_result',
                                'tfai_tool_task_switch_provider') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_task_handoff_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_task_handoff_guard() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_task_handoff_guard BEFORE UPDATE ON public.tfai_task
  FOR EACH ROW EXECUTE FUNCTION public.tfai_task_handoff_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_task_handoff_guard() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, description) VALUES
  ('task_switch_provider', 'tfai_tool_task_switch_provider', 'DENY_TASK_SWITCH', 'task', 'task_id', false, 'ACTIVATE_SKILL',
   'Owner: switch an unfinished task to another permitted provider: the running run is rejected as stale, the task '
   'pauses with epoch + 1 and a checkpoint; budgets are kept; a new run starts only when a member starts it.');
