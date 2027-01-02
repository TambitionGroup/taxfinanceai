-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the year-end entries of own books in one press, and the entries of the CPA in own books (R-266, R-275).
-- "Year-end entries" splits amounts that belong to more than one year and values what is held or open in a foreign currency at the rate of the last day. Pressed again after a change, the new set replaces the old one: an entry of the set is found by its key and gets the next version, never a second entry.
-- Split amounts and the value of open invoices and bills are taken back on the first day of the next year; the value of an account stays, because the next year starts with it.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- amounts of more than one year
-- How much of an amount belongs to the days up to p_to. By months when the line was spread over months and the time is a whole number of them: every month gets the same share, a begun month its share by days. Else by days.
CREATE OR REPLACE FUNCTION public.tfai_register_deferred(c jsonb, p_to date) RETURNS bigint LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH x AS (SELECT (c ->> 'amount')::numeric AS amount, (c ->> 'from')::date AS f, (c ->> 'to')::date + 1 AS t, least(p_to, (c ->> 'to')::date) + 1 AS e),
  m AS (SELECT x.*, ((extract(year FROM x.t) - extract(year FROM x.f)) * 12 + extract(month FROM x.t) - extract(month FROM x.f))::int AS n, ((extract(year FROM x.e) - extract(year FROM x.f)) * 12 + extract(month FROM x.e) - extract(month FROM x.f))::int AS k FROM x),
  q AS (SELECT m.*, c ->> 'split' = 'MONTHS' AND m.n >= 1 AND (m.f + make_interval(months => m.n))::date = m.t AS whole, m.k - ((m.f + make_interval(months => m.k))::date > m.e)::int AS past FROM m)
  SELECT CASE WHEN q.e <= q.f THEN 0
              WHEN q.whole THEN round(q.amount * (q.past + (q.e - (q.f + make_interval(months => q.past))::date)::numeric / ((q.f + make_interval(months => q.past + 1))::date - (q.f + make_interval(months => q.past))::date)) / q.n)
              ELSE round(q.amount * (q.e - q.f) / (q.t - q.f)) END::bigint FROM q
$fn$;

-- the account with this name: as it stands now, else the one that had the name before
CREATE FUNCTION public.tfai_year_end_account(p_company uuid, p_name text) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(
    (SELECT a.account_id FROM public.tfai_book_accounts(p_company) a JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = a.account_id AND c.state = 'ACTIVE' WHERE lower(btrim(p_name)) IN (lower(a.name), lower(a.account)) ORDER BY lower(a.name) = lower(btrim(p_name)) DESC, a.account_id LIMIT 1),
    (SELECT v.account_id FROM public.tfai_chart_account_version v JOIN public.tfai_chart_account c ON c.company_id = v.company_id AND c.id = v.account_id AND c.state = 'ACTIVE' WHERE v.company_id = p_company AND lower(v.content ->> 'name') = lower(btrim(p_name)) ORDER BY v.changed_at DESC, v.account_id LIMIT 1))
$fn$;
-- what the entry of an act is against what it would be now
CREATE FUNCTION public.tfai_act_same(p_company uuid, e public.tfai_entry, p_day date, p_says text, p_lines jsonb) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN e.id IS NULL OR e.state <> 'POSTED' THEN 'NEW'
              WHEN e.entry_date = p_day AND e.description = p_says AND public.tfai_act_lines(p_company, e.id) = (SELECT jsonb_agg(jsonb_strip_nulls((q.value - 'account') || jsonb_build_object('account_id', coalesce(public.tfai_uuid(q.value ->> 'account'), public.tfai_owed_account(p_company, q.value ->> 'account')))) ORDER BY q.n)
                                                                                                                 FROM jsonb_array_elements(p_lines) WITH ORDINALITY q (value, n)) THEN 'SAME' ELSE 'CHANGED' END
