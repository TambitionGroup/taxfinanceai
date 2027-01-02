-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the two reports of the payroll (R-182, R-198, R-270, R-271): wages and taxes, and benefits and deductions. Both add up the approved pay runs whose payday lies in the days that were asked for; nothing is calculated a second time.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the lines of wages and taxes with their box of the T4 slip, in the words of the T4 Summary
CREATE FUNCTION public.tfai_rpt_pay_lines() RETURNS TABLE (n int, key text, says text, box text, mark text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES (1, 'REGULAR', 'Regular pay', NULL::text, NULL::text), (2, 'OVERTIME', 'Overtime', NULL, NULL), (3, 'HOLIDAY', 'Public holiday pay', NULL, NULL), (4, 'BONUS', 'Bonus', NULL, NULL), (5, 'VACATION', 'Vacation pay', NULL, NULL),
    (6, 'EARLIER', 'Wages before the payroll was kept here', NULL, NULL), (7, 'BENEFIT', 'Taxable benefits that are not paid in money', NULL, NULL), (8, 'GROSS', 'Gross pay', '14', 'S'),
    (9, 'FEDERAL', 'Income tax, federal', NULL, NULL), (10, 'ONTARIO', 'Income tax, Ontario', NULL, NULL), (11, 'EXTRA', 'Additional income tax', NULL, NULL), (12, 'TAXOLD', 'Income tax before the payroll was kept here', NULL, NULL), (13, 'TAX', 'Income tax', '22', 'S'),
    (14, 'CPP', 'CPP contributions', '16', NULL), (15, 'CPP2', 'Second CPP contributions', '16A', NULL), (16, 'EI', 'EI premiums', '18', NULL), (17, 'HELD', 'Deductions', NULL, 'S'), (18, 'NET', 'Net pay', NULL, 'S'),
    (19, 'ECPP', 'CPP contributions of the employer', '27', NULL), (20, 'ECPP2', 'Second CPP contributions of the employer', '27A', NULL), (21, 'EEI', 'EI premiums of the employer', '19', NULL), (22, 'OWED', 'Total tax liability', '80', 'T')
$fn$;

-- the approved pay slips whose payday lies in the days, and the figures of the year before the payroll was kept here, where the days hold all of it
CREATE FUNCTION public.tfai_rpt_slips(p_company uuid, p_from date, p_to date)
RETURNS TABLE (employee_id uuid, code text, name text, day date, says text, period_id uuid, f jsonb, earlier boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT l.employee_id, e.code, coalesce(l.inputs #>> '{record,name}', e.code), t.pay_date, 'Pay run ' || t.start_date || ' to ' || t.end_date, t.id, l.result, false
    FROM public.tfai_pay_period t JOIN public.tfai_pay_line l ON l.company_id = t.company_id AND l.period_id = t.id AND l.state = 'FINAL' JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
   WHERE t.company_id = p_company AND t.pay_date BETWEEN p_from AND p_to
  UNION ALL
  SELECT e.id, e.code, coalesce(public.tfai_employee_at(p_company, e.id, o.until) ->> 'name', e.code), o.until, 'Figures before the payroll was kept here, until ' || o.until, NULL, o.data, true
    FROM public.tfai_employee e JOIN (SELECT DISTINCT ON (x.employee_id, x.year) x.employee_id, x.year, x.data, (x.data ->> 'until')::date AS until FROM public.tfai_pay_opening x WHERE x.company_id = p_company ORDER BY x.employee_id, x.year, x.version_no DESC) o ON o.employee_id = e.id
   WHERE e.company_id = p_company AND p_from <= make_date(o.year, 1, 1) AND p_to >= o.until
$fn$;

CREATE FUNCTION public.tfai_rpt_pay(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT x.*, (SELECT jsonb_object_agg(z.key, z.value::bigint) FROM jsonb_each_text(x.f) z WHERE z.value ~ '^-?[0-9]+$') AS r FROM public.tfai_rpt_slips(p_company, (o ->> 'from')::date, (o ->> 'to')::date) x)
  SELECT ARRAY['SUM:' || v.key, 'E' || s.employee_id || ':' || v.key], ARRAY['v'], v.a, s.day, s.says, s.name, NULL::bigint, jsonb_strip_nulls(jsonb_build_object('period_id', s.period_id, 'employee_id', s.employee_id))
    FROM s CROSS JOIN LATERAL (SELECT (s.r ->> 'gross')::bigint AS gross, coalesce((s.r ->> 'benefit')::bigint, 0) AS benefit, (s.r ->> 'tax')::bigint AS tax, (s.r ->> 'cpp')::bigint AS cpp, coalesce((s.r ->> 'cpp2')::bigint, 0) AS cpp2, (s.r ->> 'ei')::bigint AS ei,
                                      coalesce((s.r ->> 'employer_cpp')::bigint, 0) AS ecpp, coalesce((s.r ->> 'employer_cpp2')::bigint, 0) AS ecpp2, coalesce((s.r ->> 'employer_ei')::bigint, 0) AS eei) g
   CROSS JOIN LATERAL (VALUES ('REGULAR', CASE WHEN NOT s.earlier THEN (s.r ->> 'regular')::bigint END), ('OVERTIME', (s.r ->> 'overtime')::bigint), ('HOLIDAY', (s.r ->> 'holiday')::bigint + (s.r ->> 'holiday_premium')::bigint), ('BONUS', (s.r ->> 'bonus_paid')::bigint),
     ('VACATION', CASE WHEN NOT s.earlier THEN (s.r ->> 'vacation')::bigint + (s.r ->> 'vacation_payout')::bigint END), ('EARLIER', CASE WHEN s.earlier THEN g.gross END), ('BENEFIT', g.benefit), ('GROSS', g.gross + g.benefit),
     ('FEDERAL', (s.r ->> 'tax_federal')::bigint), ('ONTARIO', (s.r ->> 'tax_ontario')::bigint), ('EXTRA', g.tax - (s.r ->> 'tax_federal')::bigint - (s.r ->> 'tax_ontario')::bigint), ('TAXOLD', CASE WHEN s.earlier THEN g.tax END), ('TAX', g.tax),
     ('CPP', g.cpp), ('CPP2', g.cpp2), ('EI', g.ei), ('HELD', g.tax + g.cpp + g.cpp2 + g.ei), ('NET', (s.r ->> 'net')::bigint), ('ECPP', g.ecpp), ('ECPP2', g.ecpp2), ('EEI', g.eei), ('OWED', g.tax + g.cpp + g.cpp2 + g.ei + g.ecpp + g.ecpp2 + g.eei)) v (key, a)
   WHERE v.a <> 0
$fn$;

-- benefits and deductions: each kind of each employee, all pay runs together (v the amount, n the number of pay runs) and every payday on its own
CREATE FUNCTION public.tfai_rpt_held(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT x.*, (SELECT jsonb_object_agg(z.key, z.value::bigint) FROM jsonb_each_text(x.f) z WHERE z.value ~ '^-?[0-9]+$') AS r FROM public.tfai_rpt_slips(p_company, (o ->> 'from')::date, (o ->> 'to')::date) x),
  k AS (SELECT s.*, v.key AS kind, v.a FROM s CROSS JOIN LATERAL (VALUES ('BENEFIT', (s.r ->> 'benefit')::bigint), ('CPP', (s.r ->> 'cpp')::bigint), ('CPP2', (s.r ->> 'cpp2')::bigint), ('EI', (s.r ->> 'ei')::bigint),
          ('TAX', coalesce((s.r ->> 'tax_federal')::bigint + (s.r ->> 'tax_ontario')::bigint, (s.r ->> 'tax')::bigint)), ('EXTRA', (s.r ->> 'tax')::bigint - (s.r ->> 'tax_federal')::bigint - (s.r ->> 'tax_ontario')::bigint)) v (key, a) WHERE v.a <> 0)
  SELECT ARRAY['E' || k.employee_id || ':' || k.kind, 'E' || k.employee_id || ':' || k.kind || ':' || coalesce(k.period_id::text, 'EARLIER'), CASE WHEN k.kind = 'BENEFIT' THEN 'ALL:BENEFIT' ELSE 'ALL:HELD' END], ARRAY['v'], k.a, k.day, k.says, k.name, NULL::bigint,
         jsonb_strip_nulls(jsonb_build_object('period_id', k.period_id, 'employee_id', k.employee_id)) FROM k
  UNION ALL
  SELECT ARRAY['E' || k.employee_id || ':' || k.kind], ARRAY['n'], 1::bigint, k.day, k.says, k.name, NULL, jsonb_build_object('period_id', k.period_id, 'employee_id', k.employee_id) FROM k WHERE NOT k.earlier
$fn$;

-- what both reports say above their tables: the payroll account, the paydays, what is not in them
CREATE FUNCTION public.tfai_rpt_pay_head(p_company uuid, o jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s jsonb := (public.tfai_settings_accepted(p_company)).content; v_from date := o ->> 'from'; v_to date := o ->> 'to'; d date[]; n jsonb := '["Wages count on the day they are paid. The report is the same by invoice and by payment."]'; v_wait int; v_part date;
BEGIN
  d := (SELECT array_agg(q.day ORDER BY q.day) FROM (SELECT DISTINCT x.day FROM public.tfai_rpt_slips(p_company, v_from, v_to) x WHERE NOT x.earlier) q);
  v_wait := (SELECT count(*) FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.pay_date BETWEEN v_from AND v_to AND public.tfai_pay_run_state(p_company, t.id) ->> 'state' <> 'APPROVED' AND EXISTS (SELECT 1 FROM public.tfai_period_employees(t) x));
  IF v_wait > 0 THEN n := n || to_jsonb('Pay runs of these days that are not approved and not in this report: ' || v_wait || '.'); END IF;
  v_part := (SELECT max((x.data ->> 'until')::date) FROM public.tfai_pay_opening x WHERE x.company_id = p_company AND make_date(x.year, 1, 1) <= v_to AND (x.data ->> 'until')::date >= v_from AND NOT (v_from <= make_date(x.year, 1, 1) AND v_to >= (x.data ->> 'until')::date));
  IF v_part IS NOT NULL THEN n := n || to_jsonb('The wages before the payroll was kept here are known as one sum until ' || v_part || '. They are not in this report.'); END IF;
  RETURN jsonb_build_object('notes', n, 'empty', CASE WHEN NOT EXISTS (SELECT 1 FROM public.tfai_rpt_slips(p_company, v_from, v_to)) THEN 'No wages were paid from ' || v_from || ' to ' || v_to || '.' END,
    'head', jsonb_build_array(jsonb_build_array('Payroll account number', coalesce((s #>> '{profile,F-013}') || (s #>> '{tax,F-042}'), 'Not in the settings')),
                              jsonb_build_array('Paydays', CASE WHEN d IS NULL THEN '-' WHEN cardinality(d) <= 6 THEN array_to_string(d, ', ') ELSE cardinality(d) || ', ' || d[1] || ' to ' || d[cardinality(d)] END)));
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_pay(p_company uuid, o jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  h jsonb := public.tfai_rpt_pay_head(p_company, o); n jsonb; f jsonb := '[]'; r jsonb; e jsonb := '[]'; x record; q record; v_year int; v_small bigint := 0; v_none text; t4 jsonb;
  v_from date := o ->> 'from'; v_to date := o ->> 'to'; cols jsonb := public.tfai_rpt_cols(o, '[{"title": "Item", "type": "TEXT"}, {"title": "T4 box", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "col": "v", "cmp": true}]');
BEGIN
  n := h -> 'notes';
  r := (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('m', k.mark, 'k', 'SUM:' || k.key, 'z', CASE WHEN k.key NOT IN ('GROSS', 'TAX', 'CPP', 'EI', 'HELD', 'NET', 'ECPP', 'EEI', 'OWED') THEN true END)) || jsonb_build_object('c', jsonb_build_array(k.says, k.box)) ORDER BY k.n) FROM public.tfai_rpt_pay_lines() k);
  FOR x IN SELECT p.id, p.code, min(z.name) AS name, p.sin_last3 FROM public.tfai_rpt_slips(p_company, v_from, v_to) z JOIN public.tfai_employee p ON p.company_id = p_company AND p.id = z.employee_id GROUP BY p.id, p.code, p.sin_last3 ORDER BY p.code LOOP
    e := e || jsonb_build_array(jsonb_build_object('m', 'H', 'd', true, 'c', jsonb_build_array(x.code || ' ' || x.name, CASE WHEN x.sin_last3 IS NOT NULL THEN '*** *** ' || x.sin_last3 END)))
      || (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('m', k.mark, 'k', 'E' || x.id || ':' || k.key, 'z', true)) || jsonb_build_object('c', jsonb_build_array(k.says, k.box)) ORDER BY k.n) FROM public.tfai_rpt_pay_lines() k);
    IF coalesce((m #>> ARRAY['E' || x.id || ':GROSS', 'v', '0'])::bigint, 0) <= 50000 AND coalesce((m #>> ARRAY['E' || x.id || ':HELD', 'v', '0'])::bigint, 0) = 0 THEN
      v_small := v_small + coalesce((m #>> ARRAY['E' || x.id || ':GROSS', 'v', '0'])::bigint, 0); v_none := concat_ws(', ', v_none, x.code);
    END IF;
  END LOOP;
  e := e || jsonb_build_array(jsonb_build_object('m', 'H', 'c', jsonb_build_array('All employees', NULL))) || r;
  IF NOT h ? 'empty' OR h -> 'empty' = 'null'::jsonb THEN
    n := n || '["Employer Health Tax and WSIB premiums are not in the total tax liability."]';
    -- every line of the summary against the sum of the employees; the first one that differs is named
    SELECT k.key, k.says, coalesce((m #>> ARRAY['SUM:' || k.key, 'v', '0'])::bigint, 0) AS a, coalesce((SELECT sum((z.value #>> '{v,0}')::bigint) FROM jsonb_each(m) z WHERE z.key ~ '^E[0-9a-f]' AND split_part(z.key, ':', 2) = k.key), 0)::bigint AS b INTO q
      FROM public.tfai_rpt_pay_lines() k ORDER BY (coalesce((m #>> ARRAY['SUM:' || k.key, 'v', '0'])::bigint, 0) = coalesce((SELECT sum((z.value #>> '{v,0}')::bigint) FROM jsonb_each(m) z WHERE z.key ~ '^E[0-9a-f]' AND split_part(z.key, ':', 2) = k.key), 0)), k.key <> 'GROSS', k.n LIMIT 1;
    f := public.tfai_rpt_check('The employees add up to the summary, line by line.', q.says, q.a, 'Sum of the employees', q.b)
      || public.tfai_rpt_check('Gross pay less benefits and deductions is the net pay.', 'Gross pay less benefits and deductions', coalesce((m #>> '{SUM:GROSS,v,0}')::bigint, 0) - coalesce((m #>> '{SUM:BENEFIT,v,0}')::bigint, 0) - coalesce((m #>> '{SUM:HELD,v,0}')::bigint, 0), 'Net pay', (m #>> '{SUM:NET,v,0}')::bigint);
    -- what the payment notices of the same pay runs say, as they were written (17.16)
    SELECT count(*) FILTER (WHERE z.spec IS NULL) AS without, count(z.spec) AS n, sum((z.spec #>> '{sheets,1,rows,0,4}')::bigint) AS cra, sum((SELECT sum((w.value ->> 2)::bigint) FROM jsonb_array_elements(z.spec #> '{sheets,0,rows}') w)) AS net,
           sum(z.owed) FILTER (WHERE z.spec IS NOT NULL) AS owed, sum(z.pays) FILTER (WHERE z.spec IS NOT NULL) AS pays INTO x
      FROM (SELECT t.id, sum((l.result ->> 'net')::bigint) AS pays, sum((SELECT sum((l.result ->> c.k)::bigint) FROM unnest('{tax,cpp,cpp2,ei,employer_cpp,employer_cpp2,employer_ei}'::text[]) c (k))) AS owed,
                   (SELECT y.spec FROM public.tfai_output y WHERE y.company_id = p_company AND y.report = 'PAYMENT_NOTICE' AND y.variant = lower(replace(t.frequency, '_', ' ')) || ' ' || t.start_date || ' to ' || t.end_date AND y.state <> 'SUPERSEDED' ORDER BY y.version_no DESC LIMIT 1) AS spec
              FROM public.tfai_pay_period t JOIN public.tfai_pay_line l ON l.company_id = t.company_id AND l.period_id = t.id AND l.state = 'FINAL' WHERE t.company_id = p_company AND t.pay_date BETWEEN v_from AND v_to GROUP BY t.id, t.frequency, t.start_date, t.end_date) z;
    IF x.n > 0 THEN f := f || public.tfai_rpt_check('The total tax liability equals the payment notices.', 'Pay runs in this report', x.owed::bigint, 'Payment notices, for the CRA', x.cra::bigint) || public.tfai_rpt_check('The net pay equals the payment notices.', 'Pay runs in this report', x.pays::bigint, 'Payment notices, for the employees', x.net::bigint); END IF;
    IF x.without > 0 THEN n := n || to_jsonb('Pay runs without a payment notice, not compared with one: ' || x.without || '.'); END IF;
    IF coalesce((m #>> '{SUM:EEI,v,0}')::bigint, 0) <> round(coalesce((m #>> '{SUM:EI,v,0}')::numeric, 0) * 1.4) THEN
      n := n || to_jsonb('The EI premiums of the employer are rounded in each pay run. They differ by ' || public.tfai_sale_money(abs((m #>> '{SUM:EEI,v,0}')::numeric - round(coalesce((m #>> '{SUM:EI,v,0}')::numeric, 0) * 1.4)), 'CAD') || ' from 1.4 times the premiums of the employees.');
    END IF;
    v_year := extract(year FROM v_from)::int;
    IF v_from = make_date(v_year, 1, 1) AND v_to = make_date(v_year, 12, 31) AND (public.tfai_payroll_pack_for(p_company, v_to)).pack IS NOT NULL THEN
      t4 := public.tfai_report_t4_drafts(p_company, v_year, NULL::public.tfai_fiscal_period) #> '{sheets,2,rows}';
      FOR q IN SELECT k.box, k.key, (SELECT (z.value ->> 2)::bigint FROM jsonb_array_elements(t4) z WHERE z.value ->> 0 = k.box) AS b FROM public.tfai_rpt_pay_lines() k WHERE k.box IS NOT NULL ORDER BY k.n LOOP
        f := f || public.tfai_rpt_check('Line ' || q.box || ' equals the draft of the T4 Summary.', 'This report', coalesce((m #>> ARRAY['SUM:' || q.key, 'v', '0'])::bigint, 0) - CASE q.key WHEN 'GROSS' THEN v_small ELSE 0 END, 'T4 Summary', q.b);
      END LOOP;
      IF v_none IS NOT NULL THEN n := n || to_jsonb('Employees without a T4 slip, not in the T4 Summary: ' || v_none || '.'); END IF;
    END IF;
  END IF;
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Summary', cols, r, m), public.tfai_rpt_table('Employees', cols, e, m)), 'checks', f, 'notes', n, 'head', h -> 'head', 'empty', h -> 'empty');
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_held(p_company uuid, o jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  h jsonb := public.tfai_rpt_pay_head(p_company, o); r jsonb := '[]'; x record; v_some jsonb; f jsonb := '[]'; v_from date := o ->> 'from'; v_to date := o ->> 'to';
  cols jsonb := public.tfai_rpt_cols(o, '[{"title": "Employee and kind", "type": "TEXT"}, {"title": "Payday", "type": "DATE"}, {"title": "Pay runs", "type": "INT", "col": "n"}, {"title": "Amount", "type": "MONEY", "col": "v", "cmp": true}]');
BEGIN
  FOR x IN SELECT p.id, p.code, min(z.name) AS name FROM public.tfai_rpt_slips(p_company, v_from, v_to) z JOIN public.tfai_employee p ON p.company_id = p_company AND p.id = z.employee_id GROUP BY p.id, p.code ORDER BY p.code LOOP
    r := r || jsonb_build_array(jsonb_build_object('m', 'H', 'd', true, 'c', jsonb_build_array(x.code || ' ' || x.name, NULL)));
    -- a kind with all its pay runs, and below it every payday
    SELECT jsonb_agg(q.r ORDER BY q.n, q.two, q.day) INTO v_some FROM (
      SELECT k.n, 0 AS two, NULL::date AS day, jsonb_build_object('m', 'S', 'k', 'E' || x.id || ':' || k.key, 'c', jsonb_build_array(k.says, NULL)) AS r FROM (VALUES (1, 'BENEFIT', 'Taxable benefits that are not paid in money'), (2, 'CPP', 'CPP contributions'), (3, 'CPP2', 'Second CPP contributions'), (4, 'EI', 'EI premiums'), (5, 'TAX', 'Income tax'), (6, 'EXTRA', 'Additional income tax')) k (n, key, says) WHERE m ? ('E' || x.id || ':' || k.key)
      UNION ALL
      SELECT k.n, 1, s.day, jsonb_build_object('k', 'E' || x.id || ':' || k.key || ':' || coalesce(s.period_id::text, 'EARLIER'), 'on', '["v"]'::jsonb, 'now', true, 'c', jsonb_build_array(s.says, s.day))
        FROM (VALUES (1, 'BENEFIT'), (2, 'CPP'), (3, 'CPP2'), (4, 'EI'), (5, 'TAX'), (6, 'EXTRA')) k (n, key) CROSS JOIN public.tfai_rpt_slips(p_company, v_from, v_to) s WHERE s.employee_id = x.id AND m ? ('E' || x.id || ':' || k.key || ':' || coalesce(s.period_id::text, 'EARLIER'))) q;
    r := r || coalesce(v_some, jsonb_build_array(jsonb_build_object('c', jsonb_build_array('No benefits and no deductions', NULL))));
  END LOOP;
  IF r <> '[]'::jsonb THEN
    r := r || jsonb_build_array(jsonb_build_object('m', 'T', 'k', 'ALL:BENEFIT', 'on', '["v"]'::jsonb, 'c', jsonb_build_array('Benefits of all employees', NULL)), jsonb_build_object('m', 'T', 'k', 'ALL:HELD', 'on', '["v"]'::jsonb, 'c', jsonb_build_array('Deductions of all employees', NULL)));
    f := public.tfai_rpt_check('The deductions are the gross pay in money less the net pay.', 'Deductions', (m #>> '{ALL:HELD,v,0}')::bigint, 'Gross pay in money less net pay', (SELECT sum((s.f ->> 'gross')::bigint - (s.f ->> 'net')::bigint) FROM public.tfai_rpt_slips(p_company, v_from, v_to) s)::bigint);
  END IF;
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Benefits and deductions', cols, r, m)), 'checks', f, 'notes', h -> 'notes', 'head', h -> 'head', 'empty', h -> 'empty');
END
$fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_rpt_(pay|pay_lines|pay_head|slips|held|make_pay|make_held)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
