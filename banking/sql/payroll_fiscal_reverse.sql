-- Reverse of payroll_fiscal.sql.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$'{PDF,XLSX}', 'FISCAL', 'tfai_report_payroll_register')$a$,
$a$'{PDF,XLSX}', 'CALENDAR', 'tfai_report_payroll_register')$a$],
    ['public.tfai_output_kinds()',
$a$'{PDF,XLSX}', 'FISCAL', 'tfai_report_payroll_remittances')$a$,
$a$'{PDF,XLSX}', 'CALENDAR', 'tfai_report_payroll_remittances')$a$],
    ['public.tfai_payroll_period_open_do(uuid, bigint, jsonb)',
$a$'TIMESHEET', public.tfai_payroll_fiscal_year(p_company, t.pay_date),$a$,
$a$'TIMESHEET', extract(year FROM t.pay_date)::int,$a$],
    ['public.tfai_payroll_line_calc(uuid, public.tfai_pay_period, uuid)',
$a$     -- UL-049: the pay before this one was in the year already; a month is a month, so the pay of January 31 is the first of its year
     AND extract(year FROM t.pay_date - CASE t.frequency WHEN 'WEEKLY' THEN interval '7 days' WHEN 'BIWEEKLY' THEN interval '14 days' WHEN 'SEMI_MONTHLY' THEN interval '15 days' ELSE interval '1 month' END) = extract(year FROM t.pay_date) THEN$a$,
$a$     AND extract(year FROM t.pay_date - CASE t.frequency WHEN 'WEEKLY' THEN 7 WHEN 'BIWEEKLY' THEN 14 WHEN 'SEMI_MONTHLY' THEN 14 ELSE 28 END) = extract(year FROM t.pay_date) THEN$a$],
    ['public.tfai_payroll_calculate_do(uuid, bigint, jsonb)',
$a$'PAYSLIP', public.tfai_payroll_fiscal_year(p_company, t.pay_date),$a$,
$a$'PAYSLIP', v_year,$a$],
    ['public.tfai_payroll_calculate_do(uuid, bigint, jsonb)',
$a$'PAY_PERIOD_SUMMARY', public.tfai_payroll_fiscal_year(p_company, t.pay_date),$a$,
$a$'PAY_PERIOD_SUMMARY', v_year,$a$],
    ['public.tfai_report_t4_drafts(uuid, integer, public.tfai_fiscal_period)',
$a$differ from line 80: see report 15 of each fiscal year'$a$,
$a$differ from line 80: see report 15'$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$  v_year int;
  v_day date;
  v_from date;
  v_to date;
  v_spans jsonb;
$a$,
$a$  v_year int;
$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$  -- the fiscal year that is shown: the one asked for, else that of the pay date, else the present one
  v_day := coalesce((SELECT t.pay_date FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.id = v_one), v_today);
  v_year := coalesce((p ->> 'year')::int, (SELECT extract(year FROM y.b)::int FROM public.tfai_calendar_years(p_company, v_day, v_day) y WHERE v_day BETWEEN y.a AND y.b), extract(year FROM v_day)::int);
  SELECT min(y.a), max(y.b), coalesce(jsonb_agg(jsonb_build_object('start_date', y.a, 'end_date', y.b, 'recorded', y.recorded) ORDER BY y.a), '[]'::jsonb) INTO v_from, v_to, v_spans
    FROM public.tfai_calendar_years(p_company, make_date(v_year, 1, 1), make_date(v_year, 12, 31)) y WHERE extract(year FROM y.b) = v_year;
$a$,
$a$  v_year := coalesce((p ->> 'year')::int, (SELECT extract(year FROM t.pay_date)::int FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.id = v_one), extract(year FROM v_today)::int);
$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$ELSE t.pay_date BETWEEN v_from AND v_to END;$a$,
$a$ELSE extract(year FROM t.pay_date) = v_year END;$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$FROM public.tfai_payroll_remit_within(p_company, v_from, v_to) d;$a$,
$a$FROM public.tfai_payroll_remit_live(p_company, v_year) d;$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$RETURN jsonb_build_object('year', v_year, 'fiscal_years', v_spans, 'today'$a$,
$a$RETURN jsonb_build_object('year', v_year, 'today'$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$AND x.employee_id = e.id AND x.year BETWEEN coalesce(extract(year FROM v_from), 0) AND coalesce(extract(year FROM v_to), 9999) ORDER BY x.year DESC, x.version_no DESC LIMIT 1) d,$a$,
$a$AND x.employee_id = e.id AND x.year = v_year ORDER BY x.version_no DESC LIMIT 1) d,$a$]];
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

