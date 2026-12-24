-- WP-18 (FU-56 to FU-59): the figures of a reporting period under both methods, the draft of its return, what became of it, the
-- account with the CRA, and the instalments. Every document is read from the runs of WP-13; nothing here keeps a second register.

-- ---------------------------------------------------------------------------- 1. the documents of a period (FU-56, TAX-006, TAX-007)
-- one key for a document through all corrections of its reading: the first record of the chain; rent and allowance have no record
CREATE FUNCTION public.tfai_gst_document_key(p_company uuid, d jsonb) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH RECURSIVE c AS (
    SELECT r.id, r.supersedes_id FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.id = (d ->> 'record_id')::uuid
    UNION ALL SELECT r.id, r.supersedes_id FROM c JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = c.supersedes_id)
  SELECT coalesce((SELECT c.id::text FROM c WHERE c.supersedes_id IS NULL), d ->> 'id')
$fn$;

CREATE FUNCTION public.tfai_gst_documents(p_company uuid, p_side text, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT d || jsonb_build_object('key', public.tfai_gst_document_key(p_company, d)) FROM public.tfai_fiscal_period f CROSS JOIN LATERAL (SELECT (public.tfai_invoice_latest(p_company, p_side, f.id)).result AS r) q CROSS JOIN LATERAL jsonb_array_elements(q.r -> 'documents') d
   WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date <= p_to AND f.end_date >= p_from
     AND (d ->> 'issue')::date BETWEEN p_from AND p_to AND d ->> 'payment' <> 'NOT_NEEDED'
   ORDER BY d ->> 'issue', d ->> 'id'
$fn$;

-- the filed return that counts for each period: the last one recorded
CREATE FUNCTION public.tfai_gst_filed(p_company uuid) RETURNS SETOF public.tfai_gst_event
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT DISTINCT ON (e.to_date) e.* FROM public.tfai_gst_events(p_company) e WHERE e.kind = 'FILED' ORDER BY e.to_date, e.id DESC $fn$;

-- the rate a sale was charged at, from its own amounts
CREATE FUNCTION public.tfai_gst_rate_of(p_value bigint, p_tax bigint, p_day date) RETURNS numeric
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT r.rate FROM (SELECT DISTINCT t.rate FROM public.tfai_sales_tax_rates() t WHERE p_day BETWEEN t.from_date AND t.to_date) r
   WHERE p_tax > 0 AND p_value > p_tax ORDER BY abs(r.rate - p_tax * 100.0 / (p_value - p_tax)), r.rate LIMIT 1
$fn$;

-- The tax credits a return of this period may hold. A document counts by the method in force on its own day: under the Quick Method only
-- capital assets. One from an earlier period comes in when that period was filed from a draft that did not hold it and the time limit is
-- open: until the return of the last period that ends within four years after the end of its own period (CRA, input tax credits, 2026-10-14).
CREATE FUNCTION public.tfai_gst_credits(p_company uuid, p_from date, p_to date, p_method text) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH per AS MATERIALIZED (SELECT * FROM public.tfai_gst_periods(p_company) q WHERE q.to_date <= p_to AND p_to <= (q.to_date + 1 + interval '4 years')::date - 1),
  filed AS MATERIALIZED (SELECT * FROM public.tfai_gst_filed(p_company)),
  held AS MATERIALIZED (SELECT c ->> 'key' AS key FROM filed f JOIN public.tfai_gst_return r ON r.company_id = p_company AND r.id = f.return_id CROSS JOIN LATERAL jsonb_array_elements(r.result -> 'credits') c WHERE f.to_date <> p_to),
  docs AS (SELECT d, per.from_date, per.to_date FROM per CROSS JOIN LATERAL public.tfai_gst_documents(p_company, 'EXPENSE', per.from_date, per.to_date) d
            WHERE (per.from_date, per.to_date) = (p_from, p_to) OR EXISTS (SELECT 1 FROM filed f WHERE f.to_date = per.to_date AND f.return_id IS NOT NULL))
  SELECT jsonb_build_object('id', d -> 'id', 'key', d -> 'key', 'source_id', d -> 'source_id', 'issue', d -> 'issue', 'party', d -> 'party', 'number', d -> 'number', 'value', d -> 'value', 'tax', d -> 'tax_value', 'itc', d -> 'itc', 'share', d -> 'share',
           'kind', d -> 'cost_kind', 'use', d -> 'use', 'ledger', d -> 'ledger', 'period', docs.to_date)
    FROM docs
   WHERE (d ->> 'itc')::bigint > 0 AND NOT EXISTS (SELECT 1 FROM held h WHERE h.key = d ->> 'key')
     AND (d ->> 'cost_kind' = 'ASSET' OR 'REGULAR' = CASE WHEN docs.to_date = p_to THEN p_method ELSE coalesce((public.tfai_gst_method_on(p_company, (d ->> 'issue')::date)).method, 'REGULAR') END)
   ORDER BY d ->> 'issue', d ->> 'party', d ->> 'id'
$fn$;

-- ---------------------------------------------------------------------------- 2. the limits of the Quick Method (FU-55, FU-57)
-- Sales with tax of the first four and of the last four of the five fiscal quarters before a day, with the associated companies; one of
-- the two at or below $400,000 is enough (RC4058). months: how many of the fifteen the invoice runs know.
CREATE FUNCTION public.tfai_gst_quick_test(p_company uuid, p_day date, p_associated bigint) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH q AS (SELECT k, (p_day - make_interval(months => 3 * k))::date AS a, (p_day - make_interval(months => 3 * (k - 1)))::date - 1 AS b FROM generate_series(1, 5) k),
  s AS (SELECT q.k, (SELECT coalesce(sum((d ->> 'value')::bigint), 0) FROM public.tfai_gst_documents(p_company, 'INCOME', q.a, q.b) d) AS v,
               EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND q.a BETWEEN f.start_date AND f.end_date AND (public.tfai_invoice_latest(p_company, 'INCOME', f.id)).id IS NOT NULL) AS known FROM q),
  t AS (SELECT sum(v) FILTER (WHERE k >= 2) + p_associated AS one, sum(v) FILTER (WHERE k <= 4) + p_associated AS two, count(*) FILTER (WHERE known) AS n FROM s)
  SELECT jsonb_build_object('before', p_day, 'first_four', one, 'last_four', two, 'limit', 40000000, 'ok', least(one, two) <= 40000000, 'quarters_known', n) FROM t
$fn$;

