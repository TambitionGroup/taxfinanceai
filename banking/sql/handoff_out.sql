-- ---------------------------------------------------------------------------- 8. tools
-- The R0 task tools keep their work for R0 tasks (a run of a Skill over statement lines). A call about a work task goes to the functions above.
ALTER FUNCTION public.tfai_tool_task_create(jsonb) RENAME TO tfai_r0_task_create;
ALTER FUNCTION public.tfai_tool_task_get(jsonb) RENAME TO tfai_r0_task_get;
ALTER FUNCTION public.tfai_tool_task_list(jsonb) RENAME TO tfai_r0_task_list;
ALTER FUNCTION public.tfai_tool_task_run_start(jsonb) RENAME TO tfai_r0_task_run_start;
ALTER FUNCTION public.tfai_tool_task_switch_provider(jsonb) RENAME TO tfai_r0_task_switch_provider;

CREATE FUNCTION public.tfai_tool_task_create(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF p ? 'purpose' OR p ? 'skill_key' OR EXISTS (SELECT 1 FROM public.tfai_skill_version v WHERE v.id = public.tfai_uuid(p ->> 'skill_version_id') AND public.tfai_skill_is_host(v.spec)) THEN
    PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
    RETURN public.tfai_work_create_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  END IF;
  RETURN public.tfai_r0_task_create(p);
END $fn$;

CREATE FUNCTION public.tfai_tool_task_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF public.tfai_work_is(public.tfai_ctx_company_id(), p ->> 'task_id') THEN RETURN public.tfai_work_get_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  RETURN public.tfai_r0_task_get(p);
END $fn$;

CREATE FUNCTION public.tfai_tool_task_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN RETURN public.tfai_r0_task_list(p) || jsonb_build_object('work_tasks', public.tfai_work_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id())); END $fn$;

