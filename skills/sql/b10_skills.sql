-- B-10 Skill v1 (FSD 0.3 FC-08.01, 08.03, 08.05–08.08, 08.10, 08.11; §4.9, §7.5; F-05 P0, FD03-03, D3)
-- as Architecture H-1 tables and tool functions. MOCK_A and MOCK_B only; paid providers refuse.
-- The run guard is financially relevant (it writes proposal drafts): RLS, column grants, transition
-- triggers, partial unique RUNNING index, atomic budget reservation, strict lease.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

INSERT INTO public.tfai_exception_subject VALUES ('TASK') ON CONFLICT DO NOTHING;

-- Lease clock: now(), unless the Operator injects a time (tests of the strict lease boundary,
-- T09-21). Global, written only by the Operator; read by the runtime. Used for leases only.
CREATE TABLE public.tfai_clock_override (
  id smallint PRIMARY KEY CHECK (id = 1),
  at timestamptz NOT NULL
);
REVOKE ALL ON public.tfai_clock_override FROM PUBLIC;
GRANT SELECT ON public.tfai_clock_override TO tfai_app, tfai_svc;

-- Shipped templates (R-GLOBAL, no client content, hashed)
CREATE TABLE public.tfai_skill_template (
  key text PRIMARY KEY CHECK (key ~ '^[A-Z][A-Z0-9_]{2,40}$'),
  version integer NOT NULL CHECK (version > 0),
  spec jsonb NOT NULL,
  sha256 text NOT NULL CHECK (sha256 = encode(sha256(convert_to(spec::text, 'UTF8')), 'hex')),
  enabled boolean NOT NULL
);
REVOKE ALL ON public.tfai_skill_template FROM PUBLIC;
GRANT SELECT ON public.tfai_skill_template TO tfai_app, tfai_svc;
INSERT INTO public.tfai_skill_template (key, version, spec, sha256, enabled)
SELECT k, 1, s, encode(sha256(convert_to(s::text, 'UTF8')), 'hex'), e FROM (VALUES
  ('TXN_CATEGORIZE_V1', '{"key": "TXN_CATEGORIZE_V1", "version": 1,
     "purpose": "Suggest an account for unresolved bank lines as draft proposals for member review.",
     "inputs": [{"name": "lines", "object_type": "TXN_LINES", "max_items": 200}],
     "data_categories": ["AMOUNTS", "DESCRIPTIONS", "TRANSACTIONS"], "providers": ["MOCK_A", "MOCK_B"],
     "output_schema": "PROPOSAL_DRAFT_V1", "post_validators": ["ACCOUNT_PRESENT", "BALANCED", "ITEM_IN_RUN"],
     "budget": {"max_calls": 10, "max_input_chars": 200000}}'::jsonb, true),
  ('EVIDENCE_FIELDS_V1', '{"key": "EVIDENCE_FIELDS_V1", "version": 1, "purpose": "Stretch: disabled.",
     "inputs": [{"name": "sources", "object_type": "SOURCE_TEXT", "max_items": 20}], "data_categories": ["SOURCE_TEXT"],
     "providers": ["MOCK_A", "MOCK_B"], "output_schema": "CLASSIFICATION_V1", "post_validators": [],
     "budget": {"max_calls": 5, "max_input_chars": 200000}}'::jsonb, false),
  ('WORKPAPER_DRAFT_V1', '{"key": "WORKPAPER_DRAFT_V1", "version": 1, "purpose": "Stretch: disabled.",
     "inputs": [{"name": "lines", "object_type": "WORKPAPER_LINES", "max_items": 200}], "data_categories": ["AMOUNTS"],
     "providers": ["MOCK_A", "MOCK_B"], "output_schema": "WORKPAPER_LINES_V1", "post_validators": [],
     "budget": {"max_calls": 5, "max_input_chars": 200000}}'::jsonb, false)) t(k, s, e);

CREATE TABLE public.tfai_skill_version (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  template_key text NOT NULL REFERENCES public.tfai_skill_template (key),
  skill_key text NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  spec jsonb NOT NULL,
  spec_sha256 text NOT NULL CHECK (spec_sha256 = encode(sha256(convert_to(spec::text, 'UTF8')), 'hex')),
  status text NOT NULL CHECK (status IN ('DRAFT', 'ACTIVE', 'SUPERSEDED', 'WITHDRAWN')),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, skill_key, version_no)
);
CREATE UNIQUE INDEX tfai_skill_version_one_active ON public.tfai_skill_version (company_id, skill_key) WHERE status = 'ACTIVE';
CREATE TABLE public.tfai_skill_activation (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  skill_version_id uuid NOT NULL,
  spec_sha256 text NOT NULL,
  delta_sha256 text NOT NULL CHECK (delta_sha256 ~ '^[0-9a-f]{64}$'),
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (company_id, skill_version_id),
  FOREIGN KEY (company_id, skill_version_id) REFERENCES public.tfai_skill_version (company_id, id)
);
CREATE TABLE public.tfai_provider_policy (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL CHECK (version_no > 0),
  allowed_providers text[] NOT NULL CHECK (allowed_providers <@ ARRAY['MOCK_A', 'MOCK_B', 'OPENAI', 'CLAUDE']::text[]),
  allowed_categories text[] NOT NULL
    CHECK (allowed_categories <@ ARRAY['TRANSACTIONS', 'DESCRIPTIONS', 'COUNTERPARTY_NAMES', 'SOURCE_TEXT', 'AMOUNTS']::text[]),
  paid_enabled boolean NOT NULL DEFAULT false CHECK (paid_enabled = false),  -- D-05
  max_calls_per_task integer NOT NULL CHECK (max_calls_per_task BETWEEN 1 AND 100),
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, version_no)
);
CREATE TABLE public.tfai_task (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  skill_version_id uuid NOT NULL,
  status text NOT NULL CHECK (status IN ('READY', 'RUNNING', 'PAUSED_FOR_HANDOFF', 'COMPLETED',
                                         'COMPLETED_WITH_EXCEPTIONS', 'BLOCKED', 'FAILED')),
  epoch integer NOT NULL DEFAULT 1 CHECK (epoch > 0),
  current_run_id uuid,
  budget_calls_max integer NOT NULL CHECK (budget_calls_max BETWEEN 1 AND 100),
  budget_calls_used integer NOT NULL DEFAULT 0 CHECK (budget_calls_used >= 0),
  input_line_ids uuid[] NOT NULL CHECK (cardinality(input_line_ids) > 0),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, skill_version_id) REFERENCES public.tfai_skill_version (company_id, id),
  CHECK (budget_calls_used <= budget_calls_max),
  CHECK ((status = 'RUNNING') = (current_run_id IS NOT NULL))
);
CREATE TABLE public.tfai_task_run (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  task_id uuid NOT NULL,
  provider text NOT NULL CHECK (provider IN ('MOCK_A', 'MOCK_B')),  -- paid providers never reach a run
  epoch integer NOT NULL,
  instance_epoch uuid NOT NULL,
  skill_version_id uuid NOT NULL,
  skill_spec_sha256 text NOT NULL,
  policy_version_no integer NOT NULL,
  initiated_by bigint NOT NULL REFERENCES public.auth_user (id),
  status text NOT NULL CHECK (status IN ('RUNNING', 'SUCCEEDED', 'FAILED', 'REJECTED_STALE', 'ABANDONED')),
  started_at timestamptz NOT NULL,
  lease_expires_at timestamptz NOT NULL,
  ended_at timestamptz,
  failure_code text,
  company_ref text NOT NULL,
  payload_sha256 text NOT NULL CHECK (payload_sha256 ~ '^[0-9a-f]{64}$'),
  response_sha256 text,
  item_map jsonb NOT NULL,  -- opaque item_ref -> txn line id; never sent to the adapter
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, task_id) REFERENCES public.tfai_task (company_id, id),
  FOREIGN KEY (company_id, skill_version_id) REFERENCES public.tfai_skill_version (company_id, id),
  FOREIGN KEY (company_id, policy_version_no) REFERENCES public.tfai_provider_policy (company_id, version_no),
  CHECK (lease_expires_at > started_at),
  CHECK ((status = 'RUNNING') = (ended_at IS NULL))
);
CREATE UNIQUE INDEX tfai_task_run_one_running ON public.tfai_task_run (company_id, task_id) WHERE status = 'RUNNING';
ALTER TABLE public.tfai_task ADD CONSTRAINT tfai_task_current_run_fk
  FOREIGN KEY (company_id, current_run_id) REFERENCES public.tfai_task_run (company_id, id) DEFERRABLE INITIALLY DEFERRED;