-- ---------------------------------------------------------------------------- 3. the lines of a return (FU-56, FU-57, TAX-006, TAX-008)
-- p_method: the method to use; the one in force when left out
CREATE FUNCTION public.tfai_gst_compute(p_company uuid, p_from date, p_to date, p_method text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  g record := public.tfai_gst_registration(p_company);
  m public.tfai_gst_method := public.tfai_gst_method_on(p_company, p_from);
  v_method text := coalesce(p_method, m.method, 'REGULAR');
  v_cat text := coalesce(m.category, 'SERVICES');
  f public.tfai_fiscal_period;
  v_place numeric;
  v_sales jsonb;
  v_credits jsonb;
  v_taxed bigint;
  v_top record;
  r record;
  v_rates jsonb := '[]'::jsonb;
  v_used bigint := 0;
  v_first bigint := 0;
  v_base bigint;
  l101 bigint := 0;
  l103 bigint := 0;
  l104 bigint;
  l106 bigint;
  l107 bigint;
  l110 bigint;
  v_net bigint;
BEGIN
  SELECT * INTO f FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN' AND p_to BETWEEN x.start_date AND x.end_date;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', d -> 'id', 'key', d -> 'key', 'source_id', d -> 'source_id', 'issue', d -> 'issue', 'party', d -> 'party', 'number', d -> 'number', 'value', d -> 'value', 'tax', d -> 'tax_value', 'ledger', d -> 'ledger',
           'rate', public.tfai_gst_rate_of((d ->> 'value')::bigint, (d ->> 'tax_value')::bigint, (d ->> 'issue')::date))), '[]'::jsonb) INTO v_sales
    FROM public.tfai_gst_documents(p_company, 'INCOME', p_from, p_to) d WHERE d ->> 'value' IS NOT NULL;
  SELECT coalesce(jsonb_agg(c), '[]'::jsonb), coalesce(sum((c ->> 'itc')::bigint), 0) INTO v_credits, l106 FROM public.tfai_gst_credits(p_company, p_from, p_to, v_method) c;
  SELECT coalesce(sum(e.amount_minor) FILTER (WHERE e.kind = 'ADJUSTMENT' AND e.detail ->> 'line' = '104'), 0), coalesce(sum(e.amount_minor) FILTER (WHERE e.kind = 'ADJUSTMENT' AND e.detail ->> 'line' = '107'), 0),
         coalesce(sum(e.amount_minor) FILTER (WHERE e.kind = 'INSTALMENT'), 0) INTO l104, l107, l110 FROM public.tfai_gst_events(p_company) e WHERE e.to_date = p_to;
  IF v_method = 'REGULAR' THEN
    SELECT coalesce(round(sum((x ->> 'value')::bigint - (x ->> 'tax')::bigint) / 100.0) * 100, 0), coalesce(sum((x ->> 'tax')::bigint), 0) INTO l101, l103 FROM jsonb_array_elements(v_sales) x;
  ELSE
    SELECT t.rate INTO v_place FROM public.tfai_sales_tax_rates() t WHERE t.place = coalesce(g.province, 'ON') AND p_from BETWEEN t.from_date AND t.to_date;
    SELECT coalesce(sum((x ->> 'value')::bigint), 0) INTO v_taxed FROM jsonb_array_elements(v_sales) x WHERE (x ->> 'rate') IS NOT NULL;
    -- one rate for all when at least 90% of the sales with tax were charged at it (RC4058)
    SELECT (x ->> 'rate')::numeric AS rate, sum((x ->> 'value')::bigint) AS v INTO v_top FROM jsonb_array_elements(v_sales) x WHERE (x ->> 'rate') IS NOT NULL GROUP BY 1 ORDER BY 2 DESC, 1 DESC LIMIT 1;
    FOR r IN
      SELECT q.supply, q.v, z.rate, z.credit FROM (
        SELECT CASE WHEN v_top.v * 10 >= v_taxed * 9 THEN v_top.rate ELSE (x ->> 'rate')::numeric END AS supply, sum((x ->> 'value')::bigint) AS v FROM jsonb_array_elements(v_sales) x WHERE (x ->> 'rate') IS NOT NULL GROUP BY 1) q
        JOIN public.tfai_gst_quick_rates() z ON z.category = v_cat AND z.place_rate = v_place AND z.supply_rate = q.supply ORDER BY q.supply
    LOOP
      v_base := round(r.v / 100.0) * 100;  -- line 101 is in whole dollars
      l101 := l101 + v_base;
      l103 := l103 + round(v_base * r.rate / 100);
      l106 := l106 + round(v_base * r.credit / 100);
      v_rates := v_rates || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('charged', r.supply, 'sales', v_base, 'rate', r.rate, 'remit', round(v_base * r.rate / 100), 'credit_rate', nullif(r.credit, 0), 'credit', nullif(round(v_base * r.credit / 100), 0))));
    END LOOP;
    -- 1% of the first $30,000 of a fiscal year, when the method was in force at its beginning or on the day of registration
    IF coalesce((public.tfai_gst_method_on(p_company, greatest(f.start_date, g.since))).method = 'QUICK', false) OR (p_method = 'QUICK' AND m.method IS DISTINCT FROM 'QUICK' AND p_from = greatest(f.start_date, g.since)) THEN
      SELECT coalesce(sum((d ->> 'value')::bigint), 0) INTO v_used FROM public.tfai_gst_documents(p_company, 'INCOME', greatest(f.start_date, g.since), p_from - 1) d WHERE (d ->> 'tax_value')::bigint > 0;
      v_first := greatest(least(3000000 - v_used, l101), 0);
      l107 := l107 + round(v_first / 100.0);
    END IF;
  END IF;
  v_net := l103 + l104 - l106 - l107;
  RETURN jsonb_build_object('method', v_method, 'from', p_from, 'to', p_to,
    'lines', jsonb_build_object('101', l101, '103', l103, '104', l104, '105', l103 + l104, '106', l106, '107', l107, '108', l106 + l107, '109', v_net, '110', l110, '114', greatest(l110 - v_net, 0), '115', greatest(v_net - l110, 0)),
    'sales', v_sales, 'credits', v_credits)
    || CASE WHEN v_method = 'QUICK' THEN jsonb_build_object('category', v_cat, 'rates', v_rates, 'first_dollars', v_first) ELSE '{}'::jsonb END;
END
$fn$;

