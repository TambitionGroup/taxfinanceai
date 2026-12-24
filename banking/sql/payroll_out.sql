-- WP-14 (FU-43 to FU-46): the calculation of a period, pay slips and their way back, remittances, the ledger entry, reports and T4
-- drafts; folder 26 is read; the tools. Nothing here pays, remits, posts or files.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. remitting periods (FU-45, PAY-015)
-- The remitting periods of a calendar year with what the live pay lines paid in them make due, in cents. day: the day the rule
-- names; due: the day after a weekend or a holiday the CRA recognizes.
CREATE FUNCTION public.tfai_payroll_remit(p_company uuid, p_year int)
RETURNS TABLE (period_from date, period_to date, remitter text, day date, due date, lines int, open_lines int, gross bigint,
               cpp bigint, cpp2 bigint, ei bigint, tax bigint, employer_cpp bigint, employer_cpp2 bigint, employer_ei bigint, total bigint, paid bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH m AS (SELECT g::date AS m, public.tfai_payroll_remitter(p_company, g::date) AS r
               FROM generate_series(make_date(p_year, 1, 1), make_date(p_year, 12, 1), interval '1 month') g),
  q AS (
    SELECT m.m AS f, (m.m + interval '1 month - 1 day')::date AS t, m.r, (m.m + interval '1 month 14 days')::date AS d FROM m WHERE m.r = 'REGULAR'
    UNION ALL SELECT m.m, (m.m + interval '3 months - 1 day')::date, m.r, (m.m + interval '3 months 14 days')::date FROM m
               WHERE m.r = 'QUARTERLY' AND m.m = date_trunc('quarter', m.m)::date
    UNION ALL SELECT m.m, m.m + 14, m.r, m.m + 24 FROM m WHERE m.r = 'ACCELERATED_1'
    UNION ALL SELECT m.m + 15, (m.m + interval '1 month - 1 day')::date, m.r, (m.m + interval '1 month 9 days')::date FROM m WHERE m.r = 'ACCELERATED_1'),
  l AS (SELECT t.pay_date, l.state, l.result FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
         WHERE l.company_id = p_company AND l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM t.pay_date) = p_year),
  s AS (
    SELECT q.*, count(l.result)::int AS n, (count(l.result) FILTER (WHERE l.state <> 'FINAL'))::int AS o,
      coalesce(sum((l.result ->> 'gross')::bigint), 0)::bigint AS g, coalesce(sum((l.result ->> 'cpp')::bigint), 0)::bigint AS c1,
      coalesce(sum((l.result ->> 'cpp2')::bigint), 0)::bigint AS c2, coalesce(sum((l.result ->> 'ei')::bigint), 0)::bigint AS e,
      coalesce(sum((l.result ->> 'tax')::bigint), 0)::bigint AS x, coalesce(sum((l.result ->> 'employer_cpp')::bigint), 0)::bigint AS w1,
      coalesce(sum((l.result ->> 'employer_cpp2')::bigint), 0)::bigint AS w2, coalesce(sum((l.result ->> 'employer_ei')::bigint), 0)::bigint AS we
      FROM q LEFT JOIN l ON l.pay_date BETWEEN q.f AND q.t GROUP BY q.f, q.t, q.r, q.d)
  SELECT s.f, s.t, s.r, s.d, public.tfai_cra_due(s.d), s.n, s.o, s.g, s.c1, s.c2, s.e, s.x, s.w1, s.w2, s.we, s.c1 + s.c2 + s.e + s.x + s.w1 + s.w2 + s.we,
         coalesce((SELECT sum(y.amount_minor) FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.withdrawn_at IS NULL
                      AND y.period_from = s.f AND y.period_to = s.t), 0)::bigint
    FROM s ORDER BY s.f
$fn$;

-- the bank line that paid the net pay of each final pay line of a year: the same amount within ten days, every bank line once, the
-- nearest first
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

