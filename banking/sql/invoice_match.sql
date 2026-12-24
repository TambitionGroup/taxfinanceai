-- WP-13 (FU-49): the postings of the ledger exports, the bank and card lines, and the matching of both with the documents of one side.
-- Every pass is a greedy loop over an ordered list of pairs, so the same data always give the same result.
-- the rows of the newest general ledger export for each day and account, with the role of the account
CREATE FUNCTION public.tfai_invoice_gl(p_company uuid, p_from date, p_to date)
  RETURNS TABLE (entry_date date, description text, account text, role text, debit bigint, credit bigint, ord bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT id, seq, upper(btrim(account_code)) AS account, coalesce(coverage_from, coverage_to, as_of) AS d1, coalesce(coverage_to, as_of) AS d2
                            FROM public.tfai_ledger_report WHERE company_id = p_company AND kind = 'GL_DETAIL'),
  roles AS MATERIALIZED (SELECT * FROM public.tfai_invoice_roles(p_company))
  SELECT l.entry_date, btrim(l.description), btrim(l.account_code), coalesce(o.role, 'OTHER'), l.debit_minor, l.credit_minor, row_number() OVER (ORDER BY r.seq, l.line_no)
    FROM r JOIN public.tfai_ledger_detail_line l ON l.company_id = p_company AND l.report_id = r.id
    LEFT JOIN roles o ON o.account = btrim(l.account_code)
   WHERE l.entry_date BETWEEN p_from AND p_to
     AND NOT EXISTS (SELECT 1 FROM r n WHERE n.seq > r.seq AND l.entry_date BETWEEN n.d1 AND n.d2 AND (n.account IS NULL OR n.account = upper(btrim(l.account_code))))
$fn$;