$fn$;
-- the entry that takes a year-end entry back on the next day; NULL for the value of an account and for an entry that is not in the books
CREATE FUNCTION public.tfai_year_end_turned(p_company uuid, p_key text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_object('day', split_part(p_key, '|', 1)::date + 1, 'says', left('Taken back on the first day of the year: ' || (z.e).description, 400),
           'lines', (SELECT jsonb_agg((l.value - '{account_id,debit_minor,credit_minor}'::text[]) || jsonb_strip_nulls(jsonb_build_object('account', l.value ->> 'account_id', 'debit_minor', l.value -> 'credit_minor', 'credit_minor', l.value -> 'debit_minor')) ORDER BY l.n)
                       FROM jsonb_array_elements(public.tfai_act_lines(p_company, (z.e).id)) WITH ORDINALITY l (value, n)))
    FROM (SELECT public.tfai_act_entry(p_company, 'YEAR_END', p_key) AS e) z WHERE (z.e).state = 'POSTED' AND split_part(p_key, '|', 2) <> 'BANK'
$fn$;

-- ---- what the press would book
-- rows: each entry with its key, what it is for, how the amount was worked out and whether it stands in the books (NEW, SAME, CHANGED, GONE). stops: what is missing before the set can be booked. carried: amounts that began before the books were kept here; only the person knows what the opening balances hold of them.
CREATE FUNCTION public.tfai_year_end_plan(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_first date; v_rows jsonb := '[]'; v_stops jsonb := '[]'; v_carried jsonb := '[]'; v_rates jsonb := '{}'; v_bal jsonb; v_open jsonb; x record; b record; r jsonb; v_key text; v_says text; v_type text;
  v_run bigint; v_part bigint; v_booked date; v_begins date; v_paid boolean; v_account uuid; v_cad bigint; v_foreign bigint; v_new bigint; v_diff bigint; v_own bigint;
BEGIN
  SELECT min(y.start_date) INTO v_first FROM public.tfai_book_years(p_company) y WHERE y.start_date <= per.start_date;
  -- 1. prepaid and accrued amounts of the register
  FOR x IN SELECT e.item_id, e.content AS c FROM public.tfai_register_now(p_company, 'DEFERRAL') e ORDER BY e.content ->> 'from', e.item_id LOOP
    v_type := x.c ->> 'type';
    v_paid := v_type IN ('PREPAID', 'DEFERRED_INCOME');
    v_booked := coalesce((x.c ->> 'booked')::date, CASE WHEN v_paid THEN (x.c ->> 'from')::date ELSE (x.c ->> 'to')::date + 1 END);
    v_begins := CASE WHEN v_paid THEN v_booked ELSE (x.c ->> 'from')::date END;
    v_run := public.tfai_register_deferred(x.c, per.end_date);
    v_part := CASE WHEN v_paid AND v_booked <= per.end_date THEN (x.c ->> 'amount')::bigint - v_run WHEN NOT v_paid AND v_booked > per.end_date THEN v_run ELSE 0 END;
    IF v_begins < v_first THEN
      IF v_part <> 0 OR v_run <> public.tfai_register_deferred(x.c, per.start_date - 1) THEN
        v_carried := v_carried || jsonb_build_array(jsonb_build_object('item_id', x.item_id, 'type', v_type, 'party', x.c -> 'party', 'from', x.c -> 'from', 'to', x.c -> 'to', 'amount_minor', x.c -> 'amount'));
      END IF;
      CONTINUE;
    END IF;
    CONTINUE WHEN v_part = 0;
    v_account := public.tfai_year_end_account(p_company, x.c ->> 'account');
    IF v_account IS NULL THEN v_stops := v_stops || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'ACCOUNT', 'item_id', x.item_id, 'type', v_type, 'party', x.c -> 'party', 'account', x.c -> 'account'))); CONTINUE; END IF;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('key', per.end_date || '|DEFERRAL|' || x.item_id, 'day', per.end_date, 'what', v_type, 'label', x.c -> 'party', 'amount_minor', v_part,
      'basis', jsonb_build_object('item_id', x.item_id, 'from', x.c -> 'from', 'to', x.c -> 'to', 'amount_minor', x.c -> 'amount', 'used_minor', v_run),
      'says', left(CASE v_type WHEN 'PREPAID' THEN 'Prepaid cost: ' WHEN 'DEFERRED_INCOME' THEN 'Income received in advance: ' WHEN 'ACCRUED_COST' THEN 'Cost not billed yet: ' ELSE 'Income not invoiced yet: ' END || (x.c ->> 'party') || ', ' || (x.c ->> 'from') || ' to ' || (x.c ->> 'to'), 400),
      'lines', CASE WHEN v_type IN ('PREPAID', 'ACCRUED_INCOME') THEN jsonb_build_array(jsonb_build_object('account', v_type, 'debit_minor', v_part), jsonb_build_object('account', v_account, 'credit_minor', v_part))
                    ELSE jsonb_build_array(jsonb_build_object('account', v_account, 'debit_minor', v_part), jsonb_build_object('account', v_type, 'credit_minor', v_part)) END));
  END LOOP;
  -- 2. invoices and bills that are open in a foreign currency: every line of them against the value of what is open
  -- 3. bank accounts, cards and loans in a foreign currency: what the books hold of them in that currency against what they hold in Canadian dollars
  IF EXISTS (SELECT 1 FROM public.tfai_account a WHERE a.company_id = p_company AND a.currency <> 'CAD') THEN
    SELECT coalesce(jsonb_object_agg(z.account_id, z.closing), '{}'::jsonb) INTO v_bal FROM public.tfai_book_balance(p_company, per.id) z WHERE z.account_id IS NOT NULL;
    SELECT coalesce(jsonb_object_agg(o.value ->> 0, o.value -> 2), '{}'::jsonb) INTO v_open FROM public.tfai_fiscal_period f CROSS JOIN LATERAL jsonb_array_elements(public.tfai_book_carried(p_company, f)) o WHERE f.company_id = p_company AND f.start_date = v_first AND f.status <> 'WITHDRAWN' AND o.value ->> 0 IS NOT NULL;
  END IF;
  FOR x IN
    SELECT 1 AS n, c.special AS kind, l.currency, NULL::uuid AS account, NULL::uuid AS chart, NULL::text AS name, sum(sign(l.debit_minor - l.credit_minor) * l.foreign_minor)::bigint AS foreign_minor, sum(l.debit_minor - l.credit_minor)::bigint AS cad
      FROM public.tfai_entry e JOIN public.tfai_book_years(p_company) y ON y.period_id = e.period_id JOIN public.tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id
      JOIN public.tfai_chart_account c ON c.company_id = l.company_id AND c.id = l.account_id AND c.special IN ('RECEIVABLE', 'PAYABLE')
     WHERE e.company_id = p_company AND e.state = 'POSTED' AND e.entry_date BETWEEN v_first AND per.end_date AND l.currency <> 'CAD' AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = e.company_id AND n.entry_no = e.entry_no AND n.version_no > e.version_no) GROUP BY c.special, l.currency
    UNION ALL
    SELECT 2, 'BANK', a.currency, a.id, c.id, c.name, NULL, NULL FROM public.tfai_chart_account c JOIN public.tfai_account a ON a.company_id = c.company_id AND a.id = c.bank_account_id AND a.currency <> 'CAD'
     WHERE c.company_id = p_company AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account z WHERE z.company_id = p_company AND z.bank_account_id = c.bank_account_id AND z.id <> c.id AND (z.state = 'ACTIVE', z.id) > (c.state = 'ACTIVE', c.id))
     ORDER BY 1, 2 DESC, 3, 6, 4
  LOOP
    v_key := per.end_date || '|' || x.kind || '|' || coalesce(x.account::text, x.currency); v_foreign := x.foreign_minor; v_cad := x.cad;
    IF x.kind = 'BANK' THEN
      SELECT z.* INTO b FROM public.tfai_account a CROSS JOIN LATERAL public.tfai_book_base(p_company, a, x.chart, v_first, per.end_date) z WHERE a.company_id = p_company AND a.id = x.account;
      SELECT b.base + coalesce(sum(q.amount), 0) INTO v_foreign FROM public.tfai_book_money(p_company, x.chart, x.currency, b.since, per.end_date) q;
      -- nobody told the books in Canadian dollars what the account held at the beginning, so its value cannot be compared
      IF v_bal -> x.chart::text = 'null'::jsonb OR (b.stated AND b.base <> 0 AND coalesce((v_open ->> x.chart::text)::bigint, 0) = 0) THEN v_stops := v_stops || jsonb_build_array(jsonb_build_object('code', 'OPENING', 'account_id', x.account, 'name', x.name)); CONTINUE; END IF;
      SELECT coalesce(sum(l.debit_minor - l.credit_minor), 0) INTO v_own FROM (SELECT public.tfai_act_entry(p_company, 'YEAR_END', v_key) AS e) z JOIN public.tfai_entry_line l ON l.company_id = p_company AND l.entry_id = (z.e).id WHERE (z.e).state = 'POSTED' AND l.account_id = x.chart;
      v_cad := coalesce((v_bal ->> x.chart::text)::bigint, 0) - v_own;
    END IF;
    r := '{}'::jsonb; v_new := 0;
    IF v_foreign <> 0 THEN
      IF NOT v_rates ? x.currency THEN v_rates := v_rates || jsonb_build_object(x.currency, public.tfai_fx_lookup(p_company, x.currency, per.end_date, 'LINE')); END IF;
      r := v_rates -> x.currency;
      IF r ->> 'state' <> 'OK' THEN
        IF NOT v_stops @> jsonb_build_array(jsonb_build_object('code', 'RATE', 'currency', x.currency)) THEN v_stops := v_stops || jsonb_build_array(jsonb_build_object('code', 'RATE', 'currency', x.currency, 'day', per.end_date, 'state', r -> 'state')); END IF;
        CONTINUE;
      END IF;
      v_new := public.tfai_fx_value(v_foreign, r ->> 'rate', x.currency, 'CAD');
    ELSIF x.kind <> 'BANK' THEN CONTINUE;  -- everything is paid; the difference was booked with the payment
    END IF;
    v_diff := v_new - v_cad;
    CONTINUE WHEN v_diff = 0;
    v_says := CASE x.kind WHEN 'BANK' THEN 'Value at the year-end: ' || x.currency || ' ' || public.tfai_sale_money(v_foreign, x.currency) WHEN 'RECEIVABLE' THEN 'Open invoices at the year-end: ' || x.currency || ' ' || public.tfai_sale_money(v_foreign, x.currency)
                         ELSE 'Open bills at the year-end: ' || x.currency || ' ' || public.tfai_sale_money(-v_foreign, x.currency) END || coalesce(' at ' || (r ->> 'rate'), '')
              || CASE WHEN r ->> 'rate_date' <> per.end_date::text THEN ', the rate of ' || (r ->> 'rate_date') ELSE '' END;  -- the last day was no bank day: the day of the rate stands beside it (16.12)
    v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', v_key, 'day', per.end_date, 'what', x.kind, 'label', coalesce(x.name, x.currency), 'amount_minor', abs(v_diff), 'says', v_says,
      'basis', jsonb_build_object('account_id', x.account, 'currency', x.currency, 'foreign_minor', v_foreign, 'rate', r -> 'rate', 'rate_date', r -> 'rate_date', 'book_minor', v_cad, 'value_minor', v_new),
      'lines', CASE WHEN v_diff > 0 THEN jsonb_build_array(jsonb_build_object('account', coalesce(x.chart::text, x.kind), 'debit_minor', v_diff), jsonb_build_object('account', 'EXCHANGE', 'credit_minor', v_diff))
                    ELSE jsonb_build_array(jsonb_build_object('account', 'EXCHANGE', 'debit_minor', -v_diff), jsonb_build_object('account', coalesce(x.chart::text, x.kind), 'credit_minor', -v_diff)) END)));
  END LOOP;
  -- what stands in the books: entries of an earlier press that nothing asks for any more, and the state of each row
  SELECT v_rows || coalesce(jsonb_agg(jsonb_build_object('key', a.key, 'day', (z.e).entry_date, 'what', split_part(a.key, '|', 2), 'label', (z.e).description, 'amount_minor', (z.e).total_minor, 'says', (z.e).description, 'gone', true,
             'lines', (SELECT jsonb_agg((l.value - 'account_id') || jsonb_build_object('account', l.value -> 'account_id') ORDER BY l.n) FROM jsonb_array_elements(public.tfai_act_lines(p_company, (z.e).id)) WITH ORDINALITY l (value, n))) ORDER BY a.key), '[]'::jsonb) INTO v_rows
    FROM public.tfai_book_act a CROSS JOIN LATERAL (SELECT public.tfai_act_entry(p_company, 'YEAR_END', a.key) AS e) z
   WHERE a.company_id = p_company AND a.act = 'YEAR_END' AND a.key LIKE per.end_date || '|%' AND a.key NOT LIKE '%|BACK' AND (z.e).state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) o WHERE o.value ->> 'key' = a.key);
  RETURN (SELECT jsonb_build_object('stops', v_stops, 'carried', v_carried, 'sha', encode(sha256(convert_to(v_rows::text || v_stops::text, 'UTF8')), 'hex'),
      'rows', coalesce(jsonb_agg((q.value - 'gone') || jsonb_strip_nulls(jsonb_build_object('state', s.state, 'entry_no', CASE WHEN (z.e).state = 'POSTED' THEN (z.e).entry_no END, 'back', CASE WHEN q.value ->> 'what' <> 'BANK' AND s.state <> 'GONE' THEN
          jsonb_strip_nulls(jsonb_build_object('day', per.end_date + 1, 'entry_no', CASE WHEN (k.e).state = 'POSTED' THEN (k.e).entry_no END,
            'state', CASE WHEN s.state = 'SAME' AND public.tfai_act_same(p_company, k.e, (t.j ->> 'day')::date, t.j ->> 'says', t.j -> 'lines') = 'SAME' THEN 'BOOKED' WHEN public.tfai_act_day(p_company, per.end_date + 1) THEN 'NEW' ELSE 'WAITS' END)) END)) ORDER BY q.n), '[]'::jsonb))
    FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (value, n) CROSS JOIN LATERAL (SELECT public.tfai_act_entry(p_company, 'YEAR_END', q.value ->> 'key') AS e) z CROSS JOIN LATERAL (SELECT public.tfai_act_entry(p_company, 'YEAR_END', (q.value ->> 'key') || '|BACK') AS e) k
    CROSS JOIN LATERAL (SELECT public.tfai_year_end_turned(p_company, q.value ->> 'key') AS j) t
    CROSS JOIN LATERAL (SELECT CASE WHEN q.value ? 'gone' THEN 'GONE' ELSE public.tfai_act_same(p_company, z.e, per.end_date, q.value ->> 'says', q.value -> 'lines') END AS state) s);
