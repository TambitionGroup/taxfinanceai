-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the 15 reports as a person asks for them (R-270, R-271): the days, the comparison, the tag, one report with its checks, the movements behind a figure, Wave's own report for a year that is kept there, and the order of PDF and CSV.
-- The page, the PDF and the CSV come from one table; a figure is calculated once.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- the 15 reports
-- what: DAYS a period, DAY the balances of a day, PAY by payday. tags: it can be asked for one tag. short: it has a short form without the single accounts
CREATE FUNCTION public.tfai_rpt_kinds() RETURNS TABLE (n int, report text, title text, grp text, what text, tags boolean, short boolean, says text, rule text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES
    (1, 'PROFIT_LOSS', 'Profit and loss', 'STATEMENTS', 'DAYS', true, true, 'Income, costs and profit of a period.', 'Income accounts, credit less debit, less the cost accounts, debit less credit. Cost of sales are the codes 8300 to 8519, income tax the codes from 9970.'),
    (2, 'BALANCE_SHEET', 'Balance sheet', 'STATEMENTS', 'DAY', false, true, 'What the company owns and owes on a day.', 'The balance of every account on the day. Income less costs since the beginning of the fiscal year is the profit of the year.'),
    (3, 'CASH_FLOW', 'Cash flow', 'STATEMENTS', 'DAYS', false, true, 'Where the money came from and where it went.', 'Every movement of a bank or cash account under the account on the other side of its entry. Equipment and investments are investing; loans, shares, dividends and the accounts of owners are financing; all others are operating. Transfers between own accounts are left out.'),
    (4, 'SALES_TAX', 'Sales tax', 'TAXES', 'DAYS', false, false, 'Tax on sales and purchases, and what is owed to the CRA.', 'The tax lines of the entries, each with the amount it was counted on.'),
    (5, 'PAYROLL', 'Wages and taxes', 'TAXES', 'PAY', false, false, 'Gross pay, deductions and contributions of the employer, with the T4 boxes.', 'The sum of the approved pay slips whose payday lies in the period. Nothing is calculated a second time.'),
    (6, 'PAYROLL_BENEFITS', 'Benefits and deductions', 'TAXES', 'PAY', false, false, 'Each benefit and deduction of each employee, by payday.', 'The sum of the approved pay slips whose payday lies in the period. Nothing is calculated a second time.'),
    (7, 'TAX_LINES', 'Tax lines', 'TAXES', 'DAYS', false, true, 'The accounts under the codes of Schedules 100 and 125.', 'The balances of the last day under the codes of Schedule 100, income and costs of the period under the codes of Schedule 125 (CRA, RC4088).'),
    (8, 'INCOME_BY_CUSTOMER', 'Income by customer', 'PARTIES', 'DAYS', true, false, 'Income of each customer, paid and not paid.', 'The lines of the income accounts by the customer of their entry. Credit notes lower the income of their customer.'),
    (9, 'AR_AGING', 'Aged receivables', 'PARTIES', 'DAY', false, true, 'What customers owe, by the days since it was due.', 'What is open of every invoice on the day, by the days since the day it was due.'),
    (10, 'CUSTOMER_CREDITS', 'Customer credits', 'PARTIES', 'DAYS', false, false, 'Credit of each customer and where it came from.', 'The lines of the account for deposits and credits of customers, by the customer of their entry.'),
    (11, 'PURCHASES_BY_VENDOR', 'Purchases by supplier', 'PARTIES', 'DAYS', true, false, 'Costs of each supplier, paid and not paid.', 'The bills and the other purchases by their supplier, without the tax that the company claims back.'),
    (12, 'AP_AGING', 'Aged payables', 'PARTIES', 'DAY', false, true, 'What the company owes suppliers, by the days since it was due.', 'What is open of every bill on the day, by the days since the day it was due.'),
    (13, 'ACCOUNT_BALANCES', 'Account balances', 'DETAIL', 'DAYS', false, false, 'Opening balance, debit, credit and closing balance of each account.', 'The balance before the first day, the entries of the period and the balance of the last day.'),
    (14, 'TRIAL_BALANCE', 'Trial balance', 'DETAIL', 'DAY', false, false, 'Debit and credit of each account on a day.', 'The balance of every account on the day, on the side on which it stands.'),
    (15, 'GL_DETAIL', 'Account transactions', 'DETAIL', 'DAYS', true, false, 'Every entry of one or more accounts, with the balance after it.', 'The entries of the chosen accounts in the order of their days.')
$fn$;

-- the same question for the earlier period
CREATE FUNCTION public.tfai_rpt_then(o jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (o - '{then_from,then_to,then_says,then_wave}'::text[]) || jsonb_build_object('from', o -> 'then_from', 'to', o -> 'then_to', 'chart', o -> 'to') || CASE WHEN o ? 'then_wave' THEN '{"wave": true}'::jsonb ELSE '{}'::jsonb END
$fn$;

-- the movements of one report: which figures each one counts in, and its amount, debit less credit
CREATE FUNCTION public.tfai_rpt_atoms(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF o ->> 'to' IS NULL THEN RETURN; END IF;
  CASE o ->> 'report'
    WHEN 'PROFIT_LOSS' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_profit(p_company, o) x;
    WHEN 'BALANCE_SHEET' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_sheet(p_company, o) x;
    WHEN 'CASH_FLOW' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_cash(p_company, o) x;
    WHEN 'SALES_TAX' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_tax(p_company, o) x;
    WHEN 'TAX_LINES' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_gifi(p_company, o) x;
    WHEN 'INCOME_BY_CUSTOMER' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_income(p_company, o) x;
    WHEN 'PURCHASES_BY_VENDOR' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_bought(p_company, o) x;
    WHEN 'CUSTOMER_CREDITS' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_credit(p_company, o) x;
    WHEN 'TRIAL_BALANCE' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_trial(p_company, o) x;
    WHEN 'PAYROLL' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_pay(p_company, o) x;
    WHEN 'PAYROLL_BENEFITS' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_held(p_company, o) x;
    WHEN 'AR_AGING', 'AP_AGING' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_aged(p_company, o) x;
    WHEN 'ACCOUNT_BALANCES', 'GL_DETAIL' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_moves(p_company, o) x;
    ELSE RETURN;
  END CASE;
END
$fn$;
-- the figures of a report: {key: {column: [now, then]}}
CREATE FUNCTION public.tfai_rpt_sums(p_company uuid, o jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  -- the movements of one place are added up first: thousands of them stand in a few lines of a report
  WITH q AS (SELECT 0 AS w, x.keys, x.cols, sum(x.amount) AS amount FROM public.tfai_rpt_atoms(p_company, o) x GROUP BY x.keys, x.cols
             UNION ALL SELECT 1, x.keys, x.cols, sum(x.amount) FROM public.tfai_rpt_atoms(p_company, CASE WHEN o ? 'then_from' THEN public.tfai_rpt_then(o) ELSE '{}'::jsonb END) x GROUP BY x.keys, x.cols),
  s AS (SELECT k.key, c.col, coalesce(sum(q.amount) FILTER (WHERE q.w = 0), 0)::bigint AS a, coalesce(sum(q.amount) FILTER (WHERE q.w = 1), 0)::bigint AS b
          FROM q CROSS JOIN LATERAL unnest(q.keys) k (key) CROSS JOIN LATERAL unnest(q.cols) c (col) WHERE k.key IS NOT NULL AND c.col IS NOT NULL GROUP BY k.key, c.col)
  SELECT coalesce(jsonb_object_agg(z.key, z.v), '{}'::jsonb) FROM (SELECT s.key, jsonb_object_agg(s.col, jsonb_build_array(s.a, s.b)) AS v FROM s GROUP BY s.key) z
$fn$;

-- ---- what is asked for
-- who keeps the books of these days: OWN, WAVE, BOTH, or NONE when a day lies in no fiscal year
CREATE FUNCTION public.tfai_rpt_books(p_company uuid, p_from date, p_to date) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN count(*) = 0 OR min(f.start_date) > p_from OR max(f.end_date) < p_to THEN 'NONE' WHEN count(DISTINCT coalesce(b.source, 'WAVE')) > 1 THEN 'BOTH' ELSE min(coalesce(b.source, 'WAVE')) END
    FROM public.tfai_fiscal_period f LEFT JOIN public.tfai_book b ON b.company_id = f.company_id AND b.period_id = f.id
   WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date <= p_to AND f.end_date >= p_from
$fn$;
-- the fiscal year to which a report belongs: the one of its last day, else the latest that began before it
CREATE FUNCTION public.tfai_rpt_year(p_company uuid, p_day date) RETURNS public.tfai_fiscal_period LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT f FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date <= p_day ORDER BY f.start_date DESC LIMIT 1
$fn$;

-- The question of a person becomes days, basis, tag, accounts and an earlier period, and every fault is named at its field (F-512). span: YEAR, Q1 to Q4, M01 to M12 of the fiscal year, DAYS with from and to; for the payroll also CALENDAR and PAY:<payday>
CREATE FUNCTION public.tfai_rpt_ask(p_company uuid, p jsonb, OUT o jsonb, OUT faults jsonb, OUT notes jsonb, OUT form jsonb, OUT books text) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  k record; per public.tfai_fiscal_period; prior public.tfai_fiscal_period; s jsonb; v_span text; v_from date; v_to date; v_days boolean; v_compare text; v_basis text; v_view text; v_tag text; v_n int; v_today date := public.tfai_today();
  t_from date; t_to date; v_ok boolean; v_wave boolean := false; v_turn date; v_first text;
BEGIN
  faults := '[]'; notes := '[]';
  s := (SELECT coalesce(jsonb_object_agg(z.key, z.value), '{}') FROM jsonb_each(p) z WHERE z.value NOT IN ('""'::jsonb, 'null'::jsonb, '[]'::jsonb));
  SELECT x.* INTO k FROM public.tfai_rpt_kinds() x WHERE x.report = s ->> 'report';
  IF k.report IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'report', 'allowed', (SELECT jsonb_agg(x.report ORDER BY x.n) FROM public.tfai_rpt_kinds() x))); END IF;
  v_basis := coalesce(s ->> 'basis', 'INVOICE'); v_view := coalesce(s ->> 'view', 'ALL'); v_compare := coalesce(s ->> 'compare', 'NONE');
  IF v_basis NOT IN ('INVOICE', 'PAYMENT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "basis", "allowed": ["INVOICE", "PAYMENT"]}'); END IF;
  IF v_view NOT IN ('ALL', 'SHORT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["ALL", "SHORT"]}'); END IF;
  IF v_compare NOT IN ('NONE', 'BEFORE', 'YEAR') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "compare", "allowed": ["NONE", "BEFORE", "YEAR"]}'); END IF;
  v_span := coalesce(s ->> 'span', CASE WHEN s ? 'from' OR s ? 'to' THEN 'DAYS' ELSE 'YEAR' END);
  IF v_span !~ '^(YEAR|Q[1-4]|M(0[1-9]|1[0-2])|DAYS)$' AND NOT (k.what = 'PAY' AND (v_span = 'CALENDAR' OR v_span ~ '^PAY:' AND public.tfai_iso_date(substr(v_span, 5)) IS NOT NULL)) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "span"}'); END IF;
  IF s ? 'fiscal_year' OR s ? 'period_end' THEN per := public.tfai_output_period(p_company, s);
  ELSE SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' ORDER BY v_today BETWEEN f.start_date AND f.end_date DESC, f.start_date <= v_today DESC, abs(f.start_date - v_today) LIMIT 1; END IF;

  -- the days
  v_days := v_span = 'DAYS';
  IF v_days THEN
    v_to := public.tfai_iso_date(s ->> 'to'); v_from := public.tfai_iso_date(s ->> 'from');
    IF v_to IS NULL THEN faults := faults || public.tfai_trade_fault('to', 'F-512', CASE WHEN s ? 'to' THEN 'Enter a day in the form 2026-07-15.' ELSE 'Enter the day.' END); END IF;
    IF k.what = 'DAY' THEN v_from := coalesce((public.tfai_fiscal_period_at(p_company, v_to)).start_date, v_to);
    ELSIF v_from IS NULL THEN faults := faults || public.tfai_trade_fault('from', 'F-512', CASE WHEN s ? 'from' THEN 'Enter a day in the form 2026-07-15.' ELSE 'Enter the day.' END); END IF;
    IF v_from > v_to THEN faults := faults || public.tfai_trade_fault('to', 'F-512', 'The last day is before the first.');
    ELSIF v_to > (v_from + interval '5 years')::date - 1 THEN faults := faults || public.tfai_trade_fault('to', 'F-512', 'Choose at most five years.'); END IF;
  ELSIF v_span ~ '^PAY:' THEN v_from := substr(v_span, 5); v_to := v_from;
  ELSIF per.id IS NULL THEN faults := faults || public.tfai_trade_fault('span', 'F-512', 'There is no fiscal year for these days.');
  ELSIF v_span = 'CALENDAR' THEN v_from := make_date(public.tfai_fiscal_year_no(per), 1, 1); v_to := make_date(public.tfai_fiscal_year_no(per), 12, 31);
  ELSE
    v_n := CASE left(v_span, 1) WHEN 'Q' THEN 3 WHEN 'M' THEN 1 ELSE 0 END;
    v_from := CASE WHEN v_n = 0 THEN per.start_date ELSE (per.start_date + make_interval(months => v_n * (substr(v_span, 2)::int - 1)))::date END;
    v_to := CASE WHEN v_span IN ('YEAR', 'Q4', 'M12') THEN per.end_date ELSE least((per.start_date + make_interval(months => v_n * substr(v_span, 2)::int))::date - 1, per.end_date) END;  -- the day before the next part: no day is left out after the 28th
    IF v_from > per.end_date THEN faults := faults || public.tfai_trade_fault('span', 'F-512', 'The fiscal year has no such part.'); v_from := NULL; v_to := NULL;
    ELSIF k.what = 'DAY' AND v_today BETWEEN v_from AND v_to THEN v_to := v_today; END IF;  -- the balances of today, not of a day that is still to come
  END IF;

  -- whose books
  IF k.what = 'PAY' THEN books := 'PAY';
  ELSIF faults = '[]'::jsonb THEN
    books := CASE WHEN k.what = 'DAY' THEN public.tfai_rpt_books(p_company, v_to, v_to) ELSE public.tfai_rpt_books(p_company, v_from, v_to) END;
    IF books = 'NONE' THEN faults := faults || public.tfai_trade_fault(CASE WHEN v_days THEN 'to' ELSE 'span' END, 'F-512', CASE WHEN k.what = 'DAY' THEN 'There is no fiscal year for this day.' ELSE 'There is no fiscal year for these days.' END);
    ELSIF k.report IN ('ACCOUNT_BALANCES', 'GL_DETAIL') AND (public.tfai_fiscal_period_at(p_company, v_from)).id IS DISTINCT FROM (public.tfai_fiscal_period_at(p_company, v_to)).id THEN faults := faults || public.tfai_trade_fault('to', 'F-512', 'Choose days of one fiscal year.');
    ELSIF books = 'BOTH' THEN
      v_first := public.tfai_rpt_books(p_company, v_from, v_from);
      v_turn := (SELECT min(f.start_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date BETWEEN v_from AND v_to AND public.tfai_rpt_books(p_company, f.start_date, f.start_date) <> v_first);
      faults := faults || public.tfai_trade_fault('from', 'F-512', 'A part of these days is kept in Wave. Choose days from ' || v_turn || ' on, or days up to ' || (v_turn - 1) || '.');
    END IF;
  END IF;

  -- tag and accounts
  v_tag := nullif(public.tfai_clean_line(coalesce(s ->> 'tag', '')), '');
  IF v_tag IS NOT NULL AND NOT k.tags THEN faults := faults || public.tfai_trade_fault('tag', 'F-512', 'This report has no tags.');
  ELSIF length(v_tag) > 60 THEN faults := faults || public.tfai_trade_fault('tag', 'F-512', 'At most 60 characters; ' || length(v_tag) || ' were typed.'); END IF;
  IF s ? 'accounts' THEN
    IF k.report <> 'GL_DETAIL' OR jsonb_typeof(s -> 'accounts') <> 'array' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "accounts"}'); END IF;
    IF jsonb_array_length(s -> 'accounts') > 200 OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(s -> 'accounts') z WHERE NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = public.tfai_uuid(z.value))) THEN
      faults := faults || public.tfai_trade_fault('accounts', 'F-512', 'Choose an account of the list.');
    END IF;
  END IF;
  IF v_compare <> 'NONE' AND k.report = 'GL_DETAIL' THEN faults := faults || public.tfai_trade_fault('compare', 'F-512', 'This report has no comparison.'); END IF;
  o := jsonb_strip_nulls(jsonb_build_object('report', k.report, 'from', v_from, 'to', v_to, 'basis', v_basis, 'view', CASE WHEN k.short THEN v_view ELSE 'ALL' END, 'tag', v_tag, 'accounts', s -> 'accounts'));

  -- the earlier period
  IF v_compare <> 'NONE' AND faults = '[]'::jsonb AND books IN ('OWN', 'PAY') THEN
    IF k.what = 'DAY' THEN t_to := CASE v_compare WHEN 'BEFORE' THEN v_from - 1 ELSE (v_to + 1 - interval '1 year')::date - 1 END; t_from := coalesce((public.tfai_fiscal_period_at(p_company, t_to)).start_date, t_to);
    ELSIF v_compare = 'YEAR' OR v_span = 'CALENDAR' THEN t_from := (v_from - interval '1 year')::date; t_to := (v_to + 1 - interval '1 year')::date - 1;
    ELSIF v_span ~ '^PAY:' THEN t_to := (SELECT max(t.pay_date) FROM public.tfai_pay_period t JOIN public.tfai_pay_line l ON l.company_id = t.company_id AND l.period_id = t.id AND l.state = 'FINAL' WHERE t.company_id = p_company AND t.pay_date < v_from); t_from := t_to;
    ELSIF v_span = 'YEAR' THEN
      prior := public.tfai_fiscal_period_prior(p_company, per);
      t_from := coalesce(prior.start_date, (v_from - interval '1 year')::date); t_to := v_from - 1;
    ELSE
      t_to := v_from - 1;
      v_n := CASE WHEN v_span ~ '^Q' THEN 3 WHEN v_span ~ '^M' THEN 1 WHEN extract(day FROM v_from) = 1 AND extract(day FROM v_to + 1) = 1 THEN ((extract(year FROM v_to + 1) - extract(year FROM v_from)) * 12 + extract(month FROM v_to + 1) - extract(month FROM v_from))::int ELSE 0 END;
      t_from := CASE WHEN v_n > 0 THEN (v_from - make_interval(months => v_n))::date ELSE v_from - (v_to - v_from + 1) END;
    END IF;
    IF books = 'PAY' THEN v_ok := EXISTS (SELECT 1 FROM public.tfai_rpt_slips(p_company, t_from, t_to));
    ELSIF k.what = 'DAY' THEN v_ok := public.tfai_rpt_books(p_company, t_to, t_to) = 'OWN' OR coalesce((SELECT b.base = t_to + 1 FROM public.tfai_rpt_base(p_company, t_to + 1) b), false);
    ELSE
      v_ok := public.tfai_rpt_books(p_company, t_from, t_to) = 'OWN' AND (k.report <> 'ACCOUNT_BALANCES' OR (public.tfai_fiscal_period_at(p_company, t_from)).id = (public.tfai_fiscal_period_at(p_company, t_to)).id);
      -- the year before the change to own books: the account transactions of the outside ledger, when every account of them is known here
      IF NOT v_ok AND k.report = 'PROFIT_LOSS' AND v_tag IS NULL AND v_basis = 'INVOICE' AND public.tfai_rpt_books(p_company, t_from, t_to) = 'WAVE' THEN
        v_wave := coalesce((SELECT bool_and(r.account_id IS NOT NULL) FROM public.tfai_book_row(p_company, t_from, t_to) r), false); v_ok := v_wave;
      END IF;
    END IF;
    IF coalesce(v_ok, false) THEN
      o := o || jsonb_build_object('then_from', t_from, 'then_to', t_to, 'then_says', CASE WHEN k.what = 'DAY' OR t_from = t_to THEN t_to::text ELSE t_from || ' to ' || t_to END) || CASE WHEN v_wave THEN '{"then_wave": true}'::jsonb ELSE '{}'::jsonb END;
      IF v_wave THEN notes := notes || '["The earlier period comes from the account transactions of Wave."]'; END IF;
    ELSE notes := notes || '["There are no figures for the earlier period. The comparison is left out."]'; END IF;
  END IF;

  form := jsonb_strip_nulls(jsonb_build_object('report', k.report, 'span', v_span, 'from', CASE WHEN v_days THEN to_jsonb(s ->> 'from') ELSE to_jsonb(v_from) END, 'to', CASE WHEN v_days THEN to_jsonb(s ->> 'to') ELSE to_jsonb(v_to) END, 'basis', v_basis, 'compare', v_compare, 'view', v_view,
      'tag', s ->> 'tag', 'accounts', s -> 'accounts', 'fiscal_year', CASE WHEN per.id IS NOT NULL THEN public.tfai_fiscal_year_no(per) END, 'year_from', per.start_date, 'year_to', per.end_date))
    || CASE WHEN k.tags THEN jsonb_build_object('tags', (SELECT coalesce(jsonb_agg(z.tag ORDER BY lower(z.tag), z.tag), '[]') FROM (SELECT DISTINCT l.tag FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.tag IS NOT NULL ORDER BY l.tag LIMIT 500) z)) ELSE '{}' END
    || CASE WHEN k.report = 'GL_DETAIL' THEN jsonb_build_object('choices', (SELECT coalesce(jsonb_agg(z.value - '{part,flow,side,purpose}'::text[] ORDER BY z.n), '[]') FROM jsonb_array_elements(public.tfai_rpt_chart(p_company, coalesce(v_to, v_today))) WITH ORDINALITY z (value, n))) ELSE '{}' END
    || CASE WHEN k.what = 'PAY' THEN jsonb_build_object('paydays', (SELECT coalesce(jsonb_agg(z.pay_date ORDER BY z.pay_date DESC), '[]') FROM (SELECT DISTINCT t.pay_date FROM public.tfai_pay_period t JOIN public.tfai_pay_line l ON l.company_id = t.company_id AND l.period_id = t.id AND l.state = 'FINAL'
         WHERE t.company_id = p_company AND per.id IS NOT NULL AND t.pay_date BETWEEN make_date(extract(year FROM per.start_date)::int, 1, 1) AND make_date(extract(year FROM per.end_date)::int, 12, 31)) z)) ELSE '{}' END;
