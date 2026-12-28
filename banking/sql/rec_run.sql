-- R-086 to R-092, design section 11: what the reconciliation of a fiscal year compares, and how. Every amount is a whole number of cents, every
-- rule is a fixed rule of the database: the same papers and the same ledger always give the same report. An amount with a plus sign raises an
-- account of the company at the bank, one with a minus sign lowers it.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the words of a bank text or a ledger text that name somebody
CREATE FUNCTION public.tfai_rec_words(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(w ORDER BY w), '{}') FROM unnest(public.tfai_supplier_words(p_text)) w
   WHERE length(w) >= 4 AND w <> ALL ('{PAYMENT,PAYMENTS,PAID,INVOICE,INVOICES,PURCHASE,PURCHASES,TRANSFER,TRANSFERS,ETRANSFER,DEPOSIT,DEPOSITS,BANK,CARD,DEBIT,CREDIT,VISA,MASTERCARD,INTERAC,CHEQUE,CHECK,CANADA,TORONTO,ONTARIO,
     ONLINE,BILL,FROM,PREAUTHORIZED,AUTOPAY,RETAIL,SERVICE,SERVICES,WITHDRAWAL,TRANSACTION,ACCOUNT,POINT,SALE,MISC,ENTRY,JOURNAL,EXPENSE,EXPENSES,MONTHLY,WITH,INTERNET,BRANCH}'::text[])
$fn$;

-- the rate that lies in two amounts of one item
CREATE FUNCTION public.tfai_rec_rate(p_minor bigint, p_foreign bigint, p_func text, p_currency text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_foreign <> 0 THEN round((abs(p_minor)::numeric / power(10::numeric, (SELECT x.exponent FROM public.tfai_currency x WHERE x.code = p_func)))
    / (abs(p_foreign)::numeric / power(10::numeric, (SELECT x.exponent FROM public.tfai_currency x WHERE x.code = p_currency))), 4)::text END
$fn$;

-- the accounts of the ledger under one key, whether a report names them by number or by name
CREATE FUNCTION public.tfai_rec_accounts(p_company uuid) RETURNS TABLE (account text, key text, name text, type text, role text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH m AS MATERIALIZED (SELECT lower(btrim(x.account_code)) AS code, lower(btrim(x.account_name)) AS words, x.account_name, x.account_type, x.line_no FROM public.tfai_account_map(p_company) x)
  SELECT o.account, coalesce(c.code, lower(btrim(o.account))), coalesce(nullif(o.name, ''), c.account_name, ''), coalesce(c.account_type, ''), o.role
    FROM public.tfai_invoice_roles(p_company) o
    LEFT JOIN LATERAL (SELECT m.* FROM m WHERE m.code = lower(btrim(o.account)) OR m.words = lower(btrim(o.account)) ORDER BY m.code = lower(btrim(o.account)) DESC, m.line_no LIMIT 1) c ON true
$fn$;

-- each bank account and card with its account in the ledger: the text of the outside ledger, and the account of the own chart
CREATE FUNCTION public.tfai_rec_link(p_company uuid) RETURNS TABLE (account_id uuid, name text, kind text, currency text, ledger text, ledger_key text, chart_id uuid, linked boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH ru AS (SELECT (public.tfai_recon_rules_current(p_company)).ledger_accounts AS j),
  m AS MATERIALIZED (SELECT DISTINCT ON (x.source_key) x.source_key, x.source_name, x.account_id FROM public.tfai_account_match x WHERE x.company_id = p_company ORDER BY x.source_key, x.version_no DESC),
  o AS MATERIALIZED (SELECT x.account, x.key, x.name FROM public.tfai_rec_accounts(p_company) x UNION SELECT c.account_code, lower(btrim(c.account_code)), c.account_name FROM public.tfai_account_map(p_company) c),
  a AS (SELECT a.id, a.display_name, a.kind, a.currency, c.id AS chart_id, coalesce(nullif(btrim(ru.j ->> a.id::text), ''), s.text) AS ledger
          FROM public.tfai_account a CROSS JOIN (SELECT (SELECT ru.j FROM ru) AS j) ru
          LEFT JOIN LATERAL (SELECT x.id FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.bank_account_id = a.id ORDER BY x.state = 'ACTIVE' DESC, x.id LIMIT 1) c ON true
          LEFT JOIN LATERAL (SELECT m.source_name AS text FROM m WHERE m.account_id = c.id ORDER BY m.source_key LIMIT 1) s ON true
         WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD'))
  -- the setting may hold the number, the name, or both ("1010 Chequing"); a text that no account of the ledger has leads to no account: the link is open
  SELECT a.id, a.display_name, a.kind, a.currency, a.ledger, k.key, a.chart_id,
         (a.ledger IS NOT NULL AND (EXISTS (SELECT 1 FROM o WHERE k.key IN (o.key, lower(btrim(o.account)), lower(btrim(o.name)))) OR NOT EXISTS (SELECT 1 FROM o)))
           OR (a.chart_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)))
    FROM a LEFT JOIN LATERAL (
      SELECT coalesce((SELECT lower(btrim(x.account_code)) FROM public.tfai_account_map(p_company) x WHERE lower(btrim(x.account_code)) || ' ' || lower(btrim(x.account_name)) = lower(btrim(a.ledger)) ORDER BY x.line_no LIMIT 1), public.tfai_book_account_key(p_company, a.ledger)) AS key
       WHERE a.ledger IS NOT NULL) k ON true
$fn$;

-- the rows of the ledger, with what the reconciliation needs of each. The key of a row stays the same when a newer report holds the same row
CREATE FUNCTION public.tfai_rec_rows(p_company uuid, p_from date, p_to date)
  RETURNS TABLE (k text, day date, account text, akey text, name text, type text, role text, bank_id uuid, descr text, amt bigint, origin text, entry_no bigint, adjustment_id uuid)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT b.* FROM public.tfai_book_row(p_company, p_from, p_to) b WHERE b.evidence ->> 'kind' IS DISTINCT FROM 'OPENING' AND b.debit <> b.credit),
  o AS MATERIALIZED (SELECT * FROM public.tfai_rec_accounts(p_company)),
  l AS MATERIALIZED (SELECT * FROM public.tfai_rec_link(p_company)),
  a AS MATERIALIZED (
    SELECT z.account, z.account_id, coalesce(o1.key, z.key) AS key, coalesce(o1.name, '') AS name, coalesce(o1.type, '') AS type, coalesce(o1.role, 'OTHER') AS role
      FROM (SELECT DISTINCT r.account, r.account_id, lower(btrim(r.account)) AS key FROM r) z
      LEFT JOIN LATERAL (SELECT o.* FROM o WHERE lower(btrim(o.account)) = z.key OR o.key = z.key OR lower(btrim(o.name)) = z.key ORDER BY lower(btrim(o.account)) = z.key DESC, o.key = z.key DESC, o.account LIMIT 1) o1 ON true),
  n AS (SELECT r.*, row_number() OVER (PARTITION BY r.origin, r.entry_date, lower(r.account), r.description, r.debit, r.credit ORDER BY r.evidence::text) AS nth FROM r)
  SELECT left(encode(sha256(convert_to(concat_ws('|', n.origin, n.entry_date, lower(n.account), n.description, n.debit, n.credit, n.nth), 'UTF8')), 'hex'), 24), n.entry_date, n.account, a.key, a.name, a.type, a.role,
         (SELECT l.account_id FROM l WHERE (l.chart_id IS NOT NULL AND l.chart_id = n.account_id) OR l.ledger_key = a.key ORDER BY coalesce(l.chart_id = n.account_id, false) DESC, l.account_id LIMIT 1),
         coalesce(n.description, ''), n.debit - n.credit, n.origin, n.entry_no, (n.evidence ->> 'adjustment_id')::uuid
    FROM n JOIN a ON a.account = n.account AND a.account_id IS NOT DISTINCT FROM n.account_id
$fn$;

-- the items that together have an amount: all of them, or the only choice of two to five that has it
CREATE FUNCTION public.tfai_rec_subset(p_amt bigint, p_keys text[], p_amts bigint[]) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH RECURSIVE s (i, n, total, picked) AS (
    SELECT q.i, 1, p_amts[q.i], ARRAY[p_keys[q.i]] FROM generate_subscripts(p_keys, 1) q (i) WHERE cardinality(p_keys) BETWEEN 3 AND 12
    UNION ALL
    SELECT q.i, s.n + 1, s.total + p_amts[q.i], s.picked || p_keys[q.i] FROM s JOIN generate_subscripts(p_keys, 1) q (i) ON q.i > s.i WHERE s.n < 5),
  h AS (SELECT s.picked, count(*) OVER () AS c FROM s WHERE s.n > 1 AND s.total = p_amt)
  SELECT CASE WHEN cardinality(p_keys) > 1 AND (SELECT sum(x) FROM unnest(p_amts) x) = p_amt THEN p_keys ELSE (SELECT h.picked FROM h WHERE h.c = 1) END
$fn$;

-- the pairs of papers (units) and ledger rows. Each is used once; the rules follow each other: the same entry; the same amount, first with the same
-- text and the nearest day; the same sum of several; then what differs in the rate, was booked twice, has another date, the other side or another
-- amount. What is in no pair stands on one side only
CREATE FUNCTION public.tfai_rec_match(p_units jsonb, p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_u text[] := '{}';  -- used
  v_r text[] := '{}';
  m_code text[] := '{}';  -- the pairs; several keys of one side stand in one text
  m_u text[] := '{}';
  m_r text[] := '{}';
  lu jsonb;
  lr jsonb;
  v text[];
  v_one text;
  s text;
  c record;
BEGIN
  FOR c IN
    WITH u AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_units) x (k text, day date, amt bigint, w text[], t text, ref bigint, famt bigint)),
    r AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_rows) x (k text, day date, amt bigint, w text[], t text, ref bigint))
    SELECT q.* FROM (
      SELECT u.k AS uk, r.k AS rk, 0 AS pass, 0 AS words, 0 AS far, u.day, abs(u.amt - r.amt) <= CASE WHEN u.famt IS NULL THEN 0 ELSE 1 END AS same FROM u JOIN r ON r.ref = u.ref
      UNION ALL
      SELECT u.k, r.k, 1 + abs(e.cent), CASE WHEN u.t = r.t THEN 0 WHEN u.w && r.w THEN 1 ELSE 2 END, abs(u.day - r.day), u.day, true
        FROM u CROSS JOIN (VALUES (0), (1), (-1)) e (cent) JOIN r ON r.amt = u.amt + e.cent WHERE (e.cent = 0 OR u.famt IS NOT NULL) AND r.day BETWEEN u.day - 10 AND u.day + 10) q
     ORDER BY q.pass, q.words, q.far, q.day, q.uk, q.rk
  LOOP
    CONTINUE WHEN c.uk = ANY (v_u) OR c.rk = ANY (v_r);
    v_u := v_u || c.uk;
    v_r := v_r || c.rk;
    m_code := m_code || CASE WHEN c.same THEN 'AGREES' ELSE 'AMOUNT' END;
    m_u := m_u || c.uk;
    m_r := m_r || c.rk;
  END LOOP;
  -- the same sum of several items: a group of papers that belongs together, one paper as several rows, one row for several papers
  SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'day', x ->> 'k'), '[]'::jsonb) INTO lu FROM (SELECT x FROM jsonb_array_elements(p_units) x WHERE NOT x ->> 'k' = ANY (v_u) ORDER BY x ->> 'day', x ->> 'k' LIMIT 1500) q;
  SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'day', x ->> 'k'), '[]'::jsonb) INTO lr FROM (SELECT x - 'd' AS x FROM jsonb_array_elements(p_rows) x WHERE NOT x ->> 'k' = ANY (v_r) ORDER BY x ->> 'day', x ->> 'k' LIMIT 1500) q;
  IF lu <> '[]' AND lr <> '[]' THEN
    FOR c IN SELECT g.v AS set, sum(u.amt)::bigint AS amt, array_agg(u.k ORDER BY u.k) AS keys, min(u.day) AS d1, max(u.day) AS d2 FROM jsonb_to_recordset(lu) u (k text, day date, amt bigint, sets text[]) CROSS JOIN LATERAL unnest(u.sets) g (v)
              GROUP BY 1 HAVING count(*) > 1 ORDER BY 4, 1 LOOP
      CONTINUE WHEN c.keys && v_u;
      SELECT r.k INTO v_one FROM jsonb_to_recordset(lr) r (k text, day date, amt bigint) WHERE r.amt = c.amt AND r.day BETWEEN c.d1 - 10 AND c.d2 + 10 AND NOT r.k = ANY (v_r) ORDER BY abs(r.day - c.d2), r.k LIMIT 1;
      CONTINUE WHEN v_one IS NULL;
      v_u := v_u || c.keys;
      v_r := v_r || v_one;
      m_code := m_code || 'SUM'::text;
      m_u := m_u || array_to_string(c.keys, ',');
      m_r := m_r || v_one;
    END LOOP;
    FOR c IN SELECT * FROM jsonb_to_recordset(lu) u (k text, day date, amt bigint, w text[], t text) ORDER BY u.day, u.k LIMIT 300 LOOP
      CONTINUE WHEN c.k = ANY (v_u);
      SELECT q.keys INTO v FROM (
        SELECT public.tfai_rec_subset(c.amt, array_agg(r.k ORDER BY r.k), array_agg(r.amt ORDER BY r.k)) AS keys, 0 AS o, 0 AS far
          FROM (SELECT x.k, x.amt FROM jsonb_to_recordset(lr) x (k text, day date, amt bigint, w text[], t text) WHERE x.day BETWEEN c.day - 10 AND c.day + 10 AND (x.t = c.t OR x.w && c.w) AND NOT x.k = ANY (v_r) ORDER BY abs(x.day - c.day), x.k LIMIT 12) r
        UNION ALL
        SELECT public.tfai_rec_subset(c.amt, array_agg(r.k ORDER BY r.k), array_agg(r.amt ORDER BY r.k)), 1, min(abs(r.day - c.day)) FROM jsonb_to_recordset(lr) r (k text, day date, amt bigint)
         WHERE r.day BETWEEN c.day - 10 AND c.day + 10 AND NOT r.k = ANY (v_r) GROUP BY r.day) q WHERE q.keys IS NOT NULL ORDER BY q.o, q.far, q.keys LIMIT 1;
      CONTINUE WHEN v IS NULL;
      v_u := v_u || c.k;
      v_r := v_r || v;
      m_code := m_code || 'SUM'::text;
      m_u := m_u || c.k;
      m_r := m_r || array_to_string(v, ',');
    END LOOP;
    FOR c IN SELECT * FROM jsonb_to_recordset(lr) r (k text, day date, amt bigint, w text[], t text) ORDER BY r.day, r.k LIMIT 300 LOOP
      CONTINUE WHEN c.k = ANY (v_r);
      SELECT q.keys INTO v FROM (
        SELECT public.tfai_rec_subset(c.amt, array_agg(u.k ORDER BY u.k), array_agg(u.amt ORDER BY u.k)) AS keys, 0 AS o, 0 AS far
          FROM (SELECT x.k, x.amt FROM jsonb_to_recordset(lu) x (k text, day date, amt bigint, w text[], t text) WHERE x.day BETWEEN c.day - 10 AND c.day + 10 AND (x.t = c.t OR x.w && c.w) AND NOT x.k = ANY (v_u) ORDER BY abs(x.day - c.day), x.k LIMIT 12) u
        UNION ALL
        SELECT public.tfai_rec_subset(c.amt, array_agg(u.k ORDER BY u.k), array_agg(u.amt ORDER BY u.k)), 1, min(abs(u.day - c.day)) FROM jsonb_to_recordset(lu) u (k text, day date, amt bigint)
         WHERE u.day BETWEEN c.day - 10 AND c.day + 10 AND NOT u.k = ANY (v_u) GROUP BY u.day) q WHERE q.keys IS NOT NULL ORDER BY q.o, q.far, q.keys LIMIT 1;
      CONTINUE WHEN v IS NULL;
      v_u := v_u || v;
      v_r := v_r || c.k;
      m_code := m_code || 'SUM'::text;
      m_u := m_u || array_to_string(v, ',');
      m_r := m_r || c.k;
    END LOOP;
  END IF;
  -- what is left: two things that belong together and differ
  FOREACH s IN ARRAY '{RATE,TWICE,DATE,SIDE,AMOUNT}'::text[] LOOP
    SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO lu FROM jsonb_array_elements(lu) x WHERE NOT x ->> 'k' = ANY (v_u);
    SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO lr FROM jsonb_array_elements(lr) x WHERE NOT x ->> 'k' = ANY (v_r);
    EXIT WHEN lr = '[]';
    IF s = 'TWICE' THEN
      v := '{}';
      FOR c IN
        WITH a AS (SELECT q.u, q.r FROM unnest(m_code, m_u, m_r) q (code, u, r) WHERE q.code = 'AGREES'),
        o AS (SELECT a.u, x.* FROM jsonb_to_recordset(p_rows) x (k text, day date, amt bigint, w text[], t text) JOIN a ON a.r = x.k)
        SELECT o.u AS uk, o.k AS ok, r.k AS rk FROM jsonb_to_recordset(lr) r (k text, day date, amt bigint, w text[], t text) JOIN o ON o.amt = r.amt AND abs(o.day - r.day) <= 10 AND (o.t = r.t OR o.w && r.w)
         ORDER BY o.t = r.t DESC, abs(o.day - r.day), r.day, r.k, o.k
      LOOP
        CONTINUE WHEN c.rk = ANY (v_r) OR c.ok = ANY (v);
        v := v || c.ok;
        v_r := v_r || c.rk;
        m_code := m_code || s;
        m_u := m_u || c.uk;
        m_r := m_r || (c.ok || ',' || c.rk);
      END LOOP;
    ELSE
      FOR c IN
        SELECT q.uk, q.rk FROM (
          SELECT u.k AS uk, r.k AS rk, z.like, abs(u.day - r.day) AS far, abs(u.amt - r.amt) AS off, u.day, count(*) OVER (PARTITION BY u.k) AS cu, count(*) OVER (PARTITION BY r.k) AS cr
            FROM jsonb_to_recordset(lu) u (k text, day date, amt bigint, w text[], t text, famt bigint) JOIN jsonb_to_recordset(lr) r (k text, day date, amt bigint, w text[], t text)
              ON CASE s WHEN 'RATE' THEN u.famt IS NOT NULL AND sign(u.amt) = sign(r.amt) AND abs(u.day - r.day) <= 10 AND abs(r.amt - u.amt) <= abs(u.amt) * 0.03
                        WHEN 'DATE' THEN r.amt = u.amt AND abs(u.day - r.day) BETWEEN 11 AND 90 WHEN 'SIDE' THEN r.amt = -u.amt AND abs(u.day - r.day) <= 10
                        ELSE sign(u.amt) = sign(r.amt) AND abs(u.day - r.day) <= 10 AND 2 * least(abs(u.amt), abs(r.amt)) >= greatest(abs(u.amt), abs(r.amt)) END
           CROSS JOIN LATERAL (SELECT (u.t <> '' AND u.t = r.t) OR u.w && r.w AS like) z WHERE z.like OR s = 'RATE') q
         WHERE q.like OR (q.cu = 1 AND q.cr = 1) ORDER BY q.like DESC, CASE WHEN s = 'RATE' THEN q.off ELSE 0 END, q.far, q.off, q.day, q.uk, q.rk
      LOOP
        CONTINUE WHEN c.uk = ANY (v_u) OR c.rk = ANY (v_r);
        v_u := v_u || c.uk;
        v_r := v_r || c.rk;
        m_code := m_code || s;
        m_u := m_u || c.uk;
        m_r := m_r || c.rk;
      END LOOP;
    END IF;
  END LOOP;
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'u', to_jsonb(string_to_array(q.u, ',')), 'r', to_jsonb(string_to_array(q.r, ','))) ORDER BY q.n), '[]'::jsonb) FROM unnest(m_code, m_u, m_r) WITH ORDINALITY q (code, u, r, n));
END
$fn$;