END $fn$;

-- ---- the press
-- The entry of the first day of the next year follows the entry of the last day: written when that year is kept here and open, changed with it, taken out with it.
CREATE FUNCTION public.tfai_year_end_back(p_company uuid, p_user bigint, p_key text, p_reason text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t jsonb := public.tfai_year_end_turned(p_company, p_key); e public.tfai_entry := public.tfai_act_entry(p_company, 'YEAR_END', p_key || '|BACK');
BEGIN
  IF t IS NULL THEN
    IF e.state = 'POSTED' THEN PERFORM public.tfai_act_book(p_company, p_user, 'YEAR_END', p_key || '|BACK', 'JOURNAL', e.entry_date, NULL, NULL, NULL, p_reason); END IF;
  ELSIF e.state = 'POSTED' OR public.tfai_act_day(p_company, (t ->> 'day')::date) THEN
    PERFORM public.tfai_act_book(p_company, p_user, 'YEAR_END', p_key || '|BACK', 'JOURNAL', (t ->> 'day')::date, t ->> 'says', t -> 'lines', NULL, p_reason);
  END IF;
END $fn$;
-- the daily run: the year after was opened since the press
CREATE FUNCTION public.tfai_year_end_due(p_company uuid) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record;
BEGIN
  FOR r IN SELECT a.key, a.made_by_id FROM public.tfai_book_act a CROSS JOIN LATERAL (SELECT public.tfai_year_end_turned(p_company, a.key) AS j) t
            WHERE a.company_id = p_company AND a.act = 'YEAR_END' AND a.key NOT LIKE '%|BACK' AND t.j IS NOT NULL AND public.tfai_act_day(p_company, (t.j ->> 'day')::date)
              AND public.tfai_act_same(p_company, public.tfai_act_entry(p_company, 'YEAR_END', a.key || '|BACK'), (t.j ->> 'day')::date, t.j ->> 'says', t.j -> 'lines') <> 'SAME' ORDER BY a.key LOOP
    BEGIN PERFORM public.tfai_year_end_back(p_company, r.made_by_id, r.key, 'The year-end entry changed.');
    EXCEPTION WHEN OTHERS THEN PERFORM public.tfai_log_put(p_company, 'FAULT', 'E-CALENDAR', 'SYSTEM', false, 'The daily run could not take a year-end entry back (' || SQLSTATE || ').', 'calendar', NULL, NULL);
    END;
  END LOOP;
END $fn$;
CREATE FUNCTION public.tfai_year_end_count(p_company uuid, p_day date) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT count(*) FROM public.tfai_book_act a JOIN public.tfai_entry e ON e.company_id = a.company_id AND e.entry_no = a.entry_no WHERE a.company_id = p_company AND a.act = 'YEAR_END' AND a.key LIKE p_day || '|%'
$fn$;
-- books the set that the person saw. p_undo takes the whole set out.
CREATE FUNCTION public.tfai_year_end_book(p_company uuid, p_user bigint, per public.tfai_fiscal_period, p_seen text, p_reason text, p_undo boolean) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb; r record; v_faults jsonb := '[]'; v_n bigint; v_reason text := btrim(coalesce(p_reason, ''));
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  PERFORM public.tfai_year_closed(p_company, per);
  v_n := public.tfai_year_end_count(p_company, per.end_date);
  IF p_undo THEN
    IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'))); END IF;
    FOR r IN SELECT a.key, (z.e).entry_date AS day FROM public.tfai_book_act a CROSS JOIN LATERAL (SELECT public.tfai_act_entry(p_company, 'YEAR_END', a.key) AS e) z WHERE a.company_id = p_company AND a.act = 'YEAR_END' AND a.key LIKE per.end_date || '|%' AND (z.e).state = 'POSTED' ORDER BY a.key DESC LOOP
      PERFORM public.tfai_act_book(p_company, p_user, 'YEAR_END', r.key, 'JOURNAL', r.day, NULL, NULL, NULL, v_reason);
    END LOOP;
  ELSE
    IF public.tfai_today() <= per.end_date THEN PERFORM public.tfai_refuse('E-YEAR-END', jsonb_build_object('reason', 'RUNNING', 'until', per.end_date)); END IF;
    v := public.tfai_year_end_plan(p_company, per);
    IF p_seen IS DISTINCT FROM v ->> 'sha' THEN PERFORM public.tfai_refuse('E-VALUE-CHANGED', '{"field": "seen"}'); END IF;
    IF v -> 'stops' <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-YEAR-END', jsonb_build_object('reason', 'STOPS', 'items', (SELECT jsonb_agg(DISTINCT s.value -> 'code') FROM jsonb_array_elements(v -> 'stops') s))); END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v -> 'rows') q WHERE q.value ->> 'state' <> 'SAME') THEN v_faults := public.tfai_booking_year(p_company, p_user, ARRAY[per.end_date, per.end_date + 1], v_reason, false); END IF;
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
    IF length(v_reason) < 3 THEN v_reason := 'The year-end entries were worked out again.'; END IF;
    FOR r IN SELECT q.value AS j FROM jsonb_array_elements(v -> 'rows') WITH ORDINALITY q (value, n) ORDER BY q.n LOOP
      PERFORM public.tfai_act_book(p_company, p_user, 'YEAR_END', r.j ->> 'key', 'JOURNAL', per.end_date, r.j ->> 'says', CASE WHEN r.j ->> 'state' <> 'GONE' THEN r.j -> 'lines' END, NULL, v_reason);
      PERFORM public.tfai_year_end_back(p_company, p_user, r.j ->> 'key', v_reason);
    END LOOP;
  END IF;
  IF public.tfai_year_end_count(p_company, per.end_date) = v_n THEN RETURN '{"outcome": "UNCHANGED"}'; END IF;
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN p_undo THEN 'YEAR_END_TAKEN_OUT' ELSE 'YEAR_END_BOOKED' END, 'fiscal_period:' || per.id, jsonb_build_object('day', per.end_date, 'entries', public.tfai_year_end_count(p_company, per.end_date) - v_n));
  RETURN jsonb_build_object('outcome', CASE WHEN p_undo THEN 'TAKEN_OUT' ELSE 'BOOKED' END);
