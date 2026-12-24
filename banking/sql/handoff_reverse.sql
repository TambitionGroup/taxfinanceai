-- WP-07 reverse. Refused once a work task or a Skill of the AI hosts exists: that history is not thrown away by a migration.
DO $guard$
BEGIN
  SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
  IF EXISTS (SELECT 1 FROM public.tfai_work_task) OR EXISTS (SELECT 1 FROM public.tfai_skill_version WHERE spec ->> 'kind' = 'HOST') THEN RAISE EXCEPTION 'E-HANDOFF-HISTORY'; END IF;
  RESET ROLE;
END
$guard$;

DELETE FROM public.tfai_tool WHERE name IN ('task_checkpoint', 'task_cancel', 'task_restart', 'task_operation', 'instructions_get', 'skill_test', 'skill_release_activate');
UPDATE public.tfai_tool SET description = 'Draft a company Skill version from an enabled template, optionally narrowed (providers, data categories, budget, items).' WHERE name = 'skill_draft';
UPDATE public.tfai_tool SET description = 'Create a task for an ACTIVE Skill over this company''s lines; budget from the policy.' WHERE name = 'task_create';
UPDATE public.tfai_tool SET description = 'A task and its runs; access resolves an expired run as ABANDONED (no automatic retry).' WHERE name = 'task_get';
UPDATE public.tfai_tool SET description = 'Tasks and runs (no recovery).' WHERE name = 'task_list';
UPDATE public.tfai_tool SET description = 'Start a run: policy, category and budget guards, one reserved call, 5-minute lease, masked request for the adapter.' WHERE name = 'task_run_start';
UPDATE public.tfai_tool SET description = 'Owner: switch an unfinished task to another permitted provider: the running run is rejected as stale, the task pauses with epoch + 1 and a checkpoint; budgets are kept; a new run starts only when the user starts it.' WHERE name = 'task_switch_provider';
DELETE FROM public.tfai_skill_template WHERE spec ->> 'kind' = 'HOST';
DROP TRIGGER tfai_work_note ON public.tfai_proposal;
DROP TRIGGER tfai_work_note ON public.tfai_extraction_record;
DROP TRIGGER tfai_work_note ON public.tfai_supplier_document;
DROP TRIGGER tfai_work_note ON public.tfai_workpaper;
DROP TRIGGER tfai_work_note ON public.tfai_workpaper_line;
DROP TRIGGER tfai_work_note ON public.tfai_recon_run;
DROP TRIGGER tfai_requirement_guard ON public.tfai_requirement;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  v_input jsonb := coalesce(p_input, '{}'::jsonb);
  v_work jsonb;
  v_gate jsonb;
BEGIN$a$,
$a$  v_input jsonb := coalesce(p_input, '{}'::jsonb);
BEGIN$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  -- WP-07 (FU-12): instructions_get works without a company; with one, every rule of a company tool applies
  IF p_tool = 'instructions_get' AND v_input ? 'company_id' THEN t.needs_company := true; END IF;
  IF t.needs_company THEN
    v_raw :=$a$,
$a$  IF t.needs_company THEN
    v_raw :=$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
$a$  -- WP-07 (FU-6 point 5): what a call says about its work task is read here and not by the tool
  v_work := v_input;
  IF t.needs_company THEN
    v_input := v_input - public.tfai_work_keys(public.tfai_ctx_company_id(), p_tool, v_input);
  END IF;
  -- WP-01 GATE-006: a tool that declares$a$,
$a$  -- WP-01 GATE-006: a tool that declares$a$],
    ['public.tfai_api_call(text, jsonb, jsonb)',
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
    END IF;$a$,
$a$  BEGIN
    EXECUTE format('SELECT public.%I($1)', t.fn) INTO v_res USING v_input;$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'tax_worksheets', 'cpa_package',
                                  'task_list', 'task_get', 'task_cancel', 'task_restart', 'task_operation', 'skill_test', 'skill_release_activate', 'skill_template_list', 'instructions_get') THEN$a$,
$a$'tax_worksheets', 'cpa_package') THEN$a$],
    ['public.tfai_api_tools_bound(jsonb)',
$a$'name', t.name, 'description', t.description, 'read_only', t.read_only, 'input_schema', public.tfai_tool_schema(t.name)) ORDER BY t.name), '[]')
           FROM public.tfai_tool t),
           'instructions', public.tfai_instructions_json(NULL, public.tfai_instructions_version(NULL)))$a$,