-- What keeps tax out of the return, with the amount at stake; the ledger's tax accounts beside the documents; both methods beside each other.
CREATE FUNCTION public.tfai_gst_checks(p_company uuid, p_from date, p_to date, p_result jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m public.tfai_gst_method := public.tfai_gst_method_on(p_company, p_from);
  v_other jsonb := public.tfai_gst_compute(p_company, p_from, p_to, CASE p_result ->> 'method' WHEN 'QUICK' THEN 'REGULAR' ELSE 'QUICK' END);
  v_held jsonb;
  v_tie jsonb;
  v_covers boolean := public.tfai_invoice_ledger_covers(p_company, 'EXPENSE', p_to) AND public.tfai_invoice_ledger_covers(p_company, 'INCOME', p_to);
  v_wait int;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('side', q.side, 'id', q.d -> 'id', 'source_id', q.d -> 'source_id', 'issue', q.d -> 'issue', 'party', q.d -> 'party', 'number', q.d -> 'number', 'value', q.d -> 'value', 'tax', q.d -> 'tax_value',
           'stake', q.stake, 'codes', q.codes) ORDER BY q.side DESC, q.stake DESC, q.d ->> 'issue', q.d ->> 'id'), '[]'::jsonb) INTO v_held FROM (
    SELECT 'EXPENSE' AS side, d, round((d ->> 'tax_value')::bigint * (d ->> 'share')::numeric / 100 * CASE d ->> 'cost_kind' WHEN 'MEALS' THEN 0.5 ELSE 1 END) AS stake,
           (SELECT coalesce(jsonb_agg(DISTINCT x -> 'code'), '[]'::jsonb) FROM jsonb_array_elements(d -> 'findings') x) AS codes
      FROM public.tfai_gst_documents(p_company, 'EXPENSE', p_from, p_to) d
     WHERE (d ->> 'tax_value')::bigint > 0 AND (d ->> 'itc')::bigint = 0 AND (d ->> 'share')::numeric > 0 AND (p_result ->> 'method' = 'REGULAR' OR d ->> 'cost_kind' = 'ASSET') AND d -> 'findings' <> '[]'::jsonb
    UNION ALL
    SELECT 'INCOME', d, coalesce((d ->> 'tax_value')::bigint, 0), z.codes FROM public.tfai_gst_documents(p_company, 'INCOME', p_from, p_to) d
      CROSS JOIN LATERAL (SELECT jsonb_agg(DISTINCT x -> 'code') AS codes FROM jsonb_array_elements(d -> 'findings') x WHERE NOT x ? 'accepted' AND x ->> 'code' IN ('NO_TAX_CHARGED', 'WRONG_RATE', 'TAX_NOT_REGISTERED', 'BAD_ARITHMETIC', 'DUPLICATE', 'RATE_MISSING')) z
     WHERE z.codes IS NOT NULL
    UNION ALL
    SELECT 'INCOME', d, coalesce((d ->> 'tax_value')::bigint, 0), '["WRITTEN_OFF"]' FROM public.tfai_gst_documents(p_company, 'INCOME', p_from, p_to) d WHERE d ->> 'status' = 'WRITTEN_OFF' AND p_result ->> 'method' = 'REGULAR') q;
  -- the entries of the tax accounts: beside income, beside a cost or an asset, or neither (paid to or received from the CRA, corrections)
  WITH gl AS (SELECT * FROM public.tfai_invoice_gl(p_company, p_from, p_to)),
  e AS (SELECT entry_date, description, bool_or(role = 'INCOME') AS inc, bool_or(role IN ('COST', 'ASSET', 'NO_INVOICE')) AS cost, bool_and(role = 'TAX') AS alone FROM gl GROUP BY 1, 2),
  t AS (SELECT gl.credit, gl.debit, CASE WHEN e.inc THEN 'S' WHEN e.cost THEN 'C' WHEN e.alone THEN 'A' ELSE 'O' END AS c FROM gl JOIN e USING (entry_date, description) WHERE gl.role = 'TAX')
  SELECT jsonb_build_object('state', CASE WHEN v_covers THEN 'CHECKED' ELSE 'NOT_CHECKED' END,
      'collected_ledger', coalesce(sum(CASE WHEN c = 'S' THEN credit - debit WHEN c = 'A' THEN credit END), 0), 'collected_documents', (SELECT coalesce(sum((x ->> 'tax')::bigint), 0) FROM jsonb_array_elements(p_result -> 'sales') x),
      'input_ledger', coalesce(sum(CASE WHEN c = 'C' THEN debit - credit WHEN c = 'A' THEN debit END), 0), 'input_documents', (SELECT coalesce(sum((d ->> 'itc')::bigint), 0) FROM public.tfai_gst_documents(p_company, 'EXPENSE', p_from, p_to) d),
      'other_ledger', coalesce(sum(credit - debit) FILTER (WHERE c = 'O'), 0)) INTO v_tie FROM t;
  SELECT coalesce(sum((x.r #>> '{counts,unconfirmed}')::int), 0) INTO v_wait FROM public.tfai_fiscal_period f, unnest('{EXPENSE,INCOME}'::text[]) s, LATERAL (SELECT (public.tfai_invoice_latest(p_company, s, f.id)).result AS r) x
   WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND p_to BETWEEN f.start_date AND f.end_date;
  RETURN jsonb_build_object('held', v_held, 'tie', v_tie, 'unconfirmed', v_wait, 'compare', jsonb_build_object(p_result ->> 'method', p_result #> '{lines,109}', v_other ->> 'method', v_other #> '{lines,109}'),
    'quick_test', public.tfai_gst_quick_test(p_company, p_from, coalesce(m.associated_minor, 0)));
END
$fn$;

-- a filed return stays as it is; what the documents say now is set beside it (FU-58, TAX-010)
CREATE FUNCTION public.tfai_gst_changes(p_company uuid, e public.tfai_gst_event) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT result FROM public.tfai_gst_return x WHERE x.company_id = p_company AND x.id = e.return_id),
  a AS (SELECT x FROM r, jsonb_array_elements(r.result -> 'sales') x),
  b AS (SELECT d FROM public.tfai_gst_documents(p_company, 'INCOME', e.from_date, e.to_date) d),
  c AS (SELECT x FROM r, jsonb_array_elements(r.result -> 'credits') x),
  s AS (SELECT CASE WHEN a.x IS NULL THEN 'SALE_ADDED' WHEN b.d IS NULL THEN 'SALE_GONE' ELSE 'SALE_CHANGED' END AS code, coalesce(b.d, a.x) AS z, coalesce((a.x ->> 'tax')::bigint, 0) AS was, coalesce((b.d ->> 'tax_value')::bigint, 0) AS now,
               coalesce((a.x ->> 'value')::bigint, 0) <> coalesce((b.d ->> 'value')::bigint, 0) AS other
          FROM a FULL JOIN b ON a.x ->> 'key' = b.d ->> 'key'),
  k AS (SELECT CASE WHEN d.d IS NULL THEN 'CREDIT_GONE' ELSE 'CREDIT_CHANGED' END AS code, c.x AS z, (c.x ->> 'itc')::bigint AS was, coalesce((d.d ->> 'itc')::bigint, 0) AS now
          FROM c LEFT JOIN LATERAL (SELECT d FROM public.tfai_gst_documents(p_company, 'EXPENSE', (c.x ->> 'issue')::date - 400, (c.x ->> 'issue')::date + 400) d WHERE d ->> 'key' = c.x ->> 'key' LIMIT 1) d ON true)
  SELECT coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'id', q.z -> 'id', 'source_id', q.z -> 'source_id', 'party', q.z -> 'party', 'number', q.z -> 'number', 'issue', q.z -> 'issue', 'was', q.was, 'now', q.now) ORDER BY q.code, q.z ->> 'issue', q.z ->> 'id'), '[]'::jsonb)
    FROM (SELECT code, z, was, now FROM s WHERE EXISTS (SELECT 1 FROM r) AND (was <> now OR (other AND now + was > 0) OR (code <> 'SALE_CHANGED' AND was + now > 0)) UNION ALL SELECT * FROM k WHERE was <> now) q
$fn$;