-- ---------------------------------------------------------------------------- 2. the ledger entry of a period (PAY-014)
-- What the employees pay out of their wages is never an expense of the employer. A taxable benefit that is not cash is not in here.
CREATE FUNCTION public.tfai_payroll_entry(p_company uuid, p_period uuid) RETURNS TABLE (n int, role text, title text, debit bigint, credit bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS (SELECT l.result AS r, CASE WHEN l.inputs #>> '{record,vacation_method}' = 'ACCRUED'
                      THEN (l.result ->> 'vacation')::bigint + (l.result ->> 'vacation_payout')::bigint ELSE 0 END AS taken
               FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = p_period AND l.state IN ('DRAFT', 'STALE', 'FINAL')),
  s AS (SELECT sum((r ->> 'gross')::bigint)::bigint AS gross, sum(taken)::bigint AS taken, sum((r ->> 'vacation_accrued')::bigint)::bigint AS accrued, sum((r ->> 'net')::bigint)::bigint AS net,
               sum((r ->> 'cpp')::bigint + (r ->> 'cpp2')::bigint + (r ->> 'ei')::bigint + (r ->> 'tax')::bigint)::bigint AS held,
               sum((r ->> 'employer_cpp')::bigint + (r ->> 'employer_cpp2')::bigint + (r ->> 'employer_ei')::bigint)::bigint AS employer FROM l)
  SELECT x.* FROM s, LATERAL (VALUES
    (1, 'wages_account', 'Wages and vacation expense', s.gross - s.taken + s.accrued, 0::bigint),
    (2, 'employer_cost_account', 'Employer CPP and EI expense', s.employer, 0),
    (3, 'vacation_account', 'Vacation pay owed to employees', greatest(s.taken - s.accrued, 0), greatest(s.accrued - s.taken, 0)),
    (4, 'cra_account', 'Payroll deductions owed to the CRA', 0, s.held + s.employer),
    (5, 'net_pay_account', 'Net pay (bank, or wages payable)', 0, s.net)) x (n, role, title, debit, credit)
   WHERE x.debit <> 0 OR x.credit <> 0
$fn$;

-- ---------------------------------------------------------------------------- 3. the pay slip and the period summary (FU-44)
CREATE FUNCTION public.tfai_pack_name(p_pack text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT 'CRA T4127, ' || k.edition || ', read ' || k.read_on || ', ' || k.source FROM public.tfai_payroll_packs() k WHERE k.pack = p_pack $fn$;

CREATE FUNCTION public.tfai_payslip_spec(l public.tfai_pay_line, t public.tfai_pay_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH s AS (SELECT x ->> 0 AS item, x ->> 1 AS how, round((x ->> 2)::numeric * 100)::bigint AS amount, n, x ->> 0 IN ('CPP', 'CPP2', 'EI', 'Income tax') AS held
               FROM jsonb_array_elements(l.steps) WITH ORDINALITY z(x, n))
  SELECT jsonb_build_object('layout', 'SLIP', 'title', 'Pay slip',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = l.company_id),
      (SELECT 'Employee ' || e.code || ' ' || (l.inputs #>> '{record,name}') || ', SIN ' || coalesce('*** *** ' || e.sin_last3, 'not recorded') FROM public.tfai_employee e WHERE e.id = l.employee_id),
      'Period ' || t.start_date || ' to ' || t.end_date || ', pay date ' || t.pay_date,
      'Wage rate ' || (l.inputs #>> '{record,rate}') || CASE l.inputs #>> '{record,pay_basis}' WHEN 'HOURLY' THEN ' per hour' ELSE ' per pay period' END,
      'Reference TFAI-' || l.id || '-v1'),
    'notes', to_jsonb(array_remove(ARRAY['Calculated from the accepted timesheet. Final when this pay slip is back in the folder Timesheet-Payroll. It pays, remits and files nothing.',
      CASE WHEN l.inputs #>> '{record,vacation_method}' = 'ACCRUED' THEN 'Vacation pay: ' || public.tfai_minor_decimal((l.result ->> 'vacation_accrued')::bigint, 'CAD')
        || ' earned in this period, balance ' || public.tfai_minor_decimal((l.result ->> 'vacation_balance')::bigint, 'CAD') || '.' END,
      CASE WHEN (l.result ->> 'benefit')::bigint > 0 THEN 'Taxable benefit that is not cash, in the base of CPP and tax: ' || public.tfai_minor_decimal((l.result ->> 'benefit')::bigint, 'CAD') || '.' END], NULL)),
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Gross pay', 'columns', '[{"title": "Earnings", "type": "TEXT"}, {"title": "How it was calculated", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "sum": true}]'::jsonb,
        'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(s.item, s.how, s.amount) ORDER BY s.n), '[]'::jsonb) FROM s WHERE NOT s.held)),
      jsonb_build_object('name', 'Deductions', 'columns', '[{"title": "Deduction", "type": "TEXT"}, {"title": "Purpose", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "sum": true}]'::jsonb,
        'rows', (SELECT jsonb_agg(jsonb_build_array(s.item, CASE s.item WHEN 'CPP' THEN 'Canada Pension Plan contribution' WHEN 'CPP2' THEN 'Second Canada Pension Plan contribution'
                   WHEN 'EI' THEN 'Employment Insurance premium' ELSE 'Federal and Ontario income tax' END, s.amount) ORDER BY s.n) FROM s WHERE s.held)),
      jsonb_build_object('name', 'Net pay', 'columns', '[{"title": "Figure", "type": "TEXT"}, {"title": "This pay", "type": "MONEY"}, {"title": "Year to date", "type": "MONEY"}]'::jsonb,
        'rows', (SELECT jsonb_agg(jsonb_build_array(k.t, (l.result ->> k.k)::bigint, (l.result ->> k.k)::bigint + (l.inputs #>> ARRAY['before', k.k])::bigint) ORDER BY k.n)
                   FROM (VALUES (1, 'gross', 'Gross pay'), (2, 'vacation', 'of it vacation pay'), (3, 'cpp', 'CPP'), (4, 'cpp2', 'CPP2'), (5, 'ei', 'EI'), (6, 'tax', 'Income tax'),
                                (7, 'net', 'Net pay')) k (n, k, t)))),
    'trace', (SELECT jsonb_agg(jsonb_build_object('figure', s.item, 'sources', CASE WHEN s.held THEN public.tfai_pack_name(l.pack)
                 WHEN s.how = 'entered and confirmed' THEN 'Amount the user confirmed for this period' ELSE 'Employee record and accepted timesheet of the period' END, 'rule', s.how) ORDER BY s.n) FROM s)
              || '[{"figure": "Net pay", "sources": "The figures above", "rule": "Gross pay less the deductions"},
                   {"figure": "Year to date", "sources": "Opening figures and the earlier pay slips of the calendar year", "rule": "Sum by pay date"}]'::jsonb)
$fn$;

CREATE FUNCTION public.tfai_period_summary_spec(t public.tfai_pay_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS (SELECT l.*, e.code FROM public.tfai_pay_line l JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
              WHERE l.company_id = t.company_id AND l.period_id = t.id AND l.state IN ('DRAFT', 'STALE', 'FINAL')),
  m AS (SELECT * FROM public.tfai_payroll_remit(t.company_id, extract(year FROM t.pay_date)::int) r WHERE t.pay_date BETWEEN r.period_from AND r.period_to),
  k AS (SELECT DISTINCT public.tfai_pack_name(l.pack) AS pack FROM l)
  SELECT jsonb_build_object('title', 'Pay period summary',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = t.company_id), 'Period ' || t.start_date || ' to ' || t.end_date || ', pay date ' || t.pay_date),
    'notes', to_jsonb(ARRAY['Prepared for the Owner. It pays, remits and files nothing.', 'Employer Health Tax and WSIB are off and not calculated.']
      || ARRAY(SELECT l.code || ': the vacation pay taken is more than the balance (' || public.tfai_minor_decimal((l.result ->> 'vacation_balance')::bigint, 'CAD') || ').' FROM l
                WHERE (l.result ->> 'vacation_balance')::bigint < 0 ORDER BY l.code)),
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Employees', 'columns', '[{"title": "Employee", "type": "TEXT"}, {"title": "Name", "type": "TEXT"}, {"title": "Gross pay", "type": "MONEY", "sum": true},
         {"title": "Benefit, not cash", "type": "MONEY", "sum": true}, {"title": "CPP", "type": "MONEY", "sum": true}, {"title": "CPP2", "type": "MONEY", "sum": true}, {"title": "EI", "type": "MONEY", "sum": true},
         {"title": "Income tax", "type": "MONEY", "sum": true}, {"title": "Net pay", "type": "MONEY", "sum": true}, {"title": "Employer CPP and CPP2", "type": "MONEY", "sum": true},
         {"title": "Employer EI", "type": "MONEY", "sum": true}, {"title": "Total cost", "type": "MONEY", "sum": true}]'::jsonb,
        'rows', (SELECT jsonb_agg(jsonb_build_array(l.code, l.inputs #>> '{record,name}', l.result -> 'gross', l.result -> 'benefit', l.result -> 'cpp', l.result -> 'cpp2', l.result -> 'ei', l.result -> 'tax',
                   l.result -> 'net', (l.result ->> 'employer_cpp')::bigint + (l.result ->> 'employer_cpp2')::bigint, l.result -> 'employer_ei',
                   (l.result ->> 'gross')::bigint + (l.result ->> 'employer_cpp')::bigint + (l.result ->> 'employer_cpp2')::bigint + (l.result ->> 'employer_ei')::bigint) ORDER BY l.code) FROM l)),
      jsonb_build_object('name', 'Ledger entry', 'columns', '[{"title": "Line", "type": "TEXT"}, {"title": "Debit", "type": "MONEY", "sum": true}, {"title": "Credit", "type": "MONEY", "sum": true}]'::jsonb,
        'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(x.title, x.debit, x.credit) ORDER BY x.n), '[]'::jsonb) FROM public.tfai_payroll_entry(t.company_id, t.id) x)),
      jsonb_build_object('name', 'CRA remittance', 'columns', '[{"title": "Pay dates from", "type": "DATE"}, {"title": "To", "type": "DATE"}, {"title": "Remitter type", "type": "TEXT"},
         {"title": "Due", "type": "DATE"}, {"title": "From this pay period", "type": "MONEY"}, {"title": "Of the remitting period so far", "type": "MONEY"}]'::jsonb,
        'rows', (SELECT jsonb_agg(jsonb_build_array(m.period_from, m.period_to, m.remitter, m.due,
                   (SELECT coalesce(sum(x.credit), 0)::bigint FROM public.tfai_payroll_entry(t.company_id, t.id) x WHERE x.role = 'cra_account'), m.total)) FROM m))),
    'trace', jsonb_build_array(
      jsonb_build_object('figure', 'Employees', 'sources', 'The pay slips of the period: ' || (SELECT string_agg(l.code || ' version ' || l.version_no, ', ' ORDER BY l.code) FROM l), 'rule', (SELECT string_agg(k.pack, '; ') FROM k)),
      jsonb_build_object('figure', 'Ledger entry', 'sources', 'The sheet Employees', 'rule', 'Wages with the vacation pay earned, employer contributions, all amounts owed to the CRA, net pay; debit equals credit'),
      jsonb_build_object('figure', 'CRA remittance', 'sources', 'All pay slips with a pay date in the remitting period',
        'rule', 'Employee and employer CPP and CPP2, EI, income tax; due ' || (SELECT m.day || ', on the next business day ' || m.due FROM m)
          || '. https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/remitting-source-deductions/how-when-remit-due-dates.html')))
$fn$;

-- ---------------------------------------------------------------------------- 4. the calculation of a period (FU-43, PAY-003)
CREATE FUNCTION public.tfai_pay_line_json(l public.tfai_pay_line) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('pay_line_id', l.id, 'employee_code', (SELECT e.code FROM public.tfai_employee e WHERE e.id = l.employee_id), 'name', l.inputs #>> '{record,name}', 'version', l.version_no,
    'state', l.state, 'pack', l.pack, 'figures', (SELECT jsonb_object_agg(k, public.tfai_minor_decimal((l.result ->> k)::bigint, 'CAD'))
      FROM unnest('{gross,holiday,vacation,benefit,cpp,cpp2,ei,tax,net,employer_cpp,employer_cpp2,employer_ei,vacation_balance}'::text[]) k),
    'steps', l.steps, 'returned', l.returned, 'final_at', l.final_at)
$fn$;

CREATE FUNCTION public.tfai_payroll_calculate_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_pay_period;
  v_year int;
  e record;
  c record;
  l public.tfai_pay_line;
  v_list jsonb;
  v_new int := 0;
  v_no int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_pay_period_row(p_company, p);
  v_year := extract(year FROM t.pay_date);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  SELECT jsonb_agg(x.code ORDER BY x.code) INTO v_list FROM public.tfai_period_employees(t) x
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_timesheet s JOIN public.tfai_timesheet_reading g ON g.company_id = s.company_id AND g.timesheet_id = s.id AND g.state = 'ACCEPTED'
                      WHERE s.company_id = p_company AND s.period_id = t.id AND s.employee_id = x.id);
  IF v_list IS NOT NULL THEN PERFORM public.tfai_refuse('E-PAYROLL-TIMESHEET', jsonb_build_object('field', 'period_id', 'employees', v_list)); END IF;
  -- the year to date must be known: every earlier period of the year first
  SELECT jsonb_agg(DISTINCT jsonb_build_object('employee', x.code, 'start_date', b.start_date)) INTO v_list
    FROM public.tfai_pay_period b, public.tfai_period_employees(b) x, public.tfai_period_employees(t) y
   WHERE b.company_id = p_company AND extract(year FROM b.pay_date) = v_year AND b.pay_date < t.pay_date AND x.id = y.id
     AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line q WHERE q.company_id = p_company AND q.period_id = b.id AND q.employee_id = x.id AND q.state IN ('DRAFT', 'FINAL'));
  IF v_list IS NOT NULL THEN PERFORM public.tfai_refuse('E-PAYROLL-PERIOD', jsonb_build_object('rule', 'EARLIER', 'periods', v_list)); END IF;
  FOR e IN SELECT * FROM public.tfai_period_employees(t) LOOP
    SELECT * INTO l FROM public.tfai_pay_line q WHERE q.company_id = p_company AND q.period_id = t.id AND q.employee_id = e.id AND q.state IN ('DRAFT', 'STALE', 'FINAL');
    CONTINUE WHEN l.state = 'FINAL';
    SELECT * INTO c FROM public.tfai_payroll_line_calc(p_company, t, e.id);
    IF l.id IS NOT NULL AND l.pack = c.pack AND l.inputs = c.inputs AND l.result = c.result THEN
      IF l.state = 'STALE' THEN UPDATE public.tfai_pay_line SET state = 'DRAFT' WHERE company_id = p_company AND id = l.id; END IF;
      CONTINUE;
    END IF;
    IF l.id IS NOT NULL THEN UPDATE public.tfai_pay_line SET state = 'REPLACED' WHERE company_id = p_company AND id = l.id; END IF;
    SELECT coalesce(max(q.version_no), 0) + 1 INTO v_no FROM public.tfai_pay_line q WHERE q.company_id = p_company AND q.period_id = t.id AND q.employee_id = e.id;
    PERFORM public.tfai_payroll_stale(p_company, e.id, t.pay_date + 1);
    INSERT INTO public.tfai_pay_line (company_id, period_id, employee_id, version_no, state, pack, inputs, result, steps, calculated_by_id, calculated_at)
    VALUES (p_company, t.id, e.id, v_no, 'DRAFT', c.pack, c.inputs, c.result, c.steps, p_user, public.tfai_clock()) RETURNING * INTO l;
    PERFORM public.tfai_output_order(p_company, p_user, 'PAYSLIP', v_year, e.code || ' ' || t.start_date || ' to ' || t.end_date, public.tfai_payslip_spec(l, t));
    v_new := v_new + 1;
  END LOOP;
  IF v_new > 0 THEN
    PERFORM public.tfai_output_order(p_company, p_user, 'PAY_PERIOD_SUMMARY', v_year, lower(replace(t.frequency, '_', ' ')) || ' ' || t.start_date || ' to ' || t.end_date, public.tfai_period_summary_spec(t));
    PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_CALCULATED', 'pay_period:' || t.id, jsonb_build_object('from', t.start_date, 'to', t.end_date, 'pay_slips', v_new));
  END IF;
  RETURN jsonb_build_object('period_id', t.id, 'pay_date', t.pay_date, 'calculated', v_new,
    'lines', (SELECT coalesce(jsonb_agg(public.tfai_pay_line_json(q) ORDER BY q.employee_id), '[]'::jsonb) FROM public.tfai_pay_line q
               WHERE q.company_id = p_company AND q.period_id = t.id AND q.state IN ('DRAFT', 'STALE', 'FINAL')));
END
$fn$;

-- ---------------------------------------------------------------------------- 5. the pay slip that comes back (FU-44, PAY-013)
-- A line whose pay slip is back and agrees is final once every earlier pay of the year is; so the order of the files does not matter.
CREATE FUNCTION public.tfai_payroll_settle(p_company uuid, p_employee uuid, p_year int, p_user bigint) RETURNS int
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  v_n int := 0;
BEGIN
  FOR r IN SELECT l.id, l.state, l.returned, t.start_date, t.end_date, e.code FROM public.tfai_pay_line l
             JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
            WHERE l.company_id = p_company AND l.employee_id = p_employee AND l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM t.pay_date) = p_year ORDER BY t.pay_date LOOP
    CONTINUE WHEN r.state = 'FINAL';
    EXIT WHEN r.state <> 'DRAFT' OR r.returned ->> 'result' IS DISTINCT FROM 'MATCH';
    UPDATE public.tfai_pay_line SET state = 'FINAL', final_at = public.tfai_clock() WHERE company_id = p_company AND id = r.id;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (p_company, p_user, CASE WHEN p_user IS NULL THEN 'SYSTEM' ELSE 'USER' END, 'PAY_LINE_FINAL', 'pay_line:' || r.id, jsonb_build_object('code', r.code, 'from', r.start_date, 'to', r.end_date));
    v_n := v_n + 1;
  END LOOP;
  RETURN v_n;