-- a SKILL-origin proposal names the run that wrote it
ALTER TABLE public.tfai_proposal ADD CONSTRAINT tfai_proposal_origin_run_fk
  FOREIGN KEY (company_id, origin_run_id) REFERENCES public.tfai_task_run (company_id, id);
ALTER TABLE public.tfai_proposal ADD CONSTRAINT tfai_proposal_origin_run
  CHECK ((origin = 'SKILL') = (origin_run_id IS NOT NULL));

-- ---------------------------------------------------------------- RLS and grants
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_skill_version', 'tfai_skill_activation', 'tfai_provider_policy', 'tfai_task',
                           'tfai_task_run'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['tfai_skill_version', 'tfai_task', 'tfai_task_run'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_insert', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id())) '
                   'WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))', t || '_app_update', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['tfai_skill_activation', 'tfai_provider_policy'] LOOP  -- R-T-OWNER
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) '
                   'AND (SELECT public.tfai_ctx_role()) = ''OWNER'')', t || '_app_insert', t);
  END LOOP;
END
$do$;
GRANT UPDATE (status) ON public.tfai_skill_version TO tfai_app;
GRANT UPDATE (status, epoch, current_run_id, budget_calls_used) ON public.tfai_task TO tfai_app;
GRANT UPDATE (status, ended_at, failure_code, response_sha256) ON public.tfai_task_run TO tfai_app;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- evidence references carried by run exceptions
CREATE OR REPLACE FUNCTION public.tfai_exception_validate() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM 1 FROM public.tfai_exception_subject WHERE type = NEW.subject_type;
    IF NOT FOUND OR NEW.subject_id IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
    END IF;
    IF jsonb_typeof(NEW.evidence_refs) <> 'object' THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    FOR k IN SELECT jsonb_object_keys(NEW.evidence_refs) LOOP
      IF k NOT IN ('media_type', 'reason', 'rules', 'text_sha256', 'note', 'computed_closing_minor', 'closing_minor',
                   'currency', 'difference_minor', 'snapshot_id', 'attestation_id', 'readback_id', 'fields',
                   'run_id', 'failure_code') THEN
        RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
      END IF;
    END LOOP;
    IF (NEW.evidence_refs ? 'rules' AND jsonb_typeof(NEW.evidence_refs -> 'rules') <> 'array')
       OR (NEW.evidence_refs ? 'fields' AND jsonb_typeof(NEW.evidence_refs -> 'fields') <> 'array')
       OR (NEW.evidence_refs ? 'text_sha256'
           AND (NEW.evidence_refs ->> 'text_sha256') !~ '^[0-9a-f]{64}$') THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.resolution_reason <> '' OR NEW.resolution_evidence <> '' THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF NEW.assignee_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id)
     AND NOT public.tfai_is_active_member(NEW.company_id, NEW.assignee_id) THEN
    RAISE EXCEPTION 'E-INPUT-ASSIGNEE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_clock() RETURNS timestamptz
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT at FROM public.tfai_clock_override WHERE id = 1), now())
$fn$;