END
$fn$;

-- ---- one report
CREATE FUNCTION public.tfai_rpt_build(p_company uuid, o jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE k record; a jsonb; m jsonb; b jsonb; c jsonb; n jsonb; v_from date := o ->> 'from'; v_to date := o ->> 'to'; v_base date; t text;
BEGIN
  SELECT x.* INTO k FROM public.tfai_rpt_kinds() x WHERE x.report = o ->> 'report';
  IF k.what <> 'PAY' THEN a := public.tfai_rpt_chart(p_company, coalesce(o ->> 'chart', o ->> 'to')::date); END IF;
  IF k.report <> 'GL_DETAIL' THEN m := public.tfai_rpt_sums(p_company, o); END IF;
  b := CASE k.report WHEN 'PROFIT_LOSS' THEN public.tfai_rpt_make_profit(p_company, o, a, m) WHEN 'BALANCE_SHEET' THEN public.tfai_rpt_make_sheet(p_company, o, a, m) WHEN 'CASH_FLOW' THEN public.tfai_rpt_make_cash(p_company, o, a, m)
         WHEN 'SALES_TAX' THEN public.tfai_rpt_make_tax(p_company, o, m) WHEN 'TAX_LINES' THEN public.tfai_rpt_make_gifi(p_company, o, a, m) WHEN 'PAYROLL' THEN public.tfai_rpt_make_pay(p_company, o, m) WHEN 'PAYROLL_BENEFITS' THEN public.tfai_rpt_make_held(p_company, o, m)
         WHEN 'GL_DETAIL' THEN public.tfai_rpt_make_entries(p_company, o, a) WHEN 'ACCOUNT_BALANCES' THEN public.tfai_rpt_make_accounts(p_company, o, a, m) WHEN 'TRIAL_BALANCE' THEN public.tfai_rpt_make_accounts(p_company, o, a, m) ELSE public.tfai_rpt_make_people(p_company, o, m) END;
  c := coalesce(b -> 'checks', '[]'); n := coalesce(b -> 'notes', '[]');
  -- what no total can show by itself: a balance nobody told the books, an entry of the CPA that belongs to no account
  IF k.what <> 'PAY' AND NOT o ? 'tag' THEN
    v_base := (SELECT x.base FROM public.tfai_rpt_base(p_company, v_to) x);
    IF k.report NOT IN ('PROFIT_LOSS', 'INCOME_BY_CUSTOMER', 'PURCHASES_BY_VENDOR') THEN
      t := public.tfai_rpt_unknown(p_company, v_to);
      IF t IS NOT NULL THEN c := c || jsonb_build_array(jsonb_build_object('says', 'The opening balance of these accounts is not known.', 'ok', false, 'names', t)); END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_cpa_adjustment x WHERE x.company_id = p_company AND x.entry_date BETWEEN least(v_base, v_from) AND v_to) THEN
      t := (SELECT left(string_agg(DISTINCT r.account, ', '), 400) FROM public.tfai_book_row(p_company, CASE WHEN k.what = 'DAY' THEN least(v_base, v_from) ELSE v_from END, v_to) r WHERE r.origin = 'CPA' AND r.entry_no IS NULL AND r.account_id IS NULL);
      IF t IS NOT NULL THEN c := c || jsonb_build_array(jsonb_build_object('says', 'These entries of the CPA name no account of the books.', 'ok', false, 'names', t)); END IF;
    END IF;
  END IF;
  c := (SELECT coalesce(jsonb_agg(z.value ORDER BY (z.value ->> 'ok')::boolean, z.n), '[]') FROM jsonb_array_elements(c) WITH ORDINALITY z (value, n));
  IF k.report = 'CUSTOMER_CREDITS' AND o ->> 'basis' = 'PAYMENT' THEN n := n || '["The credits of the customers are the same by invoice and by payment."]'; END IF;
  t := coalesce(b ->> 'empty', CASE WHEN k.report = 'GL_DETAIL' AND (b ->> 'count')::int = 0 THEN 'There are no entries in these days.' END);
  RETURN jsonb_strip_nulls(jsonb_build_object('report', k.report, 'title', k.title, 'group', k.grp, 'what', k.what, 'from', CASE WHEN k.what <> 'DAY' THEN v_from END, 'to', v_to, 'basis', CASE WHEN k.what <> 'PAY' THEN o ->> 'basis' END, 'view', CASE WHEN k.short THEN o ->> 'view' END,
      'then_from', CASE WHEN k.what <> 'DAY' THEN o ->> 'then_from' END, 'then_to', o -> 'then_to', 'then_says', o -> 'then_says', 'tag', o -> 'tag', 'made', public.tfai_today(), 'company', (SELECT x.legal_name FROM public.tfai_company x WHERE x.id = p_company), 'empty', t, 'entries', b -> 'entries', 'count', b -> 'count', 'mark', b -> 'mark',
      'accounts', CASE WHEN o ? 'accounts' THEN (SELECT jsonb_agg(z.value -> 'name' ORDER BY z.n) FROM jsonb_array_elements(a) WITH ORDINALITY z (value, n) WHERE o -> 'accounts' ? (z.value ->> 'id')) END))
    || jsonb_build_object('head', coalesce(b -> 'head', '[]'), 'notes', n, 'checks', c, 'sheets', CASE WHEN t IS NULL THEN b -> 'sheets' ELSE (SELECT jsonb_agg(z.value || '{"rows": []}' ORDER BY z.n) FROM jsonb_array_elements(b -> 'sheets') WITH ORDINALITY z (value, n)) END);