CREATE FUNCTION public.tfai_tool_task_run_start(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF public.tfai_work_is(public.tfai_ctx_company_id(), p ->> 'task_id') THEN
    PERFORM public.tfai_require('RUN_ACTIVE_SKILL');
    RETURN public.tfai_work_start_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  END IF;
  RETURN public.tfai_r0_task_run_start(p);
END $fn$;

CREATE FUNCTION public.tfai_tool_task_switch_provider(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF public.tfai_work_is(public.tfai_ctx_company_id(), p ->> 'task_id') THEN
    PERFORM public.tfai_require('ACTIVATE_SKILL');
    RETURN public.tfai_work_switch_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  END IF;
  RETURN public.tfai_r0_task_switch_provider(p);
END $fn$;

CREATE FUNCTION public.tfai_tool_task_checkpoint(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('RUN_ACTIVE_SKILL'); RETURN public.tfai_work_checkpoint_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_task_cancel(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('RUN_ACTIVE_SKILL'); RETURN public.tfai_work_cancel_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_task_restart(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('RUN_ACTIVE_SKILL'); RETURN public.tfai_work_restart_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_task_operation(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('RUN_ACTIVE_SKILL'); RETURN public.tfai_work_operation_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_instructions_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN RETURN public.tfai_instructions_get_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_skill_test(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_skill_test_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- SKL-002, SKL-008: a package becomes active by the user in the web page, after a passed test of exactly this content. The R0 function
-- does the change itself with its lock, its permission delta and its record.
CREATE FUNCTION public.tfai_skill_host_activate(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v public.tfai_skill_version;
BEGIN
  PERFORM public.tfai_skill_user_only(public.tfai_ctx_company_id(), public.tfai_ctx_user_id());
  SELECT * INTO v FROM public.tfai_skill_version x WHERE x.id = public.tfai_uuid(p ->> 'skill_version_id');
  IF NOT public.tfai_skill_tested(v.company_id, v.id, v.spec_sha256) THEN RAISE EXCEPTION 'E-SKILL-TEST' USING ERRCODE = 'TFA01', DETAIL = '{"field": "skill_version_id", "reason": "NO_PASSED_TEST"}'; END IF;
  RETURN public.tfai_r0_skill_activate(p);
END $fn$;

-- one press for the packages of the release: draft, test and activate each one that the company does not have yet. A version that the user
-- narrowed from the same package stays.
CREATE FUNCTION public.tfai_tool_skill_release_activate(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  k record;
  a public.tfai_skill_version;
  d jsonb;
  r jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_require('ACTIVATE_SKILL');
  PERFORM public.tfai_skill_user_only(public.tfai_ctx_company_id(), public.tfai_ctx_user_id());
  FOR k IN SELECT t.key, t.spec FROM public.tfai_skill_template t WHERE t.enabled AND public.tfai_skill_is_host(t.spec) ORDER BY t.key LOOP
    SELECT * INTO a FROM public.tfai_skill_version v WHERE v.skill_key = k.key AND v.status = 'ACTIVE';
    IF a.spec -> 'version' = k.spec -> 'version' THEN
      r := r || jsonb_build_array(jsonb_build_object('key', k.key, 'skill_version_id', a.id, 'version_no', a.version_no, 'result', 'KEPT'));
      CONTINUE;
    END IF;
    d := public.tfai_skill_host_draft_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), jsonb_build_object('template_key', k.key));
    IF public.tfai_skill_test_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), d) -> 'passed' <> 'true'::jsonb THEN PERFORM public.tfai_refuse('E-SKILL-TEST', jsonb_build_object('field', k.key, 'reason', 'FAILED')); END IF;
    PERFORM public.tfai_skill_host_activate(jsonb_build_object('skill_version_id', d ->> 'skill_version_id', 'delta_sha256',
              encode(sha256(convert_to(public.tfai_skill_delta((d ->> 'skill_version_id')::uuid)::text, 'UTF8')), 'hex')));
    r := r || jsonb_build_array(jsonb_build_object('key', k.key, 'skill_version_id', d -> 'skill_version_id', 'version_no', d -> 'version_no', 'result', 'ACTIVATED'));
  END LOOP;
  RETURN jsonb_build_object('skills', r);
END $fn$;

-- ---------------------------------------------------------------------------- 9. the older functions that this packet extends
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  v_input jsonb := coalesce(p_input, '{}'::jsonb);
BEGIN$a$,
$a$  v_input jsonb := coalesce(p_input, '{}'::jsonb);
  v_work jsonb;
  v_gate jsonb;
BEGIN$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  IF t.needs_company THEN
    v_raw :=$a$,
$a$  -- WP-07 (FU-12): instructions_get works without a company; with one, every rule of a company tool applies
  IF p_tool = 'instructions_get' AND v_input ? 'company_id' THEN t.needs_company := true; END IF;
  IF t.needs_company THEN
    v_raw :=$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  -- WP-01 GATE-006: a tool that declares$a$,
$a$  -- WP-07 (FU-6 point 5): what a call says about its work task is read here and not by the tool
  v_work := v_input;
  IF t.needs_company THEN
    v_input := v_input - public.tfai_work_keys(public.tfai_ctx_company_id(), p_tool, v_input);
  END IF;
  -- WP-01 GATE-006: a tool that declares$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  BEGIN
    EXECUTE format('SELECT public.%I($1)', t.fn) INTO v_res USING v_input;$a$,
$a$  -- WP-07 (FU-6, CX-04): after the company lock, the write control of the work tasks; a refusal is an answer and stays on record
  IF public.tfai_work_gated(p_tool) THEN
    v_gate := public.tfai_work_gate(public.tfai_ctx_company_id(), v_uid, p_tool, v_work);
    IF v_gate -> 'go' IS DISTINCT FROM 'true'::jsonb THEN
      RETURN v_gate;
    END IF;
  END IF;
  BEGIN
    EXECUTE format('SELECT public.%I($1)', t.fn) INTO v_res USING v_input;
    IF v_gate IS NOT NULL THEN
      v_res := public.tfai_work_done(public.tfai_ctx_company_id(), v_uid, p_tool, v_work, v_gate, v_res);
    END IF;$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'tax_worksheets', 'cpa_package') THEN$a$,
$a$'tax_worksheets', 'cpa_package',
                                  'task_list', 'task_get', 'task_cancel', 'task_restart', 'task_operation', 'skill_test', 'skill_release_activate', 'skill_template_list', 'instructions_get') THEN$a$],
    ['public.tfai_api_tools_bound(jsonb)',
$a$'name', t.name, 'description', t.description, 'read_only', t.read_only) ORDER BY t.name), '[]')
           FROM public.tfai_tool t))$a$,
