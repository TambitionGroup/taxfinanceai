-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: what the reports of the books are made of (R-270, R-271).
-- A report is a table of figures, and every figure is the sum of movements. The movements come from one place, by invoice or by payment; a figure that is pressed shows exactly the movements that were added up for it.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- the movements
-- by invoice: every line of every entry that counts, on its day, and the entries of the CPA that the books do not hold. An amount is debit less credit. `p_accounts`: only the lines of these accounts
CREATE FUNCTION public.tfai_rpt_own(p_company uuid, p_from date, p_to date, p_accounts uuid[] DEFAULT NULL)
RETURNS TABLE (day date, account_id uuid, amount bigint, says text, party text, tag text, tax_code text, currency text, foreign_minor bigint, entry_no bigint, line_no int, kind text, act text, ref jsonb, doc_no bigint)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT e.entry_date, l.account_id, l.debit_minor - l.credit_minor, coalesce(l.note, e.description), l.party, l.tag, l.tax_code, l.currency, CASE WHEN l.debit_minor > 0 THEN l.foreign_minor ELSE -l.foreign_minor END, e.entry_no, l.line_no, e.kind, t.act || '|' || t.key, NULL::jsonb, e.entry_no
    FROM public.tfai_book_years(p_company) y JOIN public.tfai_entry e ON e.company_id = p_company AND e.period_id = y.period_id AND e.state = 'POSTED' AND e.entry_date BETWEEN p_from AND p_to
    JOIN public.tfai_entry_line l ON l.company_id = p_company AND l.entry_id = e.id AND (p_accounts IS NULL OR l.account_id = ANY (p_accounts)) LEFT JOIN public.tfai_book_act t ON t.company_id = p_company AND t.entry_no = e.entry_no
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)
  UNION ALL
  SELECT r.entry_date, r.account_id, r.debit - r.credit, coalesce(r.description, 'Entry of the CPA'), r.party, NULL, NULL, NULL, NULL, NULL, NULL, 'JOURNAL', 'CPA|' || (r.evidence ->> 'adjustment_id'), r.evidence, NULL
    FROM public.tfai_book_row(p_company, p_from, p_to) r
   WHERE EXISTS (SELECT 1 FROM public.tfai_cpa_adjustment a JOIN public.tfai_book_years(p_company) y ON y.period_id = a.period_id WHERE a.company_id = p_company AND a.kind = 'BOOK' AND a.entry_date BETWEEN p_from AND p_to)
     AND r.origin = 'CPA' AND r.entry_no IS NULL AND r.period_id IN (SELECT y.period_id FROM public.tfai_book_years(p_company) y) AND (p_accounts IS NULL OR r.account_id = ANY (p_accounts))
$fn$;