-- the pairs, and what is in none, as items of the report. p_both: a row without a paper is an item too. "effect": by how much the balance of the
-- ledger at the end of the year differs from the papers through this item
CREATE FUNCTION public.tfai_rec_items(p_source text, p_units jsonb, p_rows jsonb, p_pairs jsonb, p_from date, p_to date, p_both boolean, p_func text) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH u AS MATERIALIZED (SELECT x ->> 'k' AS k, (x ->> 'day')::date AS day, (x ->> 'amt')::bigint AS amt, coalesce((x ->> 'open')::boolean, false) AS open, x -> 'd' AS d, x ->> 'cur' AS cur, (x ->> 'famt')::bigint AS famt FROM jsonb_array_elements(p_units) x),
  r AS MATERIALIZED (SELECT x ->> 'k' AS k, (x ->> 'day')::date AS day, (x ->> 'amt')::bigint AS amt, x -> 'd' AS d FROM jsonb_array_elements(p_rows) x),
  p AS MATERIALIZED (SELECT q.n, q.x ->> 'code' AS code, q.x -> 'u' AS us, q.x -> 'r' AS rs FROM jsonb_array_elements(p_pairs) WITH ORDINALITY q (x, n)),
  pu AS MATERIALIZED (SELECT p.n, u.* FROM p CROSS JOIN LATERAL jsonb_array_elements_text(p.us) e (k) JOIN u ON u.k = e.k),
  pr AS MATERIALIZED (SELECT p.n, e.i, r.* FROM p CROSS JOIN LATERAL jsonb_array_elements_text(p.rs) WITH ORDINALITY e (k, i) JOIN r ON r.k = e.k),
  x AS (SELECT pu.n, min(pu.day) AS a1, max(pu.day) AS a2, sum(pu.amt)::bigint AS amt, coalesce(sum(pu.amt) FILTER (WHERE pu.day <= p_to), 0)::bigint AS amt_end, jsonb_agg(pu.d ORDER BY pu.day, pu.k) AS docs, bool_or(pu.open) AS open,
               min(pu.cur) AS cur, sum(pu.famt)::bigint AS famt FROM pu GROUP BY pu.n),
  y AS (SELECT pr.n, min(pr.day) AS b1, max(pr.day) AS b2, sum(pr.amt)::bigint AS amt, coalesce(sum(pr.amt) FILTER (WHERE pr.day <= p_to), 0)::bigint AS amt_end, jsonb_agg(pr.d ORDER BY pr.i) AS rows FROM pr GROUP BY pr.n),
  g (key, code, a1, a2, b1, b2, amt, led, effect, docs, rows, open, cur, famt) AS (
    SELECT CASE WHEN p.code = 'TWICE' THEN 'ROW:' || (p.rs ->> 1) ELSE p.us ->> 0 END, p.code, x.a1, x.a2, y.b1, y.b2, x.amt, y.amt, y.amt_end - x.amt_end, x.docs, y.rows, x.open, x.cur, x.famt FROM p JOIN x ON x.n = p.n JOIN y ON y.n = p.n
    UNION ALL SELECT u.k, 'DOC', u.day, u.day, NULL, NULL, u.amt, NULL, CASE WHEN u.day <= p_to THEN -u.amt ELSE 0 END, jsonb_build_array(u.d), '[]'::jsonb, u.open, u.cur, u.famt FROM u WHERE NOT EXISTS (SELECT 1 FROM pu WHERE pu.k = u.k)
    UNION ALL SELECT 'ROW:' || r.k, 'ROW', NULL, NULL, r.day, r.day, NULL, r.amt, CASE WHEN r.day <= p_to THEN r.amt ELSE 0 END, '[]'::jsonb, jsonb_build_array(r.d), false, NULL, NULL FROM r WHERE p_both AND NOT EXISTS (SELECT 1 FROM pr WHERE pr.k = r.k)),
  h AS (SELECT g.*, coalesce(g.a1 <= p_to AND g.a2 >= p_from, false) AS doc_in, coalesce(g.b1 <= p_to AND g.b2 >= p_from, false) AS row_in FROM g),
  z AS (SELECT h.*, CASE h.code WHEN 'DOC' THEN '{DOCUMENTS_ONLY,NOT_IN_LEDGER}'::text[] WHEN 'ROW' THEN '{LEDGER_ONLY,NO_DOCUMENT}' WHEN 'TWICE' THEN '{TWICE,TWICE}' WHEN 'RATE' THEN '{OTHER_RATE,OTHER_RATE}'
                  WHEN 'SIDE' THEN '{DIFFERS,SIDE}' WHEN 'AMOUNT' THEN '{DIFFERS,AMOUNT}' ELSE
                    CASE WHEN h.doc_in AND h.row_in THEN CASE h.code WHEN 'DATE' THEN '{DIFFERS,DATE}'::text[] ELSE ARRAY['AGREES', h.code] END WHEN h.doc_in AND h.b2 < p_from THEN '{AGREES,BOOKED_BEFORE}' WHEN h.doc_in THEN '{DIFFERS,OTHER_YEAR}'
                         WHEN h.a1 > p_to THEN '{EXPLAINED,AFTER_YEAR_END}' ELSE '{DIFFERS,OTHER_YEAR}' END END AS s FROM h WHERE h.doc_in OR h.row_in)
  SELECT jsonb_strip_nulls(jsonb_build_object('key', z.key, 'source', p_source, 'group', z.s[1], 'code', z.s[2], 'day', coalesce(z.a1, z.b1), 'row_day', CASE WHEN z.b1 IS DISTINCT FROM z.a1 AND z.a1 IS NOT NULL THEN z.b1 END, 'text', coalesce(z.docs #>> '{0,text}', z.rows #>> '{0,text}'),
           'amount', z.amt, 'ledger', z.led, 'difference', coalesce(z.led, 0) - coalesce(z.amt, 0), 'cur', z.cur, 'famt', z.famt, 'open', CASE WHEN z.open THEN true END, 'effect', z.effect, 'docs', z.docs, 'rows', z.rows,
           'rates', CASE WHEN z.s[1] = 'OTHER_RATE' THEN jsonb_build_object('paper', public.tfai_rec_rate(z.amt, z.famt, p_func, z.cur), 'ledger', public.tfai_rec_rate(z.led, z.famt, p_func, z.cur)) END))
    FROM z
$fn$;

-- the entries of the CPA of a year, numbered in the order in which they were recorded: the number stays with an entry that is withdrawn later
CREATE FUNCTION public.tfai_adjustment_numbers(p_company uuid, p_period uuid) RETURNS TABLE (id uuid, no int)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT a.id, (row_number() OVER (ORDER BY a.created_at, a.entry_date, a.id))::int FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = p_period
$fn$;

-- one side of the invoices, with home and vehicle: what the check of the invoices found about the ledger, as items of the report
CREATE FUNCTION public.tfai_rec_invoices(p_company uuid, p_side text, p_result jsonb, p_cpa jsonb) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS MATERIALIZED (SELECT x.subject, x.target, x.reason FROM public.tfai_invoice_answers(p_company, p_side) x WHERE (x.question = 'FINDING' AND x.answer = 'ACCEPT') OR (x.question = 'NO_INVOICE' AND x.answer = 'YES')),
  o AS MATERIALIZED (SELECT * FROM public.tfai_rec_accounts(p_company)),
  po AS MATERIALIZED (SELECT x ->> 'key' AS key, x ->> 'class' AS class, (x ->> 'date')::date AS day, x ->> 'descr' AS descr, coalesce(x ->> 'gross', x ->> 'net')::bigint AS amt, (x ->> 'net')::bigint AS net, x ->> 'accounts' AS accounts, x ->> 'doc' AS doc,
                             public.tfai_rec_words(x ->> 'descr') AS w FROM jsonb_array_elements(p_result -> 'postings') x),
  c AS MATERIALIZED (SELECT * FROM jsonb_to_recordset(p_cpa) x (k text, day date, amt bigint, w text[], t text, bank uuid, adj uuid, acc text) WHERE x.bank IS NULL),
  d AS MATERIALIZED (
    SELECT x AS j, x ->> 'id' AS id, x ->> 'ledger' AS state, x -> 'posting' AS p, CASE WHEN jsonb_typeof(x -> 'diffs') = 'array' THEN x -> 'diffs' ELSE '[]'::jsonb END AS diffs, (x ->> 'value')::bigint AS v, coalesce((x ->> 'tax_value')::bigint, 0) AS t, coalesce((x ->> 'itc')::bigint, 0) AS itc,
           coalesce((x ->> 'share')::numeric, 100) AS share, (x ->> 'kind') IN ('RENT', 'ALLOWANCE', 'COST_ITEM') OR x ->> 'use' IS NOT NULL AS cost, (x ->> 'foreign')::boolean AS far, public.tfai_rec_words(x ->> 'party') AS w,
           (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = public.tfai_uuid(x ->> 'source_id') AND w.actor = 'PERSON' AND w.result = 'ACCEPTED' ORDER BY w.seq DESC LIMIT 1) AS said
      FROM jsonb_array_elements(p_result -> 'documents') x),
  e AS (SELECT d.*, coalesce(d.p ->> 'gross', d.p ->> 'net')::bigint AS led, po.accounts, w.name AS want, w.key IS NOT NULL AND po.accounts IS NOT NULL AND NOT EXISTS (SELECT 1 FROM o WHERE o.key = w.key AND strpos(', ' || lower(po.accounts) || ', ', ', ' || lower(o.account) || ', ') > 0) AS elsewhere
          FROM d LEFT JOIN po ON po.key = d.p ->> 'key'
          LEFT JOIN LATERAL (SELECT o.key, concat_ws(' ', o.account, nullif(o.name, o.account)) AS name FROM o WHERE lower(o.account) = lower(btrim(d.said)) OR lower(o.name) = lower(btrim(d.said)) ORDER BY lower(o.account) = lower(btrim(d.said)) DESC, o.account LIMIT 1) w ON true),
  f AS (SELECT e.*, CASE WHEN e.led IS NULL THEN e.v ELSE (SELECT q FROM unnest(ARRAY[e.v, round(e.v * e.share / 100)::bigint] || CASE WHEN e.p ->> 'gross' IS NULL THEN ARRAY[e.v - e.t, e.v - e.itc, round(e.v * e.share / 100)::bigint - e.itc] ELSE '{}'::bigint[] END) q
                                                        ORDER BY abs(q - e.led), abs(q) DESC LIMIT 1) END AS amt,
               CASE e.state WHEN 'MISSING' THEN 'LEDGER_MISSING' WHEN 'PROPOSED' THEN 'LEDGER_PROPOSED' WHEN 'DIFFERENCE' THEN 'LEDGER_DIFFERENCE' END AS problem FROM e),
  s AS (SELECT f.*, CASE
            WHEN f.state IN ('MATCHED', 'NOT_NEEDED') THEN CASE WHEN f.state = 'MATCHED' AND f.elsewhere THEN '{DIFFERS,ACCOUNT}'::text[] ELSE '{AGREES,AGREES}' END
            WHEN f.state = 'MISSING' THEN '{DOCUMENTS_ONLY,NOT_IN_LEDGER}' WHEN f.state = 'INSTRUCTED' THEN '{DOCUMENTS_ONLY,CORRECTION_WAITS}' WHEN f.state = 'NOT_CHECKED' THEN '{DOCUMENTS_ONLY,LEDGER_NOT_COVERED}'
            WHEN f.far AND NOT f.diffs ?| '{PERSONAL,ACCOUNT,WRONG_YEAR,DATE}' AND abs(f.led - f.amt) BETWEEN 1 AND abs(f.amt) * 0.03 THEN '{OTHER_RATE,OTHER_RATE}'
            WHEN f.state = 'PROPOSED' THEN '{DIFFERS,MATCH_PROPOSED}'
            ELSE ARRAY['DIFFERS', CASE WHEN f.diffs ? 'AMOUNT' THEN 'AMOUNT' WHEN f.diffs ? 'TAX' THEN 'TAX' WHEN f.diffs ? 'PERSONAL' THEN 'PERSONAL' WHEN f.diffs ? 'ACCOUNT' THEN 'ACCOUNT_KIND' WHEN f.diffs ? 'WRONG_YEAR' THEN 'OTHER_YEAR' ELSE 'DATE' END] END AS g FROM f),
  docs AS (
    SELECT jsonb_strip_nulls(jsonb_build_object('key', 'DOC:' || s.id, 'source', CASE WHEN s.cost THEN 'COSTS' ELSE 'INVOICES' END, 'group', s.g[1], 'code', s.g[2], 'day', s.j ->> 'issue', 'text', s.j ->> 'party', 'number', s.j ->> 'number', 'side', p_side,
             'amount', s.amt, 'ledger', s.led, 'difference', coalesce(s.led, 0) - s.amt, 'cur', CASE WHEN s.far THEN s.j ->> 'cur' END, 'famt', CASE WHEN s.far THEN (s.j ->> 'total')::bigint END, 'problem', s.problem,
             'account', CASE WHEN s.g[2] = 'ACCOUNT' THEN s.want END, 'taxes', CASE WHEN s.g[2] = 'TAX' THEN jsonb_build_object('paper', s.t, 'ledger', (s.p ->> 'tax')::bigint) END, 'diffs', CASE WHEN jsonb_array_length(s.diffs) > 1 THEN s.diffs END, 'payer', CASE WHEN s.j ->> 'payment' = 'OWNER_PAID' THEN 'OWNER' END,
             'rates', CASE WHEN s.g[1] = 'OTHER_RATE' THEN jsonb_build_object('paper', public.tfai_rec_rate(s.amt, round((s.j ->> 'total')::numeric * s.amt / nullif(s.v, 0))::bigint, p_result ->> 'currency', s.j ->> 'cur'),
                                                                             'ledger', public.tfai_rec_rate(s.led, round((s.j ->> 'total')::numeric * s.amt / nullif(s.v, 0))::bigint, p_result ->> 'currency', s.j ->> 'cur')) END,
             'lines', CASE WHEN s.g[1] <> 'AGREES' THEN (SELECT nullif(jsonb_agg(q -> 'line'), '[]'::jsonb) FROM jsonb_array_elements(s.j -> 'paid') q WHERE q ->> 'line' IS NOT NULL) END,
             'docs', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('type', 'DOC', 'id', s.id, 'source_id', s.j ->> 'source_id', 'side', p_side, 'day', s.j ->> 'issue', 'text', s.j ->> 'party', 'number', s.j ->> 'number', 'amount', s.amt))),
             'rows', CASE WHEN s.p ->> 'key' IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', s.p ->> 'key', 'account', s.accounts, 'day', s.p ->> 'date', 'text', s.p ->> 'descr', 'amount', s.led))) END)) AS j,
           s.id, NULL::text AS posting, s.w, s.j ->> 'number' AS number, CASE p_side WHEN 'EXPENSE' THEN 1 ELSE -1 END * s.v AS a1, CASE p_side WHEN 'EXPENSE' THEN 1 ELSE -1 END * (s.v - s.t) AS a2, CASE p_side WHEN 'EXPENSE' THEN 1 ELSE -1 END * (s.v - s.itc) AS a3, s.problem, NULL::text AS accounts
      FROM s),
  posts AS (
    SELECT jsonb_strip_nulls(jsonb_build_object('key', 'POSTING:' || q.key, 'source', 'INVOICES', 'group', q.g[1], 'code', q.g[2], 'day', q.day, 'text', q.descr, 'side', p_side, 'amount', q.amount, 'ledger', q.ledger, 'difference', q.ledger - coalesce(q.amount, 0), 'problem', CASE WHEN q.class = 'LEDGER_ONLY' THEN 'LEDGER_ONLY' END,
             'docs', coalesce(q.docs, '[]'::jsonb), 'rows', q.rows)) AS j, NULL::text AS id, q.key AS posting, q.w, NULL::text AS number, CASE p_side WHEN 'EXPENSE' THEN -1 ELSE 1 END * q.amt AS a1, CASE p_side WHEN 'EXPENSE' THEN -1 ELSE 1 END * q.net AS a2, NULL::bigint AS a3,
           CASE WHEN q.class = 'LEDGER_ONLY' THEN 'LEDGER_ONLY' END AS problem, q.accounts
      FROM (SELECT po.*, CASE po.class WHEN 'OTHER_YEAR' THEN '{DIFFERS,OTHER_YEAR}'::text[] WHEN 'ANSWERED' THEN '{EXPLAINED,NO_DOCUMENT}' ELSE CASE WHEN t.key IS NOT NULL THEN '{TWICE,TWICE}'::text[] ELSE '{LEDGER_ONLY,NO_DOCUMENT}' END END AS g,
                   CASE WHEN po.class = 'OTHER_YEAR' THEN po.amt WHEN t.key IS NOT NULL THEN t.amt END AS amount, po.amt + coalesce(t.amt, 0) AS ledger,
                   CASE WHEN t.key IS NOT NULL THEN jsonb_build_array(jsonb_build_object('key', t.key, 'account', t.accounts, 'day', t.day, 'text', t.descr, 'amount', t.amt)) ELSE '[]'::jsonb END || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', po.key, 'account', po.accounts, 'day', po.day, 'text', po.descr, 'amount', po.amt))) AS rows,
                   (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('type', 'DOC', 'id', z.id, 'source_id', z.source_id, 'side', p_side, 'day', z.day, 'text', z.party, 'number', z.number))) FROM (
                      SELECT s.id, s.source_id, s.issue_date AS day, s.supplier AS party, s.document_number AS number FROM public.tfai_supplier_document s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(coalesce(po.doc, t.doc))
                      UNION ALL SELECT i.id, i.source_id, i.issue_date, i.customer, i.document_number FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.id = public.tfai_uuid(coalesce(po.doc, t.doc))) z) AS docs
              FROM po LEFT JOIN LATERAL (SELECT n.* FROM po n WHERE po.class = 'LEDGER_ONLY' AND n.class IN ('MATCHED', 'DIFFERENCE') AND n.amt = po.amt AND abs(n.day - po.day) <= 10 AND (upper(n.descr) = upper(po.descr) OR n.w && po.w) ORDER BY abs(n.day - po.day), n.key LIMIT 1) t ON true
             WHERE po.class IN ('LEDGER_ONLY', 'OTHER_YEAR', 'ANSWERED')) q),
  i AS (SELECT * FROM docs UNION ALL SELECT * FROM posts),
  -- an entry of the CPA that the ledger does not hold yet books just what is missing, or takes back what has no paper
  n AS (SELECT i.j ->> 'key' AS key, (array_agg(DISTINCT c.adj))[1] AS adj FROM i JOIN c ON c.amt IN (i.a1, i.a2, i.a3) AND (c.w && i.w OR (i.number IS NOT NULL AND public.tfai_number_in(regexp_replace(upper(i.number), '[^A-Z0-9]', '', 'g'), i.j ->> 'text', c.t)))
             AND (i.posting IS NULL OR EXISTS (SELECT 1 FROM o WHERE o.key = c.acc AND strpos(', ' || lower(i.accounts) || ', ', ', ' || lower(o.account) || ', ') > 0))
         WHERE i.j ->> 'group' IN ('DOCUMENTS_ONLY', 'LEDGER_ONLY', 'TWICE') GROUP BY 1 HAVING count(DISTINCT c.adj) = 1),
  m AS (SELECT min(n.key) AS key, n.adj FROM n GROUP BY n.adj HAVING count(*) = 1)
  SELECT i.j || CASE WHEN m.adj IS NOT NULL THEN jsonb_build_object('was', i.j -> 'group', 'was_code', i.j -> 'code', 'group', 'EXPLAINED', 'code', 'ADJUSTING_ENTRY', 'entries', jsonb_build_array(m.adj))
                     WHEN i.j ->> 'group' = 'EXPLAINED' THEN jsonb_strip_nulls(jsonb_build_object('reason', (SELECT a.reason FROM a WHERE a.subject = i.j ->> 'key' ORDER BY a.target LIMIT 1)))
                     WHEN i.j ->> 'group' <> 'AGREES' AND a.subject IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('was', i.j -> 'group', 'was_code', i.j -> 'code', 'group', 'EXPLAINED', 'code', 'ACCEPTED', 'reason', a.reason)) ELSE '{}'::jsonb END
    FROM i LEFT JOIN m ON m.key = i.j ->> 'key' LEFT JOIN a ON a.subject = i.j ->> 'key' AND a.target = i.problem
