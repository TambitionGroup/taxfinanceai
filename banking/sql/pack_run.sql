-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7, block 7.7 (TFAI-DEC-NEXT-007): the internal reports of a fiscal year, a quarter or a month (R-272; 17.4, 17.27 to 17.29). Nine parts, every figure from the books through the reports of block 7.6, each with the place where it can be opened.
-- The program counts and compares; an AI only writes sentences about the figures that are there. A sentence with a number that is in no figure of its part is refused, whoever writes it, and a person releases the text.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_pack_parts() RETURNS TABLE (n int, part text, title text, says text, rule text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES
    (1, 'YEAR', 'The year on one page', 'Income, costs, profit, money and the tax to set aside, each against the year before.', 'The sums of the profit and loss and of the balance sheet. The tax to set aside is the total of the part Tax and HST to set aside.'),
    (2, 'MONTHS', 'Months', 'Income, costs and profit of every month.', 'The profit and loss of each month of the fiscal year. Income tax is not among the costs.'),
    (3, 'COSTS', 'Costs', 'Every cost against the year before, the largest change first.', 'The cost accounts of the profit and loss without income tax. The share is the part of all these costs in percent.'),
    (4, 'CUSTOMERS', 'Customers', 'The share of each customer in the income.', 'The income accounts by the customer of their entry. The share is the part of the whole income in percent.'),
    (5, 'CASH', 'Cash', 'The money of the past months and what is known of the next 90 days.', 'The cash flow of each month. The next 90 days: open invoices and bills on the day they are due, made pay runs and further paydays like the last one, payroll deductions, GST/HST and income tax on their days, loans and recurring costs, recurring invoices. A late invoice is taken to come in within 14 days, a late bill to be paid within 7.'),
    (6, 'OPEN', 'Open amounts', 'Who owes money and whom the company owes, by age.', 'What is open of every invoice and bill on the last day, by the days since the day it was due.'),
    (7, 'TAX', 'Tax and HST to set aside', 'What the company will have to pay to the tax offices, as it stands on the last day.', 'The tax accounts of the books, and the income tax of every open fiscal year that the books do not show yet: from the draft of the return of a year that has ended, else the profit before tax at the rate of the year. It is an estimate.'),
    (8, 'OWNER', 'The owner''s account', 'What moved between the company and its owners, and the balance.', 'The accounts of persons, every balance on the side on which its group grows. Open advances: the oldest amount counts as repaid first.'),
    (9, 'ODD', 'Unusual entries', 'Entries that deserve a second look, each with the rule that found it.', 'Each rule stands beside its entry. An entry on this list is not wrong for that reason.')
$fn$;

-- The days of a report. c: span, from, to (not after today), end, the fiscal year and the number of its months before the first day. A question without a fiscal year means the one of today. `stop`: why there is no report
CREATE FUNCTION public.tfai_pack_ask(p_company uuid, p jsonb, OUT c jsonb, OUT faults jsonb, OUT stop text) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period; v_today date := public.tfai_today(); v_span text := coalesce(nullif(p ->> 'span', ''), 'YEAR'); n int; k int; v_from date; v_end date; v_to date;
BEGIN
  faults := '[]';
  IF v_span !~ '^(YEAR|Q[1-4]|M(0[1-9]|1[0-2]))$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "span"}'); END IF;
  IF coalesce(p ->> 'fiscal_year', '') <> '' OR coalesce(p ->> 'period_end', '') <> '' THEN per := public.tfai_output_period(p_company, p);
  ELSE SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' ORDER BY v_today BETWEEN f.start_date AND f.end_date DESC, f.start_date <= v_today DESC, abs(f.start_date - v_today) LIMIT 1; END IF;
  c := jsonb_build_object('span', v_span, 'today', v_today);
  IF per.id IS NULL THEN faults := public.tfai_trade_fault('span', 'F-512', 'There is no fiscal year for these days.'); RETURN; END IF;
  n := CASE left(v_span, 1) WHEN 'Q' THEN 3 WHEN 'M' THEN 1 ELSE 12 END; k := CASE WHEN v_span = 'YEAR' THEN 0 ELSE substr(v_span, 2)::int - 1 END;
  v_from := (per.start_date + make_interval(months => n * k))::date;
  v_end := CASE WHEN v_span IN ('YEAR', 'Q4', 'M12') THEN per.end_date ELSE least((per.start_date + make_interval(months => n * (k + 1)))::date - 1, per.end_date) END;
  v_to := least(v_end, v_today);
  c := c || jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'period_id', per.id, 'year_from', per.start_date, 'year_to', per.end_date, 'from', v_from, 'to', v_to, 'end', v_end, 'first', n * k, 'running', v_today BETWEEN v_from AND v_end);
  IF v_from > per.end_date THEN faults := public.tfai_trade_fault('span', 'F-512', 'The fiscal year has no such part.');
  ELSIF v_from > v_today THEN faults := public.tfai_trade_fault('span', 'F-512', 'This part of the fiscal year has not begun.');
  ELSIF public.tfai_rpt_books(p_company, v_from, v_to) <> 'OWN' THEN stop := 'The books of this year are kept in Wave. The internal reports need books that are kept here.'; END IF;
END
$fn$;

-- ---- the question of a report behind a figure, and the place of the figure in it
CREATE FUNCTION public.tfai_pack_q(c jsonb, p_report text, p_then boolean) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_object('report', p_report) || CASE WHEN c ->> 'to' < c ->> 'end' THEN jsonb_build_object('span', 'DAYS', 'from', c -> 'from', 'to', c -> 'to') ELSE jsonb_build_object('span', c -> 'span') END
      || CASE WHEN p_then THEN jsonb_build_object('compare', CASE WHEN c ->> 'span' = 'YEAR' AND c ->> 'to' = c ->> 'end' THEN 'BEFORE' ELSE 'YEAR' END) ELSE '{}'::jsonb END