-- ---------------------------------------------------------------------------- 4. the account with the CRA (FU-58, TAX-024)
-- one row for each movement, in the order of the days; plus is owed to the CRA. A filed return counts on its day, a later assessment with the difference.
CREATE FUNCTION public.tfai_gst_account(p_company uuid) RETURNS TABLE (event_id bigint, day date, kind text, to_date date, amount bigint, balance numeric)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH n AS (SELECT e.id, e.day, e.kind, e.to_date, e.amount_minor, coalesce((e.detail ->> 'interest_minor')::bigint, 0) + coalesce((e.detail ->> 'penalty_minor')::bigint, 0) AS more,
                    lag(e.amount_minor) OVER (PARTITION BY e.to_date ORDER BY e.day, e.kind = 'ASSESSED', e.id) AS before
               FROM public.tfai_gst_events(p_company) e WHERE e.kind IN ('FILED', 'ASSESSED')),
  m AS (SELECT n.id, n.day, n.kind, n.to_date, n.amount_minor - coalesce(n.before, 0) + n.more AS amount FROM n
        UNION ALL SELECT e.id, e.day, e.kind, e.to_date, CASE e.kind WHEN 'REFUND' THEN e.amount_minor ELSE -e.amount_minor END FROM public.tfai_gst_events(p_company) e WHERE e.kind IN ('PAID', 'INSTALMENT', 'REFUND'))
  SELECT m.id, m.day, m.kind, m.to_date, m.amount, sum(m.amount) OVER (ORDER BY m.day, m.id) FROM m ORDER BY m.day, m.id
$fn$;

-- the bank and card lines that look like GST/HST with the CRA and are not recorded yet, with the period they fit
CREATE FUNCTION public.tfai_gst_lines(p_company uuid, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS (SELECT x, s FROM unnest('{EXPENSE,INCOME}'::text[]) s CROSS JOIN LATERAL public.tfai_invoice_lines(p_company, s, p_from, p_to) x WHERE x ->> 'cur' = 'CAD'),
  net AS (SELECT DISTINCT ON (e.to_date) e.to_date, e.day, e.amount_minor + coalesce((e.detail ->> 'interest_minor')::bigint, 0) + coalesce((e.detail ->> 'penalty_minor')::bigint, 0) AS v FROM public.tfai_gst_events(p_company) e WHERE e.kind IN ('FILED', 'ASSESSED') ORDER BY e.to_date, e.kind = 'ASSESSED' DESC, e.id DESC),
  open AS (SELECT n.to_date, n.day, n.v + coalesce((SELECT sum(CASE e.kind WHEN 'REFUND' THEN e.amount_minor ELSE -e.amount_minor END) FROM public.tfai_gst_events(p_company) e WHERE e.to_date = n.to_date AND e.kind IN ('PAID', 'INSTALMENT', 'REFUND')), 0) AS v FROM net n)
  SELECT jsonb_strip_nulls(jsonb_build_object('line_id', x -> 'id', 'day', x -> 'date', 'text', x -> 'descr', 'account', x -> 'account', 'amount_minor', x -> 'amt', 'kind', CASE s WHEN 'EXPENSE' THEN 'PAID' ELSE 'REFUND' END, 'period_end', o.to_date))
    FROM l LEFT JOIN LATERAL (SELECT open.to_date FROM open WHERE open.v = CASE s WHEN 'EXPENSE' THEN (x ->> 'amt')::bigint ELSE -(x ->> 'amt')::bigint END AND (x ->> 'date')::date BETWEEN open.to_date AND open.to_date + 540 ORDER BY abs((x ->> 'date')::date - open.day), open.to_date LIMIT 1) o ON true
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_gst_events(p_company) e WHERE e.line_id = (x ->> 'id')::uuid)
     AND (x ->> 'descr' ~* '\m(gst|hst|tps|tvh)(34)?\M' OR (o.to_date IS NOT NULL AND x ->> 'descr' ~* '\m(receiver general|canada revenue|revenue canada|cra|canada)\M'))
     AND x ->> 'descr' ~* '\m(receiver general|canada|cra|gst|hst|tps|tvh)(34)?\M'
   ORDER BY x ->> 'date', x ->> 'id'
$fn$;