$fn$;

-- a fiscal year, each source against the ledger. p_exp and p_inc: the check of the invoices of the year. p_interim: what waits for a confirmation
-- is shown too, marked as open; such a view is never kept and serves nothing else
CREATE FUNCTION public.tfai_rec_compute(p_company uuid, per public.tfai_fiscal_period, p_interim boolean, p_exp jsonb, p_inc jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_func text := coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
  v_no int := public.tfai_fiscal_year_no(per);
  v_own boolean := EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id);
  v_over boolean := per.end_date < public.tfai_today();
  v_tb jsonb := public.tfai_tax_tb(p_company, per);
  v_rows jsonb;
  v_cpa jsonb;
  v_led jsonb;
  v_units jsonb;
  v_new jsonb;
  v_items jsonb := '[]'::jsonb;
  v_gaps jsonb := '[]'::jsonb;
  v_missing bigint;
  v_said bigint;   -- the balance the bank states, in the currency of the account
  v_bank bigint;   -- the same in the currency of the books
  v_book bigint;   -- the balance in the ledger, without the entries of the CPA
  v_adj bigint;
  v_all bigint;
  v_late bigint;
  v_left bigint;
  v_fx jsonb;
  v_rate text;
  v_to date;
  l record;
  g record;
  s public.tfai_statement;
