-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the thirteen reports of the books (R-270, R-271). Each report names its movements with the rows and columns they are added up in; the figures of a page, of a file and of a figure that is pressed are sums of the same movements.
-- `o` is what was asked: {report, from, to, basis, view, tag, accounts, then_from, then_to, then_says, chart, wave}; `chart`: the day whose CRA codes sort the accounts, so that an earlier period stands in the same rows. An amount is debit less credit; the sign of a row turns it into the amount that a reader expects.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- the movements of each report
-- profit and loss. REST: everything that is not income or cost, for the check. `wave`: an earlier period that was kept in another program, read from its ledger
CREATE FUNCTION public.tfai_rpt_profit(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.*, public.tfai_rpt_part(x.grp, x.code, x.money) AS part FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x)
  SELECT CASE WHEN a.grp NOT IN ('INCOME', 'EXPENSE') THEN ARRAY['REST'] ELSE ARRAY['A:' || a.id, a.part, 'PROFIT'] || CASE WHEN a.part IN ('INCOME', 'SOLD') THEN ARRAY['GROSS', 'BEFORE'] WHEN a.part = 'COSTS' THEN ARRAY['BEFORE'] ELSE '{}'::text[] END END,
         ARRAY['v'], l.amount, l.day, l.says, l.party, l.entry_no, l.ref
    FROM (SELECT x.day, x.account_id, x.amount, x.says, x.party, x.tag, x.entry_no, x.ref FROM public.tfai_rpt_lines(p_company, (o ->> 'from')::date, (o ->> 'to')::date, o ->> 'basis') x WHERE NOT o ? 'wave'
          UNION ALL SELECT r.entry_date, r.account_id, r.debit - r.credit, r.description, r.party, NULL, NULL, r.evidence FROM public.tfai_book_row(p_company, (o ->> 'from')::date, (o ->> 'to')::date) r WHERE o ? 'wave') l
    JOIN a ON a.id = l.account_id WHERE NOT o ? 'tag' OR (lower(l.tag) = lower(o ->> 'tag') AND a.grp IN ('INCOME', 'EXPENSE'))
$fn$;