END
$fn$;

-- a registered file whose bytes are a pay slip this system wrote: no reading, no AI
CREATE FUNCTION public.tfai_payslip_back() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o public.tfai_output;
  l public.tfai_pay_line;
  t public.tfai_pay_period;
BEGIN
  SELECT * INTO o FROM public.tfai_output x WHERE x.company_id = NEW.company_id AND x.report = 'PAYSLIP' AND x.files @> jsonb_build_array(jsonb_build_object('sha256', NEW.blob_sha256));
  IF o.id IS NULL THEN RETURN NULL; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || NEW.company_id, 0));
  SELECT * INTO l FROM public.tfai_pay_line x WHERE x.company_id = NEW.company_id AND x.id = public.tfai_uuid(substring(o.spec::text FROM 'Reference TFAI-([0-9a-f-]{36})-v1'));
  SELECT * INTO t FROM public.tfai_pay_period x WHERE x.company_id = l.company_id AND x.id = l.period_id;
  IF l.state = 'DRAFT' THEN
    UPDATE public.tfai_pay_line SET returned = jsonb_build_object('source_id', NEW.id, 'by', 'SAME_FILE', 'result', 'MATCH', 'at', public.tfai_clock()) WHERE company_id = l.company_id AND id = l.id;
    PERFORM public.tfai_payroll_settle(l.company_id, l.employee_id, extract(year FROM t.pay_date)::int, NULL);
  ELSIF l.state <> 'FINAL' THEN
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (l.company_id, NULL, 'SYSTEM', 'PAYSLIP_OLD_VERSION', 'pay_line:' || l.id, jsonb_build_object('name', o.name));
  END IF;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_payroll_source(p_company uuid, p jsonb) RETURNS uuid
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v uuid;
BEGIN
  SELECT r.id INTO v FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.id = public.tfai_uuid(p ->> 'source_id') AND r.integrity_state = 'VERIFIED';
  IF v IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  IF public.tfai_source_folder_kind(p_company, v) IS DISTINCT FROM 'TIMESHEET_PAYROLL' THEN PERFORM public.tfai_refuse('E-PAYROLL-SOURCE', '{"field": "source_id"}'); END IF;
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_pay_line_row(p_company uuid, p jsonb) RETURNS public.tfai_pay_line
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_pay_line;
BEGIN
  SELECT * INTO l FROM public.tfai_pay_line x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'pay_line_id');
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "pay_line_id"}'); END IF;
  RETURN l;
END
$fn$;

-- a pay slip that came back as another file (signed, scanned, made elsewhere): its printed figures, read by the AI host and
-- confirmed by the user, against the calculated ones
CREATE FUNCTION public.tfai_payslip_return_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_pay_line;
  v_src uuid;
  k text;
  v bigint;
  v_diff jsonb := '[]'::jsonb;
  v_year int;
  v_code text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  l := public.tfai_pay_line_row(p_company, p);
  IF l.state <> 'DRAFT' THEN PERFORM public.tfai_refuse(CASE l.state WHEN 'FINAL' THEN 'E-PAYROLL-FINAL' ELSE 'E-STATE-TRANSITION' END, jsonb_build_object('field', 'pay_line_id', 'rule', l.state)); END IF;
  v_src := public.tfai_payroll_source(p_company, p);
  IF jsonb_typeof(p -> 'figures') IS DISTINCT FROM 'object' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "figures"}'); END IF;
  FOREACH k IN ARRAY '{gross,vacation,cpp,cpp2,ei,tax,net}'::text[] LOOP
    v := public.tfai_pay_money(p -> 'figures', k);
    IF v <> (l.result ->> k)::bigint THEN
      v_diff := v_diff || jsonb_build_object('figure', k, 'calculated', public.tfai_minor_decimal((l.result ->> k)::bigint, 'CAD'), 'pay_slip', public.tfai_minor_decimal(v, 'CAD'));
    END IF;
  END LOOP;
  UPDATE public.tfai_pay_line SET returned = jsonb_build_object('source_id', v_src, 'by', 'READ_AND_CONFIRMED', 'result', CASE WHEN v_diff = '[]'::jsonb THEN 'MATCH' ELSE 'DIFFERENT' END,
      'differences', v_diff, 'at', public.tfai_clock()) WHERE company_id = p_company AND id = l.id;
  SELECT extract(year FROM t.pay_date), e.code INTO v_year, v_code FROM public.tfai_pay_period t, public.tfai_employee e WHERE t.id = l.period_id AND e.id = l.employee_id;
  PERFORM public.tfai_audit(p_company, p_user, 'PAYSLIP_RETURNED', 'pay_line:' || l.id, jsonb_build_object('code', v_code, 'result', CASE WHEN v_diff = '[]'::jsonb THEN 'agrees' ELSE 'differs' END));
  PERFORM public.tfai_payroll_settle(p_company, l.employee_id, v_year, p_user);
  RETURN public.tfai_pay_line_json(public.tfai_pay_line_row(p_company, p));
END
$fn$;

-- the latest final period of the year again (FU-44): the old version stays on record
CREATE FUNCTION public.tfai_payroll_reopen_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_pay_period;
  v_reason text;
  l record;
  v_n int := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_pay_period_row(p_company, p);
  v_reason := public.tfai_note_text(p, 'reason', 500);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  FOR l IN SELECT * FROM public.tfai_pay_line x WHERE x.company_id = p_company AND x.period_id = t.id AND x.state = 'FINAL' LOOP
    IF EXISTS (SELECT 1 FROM public.tfai_pay_line x JOIN public.tfai_pay_period y ON y.company_id = x.company_id AND y.id = x.period_id WHERE x.company_id = p_company AND x.employee_id = l.employee_id
                  AND x.state = 'FINAL' AND y.pay_date > t.pay_date AND extract(year FROM y.pay_date) = extract(year FROM t.pay_date)) THEN
      PERFORM public.tfai_refuse('E-PAYROLL-PERIOD', '{"field": "period_id", "rule": "LATER_FINAL"}');
    END IF;
    UPDATE public.tfai_pay_line SET state = 'REOPENED', returned = l.returned || jsonb_build_object('reopened', jsonb_build_object('reason', v_reason, 'at', public.tfai_clock())) WHERE company_id = p_company AND id = l.id;
    PERFORM public.tfai_payroll_stale(p_company, l.employee_id, t.pay_date);
    v_n := v_n + 1;
  END LOOP;
  IF v_n = 0 THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', '{"field": "period_id", "rule": "NOT_FINAL"}'); END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'PAY_PERIOD_REOPENED', 'pay_period:' || t.id, jsonb_build_object('from', t.start_date, 'to', t.end_date, 'pay_slips', v_n));
  RETURN jsonb_build_object('period_id', t.id, 'reopened', v_n, 'live_proposals', (SELECT coalesce(jsonb_agg(k.proposal_id), '[]'::jsonb) FROM public.tfai_payroll_proposal k
    JOIN public.tfai_proposal r ON r.company_id = k.company_id AND r.id = k.proposal_id WHERE k.company_id = p_company AND k.period_id = t.id AND r.status NOT IN ('REJECTED', 'WITHDRAWN')));
END
$fn$;

-- ---------------------------------------------------------------------------- 6. remittance payments, the ledger proposal (FU-45, PAY-008, PAY-014)
CREATE FUNCTION public.tfai_payroll_remittance_match_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from date;
  r record;
  b record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_from := public.tfai_pay_date(p, 'period_from');
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  SELECT * INTO r FROM public.tfai_payroll_remit(p_company, extract(year FROM v_from)::int) x WHERE x.period_from = v_from;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "period_from", "rule": "the first day of a remitting period"}'); END IF;
  IF p -> 'withdraw' = 'true'::jsonb THEN
    UPDATE public.tfai_payroll_payment SET withdrawn_at = public.tfai_clock() WHERE company_id = p_company AND period_from = v_from AND line_id = public.tfai_uuid(p ->> 'line_id') AND withdrawn_at IS NULL;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "line_id"}'); END IF;
  ELSE
    SELECT l.*, a.kind AS account_kind INTO b FROM public.tfai_txn_line l JOIN public.tfai_account a ON a.company_id = l.company_id AND a.id = l.account_id WHERE l.company_id = p_company AND l.id = public.tfai_uuid(p ->> 'line_id');
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "line_id"}'); END IF;
    IF b.duplicate_of_id IS NOT NULL OR b.currency <> 'CAD' OR b.account_kind <> 'BANK' OR NOT public.tfai_line_out(b.account_kind, b.effect) OR b.posted_on < v_from THEN
      PERFORM public.tfai_refuse('E-PAYROLL-PAYMENT', '{"field": "line_id", "rule": "a bank line in CAD, money out, not before the remitting period"}');
    END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_payroll_payment x WHERE x.company_id = p_company AND x.line_id = b.id AND x.withdrawn_at IS NULL) THEN PERFORM public.tfai_refuse('E-CONFLICT', '{"field": "line_id"}'); END IF;
    INSERT INTO public.tfai_payroll_payment (company_id, period_from, period_to, line_id, amount_minor, recorded_by_id, recorded_at) VALUES (p_company, r.period_from, r.period_to, b.id, b.amount_minor, p_user, public.tfai_clock());
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_PAYMENT_' || CASE WHEN p -> 'withdraw' = 'true'::jsonb THEN 'WITHDRAWN' ELSE 'MATCHED' END, 'txn_line:' || (p ->> 'line_id'), jsonb_build_object('from', r.period_from, 'to', r.period_to));
  RETURN public.tfai_payroll_remit_json(p_company, v_from);
END
$fn$;

