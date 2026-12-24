-- WP-13 (FU-49 and FU-50): the result of one side and one fiscal year, the user's answers, and the correction of a posting.
-- The result is computed from the records alone; the same records give the same bytes, and a new run is kept only when they changed.

-- ---------------------------------------------------------------------------- the result (FU-49, AR-004, AR-008, AR-009, AR-011, AP-010, AP-011)
-- the ledger exports that cover a day for the accounts of this side
CREATE FUNCTION public.tfai_invoice_ledger_covers(p_company uuid, p_side text, p_day date) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_ledger_report r
                  WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND p_day BETWEEN coalesce(r.coverage_from, r.coverage_to, r.as_of) AND coalesce(r.coverage_to, r.as_of)
                    AND (r.account_code IS NULL OR EXISTS (SELECT 1 FROM public.tfai_invoice_roles(p_company) o WHERE upper(btrim(o.account)) = upper(btrim(r.account_code))
                           AND CASE WHEN p_side = 'EXPENSE' THEN o.role IN ('COST', 'ASSET') ELSE o.role = 'INCOME' END)))
$fn$;

-- The answer of the system for one document: against the ledger and against the bank. d: the document with its value; p: its payment;
-- l: its posting (null: none); u: that posting; c: the ledger exports cover its day
CREATE FUNCTION public.tfai_invoice_ledger_state(p_side text, d jsonb, l jsonb, u jsonb, c boolean, p_from date, p_to date, OUT state text, OUT diffs text[])
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_near int := CASE WHEN (d ->> 'foreign')::boolean THEN 1 ELSE 0 END;  -- a converted amount may round by one cent
BEGIN
  diffs := '{}';
  IF (d ->> 'dup')::boolean OR (d ->> 'no_entry')::boolean OR (u IS NULL AND (d ->> 'share')::numeric = 0) THEN state := 'NOT_NEEDED'; RETURN; END IF;
  IF (d ->> 'waits')::boolean AND l ->> 'how' IS DISTINCT FROM 'REFERENCE' THEN state := 'INSTRUCTED'; RETURN; END IF;
  IF u IS NULL THEN state := CASE WHEN c THEN 'MISSING' ELSE 'NOT_CHECKED' END; RETURN; END IF;
  IF NOT (l ->> 'sure')::boolean THEN state := 'PROPOSED'; RETURN; END IF;
  IF l ->> 'how' = 'TOGETHER' THEN d := d || jsonb_build_object('gross', d -> 'gross_all', 'net', d -> 'net_all', 'taxes', d -> 'taxes_all'); END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(CASE WHEN u ->> 'gross' IS NULL THEN d -> 'net' || (d -> 'gross') ELSE d -> 'gross' END) g
                  WHERE abs(g::bigint - coalesce(u ->> 'gross', u ->> 'net')::bigint) <= v_near) THEN
    diffs := diffs || 'AMOUNT'::text;
  END IF;
  IF u ->> 'tax' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(d -> 'taxes') g WHERE abs(g::bigint - (u ->> 'tax')::bigint) <= v_near) THEN diffs := diffs || 'TAX'::text; END IF;
  IF (u ->> 'date')::date NOT BETWEEN p_from AND p_to THEN
    diffs := diffs || 'WRONG_YEAR'::text;
  ELSIF abs((u ->> 'date')::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? (u ->> 'date') THEN
    diffs := diffs || 'DATE'::text;
  END IF;
  IF (d ->> 'share')::numeric = 0 AND (u ->> 'net')::bigint <> 0 AND (u ->> 'needs')::boolean THEN diffs := diffs || 'PERSONAL'::text; END IF;
  IF d ->> 'cost_kind' = 'ASSET' AND NOT (u ->> 'asset')::boolean AND (d ->> 'share')::numeric > 0 THEN diffs := diffs || 'ACCOUNT'::text; END IF;
  state := CASE WHEN cardinality(diffs) > 0 THEN 'DIFFERENCE' ELSE 'MATCHED' END;
END
$fn$;

-- the newest ageing of the year against the documents that were open on its day
CREATE FUNCTION public.tfai_invoice_ageing(p_company uuid, p_side text, p_from date, p_to date, p_docs jsonb, p_since date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT id, as_of FROM public.tfai_ledger_report WHERE company_id = p_company AND kind = CASE WHEN p_side = 'EXPENSE' THEN 'AP_AGING' ELSE 'AR_AGING' END
                              AND as_of BETWEEN p_from AND p_to ORDER BY as_of DESC, seq DESC LIMIT 1),
  l AS MATERIALIZED (SELECT public.tfai_supplier_key(party) AS pkey, min(btrim(party)) AS party, public.tfai_supplier_key(document_number) AS nkey, min(btrim(document_number)) AS number, min(document_date) AS day, sum(total_minor)::bigint AS total
                       FROM public.tfai_ledger_aging_line WHERE company_id = p_company AND report_id = (SELECT id FROM r) GROUP BY 1, 3 HAVING sum(total_minor) <> 0),
  d AS MATERIALIZED (SELECT x.id, x.party, x.pkey, x.nkey, x.number, x.issue, x.value - coalesce((SELECT sum(least((q ->> 'cad')::bigint, x.value)) FROM jsonb_array_elements(x.paid) q WHERE (q ->> 'date')::date <= r.as_of), 0)::bigint AS open
                       FROM r CROSS JOIN jsonb_to_recordset(p_docs) x (id uuid, party text, pkey text, nkey text, number text, issue date, value bigint, paid jsonb, payment text, dup boolean, share numeric)
                      WHERE x.issue <= r.as_of AND x.value IS NOT NULL AND NOT x.dup AND x.share > 0 AND x.payment NOT IN ('OWNER_PAID', 'NOT_NEEDED', 'NOT_CHECKED', 'PROPOSED')),
  m AS MATERIALIZED (SELECT l.*, d.id AS doc, d.open FROM l LEFT JOIN d ON l.nkey IS NOT NULL AND d.nkey = l.nkey AND (d.pkey = l.pkey OR public.tfai_party_in(d.party, l.party))),
  g AS MATERIALIZED (SELECT l.pkey, l.party, l.total, count(d.id) AS n, coalesce(sum(d.open), 0)::bigint AS open FROM l LEFT JOIN d ON d.pkey = l.pkey OR public.tfai_party_in(d.party, l.party) WHERE l.nkey IS NULL GROUP BY 1, 2, 3),
  o AS (
    SELECT CASE WHEN doc IS NULL THEN 'AGEING_NO_INVOICE' WHEN open <= 0 THEN 'AGEING_PAID' ELSE 'AGEING_AMOUNT' END AS code, doc, party, number, day, total, CASE WHEN doc IS NOT NULL THEN open END AS open
      FROM m WHERE (doc IS NULL AND (day IS NULL OR day >= p_since)) OR (doc IS NOT NULL AND open IS DISTINCT FROM total AND nkey IS NOT NULL)
    UNION ALL SELECT CASE WHEN n = 0 THEN 'AGEING_NO_INVOICE' WHEN open <= 0 THEN 'AGEING_PAID' ELSE 'AGEING_AMOUNT' END, NULL, party, NULL, NULL, total, open FROM g WHERE open <> total
    UNION ALL SELECT 'AGEING_MISSING', d.id, d.party, d.number, d.issue, d.open, d.open FROM d WHERE d.open > 0 AND NOT EXISTS (SELECT 1 FROM m WHERE m.doc = d.id)
       AND NOT EXISTS (SELECT 1 FROM l WHERE l.nkey IS NULL AND (l.pkey = d.pkey OR public.tfai_party_in(d.party, l.party))))
  SELECT jsonb_build_object('as_of', (SELECT as_of FROM r), 'total', (SELECT coalesce(sum(total), 0) FROM l), 'problems', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', code, 'doc', doc,
      'subject', 'AGEING:' || left(encode(sha256(convert_to(concat_ws('|', (SELECT as_of FROM r), code, party, number, total, open), 'UTF8')), 'hex'), 24), 'party', party, 'number', number, 'date', day, 'amount', total, 'open', open))
      ORDER BY code, party, number, day) FROM o WHERE (SELECT id FROM r) IS NOT NULL), '[]'::jsonb))