-- balance sheet. GST/HST and other taxes that stand in favour of the company are an asset (17.20); the profit of the year has a line of its own
CREATE FUNCTION public.tfai_rpt_sheet(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.*, public.tfai_rpt_part(x.grp, x.code, x.money) AS part FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x),
  b AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_balance(p_company, (o ->> 'to')::date, (o ->> 'to')::date, o ->> 'basis') x WHERE x.amount IS NOT NULL),
  t AS MATERIALIZED (SELECT b.account_id, sum(b.amount) AS stands FROM b GROUP BY b.account_id)
  SELECT CASE WHEN a.grp IN ('INCOME', 'EXPENSE') THEN ARRAY['YEAR', 'EQUITY', 'BOTH'] WHEN a.grp = 'LIABILITY' AND a.special = 'TAX' AND t.stands > 0 THEN ARRAY['R:' || a.id, 'CURRENT', 'ASSETS'] WHEN a.grp = 'ASSET' THEN ARRAY['A:' || a.id, a.part, 'ASSETS']
              WHEN a.grp = 'LIABILITY' THEN ARRAY['A:' || a.id, a.part, 'DEBTS', 'BOTH'] ELSE ARRAY['A:' || a.id, 'EQUITY', 'BOTH'] END,
         ARRAY['v'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref
    FROM b JOIN a ON a.id = b.account_id JOIN t ON t.account_id = b.account_id
$fn$;

-- cash flow: the other side of every entry that moved money. An invoice or bill that was paid shows what it was for, whichever way the other reports are made; a transfer between own accounts has no other side
CREATE FUNCTION public.tfai_rpt_cash(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.*, public.tfai_rpt_flow(x.grp, x.code, x.special, x.purpose) AS flow FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x),
  l AS MATERIALIZED (SELECT x.*, coalesce(x.entry_no::text, x.act) AS no FROM public.tfai_rpt_lines(p_company, (o ->> 'from')::date, (o ->> 'to')::date, 'PAYMENT') x WHERE x.kind <> 'OPENING'),
  e AS MATERIALIZED (SELECT DISTINCT l.no FROM l JOIN a ON a.id = l.account_id AND a.money)
  SELECT CASE WHEN l.act ~ '^YEAR_END[|][^|]*[|]BANK[|]' THEN ARRAY['RATE', 'CHANGE', 'CLOSE'] ELSE ARRAY[a.flow || ':' || a.id, a.flow, 'CHANGE', 'CLOSE'] END, ARRAY['v'], -l.amount, l.day, l.says, l.party, l.entry_no, l.ref
    FROM l JOIN e ON e.no = l.no JOIN a ON a.id = l.account_id AND NOT a.money
  UNION ALL
  SELECT ARRAY['OPEN', 'CLOSE'], ARRAY['v'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM public.tfai_rpt_balance(p_company, (o ->> 'from')::date - 1, (o ->> 'from')::date, 'INVOICE', ARRAY(SELECT a.id FROM a WHERE a.money)) b JOIN a ON a.id = b.account_id AND a.money WHERE b.amount IS NOT NULL
  UNION ALL
  SELECT ARRAY['MONEY'], ARRAY['v'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM public.tfai_rpt_balance(p_company, (o ->> 'to')::date, (o ->> 'to')::date, 'INVOICE', ARRAY(SELECT a.id FROM a WHERE a.money)) b JOIN a ON a.id = b.account_id AND a.money WHERE b.amount IS NOT NULL
$fn$;

-- what each invoice, bill or taxed booking was before its tax: which accounts hold the amount, and the share of it that each tax was charged on
CREATE FUNCTION public.tfai_rpt_taxed(p_company uuid) RETURNS TABLE (entry_no bigint, sale boolean, codes jsonb, accounts uuid[]) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (e.data ->> 'entry_no')::bigint, true, (SELECT jsonb_object_agg(t.code, t.part) FROM (SELECT z.value ->> 'code' AS code, sum((z.value ->> 'base')::numeric) / nullif((v.figures ->> 'subtotal')::numeric - coalesce((v.figures ->> 'discount')::numeric, 0), 0) AS part FROM jsonb_array_elements(v.figures -> 'taxes') z GROUP BY 1) t WHERE t.part IS NOT NULL), NULL::uuid[]
    FROM public.tfai_sale_document d JOIN public.tfai_sale_event e ON e.company_id = d.company_id AND e.document_id = d.id AND e.event = 'ISSUED'
    CROSS JOIN LATERAL (SELECT z.figures FROM public.tfai_sale_version z WHERE z.company_id = d.company_id AND z.document_id = d.id ORDER BY z.version_no DESC LIMIT 1) v
   WHERE d.company_id = p_company AND d.kind IN ('INVOICE', 'CREDIT_NOTE') AND e.data ? 'entry_no'
  UNION ALL
  SELECT b.entry_no, b.side = 'INCOME', CASE WHEN coalesce((b.figures ->> 'hst')::bigint, 0) <> 0 THEN jsonb_build_object(CASE WHEN b.side = 'INCOME' THEN 'HST' WHEN b.figures ? 'hst_waits' THEN 'ITC_WAITS' ELSE 'ITC' END,
           coalesce((SELECT sum((z.value ->> 'amount')::numeric) FILTER (WHERE coalesce(z.value ->> 'hst', 'YES') = 'YES') / nullif(sum((z.value ->> 'amount')::numeric), 0) FROM jsonb_array_elements(b.content -> 'lines') z), 1)) END,
         (SELECT array_agg(DISTINCT (z.value ->> 'account')::uuid) FROM jsonb_array_elements(b.figures -> 'lines') z)
    FROM public.tfai_bill_now(p_company) b WHERE b.state = 'POSTED' AND NOT b.content ? 'opening'
  UNION ALL
  SELECT k.entry_no, false, jsonb_build_object('ITC_WAITS', (SELECT sum((z.value ->> 'cad')::numeric) FILTER (WHERE (z.value ->> 'tax')::numeric <> 0) / nullif(sum((z.value ->> 'cad')::numeric), 0) FROM jsonb_array_elements(k.figures -> 'lines') z)),
         (SELECT array_agg(DISTINCT (z.value ->> 'account')::uuid) FROM jsonb_array_elements(k.figures -> 'lines') z)
    FROM public.tfai_booking_now(p_company) k WHERE k.state = 'POSTED' AND k.kind IN ('OUT', 'PRIVATE') AND coalesce((k.figures ->> 'hst')::bigint, 0) <> 0
  UNION ALL
  -- money received without an invoice: the parts that a person marked as a sale, also those without a tax, as in the GST/HST draft (tfai_booking_sales). NOT_SALE: the share of the same accounts that is no sale
  SELECT k.entry_no, true, jsonb_strip_nulls(jsonb_build_object('HST', p.taxed / nullif(p.whole, 0), 'NOT_SALE', p.other / nullif(p.whole, 0))), p.accounts
    FROM public.tfai_booking_now(p_company) k CROSS JOIN LATERAL (
         SELECT sum(y.cad) FILTER (WHERE y.sale AND y.tax <> 0) AS taxed, sum(y.cad) FILTER (WHERE NOT y.sale) AS other, sum(y.cad) AS whole, array_agg(DISTINCT y.account) AS accounts
           FROM (SELECT (f.value ->> 'account')::uuid AS account, (f.value ->> 'cad')::numeric AS cad, (f.value ->> 'tax')::numeric AS tax, z.value ? 'tax' AS sale, bool_or(z.value ? 'tax') OVER (PARTITION BY f.value ->> 'account') AS counts
                   FROM jsonb_array_elements(k.content -> 'parts') WITH ORDINALITY z (value, n) JOIN jsonb_array_elements(k.figures -> 'lines') WITH ORDINALITY f (value, n) ON f.n = z.n) y WHERE y.counts) p
   WHERE k.state = 'POSTED' AND k.kind = 'IN' AND p.accounts IS NOT NULL
$fn$;
-- the accounts that hold GST/HST, and the one that holds other taxes on sales
CREATE FUNCTION public.tfai_rpt_taxes(p_company uuid) RETURNS TABLE (id uuid, other boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.id, false FROM public.tfai_chart_account a WHERE a.company_id = p_company AND (a.purpose = 'HST' OR (a.purpose IS NULL AND a.special = 'TAX' AND (a.gifi_code = '1483' OR (a.name ~* '\m(gst|hst)\M' AND a.name !~* 'payroll'))))
  UNION ALL SELECT a.id, true FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.purpose = 'OTHER_TAX'
$fn$;
-- sales tax. The amount before a tax is the share of the invoice that the tax was charged on, counted over all its payments, so that the parts add up to the invoice
CREATE FUNCTION public.tfai_rpt_tax(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.id, x.grp, x.purpose, x.money, t.other, t.id IS NOT NULL AS tax FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x LEFT JOIN public.tfai_rpt_taxes(p_company) t ON t.id = x.id),
  l AS MATERIALIZED (SELECT x.*, coalesce(x.entry_no::text, x.act) AS no FROM public.tfai_rpt_lines(p_company, CASE o ->> 'basis' WHEN 'PAYMENT' THEN date '1900-01-01' ELSE (o ->> 'from')::date END, (o ->> 'to')::date, o ->> 'basis') x),
  e AS MATERIALIZED (SELECT DISTINCT l.no FROM l JOIN a ON a.id = l.account_id AND a.money),
  n AS (SELECT t.sale, t.codes, l.doc_no, l.entry_no, l.day, min(l.party) AS party, min(l.says) AS says, sum(l.amount) AS net FROM l JOIN public.tfai_rpt_taxed(p_company) t ON t.entry_no = l.doc_no JOIN a ON a.id = l.account_id
         WHERE l.tax_code IS NULL AND CASE WHEN t.accounts IS NULL THEN a.grp = 'INCOME' AND a.purpose IS DISTINCT FROM 'EXCHANGE' ELSE l.account_id = ANY (t.accounts) END GROUP BY 1, 2, 3, 4, 5),
  c AS (SELECT n.*, sum(n.net) OVER (PARTITION BY n.doc_no ORDER BY n.day, n.entry_no) AS so_far FROM n),
  s AS (SELECT c.sale, c.doc_no, c.entry_no, c.day, c.party, c.says, z.key AS code, round(c.so_far * z.value::numeric) - round((c.so_far - c.net) * z.value::numeric) AS base FROM c CROSS JOIN LATERAL jsonb_each_text(c.codes) z WHERE jsonb_typeof(c.codes) = 'object' AND z.value IS NOT NULL)
  SELECT CASE WHEN s.code ~ '^(GST|HST)' THEN ARRAY['S:' || s.code, 'SALES'] WHEN s.code = 'ITC' THEN ARRAY['ITC'] WHEN s.code = 'ITC_WAITS' THEN ARRAY['WAITS'] ELSE ARRAY['T:' || s.code] END, ARRAY['base'], s.base::bigint, s.day, s.says, s.party, s.entry_no, NULL::jsonb FROM s WHERE s.day >= (o ->> 'from')::date AND s.base <> 0 AND s.code <> 'NOT_SALE'
  UNION ALL
  SELECT ARRAY['NONE', 'SALES'], ARRAY['base'], q.rest::bigint, q.day, q.says, q.party, q.entry_no, NULL
    FROM (SELECT c.day, c.says, c.party, c.entry_no, c.net - coalesce((SELECT sum(s.base) FROM s WHERE s.doc_no = c.doc_no AND s.entry_no = c.entry_no AND s.day = c.day AND s.code ~ '^(GST|HST|NOT_SALE)'), 0) AS rest FROM c WHERE c.sale AND c.day >= (o ->> 'from')::date) q WHERE q.rest <> 0
  UNION ALL
  SELECT CASE WHEN a.other THEN CASE WHEN l.tax_code IS NOT NULL THEN ARRAY['T:' || l.tax_code, 'TCLOSE'] WHEN l.doc_no IN (SELECT t.entry_no FROM public.tfai_rpt_taxed(p_company) t) THEN ARRAY['TBUY', 'TCLOSE'] ELSE ARRAY['TMOVE', 'TCLOSE'] END
              WHEN l.tax_code ~ '^(GST|HST)' THEN ARRAY['S:' || l.tax_code, 'SALES', 'NET', 'CLOSE'] WHEN l.tax_code = 'ITC' THEN ARRAY['ITC', 'NET', 'CLOSE'] WHEN l.tax_code = 'ITC_WAITS' THEN ARRAY['WAITS', 'CLOSE']
              WHEN l.tax_code = 'BAD_DEBT' THEN ARRAY[CASE WHEN l.amount > 0 THEN 'OFF' ELSE 'BACK' END, 'NET', 'CLOSE'] WHEN l.tax_code = 'QUICK_METHOD' THEN ARRAY['QUICK', 'CLOSE'] WHEN l.no IN (SELECT e.no FROM e) THEN ARRAY['PAID', 'CLOSE'] ELSE ARRAY['OTHER', 'CLOSE'] END,
         ARRAY['tax'], l.amount, l.day, l.says, l.party, l.entry_no, l.ref
    FROM l JOIN a ON a.id = l.account_id AND a.tax WHERE l.kind <> 'OPENING' AND l.day >= (o ->> 'from')::date
  UNION ALL
  SELECT CASE WHEN a.other THEN ARRAY['TOPEN', 'TCLOSE'] ELSE ARRAY['OPEN', 'CLOSE'] END, ARRAY['tax'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref
    FROM public.tfai_rpt_balance(p_company, (o ->> 'from')::date - 1, (o ->> 'from')::date, o ->> 'basis', ARRAY(SELECT a.id FROM a WHERE a.tax)) b JOIN a ON a.id = b.account_id AND a.tax WHERE b.amount IS NOT NULL
$fn$;

-- tax lines: the balances of the last day under the codes of Schedule 100, income and costs of the period under those of Schedule 125
CREATE FUNCTION public.tfai_rpt_gifi(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.*, public.tfai_tax_side(x.code, x.grp) AS side FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x),
  l AS (SELECT b.account_id, b.amount, b.day, b.says, b.party, b.entry_no, b.ref, false AS flow FROM public.tfai_rpt_balance(p_company, (o ->> 'to')::date, (o ->> 'to')::date, o ->> 'basis') b WHERE b.amount IS NOT NULL
        UNION ALL SELECT x.account_id, x.amount, x.day, x.says, x.party, x.entry_no, x.ref, true FROM public.tfai_rpt_lines(p_company, (o ->> 'from')::date, (o ->> 'to')::date, o ->> 'basis') x)
  SELECT CASE WHEN a.code IS NOT NULL THEN ARRAY['A:' || a.id, 'C:' || a.code, a.side] WHEN a.left_out THEN ARRAY['A:' || a.id, 'OUT'] ELSE ARRAY['A:' || a.id, 'WITHOUT'] END, ARRAY['v'], l.amount, l.day, l.says, l.party, l.entry_no, l.ref
    FROM l JOIN a ON a.id = l.account_id AND (a.grp IN ('INCOME', 'EXPENSE')) = l.flow
$fn$;

-- income by customer. What was paid is what the reports by payment count of the same invoices up to the last day
CREATE FUNCTION public.tfai_rpt_income(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.id FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x WHERE x.grp = 'INCOME'),
  w AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_whose(p_company) x), t AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_party(p_company, 'INCOME') x),
  l AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_own(p_company, (o ->> 'from')::date, (o ->> 'to')::date) x JOIN a ON a.id = x.account_id WHERE o ->> 'basis' = 'INVOICE' AND (NOT o ? 'tag' OR lower(x.tag) = lower(o ->> 'tag'))),
  p AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_paid(p_company, (o ->> 'from')::date, (o ->> 'to')::date) x JOIN a ON a.id = x.account_id WHERE (NOT o ? 'tag' OR lower(x.tag) = lower(o ->> 'tag')) AND (o ->> 'basis' = 'PAYMENT' OR x.doc_no IS NULL OR x.doc_no IN (SELECT l.doc_no FROM l))),
  q AS (SELECT l.*, CASE WHEN l.doc_no IS NULL THEN ARRAY['v'] ELSE ARRAY['v', 'open'] END AS cols FROM l
        UNION ALL SELECT p.*, CASE o ->> 'basis' WHEN 'PAYMENT' THEN ARRAY['v'] ELSE ARRAY['paid'] END FROM p
        UNION ALL SELECT p.day, p.account_id, -p.amount, p.says, p.party, p.tag, p.tax_code, p.currency, p.foreign_minor, p.entry_no, p.line_no, p.kind, p.act, p.ref, p.doc_no, ARRAY['open'] FROM p WHERE o ->> 'basis' = 'INVOICE' AND p.doc_no IS NOT NULL)
  SELECT ARRAY[coalesce('P:' || w.party_id, 'P:' || t.id, 'N:' || q.party, 'NONE'), 'ALL'], q.cols, q.amount, q.day, q.says, q.party, q.entry_no, q.ref FROM q LEFT JOIN w ON w.entry_no = q.doc_no LEFT JOIN t ON t.name_key = lower(q.party)
$fn$;

-- purchases by supplier: what a bill was for, and what was paid without one
CREATE FUNCTION public.tfai_rpt_bought(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.id FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x WHERE x.grp = 'EXPENSE'),
  b AS MATERIALIZED (SELECT DISTINCT x.entry_no, (z.value ->> 'account')::uuid AS account_id FROM public.tfai_bill_now(p_company) x CROSS JOIN LATERAL jsonb_array_elements(x.figures -> 'lines') z WHERE x.state = 'POSTED' AND x.side = 'EXPENSE' AND NOT x.content ? 'opening'),
  w AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_whose(p_company) x), t AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_party(p_company, 'EXPENSE') x),
  l AS MATERIALIZED (SELECT x.*, b.entry_no IS NOT NULL AS bill FROM public.tfai_rpt_own(p_company, (o ->> 'from')::date, (o ->> 'to')::date) x LEFT JOIN b ON b.entry_no = x.doc_no AND b.account_id = x.account_id LEFT JOIN a ON a.id = x.account_id
                      WHERE o ->> 'basis' = 'INVOICE' AND x.tax_code IS NULL AND (b.entry_no IS NOT NULL OR (x.kind = 'COST' AND a.id IS NOT NULL)) AND (NOT o ? 'tag' OR lower(x.tag) = lower(o ->> 'tag'))),
  p AS MATERIALIZED (SELECT x.*, b.entry_no IS NOT NULL AS bill FROM public.tfai_rpt_paid(p_company, (o ->> 'from')::date, (o ->> 'to')::date) x LEFT JOIN b ON b.entry_no = x.doc_no AND b.account_id = x.account_id LEFT JOIN a ON a.id = x.account_id
                      WHERE x.tax_code IS NULL AND (b.entry_no IS NOT NULL OR (x.kind = 'COST' AND a.id IS NOT NULL)) AND (NOT o ? 'tag' OR lower(x.tag) = lower(o ->> 'tag')) AND (o ->> 'basis' = 'PAYMENT' OR x.doc_no IN (SELECT l.doc_no FROM l))),
  q AS (SELECT l.*, ARRAY[CASE WHEN l.bill THEN 'bill' ELSE 'other' END, 'v', 'open'] AS cols FROM l
        UNION ALL SELECT p.*, CASE o ->> 'basis' WHEN 'PAYMENT' THEN ARRAY[CASE WHEN p.bill THEN 'bill' ELSE 'other' END, 'v'] ELSE ARRAY['paid'] END FROM p
        UNION ALL SELECT p.day, p.account_id, -p.amount, p.says, p.party, p.tag, p.tax_code, p.currency, p.foreign_minor, p.entry_no, p.line_no, p.kind, p.act, p.ref, p.doc_no, p.bill, ARRAY['open'] FROM p WHERE o ->> 'basis' = 'INVOICE')
  SELECT ARRAY[coalesce('P:' || w.party_id, 'P:' || t.id, 'N:' || q.party, 'NONE'), 'ALL'], q.cols, q.amount, q.day, q.says, q.party, q.entry_no, q.ref FROM q LEFT JOIN w ON w.entry_no = q.doc_no LEFT JOIN t ON t.name_key = lower(q.party)