END $fn$;
-- the year is over and its set is not booked, or not as it would be now
CREATE FUNCTION public.tfai_year_end_points(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb; n int;
BEGIN
  IF public.tfai_today() <= per.end_date OR NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN RETURN; END IF;
  v := public.tfai_year_end_plan(p_company, per);
  n := jsonb_array_length(v -> 'stops') + (SELECT count(*) FROM jsonb_array_elements(v -> 'rows') q WHERE q.value ->> 'state' <> 'SAME');
  IF n > 0 THEN RETURN NEXT jsonb_build_object('code', 'YEAR_END_NOT_BOOKED', 'count', n); END IF;
END $fn$;
-- what the page shows: accounts with their names in the three languages, also those that the press would make
CREATE FUNCTION public.tfai_year_end_shown(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb; v_closed boolean := public.tfai_year_locked(p_company, per.end_date) IS NOT NULL;
BEGIN
  IF public.tfai_today() <= per.end_date THEN RETURN jsonb_build_object('state', 'RUNNING', 'until', per.end_date); END IF;
  IF v_closed THEN
    SELECT jsonb_build_object('rows', coalesce(jsonb_agg(jsonb_build_object('key', a.key, 'day', (z.e).entry_date, 'what', CASE WHEN split_part(a.key, '|', 2) = 'DEFERRAL' THEN coalesce((SELECT e.content ->> 'type' FROM public.tfai_register_entry e WHERE e.company_id = p_company AND e.item_id::text = split_part(a.key, '|', 3) ORDER BY e.id DESC LIMIT 1), 'PREPAID') ELSE split_part(a.key, '|', 2) END,
             'label', (z.e).description, 'amount_minor', (z.e).total_minor, 'says', (z.e).description, 'entry_no', (z.e).entry_no, 'state', 'SAME',
             'lines', (SELECT jsonb_agg((l.value - 'account_id') || jsonb_build_object('account', l.value -> 'account_id') ORDER BY l.n) FROM jsonb_array_elements(public.tfai_act_lines(p_company, (z.e).id)) WITH ORDINALITY l (value, n))) ORDER BY a.key), '[]'::jsonb), 'stops', '[]'::jsonb, 'carried', '[]'::jsonb) INTO v
      FROM public.tfai_book_act a CROSS JOIN LATERAL (SELECT public.tfai_act_entry(p_company, 'YEAR_END', a.key) AS e) z WHERE a.company_id = p_company AND a.act = 'YEAR_END' AND a.key LIKE per.end_date || '|%' AND a.key NOT LIKE '%|BACK' AND (z.e).state = 'POSTED';
  ELSE v := public.tfai_year_end_plan(p_company, per); END IF;
  RETURN v || jsonb_build_object('state', CASE WHEN v_closed THEN 'CLOSED' ELSE 'OPEN' END, 'until', per.end_date,
    'rows', (SELECT coalesce(jsonb_agg(q.value || jsonb_build_object('lines', (SELECT jsonb_agg((l.value - 'account') || jsonb_build_object('account', CASE WHEN c.id IS NOT NULL THEN jsonb_build_object('id', c.id, 'name', c.name, 'names', c.names)
                 ELSE (SELECT jsonb_build_object('name', p.name, 'names', jsonb_build_object('zh-Hans', s.zh_hans, 'zh-Hant', s.zh_hant)) FROM public.tfai_book_purposes() p JOIN public.tfai_chart_standard() s ON s.name = p.name WHERE p.purpose = l.value ->> 'account') END) ORDER BY l.n)
               FROM jsonb_array_elements(q.value -> 'lines') WITH ORDINALITY l (value, n) LEFT JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = coalesce(public.tfai_uuid(l.value ->> 'account'), public.tfai_owed_account(p_company, l.value ->> 'account')))) ORDER BY q.n), '[]'::jsonb)
             FROM jsonb_array_elements(v -> 'rows') WITH ORDINALITY q (value, n)))
    || coalesce((SELECT jsonb_build_object('by', public.tfai_person_name(e.recorded_by_id), 'at', e.recorded_at) FROM public.tfai_book_act a JOIN public.tfai_entry e ON e.company_id = a.company_id AND e.entry_no = a.entry_no
                  WHERE a.company_id = p_company AND a.act = 'YEAR_END' AND a.key LIKE per.end_date || '|%' ORDER BY e.recorded_at DESC, e.entry_no DESC LIMIT 1), '{}'::jsonb);
END $fn$;

-- ---- a year after a year that is kept here is kept here too
CREATE OR REPLACE FUNCTION public.tfai_book_open() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  INSERT INTO public.tfai_book (company_id, period_id, source, reason, set_by_id, set_at)
  SELECT NEW.company_id, NEW.id, coalesce(q.source, 'WAVE'), q.reason, q.set_by_id, public.tfai_clock()
    FROM (SELECT 1) one LEFT JOIN LATERAL (SELECT b.source, b.reason, b.set_by_id FROM public.tfai_fiscal_period f JOIN public.tfai_book b ON b.company_id = f.company_id AND b.period_id = f.id
           WHERE f.company_id = NEW.company_id AND f.id <> NEW.id AND f.status <> 'WITHDRAWN' AND f.end_date < NEW.start_date ORDER BY f.end_date DESC LIMIT 1) q ON q.source = 'OWN'
  ON CONFLICT DO NOTHING;
  RETURN NULL;
END $fn$;

-- ---- entries of the CPA
-- In a year whose books are kept here an entry of the CPA goes into the books itself; nobody has to enter it anywhere else. The papers go on showing it as an adjustment.
-- The lock of the books and the one of the year come before the lock of the entries of the CPA.
CREATE FUNCTION public.tfai_cpa_books(p_company uuid, p_period uuid) RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = p_period) THEN RETURN false; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-year-lock:' || p_company, 0));
  RETURN EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = p_period);