END
$fn$;

-- The movements behind one figure: a line and a column of the report as it stands, for the period, for the earlier one, or for the change between them. They add up to the figure
CREATE FUNCTION public.tfai_rpt_drill(p_company uuid, p_ask jsonb, p_line text, p_col text, p_when text, p_offset int) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE o jsonb := CASE WHEN p_ask ->> 'report' = 'GL_DETAIL' THEN (p_ask - 'accounts') || '{"report": "ACCOUNT_BALANCES"}' ELSE p_ask END; x record; r jsonb; v_sign int;
BEGIN
  IF p_when NOT IN ('NOW', 'THEN', 'CHANGE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "when", "allowed": ["NOW", "THEN", "CHANGE"]}'); END IF;
  SELECT z.value AS line, c.value AS col, z.value -> 'c' -> (c.n - 1)::int AS figure, s.value ->> 'name' AS sheet INTO x
    FROM jsonb_array_elements(public.tfai_rpt_build(p_company, o) -> 'sheets') WITH ORDINALITY s (value, n) CROSS JOIN LATERAL jsonb_array_elements(s.value -> 'columns') WITH ORDINALITY c (value, n) CROSS JOIN LATERAL jsonb_array_elements(s.value -> 'rows') WITH ORDINALITY z (value, n)
   WHERE z.value ->> 'k' = p_line AND c.value ->> 'col' = p_col AND NOT c.value ? 'pct' AND CASE p_when WHEN 'THEN' THEN c.value ? 'then' WHEN 'CHANGE' THEN c.value ? 'diff' ELSE NOT c.value ?| '{then,diff}' END AND jsonb_typeof(z.value -> 'c' -> (c.n - 1)::int) = 'number'
   ORDER BY s.n, z.n LIMIT 1;
  IF x.line IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "line"}'); END IF;
  v_sign := public.tfai_rpt_sign(x.line -> 's', p_col);
  WITH q AS (SELECT y.day, y.says, y.party, y.entry_no, y.ref, false AS was, y.amount FROM public.tfai_rpt_atoms(p_company, CASE WHEN p_when <> 'THEN' THEN o ELSE '{}'::jsonb END) y WHERE p_line = ANY (y.keys) AND p_col = ANY (y.cols)
             UNION ALL SELECT y.day, y.says, y.party, y.entry_no, y.ref, true, CASE p_when WHEN 'CHANGE' THEN -y.amount ELSE y.amount END FROM public.tfai_rpt_atoms(p_company, CASE WHEN p_when <> 'NOW' THEN public.tfai_rpt_then(o) ELSE '{}'::jsonb END) y WHERE p_line = ANY (y.keys) AND p_col = ANY (y.cols)),
  -- the lines of one entry stand together
  e AS MATERIALIZED (SELECT q.day, q.says, max(q.party) AS party, q.entry_no, q.ref, q.was, sum(q.amount)::bigint * v_sign AS amount, row_number() OVER (ORDER BY q.was, q.day, q.entry_no NULLS FIRST, q.says, q.ref::text) AS no FROM q GROUP BY q.day, q.says, q.entry_no, q.ref, q.was HAVING sum(q.amount) <> 0)
  SELECT jsonb_build_object('count', (SELECT count(*) FROM e), 'sum', coalesce((SELECT sum(e.amount) FROM e), 0)::bigint,
      'rows', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('day', e.day, 'says', e.says, 'party', e.party, 'entry_no', e.entry_no, 'ref', e.ref, 'was', nullif(e.was, false), 'amount', e.amount)) ORDER BY e.no) FROM e WHERE e.no > p_offset AND e.no <= p_offset + 500), '[]'),
      'next', CASE WHEN (SELECT count(*) FROM e) > p_offset + 500 THEN p_offset + 500 END) INTO r;
  RETURN jsonb_strip_nulls(r || jsonb_build_object('line', p_line, 'col', p_col, 'when', p_when, 'sheet', x.sheet, 'title', x.col -> 'title', 'type', x.col -> 'type', 'figure', x.figure, 'd', x.line -> 'd', 'names', x.line -> 'n',
      'texts', (SELECT jsonb_agg(z.value) FROM jsonb_array_elements(x.line -> 'c') z WHERE jsonb_typeof(z.value) = 'string'), 'originals', nullif(public.tfai_originals(p_company, r), '{}'::jsonb)));