$fn$;

CREATE FUNCTION public.tfai_invoice_compute(p_company uuid, p_side text, per public.tfai_fiscal_period, p_waiting jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_func text := coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
  v_today date := public.tfai_today();
  v_since date := per.start_date - 180;
  v_ans jsonb;
  v_all jsonb;
  v_lines jsonb;
  pm jsonb;
  lm jsonb;
  v_units jsonb;
  docs jsonb := '[]'::jsonb;
  d jsonb;
  p jsonb;
  u jsonb;
  s record;
  v_value bigint;
  v_tax bigint;
  v_itc bigint;
  v_share numeric;
  v_pay text;
  v_state text;
  v_req uuid;
  v_end date;
  f jsonb;
  pr jsonb := '[]'::jsonb;
  v_out jsonb := '[]'::jsonb;
  v_posts jsonb;
  v_sum numeric;
  v_gl numeric;
  v_age jsonb;
  v_codes jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.subject, a.question, a.target), '[]'::jsonb) INTO v_ans FROM public.tfai_invoice_answers(p_company, p_side) a;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_all FROM public.tfai_invoice_documents(p_company, p_side, v_since, per.end_date + 90) x;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_lines FROM public.tfai_invoice_lines(p_company, p_side, v_since - 5, per.end_date + 270) x;
  pm := public.tfai_invoice_match_bank(p_side, v_all, v_lines, v_ans);
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_units FROM public.tfai_invoice_postings(p_company, p_side, per.start_date - 90, per.end_date + 90) x;
  -- the value of each document in the company's currency, and what a posting of it may show
  FOR d IN SELECT x FROM jsonb_array_elements(v_all) x LOOP
    p := pm -> (d ->> 'id');
    v_value := coalesce(CASE WHEN (p ->> 'sure')::boolean THEN (p ->> 'value')::numeric END, round((d ->> 'total')::numeric * (d ->> 'fx')::numeric));
    v_share := (d ->> 'share')::numeric;
    v_tax := round(v_value * (d ->> 'tax')::numeric / (d ->> 'total')::numeric);
    v_itc := round(v_tax * (d ->> 'itc_share')::numeric);
    v_req := (SELECT c.id FROM public.tfai_ledger_change_request c WHERE c.company_id = p_company AND c.token = d ->> 'token');
    v_state := public.tfai_ledger_change_state_of(p_company, v_req);
    IF v_state = 'CANCELLED' THEN d := d - 'token'; END IF;
    docs := docs || jsonb_build_array(d || jsonb_build_object('value', v_value, 'foreign', d ->> 'cur' <> v_func, 'tax_value', v_tax, 'itc', CASE WHEN p_side = 'EXPENSE' THEN v_itc END,
      'waits', coalesce(v_state IN ('OPEN', 'INSTRUCTED', 'OBSERVED', 'MISMATCH'), false), 'request_id', CASE WHEN v_state <> 'CANCELLED' THEN v_req END,
      'gross', (SELECT coalesce(jsonb_agg(DISTINCT g), '[]'::jsonb) FROM (VALUES (v_value), (round((d ->> 'total')::numeric * (d ->> 'fx')::numeric)), (CASE WHEN v_share > 0 THEN round(v_value * v_share / 100) END)) q (g) WHERE g IS NOT NULL),
      'net', (SELECT coalesce(jsonb_agg(DISTINCT g), '[]'::jsonb) FROM (VALUES (v_value - v_tax), (v_value - v_itc), (CASE WHEN v_share > 0 THEN round(v_value * v_share / 100) - v_itc END)) q (g) WHERE g IS NOT NULL),
      'taxes', (SELECT coalesce(jsonb_agg(DISTINCT g), '[]'::jsonb) FROM (VALUES (CASE WHEN p_side = 'EXPENSE' AND NOT (d ->> 'registered')::boolean THEN 0 ELSE v_tax END), (CASE WHEN p_side = 'EXPENSE' THEN v_itc END),
                   (CASE WHEN p_side = 'EXPENSE' AND v_share > 0 AND (d ->> 'registered')::boolean THEN round(v_tax * v_share / 100) END)) q (g) WHERE g IS NOT NULL),
      'paid_on', (SELECT coalesce(jsonb_agg(DISTINCT q ->> 'date'), '[]'::jsonb) FROM jsonb_array_elements(p -> 'rows') q),
      'together', CASE WHEN p ->> 'how' = 'TOGETHER' AND v_state IS NULL THEN p #> '{lines,0}' END));
  END LOOP;
  -- invoices settled by one line may be one posting: its amounts are the sums
  SELECT coalesce(jsonb_agg(x || CASE WHEN x ->> 'together' IS NULL THEN '{}'::jsonb ELSE (
           SELECT jsonb_build_object('members', jsonb_agg(z -> 'id'), 'gross_all', jsonb_build_array(sum((z ->> 'value')::bigint)),
                    'net_all', jsonb_build_array(sum((z ->> 'value')::bigint - (z ->> 'tax_value')::bigint), sum((z ->> 'value')::bigint - coalesce((z ->> 'itc')::bigint, 0))),
                    'taxes_all', jsonb_build_array(CASE WHEN p_side = 'EXPENSE' AND bool_or(NOT (z ->> 'registered')::boolean) THEN 0 ELSE sum((z ->> 'tax_value')::bigint) END, sum((z ->> 'itc')::bigint)))
             FROM jsonb_array_elements(docs) z WHERE z -> 'together' = x -> 'together') END ORDER BY n), '[]'::jsonb) INTO docs FROM jsonb_array_elements(docs) WITH ORDINALITY q (x, n);
  lm := public.tfai_invoice_match_ledger(docs, v_units, v_ans);
  -- one result for each document of the year
  FOR d IN SELECT x FROM jsonb_array_elements(docs) x WHERE (x ->> 'issue')::date <= per.end_date LOOP
    p := pm -> (d ->> 'id');
    v_end := coalesce((d ->> 'due')::date, (d ->> 'issue')::date + 30);
    v_pay := CASE WHEN (d ->> 'dup')::boolean THEN 'NOT_NEEDED' WHEN (d ->> 'owner_paid')::boolean THEN 'OWNER_PAID'
      WHEN p IS NOT NULL THEN CASE WHEN NOT (p ->> 'sure')::boolean THEN 'PROPOSED' WHEN (p ->> 'settled')::numeric >= (d ->> 'total')::numeric THEN 'PAID' ELSE 'PARTLY_PAID' END
      WHEN (d ->> 'paid_mark')::boolean THEN CASE WHEN (d ->> 'issue')::date + 10 <= v_today AND public.tfai_invoice_bank_covers(p_company, (d ->> 'issue')::date, (d ->> 'issue')::date + 10) THEN 'PAID_NO_LINE' ELSE 'NOT_CHECKED' END
      WHEN v_end >= v_today THEN 'UNPAID'
      WHEN public.tfai_invoice_bank_covers(p_company, (d ->> 'issue')::date, v_end) THEN 'OVERDUE' ELSE 'NOT_CHECKED' END;
    d := d || jsonb_build_object('payment', v_pay, 'paid', coalesce((SELECT jsonb_agg(jsonb_build_object('line', q -> 'id', 'date', q -> 'date', 'text', q -> 'descr', 'amount', q -> 'amt', 'cur', q -> 'cur', 'account', q -> 'account',
           'account_id', q -> 'account_id', 'cad', CASE WHEN q ->> 'cur' = v_func AND p ->> 'how' <> 'TOGETHER' THEN (q ->> 'amt')::bigint ELSE (d ->> 'value')::bigint END)) FROM jsonb_array_elements(p -> 'rows') q), '[]'::jsonb),
      'pay_how', p -> 'how', 'settled', p -> 'settled');
    IF (d ->> 'issue')::date < per.start_date THEN v_out := v_out || jsonb_build_array(d); CONTINUE; END IF;
    u := (SELECT x FROM jsonb_array_elements(v_units) x WHERE x ->> 'key' = lm #>> ARRAY[d ->> 'id', 'key']);
    s := public.tfai_invoice_ledger_state(p_side, d, lm -> (d ->> 'id'), u, public.tfai_invoice_ledger_covers(p_company, p_side, (d ->> 'issue')::date), per.start_date, per.end_date);
    f := (SELECT coalesce(jsonb_agg(x ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(d -> 'findings') WITH ORDINALITY q (x, n) WHERE NOT (x ->> 'code' = 'RATE_MISSING' AND d ->> 'value' IS NOT NULL));
    d := d || jsonb_build_object('ledger', s.state, 'diffs', to_jsonb(s.diffs), 'findings', f, 'posting', u - 'rows' - 'needs', 'how', lm #> ARRAY[d ->> 'id', 'how']);
    v_out := v_out || jsonb_build_array(d);
    -- what of it is a problem: the check of the document, the ledger, the payment
    v_codes := (SELECT coalesce(jsonb_agg(x - 'other' ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(f) WITH ORDINALITY q (x, n) WHERE NOT x ? 'accepted')
      || CASE s.state WHEN 'MISSING' THEN '[{"code": "LEDGER_MISSING"}]'::jsonb WHEN 'PROPOSED' THEN '[{"code": "LEDGER_PROPOSED"}]' WHEN 'DIFFERENCE' THEN jsonb_build_array(jsonb_build_object('code', 'LEDGER_DIFFERENCE', 'diffs', to_jsonb(s.diffs))) ELSE '[]' END
      || CASE WHEN d ->> 'status' IS NOT NULL THEN '[]'::jsonb WHEN v_pay = 'PROPOSED' THEN jsonb_build_array(jsonb_build_object('code', 'PAYMENT_PROPOSED', 'line', d #> '{paid,0,line}'))
              WHEN v_pay IN ('OVERDUE', 'PAID_NO_LINE') THEN jsonb_build_array(jsonb_build_object('code', v_pay)) WHEN v_pay = 'PARTLY_PAID' AND v_end < v_today THEN '[{"code": "PARTLY_PAID"}]' ELSE '[]' END;
    pr := pr || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(x || jsonb_build_object('subject', 'DOC:' || (d ->> 'id'), 'doc', d -> 'id', 'source_id', d -> 'source_id', 'party', d -> 'party', 'number', d -> 'number', 'date', d -> 'issue',
                          'amount', d -> 'total', 'cur', d -> 'cur', 'posting', CASE WHEN x ->> 'code' LIKE 'LEDGER%' THEN d -> 'posting' END)) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_codes) WITH ORDINALITY q (x, n));
  END LOOP;
  -- every posting of the year in one class; the classes together are the income or cost of the ledger
  WITH y AS (SELECT x, lm_doc.doc FROM jsonb_array_elements(v_units) x LEFT JOIN LATERAL (
              SELECT e.key AS doc FROM jsonb_each(lm) e JOIN jsonb_array_elements(docs) o (d) ON o.d ->> 'id' = e.key WHERE e.value ->> 'key' = x ->> 'key'
               ORDER BY (o.d ->> 'issue')::date BETWEEN per.start_date AND per.end_date DESC, o.d ->> 'issue', e.key LIMIT 1) lm_doc ON true
              WHERE (x ->> 'date')::date BETWEEN per.start_date AND per.end_date),
  a AS (SELECT y.x, y.doc, o.d ->> 'ledger' AS state, o.d IS NOT NULL AND (o.d ->> 'issue')::date >= per.start_date AS inside,
               EXISTS (SELECT 1 FROM jsonb_array_elements(v_ans) q WHERE q ->> 'subject' = 'POSTING:' || (y.x ->> 'key') AND q ->> 'question' = 'NO_INVOICE' AND q ->> 'answer' = 'YES') AS said
          FROM y LEFT JOIN LATERAL (SELECT e AS d FROM jsonb_array_elements(v_out) e WHERE e ->> 'id' = y.doc) o ON true),
  b AS (SELECT a.*, CASE WHEN doc IS NOT NULL AND inside THEN CASE state WHEN 'MATCHED' THEN 'MATCHED' WHEN 'PROPOSED' THEN 'PROPOSED' WHEN 'NOT_NEEDED' THEN 'MATCHED' ELSE 'DIFFERENCE' END
                         WHEN doc IS NOT NULL AND (lm #>> ARRAY[doc, 'sure'])::boolean THEN 'OTHER_YEAR' WHEN NOT (x ->> 'needs')::boolean THEN 'NO_INVOICE_NEEDED' WHEN said THEN 'ANSWERED' ELSE 'LEDGER_ONLY' END AS class,
               (SELECT array_agg(w) FROM regexp_split_to_table(upper(x ->> 'descr'), '[^A-Z0-9]+') w WHERE length(w) >= 4 AND w !~ '^REVERS') AS words FROM a),
  r AS (  -- a posting and its reversal: the same amount with the other sign, similar words, within 60 days; each used once
    SELECT b.*, row_number() OVER (PARTITION BY abs((x ->> 'net')::bigint), (x ->> 'net')::bigint > 0 ORDER BY x ->> 'date', x ->> 'key') AS n FROM b WHERE class = 'LEDGER_ONLY'),
  c AS (SELECT b.x, b.doc, CASE WHEN EXISTS (SELECT 1 FROM r JOIN r z ON (z.x ->> 'net')::bigint = -(r.x ->> 'net')::bigint AND z.n = r.n AND abs((z.x ->> 'date')::date - (r.x ->> 'date')::date) <= 60 AND z.words && r.words
                                              WHERE r.x ->> 'key' = b.x ->> 'key') THEN 'REVERSED' ELSE b.class END AS class FROM b)
  SELECT coalesce(jsonb_agg((x - 'needs' - 'rows') || jsonb_strip_nulls(jsonb_build_object('class', class, 'doc', doc, 'accounts', (SELECT string_agg(DISTINCT q ->> 'account', ', ') FROM jsonb_array_elements(x -> 'rows') q
           WHERE q ->> 'role' IN ('COST', 'ASSET', 'INCOME', 'NO_INVOICE')))) ORDER BY x ->> 'date', x ->> 'descr', x ->> 'key'), '[]'::jsonb), coalesce(sum((x ->> 'net')::bigint), 0) INTO v_posts, v_sum FROM c;
  SELECT coalesce(sum(CASE WHEN p_side = 'EXPENSE' THEN g.debit - g.credit ELSE g.credit - g.debit END), 0) INTO v_gl FROM public.tfai_invoice_gl(p_company, per.start_date, per.end_date) g
   WHERE CASE WHEN p_side = 'EXPENSE' THEN g.role IN ('COST', 'ASSET', 'NO_INVOICE') ELSE g.role = 'INCOME' END;
  IF v_sum <> v_gl THEN RAISE EXCEPTION 'E-INVOICE-TIE' USING ERRCODE = 'TFA01'; END IF;
  pr := pr || (SELECT coalesce(jsonb_agg(jsonb_build_object('code', 'LEDGER_ONLY', 'subject', 'POSTING:' || (x ->> 'key'), 'party', x -> 'descr', 'date', x -> 'date', 'amount', coalesce(x -> 'gross', x -> 'net'), 'cur', v_func, 'posting', x - 'class')
                         ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_posts) WITH ORDINALITY q (x, n) WHERE x ->> 'class' = 'LEDGER_ONLY');
  v_age := public.tfai_invoice_ageing(p_company, p_side, per.start_date, per.end_date, v_out, v_since);
  pr := pr || (SELECT coalesce(jsonb_agg(x || jsonb_build_object('cur', v_func) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_age -> 'problems') WITH ORDINALITY q (x, n));
  SELECT coalesce(jsonb_agg(x ORDER BY n), '[]'::jsonb) INTO v_out FROM jsonb_array_elements(v_out) WITH ORDINALITY q (x, n) WHERE (x ->> 'issue')::date >= per.start_date;
  IF p_side = 'INCOME' THEN  -- numbers that are missing between the first and the last of a series
    WITH n AS (SELECT m[1] AS pre, m[2]::bigint AS no, length(m[2]) AS len FROM jsonb_array_elements(docs) x, regexp_match(x ->> 'number', '^(.*?)([0-9]{1,9})$') m),
    i AS (SELECT m[1] AS pre, min(m[2]::bigint) AS a, max(m[2]::bigint) AS b, min(length(m[2])) AS len, count(DISTINCT m[2]) AS c FROM jsonb_array_elements(v_out) x, regexp_match(x ->> 'number', '^(.*?)([0-9]{1,9})$') m GROUP BY 1),
    g AS (SELECT i.pre || lpad(k::text, greatest(i.len, length(k::text)), '0') AS number FROM i, generate_series(i.a, i.b) k WHERE i.b - i.a < 10 * i.c AND NOT EXISTS (SELECT 1 FROM n WHERE n.pre = i.pre AND n.no = k) ORDER BY 1 LIMIT 50)
    SELECT pr || coalesce(jsonb_agg(jsonb_build_object('code', 'NUMBER_GAP', 'subject', 'NUMBER:' || number, 'number', number) ORDER BY number), '[]'::jsonb) INTO pr FROM g;
  END IF;
  -- a problem the user accepted leaves the list
  SELECT coalesce(jsonb_agg(x ORDER BY n), '[]'::jsonb) INTO pr FROM jsonb_array_elements(pr) WITH ORDINALITY q (x, n)
   WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_ans) a WHERE a ->> 'subject' = x ->> 'subject' AND a ->> 'question' = 'FINDING' AND a ->> 'target' = x ->> 'code' AND a ->> 'answer' = 'ACCEPT');
  pr := pr || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', 'NOT_REGISTERED', 'source_id', x -> 'source_id', 'record_id', x -> 'record_id', 'detail', x -> 'code', 'field', x -> 'field')) ORDER BY n), '[]'::jsonb)
                 FROM jsonb_array_elements(p_waiting) WITH ORDINALITY q (x, n) WHERE x ->> 'code' <> 'E-VALUE-UNCONFIRMED');
  RETURN jsonb_build_object('currency', v_func, 'year', jsonb_build_object('label', per.label, 'from', per.start_date, 'to', per.end_date), 'documents',
      (SELECT coalesce(jsonb_agg(x - ARRAY['gross', 'net', 'taxes', 'paid_on', 'nkey', 'pkey', 'dup', 'waits', 'no_entry', 'registered', 'itc_share', 'fx', 'paid_mark', 'together', 'gross_all', 'net_all', 'taxes_all'] ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_out) WITH ORDINALITY q (x, n)),
    'postings', v_posts, 'problems', pr, 'waiting', p_waiting, 'ageing', v_age - 'problems',
    'tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('code', 'CHECK_REGISTRY', 'subject', 'SUPPLIER:' || q.no, 'number', q.no, 'party', q.party, 'documents', q.n) ORDER BY q.party, q.no), '[]'::jsonb)
                FROM (SELECT x #>> '{registry,number}' AS no, min(x ->> 'party') AS party, count(*) AS n FROM jsonb_array_elements(v_out) x WHERE x #>> '{registry,number}' IS NOT NULL AND x #>> '{registry,answer}' IS NULL GROUP BY 1) q),
    'tie', jsonb_build_object('ledger', v_gl, 'classes', (SELECT coalesce(jsonb_object_agg(q.class, q.net), '{}'::jsonb) FROM (SELECT x ->> 'class' AS class, sum((x ->> 'net')::bigint) AS net FROM jsonb_array_elements(v_posts) x GROUP BY 1) q)),
    'counts', jsonb_build_object('documents', jsonb_array_length(v_out), 'unconfirmed', (SELECT count(*) FROM jsonb_array_elements(p_waiting) x WHERE x ->> 'code' = 'E-VALUE-UNCONFIRMED'), 'problems', jsonb_array_length(pr),
      'ledger', (SELECT coalesce(jsonb_object_agg(k, n), '{}'::jsonb) FROM (SELECT x ->> 'ledger' AS k, count(*) AS n FROM jsonb_array_elements(v_out) x GROUP BY 1) q),
      'payment', (SELECT coalesce(jsonb_object_agg(k, n), '{}'::jsonb) FROM (SELECT x ->> 'payment' AS k, count(*) AS n FROM jsonb_array_elements(v_out) x GROUP BY 1) q),
      'by_code', (SELECT coalesce(jsonb_object_agg(k, n), '{}'::jsonb) FROM (SELECT x ->> 'code' AS k, count(*) AS n FROM jsonb_array_elements(pr) x GROUP BY 1) q)));
END
$fn$;

-- the latest run of a side and a fiscal period
CREATE FUNCTION public.tfai_invoice_latest(p_company uuid, p_side text, p_period uuid) RETURNS public.tfai_invoice_run
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT * FROM public.tfai_invoice_run WHERE company_id = p_company AND side = p_side AND period_id = p_period ORDER BY seq DESC LIMIT 1 $fn$;

CREATE FUNCTION public.tfai_invoice_store(p_company uuid, p_user bigint, p_side text, per public.tfai_fiscal_period) RETURNS public.tfai_invoice_run
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_reg jsonb := public.tfai_invoice_register_all(p_company, p_user, p_side);
  v jsonb := public.tfai_invoice_compute(p_company, p_side, per, v_reg -> 'waiting');
  v_sha text := encode(sha256(convert_to(v::text, 'UTF8')), 'hex');
  r public.tfai_invoice_run := public.tfai_invoice_latest(p_company, p_side, per.id);
BEGIN
  IF r.result_sha256 IS DISTINCT FROM v_sha THEN
    INSERT INTO public.tfai_invoice_run (company_id, side, period_id, fiscal_year, result, result_sha256, run_by_id, run_at)
    VALUES (p_company, p_side, per.id, extract(year FROM per.end_date), v, v_sha, p_user, public.tfai_clock()) RETURNING * INTO r;
    PERFORM public.tfai_audit(p_company, p_user, 'INVOICES_RECONCILED', 'invoice_run:' || r.id, jsonb_build_object('side', p_side, 'year', r.fiscal_year, 'documents', v #> '{counts,documents}', 'problems', v #> '{counts,problems}'));
  END IF;
  RETURN r;
END
$fn$;

CREATE FUNCTION public.tfai_invoice_run_json(r public.tfai_invoice_run, p_details boolean) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('run_id', r.id, 'side', r.side, 'fiscal_year', r.fiscal_year, 'run_at', r.run_at) || CASE WHEN p_details THEN r.result ELSE r.result - ARRAY['documents', 'postings', 'waiting'] END
$fn$;

CREATE FUNCTION public.tfai_invoice_side(p jsonb, p_optional boolean) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT p ? 'side' AND p_optional THEN RETURN NULL; END IF;
  IF coalesce(p ->> 'side', '') NOT IN ('EXPENSE', 'INCOME') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "side", "allowed": ["EXPENSE", "INCOME"]}'); END IF;
  RETURN p ->> 'side';
END
$fn$;

-- the one command: register, check, match, keep the run, order the report
CREATE FUNCTION public.tfai_invoice_reconcile_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_side text;
  per public.tfai_fiscal_period;
  r public.tfai_invoice_run;
  o public.tfai_output;
  v_spec jsonb;
  s text;
  v_out jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_invoice_side(p, true);
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  FOREACH s IN ARRAY CASE WHEN v_side IS NULL THEN ARRAY['EXPENSE', 'INCOME'] ELSE ARRAY[v_side] END LOOP
    r := public.tfai_invoice_store(p_company, p_user, s, per);
    v_spec := public.tfai_report_invoices(p_company, r.fiscal_year, per, s);
    o := NULL;
    IF v_spec IS NOT NULL THEN o := public.tfai_output_order(p_company, p_user, s || '_INVOICES', r.fiscal_year, '', v_spec); END IF;
    v_out := v_out || jsonb_build_array(public.tfai_invoice_run_json(r, false) || jsonb_strip_nulls(jsonb_build_object('report', o.name)));
  END LOOP;
  RETURN jsonb_build_object('sides', v_out);
END
$fn$;

CREATE FUNCTION public.tfai_invoice_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_side text;
  per public.tfai_fiscal_period;
  r public.tfai_invoice_run;
  s text;
  v_out jsonb := '[]'::jsonb;
  v_details boolean := coalesce((p ->> 'details')::boolean, false);
  v_stale boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_invoice_side(p, true);
  IF NOT p ?| ARRAY['fiscal_year', 'period_end'] THEN  -- the year last checked, else the present one, else the newest
    p := p || coalesce((SELECT jsonb_build_object('fiscal_year', extract(year FROM f.end_date)::int, 'period_end', f.end_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'
      ORDER BY f.id = (SELECT x.period_id FROM public.tfai_invoice_run x WHERE x.company_id = p_company ORDER BY x.seq DESC LIMIT 1) DESC NULLS LAST, public.tfai_clock()::date BETWEEN f.start_date AND f.end_date DESC, f.end_date DESC LIMIT 1), '{}'::jsonb);
  END IF;
  per := public.tfai_output_period(p_company, p);
  FOREACH s IN ARRAY CASE WHEN v_side IS NULL THEN ARRAY['EXPENSE', 'INCOME'] ELSE ARRAY[v_side] END LOOP
    r := public.tfai_invoice_latest(p_company, s, per.id);
    -- something changed since: another reading, or another result of the same readings
    v_stale := EXISTS (SELECT 1 FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND CASE WHEN s = 'EXPENSE' THEN x.kind IN ('BILL', 'RECEIPT') ELSE x.kind = 'INVOICE' END
        AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_document d WHERE d.company_id = p_company AND d.record_id = x.id) AND NOT EXISTS (SELECT 1 FROM public.tfai_customer_invoice d WHERE d.company_id = p_company AND d.record_id = x.id)
        AND (r.id IS NULL OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r.result -> 'waiting') w WHERE w ->> 'record_id' = x.id::text)
             OR (EXISTS (SELECT 1 FROM jsonb_array_elements(r.result -> 'waiting') w WHERE w ->> 'record_id' = x.id::text AND w ->> 'code' = 'E-VALUE-UNCONFIRMED')
                 AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = x.id AND v.present AND NOT public.tfai_value_usable(v.id)))))
      OR (r.id IS NOT NULL AND encode(sha256(convert_to(public.tfai_invoice_compute(p_company, s, per, r.result -> 'waiting')::text, 'UTF8')), 'hex') <> r.result_sha256);
    v_out := v_out || jsonb_build_array(CASE WHEN r.id IS NULL THEN jsonb_build_object('side', s, 'fiscal_year', extract(year FROM per.end_date)::int, 'state', CASE WHEN v_stale THEN 'NOT_RUN' ELSE 'NOTHING_YET' END)
      ELSE public.tfai_invoice_run_json(r, v_details) || jsonb_build_object('state', CASE WHEN v_stale THEN 'STALE' ELSE 'CURRENT' END) || CASE WHEN NOT v_details THEN '{}'::jsonb ELSE
        jsonb_build_object('instructions', (SELECT coalesce(jsonb_agg(public.tfai_ledger_change_json(c) || jsonb_build_object('document_id', d -> 'id') ORDER BY c.entry_date, c.id), '[]'::jsonb) FROM jsonb_array_elements(r.result -> 'documents') d
          JOIN public.tfai_ledger_change_request c ON c.company_id = p_company AND c.id::text = d ->> 'request_id' WHERE d ->> 'ledger' = 'INSTRUCTED')) END END);
  END LOOP;
  RETURN jsonb_build_object('sides', v_out) || CASE WHEN v_details THEN jsonb_build_object('names', coalesce((public.tfai_invoice_setting_current(p_company)).names, '[]'::jsonb),
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name, 'kind', a.role, 'basis', a.basis) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a),
      'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN')) ELSE '{}'::jsonb END;
END
$fn$;

-- ---------------------------------------------------------------------------- answers: one list, confirmed once (FU-50, AP-011, AP-012)
CREATE FUNCTION public.tfai_invoice_answer_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_side text;
  per public.tfai_fiscal_period;
  r public.tfai_invoice_run;
  a jsonb;
  n int := 0;
  q text;
  v_sub text;
  v_ans text;
  v_target text;
  v_pct numeric;
  v_reason text;
  v_shared text;
  v_ok boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_invoice_side(p, false);
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  r := public.tfai_invoice_latest(p_company, v_side, per.id);
  IF r.id IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  v_shared := public.tfai_note_text(p, 'reason', 400, true);
  IF jsonb_typeof(p -> 'answers') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'answers') NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "answers"}'); END IF;
  FOR a IN SELECT x FROM jsonb_array_elements(p -> 'answers') x LOOP
    n := n + 1;
    IF jsonb_typeof(a) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'answers', 'row', n)); END IF;
    v_sub := coalesce(a ->> 'subject', '');
    q := coalesce(a ->> 'question', '');
    v_ans := coalesce(a ->> 'answer', '');
    v_target := coalesce(a ->> 'target', '');
    v_reason := coalesce(public.tfai_note_text(a, 'reason', 400, true), v_shared, '');
    IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', jsonb_build_object('field', 'reason', 'row', n)); END IF;
    v_ok := CASE q WHEN 'LEDGER' THEN v_ans IN ('ACCEPT', 'REJECT') WHEN 'BANK_LINE' THEN v_ans IN ('ACCEPT', 'REJECT') WHEN 'COST' THEN v_ans IN ('COMPANY', 'PERSONAL', 'MIXED') AND v_side = 'EXPENSE'
      WHEN 'KIND' THEN v_ans IN ('EXPENSE', 'ASSET', 'MEALS') AND v_side = 'EXPENSE' WHEN 'REGISTRY' THEN v_ans IN ('REGISTERED', 'NOT_REGISTERED') AND v_side = 'EXPENSE' WHEN 'NO_INVOICE' THEN v_ans IN ('YES', 'NO')
      WHEN 'STATUS' THEN v_ans IN ('DISPUTED', 'WRITTEN_OFF', 'NORMAL') WHEN 'FINDING' THEN v_ans IN ('ACCEPT', 'REOPEN') ELSE false END;
    IF NOT v_ok THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'answer', 'row', n)); END IF;
    v_ok := CASE WHEN q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS') THEN EXISTS (SELECT 1 FROM jsonb_array_elements(r.result -> 'documents') d WHERE v_sub = 'DOC:' || (d ->> 'id'))
      WHEN q = 'REGISTRY' THEN EXISTS (SELECT 1 FROM jsonb_array_elements(r.result -> 'documents') d WHERE v_sub = 'SUPPLIER:' || (d #>> '{registry,number}'))
      WHEN q = 'NO_INVOICE' THEN EXISTS (SELECT 1 FROM jsonb_array_elements(r.result -> 'postings') d WHERE v_sub = 'POSTING:' || (d ->> 'key'))
      WHEN v_ans = 'ACCEPT' THEN EXISTS (SELECT 1 FROM jsonb_array_elements(r.result -> 'problems') d WHERE d ->> 'subject' = v_sub AND d ->> 'code' = v_target)
      ELSE EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, v_side) d WHERE d.subject = v_sub AND d.question = 'FINDING' AND d.target = v_target) END;
    IF NOT v_ok THEN PERFORM public.tfai_refuse('E-INVOICE-SUBJECT', jsonb_build_object('field', 'subject', 'row', n)); END IF;
    v_ok := CASE q WHEN 'LEDGER' THEN EXISTS (SELECT 1 FROM public.tfai_invoice_postings(p_company, v_side, per.start_date - 90, per.end_date + 90) x WHERE x ->> 'key' = v_target)
      WHEN 'BANK_LINE' THEN EXISTS (SELECT 1 FROM public.tfai_invoice_lines(p_company, v_side, per.start_date - 185, per.end_date + 270) x WHERE x ->> 'id' = v_target) WHEN 'FINDING' THEN true ELSE v_target = '' END;
    IF NOT v_ok THEN PERFORM public.tfai_refuse('E-INVOICE-SUBJECT', jsonb_build_object('field', 'target', 'row', n)); END IF;
    v_pct := NULL;
    IF v_ans = 'MIXED' THEN
      IF coalesce(a ->> 'percent', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' OR (a ->> 'percent')::numeric <= 0 THEN PERFORM public.tfai_refuse('E-INPUT-NUMBER', jsonb_build_object('field', 'percent', 'row', n)); END IF;
      v_pct := (a ->> 'percent')::numeric;
    END IF;
    INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
    VALUES (p_company, v_side, v_sub, q, v_target, v_ans, CASE WHEN v_pct IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('percent', trim_scale(v_pct)::text) END, v_reason, p_user, public.tfai_clock());
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'INVOICES_ANSWERED', 'invoice_run:' || r.id, jsonb_build_object('side', v_side, 'year', r.fiscal_year, 'answers', n));
  RETURN public.tfai_invoice_run_json(public.tfai_invoice_store(p_company, p_user, v_side, per), false) || jsonb_build_object('answers', n);