-- One posting = the rows of one day and one description; two equal purchases of one day are two postings when their rows balance in pairs.
-- An export of single accounts shows only one side: gross and tax are then taken from the rows that are there, else left open.
CREATE FUNCTION public.tfai_invoice_postings(p_company uuid, p_side text, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS MATERIALIZED (
    SELECT g.*, CASE WHEN p_side = 'EXPENSE' THEN g.debit - g.credit ELSE g.credit - g.debit END AS s,
           CASE WHEN g.role = 'TAX' THEN 'T' WHEN CASE WHEN p_side = 'EXPENSE' THEN g.role IN ('COST', 'ASSET', 'NO_INVOICE') ELSE g.role = 'INCOME' END THEN 'M' ELSE 'O' END AS c
      FROM public.tfai_invoice_gl(p_company, p_from, p_to) g),
  n AS (SELECT l.*, row_number() OVER (PARTITION BY entry_date, description, c ORDER BY ord) AS rn FROM l),
  k AS (SELECT entry_date, description, count(*) FILTER (WHERE c = 'M') AS m, count(*) FILTER (WHERE c = 'T') AS t, count(*) FILTER (WHERE c = 'O') AS o
          FROM n GROUP BY 1, 2 HAVING bool_or(c = 'M')),
  b AS (SELECT entry_date, description, bool_and(z = 0) AS even FROM (SELECT entry_date, description, rn, sum(s) AS z FROM n GROUP BY 1, 2, 3) q GROUP BY 1, 2),
  u AS (
    SELECT n.entry_date, n.description, CASE WHEN k.m > 1 AND ((k.o = k.m AND k.t IN (0, k.m) AND b.even) OR (k.o = 0 AND k.t = 0)) THEN n.rn ELSE 0 END AS part,
           sum(s) FILTER (WHERE c = 'M') AS net, sum(s) FILTER (WHERE c = 'T') AS tax, -sum(s) FILTER (WHERE c = 'O') AS other, sum(s) AS rest,
           bool_or(role IN ('COST', 'ASSET', 'INCOME')) AS needs, bool_or(role = 'ASSET') AS asset,
           jsonb_agg(jsonb_build_object('account', account, 'role', role, 'debit', debit, 'credit', credit) ORDER BY ord) AS rows
      FROM n JOIN k USING (entry_date, description) JOIN b USING (entry_date, description) GROUP BY 1, 2, 3),
  v AS (SELECT u.*, CASE WHEN rest = 0 THEN net + coalesce(tax, 0) WHEN other IS NOT NULL THEN other WHEN tax IS NOT NULL THEN net + tax END AS gross,
               CASE WHEN rest = 0 THEN coalesce(tax, 0) WHEN other IS NOT NULL THEN other - net ELSE tax END AS vat FROM u)
  SELECT jsonb_build_object('key', left(encode(sha256(convert_to(concat_ws('|', entry_date, description, net, vat,
             row_number() OVER (PARTITION BY entry_date, description, net, vat ORDER BY part)), 'UTF8')), 'hex'), 24),
           'date', entry_date, 'descr', description, 'net', net, 'tax', vat, 'gross', gross, 'needs', needs AND net <> 0, 'asset', asset, 'rows', rows)
    FROM v ORDER BY entry_date, description, part
$fn$;

-- the bank and card lines that can settle a document of this side; transfers and card settlements between own accounts are left out
CREATE FUNCTION public.tfai_invoice_lines(p_company uuid, p_side text, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH func AS (SELECT coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') AS cur, (public.tfai_recon_rules_current(p_company)).fx_rates AS rates)
  SELECT jsonb_build_object('id', l.id, 'date', l.posted_on, 'descr', concat_ws(' ', l.description, nullif(l.external_ref, '')), 'cur', l.currency, 'amt', l.amount_minor, 'account', a.display_name, 'account_id', a.id,
           'fcur', x.v ->> 'txn_currency', 'famt', (x.v ->> 'txn_minor')::bigint, 'val', CASE WHEN l.currency = f.cur THEN l.amount_minor ELSE (x.v ->> 'value_minor')::bigint END)
    FROM func f CROSS JOIN public.tfai_account a CROSS JOIN LATERAL public.tfai_recon_statements(p_company, a.id) s
    JOIN public.tfai_txn_line l ON l.company_id = p_company AND l.statement_id = s.id
    CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(p_company, l.id, f.cur, f.rates) AS v) x
   WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD') AND l.posted_on BETWEEN p_from AND p_to AND l.duplicate_of_id IS NULL AND l.amount_minor > 0
     AND public.tfai_line_out(a.kind, l.effect) = (p_side = 'EXPENSE')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_event_member m JOIN public.tfai_economic_event e ON e.company_id = m.company_id AND e.id = m.event_id
                      WHERE m.company_id = p_company AND m.member_type = 'TXN_LINE' AND m.member_id = l.id AND e.kind IN ('TRANSFER', 'CARD_SETTLEMENT'))
   ORDER BY l.posted_on, l.line_no, l.id
$fn$;

-- are the statements of every bank and card account that has any there for these days
CREATE FUNCTION public.tfai_invoice_bank_covers(p_company uuid, p_from date, p_to date) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(bool_and(q.r @> daterange(p_from, greatest(p_from, p_to), '[]')), false)
    FROM (SELECT range_agg(daterange(s.period_start, s.period_end, '[]')) AS r FROM public.tfai_statement s JOIN public.tfai_account a ON a.company_id = s.company_id AND a.id = s.account_id
           WHERE s.company_id = p_company AND a.kind IN ('BANK', 'CARD') AND a.status = 'ACTIVE' GROUP BY a.id) q
$fn$;

-- ---------------------------------------------------------------------------- payment: document -> {how, sure, lines, settled, value}
CREATE FUNCTION public.tfai_invoice_match_bank(p_side text, p_docs jsonb, p_lines jsonb, p_ans jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m jsonb := '{}'::jsonb;
  used uuid[] := '{}';
  r record;
  x record;
  v_docs uuid[];
  v_lines uuid[];
  v_sum numeric;
BEGIN
  -- 1. lines the user accepted, one or several per document
  FOR r IN SELECT d.id, array_agg(l.id ORDER BY l.date, l.id) AS lines FROM jsonb_to_recordset(p_docs) d (id uuid)
             JOIN jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) ON a.subject = 'DOC:' || d.id AND a.question = 'BANK_LINE' AND a.answer = 'ACCEPT'
             JOIN jsonb_to_recordset(p_lines) l (id uuid, date date) ON l.id::text = a.target GROUP BY d.id LOOP
    m := m || jsonb_build_object(r.id, jsonb_build_object('how', 'ACCEPTED', 'sure', true, 'lines', to_jsonb(r.lines)));
    used := used || r.lines;
  END LOOP;
  -- 2. and 3. one line of the same amount: the number, then the name; the earliest line first
  FOR r IN
    WITH d AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_docs) d (id uuid, party text, nkey text, issue date, due date, cur text, total bigint, fx numeric, dup boolean, owner_paid boolean) WHERE NOT dup AND NOT owner_paid),
    l AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_lines) l (id uuid, date date, descr text, cur text, amt bigint, fcur text, famt bigint, val bigint)),
    c AS (SELECT d.id AS doc, l.id AS line, d.issue, l.date, d.party, d.nkey, l.descr, 0 AS near FROM d JOIN l ON l.cur = d.cur AND l.amt = d.total
          UNION SELECT d.id, l.id, d.issue, l.date, d.party, d.nkey, l.descr, 0 FROM d JOIN l ON l.fcur = d.cur AND l.famt = d.total
          UNION SELECT d.id, l.id, d.issue, l.date, d.party, d.nkey, l.descr, 1 FROM d JOIN l ON l.cur <> d.cur AND l.fcur IS NULL AND abs(l.val - d.total * d.fx) <= d.total * d.fx * 0.03
                 AND l.date BETWEEN d.issue - 5 AND d.issue + 60)
    SELECT c.*, public.tfai_number_in(c.nkey, c.party, c.descr) AS num FROM c JOIN d ON d.id = c.doc
     WHERE c.date BETWEEN d.issue - 5 AND coalesce(d.due, d.issue) + 180 AND (public.tfai_number_in(c.nkey, c.party, c.descr) OR public.tfai_party_in(c.party, c.descr))
       AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.subject = 'DOC:' || c.doc AND a.question = 'BANK_LINE' AND a.target = c.line::text AND a.answer = 'REJECT')
     ORDER BY num DESC, near, c.issue, c.doc, c.date, c.line
  LOOP
    IF NOT m ? r.doc::text AND NOT r.line = ANY (used) THEN
      m := m || jsonb_build_object(r.doc, jsonb_build_object('how', CASE WHEN r.num THEN 'NUMBER' ELSE 'NAME' END, 'sure', true, 'lines', jsonb_build_array(r.line)));
      used := used || r.line;
    END IF;
  END LOOP;
  -- 4. one line for several invoices of the party that follow each other
  FOR r IN SELECT * FROM jsonb_to_recordset(p_lines) l (id uuid, date date, descr text, cur text, amt bigint) ORDER BY l.date, l.id LOOP
    CONTINUE WHEN r.id = ANY (used);
    v_docs := '{}';
    SELECT q.docs INTO v_docs FROM (
      WITH o AS (SELECT d.id, d.pkey, d.issue, d.total, row_number() OVER (PARTITION BY d.pkey ORDER BY d.issue, d.id) AS n
                   FROM jsonb_to_recordset(p_docs) d (id uuid, party text, pkey text, issue date, due date, cur text, total bigint, dup boolean, owner_paid boolean)
                  WHERE NOT d.dup AND NOT d.owner_paid AND d.cur = r.cur AND NOT m ? d.id::text AND d.issue <= r.date + 5 AND r.date <= coalesce(d.due, d.issue) + 180
                    AND d.total < r.amt AND public.tfai_party_in(d.party, r.descr, true))
      SELECT a.n, array_agg(b.id) OVER w AS docs, sum(b.total) OVER w AS total FROM o a JOIN o b ON b.pkey = a.pkey AND b.n BETWEEN a.n AND a.n + 24 WINDOW w AS (PARTITION BY a.id ORDER BY b.n)) q
     WHERE q.total = r.amt ORDER BY q.n LIMIT 1;
    IF cardinality(v_docs) > 1 THEN
      SELECT m || jsonb_object_agg(k, jsonb_build_object('how', 'TOGETHER', 'sure', true, 'lines', jsonb_build_array(r.id), 'part', true)) INTO m FROM unnest(v_docs) k;
      used := used || r.id;
    END IF;
  END LOOP;
  -- 5. several lines for one invoice
  FOR r IN SELECT * FROM jsonb_to_recordset(p_docs) d (id uuid, party text, pkey text, nkey text, issue date, due date, cur text, total bigint, dup boolean, owner_paid boolean)
            WHERE NOT d.dup AND NOT d.owner_paid ORDER BY d.issue, d.id LOOP
    CONTINUE WHEN m ? r.id::text;
    v_lines := '{}';
    SELECT q.lines INTO v_lines FROM (
      WITH o AS (SELECT l.id, l.amt, row_number() OVER (ORDER BY l.date, l.id) AS n FROM jsonb_to_recordset(p_lines) l (id uuid, date date, descr text, cur text, amt bigint)
                  WHERE NOT l.id = ANY (used) AND l.cur = r.cur AND l.amt < r.total AND l.date BETWEEN r.issue - 5 AND coalesce(r.due, r.issue) + 180
                    AND (public.tfai_party_in(r.party, l.descr, true) OR public.tfai_number_in(r.nkey, r.party, l.descr)))
      SELECT a.n, array_agg(b.id) OVER w AS lines, sum(b.amt) OVER w AS total FROM o a JOIN o b ON b.n BETWEEN a.n AND a.n + 24 WINDOW w AS (PARTITION BY a.id ORDER BY b.n)) q
     WHERE q.total = r.total ORDER BY q.n LIMIT 1;
    IF cardinality(v_lines) > 1 THEN
      m := m || jsonb_build_object(r.id, jsonb_build_object('how', 'PARTS', 'sure', true, 'lines', to_jsonb(v_lines)));
      used := used || v_lines;
    END IF;
  END LOOP;
  -- 6. a part: the number is in the text, or an incoming payment of a customer with one open invoice
  FOR r IN
    WITH d AS MATERIALIZED (SELECT *, count(*) OVER (PARTITION BY pkey) AS open FROM jsonb_to_recordset(p_docs) d (id uuid, party text, pkey text, nkey text, issue date, due date, cur text, total bigint, dup boolean, owner_paid boolean)
                             WHERE NOT dup AND NOT owner_paid AND NOT m ? id::text)
    SELECT d.id AS doc, d.total, l.id AS line, l.amt FROM d JOIN jsonb_to_recordset(p_lines) l (id uuid, date date, descr text, cur text, amt bigint) ON l.cur = d.cur AND l.amt < d.total AND l.date BETWEEN d.issue - 5 AND coalesce(d.due, d.issue) + 180
     WHERE NOT l.id = ANY (used) AND (public.tfai_number_in(d.nkey, d.party, l.descr) OR (p_side = 'INCOME' AND d.open = 1 AND public.tfai_party_in(d.party, l.descr, true)))
       AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.subject = 'DOC:' || d.id AND a.question = 'BANK_LINE' AND a.target = l.id::text AND a.answer = 'REJECT')
     ORDER BY d.issue, d.id, l.date, l.id
  LOOP
    CONTINUE WHEN r.line = ANY (used);
    -- a line that would take the parts past the invoice belongs to something else
    CONTINUE WHEN r.amt + coalesce((SELECT sum(l.amt) FROM jsonb_to_recordset(p_lines) l (id uuid, amt bigint) WHERE m #> ARRAY[r.doc::text, 'lines'] ? l.id::text), 0) > r.total;
    m := m || jsonb_build_object(r.doc, jsonb_build_object('how', 'PART', 'sure', true, 'lines', coalesce(m #> ARRAY[r.doc::text, 'lines'], '[]'::jsonb) || to_jsonb(r.line)));
    used := used || r.line;
  END LOOP;
  -- 7. only the amount fits, and nothing else fits it: the user decides
  FOR r IN
    WITH c AS (SELECT d.id AS doc, l.id AS line, d.issue FROM jsonb_to_recordset(p_docs) d (id uuid, issue date, due date, cur text, total bigint, dup boolean, owner_paid boolean)
                 JOIN jsonb_to_recordset(p_lines) l (id uuid, date date, descr text, cur text, amt bigint, fcur text, famt bigint) ON ((l.cur = d.cur AND l.amt = d.total) OR (l.fcur = d.cur AND l.famt = d.total))
                WHERE NOT d.dup AND NOT d.owner_paid AND NOT m ? d.id::text AND NOT l.id = ANY (used) AND l.date BETWEEN d.issue - 5 AND coalesce(d.due, d.issue) + 60
                  AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.subject = 'DOC:' || d.id AND a.question = 'BANK_LINE' AND a.target = l.id::text AND a.answer = 'REJECT'))
    SELECT * FROM (SELECT c.*, count(*) OVER (PARTITION BY doc) AS a, count(*) OVER (PARTITION BY line) AS b FROM c) q WHERE a = 1 AND b = 1 ORDER BY issue, doc
  LOOP
    m := m || jsonb_build_object(r.doc, jsonb_build_object('how', 'AMOUNT', 'sure', false, 'lines', jsonb_build_array(r.line)));
  END LOOP;
  -- what was settled, in the currency of the document and in the company's
  SELECT coalesce(jsonb_object_agg(q.doc, m -> q.doc || jsonb_build_object('settled', least(q.settled, q.total), 'value',
           CASE WHEN q.settled > q.total AND q.known THEN round(q.val * q.total / q.settled) WHEN q.settled >= q.total THEN q.val END, 'last', q.last, 'rows', q.rows)), '{}'::jsonb) INTO m
    FROM (SELECT d.id::text AS doc, d.total, max(l.date) AS last, bool_and(l.cur = d.cur OR coalesce(l.fcur = d.cur, false)) AS known,
                 CASE WHEN m #> ARRAY[d.id::text, 'part'] IS NOT NULL THEN d.total ELSE sum(CASE WHEN l.cur = d.cur THEN l.amt WHEN l.fcur = d.cur THEN l.famt ELSE d.total END) END AS settled,
                 CASE WHEN m #> ARRAY[d.id::text, 'part'] IS NOT NULL THEN round(sum(l.val::numeric / l.amt * d.total)) ELSE sum(l.val) END AS val,
                 jsonb_agg(jsonb_build_object('id', l.id, 'date', l.date, 'descr', l.descr, 'cur', l.cur, 'amt', l.amt, 'account', l.account, 'account_id', l.account_id) ORDER BY l.date, l.id) AS rows
            FROM jsonb_to_recordset(p_docs) d (id uuid, cur text, total bigint)
            JOIN jsonb_to_recordset(p_lines) l (id uuid, date date, descr text, cur text, amt bigint, fcur text, famt bigint, val bigint, account text, account_id uuid) ON m #> ARRAY[d.id::text, 'lines'] ? l.id::text
           GROUP BY d.id, d.total) q;
  RETURN m;
END
$fn$;

-- ---------------------------------------------------------------------------- ledger: document -> {key, how, sure}
-- p_docs carry the amounts a posting may show: gross (the invoice, its settled value, the business share) and net
CREATE FUNCTION public.tfai_invoice_match_ledger(p_docs jsonb, p_units jsonb, p_ans jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m jsonb := '{}'::jsonb;
  used text[] := '{}';
  r record;
BEGIN
  FOR r IN
    WITH d AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_docs) d (id uuid, party text, nkey text, issue date, token text, gross bigint[], net bigint[], paid_on date[], members uuid[], gross_all bigint[], dup boolean, no_entry boolean) WHERE NOT dup AND NOT no_entry),
    u AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_units) u (key text, date date, descr text, net bigint, gross bigint)),
    eq AS (SELECT DISTINCT d.id, u.key FROM d CROSS JOIN LATERAL unnest(d.gross) g JOIN u ON u.gross = g
           UNION SELECT d.id, u.key FROM d CROSS JOIN LATERAL unnest(d.net || d.gross) g JOIN u ON u.gross IS NULL AND u.net = g),
    c AS (  -- the pass of each pair that can be one
      SELECT d.id, a.target AS key, 1 AS pass, 0 AS far FROM d JOIN jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text)
               ON a.subject = 'DOC:' || d.id AND a.question = 'LEDGER' AND a.answer = 'ACCEPT' JOIN u ON u.key = a.target
      UNION ALL SELECT d.id, u.key, 2, 0 FROM d JOIN u ON d.token IS NOT NULL AND strpos(upper(u.descr), d.token) > 0
      UNION ALL SELECT d.id, u.key, CASE WHEN eq.id IS NOT NULL THEN 3 WHEN public.tfai_party_in(d.party, u.descr) THEN 4 ELSE 9 END, abs(u.date - d.issue)
        FROM d JOIN u ON u.date BETWEEN d.issue - 31 AND d.issue + 400 AND public.tfai_number_in(d.nkey, d.party, u.descr) LEFT JOIN eq ON eq.id = d.id AND eq.key = u.key
      UNION ALL SELECT d.id, u.key, 5, abs(u.date - d.issue) FROM eq JOIN d USING (id) JOIN u USING (key) WHERE u.date BETWEEN d.issue - 5 AND d.issue + 45 AND public.tfai_party_in(d.party, u.descr)
      UNION ALL SELECT d.id, u.key, 6, 0 FROM eq JOIN d USING (id) JOIN u USING (key) WHERE u.date = ANY (d.paid_on)
      UNION ALL SELECT d.id, u.key, 7, abs(u.date - d.paid_on[1]) FROM d JOIN u ON u.gross = d.gross_all[1] AND u.date BETWEEN d.paid_on[1] - 5 AND d.paid_on[1] + 5  -- one posting for all that one line settled
      UNION ALL SELECT d.id, u.key, 8, abs(u.date - d.issue) FROM eq JOIN d USING (id) JOIN u USING (key) WHERE u.date BETWEEN d.issue - 5 AND d.issue + 45
      UNION ALL SELECT d.id, u.key, 10, abs(u.date - d.issue) FROM d JOIN u ON u.date BETWEEN d.issue - 5 AND d.issue + 45
         AND abs(coalesce(u.gross, u.net) - d.gross[1]) <= greatest(500, d.gross[1] * 0.05) WHERE public.tfai_party_in(d.party, u.descr))
    SELECT c.id, c.key, c.pass, c.far, d.issue, CASE WHEN c.pass = 7 THEN d.members ELSE ARRAY[c.id] END AS ids FROM c JOIN d USING (id)
     WHERE c.pass = 1 OR NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.subject = 'DOC:' || c.id AND a.question = 'LEDGER' AND a.target = c.key AND a.answer = 'REJECT')
     ORDER BY c.pass, c.far, d.issue, c.id, c.key
  LOOP
    IF NOT m ?| r.ids::text[] AND NOT r.key = ANY (used) THEN
      SELECT m || jsonb_object_agg(i, jsonb_build_object('key', r.key, 'sure', r.pass <= 7,
        'how', (ARRAY['ACCEPTED', 'REFERENCE', 'NUMBER', 'NUMBER', 'NAME', 'PAYMENT_DAY', 'TOGETHER', 'AMOUNT', 'NUMBER_ONLY', 'NEAR'])[r.pass])) INTO m FROM unnest(r.ids) i;
      used := used || r.key;
    END IF;
  END LOOP;
  RETURN m;
END
$fn$;