CREATE FUNCTION public.tfai_payroll_entry_plan_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_pay_period;
  r record;
  v_acct text;
  v_lines jsonb := '[]'::jsonb;
  v_src jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_pay_period_row(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  IF EXISTS (SELECT 1 FROM public.tfai_period_employees(t) x WHERE NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = t.id AND l.employee_id = x.id AND l.state = 'FINAL')) THEN
    PERFORM public.tfai_refuse('E-PAYROLL-NOT-FINAL', '{"field": "period_id"}');
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_payroll_proposal k JOIN public.tfai_proposal q ON q.company_id = k.company_id AND q.id = k.proposal_id
              WHERE k.company_id = p_company AND k.period_id = t.id AND q.status NOT IN ('REJECTED', 'WITHDRAWN')) THEN
    PERFORM public.tfai_refuse('E-CONFLICT', '{"field": "period_id"}');
  END IF;
  FOR r IN SELECT * FROM public.tfai_payroll_entry(p_company, t.id) x ORDER BY x.n LOOP
    v_acct := btrim(coalesce(p ->> r.role, ''));
    IF v_acct = '' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', r.role)); END IF;
    IF NOT public.tfai_supdoc_account_known(p_company, v_acct) THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', r.role)); END IF;
    v_lines := v_lines || jsonb_build_object('account', v_acct, 'side', CASE WHEN r.debit > 0 THEN 'DEBIT' ELSE 'CREDIT' END, 'amount', public.tfai_minor_decimal(greatest(r.debit, r.credit), 'CAD'),
                                             'currency', 'CAD', 'tax_code', '');
  END LOOP;
  SELECT jsonb_agg(DISTINCT x.s) INTO v_src FROM (
    SELECT l.returned ->> 'source_id' AS s FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = t.id AND l.state = 'FINAL'
    UNION SELECT g.source_id::text FROM public.tfai_timesheet s JOIN public.tfai_timesheet_reading g ON g.company_id = s.company_id AND g.timesheet_id = s.id AND g.state = 'ACCEPTED'
           WHERE s.company_id = p_company AND s.period_id = t.id AND g.source_id IS NOT NULL) x;
  RETURN jsonb_build_object('period_id', t.id, 'input', jsonb_build_object('kind', 'EXPENSE', 'content', jsonb_build_object('entry_date', t.pay_date,
    'memo', 'Payroll ' || t.start_date || ' to ' || t.end_date || ', pay date ' || t.pay_date, 'lines', v_lines, 'source_ids', v_src)));
END
$fn$;

