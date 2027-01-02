-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: what a dividend depends on (R-272, R-273).
-- Three things are worked out here from the books: the income tax that the books do not show yet, the money that comes in and goes out in the next months, and the three limits of a dividend. The internal reports use the first two as well.
-- An amount that nobody knows is never guessed: it is named in a note, and a limit never counts money that somebody still owes to the company.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- income tax of the years that are not closed
-- the day on which the rest of the income tax of a year is due: the rule of the calendar, with the same three conditions for the third month
CREATE FUNCTION public.tfai_tax_due(p_company uuid, p_end date) RETURNS date LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_months_after(p_end, ((public.tfai_calendar_rule('T2-BALANCE')).params ->> CASE WHEN coalesce(t.v ->> 'F-030' = 'true' AND t.v ->> 'F-031' = 'true' AND (t.v ->> 'F-033')::numeric <= (t.v ->> 'F-034')::numeric, false) THEN 'ccpc_months' ELSE 'months' END)::int)
    FROM (SELECT (SELECT s.content -> 'tax' FROM public.tfai_settings_accepted(p_company) s) AS v) t
$fn$;
-- For a year that has ended the draft of the return gives the tax when it can be calculated. Otherwise it is an estimate: the profit before tax at the rate that the answers about the company, or its settings, lead to. Rates are weighed by days (TFAI-NVR-002, step 5).
-- basis: RETURN, SMALL (within the business limit), GENERAL, PSB (personal services business), NONE (no profit), MISSING (no rate is known for a day of the year). ahead: what the books do not show yet
CREATE FUNCTION public.tfai_tax_ahead(p_company uuid, p_day date)
RETURNS TABLE (period_id uuid, year_no int, from_day date, end_day date, upto date, profit bigint, booked bigint, rate numeric, basis text, tax bigint, ahead bigint, due date) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  s jsonb := coalesce((SELECT x.content -> 'tax' FROM public.tfai_settings_accepted(p_company) x), '{}');
  a jsonb;
  c jsonb;
  m jsonb;
  v_ccpc boolean;
  v_limit numeric;
  v_small numeric;
  v_general numeric;