END $fn$;
-- The account that a line of the CPA names. An account that is not there yet comes with its group and its code, as in a year of an outside ledger. "Customers owe us" and "We owe suppliers" follow from the invoices and bills.
CREATE FUNCTION public.tfai_cpa_own(p_company uuid, p_user bigint, l jsonb, p_row int, p_ref text) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_name text := btrim(l ->> 'account'); v_code text := btrim(coalesce(l ->> 'gifi_code', '')); v_id uuid; c public.tfai_chart_account;
BEGIN
  SELECT a.account_id INTO v_id FROM public.tfai_book_accounts(p_company) a JOIN public.tfai_chart_account x ON x.company_id = p_company AND x.id = a.account_id WHERE lower(v_name) IN (lower(a.account), lower(a.name)) ORDER BY x.state = 'ACTIVE' DESC, lower(a.account) = lower(v_name) DESC, a.account_id LIMIT 1;
  IF v_id IS NULL THEN
    IF length(v_name) > 60 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account', 'row', p_row, 'max', 60)); END IF;
    IF v_code = '' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'gifi_code', 'row', p_row, 'account', v_name)); END IF;
    IF coalesce(l ->> 'group', '') NOT IN ('ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'group', 'row', p_row, 'account', v_name, 'allowed', '["ASSET", "LIABILITY", "EQUITY", "INCOME", "EXPENSE"]'::jsonb)); END IF;
    IF v_code !~ '^[0-9]{4}$' OR public.tfai_chart_group(CASE WHEN v_code ~ '^[0-9]{4}$' THEN v_code END, NULL) IS DISTINCT FROM l ->> 'group' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'gifi_code', 'rule', 'GROUP', 'row', p_row, 'account', v_name)); END IF;
    v_id := gen_random_uuid();
    PERFORM public.tfai_chart_account_set_do(p_company, p_user, jsonb_build_object('action', 'SAVE', 'new_id', v_id, 'name', v_name, 'group', l ->> 'group', 'gifi_code', v_code, 'reason', left('New account of the adjusting entry ' || p_ref, 400)));
  END IF;
  SELECT x.* INTO c FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.id = v_id;
  IF c.state <> 'ACTIVE' THEN PERFORM public.tfai_refuse('E-ACCOUNT-ARCHIVED', jsonb_build_object('field', 'account', 'row', p_row, 'account', v_name)); END IF;
  IF c.special IN ('RECEIVABLE', 'PAYABLE') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account', 'rule', 'KEPT', 'row', p_row, 'account', v_name)); END IF;
  RETURN (SELECT jsonb_build_object('account', a.account, 'account_id', a.account_id) FROM public.tfai_book_accounts(p_company) a WHERE a.account_id = v_id);