END
$fn$;

-- what a proposed answer is bound to: the last answers to the same subjects, the settings, and the document
CREATE FUNCTION public.tfai_decision_subject_invoice(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('settings', (SELECT max(s.version_no) FROM public.tfai_invoice_setting s WHERE s.company_id = p_company),
    'answers', (SELECT jsonb_object_agg(q.subject, q.id) FROM (SELECT a.subject, max(a.id) AS id FROM public.tfai_invoice_answer a WHERE a.company_id = p_company
       AND a.subject IN (SELECT x ->> 'subject' FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p -> 'answers') = 'array' THEN p -> 'answers' ELSE '[]' END) x UNION ALL SELECT 'DOC:' || (p ->> 'document_id')) GROUP BY 1) q),
    'result', CASE WHEN p ? 'document_id' THEN (SELECT r.result_sha256 FROM public.tfai_invoice_run r WHERE r.company_id = p_company AND r.side = p ->> 'side' ORDER BY r.seq DESC LIMIT 1) END))
$fn$;

-- ---------------------------------------------------------------------------- the correction of one document's posting (FU-50, AR-010)
-- the account of a role: the one given, else the only one there is
CREATE FUNCTION public.tfai_invoice_account(p_company uuid, p_role text, p_given text, p_field text) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text[];
BEGIN
  IF p_given IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.tfai_invoice_roles(p_company) r WHERE r.account = p_given) THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', p_field, 'account', left(p_given, 120))); END IF;
    RETURN p_given;
  END IF;
  SELECT array_agg(r.account ORDER BY r.account) INTO v FROM public.tfai_invoice_roles(p_company) r WHERE r.role = p_role;
  IF coalesce(cardinality(v), 0) <> 1 THEN PERFORM public.tfai_refuse('E-INVOICE-ACCOUNT', jsonb_build_object('field', p_field, 'rule', p_role, 'items', to_jsonb(coalesce(v[1:20], '{}')))); END IF;
  RETURN v[1];