BEGIN
  -- of the entries of the CPA only those of this year: one of another year changes nothing in the balances of this one
  SELECT coalesce(jsonb_agg(z.j) FILTER (WHERE z.adj IS NULL), '[]'::jsonb), coalesce(jsonb_agg(z.j) FILTER (WHERE z.adj IS NOT NULL AND (z.j ->> 'day')::date BETWEEN per.start_date AND per.end_date), '[]'::jsonb) INTO v_rows, v_cpa FROM (
    SELECT r.adjustment_id AS adj, jsonb_build_object('k', r.k, 'day', r.day, 'amt', r.amt, 'w', to_jsonb(public.tfai_rec_words(r.descr)), 't', upper(btrim(r.descr)), 'ref', r.entry_no, 'bank', r.bank_id, 'adj', r.adjustment_id, 'acc', r.akey,
             'about', lower(concat_ws(' ', r.account, r.name)), 'type', r.type, 'role', r.role,
             'd', jsonb_strip_nulls(jsonb_build_object('key', r.k, 'account', concat_ws(' ', r.account, nullif(nullif(r.name, ''), r.account)), 'day', r.day, 'text', r.descr, 'amount', r.amt, 'entry', r.entry_no))) AS j
      FROM public.tfai_rec_rows(p_company, per.start_date - 10, per.end_date + 10) r) z;
  -- days the general ledger does not cover
  IF NOT v_own THEN
    v_gaps := v_gaps || (SELECT coalesce(jsonb_agg(jsonb_build_object('code', 'LEDGER_DAYS', 'from', lower(z.d), 'to', upper(z.d) - 1) ORDER BY z.d), '[]'::jsonb) FROM unnest(multirange(daterange(per.start_date, least(per.end_date, greatest(per.start_date, public.tfai_today())), '[]'))
      - coalesce((SELECT range_agg(daterange(coalesce(r.coverage_from, r.coverage_to, r.as_of), coalesce(r.coverage_to, r.as_of), '[]')) FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.account_code IS NULL), '{}'::datemultirange)) z (d));
  END IF;
  IF NOT v_over THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'YEAR_RUNNING', 'to', per.end_date));
  ELSIF NOT v_own AND v_tb ->> 'state' IN ('NO_TRIAL_BALANCE', 'TB_OTHER_DAY') THEN v_gaps := v_gaps || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', v_tb ->> 'state', 'day', v_tb -> 'day'))); END IF;

  -- 1. the bank accounts and cards: each line, and the balance at the end of the year
  FOR l IN SELECT x.*, a.status FROM public.tfai_rec_link(p_company) x JOIN public.tfai_account a ON a.company_id = p_company AND a.id = x.account_id ORDER BY x.kind, x.name, x.account_id LOOP
    SELECT coalesce(jsonb_agg(jsonb_build_object('k', 'LINE:' || c.line_id, 'day', c.posted_on, 'amt', z.amt, 'w', to_jsonb(public.tfai_rec_words(c.description)), 't', upper(btrim(c.description)), 'ref', e.entry_no, 'open', NOT z.counts,
             'cur', q.fx ->> 'txn_currency', 'famt', (q.fx ->> 'txn_minor')::bigint, 'd', jsonb_strip_nulls(jsonb_build_object('type', 'LINE', 'id', c.line_id, 'account_id', l.account_id, 'statement_id', c.statement_id, 'day', c.posted_on, 'text', c.description, 'amount', z.amt))))
             FILTER (WHERE z.amt IS NOT NULL), '[]'::jsonb), count(*) FILTER (WHERE z.amt IS NULL AND c.posted_on BETWEEN per.start_date AND per.end_date) INTO v_units, v_missing
      FROM public.tfai_line_confirm_rows(p_company, per.start_date - 10, per.end_date + 10, l.account_id, NULL) c
      JOIN public.tfai_statement t ON t.company_id = p_company AND t.id = c.statement_id
      LEFT JOIN public.tfai_entry_source e ON e.company_id = p_company AND e.event = 'BANK' AND e.source_kind = 'STATEMENT_LINE' AND e.source_id = c.line_id::text
      CROSS JOIN LATERAL (SELECT CASE WHEN c.currency <> v_func OR c.description ~ '(^|[^A-Z])[A-Z]{3} ?[0-9]' OR EXISTS (SELECT 1 FROM public.tfai_line_fx f WHERE f.company_id = p_company AND f.line_id = c.line_id)
                                      THEN public.tfai_recon_fx(p_company, c.line_id, v_func, '[]') END AS fx) q
      CROSS JOIN LATERAL (SELECT c.confirmation_id IS NOT NULL AND t.balance_state = 'BALANCED' AS counts, CASE WHEN q.fx IS NULL THEN c.in_minor + c.out_minor ELSE (q.fx ->> 'value_minor')::bigint END * CASE WHEN c.out_minor > 0 THEN -1 ELSE 1 END AS amt) z
     WHERE z.counts OR (p_interim AND c.posted_on BETWEEN per.start_date AND per.end_date);
    IF v_missing > 0 THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'RATE_MISSING', 'account_id', l.account_id, 'name', l.name, 'count', v_missing)); END IF;
    IF NOT l.linked THEN
      IF v_units <> '[]' THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'BANK_ACCOUNT_NOT_LINKED', 'account_id', l.account_id, 'name', l.name, 'count', jsonb_array_length(v_units))); END IF;
      CONTINUE;
    END IF;
    SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_led FROM jsonb_array_elements(v_rows) x WHERE x ->> 'bank' = l.account_id::text;
    SELECT coalesce(jsonb_agg(x || jsonb_build_object('account_id', l.account_id) ORDER BY x ->> 'day', x ->> 'key'), '[]'::jsonb) INTO v_new
      FROM public.tfai_rec_items('BANK', v_units, v_led, public.tfai_rec_match(v_units, v_led), per.start_date, per.end_date, true, v_func) x;
    -- an entry of the CPA that the ledger does not hold yet closes just this difference
    WITH i AS MATERIALIZED (SELECT q.x, q.n, -(q.x ->> 'difference')::bigint AS lack FROM jsonb_array_elements(v_new) WITH ORDINALITY q (x, n)),
    c AS (SELECT DISTINCT x.adj, x.amt FROM jsonb_to_recordset(v_cpa) x (amt bigint, bank uuid, adj uuid) WHERE x.bank = l.account_id),
    p AS (SELECT i.n, c.adj, count(*) OVER (PARTITION BY i.n) AS a, count(*) OVER (PARTITION BY c.adj) AS b FROM i JOIN c ON c.amt = i.lack WHERE i.lack <> 0 AND i.x ->> 'group' IN ('DOCUMENTS_ONLY', 'LEDGER_ONLY', 'TWICE', 'DIFFERS', 'OTHER_RATE'))
    SELECT coalesce(jsonb_agg(i.x || CASE WHEN p.adj IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('was', i.x -> 'group', 'was_code', i.x -> 'code', 'group', 'EXPLAINED', 'code', 'ADJUSTING_ENTRY', 'entries', jsonb_build_array(p.adj)) END ORDER BY i.n), '[]'::jsonb)
      INTO v_new FROM i LEFT JOIN p ON p.n = i.n AND p.a = 1 AND p.b = 1;
    v_items := v_items || v_new;
    -- days without a statement
    SELECT min(x.period_start) AS a, max(x.period_end) AS b, range_agg(daterange(x.period_start, x.period_end, '[]')) AS r INTO g FROM public.tfai_statement x WHERE x.company_id = p_company AND x.account_id = l.account_id;
    v_to := least(per.end_date, public.tfai_today() - 1, CASE WHEN l.status = 'CLOSED' THEN g.b END);
    IF g.a IS NULL THEN
      IF v_led <> '[]' THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'STATEMENT_DAYS', 'account_id', l.account_id, 'name', l.name, 'from', per.start_date, 'to', per.end_date)); END IF;
      CONTINUE;
    END IF;
    IF greatest(per.start_date, g.a) <= v_to THEN
      v_gaps := v_gaps || (SELECT coalesce(jsonb_agg(jsonb_build_object('code', 'STATEMENT_DAYS', 'account_id', l.account_id, 'name', l.name, 'from', lower(z.d), 'to', upper(z.d) - 1) ORDER BY z.d), '[]'::jsonb)
                             FROM unnest(multirange(daterange(greatest(per.start_date, g.a), v_to, '[]')) - g.r) z (d));
    END IF;
    CONTINUE WHEN NOT v_over OR (NOT v_own AND v_tb ->> 'state' IN ('NO_TRIAL_BALANCE', 'TB_OTHER_DAY')) OR g.a > per.end_date;
    SELECT * INTO s FROM public.tfai_statement x WHERE x.company_id = p_company AND x.account_id = l.account_id AND per.end_date BETWEEN x.period_start AND x.period_end ORDER BY x.balance_state = 'BALANCED' DESC, x.period_end, x.imported_at DESC, x.id LIMIT 1;
    IF NOT FOUND THEN
      CONTINUE WHEN l.status = 'CLOSED' AND g.b < per.start_date;
      v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'BALANCE_NOT_COMPARED', 'account_id', l.account_id, 'name', l.name, 'to', per.end_date));
      CONTINUE;
    END IF;
    v_said := CASE l.kind WHEN 'CARD' THEN -1 ELSE 1 END * (s.opening_minor + (SELECT coalesce(sum(CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END), 0) FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = s.id AND t.posted_on <= per.end_date));
    v_fx := CASE WHEN s.currency <> v_func THEN public.tfai_fx_lookup(p_company, s.currency, per.end_date, 'LINE') END;  -- a balance has the rate of its own day (16.12)
    v_rate := v_fx ->> 'rate';
    IF s.currency <> v_func AND v_rate IS NULL AND v_said <> 0 THEN
      v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'BALANCE_NOT_COMPARED', 'account_id', l.account_id, 'name', l.name, 'to', per.end_date, 'why', 'RATE_MISSING'));
      CONTINUE;
    END IF;
    v_bank := CASE WHEN s.currency = v_func OR v_said = 0 THEN v_said ELSE public.tfai_fx_value(v_said, v_rate, s.currency, v_func) END;
    IF v_own THEN
      SELECT x.opening + x.moved, x.adjusted INTO v_book, v_adj FROM public.tfai_book_balance(p_company, per.id) x WHERE x.account_id = l.chart_id;
      IF NOT FOUND THEN v_book := 0; v_adj := 0; END IF;
    ELSE
      SELECT coalesce(sum((x ->> 'debit')::bigint - (x ->> 'credit')::bigint), 0), coalesce(sum((x ->> 'adjusted')::bigint), 0) INTO v_book, v_adj
        FROM jsonb_array_elements(v_tb -> 'rows') x WHERE lower(x ->> 'account') IN (lower(l.ledger), l.ledger_key) OR lower(x ->> 'name') = lower(l.ledger);
    END IF;
    IF v_book IS NULL THEN
      v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'BALANCE_NOT_COMPARED', 'account_id', l.account_id, 'name', l.name, 'to', per.end_date, 'why', 'OPENING_OPEN'));
      CONTINUE;
    END IF;
    SELECT coalesce(sum((x ->> 'effect')::bigint) FILTER (WHERE x ->> 'code' <> 'ADJUSTING_ENTRY'), 0), coalesce(sum((x ->> 'effect')::bigint) FILTER (WHERE x ->> 'code' = 'AFTER_YEAR_END'), 0) INTO v_all, v_late FROM jsonb_array_elements(v_new) x;
    v_left := v_book + v_adj - v_bank;  -- what stays after the entries of the CPA
    -- entries that close the difference explain it. What they leave, or make, is a difference: then the balance shown is the one after them (ledger), with their amount (adjusted)
    v_items := v_items || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', 'BALANCE:' || l.account_id, 'source', 'BALANCE', 'day', per.end_date, 'text', l.name, 'account_id', l.account_id, 'amount', v_bank,
        'ledger', CASE WHEN v_left = 0 THEN v_book ELSE v_book + v_adj END, 'difference', CASE WHEN v_left = 0 THEN v_book - v_bank ELSE v_left END, 'adjusted', CASE WHEN v_adj <> 0 AND v_left <> 0 THEN v_adj END,
        'cur', CASE WHEN s.currency <> v_func THEN s.currency END, 'famt', CASE WHEN s.currency <> v_func THEN v_said END, 'rate', v_rate, 'rate_day', v_fx ->> 'rate_date',
        'docs', jsonb_build_array(jsonb_build_object('type', 'STATEMENT', 'id', s.id, 'account_id', l.account_id, 'day', per.end_date, 'text', l.name, 'amount', v_bank)), 'rows', jsonb_build_array(jsonb_build_object('account', coalesce(l.ledger, l.name), 'day', per.end_date, 'text', '', 'amount', v_book)),
        'entries', CASE WHEN v_adj <> 0 THEN (SELECT jsonb_agg(DISTINCT x -> 'adj') FROM jsonb_array_elements(v_cpa) x WHERE x ->> 'bank' = l.account_id::text) END)) || CASE
          WHEN v_adj = 0 AND v_left = 0 THEN '{"group": "AGREES", "code": "AGREES"}'::jsonb
          WHEN v_left = 0 THEN '{"group": "EXPLAINED", "code": "ADJUSTING_ENTRY"}'
          WHEN v_left = v_late THEN '{"group": "EXPLAINED", "code": "AFTER_YEAR_END"}'
          WHEN v_left = v_all THEN '{"group": "DIFFERS", "code": "BALANCE_ITEMS"}'
          WHEN v_rate IS NOT NULL AND abs(v_left) <= abs(v_bank) * 0.03 AND (v_adj = 0 OR abs(v_left) < abs(v_book - v_bank)) THEN jsonb_build_object('group', 'OTHER_RATE', 'code', 'OTHER_RATE', 'rates', jsonb_build_object('paper', public.tfai_rec_rate(v_bank, v_said, v_func, s.currency), 'ledger', public.tfai_rec_rate(v_book + v_adj, v_said, v_func, s.currency)))
          ELSE jsonb_build_object('group', 'DIFFERS', 'code', 'BALANCE', 'rest', v_left - v_all) END);
  END LOOP;

  -- 2. the invoices, and what is paid for home and vehicle
  v_items := v_items || (SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'day', x ->> 'key'), '[]'::jsonb) FROM public.tfai_rec_invoices(p_company, 'EXPENSE', p_exp, v_cpa) x)
                     || (SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'day', x ->> 'key'), '[]'::jsonb) FROM public.tfai_rec_invoices(p_company, 'INCOME', p_inc, v_cpa) x);
  IF p_interim THEN
    v_items := v_items || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', 'WAIT:' || q.source_id, 'source', 'INVOICES', 'group', 'WAITING', 'code', 'NOT_REVIEWED', 'day', q.issue, 'text', q.party, 'number', q.number, 'side', q.side, 'open', true, 'cur', nullif(q.currency, v_func),
        'docs', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('type', 'DOC', 'source_id', q.source_id, 'side', q.side, 'day', q.issue, 'text', q.party, 'number', q.number))), 'rows', '[]'::jsonb)) ORDER BY q.issue, q.source_id), '[]'::jsonb)
      FROM public.tfai_invoice_review_rows(p_company, NULL, per) q WHERE q.state = 'WAITING');
  END IF;

  -- 3. the pay runs: gross pay and the employer's share. Ledgers book them by run, by month or by person, so what is left is compared as one sum
  SELECT coalesce(jsonb_agg(jsonb_build_object('k', 'PAYRUN:' || t.id || ':' || z.part, 'day', t.pay_date, 'amt', e.debit, 'w', '[]'::jsonb, 't', '', 'sets', jsonb_build_array('RUN:' || t.id), 'd', jsonb_build_object('type', 'PAYRUN', 'id', t.id, 'part', z.part, 'day', t.pay_date, 'amount', e.debit))), '[]'::jsonb)
    INTO v_units FROM public.tfai_pay_period t CROSS JOIN LATERAL public.tfai_payroll_entry(p_company, t.id) e CROSS JOIN LATERAL (SELECT CASE e.role WHEN 'wages_account' THEN 'WAGES' WHEN 'employer_cost_account' THEN 'EMPLOYER' END AS part) z
   WHERE t.company_id = p_company AND t.pay_date BETWEEN per.start_date - 10 AND per.end_date + 10 AND z.part IS NOT NULL AND e.debit > 0
     AND EXISTS (SELECT 1 FROM public.tfai_pay_line y WHERE y.company_id = p_company AND y.period_id = t.id AND y.state = 'FINAL') AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line y WHERE y.company_id = p_company AND y.period_id = t.id AND y.state IN ('DRAFT', 'STALE'));
  SELECT count(DISTINCT t.id) INTO v_missing FROM public.tfai_pay_period t JOIN public.tfai_pay_line y ON y.company_id = p_company AND y.period_id = t.id AND y.state IN ('DRAFT', 'STALE') WHERE t.company_id = p_company AND t.pay_date BETWEEN per.start_date AND per.end_date;
  IF v_missing > 0 THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'PAYROLL_DRAFT', 'count', v_missing)); END IF;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_led FROM jsonb_array_elements(v_rows) x WHERE x ->> 'bank' IS NULL AND x ->> 'about' ~ '(payroll|\mwages?\M|salar|vacation pay|\mcpp\M|\mei\M|canada pension|employment insurance)'
     AND x ->> 'about' !~ '(payable|owing|owed|remittance|liabilit|accru|clearing)' AND x ->> 'type' !~* '(liabilit|payable|asset|equity|bank|cash|credit card)';
  IF v_units <> '[]' THEN
    WITH i AS MATERIALIZED (SELECT x, x ->> 'group' AS grp FROM public.tfai_rec_items('PAYROLL', v_units, v_led, public.tfai_rec_match(v_units, v_led), per.start_date, per.end_date, true, v_func) x),
    n AS (SELECT count(*) FILTER (WHERE i.grp = 'DOCUMENTS_ONLY') > 0 AND count(*) FILTER (WHERE i.grp = 'LEDGER_ONLY') > 0 AS both, coalesce(sum((i.x ->> 'amount')::bigint) FILTER (WHERE i.grp = 'DOCUMENTS_ONLY'), 0)::bigint AS a, coalesce(sum((i.x ->> 'ledger')::bigint) FILTER (WHERE i.grp = 'LEDGER_ONLY'), 0)::bigint AS b FROM i)
    SELECT (SELECT coalesce(jsonb_agg(i.x ORDER BY i.x ->> 'day', i.x ->> 'key'), '[]'::jsonb) FROM i WHERE NOT (n.both AND i.grp IN ('DOCUMENTS_ONLY', 'LEDGER_ONLY'))) || CASE WHEN NOT n.both THEN '[]'::jsonb ELSE
        jsonb_build_array(jsonb_build_object('key', 'PAYROLL:TOTAL', 'source', 'PAYROLL', 'group', CASE WHEN n.a = n.b THEN 'AGREES' ELSE 'DIFFERS' END, 'code', CASE WHEN n.a = n.b THEN 'YEAR_TOTAL' ELSE 'PAYROLL_TOTAL' END, 'day', per.end_date, 'amount', n.a, 'ledger', n.b, 'difference', n.b - n.a,
          'docs', (SELECT jsonb_agg(d) FROM (SELECT d FROM i CROSS JOIN LATERAL jsonb_array_elements(i.x -> 'docs') d WHERE i.grp = 'DOCUMENTS_ONLY' ORDER BY d ->> 'day', d ->> 'part' LIMIT 60) q),
          'rows', (SELECT jsonb_agg(d) FROM (SELECT d FROM i CROSS JOIN LATERAL jsonb_array_elements(i.x -> 'rows') d WHERE i.grp = 'LEDGER_ONLY' ORDER BY d ->> 'day', d ->> 'key' LIMIT 60) q))) END INTO v_new FROM n;
    v_items := v_items || v_new;
  ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(v_led) x WHERE (x ->> 'day')::date BETWEEN per.start_date AND per.end_date) THEN
    v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'PAYROLL_NOT_KEPT'));  -- the ledger has wages, and no pay run is kept here
  END IF;

  -- 4. what was paid to the CRA and what came back, on the accounts for taxes and deductions
  SELECT coalesce(jsonb_agg(jsonb_build_object('k', q.k, 'day', q.day, 'amt', q.amt, 'w', '["CRA"]'::jsonb, 't', '', 'line', q.line_id, 'd', jsonb_strip_nulls(jsonb_build_object('type', q.type, 'id', q.id, 'what', q.what, 'part', q.part, 'day', q.day, 'to', q.period_to, 'amount', q.amt)))), '[]'::jsonb) INTO v_units FROM (
    SELECT 'GST:' || e.id AS k, e.day, CASE e.kind WHEN 'REFUND' THEN -e.amount_minor ELSE e.amount_minor END AS amt, e.line_id, 'GST' AS type, e.id::text AS id, e.kind AS what, NULL::text AS part, e.to_date AS period_to FROM public.tfai_gst_events(p_company) e WHERE e.kind IN ('PAID', 'REFUND', 'INSTALMENT')
    UNION ALL SELECT 'CRA:' || c.item_id, c.day, -c.amount, NULL, 'CRA', c.item_id::text, c.what, a.part, c.period_end FROM (VALUES ('INCOME_TAX'), ('PAYROLL')) a (part) CROSS JOIN LATERAL public.tfai_register_cra(p_company, a.part, per.end_date + 10) c WHERE c.item_id IS NOT NULL AND c.what IN ('INSTALMENT', 'PAYMENT') AND c.amount <> 0
    UNION ALL SELECT 'CRA:P' || p.id, coalesce(t.posted_on, p.recorded_at::date), p.amount_minor, p.line_id, 'REMITTANCE', p.id::text, 'PAYMENT', 'PAYROLL', p.period_to FROM public.tfai_payroll_payment p LEFT JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = p.line_id WHERE p.company_id = p_company AND p.withdrawn_at IS NULL) q
   WHERE q.day BETWEEN per.start_date - 10 AND per.end_date + 10;
  SELECT coalesce(jsonb_agg(x || '{"w": ["CRA"]}'::jsonb), '[]'::jsonb) INTO v_led FROM jsonb_array_elements(v_rows) x WHERE x ->> 'bank' IS NULL AND (x ->> 'role' = 'TAX'
      OR x ->> 'about' ~ '(\mtax(es)?\M|\mgst\M|\mhst\M|remit|\mcra\M|receiver general|source deduction|withh|payroll (liabilit|deduct|payable|tax))' OR (x ->> 'about' ~ '(payroll|\mcpp\M|\mei\M)' AND x ->> 'type' ~* 'liabilit'));
  v_items := v_items || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(x || jsonb_build_object('source', CASE WHEN x #>> '{docs,0,type}' = 'GST' THEN 'GST' ELSE 'CRA' END, 'lines', (SELECT jsonb_agg(u -> 'line') FROM jsonb_array_elements(v_units) u WHERE u ->> 'line' IS NOT NULL AND u #>> '{d,id}' = x #>> '{docs,0,id}' AND u #>> '{d,type}' = x #>> '{docs,0,type}')))
      ORDER BY x ->> 'day', x ->> 'key'), '[]'::jsonb) FROM public.tfai_rec_items('CRA', v_units, v_led,
        (SELECT coalesce(jsonb_agg(p), '[]'::jsonb) FROM jsonb_array_elements(public.tfai_rec_match(v_units, v_led)) p WHERE p ->> 'code' IN ('AGREES', 'SUM', 'DATE')), per.start_date, per.end_date, false, v_func) x);

  -- 5. the files of the year that should have led to an entry
  WITH x AS MATERIALIZED (SELECT q.*, r.id AS record_id, r.kind AS read_kind FROM public.tfai_papers(p_company) q LEFT JOIN LATERAL (SELECT e.id, e.kind FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = q.id AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1) r ON true
     WHERE q.year = v_no AND q.kind IN ('BANKING', 'INVESTMENT', 'INVOICE_INCOME', 'INVOICE_EXPENSE', 'TIMESHEET_PAYROLL')),
  y AS (SELECT x.*, CASE
      WHEN x.kind IN ('BANKING', 'INVESTMENT') THEN CASE WHEN EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = x.id) THEN NULL WHEN x.record_id IS NULL THEN 'NOT_READ' WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') THEN 'NOT_ENTERED' END
      WHEN x.kind = 'TIMESHEET_PAYROLL' THEN CASE WHEN EXISTS (SELECT 1 FROM public.tfai_timesheet_reading t WHERE t.company_id = p_company AND t.source_id = x.id) OR EXISTS (SELECT 1 FROM public.tfai_timesheet_paper t WHERE t.company_id = p_company AND t.source_id = x.id)
          OR EXISTS (SELECT 1 FROM public.tfai_pay_line t WHERE t.company_id = p_company AND t.state = 'FINAL' AND t.returned ->> 'source_id' = x.id::text)
          OR EXISTS (SELECT 1 FROM public.tfai_source_record b JOIN public.tfai_output o ON o.company_id = p_company AND o.files @> jsonb_build_array(jsonb_build_object('sha256', b.blob_sha256)) WHERE b.company_id = p_company AND b.id = x.id) THEN NULL ELSE 'NOT_READ' END
      WHEN public.tfai_invoice_state(p_company, x.id) <> 'WAITING' OR EXISTS (SELECT 1 FROM public.tfai_supplier_document t WHERE t.company_id = p_company AND t.source_id = x.id) OR EXISTS (SELECT 1 FROM public.tfai_customer_invoice t WHERE t.company_id = p_company AND t.source_id = x.id)
          OR EXISTS (SELECT 1 FROM public.tfai_cost_item t WHERE t.company_id = p_company AND t.source_id = x.id) THEN NULL
      WHEN x.record_id IS NULL THEN 'NOT_READ' ELSE 'NOT_ENTERED' END AS why FROM x)
  SELECT v_items || coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', 'FILE:' || y.id, 'source', 'FILES', 'group', CASE WHEN y.why IS NULL THEN 'AGREES' ELSE 'DOCUMENTS_ONLY' END, 'code', coalesce(y.why, 'AGREES'), 'text', y.name, 'kind', y.kind,
      'docs', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('type', 'FILE', 'id', y.id, 'text', y.name, 'kind', y.kind, 'copy_file_id', y.copy_file_id))), 'rows', '[]'::jsonb)) ORDER BY y.name, y.id), '[]'::jsonb) INTO v_items FROM y;

  -- 6. own companies only: the mailbox
  IF public.tfai_mail_label(p_company) IS NOT NULL THEN
    IF NOT EXISTS (SELECT 1 FROM public.tfai_mail_box b WHERE b.company_id = p_company AND b.looked_at::date >= least(per.end_date, public.tfai_today() - 3)) THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('code', 'MAILBOX_NOT_READ')); END IF;
    SELECT v_items || coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', 'MAIL:' || q.message_id, 'source', 'MAILBOX', 'group', CASE WHEN q.state IN ('NEW', 'FAILED', 'ASKED') THEN 'MAILBOX_ONLY' ELSE 'AGREES' END, 'code', CASE WHEN q.state IN ('NEW', 'FAILED', 'ASKED') THEN 'MAIL_' || q.state ELSE 'AGREES' END,
        'day', q.day, 'text', q.subject, 'docs', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('type', 'MAIL', 'id', q.message_id, 'text', q.subject, 'party', q.sender, 'day', q.day))), 'rows', '[]'::jsonb)) ORDER BY q.day, q.message_id), '[]'::jsonb) INTO v_items
      FROM (SELECT m.*, coalesce(m.received_at, m.found_at)::date AS day FROM public.tfai_mail_message m WHERE m.company_id = p_company) q WHERE q.day BETWEEN per.start_date AND per.end_date;
  END IF;

  -- an item of a bank account that comes from another item: one thing to correct, not two. Where an entry of the CPA explains the other item and not the one of the bank account, the bank account still
  -- differs: its item stands by itself
  WITH i AS MATERIALIZED (SELECT q.x, q.n, q.x ->> 'key' AS key, q.x ->> 'source' AS src, coalesce(q.x ->> 'was', q.x ->> 'group') AS grp, coalesce(q.x ->> 'was_code', q.x ->> 'code') AS code FROM jsonb_array_elements(v_items) WITH ORDINALITY q (x, n) WHERE q.x ->> 'group' <> 'AGREES'),
  bl AS (SELECT i.key, i.grp, d ->> 'id' AS line FROM i CROSS JOIN LATERAL jsonb_array_elements(i.x -> 'docs') d WHERE i.src = 'BANK'),
  br AS (SELECT i.key, i.grp, d ->> 'day' AS day, upper(btrim(d ->> 'text')) AS t, abs((d ->> 'amount')::bigint) AS amt FROM i CROSS JOIN LATERAL jsonb_array_elements(i.x -> 'rows') d WHERE i.src = 'BANK'),
  dl AS (SELECT i.key, i.grp, i.code, d.line FROM i CROSS JOIN LATERAL jsonb_array_elements_text(i.x -> 'lines') d (line) WHERE i.src <> 'BANK'),
  dr AS (SELECT i.key, d ->> 'day' AS day, upper(btrim(d ->> 'text')) AS t, abs((d ->> 'amount')::bigint) AS amt FROM i CROSS JOIN LATERAL jsonb_array_elements(i.x -> 'rows') d WHERE i.src IN ('INVOICES', 'COSTS') AND i.code <> ALL ('{ACCOUNT,ACCOUNT_KIND,PERSONAL,TAX}'::text[])),
  w AS (
    SELECT bl.key AS child, dl.key AS lead, 1 AS o FROM bl JOIN dl ON dl.line = bl.line WHERE dl.grp = bl.grp OR (dl.grp IN ('DIFFERS', 'OTHER_RATE') AND dl.code <> ALL ('{ACCOUNT,ACCOUNT_KIND,PERSONAL,TAX}'::text[]))
    UNION ALL SELECT br.key, dr.key, 2 FROM br JOIN dr ON (dr.day, dr.t, dr.amt) = (br.day, br.t, br.amt) WHERE br.grp <> 'DOCUMENTS_ONLY'
    UNION ALL SELECT b.key, i.key, 3 FROM i JOIN i b ON b.src = 'BANK' AND b.grp = 'DOCUMENTS_ONLY' AND (b.x ->> 'amount')::bigint = -(i.x ->> 'amount')::bigint AND abs((b.x ->> 'day')::date - (i.x ->> 'day')::date) <= 5 WHERE i.src IN ('GST', 'CRA') AND i.grp = 'DOCUMENTS_ONLY'),
  f AS (SELECT DISTINCT ON (w.child) w.child, w.lead FROM w JOIN i c ON c.key = w.child JOIN i p ON p.key = w.lead WHERE c.x ->> 'code' = 'ADJUSTING_ENTRY' OR p.x ->> 'code' <> 'ADJUSTING_ENTRY' ORDER BY w.child, w.o, w.lead)
  SELECT coalesce(jsonb_agg((i.x - 'lines') || CASE WHEN f.lead IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('with', f.lead) END ORDER BY i.n), '[]'::jsonb) INTO v_new FROM i LEFT JOIN f ON f.child = i.key;
  RETURN jsonb_build_object('currency', v_func, 'interim', p_interim, 'year', jsonb_build_object('from', per.start_date, 'to', per.end_date), 'gaps', v_gaps, 'items', v_new,
    'agreed', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', x -> 'key', 'source', x -> 'source', 'code', nullif(x ->> 'code', 'AGREES'), 'day', x -> 'day', 'row_day', x -> 'row_day', 'text', x -> 'text', 'number', x -> 'number', 'side', x -> 'side', 'amount', x -> 'amount', 'account_id', x -> 'account_id',
                 'kind', x -> 'kind', 'part', x #> '{docs,0,part}', 'open', x -> 'open')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_items) WITH ORDINALITY q (x, n) WHERE x ->> 'group' = 'AGREES'),
    'counts', (SELECT jsonb_object_agg(c.code, jsonb_build_object('n', (SELECT count(*) FROM jsonb_array_elements(v_items) x WHERE x ->> 'source' = c.code), 'groups', (SELECT coalesce(jsonb_object_agg(q.grp, q.n), '{}'::jsonb) FROM (SELECT x ->> 'group' AS grp, count(*) AS n FROM jsonb_array_elements(v_items) x WHERE x ->> 'source' = c.code GROUP BY 1) q)))
                 FROM unnest('{BANK,BALANCE,INVOICES,COSTS,PAYROLL,GST,CRA,FILES,MAILBOX}'::text[]) c (code) WHERE c.code <> 'MAILBOX' OR public.tfai_mail_label(p_company) IS NOT NULL));