$a$'name', t.name, 'description', t.description, 'read_only', t.read_only, 'input_schema', public.tfai_tool_schema(t.name)) ORDER BY t.name), '[]')
           FROM public.tfai_tool t))$a$],
    ['public.tfai_contract_digest()',
$a$t.locks_company::text, t.description)$a$,
$a$t.locks_company::text, t.description, coalesce(t.params::text, ''), t.types::text)$a$],
    ['public.tfai_tool_worklist(jsonb)',
$a$    || jsonb_build_object('settings', ($a$,
$a$    || public.tfai_work_worklist(public.tfai_ctx_company_id())  -- WP-07 (FU-12, FU-22)
    || jsonb_build_object('settings', ($a$],
    ['public.tfai_tool_skill_draft(jsonb)',
$a$  v_spec := tpl.spec;
$a$,
$a$  IF public.tfai_skill_is_host(tpl.spec) THEN RETURN public.tfai_skill_host_draft_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  v_spec := tpl.spec;
$a$],
    ['public.tfai_tool_skill_activate(jsonb)',
$a$  PERFORM public.tfai_require('ACTIVATE_SKILL');
$a$,
$a$  PERFORM public.tfai_require('ACTIVATE_SKILL');
  IF EXISTS (SELECT 1 FROM public.tfai_skill_version v WHERE v.id = public.tfai_uuid(p->>'skill_version_id') AND public.tfai_skill_is_host(v.spec)) THEN RETURN public.tfai_skill_host_activate(p); END IF;
$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('OUTPUT_WRITTEN', 'EVENT', false,$a$,
$a$      ('WORK_TASK_WAITING', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' waits for an answer of the user.'),
      ('WORK_TASK_TIMED_OUT', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' was not finished in time and stopped.'),
      ('WORK_TASK_CANCELLED', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' stopped by the user.'),
      ('WORK_TASK_DONE', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' done.'),
      ('SKILL_ACTIVATED', 'EVENT', false, 'Skill ' || coalesce(d ->> 'key', '') || ' version ' || coalesce(d ->> 'version_no', '') || ' activated.'),
      ('OUTPUT_WRITTEN', 'EVENT', false,$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

REVOKE ALL ON FUNCTION
  public.tfai_schema_check(jsonb, jsonb, text), public.tfai_instructions_version(uuid), public.tfai_instructions_json(uuid, bigint),
  public.tfai_instructions_guard(), public.tfai_instructions_get_do(uuid, bigint, jsonb), public.tfai_skill_is_host(jsonb),
  public.tfai_skill_cases(jsonb, jsonb), public.tfai_skill_test_run(uuid, bigint, uuid), public.tfai_skill_test_do(uuid, bigint, jsonb),
  public.tfai_skill_user_only(uuid, bigint), public.tfai_skill_tested(uuid, uuid, text), public.tfai_skill_host_draft_do(uuid, bigint, jsonb),
  public.tfai_work_late(public.tfai_work_task), public.tfai_work_rules(uuid), public.tfai_work_source_ok(uuid, uuid, text),
  public.tfai_work_pin_broken(public.tfai_work_task), public.tfai_work_open(uuid, text, uuid), public.tfai_work_usable(uuid, text, uuid),
  public.tfai_work_skill_now(uuid, uuid), public.tfai_work_objects(public.tfai_work_task), public.tfai_work_task_json(public.tfai_work_task, boolean),
  public.tfai_work_host(jsonb), public.tfai_work_connection(), public.tfai_work_writer(public.tfai_work_task, jsonb),
  public.tfai_work_refusal(uuid, bigint, public.tfai_work_task, text, jsonb, text, text, jsonb),
  public.tfai_work_mark(public.tfai_work_task, bigint, text, jsonb), public.tfai_work_bump(public.tfai_work_task, boolean),
  public.tfai_work_turn(public.tfai_work_task, bigint, text, jsonb), public.tfai_work_lock(uuid, bigint, uuid), public.tfai_work_pins(uuid, uuid[]),
  public.tfai_work_ids(jsonb, text, int), public.tfai_work_create_do(uuid, bigint, jsonb), public.tfai_work_is(uuid, text),
  public.tfai_work_get_do(uuid, bigint, jsonb), public.tfai_work_list_do(uuid, bigint), public.tfai_work_step(uuid, bigint, text, jsonb, text[]),
  public.tfai_work_start_do(uuid, bigint, jsonb), public.tfai_work_switch_do(uuid, bigint, jsonb), public.tfai_work_cancel_do(uuid, bigint, jsonb),
  public.tfai_work_restart_do(uuid, bigint, jsonb), public.tfai_work_checkpoint_text(jsonb), public.tfai_work_checkpoint_do(uuid, bigint, jsonb),
  public.tfai_work_operation_do(uuid, bigint, jsonb), public.tfai_work_keys(uuid, text, jsonb), public.tfai_work_gated(text),
  public.tfai_work_gate(uuid, bigint, text, jsonb), public.tfai_work_done(uuid, bigint, text, jsonb, jsonb, jsonb), public.tfai_work_note(),
  public.tfai_work_worklist(uuid), public.tfai_tool_schema(text), public.tfai_skill_host_activate(jsonb), public.tfai_tool_task_create(jsonb),
  public.tfai_tool_task_get(jsonb), public.tfai_tool_task_list(jsonb), public.tfai_tool_task_run_start(jsonb),
  public.tfai_tool_task_switch_provider(jsonb), public.tfai_tool_task_checkpoint(jsonb), public.tfai_tool_task_cancel(jsonb),
  public.tfai_tool_task_restart(jsonb), public.tfai_tool_task_operation(jsonb), public.tfai_tool_instructions_get(jsonb),
  public.tfai_tool_skill_test(jsonb), public.tfai_tool_skill_release_activate(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_instructions_get_do(uuid, bigint, jsonb), public.tfai_skill_is_host(jsonb), public.tfai_skill_test_do(uuid, bigint, jsonb),
  public.tfai_skill_user_only(uuid, bigint), public.tfai_skill_tested(uuid, uuid, text), public.tfai_skill_host_draft_do(uuid, bigint, jsonb),
  public.tfai_work_create_do(uuid, bigint, jsonb), public.tfai_work_is(uuid, text), public.tfai_work_get_do(uuid, bigint, jsonb),
  public.tfai_work_list_do(uuid, bigint), public.tfai_work_start_do(uuid, bigint, jsonb), public.tfai_work_switch_do(uuid, bigint, jsonb),
  public.tfai_work_cancel_do(uuid, bigint, jsonb), public.tfai_work_restart_do(uuid, bigint, jsonb),
  public.tfai_work_checkpoint_do(uuid, bigint, jsonb), public.tfai_work_operation_do(uuid, bigint, jsonb), public.tfai_work_keys(uuid, text, jsonb),
  public.tfai_work_gated(text), public.tfai_work_gate(uuid, bigint, text, jsonb), public.tfai_work_done(uuid, bigint, text, jsonb, jsonb, jsonb),
  public.tfai_work_worklist(uuid), public.tfai_skill_host_activate(jsonb), public.tfai_tool_task_create(jsonb), public.tfai_tool_task_get(jsonb),
  public.tfai_tool_task_list(jsonb), public.tfai_tool_task_run_start(jsonb), public.tfai_tool_task_switch_provider(jsonb),
  public.tfai_tool_task_checkpoint(jsonb), public.tfai_tool_task_cancel(jsonb), public.tfai_tool_task_restart(jsonb),
  public.tfai_tool_task_operation(jsonb), public.tfai_tool_instructions_get(jsonb), public.tfai_tool_skill_test(jsonb),
  public.tfai_tool_skill_release_activate(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_instructions_guard(), public.tfai_work_note() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_requirement_guard BEFORE INSERT ON public.tfai_requirement FOR EACH ROW EXECUTE FUNCTION public.tfai_instructions_guard();
CREATE TRIGGER tfai_work_note AFTER INSERT ON public.tfai_proposal FOR EACH ROW EXECUTE FUNCTION public.tfai_work_note('PROPOSAL');
CREATE TRIGGER tfai_work_note AFTER INSERT ON public.tfai_extraction_record FOR EACH ROW EXECUTE FUNCTION public.tfai_work_note('EXTRACTION_RECORD');
CREATE TRIGGER tfai_work_note AFTER INSERT ON public.tfai_supplier_document FOR EACH ROW EXECUTE FUNCTION public.tfai_work_note('SUPPLIER_DOCUMENT');
CREATE TRIGGER tfai_work_note AFTER INSERT ON public.tfai_workpaper FOR EACH ROW EXECUTE FUNCTION public.tfai_work_note('WORKPAPER');
CREATE TRIGGER tfai_work_note AFTER INSERT ON public.tfai_workpaper_line FOR EACH ROW EXECUTE FUNCTION public.tfai_work_note('WORKPAPER_LINE');
CREATE TRIGGER tfai_work_note AFTER INSERT ON public.tfai_recon_run FOR EACH ROW EXECUTE FUNCTION public.tfai_work_note('RECONCILIATION');
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_instructions_guard(), public.tfai_work_note() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('task_checkpoint', 'tfai_tool_task_checkpoint', true, 'DENY_TASK_CHECKPOINT', 'task', 'task_id', false, 'RUN_ACTIVE_SKILL', false, false, '{task_id,task_version,checkpoint,state,question,outcome,output,cost,checked_records}',
   'Record where a work task stands, so that another host can go on from it alone. checkpoint has the lists done, pending, assumptions, unconfirmed, open_issues and evidence; each one is given, also when it is empty. state RUNNING goes on, '
   || 'WAITING_OPERATOR stops with one question for the user, DONE ends with outcome and output in the form of the output schema of the Skill. checked_records: records marked needs_check that you compared with their document again. '
   || 'cost only when your host reports it. Each checkpoint starts the time of the task again.'),
  ('task_cancel', 'tfai_tool_task_cancel', true, 'DENY_TASK_CANCEL', 'task', 'task_id', false, 'RUN_ACTIVE_SKILL', false, false, '{task_id,task_version,reason}',
   'Stop a work task on the word of the user. Later writes under this task are refused; what it made stays as drafts, one version on.'),
  ('task_restart', 'tfai_tool_task_restart', true, 'DENY_TASK_RESTART', 'task', 'task_id', false, 'RUN_ACTIVE_SKILL', false, false, '{task_id,task_version,answer,source_ids}',
   'Open a work task again: with the answer of the user when it waits for one, else as another attempt, which counts against its limit. The sources and rules are taken as they are now, and open records of the task have to be checked again. '
   || 'Then start it with task_run_start.'),
  ('task_operation', 'tfai_tool_task_operation', true, 'DENY_TASK_OPERATION', 'task', 'task_id', false, 'RUN_ACTIVE_SKILL', false, false, '{task_id,task_version,key,what,record_id,depends_on,state,result,evidence}',
   'Announce a step outside this system before you do it, under a key of your own, then record how it ended. Do the step only when proceed is true; the same key again gives the first record and proceed false. state DONE or FAILED when you know '
   || 'it, UNKNOWN when you do not: then look at the other system first and record what you saw as evidence. Never repeat a step with an unknown outcome.'),
  ('instructions_get', 'tfai_tool_instructions_get', false, 'DENY_INSTRUCTIONS_READ', NULL, NULL, true, NULL, false, false, '{version}',
   'The current instructions of the user as a numbered version: the active temporary requirements for all companies, and with company_id also those of that company. version gives an earlier one. A running task keeps the version it began with; '
   || 'the next one takes the current version.'),
  ('skill_test', 'tfai_tool_skill_test', true, 'DENY_SKILL_TEST', 'skill_version', 'skill_version_id', false, 'EDIT_DRAFT', false, false, '{skill_version_id}',
   'Test a Skill version for the AI hosts: complete content, known tools and checks, nothing wider than the release, valid and invalid sample outputs. A version can be activated only after a passed test of exactly this content, by the user in the web app.'),
  ('skill_release_activate', 'tfai_tool_skill_release_activate', true, 'DENY_SKILL_ACTIVATE', NULL, NULL, false, 'ACTIVATE_SKILL', false, false, '{}',
   'Web app only: test and activate the Skills that come with this release for the selected company.');
UPDATE public.tfai_tool SET description = 'Create a work task that Claude and ChatGPT can hand to each other: purpose, skill_key of an active Skill (skill_list, spec.kind HOST), source_ids it works from, period_id, minutes. It is OPEN until task_run_start. '
   || 'With skill_version_id and line_ids instead: a run of the internal categorizing Skill over statement lines.' WHERE name = 'task_create';
UPDATE public.tfai_tool SET description = 'A task with everything another host needs to go on: purpose, company, period, Skill with its instructions, sources with their hashes, last checkpoint, records made, steps outside the system, open exceptions, limits used and '
   || 'the instructions in force. No chat history is needed. Reading also stops a task whose time has run out.' WHERE name = 'task_get';
UPDATE public.tfai_tool SET description = 'The tasks of the company: work_tasks between the AI hosts with their state, host and open question, and the runs of the internal Skill.' WHERE name = 'task_list';
UPDATE public.tfai_tool SET description = 'Start a work task that is OPEN, with host_label (Claude or ChatGPT) and task_version. The answer has everything task_get gives. From then on every tool that writes a record for this task takes task_id, task_version from the last '
   || 'answer and a new idempotency_key. For an internal categorizing task: provider.' WHERE name = 'task_run_start';
UPDATE public.tfai_tool SET description = 'Take over a work task from another host on the word of the user: host_label of the new host and task_version. The task version goes up, so a late write of the earlier host is refused; checkpoint, limits and records stay, and open '
   || 'records have to be checked again. For an internal categorizing task: provider.' WHERE name = 'task_switch_provider';
UPDATE public.tfai_tool SET description = description || ' For a Skill of the AI hosts: instructions, a smaller list of tools, more tests or a smaller budget; it stays a draft until skill_test passes and the user activates it in the web app.' WHERE name = 'skill_draft';

-- every argument that is not text, and the arguments that the R0 tools without declared parameters read
UPDATE public.tfai_tool t SET types = e.value FROM jsonb_each($types${
 "account_register": {"baseline_balance": {"type": "string"}, "baseline_date": {"type": "string"}, "currency": {"type": "string"}, "display_name": {"type": "string"}, "identifier": {"type": "string"}, "institution": {"type": "string"}, "kind": {"type": "string"}, "statement_frequency": {"type": "string"}},
 "calendar_list": {"all": {"type": "boolean"}, "details": {"type": "boolean"}},
 "calendar_mark": {"deadline_id": {"type": "integer"}, "done": {"type": "boolean"}},
 "calendar_set": {"remind_days": {"items": {"type": "integer"}, "type": "array"}, "todoist": {"type": "boolean"}},
 "checklist_ontario": {"facts": {"type": "object"}, "invoices": {"items": {"type": "object"}, "type": "array"}, "payees": {"items": {"type": "object"}, "type": "array"}, "tax_year": {"type": "string"}},
 "classification_rule_set": {"rules": {"items": {"type": "object"}, "type": "array"}},
 "company_create": {"legal_name": {"type": "string"}},
 "company_list": {"include_archived": {"type": "string"}},
 "company_release": {"snapshot_id": {"type": "string"}},
 "cost_entry": {"accounts": {"type": "object"}, "fiscal_year": {"type": "integer"}, "months": {"items": {"type": "string"}, "type": "array"}},
 "cost_list": {"fiscal_year": {"type": "integer"}, "trips": {"type": "boolean"}},
 "cpa_package": {"fiscal_year": {"type": "integer"}},
 "custody_record": {"evidence_source_id": {"type": "string"}, "export_id": {"type": "string"}, "gap": {"type": "string"}, "status": {"type": "string"}},
 "delivery_attest": {"delivery_id": {"type": "string"}, "evidence_source_id": {"type": "string"}, "kind": {"type": "string"}, "recipients": {"type": "string"}, "sent_at": {"type": "string"}},
 "delivery_get": {"invoice_of_record_id": {"type": "string"}, "proposal_id": {"type": "string"}},
 "delivery_list": {"state": {"type": "string"}},
 "delivery_prepare": {"artifact_source_id": {"type": "string"}, "invoice_date": {"type": "string"}, "invoice_number": {"type": "string"}, "proposal_id": {"type": "string"}, "tax": {"type": "string"}, "total": {"type": "string"}},
 "draft_preview": {"proposal_id": {"type": "string"}},
 "event_candidates": {"member_id": {"type": "string"}, "member_type": {"type": "string"}},
 "event_confirm": {"kind": {"type": "string"}, "members": {"items": {"items": {"type": "string"}, "type": "array"}, "type": "array"}},
 "exception_list": {"risk": {"type": "string"}, "status": {"type": "string"}, "subject_id": {"type": "string"}, "subject_type": {"type": "string"}},
 "exception_raise": {"code": {"type": "string"}, "note": {"type": "string"}, "risk": {"type": "string"}, "subject_id": {"type": "string"}, "subject_type": {"type": "string"}},
 "exception_resolve": {"evidence": {"type": "string"}, "exception_id": {"type": "string"}, "reason": {"type": "string"}},
 "extraction_confirm": {"decisions": {"items": {"type": "object"}, "type": "array"}},
 "extraction_submit": {"classification": {"type": "object"}, "limitations": {"items": {"type": "string"}, "type": "array"}, "table": {"type": "object"}, "values": {"items": {"type": "object"}, "type": "array"}},
 "extraction_verify": {"values": {"items": {"type": "object"}, "type": "array"}},
 "figure_attest": {"value_minor": {"type": "integer"}},
 "fiscal_period_list": {"include_withdrawn": {"type": "boolean"}},
 "gst_list": {"details": {"type": "boolean"}, "fiscal_year": {"type": "integer"}},
 "gst_method_set": {"not_excluded": {"type": "boolean"}},
 "gst_prepare": {"amend": {"type": "boolean"}},
 "gst_record": {"entries": {"items": {"type": "object"}, "type": "array"}},
 "history": {"subject": {"type": "string"}},
 "instructions_get": {"version": {"type": "integer"}},
 "invoice_answer": {"answers": {"items": {"type": "object"}, "type": "array"}, "fiscal_year": {"type": "integer"}},
 "invoice_correct": {"fiscal_year": {"type": "integer"}},
 "invoice_list": {"details": {"type": "boolean"}, "fiscal_year": {"type": "integer"}},
 "invoice_reconcile": {"fiscal_year": {"type": "integer"}},
 "invoice_settings_set": {"kinds": {"type": "object"}, "names": {"items": {"type": "string"}, "type": "array"}},
 "knowledge_get": {"version_no": {"type": "integer"}},
 "ledger_change_request": {"lines": {"items": {"type": "object"}, "type": "array"}},
 "ledger_designate": {"ledger_identity": {"type": "string"}, "readback_key": {"type": "string"}, "snapshot_mapping_id": {"type": "string"}, "system_name": {"type": "string"}},
 "ledger_report_import": {"columns": {"type": "object"}},
 "ledger_snapshot_status": {"max_age_days": {"type": "integer"}},
 "log_add": {"for_all_companies": {"type": "boolean"}},
 "log_close": {"entry_no": {"type": "integer"}},
 "log_correct": {"entry_no": {"type": "integer"}},
 "log_list": {"before_entry_no": {"type": "integer"}, "limit": {"type": "integer"}},
 "manual_record_create": {"amount": {"type": "string"}, "currency": {"type": "string"}, "date": {"type": "string"}, "description": {"type": "string"}, "source_id": {"type": "string"}, "supersedes_id": {"type": "string"}},
 "mapping_create": {"kind": {"type": "string"}, "spec": {"type": "object"}},
 "match_create": {"left_id": {"type": "string"}, "left_type": {"type": "string"}, "right_id": {"type": "string"}, "right_type": {"type": "string"}},
 "match_resolve": {"decision": {"type": "string"}, "evidence": {"type": "string"}, "item_id": {"type": "string"}, "items": {"items": {"type": "string"}, "type": "array"}, "match_id": {"type": "string"}, "reason": {"type": "string"}, "reason_class": {"type": "string"}},
 "mileage_record": {"columns": {"type": "object"}, "rows": {"items": {"type": "object"}, "type": "array"}},
 "office_set": {"accounts": {"type": "object"}, "areas": {"items": {"type": "object"}, "type": "array"}, "kinds": {"type": "object"}, "names": {"items": {"type": "string"}, "type": "array"}, "rent": {"type": "object"}},
 "output_list": {"fiscal_year": {"type": "integer"}},
 "output_request": {"fiscal_year": {"type": "integer"}},
 "payroll_remittance_match": {"withdraw": {"type": "boolean"}},
 "payroll_status": {"year": {"type": "integer"}},
 "payslip_return": {"figures": {"type": "object"}},
 "posting_attest": {"external_key": {"type": "string"}, "lock_version": {"type": "string"}, "note": {"type": "string"}, "proposal_id": {"type": "string"}},
 "posting_instructions": {"proposal_id": {"type": "string"}},
 "profile_set": {"fiscal_period_start": {"type": "string"}, "fiscal_year_end": {"type": "string"}, "functional_currency": {"type": "string"}, "legal_name": {"type": "string"}, "tax_registrations": {"items": {"type": "string"}, "type": "array"}},
 "proposal_create": {"adjusts_proposal_id": {"type": "string"}, "content": {"type": "object"}, "economic_event_id": {"type": "string"}, "kind": {"type": "string"}},
 "proposal_decide": {"content_sha256": {"type": "string"}, "decision": {"type": "string"}, "lock_version": {"type": "string"}, "proposal_id": {"type": "string"}, "version_no": {"type": "string"}},
 "proposal_get": {"proposal_id": {"type": "string"}},
 "proposal_history": {"proposal_id": {"type": "string"}},
 "proposal_list": {"status": {"type": "string"}},
 "proposal_not_actionable": {"proposal_id": {"type": "string"}},
 "proposal_reconcile": {"lock_version": {"type": "string"}, "proposal_id": {"type": "string"}},
 "proposal_revise": {"content": {"type": "object"}, "lock_version": {"type": "string"}, "proposal_id": {"type": "string"}},
 "proposal_submit": {"lock_version": {"type": "string"}, "proposal_id": {"type": "string"}},
 "proposal_validate": {"lock_version": {"type": "string"}, "proposal_id": {"type": "string"}},
 "proposal_withdraw": {"lock_version": {"type": "string"}, "proposal_id": {"type": "string"}},
 "readback_evaluate": {"snapshot_id": {"type": "string"}},
 "readback_list": {"proposal_id": {"type": "string"}},
 "reconciliation_rules_set": {"rules": {"type": "object"}},
 "register_list": {"documents": {"type": "boolean"}, "fiscal_year": {"type": "integer"}},
 "register_set": {"entries": {"items": {"type": "object"}, "type": "array"}},
 "release_disposition_record": {"disposition": {"type": "string"}, "evidence_source_id": {"type": "string"}, "proposal_id": {"type": "string"}},
 "requirement_add": {"for_all_companies": {"type": "boolean"}},
 "requirement_change": {"requirement_no": {"type": "integer"}},
 "requirement_list": {"history": {"type": "boolean"}},
 "settings_change_list": {"status": {"type": "string"}},
 "settings_confirm": {"confirm_fields": {"items": {"type": "string"}, "type": "array"}},
 "settings_submit": {"content": {"type": "object"}, "unresolved": {"items": {"type": "string"}, "type": "array"}},
 "skill_activate": {"delta_sha256": {"type": "string"}, "skill_version_id": {"type": "string"}},
 "skill_delta": {"skill_version_id": {"type": "string"}},
 "skill_draft": {"budget": {"type": "object"}, "data_categories": {"items": {"type": "string"}, "type": "array"}, "instructions": {"type": "string"}, "max_calls": {"type": "string"}, "max_items": {"type": "string"}, "providers": {"items": {"type": "string"}, "type": "array"}, "template_key": {"type": "string"}, "tests": {"items": {"type": "object"}, "type": "array"}, "tools": {"items": {"type": "string"}, "type": "array"}},
 "snapshot_get": {"include_rows": {"type": "string"}, "snapshot_id": {"type": "string"}},
 "snapshot_import": {"as_of": {"type": "string"}, "coverage_basis": {"type": "string"}, "coverage_evidence_source_id": {"type": "string"}, "period_end": {"type": "string"}, "period_start": {"type": "string"}, "source_id": {"type": "string"}},
 "source_batch_open": {"batch_id": {"type": "string"}, "note": {"type": "string"}},
 "source_candidate": {"batch_id": {"type": "string"}, "copy_file_id": {"type": "string"}, "inbox_file_id": {"type": "string"}, "kind": {"type": "string"}, "media_type": {"type": "string"}, "name": {"type": "string"}},
 "source_get": {"include_text": {"type": "string"}, "source_id": {"type": "string"}},
 "source_transition": {"dimension": {"type": "string"}, "reason": {"type": "string"}, "source_id": {"type": "string"}, "to": {"type": "string"}, "version": {"type": "string"}},
 "statement_coverage": {"account_id": {"type": "string"}},
 "statement_get": {"statement_id": {"type": "string"}},
 "statement_import": {"account_id": {"type": "string"}, "account_last4": {"type": "string"}, "closing": {"type": "string"}, "institution": {"type": "string"}, "mapping_id": {"type": "string"}, "opening": {"type": "string"}, "period_end": {"type": "string"}, "period_start": {"type": "string"}, "record_id": {"type": "string"}, "source_id": {"type": "string"}},
 "task_cancel": {"task_version": {"type": "integer"}},
 "task_checkpoint": {"checked_records": {"items": {"type": "string"}, "type": "array"}, "checkpoint": {"type": "object"}, "output": {"type": "object"}, "task_version": {"type": "integer"}},
 "task_create": {"line_ids": {"items": {"type": "string"}, "type": "array"}, "minutes": {"type": "integer"}, "period_id": {"type": "string"}, "purpose": {"type": "string"}, "skill_key": {"type": "string"}, "skill_version_id": {"type": "string"}, "source_ids": {"items": {"type": "string"}, "type": "array"}},
 "task_get": {"task_id": {"type": "string"}},
 "task_operation": {"depends_on": {"items": {"type": "string"}, "type": "array"}, "task_version": {"type": "integer"}},
 "task_restart": {"source_ids": {"items": {"type": "string"}, "type": "array"}, "task_version": {"type": "integer"}},
 "task_run_result": {"epoch": {"type": "string"}, "error": {"type": "string"}, "output": {"type": "object"}, "run_id": {"type": "string"}},
 "task_run_result_manual": {"epoch": {"type": "string"}, "run_id": {"type": "string"}, "source_id": {"type": "string"}},
 "task_run_start": {"host_label": {"type": "string"}, "provider": {"type": "string"}, "task_id": {"type": "string"}, "task_version": {"type": "integer"}},
 "task_switch_provider": {"host_label": {"type": "string"}, "provider": {"type": "string"}, "task_id": {"type": "string"}, "task_version": {"type": "integer"}},
 "tax_worksheets": {"fiscal_year": {"type": "integer"}},
 "timesheet_record": {"rows": {"items": {"type": "object"}, "type": "array"}},
 "transaction_list": {"account_id": {"type": "string"}, "state": {"type": "string"}},
 "transfer_pair": {"line_a": {"type": "string"}, "line_b": {"type": "string"}},
 "trial_balance_import": {"columns": {"type": "object"}},
 "vehicle_rate_set": {"year": {"type": "integer"}},
 "vehicle_set": {"accounts": {"type": "object"}, "names": {"items": {"type": "string"}, "type": "array"}, "ontario_90": {"type": "boolean"}, "opening_km": {"type": "object"}},
 "workpaper_conclude": {"line_id": {"type": "string"}, "note": {"type": "string"}},
 "workpaper_create": {"period_end": {"type": "string"}, "period_start": {"type": "string"}, "template_id": {"type": "string"}, "title": {"type": "string"}},
 "workpaper_export": {"workpaper_id": {"type": "string"}},
 "workpaper_get": {"workpaper_id": {"type": "string"}},
 "workpaper_line_add": {"amount": {"type": "string"}, "assumption_text": {"type": "string"}, "category": {"type": "string"}, "currency": {"type": "string"}, "description": {"type": "string"}, "source_id": {"type": "string"}, "source_type": {"type": "string"}, "supersedes_line_id": {"type": "string"}, "tax_status": {"type": "string"}, "workpaper_id": {"type": "string"}},
 "workpaper_template_activate": {"template_id": {"type": "string"}, "template_sha256": {"type": "string"}}
}$types$::jsonb) e WHERE t.name = e.key;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 58;
UPDATE public.tfai_instance SET schema_head = 58;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