$a$'name', t.name, 'description', t.description, 'read_only', t.read_only) ORDER BY t.name), '[]')
           FROM public.tfai_tool t))$a$],
    ['public.tfai_contract_digest()',
$a$t.locks_company::text, t.description, coalesce(t.params::text, ''), t.types::text)$a$,
$a$t.locks_company::text, t.description)$a$],
    ['public.tfai_tool_worklist(jsonb)',
$a$    || public.tfai_work_worklist(public.tfai_ctx_company_id())  -- WP-07 (FU-12, FU-22)
    || jsonb_build_object('settings', ($a$,
$a$    || jsonb_build_object('settings', ($a$],
    ['public.tfai_tool_skill_draft(jsonb)',
$a$  IF public.tfai_skill_is_host(tpl.spec) THEN RETURN public.tfai_skill_host_draft_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  v_spec := tpl.spec;
$a$,
$a$  v_spec := tpl.spec;
$a$],
    ['public.tfai_tool_skill_activate(jsonb)',
$a$  PERFORM public.tfai_require('ACTIVATE_SKILL');
  IF EXISTS (SELECT 1 FROM public.tfai_skill_version v WHERE v.id = public.tfai_uuid(p->>'skill_version_id') AND public.tfai_skill_is_host(v.spec)) THEN RETURN public.tfai_skill_host_activate(p); END IF;
$a$,
$a$  PERFORM public.tfai_require('ACTIVATE_SKILL');
$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('WORK_TASK_WAITING', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' waits for an answer of the user.'),
      ('WORK_TASK_TIMED_OUT', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' was not finished in time and stopped.'),
      ('WORK_TASK_CANCELLED', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' stopped by the user.'),
      ('WORK_TASK_DONE', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' done.'),
      ('SKILL_ACTIVATED', 'EVENT', false, 'Skill ' || coalesce(d ->> 'key', '') || ' version ' || coalesce(d ->> 'version_no', '') || ' activated.'),
      ('OUTPUT_WRITTEN', 'EVENT', false,$a$,
$a$      ('OUTPUT_WRITTEN', 'EVENT', false,$a$]];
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

DROP FUNCTION
  public.tfai_tool_task_create(jsonb), public.tfai_tool_task_get(jsonb), public.tfai_tool_task_list(jsonb), public.tfai_tool_task_run_start(jsonb),
  public.tfai_tool_task_switch_provider(jsonb);
ALTER FUNCTION public.tfai_r0_task_create(jsonb) RENAME TO tfai_tool_task_create;
ALTER FUNCTION public.tfai_r0_task_get(jsonb) RENAME TO tfai_tool_task_get;
ALTER FUNCTION public.tfai_r0_task_list(jsonb) RENAME TO tfai_tool_task_list;
ALTER FUNCTION public.tfai_r0_task_run_start(jsonb) RENAME TO tfai_tool_task_run_start;
ALTER FUNCTION public.tfai_r0_task_switch_provider(jsonb) RENAME TO tfai_tool_task_switch_provider;
DROP FUNCTION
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
  public.tfai_work_worklist(uuid), public.tfai_tool_schema(text), public.tfai_skill_host_activate(jsonb), public.tfai_tool_task_checkpoint(jsonb),
  public.tfai_tool_task_cancel(jsonb), public.tfai_tool_task_restart(jsonb), public.tfai_tool_task_operation(jsonb),
  public.tfai_tool_instructions_get(jsonb), public.tfai_tool_skill_test(jsonb), public.tfai_tool_skill_release_activate(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DROP POLICY tfai_skill_version_svc_insert ON public.tfai_skill_version;
REVOKE INSERT ON public.tfai_skill_version FROM tfai_svc;
ALTER TABLE public.tfai_tool DROP COLUMN types;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_work_task', 'tfai_work_checkpoint', 'tfai_work_object', 'tfai_work_operation', 'tfai_work_call', 'tfai_skill_test');
DROP TABLE public.tfai_skill_test, public.tfai_work_call, public.tfai_work_operation, public.tfai_work_object, public.tfai_work_checkpoint, public.tfai_work_task;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 57;
UPDATE public.tfai_instance SET schema_head = 57;