$fn$;

-- what is open on a day, by the days since it was due: not due, 1 to 30, 31 to 60, 61 to 90, more. BOOK: the balance of the account, for the check
CREATE FUNCTION public.tfai_rpt_aged(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH g AS MATERIALIZED (SELECT (o ->> 'to')::date AS d, CASE o ->> 'report' WHEN 'AR_AGING' THEN 'INCOME' ELSE 'EXPENSE' END AS side, CASE o ->> 'report' WHEN 'AR_AGING' THEN 'RECEIVABLE' ELSE 'PAYABLE' END AS special, CASE o ->> 'report' WHEN 'AR_AGING' THEN 1 ELSE -1 END AS s),
  c AS MATERIALIZED (SELECT a.id FROM public.tfai_chart_account a CROSS JOIN g WHERE a.company_id = p_company AND a.special = g.special),
  b AS MATERIALIZED (SELECT x.* FROM g CROSS JOIN LATERAL public.tfai_rpt_balance(p_company, g.d, g.d, 'INVOICE', ARRAY(SELECT c.id FROM c)) x JOIN c ON c.id = x.account_id WHERE x.amount IS NOT NULL),
  t AS MATERIALIZED (SELECT b.entry_no, sum(b.amount) AS amount FROM b WHERE b.entry_no IS NOT NULL GROUP BY b.entry_no),
  r AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_papers(p_company) x JOIN g ON g.side = x.side),
  k AS MATERIALIZED (SELECT x.* FROM public.tfai_book_links(p_company, NULL) x WHERE x.kind IN ('PAYMENT', 'CREDIT_NOTE', 'WRITE_OFF')),
  e AS MATERIALIZED (SELECT x.entry_no, x.entry_date, x.description, x.total_minor FROM public.tfai_entry x CROSS JOIN g WHERE x.company_id = p_company AND x.entry_no IN (SELECT r.entry_no FROM r UNION ALL SELECT k.entry_no FROM k) AND x.state = 'POSTED' AND x.entry_date <= g.d AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = x.company_id AND n.entry_no = x.entry_no AND n.version_no > x.version_no)),
  p AS MATERIALIZED (SELECT x.entry_no, x.opening, e.entry_date, e.description, ARRAY['D:' || x.entry_no, 'P:' || x.party_id, 'ALL'] AS keys, CASE WHEN g.d <= x.due THEN 'b0' WHEN g.d - x.due <= 30 THEN 'b1' WHEN g.d - x.due <= 60 THEN 'b2' WHEN g.d - x.due <= 90 THEN 'b3' ELSE 'b4' END AS bucket,
                            CASE WHEN x.opening THEN g.s * e.total_minor ELSE coalesce(t.amount, 0) END::bigint AS amount
                       FROM r x CROSS JOIN g JOIN e ON e.entry_no = x.entry_no LEFT JOIN t ON t.entry_no = x.entry_no),
  z AS MATERIALIZED (SELECT x.entry_no, x.target_no, x.day, e.entry_date, e.description, x.cad FROM k x JOIN e ON e.entry_no = x.entry_no)
  SELECT p.keys, ARRAY[p.bucket, 'all'], p.amount, p.entry_date, p.description, NULL::text, p.entry_no, NULL::jsonb FROM p
  UNION ALL SELECT p.keys, ARRAY[p.bucket, 'all'], -g.s * z.cad, z.day, z.description, NULL, z.entry_no, NULL FROM z JOIN p ON p.entry_no = z.target_no CROSS JOIN g WHERE z.day <= g.d
  UNION ALL SELECT ARRAY['AHEAD', 'ALL'], ARRAY['all'], -g.s * z.cad, z.entry_date, z.description, NULL, z.entry_no, NULL FROM z CROSS JOIN g WHERE z.day > g.d AND z.target_no IN (SELECT r.entry_no FROM r)
  UNION ALL SELECT ARRAY['RATE', 'ALL'], ARRAY['all'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM b JOIN public.tfai_book_act t ON t.company_id = p_company AND t.entry_no = b.entry_no AND t.act = 'YEAR_END' AND t.key ~ '^[^|]*[|](RECEIVABLE|PAYABLE)[|]'
  UNION ALL SELECT ARRAY['REST', 'ALL'], ARRAY['all'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM b WHERE b.opens
  UNION ALL SELECT ARRAY['REST', 'ALL'], ARRAY['all'], -p.amount, p.entry_date, p.description, NULL, p.entry_no, NULL FROM p WHERE p.opening
  UNION ALL SELECT ARRAY['BOOK'], ARRAY['all'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM b
$fn$;

-- the credit of each customer: what was there, what came in, what was used and what was paid back
CREATE FUNCTION public.tfai_rpt_credit(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.id FROM public.tfai_book_deposits(p_company) x (id)), w AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_whose(p_company) x), t AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_party(p_company, 'INCOME') x),
  q AS (SELECT ARRAY['open', 'close'] AS cols, b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM public.tfai_rpt_balance(p_company, (o ->> 'from')::date - 1, (o ->> 'from')::date, 'INVOICE', ARRAY(SELECT a.id FROM a)) b JOIN a ON a.id = b.account_id WHERE b.amount IS NOT NULL
        UNION ALL SELECT ARRAY[CASE WHEN l.kind = 'CREDIT_NOTE' THEN 'notes' WHEN l.kind = 'REFUND' THEN 'back' WHEN l.amount < 0 THEN 'ahead' ELSE 'used' END, 'close'], l.amount, l.day, l.says, l.party, l.entry_no, l.ref
                    FROM public.tfai_rpt_own(p_company, (o ->> 'from')::date, (o ->> 'to')::date, ARRAY(SELECT a.id FROM a)) l JOIN a ON a.id = l.account_id WHERE l.kind <> 'OPENING')
  SELECT ARRAY[coalesce('P:' || w.party_id, 'P:' || t.id, 'N:' || q.party, 'NONE'), 'ALL'], q.cols, q.amount, q.day, q.says, q.party, q.entry_no, q.ref FROM q LEFT JOIN w ON w.entry_no = q.entry_no LEFT JOIN t ON t.name_key = lower(q.party)
  UNION ALL SELECT ARRAY['BOOK'], ARRAY['close'], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM public.tfai_rpt_balance(p_company, (o ->> 'to')::date, (o ->> 'to')::date, 'INVOICE', ARRAY(SELECT a.id FROM a)) b JOIN a ON a.id = b.account_id WHERE b.amount IS NOT NULL
$fn$;

-- the balance of each account before the period and what the period moved. `foreign`: the same in the currency of the account, where it has one
CREATE FUNCTION public.tfai_rpt_moves(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.id, x.currency, 10::numeric ^ (2 - coalesce((SELECT c.exponent FROM public.tfai_currency c WHERE c.code = x.currency), 2)) AS cents FROM public.tfai_rpt_accounts(p_company, coalesce(o ->> 'chart', o ->> 'to')::date) x),
  q AS MATERIALIZED (SELECT b.account_id, ARRAY['open', 'close'] AS cols, b.amount, b.day, b.says, b.party, b.entry_no, b.ref, b.currency, b.foreign_minor FROM public.tfai_rpt_balance(p_company, (o ->> 'from')::date - 1, (o ->> 'from')::date, o ->> 'basis') b WHERE b.amount IS NOT NULL AND NOT o ? 'tag'
        UNION ALL SELECT l.account_id, ARRAY[CASE WHEN l.amount > 0 THEN 'debit' ELSE 'credit' END, 'change', 'close'], l.amount, l.day, l.says, l.party, l.entry_no, l.ref, l.currency, l.foreign_minor FROM public.tfai_rpt_lines(p_company, (o ->> 'from')::date, (o ->> 'to')::date, o ->> 'basis') l WHERE l.kind <> 'OPENING' AND (NOT o ? 'tag' OR lower(l.tag) = lower(o ->> 'tag')))
  SELECT ARRAY['A:' || a.id, 'ALL'], q.cols, q.amount, q.day, q.says, q.party, q.entry_no, q.ref FROM q JOIN a ON a.id = q.account_id
  UNION ALL SELECT ARRAY['A:' || a.id], ARRAY['foreign'], (q.foreign_minor * a.cents)::bigint, q.day, q.says, q.party, q.entry_no, q.ref FROM q JOIN a ON a.id = q.account_id AND a.currency <> 'CAD' AND q.currency = a.currency
$fn$;

-- the trial balance of a day: every account on the side on which it stands
CREATE FUNCTION public.tfai_rpt_trial(p_company uuid, o jsonb) RETURNS TABLE (keys text[], cols text[], amount bigint, day date, says text, party text, entry_no bigint, ref jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH b AS MATERIALIZED (SELECT x.* FROM public.tfai_rpt_balance(p_company, (o ->> 'to')::date, (o ->> 'to')::date, o ->> 'basis') x WHERE x.amount IS NOT NULL AND x.account_id IS NOT NULL),
  t AS MATERIALIZED (SELECT b.account_id, sum(b.amount) AS stands FROM b GROUP BY b.account_id HAVING sum(b.amount) <> 0)
  SELECT ARRAY['A:' || b.account_id, 'ALL'], ARRAY[CASE WHEN t.stands > 0 THEN 'debit' ELSE 'credit' END], b.amount, b.day, b.says, b.party, b.entry_no, b.ref FROM b JOIN t ON t.account_id = b.account_id
$fn$;

-- ---- the tables
-- the accounts in the order of a report: by CRA code, then by name
CREATE FUNCTION public.tfai_rpt_chart(p_company uuid, p_day date) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'name', x.name, 'names', x.names, 'grp', x.grp, 'code', x.code, 'purpose', x.purpose, 'currency', nullif(x.currency, 'CAD'), 'part', public.tfai_rpt_part(x.grp, x.code, x.money), 'flow', public.tfai_rpt_flow(x.grp, x.code, x.special, x.purpose), 'side', public.tfai_tax_side(x.code, x.grp)))
           ORDER BY array_position(ARRAY['ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE'], x.grp), x.code NULLS LAST, lower(x.name), x.id), '[]'::jsonb) FROM public.tfai_rpt_accounts(p_company, p_day) x
