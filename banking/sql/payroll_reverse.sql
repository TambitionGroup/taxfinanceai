-- Reverse of payroll_base.sql, payroll_calc.sql and payroll_out.sql: the functions as they were at schema head 50. Employees, timesheets
-- and pay lines are dropped with their tables; the files already in the Owner's Google Drive stay where they are.
-- A pay that was final is a payroll record the company must keep, and so is a decision of the user: with one of them the migration is
-- not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_employee)
     OR EXISTS (SELECT 1 FROM public.tfai_pay_line WHERE state IN ('FINAL', 'REOPENED'))
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'WP-14') THEN
    RAISE EXCEPTION 'E-PAYROLL-HISTORY: employees, final pay lines or decisions of the user exist; the WP-14 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'WP-14';
DELETE FROM public.tfai_tool WHERE name = ANY ('{employee_set,payroll_settings_set,payroll_rates_confirm,payroll_period_open,timesheet_record,payroll_amount_set,payroll_opening_set,payroll_calculate,payslip_return,payroll_reopen,payroll_remittance_match,payroll_entry_propose,payroll_status,employee_sin_set}'::text[]);
DROP TRIGGER tfai_source_payslip_back ON public.tfai_source_record;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_output_kinds() RETURNS TABLE (report text, no text, title text, folder text, formats text[], basis text, fn text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('MISSING_DOCUMENTS', '17', 'Missing documents', '50-Corp-Reports/YYYY', '{PDF,XLSX}'::text[], 'FISCAL', 'tfai_report_missing_documents')
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_folder_private(p_folder text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_folder, '') ~* '(pay[^a-z/]*(roll|stub|slip)|time[^a-z/]*sheet)'
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_order(uuid, bigint, text, int, text, jsonb)',
$a$BEGIN
  IF p_report NOT IN ('EMPLOYEE_LIST', 'T4_DRAFTS') THEN  -- text of a document never becomes a mark for an employee's number
    p_spec := replace(p_spec::text, '{{SIN:', '{ {SIN:')::jsonb;
    v_totals := public.tfai_output_totals(p_spec);
    v_sha := encode(sha256(convert_to(p_spec::text, 'UTF8')), 'hex');
  END IF;
  SELECT * INTO k FROM public.tfai_output_kinds() x WHERE x.report = p_report;$a$,
$a$BEGIN
  SELECT * INTO k FROM public.tfai_output_kinds() x WHERE x.report = p_report;$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('EMPLOYEE_RECORDED', 'EVENT', true, 'Employee ' || coalesce(d ->> 'code', '') || ' recorded, version ' || coalesce(d ->> 'version', '') || '.'),
      ('EMPLOYEE_SIN_SET', 'EVENT', false, 'The private number of employee ' || coalesce(d ->> 'code', '') || ' was recorded, encrypted.'),
      ('PAYROLL_SETTING_CHANGED', 'EVENT', true, 'Payroll setting changed: remitter type ' || coalesce(d ->> 'remitter', '') || ' from ' || coalesce(d ->> 'effective_from', '') || '.'),
      ('PAYROLL_RATES_CONFIRMED', 'EVENT', true, 'Payroll rates confirmed: ' || coalesce(d ->> 'pack', '') || '.'),
      ('PAY_PERIOD_OPENED', 'EVENT', false, 'Pay period ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || ' opened: ' || coalesce(d ->> 'timesheets', '0') || ' timesheets.'),
      ('TIMESHEET_ACCEPTED', 'EVENT', true, 'Timesheet of ' || coalesce(d ->> 'code', '') || ' accepted, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
      ('TIMESHEET_REFUSED', 'EVENT', false, 'Timesheet of ' || coalesce(d ->> 'code', '') || ' not accepted, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || ': ' || coalesce(d ->> 'findings', '') || '.'),
      ('PAYROLL_AMOUNT_SET', 'EVENT', true, 'Payroll amount confirmed for ' || coalesce(d ->> 'code', '') || ': ' || coalesce(d ->> 'kind', '') || '.'),
      ('PAYROLL_OPENING_SET', 'EVENT', true, 'Opening payroll figures confirmed for ' || coalesce(d ->> 'code', '') || ', ' || coalesce(d ->> 'year', '') || '.'),
      ('PAYROLL_CALCULATED', 'EVENT', true, 'Payroll calculated, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || ': ' || coalesce(d ->> 'pay_slips', '0') || ' pay slips.'),
      ('PAYSLIP_RETURNED', 'EVENT', true, 'The pay slip put back for ' || coalesce(d ->> 'code', '') || ' ' || coalesce(d ->> 'result', '') || '.'),
      ('PAYSLIP_OLD_VERSION', 'EVENT', false, 'A pay slip put back is an old version: ' || coalesce(d ->> 'name', '') || '.'),
      ('PAY_LINE_FINAL', 'EVENT', true, 'Pay of ' || coalesce(d ->> 'code', '') || ' final, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
      ('PAY_PERIOD_REOPENED', 'EVENT', true, 'Pay period ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || ' opened again.'),
      ('PAYROLL_PAYMENT_MATCHED', 'EVENT', true, 'Payroll remittance matched to a bank line, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
      ('PAYROLL_PAYMENT_WITHDRAWN', 'EVENT', true, 'Match of a payroll remittance withdrawn, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
      ('PAYROLL_ENTRY_PROPOSED', 'EVENT', true, 'Payroll entry proposed.'),
      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$,
$a$      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$          'files', v_old.files) END);
      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN  -- the ciphertext; only the Worker can read it
        v_output := v_output || jsonb_build_object('secrets', (SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', e.id, 'cipher', e.sin_cipher, 'key', e.sin_key) ORDER BY e.code), '[]'::jsonb)
          FROM public.tfai_employee e WHERE e.company_id = o.company_id AND e.sin_cipher IS NOT NULL AND strpos(o.spec::text, '{{SIN:' || e.id || '}}') > 0));
      END IF;
    END IF;$a$,
$a$          'files', v_old.files) END);
    END IF;$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$  v_scan jsonb;$a$,
$a$  v_scan jsonb := public.tfai_scan(p_text);$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$BEGIN
  p_text := public.tfai_source_sin_mask(p_company, p_source, p_text);
  v_scan := public.tfai_scan(p_text);
  SELECT * INTO s FROM public.tfai_source_record$a$,
$a$BEGIN
  SELECT * INTO s FROM public.tfai_source_record$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$  PERFORM public.tfai_timesheet_read(p_company, p_source, p_text);
  RETURN jsonb_build_object('outcome', 'EXTRACTED',$a$,
$a$  RETURN jsonb_build_object('outcome', 'EXTRACTED',$a$],
    ['public.tfai_agent_parse_source(uuid, jsonb)',
$a$    v_text := public.tfai_source_sin_mask(v_cid, v_sid, public.tfai_format_utf8(v_bytes));
    SELECT t.body INTO v_body$a$,
$a$    v_text := public.tfai_format_utf8(v_bytes);
    SELECT t.body INTO v_body$a$],
    ['public.tfai_refusal_detail(text)',
$a$'exception_id', 'items', 'account',
                                     'employee', 'employees', 'periods', 'pack', 'findings', 'holiday', 'pay_date', 'until', 'final_until', 'year', 'allowed', 'min', 'max']$a$,
$a$'exception_id', 'items', 'account']$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'worklist', 'output_request', 'output_list', 'employee_set', 'employee_sin_set', 'payroll_settings_set', 'payroll_rates_confirm',
                                  'payroll_period_open', 'timesheet_record', 'payroll_amount_set', 'payroll_opening_set', 'payroll_calculate', 'payslip_return',
                                  'payroll_reopen', 'payroll_remittance_match', 'payroll_entry_propose', 'payroll_status') THEN$a$,
$a$'worklist') THEN$a$],
    ['public.tfai_intake_capabilities()',
$a$'PAYROLL', 'DELIVERED'$a$,
$a$'PAYROLL', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED'$a$]];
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
  public.tfai_sin_mask(text), public.tfai_source_folder_kind(uuid, uuid), public.tfai_source_sin_mask(uuid, uuid, text), public.tfai_payroll_packs(),
  public.tfai_payroll_pack_sha(jsonb), public.tfai_payroll_pack_for(uuid, date), public.tfai_easter(int), public.tfai_holidays(text, int), public.tfai_cra_due(date),
  public.tfai_pay_money(jsonb, text), public.tfai_pay_choice(jsonb, text, text[]), public.tfai_pay_date(jsonb, text, boolean),
  public.tfai_pay_number(jsonb, text, numeric, numeric), public.tfai_employee_row(uuid, jsonb), public.tfai_employee_at(uuid, uuid, date),
  public.tfai_employee_json(public.tfai_employee, date), public.tfai_employee_set_do(uuid, bigint, jsonb), public.tfai_payroll_stale(uuid, uuid, date),
  public.tfai_employee_sin_set_do(uuid, bigint, jsonb), public.tfai_payroll_remitter(uuid, date), public.tfai_payroll_settings_set_do(uuid, bigint, jsonb),
  public.tfai_payroll_rates_confirm_do(uuid, bigint, jsonb), public.tfai_pay_period_row(uuid, jsonb), public.tfai_period_employees(public.tfai_pay_period),
  public.tfai_timesheet_spec(public.tfai_pay_period, public.tfai_timesheet, text, text), public.tfai_payroll_period_open_do(uuid, bigint, jsonb),
  public.tfai_timesheet_rows(text), public.tfai_hours(uuid, uuid, date, date), public.tfai_timesheet_take(uuid, uuid, uuid, jsonb, text, bigint, text),
  public.tfai_timesheet_read(uuid, uuid, text), public.tfai_timesheet_record_do(uuid, bigint, jsonb),
  public.tfai_payroll_annual_tax(jsonb, numeric, numeric, numeric, numeric, numeric), public.tfai_payroll_deductions(jsonb, jsonb),
  public.tfai_pay_periods_in_year(text, date), public.tfai_payroll_ytd(uuid, uuid, date), public.tfai_holiday_pay(uuid, uuid, date),
  public.tfai_payroll_line_calc(uuid, public.tfai_pay_period, uuid), public.tfai_payroll_amount_set_do(uuid, bigint, jsonb),
  public.tfai_payroll_opening_set_do(uuid, bigint, jsonb), public.tfai_payroll_remit(uuid, int), public.tfai_payroll_bank(uuid, int),
  public.tfai_payroll_entry(uuid, uuid), public.tfai_pack_name(text), public.tfai_payslip_spec(public.tfai_pay_line, public.tfai_pay_period),
  public.tfai_period_summary_spec(public.tfai_pay_period), public.tfai_pay_line_json(public.tfai_pay_line), public.tfai_payroll_calculate_do(uuid, bigint, jsonb),
  public.tfai_payroll_settle(uuid, uuid, int, bigint), public.tfai_payslip_back(), public.tfai_payroll_source(uuid, jsonb), public.tfai_pay_line_row(uuid, jsonb),
  public.tfai_payslip_return_do(uuid, bigint, jsonb), public.tfai_payroll_reopen_do(uuid, bigint, jsonb), public.tfai_payroll_remittance_match_do(uuid, bigint, jsonb),
  public.tfai_payroll_entry_plan_do(uuid, bigint, jsonb), public.tfai_payroll_entry_link_do(uuid, bigint, uuid, uuid), public.tfai_payroll_today(),
  public.tfai_payroll_remit_json(uuid, date), public.tfai_payroll_remit_live(uuid, int), public.tfai_payroll_year(uuid, int, boolean),
  public.tfai_report_payroll_register(uuid, int, public.tfai_fiscal_period), public.tfai_report_payroll_remittances(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_employee_list(uuid, int, public.tfai_fiscal_period), public.tfai_report_t4_drafts(uuid, int, public.tfai_fiscal_period),
  public.tfai_payroll_status_do(uuid, bigint, jsonb), public.tfai_decision_subject_payroll(uuid, jsonb), public.tfai_payroll_input(jsonb),
  public.tfai_tool_employee_sin_set(jsonb), public.tfai_tool_employee_set(jsonb), public.tfai_tool_payroll_settings_set(jsonb),
  public.tfai_tool_payroll_rates_confirm(jsonb), public.tfai_tool_payroll_period_open(jsonb), public.tfai_tool_timesheet_record(jsonb),
  public.tfai_tool_payroll_amount_set(jsonb), public.tfai_tool_payroll_opening_set(jsonb), public.tfai_tool_payroll_calculate(jsonb),
  public.tfai_tool_payslip_return(jsonb), public.tfai_tool_payroll_reopen(jsonb), public.tfai_tool_payroll_remittance_match(jsonb),
  public.tfai_tool_payroll_entry_propose(jsonb), public.tfai_tool_payroll_status(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_employee,tfai_employee_version,tfai_payroll_setting,tfai_payroll_pack_use,tfai_pay_period,tfai_timesheet,tfai_timesheet_reading,tfai_pay_amount,tfai_pay_opening,tfai_pay_line,tfai_payroll_payment,tfai_payroll_proposal}'::text[]);
DROP TABLE public.tfai_payroll_proposal, public.tfai_payroll_payment, public.tfai_pay_line, public.tfai_pay_opening, public.tfai_pay_amount, public.tfai_timesheet_reading, public.tfai_timesheet, public.tfai_pay_period, public.tfai_payroll_pack_use, public.tfai_payroll_setting, public.tfai_employee_version, public.tfai_employee;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 50;
UPDATE public.tfai_instance SET schema_head = 50;