-- by payment: an invoice or bill counts with the share that was settled, on the day it was settled, and each of its accounts gets its part. The largest part takes the cent of a payment, and the payment that settles the rest takes what is left of every part,
-- so that the parts of all payments add up to the invoice. What was written off never counts; paid after it was written off it counts as the invoice it was. Every other entry keeps its day (OD-196).
CREATE FUNCTION public.tfai_rpt_paid(p_company uuid, p_from date, p_to date)
RETURNS TABLE (day date, account_id uuid, amount bigint, says text, party text, tag text, tax_code text, currency text, foreign_minor bigint, entry_no bigint, line_no int, kind text, act text, ref jsonb, doc_no bigint)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH l AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_own(p_company, date '1900-01-01', p_to) x),
  c AS MATERIALIZED (SELECT a.id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.special IN ('RECEIVABLE', 'PAYABLE')),
  d AS MATERIALIZED (SELECT l.entry_no, l.kind, sum(l.amount)::bigint AS owed, min(l.account_id::text)::uuid AS account_id FROM l JOIN c ON c.id = l.account_id WHERE l.kind IN ('INVOICE', 'BILL') GROUP BY l.entry_no, l.kind HAVING sum(l.amount) <> 0),
  z AS MATERIALIZED (SELECT x.* FROM public.tfai_book_links(p_company, NULL) x),
  w AS MATERIALIZED (SELECT z.entry_no AS off_no, z.target_no AS doc_no FROM z JOIN d ON d.entry_no = z.target_no WHERE z.kind = 'WRITE_OFF'),
  k AS MATERIALIZED (SELECT z.entry_no, coalesce(w.doc_no, z.target_no) AS doc_no, z.day, w.off_no IS NOT NULL AS back, sum(z.cad)::bigint AS a FROM z LEFT JOIN w ON w.off_no = z.target_no
                      WHERE z.kind IN ('PAYMENT', 'CREDIT_NOTE') AND z.day <= p_to GROUP BY 1, 2, 3, 4),
  s AS (SELECT k.entry_no, k.doc_no, k.day, k.back, k.a, d.owed, d.kind, l.line_no, l.account_id, l.amount AS v, l.says, l.party, l.tag, l.tax_code, round(l.amount::numeric * k.a / abs(d.owed)) AS part,
               sum(k.a) OVER (PARTITION BY k.doc_no, l.line_no ORDER BY k.day, k.entry_no, k.back) AS so_far, row_number() OVER (PARTITION BY k.doc_no, l.line_no ORDER BY k.day, k.entry_no, k.back) AS n,
               row_number() OVER (PARTITION BY k.doc_no, k.entry_no, k.day, k.back ORDER BY abs(l.amount) DESC, l.line_no) AS big
          FROM k JOIN d ON d.entry_no = k.doc_no JOIN l ON l.entry_no = k.doc_no WHERE l.account_id NOT IN (SELECT c.id FROM c)),
  r AS (SELECT s.*, s.part + CASE WHEN s.big = 1 THEN -sign(s.owed) * s.a - sum(s.part) OVER (PARTITION BY s.doc_no, s.entry_no, s.day, s.back) ELSE 0 END AS share FROM s),
  p AS (SELECT r.*, CASE WHEN r.so_far >= abs(r.owed) THEN r.v - coalesce(sum(r.share) OVER (PARTITION BY r.doc_no, r.line_no ORDER BY r.n ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) ELSE r.share END AS counts FROM r),
  -- what a payment settles leaves "Customers owe us" and "We owe suppliers" in the same step in which it would enter them, so only what it settles outside these papers stays there
  g AS (SELECT l.day, l.account_id, l.amount, l.says, l.party, l.entry_no, l.line_no, l.kind, l.act FROM l WHERE l.account_id IN (SELECT c.id FROM c) AND l.entry_no IN (SELECT k.entry_no FROM k WHERE NOT k.back)
        UNION ALL SELECT k.day, d.account_id, (sign(d.owed) * k.a)::bigint, NULL, NULL, k.entry_no, 0, NULL, NULL FROM k JOIN d ON d.entry_no = k.doc_no WHERE NOT k.back)
  SELECT l.* FROM l
   WHERE l.day >= p_from AND NOT EXISTS (SELECT 1 FROM d WHERE d.entry_no = l.entry_no) AND NOT EXISTS (SELECT 1 FROM w WHERE w.off_no = l.entry_no) AND coalesce(l.act, '') !~ '^YEAR_END.[^|]*.(RECEIVABLE|PAYABLE)[|]'
     AND NOT (EXISTS (SELECT 1 FROM k WHERE k.back AND k.entry_no = l.entry_no) AND (coalesce(l.tax_code, '') = 'BAD_DEBT' OR l.account_id IS NOT DISTINCT FROM public.tfai_owed_account(p_company, 'BAD_DEBT')))
     AND NOT (l.account_id IN (SELECT c.id FROM c) AND l.entry_no IS NOT NULL AND l.entry_no IN (SELECT k.entry_no FROM k WHERE NOT k.back))
  UNION ALL
  SELECT p.day, p.account_id, p.counts::bigint, p.says, p.party, p.tag, p.tax_code, NULL, NULL, p.entry_no, p.line_no, p.kind, NULL, NULL, p.doc_no FROM p WHERE p.day >= p_from AND p.counts <> 0
  UNION ALL
  SELECT g.day, g.account_id, sum(g.amount)::bigint, coalesce(max(g.says), 'Settled'), max(g.party), NULL, NULL, NULL, NULL, g.entry_no, max(g.line_no), coalesce(max(g.kind), 'PAYMENT'), max(g.act), NULL, g.entry_no FROM g WHERE g.day >= p_from GROUP BY g.day, g.account_id, g.entry_no HAVING sum(g.amount) <> 0
$fn$;

CREATE FUNCTION public.tfai_rpt_lines(p_company uuid, p_from date, p_to date, p_basis text, p_accounts uuid[] DEFAULT NULL)
RETURNS TABLE (day date, account_id uuid, amount bigint, says text, party text, tag text, tax_code text, currency text, foreign_minor bigint, entry_no bigint, line_no int, kind text, act text, ref jsonb, doc_no bigint)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF p_basis = 'PAYMENT' THEN RETURN QUERY SELECT x.* FROM public.tfai_rpt_paid(p_company, p_from, p_to) x WHERE p_accounts IS NULL OR x.account_id = ANY (p_accounts);
  ELSE RETURN QUERY SELECT x.* FROM public.tfai_rpt_own(p_company, p_from, p_to, p_accounts) x; END IF;
END
$fn$;

-- ---- the accounts
-- the accounts as they stood in the fiscal year of a day: a closed year keeps the codes of the day it was closed. `money`: the bank accounts and the cash, not the cards
CREATE FUNCTION public.tfai_rpt_accounts(p_company uuid, p_day date)
RETURNS TABLE (id uuid, name text, names jsonb, grp text, code text, special text, purpose text, currency text, left_out boolean, money boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.id, a.name, a.names, a.grp, public.tfai_chart_code_at(p_company, a.id, k.locked, a.gifi_code), a.special, a.purpose, a.currency, a.no_code, a.grp = 'ASSET' AND coalesce(a.special IN ('BANK', 'CASH'), false)
    FROM public.tfai_chart_account a CROSS JOIN (SELECT public.tfai_fx_locked_at(p_company, coalesce((public.tfai_fiscal_period_at(p_company, p_day)).end_date, p_day)) AS locked) k WHERE a.company_id = p_company
$fn$;
-- the part of a report to which the code of an account belongs. Cost of sales: 8300 to 8519. An account without a code stands with the costs, the current assets or the current liabilities
CREATE FUNCTION public.tfai_rpt_part(p_grp text, p_code text, p_money boolean) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE p_grp WHEN 'INCOME' THEN 'INCOME' WHEN 'EXPENSE' THEN CASE WHEN p_code BETWEEN '8300' AND '8519' THEN 'SOLD' WHEN p_code >= '9970' THEN 'TAX' ELSE 'COSTS' END
              WHEN 'ASSET' THEN CASE WHEN p_money THEN 'CASH' WHEN p_code >= '1600' THEN 'LONG' ELSE 'CURRENT' END WHEN 'LIABILITY' THEN CASE WHEN p_code >= '3140' THEN 'LATER' ELSE 'SOON' END ELSE 'EQUITY' END
$fn$;
-- where the other side of a movement of money belongs: equipment and investments; loans, shares, dividends and the accounts of the owners; everything else is the daily business
CREATE FUNCTION public.tfai_rpt_flow(p_grp text, p_code text, p_special text, p_purpose text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_grp = 'ASSET' AND p_code BETWEEN '1600' AND '2589' OR p_purpose IN ('INVESTMENT', 'INVEST_GAIN') OR p_code BETWEEN '1180' AND '1189' THEN 'INVEST'
              WHEN p_grp = 'EQUITY' OR p_special = 'PERSON' AND p_purpose IS DISTINCT FROM 'STAFF' OR p_purpose IN ('OWNER', 'DIVIDEND', 'DIVIDEND_OWED') OR p_code BETWEEN '1300' AND '1303' OR p_code BETWEEN '2700' AND '2706' OR p_code BETWEEN '2780' AND '2783'
                OR p_code IN ('2920', '2962') OR p_grp = 'LIABILITY' AND p_code >= '3140' THEN 'FINANCE' ELSE 'DAILY' END
$fn$;

-- ---- balances
-- The balances of a day are counted from the first day of the latest year that has an opening entry of its own, else from the first year that follows a year kept outside. `carried`: what such a year took over without an entry, as [account, name, amount]
CREATE FUNCTION public.tfai_rpt_base(p_company uuid, p_day date, OUT base date, OUT carried jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period;
BEGIN
  SELECT f.* INTO per FROM public.tfai_book_years(p_company) y JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.id = y.period_id
   WHERE y.start_date <= p_day AND (NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) b WHERE b.end_date = y.start_date - 1)
     OR EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = y.period_id AND e.kind = 'OPENING' AND e.state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)))
   ORDER BY y.start_date DESC LIMIT 1;
  IF per.id IS NULL THEN RETURN; END IF;
  base := per.start_date;
  carried := public.tfai_book_carried(p_company, per);