CREATE FUNCTION public.tfai_payroll_entry_link_do(p_company uuid, p_user bigint, p_period uuid, p_proposal uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM 1 FROM public.tfai_proposal WHERE company_id = p_company AND id = p_proposal AND created_by = p_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_payroll_proposal (company_id, period_id, proposal_id, created_by_id, created_at) VALUES (p_company, p_period, p_proposal, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_ENTRY_PROPOSED', 'pay_period:' || p_period, jsonb_build_object('proposal_id', p_proposal));
  RETURN jsonb_build_object('period_id', p_period);
END
$fn$;

-- ---------------------------------------------------------------------------- 7. reports 14 and 15, the employee list (FU-45, PAY-008)
CREATE FUNCTION public.tfai_payroll_today() RETURNS date
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT (public.tfai_clock() AT TIME ZONE 'America/Toronto')::date $fn$;

CREATE FUNCTION public.tfai_payroll_remit_json(p_company uuid, p_from date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('period_from', x.period_from, 'period_to', x.period_to, 'remitter', x.remitter, 'due_day', x.day, 'due', x.due, 'payslips', x.lines, 'not_final', x.open_lines, 'nil', x.total = 0,
    'due_amount', public.tfai_minor_decimal(x.total, 'CAD'), 'paid', public.tfai_minor_decimal(x.paid, 'CAD'), 'difference', public.tfai_minor_decimal(x.total - x.paid, 'CAD'),
    'payments', (SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', y.line_id, 'posted_on', b.posted_on, 'amount', public.tfai_minor_decimal(y.amount_minor, 'CAD')) ORDER BY b.posted_on), '[]'::jsonb)
                   FROM public.tfai_payroll_payment y JOIN public.tfai_txn_line b ON b.id = y.line_id WHERE y.company_id = p_company AND y.withdrawn_at IS NULL AND y.period_from = x.period_from AND y.period_to = x.period_to),
    'candidates', CASE WHEN x.total > x.paid THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', b.id, 'posted_on', b.posted_on, 'description', b.description) ORDER BY b.posted_on), '[]'::jsonb)
                   FROM public.tfai_txn_line b JOIN public.tfai_account a ON a.company_id = b.company_id AND a.id = b.account_id AND a.kind = 'BANK' AND public.tfai_line_out(a.kind, b.effect)
                  WHERE b.company_id = p_company AND b.duplicate_of_id IS NULL AND b.currency = 'CAD' AND b.amount_minor = x.total - x.paid AND b.posted_on BETWEEN x.period_from AND x.due + 60
                    AND NOT EXISTS (SELECT 1 FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.line_id = b.id AND y.withdrawn_at IS NULL)) ELSE '[]'::jsonb END)
    FROM public.tfai_payroll_remit(p_company, extract(year FROM p_from)::int) x WHERE x.period_from = p_from
$fn$;

-- the remitting periods that matter: with pay in them, or without any between the first pay and today (a nil remittance to report)
CREATE FUNCTION public.tfai_payroll_remit_live(p_company uuid, p_year int) RETURNS SETOF date
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH f AS (SELECT CASE WHEN EXISTS (SELECT 1 FROM public.tfai_pay_opening o WHERE o.company_id = p_company AND o.year <= p_year) THEN make_date(p_year, 1, 1) ELSE
      (SELECT min(t.pay_date) FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
        WHERE l.company_id = p_company AND l.state IN ('DRAFT', 'STALE', 'FINAL')) END AS d)
  SELECT r.period_from FROM f, public.tfai_payroll_remit(p_company, p_year) r
   WHERE r.lines > 0 OR r.paid > 0 OR (r.period_to >= f.d AND r.period_to < public.tfai_payroll_today()) ORDER BY 1
$fn$;

-- the figures of a calendar year by employee, whole cents: opening figures, pay lines, and both
CREATE FUNCTION public.tfai_payroll_year(p_company uuid, p_year int, p_final boolean)
RETURNS TABLE (employee_id uuid, code text, rec jsonb, opening jsonb, lines jsonb, total jsonb, n int, open_n int)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH k AS (SELECT unnest('{gross,vacation,benefit,cpp,cpp2,ei,tax,net,employer_cpp,employer_cpp2,employer_ei,pensionable,insurable}'::text[]) AS k)
  SELECT e.id, e.code, public.tfai_employee_at(p_company, e.id, make_date(p_year, 12, 31)), o.data, s.sums,
         (SELECT jsonb_object_agg(k.k, coalesce((o.data ->> k.k)::bigint, 0) + coalesce((s.sums ->> k.k)::bigint, 0)) FROM k), s.n, s.o
    FROM public.tfai_employee e
    LEFT JOIN LATERAL (SELECT x.data FROM public.tfai_pay_opening x WHERE x.company_id = p_company AND x.employee_id = e.id AND x.year = p_year ORDER BY x.version_no DESC LIMIT 1) o ON true,
    LATERAL (SELECT (count(*) FILTER (WHERE l.state = 'FINAL' OR NOT p_final))::int AS n, (count(*) FILTER (WHERE l.state <> 'FINAL'))::int AS o,
               (SELECT jsonb_object_agg(k.k, (SELECT coalesce(sum((q.result ->> k.k)::bigint), 0)::bigint FROM public.tfai_pay_line q JOIN public.tfai_pay_period u ON u.company_id = q.company_id AND u.id = q.period_id
                  WHERE q.company_id = p_company AND q.employee_id = e.id AND extract(year FROM u.pay_date) = p_year AND (q.state = 'FINAL' OR (NOT p_final AND q.state IN ('DRAFT', 'STALE'))))) FROM k) AS sums
               FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
              WHERE l.company_id = p_company AND l.employee_id = e.id AND l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM t.pay_date) = p_year) s
   WHERE e.company_id = p_company AND (o.data IS NOT NULL OR s.n + s.o > 0) ORDER BY e.code
$fn$;

CREATE FUNCTION public.tfai_report_payroll_register(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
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

CREATE FUNCTION public.tfai_report_payroll_remittances(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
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

CREATE FUNCTION public.tfai_report_employee_list(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN count(*) > 0 THEN jsonb_build_object('title', 'Employee list',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Private: this file holds complete social insurance numbers. Do not share the folder.'),
    'notes', '[]'::jsonb,
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Employees', 'columns', '[{"title": "Employee", "type": "TEXT"}, {"title": "Name", "type": "TEXT"}, {"title": "SIN", "type": "TEXT"}, {"title": "Address", "type": "TEXT"},
       {"title": "Start", "type": "DATE"}, {"title": "End", "type": "DATE"}, {"title": "Pay basis", "type": "TEXT"}, {"title": "Rate", "type": "DECIMAL"}, {"title": "Pay frequency", "type": "TEXT"},
       {"title": "Hours a week", "type": "DECIMAL"}, {"title": "Vacation percent", "type": "DECIMAL"}, {"title": "Vacation pay", "type": "TEXT"}, {"title": "TD1 federal", "type": "TEXT"}, {"title": "TD1 Ontario", "type": "TEXT"},
       {"title": "Relation", "type": "TEXT"}, {"title": "CPP", "type": "TEXT"}, {"title": "EI", "type": "TEXT"}]'::jsonb,
      'rows', jsonb_agg(jsonb_build_array(e.code, r ->> 'name', CASE WHEN e.sin_cipher IS NOT NULL THEN '{{SIN:' || e.id || '}}' ELSE 'MISSING' END, r ->> 'address', r ->> 'start_date', r ->> 'end_date', r ->> 'pay_basis', r ->> 'rate',
        r ->> 'frequency', r ->> 'week_hours', r ->> 'vacation_percent', r ->> 'vacation_method', r ->> 'td1_federal', r ->> 'td1_ontario', r ->> 'relation', r ->> 'cpp', r ->> 'ei') ORDER BY e.code))),
    'trace', jsonb_agg(jsonb_build_object('figure', 'Employee ' || e.code, 'sources', 'Employee record version ' || (SELECT max(v.version_no) FROM public.tfai_employee_version v WHERE v.company_id = p_company AND v.employee_id = e.id)
        || ', number ' || coalesce('recorded ' || to_char(e.sin_set_at AT TIME ZONE 'America/Toronto', 'YYYY-MM-DD HH24:MI:SS'), 'not recorded'), 'rule', 'The record in force today') ORDER BY e.code)) END
    FROM public.tfai_employee e, LATERAL (SELECT public.tfai_employee_at(p_company, e.id, public.tfai_payroll_today()) AS r) x WHERE e.company_id = p_company
$fn$;

-- ---------------------------------------------------------------------------- 8. T4 drafts (FU-46, PAY-004)
-- Final pay slips and confirmed opening figures only. What the system does not know is an open point, never a guess.
CREATE FUNCTION public.tfai_report_t4_drafts(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb := (public.tfai_settings_accepted(p_company)).content;
  v_acct text := (s #>> '{profile,F-013}') || (s #>> '{tax,F-042}');
  k record;
  y record;
  e public.tfai_employee;
  f jsonb;
  m int;
  b14 bigint; b24 bigint; b26 bigint; v_ded bigint;
  v_open jsonb := '[]'::jsonb;
  v_slips jsonb := '[]'::jsonb;
  v_none jsonb := '[]'::jsonb;
  v_trace jsonb := '[]'::jsonb;
  t jsonb := '{}'::jsonb;
  c text;
  v_n int := 0;
  v_opening boolean := false;
  v_paid bigint;
  v_all bigint := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_payroll_year(p_company, p_year, true)) THEN RETURN NULL; END IF;
  SELECT * INTO k FROM public.tfai_payroll_pack_for(p_company, make_date(p_year, 12, 31));
  IF k.pack IS NULL THEN PERFORM public.tfai_refuse('E-PAYROLL-NO-RATES', jsonb_build_object('field', 'fiscal_year')); END IF;
  IF v_acct IS NULL THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Company', '', 'Business number or payroll account missing on Settings: box 54')); END IF;
  FOREACH c IN ARRAY '{gross,benefit,cpp,cpp2,ei,tax,employer_cpp,employer_cpp2,employer_ei}'::text[] LOOP t := t || jsonb_build_object(c, 0); END LOOP;
  FOR y IN SELECT * FROM public.tfai_payroll_year(p_company, p_year, true) LOOP
    f := y.total;
    SELECT * INTO e FROM public.tfai_employee x WHERE x.company_id = p_company AND x.id = y.employee_id;
    IF y.open_n > 0 THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Pay', y.code, y.open_n || ' pay slips of the year are not final and not in this draft')); END IF;
    IF y.opening IS NOT NULL THEN
      v_opening := true;
      v_open := v_open || jsonb_build_array(jsonb_build_array('Pay', y.code, 'Opening figures until ' || (y.opening ->> 'until') || ' are included: check them against the earlier payroll records'));
    END IF;
    CONTINUE WHEN y.n = 0 AND y.opening IS NULL;
    b14 := (f ->> 'gross')::bigint + (f ->> 'benefit')::bigint;
    v_ded := (f ->> 'cpp')::bigint + (f ->> 'cpp2')::bigint + (f ->> 'ei')::bigint + (f ->> 'tax')::bigint;
    IF b14 <= 50000 AND v_ded = 0 THEN
      v_none := v_none || jsonb_build_array(jsonb_build_array('No slip', y.code, 'Pay of the year is not above 500.00 and nothing was deducted'));
      CONTINUE;
    END IF;
    m := (y.rec ->> 'cpp_months')::int;
    b26 := least((f ->> 'pensionable')::bigint, round((k.data #>> '{cpp,yampe}')::numeric * 100 * CASE WHEN m = 0 THEN 12 ELSE m END / 12)::bigint);
    b24 := least((f ->> 'insurable')::bigint, ((k.data #>> '{ei,ceiling}')::numeric * 100)::bigint);
    IF e.sin_cipher IS NULL THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Employee', y.code, 'Social insurance number missing: box 12 shows nine zeros')); END IF;
    IF y.rec ->> 'address' IS NULL THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Employee', y.code, 'Address missing')); END IF;
    IF y.rec ->> 'dental_code' IS NULL THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Employee', y.code, 'Box 45, access to dental care insurance on December 31: code 1 to 5 not recorded')); END IF;
    IF (f ->> 'benefit')::bigint > 0 THEN v_open := v_open || jsonb_build_array(jsonb_build_array('CPA', y.code, 'Taxable benefit shown under code 40: confirm the code')); END IF;
    IF y.rec ->> 'cpp' = 'NORMAL' AND m < 12 THEN v_open := v_open || jsonb_build_array(jsonb_build_array('CPA', y.code, 'CPP for ' || m || ' months of the year: confirm boxes 16, 16A, 26 and 28')); END IF;
    v_slips := v_slips || jsonb_build_array(jsonb_build_array(y.code, CASE WHEN e.sin_cipher IS NOT NULL THEN '{{SIN:' || e.id || '}}' ELSE '000000000' END, y.rec ->> 'name', y.rec ->> 'address', 'ON',
      b14, f -> 'cpp', f -> 'cpp2', f -> 'ei', f -> 'tax', b24, b26,
      nullif(concat_ws(', ', CASE WHEN y.rec ->> 'cpp' = 'EXEMPT' AND (f ->> 'cpp')::bigint + (f ->> 'cpp2')::bigint + b26 = 0 THEN 'CPP' END,
                             CASE WHEN y.rec ->> 'ei' = 'NOT_INSURABLE' AND (f ->> 'ei')::bigint + b24 = 0 THEN 'EI' END), ''),
      nullif((f ->> 'benefit')::bigint, 0), y.rec ->> 'dental_code', v_acct));
    v_trace := v_trace || jsonb_build_object('figure', 'Slip of ' || y.code, 'sources', y.n || ' final pay slips of the year' || CASE WHEN y.opening IS NOT NULL THEN ' and the opening figures' ELSE '' END
      || ', employee record, number ' || coalesce('recorded ' || to_char(e.sin_set_at AT TIME ZONE 'America/Toronto', 'YYYY-MM-DD HH24:MI:SS'), 'not recorded'),
      'rule', 'Sum by pay date; box 14 with the taxable benefits; box 24 at most ' || (k.data #>> '{ei,ceiling}') || ', box 26 at most ' || (k.data #>> '{cpp,yampe}') || ' for twelve months');
    v_n := v_n + 1;
    FOREACH c IN ARRAY '{gross,benefit,cpp,cpp2,ei,tax,employer_cpp,employer_cpp2,employer_ei}'::text[] LOOP t := t || jsonb_build_object(c, (t ->> c)::bigint + (f ->> c)::bigint); END LOOP;
  END LOOP;
  v_open := v_open || coalesce((SELECT jsonb_agg(jsonb_build_array('Pay', x.code, 'The period ' || p.start_date || ' to ' || p.end_date || ' is not calculated') ORDER BY p.start_date, x.code)
      FROM public.tfai_pay_period p, public.tfai_period_employees(p) x WHERE p.company_id = p_company AND extract(year FROM p.pay_date) = p_year
       AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = p.id AND l.employee_id = x.id AND l.state IN ('DRAFT', 'STALE', 'FINAL'))), '[]'::jsonb);
  SELECT coalesce(sum(r.paid), 0) INTO v_paid FROM public.tfai_payroll_remit(p_company, p_year) r;
  SELECT coalesce(sum((t ->> x)::bigint), 0) INTO v_all FROM unnest('{cpp,cpp2,ei,tax,employer_cpp,employer_cpp2,employer_ei}'::text[]) x;
  IF v_opening THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Company', '', 'Line 82: what was remitted before the opening date is not known here; lines 82, 84 and 86 are left empty'));
  ELSIF v_paid <> v_all THEN v_open := v_open || jsonb_build_array(jsonb_build_array('Company', '', 'The remittances matched in the bank differ from line 80: see report 15')); END IF;
  v_open := v_open || jsonb_build_array(jsonb_build_array('CPA', '', 'Lines 74 to 78 (proprietor, contact person) and the certification are not filled in')) || v_none;
  RETURN jsonb_build_object('title', 'T4 drafts',
    'lines', jsonb_build_array((SELECT x.legal_name FROM public.tfai_company x WHERE x.id = p_company), concat_ws(', ', s #>> '{profile,F-017}', s #>> '{profile,F-018}', s #>> '{profile,F-019}', s #>> '{profile,F-020}'),
      'Calendar year ' || p_year, 'DRAFT - prepared for CPA review - not filed', 'Due ' || public.tfai_cra_due(make_date(p_year + 1, 3, 1) - 1)),
    'notes', '["Private: this file holds complete social insurance numbers. Share it with the CPA only.",
               "Not covered: another province than Ontario, pension plans, union dues, garnishments, commission employees, Quebec, T4A."]'::jsonb,
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Open points', 'columns', '[{"title": "Kind", "type": "TEXT"}, {"title": "Employee", "type": "TEXT"}, {"title": "Point", "type": "TEXT"}]'::jsonb, 'rows', v_open),
      jsonb_build_object('name', 'T4 slips', 'columns', '[{"title": "Employee", "type": "TEXT"}, {"title": "12 SIN", "type": "TEXT"}, {"title": "Name", "type": "TEXT"}, {"title": "Address", "type": "TEXT"}, {"title": "10", "type": "TEXT"},
         {"title": "14 Income", "type": "MONEY", "sum": true}, {"title": "16 CPP", "type": "MONEY", "sum": true}, {"title": "16A CPP2", "type": "MONEY", "sum": true}, {"title": "18 EI", "type": "MONEY", "sum": true},
         {"title": "22 Tax", "type": "MONEY", "sum": true}, {"title": "24 Insurable", "type": "MONEY"}, {"title": "26 Pensionable", "type": "MONEY"}, {"title": "28 Exempt", "type": "TEXT"},
         {"title": "Code 40", "type": "MONEY"}, {"title": "45", "type": "TEXT"}, {"title": "54 Account", "type": "TEXT"}]'::jsonb, 'rows', v_slips),
      jsonb_build_object('name', 'T4 Summary', 'columns', '[{"title": "Line", "type": "TEXT"}, {"title": "Description", "type": "TEXT"}, {"title": "Amount", "type": "MONEY"}, {"title": "Value", "type": "TEXT"}]'::jsonb,
        'rows', jsonb_build_array(
          jsonb_build_array('54', 'Payroll account', NULL, v_acct), jsonb_build_array('88', 'T4 slips', NULL, v_n::text),
          jsonb_build_array('14', 'Employment income', (t ->> 'gross')::bigint + (t ->> 'benefit')::bigint, NULL),
          jsonb_build_array('16', 'Employees'' CPP contributions', t -> 'cpp', NULL), jsonb_build_array('16A', 'Employees'' second CPP contributions', t -> 'cpp2', NULL),
          jsonb_build_array('27', 'Employer''s CPP contributions', t -> 'employer_cpp', NULL), jsonb_build_array('27A', 'Employer''s second CPP contributions', t -> 'employer_cpp2', NULL),
          jsonb_build_array('18', 'Employees'' EI premiums', t -> 'ei', NULL), jsonb_build_array('19', 'Employer''s EI premiums', t -> 'employer_ei', NULL),
          jsonb_build_array('22', 'Income tax deducted', t -> 'tax', NULL), jsonb_build_array('80', 'Total deductions reported', v_all, NULL),
          jsonb_build_array('82', 'Remittances', CASE WHEN NOT v_opening THEN v_paid END, NULL),
          jsonb_build_array('84', 'Overpayment', CASE WHEN NOT v_opening THEN CASE WHEN v_paid - v_all > 200 THEN v_paid - v_all ELSE 0 END END, NULL),
          jsonb_build_array('86', 'Balance due', CASE WHEN NOT v_opening THEN CASE WHEN v_all - v_paid > 200 THEN v_all - v_paid ELSE 0 END END, NULL)))),
    'trace', v_trace || jsonb_build_array(
      jsonb_build_object('figure', 'T4 Summary', 'sources', 'The sheet T4 slips, the employer contributions of the same pay slips, and the matched bank lines of report 15',
        'rule', 'Line 80 = 16 + 16A + 27 + 27A + 18 + 19 + 22; a difference of 2.00 or less is neither charged nor refunded'),
      jsonb_build_object('figure', 'Boxes and lines', 'sources', 'https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/completing-filing-information-returns/t4-information-employers/t4-slip.html (read 2026-12-24); '
        || public.tfai_pack_name(k.pack), 'rule', 'CRA instructions for the T4 slip and the T4 Summary')));
END
$fn$;

-- ---------------------------------------------------------------------------- 9. the state of payroll, for the page and the AI host
CREATE FUNCTION public.tfai_payroll_status_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_today date;
  v_year int;
  v_one uuid;
  v_periods jsonb;
  v_remit jsonb;
  m jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_today := public.tfai_payroll_today();
  IF p ? 'year' AND NOT public.tfai_intake_int(p -> 'year', 2000, 2200) THEN PERFORM public.tfai_refuse('E-OUTPUT-YEAR', '{"field": "year"}'); END IF;
  IF p ? 'period_id' THEN v_one := (public.tfai_pay_period_row(p_company, p)).id; END IF;
  v_year := coalesce((p ->> 'year')::int, (SELECT extract(year FROM t.pay_date)::int FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.id = v_one), extract(year FROM v_today)::int);
  SELECT coalesce(jsonb_agg(jsonb_build_object('period_id', t.id, 'frequency', t.frequency, 'start_date', t.start_date, 'end_date', t.end_date, 'pay_date', t.pay_date,
      'state', CASE WHEN x.n > 0 AND x.final = x.n THEN 'FINAL' WHEN x.lines = 0 THEN CASE WHEN x.ok = x.n THEN 'READY' ELSE 'OPEN' END WHEN x.stale > 0 OR x.lines < x.n THEN 'CALCULATE_AGAIN' ELSE 'DRAFT' END,
      'timesheets', x.sheets,
      'lines', (SELECT coalesce(jsonb_agg(public.tfai_pay_line_json(l) - CASE WHEN t.id = v_one THEN '{}'::text[] ELSE '{steps}'::text[] END ORDER BY l.employee_id), '[]'::jsonb) FROM public.tfai_pay_line l
                 WHERE l.company_id = p_company AND l.period_id = t.id AND l.state IN ('DRAFT', 'STALE', 'FINAL')),
      'amounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('employee_code', a.code, 'kind', a.kind, 'amount', public.tfai_minor_decimal(a.amount_minor, 'CAD'), 'reason', a.reason) ORDER BY a.code, a.kind), '[]'::jsonb)
                    FROM (SELECT DISTINCT ON (a.employee_id, a.kind) e.code, a.kind, a.amount_minor, a.reason FROM public.tfai_pay_amount a JOIN public.tfai_employee e ON e.id = a.employee_id
                           WHERE a.company_id = p_company AND a.period_id = t.id ORDER BY a.employee_id, a.kind, a.id DESC) a WHERE a.amount_minor IS NOT NULL),
      'entry', CASE WHEN t.id = v_one THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('role', k.role, 'title', k.title, 'debit', public.tfai_minor_decimal(k.debit, 'CAD'), 'credit', public.tfai_minor_decimal(k.credit, 'CAD')) ORDER BY k.n), '[]'::jsonb)
                    FROM public.tfai_payroll_entry(p_company, t.id) k) END,
      'proposals', (SELECT coalesce(jsonb_agg(jsonb_build_object('proposal_id', q.id, 'status', q.status) ORDER BY k.created_at), '[]'::jsonb) FROM public.tfai_payroll_proposal k
                      JOIN public.tfai_proposal q ON q.company_id = k.company_id AND q.id = k.proposal_id WHERE k.company_id = p_company AND k.period_id = t.id)) ORDER BY t.pay_date DESC, t.frequency), '[]'::jsonb)
    INTO v_periods FROM public.tfai_pay_period t, LATERAL (
      SELECT count(*) AS n, count(*) FILTER (WHERE l.state = 'FINAL') AS final, count(*) FILTER (WHERE l.state = 'STALE') AS stale, count(l.id) AS lines, count(*) FILTER (WHERE g.state = 'ACCEPTED') AS ok,
        jsonb_agg(jsonb_build_object('timesheet_id', s.id, 'employee_code', z.code, 'name', z.rec ->> 'name', 'state', coalesce(g.state, CASE WHEN s.id IS NULL THEN 'NOT_ORDERED' ELSE 'WAITING' END), 'basis', g.basis,
          'source_id', g.source_id, 'findings', coalesce(g.findings, '[]'::jsonb),
          'hours', (SELECT trim_scale(sum((h ->> 'regular')::numeric + (h ->> 'overtime')::numeric + (h ->> 'holiday')::numeric + (h ->> 'vacation')::numeric))::text FROM jsonb_array_elements(g.rows) h)) ORDER BY z.code) AS sheets
        FROM public.tfai_period_employees(t) z LEFT JOIN public.tfai_timesheet s ON s.company_id = p_company AND s.period_id = t.id AND s.employee_id = z.id
        LEFT JOIN LATERAL (SELECT r.* FROM public.tfai_timesheet_reading r WHERE r.company_id = p_company AND r.timesheet_id = s.id ORDER BY (r.state = 'ACCEPTED') DESC, r.id DESC LIMIT 1) g ON true
        LEFT JOIN public.tfai_pay_line l ON l.company_id = p_company AND l.period_id = t.id AND l.employee_id = z.id AND l.state IN ('DRAFT', 'STALE', 'FINAL')) x
   WHERE t.company_id = p_company AND CASE WHEN v_one IS NOT NULL THEN t.id = v_one ELSE extract(year FROM t.pay_date) = v_year END;
  SELECT coalesce(jsonb_agg(public.tfai_payroll_remit_json(p_company, d) ORDER BY d), '[]'::jsonb) INTO v_remit FROM public.tfai_payroll_remit_live(p_company, v_year) d;

  -- what waits for somebody, in the order of the work
  SELECT m || coalesce(jsonb_agg(jsonb_build_object('code', 'CPA_EI', 'employee', e.code) ORDER BY e.code), '[]'::jsonb) INTO m FROM public.tfai_employee e WHERE e.company_id = p_company AND public.tfai_employee_at(p_company, e.id, v_today) ->> 'ei' = 'OPEN';
  SELECT m || coalesce(jsonb_agg(jsonb_build_object('code', 'SIN_MISSING', 'employee', e.code) ORDER BY e.code), '[]'::jsonb) INTO m FROM public.tfai_employee e WHERE e.company_id = p_company AND e.sin_cipher IS NULL;
  SELECT m || coalesce(jsonb_agg(DISTINCT jsonb_build_object('code', CASE WHEN k.pack IS NULL THEN 'NO_RATES' ELSE 'RATES_UNCONFIRMED' END, 'pack', k.pack, 'pay_year', extract(year FROM t.pay_date))), '[]'::jsonb) INTO m
    FROM public.tfai_pay_period t LEFT JOIN LATERAL public.tfai_payroll_pack_for(p_company, t.pay_date) k ON true WHERE t.company_id = p_company AND k.confirmed IS NOT TRUE
     AND EXISTS (SELECT 1 FROM public.tfai_period_employees(t) x WHERE NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.period_id = t.id AND l.employee_id = x.id AND l.state = 'FINAL'));
  SELECT m || coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', x.code, 'period_id', x.period_id, 'start_date', x.start_date, 'end_date', x.end_date, 'pay_date', x.pay_date, 'employees', x.codes)) ORDER BY x.pay_date, x.o), '[]'::jsonb) INTO m
    FROM (SELECT z.o, z.code, t.id AS period_id, t.start_date, t.end_date, t.pay_date, jsonb_agg(w.code ORDER BY w.code) AS codes
            FROM public.tfai_pay_period t CROSS JOIN LATERAL public.tfai_period_employees(t) w
            LEFT JOIN public.tfai_timesheet s ON s.company_id = p_company AND s.period_id = t.id AND s.employee_id = w.id
            LEFT JOIN LATERAL (SELECT r.state FROM public.tfai_timesheet_reading r WHERE r.company_id = p_company AND r.timesheet_id = s.id ORDER BY (r.state = 'ACCEPTED') DESC, r.id DESC LIMIT 1) g ON true
            LEFT JOIN public.tfai_pay_line l ON l.company_id = p_company AND l.period_id = t.id AND l.employee_id = w.id AND l.state IN ('DRAFT', 'STALE', 'FINAL'),
            LATERAL (SELECT CASE WHEN l.state = 'FINAL' THEN NULL WHEN l.state = 'STALE' THEN 4 WHEN l.returned ->> 'result' = 'DIFFERENT' THEN 5 WHEN l.state = 'DRAFT' THEN 6
                                 WHEN g.state = 'ACCEPTED' THEN 3 WHEN g.state = 'REFUSED' THEN 1 WHEN t.end_date < v_today THEN 2 END AS o) u,
            LATERAL (VALUES (1, 'TIMESHEET_REFUSED'), (2, 'TIMESHEET_WAITING'), (3, 'CALCULATE'), (4, 'CALCULATE_AGAIN'), (5, 'PAYSLIP_DIFFERENT'), (6, 'PAYSLIP_WAITING')) z (o, code)
           WHERE t.company_id = p_company AND z.o = u.o GROUP BY z.o, z.code, t.id, t.start_date, t.end_date, t.pay_date) x;
  SELECT m || coalesce(jsonb_agg(jsonb_build_object('code', CASE WHEN r.due < v_today THEN 'REMITTANCE_LATE' ELSE 'REMITTANCE_DUE' END, 'period_from', r.period_from, 'period_to', r.period_to, 'due', r.due) ORDER BY r.due), '[]'::jsonb) INTO m
    FROM generate_series(extract(year FROM v_today)::int - 1, extract(year FROM v_today)::int) g, public.tfai_payroll_remit(p_company, g) r
   WHERE r.lines > 0 AND r.total <> r.paid AND r.period_to < v_today AND r.due < v_today + 15;
  RETURN jsonb_build_object('year', v_year, 'today', v_today,
    'employees', (SELECT coalesce(jsonb_agg(public.tfai_employee_json(e, v_today) || jsonb_build_object('opening', (SELECT jsonb_object_agg(o.k, CASE WHEN o.k = 'until' THEN o.v ELSE public.tfai_minor_decimal(o.v::bigint, 'CAD') END)
                      FROM (SELECT x.data FROM public.tfai_pay_opening x WHERE x.company_id = p_company AND x.employee_id = e.id AND x.year = v_year ORDER BY x.version_no DESC LIMIT 1) d, jsonb_each_text(d.data) o (k, v))) ORDER BY e.code), '[]'::jsonb)
                    FROM public.tfai_employee e WHERE e.company_id = p_company),
    'settings', jsonb_build_object('remitter', public.tfai_payroll_remitter(p_company, v_today), 'versions', (SELECT coalesce(jsonb_agg(jsonb_build_object('version', s.version_no, 'effective_from', s.effective_from, 'remitter', s.remitter) ORDER BY s.version_no DESC), '[]'::jsonb)
                    FROM public.tfai_payroll_setting s WHERE s.company_id = p_company), 'health_tax_and_wsib', 'OFF'),
    'rates', (SELECT jsonb_agg(to_jsonb(k) || jsonb_build_object('confirmed_at', (SELECT max(u.confirmed_at) FROM public.tfai_payroll_pack_use u WHERE u.company_id = p_company AND u.pack = k.pack AND u.data_sha256 = public.tfai_payroll_pack_sha(k.data)))
                    ORDER BY k.effective_from DESC) FROM public.tfai_payroll_packs() k),
    'periods', v_periods, 'remittances', v_remit, 'open', m)
    -- the PDF files and pictures of folder 26 that are neither a timesheet, a pay slip of ours nor used already: one may be the pay slip that was paid
    || CASE WHEN v_one IS NULL THEN '{}' ELSE jsonb_build_object('documents', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', x.id, 'name', x.original_filename) ORDER BY x.uploaded_at DESC, x.id), '[]'::jsonb)
         FROM (SELECT r.id, r.original_filename, r.uploaded_at FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.integrity_state = 'VERIFIED' AND r.uploaded_at > public.tfai_clock() - interval '400 days'
                  AND (r.media_type = 'application/pdf' OR r.media_type LIKE 'image/%') AND public.tfai_source_folder_kind(p_company, r.id) = 'TIMESHEET_PAYROLL'
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = r.id)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.state = 'FINAL' AND l.returned ->> 'source_id' = r.id::text)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.company_id = p_company AND o.files @> jsonb_build_array(jsonb_build_object('sha256', r.blob_sha256)))
                ORDER BY r.uploaded_at DESC, r.id LIMIT 40) x)) END;