END
$fn$;

-- ---- a year that is kept in Wave: its own report, as it was read
-- the report of this kind for the days: the exact days first, then the newest of the fiscal year; by invoice and by payment are Wave's accrual and cash basis
CREATE FUNCTION public.tfai_rpt_kept(p_company uuid, p_report text, p_from date, p_to date, p_basis text, p_id uuid) RETURNS public.tfai_wave_report LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT w FROM public.tfai_wave_report w CROSS JOIN public.tfai_fiscal_period_at(p_company, p_to) f
   WHERE w.company_id = p_company AND w.kind = p_report AND w.state IN ('KEPT', 'USED') AND CASE WHEN p_id IS NOT NULL THEN w.id = p_id ELSE w.period_to BETWEEN coalesce(f.start_date, p_from, p_to) AND coalesce(f.end_date, p_to) END
   ORDER BY (w.period_to = p_to AND (p_from IS NULL OR w.period_from IS NOT DISTINCT FROM p_from)) DESC NULLS LAST, (coalesce(w.basis, 'ACCRUAL') = CASE p_basis WHEN 'PAYMENT' THEN 'CASH' ELSE 'ACCRUAL' END) DESC, w.period_to DESC, w.seq DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_rpt_wave(p_company uuid, o jsonb, p_id uuid, p_offset int) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE k record; w public.tfai_wave_report; l public.tfai_ledger_report; per public.tfai_fiscal_period := public.tfai_fiscal_period_at(p_company, (o ->> 'to')::date); v_from date; v_cols jsonb; v_rows jsonb; v_all int; v_others jsonb; r jsonb;
