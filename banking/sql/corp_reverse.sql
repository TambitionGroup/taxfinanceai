-- Reverse of corp_base.sql, corp_run.sql and corp_out.sql: the functions as they were at schema head 55.
-- An entry of a register and a decision of the user are history of the company: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_register_entry) OR EXISTS (SELECT 1 FROM public.tfai_user_decision d WHERE d.tool = 'register_set') OR EXISTS (SELECT 1 FROM public.tfai_deadline d WHERE d.rule_id = 'SHAREHOLDER-LOAN') THEN
    RAISE EXCEPTION 'E-REGISTER-HISTORY: entries of the registers or decisions of the user exist; the WP-15 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'WP-15';
DELETE FROM public.tfai_tool WHERE name = ANY ('{register_set,register_list}'::text[]);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('VEHICLE_COSTS', '23', 'Vehicle parking and tolls', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_vehicle'),
    ('FIXED_ASSETS', '01', 'Fixed asset register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_assets'),
    ('DEFERRALS', '02', 'Prepaid and accrued amounts', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_deferrals'),
    ('INVESTMENTS', '03', 'Investments and slips received', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_investments'),
    ('LOANS', '04', 'Loans and leases', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_loans'),
    ('SHAREHOLDER_ACCOUNTS', '05', 'Shareholder accounts', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_shareholders'),
    ('OWNER_PAID', '06', 'Expenses paid by the owner', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_owner_paid'),
    ('DIVIDENDS', '07', 'Dividends declared and paid', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_dividends'),
    ('PARTIES', '10', 'Customers and suppliers', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_parties'),
    ('RECURRING_PAYMENTS', '11', 'Recurring payments', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_recurring'),
    ('CRA_ACCOUNTS', '13', 'Accounts with the CRA', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_cra'),
    ('RECONCILIATION_SUMMARY', '16', 'Bank and card reconciliation', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_bank_summary'),
    ('FOREIGN_CURRENCY', '18', 'Foreign currency', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_foreign'),
    ('MONTHLY_RESULTS', '19', 'Monthly results', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_results'),
    ('CASH_FORECAST', '20', 'Cash forecast 13 weeks', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_forecast')$a$,
$a$    ('VEHICLE_COSTS', '23', 'Vehicle parking and tolls', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_vehicle')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('REGISTERS_SET', 'EVENT', true, 'Registers: ' || coalesce(d ->> 'entries', '0') || ' entries recorded (' || coalesce(d ->> 'kinds', '') || ').'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'calendar_list', 'calendar_update', 'calendar_mark', 'calendar_set', 'register_set', 'register_list') THEN$a$,
$a$'calendar_list', 'calendar_update', 'calendar_mark', 'calendar_set') THEN$a$],
    ['public.tfai_calendar_rules()',
$a$'2026-12-01', '2026-12-24', 'First version'),
    ('SHAREHOLDER-LOAN', 1, 'Shareholder loan repayment', '{"months": 12}',
     'https://fin.canada.ca/drleg-apl/2023/nwmm-amvm-0423-n-eng.html', '2023-04-17', '2026-12-24', 'First version')$a$,
$a$'2026-12-01', '2026-12-24', 'First version')$a$],
    ['public.tfai_calendar_title(text, text, date, date)',
$a$CASE WHEN p_rule = 'SHAREHOLDER-LOAN' THEN ', advance of ' || split_part(p_key, '/', 2) WHEN p_rule IN ('T4', 'T5') THEN$a$,
$a$CASE WHEN p_rule IN ('T4', 'T5') THEN$a$],
    ['public.tfai_calendar_why(text)',
$a$WHEN 'LOAN_REPAID' THEN 'The amount was repaid' WHEN 'REPLACED' THEN$a$,
$a$WHEN 'REPLACED' THEN$a$],
    ['public.tfai_calendar_expected(uuid, date, date)',
$a$l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM p.pay_date) = k)
        OR q.id = 'T5' AND EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE extract(year FROM (e.content ->> 'paid')::date) = k);$a$,
$a$l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM p.pay_date) = k);$a$],
    ['public.tfai_calendar_expected(uuid, date, date)',
$a$format('The last day of February after the calendar year %s.', k) END;
      RETURN NEXT;
    END LOOP;
  END LOOP;

  -- SHL-011: what a shareholder owes; the page Registers names the person and the amount, the calendar does not
  r := public.tfai_calendar_rule('SHAREHOLDER-LOAN');
  rule_id := 'SHAREHOLDER-LOAN'; rule_version := r.version;
  FOR q IN SELECT * FROM public.tfai_register_loan_days(p_company, p_from, p_to) LOOP
    period_key := q.period_key; from_date := q.advanced; to_date := q.year_end; day := q.due;
    state := CASE WHEN q.open THEN 'OPEN' ELSE 'NOT_APPLICABLE' END; why := CASE WHEN NOT q.open THEN 'LOAN_REPAID' END;
    note := CASE WHEN q.open THEN format('One year after the end of the tax year %s in which the money was advanced. The page Registers names the person and the amount. The CPA confirms the day and the exceptions.', q.year_end) ELSE public.tfai_calendar_why(why) || '.' END;
    RETURN NEXT;
  END LOOP;$a$,
$a$format('The last day of February after the calendar year %s.', k) END;
      RETURN NEXT;
    END LOOP;
  END LOOP;$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$(SELECT min(n) FROM unnest(q.days) n WHERE n >= q.due - v_today AND q.due >= v_today)$a$,
$a$(SELECT min(n) FROM unnest(c.remind_days) n WHERE n >= q.due - v_today AND q.due >= v_today)$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$d.from_date, d.to_date) AS title, d.due,
             CASE WHEN d.rule_id = 'SHAREHOLDER-LOAN' THEN public.tfai_register_lead_days(p_company, d.period_key) ELSE c.remind_days END AS days FROM$a$,
$a$d.from_date, d.to_date) AS title, d.due FROM$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$r.period_to, r.due, c.remind_days FROM public.tfai_calendar_remittances(p_company) r) q$a$,
$a$r.period_to, r.due FROM public.tfai_calendar_remittances(p_company) r) q$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$(SELECT max(n) FROM unnest(q.days) n)$a$,
$a$(SELECT max(n) FROM unnest(c.remind_days) n)$a$]];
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
  public.tfai_register_fields(), public.tfai_register_boxes(), public.tfai_register_value(text, text, text, jsonb, text, int), public.tfai_register_now(uuid, text),
  public.tfai_register_check(uuid, uuid, text, jsonb, int), public.tfai_register_name(text, jsonb), public.tfai_register_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_register(uuid, jsonb), public.tfai_register_year_end(uuid, date), public.tfai_register_months(date, date),
  public.tfai_register_ledger(uuid, text, date), public.tfai_register_taken(uuid, jsonb, date), public.tfai_register_asset_year(uuid, jsonb, date, date),
  public.tfai_register_asset_gaps(uuid, uuid), public.tfai_register_deferred(jsonb, date), public.tfai_register_accrued(jsonb, date),
  public.tfai_register_income_accounts(uuid), public.tfai_register_income(uuid, int), public.tfai_register_schedule(jsonb, date), public.tfai_register_paid(jsonb, text),
  public.tfai_register_loan_balance(jsonb, date), public.tfai_register_opening(uuid, jsonb), public.tfai_register_movements(uuid, date),
  public.tfai_register_lots(uuid, uuid, date), public.tfai_register_loan_days(uuid, date, date), public.tfai_register_dividend_gaps(public.tfai_register_entry),
  public.tfai_register_parties(uuid, text, uuid), public.tfai_register_payees(uuid, int), public.tfai_register_rhythm(int[]), public.tfai_register_recurring(uuid, date),
  public.tfai_register_cra(uuid, text, date), public.tfai_register_results(uuid, date, date), public.tfai_register_month_known(uuid, date),
  public.tfai_register_cash(uuid, date), public.tfai_register_forecast(uuid), public.tfai_register_account_gaps(uuid, public.tfai_fiscal_period),
  public.tfai_register_files(uuid), public.tfai_register_documents(uuid), public.tfai_register_problems(uuid, public.tfai_fiscal_period),
  public.tfai_register_json(uuid, public.tfai_register_entry, public.tfai_fiscal_period), public.tfai_register_list_do(uuid, bigint, jsonb),
  public.tfai_register_word(text), public.tfai_register_spec(uuid, public.tfai_fiscal_period, text, text[], jsonb, jsonb), public.tfai_register_file(uuid, uuid),
  public.tfai_register_account_sheet(uuid, public.tfai_fiscal_period, text), public.tfai_report_assets(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_deferrals(uuid, int, public.tfai_fiscal_period), public.tfai_report_investments(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_loans(uuid, int, public.tfai_fiscal_period), public.tfai_report_shareholders(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_owner_paid(uuid, int, public.tfai_fiscal_period), public.tfai_report_dividends(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_parties(uuid, int, public.tfai_fiscal_period), public.tfai_report_recurring(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_cra(uuid, int, public.tfai_fiscal_period), public.tfai_report_bank_summary(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_foreign(uuid, int, public.tfai_fiscal_period), public.tfai_report_results(uuid, int, public.tfai_fiscal_period),
  public.tfai_register_result_rows(jsonb, text, date[], jsonb), public.tfai_report_forecast(uuid, int, public.tfai_fiscal_period),
  public.tfai_register_lead_days(uuid, text), public.tfai_tool_register_set(jsonb), public.tfai_tool_register_list(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_register_entry';
DROP TABLE public.tfai_register_entry;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 55;
UPDATE public.tfai_instance SET schema_head = 55;