END
$fn$;
-- ---------------------------------------------------------------------------- 10. the places it hooks into
CREATE OR REPLACE FUNCTION public.tfai_output_kinds() RETURNS TABLE (report text, no text, title text, folder text, formats text[], basis text, fn text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('MISSING_DOCUMENTS', '17', 'Missing documents', '50-Corp-Reports/YYYY', '{PDF,XLSX}'::text[], 'FISCAL', 'tfai_report_missing_documents'),
    ('PAYROLL_REGISTER', '14', 'Payroll register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'CALENDAR', 'tfai_report_payroll_register'),
    ('PAYROLL_REMITTANCES', '15', 'Payroll remittances', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'CALENDAR', 'tfai_report_payroll_remittances'),
    ('EMPLOYEE_LIST', '', 'Employee list', '70-Employee-Private', '{XLSX}', 'NONE', 'tfai_report_employee_list'),
    ('T4_DRAFTS', '', 'T4 drafts', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'CALENDAR', 'tfai_report_t4_drafts'),
    ('TIMESHEET', '', 'Timesheet', '50-Corp-Reports/YYYY/Payroll', '{XLSX}', 'EVENT', ''),
    ('PAYSLIP', '', 'Pay slip', '50-Corp-Reports/YYYY/Payroll', '{PDF}', 'EVENT', ''),
    ('PAY_PERIOD_SUMMARY', '', 'Pay period summary', '50-Corp-Reports/YYYY/Payroll', '{PDF,XLSX}', 'EVENT', '')
$fn$;

-- Folder 26 is read from now on (Owner, 2026-12-24). The test stays in its place for the callers; no folder is left alone.
CREATE OR REPLACE FUNCTION public.tfai_folder_private(p_folder text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT false $fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$,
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
      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$          'files', v_old.files) END);
    END IF;$a$,
$a$          'files', v_old.files) END);
      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN  -- the ciphertext; only the Worker can read it
        v_output := v_output || jsonb_build_object('secrets', (SELECT coalesce(jsonb_agg(jsonb_build_object('employee_id', e.id, 'cipher', e.sin_cipher, 'key', e.sin_key) ORDER BY e.code), '[]'::jsonb)
          FROM public.tfai_employee e WHERE e.company_id = o.company_id AND e.sin_cipher IS NOT NULL AND strpos(o.spec::text, '{{SIN:' || e.id || '}}') > 0));
      END IF;
    END IF;$a$],
    ['public.tfai_output_order(uuid, bigint, text, int, text, jsonb)',
$a$BEGIN
  SELECT * INTO k FROM public.tfai_output_kinds() x WHERE x.report = p_report;$a$,
$a$BEGIN
  IF p_report NOT IN ('EMPLOYEE_LIST', 'T4_DRAFTS') THEN  -- text of a document never becomes a mark for an employee's number
    p_spec := replace(p_spec::text, '{{SIN:', '{ {SIN:')::jsonb;
    v_totals := public.tfai_output_totals(p_spec);
    v_sha := encode(sha256(convert_to(p_spec::text, 'UTF8')), 'hex');
  END IF;
  SELECT * INTO k FROM public.tfai_output_kinds() x WHERE x.report = p_report;$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$  v_scan jsonb := public.tfai_scan(p_text);$a$,
$a$  v_scan jsonb;$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$BEGIN
  SELECT * INTO s FROM public.tfai_source_record$a$,
$a$BEGIN
  p_text := public.tfai_source_sin_mask(p_company, p_source, p_text);
  v_scan := public.tfai_scan(p_text);
  SELECT * INTO s FROM public.tfai_source_record$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$  RETURN jsonb_build_object('outcome', 'EXTRACTED',$a$,
$a$  PERFORM public.tfai_timesheet_read(p_company, p_source, p_text);
  RETURN jsonb_build_object('outcome', 'EXTRACTED',$a$],
    ['public.tfai_agent_parse_source(uuid, jsonb)',
$a$    v_text := public.tfai_format_utf8(v_bytes);
    SELECT t.body INTO v_body$a$,
$a$    v_text := public.tfai_source_sin_mask(v_cid, v_sid, public.tfai_format_utf8(v_bytes));
    SELECT t.body INTO v_body$a$],
    ['public.tfai_refusal_detail(text)',
$a$'exception_id', 'items', 'account']$a$,
$a$'exception_id', 'items', 'account',
                                     'employee', 'employees', 'periods', 'pack', 'findings', 'holiday', 'pay_date', 'until', 'final_until', 'year', 'allowed', 'min', 'max']$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'worklist') THEN$a$,
