GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. a value against a schema (SKL-001, SKL-008)
-- The part of JSON Schema that the packages use. NULL when the value fits, else the place and the rule of the first problem.
CREATE FUNCTION public.tfai_schema_check(s jsonb, v jsonb, p_at text DEFAULT '$') RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
  x jsonb;
  r text;
  n int := 0;
  v_type text := CASE jsonb_typeof(v) WHEN 'number' THEN CASE WHEN (v #>> '{}')::numeric = trunc((v #>> '{}')::numeric) THEN 'integer' ELSE 'number' END ELSE jsonb_typeof(v) END;
  v_types jsonb := CASE jsonb_typeof(s -> 'type') WHEN 'array' THEN s -> 'type' WHEN 'string' THEN jsonb_build_array(s -> 'type') END;
BEGIN
  IF v IS NULL THEN RETURN p_at || ': missing'; END IF;
  IF v_types IS NOT NULL AND NOT (v_types ? v_type OR (v_type = 'integer' AND v_types ? 'number')) THEN RETURN p_at || ': type'; END IF;
  IF s ? 'enum' AND NOT s -> 'enum' @> jsonb_build_array(v) THEN RETURN p_at || ': enum'; END IF;
  IF v_type = 'string' THEN
    IF s ? 'pattern' AND (v #>> '{}') !~ (s ->> 'pattern') THEN RETURN p_at || ': pattern'; END IF;
    IF length(v #>> '{}') NOT BETWEEN coalesce((s ->> 'minLength')::int, 0) AND coalesce((s ->> 'maxLength')::int, 1000000) THEN RETURN p_at || ': length'; END IF;
  ELSIF v_type = 'array' THEN
    IF jsonb_array_length(v) NOT BETWEEN coalesce((s ->> 'minItems')::int, 0) AND coalesce((s ->> 'maxItems')::int, 100000) THEN RETURN p_at || ': items'; END IF;
    IF s ? 'items' THEN
      FOR x IN SELECT e FROM jsonb_array_elements(v) e LOOP
        r := public.tfai_schema_check(s -> 'items', x, p_at || '[' || n || ']');
        IF r IS NOT NULL THEN RETURN r; END IF;
        n := n + 1;
      END LOOP;
    END IF;
  ELSIF v_type = 'object' THEN
    FOR k IN SELECT e FROM jsonb_array_elements_text(coalesce(s -> 'required', '[]')) e LOOP
      IF NOT v ? k THEN RETURN p_at || '.' || k || ': missing'; END IF;
    END LOOP;
    FOR k, x IN SELECT e.key, e.value FROM jsonb_each(v) e LOOP
      IF s -> 'properties' ? k THEN
        r := public.tfai_schema_check(s -> 'properties' -> k, x, p_at || '.' || left(k, 60));
        IF r IS NOT NULL THEN RETURN r; END IF;
      ELSIF s -> 'additionalProperties' = 'false'::jsonb THEN
        RETURN p_at || '.' || left(k, 60) || ': unknown';
      END IF;
    END LOOP;
  END IF;
  RETURN NULL;
END
$fn$;

-- ---------------------------------------------------------------------------- 2. instructions as versions (FU-12, AI-033)
-- The lines of the temporary requirements (FU-38) are the instructions that change at run time. A line is never overwritten, so the
-- version is the number of the last line that this reader may see, and every earlier version can be read again.
CREATE FUNCTION public.tfai_instructions_version(p_company uuid) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(max(r.id), 0) FROM public.tfai_requirement r WHERE r.company_id IS NULL OR r.company_id = p_company
$fn$;

CREATE FUNCTION public.tfai_instructions_json(p_company uuid, p_version bigint) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('version', p_version, 'lines', coalesce(jsonb_agg(jsonb_build_object('requirement_no', r.requirement_no, 'revision', r.revision,
           'scope', CASE WHEN r.company_id IS NULL THEN 'ALL_COMPANIES' ELSE 'THIS_COMPANY' END, 'effect', r.effect, 'text', r.understanding, 'words', r.words, 'recorded_at', r.recorded_at)
           ORDER BY r.requirement_no) FILTER (WHERE r.state = 'ACTIVE'), '[]'::jsonb))
    FROM (SELECT DISTINCT ON (x.requirement_no) x.* FROM public.tfai_requirement x
           WHERE (x.company_id IS NULL OR x.company_id = p_company) AND x.id <= p_version ORDER BY x.requirement_no, x.revision DESC) r
$fn$;

-- What a line may not hold: a credential anywhere; data of a company in a line for all companies (S3R3-03, CX-07).
CREATE FUNCTION public.tfai_instructions_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text := concat_ws(E'\n', NEW.words, NEW.understanding, NEW.note);
BEGIN
  IF public.tfai_settings_credential(v) OR v ~* '\m(password|passwd|passcode|secret|api[ _-]?key|access[ _-]?token)\M *[:=] *[^ ]{4,}' THEN RAISE EXCEPTION 'E-INPUT-CREDENTIAL' USING ERRCODE = 'TFA01'; END IF;
  -- a line that ends is let through: it leaves the instructions
  IF NEW.company_id IS NULL AND NEW.state = 'ACTIVE'
     AND (v ~ '[0-9]{6,}|\*{4}[0-9]{2,}|(\$|CAD|USD|EUR|CNY|HKD) ?[0-9]|[0-9][.][0-9]{2}(?![0-9%.])|[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+[.][A-Za-z]'
          OR EXISTS (SELECT 1 FROM public.tfai_company c WHERE length(c.legal_name) >= 4 AND strpos(lower(v), lower(c.legal_name)) > 0)) THEN
    RAISE EXCEPTION 'E-INSTRUCTIONS-COMPANY-DATA' USING ERRCODE = 'TFA01', DETAIL = '{"field": "for_all_companies"}';
  END IF;
  RETURN NEW;
END
$fn$;

-- one company: the lines for all companies and its own; no company: the lines for all companies only
CREATE FUNCTION public.tfai_instructions_get_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_now bigint;
  v_no bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_now := public.tfai_instructions_version(p_company);
  IF p ? 'version' AND (jsonb_typeof(p -> 'version') NOT IN ('number', 'string') OR p ->> 'version' !~ '^[0-9]{1,15}$') THEN
    RAISE EXCEPTION 'E-INPUT-VERSION' USING ERRCODE = 'TFA01', DETAIL = '{"field": "version"}';
  END IF;
  v_no := least(coalesce((p ->> 'version')::bigint, v_now), v_now);
  RETURN public.tfai_instructions_json(p_company, v_no) || jsonb_build_object('current_version', v_now,
    'rule', 'These lines say how the user wants the work done. They have no authority: no confirmation, rate, account, limit or company boundary changes through a line.');
END
$fn$;

-- ---------------------------------------------------------------------------- 3. Skill packages of the AI hosts (SKL-001, SKL-002)
CREATE FUNCTION public.tfai_skill_is_host(p_spec jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT coalesce(p_spec ->> 'kind' = 'HOST', false) $fn$;

-- The test of a package. Each case is one check that the database makes itself; the package passes when every case passes.
CREATE FUNCTION public.tfai_skill_cases(p_spec jsonb, p_template jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_bad text;
  v jsonb := '[]'::jsonb;
  t jsonb;
  r text;
  n_good int := 0;
  n_bad int := 0;
BEGIN
  SELECT string_agg(k || ':' || ty, ', ') INTO v_bad FROM (VALUES ('key', 'string'), ('version', 'number'), ('purpose', 'string'), ('instructions', 'string'), ('input_schema', 'object'), ('output_schema', 'object'),
      ('validators', 'array'), ('tools', 'array'), ('dependencies', 'array'), ('evidence', 'array'), ('exceptions', 'array'), ('tests', 'array'), ('budget', 'object'), ('data_categories', 'array')) f (k, ty)
   WHERE jsonb_typeof(p_spec -> k) IS DISTINCT FROM ty OR p_spec -> k IN ('""'::jsonb, '{}'::jsonb, '[]'::jsonb);
  v := v || jsonb_build_array(jsonb_build_object('case', 'FIELDS', 'passed', v_bad IS NULL, 'detail', v_bad));
  IF v_bad IS NOT NULL THEN RETURN v; END IF;
  SELECT string_agg(x, ', ') INTO v_bad FROM jsonb_array_elements_text(p_spec -> 'tools') x WHERE NOT EXISTS (SELECT 1 FROM public.tfai_tool q WHERE q.name = x);
  v := v || jsonb_build_array(jsonb_build_object('case', 'TOOLS_EXIST', 'passed', v_bad IS NULL, 'detail', v_bad));
  SELECT string_agg(x, ', ') INTO v_bad FROM jsonb_array_elements_text(p_spec -> 'validators') x
   WHERE NOT EXISTS (SELECT 1 FROM pg_proc q WHERE q.pronamespace = 'public'::regnamespace AND q.proname = x);
  v := v || jsonb_build_array(jsonb_build_object('case', 'VALIDATORS_EXIST', 'passed', v_bad IS NULL, 'detail', v_bad));
  v_bad := CASE WHEN NOT p_template -> 'tools' @> (p_spec -> 'tools') THEN 'tools' WHEN NOT p_template -> 'data_categories' @> (p_spec -> 'data_categories') THEN 'data_categories'
                WHEN p_template -> 'validators' <> p_spec -> 'validators' THEN 'validators' WHEN p_template -> 'output_schema' <> p_spec -> 'output_schema' THEN 'output_schema' END;
  v := v || jsonb_build_array(jsonb_build_object('case', 'NOT_WIDER_THAN_RELEASE', 'passed', v_bad IS NULL, 'detail', v_bad));
  v_bad := CASE WHEN length(p_spec ->> 'instructions') > 12000 THEN 'length' WHEN public.tfai_settings_credential(p_spec::text) THEN 'credential' WHEN public.tfai_text_has_sin(p_spec::text) THEN 'private number' END;
  v := v || jsonb_build_array(jsonb_build_object('case', 'TEXT', 'passed', v_bad IS NULL, 'detail', v_bad));
  FOR t IN SELECT e FROM jsonb_array_elements(p_spec -> 'tests') e LOOP
    r := public.tfai_schema_check(p_spec -> 'output_schema', t -> 'output');
    IF t -> 'valid' = 'true'::jsonb THEN n_good := n_good + 1; ELSE n_bad := n_bad + 1; END IF;
    v := v || jsonb_build_array(jsonb_build_object('case', 'SAMPLE ' || left(coalesce(t ->> 'name', '?'), 80), 'passed', (r IS NULL) = (t -> 'valid' = 'true'::jsonb), 'detail', r));
  END LOOP;
  RETURN v || jsonb_build_array(jsonb_build_object('case', 'SAMPLES_BOTH_WAYS', 'passed', n_good > 0 AND n_bad > 0, 'detail', NULL));
END
$fn$;

CREATE FUNCTION public.tfai_skill_test_run(p_company uuid, p_user bigint, p_version uuid) RETURNS public.tfai_skill_test
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v public.tfai_skill_version;
  c jsonb;
  t public.tfai_skill_test;
BEGIN
  SELECT * INTO v FROM public.tfai_skill_version WHERE company_id = p_company AND id = p_version;
  IF NOT FOUND OR NOT public.tfai_skill_is_host(v.spec) THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "skill_version_id"}'; END IF;
  c := public.tfai_skill_cases(v.spec, (SELECT s.spec FROM public.tfai_skill_template s WHERE s.key = v.template_key));
  INSERT INTO public.tfai_skill_test (company_id, skill_version_id, spec_sha256, passed, cases, by_id, at)
  VALUES (p_company, v.id, v.spec_sha256, NOT EXISTS (SELECT 1 FROM jsonb_array_elements(c) x WHERE x -> 'passed' <> 'true'::jsonb), c, p_user, public.tfai_clock()) RETURNING * INTO t;
  PERFORM public.tfai_audit(p_company, p_user, 'SKILL_TESTED', 'skill_version:' || v.id, jsonb_build_object('key', v.skill_key, 'version_no', v.version_no, 'passed', t.passed, 'spec_sha256', v.spec_sha256));
  RETURN t;
END
$fn$;

CREATE FUNCTION public.tfai_skill_test_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE t public.tfai_skill_test;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_skill_test_run(p_company, p_user, public.tfai_uuid(p ->> 'skill_version_id'));
  RETURN jsonb_build_object('skill_version_id', t.skill_version_id, 'spec_sha256', t.spec_sha256, 'passed', t.passed, 'cases', t.cases, 'tested_at', t.at);
END
$fn$;

-- an act that only the user can do, in the web page
CREATE FUNCTION public.tfai_skill_user_only(p_company uuid, p_user bigint) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN RAISE EXCEPTION 'E-USER-ACTION-REQUIRED' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;

-- the last test at the exact content of a version
CREATE FUNCTION public.tfai_skill_tested(p_company uuid, p_version uuid, p_sha text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN coalesce((SELECT t.passed FROM public.tfai_skill_test t WHERE t.company_id = p_company AND t.skill_version_id = p_version AND t.spec_sha256 = p_sha ORDER BY t.id DESC LIMIT 1), false);
END
$fn$;

-- a new version of a package: the text, a smaller set of tools, more samples or a smaller budget. It starts as DRAFT, whoever wrote it.
CREATE FUNCTION public.tfai_skill_host_draft_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  tpl public.tfai_skill_template;
  s jsonb;
  v public.tfai_skill_version;
  k text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO tpl FROM public.tfai_skill_template WHERE key = p ->> 'template_key' AND enabled;
  s := tpl.spec;
  IF p ? 'instructions' THEN
    IF jsonb_typeof(p -> 'instructions') <> 'string' OR length(btrim(p ->> 'instructions')) NOT BETWEEN 1 AND 12000 THEN
      RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01', DETAIL = '{"field": "instructions"}'; END IF;
    s := jsonb_set(s, '{instructions}', to_jsonb(btrim(p ->> 'instructions')));
  END IF;
  FOREACH k IN ARRAY ARRAY['tools', 'tests', 'budget'] LOOP
    IF p ? k THEN
      IF jsonb_typeof(p -> k) <> jsonb_typeof(tpl.spec -> k) OR pg_column_size(p -> k) > 60000 THEN RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', k)::text; END IF;
      s := jsonb_set(s, ARRAY[k], CASE k WHEN 'tests' THEN (tpl.spec -> k) || (p -> k) WHEN 'budget' THEN (tpl.spec -> k) || (p -> k) ELSE p -> k END);
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM jsonb_each(s -> 'budget') b WHERE jsonb_typeof(b.value) <> 'number' OR NOT tpl.spec -> 'budget' ? b.key OR b.value #>> '{}' !~ '^[0-9]{1,5}$' OR (b.value #>> '{}')::int < 1
               OR (b.value #>> '{}')::int > (tpl.spec #>> ARRAY['budget', b.key])::int) THEN
    RAISE EXCEPTION 'E-SKILL-SPEC' USING ERRCODE = 'TFA01', DETAIL = '{"field": "budget"}';
  END IF;
  INSERT INTO public.tfai_skill_version (company_id, template_key, skill_key, version_no, spec, spec_sha256, status, created_by)
  VALUES (p_company, tpl.key, tpl.key, coalesce((SELECT max(x.version_no) FROM public.tfai_skill_version x WHERE x.company_id = p_company AND x.skill_key = tpl.key), 0) + 1, s,
          encode(sha256(convert_to(s::text, 'UTF8')), 'hex'), 'DRAFT', p_user) RETURNING * INTO v;
  PERFORM public.tfai_audit(p_company, p_user, 'SKILL_DRAFTED', 'skill_version:' || v.id, jsonb_build_object('key', v.skill_key, 'version_no', v.version_no));
  RETURN jsonb_build_object('skill_version_id', v.id, 'skill_key', v.skill_key, 'version_no', v.version_no, 'status', v.status, 'spec', v.spec, 'spec_sha256', v.spec_sha256);
END
$fn$;

-- ---------------------------------------------------------------------------- 4. the task: reading
-- the state as of now: a running task past its deadline has timed out, also before a write records it
CREATE FUNCTION public.tfai_work_late(t public.tfai_work_task) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT t.state = 'RUNNING' AND t.deadline_at <= public.tfai_clock() $fn$;

CREATE FUNCTION public.tfai_work_rules(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('reconciliation_rules', (public.tfai_recon_rules_current(p_company)).version_no, 'classification_rules', (public.tfai_class_rules_current(p_company)).version_no)
$fn$;

-- a source as the task pinned it: verified, the same bytes, and no later version of the same file
CREATE FUNCTION public.tfai_work_source_ok(p_company uuid, p_source uuid, p_sha text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_source AND s.integrity_state = 'VERIFIED' AND s.blob_sha256 = p_sha AND s.evidence_state <> 'UNSUPPORTED')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record n WHERE n.company_id = p_company AND n.related_source_id = p_source AND n.identity_state = 'CHANGED' AND n.integrity_state = 'VERIFIED')
$fn$;

-- the first pin that no longer holds, or NULL
CREATE FUNCTION public.tfai_work_pin_broken(t public.tfai_work_task) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN t.period_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = t.company_id AND f.id = t.period_id AND f.withdrawn_at IS NULL) THEN 'PERIOD_CHANGED'
    WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(t.pins -> 'sources') s WHERE NOT public.tfai_work_source_ok(t.company_id, (s ->> 'source_id')::uuid, s ->> 'sha256')) THEN 'SOURCE_CHANGED'
    WHEN t.pins -> 'rules' <> public.tfai_work_rules(t.company_id) THEN 'RULES_CHANGED' END
$fn$;

-- a record that can still be changed
CREATE FUNCTION public.tfai_work_open(p_company uuid, p_type text, p_id uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_type
    WHEN 'PROPOSAL' THEN EXISTS (SELECT 1 FROM public.tfai_proposal x WHERE x.company_id = p_company AND x.id = p_id AND x.status IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL'))
    WHEN 'EXTRACTION_RECORD' THEN EXISTS (SELECT 1 FROM public.tfai_extraction_record x JOIN public.tfai_extracted_value v ON v.company_id = x.company_id AND v.record_id = x.id
                                           WHERE x.company_id = p_company AND x.id = p_id AND x.state = 'ACTIVE' AND v.state IN ('EXTRACTED', 'VALIDATED'))
    WHEN 'WORKPAPER' THEN true
    WHEN 'WORKPAPER_LINE' THEN EXISTS (SELECT 1 FROM public.tfai_workpaper_line x WHERE x.company_id = p_company AND x.id = p_id AND x.tax_status IN ('DRAFT', 'CPA_CONFIRMATION_REQUIRED')
                                          AND NOT EXISTS (SELECT 1 FROM public.tfai_workpaper_line n WHERE n.company_id = p_company AND n.supersedes_id = x.id))
    ELSE false END
$fn$;

-- a record that later work may rest on: not withdrawn, not replaced, its source as it was
CREATE FUNCTION public.tfai_work_usable(p_company uuid, p_type text, p_id uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_type
    WHEN 'PROPOSAL' THEN EXISTS (SELECT 1 FROM public.tfai_proposal x WHERE x.company_id = p_company AND x.id = p_id AND x.status NOT IN ('REJECTED', 'WITHDRAWN')
                                    AND coalesce(public.tfai_dep_verdict(p_company, 'PROPOSAL', x.id, x.current_version_no) ->> 'code', '') <> 'E-DEP-STALE')
    WHEN 'EXTRACTION_RECORD' THEN EXISTS (SELECT 1 FROM public.tfai_extraction_record x JOIN public.tfai_source_record s ON s.company_id = x.company_id AND s.id = x.source_id
                                           WHERE x.company_id = p_company AND x.id = p_id AND x.state = 'ACTIVE' AND public.tfai_work_source_ok(p_company, s.id, s.blob_sha256))
    WHEN 'SUPPLIER_DOCUMENT' THEN EXISTS (SELECT 1 FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.id = p_id AND public.tfai_work_source_ok(p_company, x.source_id, x.source_sha256))
    WHEN 'WORKPAPER_LINE' THEN NOT EXISTS (SELECT 1 FROM public.tfai_workpaper_line n WHERE n.company_id = p_company AND n.supersedes_id = p_id)
    ELSE true END
$fn$;

CREATE FUNCTION public.tfai_work_skill_now(p_company uuid, p_version uuid) RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT a.id FROM public.tfai_skill_version a JOIN public.tfai_skill_version v ON v.company_id = a.company_id AND v.skill_key = a.skill_key AND v.id = p_version
                    WHERE a.company_id = p_company AND a.status = 'ACTIVE'), p_version)
$fn$;

-- the records of a task with their state; needs_check: look at the record again before using it
CREATE FUNCTION public.tfai_work_objects(t public.tfai_work_task) RETURNS TABLE (object_type text, object_id uuid, object_version integer, state text, open boolean, needs_check boolean, made_at_version integer)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT o.object_type, o.object_id, CASE WHEN o.object_type = 'PROPOSAL' THEN p.lock_version ELSE o.object_version END,
         CASE o.object_type WHEN 'PROPOSAL' THEN p.status WHEN 'EXTRACTION_RECORD' THEN CASE WHEN r.state <> 'ACTIVE' THEN 'SUPERSEDED' WHEN public.tfai_work_open(t.company_id, o.object_type, o.object_id) THEN 'UNCONFIRMED' ELSE 'CONFIRMED' END
           ELSE CASE WHEN public.tfai_work_open(t.company_id, o.object_type, o.object_id) THEN 'DRAFT' ELSE 'RECORDED' END END,
         public.tfai_work_open(t.company_id, o.object_type, o.object_id),
         -- nothing is left to check on a record that is closed and that nothing may rest on (rejected, withdrawn, replaced)
         t.state <> 'DONE' AND (o.needs_check OR o.checked_skill_version_id <> public.tfai_work_skill_now(t.company_id, o.checked_skill_version_id))
           AND (public.tfai_work_open(t.company_id, o.object_type, o.object_id) OR public.tfai_work_usable(t.company_id, o.object_type, o.object_id)), o.made_at_version
    FROM public.tfai_work_object o
    LEFT JOIN public.tfai_proposal p ON o.object_type = 'PROPOSAL' AND p.company_id = o.company_id AND p.id = o.object_id
    LEFT JOIN public.tfai_extraction_record r ON o.object_type = 'EXTRACTION_RECORD' AND r.company_id = o.company_id AND r.id = o.object_id
   WHERE o.company_id = t.company_id AND o.task_id = t.id
$fn$;

CREATE FUNCTION public.tfai_work_task_json(t public.tfai_work_task, p_full boolean) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('task_id', t.id, 'task_no', t.task_no, 'purpose', t.purpose, 'state', CASE WHEN public.tfai_work_late(t) THEN 'TIMED_OUT' ELSE t.state END, 'task_version', t.version,
           'host_label', t.host_label, 'deadline_at', t.deadline_at, 'question', t.question, 'outcome', t.outcome, 'skill', jsonb_build_object('skill_version_id', k.id, 'key', k.skill_key, 'version_no', k.version_no),
           'period', (SELECT jsonb_build_object('period_id', f.id, 'label', f.label, 'start_date', f.start_date, 'end_date', f.end_date) FROM public.tfai_fiscal_period f WHERE f.company_id = t.company_id AND f.id = t.period_id),
           'budget', jsonb_build_object('calls_used', t.calls_used, 'calls_max', t.calls_max, 'retries_used', t.retries_used, 'retries_max', t.retries_max, 'items', t.items_used, 'cost', coalesce(t.cost, 'not reported')),
           'created_at', t.created_at, 'started_at', t.started_at, 'ended_at', t.ended_at, 'checkpoint_no', t.checkpoint_no,
           'unknown_operations', (SELECT count(*) FROM public.tfai_work_operation o WHERE o.company_id = t.company_id AND o.task_id = t.id AND o.state = 'UNKNOWN'))
      || CASE WHEN NOT p_full THEN '{}'::jsonb ELSE jsonb_build_object(
           'company', (SELECT jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name) FROM public.tfai_company c WHERE c.id = t.company_id),
           'checkpoint', t.checkpoint, 'output', t.output,
           'sources', (SELECT coalesce(jsonb_agg(s || jsonb_build_object('file', r.original_filename, 'current', public.tfai_work_source_ok(t.company_id, r.id, s ->> 'sha256')) ORDER BY n), '[]'::jsonb)
                         FROM jsonb_array_elements(t.pins -> 'sources') WITH ORDINALITY q (s, n) JOIN public.tfai_source_record r ON r.company_id = t.company_id AND r.id = (s ->> 'source_id')::uuid),
           'pins', t.pins - 'sources', 'pin_changed', public.tfai_work_pin_broken(t), 'instructions_current_version', public.tfai_instructions_version(t.company_id),
           'records', (SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.made_at_version, o.object_id), '[]'::jsonb) FROM public.tfai_work_objects(t) o),
           'operations', (SELECT coalesce(jsonb_agg(jsonb_build_object('key', o.key, 'what', o.what, 'record_id', o.object_id, 'depends_on', to_jsonb(o.depends_on), 'state', o.state, 'attempts', o.attempts, 'result', o.result,
                                    'evidence', o.evidence, 'registered_at', o.registered_at, 'changed_at', o.changed_at) ORDER BY o.registered_at, o.key), '[]'::jsonb) FROM public.tfai_work_operation o WHERE o.company_id = t.company_id AND o.task_id = t.id),
           'open_exceptions', (SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', x.id, 'code', x.code, 'risk', x.risk, 'about', x.subject_type) ORDER BY x.raised_at, x.id), '[]'::jsonb) FROM public.tfai_exception x
                                WHERE x.company_id = t.company_id AND x.resolved_at IS NULL AND (x.subject_id IN (SELECT o.object_id FROM public.tfai_work_object o WHERE o.company_id = t.company_id AND o.task_id = t.id)
                                   OR x.subject_id IN (SELECT (s ->> 'source_id')::uuid FROM jsonb_array_elements(t.pins -> 'sources') s))),
           'history', (SELECT coalesce(jsonb_agg(jsonb_build_object('no', c.no, 'event', c.event, 'task_version', c.task_version, 'host_label', c.host_label, 'channel', c.channel, 'at', c.at) ORDER BY c.no), '[]'::jsonb)
                         FROM (SELECT * FROM public.tfai_work_checkpoint h WHERE h.company_id = t.company_id AND h.task_id = t.id ORDER BY h.no DESC LIMIT 50) c),
           'skill_package', jsonb_build_object('instructions', k.spec -> 'instructions', 'input_schema', k.spec -> 'input_schema', 'output_schema', k.spec -> 'output_schema', 'tools', k.spec -> 'tools', 'exceptions', k.spec -> 'exceptions')) END
    FROM public.tfai_skill_version k WHERE k.company_id = t.company_id AND k.id = t.skill_version_id
$fn$;

-- ---------------------------------------------------------------------------- 5. the task: changes
CREATE FUNCTION public.tfai_work_host(p jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF coalesce(p ->> 'host_label', '') !~ '^[A-Za-z][A-Za-z0-9 ._-]{0,39}$' THEN RAISE EXCEPTION 'E-INPUT-HOST' USING ERRCODE = 'TFA01', DETAIL = '{"field": "host_label"}'; END IF;
  RETURN p ->> 'host_label';
END
$fn$;

-- the connection of this call; none in a test or an operator session
CREATE FUNCTION public.tfai_work_connection() RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT nullif(current_setting('app.connection_id', true), '')::uuid $fn$;

-- who is writing: the name this connection gave to the task before, else the name it sends now
CREATE FUNCTION public.tfai_work_writer(t public.tfai_work_task, p jsonb) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(left(p ->> 'host_label', 40), (SELECT c.host_label FROM public.tfai_work_checkpoint c WHERE c.company_id = t.company_id AND c.task_id = t.id AND c.connection_id = public.tfai_work_connection()
                                                    AND c.host_label IS NOT NULL AND c.event IN ('STARTED', 'SWITCHED', 'CHECKPOINT') ORDER BY c.no DESC LIMIT 1), 'not known')
$fn$;

-- A refusal of the write control. It is an answer, not an error of the transaction, so its record in the audit trail stays.
CREATE FUNCTION public.tfai_work_refusal(p_company uuid, p_user bigint, t public.tfai_work_task, p_tool text, p jsonb, p_code text, p_reason text, p_more jsonb DEFAULT '{}'::jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_audit(p_company, p_user, 'TASK_STALE_REJECTED', 'task:' || coalesce(t.id::text, 'none'), jsonb_strip_nulls(jsonb_build_object('code', p_code, 'reason', p_reason, 'tool', p_tool,
    'task_version', t.version, 'sent_version', left(p ->> 'task_version', 12), 'host_label', CASE WHEN t.id IS NOT NULL THEN public.tfai_work_writer(t, p) END)));
  RETURN jsonb_build_object('ok', false, 'code', p_code, 'result', p_code, 'reason', p_reason) || p_more
      || CASE WHEN t.id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('task_id', t.id) END;
END
$fn$;

CREATE FUNCTION public.tfai_work_mark(t public.tfai_work_task, p_user bigint, p_event text, p_content jsonb) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  INSERT INTO public.tfai_work_checkpoint (company_id, task_id, no, event, task_version, host_label, channel, connection_id, content, by_id, at)
  VALUES (t.company_id, t.id, t.checkpoint_no, p_event, t.version, t.host_label, coalesce(public.tfai_call_kind(), 'DIRECT'), public.tfai_work_connection(), p_content, p_user, public.tfai_clock())
$fn$;

-- CX-04: a request worked out before this moment names an old version of every record that is still open
CREATE FUNCTION public.tfai_work_bump(t public.tfai_work_task, p_detach boolean) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE o record;
BEGIN
  FOR o IN SELECT x.object_type, x.object_id FROM public.tfai_work_object x WHERE x.company_id = t.company_id AND x.task_id = t.id ORDER BY x.object_id LOOP
    IF o.object_type = 'PROPOSAL' THEN
      UPDATE public.tfai_proposal SET lock_version = lock_version + 1 WHERE company_id = t.company_id AND id = o.object_id AND status IN ('PROPOSED', 'VALIDATED', 'PENDING_APPROVAL');
    ELSIF public.tfai_work_open(t.company_id, o.object_type, o.object_id) THEN
      UPDATE public.tfai_work_object SET object_version = object_version + 1 WHERE company_id = t.company_id AND object_id = o.object_id;
    END IF;
    UPDATE public.tfai_work_object SET detached_task_version = CASE WHEN p_detach THEN t.version END, needs_check = needs_check OR NOT p_detach WHERE company_id = t.company_id AND object_id = o.object_id;
  END LOOP;
END
$fn$;

-- the end of a task, or a change of hands: one more version, a checkpoint, and the open records one version on
CREATE FUNCTION public.tfai_work_turn(t public.tfai_work_task, p_user bigint, p_event text, p_content jsonb) RETURNS public.tfai_work_task
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE n public.tfai_work_task;
BEGIN
  UPDATE public.tfai_work_task SET version = t.version + 1, checkpoint_no = checkpoint_no + 1, state = t.state, host_label = t.host_label, deadline_at = t.deadline_at, question = t.question, outcome = t.outcome,
         output = t.output, cost = t.cost, pins = t.pins, checkpoint = t.checkpoint, retries_used = t.retries_used, started_at = t.started_at,
         ended_at = CASE WHEN t.state IN ('CANCELLED', 'TIMED_OUT', 'DONE') THEN coalesce(t.ended_at, public.tfai_clock()) END
   WHERE company_id = t.company_id AND id = t.id RETURNING * INTO n;
  PERFORM public.tfai_work_mark(n, p_user, p_event, p_content);
  IF p_event IN ('CANCELLED', 'TIMED_OUT', 'DONE') THEN PERFORM public.tfai_work_bump(n, true); ELSIF p_event IN ('SWITCHED', 'RESTARTED') THEN PERFORM public.tfai_work_bump(n, false); END IF;
  PERFORM public.tfai_audit(n.company_id, p_user, 'WORK_TASK_' || p_event, 'task:' || n.id, jsonb_strip_nulls(jsonb_build_object('task_no', n.task_no, 'task_version', n.version, 'checkpoint_no', n.checkpoint_no,
    'host_label', n.host_label, 'outcome', left(n.outcome, 200)) || (p_content - ARRAY['checkpoint', 'output'])));
  RETURN n;
END
$fn$;

-- lock a task and record the time-out that has come meanwhile
CREATE FUNCTION public.tfai_work_lock(p_company uuid, p_user bigint, p_id uuid, OUT t public.tfai_work_task, OUT late boolean)
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  SELECT * INTO t FROM public.tfai_work_task WHERE company_id = p_company AND id = p_id FOR UPDATE;
  late := t.id IS NOT NULL AND public.tfai_work_late(t);
  IF late THEN
    t.state := 'TIMED_OUT';
    t := public.tfai_work_turn(t, p_user, 'TIMED_OUT', '{}'::jsonb);
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_work_pins(p_company uuid, p_sources uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', s.id, 'sha256', s.blob_sha256) ORDER BY n), '[]'::jsonb) INTO v
    FROM unnest(p_sources) WITH ORDINALITY u (id, n) JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = u.id AND public.tfai_work_source_ok(p_company, s.id, s.blob_sha256);
  IF jsonb_array_length(v) <> cardinality(p_sources) THEN RAISE EXCEPTION 'E-TASK-SOURCE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "source_ids", "reason": "NOT_CURRENT"}'; END IF;
  RETURN jsonb_build_object('sources', v, 'rules', public.tfai_work_rules(p_company), 'instructions_version', public.tfai_instructions_version(p_company));
END
$fn$;

-- a list of record ids from the caller
CREATE FUNCTION public.tfai_work_ids(p jsonb, p_key text, p_max int) RETURNS uuid[]
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT p ? p_key THEN RETURN '{}'; END IF;
  IF jsonb_typeof(p -> p_key) <> 'array' OR jsonb_array_length(p -> p_key) > p_max
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> p_key) x WHERE jsonb_typeof(x) <> 'string' OR x #>> '{}' !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') THEN
    RAISE EXCEPTION 'E-INPUT-ITEMS' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', p_key, 'max', p_max)::text;
  END IF;
  RETURN ARRAY(SELECT DISTINCT x::uuid FROM jsonb_array_elements_text(p -> p_key) x);
END
$fn$;

CREATE FUNCTION public.tfai_work_create_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k public.tfai_skill_version;
  t public.tfai_work_task;
  f public.tfai_fiscal_period;
  v_ids uuid[] := public.tfai_work_ids(p, 'source_ids', 200);
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t.purpose := public.tfai_note_text(p, 'purpose', 500);
  SELECT * INTO k FROM public.tfai_skill_version x WHERE x.company_id = p_company AND public.tfai_skill_is_host(x.spec) AND x.status = 'ACTIVE'
     AND CASE WHEN p ? 'skill_version_id' THEN x.id = public.tfai_uuid(p ->> 'skill_version_id') ELSE x.skill_key = p ->> 'skill_key' END;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-SKILL-INACTIVE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "skill_key"}'; END IF;
  IF p ? 'period_id' THEN
    SELECT * INTO f FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'period_id') AND x.withdrawn_at IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "period_id"}'; END IF;
  END IF;
  t.minutes := (k.spec #>> '{budget,minutes}')::int;
  IF p ? 'minutes' THEN
    IF coalesce(p ->> 'minutes', '') !~ '^[0-9]{1,4}$' OR (p ->> 'minutes')::int NOT BETWEEN 5 AND 1440 THEN RAISE EXCEPTION 'E-INPUT-MINUTES' USING ERRCODE = 'TFA01', DETAIL = '{"field": "minutes", "min": 5, "max": 1440}'; END IF;
    t.minutes := (p ->> 'minutes')::int;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-work-task:' || p_company, 0));  -- numbers without a double
  INSERT INTO public.tfai_work_task (company_id, task_no, purpose, period_id, skill_version_id, state, minutes, pins, checkpoint_no, calls_max, retries_max, created_by_id, created_at)
  VALUES (p_company, coalesce((SELECT max(x.task_no) FROM public.tfai_work_task x WHERE x.company_id = p_company), 0) + 1, t.purpose, f.id, k.id, 'OPEN', t.minutes, public.tfai_work_pins(p_company, v_ids), 1,
          (k.spec #>> '{budget,calls}')::int, (k.spec #>> '{budget,retries}')::int, p_user, public.tfai_clock()) RETURNING * INTO t;
  PERFORM public.tfai_work_mark(t, p_user, 'CREATED', '{}'::jsonb);
  PERFORM public.tfai_audit(p_company, p_user, 'WORK_TASK_CREATED', 'task:' || t.id, jsonb_build_object('task_no', t.task_no, 'skill', k.skill_key, 'version_no', k.version_no, 'sources', cardinality(v_ids)));
  RETURN public.tfai_work_task_json(t, true);
END
$fn$;

CREATE FUNCTION public.tfai_work_is(p_company uuid, p_id text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN EXISTS (SELECT 1 FROM public.tfai_work_task t WHERE t.company_id = p_company AND t.id = public.tfai_uuid(p_id));
END
$fn$;

CREATE FUNCTION public.tfai_work_get_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE l record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  l := public.tfai_work_lock(p_company, p_user, public.tfai_uuid(p ->> 'task_id'));
  IF (l.t).id IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_work_task_json(l.t, true) || jsonb_build_object('instructions', public.tfai_instructions_json(p_company, ((l.t).pins ->> 'instructions_version')::bigint) -> 'lines');
END
$fn$;

CREATE FUNCTION public.tfai_work_list_do(p_company uuid, p_user bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN (SELECT coalesce(jsonb_agg(public.tfai_work_task_json(x::public.tfai_work_task, false) ORDER BY x.task_no DESC), '[]'::jsonb)
            FROM (SELECT * FROM public.tfai_work_task t WHERE t.company_id = p_company ORDER BY t.task_no DESC LIMIT 200) x);
END
$fn$;

-- The checks that every change of a task by name shares. An AI host names the version it read; the user's own page does not need to.
CREATE FUNCTION public.tfai_work_step(p_company uuid, p_user bigint, p_tool text, p jsonb, p_states text[], OUT t public.tfai_work_task, OUT answer jsonb)
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE l record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  l := public.tfai_work_lock(p_company, p_user, public.tfai_uuid(p ->> 'task_id'));
  t := l.t;
  IF t.id IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF l.late AND NOT 'TIMED_OUT' = ANY (p_states) THEN answer := public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', 'TIMED_OUT'); RETURN; END IF;
  IF p_tool = 'task_checkpoint' AND t.state = 'WAITING_OPERATOR' THEN answer := public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-WAITING', 'WAITING_OPERATOR'); RETURN; END IF;
  IF NOT t.state = ANY (p_states) THEN answer := public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', t.state); RETURN; END IF;
  IF p ? 'task_version' OR public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN
    IF NOT p ? 'task_version' THEN answer := public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-CONTEXT-REQUIRED', 'TASK_VERSION'); RETURN; END IF;
    -- a task that has just timed out is one version on; the version before it is what the caller could have read
    IF (p ->> 'task_version') IS DISTINCT FROM t.version::text AND NOT (l.late AND (p ->> 'task_version') IS NOT DISTINCT FROM (t.version - 1)::text) THEN
      answer := public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', 'VERSION'); END IF;
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_work_start_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  t public.tfai_work_task;
  v_broken text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  s := public.tfai_work_step(p_company, p_user, 'task_run_start', p, ARRAY['OPEN']);
  IF s.answer IS NOT NULL THEN RETURN s.answer; END IF;
  t := s.t;
  t.host_label := public.tfai_work_host(p);
  v_broken := public.tfai_work_pin_broken(t);
  IF v_broken IS NOT NULL THEN RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_run_start', p, 'E-TASK-STALE', v_broken); END IF;
  t.state := 'RUNNING';
  t.deadline_at := public.tfai_clock() + make_interval(mins => t.minutes);
  t.started_at := coalesce(t.started_at, public.tfai_clock());
  t.pins := t.pins || jsonb_build_object('instructions_version', public.tfai_instructions_version(p_company));  -- AI-023: a run keeps the version it began with
  t := public.tfai_work_turn(t, p_user, 'STARTED', '{}'::jsonb);
  RETURN public.tfai_work_task_json(t, true) || jsonb_build_object('instructions', public.tfai_instructions_json(p_company, (t.pins ->> 'instructions_version')::bigint) -> 'lines');
END
$fn$;

CREATE FUNCTION public.tfai_work_switch_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  t public.tfai_work_task;
  v_from text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  s := public.tfai_work_step(p_company, p_user, 'task_switch_provider', p, ARRAY['OPEN', 'RUNNING']);
  IF s.answer IS NOT NULL THEN RETURN s.answer; END IF;
  t := s.t;
  v_from := t.host_label;
  t.host_label := public.tfai_work_host(p);
  t.state := 'RUNNING';
  t.started_at := coalesce(t.started_at, public.tfai_clock());
  t.deadline_at := public.tfai_clock() + make_interval(mins => t.minutes);
  t := public.tfai_work_turn(t, p_user, 'SWITCHED', jsonb_strip_nulls(jsonb_build_object('from_host', v_from)));  -- the pins, the counters and the checkpoint stay
  RETURN public.tfai_work_task_json(t, true) || jsonb_build_object('instructions', public.tfai_instructions_json(p_company, (t.pins ->> 'instructions_version')::bigint) -> 'lines');
END
$fn$;

CREATE FUNCTION public.tfai_work_cancel_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  t public.tfai_work_task;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  s := public.tfai_work_step(p_company, p_user, 'task_cancel', p, ARRAY['OPEN', 'RUNNING', 'WAITING_OPERATOR']);
  IF s.answer IS NOT NULL THEN RETURN s.answer; END IF;
  t := s.t;
  t.outcome := public.tfai_note_text(p, 'reason', 500, true);
  t.state := 'CANCELLED';
  t.question := NULL;
  t := public.tfai_work_turn(t, p_user, 'CANCELLED', '{}'::jsonb);  -- first: the answer shows the records as they are after it
  RETURN public.tfai_work_task_json(t, true);
END
$fn$;

-- From WAITING_OPERATOR with the answer of the user: the work goes on. From any other state but DONE and OPEN: another attempt, which counts.
-- The sources and rules are pinned again as they are now, and the open records have to be looked at again.
CREATE FUNCTION public.tfai_work_restart_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  t public.tfai_work_task;
  v_ids uuid[];
  c jsonb := '{}'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  s := public.tfai_work_step(p_company, p_user, 'task_restart', p, ARRAY['RUNNING', 'WAITING_OPERATOR', 'CANCELLED', 'TIMED_OUT']);
  IF s.answer IS NOT NULL THEN RETURN s.answer; END IF;
  t := s.t;
  IF t.state = 'WAITING_OPERATOR' THEN
    c := jsonb_build_object('question', t.question, 'answer', public.tfai_note_text(p, 'answer', 2000));
    t.checkpoint := t.checkpoint || jsonb_build_object('answers', coalesce(t.checkpoint -> 'answers', '[]'::jsonb) || jsonb_build_array(c));
  ELSE
    IF t.retries_used >= t.retries_max THEN RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_restart', p, 'E-BUDGET', 'RETRIES'); END IF;
    t.retries_used := t.retries_used + 1;
  END IF;
  v_ids := CASE WHEN p ? 'source_ids' THEN public.tfai_work_ids(p, 'source_ids', 200) ELSE ARRAY(SELECT (x ->> 'source_id')::uuid FROM jsonb_array_elements(t.pins -> 'sources') WITH ORDINALITY q (x, n) ORDER BY n) END;
  t.pins := public.tfai_work_pins(p_company, v_ids);
  t.state := 'OPEN';
  t.question := NULL;
  t.outcome := NULL;
  t.deadline_at := NULL;
  t.ended_at := NULL;
  t := public.tfai_work_turn(t, p_user, 'RESTARTED', c);
  RETURN public.tfai_work_task_json(t, true);
END
$fn$;

-- the parts a checkpoint always has: a list of short texts, which may be empty
CREATE FUNCTION public.tfai_work_checkpoint_text(p jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
  x jsonb;
  r jsonb := '{}'::jsonb;
  v jsonb;
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'E-CHECKPOINT-FIELD' USING ERRCODE = 'TFA01', DETAIL = '{"field": "checkpoint"}'; END IF;
  FOREACH k IN ARRAY ARRAY['done', 'pending', 'assumptions', 'unconfirmed', 'open_issues', 'evidence'] LOOP
    IF jsonb_typeof(p -> k) IS DISTINCT FROM 'array' OR jsonb_array_length(p -> k) > 200 THEN RAISE EXCEPTION 'E-CHECKPOINT-FIELD' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', k)::text; END IF;
    v := '[]'::jsonb;
    FOR x IN SELECT e FROM jsonb_array_elements(p -> k) e LOOP
      v := v || jsonb_build_array(public.tfai_note_text(jsonb_build_object(k, x), k, 1000));
    END LOOP;
    r := r || jsonb_build_object(k, v);
  END LOOP;
  SELECT e INTO k FROM jsonb_object_keys(p) e WHERE NOT r ? e LIMIT 1;
  IF k IS NOT NULL THEN RAISE EXCEPTION 'E-CHECKPOINT-FIELD' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', left(k, 60))::text; END IF;
  RETURN r;
END
$fn$;

CREATE FUNCTION public.tfai_work_checkpoint_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  t public.tfai_work_task;
  c jsonb;
  v_to text := coalesce(p ->> 'state', 'RUNNING');
  v_ids uuid[] := public.tfai_work_ids(p, 'checked_records', 500);
  v_bad jsonb;
  v_path text;
  v_broken text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  s := public.tfai_work_step(p_company, p_user, 'task_checkpoint', p, ARRAY['RUNNING']);
  IF s.answer IS NOT NULL THEN RETURN s.answer; END IF;
  t := s.t;
  IF v_to NOT IN ('RUNNING', 'WAITING_OPERATOR', 'DONE') THEN RAISE EXCEPTION 'E-INPUT-STATE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "state", "allowed": ["RUNNING", "WAITING_OPERATOR", "DONE"]}'; END IF;
  c := public.tfai_work_checkpoint_text(p -> 'checkpoint');
  t.cost := coalesce(left(public.tfai_note_text(p, 'cost', 40, true), 40), t.cost);
  t.checkpoint := t.checkpoint || c;
  t.deadline_at := public.tfai_clock() + make_interval(mins => t.minutes);
  v_broken := public.tfai_work_pin_broken(t);
  IF v_broken IS NOT NULL AND v_to = 'DONE' THEN RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_checkpoint', p, 'E-TASK-STALE', v_broken); END IF;
  -- the records the host has looked at again; one that may no longer be used stays marked (AI-014, AI-023)
  SELECT jsonb_agg(u.id) INTO v_bad FROM unnest(v_ids) u (id) LEFT JOIN public.tfai_work_object o ON o.company_id = p_company AND o.task_id = t.id AND o.object_id = u.id
   WHERE o.object_id IS NULL OR NOT public.tfai_work_usable(p_company, o.object_type, o.object_id);
  IF v_bad IS NOT NULL THEN RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_checkpoint', p, 'E-DEP-STALE', 'RECORD_NOT_USABLE', jsonb_build_object('items', v_bad)); END IF;
  UPDATE public.tfai_work_object o SET needs_check = false, checked_skill_version_id = public.tfai_work_skill_now(p_company, o.checked_skill_version_id) WHERE o.company_id = p_company AND o.task_id = t.id AND o.object_id = ANY (v_ids);
  IF v_to = 'WAITING_OPERATOR' THEN
    t.question := public.tfai_note_text(p, 'question', 2000);
    t.state := v_to;
  ELSIF v_to = 'DONE' THEN
    IF EXISTS (SELECT 1 FROM public.tfai_work_operation o WHERE o.company_id = p_company AND o.task_id = t.id AND o.state IN ('UNKNOWN', 'PENDING')) THEN
      RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_checkpoint', p, 'E-OPERATION-UNKNOWN', 'OPERATION_OPEN'); END IF;
    SELECT jsonb_agg(o.object_id) INTO v_bad FROM public.tfai_work_objects(t) o WHERE o.needs_check;
    IF v_bad IS NOT NULL THEN RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_checkpoint', p, 'E-DEP-STALE', 'CHECK_NEEDED', jsonb_build_object('items', v_bad)); END IF;
    t.outcome := public.tfai_note_text(p, 'outcome', 2000);
    v_path := public.tfai_schema_check((SELECT k.spec -> 'output_schema' FROM public.tfai_skill_version k WHERE k.company_id = p_company AND k.id = t.skill_version_id), p -> 'output');
    IF v_path IS NOT NULL THEN PERFORM public.tfai_refuse('E-SKILL-OUTPUT', jsonb_build_object('field', left(v_path, 60))); END IF;
    IF public.tfai_text_has_sin((p -> 'output')::text) THEN PERFORM public.tfai_refuse('E-INPUT-PRIVATE', '{"field": "output"}'::jsonb); END IF;
    t.output := p -> 'output';
    t.state := v_to;
  END IF;
  t := public.tfai_work_turn(t, p_user, CASE v_to WHEN 'RUNNING' THEN 'CHECKPOINT' WHEN 'WAITING_OPERATOR' THEN 'WAITING' ELSE 'DONE' END, jsonb_build_object('checkpoint', c));
  RETURN public.tfai_work_task_json(t, false) || jsonb_build_object('records', (SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.made_at_version, o.object_id), '[]'::jsonb) FROM public.tfai_work_objects(t) o), 'pin_changed', v_broken);
END
$fn$;

-- AI-030, AI-031: announce a step outside this system before doing it, then say how it ended.
-- proceed is true once per key. An unknown outcome blocks what depends on it until someone has looked and says what happened.
CREATE FUNCTION public.tfai_work_operation_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l record;
  s record;
  t public.tfai_work_task;
  o public.tfai_work_operation;
  v_to text := p ->> 'state';
  v_go boolean := false;
  v_wait text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF coalesce(p ->> 'key', '') !~ '^[A-Za-z0-9._:-]{8,80}$' THEN RAISE EXCEPTION 'E-INPUT-KEY' USING ERRCODE = 'TFA01', DETAIL = '{"field": "key"}'; END IF;
  IF coalesce(v_to, 'PENDING') NOT IN ('PENDING', 'DONE', 'FAILED', 'UNKNOWN') THEN RAISE EXCEPTION 'E-INPUT-STATE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "state", "allowed": ["PENDING", "DONE", "FAILED", "UNKNOWN"]}'; END IF;
  l := public.tfai_work_lock(p_company, p_user, public.tfai_uuid(p ->> 'task_id'));
  t := l.t;
  IF t.id IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO o FROM public.tfai_work_operation x WHERE x.company_id = p_company AND x.task_id = t.id AND x.key = p ->> 'key';
  IF o.key IS NULL OR (coalesce(v_to, 'PENDING') = 'PENDING' AND o.state = 'FAILED') THEN
    -- a new step, or another attempt at one that failed: only the host that has the task now
    IF coalesce(v_to, 'PENDING') <> 'PENDING' THEN RAISE EXCEPTION 'E-OPERATION-STATE' USING ERRCODE = 'TFA01', DETAIL = '{"field": "state", "allowed": ["PENDING"]}'; END IF;
    s := public.tfai_work_step(p_company, p_user, 'task_operation', p, ARRAY['RUNNING']);
    IF s.answer IS NOT NULL THEN RETURN s.answer; END IF;
    t := s.t;
    IF o.key IS NOT NULL AND t.retries_used >= t.retries_max THEN RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_operation', p, 'E-BUDGET', 'RETRIES'); END IF;
    SELECT x INTO v_wait FROM jsonb_array_elements_text(CASE WHEN o.key IS NOT NULL THEN to_jsonb(o.depends_on) WHEN jsonb_typeof(p -> 'depends_on') = 'array' THEN p -> 'depends_on' ELSE '[]'::jsonb END) x
     WHERE NOT EXISTS (SELECT 1 FROM public.tfai_work_operation q WHERE q.company_id = p_company AND q.task_id = t.id AND q.key = x AND q.state = 'DONE') LIMIT 1;
    IF v_wait IS NOT NULL OR EXISTS (SELECT 1 FROM public.tfai_work_operation q WHERE q.company_id = p_company AND q.state = 'UNKNOWN' AND q.object_id = public.tfai_uuid(coalesce(p ->> 'record_id', o.object_id::text))) THEN
      RETURN public.tfai_work_refusal(p_company, p_user, t, 'task_operation', p, 'E-OPERATION-UNKNOWN', 'DEPENDS_ON', jsonb_build_object('key', left(v_wait, 80))); END IF;
    IF o.key IS NULL THEN
      INSERT INTO public.tfai_work_operation (company_id, task_id, key, what, object_id, depends_on, state, registered_at, changed_at, changed_by_id)
      VALUES (p_company, t.id, p ->> 'key', public.tfai_note_text(p, 'what', 500), public.tfai_uuid(p ->> 'record_id'),
              CASE WHEN jsonb_typeof(p -> 'depends_on') = 'array' THEN ARRAY(SELECT left(x, 80) FROM jsonb_array_elements_text(p -> 'depends_on') x) ELSE '{}' END,
              'PENDING', public.tfai_clock(), public.tfai_clock(), p_user) RETURNING * INTO o;
    ELSE
      UPDATE public.tfai_work_task SET retries_used = retries_used + 1 WHERE company_id = p_company AND id = t.id;
      UPDATE public.tfai_work_operation SET state = 'PENDING', attempts = attempts + 1, changed_at = public.tfai_clock(), changed_by_id = p_user WHERE company_id = p_company AND task_id = t.id AND key = o.key RETURNING * INTO o;
    END IF;
    v_go := true;
  ELSIF v_to IN ('DONE', 'FAILED', 'UNKNOWN') AND v_to <> o.state THEN
    -- how a step ended is a fact: it is taken also after the task was stopped or changed hands
    IF o.state NOT IN ('PENDING', 'UNKNOWN') THEN RAISE EXCEPTION 'E-OPERATION-STATE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', 'state', 'reason', o.state)::text; END IF;
    UPDATE public.tfai_work_operation SET state = v_to, result = public.tfai_note_text(p, 'result', 1000, true),
           evidence = CASE WHEN o.state = 'UNKNOWN' THEN public.tfai_note_text(p, 'evidence', 1000) ELSE public.tfai_note_text(p, 'evidence', 1000, true) END,  -- what was looked at to know it
           changed_at = public.tfai_clock(), changed_by_id = p_user WHERE company_id = p_company AND task_id = t.id AND key = o.key RETURNING * INTO o;
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'WORK_OPERATION', 'task:' || t.id, jsonb_build_object('key', o.key, 'state', o.state, 'attempts', o.attempts, 'proceed', v_go));
  RETURN jsonb_build_object('task_id', t.id, 'task_version', t.version, 'proceed', v_go, 'operation', jsonb_build_object('key', o.key, 'what', o.what, 'state', o.state, 'attempts', o.attempts, 'result', o.result,
    'evidence', o.evidence, 'record_id', o.object_id, 'depends_on', to_jsonb(o.depends_on)));
END
$fn$;

-- ---------------------------------------------------------------------------- 6. the write control of every other tool
-- Which parts of a call are about the task and not about the tool. extraction_submit had a task_id of its own (R0 run): it keeps it.
CREATE FUNCTION public.tfai_work_keys(p_company uuid, p_tool text, p jsonb) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF p_tool LIKE 'task\_%' OR EXISTS (SELECT 1 FROM public.tfai_tool t WHERE t.name = p_tool AND (t.locks_company OR NOT t.needs_company)) THEN RETURN '{}'; END IF;
  RETURN ARRAY(SELECT k FROM unnest(ARRAY['task_id', 'task_version', 'idempotency_key', 'object_version', 'host_label']) k
                WHERE p ? k AND NOT (k = 'task_id' AND p_tool = 'extraction_submit' AND NOT public.tfai_work_is(p_company, p ->> 'task_id')));
END
$fn$;

-- the tools whose writes the gate controls: every write for a company, but not the tasks, the Skills, the event log and the requirements
CREATE FUNCTION public.tfai_work_gated(p_tool text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_tool t WHERE t.name = p_tool AND t.needs_company AND NOT t.read_only AND NOT t.locks_company AND t.name !~ '^(task|skill|log|requirement)_')
$fn$;

-- Before a write. Answers {go: true, ...} or the refusal or first result to return. Order of the checks: FU-6 (CX-04) point 5.
CREATE FUNCTION public.tfai_work_gate(p_company uuid, p_user bigint, p_tool text, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_app boolean := public.tfai_call_kind() IS NOT DISTINCT FROM 'APP';
  v_with boolean := p ? 'task_id' AND NOT (p_tool = 'extraction_submit' AND NOT public.tfai_work_is(p_company, p ->> 'task_id'));
  v_ids uuid[];
  v_top uuid[];
  t public.tfai_work_task;
  x public.tfai_work_task;
  l record;
  o record;
  k public.tfai_work_call;
  v_task uuid;
  v_late uuid[] := '{}';
  v_bad jsonb;
  v_broken text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  UPDATE public.tfai_work_task SET writing_txid = NULL WHERE company_id = p_company AND writing_txid = txid_current();
  -- every record the call names, in any form the database takes as an id (capital letters too)
  SELECT coalesce(array_agg(DISTINCT CASE WHEN pg_input_is_valid(s.v, 'uuid') THEN s.v::uuid END), '{}') INTO v_ids
    FROM (SELECT j #>> '{}' v FROM jsonb_path_query(p - ARRAY['task_id', 'company_id'], 'lax $.**') j WHERE jsonb_typeof(j) = 'string') s WHERE pg_input_is_valid(s.v, 'uuid');
  -- AI-031: a record with a step of unknown outcome takes no write, from anyone, until the outcome is known
  IF EXISTS (SELECT 1 FROM public.tfai_work_operation q WHERE q.company_id = p_company AND q.state = 'UNKNOWN' AND q.object_id = ANY (v_ids)) THEN
    RETURN public.tfai_work_refusal(p_company, p_user, NULL, p_tool, p, 'E-OPERATION-UNKNOWN', 'RECORD'); END IF;
  IF v_app THEN RETURN '{"go": true}'; END IF;  -- FU-6 point 6: the user's own page needs no task
  IF v_with AND NOT public.tfai_work_is(p_company, p ->> 'task_id') THEN RETURN public.tfai_work_refusal(p_company, p_user, NULL, p_tool, p, 'E-TASK-STALE', 'NO_SUCH_TASK'); END IF;
  -- every task concerned, in one order, each checked for its deadline after its lock
  FOR v_task IN SELECT DISTINCT q.id FROM (SELECT (p ->> 'task_id')::uuid AS id WHERE v_with UNION ALL SELECT w.task_id FROM public.tfai_work_object w WHERE w.company_id = p_company AND w.object_id = ANY (v_ids)) q ORDER BY 1 LOOP
    l := public.tfai_work_lock(p_company, p_user, v_task);
    IF l.late THEN v_late := v_late || v_task; END IF;
    IF v_with AND v_task = (p ->> 'task_id')::uuid THEN t := l.t; END IF;
  END LOOP;
  IF v_with THEN
    IF p ? 'idempotency_key' THEN
      IF coalesce(p ->> 'idempotency_key', '') !~ '^[A-Za-z0-9._:-]{8,80}$' THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-INPUT-KEY', 'IDEMPOTENCY_KEY'); END IF;
      SELECT * INTO k FROM public.tfai_work_call q WHERE q.company_id = p_company AND q.task_id = t.id AND q.key = p ->> 'idempotency_key';
      IF k.key IS NOT NULL THEN
        IF k.tool <> p_tool OR k.input_sha256 <> encode(sha256(convert_to((p - ARRAY['task_version', 'object_version', 'host_label'])::text, 'UTF8')), 'hex') THEN
          RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-INPUT-KEY', 'KEY_USED'); END IF;
        RETURN jsonb_build_object('ok', true) || k.result || jsonb_build_object('repeated', true, 'task_id', t.id, 'task_version', t.version);
      END IF;
    END IF;
    IF t.id = ANY (v_late) THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', 'TIMED_OUT'); END IF;
    IF t.state = 'WAITING_OPERATOR' THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-WAITING', 'WAITING_OPERATOR'); END IF;
    IF t.state NOT IN ('OPEN', 'RUNNING') THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', t.state); END IF;
    IF NOT p ? 'task_version' THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-CONTEXT-REQUIRED', 'TASK_VERSION'); END IF;
    IF (p ->> 'task_version') IS DISTINCT FROM t.version::text THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', 'VERSION'); END IF;
    v_broken := public.tfai_work_pin_broken(t);
    IF v_broken IS NOT NULL THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-TASK-STALE', v_broken); END IF;
    IF NOT EXISTS (SELECT 1 FROM public.tfai_skill_version q WHERE q.company_id = p_company AND q.id = t.skill_version_id AND q.spec -> 'tools' ? p_tool) THEN
      RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-SKILL-TOOL', 'NOT_IN_SKILL'); END IF;
    IF t.calls_used >= t.calls_max THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-BUDGET', 'CALLS'); END IF;
  END IF;
  -- the records the call names
  FOR o IN SELECT w.object_type, w.object_id, w.object_version, w.task_id, public.tfai_work_open(p_company, w.object_type, w.object_id) AS open FROM public.tfai_work_object w
            WHERE w.company_id = p_company AND w.object_id = ANY (v_ids) ORDER BY w.object_id LOOP
    CONTINUE WHEN v_with AND o.task_id = t.id;
    SELECT * INTO x FROM public.tfai_work_task q WHERE q.company_id = p_company AND q.id = o.task_id;
    IF x.id = ANY (v_late) AND o.open THEN RETURN public.tfai_work_refusal(p_company, p_user, x, p_tool, p, 'E-TASK-STALE', 'TIMED_OUT'); END IF;
    IF o.open AND x.state = 'WAITING_OPERATOR' THEN RETURN public.tfai_work_refusal(p_company, p_user, x, p_tool, p, 'E-TASK-WAITING', 'WAITING_OPERATOR'); END IF;
    IF o.open AND x.state IN ('OPEN', 'RUNNING') THEN RETURN public.tfai_work_refusal(p_company, p_user, x, p_tool, p, 'E-TASK-CONTEXT-REQUIRED', CASE WHEN v_with THEN 'OTHER_TASK' ELSE 'TASK' END); END IF;
    -- a record of an ended task is an ordinary record; a proposal checks its own version, the other kinds are checked here
    IF o.open AND o.object_type <> 'PROPOSAL' AND EXISTS (SELECT 1 FROM jsonb_each(p) e WHERE jsonb_typeof(e.value) = 'string' AND CASE WHEN pg_input_is_valid(e.value #>> '{}', 'uuid') THEN (e.value #>> '{}')::uuid = o.object_id END) THEN
      IF (p ->> 'object_version') IS DISTINCT FROM o.object_version::text THEN RETURN public.tfai_work_refusal(p_company, p_user, x, p_tool, p, 'E-VER-STALE', 'OBJECT_VERSION'); END IF;
      v_top := v_top || o.object_id;
    END IF;
  END LOOP;
  IF v_with THEN
    SELECT jsonb_agg(q.object_id) INTO v_bad FROM public.tfai_work_objects(t) q WHERE q.needs_check AND q.object_id = ANY (v_ids);
    IF v_bad IS NOT NULL THEN RETURN public.tfai_work_refusal(p_company, p_user, t, p_tool, p, 'E-DEP-STALE', 'CHECK_NEEDED', jsonb_build_object('items', v_bad)); END IF;
    -- a refused write counts too; writing_txid marks the task as the writer of this transaction (tfai_work_note)
    UPDATE public.tfai_work_task SET calls_used = calls_used + 1, writing_txid = txid_current() WHERE company_id = p_company AND id = t.id;
  END IF;
  RETURN jsonb_build_object('go', true, 'task_id', t.id, 'records', to_jsonb(v_top));
END
$fn$;

-- After a write, in its transaction: one more version, the first answer kept under its key.
CREATE FUNCTION public.tfai_work_done(p_company uuid, p_user bigint, p_tool text, p jsonb, p_gate jsonb, p_res jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_work_task;
  n int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  UPDATE public.tfai_work_task SET writing_txid = NULL WHERE company_id = p_company AND writing_txid = txid_current();
  IF p_res -> 'ok' = 'false'::jsonb THEN RETURN p_res; END IF;  -- the tool refused and kept only its own record of that
  UPDATE public.tfai_work_object SET object_version = object_version + 1 WHERE company_id = p_company AND object_id IN (SELECT e::uuid FROM jsonb_array_elements_text(CASE jsonb_typeof(p_gate -> 'records') WHEN 'array' THEN p_gate -> 'records' ELSE '[]'::jsonb END) e);
  IF p_gate ->> 'task_id' IS NULL THEN RETURN p_res; END IF;
  SELECT * INTO t FROM public.tfai_work_task WHERE company_id = p_company AND id = (p_gate ->> 'task_id')::uuid FOR UPDATE;
  SELECT count(*) INTO n FROM public.tfai_work_object o WHERE o.company_id = p_company AND o.task_id = t.id AND o.made_at_version = t.version + 1;
  IF n > 0 AND t.state <> 'RUNNING' THEN RAISE EXCEPTION 'E-TASK-STALE' USING ERRCODE = 'TFA01', DETAIL = '{"reason": "NOT_RUNNING"}'; END IF;
  IF n > 0 AND NOT p ? 'idempotency_key' THEN RAISE EXCEPTION 'E-INPUT-KEY' USING ERRCODE = 'TFA01', DETAIL = '{"field": "idempotency_key"}'; END IF;
  UPDATE public.tfai_work_task SET version = version + 1, items_used = items_used + n WHERE company_id = p_company AND id = t.id RETURNING * INTO t;
  IF p ? 'idempotency_key' THEN
    INSERT INTO public.tfai_work_call (company_id, task_id, key, tool, input_sha256, result, at)
    VALUES (p_company, t.id, p ->> 'idempotency_key', p_tool, encode(sha256(convert_to((p - ARRAY['task_version', 'object_version', 'host_label'])::text, 'UTF8')), 'hex'), coalesce(p_res, '{}'::jsonb), public.tfai_clock());
  END IF;
  RETURN coalesce(p_res, '{}'::jsonb) || jsonb_build_object('task_id', t.id, 'task_version', t.version);
END
$fn$;

-- a record made while a task writes belongs to the task
CREATE FUNCTION public.tfai_work_note() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE t public.tfai_work_task;
BEGIN
  SELECT * INTO t FROM public.tfai_work_task WHERE company_id = NEW.company_id AND writing_txid = txid_current();
  IF FOUND THEN
    INSERT INTO public.tfai_work_object (company_id, object_id, object_type, task_id, made_at_version, checked_skill_version_id, created_at)
    VALUES (NEW.company_id, NEW.id, TG_ARGV[0], t.id, t.version + 1, t.skill_version_id, public.tfai_clock());
  END IF;
  RETURN NULL;
END
$fn$;

-- what the company home says about the work: the version of the instructions and the tasks that are not finished
CREATE FUNCTION public.tfai_work_worklist(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN jsonb_build_object('instructions_version', public.tfai_instructions_version(p_company), 'work_tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'task_no', t.task_no, 'purpose', t.purpose,
    'state', CASE WHEN public.tfai_work_late(t) THEN 'TIMED_OUT' ELSE t.state END, 'host_label', t.host_label, 'question', t.question,
    'unknown_operations', (SELECT count(*) FROM public.tfai_work_operation o WHERE o.company_id = t.company_id AND o.task_id = t.id AND o.state = 'UNKNOWN')) ORDER BY t.task_no), '[]'::jsonb)
    FROM public.tfai_work_task t WHERE t.company_id = p_company AND t.state NOT IN ('DONE', 'CANCELLED')));
END
$fn$;

-- ---------------------------------------------------------------------------- 7. one contract for every tool (NFR-019)
-- The JSON Schema of the input of a tool, from its declared parameters and their types. A tool of R0 without declared parameters takes
-- unknown ones silently, so its schema stays open; the known ones are named.
CREATE FUNCTION public.tfai_tool_schema(p_tool text) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('type', 'object', 'additionalProperties', t.params IS NULL,
           'properties', coalesce((SELECT jsonb_object_agg(k, coalesce(t.types -> k, '{"type": "string"}'::jsonb)) FROM (SELECT unnest(t.params) UNION SELECT jsonb_object_keys(t.types)) x (k)), '{}'::jsonb)
             || CASE WHEN t.needs_company OR t.name = 'instructions_get' THEN '{"company_id": {"type": "string"}}'::jsonb ELSE '{}'::jsonb END
             || CASE WHEN public.tfai_work_gated(t.name) THEN '{"task_id": {"type": "string"}, "task_version": {"type": "integer"}, "idempotency_key": {"type": "string"}, "object_version": {"type": "integer"}, "host_label": {"type": "string"}}'::jsonb
                     ELSE '{}'::jsonb END)
         || CASE WHEN t.needs_company THEN '{"required": ["company_id"]}'::jsonb ELSE '{}'::jsonb END
    FROM public.tfai_tool t WHERE t.name = p_tool
$fn$;