END
$fn$;
-- Every movement that makes up the balances of a day. Income and costs of the years before the fiscal year of p_year stand in the retained earnings, as after a year-end. An amount that is not known is NULL. `opens`: it came with the opening
-- `p_accounts`: only these accounts. Not for the retained earnings, because the results of the earlier years come to them from the accounts of income and costs
CREATE FUNCTION public.tfai_rpt_balance(p_company uuid, p_day date, p_year date, p_basis text, p_accounts uuid[] DEFAULT NULL)
RETURNS TABLE (account_id uuid, amount bigint, day date, says text, party text, entry_no bigint, line_no int, kind text, ref jsonb, currency text, foreign_minor bigint, opens boolean) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_base date; v_carried jsonb; v_start date; v_kept uuid; v_only boolean;
BEGIN
  SELECT b.base, b.carried INTO v_base, v_carried FROM public.tfai_rpt_base(p_company, greatest(p_day, p_year)) b;
  IF v_base IS NULL THEN SELECT b.base, b.carried INTO v_base, v_carried FROM public.tfai_rpt_base(p_company, p_day + 1) b; END IF;
  IF v_base IS NULL OR v_base > p_day + 1 THEN RETURN; END IF;
  v_only := v_base = p_day + 1;  -- the day before the books begin: what the opening says
  v_start := coalesce((public.tfai_fiscal_period_at(p_company, p_year)).start_date, v_base);
  v_kept := (SELECT a.id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.special = 'RETAINED' AND a.state = 'ACTIVE' LIMIT 1);
  RETURN QUERY
  SELECT CASE WHEN a.grp IN ('INCOME', 'EXPENSE') AND (l.day < v_start OR v_only) THEN v_kept ELSE l.account_id END, l.amount, l.day, l.says, l.party, l.entry_no, l.line_no, l.kind, l.ref, l.currency, l.foreign_minor, l.kind = 'OPENING'
    FROM public.tfai_rpt_lines(p_company, v_base, CASE WHEN v_only THEN v_base ELSE p_day END, CASE WHEN v_only THEN 'INVOICE' ELSE p_basis END, p_accounts) l JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = l.account_id
   WHERE NOT v_only OR l.kind = 'OPENING'
  UNION ALL
  SELECT public.tfai_uuid(o.value ->> 0), (o.value ->> 2)::bigint, v_base - 1, 'Brought forward: ' || (o.value ->> 1), NULL, NULL, NULL, 'OPENING', NULL, NULL, NULL, true FROM jsonb_array_elements(coalesce(v_carried, '[]'::jsonb)) o
   WHERE p_accounts IS NULL OR public.tfai_uuid(o.value ->> 0) = ANY (p_accounts);