END
$fn$;

CREATE FUNCTION public.tfai_invoice_correct_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_side text;
  per public.tfai_fiscal_period;
  r public.tfai_invoice_run;
  d jsonb;
  c public.tfai_ledger_change_request;
  v_value bigint;
  v_itc bigint;
  v_own bigint;
  v_main text;
  v_date date;
  v_credit text;
  v_lines jsonb;
  v_reason text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_invoice_side(p, false);
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  r := public.tfai_invoice_store(p_company, p_user, v_side, per);  -- the figures of now, not those of an older run
  SELECT x INTO d FROM jsonb_array_elements(r.result -> 'documents') x WHERE x ->> 'id' = public.tfai_uuid(p ->> 'document_id')::text;
  IF d IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF d ->> 'ledger' NOT IN ('MISSING', 'DIFFERENCE') THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  v_value := (d ->> 'value')::bigint;
  IF v_value IS NULL THEN PERFORM public.tfai_refuse('E-INVOICE-RATE', jsonb_build_object('field', 'document_id')); END IF;
  v_date := (d ->> 'issue')::date;
  v_main := nullif(btrim(coalesce(p ->> 'account', '')), '');
  IF v_side = 'INCOME' THEN
    v_itc := (d ->> 'tax_value')::bigint;
    v_main := public.tfai_invoice_account(p_company, 'INCOME', v_main, 'account');
    v_lines := jsonb_build_array(jsonb_build_object('account', public.tfai_invoice_account(p_company, 'RECEIVABLE', p ->> 'other_account', 'other_account'), 'debit_minor', v_value, 'credit_minor', 0),
                                 jsonb_build_object('account', v_main, 'debit_minor', 0, 'credit_minor', v_value - v_itc));
    IF v_itc > 0 THEN v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', public.tfai_invoice_account(p_company, 'TAX', p ->> 'tax_account', 'tax_account'), 'debit_minor', 0, 'credit_minor', v_itc)); END IF;
  ELSE
    v_itc := (d ->> 'itc')::bigint;
    v_own := v_value - round(v_value * (d ->> 'share')::numeric / 100);  -- the part that is not the company's
    IF v_own = v_value AND d ->> 'payment' = 'OWNER_PAID' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;  -- private cost, paid privately: no entry, only the posting to take out
    IF v_own < v_value THEN
      IF v_main IS NULL AND d #>> '{posting,key}' IS NOT NULL AND NOT d -> 'diffs' ? 'ACCOUNT' THEN  -- the account it was posted on stays right
        SELECT CASE WHEN strpos(x ->> 'accounts', ', ') = 0 THEN x ->> 'accounts' END INTO v_main FROM jsonb_array_elements(r.result -> 'postings') x WHERE x ->> 'key' = d #>> '{posting,key}';
      END IF;
      v_main := public.tfai_invoice_account(p_company, CASE WHEN d ->> 'cost_kind' = 'ASSET' THEN 'ASSET' ELSE 'COST' END, v_main, 'account');
      v_lines := jsonb_build_array(jsonb_build_object('account', v_main, 'debit_minor', v_value - v_own - v_itc, 'credit_minor', 0));
    ELSE
      v_lines := '[]'::jsonb;
    END IF;
    IF v_itc > 0 THEN v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', public.tfai_invoice_account(p_company, 'TAX', p ->> 'tax_account', 'tax_account'), 'debit_minor', v_itc, 'credit_minor', 0)); END IF;
    IF d ->> 'payment' = 'OWNER_PAID' THEN
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', public.tfai_invoice_account(p_company, 'SHAREHOLDER', p ->> 'other_account', 'other_account'), 'debit_minor', 0, 'credit_minor', v_value - v_own));
    ELSE
      IF v_own > 0 THEN v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', public.tfai_invoice_account(p_company, 'SHAREHOLDER', p ->> 'shareholder_account', 'shareholder_account'), 'debit_minor', v_own, 'credit_minor', 0)); END IF;
      -- paid at once by one line of an account the ledger knows: against that account on that day; else against the payables
      IF d ->> 'payment' = 'PAID' AND jsonb_array_length(d -> 'paid') = 1 AND d ->> 'pay_how' <> 'TOGETHER' AND (d #>> '{paid,0,date}')::date BETWEEN per.start_date AND per.end_date THEN
        v_credit := (public.tfai_recon_rules_current(p_company)).ledger_accounts ->> (d #>> '{paid,0,account_id}');
        IF v_credit IS NOT NULL THEN v_date := (d #>> '{paid,0,date}')::date; END IF;
      END IF;
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', coalesce(nullif(btrim(coalesce(p ->> 'other_account', '')), ''), v_credit, public.tfai_invoice_account(p_company, 'PAYABLE', NULL, 'other_account')), 'debit_minor', 0, 'credit_minor', v_value));
    END IF;
  END IF;
  v_reason := left('Invoice ' || coalesce((d ->> 'number') || ' ', '') || 'of ' || (d ->> 'party') || ' dated ' || (d ->> 'issue')
    || CASE WHEN d #>> '{posting,key}' IS NOT NULL THEN '. It replaces the posting of ' || (d #>> '{posting,date}') || ' "' || left(d #>> '{posting,descr}', 120) || '": take that one out or reverse it' ELSE '' END, 390) || '.';
  c := public.tfai_ledger_change_create(p_company, p_user, 'USER', NULL, NULL, v_date, r.result ->> 'currency', v_lines, v_reason);
  INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
  VALUES (p_company, v_side, 'DOC:' || (d ->> 'id'), 'INSTRUCTION', '', 'INSTRUCTED', jsonb_build_object('request_id', c.id, 'token', c.token), 'Ledger instruction for this invoice', p_user, public.tfai_clock());
  PERFORM public.tfai_invoice_store(p_company, p_user, v_side, per);
  RETURN public.tfai_ledger_change_json(c);
END
$fn$;