$a$'worklist', 'output_request', 'output_list', 'employee_set', 'employee_sin_set', 'payroll_settings_set', 'payroll_rates_confirm',
                                  'payroll_period_open', 'timesheet_record', 'payroll_amount_set', 'payroll_opening_set', 'payroll_calculate', 'payslip_return',
                                  'payroll_reopen', 'payroll_remittance_match', 'payroll_entry_propose', 'payroll_status') THEN$a$],
    ['public.tfai_intake_capabilities()',
$a$'PAYROLL', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED'$a$,
$a$'PAYROLL', 'DELIVERED'$a$]];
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

-- ---------------------------------------------------------------------------- 11. tools
-- what a proposed decision is bound to: any change of it makes the decision stale
CREATE FUNCTION public.tfai_decision_subject_payroll(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH e AS (SELECT x.id FROM public.tfai_employee x WHERE x.company_id = p_company AND (x.id = public.tfai_uuid(p ->> 'employee_id') OR (NOT p ? 'employee_id' AND x.code = upper(p ->> 'employee_code'))))
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'employees', CASE WHEN p ? 'pay_basis' AND NOT EXISTS (SELECT 1 FROM e) THEN (SELECT count(*) FROM public.tfai_employee x WHERE x.company_id = p_company) END,
    'employee_version', (SELECT max(v.version_no) FROM public.tfai_employee_version v JOIN e ON e.id = v.employee_id WHERE v.company_id = p_company),
    'opening', CASE WHEN p ? 'until' THEN (SELECT max(o.version_no) FROM public.tfai_pay_opening o JOIN e ON e.id = o.employee_id WHERE o.company_id = p_company) END,
    'setting', CASE WHEN p ? 'remitter' THEN (SELECT max(s.version_no) FROM public.tfai_payroll_setting s WHERE s.company_id = p_company) END,
    'pack', (SELECT public.tfai_payroll_pack_sha(k.data) FROM public.tfai_payroll_packs() k WHERE k.pack = p ->> 'pack'),
    'amount', (SELECT max(a.id) FROM public.tfai_pay_amount a WHERE a.company_id = p_company AND a.period_id = public.tfai_uuid(p ->> 'period_id')),
    'reading', (SELECT max(r.id) FROM public.tfai_timesheet_reading r WHERE r.company_id = p_company AND r.timesheet_id = public.tfai_uuid(p ->> 'timesheet_id')),
    'lines', (SELECT jsonb_agg(jsonb_build_array(l.id, l.state, l.returned ->> 'source_id') ORDER BY l.id) FROM public.tfai_pay_line l
               WHERE l.company_id = p_company AND (l.period_id = public.tfai_uuid(p ->> 'period_id') OR l.id = public.tfai_uuid(p ->> 'pay_line_id')))))
