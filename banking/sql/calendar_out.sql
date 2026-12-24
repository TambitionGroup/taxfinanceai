-- WP-11, part 3: the lines of the Daily Log, the tools, the entry of the Worker's daily run, and the schema head.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('CALENDAR_UPDATED', 'EVENT', false, 'Tax calendar updated: ' || coalesce(d ->> 'new', '0') || ' new, ' || coalesce(d ->> 'changed', '0') || ' changed, ' || coalesce(d ->> 'done', '0') || ' done by a recorded return.'),
      ('CALENDAR_MARKED', 'EVENT', true, coalesce(d ->> 'title', 'Deadline') || CASE WHEN d ->> 'done' = 'true' THEN ': marked as done on ' || coalesce(d ->> 'day', '') || '.' ELSE ': opened again.' END),
      ('CALENDAR_SET', 'EVENT', true, 'Tax calendar: reminders ' || coalesce(d ->> 'days', '') || ' day(s) before; Todoist ' || CASE WHEN d ->> 'todoist' = 'true' THEN 'on.' ELSE 'off.' END),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'gst_method_set', 'gst_prepare', 'gst_record', 'gst_list') THEN$a$,
$a$'gst_method_set', 'gst_prepare', 'gst_record', 'gst_list',
                                  'calendar_list', 'calendar_update', 'calendar_mark', 'calendar_set') THEN$a$],
    ['public.tfai_worklist_overview(uuid)',
$a$    'night_backup', v_sets);$a$,
$a$    'night_backup', v_sets) || public.tfai_home_waits(p_company);$a$]];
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

CREATE FUNCTION public.tfai_tool_calendar_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_calendar_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_calendar_update(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_calendar_update_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_calendar_mark(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('calendar_mark', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_calendar_mark_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_calendar_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  v := public.tfai_user_act('calendar_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_calendar_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

REVOKE ALL ON FUNCTION
  public.tfai_calendar_rules(), public.tfai_calendar_rule(text), public.tfai_months_after(date, int), public.tfai_calendar_title(text, text, date, date),
  public.tfai_calendar_why(text), public.tfai_calendar_years(uuid, date, date), public.tfai_calendar_gaps(uuid),
  public.tfai_calendar_expected(uuid, date, date), public.tfai_calendar_diff(uuid), public.tfai_deadline_guard(),
  public.tfai_deadline_move(uuid, bigint, bigint, text, text, text, text, date, int, int, date, text), public.tfai_calendar_refresh(uuid, bigint, text),
  public.tfai_calendar_setting_now(uuid), public.tfai_calendar_remittances(uuid), public.tfai_calendar_remind(uuid),
  public.tfai_calendar_deadline_json(public.tfai_deadline, boolean), public.tfai_calendar_list_do(uuid, bigint, jsonb), public.tfai_home_waits(uuid),
  public.tfai_calendar_update_do(uuid, bigint, jsonb), public.tfai_calendar_mark_do(uuid, bigint, jsonb), public.tfai_calendar_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_calendar(uuid, jsonb), public.tfai_todo_companies(boolean), public.tfai_todo_end(text, text),
  public.tfai_todo_text(public.tfai_deadline), public.tfai_calendar_step(jsonb, text, jsonb), public.tfai_tool_calendar_list(jsonb),
  public.tfai_tool_calendar_update(jsonb), public.tfai_tool_calendar_mark(jsonb), public.tfai_tool_calendar_set(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_calendar_list_do(uuid, bigint, jsonb), public.tfai_calendar_update_do(uuid, bigint, jsonb), public.tfai_calendar_mark_do(uuid, bigint, jsonb), public.tfai_calendar_set_do(uuid, bigint, jsonb),
  public.tfai_tool_calendar_list(jsonb), public.tfai_tool_calendar_update(jsonb), public.tfai_tool_calendar_mark(jsonb), public.tfai_tool_calendar_set(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_calendar_step(jsonb, text, jsonb) TO tfai_bk_owner;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- the daily run has no user: it comes on the login of the Worker's own module (tfai_backup), as the wake-up of the agent does
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
CREATE FUNCTION tfai_bk.calendar_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_calendar_step(p_binding, p_step, p) $fn$;
REVOKE ALL ON FUNCTION tfai_bk.calendar_step(jsonb, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.calendar_step(jsonb, text, jsonb) TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('calendar_list', 'tfai_tool_calendar_list', 'DENY_CALENDAR_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{details,all}',
   'The tax calendar of the company for the next 15 months: T2 return, corporate tax balance and instalments, GST/HST returns and instalments, T4 and T5 slips, each with its day, how it was worked out, the CRA source and what does not apply and why; '
   || 'open payroll remittances; settings that are missing (gaps); what the settings give now and the calendar does not say yet (pending); reminders and the state of the Todoist sync. details true adds the changes with their reasons, all true also older and replaced ones.'),
  ('calendar_update', 'tfai_tool_calendar_update', 'DENY_CALENDAR_UPDATE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{}',
   'Work out the tax calendar again from the accepted settings and the records now, instead of waiting for the daily run. Every changed day keeps its old day, its new day and the reason.'),
  ('calendar_mark', 'tfai_tool_calendar_mark', 'DENY_CALENDAR_MARK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{deadline_id,done,day,reason}',
   'Mark a deadline of the tax calendar as done (done true, day YYYY-MM-DD, today when left out) or open it again (done false). A GST/HST return is done when it is recorded with gst_record. Over MCP the user confirms it on the page Decisions.'),
  ('calendar_set', 'tfai_tool_calendar_set', 'DENY_CALENDAR_SET', NULL, NULL, false, 'MANAGE_SETTINGS', false, false, '{remind_days,todoist}',
   'Set the reminders of the tax calendar in the Daily Log (remind_days: up to six whole numbers from 0 to 120, days before the day itself) and whether the company''s deadlines go to Todoist (todoist true or false). Over MCP the user confirms it on the page Decisions.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
  SELECT x, 'tfai_decision_subject_calendar', 'WP-11' FROM unnest('{calendar_mark,calendar_set}'::text[]) x;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 55;
UPDATE public.tfai_instance SET schema_head = 55;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