CREATE FUNCTION public.tfai_policy_current(p_company uuid) RETURNS public.tfai_provider_policy
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_provider_policy WHERE company_id = p_company ORDER BY version_no DESC LIMIT 1
$fn$;

CREATE FUNCTION public.tfai_text_set(p jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT x ORDER BY x), '{}') FROM jsonb_array_elements_text(p) x
$fn$;

-- FC-08.02 exact permission delta of a version against the company's current ACTIVE version of
-- the same Skill; its hash binds the activation to what the Owner was shown
CREATE FUNCTION public.tfai_skill_delta(p_version uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH v AS (SELECT * FROM public.tfai_skill_version WHERE id = p_version),
       c AS (SELECT a.* FROM public.tfai_skill_version a JOIN v ON a.company_id = v.company_id
              AND a.skill_key = v.skill_key AND a.status = 'ACTIVE')
  SELECT jsonb_build_object(
    'skill_version_id', v.id, 'spec_sha256', v.spec_sha256,
    'prior_version_id', (SELECT id FROM c), 'prior_spec_sha256', (SELECT spec_sha256 FROM c),
    'providers', jsonb_build_object(
       'added', to_jsonb(ARRAY(SELECT x FROM unnest(public.tfai_text_set(v.spec->'providers')) x
                                EXCEPT SELECT y FROM unnest(public.tfai_text_set((SELECT spec FROM c)->'providers')) y ORDER BY 1)),
       'removed', to_jsonb(ARRAY(SELECT y FROM unnest(public.tfai_text_set((SELECT spec FROM c)->'providers')) y
                                  EXCEPT SELECT x FROM unnest(public.tfai_text_set(v.spec->'providers')) x ORDER BY 1))),
    'data_categories', jsonb_build_object(
       'added', to_jsonb(ARRAY(SELECT x FROM unnest(public.tfai_text_set(v.spec->'data_categories')) x
                                EXCEPT SELECT y FROM unnest(public.tfai_text_set((SELECT spec FROM c)->'data_categories')) y ORDER BY 1)),
       'removed', to_jsonb(ARRAY(SELECT y FROM unnest(public.tfai_text_set((SELECT spec FROM c)->'data_categories')) y
                                  EXCEPT SELECT x FROM unnest(public.tfai_text_set(v.spec->'data_categories')) x ORDER BY 1))),
    'inputs', jsonb_build_object('from', (SELECT spec->'inputs' FROM c), 'to', v.spec->'inputs'),
    'output_schema', jsonb_build_object('from', (SELECT spec->'output_schema' FROM c), 'to', v.spec->'output_schema'),
    'budget', jsonb_build_object('from', (SELECT spec->'budget' FROM c), 'to', v.spec->'budget'))
  FROM v
$fn$;

CREATE FUNCTION public.tfai_task_json(p_task uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('task_id', t.id, 'skill_version_id', t.skill_version_id, 'status', t.status, 'epoch', t.epoch,
    'current_run_id', t.current_run_id, 'budget_calls_max', t.budget_calls_max, 'budget_calls_used', t.budget_calls_used,
    'input_count', cardinality(t.input_line_ids), 'created_by', t.created_by, 'created_at', t.created_at,
    'runs', (SELECT coalesce(jsonb_agg(jsonb_build_object('run_id', r.id, 'provider', r.provider, 'status', r.status,
               'epoch', r.epoch, 'started_at', r.started_at, 'lease_expires_at', r.lease_expires_at, 'ended_at', r.ended_at,
               'failure_code', r.failure_code, 'initiated_by', r.initiated_by,
               'lease_expired', r.status = 'RUNNING' AND public.tfai_clock() >= r.lease_expires_at)
               ORDER BY r.started_at, r.id), '[]') FROM public.tfai_task_run r WHERE r.task_id = t.id))
    FROM public.tfai_task t WHERE t.id = p_task
$fn$;

-- terminal run with its exception and audit; the task is released for an explicit new start
CREATE FUNCTION public.tfai_run_end(p_run uuid, p_status text, p_code text, p_reason text) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
BEGIN
  UPDATE public.tfai_task_run SET status = p_status, ended_at = clock_timestamp(), failure_code = p_code
   WHERE id = p_run RETURNING * INTO r;
  UPDATE public.tfai_task SET status = CASE WHEN p_status = 'SUCCEEDED' THEN 'COMPLETED' ELSE 'PAUSED_FOR_HANDOFF' END,
         current_run_id = NULL
   WHERE id = r.task_id;
  IF p_status <> 'SUCCEEDED' THEN
    PERFORM public.tfai_exc_raise_system(
      CASE p_status WHEN 'REJECTED_STALE' THEN 'RUN_REJECTED_STALE' WHEN 'ABANDONED' THEN 'RUN_ABANDONED'
                    ELSE CASE WHEN p_code = 'SKILL_OUTPUT_INVALID' THEN 'SKILL_OUTPUT_INVALID' ELSE 'RUN_FAILED' END END,
      CASE WHEN p_status = 'REJECTED_STALE' OR p_code = 'SKILL_OUTPUT_INVALID' THEN 'MEDIUM' ELSE 'LOW' END,
      'TASK', r.task_id, jsonb_build_object('run_id', r.id, 'reason', coalesce(p_reason, ''),
                                            'failure_code', coalesce(p_code, '')));
  END IF;
  PERFORM public.tfai_audit('RUN_' || p_status, 'task:' || r.task_id,
                            jsonb_build_object('run_id', r.id, 'reason', p_reason, 'failure_code', p_code));
END
$fn$;

-- FC-08.11 stale run recovery: on task access and at every start; no automatic retry
CREATE FUNCTION public.tfai_task_recover(p_task uuid) RETURNS boolean
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_task_run;
BEGIN
  SELECT x.* INTO r FROM public.tfai_task t JOIN public.tfai_task_run x ON x.id = t.current_run_id
   WHERE t.id = p_task AND x.status = 'RUNNING' AND public.tfai_clock() >= x.lease_expires_at;
  IF NOT FOUND THEN RETURN false; END IF;
  PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');  -- the reserved call stays counted
  RETURN true;
END
$fn$;

-- PROPOSAL_DRAFT_V1 output schema (post validators: item in run, account present, balanced by construction)
CREATE FUNCTION public.tfai_skill_output_valid(p_out jsonb, p_items jsonb, p_max int) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d jsonb;
  k text;
  seen text[] := '{}';
BEGIN
  IF jsonb_typeof(p_out) IS DISTINCT FROM 'object' OR EXISTS (SELECT 1 FROM jsonb_object_keys(p_out) x WHERE x <> 'drafts')
     OR jsonb_typeof(p_out->'drafts') IS DISTINCT FROM 'array' OR jsonb_array_length(p_out->'drafts') > p_max THEN
    RETURN false;
  END IF;
  FOR d IN SELECT * FROM jsonb_array_elements(p_out->'drafts') LOOP
    IF jsonb_typeof(d) <> 'object' THEN RETURN false; END IF;
    FOR k IN SELECT jsonb_object_keys(d) LOOP
      IF k NOT IN ('item_ref', 'kind', 'account', 'offset_account', 'memo', 'confidence') OR jsonb_typeof(d->k) <> 'string' THEN
        RETURN false;
      END IF;
    END LOOP;
    IF NOT (p_items ? coalesce(d->>'item_ref', '')) OR d->>'item_ref' = ANY (seen)
       OR coalesce(d->>'kind', '') NOT IN ('EXPENSE', 'ASSET')
       OR coalesce(d->>'account', '') !~ '^[[:print:]]{1,60}$' OR btrim(d->>'account') = ''
       OR coalesce(d->>'offset_account', '') !~ '^[[:print:]]{1,60}$' OR btrim(d->>'offset_account') = ''
       OR length(coalesce(d->>'memo', '')) > 500
       OR (d ? 'confidence' AND d->>'confidence' !~ '^(0(\.[0-9]{1,4})?|1(\.0{1,4})?)$') THEN
      RETURN false;
    END IF;
    seen := seen || (d->>'item_ref');
  END LOOP;
  RETURN true;
END
$fn$;

-- ---------------------------------------------------------------- skill and policy tools
CREATE FUNCTION public.tfai_tool_skill_template_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('templates', coalesce(jsonb_agg(jsonb_build_object('key', key, 'version', version,
           'sha256', sha256, 'enabled', enabled, 'spec', spec) ORDER BY key), '[]'))
    FROM public.tfai_skill_template
$fn$;

-- FC-08.01 draft from a shipped template, optionally narrowed (company copy): providers, budget, max items
CREATE FUNCTION public.tfai_tool_skill_draft(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  tpl public.tfai_skill_template;
  v_spec jsonb;
  v_prov text[];
  v_no int;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  SELECT * INTO tpl FROM public.tfai_skill_template WHERE key = coalesce(p->>'template_key', '') AND enabled;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01'; END IF;
  v_spec := tpl.spec;
  IF p ? 'providers' THEN
    IF jsonb_typeof(p->'providers') <> 'array' THEN RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01'; END IF;
    v_prov := public.tfai_text_set(p->'providers');
    IF cardinality(v_prov) = 0 OR NOT v_prov <@ public.tfai_text_set(tpl.spec->'providers') THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{providers}', to_jsonb(v_prov));
  END IF;
  IF p ? 'max_calls' THEN
    IF coalesce(p->>'max_calls', '') !~ '^[0-9]{1,3}$' OR (p->>'max_calls')::int < 1
       OR (p->>'max_calls')::int > (tpl.spec#>>'{budget,max_calls}')::int THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{budget,max_calls}', to_jsonb((p->>'max_calls')::int));
  END IF;
  IF p ? 'max_items' THEN
    IF coalesce(p->>'max_items', '') !~ '^[0-9]{1,4}$' OR (p->>'max_items')::int < 1
       OR (p->>'max_items')::int > (tpl.spec#>>'{inputs,0,max_items}')::int THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01';
    END IF;
    v_spec := jsonb_set(v_spec, '{inputs,0,max_items}', to_jsonb((p->>'max_items')::int));
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_skill_version WHERE skill_key = tpl.key;
  INSERT INTO public.tfai_skill_version (company_id, template_key, skill_key, version_no, spec, spec_sha256, status, created_by)
  VALUES (public.tfai_ctx_company_id(), tpl.key, tpl.key, v_no, v_spec, encode(sha256(convert_to(v_spec::text, 'UTF8')), 'hex'),
          'DRAFT', public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('SKILL_DRAFTED', 'skill_version:' || v_id, jsonb_build_object('key', tpl.key, 'version_no', v_no));
  RETURN (SELECT jsonb_build_object('skill_version_id', id, 'skill_key', skill_key, 'version_no', version_no, 'status', status,
                                    'spec', spec, 'spec_sha256', spec_sha256) FROM public.tfai_skill_version WHERE id = v_id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_skill_delta(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d jsonb := public.tfai_skill_delta(public.tfai_uuid(p->>'skill_version_id'));
BEGIN
  IF d IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('delta', d, 'delta_sha256', encode(sha256(convert_to(d::text, 'UTF8')), 'hex'));
END
$fn$;

-- FC-08.03 Owner activation of the exact delta shown; the previous ACTIVE version is SUPERSEDED
CREATE FUNCTION public.tfai_tool_skill_activate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v public.tfai_skill_version;
  d jsonb;
BEGIN
  PERFORM public.tfai_require('ACTIVATE_SKILL');
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = public.tfai_uuid(p->>'skill_version_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM 1 FROM public.tfai_skill_version WHERE skill_key = v.skill_key AND status = 'ACTIVE' FOR UPDATE;
  IF v.status <> 'DRAFT' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  d := public.tfai_skill_delta(v.id);
  IF coalesce(p->>'delta_sha256', '') <> encode(sha256(convert_to(d::text, 'UTF8')), 'hex') THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  UPDATE public.tfai_skill_version SET status = 'SUPERSEDED' WHERE skill_key = v.skill_key AND status = 'ACTIVE';
  INSERT INTO public.tfai_skill_activation (company_id, skill_version_id, spec_sha256, delta_sha256, actor_id)
  VALUES (v.company_id, v.id, v.spec_sha256, p->>'delta_sha256', public.tfai_ctx_user_id());
  UPDATE public.tfai_skill_version SET status = 'ACTIVE' WHERE id = v.id;
  PERFORM public.tfai_audit('SKILL_ACTIVATED', 'skill_version:' || v.id,
                            jsonb_build_object('key', v.skill_key, 'version_no', v.version_no, 'delta_sha256', p->>'delta_sha256'));
  RETURN jsonb_build_object('skill_version_id', v.id, 'status', 'ACTIVE', 'superseded', d->'prior_version_id');
END
$fn$;

CREATE FUNCTION public.tfai_tool_skill_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('skills', coalesce(jsonb_agg(jsonb_build_object('skill_version_id', id, 'skill_key', skill_key,
           'version_no', version_no, 'status', status, 'spec_sha256', spec_sha256, 'spec', spec)
           ORDER BY skill_key, version_no), '[]'))
    FROM public.tfai_skill_version
$fn$;

-- FC-08.05 Owner provider policy (new immutable version; paid use cannot be enabled)
CREATE FUNCTION public.tfai_tool_provider_policy_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_no int;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  IF (p->>'paid_enabled')::boolean IS TRUE THEN RAISE EXCEPTION 'E-PAID-DISABLED' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p->'allowed_providers') IS DISTINCT FROM 'array' OR jsonb_typeof(p->'allowed_categories') IS DISTINCT FROM 'array'
     OR NOT public.tfai_text_set(p->'allowed_providers') <@ ARRAY['MOCK_A', 'MOCK_B', 'OPENAI', 'CLAUDE']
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

CREATE FUNCTION public.tfai_tool_provider_policy_get(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT jsonb_build_object('version_no', x.version_no, 'allowed_providers', to_jsonb(x.allowed_providers),
           'allowed_categories', to_jsonb(x.allowed_categories), 'paid_enabled', x.paid_enabled,
           'max_calls_per_task', x.max_calls_per_task, 'at', x.at)
           FROM public.tfai_policy_current(public.tfai_ctx_company_id()) x WHERE x.version_no IS NOT NULL),
         jsonb_build_object('version_no', NULL, 'allowed_providers', '[]'::jsonb, 'allowed_categories', '[]'::jsonb,
                            'paid_enabled', false))
$fn$;

-- ---------------------------------------------------------------- task and run tools
CREATE FUNCTION public.tfai_tool_task_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v public.tfai_skill_version;
  pol public.tfai_provider_policy;
  v_lines uuid[] := '{}';
  x text;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  SELECT * INTO v FROM public.tfai_skill_version WHERE id = public.tfai_uuid(p->>'skill_version_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF v.status <> 'ACTIVE' THEN RAISE EXCEPTION 'E-SKILL-INACTIVE' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p->'line_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p->'line_ids') = 0
     OR jsonb_array_length(p->'line_ids') > (v.spec#>>'{inputs,0,max_items}')::int THEN
    RAISE EXCEPTION 'E-INPUT-ITEMS' USING ERRCODE = 'TFA01';
  END IF;
  FOR x IN SELECT DISTINCT e FROM jsonb_array_elements_text(p->'line_ids') e LOOP
    PERFORM 1 FROM public.tfai_txn_line WHERE id = public.tfai_uuid(x) AND duplicate_of_id IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;  -- this company's lines only
    v_lines := v_lines || public.tfai_uuid(x);
  END LOOP;
  pol := public.tfai_policy_current(v.company_id);
  IF pol.version_no IS NULL THEN RAISE EXCEPTION 'E-POL-PROVIDER' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_task (company_id, skill_version_id, status, budget_calls_max, input_line_ids, created_by)
  VALUES (v.company_id, v.id, 'READY', least(pol.max_calls_per_task, (v.spec#>>'{budget,max_calls}')::int), v_lines,
          public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('TASK_CREATED', 'task:' || v_id, jsonb_build_object('items', cardinality(v_lines)));
  RETURN public.tfai_task_json(v_id);
END
$fn$;

-- FC-08.06 start: guards before any payload exists, then one transaction on the locked task row:
-- reserve one call, create the RUNNING run with its lease, assemble the masked payload
CREATE FUNCTION public.tfai_tool_task_run_start(p jsonb) RETURNS jsonb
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
  i int := 0;
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  SELECT * INTO t FROM public.tfai_task WHERE id = public.tfai_uuid(p->>'task_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF public.tfai_task_recover(t.id) THEN
    SELECT * INTO t FROM public.tfai_task WHERE id = t.id;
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
  v_req := jsonb_build_object('run_id', v_run,
    'company_ref', left(encode(sha256(convert_to(v_run::text || gen_random_uuid()::text, 'UTF8')), 'hex'), 32),
    'skill_spec_sha256', v.spec_sha256, 'output_schema', v.spec->>'output_schema',
    'inputs', jsonb_build_object('lines', v_inputs));
  IF length(v_req::text) > (v.spec#>>'{budget,max_input_chars}')::int THEN
    RAISE EXCEPTION 'E-BUDGET-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_task_run (company_id, id, task_id, provider, epoch, instance_epoch, skill_version_id, skill_spec_sha256,
                                    policy_version_no, initiated_by, status, started_at, lease_expires_at, company_ref,
                                    payload_sha256, item_map)
  VALUES (t.company_id, v_run, t.id, v_prov, t.epoch, v_epoch, v.id, v.spec_sha256, pol.version_no, public.tfai_ctx_user_id(),
          'RUNNING', public.tfai_clock(), public.tfai_clock() + interval '5 minutes', v_req->>'company_ref',
          encode(sha256(convert_to(v_req::text, 'UTF8')), 'hex'), v_items);
  UPDATE public.tfai_task SET status = 'RUNNING', current_run_id = v_run, budget_calls_used = budget_calls_used + 1
   WHERE id = t.id;
  PERFORM public.tfai_audit('RUN_STARTED', 'task:' || t.id,
                            jsonb_build_object('run_id', v_run, 'provider', v_prov, 'items', i, 'policy_version_no', pol.version_no));
  RETURN jsonb_build_object('run_id', v_run, 'task_id', t.id, 'epoch', t.epoch,
    'lease_expires_at', public.tfai_clock() + interval '5 minutes', 'request', v_req);
END
$fn$;

-- one SKILL-origin draft proposal (always PROPOSED; never a confirmation)
CREATE FUNCTION public.tfai_skill_write_draft(p_run public.tfai_task_run, d jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_txn_line;
  prof public.tfai_profile_version := public.tfai_profile_current(p_run.company_id);
  v_out boolean;
  v_content jsonb;
  v_id uuid := gen_random_uuid();
BEGIN
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO l FROM public.tfai_txn_line WHERE id = (p_run.item_map->>(d->>'item_ref'))::uuid;
  v_out := l.effect = 'DECREASE';  -- money left the bank: expense debit, bank credit
  v_content := jsonb_build_object('entry_date', l.posted_on,
    'memo', left(public.tfai_mask_digits(coalesce(d->>'memo', '')), 500),
    'lines', jsonb_build_array(
       jsonb_build_object('account', btrim(d->>'account'), 'side', CASE WHEN v_out THEN 'DEBIT' ELSE 'CREDIT' END,
                          'amount_minor', l.amount_minor, 'currency', l.currency, 'tax_code', ''),
       jsonb_build_object('account', btrim(d->>'offset_account'), 'side', CASE WHEN v_out THEN 'CREDIT' ELSE 'DEBIT' END,
                          'amount_minor', l.amount_minor, 'currency', l.currency, 'tax_code', '')),
    'source_ids', jsonb_build_array(l.source_id), 'unpaid_evidence_source_id', NULL);
  INSERT INTO public.tfai_proposal (company_id, id, kind, status, current_version_no, created_by, origin, origin_run_id)
  VALUES (p_run.company_id, v_id, d->>'kind', 'PROPOSED', 1, p_run.initiated_by, 'SKILL', p_run.id);
  INSERT INTO public.tfai_proposal_version (company_id, proposal_id, version_no, content, content_sha256, profile_version_no,
                                            profile_material_hash, created_by)
  VALUES (p_run.company_id, v_id, 1, v_content, encode(sha256(convert_to(v_content::text, 'UTF8')), 'hex'), prof.version_no,
          prof.material_hash, p_run.initiated_by);
  PERFORM public.tfai_audit('PROPOSAL_CREATED', 'proposal:' || v_id,
                            jsonb_build_object('kind', d->>'kind', 'version_no', 1, 'origin', 'SKILL', 'run_id', p_run.id));
  RETURN v_id;
END
$fn$;

-- FC-08.08 write result. Maintenance is refused by the call contract before this runs (no write of
-- any kind). Rechecks on the locked task; a terminal run never changes again.
CREATE FUNCTION public.tfai_tool_task_run_result(p jsonb) RETURNS jsonb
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
BEGIN
  PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
  SELECT * INTO r FROM public.tfai_task_run WHERE id = public.tfai_uuid(p->>'run_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO t FROM public.tfai_task WHERE id = r.task_id FOR UPDATE;
  SELECT * INTO r FROM public.tfai_task_run WHERE id = r.id;
  IF r.status <> 'RUNNING' OR t.current_run_id IS DISTINCT FROM r.id THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'epoch', '') !~ '^[0-9]{1,9}$' OR (p->>'epoch')::int <> t.epoch OR r.epoch <> t.epoch THEN
    RAISE EXCEPTION 'E-EPOCH-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_clock() >= r.lease_expires_at THEN  -- strict: at the boundary the run is ABANDONED
    PERFORM public.tfai_run_end(r.id, 'ABANDONED', NULL, 'LEASE_EXPIRED');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'ABANDONED', 'reason', 'LEASE_EXPIRED');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                  WHERE m.company_id = r.company_id AND m.user_id = r.initiated_by AND m.status = 'ACTIVE' AND u.is_active) THEN
    v_reason := 'INITIATOR';
  ELSIF public.tfai_ctx_user_id() <> r.initiated_by THEN
    RAISE EXCEPTION 'E-RUN-STALE' USING ERRCODE = 'TFA01';  -- only the initiating session relays a live run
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
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'REJECTED_STALE', 'reason', v_reason);
  END IF;
  IF p ? 'error' THEN  -- provider error: no partial result
    PERFORM public.tfai_run_end(r.id, 'FAILED',
      CASE WHEN p->>'error' = 'E-PROVIDER-UNAVAILABLE' THEN 'PROVIDER_UNAVAILABLE' ELSE 'PROVIDER_ERROR' END, 'PROVIDER');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'PROVIDER');
  END IF;
  IF NOT public.tfai_skill_output_valid(p->'output', r.item_map, cardinality(t.input_line_ids)) THEN
    PERFORM public.tfai_run_end(r.id, 'FAILED', 'SKILL_OUTPUT_INVALID', 'SCHEMA');
    RETURN jsonb_build_object('run_id', r.id, 'accepted', false, 'run_status', 'FAILED', 'reason', 'SKILL_OUTPUT_INVALID');
  END IF;
  FOR d IN SELECT * FROM jsonb_array_elements(p->'output'->'drafts') LOOP
    ids := ids || to_jsonb(public.tfai_skill_write_draft(r, d));
  END LOOP;
  UPDATE public.tfai_task_run SET response_sha256 = encode(sha256(convert_to((p->'output')::text, 'UTF8')), 'hex')
   WHERE id = r.id;
  PERFORM public.tfai_run_end(r.id, 'SUCCEEDED', NULL, NULL);
  RETURN jsonb_build_object('run_id', r.id, 'accepted', true, 'run_status', 'SUCCEEDED', 'proposals', ids);
END
$fn$;

-- task access applies stale-run recovery (FC-08.11), so it is a writing tool (refused in maintenance)
CREATE FUNCTION public.tfai_tool_task_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
BEGIN
  SELECT id INTO v_id FROM public.tfai_task WHERE id = public.tfai_uuid(p->>'task_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_task_recover(v_id);
  RETURN public.tfai_task_json(v_id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_task_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('tasks', coalesce(jsonb_agg(public.tfai_task_json(id) ORDER BY created_at DESC, id), '[]'))
    FROM (SELECT id, created_at FROM public.tfai_task ORDER BY created_at DESC LIMIT 200) x
$fn$;

-- ---------------------------------------------------------------- guards
CREATE FUNCTION public.tfai_skill_version_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.status <> OLD.status AND (OLD.status, NEW.status) NOT IN
     (('DRAFT', 'ACTIVE'), ('ACTIVE', 'SUPERSEDED'), ('DRAFT', 'WITHDRAWN')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.status = 'ACTIVE' AND OLD.status = 'DRAFT' AND NOT EXISTS (
       SELECT 1 FROM public.tfai_skill_activation a WHERE a.company_id = NEW.company_id AND a.skill_version_id = NEW.id
          AND a.spec_sha256 = NEW.spec_sha256) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- ACTIVE only with an Owner activation row
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_task_guard() RETURNS trigger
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
       ('RUNNING', 'PAUSED_FOR_HANDOFF')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_task_run_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF OLD.status <> 'RUNNING' THEN RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01'; END IF;  -- terminal is final
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_exception_task_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type = 'TASK' THEN
    PERFORM 1 FROM public.tfai_task WHERE company_id = NEW.company_id AND id = NEW.subject_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_clock', 'tfai_policy_current', 'tfai_text_set', 'tfai_skill_delta', 'tfai_task_json',
                'tfai_run_end', 'tfai_task_recover', 'tfai_skill_output_valid', 'tfai_tool_skill_template_list',
                'tfai_tool_skill_draft', 'tfai_tool_skill_delta', 'tfai_tool_skill_activate', 'tfai_tool_skill_list',
                'tfai_tool_provider_policy_set', 'tfai_tool_provider_policy_get', 'tfai_tool_task_create',
                'tfai_tool_task_run_start', 'tfai_skill_write_draft', 'tfai_tool_task_run_result', 'tfai_tool_task_get',
                'tfai_tool_task_list') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_skill_version_transition(), public.tfai_task_guard(), public.tfai_task_run_guard(),
  public.tfai_exception_task_subject() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_skill_version_transition(), public.tfai_task_guard(), public.tfai_task_run_guard(),
  public.tfai_exception_task_subject() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_skill_version_transition BEFORE UPDATE ON public.tfai_skill_version
  FOR EACH ROW EXECUTE FUNCTION public.tfai_skill_version_transition();
CREATE TRIGGER tfai_task_guard BEFORE UPDATE ON public.tfai_task
  FOR EACH ROW EXECUTE FUNCTION public.tfai_task_guard();
CREATE TRIGGER tfai_task_run_guard BEFORE UPDATE ON public.tfai_task_run
  FOR EACH ROW EXECUTE FUNCTION public.tfai_task_run_guard();
CREATE TRIGGER tfai_exception_task_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_task_subject();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_skill_version_transition(), public.tfai_task_guard(), public.tfai_task_run_guard(),
  public.tfai_exception_task_subject() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, description) VALUES
  ('skill_template_list', 'tfai_tool_skill_template_list', 'DENY_SKILL_READ', NULL, NULL, true, NULL,
   'Shipped Skill templates (hashed, no client content; disabled ones are listed as disabled).'),
  ('skill_draft', 'tfai_tool_skill_draft', 'DENY_SKILL_DRAFT', NULL, NULL, false, 'EDIT_DRAFT',
   'Draft a company Skill version from an enabled template, optionally narrowed (providers, budget, items).'),
  ('skill_delta', 'tfai_tool_skill_delta', 'DENY_SKILL_READ', 'skill_version', 'skill_version_id', true, NULL,
   'Exact permission delta against the current ACTIVE version and its hash (shown to the Owner).'),
  ('skill_activate', 'tfai_tool_skill_activate', 'DENY_SKILL_ACTIVATE', 'skill_version', 'skill_version_id', false,
   'ACTIVATE_SKILL', 'Owner: activate the version whose delta hash was shown; the previous version is superseded.'),
  ('skill_list', 'tfai_tool_skill_list', 'DENY_SKILL_READ', NULL, NULL, true, NULL, 'Company Skill versions.'),
  ('provider_policy_set', 'tfai_tool_provider_policy_set', 'DENY_PROVIDER_POLICY_SET', NULL, NULL, false, 'MANAGE_SETTINGS',
   'Owner: new provider policy version (providers, data categories, calls per task; paid use stays disabled).'),
  ('provider_policy_get', 'tfai_tool_provider_policy_get', 'DENY_PROVIDER_POLICY_READ', NULL, NULL, true, NULL,
   'Current provider policy (empty = AI disabled).'),
  ('task_create', 'tfai_tool_task_create', 'DENY_TASK_CREATE', NULL, NULL, false, 'RUN_ACTIVE_SKILL',
   'Create a task for an ACTIVE Skill over this company''s lines; budget from the policy.'),
  ('task_run_start', 'tfai_tool_task_run_start', 'DENY_TASK_RUN_START', 'task', 'task_id', false, 'RUN_ACTIVE_SKILL',
   'Start a run: policy, category and budget guards, one reserved call, 5-minute lease, masked request for the adapter.'),
  ('task_run_result', 'tfai_tool_task_run_result', 'DENY_TASK_RUN_RESULT', 'run', 'run_id', false, 'RUN_ACTIVE_SKILL',
   'Write a run result after every recheck; drafts only (PROPOSED); stale, expired or invalid results write nothing.'),
  ('task_get', 'tfai_tool_task_get', 'DENY_TASK_READ', 'task', 'task_id', false, NULL,
   'A task and its runs; access resolves an expired run as ABANDONED (no automatic retry).'),
  ('task_list', 'tfai_tool_task_list', 'DENY_TASK_READ', NULL, NULL, true, NULL, 'Tasks and runs (no recovery).');
