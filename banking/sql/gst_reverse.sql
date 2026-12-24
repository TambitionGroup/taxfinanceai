-- Reverse of gst_base.sql, gst_run.sql and gst_out.sql: the functions as they were at schema head 52.
-- A method, a draft of a return and a record of the user are history of the company: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_gst_method) OR EXISTS (SELECT 1 FROM public.tfai_gst_return) OR EXISTS (SELECT 1 FROM public.tfai_gst_event)
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'WP-18') THEN
    RAISE EXCEPTION 'E-GST-HISTORY: GST/HST methods, drafts of returns, records or decisions of the user exist; the WP-18 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'WP-18';
DELETE FROM public.tfai_tool WHERE name = ANY ('{gst_method_set,gst_prepare,gst_record,gst_list}'::text[]);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('GST_RETURN', '', 'GST-HST return', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'EVENT', ''),
    ('GST_ACCOUNT', '12', 'HST continuity', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_gst_account'),
    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$,
$a$    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('GST_METHOD_SET', 'EVENT', true, 'GST/HST method: ' || CASE d ->> 'method' WHEN 'QUICK' THEN 'Quick Method' ELSE 'regular method' END || ' from ' || coalesce(d ->> 'from', '') || ', confirmed.'),
      ('GST_RETURN_PREPARED', CASE WHEN d ->> 'running' = 'true' THEN 'EVENT' ELSE 'REMINDER' END, false, 'GST/HST return ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || CASE WHEN d ->> 'amend' = 'true' THEN ': the documents say something else than the filed return, a new draft is ready. Ask the CRA for the change.' WHEN d ->> 'running' = 'true' THEN ': preview of the running period prepared.' ELSE ': draft prepared. You or the CPA file it.' END),
      ('GST_RECORDED', 'EVENT', true, 'GST/HST: ' || CASE d ->> 'kind' WHEN 'FILED' THEN 'return filed' WHEN 'ASSESSED' THEN 'assessment recorded' WHEN 'PAID' THEN 'payment recorded' WHEN 'REFUND' THEN 'refund received' WHEN 'INSTALMENT' THEN 'instalment recorded' WHEN 'ADJUSTMENT' THEN 'adjustment recorded' WHEN 'BALANCE' THEN 'balance of the CRA recorded' ELSE 'a record was withdrawn' END || coalesce(', period to ' || (d ->> 'to'), '') || '.'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'mileage_record', 'cost_entry', 'cost_list',
                                  'gst_method_set', 'gst_prepare', 'gst_record', 'gst_list') THEN$a$,
$a$'mileage_record', 'cost_entry', 'cost_list') THEN$a$]];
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
  public.tfai_gst_quick_rates(), public.tfai_gst_method_on(uuid, date), public.tfai_gst_events(uuid), public.tfai_gst_basis(uuid), public.tfai_gst_periods(uuid),
  public.tfai_gst_ready(uuid), public.tfai_gst_method_json(public.tfai_gst_method), public.tfai_gst_money(text, text, int, boolean),
  public.tfai_gst_method_set_do(uuid, bigint, jsonb), public.tfai_gst_document_key(uuid, jsonb), public.tfai_gst_documents(uuid, text, date, date), public.tfai_gst_filed(uuid),
  public.tfai_gst_rate_of(bigint, bigint, date), public.tfai_gst_credits(uuid, date, date, text), public.tfai_gst_quick_test(uuid, date, bigint),
  public.tfai_gst_compute(uuid, date, date, text), public.tfai_gst_checks(uuid, date, date, jsonb), public.tfai_gst_changes(uuid, public.tfai_gst_event),
  public.tfai_gst_account(uuid), public.tfai_gst_lines(uuid, date, date), public.tfai_gst_instalments(uuid, date, date),
  public.tfai_gst_period_json(uuid, date, date, date, boolean), public.tfai_gst_prepare_do(uuid, bigint, jsonb), public.tfai_gst_record_do(uuid, bigint, jsonb),
  public.tfai_gst_problems(uuid, jsonb, jsonb), public.tfai_gst_list_do(uuid, bigint, jsonb), public.tfai_decision_subject_gst(uuid, jsonb),
  public.tfai_gst_code_text(text), public.tfai_gst_line_text(text), public.tfai_gst_return_spec(uuid, public.tfai_gst_return, date),
  public.tfai_report_gst_account(uuid, int, public.tfai_fiscal_period), public.tfai_tool_gst_method_set(jsonb), public.tfai_tool_gst_prepare(jsonb),
  public.tfai_tool_gst_record(jsonb), public.tfai_tool_gst_list(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_gst_method,tfai_gst_return,tfai_gst_event}'::text[]);
DROP TABLE public.tfai_gst_event, public.tfai_gst_return, public.tfai_gst_method;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 52;
UPDATE public.tfai_instance SET schema_head = 52;