$fn$;
-- the accounts of one part of a report, each a row that is left out when it has no figure. p_field: which word of the account names the part
CREATE FUNCTION public.tfai_rpt_each(a jsonb, m jsonb, p_field text, p_part text, p_prefix text, p_sign int) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('k', p_prefix || (x.value ->> 'id'), 's', p_sign, 'c', jsonb_build_array(x.value -> 'code', x.value -> 'name'), 'n', x.value -> 'names', 'd', true, 'z', true) ORDER BY x.n), '[]'::jsonb)
    FROM jsonb_array_elements(a) WITH ORDINALITY x (value, n) WHERE x.value ->> p_field = p_part AND m ? (p_prefix || (x.value ->> 'id'))
$fn$;
-- the customers or suppliers of a report by name; what belongs to nobody stands at the end
CREATE FUNCTION public.tfai_rpt_people(p_company uuid, m jsonb, p_sign jsonb, p_nobody text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('k', k.key, 's', p_sign, 'c', jsonb_build_array(CASE WHEN k.key = 'NONE' THEN p_nobody ELSE coalesce(t.name, substr(k.key, 3)) END), 'z', true) || CASE WHEN k.key = 'NONE' THEN '{}'::jsonb ELSE '{"d": true}' END ORDER BY k.key = 'NONE', lower(coalesce(t.name, substr(k.key, 3))), k.key), '[]'::jsonb)
    FROM jsonb_object_keys(m) k (key) LEFT JOIN (SELECT x.id, min(x.name) AS name FROM public.tfai_trade_now(p_company, NULL) x GROUP BY x.id) t ON k.key = 'P:' || t.id WHERE k.key ~ '^(P:|N:|NONE$)'
$fn$;

