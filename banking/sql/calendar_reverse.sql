-- Reverse of calendar_base.sql, calendar_run.sql and calendar_out.sql: the functions as they were at schema head 54.
-- What the user marked or set, and an association with a Todoist task, are history of the company: with one of them the migration is not
-- reversed. Deadlines that were only worked out are worked out again.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_calendar_setting) OR EXISTS (SELECT 1 FROM public.tfai_todo_link) OR EXISTS (SELECT 1 FROM public.tfai_deadline_change c WHERE c.origin = 'TODOIST' OR c.new_state = 'DONE')
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'WP-11') THEN
    RAISE EXCEPTION 'E-CALENDAR-HISTORY: deadlines marked as done, calendar settings, Todoist tasks or decisions of the user exist; the WP-11 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'WP-11';
DELETE FROM public.tfai_tool WHERE name = ANY ('{calendar_list,calendar_update,calendar_mark,calendar_set}'::text[]);

SET LOCAL ROLE tfai_bk_owner;
DROP FUNCTION tfai_bk.calendar_step(jsonb, text, jsonb);
RESET ROLE;
DROP TRIGGER tfai_deadline_guard ON public.tfai_deadline;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('CALENDAR_UPDATED', 'EVENT', false, 'Tax calendar updated: ' || coalesce(d ->> 'new', '0') || ' new, ' || coalesce(d ->> 'changed', '0') || ' changed, ' || coalesce(d ->> 'done', '0') || ' done by a recorded return.'),
      ('CALENDAR_MARKED', 'EVENT', true, coalesce(d ->> 'title', 'Deadline') || CASE WHEN d ->> 'done' = 'true' THEN ': marked as done on ' || coalesce(d ->> 'day', '') || '.' ELSE ': opened again.' END),
      ('CALENDAR_SET', 'EVENT', true, 'Tax calendar: reminders ' || coalesce(d ->> 'days', '') || ' day(s) before; Todoist ' || CASE WHEN d ->> 'todoist' = 'true' THEN 'on.' ELSE 'off.' END),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'gst_method_set', 'gst_prepare', 'gst_record', 'gst_list',
                                  'calendar_list', 'calendar_update', 'calendar_mark', 'calendar_set') THEN$a$,
$a$'gst_method_set', 'gst_prepare', 'gst_record', 'gst_list') THEN$a$],
    ['public.tfai_worklist_overview(uuid)',
$a$    'night_backup', v_sets) || public.tfai_home_waits(p_company);$a$,
$a$    'night_backup', v_sets);$a$]];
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
  public.tfai_calendar_rules(), public.tfai_calendar_rule(text), public.tfai_months_after(date, int), public.tfai_calendar_title(text, text, date, date),
  public.tfai_calendar_why(text), public.tfai_calendar_years(uuid, date, date), public.tfai_calendar_gaps(uuid),
  public.tfai_calendar_expected(uuid, date, date), public.tfai_calendar_diff(uuid), public.tfai_deadline_guard(),
  public.tfai_deadline_move(uuid, bigint, bigint, text, text, text, text, date, int, int, date, text), public.tfai_calendar_refresh(uuid, bigint, text),
  public.tfai_calendar_setting_now(uuid), public.tfai_calendar_remittances(uuid), public.tfai_calendar_remind(uuid),
  public.tfai_calendar_deadline_json(public.tfai_deadline, boolean), public.tfai_calendar_list_do(uuid, bigint, jsonb), public.tfai_home_waits(uuid),
  public.tfai_calendar_update_do(uuid, bigint, jsonb), public.tfai_calendar_mark_do(uuid, bigint, jsonb), public.tfai_calendar_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_calendar(uuid, jsonb), public.tfai_todo_companies(boolean), public.tfai_todo_end(text, text),
  public.tfai_todo_text(public.tfai_deadline), public.tfai_calendar_step(jsonb, text, jsonb), public.tfai_tool_calendar_list(jsonb),
  public.tfai_tool_calendar_update(jsonb), public.tfai_tool_calendar_mark(jsonb), public.tfai_tool_calendar_set(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_deadline,tfai_deadline_change,tfai_calendar_setting,tfai_todo_section,tfai_todo_link,tfai_todo_odd,tfai_todo_state}'::text[]);
DROP TABLE public.tfai_todo_state, public.tfai_todo_odd, public.tfai_todo_link, public.tfai_todo_section, public.tfai_calendar_setting, public.tfai_deadline_change, public.tfai_deadline;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 54;
UPDATE public.tfai_instance SET schema_head = 54;