$fn$;
CREATE FUNCTION public.tfai_pack_year_of(c jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_object('fiscal_year', c -> 'fiscal_year', 'period_end', c -> 'year_to')
$fn$;
-- a: the question, k: the line, c: the column, w: THEN for the earlier period, CHANGE for the difference
CREATE FUNCTION public.tfai_pack_link(p_ask text, p_line text, p_col text, p_when text DEFAULT NULL) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('a', p_ask, 'k', p_line, 'c', p_col, 'w', p_when))
$fn$;
-- a table of a report as it stands there: each figure keeps its line and column
CREATE FUNCTION public.tfai_pack_embed(p_ask text, p_sheet jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_object('name', p_sheet -> 'name', 'columns', (SELECT jsonb_agg(jsonb_build_object('title', c.value -> 'title', 'type', c.value -> 'type') ORDER BY c.n) FROM jsonb_array_elements(p_sheet -> 'columns') WITH ORDINALITY c (value, n)),
    'rows', (SELECT coalesce(jsonb_agg((r.value - '{k,s,on,now}'::text[]) || jsonb_build_object('l', (
        SELECT jsonb_agg(CASE WHEN r.value ? 'k' AND c.value ? 'col' AND NOT c.value ? 'pct' AND jsonb_typeof(r.value -> 'c' -> (c.n - 1)::int) = 'number'
                              THEN public.tfai_pack_link(p_ask, r.value ->> 'k', c.value ->> 'col', CASE WHEN c.value ? 'then' THEN 'THEN' WHEN c.value ? 'diff' THEN 'CHANGE' END) END ORDER BY c.n)
          FROM jsonb_array_elements(p_sheet -> 'columns') WITH ORDINALITY c (value, n))) ORDER BY r.n), '[]'::jsonb) FROM jsonb_array_elements(p_sheet -> 'rows') WITH ORDINALITY r (value, n)))
$fn$;
-- a part of a whole in percent, with one decimal
CREATE FUNCTION public.tfai_pack_share(p_part bigint, p_whole bigint) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_whole > 0 THEN round(100.0 * p_part / p_whole, 1)::text END
$fn$;
-- the months of the fiscal year from the first day of the report to its last. A year that does not begin on the first of a month has months that do not either
CREATE FUNCTION public.tfai_pack_months(c jsonb) RETURNS TABLE (n int, lo date, hi date, label text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x.n, x.lo, x.hi, CASE WHEN extract(day FROM x.lo) = 1 THEN to_char(x.lo::timestamp, 'YYYY-MM') ELSE x.lo || ' to ' || x.hi END
    FROM (SELECT q.n, q.lo, least((c ->> 'to')::date, CASE WHEN q.n < 11 THEN ((c ->> 'year_from')::date + make_interval(months => q.n + 1))::date - 1 END) AS hi
            FROM (SELECT g.n, ((c ->> 'year_from')::date + make_interval(months => g.n))::date AS lo FROM generate_series((c ->> 'first')::int, 11) g (n)) q WHERE q.lo <= (c ->> 'to')::date) x
$fn$;

-- ---- the tax that is not paid yet
-- On a day: the tax accounts of the books, and the income tax of the open years that the books do not show yet. What was paid ahead is taken off that tax, never more than there is. An expected refund stands apart and lowers nothing
CREATE FUNCTION public.tfai_pack_owed(p_company uuid, p_day date) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_lock date := public.tfai_year_locked(p_company, p_day); v_own uuid := public.tfai_owed_account(p_company, 'INCOME_TAX_OWED'); m jsonb; t jsonb; a jsonb; v_more bigint; v_paid bigint; v_rows jsonb; v_back jsonb; v_all bigint;
BEGIN
  IF v_lock <> p_day THEN RETURN '{"stop": "The fiscal year is closed. The tax of its parts is not estimated; choose the whole year."}'; END IF;
  m := public.tfai_rpt_sums(p_company, jsonb_build_object('report', 'BALANCE_SHEET', 'from', p_day, 'to', p_day, 'basis', 'INVOICE', 'view', 'ALL'));
  t := (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.from_day), '[]') FROM public.tfai_tax_ahead(p_company, p_day) x);
  v_more := (SELECT coalesce(sum(x.ahead), 0) FROM jsonb_to_recordset(t) x (ahead bigint));
  v_paid := least(v_more, greatest(0, public.tfai_ahead_on(p_company, m, 'INCOME_TAX_OWED')));
  a := (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'key', y.key, 'name', x.name, 'names', x.names, 'v', (m #>> ARRAY[y.key || x.id, 'v', '0'])::bigint - CASE WHEN x.id = v_own THEN v_paid ELSE 0 END) ORDER BY x.code, lower(x.name), x.id), '[]')
          FROM public.tfai_rpt_accounts(p_company, p_day) x CROSS JOIN LATERAL (SELECT z.key FROM unnest('{A:,R:}'::text[]) z (key) WHERE m ? (z.key || x.id)) y WHERE x.special = 'TAX' OR x.id IN (SELECT public.tfai_owed_account(p_company, z.purpose) FROM unnest('{HST,PAYROLL,INCOME_TAX_OWED,OTHER_TAX}'::text[]) z (purpose)));
  v_rows := (SELECT coalesce(jsonb_agg(jsonb_build_object('c', jsonb_build_array(x.name, 'In the books', NULL, -x.v), 'n', x.names, 'l', jsonb_build_array(NULL, NULL, NULL, public.tfai_pack_link('B', x.key || x.id, 'v'))) ORDER BY x.o), '[]')
               FROM (SELECT z.value ->> 'id' AS id, z.value ->> 'key' AS key, z.value ->> 'name' AS name, z.value -> 'names' AS names, (z.value ->> 'v')::bigint AS v, z.o FROM jsonb_array_elements(a) WITH ORDINALITY z (value, o)) x WHERE x.v < 0)
    || (SELECT coalesce(jsonb_agg(jsonb_build_object('c', jsonb_build_array('Income tax of the fiscal year ' || x.year_no, 'Not in the books yet', x.due, x.ahead), 'l', jsonb_build_array(NULL, NULL, NULL, jsonb_build_object('h', 'y' || x.end_day))) ORDER BY x.end_day), '[]') FROM jsonb_to_recordset(t) x (year_no int, end_day date, due date, ahead bigint) WHERE x.ahead > 0)
    || CASE WHEN v_paid > 0 THEN jsonb_build_array(jsonb_build_object('c', jsonb_build_array('Income tax paid in advance', 'In the books', NULL, -v_paid), 'l', jsonb_build_array(NULL, NULL, NULL, public.tfai_pack_link('B', CASE WHEN m ? ('R:' || v_own) THEN 'R:' ELSE 'A:' END || v_own, 'v')))) ELSE '[]' END;
  v_all := (SELECT coalesce(sum((z.value #>> '{c,3}')::bigint), 0) FROM jsonb_array_elements(v_rows) z);
  v_back := (SELECT coalesce(jsonb_agg(jsonb_build_object('c', jsonb_build_array(z.value ->> 'name', 'In favour of the company, not taken off', NULL, (z.value ->> 'v')::bigint), 'n', z.value -> 'names', 'l', jsonb_build_array(NULL, NULL, NULL, public.tfai_pack_link('B', (z.value ->> 'key') || (z.value ->> 'id'), 'v'))) ORDER BY z.o), '[]')
               FROM jsonb_array_elements(a) WITH ORDINALITY z (value, o) WHERE (z.value ->> 'v')::bigint > 0);
  RETURN jsonb_build_object('rows', v_rows || jsonb_build_array(jsonb_build_object('m', 'T', 'c', jsonb_build_array('To set aside', NULL, NULL, v_all), 'l', '[null, null, null, null]'::jsonb)) || v_back, 'total', v_all, 'years', t);
END
$fn$;

-- ---- the nine parts
CREATE FUNCTION public.tfai_pack_year(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE qp jsonb := public.tfai_pack_q(c, 'PROFIT_LOSS', true); qb jsonb := public.tfai_pack_q(c, 'BALANCE_SHEET', true); p record; b record; mp jsonb; mb jsonb; t jsonb; u jsonb; v_then boolean; v_rows jsonb; v_key text; v_open text;
BEGIN
  SELECT x.* INTO p FROM public.tfai_rpt_ask(p_company, qp || public.tfai_pack_year_of(c)) x; SELECT x.* INTO b FROM public.tfai_rpt_ask(p_company, qb || public.tfai_pack_year_of(c)) x;
  mp := public.tfai_rpt_sums(p_company, p.o); mb := public.tfai_rpt_sums(p_company, b.o);
  v_then := p.o ? 'then_from' OR b.o ? 'then_to'; v_key := CASE WHEN mp ? 'TAX' THEN 'BEFORE' ELSE 'PROFIT' END; v_open := public.tfai_rpt_unknown(p_company, (c ->> 'to')::date);
  t := public.tfai_pack_owed(p_company, (c ->> 'to')::date);
  IF b.o ? 'then_to' AND public.tfai_rpt_books(p_company, (b.o ->> 'then_to')::date, (b.o ->> 'then_to')::date) = 'OWN' THEN u := public.tfai_pack_owed(p_company, (b.o ->> 'then_to')::date); END IF;
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('m', x.mark)) || jsonb_build_object('c', jsonb_build_array(x.says, x.a) || CASE WHEN v_then THEN jsonb_build_array(x.b, x.a - x.b) ELSE '[]' END,
      'l', jsonb_build_array(NULL, CASE WHEN x.a IS NOT NULL THEN x.l END) || CASE WHEN v_then THEN jsonb_build_array(CASE WHEN x.b IS NOT NULL AND x.l ? 'k' THEN x.l || '{"w": "THEN"}' END, CASE WHEN x.a IS NOT NULL AND x.b IS NOT NULL AND x.l ? 'k' THEN x.l || '{"w": "CHANGE"}' END) ELSE '[]' END) ORDER BY x.n) INTO v_rows
    FROM (SELECT v.n, v.mark, v.says, v.s * coalesce((v.m #>> ARRAY[v.k, 'v', '0'])::bigint, 0) AS a, CASE WHEN v.o ? 'then_to' THEN v.s * coalesce((v.m #>> ARRAY[v.k, 'v', '1'])::bigint, 0) END AS b, CASE WHEN v.k <> 'CASH' OR v.m ? 'CASH' THEN public.tfai_pack_link(v.ask, v.k, 'v') ELSE public.tfai_pack_link(v.ask, NULL, NULL) END AS l
            FROM (VALUES (1, NULL, 'Income', -1, 'P', 'INCOME', mp, p.o), (2, NULL, 'Cost of sales', 1, 'P', 'SOLD', mp, p.o), (3, NULL, 'Costs', 1, 'P', 'COSTS', mp, p.o), (4, 'S', 'Profit before income tax', -1, 'P', v_key, mp, p.o), (5, NULL, 'Cash and bank at the end', 1, 'B', 'CASH', mb, b.o)) v (n, mark, says, s, ask, k, m, o) WHERE v.k <> 'SOLD' OR mp ? 'SOLD'
          UNION ALL SELECT 6, NULL, 'Tax to set aside', (t ->> 'total')::bigint, (u ->> 'total')::bigint, '{"t": "TAX"}'::jsonb) x;
  RETURN jsonb_build_object('lead', jsonb_build_object('says', 'Profit before income tax', 'type', 'MONEY', 'value', -coalesce((mp #>> ARRAY[v_key, 'v', '0'])::bigint, 0)),
    'notes', p.notes || b.notes || CASE WHEN t ? 'stop' THEN jsonb_build_array(t -> 'stop') ELSE '[]' END,
    'checks', public.tfai_rpt_check('Both sides of the balance sheet are equal.', 'Assets', (mb #>> '{ASSETS,v,0}')::bigint, 'Liabilities and equity', -(mb #>> '{BOTH,v,0}')::bigint)
      || CASE WHEN v_open IS NOT NULL THEN jsonb_build_array(jsonb_build_object('says', 'The opening balance of these accounts is not known.', 'ok', false, 'names', v_open)) ELSE '[]' END,
    'asks', jsonb_build_object('P', qp, 'B', qb),
    'sheets', jsonb_build_array(jsonb_build_object('name', 'The year on one page', 'columns', '[{"title": "Figure", "type": "TEXT"}, {"title": "Amount", "type": "MONEY"}]'::jsonb
      || CASE WHEN v_then THEN jsonb_build_array(jsonb_build_object('title', coalesce(p.o ->> 'then_says', b.o ->> 'then_says'), 'type', 'MONEY'), '{"title": "Net change", "type": "MONEY"}'::jsonb) ELSE '[]' END, 'rows', v_rows)));
END
$fn$;

CREATE FUNCTION public.tfai_pack_month(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s jsonb; v_rows jsonb; v_asks jsonb; v_sold boolean; x record;
BEGIN
  -- the sums of each month: '<month>|<line>', and '|<line>' for all months
  SELECT coalesce(jsonb_object_agg(z.k, z.v), '{}') INTO s FROM (
    SELECT coalesce(y.n::text, '') || '|' || k.key AS k, sum(a.amount)::bigint AS v
      FROM (SELECT z.keys, z.day, sum(z.amount) AS amount FROM public.tfai_rpt_atoms(p_company, jsonb_build_object('report', 'PROFIT_LOSS', 'from', c -> 'from', 'to', c -> 'to', 'basis', 'INVOICE', 'view', 'ALL')) z GROUP BY z.keys, z.day) a JOIN public.tfai_pack_months(c) y ON a.day BETWEEN y.lo AND y.hi CROSS JOIN LATERAL unnest(a.keys) k (key)
     WHERE k.key IN ('INCOME', 'SOLD', 'COSTS', 'TAX', 'BEFORE') GROUP BY GROUPING SETS ((y.n, k.key), (k.key))) z;
  v_sold := s ? '|SOLD';
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('m', q.mark)) || jsonb_build_object('c', jsonb_build_array(q.label, q.income) || CASE WHEN v_sold THEN jsonb_build_array(q.sold) ELSE '[]' END || jsonb_build_array(q.costs, q.profit),
      'l', jsonb_build_array(NULL, public.tfai_pack_link(q.ask, 'INCOME', 'v')) || CASE WHEN v_sold THEN jsonb_build_array(public.tfai_pack_link(q.ask, 'SOLD', 'v')) ELSE '[]' END || jsonb_build_array(public.tfai_pack_link(q.ask, 'COSTS', 'v'), public.tfai_pack_link(q.ask, q.line, 'v'))) ORDER BY q.mark NULLS FIRST, q.n) INTO v_rows
    FROM (SELECT y.n, y.mark, y.label, y.ask, -coalesce((s ->> (y.pre || '|INCOME'))::bigint, 0) AS income, coalesce((s ->> (y.pre || '|SOLD'))::bigint, 0) AS sold, coalesce((s ->> (y.pre || '|COSTS'))::bigint, 0) AS costs, -coalesce((s ->> (y.pre || '|BEFORE'))::bigint, 0) AS profit, CASE WHEN s ? (y.pre || '|TAX') THEN 'BEFORE' ELSE 'PROFIT' END AS line
            FROM (SELECT m.n, NULL AS mark, m.label, 'M' || m.n AS ask, m.n::text AS pre FROM public.tfai_pack_months(c) m UNION ALL SELECT 99, 'T', 'Total', 'P', '') y) q;
  v_asks := (SELECT jsonb_object_agg('M' || m.n, jsonb_build_object('report', 'PROFIT_LOSS', 'span', 'DAYS', 'from', m.lo, 'to', m.hi)) FROM public.tfai_pack_months(c) m) || jsonb_build_object('P', public.tfai_pack_q(c, 'PROFIT_LOSS', false));
  SELECT m.label, -(s ->> (m.n || '|BEFORE'))::bigint AS v INTO x FROM public.tfai_pack_months(c) m WHERE (s ->> (m.n || '|BEFORE'))::bigint < 0 ORDER BY 2 DESC, m.n LIMIT 1;
  RETURN jsonb_build_object('lead', CASE WHEN x.v IS NOT NULL THEN jsonb_build_object('says', 'Month with the highest profit', 'type', 'MONEY', 'value', x.v, 'name', x.label) END, 'asks', v_asks,
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Months', 'columns', '[{"title": "Month", "type": "TEXT"}, {"title": "Income", "type": "MONEY"}]'::jsonb || CASE WHEN v_sold THEN '[{"title": "Cost of sales", "type": "MONEY"}]'::jsonb ELSE '[]' END || '[{"title": "Costs", "type": "MONEY"}, {"title": "Profit before income tax", "type": "MONEY"}]', 'rows', v_rows)));
END
$fn$;

CREATE FUNCTION public.tfai_pack_costs(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE qp jsonb := public.tfai_pack_q(c, 'PROFIT_LOSS', true); p record; m jsonb; v_then boolean; v_all bigint; v_rows jsonb; x record;
BEGIN
  SELECT y.* INTO p FROM public.tfai_rpt_ask(p_company, qp || public.tfai_pack_year_of(c)) y;
  m := public.tfai_rpt_sums(p_company, p.o); v_then := p.o ? 'then_from'; v_all := coalesce((m #>> '{SOLD,v,0}')::bigint, 0) + coalesce((m #>> '{COSTS,v,0}')::bigint, 0);
  WITH q AS (SELECT 0 AS o, NULL AS mark, y.value -> 'code' AS code, y.value -> 'name' AS name, y.value -> 'names' AS names, 'A:' || (y.value ->> 'id') AS k, y.n FROM jsonb_array_elements(public.tfai_rpt_chart(p_company, (c ->> 'to')::date)) WITH ORDINALITY y (value, n) WHERE y.value ->> 'part' IN ('SOLD', 'COSTS')
             UNION ALL SELECT v.o, 'S', NULL, to_jsonb(v.says), NULL, v.k, 0 FROM (VALUES (1, 'Cost of sales', 'SOLD'), (2, 'Costs', 'COSTS')) v (o, says, k) WHERE v.k = 'COSTS' OR m ? 'SOLD'),
  f AS (SELECT q.*, coalesce((m #>> ARRAY[q.k, 'v', '0'])::bigint, 0) AS a, coalesce((m #>> ARRAY[q.k, 'v', '1'])::bigint, 0) AS b FROM q)
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('m', f.mark, 'n', f.names, 'd', CASE WHEN f.mark IS NULL THEN true END)) || jsonb_build_object('c', jsonb_build_array(f.code, f.name, f.a) || CASE WHEN v_then THEN jsonb_build_array(f.b, f.a - f.b) ELSE '[]' END || jsonb_build_array(public.tfai_pack_share(f.a, v_all)),
      'l', jsonb_build_array(NULL, NULL, public.tfai_pack_link('P', f.k, 'v')) || CASE WHEN v_then THEN jsonb_build_array(public.tfai_pack_link('P', f.k, 'v', 'THEN'), public.tfai_pack_link('P', f.k, 'v', 'CHANGE')) ELSE '[]' END || jsonb_build_array(NULL::text))
      ORDER BY f.o, CASE WHEN v_then THEN abs(f.a - f.b) ELSE f.a END DESC, f.a DESC, f.n), '[]') INTO v_rows FROM f WHERE f.mark IS NOT NULL OR f.a <> 0 OR f.b <> 0;
  SELECT z.value ->> 'd' AS d, z.value #> '{c,1}' AS name, z.value -> 'n' AS names, (z.value #>> CASE WHEN v_then THEN '{c,4}'::text[] ELSE '{c,2}' END)::bigint AS v INTO x FROM jsonb_array_elements(v_rows) WITH ORDINALITY z (value, n) ORDER BY z.n LIMIT 1;
  RETURN jsonb_build_object('lead', CASE WHEN x.d IS NOT NULL AND x.v <> 0 THEN jsonb_strip_nulls(jsonb_build_object('says', CASE WHEN v_then THEN 'Largest change' ELSE 'Largest cost' END, 'type', 'MONEY', 'value', x.v, 'name', x.name, 'names', x.names, 'd', true)) END, 'notes', p.notes || '["Income tax is not among these costs."]', 'asks', jsonb_build_object('P', qp),
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Costs', 'columns', '[{"title": "CRA code", "type": "TEXT"}, {"title": "Cost", "type": "TEXT"}, {"title": "Amount", "type": "MONEY"}]'::jsonb
      || CASE WHEN v_then THEN jsonb_build_array(jsonb_build_object('title', p.o -> 'then_says', 'type', 'MONEY'), '{"title": "Net change", "type": "MONEY"}'::jsonb) ELSE '[]' END || '[{"title": "Share in percent", "type": "DECIMAL"}]', 'rows', v_rows)));
END
$fn$;

CREATE FUNCTION public.tfai_pack_customers(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE q jsonb := public.tfai_pack_q(c, 'INCOME_BY_CUSTOMER', false); m jsonb; v_all bigint; v_rows jsonb; x record;
BEGIN
  m := public.tfai_rpt_sums(p_company, jsonb_build_object('report', 'INCOME_BY_CUSTOMER', 'from', c -> 'from', 'to', c -> 'to', 'basis', 'INVOICE', 'view', 'ALL')); v_all := -coalesce((m #>> '{ALL,v,0}')::bigint, 0);
  WITH p AS MATERIALIZED (SELECT z.value ->> 'k' AS k, z.value #>> '{c,0}' AS name, -(m #>> ARRAY[z.value ->> 'k', 'v', '0'])::bigint AS v, z.n FROM jsonb_array_elements(public.tfai_rpt_people(p_company, m, '-1', 'Without a customer')) WITH ORDINALITY z (value, n)),
  r AS (SELECT p.*, row_number() OVER (ORDER BY p.v DESC, p.n) AS no FROM p WHERE p.v <> 0)
  SELECT jsonb_agg(u.r ORDER BY u.o, u.no) INTO v_rows FROM (
    SELECT 0 AS o, r.no, jsonb_build_object('c', jsonb_build_array(r.name, r.v, public.tfai_pack_share(r.v, v_all)), 'l', jsonb_build_array(NULL, public.tfai_pack_link('I', r.k, 'v'), NULL)) || CASE WHEN r.k = 'NONE' THEN '{}'::jsonb ELSE '{"d": true}' END AS r FROM r WHERE r.no <= 50
    UNION ALL SELECT 1, 0, jsonb_build_object('c', jsonb_build_array('All others', sum(r.v)::bigint, public.tfai_pack_share(sum(r.v)::bigint, v_all)), 'l', jsonb_build_array(NULL, public.tfai_pack_link('I', NULL, NULL), NULL)) FROM r WHERE r.no > 50 HAVING count(*) > 0
    UNION ALL SELECT 2, 0, jsonb_build_object('m', 'T', 'c', jsonb_build_array('Total', v_all, public.tfai_pack_share(v_all, v_all)), 'l', jsonb_build_array(NULL, public.tfai_pack_link('I', 'ALL', 'v'), NULL))) u;
  SELECT z.value #>> '{c,0}' AS name, z.value #>> '{c,2}' AS share INTO x FROM jsonb_array_elements(v_rows) WITH ORDINALITY z (value, n) WHERE z.value ? 'd' ORDER BY z.n LIMIT 1;
  RETURN jsonb_build_object('lead', CASE WHEN x.share IS NOT NULL THEN jsonb_build_object('says', 'Largest share of the income', 'type', 'DECIMAL', 'value', x.share, 'name', x.name, 'd', true) END, 'asks', jsonb_build_object('I', q),
    'counts', jsonb_build_array((SELECT count(*) FROM jsonb_object_keys(m) k (key) WHERE k.key ~ '^[PN]:')),
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Customers', 'columns', '[{"title": "Customer", "type": "TEXT"}, {"title": "Income", "type": "MONEY"}, {"title": "Share in percent", "type": "DECIMAL"}]'::jsonb, 'rows', v_rows)));
END
$fn$;

CREATE FUNCTION public.tfai_pack_cash(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s jsonb; v_open bigint; v_rate boolean; v_rows jsonb; v_asks jsonb; v_sheets jsonb; m jsonb; t jsonb; v_today date := c ->> 'today'; a jsonb; w jsonb; d jsonb; v_money bigint; v_low record; v_end bigint; v_lead jsonb; v_notes jsonb := '["The cash flow counts money when it moves. It is the same by invoice and by payment."]';
BEGIN
  SELECT coalesce(jsonb_object_agg(z.k, z.v), '{}') INTO s FROM (
    SELECT CASE WHEN k.key IN ('OPEN', 'MONEY') THEN k.key ELSE y.n || '|' || k.key END AS k, sum(x.amount)::bigint AS v
      FROM (SELECT r.keys, r.day, sum(r.amount) AS amount FROM public.tfai_rpt_atoms(p_company, jsonb_build_object('report', 'CASH_FLOW', 'from', c -> 'from', 'to', c -> 'to', 'basis', 'INVOICE', 'view', 'ALL')) r GROUP BY r.keys, r.day) x CROSS JOIN LATERAL unnest(x.keys) k (key) LEFT JOIN public.tfai_pack_months(c) y ON x.day BETWEEN y.lo AND y.hi
     WHERE k.key IN ('OPEN', 'MONEY') OR (k.key IN ('DAILY', 'INVEST', 'FINANCE', 'RATE', 'CHANGE') AND y.n IS NOT NULL) GROUP BY 1) z;
  v_open := coalesce((s ->> 'OPEN')::bigint, 0); v_rate := EXISTS (SELECT 1 FROM jsonb_each_text(s) z WHERE z.key LIKE '%|RATE' AND z.value <> '0');
  WITH r AS (SELECT y.n, y.label, 'C' || y.n AS ask, coalesce((s ->> (y.n || '|DAILY'))::bigint, 0) AS daily, coalesce((s ->> (y.n || '|INVEST'))::bigint, 0) AS invest, coalesce((s ->> (y.n || '|FINANCE'))::bigint, 0) AS finance, coalesce((s ->> (y.n || '|RATE'))::bigint, 0) AS rate, coalesce((s ->> (y.n || '|CHANGE'))::bigint, 0) AS change FROM public.tfai_pack_months(c) y)
  SELECT jsonb_build_array(jsonb_build_object('m', 'S', 'c', '["Cash and bank at the beginning", null, null, null, null]'::jsonb || CASE WHEN v_rate THEN '[null]'::jsonb ELSE '[]' END || jsonb_build_array(v_open), 'l', '[null, null, null, null, null]'::jsonb || CASE WHEN v_rate THEN '[null]'::jsonb ELSE '[]' END || jsonb_build_array(public.tfai_pack_link('C', 'OPEN', 'v'))))
      || jsonb_agg(jsonb_build_object('c', jsonb_build_array(r.label, r.daily, r.invest, r.finance) || CASE WHEN v_rate THEN jsonb_build_array(r.rate) ELSE '[]' END || jsonb_build_array(r.change, r.close),
        'l', jsonb_build_array(NULL, public.tfai_pack_link(r.ask, 'DAILY', 'v'), public.tfai_pack_link(r.ask, 'INVEST', 'v'), public.tfai_pack_link(r.ask, 'FINANCE', 'v')) || CASE WHEN v_rate THEN jsonb_build_array(CASE WHEN r.rate <> 0 THEN public.tfai_pack_link(r.ask, 'RATE', 'v') END) ELSE '[]' END
          || jsonb_build_array(public.tfai_pack_link(r.ask, 'CHANGE', 'v'), public.tfai_pack_link(r.ask, 'CLOSE', 'v'))) ORDER BY r.n), v_open + sum(r.change)::bigint INTO v_rows, v_end
    FROM (SELECT r.*, v_open + (sum(r.change) OVER (ORDER BY r.n))::bigint AS close FROM r) r;
  v_asks := (SELECT jsonb_object_agg('C' || y.n, jsonb_build_object('report', 'CASH_FLOW', 'span', 'DAYS', 'from', y.lo, 'to', y.hi)) FROM public.tfai_pack_months(c) y) || jsonb_build_object('C', public.tfai_pack_q(c, 'CASH_FLOW', false));
  v_sheets := jsonb_build_array(jsonb_build_object('name', 'Cash by month', 'columns', '[{"title": "Month", "type": "TEXT"}, {"title": "Operating activities", "type": "MONEY"}, {"title": "Investing activities", "type": "MONEY"}, {"title": "Financing activities", "type": "MONEY"}]'::jsonb
      || CASE WHEN v_rate THEN '[{"title": "Change of exchange rates", "type": "MONEY"}]'::jsonb ELSE '[]' END || '[{"title": "Net change", "type": "MONEY"}, {"title": "Cash and bank at the end", "type": "MONEY"}]', 'rows', v_rows));
  v_lead := jsonb_build_object('says', 'Cash and bank at the end', 'type', 'MONEY', 'value', v_end);
  IF NOT (c ->> 'running')::boolean THEN v_notes := v_notes || '["The next 90 days stand in the report of the part of the fiscal year that is running."]';
  ELSE
    -- what is known of the next 90 days, week by week, from the balance of today
    m := public.tfai_rpt_sums(p_company, jsonb_build_object('report', 'BALANCE_SHEET', 'from', v_today, 'to', v_today, 'basis', 'INVOICE', 'view', 'ALL')); v_money := coalesce((m #>> '{CASH,v,0}')::bigint, 0);
    t := (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.from_day), '[]') FROM public.tfai_tax_ahead(p_company, v_today) x);
    a := (SELECT coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('w', (x.day - v_today) / 7) ORDER BY x.day, x.side, x.kind, x.party, x.minor, x.ref), '[]') FROM public.tfai_ahead(p_company, v_today, v_today + 90, m, t) x WHERE x.day <= v_today + 90 AND x.minor <> 0);
    WITH x AS MATERIALIZED (SELECT g.w, v_today + 7 * g.w AS lo, least(v_today + 7 * g.w + 6, v_today + 90) AS hi, coalesce(sum(i.minor) FILTER (WHERE i.side = 'IN'), 0)::bigint AS come, coalesce(sum(i.minor) FILTER (WHERE i.side = 'OUT'), 0)::bigint AS go
                              FROM generate_series(0, 12) g (w) LEFT JOIN jsonb_to_recordset(a) i (w int, side text, minor bigint) ON i.w = g.w GROUP BY g.w),
    -- a balance opens the newest week that moved it; before the first one it is the balance of today
    y AS (SELECT x.*, v_money + (sum(x.come - x.go) OVER (ORDER BY x.w))::bigint AS left_over, max(x.w) FILTER (WHERE x.come <> 0 OR x.go <> 0) OVER (ORDER BY x.w) AS last FROM x)
    SELECT jsonb_agg(jsonb_build_object('c', jsonb_build_array(y.lo || ' to ' || y.hi, y.come, y.go, y.left_over), 'l', jsonb_build_array(NULL, j.l, j.l, CASE WHEN y.last IS NOT NULL THEN jsonb_build_object('h', 'w' || y.last) WHEN m ? 'CASH' THEN public.tfai_pack_link('B', 'CASH', 'v') END)) ORDER BY y.w) INTO w
      FROM y CROSS JOIN LATERAL (SELECT CASE WHEN y.come <> 0 OR y.go <> 0 THEN jsonb_build_object('h', 'w' || y.w) END AS l) j;
    w := jsonb_build_array(jsonb_build_object('m', 'S', 'c', jsonb_build_array('Cash and bank today', NULL, NULL, v_money), 'l', jsonb_build_array(NULL, NULL, NULL, CASE WHEN m ? 'CASH' THEN public.tfai_pack_link('B', 'CASH', 'v') END))) || w;
    SELECT (z.value #>> '{c,3}')::bigint AS v, z.value #>> '{c,0}' AS label INTO v_low FROM jsonb_array_elements(w) WITH ORDINALITY z (value, n) ORDER BY 1, z.n LIMIT 1;
    d := (SELECT coalesce(jsonb_agg(q.r ORDER BY q.w, q.o, q.n), '[]') FROM (
      SELECT i.w, 0 AS o, 0::bigint AS n, jsonb_build_object('m', 'H', 'h', 'w' || i.w, 'c', jsonb_build_array(NULL, (v_today + 7 * i.w) || ' to ' || least(v_today + 7 * i.w + 6, v_today + 90), NULL, NULL, NULL, NULL), 'l', '[null, null, null, null, null, null]'::jsonb) AS r FROM (SELECT DISTINCT (z.value ->> 'w')::int AS w FROM jsonb_array_elements(a) z) i
      UNION ALL SELECT i.w, 1, z.n, jsonb_build_object('c', jsonb_build_array(i.day, CASE i.kind WHEN 'INVOICE' THEN 'Invoice' WHEN 'BILL' THEN 'Bill' WHEN 'CARD' THEN 'Credit card' WHEN 'WAGES' THEN 'Wages' WHEN 'STAFF' THEN 'Owed to employees' WHEN 'REMITTANCE' THEN 'Payroll deductions' WHEN 'HST' THEN 'GST/HST' WHEN 'TAX' THEN 'Income tax' WHEN 'OTHER_TAX' THEN 'Other taxes'
              WHEN 'LOAN' THEN 'Loan payment' WHEN 'RECURRING' THEN 'Recurring cost' WHEN 'DIVIDEND' THEN 'Dividend' ELSE 'Recurring invoice' END, concat_ws(' ', i.party, CASE WHEN i.kind IN ('INVOICE', 'BILL') THEN i.ref END), CASE WHEN i.side = 'IN' THEN i.minor END, CASE WHEN i.side = 'OUT' THEN i.minor END, CASE WHEN i.late THEN 'Overdue' WHEN i.est THEN 'Estimate' ELSE 'Known' END),
            'l', jsonb_build_array(NULL, NULL, NULL, CASE WHEN i.side = 'IN' THEN k.l END, CASE WHEN i.side = 'OUT' THEN k.l END, NULL))
        FROM jsonb_array_elements(a) WITH ORDINALITY z (value, n) CROSS JOIN LATERAL jsonb_to_record(z.value) i (day date, late boolean, side text, kind text, party text, minor bigint, entry_no bigint, ref text, est boolean, w int)
        CROSS JOIN LATERAL (SELECT CASE WHEN i.entry_no IS NOT NULL THEN jsonb_build_object('e', i.entry_no) WHEN i.kind IN ('CARD', 'OTHER_TAX') THEN public.tfai_pack_link('B', 'A:' || i.ref, 'v') ELSE jsonb_strip_nulls(jsonb_build_object('kind', i.kind, 'ref', i.ref)) END AS l) k) q);
    v_asks := v_asks || jsonb_build_object('B', public.tfai_pack_q(c, 'BALANCE_SHEET', false));
    v_sheets := v_sheets || jsonb_build_array(jsonb_build_object('name', 'Next 90 days by week', 'columns', '[{"title": "Week", "type": "TEXT"}, {"title": "In", "type": "MONEY"}, {"title": "Out", "type": "MONEY"}, {"title": "Balance", "type": "MONEY"}]'::jsonb, 'rows', w),
      jsonb_build_object('name', 'Next 90 days', 'columns', '[{"title": "Day", "type": "DATE"}, {"title": "What", "type": "TEXT"}, {"title": "Name", "type": "TEXT", "d": true}, {"title": "In", "type": "MONEY"}, {"title": "Out", "type": "MONEY"}, {"title": "State", "type": "TEXT"}]'::jsonb, 'rows', d));
    v_lead := jsonb_build_object('says', 'Lowest balance of the next 90 days', 'type', 'MONEY', 'value', v_low.v, 'name', v_low.label);
    v_notes := v_notes || '["An invoice that is overdue is taken to come in within 14 days, a bill that is overdue to be paid within 7. What nobody knows today is not in this outlook."]';
  END IF;
  RETURN jsonb_build_object('lead', v_lead, 'notes', v_notes, 'checks', public.tfai_rpt_check('The closing balance equals the bank and cash accounts.', 'Closing balance', v_end, 'Bank and cash accounts', (s ->> 'MONEY')::bigint), 'asks', v_asks, 'counts', CASE WHEN (c ->> 'running')::boolean THEN '[90, 13]'::jsonb ELSE '[]' END, 'sheets', v_sheets);
END
$fn$;

CREATE FUNCTION public.tfai_pack_open(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; x record; q jsonb; b jsonb; v_checks jsonb := '[]'; v_notes jsonb := '[]'; v_sheets jsonb := '[]'; v_asks jsonb := '{}'; v_sum jsonb := '{}';
BEGIN
  FOR r IN SELECT v.* FROM (VALUES (1, 'R', 'AR_AGING'), (2, 'V', 'AP_AGING')) v (n, ask, report) ORDER BY v.n LOOP
    q := public.tfai_pack_q(c, r.report, false) || '{"view": "SHORT"}';
    SELECT y.* INTO x FROM public.tfai_rpt_ask(p_company, q || public.tfai_pack_year_of(c)) y;
    b := public.tfai_rpt_build(p_company, x.o);
    v_checks := v_checks || (b -> 'checks'); v_notes := v_notes || x.notes || (b -> 'notes') || CASE WHEN b ? 'empty' THEN jsonb_build_array(b -> 'empty') ELSE '[]' END; v_asks := v_asks || jsonb_build_object(r.ask, q);
    v_sheets := v_sheets || jsonb_build_array(public.tfai_pack_embed(r.ask, b #> '{sheets,0}'));
    v_sum := v_sum || jsonb_build_object(r.ask, (SELECT z.value #> '{c,-1}' FROM jsonb_array_elements(b #> '{sheets,0,rows}') z WHERE z.value ->> 'k' = 'ALL'));
  END LOOP;
  RETURN jsonb_build_object('lead', jsonb_build_object('says', 'Customers owe the company', 'type', 'MONEY', 'value', coalesce(nullif(v_sum -> 'R', 'null'), '0')), 'notes', v_notes, 'checks', v_checks, 'asks', v_asks, 'sheets', v_sheets);
END
$fn$;

CREATE FUNCTION public.tfai_pack_tax(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t jsonb := public.tfai_pack_owed(p_company, (c ->> 'to')::date); v_rows jsonb; v_asks jsonb;
BEGIN
  IF t ? 'stop' THEN RETURN jsonb_build_object('notes', jsonb_build_array(t -> 'stop')); END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('h', 'y' || x.end_day, 'c', jsonb_build_array(x.year_no::text, x.upto, x.profit, round(x.rate * 100, 2)::text, CASE x.basis WHEN 'RETURN' THEN 'From the draft of the return' WHEN 'SMALL' THEN 'Estimate, small business rate' WHEN 'GENERAL' THEN 'Estimate, general rate' WHEN 'PSB' THEN 'Estimate, personal services business' WHEN 'NONE' THEN 'No profit' ELSE 'No rate is known for this year' END, x.tax, x.booked, x.ahead, x.due),
      'l', jsonb_build_array(NULL, NULL, public.tfai_pack_link('Y' || x.end_day, CASE WHEN x.booked <> 0 THEN 'BEFORE' ELSE 'PROFIT' END, 'v'), NULL, NULL, NULL, CASE WHEN x.booked <> 0 THEN public.tfai_pack_link('Y' || x.end_day, 'TAX', 'v') END, NULL, NULL)) ORDER BY x.end_day), '[]'),
    coalesce(jsonb_object_agg('Y' || x.end_day, jsonb_build_object('report', 'PROFIT_LOSS', 'span', 'DAYS', 'from', x.from_day, 'to', x.upto)), '{}') INTO v_rows, v_asks
    FROM jsonb_to_recordset(t -> 'years') x (year_no int, from_day date, end_day date, upto date, profit bigint, booked bigint, rate numeric, basis text, tax bigint, ahead bigint, due date);
  RETURN jsonb_build_object('lead', jsonb_build_object('says', 'To set aside', 'type', 'MONEY', 'value', t -> 'total'), 'notes', '["The income tax of a running year is an estimate from the profit to date. The CPA works out the tax of the return."]'::jsonb
      || CASE WHEN jsonb_path_exists(t -> 'years', '$[*] ? (@.basis == "MISSING")') THEN '["No tax rate is known for one of these years. Its income tax is not in the total."]'::jsonb ELSE '[]' END,
    'asks', v_asks || jsonb_build_object('B', public.tfai_pack_q(c, 'BALANCE_SHEET', false)),
    'sheets', jsonb_build_array(jsonb_build_object('name', 'To set aside', 'columns', '[{"title": "Tax", "type": "TEXT"}, {"title": "State", "type": "TEXT"}, {"title": "Due", "type": "DATE"}, {"title": "Amount", "type": "MONEY"}]'::jsonb, 'rows', t -> 'rows'),
      jsonb_build_object('name', 'Income tax by fiscal year', 'columns', '[{"title": "Fiscal year", "type": "TEXT"}, {"title": "Up to", "type": "DATE"}, {"title": "Profit before income tax", "type": "MONEY"}, {"title": "Rate in percent", "type": "DECIMAL"}, {"title": "How it is counted", "type": "TEXT"}, {"title": "Income tax", "type": "MONEY"}, {"title": "In the books", "type": "MONEY"}, {"title": "Not in the books yet", "type": "MONEY"}, {"title": "Due", "type": "DATE"}]'::jsonb, 'rows', v_rows)));
END
$fn$;

CREATE FUNCTION public.tfai_pack_owner(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE q jsonb := public.tfai_pack_q(c, 'ACCOUNT_BALANCES', false); x record; b jsonb; m jsonb; v_from date := c ->> 'from'; v_to date := c ->> 'to'; v_sheet jsonb; v_rows jsonb; v_all int; v_lots jsonb; v_owes boolean; v_net bigint; v_notes jsonb := '[]';
BEGIN
  SELECT y.* INTO x FROM public.tfai_rpt_ask(p_company, q || public.tfai_pack_year_of(c)) y;
  b := public.tfai_rpt_build(p_company, x.o); m := public.tfai_rpt_sums(p_company, x.o);
  v_sheet := jsonb_set(b #> '{sheets,0}', '{rows}', (SELECT coalesce(jsonb_agg(z.value ORDER BY z.n), '[]') FROM jsonb_array_elements(b #> '{sheets,0,rows}') WITH ORDINALITY z (value, n) JOIN public.tfai_rpt_accounts(p_company, v_to) a ON z.value ->> 'k' = 'A:' || a.id WHERE a.special = 'PERSON' AND a.purpose IS DISTINCT FROM 'STAFF'));
  SELECT coalesce(sum((m #>> ARRAY['A:' || a.id, 'close', '0'])::bigint), 0)::bigint, coalesce(bool_or((m #>> ARRAY['A:' || a.id, 'close', '0'])::bigint > 0), false) INTO v_net, v_owes FROM public.tfai_rpt_accounts(p_company, v_to) a WHERE a.special = 'PERSON' AND a.purpose IS DISTINCT FROM 'STAFF';
  WITH a AS MATERIALIZED (SELECT y.id, y.name, y.names, CASE WHEN y.grp IN ('ASSET', 'EXPENSE') THEN 1 ELSE -1 END AS s, coalesce((m #>> ARRAY['A:' || y.id, 'open', '0'])::bigint, 0) AS opening FROM public.tfai_rpt_accounts(p_company, v_to) y WHERE y.special = 'PERSON' AND y.purpose IS DISTINCT FROM 'STAFF'),
  l AS (SELECT a.name, a.names, a.s, o.day, o.says, o.party, o.entry_no, o.ref, o.amount, a.opening + sum(o.amount) OVER (PARTITION BY a.id ORDER BY o.day, o.entry_no NULLS FIRST, o.line_no) AS after, row_number() OVER (ORDER BY o.day DESC, o.entry_no DESC NULLS LAST, o.line_no DESC, a.id) AS no
          FROM a JOIN public.tfai_rpt_own(p_company, v_from, v_to, ARRAY(SELECT a.id FROM a)) o ON o.account_id = a.id WHERE o.kind <> 'OPENING')
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', jsonb_build_array(l.day, l.entry_no, l.name, l.says, l.party, CASE WHEN l.amount > 0 THEN l.amount END, CASE WHEN l.amount < 0 THEN -l.amount END, (l.s * l.after)::bigint), 'n', l.names,
      'l', jsonb_build_array(NULL, e.l, NULL, NULL, NULL, CASE WHEN l.amount > 0 THEN e.l END, CASE WHEN l.amount < 0 THEN e.l END, NULL)) ORDER BY l.no DESC) FILTER (WHERE l.no <= 200), '[]'), count(*) INTO v_rows, v_all
    FROM l CROSS JOIN LATERAL (SELECT CASE WHEN l.entry_no IS NOT NULL THEN jsonb_build_object('e', l.entry_no) ELSE jsonb_build_object('a', 'A') END AS l) e;
  IF v_all > 200 THEN v_notes := v_notes || jsonb_build_array('The newest 200 of ' || v_all || ' movements are shown. All stand in the account transactions.'); END IF;
  IF v_owes THEN
    SELECT jsonb_agg(jsonb_build_object('c', jsonb_build_array(g.content ->> 'name', o.advanced, o.amount, o.open_minor, o.due), 'd', true, 'l', '[null, null, null, null, null]'::jsonb) ORDER BY lower(g.content ->> 'name'), g.item_id, o.advanced) INTO v_lots
      FROM public.tfai_register_now(p_company, 'SHAREHOLDER') g CROSS JOIN LATERAL public.tfai_register_lots(p_company, g.item_id, v_to) o WHERE o.open_minor > 0;
    v_notes := v_notes || '["Money that a person owes has a day to repay: one year after the end of the tax year of the advance (Income Tax Act, subsection 15(2.6)). The oldest amount counts as repaid first. The CPA confirms the order, the exceptions and what is included in income; this report concludes nothing."]'
      || CASE WHEN v_lots IS NULL THEN '["A person owes the company. The days to repay are shown when the shareholder stands in the registers with this account."]'::jsonb ELSE '[]' END;
  END IF;
  RETURN jsonb_build_object('lead', jsonb_build_object('says', CASE WHEN v_net > 0 THEN 'The owners owe the company' ELSE 'The company owes the owners' END, 'type', 'MONEY', 'value', abs(v_net)), 'notes', v_notes, 'checks', b -> 'checks', 'asks', jsonb_build_object('A', q),
    'sheets', jsonb_build_array(public.tfai_pack_embed('A', v_sheet) || '{"name": "Accounts of the owners"}',
      jsonb_build_object('name', 'Movements', 'columns', '[{"title": "Day", "type": "DATE"}, {"title": "Number", "type": "INT"}, {"title": "Account", "type": "TEXT", "d": true}, {"title": "Description", "type": "TEXT", "d": true}, {"title": "Name", "type": "TEXT", "d": true}, {"title": "Debit", "type": "MONEY"}, {"title": "Credit", "type": "MONEY"}, {"title": "Balance", "type": "MONEY"}]'::jsonb, 'rows', v_rows))
      || CASE WHEN v_lots IS NOT NULL THEN jsonb_build_array(jsonb_build_object('name', 'Open advances', 'columns', '[{"title": "Name", "type": "TEXT", "d": true}, {"title": "Advanced on", "type": "DATE"}, {"title": "Amount", "type": "MONEY"}, {"title": "Open", "type": "MONEY"}, {"title": "To be repaid by", "type": "DATE"}]'::jsonb, 'rows', v_lots)) ELSE '[]' END);
END
$fn$;

CREATE FUNCTION public.tfai_pack_odd(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_from date := c ->> 'from'; v_to date := c ->> 'to'; m jsonb; v_rows jsonb; v_all int; v_sign jsonb;
BEGIN
  WITH e AS MATERIALIZED (SELECT e.entry_no, e.entry_date AS day, e.kind, e.origin, e.description, e.total_minor, (SELECT max(l.party) FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.entry_id = e.id) AS party
      FROM public.tfai_entry e WHERE e.company_id = p_company AND e.state = 'POSTED' AND e.entry_date BETWEEN v_from - 10 AND v_to AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)),
  p AS (SELECT q.*, lag(q.entry_no) OVER w AS other, lag(q.day) OVER w AS other_day FROM (SELECT e.*, CASE WHEN e.kind IN ('BILL', 'COST') THEN 'OUT' ELSE e.kind END AS side FROM e WHERE e.kind IN ('BILL', 'COST', 'PAYMENT', 'INCOME')) q WINDOW w AS (PARTITION BY q.side, q.total_minor, lower(coalesce(q.party, q.description)) ORDER BY q.day, q.entry_no)),
  f AS (SELECT 1 AS n, 'Two entries of the same kind with the same name and the same amount within ten days' AS rule, p.day, p.entry_no, p.other, p.description, p.party, p.total_minor FROM p WHERE p.day >= v_from AND p.day - p.other_day <= 10
        UNION ALL SELECT 2, 'A journal entry of a person on a Saturday or Sunday', e.day, e.entry_no, NULL, e.description, e.party, e.total_minor FROM e WHERE e.day >= v_from AND e.kind = 'JOURNAL' AND e.origin = 'PERSON' AND extract(isodow FROM e.day) IN (6, 7)
        UNION ALL SELECT 3, 'Full thousands entered by hand, without a bank line and without an invoice or receipt', e.day, e.entry_no, NULL, e.description, e.party, e.total_minor FROM e WHERE e.day >= v_from AND e.kind IN ('JOURNAL', 'COST', 'INCOME') AND e.origin = 'PERSON' AND e.total_minor >= 100000 AND e.total_minor % 100000 = 0
                     AND NOT EXISTS (SELECT 1 FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.entry_no = e.entry_no)),
  g AS (SELECT f.*, row_number() OVER (ORDER BY f.day DESC, f.entry_no DESC, f.n) AS no FROM f)
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', jsonb_build_array(g.rule, g.day, g.entry_no, g.other, g.description, g.party, g.total_minor), 'l', jsonb_build_array(NULL, NULL, jsonb_build_object('e', g.entry_no), CASE WHEN g.other IS NOT NULL THEN jsonb_build_object('e', g.other) END, NULL, NULL, jsonb_build_object('e', g.entry_no))) ORDER BY g.no) FILTER (WHERE g.no <= 200), '[]'), count(*) INTO v_rows, v_all FROM g;
  -- an account whose balance stands on the other side. Not for taxes and accounts that go both ways, nor for what lowers another account
  m := public.tfai_rpt_sums(p_company, jsonb_build_object('report', 'ACCOUNT_BALANCES', 'from', v_from, 'to', v_to, 'basis', 'INVOICE', 'view', 'ALL'));
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('n', q.names)) || jsonb_build_object('d', true, 'c', jsonb_build_array('The balance stands on the unusual side', q.code, q.name, -abs(q.v)), 'l', jsonb_build_array(NULL, NULL, NULL, public.tfai_pack_link('A', 'A:' || q.id, 'close'))) ORDER BY q.code NULLS LAST, lower(q.name), q.id), '[]') INTO v_sign
    FROM (SELECT a.*, (m #>> ARRAY['A:' || a.id, 'close', '0'])::bigint AS v FROM public.tfai_rpt_accounts(p_company, v_to) a) q
   WHERE CASE WHEN q.grp IN ('ASSET', 'EXPENSE') THEN q.v < 0 WHEN q.grp IN ('LIABILITY', 'INCOME') THEN q.v > 0 ELSE false END AND coalesce(q.special, '') NOT IN ('TAX', 'CLARIFY') AND coalesce(q.purpose, '') NOT IN ('DISCOUNT', 'EXCHANGE', 'INVEST_GAIN', 'INCOME_TAX_OWED') AND coalesce(q.code, '') <> '1061'
     AND NOT (q.grp = 'ASSET' AND q.code BETWEEN '1600' AND '2589' AND q.name ~* '(depreciation|amorti[sz]ation|accumulated)');
  RETURN jsonb_build_object('lead', jsonb_build_object('says', 'Entries and accounts to look at', 'type', 'INT', 'value', v_all + jsonb_array_length(v_sign)), 'counts', jsonb_build_array(v_all, v_all + jsonb_array_length(v_sign)),
    'notes', CASE WHEN v_all > 200 THEN jsonb_build_array('The newest 200 of ' || v_all || ' entries are shown.') ELSE '[]' END, 'asks', jsonb_build_object('A', public.tfai_pack_q(c, 'ACCOUNT_BALANCES', false)),
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Unusual entries', 'columns', '[{"title": "Rule", "type": "TEXT"}, {"title": "Day", "type": "DATE"}, {"title": "Number", "type": "INT"}, {"title": "Other entry", "type": "INT"}, {"title": "Description", "type": "TEXT", "d": true}, {"title": "Name", "type": "TEXT", "d": true}, {"title": "Amount", "type": "MONEY"}]'::jsonb, 'rows', v_rows),
      jsonb_build_object('name', 'Accounts with an unusual sign', 'columns', '[{"title": "Rule", "type": "TEXT"}, {"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT", "d": true}, {"title": "Balance", "type": "MONEY"}]'::jsonb, 'rows', v_sign)));
END
$fn$;

-- one part with its title, its notes once each, and the seal of its figures
CREATE FUNCTION public.tfai_pack_build(p_company uuid, c jsonb, p_part text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b jsonb; k record;
BEGIN
  SELECT x.* INTO k FROM public.tfai_pack_parts() x WHERE x.part = p_part;
  b := CASE k.part WHEN 'YEAR' THEN public.tfai_pack_year(p_company, c) WHEN 'MONTHS' THEN public.tfai_pack_month(p_company, c) WHEN 'COSTS' THEN public.tfai_pack_costs(p_company, c) WHEN 'CUSTOMERS' THEN public.tfai_pack_customers(p_company, c) WHEN 'CASH' THEN public.tfai_pack_cash(p_company, c)
         WHEN 'OPEN' THEN public.tfai_pack_open(p_company, c) WHEN 'TAX' THEN public.tfai_pack_tax(p_company, c) WHEN 'OWNER' THEN public.tfai_pack_owner(p_company, c) ELSE public.tfai_pack_odd(p_company, c) END;
  RETURN jsonb_build_object('part', k.part, 'title', k.title, 'says', k.says, 'asks', '{}'::jsonb, 'counts', '[]'::jsonb) || CASE WHEN b -> 'lead' = 'null'::jsonb THEN b - 'lead' ELSE b END
    || jsonb_build_object('sheets', coalesce(b -> 'sheets', '[]'), 'notes', (SELECT coalesce(jsonb_agg(z.v ORDER BY z.n), '[]') FROM (SELECT y.value AS v, min(y.n) AS n FROM jsonb_array_elements(coalesce(b -> 'notes', '[]')) WITH ORDINALITY y (value, n) GROUP BY y.value) z),
      'checks', (SELECT coalesce(jsonb_agg(z.v ORDER BY (z.v ->> 'ok')::boolean, z.n), '[]') FROM (SELECT y.value AS v, min(y.n) AS n FROM jsonb_array_elements(coalesce(b -> 'checks', '[]')) WITH ORDINALITY y (value, n) GROUP BY y.value) z),
      'seal', encode(sha256(convert_to((SELECT coalesce(jsonb_agg(r.value -> 'c' ORDER BY s.n, r.n), '[]') FROM jsonb_array_elements(coalesce(b -> 'sheets', '[]')) WITH ORDINALITY s (value, n) CROSS JOIN LATERAL jsonb_array_elements(s.value -> 'rows') WITH ORDINALITY r (value, n))::text, 'UTF8')), 'hex'));
END
$fn$;

-- ---- the sentences
-- The first number of a sentence that is in no figure of the part, or NULL. Names of the part are taken out first; a day or a month must be one of the report; an amount counts to the cent or, from 100.00 on, in whole dollars; a percentage must stand in the part;
-- a number in words is refused, because nobody can look it up. Only numbers are checked: whether the sentence is true is read by the person who releases it (known limit)
CREATE FUNCTION public.tfai_pack_number(c jsonb, b jsonb, p_text text) RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  t text := lower(normalize(regexp_replace(p_text, '[，、；]', ' ; ', 'g'), NFKC));
  v_all text := (c - 'period_id')::text || (b -> 'sheets')::text || (b -> 'notes')::text;
  v_month constant text := '(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';
  v_days text[] := ARRAY(SELECT DISTINCT r.x[1] FROM regexp_matches(v_all, '(\d{4}-\d\d-\d\d)', 'g') r (x));
  v_months text[] := ARRAY(SELECT left(d.d, 7) FROM unnest(v_days) d (d) UNION SELECT left(m.lo::text, 7) FROM public.tfai_pack_months(c) m);
  v_money numeric[]; v_pct numeric[]; v_int numeric[]; p record; x text[]; s text; yr text; mo text; da text; v numeric; i int; v_ok boolean;
BEGIN
  SELECT coalesce(array_agg(abs(q.v)) FILTER (WHERE q.type = 'MONEY'), '{}'), coalesce(array_agg(abs(q.v)) FILTER (WHERE q.type = 'DECIMAL'), '{}'), coalesce(array_agg(abs(q.v)) FILTER (WHERE q.type = 'INT'), '{}') INTO v_money, v_pct, v_int FROM (
    SELECT k.value ->> 'type' AS type, (r.value -> 'c' ->> (k.n - 1)::int)::numeric AS v FROM jsonb_array_elements(b -> 'sheets') a CROSS JOIN LATERAL jsonb_array_elements(a.value -> 'columns') WITH ORDINALITY k (value, n) CROSS JOIN LATERAL jsonb_array_elements(a.value -> 'rows') r WHERE k.value ->> 'type' IN ('MONEY', 'DECIMAL', 'INT')
    UNION ALL SELECT b #>> '{lead,type}', (b #>> '{lead,value}')::numeric WHERE b ? 'lead'
    UNION ALL SELECT 'MONEY', z.v::numeric FROM jsonb_array_elements(b -> 'checks') y CROSS JOIN LATERAL (VALUES (y.value ->> 'a'), (y.value ->> 'b')) z (v)
    UNION ALL SELECT 'INT', z.value::numeric FROM jsonb_array_elements_text(b -> 'counts') z
    UNION ALL SELECT 'INT', count(*) FILTER (WHERE NOT r.value ? 'm') FROM jsonb_array_elements(b -> 'sheets') WITH ORDINALITY a (value, n) CROSS JOIN LATERAL jsonb_array_elements(a.value -> 'rows') r GROUP BY a.n) q WHERE q.v IS NOT NULL;
  -- names that hold digits, and the words of a name that do, as the number of a bill
  FOR s IN SELECT y.s FROM (SELECT DISTINCT lower(normalize(r.value -> 'c' ->> (k.n - 1)::int, NFKC)) AS s FROM jsonb_array_elements(b -> 'sheets') a CROSS JOIN LATERAL jsonb_array_elements(a.value -> 'columns') WITH ORDINALITY k (value, n) CROSS JOIN LATERAL jsonb_array_elements(a.value -> 'rows') r WHERE k.value ->> 'type' = 'TEXT') q
              CROSS JOIN LATERAL (SELECT q.s UNION ALL SELECT x.w FROM regexp_split_to_table(q.s, '\s+') x (w) WHERE x.w ~ '[[:alpha:]]') y
            WHERE length(y.s) >= 3 AND y.s ~ '\d' AND y.s ~ '[^-0-9 .,/]' GROUP BY y.s ORDER BY length(y.s) DESC, y.s LOOP t := replace(t, s, ' '); END LOOP;
  IF c ->> 'span' ~ '^Q' THEN t := regexp_replace(t, '\m' || lower(c ->> 'span') || '\M', ' ', 'g'); END IF;
  t := regexp_replace(t, '\mt[2345]a?\M', ' ', 'g');  -- the names of forms
  -- days and months
  FOR p IN SELECT q.* FROM (VALUES (1, '(\d{4})-(\d{1,2})-(\d{1,2})(?!\d)', 'ymd'), (2, '(\d{4}) ?年 ?(\d{1,2}) ?月 ?(\d{1,2}) ?[日号號]', 'ymd'), (3, '\m' || v_month || '\.? (\d{1,2})(?:st|nd|rd|th)?,? (\d{4})\M', 'mdy'), (4, '\m(\d{1,2})(?:st|nd|rd|th)? ' || v_month || '\.?,? (\d{4})\M', 'dmy'),
      (5, '(\d{4})-(\d{2})(?![-\d])', 'ym'), (6, '(\d{4}) ?年 ?(\d{1,2}) ?月', 'ym'), (7, '\m' || v_month || '\.?,? (\d{4})\M(?![,.]?\d)', 'my'), (8, '\m' || v_month || '\.? (\d{1,2})(?:st|nd|rd|th)?\M(?![,.]?\d)', 'md'), (9, '\m(\d{1,2})(?:st|nd|rd|th)? ' || v_month || '\M', 'dm'), (10, '(\d{1,2}) ?月 ?(\d{1,2}) ?[日号號]', 'md'), (11, '(\d{1,2}) ?月', 'm')) q (n, re, parts) ORDER BY q.n LOOP
    LOOP
      x := regexp_match(t, p.re); EXIT WHEN x IS NULL;
      FOR i IN 1 .. length(p.parts) LOOP
        IF substr(p.parts, i, 1) = 'y' THEN yr := x[i]; ELSIF substr(p.parts, i, 1) = 'd' THEN da := lpad(x[i], 2, '0');
        ELSE mo := lpad(CASE WHEN x[i] ~ '^\d' THEN x[i] ELSE ((strpos('janfebmaraprmayjunjulaugsepoctnovdec', left(x[i], 3)) + 2) / 3)::text END, 2, '0'); END IF;
      END LOOP;
      v_ok := CASE WHEN p.parts IN ('ymd', 'mdy', 'dmy') THEN (yr || '-' || mo || '-' || da) = ANY (v_days) WHEN p.parts IN ('ym', 'my') THEN (yr || '-' || mo) = ANY (v_months) WHEN p.parts IN ('md', 'dm') THEN EXISTS (SELECT 1 FROM unnest(v_days) d (d) WHERE right(d.d, 5) = mo || '-' || da) ELSE EXISTS (SELECT 1 FROM unnest(v_months) d (d) WHERE right(d.d, 2) = mo) END;
      IF NOT v_ok THEN RETURN btrim(regexp_substr(t, p.re)); END IF;
      t := regexp_replace(t, p.re, ' ');
    END LOOP;
  END LOOP;
  -- numbers in words
  s := regexp_substr(t, '\m(two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundreds?|thousands?|millions?|billions?|dozens?|half|halves|halved|twice|double[sd]?|doubling|triple[sd]?|(a|one|two) thirds?|(a|three) quarters? of)\M');
  IF s IS NOT NULL THEN RETURN s; END IF;
  t := regexp_replace(t, '百分之 ?(\d[\d,]*(?:\.\d+)?)', '\1%', 'g');
  s := regexp_substr(regexp_replace(t, '(第[一二三四]季度|[一二三四五六七八九十]+月|两者|兩者|十分|万一|萬一|一[千万]?般)', ' ', 'g'), '(百分之[零一二三四五六七八九十百点點]+|一?[二三四五六七八九十百千万萬亿億半倍两兩]+)');
  IF s IS NOT NULL THEN RETURN s; END IF;
  -- the other numbers
  FOR x IN SELECT regexp_matches(t, '(\.?\d[\d,]*(?:\.\d+)?)(\s?%|\s?percent\M|\s?per cent\M|[a-z]+)?', 'g') LOOP
    v := replace(x[1], ',', '')::numeric; s := btrim(coalesce(x[2], ''));
    IF s ~ '^(%|percent|per cent)$' THEN v_ok := v = ANY (v_pct) OR v IN (SELECT round(d.d) FROM unnest(v_pct) d (d));
    ELSIF s <> '' THEN v_ok := false;
    ELSE v_ok := v * 100 = ANY (v_money) OR (x[1] !~ '\.' AND (v = ANY (v_int) OR v IN (SELECT round(d.d / 100) FROM unnest(v_money) d (d) WHERE d.d >= 10000) OR (x[1] ~ '^\d{4}$' AND EXISTS (SELECT 1 FROM unnest(v_days) d (d) WHERE left(d.d, 4) = x[1])))); END IF;
    IF NOT v_ok THEN RETURN x[1] || coalesce(x[2], ''); END IF;
  END LOOP;
  RETURN NULL;
END
$fn$;
-- what is wrong with a sentence, in words (F-521)
CREATE FUNCTION public.tfai_pack_fault(c jsonb, b jsonb, p_text text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN length(p_text) > 300 THEN 'At most 300 characters; ' || length(p_text) || ' were typed.' WHEN public.tfai_text_has_sin(p_text) THEN 'A social insurance number does not belong here.'
              ELSE (SELECT 'The number ' || x.v || ' is in no figure of this part.' FROM public.tfai_pack_number(c, b, p_text) x (v) WHERE x.v IS NOT NULL) END
$fn$;
CREATE FUNCTION public.tfai_pack_text_now(p_company uuid, c jsonb, p_part text) RETURNS public.tfai_pack_text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x FROM public.tfai_pack_text x WHERE x.company_id = p_company AND x.period_id = (c ->> 'period_id')::uuid AND x.span = c ->> 'span' AND x.part = p_part ORDER BY x.version_no DESC LIMIT 1
$fn$;
-- The sentences of a part with the figures of today: a sentence that no longer agrees with them says why. `stale`: a figure has changed since they were written
CREATE FUNCTION public.tfai_pack_text_json(p_company uuid, c jsonb, b jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x public.tfai_pack_text := public.tfai_pack_text_now(p_company, c, b ->> 'part');
BEGIN
  IF x.version_no IS NULL THEN RETURN '{"version_no": 0, "sentences": []}'; END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('version_no', x.version_no, 'state', x.state, 'origin', x.origin, 'refused', nullif(x.refused, 0), 'by', public.tfai_person_name(x.set_by_id), 'at', x.set_at, 'stale', CASE WHEN x.figures_sha256 <> b ->> 'seal' THEN true END,
    'sentences', (SELECT coalesce(jsonb_agg(jsonb_build_object('says', z.value, 'fault', public.tfai_pack_fault(c, b, z.value)) ORDER BY z.n), '[]') FROM jsonb_array_elements_text(x.sentences) WITH ORDINALITY z (value, n))));
END
$fn$;

-- ---- the file
CREATE FUNCTION public.tfai_pack_spec(p_company uuid, c jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE k record; b jsonb; t jsonb; s jsonb; v_sheets jsonb := '[]'; v_notes jsonb := '[]'; v_checks jsonb := '[]'; v_trace jsonb := '[]'; v_words jsonb := '[]'; v_says text := (c ->> 'from') || ' to ' || (c ->> 'to');
BEGIN
  FOR k IN SELECT x.* FROM public.tfai_pack_parts() x ORDER BY x.n LOOP
    b := public.tfai_pack_build(p_company, c, k.part); t := public.tfai_pack_text_json(p_company, c, b);
    v_sheets := v_sheets || (SELECT coalesce(jsonb_agg(jsonb_build_object('name', z.value -> 'name', 'columns', (SELECT jsonb_agg(y.value - 'd' ORDER BY y.n) FROM jsonb_array_elements(z.value -> 'columns') WITH ORDINALITY y (value, n)), 'rows', (SELECT jsonb_agg(r.value -> 'c' ORDER BY r.n) FROM jsonb_array_elements(z.value -> 'rows') WITH ORDINALITY r (value, n)),
          'marks', (SELECT jsonb_agg(coalesce(r.value ->> 'm', '') ORDER BY r.n) FROM jsonb_array_elements(z.value -> 'rows') WITH ORDINALITY r (value, n))) ORDER BY z.n), '[]') FROM jsonb_array_elements(b -> 'sheets') WITH ORDINALITY z (value, n) WHERE z.value -> 'rows' <> '[]'::jsonb);
    v_notes := v_notes || (SELECT coalesce(jsonb_agg(k.title || ': ' || z.value ORDER BY z.n), '[]') FROM jsonb_array_elements_text(b -> 'notes') WITH ORDINALITY z (value, n))
      || CASE WHEN NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'sheets') z WHERE z.value -> 'rows' <> '[]'::jsonb) THEN jsonb_build_array(k.title || ': there is nothing to show.') ELSE '[]' END;
    v_checks := v_checks || (b -> 'checks');
    IF t ->> 'state' = 'RELEASED' THEN
      v_words := v_words || (SELECT coalesce(jsonb_agg(jsonb_build_array(k.title, z.value ->> 'says', CASE t ->> 'origin' WHEN 'AI' THEN 'AI' ELSE 'A person' END) ORDER BY z.n), '[]') FROM jsonb_array_elements(t -> 'sentences') WITH ORDINALITY z (value, n) WHERE NOT z.value ? 'fault');
    END IF;
    v_trace := v_trace || jsonb_build_array(jsonb_build_object('figure', k.title, 'sources', 'The entries of the books, ' || v_says, 'rule', k.rule));
  END LOOP;
  IF v_words <> '[]'::jsonb THEN v_sheets := v_sheets || jsonb_build_array(jsonb_build_object('name', 'Comments', 'columns', '[{"title": "Part", "type": "TEXT"}, {"title": "Comment", "type": "TEXT"}, {"title": "Written by", "type": "TEXT"}]'::jsonb, 'rows', v_words, 'marks', (SELECT jsonb_agg(''::text) FROM jsonb_array_elements(v_words)))); END IF;
  s := jsonb_build_object('title', 'Internal reports', 'layout', 'REPORT', 'lines', '[]'::jsonb, 'notes', v_notes, 'checks', (SELECT coalesce(jsonb_agg(z.v ORDER BY (z.v ->> 'ok')::boolean, z.n), '[]') FROM (SELECT y.value AS v, min(y.n) AS n FROM jsonb_array_elements(v_checks) WITH ORDINALITY y (value, n) GROUP BY y.value) z),
    'head', jsonb_build_array(jsonb_build_array('Company', (SELECT x.legal_name FROM public.tfai_company x WHERE x.id = p_company)), jsonb_build_array('Period', v_says)), 'sheets', v_sheets, 'trace', v_trace);
  RETURN jsonb_set(s, '{head}', (s -> 'head') || jsonb_build_array(jsonb_build_array('Made on', c -> 'today'))) || jsonb_build_object('seal', encode(sha256(convert_to(s::text, 'UTF8')), 'hex'));
END
$fn$;
-- a part of a year keeps one line of versions while it is running
CREATE FUNCTION public.tfai_pack_made(p_company uuid, c jsonb) RETURNS public.tfai_output LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x FROM public.tfai_output x WHERE x.company_id = p_company AND x.report = 'INTERNAL_REPORTS' AND x.variant = (c ->> 'from') || ' to ' || (c ->> 'end') AND public.tfai_output_line(x) = c ->> 'period_id' ORDER BY x.version_no DESC LIMIT 1
$fn$;

-- ---- what the page and the AI ask
CREATE FUNCTION public.tfai_internal_report_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x record; r jsonb; b jsonb; f public.tfai_output; v_part text := coalesce(nullif(p ->> 'part', ''), 'YEAR');
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_part <> 'ALL' AND NOT EXISTS (SELECT 1 FROM public.tfai_pack_parts() k WHERE k.part = v_part) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'part', 'allowed', (SELECT jsonb_agg(k.part ORDER BY k.n) FROM public.tfai_pack_parts() k) || '["ALL"]')); END IF;
  r := jsonb_build_object('today', public.tfai_today());
  IF public.tfai_held(p_company, p_user) THEN RETURN r || '{"held": true}'; END IF;  -- a user of a CPA reads what the CPA released, in the files
  SELECT y.* INTO x FROM public.tfai_pack_ask(p_company, p) y;
  r := r || jsonb_strip_nulls(jsonb_build_object('stop', x.stop)) || jsonb_build_object('form', (x.c - '{period_id,first,today}'::text[]) || jsonb_build_object('part', v_part), 'faults', x.faults,
    'parts', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('part', k.part, 'title', k.title, 'says', k.says, 'text', CASE WHEN x.c ? 'period_id' THEN (public.tfai_pack_text_now(p_company, x.c, k.part)).state END)) ORDER BY k.n) FROM public.tfai_pack_parts() k));
  IF x.faults <> '[]'::jsonb OR x.stop IS NOT NULL THEN RETURN r; END IF;
  f := public.tfai_pack_made(p_company, x.c);
  IF f.id IS NOT NULL THEN r := r || jsonb_build_object('made', public.tfai_output_json(f)); END IF;
  IF v_part = 'ALL' THEN
    RETURN r || jsonb_build_object('reports', (SELECT jsonb_agg(q.b || jsonb_build_object('text', public.tfai_pack_text_json(p_company, x.c, q.b)) ORDER BY q.n) FROM (SELECT k.n, public.tfai_pack_build(p_company, x.c, k.part) AS b FROM public.tfai_pack_parts() k OFFSET 0) q));
  END IF;
  b := public.tfai_pack_build(p_company, x.c, v_part);
  RETURN r || jsonb_build_object('report', b || jsonb_build_object('text', public.tfai_pack_text_json(p_company, x.c, b)));
END
$fn$;

CREATE FUNCTION public.tfai_internal_report_make_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x record; s jsonb; f public.tfai_output; v_same boolean := false;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT y.* INTO x FROM public.tfai_pack_ask(p_company, p) y;
  IF x.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', x.faults)); END IF;
  IF x.stop IS NOT NULL THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  s := public.tfai_pack_spec(p_company, x.c); f := public.tfai_pack_made(p_company, x.c);
  IF f.id IS NOT NULL AND f.state IN ('REQUESTED', 'WRITTEN') AND f.spec ->> 'seal' = s ->> 'seal' AND NOT public.tfai_output_outdated(f) THEN v_same := true;
  ELSE f := public.tfai_output_order(p_company, p_user, 'INTERNAL_REPORTS', left(x.c ->> 'end', 4)::int, (x.c ->> 'from') || ' to ' || (x.c ->> 'end'), s, (x.c ->> 'period_id')::uuid); END IF;
  RETURN public.tfai_output_json(f) || jsonb_build_object('unchanged', v_same, 'blocked', (public.tfai_desk_home(p_company)).code);
END
$fn$;

-- WRITE: new sentences as a draft; what an AI got wrong is left out and counted. CHANGE, RELEASE, WITHDRAW: a person on the website. A released text is withdrawn by a person before an AI writes another
CREATE FUNCTION public.tfai_internal_report_text_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_action text := p ->> 'action'; v_part text := p ->> 'part'; v_ai boolean := public.tfai_call_kind() IS DISTINCT FROM 'APP';
  x record; b jsonb; t public.tfai_pack_text; v_says jsonb; v_good jsonb := '[]'; v_faults jsonb := '[]'; v_bad int := 0; s record; v_fault text; n public.tfai_pack_text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_action IS NULL OR v_action NOT IN ('WRITE', 'CHANGE', 'RELEASE', 'WITHDRAW') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["WRITE", "CHANGE", "RELEASE", "WITHDRAW"]}'); END IF;
  IF v_part IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_pack_parts() k WHERE k.part = v_part) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'part', 'allowed', (SELECT jsonb_agg(k.part ORDER BY k.n) FROM public.tfai_pack_parts() k))); END IF;
  IF v_action <> 'WRITE' THEN
    PERFORM public.tfai_web_only();
    IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  SELECT y.* INTO x FROM public.tfai_pack_ask(p_company, p) y;
  IF x.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', x.faults)); END IF;
  IF x.stop IS NOT NULL THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-output:' || p_company, 0));
  t := public.tfai_pack_text_now(p_company, x.c, v_part);
  IF public.tfai_int_field(p, 'version_no', 0, 1000000) <> coalesce(t.version_no, 0) OR (v_action = 'WRITE' AND t.state = 'RELEASED') OR (v_action = 'WITHDRAW' AND coalesce(t.state, 'WITHDRAWN') = 'WITHDRAWN') THEN
    PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', coalesce(t.version_no, 0), 'state', coalesce(t.state, 'NEW')));
  END IF;
  b := public.tfai_pack_build(p_company, x.c, v_part);
  IF v_action = 'WITHDRAW' THEN v_good := t.sentences;
  ELSE
    IF p ? 'sentences' THEN
      IF jsonb_typeof(p -> 'sentences') <> 'array' OR jsonb_array_length(p -> 'sentences') > 20 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'sentences') z WHERE jsonb_typeof(z.value) <> 'string') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "sentences"}'); END IF;
      v_says := p -> 'sentences';
    ELSIF v_action = 'RELEASE' AND t.version_no IS NOT NULL THEN v_says := t.sentences;
    ELSE PERFORM public.tfai_refuse('E-INPUT', '{"field": "sentences"}'); END IF;
    FOR s IN SELECT z.n, public.tfai_clean_line(z.value) AS says FROM jsonb_array_elements_text(v_says) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
      CONTINUE WHEN coalesce(s.says, '') = '';
      v_fault := CASE WHEN jsonb_array_length(v_good) = 5 THEN 'At most five sentences.' ELSE public.tfai_pack_fault(x.c, b, s.says) END;
      IF v_fault IS NULL THEN v_good := v_good || to_jsonb(s.says); ELSIF v_ai THEN v_bad := v_bad + 1; ELSE v_faults := v_faults || public.tfai_trade_fault('sentences_' || s.n, 'F-521', v_fault); END IF;
    END LOOP;
    IF v_good = '[]'::jsonb AND v_bad = 0 AND v_faults = '[]'::jsonb THEN v_faults := public.tfai_trade_fault('sentences_1', 'F-521', 'Write at least one sentence.'); END IF;
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
  END IF;
  n.origin := CASE WHEN v_action <> 'WRITE' AND v_good = t.sentences THEN t.origin WHEN v_ai THEN 'AI' ELSE 'PERSON' END; n.state := CASE v_action WHEN 'RELEASE' THEN 'RELEASED' WHEN 'WITHDRAW' THEN 'WITHDRAWN' ELSE 'DRAFT' END;
  IF t.version_no IS NOT NULL AND (t.sentences, t.state, t.origin, t.refused, t.figures_sha256) = (v_good, n.state, n.origin, v_bad, b ->> 'seal') THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'part', v_part, 'text', public.tfai_pack_text_json(p_company, x.c, b)); END IF;
  INSERT INTO public.tfai_pack_text (company_id, period_id, span, part, version_no, origin, state, sentences, refused, figures_sha256, set_by_id, set_at)
    VALUES (p_company, (x.c ->> 'period_id')::uuid, x.c ->> 'span', v_part, coalesce(t.version_no, 0) + 1, n.origin, n.state, v_good, least(v_bad, 20), b ->> 'seal', p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'INTERNAL_REPORT_' || v_action, 'internal_report:' || (x.c ->> 'period_id') || ':' || (x.c ->> 'span') || ':' || v_part, jsonb_build_object('version_no', coalesce(t.version_no, 0) + 1, 'sentences', jsonb_array_length(v_good), 'refused', v_bad));
  RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action, 'part', v_part, 'text', public.tfai_pack_text_json(p_company, x.c, b));
END
$fn$;

CREATE FUNCTION public.tfai_tool_internal_report(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_internal_report_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END
$fn$;
CREATE FUNCTION public.tfai_tool_internal_report_make(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_internal_report_make_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END
$fn$;
CREATE FUNCTION public.tfai_tool_internal_report_text(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_internal_report_text_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END
$fn$;

-- ---- what was there before
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_output_kinds()', $a$    ('DIVIDEND_RESOLUTION', '', 'Dividend resolution draft', '50-Corp-Reports/YYYY', '{PDF}', 'EVENT', '')$a$, $a$    ('DIVIDEND_RESOLUTION', '', 'Dividend resolution draft', '50-Corp-Reports/YYYY', '{PDF}', 'EVENT', ''),
    ('INTERNAL_REPORTS', '', 'Internal reports', '50-Corp-Reports/YYYY', '{PDF}', 'EVENT', '')$a$],
    ['public.tfai_call_entry_app(jsonb,text,text)', $a$'dividend_do'$a$, $a$'dividend_do', 'internal_report', 'internal_report_make', 'internal_report_text'$a$],
    -- the last work of the AI for a year that has ended: the comments of its internal reports. The part YEAR is written last, so its text ends the work
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)', $a$    UNION ALL SELECT k.step, k.what, k.id, k.name FROM public.tfai_paper_steps(p_company, per) k),$a$, $a$    UNION ALL SELECT k.step, k.what, k.id, k.name FROM public.tfai_paper_steps(p_company, per) k
    UNION ALL SELECT 10, 'COMMENT', per.id::text, per.year_name WHERE per.end_date < public.tfai_today() AND public.tfai_year_locked(p_company, per.end_date) IS NULL AND EXISTS (SELECT 1 FROM public.tfai_book b WHERE b.company_id = p_company AND b.period_id = per.id AND b.source = 'OWN')
       AND EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id AND e.state = 'POSTED')
       AND NOT EXISTS (SELECT 1 FROM public.tfai_pack_text t WHERE t.company_id = p_company AND t.period_id = per.id AND t.span = 'YEAR' AND t.part = 'YEAR')),$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)', $a$(9, 'PAPER_MAKE', '{7,8}')),$a$, $a$(9, 'PAPER_MAKE', '{7,8}'), (10, 'REPORT_TEXT', '{7}')),$a$],
    ['public.tfai_ai_tools(text)', $a$    WHEN 'MESSAGE' THEN$a$, $a$    WHEN 'REPORT_TEXT' THEN '{internal_report,internal_report_text}'
    WHEN 'MESSAGE' THEN$a$],
    ['public.tfai_ai_step(jsonb,text,jsonb)', $a$i.step = ANY ('{MESSAGE,INBOX,STATEMENTS,INVOICES,TIMESHEETS,LEDGER,PAPERS,DIFFERENCES,PAPER_LIST,PAPER_MAKE}'::text[])$a$, $a$i.step = ANY ('{MESSAGE,INBOX,STATEMENTS,INVOICES,TIMESHEETS,LEDGER,PAPERS,DIFFERENCES,PAPER_LIST,PAPER_MAKE,REPORT_TEXT}'::text[])$a$],
    ['public.tfai_ai_step(jsonb,text,jsonb)', $a$ORDER BY array_position('{MESSAGE,INBOX,STATEMENTS,INVOICES,TIMESHEETS,LEDGER,PAPERS,DIFFERENCES,PAPER_LIST,PAPER_MAKE}'::text[], i.step)$a$, $a$ORDER BY array_position('{MESSAGE,INBOX,STATEMENTS,INVOICES,TIMESHEETS,LEDGER,PAPERS,DIFFERENCES,PAPER_LIST,PAPER_MAKE,REPORT_TEXT}'::text[], i.step)$a$]];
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
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(pack_(parts|ask|q|year_of|link|embed|share|months|owed|year|month|costs|customers|cash|open|tax|owner|odd|build|number|fault|text_now|text_json|spec|made)|internal_report(_make|_text)?_do|tool_internal_report(_make|_text)?)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(internal_report(_make|_text)?_do|tool_internal_report(_make|_text)?)\(' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, while_suspended, description) VALUES
  ('internal_report', 'tfai_tool_internal_report', true, 'DENY_INTERNAL_REPORT', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,span,part}', '{"fiscal_year": {"type": "integer"}}', 'READ', 'ANY', false,
   'The internal reports of a fiscal year (span YEAR), a quarter (Q1 to Q4) or a month (M01 to M12), counted from the books. part: YEAR the year on one page, MONTHS, COSTS, CUSTOMERS, CASH with the next 90 days, OPEN open amounts, TAX tax and HST to set aside, OWNER the account of the owners, ODD unusual entries; ALL for the nine parts at once. Each part has tables, checks, notes and its sentences. Amounts are in cents.'),
  ('internal_report_make', 'tfai_tool_internal_report_make', true, 'DENY_INTERNAL_REPORT_MAKE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,span}', '{"fiscal_year": {"type": "integer"}}', 'NO', 'ANY', true,
   'Order the nine internal reports of a fiscal year, a quarter or a month as one PDF in the folder of the company reports, with the released sentences. An order that changes nothing answers with the version that is there.'),
  ('internal_report_text', 'tfai_tool_internal_report_text', true, 'DENY_INTERNAL_REPORT_TEXT', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,fiscal_year,period_end,span,part,version_no,sentences}', '{"fiscal_year": {"type": "integer"}, "version_no": {"type": "integer"}, "sentences": {"type": "array"}}', 'NO', 'ANY', false,
   'The sentences of one part of the internal reports. action WRITE: at most five sentences of at most 300 characters about the figures of the part, as a draft, with the version_no of its text (0 when there is none). Use only numbers that stand in the part, as they stand there: amounts with cents or in whole dollars, percentages of the part, its days; never calculate and never write a number in words. A sentence with any other number is left out and counted. CHANGE, RELEASE and WITHDRAW are for the user on the website.');
UPDATE public.tfai_tool SET description = replace(description, 'explain what is left. Each step', 'explain what is left, list and make the CPA papers, and write the comments of the internal reports of a year that has ended. Each step') WHERE name = 'ai_steps';