END $fn$;
CREATE FUNCTION public.tfai_cpa_book(p_company uuid, p_user bigint, a public.tfai_cpa_adjustment, p_reason text) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF a.kind <> 'BOOK' THEN RETURN NULL; END IF;
  RETURN public.tfai_act_book(p_company, p_user, 'CPA', a.id::text, 'JOURNAL', a.entry_date, left('Entry of the CPA ' || coalesce(a.reference, a.locator) || coalesce(': ' || nullif(btrim(a.description), ''), ''), 400),
    (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', l.value ->> 'account_id', 'debit_minor', nullif((l.value ->> 'debit_minor')::bigint, 0), 'credit_minor', nullif((l.value ->> 'credit_minor')::bigint, 0))) ORDER BY l.n) FROM jsonb_array_elements(a.lines) WITH ORDINALITY l (value, n)), NULL, p_reason);
END $fn$;

-- ---- the calls of the web app
-- YEAR_END books the set that the page showed, UNDO takes it out, REST books what was confirmed or approved and has no entry yet.
CREATE FUNCTION public.tfai_book_entries_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period; v_action text := coalesce(p ->> 'action', ''); v_reason text; r jsonb; x record; n int := 0; v_no bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF v_action <> ALL ('{YEAR_END,UNDO,REST}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["YEAR_END", "UNDO", "REST"]}'); END IF;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  per := public.tfai_output_period(p_company, p);
  v_reason := public.tfai_note_text(p, 'reason', 400, true);
  IF v_action <> 'REST' THEN
    r := public.tfai_year_end_book(p_company, p_user, per, p ->> 'seen', v_reason, v_action = 'UNDO');
    RETURN r || jsonb_build_object('action', v_action, 'year_end', public.tfai_year_end_shown(p_company, per));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  PERFORM public.tfai_year_closed(p_company, per);
  n := public.tfai_bank_book(p_company, p_user, NULL, '{}', false);
  FOR x IN SELECT t.id FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.pay_date BETWEEN per.start_date AND per.end_date AND (public.tfai_act_entry(p_company, 'PAYROLL', t.id::text)).state IS DISTINCT FROM 'POSTED' ORDER BY t.pay_date, t.id LOOP
    v_no := public.tfai_pay_book(p_company, p_user, x.id, NULL);
    n := n + (v_no IS NOT NULL)::int;
  END LOOP;
  FOR x IN SELECT f.to_date FROM public.tfai_gst_filed(p_company) f WHERE f.to_date BETWEEN per.start_date AND per.end_date AND (public.tfai_act_entry(p_company, 'GST', f.to_date::text)).state IS DISTINCT FROM 'POSTED' ORDER BY f.to_date LOOP
    v_no := public.tfai_gst_book(p_company, p_user, x.to_date, NULL);
    n := n + (v_no IS NOT NULL)::int;
  END LOOP;
  RETURN jsonb_build_object('action', v_action, 'outcome', CASE WHEN n > 0 THEN 'BOOKED' ELSE 'UNCHANGED' END, 'count', n);
END $fn$;
CREATE FUNCTION public.tfai_tool_book_entries_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_book_entries_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  -- an amount of the register may be split by months
  ['public.tfai_register_fields()', $a$('DEFERRAL', 7, 'account', 'ACCOUNT', false),$a$, $a$('DEFERRAL', 7, 'account', 'ACCOUNT', false), ('DEFERRAL', 8, 'split', 'ENUM:DAYS,MONTHS', false),$a$],
  ['public.tfai_report_deferrals(uuid,integer,public.tfai_fiscal_period)', $a$jsonb_build_object('c', e.content, 'src', e.source_id,$a$, $a$jsonb_build_object('c', e.content, 'src', e.source_id, 'no', (SELECT (z.e).entry_no FROM (SELECT public.tfai_act_entry(p_company, 'YEAR_END', per.end_date || '|DEFERRAL|' || e.item_id) AS e) z WHERE (z.e).state = 'POSTED'),$a$],
  ['public.tfai_report_deferrals(uuid,integer,public.tfai_fiscal_period)', $a$ARRAY['Each amount is split by days over the period it belongs to.', 'The entries at the year-end are proposals for the CPA. Reverse them in the next year when the ledger books the document itself.']$a$,
    $a$ARRAY['Each amount is split by days over the period it belongs to; a line that was spread over months, by months.', CASE WHEN EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN 'The entries are booked with the year-end entries and taken back on the first day of the next year.' ELSE 'The entries at the year-end are proposals for the CPA. Reverse them in the next year when the ledger books the document itself.' END]$a$],
  ['public.tfai_report_deferrals(uuid,integer,public.tfai_fiscal_period)', $a$'Proposal for the CPA, not posted'$a$, $a$coalesce('In the books, transaction ' || (x ->> 'no'), 'Proposal for the CPA, not posted')$a$],
  ['public.tfai_report_deferrals(uuid,integer,public.tfai_fiscal_period)', $a$"Worked out by days"$a$, $a$"Worked out by days, or by months where the line says so"$a$],
  ['public.tfai_year_open(uuid,public.tfai_fiscal_period)', $a$UNION ALL SELECT 14, x FROM public.tfai_invest_points(p_company, per) x)$a$, $a$UNION ALL SELECT 14, x FROM public.tfai_invest_points(p_company, per) x
    UNION ALL SELECT 15, x FROM public.tfai_year_end_points(p_company, per) x)$a$],
  -- an entry of the CPA, typed in
  ['public.tfai_cpa_adjustment_enter_do(uuid,bigint,jsonb)', $a$  v_code text;
BEGIN$a$, $a$  v_code text;
  v_own boolean;  -- the books of the year are kept here
  v_acc jsonb;
BEGIN$a$],
  ['public.tfai_cpa_adjustment_enter_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one entry of the CPA at a time$a$, $a$  v_own := public.tfai_cpa_books(p_company, per.id);
  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one entry of the CPA at a time$a$],
  ['public.tfai_cpa_adjustment_enter_do(uuid,bigint,jsonb)', $a$      IF v_tb IS NOT NULL THEN$a$, $a$      IF v_own THEN v_acc := public.tfai_cpa_own(p_company, p_user, l, n, v_ref);
      ELSIF v_tb IS NOT NULL THEN$a$],
  ['public.tfai_cpa_adjustment_enter_do(uuid,bigint,jsonb)', $a$jsonb_build_array(jsonb_build_object('account', v_name, 'debit_minor', v_dr, 'credit_minor', v_cr));$a$, $a$jsonb_build_array(CASE WHEN v_own THEN v_acc ELSE jsonb_build_object('account', v_name) END || jsonb_build_object('debit_minor', v_dr, 'credit_minor', v_cr));$a$],
  ['public.tfai_cpa_adjustment_enter_do(uuid,bigint,jsonb)', $a$  IF v_kind = 'BOOK' THEN c := public.tfai_ledger_change_create($a$, $a$  IF v_kind = 'BOOK' AND NOT v_own THEN c := public.tfai_ledger_change_create($a$],
  ['public.tfai_cpa_adjustment_enter_do(uuid,bigint,jsonb)', $a$  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED') || v_filed;$a$, $a$  IF v_own THEN PERFORM public.tfai_cpa_book(p_company, p_user, a, coalesce(v_why, 'Entry of the CPA.')); END IF;
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED') || v_filed;$a$],
  -- an entry of the CPA, read from a paper
  ['public.tfai_cpa_adjustment_record_do(uuid,bigint,jsonb)', $a$  v_filed jsonb;
BEGIN$a$, $a$  v_filed jsonb;
  v_own boolean;  -- the books of the year are kept here
BEGIN$a$],
  ['public.tfai_cpa_adjustment_record_do(uuid,bigint,jsonb)', $a$  PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$, $a$  v_own := public.tfai_cpa_books(p_company, per.id) AND v_kind = 'BOOK';
  IF v_own AND v_key IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'target_entry_key')); END IF;
  IF v_own AND rec.currency <> 'CAD' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'currency', 'allowed', '["CAD"]'::jsonb)); END IF;
  PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$],
  ['public.tfai_cpa_adjustment_record_do(uuid,bigint,jsonb)', $a$      v_tdr := v_tdr + v_dr;$a$, $a$      IF v_own THEN v_lines := jsonb_set(v_lines, ARRAY[(v_n - 1)::text], (v_lines -> (v_n - 1)) || public.tfai_cpa_own(p_company, p_user, v_lines -> (v_n - 1), v_n, v_loc)); END IF;
      v_tdr := v_tdr + v_dr;$a$],
  ['public.tfai_cpa_adjustment_record_do(uuid,bigint,jsonb)', $a$    c := public.tfai_ledger_change_create(p_company, p_user, 'CPA_ADJUSTMENT', NULL, v_key, v_date, rec.currency, v_lines,
                                          left('CPA adjustment ' || v_loc || CASE WHEN v_desc <> '' THEN ': ' || v_desc
                                                                                  ELSE '' END, 400));$a$, $a$    IF NOT v_own THEN c := public.tfai_ledger_change_create(p_company, p_user, 'CPA_ADJUSTMENT', NULL, v_key, v_date, rec.currency, v_lines,
                                          left('CPA adjustment ' || v_loc || CASE WHEN v_desc <> '' THEN ': ' || v_desc
                                                                                  ELSE '' END, 400)); END IF;$a$],
  ['public.tfai_cpa_adjustment_record_do(uuid,bigint,jsonb)', $a$  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED') || v_filed;$a$, $a$  IF v_own THEN PERFORM public.tfai_cpa_book(p_company, p_user, a, coalesce(v_why, 'Entry of the CPA.')); END IF;
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED') || v_filed;$a$],
  ['public.tfai_cpa_adjustment_withdraw_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one CPA decision at a time$a$, $a$  PERFORM public.tfai_cpa_books(p_company, (SELECT x.period_id FROM public.tfai_cpa_adjustment x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'adjustment_id')));
  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one CPA decision at a time$a$],
  ['public.tfai_cpa_adjustment_withdraw_do(uuid,bigint,jsonb)', $a$  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'WITHDRAWN');$a$, $a$  IF (public.tfai_act_entry(p_company, 'CPA', a.id::text)).state = 'POSTED' THEN PERFORM public.tfai_act_book(p_company, p_user, 'CPA', a.id::text, 'JOURNAL', a.entry_date, NULL, NULL, NULL, left('CPA adjustment withdrawn: ' || (b ->> 'reason'), 400)); END IF;
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'WITHDRAWN');$a$],
  ['public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment)', $a$'description', nullif(a.description, ''), 'reference', a.reference,$a$, $a$'description', nullif(a.description, ''), 'reference', a.reference,
    'entry_no', (SELECT (z.e).entry_no FROM (SELECT public.tfai_act_entry(a.company_id, 'CPA', a.id::text) AS e) z WHERE (z.e).state = 'POSTED'),$a$],
  ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)', $a$  IF v_state NOT IN ('IDENTIFIED', 'VERIFIED_IN_LEDGER') THEN RETURN jsonb_build_object('place', 'NONE', 'basis', v_state); END IF;$a$, $a$  IF v_state NOT IN ('IDENTIFIED', 'VERIFIED_IN_LEDGER') THEN RETURN jsonb_build_object('place', 'NONE', 'basis', v_state); END IF;
  IF (public.tfai_act_entry(p_company, 'CPA', a.id::text)).state = 'POSTED' THEN RETURN '{"place": "IN_BOOKS", "basis": "OWN_BOOKS"}'; END IF;$a$],
  ['public.tfai_ledger_close_item(uuid,public.tfai_fiscal_period,jsonb)', $a$WHERE x ->> 'state' IN ('IDENTIFIED', 'REQUEST_CANCELLED');$a$, $a$WHERE x ->> 'state' IN ('IDENTIFIED', 'REQUEST_CANCELLED') AND x ->> 'entry_no' IS NULL;  -- an entry in own books is there$a$],
  -- where the entries of the CPA are read: in own books they are rows of the ledger and stay marked as the CPA's
  ['public.tfai_book_row(uuid,date,date)', $a$'OWN', b.entry_no, jsonb_build_object('entry_no', b.entry_no, 'version_no', b.version_no, 'line_no', b.line_no, 'kind', b.kind)$a$,
    $a$CASE WHEN t.key IS NULL THEN 'OWN' ELSE 'CPA' END, b.entry_no, jsonb_build_object('entry_no', b.entry_no, 'version_no', b.version_no, 'line_no', b.line_no, 'kind', b.kind) || CASE WHEN t.key IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('adjustment_id', t.key) END$a$],
  ['public.tfai_book_row(uuid,date,date)', $a$JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = b.account_id$a$, $a$JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = b.account_id
    LEFT JOIN public.tfai_book_act t ON t.company_id = p_company AND t.entry_no = b.entry_no AND t.act = 'CPA'$a$],
  ['public.tfai_rec_rows(uuid,date,date)', $a$(n.origin = 'OWN' OR EXISTS$a$, $a$(n.entry_no IS NOT NULL OR EXISTS$a$],
  ['public.tfai_invoice_gl(uuid,date,date)', $a$a.account, coalesce(o.role, 'OTHER'), b.debit$a$, $a$a.account, CASE WHEN o.role IN ('COST', 'ASSET', 'INCOME', 'NO_INVOICE') AND EXISTS (SELECT 1 FROM public.tfai_book_act t WHERE t.company_id = p_company AND t.entry_no = b.entry_no) THEN 'OTHER' ELSE coalesce(o.role, 'OTHER') END, b.debit$a$],
  ['public.tfai_paper_trial(uuid,public.tfai_fiscal_period,jsonb)', $a$j ->> 'place' = 'NOT_IN_LEDGER' AND (j ->> 'reclass')::boolean$a$, $a$j ->> 'place' IN ('NOT_IN_LEDGER', 'IN_BOOKS') AND (j ->> 'reclass')::boolean$a$],
  ['public.tfai_paper_trial(uuid,public.tfai_fiscal_period,jsonb)', $a$WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger, added here'$a$, $a$WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger, added here' WHEN 'IN_BOOKS' THEN 'In the books, shown here as an adjustment'$a$],
  ['public.tfai_report_adjustments(uuid,integer,public.tfai_fiscal_period)', $a$WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger yet'$a$, $a$WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger yet' WHEN 'IN_BOOKS' THEN 'In the books'$a$],
  ['public.tfai_paper_lead(uuid,public.tfai_fiscal_period,jsonb,text,jsonb)', $a$CASE b.origin WHEN 'CPA' THEN 'Entry of the CPA, not in the ledger' ELSE 'Ledger' END$a$, $a$CASE WHEN b.origin <> 'CPA' THEN 'Ledger' WHEN b.entry_no IS NOT NULL THEN 'Entry of the CPA, in the books' ELSE 'Entry of the CPA, not in the ledger' END$a$],
  ['public.tfai_paper_list_do(uuid,bigint,jsonb)', $a$'gate', x -> 'gate',$a$, $a$'own', CASE WHEN EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN true END, 'gate', x -> 'gate',$a$],
  ['public.tfai_paper_list_do(uuid,bigint,jsonb)', $a$jsonb_build_object('account', m.account_code,$a$, $a$jsonb_build_object('id', m.account_id, 'account', m.account_code,$a$],
  ['public.tfai_paper_list_do(uuid,bigint,jsonb)', $a$FROM public.tfai_gifi_map(p_company) m WHERE m.active)$a$, $a$FROM (SELECT g.account_code, g.account_name, g.account_type, g.gifi_code, g.gifi_basis, g.line_no::bigint AS line_no, NULL::uuid AS account_id FROM public.tfai_gifi_map(p_company) g WHERE g.active AND NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id)
               UNION ALL SELECT a.account, a.name, a.type, a.gifi_code, CASE WHEN a.gifi_code IS NOT NULL THEN 'CHART' END, row_number() OVER (ORDER BY array_position('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[], k.grp), a.gifi_code, lower(a.name)), k.id FROM public.tfai_book_accounts(p_company) a
                           JOIN public.tfai_chart_account k ON k.company_id = p_company AND k.id = a.account_id AND k.state = 'ACTIVE' AND k.special IS DISTINCT FROM 'RECEIVABLE' AND k.special IS DISTINCT FROM 'PAYABLE'
                          WHERE EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id)) m)$a$],
  ['public.tfai_call_entry_app(jsonb,text,text)', $a$'bank_files_do'$a$, $a$'bank_files_do', 'book_entries_do'$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(act_same$|year_end_|cpa_(books|own|book)$|book_entries_do$|tool_book_entries_do$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_)?book_entries_do\(' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('book_entries_do', 'tfai_tool_book_entries_do', true, 'DENY_BOOK_ENTRIES_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,fiscal_year,period_end,seen,reason}', '{"fiscal_year": {"type": "integer"}}', 'NO', 'ANY',
   'Only for a person in the web app, for a fiscal year whose ledger is kept here: book the year-end entries that book_check showed (YEAR_END with seen; pressed again after a change, the new set replaces the old one), take the set out (UNDO with a reason), or book what was confirmed or approved and has no entry yet (REST).');