-- ---------------------------------------------------------------------------- 5. the instalments of a fiscal year (FU-59, TAX-022)
-- An annual filer whose net tax of the year before is $3,000 or more: a quarter of it within a month after each fiscal quarter. The net
-- tax of a first year shorter than a year is raised to a full year (CRA, instalments, 2025-06-20 and 2026-04-09).
CREATE FUNCTION public.tfai_gst_instalments(p_company uuid, p_start date, p_end date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b record := public.tfai_gst_basis(p_company);
  q record;
  v_net bigint;
  v_basis text;
  v_days int;
  v_year bigint;
  v_paid bigint;
  v_due jsonb;
  v_part bigint;
  v_left bigint;
BEGIN
  IF b.basis IS DISTINCT FROM 'ANNUAL' THEN RETURN jsonb_build_object('state', 'NOT_APPLICABLE', 'why', 'NOT_ANNUAL'); END IF;
  SELECT * INTO q FROM public.tfai_gst_periods(p_company) x WHERE x.to_date = p_start - 1;
  IF q.to_date IS NULL THEN RETURN jsonb_build_object('state', 'NOT_APPLICABLE', 'why', 'FIRST_YEAR'); END IF;
  SELECT e.amount_minor, e.kind INTO v_net, v_basis FROM public.tfai_gst_events(p_company) e WHERE e.to_date = q.to_date AND e.kind IN ('FILED', 'ASSESSED') ORDER BY e.kind = 'ASSESSED' DESC, e.id DESC LIMIT 1;
  IF v_net IS NULL THEN v_net := (public.tfai_gst_compute(p_company, q.from_date, q.to_date, NULL) #>> '{lines,109}')::bigint; v_basis := 'DRAFT'; END IF;
  v_days := q.to_date - q.from_date + 1;
  v_year := CASE WHEN v_days < 360 THEN round(v_net * 365.0 / v_days) ELSE v_net END;
  IF v_year < 300000 THEN RETURN jsonb_build_object('state', 'NOT_REQUIRED', 'net_tax', v_net, 'yearly', v_year, 'basis', v_basis, 'before', q.to_date, 'setting', b.instalments); END IF;
  SELECT coalesce(sum(e.amount_minor), 0) INTO v_paid FROM public.tfai_gst_events(p_company) e WHERE e.kind = 'INSTALMENT' AND e.to_date = p_end;
  v_part := round(v_year / 4.0);
  v_left := v_paid;
  SELECT jsonb_agg(jsonb_build_object('quarter_end', z.e, 'due', (z.e + 1 + interval '1 month')::date - 1, 'amount', CASE WHEN z.k = 0 THEN v_year - 3 * v_part ELSE v_part END,
           'paid', greatest(least(v_paid - (3 - z.k) * v_part, CASE WHEN z.k = 0 THEN v_year - 3 * v_part ELSE v_part END), 0)) ORDER BY z.e) INTO v_due
    FROM (SELECT k, (p_end + 1 - make_interval(months => 3 * k))::date - 1 AS e FROM generate_series(0, 3) k) z WHERE z.e >= p_start;
  RETURN jsonb_build_object('state', 'REQUIRED', 'net_tax', v_net, 'yearly', v_year, 'days', v_days, 'basis', v_basis, 'before', q.to_date, 'paid', v_paid, 'dates', v_due, 'setting', b.instalments);
END
$fn$;

-- ---------------------------------------------------------------------------- 6. one period as it stands (FU-58)
CREATE FUNCTION public.tfai_gst_period_json(p_company uuid, p_from date, p_to date, p_due date, p_details boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_today date := public.tfai_today();
  e public.tfai_gst_event;
  a public.tfai_gst_event;
  r public.tfai_gst_return;
  v_now jsonb;
  v_net bigint;
  v_open bigint;
  v_pay bigint;
  v_changes jsonb := '[]'::jsonb;
  v_state text;
  v_stale boolean := false;
BEGIN
  SELECT * INTO e FROM public.tfai_gst_filed(p_company) x WHERE x.to_date = p_to;
  SELECT * INTO a FROM public.tfai_gst_events(p_company) x WHERE x.to_date = p_to AND x.kind = 'ASSESSED' ORDER BY x.id DESC LIMIT 1;
  SELECT * INTO r FROM public.tfai_gst_return x WHERE x.company_id = p_company AND x.to_date = p_to AND (e.id IS NULL OR x.id = e.return_id) ORDER BY x.seq DESC LIMIT 1;
  IF e.id IS NULL THEN
    IF r.id IS NOT NULL THEN
      v_now := public.tfai_gst_compute(p_company, p_from, p_to, NULL);
      v_stale := v_now <> r.result - 'checks';
    END IF;
    v_state := CASE WHEN p_to >= v_today THEN 'RUNNING' WHEN public.tfai_cra_due(p_due) < v_today THEN 'OVERDUE' WHEN r.id IS NULL THEN 'TO_PREPARE' ELSE 'PREPARED' END;
  ELSE
    SELECT coalesce(sum(CASE x.kind WHEN 'REFUND' THEN x.amount_minor ELSE -x.amount_minor END), 0) INTO v_pay FROM public.tfai_gst_events(p_company) x WHERE x.to_date = p_to AND x.kind IN ('PAID', 'INSTALMENT', 'REFUND');
    v_net := coalesce(a.amount_minor, e.amount_minor) + coalesce((a.detail ->> 'interest_minor')::bigint, 0) + coalesce((a.detail ->> 'penalty_minor')::bigint, 0);
    v_open := v_net + v_pay;
    v_changes := public.tfai_gst_changes(p_company, e);
    v_state := CASE WHEN v_open = 0 THEN 'SETTLED' WHEN v_open < 0 THEN 'REFUND_OPEN' ELSE 'TO_PAY' END;
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('from', p_from, 'to', p_to, 'due', p_due, 'state', v_state, 'method', coalesce(r.method, (public.tfai_gst_method_on(p_company, p_from)).method, 'REGULAR'), 'prepared_at', r.prepared_at, 'return_id', r.id,
      'stale', nullif(v_stale, false), 'lines', r.result -> 'lines', 'filed', CASE WHEN e.id IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('event_id', e.id, 'day', e.day, 'net', e.amount_minor, 'lines', e.detail -> 'lines', 'outside', e.return_id IS NULL)) END,
      'assessed', CASE WHEN a.id IS NOT NULL THEN jsonb_build_object('event_id', a.id, 'day', a.day, 'net', a.amount_minor, 'interest', coalesce((a.detail ->> 'interest_minor')::bigint, 0), 'penalty', coalesce((a.detail ->> 'penalty_minor')::bigint, 0)) END,
      'open', v_open, 'changes', nullif(v_changes, '[]'::jsonb), 'stake', (SELECT sum((x ->> 'stake')::bigint) FROM jsonb_array_elements(r.result #> '{checks,held}') x WHERE x ->> 'side' = 'EXPENSE')))
    || CASE WHEN p_details AND r.id IS NOT NULL THEN jsonb_build_object('result', r.result) ELSE '{}'::jsonb END;
END
$fn$;

-- ---------------------------------------------------------------------------- 7. prepare a return (FU-56, FU-59, TAX-009)
CREATE FUNCTION public.tfai_gst_prepare_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q record;
  per public.tfai_fiscal_period;
  x public.tfai_fiscal_period;
  e public.tfai_gst_event;
  r public.tfai_gst_return;
  o public.tfai_output;
  c public.tfai_output;
  v jsonb;
  v_sha text;
  v_end date := public.tfai_iso_date(p ->> 'period_end');
  v_spec jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  PERFORM public.tfai_gst_ready(p_company);
  IF p ? 'amend' AND jsonb_typeof(p -> 'amend') <> 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "amend"}'); END IF;
  -- the period named; else the oldest that has ended and is not filed; else the one that is running
  SELECT z.* INTO q FROM public.tfai_gst_periods(p_company) z WHERE CASE WHEN p ? 'period_end' THEN z.to_date = v_end ELSE z.from_date <= public.tfai_today() AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = z.to_date)
      AND z.to_date > coalesce((SELECT max(f.to_date) FROM public.tfai_gst_filed(p_company) f), date '1900-01-01') END ORDER BY z.to_date LIMIT 1;
  IF q.to_date IS NULL OR q.from_date > public.tfai_today() THEN
    PERFORM public.tfai_refuse('E-GST-PERIOD', jsonb_build_object('field', 'period_end', 'items', (SELECT coalesce(jsonb_agg(y.to_date ORDER BY y.to_date), '[]'::jsonb) FROM (SELECT z.to_date FROM public.tfai_gst_periods(p_company) z WHERE z.from_date <= public.tfai_today() ORDER BY 1 DESC LIMIT 14) y)));
  END IF;
  SELECT * INTO e FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = q.to_date;
  IF e.id IS NOT NULL AND NOT coalesce((p ->> 'amend')::boolean, false) THEN PERFORM public.tfai_refuse('E-GST-FILED', '{"field": "period_end"}'); END IF;
  -- the documents of now: this fiscal year and the one before it; older years keep their last run, and get one when they have none
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = q.fiscal_id;
  FOR x IN SELECT f.* FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date <= per.end_date AND f.end_date >= per.start_date - 1500 ORDER BY f.end_date LOOP
    IF x.end_date >= per.start_date - 1 OR (public.tfai_invoice_latest(p_company, 'EXPENSE', x.id)).id IS NULL THEN PERFORM public.tfai_invoice_store(p_company, p_user, 'EXPENSE', x); END IF;
    IF x.end_date >= per.start_date - 1 OR (public.tfai_invoice_latest(p_company, 'INCOME', x.id)).id IS NULL THEN PERFORM public.tfai_invoice_store(p_company, p_user, 'INCOME', x); END IF;
  END LOOP;
  v := public.tfai_gst_compute(p_company, q.from_date, q.to_date, NULL);
  v := v || jsonb_build_object('checks', public.tfai_gst_checks(p_company, q.from_date, q.to_date, v));
  v_sha := encode(sha256(convert_to(v::text, 'UTF8')), 'hex');
  SELECT * INTO r FROM public.tfai_gst_return z WHERE z.company_id = p_company AND z.to_date = q.to_date ORDER BY z.seq DESC LIMIT 1;
  IF r.result_sha256 IS DISTINCT FROM v_sha THEN
    INSERT INTO public.tfai_gst_return (company_id, from_date, to_date, fiscal_year, method, result, result_sha256, prepared_by_id, prepared_at)
    VALUES (p_company, q.from_date, q.to_date, q.fiscal_year, v ->> 'method', v, v_sha, p_user, public.tfai_clock()) RETURNING * INTO r;
    PERFORM public.tfai_audit(p_company, p_user, 'GST_RETURN_PREPARED', 'gst_return:' || r.id, jsonb_build_object('from', r.from_date, 'to', r.to_date, 'method', r.method, 'running', q.to_date >= public.tfai_today(), 'amend', e.id IS NOT NULL));
  END IF;
  o := public.tfai_output_order(p_company, p_user, 'GST_RETURN', q.fiscal_year, 'to ' || q.to_date, public.tfai_gst_return_spec(p_company, r, q.due));
  v_spec := public.tfai_report_gst_account(p_company, q.fiscal_year, per);
  IF v_spec IS NOT NULL THEN c := public.tfai_output_order(p_company, p_user, 'GST_ACCOUNT', q.fiscal_year, '', v_spec); END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('return_id', r.id, 'from', r.from_date, 'to', r.to_date, 'due', q.due, 'method', r.method, 'amends_filed', nullif(e.id IS NOT NULL, false), 'lines', r.result -> 'lines', 'rates', r.result -> 'rates',
    'checks', r.result -> 'checks', 'sales', jsonb_array_length(r.result -> 'sales'), 'credits', jsonb_array_length(r.result -> 'credits'), 'report', o.name, 'account_report', c.name));
END
$fn$;

-- ---------------------------------------------------------------------------- 8. record what happened (FU-58, TAX-010, TAX-024)
CREATE FUNCTION public.tfai_gst_record_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  n int := 0;
  v_kind text;
  q record;
  v_day date;
  v_amount bigint;
  v_detail jsonb;
  v_ret public.tfai_gst_return;
  v_src uuid;
  v_line jsonb;
  v_void bigint;
  k text;
  y jsonb;
  v_sum bigint;
  ev public.tfai_gst_event;
  v_out jsonb := '[]'::jsonb;
  v_reason text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  PERFORM public.tfai_gst_ready(p_company);
  IF jsonb_typeof(p -> 'entries') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'entries') NOT BETWEEN 1 AND 60 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "entries"}'); END IF;
  FOR x IN SELECT z FROM jsonb_array_elements(p -> 'entries') z LOOP
    n := n + 1;
    v_kind := x ->> 'kind';
    v_detail := '{}'::jsonb;
    v_ret := NULL; v_src := NULL; v_line := NULL; v_void := NULL; v_amount := NULL;
    SELECT NULL::date AS from_date, NULL::date AS to_date INTO q;
    IF jsonb_typeof(x) <> 'object' OR coalesce(v_kind, '') NOT IN ('FILED', 'ASSESSED', 'PAID', 'REFUND', 'INSTALMENT', 'ADJUSTMENT', 'BALANCE', 'VOID') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'row', n, 'allowed', '["FILED", "ASSESSED", "PAID", "REFUND", "INSTALMENT", "ADJUSTMENT", "BALANCE", "VOID"]'::jsonb));
    END IF;
    v_reason := coalesce(nullif(btrim(x ->> 'reason'), ''), CASE WHEN v_kind NOT IN ('ADJUSTMENT', 'VOID') THEN initcap(v_kind) || ', as stated by the user' END);
    v_reason := public.tfai_note_text(jsonb_build_object('reason', coalesce(v_reason, '')), 'reason', 400);
    IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', jsonb_build_object('field', 'reason', 'row', n)); END IF;
    IF v_kind = 'VOID' THEN
      IF public.tfai_intake_int(x -> 'event_id', 1, 2000000000) THEN SELECT e.id INTO v_void FROM public.tfai_gst_events(p_company) e WHERE e.id = (x ->> 'event_id')::bigint; END IF;
      IF v_void IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'event_id', 'row', n)); END IF;
      v_day := public.tfai_today();
      v_amount := 0;
    ELSE
      IF nullif(x ->> 'line_id', '') IS NOT NULL THEN
        IF v_kind NOT IN ('PAID', 'REFUND', 'INSTALMENT') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'line_id', 'row', n)); END IF;
        SELECT z INTO v_line FROM public.tfai_txn_line t CROSS JOIN LATERAL public.tfai_invoice_lines(p_company, CASE v_kind WHEN 'REFUND' THEN 'INCOME' ELSE 'EXPENSE' END, t.posted_on, t.posted_on) z
         WHERE t.company_id = p_company AND t.id = public.tfai_uuid(x ->> 'line_id') AND z ->> 'id' = t.id::text;
        IF v_line IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'line_id', 'row', n)); END IF;
        IF EXISTS (SELECT 1 FROM public.tfai_gst_events(p_company) e WHERE e.line_id = (v_line ->> 'id')::uuid) THEN PERFORM public.tfai_refuse('E-GST-LINE-USED', jsonb_build_object('field', 'line_id', 'row', n)); END IF;
        IF v_line ->> 'cur' <> 'CAD' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'line_id', 'row', n)); END IF;
        v_day := (v_line ->> 'date')::date;
        v_amount := (v_line ->> 'amt')::bigint;
        IF nullif(x ->> 'amount', '') IS NOT NULL AND public.tfai_gst_money(x ->> 'amount', 'amount', n, false) <> v_amount THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', jsonb_build_object('field', 'amount', 'row', n)); END IF;
      ELSE
        v_day := public.tfai_iso_date(x ->> 'day');
        IF nullif(x ->> 'amount', '') IS NOT NULL THEN v_amount := public.tfai_gst_money(x ->> 'amount', 'amount', n, v_kind IN ('FILED', 'ASSESSED', 'BALANCE')); END IF;
      END IF;
      IF v_day IS NULL OR v_day NOT BETWEEN date '2000-01-01' AND public.tfai_today() THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'day', 'row', n)); END IF;
      IF nullif(x ->> 'source_id', '') IS NOT NULL THEN
        SELECT s.id INTO v_src FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(x ->> 'source_id');
        IF v_src IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'source_id', 'row', n)); END IF;
      END IF;
    END IF;
    IF v_kind NOT IN ('BALANCE', 'VOID') THEN
      SELECT z.* INTO q FROM public.tfai_gst_periods(p_company) z WHERE z.to_date = public.tfai_iso_date(x ->> 'period_end');
      IF q.to_date IS NULL THEN
        PERFORM public.tfai_refuse('E-GST-PERIOD', jsonb_build_object('field', 'period_end', 'row', n, 'items', (SELECT coalesce(jsonb_agg(w.to_date ORDER BY w.to_date), '[]'::jsonb) FROM (SELECT z.to_date FROM public.tfai_gst_periods(p_company) z WHERE z.from_date <= public.tfai_today() ORDER BY 1 DESC LIMIT 14) w)));
      END IF;
    END IF;
    IF v_kind = 'FILED' THEN
      IF v_day <= q.to_date THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'day', 'row', n)); END IF;
      IF x ? 'outside' AND jsonb_typeof(x -> 'outside') <> 'boolean' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'outside', 'row', n)); END IF;
      IF NOT coalesce((x ->> 'outside')::boolean, false) THEN  -- filed from the last draft; a return prepared elsewhere says so
        SELECT * INTO v_ret FROM public.tfai_gst_return r WHERE r.company_id = p_company AND r.to_date = q.to_date ORDER BY r.seq DESC LIMIT 1;
        IF v_ret.id IS NULL THEN PERFORM public.tfai_refuse('E-GST-NO-DRAFT', jsonb_build_object('field', 'period_end', 'row', n)); END IF;
      END IF;
      v_detail := jsonb_build_object('lines', coalesce(v_ret.result -> 'lines', '{}'::jsonb));
      IF x ? 'lines' THEN
        IF jsonb_typeof(x -> 'lines') <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'row', n)); END IF;
        FOR k, y IN SELECT key, value FROM jsonb_each(x -> 'lines') LOOP
          IF k !~ '^(90|91|101|103|104|105|106|107|108|109|110|111|114|115|205|405)$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'row', n)); END IF;
          v_detail := jsonb_set(v_detail, ARRAY['lines', k], to_jsonb(public.tfai_gst_money(y #>> '{}', 'lines', n, true)));
        END LOOP;
        IF v_amount IS NULL AND x -> 'lines' ? '109' THEN v_amount := (v_detail #>> '{lines,109}')::bigint; END IF;
      END IF;
      v_amount := coalesce(v_amount, (v_detail #>> '{lines,109}')::bigint);
      IF v_ret.id IS NOT NULL AND v_amount <> (v_ret.result #>> '{lines,109}')::bigint THEN v_detail := v_detail || jsonb_build_object('draft', v_ret.result #> '{lines,109}'); END IF;
    ELSIF v_kind = 'ASSESSED' THEN
      IF NOT EXISTS (SELECT 1 FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = q.to_date) THEN PERFORM public.tfai_refuse('E-GST-NOT-FILED', jsonb_build_object('field', 'period_end', 'row', n)); END IF;
      FOREACH k IN ARRAY ARRAY['interest', 'penalty'] LOOP
        IF nullif(x ->> k, '') IS NOT NULL THEN v_detail := v_detail || jsonb_build_object(k || '_minor', public.tfai_gst_money(x ->> k, k, n, k = 'interest')); END IF;
      END LOOP;
    ELSIF v_kind = 'ADJUSTMENT' THEN
      IF coalesce(x ->> 'line', '') NOT IN ('104', '107') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'line', 'row', n, 'allowed', '["104", "107"]'::jsonb)); END IF;
      IF EXISTS (SELECT 1 FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = q.to_date) THEN PERFORM public.tfai_refuse('E-GST-FILED', jsonb_build_object('field', 'period_end', 'row', n)); END IF;
      v_detail := jsonb_build_object('line', x ->> 'line');
    ELSIF v_kind = 'REFUND' AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = q.to_date) THEN
      PERFORM public.tfai_refuse('E-GST-NOT-FILED', jsonb_build_object('field', 'period_end', 'row', n));
    END IF;
    IF v_amount IS NULL OR (v_kind IN ('PAID', 'REFUND', 'INSTALMENT', 'ADJUSTMENT') AND v_amount <= 0) THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', jsonb_build_object('field', 'amount', 'row', n)); END IF;
    -- the same fact said twice is kept once
    SELECT * INTO ev FROM public.tfai_gst_events(p_company) e WHERE e.kind = v_kind AND v_kind <> 'VOID' AND e.to_date IS NOT DISTINCT FROM q.to_date AND e.day = v_day AND e.amount_minor = v_amount AND e.detail = v_detail
       AND e.return_id IS NOT DISTINCT FROM v_ret.id AND e.line_id IS NOT DISTINCT FROM (v_line ->> 'id')::uuid ORDER BY e.id DESC LIMIT 1;
    IF ev.id IS NULL THEN
      INSERT INTO public.tfai_gst_event (company_id, kind, from_date, to_date, day, amount_minor, detail, return_id, source_id, line_id, void_id, reason, recorded_by_id, recorded_at)
      VALUES (p_company, v_kind, q.from_date, q.to_date, v_day, v_amount, v_detail, v_ret.id, v_src, (v_line ->> 'id')::uuid, v_void, v_reason, p_user, public.tfai_clock()) RETURNING * INTO ev;
      PERFORM public.tfai_audit(p_company, p_user, 'GST_RECORDED', 'gst_event:' || ev.id, jsonb_strip_nulls(jsonb_build_object('kind', ev.kind, 'to', ev.to_date, 'day', ev.day)));
    END IF;
    v_out := v_out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('event_id', ev.id, 'kind', ev.kind, 'period_end', ev.to_date, 'day', ev.day, 'amount_minor', CASE WHEN ev.kind <> 'VOID' THEN ev.amount_minor END, 'draft_minor', ev.detail -> 'draft')));
  END LOOP;
  RETURN jsonb_build_object('entries', v_out);
END
$fn$;

-- ---------------------------------------------------------------------------- 9. what the page and an AI host see (FU-59)
CREATE FUNCTION public.tfai_gst_problems(p_company uuid, p_periods jsonb, p_lines jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_today date := public.tfai_today();
  q jsonb;
  m public.tfai_gst_method := public.tfai_gst_method_on(p_company, v_today);
  t jsonb;
  b record;
  v_bal numeric;
  o jsonb := '[]'::jsonb;
BEGIN
  FOR q IN SELECT x FROM jsonb_array_elements(p_periods) x LOOP
    IF q ->> 'state' = 'OVERDUE' THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_OVERDUE', 'period_end', q -> 'to', 'date', q -> 'due')); END IF;
    IF q ->> 'state' IN ('TO_PREPARE', 'PREPARED') THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_DUE', 'period_end', q -> 'to', 'date', q -> 'due')); END IF;
    IF q ->> 'state' = 'TO_PAY' AND public.tfai_cra_due((q ->> 'due')::date) < v_today THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_PAYMENT_OPEN', 'period_end', q -> 'to', 'date', q -> 'due', 'amount', q -> 'open')); END IF;
    IF q ->> 'state' = 'REFUND_OPEN' AND coalesce(q #>> '{assessed,day}', q #>> '{filed,day}')::date + 30 < v_today AND (q ->> 'open')::bigint < -200 THEN
      o := o || jsonb_build_array(jsonb_build_object('code', 'GST_REFUND_WAITING', 'period_end', q -> 'to', 'date', q #> '{filed,day}', 'amount', -(q ->> 'open')::bigint));
    END IF;
    IF q ? 'changes' THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_CHANGED_AFTER_FILING', 'period_end', q -> 'to', 'amount', (SELECT sum(((x ->> 'now')::bigint - (x ->> 'was')::bigint) * CASE WHEN x ->> 'code' LIKE 'SALE%' THEN 1 ELSE -1 END) FROM jsonb_array_elements(q -> 'changes') x), 'count', jsonb_array_length(q -> 'changes'))); END IF;
    IF q ? 'assessed' AND q #> '{assessed,net}' <> q #> '{filed,net}' THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_ASSESSED_DIFFERS', 'period_end', q -> 'to', 'amount', (q #>> '{assessed,net}')::bigint - (q #>> '{filed,net}')::bigint)); END IF;
  END LOOP;
  IF jsonb_array_length(p_lines) > 0 THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_BANK_LINES', 'count', jsonb_array_length(p_lines))); END IF;
  FOR b IN SELECT e.day, e.amount_minor, e.id FROM public.tfai_gst_events(p_company) e WHERE e.kind = 'BALANCE' ORDER BY e.day DESC, e.id DESC LIMIT 1 LOOP
    v_bal := coalesce((SELECT a.balance FROM public.tfai_gst_account(p_company) a WHERE a.day <= b.day ORDER BY a.day DESC, a.event_id DESC LIMIT 1), 0);
    IF v_bal <> b.amount_minor THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_BALANCE_DIFFERS', 'date', b.day, 'amount', b.amount_minor - v_bal)); END IF;
  END LOOP;
  IF m.method = 'QUICK' THEN
    IF m.source_id IS NULL THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_METHOD_NO_LETTER', 'date', m.effective_from)); END IF;
    t := public.tfai_gst_quick_test(p_company, (SELECT z.from_date FROM public.tfai_gst_periods(p_company) z WHERE v_today BETWEEN z.from_date AND z.to_date), m.associated_minor);
    IF NOT (t ->> 'ok')::boolean THEN o := o || jsonb_build_array(jsonb_build_object('code', 'GST_QUICK_LIMIT', 'date', t -> 'before', 'amount', least((t ->> 'first_four')::bigint, (t ->> 'last_four')::bigint))); END IF;
  END IF;
  RETURN o;
END
$fn$;

CREATE FUNCTION public.tfai_gst_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_today date;
  per public.tfai_fiscal_period;
  g record;
  b record;
  v_ready text;
  v_details boolean := coalesce(p -> 'details' = 'true'::jsonb, false);
  v_all jsonb;
  v_lines jsonb;
  v_next jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_today := public.tfai_today();
  g := public.tfai_gst_registration(p_company);
  b := public.tfai_gst_basis(p_company);
  IF NOT p ?| ARRAY['fiscal_year', 'period_end'] THEN  -- the present fiscal year, else the newest
    p := p || coalesce((SELECT jsonb_build_object('fiscal_year', extract(year FROM f.end_date)::int, 'period_end', f.end_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'
      ORDER BY v_today BETWEEN f.start_date AND f.end_date DESC, f.end_date DESC LIMIT 1), '{}'::jsonb);
  END IF;
  per := public.tfai_output_period(p_company, p);
  v_ready := CASE WHEN NOT coalesce(g.registered, false) THEN 'NOT_REGISTERED' WHEN g.since IS NULL OR b.basis IS NULL THEN 'SETTINGS_MISSING' ELSE 'READY' END;
  SELECT coalesce(jsonb_agg(public.tfai_gst_period_json(p_company, q.from_date, q.to_date, q.due, v_details AND q.fiscal_id = per.id) || jsonb_build_object('fiscal_year', q.fiscal_year) ORDER BY q.to_date), '[]'::jsonb) INTO v_all
    FROM public.tfai_gst_periods(p_company) q WHERE v_ready = 'READY' AND q.from_date <= v_today
     AND (q.fiscal_id = per.id OR q.to_date >= v_today - 800 OR EXISTS (SELECT 1 FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = q.to_date))
     AND (q.fiscal_id = per.id OR EXISTS (SELECT 1 FROM public.tfai_gst_filed(p_company) f WHERE f.to_date <= q.to_date));  -- before the first return recorded here the system knows nothing
  SELECT coalesce(jsonb_agg(l), '[]'::jsonb) INTO v_lines FROM public.tfai_gst_lines(p_company, per.start_date - 370, least(per.end_date + 400, v_today)) l WHERE v_ready = 'READY';
  v_next := CASE WHEN v_ready = 'READY' THEN public.tfai_gst_instalments(p_company, per.end_date + 1, (per.end_date + 1 + interval '1 year')::date - 1) END;
  RETURN jsonb_build_object('fiscal_year', extract(year FROM per.end_date)::int, 'from', per.start_date, 'to', per.end_date, 'state', v_ready,
    'registration', jsonb_strip_nulls(jsonb_build_object('registered', g.registered, 'since', g.since, 'number', g.number, 'province', g.province, 'basis', b.basis)),
    'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'),
    'methods', (SELECT coalesce(jsonb_agg(public.tfai_gst_method_json(m) ORDER BY m.effective_from DESC, m.id DESC), '[]'::jsonb) FROM public.tfai_gst_method m WHERE m.company_id = p_company),
    'letters', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', q.id, 'name', q.original_filename) ORDER BY q.uploaded_at DESC), '[]'::jsonb) FROM (SELECT * FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.kind = 'CRA_REPORT' ORDER BY s.uploaded_at DESC LIMIT 40) q),
    'starts', (SELECT coalesce(jsonb_agg(q.from_date ORDER BY q.from_date), '[]'::jsonb) FROM public.tfai_gst_periods(p_company) q WHERE q.to_date > coalesce((SELECT max(f.to_date) FROM public.tfai_gst_filed(p_company) f), date '1900-01-01') AND q.to_date >= v_today - 370),
    'periods', (SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'to'), '[]'::jsonb) FROM jsonb_array_elements(v_all) x WHERE (x ->> 'to')::date BETWEEN per.start_date AND per.end_date),
    'events', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('event_id', e.id, 'kind', e.kind, 'period_end', e.to_date, 'day', e.day, 'amount_minor', e.amount_minor, 'line_id', e.line_id, 'source_id', e.source_id, 'detail', nullif(e.detail - 'lines', '{}'::jsonb), 'reason', e.reason)) ORDER BY e.day, e.id), '[]'::jsonb)
                 FROM public.tfai_gst_events(p_company) e WHERE coalesce(e.to_date, e.day) BETWEEN per.start_date AND per.end_date),
    'account', (SELECT coalesce(jsonb_agg(jsonb_build_object('event_id', a.event_id, 'day', a.day, 'kind', a.kind, 'period_end', a.to_date, 'amount', a.amount, 'balance', a.balance) ORDER BY a.day, a.event_id), '[]'::jsonb) FROM public.tfai_gst_account(p_company) a),
    'bank_lines', v_lines, 'instalments', CASE WHEN v_ready = 'READY' THEN public.tfai_gst_instalments(p_company, per.start_date, per.end_date) END, 'next_instalments', v_next,
    'problems', CASE WHEN v_ready = 'READY' THEN public.tfai_gst_problems(p_company, v_all, v_lines) ELSE '[]'::jsonb END);
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_gst(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('method', (SELECT max(m.id) FROM public.tfai_gst_method m WHERE m.company_id = p_company), 'event', (SELECT max(e.id) FROM public.tfai_gst_event e WHERE e.company_id = p_company),
    'return', CASE WHEN p ? 'entries' THEN (SELECT max(r.seq) FROM public.tfai_gst_return r WHERE r.company_id = p_company) END))
$fn$;