END
$fn$;
-- the accounts whose opening balance nobody told the books, and those of the earlier books that belong to no account
CREATE FUNCTION public.tfai_rpt_unknown(p_company uuid, p_day date) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT left(string_agg(DISTINCT o.value ->> 1, ', '), 400) FROM public.tfai_rpt_base(p_company, p_day) b CROSS JOIN LATERAL jsonb_array_elements(b.carried) o WHERE o.value -> 2 = 'null'::jsonb OR o.value -> 0 = 'null'::jsonb
$fn$;

-- ---- the papers and the people behind the entries
-- invoices and bills: whose they are, their number and the day they are due. `opening`: a paper that came with the change to own books
CREATE FUNCTION public.tfai_rpt_papers(p_company uuid) RETURNS TABLE (entry_no bigint, side text, party_id uuid, number text, day date, due date, opening boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT b.entry_no, b.side, b.party_id, public.tfai_bill_number(b.no, b.number), coalesce(public.tfai_iso_date(b.content #>> '{opening,first}'), b.day), coalesce(b.due, b.day), b.content ? 'opening' FROM public.tfai_bill_now(p_company) b WHERE b.state = 'POSTED' AND b.kind = 'BILL'
  UNION ALL
  SELECT (e.data ->> 'entry_no')::bigint, 'INCOME', v.customer_id, e.number, v.doc_date, coalesce(v.end_date, v.doc_date), false
    FROM public.tfai_sale_document d JOIN public.tfai_sale_event e ON e.company_id = d.company_id AND e.document_id = d.id AND e.event = 'ISSUED'
    CROSS JOIN LATERAL (SELECT z.customer_id, z.doc_date, z.end_date FROM public.tfai_sale_version z WHERE z.company_id = d.company_id AND z.document_id = d.id ORDER BY z.version_no DESC LIMIT 1) v
   WHERE d.company_id = p_company AND d.kind = 'INVOICE' AND e.data ? 'entry_no'
$fn$;
-- the customer or supplier of an entry
CREATE FUNCTION public.tfai_rpt_whose(p_company uuid) RETURNS TABLE (entry_no bigint, party_id uuid) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x.entry_no, min(x.party_id::text)::uuid FROM (
    SELECT b.entry_no, b.party_id FROM public.tfai_bill_now(p_company) b WHERE b.state = 'POSTED'
    UNION ALL SELECT s.entry_no, s.party_id FROM public.tfai_settle_now(p_company) s WHERE s.state = 'POSTED'
    UNION ALL SELECT k.entry_no, k.party_id FROM public.tfai_booking_now(p_company) k WHERE k.state = 'POSTED' AND k.party_id IS NOT NULL
    UNION ALL SELECT (e.data ->> 'entry_no')::bigint, v.customer_id FROM public.tfai_sale_document d JOIN public.tfai_sale_event e ON e.company_id = d.company_id AND e.document_id = d.id AND e.event = 'ISSUED'
        CROSS JOIN LATERAL (SELECT z.customer_id FROM public.tfai_sale_version z WHERE z.company_id = d.company_id AND z.document_id = d.id ORDER BY z.version_no DESC LIMIT 1) v WHERE d.company_id = p_company AND e.data ? 'entry_no') x
   WHERE x.entry_no IS NOT NULL GROUP BY 1
$fn$;
-- the key of a customer or supplier in a report: the record, found by the paper or by its name; else the name as it was written; NONE without a name
CREATE FUNCTION public.tfai_rpt_party(p_company uuid, p_side text) RETURNS TABLE (name_key text, id uuid, name text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (lower(t.name)) lower(t.name), t.id, t.name FROM public.tfai_trade_now(p_company, CASE p_side WHEN 'INCOME' THEN 'CUSTOMER' ELSE 'SUPPLIER' END) t ORDER BY lower(t.name), t.state = 'ACTIVE' DESC, t.id
$fn$;

-- ---- the table
-- The rows of a report get their figures. A row: {k key, m mark (H heading, S subtotal, T total), c texts of the columns without a figure, s sign or {column: sign}, on the columns that count, now no figures of the earlier period, z leave the row out when all its figures are nil, …}. A place without any movement stays empty, in a sum it is nil. A column: {title, type, col which figures,
-- then true for the earlier period, diff true for the change since then, pct the key whose figure is a hundred percent}. `m`: {key: {column: [now, then]}}. A figure is looked up, never typed
CREATE FUNCTION public.tfai_rpt_sign(p_sign jsonb, p_col text) RETURNS int LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE jsonb_typeof(p_sign) WHEN 'number' THEN p_sign::text::int WHEN 'object' THEN coalesce((p_sign ->> p_col)::int, 1) ELSE 1 END
$fn$;
CREATE FUNCTION public.tfai_rpt_table(p_name text, p_cols jsonb, p_rows jsonb, m jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH c AS MATERIALIZED (SELECT x.value AS c, x.n, count(*) FILTER (WHERE NOT x.value ? 'col') OVER (ORDER BY x.n) AS t, x.value ->> 'col' AS col, CASE WHEN x.value ? 'then' THEN '1' ELSE '0' END AS w FROM jsonb_array_elements(p_cols) WITH ORDINALITY x (value, n)),
  v AS (
    SELECT r.n AS row_no, r.value AS r, c.n, c.c, c.col,
           CASE WHEN c.col IS NULL OR NOT r.value ? 'k' OR (r.value ? 'on' AND NOT r.value -> 'on' ? c.col) OR (r.value ? 'now' AND (c.c ? 'then' OR c.c ? 'diff')) OR (NOT r.value ? 'm' AND m #> ARRAY[r.value ->> 'k', c.col] IS NULL) THEN NULL
                WHEN c.c ? 'pct' THEN round(100.0 * coalesce((m #>> ARRAY[r.value ->> 'k', c.col, c.w])::numeric, 0) * public.tfai_rpt_sign(r.value -> 's', c.col) / nullif(-(m #>> ARRAY[c.c ->> 'pct', c.col, c.w])::numeric, 0), 1)
                ELSE (coalesce((m #>> ARRAY[r.value ->> 'k', c.col, c.w])::numeric, 0) - CASE WHEN c.c ? 'diff' THEN coalesce((m #>> ARRAY[r.value ->> 'k', c.col, '1'])::numeric, 0) ELSE 0 END) * public.tfai_rpt_sign(r.value -> 's', c.col) END AS figure,
           CASE WHEN c.col IS NULL THEN r.value -> 'c' -> (c.t - 1)::int END AS text
      FROM jsonb_array_elements(p_rows) WITH ORDINALITY r (value, n) CROSS JOIN c),
  q AS (SELECT v.row_no, v.r, jsonb_agg(CASE WHEN v.col IS NULL THEN coalesce(v.text, 'null'::jsonb) WHEN v.figure IS NULL THEN 'null'::jsonb WHEN v.c ? 'pct' THEN to_jsonb(v.figure::text) ELSE to_jsonb(v.figure::bigint) END ORDER BY v.n) AS cells,
               coalesce(bool_or(v.figure <> 0 AND NOT v.c ? 'pct'), false) AS some FROM v GROUP BY v.row_no, v.r)
  SELECT jsonb_build_object('name', p_name, 'columns', p_cols, 'rows', coalesce(jsonb_agg((q.r - 'z') || jsonb_build_object('c', q.cells) ORDER BY q.row_no) FILTER (WHERE q.some OR NOT q.r ? 'z'), '[]'::jsonb)) FROM q
$fn$;
-- the columns of a table. With an earlier period every column marked `cmp` stands a second time with its figures of then; a single one also gets the change
CREATE FUNCTION public.tfai_rpt_cols(o jsonb, p_cols jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH x AS (SELECT z.value - 'cmp' AS c, z.n, z.value ? 'cmp' AS cmp, count(*) FILTER (WHERE z.value ? 'cmp') OVER () AS many FROM jsonb_array_elements(p_cols) WITH ORDINALITY z (value, n))
  SELECT jsonb_agg(q.c ORDER BY q.w, q.n) FROM (
    SELECT 0 AS w, x.n, x.c FROM x WHERE NOT x.c ? 'pct'
    UNION ALL SELECT 1, x.n, x.c || jsonb_build_object('then', true, 'title', (o ->> 'then_says') || CASE WHEN x.many > 1 THEN ', ' || lower(left(x.c ->> 'title', 1)) || substr(x.c ->> 'title', 2) ELSE '' END) FROM x WHERE x.cmp AND o ? 'then_from'
    UNION ALL SELECT 2, x.n, x.c || '{"diff": true, "title": "Net change"}' FROM x WHERE x.cmp AND x.many = 1 AND o ? 'then_from'
    UNION ALL SELECT 3, x.n, x.c FROM x WHERE x.c ? 'pct') q
$fn$;
-- one row; its text stands in the last column of texts before the figures, p_more wins
CREATE FUNCTION public.tfai_rpt_row(p_mark text, p_key text, p_says text, p_sign int DEFAULT 1, p_more jsonb DEFAULT '{}') RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('m', p_mark, 'k', p_key, 's', p_sign)) || jsonb_build_object('c', jsonb_build_array(NULL, p_says)) || p_more)
$fn$;
-- a check inside a report: two amounts that must be equal, and the names of both
CREATE FUNCTION public.tfai_rpt_check(p_says text, p_one text, a bigint, p_other text, b bigint) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_array(jsonb_build_object('says', p_says, 'ok', coalesce(a, 0) = coalesce(b, 0), 'one', p_one, 'a', coalesce(a, 0), 'other', p_other, 'b', coalesce(b, 0)))
$fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_rpt_(own|paid|lines|accounts|part|flow|base|balance|unknown|papers|whose|party|sign|table|cols|row|check)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