BEGIN
  SELECT x.* INTO k FROM public.tfai_rpt_kinds() x WHERE x.report = o ->> 'report';
  v_from := CASE WHEN k.what <> 'DAY' THEN (o ->> 'from')::date END;
  w := public.tfai_rpt_kept(p_company, k.report, v_from, (o ->> 'to')::date, o ->> 'basis', p_id);
  IF p_id IS NOT NULL AND w.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "wave"}'); END IF;
  IF w.id IS NULL OR w.state = 'USED' THEN
    SELECT x.* INTO l FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = k.report AND CASE WHEN w.id IS NOT NULL THEN x.id = w.report_id ELSE coalesce(x.coverage_to, x.as_of) BETWEEN per.start_date AND per.end_date END
     ORDER BY coalesce(x.coverage_to, x.as_of) = (o ->> 'to')::date DESC, coalesce(x.coverage_to, x.as_of) DESC, x.seq DESC LIMIT 1;
  END IF;
  v_others := (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('report_id', z.id, 'from', z.period_from, 'to', z.period_to, 'basis', z.basis, 'read_at', z.read_at)) ORDER BY z.period_to DESC NULLS LAST, z.seq DESC), '[]')
                 FROM (SELECT x.* FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.kind = k.report AND x.state IN ('KEPT', 'USED') AND x.id IS DISTINCT FROM w.id ORDER BY x.period_to DESC NULLS LAST, x.seq DESC LIMIT 50) z);
  IF w.id IS NULL AND l.id IS NULL THEN RETURN jsonb_build_object('state', 'MISSING', 'others', v_others); END IF;
  IF w.state = 'KEPT' THEN
    SELECT coalesce(jsonb_agg(z.value -> 'cells' ORDER BY z.n) FILTER (WHERE z.n > p_offset AND z.n <= p_offset + 500), '[]'), count(*) INTO v_rows, v_all FROM jsonb_array_elements(coalesce(w.data #> '{rd,rows}', '[]')) WITH ORDINALITY z (value, n);
  ELSIF k.report = 'GL_DETAIL' THEN
    v_cols := '["Day", "Account", "Description", "Debit", "Credit", "Balance"]';
    SELECT coalesce(jsonb_agg(jsonb_build_array(z.entry_date, z.account_code, z.description, CASE WHEN z.debit_minor <> 0 THEN public.tfai_sale_money(z.debit_minor, 'CAD') END, CASE WHEN z.credit_minor <> 0 THEN public.tfai_sale_money(z.credit_minor, 'CAD') END, public.tfai_sale_money(z.balance_minor, 'CAD')) ORDER BY z.n) FILTER (WHERE z.n > p_offset AND z.n <= p_offset + 500), '[]'), count(*)
      INTO v_rows, v_all FROM (SELECT d.*, row_number() OVER (ORDER BY d.line_no) AS n FROM public.tfai_ledger_detail_line d WHERE d.company_id = p_company AND d.report_id = l.id) z;
  ELSIF k.report = 'TRIAL_BALANCE' THEN
    v_cols := '["Code", "Account", "Debit", "Credit"]';
    SELECT coalesce(jsonb_agg(jsonb_build_array(nullif(z.account_code, z.account_name), z.account_name, CASE WHEN z.debit_minor <> 0 THEN public.tfai_sale_money(z.debit_minor, 'CAD') END, CASE WHEN z.credit_minor <> 0 THEN public.tfai_sale_money(z.credit_minor, 'CAD') END) ORDER BY z.n) FILTER (WHERE z.n > p_offset AND z.n <= p_offset + 500), '[]'), count(*)
      INTO v_rows, v_all FROM (SELECT d.*, row_number() OVER (ORDER BY d.line_no) AS n FROM public.tfai_ledger_report_line d WHERE d.company_id = p_company AND d.report_id = l.id) z;
  ELSE
    v_cols := '["Name", "Number", "Day", "Due", "Total"]';
    SELECT coalesce(jsonb_agg(jsonb_build_array(z.party, z.document_number, z.document_date, z.due_date, public.tfai_sale_money(z.total_minor, 'CAD')) ORDER BY z.n) FILTER (WHERE z.n > p_offset AND z.n <= p_offset + 500), '[]'), count(*)
      INTO v_rows, v_all FROM (SELECT d.*, row_number() OVER (ORDER BY d.line_no) AS n FROM public.tfai_ledger_aging_line d WHERE d.company_id = p_company AND d.report_id = l.id) z;
  END IF;
  r := CASE WHEN w.id IS NOT NULL THEN public.tfai_wave_json(p_company, w) - '{compare,second,checks,changes,content_sha256}'::text[]
            ELSE (SELECT jsonb_strip_nulls(jsonb_build_object('source_id', l.source_id, 'name', s.original_filename, 'kind', l.kind, 'from', l.coverage_from, 'to', coalesce(l.coverage_to, l.as_of), 'currency', l.currency, 'read_at', l.imported_at)) FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = l.source_id) END;
  RETURN jsonb_strip_nulls(jsonb_build_object('state', 'READ', 'file', r, 'exact', CASE WHEN (r ->> 'to') = (o ->> 'to') AND (v_from IS NULL OR (r ->> 'from') = v_from::text) THEN true END,
      'other_basis', CASE WHEN coalesce(r ->> 'basis', 'ACCRUAL') <> CASE o ->> 'basis' WHEN 'PAYMENT' THEN 'CASH' ELSE 'ACCRUAL' END THEN true END, 'next', CASE WHEN v_all > p_offset + 500 THEN p_offset + 500 END, 'originals', public.tfai_originals(p_company, jsonb_build_object('file', r))))
    || jsonb_build_object('columns', v_cols, 'rows', v_rows, 'count', v_all, 'others', v_others);
END
$fn$;

-- ---- the files
-- the name of a file says the days and the way of counting; eight characters stand for a comparison, a tag, chosen accounts or the short form
CREATE FUNCTION public.tfai_rpt_variant(o jsonb) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT concat_ws(' ', CASE WHEN k.what = 'DAY' OR o ->> 'from' = o ->> 'to' THEN o ->> 'to' ELSE (o ->> 'from') || ' to ' || (o ->> 'to') END, CASE WHEN k.what <> 'PAY' THEN CASE o ->> 'basis' WHEN 'PAYMENT' THEN 'by payment' ELSE 'by invoice' END END,
      CASE WHEN o ?| '{then_from,tag,accounts}' OR o ->> 'view' = 'SHORT' THEN left(encode(sha256(convert_to(((o - '{report,from,to,basis}'::text[]))::text, 'UTF8')), 'hex'), 8) END)
    FROM public.tfai_rpt_kinds() k WHERE k.report = o ->> 'report'
$fn$;
-- the specification of the files. `seal` is the content without the day on which it was made: an order that changes nothing makes no new file. The rows of the account transactions stand in it with their `mark`
CREATE FUNCTION public.tfai_rpt_spec(o jsonb, b jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH h AS (SELECT jsonb_build_array(jsonb_build_array('Company', b ->> 'company'), CASE WHEN b ->> 'what' = 'DAY' THEN jsonb_build_array('Day', b ->> 'to') ELSE jsonb_build_array('Period', (b ->> 'from') || ' to ' || (b ->> 'to')) END)
      || CASE b ->> 'basis' WHEN 'PAYMENT' THEN '[["Basis", "By payment"]]'::jsonb WHEN 'INVOICE' THEN '[["Basis", "By invoice"]]' ELSE '[]' END || CASE WHEN b ? 'then_says' THEN jsonb_build_array(jsonb_build_array('Compared with', b ->> 'then_says')) ELSE '[]' END
      || CASE WHEN b ? 'tag' THEN jsonb_build_array(jsonb_build_array('Tag', b ->> 'tag')) ELSE '[]' END
      || CASE WHEN b ? 'accounts' THEN jsonb_build_array(jsonb_build_array('Accounts', concat_ws(', ', b #>> '{accounts,0}', b #>> '{accounts,1}', b #>> '{accounts,2}') || CASE WHEN jsonb_array_length(b -> 'accounts') > 3 THEN ' and ' || (jsonb_array_length(b -> 'accounts') - 3) || ' more' ELSE '' END)) ELSE '[]' END
      || coalesce(b -> 'head', '[]') AS head),
  s AS (SELECT jsonb_build_object('title', b ->> 'title', 'layout', 'REPORT', 'lines', '[]'::jsonb, 'notes', CASE WHEN b ? 'empty' THEN jsonb_build_array(b ->> 'empty') ELSE '[]' END || (b -> 'notes'), 'checks', b -> 'checks', 'head', h.head,
      'sheets', (SELECT jsonb_agg(jsonb_build_object('name', z.value ->> 'name', 'columns', (SELECT jsonb_agg(jsonb_build_object('title', c.value ->> 'title', 'type', c.value ->> 'type') ORDER BY c.n) FROM jsonb_array_elements(z.value -> 'columns') WITH ORDINALITY c (value, n)),
          -- a file writes every amount with two decimals, also of a currency without cents
          'rows', (SELECT coalesce(jsonb_agg(CASE WHEN z.value #>> '{columns,-1,col}' = 'foreign' AND jsonb_typeof(r.value #> '{c,-1}') = 'number'
              THEN jsonb_set(r.value -> 'c', '{-1}', to_jsonb((public.tfai_minor_decimal((r.value #>> '{c,-1}')::bigint, r.value #>> '{c,-2}')::numeric * 100)::bigint)) ELSE r.value -> 'c' END ORDER BY r.n), '[]') FROM jsonb_array_elements(z.value -> 'rows') WITH ORDINALITY r (value, n)), 'marks', (SELECT coalesce(jsonb_agg(coalesce(r.value ->> 'm', '') ORDER BY r.n), '[]') FROM jsonb_array_elements(z.value -> 'rows') WITH ORDINALITY r (value, n))) ORDER BY z.n)
          FROM jsonb_array_elements(b -> 'sheets') WITH ORDINALITY z (value, n)),
      'trace', jsonb_build_array(jsonb_build_object('figure', k.title, 'sources', CASE WHEN k.what = 'PAY' THEN 'The approved pay runs with a payday from ' || (b ->> 'from') || ' to ' || (b ->> 'to') WHEN k.what = 'DAY' THEN 'The entries of the books up to ' || (b ->> 'to') ELSE 'The entries of the books from ' || (b ->> 'from') || ' to ' || (b ->> 'to') END,
          'rule', k.rule || CASE WHEN b ->> 'basis' = 'PAYMENT' THEN ' By payment: an invoice or a bill counts with the share that was paid, on the day of the payment.' ELSE '' END))) AS spec FROM h JOIN public.tfai_rpt_kinds() k ON k.report = o ->> 'report')
  SELECT jsonb_set(s.spec, '{head}', (s.spec -> 'head') || jsonb_build_array(jsonb_build_array('Made on', b ->> 'made'))) || jsonb_build_object('seal', encode(sha256(convert_to(CASE WHEN b ? 'mark' THEN (s.spec - 'sheets')::text || (b ->> 'mark') ELSE s.spec::text END, 'UTF8')), 'hex')) FROM s
$fn$;
-- the newest file of exactly this question
CREATE FUNCTION public.tfai_rpt_made(p_company uuid, o jsonb) RETURNS public.tfai_output LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x FROM public.tfai_output x WHERE x.company_id = p_company AND x.report = 'BOOK_' || (o ->> 'report') AND x.variant = public.tfai_rpt_variant(o)
     AND public.tfai_output_line(x) = coalesce((public.tfai_rpt_year(p_company, (o ->> 'to')::date)).id::text, left(o ->> 'to', 4)) ORDER BY x.version_no DESC LIMIT 1
$fn$;

-- ---- the words of a paper of a year whose books are kept here: it is not made from the export of another ledger (section 18 of the design)
CREATE FUNCTION public.tfai_rpt_words(p_company uuid, p_period uuid, p_year int, s jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  k text;
  t text;
BEGIN
  IF coalesce(s ->> 'layout', '') IN ('SALE', 'REPORT') OR strpos(s::text, 'ledger export') = 0 OR NOT EXISTS (
       SELECT 1 FROM public.tfai_book_years(p_company) y JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.id = y.period_id WHERE y.period_id = p_period OR (p_period IS NULL AND public.tfai_fiscal_year_no(f) = p_year)) THEN RETURN s; END IF;
  FOREACH k IN ARRAY ARRAY['lines', 'notes', 'trace'] LOOP
    t := (s -> k)::text;
    CONTINUE WHEN t IS NULL;
    t := replace(t, 'The general ledger exports named on the sheet Ledger exports, or the entries', 'The entries');
    t := replace(replace(t, 'the ledger export does not', 'the books do not'), 'that no ledger export shows yet', 'that the books do not show yet');
    t := regexp_replace(t, '(The|the) (newest |same )?(general )?ledger exports?', '\1 books', 'g');
    s := jsonb_set(s, ARRAY[k], regexp_replace(t, '(general )?ledger exports?', 'books', 'g')::jsonb);
  END LOOP;
  RETURN replace(replace(s::text, '"Not compared, no ledger export"', '"Not compared, nothing in the books"'), 'Opening balance from the ledger export', 'Opening balance from the books')::jsonb;
END $fn$;

-- ---- what the page and the AI ask
CREATE FUNCTION public.tfai_book_report_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x record; b jsonb; s jsonb; r jsonb; f public.tfai_output; per public.tfai_fiscal_period; v_from int := 0; v_books text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'offset' THEN v_from := public.tfai_int_field(p, 'offset', 0, 10000000); END IF;
  r := jsonb_build_object('today', public.tfai_today());
  IF public.tfai_held(p_company, p_user) THEN r := r || '{"held": true}'; END IF;  -- a user of a CPA reads what the CPA released
  IF coalesce(p ->> 'report', '') = '' OR r ? 'held' THEN
    IF p ? 'fiscal_year' OR p ? 'period_end' THEN per := public.tfai_output_period(p_company, p);
    ELSE per := public.tfai_rpt_year(p_company, public.tfai_today()); END IF;
    v_books := CASE WHEN per.id IS NOT NULL THEN public.tfai_rpt_books(p_company, per.start_date, per.end_date) END;
    RETURN r || jsonb_strip_nulls(jsonb_build_object('view', 'LIST', 'books', v_books, 'year', CASE WHEN per.id IS NOT NULL THEN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'from', per.start_date, 'to', per.end_date) END,
      'reports', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('report', k.report, 'title', k.title, 'group', k.grp, 'what', k.what, 'says', k.says,
          'wave', CASE WHEN v_books = 'WAVE' AND k.what <> 'PAY' THEN (SELECT jsonb_build_object('from', w.period_from, 'to', w.period_to) FROM public.tfai_rpt_kept(p_company, k.report, NULL, per.end_date, 'INVOICE', NULL) w WHERE w.id IS NOT NULL) END)) ORDER BY k.n) FROM public.tfai_rpt_kinds() k)));
  END IF;
  SELECT * INTO x FROM public.tfai_rpt_ask(p_company, p);
  r := r || jsonb_strip_nulls(jsonb_build_object('view', 'REPORT', 'books', x.books)) || (SELECT jsonb_build_object('title', k.title, 'group', k.grp, 'what', k.what, 'says', k.says, 'tags', k.tags, 'short', k.short) FROM public.tfai_rpt_kinds() k WHERE k.report = p ->> 'report')
    || jsonb_build_object('form', x.form, 'faults', x.faults);
  IF x.faults <> '[]'::jsonb THEN RETURN r; END IF;
  IF x.books = 'WAVE' THEN RETURN r || jsonb_build_object('wave', public.tfai_rpt_wave(p_company, x.o, public.tfai_uuid(nullif(p ->> 'wave', '')), v_from)); END IF;
  IF coalesce(p ->> 'line', '') <> '' THEN RETURN r || jsonb_build_object('figure', public.tfai_rpt_drill(p_company, x.o, p ->> 'line', p ->> 'col', coalesce(nullif(p ->> 'when', ''), 'NOW'), v_from)); END IF;
  b := public.tfai_rpt_build(p_company, x.o || CASE WHEN x.o ->> 'report' = 'GL_DETAIL' THEN jsonb_build_object('page', v_from) ELSE '{}'::jsonb END);
  b := b || jsonb_build_object('notes', x.notes || (b -> 'notes'));
  f := public.tfai_rpt_made(p_company, x.o);
  IF f.id IS NOT NULL THEN s := public.tfai_rpt_spec(x.o, b); r := r || jsonb_build_object('made', public.tfai_output_json(f) || CASE WHEN f.spec ->> 'seal' <> s ->> 'seal' THEN '{"changed": true}'::jsonb ELSE '{}'::jsonb END); END IF;
  IF x.o ->> 'report' = 'GL_DETAIL' THEN  -- the page shows 500 rows at a time; a file has them all
    b := (b - 'mark') || jsonb_strip_nulls(jsonb_build_object('offset', nullif(v_from, 0), 'next', CASE WHEN (b ->> 'count')::int > v_from + 500 THEN v_from + 500 END)) || jsonb_build_object('originals', public.tfai_originals(p_company, b -> 'sheets'));
  END IF;
  RETURN r || jsonb_build_object('table', b);
END
$fn$;

CREATE FUNCTION public.tfai_book_report_make_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x record; b jsonb; s jsonb; f public.tfai_output; per public.tfai_fiscal_period; v_same boolean := false;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO x FROM public.tfai_rpt_ask(p_company, p);
  IF x.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', x.faults)); END IF;
  IF x.books NOT IN ('OWN', 'PAY') THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;  -- Wave's report is a file already
  b := public.tfai_rpt_build(p_company, x.o);
  s := public.tfai_rpt_spec(x.o, b || jsonb_build_object('notes', x.notes || (b -> 'notes')));
  IF length(s::text) > 3900000 OR EXISTS (SELECT 1 FROM jsonb_array_elements(s -> 'sheets') z WHERE jsonb_array_length(z.value -> 'rows') > 20000) THEN
    PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('span', 'F-512', 'Too many entries for one file. Choose fewer days or accounts.')));
  END IF;
  f := public.tfai_rpt_made(p_company, x.o);
  IF f.id IS NOT NULL AND f.state IN ('REQUESTED', 'WRITTEN') AND f.spec ->> 'seal' = s ->> 'seal' AND NOT public.tfai_output_outdated(f) THEN v_same := true;
  ELSE
    per := public.tfai_rpt_year(p_company, (x.o ->> 'to')::date);
    f := public.tfai_output_order(p_company, p_user, 'BOOK_' || (x.o ->> 'report'), left(x.o ->> 'to', 4)::int, public.tfai_rpt_variant(x.o), s, per.id);
  END IF;
  RETURN public.tfai_output_json(f) || jsonb_build_object('unchanged', v_same, 'blocked', (public.tfai_desk_home(p_company)).code);
END
$fn$;

CREATE FUNCTION public.tfai_tool_book_report(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_book_report_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END
$fn$;
CREATE FUNCTION public.tfai_tool_book_report_make(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_book_report_make_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END
$fn$;

-- ---- what was there before
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    -- the files of the 15 reports
    ['public.tfai_output_kinds()', $a$    ('SALE_STATEMENT', '', 'Statement of account', '50-Corp-Reports/YYYY/Statements', '{PDF}', 'EVENT', '')$a$, $a$    ('SALE_STATEMENT', '', 'Statement of account', '50-Corp-Reports/YYYY/Statements', '{PDF}', 'EVENT', ''),
    ('BOOK_PROFIT_LOSS', '', 'Profit and loss', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_BALANCE_SHEET', '', 'Balance sheet', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_CASH_FLOW', '', 'Cash flow', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_SALES_TAX', '', 'Sales tax', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_PAYROLL', '', 'Wages and taxes', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_PAYROLL_BENEFITS', '', 'Benefits and deductions', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_TAX_LINES', '', 'Tax lines', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_INCOME_BY_CUSTOMER', '', 'Income by customer', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_AR_AGING', '', 'Aged receivables', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_CUSTOMER_CREDITS', '', 'Customer credits', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_PURCHASES_BY_VENDOR', '', 'Purchases by supplier', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_AP_AGING', '', 'Aged payables', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_ACCOUNT_BALANCES', '', 'Account balances', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_TRIAL_BALANCE', '', 'Trial balance of the books', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('BOOK_GL_DETAIL', '', 'Account transactions', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', '')$a$],
    ['public.tfai_output_order(uuid,bigint,text,integer,text,jsonb,uuid)', $a$    p_spec := replace(p_spec::text, '{{SIN:', '{ {SIN:')::jsonb;$a$, $a$    p_spec := public.tfai_rpt_words(p_company, p_period, p_year, replace(p_spec::text, '{{SIN:', '{ {SIN:')::jsonb);$a$],
    ['public.tfai_output_totals(jsonb)', $a$('FORM', 'SLIP', 'PAPER', 'LETTER', 'SALE')$a$, $a$('FORM', 'SLIP', 'PAPER', 'LETTER', 'SALE', 'REPORT')$a$],
    ['public.tfai_call_entry_app(jsonb,text,text)', $a$'change_over_do'$a$, $a$'change_over_do', 'book_report', 'book_report_make'$a$],
    -- an account that is left out of the return on purpose (17.11): it loses the mark with a code, and it asks for nothing
    ['public.tfai_chart_account_guard()', $a$  IF TG_OP = 'UPDATE' THEN$a$, $a$  IF NEW.gifi_code IS NOT NULL THEN NEW.no_code := false; END IF;
  IF TG_OP = 'UPDATE' THEN$a$],
    ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$  IF coalesce(a.state, 'ACTIVE') = 'ACTIVE' AND EXISTS$a$, $a$  a.no_code := CASE WHEN a.gifi_code IS NOT NULL THEN false WHEN p ? 'left_out' THEN p ->> 'left_out' = 'true' ELSE coalesce(a.no_code, false) END;
  IF coalesce(a.state, 'ACTIVE') = 'ACTIVE' AND EXISTS$a$],
    ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$parent_id, currency, origin, reason, changed_by_id, changed_at)$a$, $a$parent_id, currency, origin, no_code, reason, changed_by_id, changed_at)$a$],
    ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$'CAD', 'PERSON', v_reason,$a$, $a$'CAD', 'PERSON', a.no_code, v_reason,$a$],
    ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$a.gifi_code, a.parent_id, a.state) IS DISTINCT FROM (o.name, o.names, o.grp, o.gifi_code, o.parent_id, o.state)$a$, $a$a.gifi_code, a.parent_id, a.state, a.no_code) IS DISTINCT FROM (o.name, o.names, o.grp, o.gifi_code, o.parent_id, o.state, o.no_code)$a$],
    ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$state = a.state, version_no$a$, $a$state = a.state, no_code = a.no_code, version_no$a$],
    ['public.tfai_chart_account_list_do(uuid,bigint,jsonb)', $a$AND a.gifi_code IS NULL AND a.special IS DISTINCT FROM 'CLARIFY')$a$, $a$AND a.gifi_code IS NULL AND NOT a.no_code AND a.special IS DISTINCT FROM 'CLARIFY')$a$],
    ['public.tfai_book_tb(uuid,public.tfai_fiscal_period)', $a$coalesce(b.opening, 0) + b.moved AS amount, b.adjusted,$a$, $a$coalesce(b.opening, 0) + b.moved AS amount, b.adjusted,
           b.gifi_code IS NULL AND coalesce((SELECT c.no_code FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = b.account_id), false) AS left_out,$a$],
    ['public.tfai_book_tb(uuid,public.tfai_fiscal_period)', $a$'side', public.tfai_tax_side(q.gifi, q.type)) ORDER BY$a$, $a$'side', CASE WHEN q.left_out THEN 'OUT' ELSE public.tfai_tax_side(q.gifi, q.type) END) || CASE WHEN q.left_out THEN '{"left_out": true}'::jsonb ELSE '{}'::jsonb END ORDER BY$a$],
    ['public.tfai_year_open(uuid,public.tfai_fiscal_period)', $a$x WHERE x ->> 'gifi' IS NULL$a$, $a$x WHERE x ->> 'gifi' IS NULL AND NOT x ? 'left_out'$a$],
    ['public.tfai_paper_gate(uuid,public.tfai_fiscal_period,jsonb)', $a$WHERE r ->> 'gifi' IS NULL AND ($a$, $a$WHERE r ->> 'gifi' IS NULL AND NOT r ? 'left_out' AND ($a$],
    ['public.tfai_tax_calc(uuid,public.tfai_fiscal_period)', $a$z ->> 'side' IN ('FARMING', 'UNKNOWN')) AND z ->> 'balance' <> '0')$a$, $a$z ->> 'side' IN ('FARMING', 'UNKNOWN')) AND NOT z ? 'left_out' AND z ->> 'balance' <> '0')$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END $do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(rpt_(kinds|then|atoms|sums|books|year|ask|build|drill|kept|wave|variant|spec|made|words)|book_report(_make)?_do|tool_book_report(_make)?)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(book_report(_make)?_do|tool_book_report(_make)?)\(' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, while_suspended, description) VALUES
  ('book_report', 'tfai_tool_book_report', true, 'DENY_BOOK_REPORT', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{report,span,fiscal_year,period_end,from,to,basis,compare,view,tag,accounts,line,col,when,offset,wave}', '{"fiscal_year": {"type": "integer"}, "offset": {"type": "integer"}, "accounts": {"type": "array"}}', 'READ', 'ANY', false,
   'The 15 reports of the company. Without report: the list of them in four groups. With report: one report for a part of the fiscal year (span YEAR, Q1 to Q4, M01 to M12, or DAYS with from and to; the two reports of wages also CALENDAR), with its checks; a check that fails stands first with both amounts. basis INVOICE, or the cash basis; compare NONE, BEFORE (the period before) or YEAR (a year earlier); view ALL or SHORT; tag; accounts for the account transactions. With line and col (when NOW, THEN or CHANGE): the entries that add up to one figure, 500 at a time. A year that is kept in Wave answers with the report of Wave as it was read.'),
  ('book_report_make', 'tfai_tool_book_report_make', true, 'DENY_BOOK_REPORT_MAKE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{report,span,fiscal_year,period_end,from,to,basis,compare,view,tag,accounts}', '{"fiscal_year": {"type": "integer"}, "accounts": {"type": "array"}}', 'NO', 'ANY', true,
   'Order one of the 15 reports as PDF and CSV in the folder of the company reports, with the same figures as on the page. The parameters are those of book_report. An order that changes nothing answers with the version that is there.');