DROP FUNCTION public.tfai_payroll_bank(uuid, date, date);
CREATE FUNCTION public.tfai_payroll_bank(p_company uuid, p_year int) RETURNS TABLE (pay_line uuid, bank_line uuid, posted_on date)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  v_pay uuid[] := '{}';
  v_bank uuid[] := '{}';
BEGIN
  FOR r IN SELECT l.id AS p, b.id AS b, b.posted_on AS d
             FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
             JOIN public.tfai_txn_line b ON b.company_id = l.company_id AND b.amount_minor = (l.result ->> 'net')::bigint AND b.currency = 'CAD'
              AND b.duplicate_of_id IS NULL AND b.posted_on BETWEEN t.pay_date - 10 AND t.pay_date + 10
             JOIN public.tfai_account a ON a.company_id = b.company_id AND a.id = b.account_id AND a.kind = 'BANK' AND public.tfai_line_out(a.kind, b.effect)
            WHERE l.company_id = p_company AND l.state = 'FINAL' AND extract(year FROM t.pay_date) = p_year
              AND NOT EXISTS (SELECT 1 FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.line_id = b.id AND y.withdrawn_at IS NULL)
            ORDER BY abs(b.posted_on - t.pay_date), t.pay_date, l.id, b.posted_on, b.id LOOP
    CONTINUE WHEN r.p = ANY (v_pay) OR r.b = ANY (v_bank);
    v_pay := v_pay || r.p;
    v_bank := v_bank || r.b;
    pay_line := r.p; bank_line := r.b; posted_on := r.d;
    RETURN NEXT;
  END LOOP;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_report_payroll_register(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN y.n > 0 THEN jsonb_build_object('title', 'Payroll register',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Calendar year ' || p_year || ', by pay date'),
    'notes', to_jsonb(ARRAY['DRAFT, STALE: not final; a STALE line must be calculated again. Employer Health Tax and WSIB are not calculated.',
      'Net pay in the bank: a bank line of the same amount within ten days of the pay date. NOT SEEN is an open point, not proof that nothing was paid.']),
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Register', 'columns', '[{"title": "Pay date", "type": "DATE"}, {"title": "Period from", "type": "DATE"}, {"title": "To", "type": "DATE"}, {"title": "Employee", "type": "TEXT"},
         {"title": "Name", "type": "TEXT"}, {"title": "State", "type": "TEXT"}, {"title": "Gross pay", "type": "MONEY", "sum": true}, {"title": "Of it vacation", "type": "MONEY", "sum": true},
         {"title": "Benefit, not cash", "type": "MONEY", "sum": true}, {"title": "CPP", "type": "MONEY", "sum": true}, {"title": "CPP2", "type": "MONEY", "sum": true}, {"title": "EI", "type": "MONEY", "sum": true},
         {"title": "Income tax", "type": "MONEY", "sum": true}, {"title": "Net pay", "type": "MONEY", "sum": true}, {"title": "Employer CPP", "type": "MONEY", "sum": true},
         {"title": "Employer CPP2", "type": "MONEY", "sum": true}, {"title": "Employer EI", "type": "MONEY", "sum": true}, {"title": "Net pay in the bank", "type": "TEXT"}]'::jsonb,
        'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(t.pay_date, t.start_date, t.end_date, e.code, l.inputs #>> '{record,name}', l.state, l.result -> 'gross', l.result -> 'vacation', l.result -> 'benefit',
                   l.result -> 'cpp', l.result -> 'cpp2', l.result -> 'ei', l.result -> 'tax', l.result -> 'net', l.result -> 'employer_cpp', l.result -> 'employer_cpp2', l.result -> 'employer_ei',
                   CASE WHEN l.state = 'FINAL' THEN coalesce('PAID ' || b.posted_on, 'NOT SEEN') ELSE '' END) ORDER BY t.pay_date, e.code), '[]'::jsonb)
                   FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
                   LEFT JOIN public.tfai_payroll_bank(p_company, p_year) b ON b.pay_line = l.id
                  WHERE l.company_id = p_company AND l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM t.pay_date) = p_year)),
      jsonb_build_object('name', 'By employee', 'columns', '[{"title": "Employee", "type": "TEXT"}, {"title": "Name", "type": "TEXT"}, {"title": "From", "type": "TEXT"}, {"title": "Gross pay", "type": "MONEY", "sum": true},
         {"title": "CPP", "type": "MONEY", "sum": true}, {"title": "CPP2", "type": "MONEY", "sum": true}, {"title": "EI", "type": "MONEY", "sum": true}, {"title": "Income tax", "type": "MONEY", "sum": true},
         {"title": "Net pay", "type": "MONEY", "sum": true}, {"title": "Employer CPP", "type": "MONEY", "sum": true}, {"title": "Employer CPP2", "type": "MONEY", "sum": true}, {"title": "Employer EI", "type": "MONEY", "sum": true}]'::jsonb,
        'rows', y.rows)),
    'trace', '[{"figure": "Register", "sources": "The pay lines of the year in their live version", "rule": "One row for each pay slip; the pay slip shows how each figure was reached"},
               {"figure": "By employee", "sources": "The sheet Register and the opening figures the user confirmed", "rule": "Sum by employee"},
               {"figure": "Net pay in the bank", "sources": "The imported bank lines", "rule": "Same amount, within ten days, each bank line once, the nearest first"}]'::jsonb) END
    FROM (SELECT count(*) AS n, (SELECT jsonb_agg(z.r ORDER BY z.code, z.o) FROM (
            SELECT x.code, o, jsonb_build_array(x.code, x.rec ->> 'name', CASE o WHEN 1 THEN 'Opening figures until ' || (x.opening ->> 'until') ELSE 'Pay slips' END, f -> 'gross', f -> 'cpp', f -> 'cpp2', f -> 'ei',
                     f -> 'tax', f -> 'net', f -> 'employer_cpp', f -> 'employer_cpp2', f -> 'employer_ei') AS r
              FROM public.tfai_payroll_year(p_company, p_year, false) x, LATERAL (VALUES (1, x.opening), (2, x.lines)) v (o, f) WHERE f IS NOT NULL AND (o = 1 OR x.n > 0)) z) AS rows
            FROM public.tfai_payroll_year(p_company, p_year, false)) y
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_report_payroll_remittances(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT x.* FROM public.tfai_payroll_remit(p_company, p_year) x WHERE x.period_from IN (SELECT public.tfai_payroll_remit_live(p_company, p_year)))
  SELECT CASE WHEN (SELECT count(*) FROM r) > 0 THEN jsonb_build_object('title', 'Payroll remittances',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Calendar year ' || p_year || ', by pay date'),
    'notes', to_jsonb(ARRAY['A period without pay is a nil remittance: report it to the CRA. The system remits nothing.', 'Accelerated threshold 2 is not supported.']
      || CASE WHEN EXISTS (SELECT 1 FROM public.tfai_pay_opening o WHERE o.company_id = p_company AND o.year = p_year) THEN ARRAY['The opening figures of the year are not divided into remitting periods and are not in here.'] ELSE '{}' END),
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Remitting periods', 'columns', '[{"title": "Pay dates from", "type": "DATE"}, {"title": "To", "type": "DATE"}, {"title": "Remitter type", "type": "TEXT"}, {"title": "Day of the rule", "type": "DATE"},
         {"title": "Due", "type": "DATE"}, {"title": "Pay slips", "type": "INT", "sum": true}, {"title": "Not final", "type": "INT", "sum": true}, {"title": "Gross pay", "type": "MONEY", "sum": true},
         {"title": "CPP and CPP2, employees", "type": "MONEY", "sum": true}, {"title": "CPP and CPP2, employer", "type": "MONEY", "sum": true}, {"title": "EI, employees", "type": "MONEY", "sum": true},
         {"title": "EI, employer", "type": "MONEY", "sum": true}, {"title": "Income tax", "type": "MONEY", "sum": true}, {"title": "To remit", "type": "MONEY", "sum": true}, {"title": "Paid", "type": "MONEY", "sum": true},
         {"title": "Difference", "type": "MONEY", "sum": true}, {"title": "State", "type": "TEXT"}]'::jsonb,
        'rows', (SELECT jsonb_agg(jsonb_build_array(r.period_from, r.period_to, r.remitter, r.day, r.due, r.lines, r.open_lines, r.gross, r.cpp + r.cpp2, r.employer_cpp + r.employer_cpp2, r.ei, r.employer_ei, r.tax,
                   r.total, r.paid, r.total - r.paid, CASE WHEN r.total = 0 AND r.paid = 0 THEN 'NIL' WHEN r.paid = r.total THEN 'PAID' WHEN r.paid = 0 THEN 'OPEN' ELSE 'DIFFERENT' END) ORDER BY r.period_from) FROM r)),
      jsonb_build_object('name', 'Payments', 'columns', '[{"title": "Pay dates from", "type": "DATE"}, {"title": "To", "type": "DATE"}, {"title": "Bank date", "type": "DATE"}, {"title": "Bank text", "type": "TEXT"},
         {"title": "Amount", "type": "MONEY", "sum": true}]'::jsonb,
        'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(y.period_from, y.period_to, b.posted_on, b.description, y.amount_minor) ORDER BY y.period_from, b.posted_on), '[]'::jsonb)
                   FROM public.tfai_payroll_payment y JOIN public.tfai_txn_line b ON b.id = y.line_id WHERE y.company_id = p_company AND y.withdrawn_at IS NULL AND extract(year FROM y.period_from) = p_year))),
    'trace', '[{"figure": "To remit", "sources": "The pay slips with a pay date in the period", "rule": "CPP, CPP2 and EI of employees and employer, and income tax"},
               {"figure": "Due", "sources": "https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/remitting-source-deductions/how-when-remit-due-dates.html",
                "rule": "The day of the remitter type; on a Saturday, a Sunday or a holiday the CRA recognizes the next business day. Holidays of a year the CRA has not listed yet follow the same rules"},
               {"figure": "Paid", "sources": "The bank lines the user matched to the period", "rule": "Sum of the sheet Payments"}]'::jsonb) END
$fn$;

DROP FUNCTION public.tfai_payroll_remit_within(uuid, date, date);
DROP FUNCTION public.tfai_payroll_fiscal_year(uuid, date);
REVOKE ALL ON FUNCTION public.tfai_payroll_bank(uuid, int) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
UPDATE public.tfai_tool SET description = 'The payroll of the selected company: employees (last three digits only), settings, rate packs, periods with timesheets and findings, payslips, remittances with due dates, and what is open. period_id shows one period with every step of the calculation.' WHERE name = 'payroll_status' AND description = 'The payroll of the selected company for one fiscal year (year = the year in which it ends; without it the present one): employees (last three digits only), settings, rate packs, periods with timesheets and findings, payslips, remittances with due dates, and what is open. period_id shows one period with every step of the calculation.';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 60;
UPDATE public.tfai_instance SET schema_head = 60;
