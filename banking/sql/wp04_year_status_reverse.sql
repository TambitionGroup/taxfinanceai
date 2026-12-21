-- Reverse of wp04_year_status.sql: no year status history, no close checklist, no user decisions; a refusal names no
-- blocking items; schema head 20. Refused once a transition exists (product rule 5: the schema never drops business history; only
-- the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_year_status) THEN
    RAISE EXCEPTION 'E-YEAR-STATUS-HISTORY: year status transitions exist; the WP-04 increment E migration is not reversed';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_user_decision) THEN
    RAISE EXCEPTION 'E-YEAR-STATUS-HISTORY: user decisions exist; the WP-04 increment E migration is not reversed';
  END IF;
END
$chk$;
DO $do$
DECLARE
  v_old text := $a$'producer_kind', 'producer_id', 'exception_id', 'items']) k WHERE j ? k$a$;
  v_new text := $a$'producer_kind', 'producer_id', 'exception_id']) k WHERE j ? k$a$;
  d text := pg_get_functiondef('public.tfai_refusal_detail(text)'::regprocedure);
BEGIN
  IF (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'WP-04 E reverse patch of tfai_refusal_detail: anchor is not found exactly once';
  END IF;
  EXECUTE replace(d, v_old, v_new);
END
$do$;
-- R1B-REV-012: the web channel's list and expected_document_mark as before
DO $do$
DECLARE
  a text := $a$'workpaper_list', 'workpaper_get', 'figure_trace', 'figure_attest',
                                  'decision_list', 'decision_confirm', 'decision_decline') THEN  -- R1B-REV-012$a$;
  b text := $a$'workpaper_list', 'workpaper_get', 'figure_trace', 'figure_attest') THEN$a$;
  d text := pg_get_functiondef('public.tfai_call_entry_app(jsonb, text, text)'::regprocedure);
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'R1B-REV-012 reverse patch of tfai_call_entry_app: anchor is not found exactly once';
  END IF;
  EXECUTE replace(d, a, b);
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_tool_expected_document_mark(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_expected_document_mark_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool IN ('year_status_transition', 'expected_document_mark');
DELETE FROM public.tfai_tool WHERE name IN ('decision_list', 'decision_confirm', 'decision_decline');
DROP FUNCTION public.tfai_tool_decision_list(jsonb), public.tfai_tool_decision_confirm(jsonb),
  public.tfai_tool_decision_decline(jsonb), public.tfai_decision_subject_year_status(uuid, jsonb),
  public.tfai_decision_subject_expected_mark(uuid, jsonb), public.tfai_user_decision_decline_do(uuid, bigint, jsonb),
  public.tfai_user_decision_done(uuid, bigint, uuid, jsonb), public.tfai_user_decision_claim(uuid, bigint, jsonb),
  public.tfai_user_decision_list_do(uuid, jsonb), public.tfai_user_act(text, jsonb),
  public.tfai_user_decision_ready(uuid, bigint, text, jsonb, jsonb), public.tfai_user_decision_open(uuid, bigint, text, jsonb),
  public.tfai_user_decision_gate(), public.tfai_user_decision_json(public.tfai_user_decision, text),
  public.tfai_user_decision_subject(uuid, text, jsonb), public.tfai_user_decision_sha(jsonb);
DROP TABLE public.tfai_user_decision;
DROP FUNCTION public.tfai_user_decision_guard();
DROP TABLE public.tfai_user_decision_tool;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_user_decision', 'tfai_user_decision_tool');
DELETE FROM public.tfai_tool WHERE name IN ('close_checklist', 'year_status_transition');
DROP FUNCTION public.tfai_tool_close_checklist(jsonb), public.tfai_tool_year_status_transition(jsonb),
  public.tfai_year_status_transition_do(uuid, bigint, jsonb),
  public.tfai_year_status_record(uuid, public.tfai_fiscal_period, bigint, text, text, text, jsonb),
  public.tfai_close_checklist_do(uuid, jsonb), public.tfai_year_history(uuid, uuid),
  public.tfai_close_dates(public.tfai_fiscal_period, jsonb), public.tfai_close_sha(jsonb),
  public.tfai_close_blocking(jsonb, text), public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date),
  public.tfai_close_high_critical(uuid, date, date),
  public.tfai_close_item(text, uuid, text, text, text, text, text, jsonb),
  public.tfai_exception_span(uuid, public.tfai_exception), public.tfai_year_state(uuid, public.tfai_fiscal_period),
  public.tfai_year_state_rank(text);
DROP TABLE public.tfai_year_status;
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_year_status';
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 20;
UPDATE public.tfai_instance SET schema_head = 20;