$fn$;

-- no field of a payroll call may carry a social insurance number, also none the tool does not know
CREATE FUNCTION public.tfai_payroll_input(p jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM jsonb_path_query(p, 'strict $.** ? (@.type() == "string" || @.type() == "number")') x WHERE public.tfai_uuid(x #>> '{}') IS NULL AND public.tfai_text_has_sin(x #>> '{}')) THEN
    RAISE EXCEPTION 'E-INPUT-PRIVATE' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- the web application: the ciphertext the Worker made from the number the user typed
CREATE FUNCTION public.tfai_tool_employee_sin_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_employee_sin_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_employee_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('employee_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_employee_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_settings_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('payroll_settings_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_payroll_settings_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_rates_confirm(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('payroll_rates_confirm', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_payroll_rates_confirm_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_period_open(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_payroll_period_open_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_timesheet_record(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('timesheet_record', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_timesheet_record_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_amount_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('payroll_amount_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_payroll_amount_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_opening_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('payroll_opening_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_payroll_opening_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_calculate(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_payroll_calculate_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_payslip_return(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('payslip_return', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_payslip_return_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_reopen(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  PERFORM public.tfai_payroll_input(p);
  v := public.tfai_user_act('payroll_reopen', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_payroll_reopen_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_remittance_match(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_payroll_remittance_match_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_payroll_entry_propose(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_plan jsonb;
  v_prop jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v_plan := public.tfai_payroll_entry_plan_do(v_cid, public.tfai_ctx_user_id(), p);
  v_prop := public.tfai_tool_proposal_create(v_plan -> 'input');
  RETURN jsonb_build_object('proposal', v_prop)
    || public.tfai_payroll_entry_link_do(v_cid, public.tfai_ctx_user_id(), public.tfai_uuid(v_plan ->> 'period_id'), public.tfai_uuid(v_prop ->> 'proposal_id'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_payroll_status(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_payroll_status_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

REVOKE ALL ON FUNCTION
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
  public.tfai_tool_payroll_entry_propose(jsonb), public.tfai_tool_payroll_status(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_employee_set_do(uuid, bigint, jsonb), public.tfai_employee_sin_set_do(uuid, bigint, jsonb), public.tfai_payroll_settings_set_do(uuid, bigint, jsonb),
  public.tfai_payroll_rates_confirm_do(uuid, bigint, jsonb), public.tfai_payroll_period_open_do(uuid, bigint, jsonb),
  public.tfai_timesheet_record_do(uuid, bigint, jsonb), public.tfai_payroll_amount_set_do(uuid, bigint, jsonb), public.tfai_payroll_opening_set_do(uuid, bigint, jsonb),
  public.tfai_payroll_calculate_do(uuid, bigint, jsonb), public.tfai_payslip_return_do(uuid, bigint, jsonb), public.tfai_payroll_reopen_do(uuid, bigint, jsonb),
  public.tfai_payroll_remittance_match_do(uuid, bigint, jsonb), public.tfai_payroll_entry_plan_do(uuid, bigint, jsonb),
  public.tfai_payroll_entry_link_do(uuid, bigint, uuid, uuid), public.tfai_payroll_status_do(uuid, bigint, jsonb), public.tfai_tool_employee_sin_set(jsonb),
  public.tfai_tool_employee_set(jsonb), public.tfai_tool_payroll_settings_set(jsonb), public.tfai_tool_payroll_rates_confirm(jsonb),
  public.tfai_tool_payroll_period_open(jsonb), public.tfai_tool_timesheet_record(jsonb), public.tfai_tool_payroll_amount_set(jsonb),
  public.tfai_tool_payroll_opening_set(jsonb), public.tfai_tool_payroll_calculate(jsonb), public.tfai_tool_payslip_return(jsonb), public.tfai_tool_payroll_reopen(jsonb),
  public.tfai_tool_payroll_remittance_match(jsonb), public.tfai_tool_payroll_entry_propose(jsonb), public.tfai_tool_payroll_status(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_payroll_input(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_payslip_back() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;
CREATE TRIGGER tfai_source_payslip_back AFTER UPDATE OF integrity_state ON public.tfai_source_record FOR EACH ROW
  WHEN (NEW.integrity_state = 'VERIFIED' AND OLD.integrity_state IS DISTINCT FROM NEW.integrity_state) EXECUTE FUNCTION public.tfai_payslip_back();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_payslip_back() FROM tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('employee_set', 'tfai_tool_employee_set', 'DENY_EMPLOYEE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{employee_id,employee_code,effective_from,name,address,start_date,end_date,pay_basis,rate,frequency,week_hours,vacation_percent,vacation_method,td1_federal,td1_ontario,extra_tax,relation,cpp,cpp_months,cpp_reason,ei,ei_reason,overtime_rule,holiday_rule,dental_code}',
   'Record an employee, or a change from effective_from on (employee_code; a field left out keeps its value). pay_basis HOURLY or SALARY with rate as text (an hour, or a period); frequency WEEKLY, BIWEEKLY, SEMI_MONTHLY or MONTHLY; vacation_method EACH_PERIOD or ACCRUED; TD1 amounts as text or BASIC; relation NONE, RELATED or CONTROLS_40; cpp NORMAL or EXEMPT; ei INSURABLE, NOT_INSURABLE or OPEN (the CPA has not answered); overtime_rule, holiday_rule YES or NO. Over MCP the user confirms it in the web app. Never a social insurance number: the user types it in the web app only.'),
  ('employee_sin_set', 'tfai_tool_employee_sin_set', 'DENY_EMPLOYEE_SIN_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{employee_id,cipher,key,last3}',
   'Web app only: keep the encrypted social insurance number the user typed on the payroll page. An AI host is refused (E-USER-ACTION-REQUIRED).'),
  ('payroll_settings_set', 'tfai_tool_payroll_settings_set', 'DENY_PAYROLL_SETTINGS_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{remitter,effective_from}',
   'Set the CRA remitter type of the company from a month on: QUARTERLY, REGULAR or ACCELERATED_1. Over MCP the user confirms it in the web app.'),
  ('payroll_rates_confirm', 'tfai_tool_payroll_rates_confirm', 'DENY_PAYROLL_RATES_CONFIRM', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{pack}',
   'Confirm a pack of CRA payroll rates (payroll_status lists them with their source) before its first use. Over MCP the user confirms it in the web app.'),
  ('payroll_period_open', 'tfai_tool_payroll_period_open', 'DENY_PAYROLL_PERIOD_OPEN', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{frequency,start_date,end_date,pay_date}',
   'Open a payroll period: one timesheet workbook for each employee of that frequency is written to the company folder in Google Drive. The same period again adds the employees recorded since.'),
  ('timesheet_record', 'tfai_tool_timesheet_record', 'DENY_TIMESHEET_RECORD', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{timesheet_id,source_id,rows,reason}',
   'Record the hours of a scanned or photographed timesheet, or correct one. rows: a list with one object for each day of the period: date, regular, overtime, holiday, vacation, unpaid (hours as text). Copy what is written; ask when it cannot be read. Over MCP the user confirms the hours in the web app. A completed workbook is read by the system itself.'),
  ('payroll_amount_set', 'tfai_tool_payroll_amount_set', 'DENY_PAYROLL_AMOUNT_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_id,employee_id,employee_code,kind,amount,reason}',
   'An amount besides the hours of a period: kind BONUS, VACATION_PAYOUT, HOLIDAY_PAY or TAXABLE_BENEFIT, amount as text or NONE to take it back, reason. Over MCP the user confirms it in the web app.'),
  ('payroll_opening_set', 'tfai_tool_payroll_opening_set', 'DENY_PAYROLL_OPENING_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{employee_id,employee_code,until,gross,benefit,vacation,cpp,cpp2,ei,tax,net,pensionable,insurable,bonus,bonus_f5,employer_cpp,employer_cpp2,employer_ei,vacation_balance}',
   'The figures of a calendar year up to a date (until) from before this system did the payroll, amounts as text. Over MCP the user confirms them in the web app.'),
  ('payroll_calculate', 'tfai_tool_payroll_calculate', 'DENY_PAYROLL_CALCULATE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_id}',
   'Calculate a payroll period from the accepted timesheets with the CRA formulas: gross, vacation, CPP, CPP2, EI, income tax, net and the employer part, as drafts, with a payslip for each employee and a summary in Google Drive. Again after a change. Nothing leaves the company.'),
  ('payslip_return', 'tfai_tool_payslip_return', 'DENY_PAYSLIP_RETURN', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{pay_line_id,source_id,figures}',
   'Compare a final payslip that came back into the payroll folder as another document with the calculated one. figures: gross, vacation, cpp, cpp2, ei, tax, net exactly as printed, as text. A match makes the line final, a difference is listed. Over MCP the user confirms the figures in the web app. The unchanged PDF of the system needs no reading.'),
  ('payroll_reopen', 'tfai_tool_payroll_reopen', 'DENY_PAYROLL_REOPEN', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_id,reason}',
   'Open the latest final payroll period of a year again; the final version stays on record. Over MCP the user confirms it in the web app.'),
  ('payroll_remittance_match', 'tfai_tool_payroll_remittance_match', 'DENY_PAYROLL_REMITTANCE_MATCH', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_from,line_id,withdraw}',
   'Match a bank line (line_id) to the CRA payroll remittance of the remitting period that starts on period_from; withdraw true takes the match back. payroll_status lists the periods and lines that fit.'),
  ('payroll_entry_propose', 'tfai_tool_payroll_entry_propose', 'DENY_PAYROLL_ENTRY_PROPOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_id,wages_account,employer_cost_account,vacation_account,cra_account,net_pay_account}',
   'Draft the ledger entry of a final payroll period as a proposal, with accounts of the newest trial balance; it then goes through validation and the approval of the user like every proposal. Nothing is entered in the ledger.'),
  ('payroll_status', 'tfai_tool_payroll_status', 'DENY_PAYROLL_STATUS', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{year,period_id}',
   'The payroll of the selected company: employees (last three digits only), settings, rate packs, periods with timesheets and findings, payslips, remittances with due dates, and what is open. period_id shows one period with every step of the calculation.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
  SELECT x, 'tfai_decision_subject_payroll', 'WP-14' FROM unnest('{employee_set,payroll_settings_set,payroll_rates_confirm,timesheet_record,payroll_amount_set,payroll_opening_set,payslip_return,payroll_reopen}'::text[]) x;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 50;
UPDATE public.tfai_instance SET schema_head = 50;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