CREATE FUNCTION public.tfai_rpt_make_profit(p_company uuid, o jsonb, a jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_all boolean := o ->> 'view' = 'ALL'; r jsonb := '[]'; cols jsonb := public.tfai_rpt_cols(o, '[{"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "col": "v", "cmp": true}, {"title": "Percent of income", "type": "DECIMAL", "col": "v", "pct": "INCOME"}]');
BEGIN
  IF v_all THEN r := r || public.tfai_rpt_row('H', NULL, 'Income') || public.tfai_rpt_each(a, m, 'part', 'INCOME', 'A:', -1); END IF;
  r := r || public.tfai_rpt_row('S', 'INCOME', 'Income', -1);
  IF v_all AND m ? 'SOLD' THEN r := r || public.tfai_rpt_row('H', NULL, 'Cost of sales') || public.tfai_rpt_each(a, m, 'part', 'SOLD', 'A:', 1); END IF;
  r := r || public.tfai_rpt_row('S', 'SOLD', 'Cost of sales') || public.tfai_rpt_row('S', 'GROSS', 'Gross profit', -1);
  IF v_all THEN r := r || public.tfai_rpt_row('H', NULL, 'Costs') || public.tfai_rpt_each(a, m, 'part', 'COSTS', 'A:', 1); END IF;
  r := r || public.tfai_rpt_row('S', 'COSTS', 'Costs');
  IF m ? 'TAX' THEN r := r || public.tfai_rpt_row('S', 'BEFORE', 'Profit before income tax', -1) || CASE WHEN v_all THEN public.tfai_rpt_each(a, m, 'part', 'TAX', 'A:', 1) ELSE '[]' END || public.tfai_rpt_row('S', 'TAX', 'Income tax'); END IF;
  r := r || public.tfai_rpt_row('T', 'PROFIT', 'Profit', -1);
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Profit and loss', cols, r, m)),
    'checks', CASE WHEN o ? 'tag' THEN '[]' ELSE public.tfai_rpt_check('The profit equals the change of the balance sheet.', 'Profit', -(m #>> '{PROFIT,v,0}')::bigint, 'Change of assets less debts and equity', (m #>> '{REST,v,0}')::bigint) END);
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_sheet(p_company uuid, o jsonb, a jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_all boolean := o ->> 'view' = 'ALL'; r jsonb; x record; cols jsonb := public.tfai_rpt_cols(o, '[{"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "col": "v", "cmp": true}]');
BEGIN
  r := public.tfai_rpt_row('H', NULL, 'Assets');
  FOR x IN SELECT v.* FROM (VALUES (1, 'CASH', 'Cash and bank'), (2, 'CURRENT', 'Other current assets'), (3, 'LONG', 'Long-term assets')) v (n, part, says) WHERE m ? v.part ORDER BY v.n LOOP
    IF v_all THEN r := r || public.tfai_rpt_each(a, m, 'part', x.part, 'A:', 1); END IF;
    IF v_all AND x.part = 'CURRENT' THEN  -- a tax that stands in favour of the company
      r := r || coalesce((SELECT jsonb_agg(CASE WHEN z.value ->> 'purpose' = 'HST' THEN public.tfai_rpt_row(NULL, 'R:' || (z.value ->> 'id'), 'HST refund due', 1, '{"z": true}') -> 0 ELSE jsonb_build_object('k', 'R:' || (z.value ->> 'id'), 's', 1, 'c', jsonb_build_array(z.value -> 'code', z.value -> 'name'), 'n', z.value -> 'names', 'd', true, 'z', true) END ORDER BY z.n)
                            FROM jsonb_array_elements(a) WITH ORDINALITY z (value, n) WHERE m ? ('R:' || (z.value ->> 'id'))), '[]');
    END IF;
    r := r || public.tfai_rpt_row('S', x.part, x.says);
  END LOOP;
  r := r || public.tfai_rpt_row('T', 'ASSETS', 'Assets') || public.tfai_rpt_row('H', NULL, 'Liabilities');
  FOR x IN SELECT v.* FROM (VALUES (1, 'SOON', 'Current liabilities'), (2, 'LATER', 'Long-term liabilities')) v (n, part, says) WHERE m ? v.part ORDER BY v.n LOOP
    r := r || CASE WHEN v_all THEN public.tfai_rpt_each(a, m, 'part', x.part, 'A:', -1) ELSE '[]' END || public.tfai_rpt_row('S', x.part, x.says, -1);
  END LOOP;
  r := r || public.tfai_rpt_row('S', 'DEBTS', 'Liabilities', -1) || public.tfai_rpt_row('H', NULL, 'Equity') || CASE WHEN v_all THEN public.tfai_rpt_each(a, m, 'grp', 'EQUITY', 'A:', -1) ELSE '[]' END
    || public.tfai_rpt_row(NULL, 'YEAR', 'Profit of the year', -1) || public.tfai_rpt_row('S', 'EQUITY', 'Equity', -1) || public.tfai_rpt_row('T', 'BOTH', 'Liabilities and equity', -1);
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Balance sheet', cols, r, m)), 'checks', public.tfai_rpt_check('Both sides are equal.', 'Assets', (m #>> '{ASSETS,v,0}')::bigint, 'Liabilities and equity', -(m #>> '{BOTH,v,0}')::bigint),
    'notes', CASE o ->> 'basis' WHEN 'PAYMENT' THEN jsonb_build_array('By payment: what customers have not paid and what the company has not paid to suppliers is not in this balance sheet.') ELSE '[]' END);
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_cash(p_company uuid, o jsonb, a jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r jsonb; x record; cols jsonb := public.tfai_rpt_cols(o, '[{"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "col": "v", "cmp": true}]');
BEGIN
  r := public.tfai_rpt_row('S', 'OPEN', 'Cash and bank at the beginning');
  FOR x IN SELECT v.* FROM (VALUES (1, 'DAILY', 'Operating activities'), (2, 'INVEST', 'Investing activities'), (3, 'FINANCE', 'Financing activities')) v (n, flow, says) ORDER BY v.n LOOP
    IF o ->> 'view' = 'ALL' AND m ? x.flow THEN r := r || public.tfai_rpt_row('H', NULL, x.says) || public.tfai_rpt_each(a, m, 'flow', x.flow, x.flow || ':', 1); END IF;
    r := r || public.tfai_rpt_row('S', x.flow, x.says);
  END LOOP;
  r := r || public.tfai_rpt_row(NULL, 'RATE', 'Money in other currencies: change of the rate', 1, '{"z": true}') || public.tfai_rpt_row('S', 'CHANGE', 'Net change') || public.tfai_rpt_row('T', 'CLOSE', 'Cash and bank at the end');
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Cash flow', cols, r, m)), 'checks', public.tfai_rpt_check('The closing balance equals the bank and cash accounts.', 'Closing balance', (m #>> '{CLOSE,v,0}')::bigint, 'Bank and cash accounts', (m #>> '{MONEY,v,0}')::bigint),
    'notes', jsonb_build_array('The cash flow counts money when it moves. It is the same by invoice and by payment.'));
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_tax(p_company uuid, o jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r jsonb; c jsonb; n jsonb := '["A tax with a minus is in favour of the company."]'; f jsonb := '[]'; v_from date := o ->> 'from'; v_to date := o ->> 'to'; v_taxes jsonb; v_late boolean;
  cols jsonb := public.tfai_rpt_cols(o, '[{"title": "Tax", "type": "TEXT"}, {"title": "Before tax", "type": "MONEY", "col": "base", "cmp": true}, {"title": "Tax amount", "type": "MONEY", "col": "tax", "cmp": true}]');
BEGIN
  v_taxes := (SELECT jsonb_object_agg(t.code, t.name) FROM public.tfai_sale_taxes(p_company, v_to) t);
  -- a row of one text column: the text stands first
  r := jsonb_build_array(jsonb_build_object('m', 'H', 'c', jsonb_build_array('GST/HST')));
  r := r || coalesce((SELECT jsonb_agg(jsonb_build_object('k', k.key, 's', -1, 'c', jsonb_build_array(CASE substr(k.key, 3) WHEN 'HST' THEN 'Sales with HST' WHEN 'GST_ZERO' THEN 'Zero-rated sales' WHEN 'GST_EXEMPT' THEN 'Exempt sales' ELSE 'Sales with ' || coalesce(v_taxes ->> substr(k.key, 3), substr(k.key, 3)) END), 'z', true) ORDER BY k.key) FROM jsonb_object_keys(m) k (key) WHERE k.key LIKE 'S:%'), '[]')
    || jsonb_build_array(jsonb_build_object('k', 'NONE', 's', -1, 'on', '["base"]'::jsonb, 'c', jsonb_build_array('Sales without tax'), 'z', true), jsonb_build_object('m', 'S', 'k', 'SALES', 's', -1, 'c', jsonb_build_array('Sales')),
         jsonb_build_object('k', 'BACK', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Bad debts paid later'), 'z', true), jsonb_build_object('k', 'ITC', 's', '{"base": 1, "tax": -1}'::jsonb, 'c', jsonb_build_array('Purchases')),
         jsonb_build_object('k', 'OFF', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Bad debts written off'), 'z', true), jsonb_build_object('m', 'S', 'k', 'NET', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Net tax')),
         jsonb_build_object('k', 'WAITS', 's', '{"base": 1, "tax": -1}'::jsonb, 'c', jsonb_build_array('Purchases without a receipt that is enough for the credit'), 'z', true), jsonb_build_object('k', 'QUICK', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Kept under the Quick Method'), 'z', true),
         jsonb_build_object('k', 'PAID', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Paid to or received from the CRA'), 'z', true), jsonb_build_object('k', 'OTHER', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Other entries'), 'z', true),
         jsonb_build_object('m', 'S', 'k', 'OPEN', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Owed at the beginning')), jsonb_build_object('m', 'T', 'k', 'CLOSE', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Owed at the end')));
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(m) k (key) WHERE k.key LIKE 'T%') THEN
    r := r || jsonb_build_array(jsonb_build_object('m', 'H', 'c', jsonb_build_array('Other taxes on sales')))
      || coalesce((SELECT jsonb_agg(jsonb_build_object('k', k.key, 's', -1, 'c', jsonb_build_array(coalesce(v_taxes ->> substr(k.key, 3), substr(k.key, 3))), 'd', true, 'z', true) ORDER BY k.key) FROM jsonb_object_keys(m) k (key) WHERE k.key LIKE 'T:%'), '[]')
      || jsonb_build_array(jsonb_build_object('k', 'TBUY', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Tax on purchases'), 'z', true), jsonb_build_object('k', 'TMOVE', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Other entries'), 'z', true),
           jsonb_build_object('m', 'S', 'k', 'TOPEN', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Owed at the beginning')), jsonb_build_object('m', 'T', 'k', 'TCLOSE', 's', -1, 'on', '["tax"]'::jsonb, 'c', jsonb_build_array('Owed at the end')));
  END IF;
  -- the GST/HST draft of the same period
  IF NOT coalesce((public.tfai_gst_registration(p_company)).registered, false) THEN n := n || '["The company is not registered for GST/HST."]';
  ELSIF o ->> 'basis' = 'PAYMENT' THEN n := n || '["The GST/HST draft counts by invoice. This report is not compared with it."]';
  ELSIF NOT EXISTS (SELECT 1 FROM public.tfai_gst_periods(p_company) g WHERE g.from_date = v_from AND g.to_date = v_to) THEN n := n || '["These days are not a GST/HST period. The report is not compared with the draft."]';
  ELSE
    c := public.tfai_gst_compute(p_company, v_from, v_to, 'REGULAR');
    IF (public.tfai_gst_method_on(p_company, v_from)).method = 'QUICK' THEN n := n || '["The return uses the Quick Method. The report shows the tax that was charged and paid."]'; END IF;
    f := public.tfai_rpt_check('Sales equal line 101 of the GST/HST draft.', 'Sales, in whole dollars', (round(-coalesce((m #>> '{SALES,base,0}')::numeric, 0) / 100) * 100)::bigint, 'Line 101', (c #>> '{lines,101}')::bigint)
      || public.tfai_rpt_check('Tax on sales equals line 103 of the GST/HST draft.', 'Tax on sales', -(m #>> '{SALES,tax,0}')::bigint, 'Line 103', (c #>> '{lines,103}')::bigint)
      || public.tfai_rpt_check('Tax on purchases equals the credits of the GST/HST draft.', 'Tax on purchases', (m #>> '{ITC,tax,0}')::bigint, 'Credits of the draft', (SELECT sum((z.value ->> 'itc')::bigint) FROM jsonb_array_elements(c -> 'credits') z)::bigint);
    v_late := EXISTS (SELECT 1 FROM public.tfai_settle_now(p_company) s WHERE s.state = 'POSTED' AND s.figures ? 'hst_day' AND (s.figures ->> 'hst_day')::date <> s.day AND (s.day BETWEEN v_from AND v_to OR (s.figures ->> 'hst_day')::date BETWEEN v_from AND v_to));
    IF v_late THEN n := n || '["The tax of a bad debt counts in another GST/HST period than its entry."]';
    ELSIF m ? 'OFF' OR m ? 'BACK' OR c ? 'bad_debts' THEN
      f := f || public.tfai_rpt_check('Tax on bad debts equals the GST/HST draft.', 'Bad debts', coalesce((m #>> '{OFF,tax,0}')::bigint, 0) + coalesce((m #>> '{BACK,tax,0}')::bigint, 0), 'Bad debts of the draft', (SELECT sum(CASE z.value ->> 'what' WHEN 'OFF' THEN 1 ELSE -1 END * (z.value ->> 'tax')::bigint) FROM jsonb_array_elements(coalesce(c -> 'bad_debts', '[]')) z)::bigint);
    END IF;
  END IF;
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Sales tax', cols, r, m)), 'checks', f, 'notes', n);
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_gifi(p_company uuid, o jsonb, a jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r jsonb := '[]'; x record; y record; f jsonb := '[]'; n jsonb := '["This list is information and not tax advice."]'; tb jsonb; t jsonb; per public.tfai_fiscal_period := public.tfai_fiscal_period_at(p_company, (o ->> 'to')::date);
  cols jsonb := public.tfai_rpt_cols(o, '[{"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "col": "v", "cmp": true}]');
BEGIN
  FOR x IN SELECT v.* FROM (VALUES (1, 'ASSET', 'Assets (Schedule 100)', 1), (2, 'LIABILITY', 'Liabilities (Schedule 100)', -1), (3, 'EQUITY', 'Equity (Schedule 100)', -1), (4, 'REVENUE', 'Income (Schedule 125)', -1), (5, 'EXPENSE', 'Costs (Schedule 125)', 1),
                            (6, 'FARMING', 'Farming (Schedule 125)', -1), (7, 'TAX', 'Income tax (Schedule 125)', 1), (8, 'UNKNOWN', 'Codes that are not in the list', 1)) v (n, side, says, s) WHERE m ? v.side ORDER BY v.n LOOP
    r := r || public.tfai_rpt_row('H', NULL, x.says);
    FOR y IN SELECT z.value ->> 'code' AS code FROM jsonb_array_elements(a) z WHERE z.value ? 'code' AND z.value ->> 'side' = x.side AND m ? ('C:' || (z.value ->> 'code')) GROUP BY 1 ORDER BY 1 LOOP
      r := r || public.tfai_rpt_row(CASE WHEN o ->> 'view' = 'ALL' THEN 'S' END, 'C:' || y.code, 'Code ' || y.code, x.s, jsonb_build_object('c', jsonb_build_array(y.code, 'Code ' || y.code), 'z', true));
      IF o ->> 'view' = 'ALL' THEN r := r || public.tfai_rpt_each(a, m, 'code', y.code, 'A:', x.s); END IF;
    END LOOP;
    r := r || public.tfai_rpt_row('T', x.side, x.says, x.s);
  END LOOP;
  FOR x IN SELECT v.* FROM (VALUES (1, 'WITHOUT', 'Accounts without a CRA code'), (2, 'OUT', 'Accounts left out on purpose')) v (n, part, says) WHERE m ? v.part ORDER BY v.n LOOP
    r := r || public.tfai_rpt_row('H', NULL, x.says) || (SELECT coalesce(jsonb_agg(jsonb_build_object('k', 'A:' || (z.value ->> 'id'), 's', CASE WHEN z.value ->> 'grp' IN ('ASSET', 'EXPENSE') THEN 1 ELSE -1 END, 'c', jsonb_build_array(NULL, z.value -> 'name'), 'n', z.value -> 'names', 'd', true, 'z', true) ORDER BY z.n), '[]')
      FROM jsonb_array_elements(a) WITH ORDINALITY z (value, n) JOIN public.tfai_chart_account k ON k.company_id = p_company AND k.id::text = z.value ->> 'id' WHERE NOT z.value ? 'code' AND m ? ('A:' || (z.value ->> 'id')) AND k.no_code = (x.part = 'OUT'));
  END LOOP;
  IF o ->> 'basis' = 'PAYMENT' THEN n := n || '["Schedules 100 and 125 count by invoice. This list is not compared with them."]';
  ELSIF per.id IS NULL OR per.start_date <> (o ->> 'from')::date OR per.end_date <> (o ->> 'to')::date THEN n := n || '["These days are not a whole fiscal year. The list is not compared with Schedules 100 and 125."]';
  ELSE
    tb := public.tfai_tax_tb(p_company, per);
    IF tb ->> 'state' NOT IN ('OK', 'YEAR_RUNNING') OR NOT tb ? 'rows' THEN n := n || '["The trial balance of the year is not complete. The list is not compared with Schedules 100 and 125."]';
    ELSE
      t := public.tfai_tax_totals(jsonb_build_object('rows', (SELECT coalesce(jsonb_agg(z.value), '[]') FROM jsonb_array_elements(tb -> 'rows') z WHERE z.value ->> 'gifi' IS NOT NULL)));  -- an account without a code stands in no line of a schedule
      f := public.tfai_rpt_check('Assets equal Schedule 100.', 'Assets', (m #>> '{ASSET,v,0}')::bigint, 'Schedule 100', (t ->> 'assets')::bigint) || public.tfai_rpt_check('Liabilities equal Schedule 100.', 'Liabilities', -(m #>> '{LIABILITY,v,0}')::bigint, 'Schedule 100', (t ->> 'liabilities')::bigint)
        || public.tfai_rpt_check('Equity equals Schedule 100.', 'Equity', -(m #>> '{EQUITY,v,0}')::bigint, 'Schedule 100', (t ->> 'equity')::bigint) || public.tfai_rpt_check('Income equals Schedule 125.', 'Income', -(m #>> '{REVENUE,v,0}')::bigint, 'Schedule 125', (t ->> 'revenue')::bigint)
        || public.tfai_rpt_check('Costs equal Schedule 125.', 'Costs', (m #>> '{EXPENSE,v,0}')::bigint, 'Schedule 125', (t ->> 'expenses')::bigint) || public.tfai_rpt_check('Income tax equals Schedule 125.', 'Income tax', (m #>> '{TAX,v,0}')::bigint, 'Schedule 125', (t ->> 'tax')::bigint);
    END IF;
  END IF;
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Tax lines', cols, r, m)), 'checks', f, 'notes', n);
END
$fn$;

-- the reports that list customers or suppliers
CREATE FUNCTION public.tfai_rpt_make_people(p_company uuid, o jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_kind text := o ->> 'report'; v_paid boolean := o ->> 'basis' = 'PAYMENT'; cols jsonb; r jsonb; f jsonb := '[]'; n jsonb := '[]'; v_name text; v_total jsonb; v_side text; s int;
BEGIN
  IF v_kind = 'INCOME_BY_CUSTOMER' THEN
    cols := '[{"title": "Customer", "type": "TEXT"}, {"title": "Income", "type": "MONEY", "col": "v", "cmp": true}]'::jsonb || CASE WHEN v_paid THEN '[]'::jsonb ELSE '[{"title": "Paid", "type": "MONEY", "col": "paid"}, {"title": "Not paid", "type": "MONEY", "col": "open"}]' END;
    r := public.tfai_rpt_people(p_company, m, '-1', 'Without a customer'); s := -1; v_name := 'Income by customer';
    IF NOT o ? 'tag' THEN f := public.tfai_rpt_check('The total equals the income in profit and loss.', 'Income by customer', -(m #>> '{ALL,v,0}')::bigint, 'Income in profit and loss', -(public.tfai_rpt_sums(p_company, (o - 'then_from') || '{"report": "PROFIT_LOSS"}') #>> '{INCOME,v,0}')::bigint); END IF;
  ELSIF v_kind = 'PURCHASES_BY_VENDOR' THEN
    cols := '[{"title": "Supplier", "type": "TEXT"}, {"title": "Bills", "type": "MONEY", "col": "bill"}, {"title": "Without a bill", "type": "MONEY", "col": "other"}, {"title": "Purchases", "type": "MONEY", "col": "v", "cmp": true}]'::jsonb || CASE WHEN v_paid THEN '[]'::jsonb ELSE '[{"title": "Paid", "type": "MONEY", "col": "paid"}, {"title": "Not paid", "type": "MONEY", "col": "open"}]' END;
    r := public.tfai_rpt_people(p_company, m, '1', 'Without a supplier'); s := 1; v_name := 'Purchases by supplier';
    IF v_paid THEN n := '["The bills of a period are counted by invoice. This report is not compared with them."]';
    ELSIF NOT o ? 'tag' THEN
      f := public.tfai_rpt_check('The total equals the bills of the period.', 'Bills in this report', (m #>> '{ALL,bill,0}')::bigint, 'Bills of the period',
        (SELECT sum(CASE b.kind WHEN 'BILL' THEN 1 ELSE -1 END * ((b.figures ->> 'value')::bigint - coalesce((b.figures ->> 'hst')::bigint, 0) - coalesce((b.figures ->> 'other')::bigint, 0) - coalesce((b.figures ->> 'owner')::bigint, 0))) FROM public.tfai_bill_now(p_company) b
          WHERE b.state = 'POSTED' AND b.side = 'EXPENSE' AND NOT b.content ? 'opening' AND b.day BETWEEN (o ->> 'from')::date AND (o ->> 'to')::date)::bigint);
    END IF;
  ELSIF v_kind = 'CUSTOMER_CREDITS' THEN
    cols := '[{"title": "Customer", "type": "TEXT"}, {"title": "At the beginning", "type": "MONEY", "col": "open"}, {"title": "Received ahead", "type": "MONEY", "col": "ahead"}, {"title": "Credit notes", "type": "MONEY", "col": "notes"}, {"title": "Used for invoices", "type": "MONEY", "col": "used"}, {"title": "Paid back", "type": "MONEY", "col": "back"}, {"title": "Credit", "type": "MONEY", "col": "close", "cmp": true}]';
    r := public.tfai_rpt_people(p_company, m, '-1', 'Without a customer'); s := -1; v_name := 'Customer credits';
    f := public.tfai_rpt_check('The total equals the account for customer deposits and credits.', 'Credits of the customers', -(m #>> '{ALL,close,0}')::bigint, 'Customer deposits and credits', -(m #>> '{BOOK,close,0}')::bigint);
  ELSE
    v_side := CASE v_kind WHEN 'AR_AGING' THEN 'INCOME' ELSE 'EXPENSE' END; s := CASE v_side WHEN 'INCOME' THEN 1 ELSE -1 END; v_name := CASE v_side WHEN 'INCOME' THEN 'Aged receivables' ELSE 'Aged payables' END;
    cols := jsonb_build_array(jsonb_build_object('title', CASE v_side WHEN 'INCOME' THEN 'Customer' ELSE 'Supplier' END, 'type', 'TEXT')) || CASE WHEN o ->> 'view' = 'ALL' THEN '[{"title": "Number", "type": "TEXT"}, {"title": "Day", "type": "DATE"}, {"title": "Due", "type": "DATE"}]'::jsonb ELSE '[]' END
      || '[{"title": "Not due", "type": "MONEY", "col": "b0"}, {"title": "1 to 30 days", "type": "MONEY", "col": "b1"}, {"title": "31 to 60 days", "type": "MONEY", "col": "b2"}, {"title": "61 to 90 days", "type": "MONEY", "col": "b3"}, {"title": "Over 90 days", "type": "MONEY", "col": "b4"}, {"title": "Total", "type": "MONEY", "col": "all", "cmp": true}]';
    r := public.tfai_rpt_people(p_company, m, to_jsonb(s), 'Without a name');
    IF o ->> 'view' = 'ALL' THEN  -- under each name its papers, the one due first at the top
      SELECT coalesce(jsonb_agg(q.r ORDER BY q.n, q.two, q.due, q.no), '[]') INTO r FROM (
        SELECT x.n, 0 AS two, NULL::date AS due, 0::bigint AS no, x.value || '{"m": "S"}' AS r FROM jsonb_array_elements(r) WITH ORDINALITY x (value, n)
        UNION ALL SELECT x.n, 1, d.due, d.entry_no, jsonb_build_object('k', 'D:' || d.entry_no, 's', s, 'c', jsonb_build_array(x.value -> 'c' -> 0, d.number, d.day, d.due), 'd', true, 'z', true) FROM jsonb_array_elements(r) WITH ORDINALITY x (value, n) JOIN public.tfai_rpt_papers(p_company) d ON x.value ->> 'k' = 'P:' || d.party_id AND d.side = v_side AND m ? ('D:' || d.entry_no)) q;
    END IF;
    r := r || jsonb_build_array(jsonb_build_object('k', 'REST', 's', s, 'on', '["all"]'::jsonb, 'c', jsonb_build_array('In the opening balances without a paper'), 'z', true), jsonb_build_object('k', 'AHEAD', 's', s, 'on', '["all"]'::jsonb, 'c', jsonb_build_array('Paid before the day of the paper'), 'z', true),
      jsonb_build_object('k', 'RATE', 's', s, 'on', '["all"]'::jsonb, 'c', jsonb_build_array('Value of other currencies at the year-end'), 'z', true));
    f := public.tfai_rpt_check('The total equals the balance of the account.', v_name, s * (m #>> '{ALL,all,0}')::bigint, CASE v_side WHEN 'INCOME' THEN 'Customers owe us' ELSE 'We owe suppliers' END, s * (m #>> '{BOOK,all,0}')::bigint);
    IF v_paid THEN n := '["What is open is counted from the invoices and bills, also by payment."]'; END IF;
  END IF;
  v_total := jsonb_build_object('m', 'T', 'k', 'ALL', 's', s, 'c', jsonb_build_array('Total'));
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table(v_name, public.tfai_rpt_cols(o, cols), r || jsonb_build_array(v_total), m)), 'checks', f, 'notes', n);
END
$fn$;

CREATE FUNCTION public.tfai_rpt_make_accounts(p_company uuid, o jsonb, a jsonb, m jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE cols jsonb; r jsonb; v_all jsonb;
BEGIN
  IF o ->> 'report' = 'TRIAL_BALANCE' THEN
    cols := public.tfai_rpt_cols(o, '[{"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "Debit", "type": "MONEY", "col": "debit", "cmp": true}, {"title": "Credit", "type": "MONEY", "col": "credit", "cmp": true}]');
    r := (SELECT coalesce(jsonb_agg(jsonb_build_object('k', 'A:' || (x.value ->> 'id'), 's', '{"credit": -1}'::jsonb, 'c', jsonb_build_array(x.value -> 'code', x.value -> 'name'), 'n', x.value -> 'names', 'd', true, 'z', true) ORDER BY x.n), '[]') FROM jsonb_array_elements(a) WITH ORDINALITY x (value, n) WHERE m ? ('A:' || (x.value ->> 'id')));
    RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Trial balance', cols, r || public.tfai_rpt_row('T', 'ALL', 'Total', NULL, '{"s": {"credit": -1}}'), m)), 'checks', public.tfai_rpt_check('Both sides are equal.', 'Debit', (m #>> '{ALL,debit,0}')::bigint, 'Credit', -(m #>> '{ALL,credit,0}')::bigint));
  END IF;
  cols := public.tfai_rpt_cols(o, '[{"title": "CRA code", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "At the beginning", "type": "MONEY", "col": "open"}, {"title": "Debit", "type": "MONEY", "col": "debit"}, {"title": "Credit", "type": "MONEY", "col": "credit"}, {"title": "Net change", "type": "MONEY", "col": "change"}, {"title": "At the end", "type": "MONEY", "col": "close", "cmp": true}]');
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(a) x WHERE x.value ? 'currency' AND m #> ARRAY['A:' || (x.value ->> 'id'), 'foreign'] IS NOT NULL) THEN cols := cols || '[{"title": "Currency", "type": "TEXT"}, {"title": "At the end in that currency", "type": "MONEY", "col": "foreign"}]'; END IF;
  -- every balance on the side on which its group grows; a credit is never shown with a minus
  r := (SELECT coalesce(jsonb_agg(jsonb_build_object('k', 'A:' || (x.value ->> 'id'), 's', CASE WHEN x.value ->> 'grp' IN ('ASSET', 'EXPENSE') THEN '{"credit": -1}'::jsonb ELSE '{"open": -1, "credit": -1, "change": -1, "close": -1, "foreign": -1}' END, 'c', jsonb_build_array(x.value -> 'code', x.value -> 'name', x.value -> 'currency'), 'n', x.value -> 'names', 'd', true, 'z', true)
                  || CASE WHEN x.value ? 'currency' THEN '{}'::jsonb ELSE '{"on": ["open", "debit", "credit", "change", "close"]}' END ORDER BY x.n), '[]') FROM jsonb_array_elements(a) WITH ORDINALITY x (value, n) WHERE m ? ('A:' || (x.value ->> 'id')));
  v_all := public.tfai_rpt_row('T', 'ALL', 'Total', NULL, '{"s": {"credit": -1}, "on": ["debit", "credit"]}');
  RETURN jsonb_build_object('sheets', jsonb_build_array(public.tfai_rpt_table('Account balances', cols, r || v_all, m)), 'checks', public.tfai_rpt_check('Debits equal credits.', 'Debit', (m #>> '{ALL,debit,0}')::bigint, 'Credit', -(m #>> '{ALL,credit,0}')::bigint));
END
$fn$;

-- account transactions: every entry of the chosen accounts with the balance after it. The figures are the entries themselves. With `page` only the 500 rows after that number are written out; the sums, the number of rows (`count`) and the `mark` are always of all rows.
-- `mark` changes when one of the rows changes: the page with 500 rows and the file with all of them compare it
CREATE FUNCTION public.tfai_rpt_make_entries(p_company uuid, o jsonb, a jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r jsonb; v_rows int; v_count int; v_mark text; v_one bigint; v_two bigint; v_from date := o ->> 'from'; v_to date := o ->> 'to'; v_page bigint := (o ->> 'page')::bigint;
  cols jsonb := '[{"title": "Day", "type": "DATE"}, {"title": "Number", "type": "INT"}, {"title": "Account", "type": "TEXT"}, {"title": "Description", "type": "TEXT"}, {"title": "Name", "type": "TEXT"}, {"title": "Debit", "type": "MONEY", "col": "debit"}, {"title": "Credit", "type": "MONEY", "col": "credit"}, {"title": "Balance", "type": "MONEY", "col": "close"}]';
BEGIN
  WITH k AS MATERIALIZED (SELECT (x.value ->> 'id')::uuid AS id, x.value AS a, x.n, CASE WHEN x.value ->> 'grp' IN ('ASSET', 'EXPENSE') THEN 1 ELSE -1 END AS s FROM jsonb_array_elements(a) WITH ORDINALITY x (value, n) WHERE NOT o ? 'accounts' OR o -> 'accounts' ? (x.value ->> 'id')),
  b AS MATERIALIZED (SELECT x.account_id, sum(x.amount) AS amount FROM public.tfai_rpt_balance(p_company, v_from - 1, v_from, o ->> 'basis') x WHERE NOT o ? 'tag' GROUP BY 1),
  l AS MATERIALIZED (SELECT x.*, coalesce(b.amount, 0) + sum(x.amount) OVER (PARTITION BY x.account_id ORDER BY x.day, x.entry_no NULLS LAST, x.line_no, x.doc_no, x.act ROWS UNBOUNDED PRECEDING) AS after, row_number() OVER (PARTITION BY x.account_id ORDER BY x.day, x.entry_no NULLS LAST, x.line_no, x.doc_no, x.act) AS no
                       FROM public.tfai_rpt_lines(p_company, v_from, v_to, o ->> 'basis', CASE WHEN o ? 'accounts' THEN ARRAY(SELECT k.id FROM k) END) x LEFT JOIN b ON b.account_id = x.account_id
                      WHERE x.kind <> 'OPENING' AND x.account_id IN (SELECT k.id FROM k) AND (NOT o ? 'tag' OR lower(x.tag) = lower(o ->> 'tag'))),
  t AS MATERIALIZED (SELECT l.account_id, sum(l.amount) AS moved, sum(l.amount) FILTER (WHERE l.amount > 0)::bigint AS debit, -sum(l.amount) FILTER (WHERE l.amount < 0)::bigint AS credit, count(*) AS entries,
                            string_agg(concat_ws('|', l.day, l.entry_no, l.says, l.party, l.amount), E'\n' ORDER BY l.no) AS says FROM l GROUP BY l.account_id),
  -- an account takes a row for its heading, one for each entry and one for its sum; `over`: the rows of the accounts before it
  u AS MATERIALIZED (SELECT z.*, (sum(z.entries + 2) OVER (ORDER BY z.n) - z.entries - 2)::bigint AS over FROM (
                       SELECT k.*, coalesce(b.amount, 0) AS opening, coalesce(t.moved, 0) AS moved, t.debit, t.credit, coalesce(t.entries, 0) AS entries, t.says FROM k LEFT JOIN b ON b.account_id = k.id LEFT JOIN t ON t.account_id = k.id) z WHERE z.entries > 0 OR z.opening <> 0),
  q AS (
    SELECT u.over + 1 AS place, jsonb_build_object('m', 'H', 'd', true, 'n', u.a -> 'names', 'k', CASE WHEN u.opening <> 0 THEN 'A:' || u.id END, 'at', 'open', 's', jsonb_build_object('open', u.s), 'c', jsonb_build_array(NULL, NULL, u.a -> 'name', NULL, NULL, NULL, NULL, CASE WHEN o ? 'tag' THEN NULL ELSE (u.s * u.opening)::bigint END)) AS r
      FROM u WHERE v_page IS NULL OR u.over + 1 BETWEEN v_page + 1 AND v_page + 500
    UNION ALL SELECT u.over + 1 + l.no, jsonb_build_object('d', true, 'n', u.a -> 'names', 'e', l.entry_no, 'ref', l.ref, 'c', jsonb_build_array(l.day, l.entry_no, u.a -> 'name', l.says, l.party, CASE WHEN l.amount > 0 THEN l.amount END, CASE WHEN l.amount < 0 THEN -l.amount END, (u.s * l.after)::bigint))
      FROM l JOIN u ON u.id = l.account_id WHERE v_page IS NULL OR u.over + 1 + l.no BETWEEN v_page + 1 AND v_page + 500
    UNION ALL SELECT u.over + u.entries + 2, jsonb_build_object('m', 'S', 'd', true, 'n', u.a -> 'names', 'k', 'A:' || u.id, 's', jsonb_build_object('credit', -1, 'close', u.s), 'c', jsonb_build_array(NULL, NULL, u.a -> 'name', NULL, NULL, u.debit, u.credit, (u.s * (u.opening + u.moved))::bigint))
      FROM u WHERE v_page IS NULL OR u.over + u.entries + 2 BETWEEN v_page + 1 AND v_page + 500)
  SELECT coalesce((SELECT jsonb_agg(jsonb_strip_nulls(q.r - 'c') || jsonb_build_object('c', q.r -> 'c') ORDER BY q.place) FROM q), '[]'), x.entries, x.rows, x.mark, x.stands INTO r, v_rows, v_count, v_mark, v_one
    FROM (SELECT coalesce(sum(u.entries), 0)::int AS entries, coalesce(sum(u.entries + 2), 0)::int AS rows, coalesce(sum(greatest(u.opening + u.moved, 0)), 0)::bigint AS stands,
                 encode(sha256(convert_to(coalesce(string_agg(concat_ws('|', u.a ->> 'name', u.opening, u.says), E'\n' ORDER BY u.n), ''), 'UTF8')), 'hex') AS mark FROM u) x;
  IF NOT o ? 'tag' THEN
    v_two := (SELECT sum(greatest(z.amount, 0)) FROM (SELECT sum(x.amount) AS amount FROM public.tfai_rpt_trial(p_company, o) x WHERE NOT o ? 'accounts' OR substr(x.keys[1], 3) IN (SELECT jsonb_array_elements_text(o -> 'accounts')) GROUP BY x.keys[1]) z)::bigint;
  END IF;
  RETURN jsonb_build_object('sheets', jsonb_build_array(jsonb_build_object('name', 'Account transactions', 'columns', cols, 'rows', r)), 'entries', v_rows, 'count', v_count, 'mark', v_mark,
    'checks', CASE WHEN o ? 'tag' THEN '[]' ELSE public.tfai_rpt_check('The closing balances equal the trial balance.', 'Accounts that stand on the debit side', v_one, 'The same accounts in the trial balance', v_two) END);
END
$fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_rpt_(profit|sheet|cash|taxed|taxes|tax|gifi|income|bought|aged|credit|moves|trial|chart|each|people|make_[a-z]+)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