BEGIN
  FOR per IN SELECT f.* FROM public.tfai_book_years(p_company) y JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.id = y.period_id
              WHERE f.start_date <= p_day AND public.tfai_year_locked(p_company, f.end_date) IS NULL ORDER BY f.start_date LOOP
    period_id := per.id; year_no := public.tfai_fiscal_year_no(per); from_day := per.start_date; end_day := per.end_date; upto := least(per.end_date, p_day); due := public.tfai_tax_due(p_company, per.end_date);
    m := public.tfai_rpt_sums(p_company, jsonb_build_object('report', 'PROFIT_LOSS', 'from', per.start_date, 'to', upto, 'basis', 'INVOICE', 'view', 'ALL'));
    profit := -coalesce((m #>> '{BEFORE,v,0}')::bigint, 0); booked := coalesce((m #>> '{TAX,v,0}')::bigint, 0);
    tax := NULL; rate := NULL; basis := NULL;
    IF per.end_date <= p_day THEN
      c := public.tfai_tax_calc(p_company, per);
      IF c ->> 'state' = 'CALCULATED' THEN
        SELECT (z.value ->> 'amount')::bigint INTO tax FROM jsonb_array_elements(c -> 'steps') z WHERE z.value ->> 'code' = '770' LIMIT 1;
        IF tax IS NOT NULL THEN basis := 'RETURN'; rate := CASE WHEN profit > 0 THEN round(tax::numeric / profit, 6) END; END IF;
      END IF;
    END IF;
    IF tax IS NULL AND profit <= 0 THEN tax := 0; basis := 'NONE'; END IF;
    IF tax IS NULL THEN
      a := public.tfai_tax_answer(p_company, per);
      IF a = '{}'::jsonb THEN
        a := coalesce((SELECT e.content FROM public.tfai_register_now(p_company, 'TAX_YEAR') e WHERE e.content ->> 'year_end' < per.end_date::text ORDER BY e.content ->> 'year_end' DESC, e.id DESC LIMIT 1), '{}');
      END IF;
      v_ccpc := CASE WHEN a ? 'ccpc' THEN a ->> 'ccpc' = 'YES' ELSE coalesce(s ->> 'F-030' = 'true' AND s ->> 'F-031' = 'true', false) END;
      v_limit := CASE WHEN NOT v_ccpc THEN 0 WHEN a ->> 'associated' = 'YES' THEN coalesce((a ->> 'business_limit')::numeric, 0)
        ELSE least(public.tfai_tax_rate('LIMIT', per.start_date, per.end_date) * 100, coalesce((a ->> 'business_limit')::numeric, (s ->> 'F-034')::numeric * 100)) END;
      IF per.end_date - per.start_date + 1 < 357 THEN v_limit := v_limit * (per.end_date - per.start_date + 1) / 365; END IF;
      v_general := public.tfai_tax_rate('FED_BASIC', per.start_date, per.end_date) - public.tfai_tax_rate('FED_ABATEMENT', per.start_date, per.end_date) - public.tfai_tax_rate('FED_GENERAL', per.start_date, per.end_date) + public.tfai_tax_rate('ON_BASIC', per.start_date, per.end_date);
      v_small := public.tfai_tax_rate('FED_BASIC', per.start_date, per.end_date) - public.tfai_tax_rate('FED_ABATEMENT', per.start_date, per.end_date) - public.tfai_tax_rate('FED_SMALL', per.start_date, per.end_date) + public.tfai_tax_rate('ON_SMALL', per.start_date, per.end_date);
      IF a ->> 'psb' = 'YES' THEN
        rate := public.tfai_tax_rate('FED_BASIC', per.start_date, per.end_date) - public.tfai_tax_rate('FED_ABATEMENT', per.start_date, per.end_date) + public.tfai_tax_rate('FED_PSB', per.start_date, per.end_date) + public.tfai_tax_rate('ON_BASIC', per.start_date, per.end_date);
        tax := round(profit * rate); basis := 'PSB';
      ELSE
        tax := round(least(profit, v_limit) * v_small + greatest(profit - v_limit, 0) * v_general);
        basis := CASE WHEN v_limit > 0 THEN 'SMALL' ELSE 'GENERAL' END; rate := round(tax::numeric / profit, 6);
      END IF;
      IF tax IS NULL THEN basis := 'MISSING'; rate := NULL; END IF;
    END IF;
    ahead := greatest(0, coalesce(tax, 0) - booked);
    RETURN NEXT;
  END LOOP;
END
$fn$;

-- ---- the money of the next months
-- the further paydays after the last one
CREATE FUNCTION public.tfai_ahead_paydays(p_every text, p_last date, p_to date) RETURNS SETOF date LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT q.d FROM (
    SELECT p_last + n * CASE p_every WHEN 'WEEKLY' THEN 7 ELSE 14 END AS d FROM generate_series(1, greatest(0, p_to - p_last) / 7 + 1) n WHERE p_every IN ('WEEKLY', 'BIWEEKLY')
    UNION ALL SELECT public.tfai_months_after(p_last, n) FROM generate_series(1, greatest(0, p_to - p_last) / 28 + 1) n WHERE p_every IN ('MONTHLY', 'SEMI_MONTHLY')
    UNION ALL SELECT public.tfai_months_after(p_last + 15, n) FROM generate_series(0, greatest(0, p_to - p_last) / 28 + 1) n WHERE p_every = 'SEMI_MONTHLY') q WHERE q.d <= p_to ORDER BY 1
$fn$;
-- the balance of the account of a purpose in the figures of a balance sheet: debit less credit
CREATE FUNCTION public.tfai_ahead_on(p_company uuid, m jsonb, p_purpose text) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint, (m #>> ARRAY['R:' || a.id, 'v', '0'])::bigint, 0) FROM (SELECT public.tfai_owed_account(p_company, p_purpose) AS id) a
$fn$;
-- the newest version of every dividend plan
CREATE FUNCTION public.tfai_dividend_now(p_company uuid) RETURNS SETOF public.tfai_dividend_plan LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (x.id) x.* FROM public.tfai_dividend_plan x WHERE x.company_id = p_company ORDER BY x.id, x.version_no DESC
$fn$;
-- each share of a declared dividend, with the bank line that was linked to it. `agrees`: the line names the person, or a person confirmed it, and its day fits the day of payment
CREATE FUNCTION public.tfai_dividend_shares(p_company uuid, p_plan uuid DEFAULT NULL)
RETURNS TABLE (plan_id uuid, no int, n int, name text, minor bigint, item_id uuid, declared_on date, pay_day date, line_id uuid, booking_id uuid, booking_no int, entry_no bigint, paid_on date, bank_says text, names boolean, in_time boolean, checked jsonb, agrees boolean)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS MATERIALIZED (SELECT d.id, d.no, d.declared_on, d.pay_day, z.n::int AS n, z.value AS v FROM public.tfai_dividend_now(p_company) d CROSS JOIN LATERAL jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n) WHERE d.state = 'DECLARED' AND (p_plan IS NULL OR d.id = p_plan)),
  b AS MATERIALIZED (SELECT DISTINCT ON (k.figures #>> '{owed,key}') k.figures #>> '{owed,key}' AS key, public.tfai_uuid(k.figures #>> '{owed,line}') AS line_id, k.id, k.no, k.entry_no FROM public.tfai_booking_now(p_company) k
                      WHERE k.state = 'POSTED' AND k.figures #>> '{owed,what}' = 'DIVIDEND' ORDER BY k.figures #>> '{owed,key}', k.no),
  q AS (SELECT s.*, b.line_id, b.id AS booking_id, b.no AS booking_no, b.entry_no, t.posted_on, t.description, CASE WHEN b.line_id IS NOT NULL THEN coalesce(public.tfai_party_in(s.v ->> 'name', t.description), false) END AS names,
               CASE WHEN b.line_id IS NOT NULL THEN t.posted_on BETWEEN greatest(s.declared_on, s.pay_day - 10) AND s.pay_day + 10 END AS in_time, CASE WHEN s.v #>> '{checked,line}' = b.line_id::text THEN s.v -> 'checked' END AS checked
          FROM s LEFT JOIN b ON b.key = s.id || '|' || s.n LEFT JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = b.line_id)
  SELECT q.id, q.no, q.n, q.v ->> 'name', (q.v ->> 'minor')::bigint, public.tfai_uuid(q.v ->> 'item_id'), q.declared_on, q.pay_day, q.line_id, q.booking_id, q.booking_no, q.entry_no, q.posted_on, q.description, q.names, q.in_time, q.checked,
         CASE WHEN q.line_id IS NOT NULL THEN (q.names AND q.in_time) OR q.checked IS NOT NULL END FROM q ORDER BY q.no, q.n
$fn$;

-- What is known to come in and go out after a day. m: the figures of the balance sheet of that day, t: the income tax that is not in the books, both as the caller has them.
-- Everything that the books say is owed on the day stands here once; what will only come up later is taken from the pay runs, the register of loans and the payments that come back in the bank statements. est: not fixed yet. Tax and GST/HST are given whatever their day, all other kinds up to p_to.
CREATE FUNCTION public.tfai_ahead(p_company uuid, p_day date, p_to date, m jsonb, t jsonb)
RETURNS TABLE (day date, late boolean, side text, kind text, party text, minor bigint, entry_no bigint, ref text, est boolean) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_seen date;      -- up to this day the statements of the bank accounts show every payment
  v_docs jsonb;     -- the open invoices and bills
  v_own uuid[];     -- what is counted from its own account is no recurring cost
  v_open bigint;
  v_run bigint := 0;
  v_hst uuid;
  g record;
  w record;
  r record;
BEGIN
  SELECT least(p_day, coalesce(min(q.d) FILTER (WHERE q.d >= q.top - 62), p_day)) INTO v_seen FROM (SELECT z.d, max(z.d) OVER () AS top FROM (
    SELECT (SELECT max(s.period_end) FROM public.tfai_recon_statements(p_company, a.id) s WHERE public.tfai_statement_counts(p_company, s.id)) AS d FROM public.tfai_account a WHERE a.company_id = p_company AND a.kind = 'BANK' AND a.currency = 'CAD' AND a.status = 'ACTIVE') z) q;
  v_own := array_remove(ARRAY(SELECT public.tfai_owed_account(p_company, x) FROM unnest('{WAGES_OWED,STAFF,PAYROLL,HST,INCOME_TAX_OWED,OTHER_TAX,DIVIDEND_OWED,DIVIDEND}'::text[]) x), NULL);

  -- invoices and bills that are open on the day. One that is late is taken to come in within two weeks and to be paid within one
  WITH f AS MATERIALIZED (SELECT x.side, x.s, public.tfai_rpt_sums(p_company, jsonb_build_object('report', x.report, 'from', p_day, 'to', p_day, 'basis', 'INVOICE', 'view', 'ALL')) AS v FROM (VALUES ('INCOME', 1, 'AR_AGING'), ('EXPENSE', -1, 'AP_AGING')) x (side, s, report)),
  n AS MATERIALIZED (SELECT x.id, x.name FROM public.tfai_trade_now(p_company, NULL) x),
  d AS (SELECT p.side, p.due, n.name, p.number, p.entry_no, f.s * (f.v #>> ARRAY['D:' || p.entry_no, 'all', '0'])::bigint AS open FROM public.tfai_rpt_papers(p_company) p JOIN f ON f.side = p.side LEFT JOIN n ON n.id = p.party_id
        UNION ALL SELECT f.side, p_day, NULL, NULL, NULL, f.s * (f.v #>> '{REST,all,0}')::bigint FROM f)
  SELECT coalesce(jsonb_agg(jsonb_build_object('side', d.side, 'due', d.due, 'party', d.name, 'number', d.number, 'entry_no', d.entry_no, 'open', d.open)), '[]') INTO v_docs FROM d WHERE d.open > 0;
  RETURN QUERY SELECT CASE WHEN x.due < p_day THEN p_day + CASE x.side WHEN 'INCOME' THEN 14 ELSE 7 END ELSE x.due END, x.due < p_day, CASE x.side WHEN 'INCOME' THEN 'IN' ELSE 'OUT' END, CASE x.side WHEN 'INCOME' THEN 'INVOICE' ELSE 'BILL' END, x.party, x.open, x.entry_no, x.number, x.entry_no IS NULL
    FROM jsonb_to_recordset(v_docs) x (side text, due date, party text, number text, entry_no bigint, open bigint) WHERE x.due <= p_to;
  -- cards: the whole balance within two weeks
  RETURN QUERY SELECT p_day + 14, false, 'OUT', 'CARD', a.name, -(m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint, NULL::bigint, a.id::text, true FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.special = 'CARD' AND (m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint < 0;

  -- wages: what is owed on the day, the pay runs that are made, and the next paydays like the last one
  RETURN QUERY SELECT p_day, true, 'OUT', x.kind, NULL::text, -b.v, NULL::bigint, NULL::text, false FROM (VALUES ('WAGES', 'WAGES_OWED'), ('STAFF', 'STAFF')) x (kind, purpose) CROSS JOIN LATERAL (SELECT public.tfai_ahead_on(p_company, m, x.purpose) AS v) b WHERE b.v < 0;
  RETURN QUERY
  WITH l AS MATERIALIZED (SELECT p.id, p.pay_date, p.frequency, sum((x.result ->> 'net')::bigint)::bigint AS net, bool_and(x.state = 'FINAL') AS final,
             sum((SELECT coalesce(sum((x.result ->> y)::bigint), 0) FROM unnest('{cpp,cpp2,ei,tax,employer_cpp,employer_cpp2,employer_ei}'::text[]) y))::bigint AS remit
        FROM public.tfai_pay_period p JOIN public.tfai_pay_line x ON x.company_id = p.company_id AND x.period_id = p.id AND x.state IN ('DRAFT', 'STALE', 'FINAL') AND x.result IS NOT NULL WHERE p.company_id = p_company GROUP BY p.id, p.pay_date, p.frequency),
  z AS (SELECT l.* FROM l ORDER BY l.pay_date DESC, l.id LIMIT 1),
  d AS MATERIALIZED (SELECT l.pay_date AS on_day, l.net, l.remit, l.id::text AS run, NOT l.final AS est FROM l WHERE l.pay_date > p_day OR (NOT l.final AND l.pay_date > p_day - 60 AND (public.tfai_act_entry(p_company, 'PAYROLL', l.id::text)).state IS DISTINCT FROM 'POSTED')
        UNION ALL SELECT y.on_day, z.net, z.remit, NULL, true FROM z CROSS JOIN LATERAL public.tfai_ahead_paydays(z.frequency, z.pay_date, p_to) y (on_day)
                   WHERE y.on_day > p_day AND z.pay_date >= p_day - 20 - CASE z.frequency WHEN 'WEEKLY' THEN 7 WHEN 'BIWEEKLY' THEN 14 WHEN 'SEMI_MONTHLY' THEN 16 ELSE 31 END),
  c AS MATERIALIZED (SELECT x.period_from, x.period_to, x.due FROM generate_series(extract(year FROM p_day - 60)::int, extract(year FROM p_to)::int) y CROSS JOIN LATERAL public.tfai_payroll_remit(p_company, y) x)
  SELECT greatest(d.on_day, p_day), d.on_day < p_day, 'OUT', 'WAGES', NULL::text, d.net, NULL::bigint, d.run, d.est FROM d WHERE d.net > 0 AND d.on_day <= p_to
  UNION ALL SELECT greatest(c.due, p_day), c.due < p_day, 'OUT', 'REMITTANCE', NULL, sum(d.remit)::bigint, NULL, c.period_from::text, bool_or(d.est) FROM d JOIN c ON d.on_day BETWEEN c.period_from AND c.period_to WHERE c.due <= p_to GROUP BY c.due, c.period_from HAVING sum(d.remit) > 0;
  -- the payroll deductions that stand in the books, each with the day of its period
  v_open := -public.tfai_ahead_on(p_company, m, 'PAYROLL'); side := 'OUT'; kind := 'REMITTANCE'; party := NULL; entry_no := NULL; est := false;
  FOR r IN SELECT x.* FROM public.tfai_calendar_remittances(p_company) x WHERE x.period_from <= p_day ORDER BY x.due LOOP
    EXIT WHEN v_open <= 0;
    minor := least(v_open, r.open_minor); v_open := v_open - minor; day := greatest(public.tfai_cra_due(r.due), p_day); late := public.tfai_cra_due(r.due) < p_day; ref := r.period_from; RETURN NEXT;
  END LOOP;
  IF v_open > 0 THEN minor := v_open; day := p_day; late := true; ref := NULL; RETURN NEXT; END IF;

  -- GST/HST: what belongs to the period that is running is due with its return, the rest with the return before it. A refund is taken to come four weeks after that day
  v_hst := public.tfai_owed_account(p_company, 'HST'); v_open := -public.tfai_ahead_on(p_company, m, 'HST'); kind := 'HST';
  SELECT x.* INTO g FROM public.tfai_gst_periods(p_company) x WHERE p_day BETWEEN x.from_date AND x.to_date LIMIT 1;
  SELECT x.* INTO w FROM public.tfai_gst_periods(p_company) x WHERE x.to_date < p_day ORDER BY x.to_date DESC LIMIT 1;
  IF g.to_date IS NOT NULL AND v_hst IS NOT NULL THEN
    SELECT coalesce(-sum(x.amount), 0)::bigint INTO v_run FROM public.tfai_rpt_own(p_company, g.from_date, p_day, ARRAY[v_hst]) x WHERE x.account_id = v_hst AND x.kind <> 'OPENING' AND coalesce(x.act, '') !~ '^GST'
       AND NOT EXISTS (SELECT 1 FROM public.tfai_booking_now(p_company) k WHERE k.entry_no = x.entry_no AND k.figures #>> '{owed,what}' = 'GST');
  END IF;
  FOR r IN SELECT x.* FROM (VALUES (v_open - v_run, public.tfai_cra_due(w.due), w.to_date, false), (v_run, public.tfai_cra_due(g.due), g.to_date, true)) x (v, due, upto, open) WHERE x.v <> 0 LOOP
    side := CASE WHEN r.v > 0 THEN 'OUT' ELSE 'IN' END; minor := abs(r.v); late := coalesce(r.due < p_day, true); day := greatest(r.due, p_day) + CASE WHEN r.v > 0 THEN 0 ELSE 28 END; ref := r.upto; est := r.open; RETURN NEXT;
  END LOOP;

  -- income tax: what the books owe for the year that is running is due with the return of that year, what they owe beside it with the return of the last year that ended; what they do not show yet is due with the return of its own year, less what was paid ahead
  kind := 'TAX'; side := 'OUT'; v_open := public.tfai_ahead_on(p_company, m, 'INCOME_TAX_OWED');
  IF v_open < 0 THEN
    SELECT x.* INTO r FROM jsonb_to_recordset(t) x (end_day date, booked bigint, due date) WHERE x.end_day >= p_day AND x.booked > 0 ORDER BY x.end_day LIMIT 1;
    minor := least(-v_open, coalesce(r.booked, 0)); v_run := -v_open - minor;
    IF minor > 0 THEN day := greatest(r.due, p_day); late := false; ref := r.end_day; est := true; RETURN NEXT; END IF;
    IF v_run > 0 THEN
      SELECT public.tfai_tax_due(p_company, max(f.end_date)) AS due, max(f.end_date) AS upto INTO r FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date < p_day;
      minor := v_run; day := greatest(r.due, p_day); late := coalesce(r.due < p_day, true); ref := r.upto; est := false; RETURN NEXT;
    END IF;
  END IF;
  FOR r IN SELECT x.* FROM jsonb_to_recordset(t) x (end_day date, ahead bigint, due date) WHERE x.ahead > 0 ORDER BY x.due LOOP
    minor := r.ahead - least(r.ahead, greatest(v_open, 0)); v_open := greatest(v_open, 0) - (r.ahead - minor);
    IF minor > 0 THEN day := greatest(r.due, p_day); late := r.due < p_day; ref := r.end_day; est := true; RETURN NEXT; END IF;
  END LOOP;
  RETURN QUERY SELECT p_day, true, 'OUT', 'OTHER_TAX', a.name, -(m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint, NULL::bigint, a.id::text, false FROM public.tfai_chart_account a
    WHERE a.company_id = p_company AND a.grp = 'LIABILITY' AND (a.special = 'TAX' OR a.id = public.tfai_owed_account(p_company, 'OTHER_TAX')) AND a.id NOT IN (SELECT y.id FROM unnest('{HST,PAYROLL,INCOME_TAX_OWED}'::text[]) x CROSS JOIN LATERAL (SELECT public.tfai_owed_account(p_company, x) AS id) y WHERE y.id IS NOT NULL) AND (m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint < 0;

  -- loans with a plan of payments. What is due since the last statement and stands in the books already is not counted again
  RETURN QUERY SELECT greatest(s.day, p_day), s.day < p_day, CASE WHEN l.content ->> 'type' = 'LENT' THEN 'IN' ELSE 'OUT' END, 'LOAN', l.content ->> 'party', s.payment, NULL::bigint, l.item_id::text, false
    FROM public.tfai_register_now(p_company, 'LOAN') l CROSS JOIN LATERAL public.tfai_register_schedule(l.content, p_to) s WHERE l.content ->> 'currency' = 'CAD' AND s.day > v_seen
     AND NOT (s.day <= p_day AND EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = p_company AND e.state = 'POSTED' AND e.entry_date BETWEEN s.day - 7 AND p_day AND e.total_minor = s.payment AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)));
  -- costs that come back in the statements. A loan of about that size stands for its payment, an open bill of the same supplier for the next one; a transfer, wages, taxes, and money of the owner are no recurring cost
  RETURN QUERY
  WITH s AS MATERIALIZED (SELECT x.*, row_number() OVER () AS nr, CASE x.every WHEN 'WEEK' THEN interval '7 days' WHEN 'TWO_WEEKS' THEN interval '14 days' WHEN 'MONTH' THEN interval '1 month' WHEN 'QUARTER' THEN interval '3 months' ELSE interval '12 months' END AS step,
             coalesce((SELECT max(y.period_end) FROM public.tfai_account a CROSS JOIN LATERAL public.tfai_recon_statements(p_company, a.id) y WHERE a.company_id = p_company AND a.display_name = x.account AND public.tfai_statement_counts(p_company, y.id)), v_seen) AS upto
        FROM public.tfai_register_recurring(p_company, p_day) x WHERE NOT x.stopped
         AND NOT EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'LOAN') l WHERE l.content ->> 'type' <> 'LENT' AND l.content ->> 'currency' = 'CAD' AND public.tfai_party_in(l.content ->> 'party', x.payee, true) AND x.last_minor BETWEEN (l.content ->> 'payment')::numeric * 0.9 AND (l.content ->> 'payment')::numeric * 1.2)
         AND NOT EXISTS (SELECT 1 FROM public.tfai_account a JOIN public.tfai_txn_line b ON b.company_id = a.company_id AND b.account_id = a.id AND b.posted_on = x.last_day AND b.amount_minor = x.last_minor
                          JOIN public.tfai_entry_source o ON o.company_id = a.company_id AND o.event = 'BANK' AND o.source_kind = 'STATEMENT_LINE' AND o.source_id = b.id::text JOIN public.tfai_entry e ON e.company_id = a.company_id AND e.entry_no = o.entry_no AND e.state = 'POSTED'
                         WHERE a.company_id = p_company AND a.display_name = x.account AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)
                           AND NOT EXISTS (SELECT 1 FROM public.tfai_entry_line y JOIN public.tfai_chart_account c ON c.company_id = y.company_id AND c.id = y.account_id WHERE y.company_id = p_company AND y.entry_id = e.id
                                            AND coalesce(c.special, '') NOT IN ('BANK', 'CASH', 'CARD', 'PERSON', 'TAX') AND c.grp <> 'EQUITY' AND c.id <> ALL (v_own)))),
  o AS (SELECT q.nr, count(*) AS n FROM jsonb_to_recordset(v_docs) x (side text, due date, party text, open bigint) CROSS JOIN LATERAL (SELECT s.nr FROM s WHERE public.tfai_party_in(x.party, s.payee, true) AND x.due > s.last_day AND x.due <= p_to AND x.open BETWEEN s.last_minor * 0.5 AND s.last_minor * 1.5 ORDER BY abs(s.last_minor - x.open), s.nr LIMIT 1) q WHERE x.side = 'EXPENSE' GROUP BY q.nr),
  c AS (SELECT s.nr, s.payee, s.last_minor, y.on_day::date AS on_day, row_number() OVER (PARTITION BY s.nr ORDER BY y.on_day) AS k FROM s CROSS JOIN LATERAL generate_series(s.last_day + s.step, p_to::timestamp, s.step) y (on_day) WHERE y.on_day > s.upto)
  SELECT greatest(c.on_day, p_day), c.on_day < p_day, 'OUT', 'RECURRING', c.payee, c.last_minor, NULL::bigint, NULL::text, true FROM c WHERE c.k > coalesce((SELECT o.n FROM o WHERE o.nr = c.nr), 0)
     AND NOT (c.on_day <= p_day AND EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = p_company AND e.state = 'POSTED' AND e.entry_date BETWEEN c.on_day - 7 AND p_day AND e.total_minor = c.last_minor AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)));

  -- dividends that were declared and not paid, and what else stands on that account
  v_open := -public.tfai_ahead_on(p_company, m, 'DIVIDEND_OWED'); side := 'OUT'; kind := 'DIVIDEND'; est := false;
  FOR r IN SELECT x.* FROM public.tfai_dividend_shares(p_company) x WHERE x.declared_on <= p_day AND (x.line_id IS NULL OR x.paid_on > p_day) ORDER BY x.pay_day, x.no, x.n LOOP
    minor := r.minor; v_open := v_open - r.minor; party := r.name; day := greatest(r.pay_day, p_day); late := r.pay_day < p_day; ref := r.plan_id; IF day <= p_to THEN RETURN NEXT; END IF;
  END LOOP;
  IF v_open > 0 THEN minor := v_open; party := NULL; day := p_day; late := true; ref := NULL; RETURN NEXT; END IF;
  -- invoices that the recurring invoices will make: the day on which each is due
  RETURN QUERY SELECT y.on_day + coalesce((x.content ->> 'terms')::int, 30), false, 'IN', 'PLAN', x.customer, public.tfai_sale_in_cad(x.figures, x.total_minor)::bigint, NULL::bigint, x.id::text, true
    FROM public.tfai_sale_rows(p_company, '{PLAN}', NULL) x CROSS JOIN LATERAL public.tfai_sale_plan_days(p_company, x.id, x.content, p_to, 200) y (on_day) WHERE x.state = 'ACTIVE' AND y.on_day + coalesce((x.content ->> 'terms')::int, 30) BETWEEN p_day AND p_to AND public.tfai_sale_in_cad(x.figures, x.total_minor) > 0;
END
$fn$;

-- ---- the three limits of a dividend (17.30 to 17.32)
-- the general rate income pool that the CPA entered, less the eligible dividends declared since its day; NULL when nobody entered it
CREATE FUNCTION public.tfai_dividend_grip(p_company uuid, p_day date) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH b AS (SELECT (e.content ->> 'day')::date AS day, (e.content ->> 'amount')::bigint AS amount FROM public.tfai_register_now(p_company, 'TAX_BALANCE') e WHERE e.content ->> 'type' = 'GRIP' AND e.content ->> 'status' <> 'NOT_CONFIRMED' AND (e.content ->> 'day')::date <= p_day),
  l AS (SELECT max(b.day) AS day FROM b)
  SELECT (SELECT sum(b.amount) FROM b WHERE b.day = l.day)::bigint - coalesce((SELECT sum((e.content ->> 'amount')::bigint) FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE e.content ->> 'designation' = 'ELIGIBLE' AND (e.content ->> 'declared')::date > l.day), 0)::bigint FROM l WHERE l.day IS NOT NULL
$fn$;
-- EARNED: what was earned and not given out. SOLVENT: the assets, or the lower value that a person gave for them, less the debts and the share capital. CASH: the money less what has to be paid in the next months.
-- p_own: an amount of a dividend that stands in the books as a debt already and is counted again on the day of its payment. Every part names the report and the line of the report that it is taken from
CREATE FUNCTION public.tfai_dividend_limits(p_company uuid, p_day date, p_months int, p_value bigint, p_own bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_to date := public.tfai_months_after(p_day, p_months);
  m jsonb := public.tfai_rpt_sums(p_company, jsonb_build_object('report', 'BALANCE_SHEET', 'from', p_day, 'to', p_day, 'basis', 'INVOICE', 'view', 'ALL'));
  t jsonb;
  i jsonb;
  q record;
  v_ahead bigint;
  v_parts jsonb;
  v_tests jsonb := '[]';
  v_notes jsonb := '[]';
  v_least bigint;
  v_text text;
  v_n int;
BEGIN
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.from_day), '[]'), coalesce(sum(x.ahead), 0) INTO t, v_ahead FROM public.tfai_tax_ahead(p_company, p_day) x;
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(x)) ORDER BY x.day, x.side, x.kind, x.party, x.minor, x.ref), '[]') INTO i FROM public.tfai_ahead(p_company, p_day, v_to, m, t) x;
  SELECT coalesce(-sum(e.v) FILTER (WHERE e.what = 'KEPT'), 0)::bigint AS kept, coalesce(-sum(e.v) FILTER (WHERE e.what = 'GIVEN'), 0)::bigint AS given, coalesce(-sum(e.v) FILTER (WHERE e.what = 'CAPITAL'), 0)::bigint AS capital,
         CASE count(*) FILTER (WHERE e.what = 'KEPT') WHEN 0 THEN NULL WHEN 1 THEN 'A:' || min(e.id::text) FILTER (WHERE e.what = 'KEPT') ELSE '' END AS kept_line, CASE count(*) FILTER (WHERE e.what = 'GIVEN') WHEN 0 THEN NULL WHEN 1 THEN 'A:' || min(e.id::text) FILTER (WHERE e.what = 'GIVEN') ELSE '' END AS given_line,
         CASE count(*) FILTER (WHERE e.what = 'CAPITAL') WHEN 0 THEN NULL WHEN 1 THEN 'A:' || min(e.id::text) FILTER (WHERE e.what = 'CAPITAL') ELSE '' END AS capital_line, -coalesce((m #>> '{YEAR,v,0}')::bigint, 0) AS year,
         coalesce((m #>> '{ASSETS,v,0}')::bigint, 0) AS assets, coalesce((m #>> '{DEBTS,v,0}')::bigint, 0) AS debts, coalesce((m #>> '{CASH,v,0}')::bigint, 0) AS cash INTO q
    FROM (SELECT a.id, (m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint AS v, CASE WHEN a.special = 'RETAINED' THEN 'KEPT' WHEN a.purpose = 'DIVIDEND' OR a.gifi_code = '3700' THEN 'GIVEN' WHEN a.gifi_code >= '3600' THEN 'KEPT' WHEN a.gifi_code IS NULL OR a.gifi_code < '3540' THEN 'CAPITAL' END AS what
            FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.grp = 'EQUITY') e WHERE e.v <> 0;
  -- a part: its words, its amount, and the line of the balance sheet behind it; an empty line stands for the balance sheet itself, when several accounts make the amount. An amount of nil has nothing behind it
  v_parts := jsonb_strip_nulls(jsonb_build_array(jsonb_build_object('says', 'Retained earnings', 'minor', q.kept, 'line', q.kept_line), jsonb_build_object('says', 'Profit of the year to date', 'minor', q.year, 'line', CASE WHEN q.year <> 0 THEN 'YEAR' END), jsonb_build_object('says', 'Dividends declared', 'minor', q.given, 'line', q.given_line), jsonb_build_object('says', 'Income tax that is not in the books', 'minor', -v_ahead)));
  v_tests := v_tests || jsonb_build_object('key', 'EARNED', 'minor', q.kept + q.year + q.given - v_ahead + p_own, 'parts', v_parts);
  v_parts := jsonb_strip_nulls(jsonb_build_array(CASE WHEN p_value < q.assets THEN jsonb_build_object('says', 'Assets at the lower value', 'minor', p_value) ELSE jsonb_build_object('says', 'Assets', 'minor', q.assets, 'line', CASE WHEN q.assets <> 0 THEN 'ASSETS' END) END, jsonb_build_object('says', 'Debts', 'minor', q.debts, 'line', CASE WHEN q.debts <> 0 THEN 'DEBTS' END),
    jsonb_build_object('says', 'Income tax that is not in the books', 'minor', -v_ahead), jsonb_build_object('says', 'Share capital', 'minor', -q.capital, 'line', q.capital_line)));
  v_tests := v_tests || jsonb_build_object('key', 'SOLVENT', 'minor', least(p_value, q.assets) + q.debts - v_ahead - q.capital + p_own, 'parts', v_parts);
  SELECT jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('says', 'Bank and cash', 'minor', q.cash, 'line', CASE WHEN q.cash <> 0 THEN 'CASH' END))) || coalesce(jsonb_agg(jsonb_build_object('says', z.says, 'minor', -z.v, 'kind', z.kind) ORDER BY z.n), '[]') INTO v_parts
    FROM (SELECT k.n, k.kind, k.says, sum((x.value ->> 'minor')::bigint)::bigint AS v FROM (VALUES (1, 'BILL', 'Open bills'), (2, 'CARD', 'Credit cards'), (3, 'WAGES', 'Wages'), (4, 'STAFF', 'Owed to employees'), (5, 'REMITTANCE', 'Payroll deductions'), (6, 'HST', 'GST/HST'), (7, 'TAX', 'Income tax'), (8, 'OTHER_TAX', 'Other taxes'),
              (9, 'LOAN', 'Loan payments'), (10, 'RECURRING', 'Recurring costs'), (11, 'DIVIDEND', 'Dividends declared and not paid')) k (n, kind, says) JOIN jsonb_array_elements(i) x ON x.value ->> 'kind' = k.kind AND x.value ->> 'side' = 'OUT' GROUP BY k.n, k.kind, k.says) z;
  v_tests := v_tests || jsonb_build_object('key', 'CASH', 'minor', (SELECT sum((x.value ->> 'minor')::bigint) FROM jsonb_array_elements(v_parts) x)::bigint + p_own, 'parts', v_parts);
  IF p_own <> 0 THEN SELECT jsonb_agg(jsonb_set(x.value, '{parts}', (x.value -> 'parts') || jsonb_build_array(jsonb_build_object('says', 'This dividend, counted again', 'minor', p_own))) ORDER BY x.n) INTO v_tests FROM jsonb_array_elements(v_tests) WITH ORDINALITY x (value, n); END IF;
  SELECT min((x.value ->> 'minor')::bigint) INTO v_least FROM jsonb_array_elements(v_tests) x;

  -- what the figures do not know
  v_text := public.tfai_rpt_unknown(p_company, p_day);
  IF v_text IS NOT NULL THEN v_notes := v_notes || to_jsonb('Opening balances that are not known and count as nil: ' || v_text); END IF;
  SELECT v_notes || coalesce(jsonb_agg(st.says ORDER BY st.says DESC), '[]'::jsonb) INTO v_notes FROM (
    SELECT CASE WHEN z.d IS NULL THEN 'No statement is confirmed yet: ' ELSE 'The last confirmed statement is more than 35 days old: ' END || string_agg(a.display_name || coalesce(' ' || z.d::text, ''), ', ' ORDER BY a.display_name) AS says
      FROM public.tfai_account a CROSS JOIN LATERAL (SELECT max(s.period_end) AS d FROM public.tfai_recon_statements(p_company, a.id) s WHERE public.tfai_statement_counts(p_company, s.id)) z
     WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD') AND a.status = 'ACTIVE' AND coalesce(z.d, p_day - 1000) < p_day - 35 GROUP BY z.d IS NULL) st;
  SELECT count(*) INTO v_n FROM public.tfai_bill_waiting(p_company, NULL) x WHERE x.side = 'EXPENSE';
  IF v_n > 0 THEN v_notes := v_notes || to_jsonb('Bills that are not in the books yet: ' || v_n); END IF;
  SELECT count(DISTINCT e.entry_no) INTO v_n FROM public.tfai_entry e JOIN public.tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id JOIN public.tfai_chart_account a ON a.company_id = e.company_id AND a.id = l.account_id AND a.special = 'CLARIFY'
   WHERE e.company_id = p_company AND e.state = 'POSTED' AND e.entry_date <= p_day AND public.tfai_year_locked(p_company, e.entry_date) IS NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no);
  IF v_n > 0 THEN v_notes := v_notes || to_jsonb('Transactions that still have to be clarified: ' || v_n); END IF;
  SELECT string_agg(x.value ->> 'year_no', ', ') INTO v_text FROM jsonb_array_elements(t) x WHERE x.value ->> 'basis' = 'MISSING';
  IF v_text IS NOT NULL THEN v_notes := v_notes || to_jsonb('No tax rate is known for the fiscal year ' || v_text || '. Its income tax is not taken off.'); END IF;
  -- debts that are due within a year without a day that the program knows
  SELECT string_agg(a.name || ' ' || public.tfai_sale_money(-(m #>> ARRAY['A:' || a.id, 'v', '0'])::numeric, 'CAD'), ', ' ORDER BY a.gifi_code, a.name) INTO v_text FROM public.tfai_chart_account a
   WHERE a.company_id = p_company AND a.grp = 'LIABILITY' AND (m #>> ARRAY['A:' || a.id, 'v', '0'])::bigint < 0 AND coalesce(a.special, '') NOT IN ('CARD', 'PAYABLE', 'TAX')
     AND a.id NOT IN (SELECT y.id FROM unnest('{WAGES_OWED,STAFF,PAYROLL,HST,INCOME_TAX_OWED,OTHER_TAX,DIVIDEND_OWED,PAYABLE}'::text[]) x CROSS JOIN LATERAL (SELECT public.tfai_owed_account(p_company, x) AS id) y WHERE y.id IS NOT NULL);
  IF v_text IS NOT NULL THEN v_notes := v_notes || to_jsonb('Debts without a known day of payment, not taken off the free cash: ' || left(v_text, 600)); END IF;

  RETURN jsonb_build_object('day', p_day, 'months', p_months, 'to', v_to, 'tests', v_tests, 'possible', greatest(0, v_least), 'failed', (SELECT coalesce(jsonb_agg(x.value -> 'key' ORDER BY x.n), '[]') FROM jsonb_array_elements(v_tests) WITH ORDINALITY x (value, n) WHERE (x.value ->> 'minor')::bigint <= 0),
    'assets', q.assets, 'tax', t, 'items', i, 'notes', v_notes);
END
$fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(tax_(due|ahead)|ahead(_paydays|_on)?|dividend_(now|shares|grip|limits))$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