END
$fn$;

-- what an answer was given to: the group, the amounts and the days. Another amount or day opens the item again
CREATE FUNCTION public.tfai_rec_sha(p_item jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT left(encode(sha256(convert_to(jsonb_build_array(coalesce(p_item -> 'was', p_item -> 'group'), p_item -> 'amount', p_item -> 'ledger', p_item -> 'day', p_item -> 'row_day')::text, 'UTF8')), 'hex'), 24)
$fn$;

CREATE FUNCTION public.tfai_rec_latest(p_company uuid, p_period uuid) RETURNS public.tfai_rec_run
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT r FROM public.tfai_rec_run r WHERE r.company_id = p_company AND r.period_id = p_period ORDER BY r.seq DESC LIMIT 1
$fn$;

-- the items of a report with their state: OPEN, PROPOSED (a reason from the AI, which stays open until a person accepts it) or EXPLAINED
CREATE FUNCTION public.tfai_rec_state(p_company uuid, p_period uuid, p_items jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH i AS MATERIALIZED (SELECT q.x, q.n, q.x ->> 'key' AS key, public.tfai_rec_sha(q.x) AS sha FROM jsonb_array_elements(p_items) WITH ORDINALITY q (x, n)),
  a AS MATERIALIZED (SELECT DISTINCT ON (r.item_key) r.* FROM public.tfai_rec_answer r WHERE r.company_id = p_company AND r.period_id = p_period ORDER BY r.item_key, r.seq DESC),
  e AS MATERIALIZED (SELECT * FROM public.tfai_adjustment_numbers(p_company, p_period)),
  c AS MATERIALIZED (SELECT x.subject, x.target FROM (SELECT * FROM public.tfai_invoice_answers(p_company, 'EXPENSE') UNION ALL SELECT * FROM public.tfai_invoice_answers(p_company, 'INCOME')) x WHERE x.question = 'FINDING' AND x.answer = 'ACCEPT'),
  s AS MATERIALIZED (  -- "again": accepted with the invoices, but the amounts changed since the reason was given, or it was taken back there
    SELECT i.*, a.kind, a.reason_code, a.reason, a.adjustment_id, a.by_id, a.at, i.x ->> 'code' = 'ACCEPTED' AND (coalesce(a.kind = 'EXPLAIN' AND a.item_sha <> i.sha, false) OR NOT EXISTS (SELECT 1 FROM c WHERE c.subject = i.key AND c.target = i.x ->> 'problem')) AS again,
           a.item_sha = i.sha AND a.kind <> 'WITHDRAW' AS said, a.item_sha = i.sha AND a.kind = 'WITHDRAW' AS back FROM i LEFT JOIN a ON a.item_key = i.key),
  t AS MATERIALIZED (SELECT s.*, CASE WHEN coalesce(s.again, false) THEN 'OPEN' WHEN s.x ->> 'group' = 'EXPLAINED' THEN 'EXPLAINED' WHEN s.said THEN CASE s.kind WHEN 'EXPLAIN' THEN 'EXPLAINED' ELSE 'PROPOSED' END ELSE 'OPEN' END AS own FROM s),
  u AS MATERIALIZED (SELECT t.*, coalesce(p.own, t.own) AS led FROM t LEFT JOIN t p ON p.key = t.x ->> 'with'),
  z AS (SELECT u.*, CASE WHEN u.x ->> 'code' = 'BALANCE_ITEMS' AND u.led <> 'EXPLAINED' AND NOT EXISTS (SELECT 1 FROM u o WHERE o.x ->> 'source' = 'BANK' AND o.x ->> 'account_id' = u.x ->> 'account_id' AND o.led <> 'EXPLAINED') THEN 'EXPLAINED' ELSE u.led END AS state FROM u)
  SELECT coalesce(jsonb_agg(CASE WHEN coalesce(z.again, false) THEN (z.x - '{was,was_code,reason}'::text[]) || jsonb_build_object('group', z.x -> 'was', 'code', z.x -> 'was_code') ELSE z.x END
      || jsonb_strip_nulls(jsonb_build_object('state', z.state, 'sha', z.sha,
           'entries', CASE WHEN z.x ? 'entries' THEN (SELECT jsonb_agg(jsonb_build_object('id', e.id, 'no', e.no) ORDER BY e.no) FROM jsonb_array_elements_text(z.x -> 'entries') y (id) JOIN e ON e.id::text = y.id) END,
           'back', CASE WHEN z.back AND z.state <> 'EXPLAINED' THEN true END,  -- a reason was taken back or not accepted
           'said', CASE WHEN z.said AND NOT coalesce(z.again, false) THEN jsonb_strip_nulls(jsonb_build_object('kind', z.kind, 'reason_code', z.reason_code, 'reason', z.reason, 'entry', (SELECT e.no FROM e WHERE e.id = z.adjustment_id), 'by', CASE z.kind WHEN 'EXPLAIN' THEN public.tfai_person_name(z.by_id) END, 'at', z.at)) END)) ORDER BY z.n), '[]'::jsonb)
    FROM z
$fn$;

-- the points that wait before a year can be compared (11.1): each with its number and what leads to it
CREATE FUNCTION public.tfai_rec_open(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH y AS (SELECT public.tfai_fiscal_year_no(per) AS no),
  s AS MATERIALIZED (SELECT x.id, x.account_id, x.period_start, x.period_end, public.tfai_statement_wait(p_company, x.id) AS wait FROM public.tfai_statement x WHERE x.company_id = p_company AND x.period_start <= per.end_date AND x.period_end >= per.start_date),
  l AS MATERIALIZED (SELECT r.line_id, r.statement_id, r.account_id, r.posted_on, r.confirmation_id, s.wait FROM public.tfai_line_confirm_rows(p_company, per.start_date, per.end_date, NULL, NULL) r LEFT JOIN s ON s.id = r.statement_id),
  own AS (SELECT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) b WHERE b.period_id = per.id) AS yes),
  q (o, point) AS (
    SELECT 1, jsonb_build_object('code', 'INBOX_WAITING', 'count', count(*)) FROM public.tfai_inbox_file f CROSS JOIN y WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING' AND (public.tfai_folder_hint(f.folder) ->> 'year')::int = y.no HAVING count(*) > 0
    UNION ALL SELECT 2, jsonb_build_object('code', 'READING_WAITING', 'count', count(*)) FROM public.tfai_extraction_record r CROSS JOIN y
     WHERE r.company_id = p_company AND r.state = 'ACTIVE' AND r.kind NOT IN ('COMPANY_PAPER', 'CRA_LETTER', 'INVOICE', 'BILL', 'RECEIPT')
       AND EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id))
       AND coalesce(public.tfai_iso_date(public.tfai_source_document_date(p_company, r.source_id) ->> 'date') BETWEEN per.start_date AND per.end_date, (public.tfai_source_folder(p_company, r.source_id) ->> 'year')::int = y.no, false) HAVING count(*) > 0
    UNION ALL SELECT 3, jsonb_build_object('code', 'INVOICES_WAITING', 'count', count(*)) FROM public.tfai_invoice_review_rows(p_company, NULL, per) r WHERE r.state = 'WAITING' HAVING count(*) > 0
    UNION ALL SELECT 4, jsonb_build_object('code', 'STATEMENT_OPEN', 'count', 1, 'statement_id', s.id, 'account_id', s.account_id, 'from', s.period_start, 'to', s.period_end, 'reason', s.wait) FROM s WHERE s.wait IS NOT NULL
    UNION ALL SELECT 5, jsonb_build_object('code', 'LINES_UNCONFIRMED', 'count', count(*), 'statement_id', l.statement_id, 'account_id', l.account_id, 'from', min(l.posted_on), 'to', max(l.posted_on)) FROM l WHERE l.confirmation_id IS NULL AND l.wait IS NULL GROUP BY l.statement_id, l.account_id
    UNION ALL SELECT 6, jsonb_build_object('code', 'OFFICE_AREAS_WAITING', 'count', count(*)) FROM public.tfai_office_area a WHERE a.company_id = p_company AND a.state = 'WAITING' AND a.valid_from <= per.end_date AND a.valid_to >= per.start_date HAVING count(*) > 0
    UNION ALL SELECT 7, jsonb_build_object('code', 'COST_ITEMS_WAITING', 'count', count(*)) FROM public.tfai_cost_item_now(p_company) i WHERE i.state = 'ENTERED' AND i.from_date <= per.end_date AND i.to_date >= per.start_date HAVING count(*) > 0
    UNION ALL SELECT 8, jsonb_build_object('code', 'TIMESHEET_WAITING', 'count', count(*)) FROM public.tfai_timesheet_paper t WHERE t.company_id = p_company AND t.state = 'WAITING' AND t.from_date <= per.end_date AND t.to_date >= per.start_date HAVING count(*) > 0
    UNION ALL SELECT 9, jsonb_build_object('code', 'DECISION_WAITING', 'count', count(*)) FROM public.tfai_user_decision d CROSS JOIN y WHERE d.company_id = p_company AND d.state = 'PENDING' AND d.tool !~ '^(year_|paper_|letter_|output_|todo_)'
       AND CASE WHEN d.input ? 'period_end' THEN public.tfai_iso_date(d.input ->> 'period_end') = per.end_date ELSE d.input ->> 'fiscal_year' = y.no::text END HAVING count(*) > 0
    UNION ALL SELECT 10, jsonb_build_object('code', 'REPORT_STOPPED', 'count', count(*)) FROM public.tfai_wave_report w CROSS JOIN y WHERE w.company_id = p_company AND w.state = 'STOPPED' AND (public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int = y.no HAVING count(*) > 0
    UNION ALL SELECT 11, jsonb_build_object('code', 'EARLY_ROWS', 'count', count(*)) FROM public.tfai_early_rows(p_company) e WHERE e.answer IS NULL AND per.start_date = (SELECT min(f.start_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN') HAVING count(*) > 0
    UNION ALL SELECT 12, jsonb_build_object('code', 'NO_LEDGER', 'count', 1) FROM own WHERE NOT own.yes AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND coalesce(r.coverage_from, r.coverage_to, r.as_of) <= per.end_date AND coalesce(r.coverage_to, r.as_of) >= per.start_date)
    UNION ALL SELECT 13, jsonb_build_object('code', 'BANK_ACCOUNT_NOT_LINKED', 'count', 1, 'account_id', k.account_id, 'name', k.name) FROM public.tfai_rec_link(p_company) k WHERE NOT k.linked AND EXISTS (SELECT 1 FROM l WHERE l.account_id = k.account_id)
    UNION ALL SELECT 14, jsonb_build_object('code', 'RATE_MISSING', 'count', count(*), 'currency', min(x.currency), 'from', min(x.day), 'to', max(x.day)) FROM (
        SELECT r.currency, r.day FROM public.tfai_year_rates(p_company, per) r WHERE r.mark IS NOT NULL AND r.mark <> 'PROVISIONAL'
        UNION ALL SELECT v.currency, v.day FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ->> 'rate' IS NULL) x HAVING count(*) > 0)
  SELECT coalesce(jsonb_agg(q.point ORDER BY q.o, q.point ->> 'from', q.point::text), '[]'::jsonb) FROM q
$fn$;

-- what a report was made of. When it changes, the report is out of date. Names, classes and answers to differences are not part of it: they change nothing in the comparison
CREATE FUNCTION public.tfai_rec_facts(p_company uuid, per public.tfai_fiscal_period) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS MATERIALIZED (SELECT s.id, s.source_id, s.record_id, s.values_sha256, s.issue_date FROM public.tfai_supplier_document s WHERE s.company_id = p_company AND s.issue_date BETWEEN per.start_date - 180 AND per.end_date + 90
                          UNION ALL SELECT c.id, c.source_id, c.record_id, c.values_sha256, c.issue_date FROM public.tfai_customer_invoice c WHERE c.company_id = p_company AND c.issue_date BETWEEN per.start_date - 180 AND per.end_date + 90),
  j AS MATERIALIZED (SELECT 'DOC:' || d.id AS subject FROM d
    UNION SELECT 'POSTING:' || (x ->> 'key') FROM (VALUES ('EXPENSE'), ('INCOME')) s (side) CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(p_company, s.side, per.id)).result -> 'postings') x
    UNION SELECT 'SUPPLIER:' || (x #>> '{registry,number}') FROM jsonb_array_elements((public.tfai_invoice_latest(p_company, 'EXPENSE', per.id)).result -> 'documents') x)
  SELECT encode(sha256(convert_to(jsonb_build_array(per.start_date, per.end_date, (SELECT b.source FROM public.tfai_book b WHERE b.company_id = p_company AND b.period_id = per.id),
    (SELECT jsonb_build_array(t.x -> 'state', t.x -> 'day', (SELECT string_agg(concat_ws('|', r ->> 'account', r ->> 'balance', r ->> 'adjusted'), ';' ORDER BY r ->> 'account') FROM jsonb_array_elements(t.x -> 'rows') r)) FROM (SELECT public.tfai_tax_tb(p_company, per)) t (x)),
    (SELECT string_agg(concat_ws('|', t.id, t.version_no, t.duplicate_of_id, (SELECT max(x.version_no) FROM public.tfai_line_fx x WHERE x.company_id = p_company AND x.line_id = t.id), (SELECT i.confirmation_id FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = t.id AND i.line_version = t.version_no)), ';' ORDER BY t.id)
       FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.posted_on BETWEEN per.start_date - 10 AND per.end_date + 10),
    (SELECT string_agg(concat_ws('|', s.id, s.balance_state), ';' ORDER BY s.id) FROM public.tfai_statement s WHERE s.company_id = p_company AND s.period_start <= per.end_date + 10 AND s.period_end >= per.start_date - 10),
    (SELECT string_agg(concat_ws('|', x.line_id, x.value_minor), ';' ORDER BY x.line_id) FROM public.tfai_year_rates(p_company, per) x),
    (SELECT string_agg(concat_ws('|', d.id, d.values_sha256, r.state, public.tfai_invoice_state(p_company, d.source_id), (SELECT max(w.seq) FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = d.source_id AND w.actor = 'PERSON')), ';' ORDER BY d.id)
       FROM d JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = d.record_id),
    (SELECT string_agg(a.id::text, ';' ORDER BY a.id) FROM public.tfai_invoice_answer a WHERE a.company_id = p_company AND a.question <> 'FINDING' AND a.subject IN (SELECT j.subject FROM j)),
    (public.tfai_invoice_setting_current(p_company)).roles,
    (SELECT string_agg(r.id::text, ';' ORDER BY r.id) FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND coalesce(r.coverage_from, r.coverage_to, r.as_of) <= per.end_date + 10 AND coalesce(r.coverage_to, r.as_of) >= per.start_date - 10),
    (SELECT string_agg(concat_ws('|', e.key, e.nth, e.answer), ';' ORDER BY e.key, e.nth) FROM public.tfai_early_rows(p_company) e),
    (SELECT string_agg(e.id::text, ';' ORDER BY e.id) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id),
    (SELECT string_agg(concat_ws('|', a.id, public.tfai_cpa_adjustment_state_of(a)), ';' ORDER BY a.id) FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK'),
    (SELECT string_agg(concat_ws('|', l.id, l.state), ';' ORDER BY l.id) FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id WHERE l.company_id = p_company AND t.pay_date BETWEEN per.start_date - 10 AND per.end_date + 10),
    (SELECT string_agg(concat_ws('|', y.id, y.withdrawn_at IS NULL), ';' ORDER BY y.id) FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.period_to BETWEEN per.start_date - 60 AND per.end_date + 60),
    (SELECT string_agg(g.id::text, ';' ORDER BY g.id) FROM public.tfai_gst_events(p_company) g WHERE g.day BETWEEN per.start_date - 10 AND per.end_date + 10 AND g.kind IN ('PAID', 'REFUND', 'INSTALMENT')),
    (SELECT string_agg(r.id::text, ';' ORDER BY r.id) FROM public.tfai_register_now(p_company, 'CRA') r WHERE (r.content ->> 'day')::date BETWEEN per.start_date - 10 AND per.end_date + 10),
    (SELECT string_agg(s.id::text, ';' ORDER BY s.id) FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.effective_from <= per.end_date),
    (SELECT string_agg(concat_ws('|', a.id, a.state), ';' ORDER BY a.id) FROM public.tfai_office_area a WHERE a.company_id = p_company AND a.valid_from <= per.end_date AND a.valid_to >= per.start_date),
    (SELECT string_agg(concat_ws('|', i.item_id, i.version_no), ';' ORDER BY i.item_id) FROM public.tfai_cost_item_now(p_company) i WHERE i.from_date <= per.end_date AND i.to_date >= per.start_date),
    (SELECT string_agg(concat_ws('|', t.subject, t.class), ';' ORDER BY t.subject) FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t),
    (SELECT string_agg(concat_ws('|', m.message_id, m.state), ';' ORDER BY m.message_id) FROM public.tfai_mail_message m WHERE m.company_id = p_company AND public.tfai_mail_label(p_company) IS NOT NULL AND coalesce(m.received_at, m.found_at)::date BETWEEN per.start_date AND per.end_date),
    (SELECT string_agg(q.id::text, ';' ORDER BY q.id) FROM public.tfai_papers(p_company) q WHERE q.year = public.tfai_fiscal_year_no(per)),
    (SELECT string_agg(concat_ws('|', k.account_id, k.ledger_key, k.chart_id), ';' ORDER BY k.account_id) FROM public.tfai_rec_link(p_company) k))::text, 'UTF8')), 'hex')
$fn$;

-- how many differences of the last report still wait for a correction or a reason
CREATE FUNCTION public.tfai_rec_left(p_company uuid, r public.tfai_rec_run) RETURNS bigint
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT count(*) FROM jsonb_array_elements(public.tfai_rec_state(p_company, r.period_id, r.result -> 'items')) x WHERE x ->> 'state' <> 'EXPLAINED' AND NOT x ? 'with'
$fn$;

-- the points of the reconciliation that keep a year from being reviewed
CREATE FUNCTION public.tfai_rec_points(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT public.tfai_rec_latest(p_company, per.id) AS run)
  SELECT CASE WHEN (r.run).id IS NULL THEN '{"code": "NOT_RECONCILED", "reason": "NO_RUN"}'::jsonb WHEN (r.run).facts_sha256 <> public.tfai_rec_facts(p_company, per) THEN '{"code": "NOT_RECONCILED", "reason": "OUT_OF_DATE"}'
              ELSE jsonb_build_object('code', 'NOT_RECONCILED', 'reason', 'DIFFERENCES', 'count', public.tfai_rec_left(p_company, r.run)) END
    FROM r WHERE (r.run).id IS NULL OR (r.run).facts_sha256 <> public.tfai_rec_facts(p_company, per) OR public.tfai_rec_left(p_company, r.run) > 0
  UNION ALL
  SELECT x FROM jsonb_array_elements(public.tfai_rec_open(p_company, per)) x WHERE x ->> 'code' NOT IN ('STATEMENT_OPEN', 'LINES_UNCONFIRMED', 'OFFICE_AREAS_WAITING', 'RATE_MISSING')
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
