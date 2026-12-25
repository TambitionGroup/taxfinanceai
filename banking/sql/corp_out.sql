-- WP-15 (FU-65 to FU-72): the fourteen reports of 50-Corp-Reports, the places they hook into, and the tools.
-- ---------------------------------------------------------------------------- 1. parts that all reports share
CREATE FUNCTION public.tfai_register_word(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT CASE WHEN p IN ('GIC', 'T3', 'T5', 'T5008') THEN p WHEN p = 'TO_OWNER' THEN 'Taken over by the owner' ELSE upper(left(p, 1)) || lower(replace(substr(p, 2), '_', ' ')) END $fn$;

CREATE FUNCTION public.tfai_register_spec(p_company uuid, per public.tfai_fiscal_period, p_title text, p_notes text[], p_sheets jsonb, p_trace jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('title', p_title, 'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company),
           'Fiscal year ' || per.start_date || ' to ' || per.end_date || CASE WHEN per.end_date > public.tfai_today() THEN ', the year is not over; as of ' || public.tfai_today() ELSE '' END || ', values in CAD unless a currency is named'),
         'notes', to_jsonb(p_notes || 'Prepared from the registers, the ledger export, the statements and the invoices. The ledger is not changed.'::text), 'sheets', p_sheets, 'trace', p_trace)
$fn$;

CREATE FUNCTION public.tfai_register_file(p_company uuid, p_source uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT coalesce((SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_source), 'No document') $fn$;

CREATE FUNCTION public.tfai_register_account_sheet(p_company uuid, per public.tfai_fiscal_period, p_kind text) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_cost_sheet('Ledger compared', 'Ledger account:TEXT|Register:MONEY|Ledger, debit less credit:MONEY|Difference:MONEY|Ledger as of:DATE|Result:TEXT',
    (SELECT coalesce(jsonb_agg(jsonb_build_array(g.account, g.register, g.ledger, g.register - g.ledger, g.day, CASE WHEN g.ledger IS NULL THEN 'Not compared, no ledger export' WHEN g.register IS NULL THEN 'Not compared, a value in CAD is missing' WHEN g.register = g.ledger THEN 'Agrees' ELSE 'Differs' END) ORDER BY g.account), '[]'::jsonb)
       FROM public.tfai_register_account_gaps(p_company, per) g WHERE g.kind = p_kind))
$fn$;

-- ---------------------------------------------------------------------------- 2. registers (reports 01 to 07)
CREATE FUNCTION public.tfai_report_assets(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a jsonb;
  g jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', e.content, 'y', y, 'src', e.source_id) ORDER BY e.content ->> 'category', e.content ->> 'acquired', e.id), '[]'::jsonb) INTO a
    FROM public.tfai_register_now(p_company, 'ASSET') e CROSS JOIN LATERAL public.tfai_register_asset_year(p_company, e.content, per.start_date, per.end_date) y WHERE y IS NOT NULL;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO g FROM public.tfai_register_asset_gaps(p_company, per.id) x;
  IF a = '[]'::jsonb AND g = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Fixed asset register', ARRAY['Book depreciation is a proposal for the CPA, worked out to the end of the fiscal year. Tax depreciation (CCA) is another figure and is not shown here.',
      'The tax class is what you or the CPA stated.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Continuity', 'Category:TEXT|Cost at start:MONEY+|Added:MONEY+|Disposed:MONEY+|Cost at end:MONEY+|Depreciation at start:MONEY+|Of the year:MONEY+|On disposals:MONEY+|Depreciation at end:MONEY+|Book value at end:MONEY+',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_register_word(q.k), q.a, q.b, q.c, q.d, q.e, q.f, q.g, q.h, q.i) ORDER BY q.k), '[]'::jsonb) FROM (SELECT x #>> '{c,category}' AS k, sum((x #>> '{y,cost_open}')::bigint) a, sum((x #>> '{y,added}')::bigint) b, sum((x #>> '{y,cost_out}')::bigint) c,
           sum((x #>> '{y,cost_close}')::bigint) d, sum((x #>> '{y,taken_open}')::bigint) e, sum((x #>> '{y,taken_year}')::bigint) f, sum((x #>> '{y,taken_out}')::bigint) g, sum((x #>> '{y,taken_close}')::bigint) h, sum((x #>> '{y,book_close}')::bigint) i FROM jsonb_array_elements(a) x GROUP BY 1) q)),
      public.tfai_cost_sheet('Register', 'Asset:TEXT|Category:TEXT|How it came:TEXT|Acquired:DATE|In service:DATE|Supplier:TEXT|Place:TEXT|Serial number:TEXT|Tax class:TEXT|Ledger account:TEXT|Method:TEXT|Cost:MONEY+|Depreciation of the year:MONEY+|Depreciation at end:MONEY+|Book value at end:MONEY+|Document:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,name}', public.tfai_register_word(x #>> '{c,category}'), public.tfai_register_word(x #>> '{c,how}'), x #> '{c,acquired}', x #> '{c,in_service}', x #> '{c,supplier}', x #> '{c,location}', x #> '{c,serial}', coalesce(x #>> '{c,tax_class}', 'Not stated'), x #> '{c,account}',
           CASE x #>> '{c,method}' WHEN 'STRAIGHT_LINE' THEN 'Straight line, ' || (x #>> '{c,life_months}') || ' months' WHEN 'DECLINING' THEN 'Declining balance, ' || (x #>> '{c,rate}') || '% a year' WHEN 'NONE' THEN 'No depreciation' ELSE 'Not stated' END,
           x #> '{c,cost}', x #> '{y,taken_year}', x #> '{y,taken_close}', x #> '{y,book_close}', public.tfai_register_file(p_company, (x ->> 'src')::uuid)) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Disposals', 'Asset:TEXT|Disposed:DATE|How:TEXT|Cost:MONEY+|Depreciation:MONEY+|Book value:MONEY+|Proceeds:MONEY+|Gain, or loss with a minus:MONEY+',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,name}', x #> '{c,disposed}', public.tfai_register_word(x #>> '{c,disposal}'), x #> '{c,cost}', x #> '{y,taken_out}', (x #>> '{c,cost}')::bigint - (x #>> '{y,taken_out}')::bigint, x #> '{y,proceeds}', x #> '{y,result}') ORDER BY n), '[]'::jsonb)
           FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n) WHERE x #>> '{y,cost_out}' <> '0')),
      public.tfai_cost_sheet('Proposed entry', 'Date:DATE|Category:TEXT|Debit:TEXT|Credit:TEXT|Amount:MONEY+|Status:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(per.end_date, public.tfai_register_word(q.k), 'Depreciation expense', 'Accumulated depreciation', q.v, 'Proposal for the CPA, not posted') ORDER BY q.k), '[]'::jsonb) FROM (SELECT x #>> '{c,category}' AS k, sum((x #>> '{y,taken_year}')::bigint) AS v FROM jsonb_array_elements(a) x GROUP BY 1) q WHERE q.v <> 0)),
      public.tfai_register_account_sheet(p_company, per, 'ASSET'),
      public.tfai_cost_sheet('Not in the register', 'Date:DATE|Supplier:TEXT|Number:TEXT|Amount without tax credit:MONEY+|Document:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'day', x -> 'party', coalesce(x ->> 'number', ''), x -> 'amount', public.tfai_register_file(p_company, public.tfai_uuid(x ->> 'source_id'))) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(g) WITH ORDINALITY z (x, n)))),
    '[{"figure": "Cost, days, method", "sources": "The register of fixed assets, each entry with its document", "rule": "Functional design R1b, FU-64"},
      {"figure": "Depreciation", "sources": "Worked out from the register", "rule": "Functional design R1b, FU-65: from the month in service, none in the month of the disposal"},
      {"figure": "Not in the register", "sources": "Invoice check of the year, invoices on an asset account", "rule": "Functional design R1b, FU-65"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_deferrals(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE a jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', e.content, 'src', e.source_id, 'b', q.b, 'y', q.t - q.b, 'l', (e.content ->> 'amount')::bigint - q.t,
           'booked', coalesce((e.content ->> 'booked')::date, CASE WHEN e.content ->> 'type' IN ('PREPAID', 'DEFERRED_INCOME') THEN (e.content ->> 'from')::date ELSE (e.content ->> 'to')::date + 1 END)) ORDER BY e.content ->> 'type', e.content ->> 'from', e.id), '[]'::jsonb) INTO a
    FROM public.tfai_register_now(p_company, 'DEFERRAL') e CROSS JOIN LATERAL (SELECT public.tfai_register_deferred(e.content, per.start_date - 1) AS b, public.tfai_register_deferred(e.content, per.end_date) AS t) q
   WHERE least(e.content ->> 'from', e.content ->> 'booked')::date <= per.end_date AND greatest(e.content ->> 'to', e.content ->> 'booked')::date >= per.start_date;
  IF a = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Prepaid and accrued amounts', ARRAY['Each amount is split by days over the period it belongs to.', 'The entries at the year-end are proposals for the CPA. Reverse them in the next year when the ledger books the document itself.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Split', 'Kind:TEXT|Party:TEXT|From:DATE|To:DATE|Booked:DATE|Ledger account:TEXT|Amount:MONEY+|Years before:MONEY+|This year:MONEY+|Later:MONEY+|Document:TEXT',
        (SELECT jsonb_agg(jsonb_build_array(public.tfai_register_word(x #>> '{c,type}'), x #> '{c,party}', x #> '{c,from}', x #> '{c,to}', x #> '{c,booked}', x #> '{c,account}', x #> '{c,amount}', x -> 'b', x -> 'y', x -> 'l', public.tfai_register_file(p_company, (x ->> 'src')::uuid)) ORDER BY n) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n))),
      -- what the ledger holds at the year-end against what belongs to the time up to it
      public.tfai_cost_sheet('Proposed entries', 'Date:DATE|Party:TEXT|Debit:TEXT|Credit:TEXT|Amount:MONEY+|Status:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(per.end_date, x #> '{c,party}', q.debit, q.credit, q.v, 'Proposal for the CPA, not posted') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n)
           CROSS JOIN LATERAL (SELECT CASE x #>> '{c,type}' WHEN 'PREPAID' THEN 'Prepaid expenses' WHEN 'ACCRUED_COST' THEN coalesce(x #>> '{c,account}', 'The cost account') WHEN 'DEFERRED_INCOME' THEN coalesce(x #>> '{c,account}', 'The income account') ELSE 'Accrued income receivable' END AS debit,
                                      CASE x #>> '{c,type}' WHEN 'PREPAID' THEN coalesce(x #>> '{c,account}', 'The cost account') WHEN 'ACCRUED_COST' THEN 'Accrued liabilities' WHEN 'DEFERRED_INCOME' THEN 'Deferred income' ELSE coalesce(x #>> '{c,account}', 'The income account') END AS credit,
                                      CASE WHEN x #>> '{c,type}' IN ('PREPAID', 'DEFERRED_INCOME') THEN CASE WHEN (x ->> 'booked')::date <= per.end_date THEN (x ->> 'l')::bigint END
                                           ELSE CASE WHEN (x ->> 'booked')::date > per.end_date THEN (x ->> 'b')::bigint + (x ->> 'y')::bigint END END AS v) q WHERE q.v <> 0))),
    '[{"figure": "Amounts and periods", "sources": "The register of prepaid and accrued amounts, each entry with its document", "rule": "Functional design R1b, FU-64"},
      {"figure": "This year, later", "sources": "Worked out by days", "rule": "Functional design R1b, FU-65"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_investments(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  z date := least(per.end_date, public.tfai_today());
  h jsonb;
  s jsonb;
  y jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', c, 'src', e.source_id, 'open', NOT coalesce((c ->> 'sold')::date <= z, false), 'old', coalesce((c ->> 'value_day')::date < date_trunc('month', z)::date - 1, false),
           'cad', CASE WHEN c ->> 'currency' = 'CAD' THEN c -> 'cost' ELSE c -> 'cost_cad' END, 'out', CASE WHEN c ->> 'currency' = 'CAD' THEN c -> 'proceeds' ELSE c -> 'proceeds_cad' END, 'int', public.tfai_register_accrued(c, z)) ORDER BY c ->> 'institution', c ->> 'currency', c ->> 'bought', e.id), '[]'::jsonb) INTO h
    FROM public.tfai_register_now(p_company, 'INVESTMENT') e CROSS JOIN LATERAL (SELECT e.content AS c) q WHERE (c ->> 'bought')::date <= z AND NOT coalesce((c ->> 'sold')::date < per.start_date, false);
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', e.content, 'src', e.source_id) ORDER BY e.content ->> 'tax_year', e.content ->> 'issuer', e.id), '[]'::jsonb) INTO s
    FROM public.tfai_register_now(p_company, 'SLIP') e WHERE (e.content ->> 'tax_year')::int BETWEEN extract(year FROM per.start_date) AND extract(year FROM per.end_date);
  SELECT coalesce(jsonb_agg(public.tfai_register_income(p_company, k) ORDER BY k), '[]'::jsonb) INTO y FROM generate_series(extract(year FROM per.start_date)::int, extract(year FROM z)::int) k;
  IF h = '[]'::jsonb AND s = '[]'::jsonb AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(y) x WHERE x -> 'bank' <> '[]'::jsonb OR x ->> 'ledger_total' <> '0') THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Investments and slips received', ARRAY['Cost, tax cost and value are three figures. A change of the value is not income. A value stands with its day; it is not a market price of today.',
      'A slip covers a calendar year. Its split to the fiscal year by days is an estimate; the ledger holds the exact amounts.', 'Banks need not issue a slip for small amounts. A difference between the three sources is a question, not an error.',
      'The CPA decides the tax treatment of interest not yet received.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Holdings', 'Institution:TEXT|Holding:TEXT|Kind:TEXT|Account:TEXT|Currency:TEXT|Bought:DATE|Quantity:DECIMAL|Cost:MONEY|Cost in CAD:MONEY+|Tax cost:MONEY|Value:MONEY|Value of:DATE|Value less cost, unrealized:MONEY|Rate %:DECIMAL|Matures:DATE|Ledger account:TEXT|Remark:TEXT|Document:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,institution}', x #> '{c,name}', public.tfai_register_word(x #>> '{c,type}'), x #> '{c,holding}', x #> '{c,currency}', x #> '{c,bought}', x #> '{c,quantity}', x #> '{c,cost}', x -> 'cad', x #> '{c,tax_cost}', x #> '{c,value}', x #> '{c,value_day}',
           (x #>> '{c,value}')::bigint - (x #>> '{c,cost}')::bigint, x #> '{c,rate}', x #> '{c,matures}', x #> '{c,account}', concat_ws('; ', CASE WHEN x -> 'cad' = 'null'::jsonb OR NOT x ? 'cad' THEN 'No value in CAD, not in the total' END, CASE WHEN (x ->> 'old')::boolean THEN 'Old value' END, CASE WHEN NOT x -> 'c' ? 'value' THEN 'No value stated' END),
           public.tfai_register_file(p_company, (x ->> 'src')::uuid)) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(h) WITH ORDINALITY q (x, n) WHERE (x ->> 'open')::boolean)),
      public.tfai_cost_sheet('By currency', 'Currency:TEXT|Kind:TEXT|Holdings:INT|Cost:MONEY|Cost in CAD:MONEY+|Value where stated:MONEY',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(q.a, public.tfai_register_word(q.b), q.n, q.v, q.w, q.u) ORDER BY q.a, q.b), '[]'::jsonb) FROM (SELECT x #>> '{c,currency}' a, x #>> '{c,type}' b, count(*) n, sum((x #>> '{c,cost}')::bigint) v, sum((x ->> 'cad')::bigint) w, sum((x #>> '{c,value}')::bigint) u FROM jsonb_array_elements(h) x WHERE (x ->> 'open')::boolean GROUP BY 1, 2) q)),
      public.tfai_cost_sheet('Sold or matured', 'Institution:TEXT|Holding:TEXT|Currency:TEXT|Day:DATE|Proceeds:MONEY|Cost:MONEY|Realized:MONEY|Realized in CAD:MONEY+|Remark:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,institution}', x #> '{c,name}', x #> '{c,currency}', x #> '{c,sold}', x #> '{c,proceeds}', x #> '{c,cost}', (x #>> '{c,proceeds}')::bigint - (x #>> '{c,cost}')::bigint, (x ->> 'out')::bigint - (x ->> 'cad')::bigint,
           CASE WHEN (x ->> 'out')::bigint - (x ->> 'cad')::bigint IS NULL THEN 'A value in CAD is missing' ELSE '' END) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(h) WITH ORDINALITY q (x, n) WHERE NOT (x ->> 'open')::boolean)),
      public.tfai_cost_sheet('Interest not yet received', 'Institution:TEXT|Holding:TEXT|Currency:TEXT|Since:DATE|Days:INT|Estimate:MONEY|Question:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,institution}', x #> '{c,name}', x #> '{c,currency}', x #> '{int,since}', x #> '{int,days}', x #> '{int,amount}', 'For the CPA: does this interest belong to the year') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(h) WITH ORDINALITY q (x, n) WHERE jsonb_typeof(x -> 'int') = 'object')),
      public.tfai_cost_sheet('Slips', 'Calendar year:TEXT|Slip:TEXT|Issuer:TEXT|Currency:TEXT|Box:TEXT|What it is:TEXT|Amount:MONEY|Counted as income:TEXT|Document:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #>> '{c,tax_year}', public.tfai_register_word(x #>> '{c,type}'), x #> '{c,issuer}', x #> '{c,currency}', b.key, coalesce(t.title, 'Box as printed on the slip'), b.value, CASE t.role WHEN 'INCOME' THEN 'Yes' ELSE 'No' END, public.tfai_register_file(p_company, (x ->> 'src')::uuid)) ORDER BY n, b.key), '[]'::jsonb)
           FROM jsonb_array_elements(s) WITH ORDINALITY q (x, n) CROSS JOIN LATERAL jsonb_each(x #> '{c,boxes}') b LEFT JOIN public.tfai_register_boxes() t ON t.slip = x #>> '{c,type}' AND t.box = b.key WHERE jsonb_typeof(b.value) = 'number')),
      public.tfai_cost_sheet('Slips by fiscal year', 'Calendar year:TEXT|Issuer:TEXT|Currency:TEXT|Income of the slip:MONEY|Days in this fiscal year:INT|Estimate for this fiscal year:MONEY',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(v ->> 'year', i -> 'issuer', i -> 'currency', i -> 'income', w.days, round((i ->> 'income')::numeric * w.days / (make_date((v ->> 'year')::int, 12, 31) - make_date((v ->> 'year')::int, 1, 1) + 1))::bigint) ORDER BY v ->> 'year', i ->> 'issuer'), '[]'::jsonb)
           FROM jsonb_array_elements(y) v CROSS JOIN LATERAL jsonb_array_elements(v -> 'slips') i CROSS JOIN LATERAL (SELECT greatest(least(per.end_date, make_date((v ->> 'year')::int, 12, 31)) - greatest(per.start_date, make_date((v ->> 'year')::int, 1, 1)) + 1, 0) AS days) w)),
      public.tfai_cost_sheet('Income compared', 'Calendar year:TEXT|Source:TEXT|Issuer or account:TEXT|Currency:TEXT|Amount:MONEY|Remark:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(v ->> 'year', r.a, r.b, r.c, r.d, r.e) ORDER BY v ->> 'year', r.o, r.b), '[]'::jsonb) FROM jsonb_array_elements(y) v CROSS JOIN LATERAL (
           SELECT 1 AS o, 'Slip' AS a, i ->> 'issuer' AS b, i ->> 'currency' AS c, (i ->> 'income')::bigint AS d, '' AS e FROM jsonb_array_elements(v -> 'slips') i
           UNION ALL SELECT 2, 'Bank statements', i ->> 'issuer', 'CAD', (i ->> 'amount')::bigint, (i ->> 'lines') || ' line(s)' FROM jsonb_array_elements(v -> 'bank') i
           UNION ALL SELECT 3, 'Ledger', concat_ws(' ', i ->> 'account', i ->> 'name'), 'CAD', (i ->> 'amount')::bigint, '' FROM jsonb_array_elements(v -> 'ledger') i
           UNION ALL SELECT 4, 'Total', 'Slips in CAD', 'CAD', (v ->> 'slip_total')::bigint, CASE WHEN (v ->> 'slip_foreign')::int > 0 THEN 'Slips in another currency are not in this total' ELSE '' END
           UNION ALL SELECT 5, 'Total', 'Bank statements', 'CAD', (v ->> 'bank_total')::bigint, ''
           UNION ALL SELECT 6, 'Total', 'Ledger', 'CAD', CASE WHEN v ->> 'ledger_state' <> 'NO_ACCOUNT' THEN (v ->> 'ledger_total')::bigint END, CASE v ->> 'ledger_state' WHEN 'NO_ACCOUNT' THEN 'No ledger account for interest, dividends or investment income' WHEN 'PART' THEN 'The ledger export does not cover the whole year' ELSE '' END) r)),
      public.tfai_register_account_sheet(p_company, per, 'INVESTMENT')),
    '[{"figure": "Holdings, cost, value", "sources": "The register of investments, each entry with its document", "rule": "Functional design R1b, FU-66"},
      {"figure": "Slips", "sources": "Files in Inbox folder 25, confirmed by the user", "rule": "CRA: T5 slip (modified 2025-12-05), T3 slip (2026-05-12), T5008 slip (2026-05-19), read 2026-12-24"},
      {"figure": "Income compared", "sources": "Slips, ledger export, bank statements", "rule": "Functional design R1b, FU-66"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_loans(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE a jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', c, 'src', e.source_id, 'b0', public.tfai_register_loan_balance(c, per.start_date - 1), 'b1', public.tfai_register_loan_balance(c, per.end_date), 'i', q.i, 'p', q.p, 'v', q.v, 'nx', q.nx,
           'rows', (SELECT coalesce(jsonb_agg(jsonb_build_array(s.n, s.day, s.payment, s.interest, s.principal, s.balance) ORDER BY s.n), '[]'::jsonb) FROM public.tfai_register_schedule(c, (per.end_date + interval '12 months')::date) s WHERE s.day >= per.start_date)) ORDER BY c ->> 'type', c ->> 'party', e.id), '[]'::jsonb) INTO a
    FROM public.tfai_register_now(p_company, 'LOAN') e CROSS JOIN LATERAL (SELECT e.content AS c) x
    CROSS JOIN LATERAL (SELECT sum(s.interest) FILTER (WHERE s.day <= per.end_date) AS i, sum(s.principal) FILTER (WHERE s.day <= per.end_date) AS p, sum(s.payment) FILTER (WHERE s.day <= per.end_date) AS v, sum(s.payment) FILTER (WHERE s.day > per.end_date) AS nx
                          FROM public.tfai_register_schedule(c, (per.end_date + interval '12 months')::date) s WHERE s.day >= per.start_date) q
   WHERE (c ->> 'start')::date <= per.end_date;
  IF a = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Loans and leases', ARRAY['Worked out from the stated terms. The statement of the lender wins: enter its balance with its day and the schedule goes on from there.', 'A lease without a rate shows its payments only. A credit line has no schedule.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Loans', 'Kind:TEXT|Party:TEXT|Currency:TEXT|Start:DATE|Principal:MONEY|Rate %:DECIMAL|Balance at start of year:MONEY|Interest of the year:MONEY|Principal paid:MONEY|Paid in the year:MONEY|Balance at end of year:MONEY|Due in the next 12 months:MONEY|Balance stated by the lender:MONEY|Stated on:DATE|Document:TEXT',
        (SELECT jsonb_agg(jsonb_build_array(CASE x #>> '{c,type}' WHEN 'LENT' THEN 'Money lent' ELSE public.tfai_register_word(x #>> '{c,type}') END, x #> '{c,party}', x #> '{c,currency}', x #> '{c,start}', x #> '{c,principal}', x #> '{c,rate}', x -> 'b0', x -> 'i', x -> 'p', x -> 'v', x -> 'b1', x -> 'nx', x #> '{c,balance}', x #> '{c,balance_day}',
           public.tfai_register_file(p_company, (x ->> 'src')::uuid)) ORDER BY n) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Schedule', 'Party:TEXT|Currency:TEXT|Number:INT|Day:DATE|Payment:MONEY|Interest:MONEY|Principal:MONEY|Balance:MONEY',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,party}', x #> '{c,currency}') || r ORDER BY n, (r ->> 0)::int), '[]'::jsonb) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n) CROSS JOIN LATERAL jsonb_array_elements(x -> 'rows') r)),
      public.tfai_register_account_sheet(p_company, per, 'LOAN')),
    '[{"figure": "Terms", "sources": "The register of loans, each entry with its document", "rule": "Functional design R1b, FU-64"},
      {"figure": "Interest, principal, balance", "sources": "Worked out from the terms", "rule": "Functional design R1b, FU-67: balance times yearly rate over the payments of a year"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_shareholders(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  z date := least(per.end_date, public.tfai_today());
  p jsonb;
  m jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.name, x.day, x.ord), '[]'::jsonb) INTO m FROM public.tfai_register_movements(p_company, z) x;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.item_id, 'c', e.content, 'known', o.basis <> 'UNKNOWN', 'basis', o.basis, 'start', o.amount + coalesce(q.before, 0), 'plus', coalesce(q.plus, 0), 'minus', coalesce(q.minus, 0), 'led', public.tfai_register_ledger(p_company, e.content ->> 'account', z)) ORDER BY e.content ->> 'name', e.id), '[]'::jsonb) INTO p
    FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e CROSS JOIN LATERAL public.tfai_register_opening(p_company, e.content) o
    CROSS JOIN LATERAL (SELECT sum((x ->> 'amount')::bigint) FILTER (WHERE (x ->> 'day')::date < per.start_date) AS before, sum((x ->> 'amount')::bigint) FILTER (WHERE (x ->> 'day')::date >= per.start_date AND (x ->> 'amount')::bigint > 0) AS plus,
                               sum((x ->> 'amount')::bigint) FILTER (WHERE (x ->> 'day')::date >= per.start_date AND (x ->> 'amount')::bigint < 0) AS minus FROM jsonb_array_elements(m) x WHERE x ->> 'item_id' = e.item_id::text) q;
  IF p = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Shareholder accounts', ARRAY['The balance is what the company owes the person. A minus: the person owes the company.',
      'Money that a person owes has a day to repay: one year after the end of the tax year of the advance. The oldest amount counts as repaid first. The CPA confirms the order, the exceptions and what is included in income; this report concludes nothing.',
      'What a movement is counts only when you answered it.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Continuity', 'Person:TEXT|Relation:TEXT|Ledger account:TEXT|Shares %:DECIMAL|Balance at start:MONEY+|Added:MONEY+|Taken:MONEY+|Balance at end:MONEY+|Ledger, owed to the person:MONEY|Difference:MONEY|Remark:TEXT',
        (SELECT jsonb_agg(jsonb_build_array(x #> '{c,name}', public.tfai_register_word(x #>> '{c,relation}'), x #> '{c,account}', x #> '{c,percent}', x -> 'start', x -> 'plus', x -> 'minus', q.e, q.l, q.e - q.l,
           concat_ws('; ', CASE x ->> 'basis' WHEN 'UNKNOWN' THEN 'The opening balance is not known' WHEN 'LEDGER' THEN 'Opening balance from the ledger export' ELSE 'Opening balance as stated' END, CASE WHEN q.l IS NULL THEN 'No ledger balance to compare' WHEN q.e = q.l THEN 'Agrees with the ledger' ELSE 'Differs from the ledger' END)) ORDER BY n)
           FROM jsonb_array_elements(p) WITH ORDINALITY z (x, n) CROSS JOIN LATERAL (SELECT (x ->> 'start')::bigint + (x ->> 'plus')::bigint + (x ->> 'minus')::bigint AS e, -(x #>> '{led,balance}')::bigint AS l) q)),
      public.tfai_cost_sheet('Movements', 'Person:TEXT|Day:DATE|Description:TEXT|Amount:MONEY|Balance:MONEY|What it is:TEXT|Proposal:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'name', x -> 'day', x -> 'descr', x -> 'amount', x -> 'balance', public.tfai_register_word(x ->> 'class'), CASE WHEN x ->> 'class' = 'UNRESOLVED' THEN coalesce(public.tfai_register_word(x ->> 'hint'), '') ELSE '' END) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(m) WITH ORDINALITY z (x, n) WHERE (x ->> 'day')::date >= per.start_date)),
      public.tfai_cost_sheet('By kind', 'Person:TEXT|What it is:TEXT|Movements:INT|Amount:MONEY+',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(q.a, public.tfai_register_word(q.b), q.n, q.v) ORDER BY q.a, q.b), '[]'::jsonb) FROM (SELECT x ->> 'name' a, x ->> 'class' b, count(*) n, sum((x ->> 'amount')::bigint) v FROM jsonb_array_elements(m) x WHERE (x ->> 'day')::date >= per.start_date GROUP BY 1, 2) q)),
      public.tfai_cost_sheet('Owed to the company', 'Person:TEXT|Advanced:DATE|Amount:MONEY+|Still open:MONEY+|Repay by:DATE|Repaid on:DATE|Remark:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,name}', l.advanced, l.amount, l.open_minor, l.due, l.repaid_on, concat_ws('; ', CASE WHEN l.from_opening THEN 'Part of the opening balance; the day of the advance is not known' END, CASE WHEN l.after_repayment IS NOT NULL THEN 'Soon after the repayment of ' || l.after_repayment || ': ask the CPA whether this is a series' END,
           CASE WHEN l.open_minor > 0 AND l.due < public.tfai_today() THEN 'The day to repay has passed' END)) ORDER BY n, l.advanced), '[]'::jsonb) FROM jsonb_array_elements(p) WITH ORDINALITY u (x, n) CROSS JOIN LATERAL public.tfai_register_lots(p_company, (x ->> 'id')::uuid, z) l WHERE l.repaid_on IS NULL OR l.repaid_on >= per.start_date)),
      public.tfai_cost_sheet('Questions for the CPA', 'Person:TEXT|Question:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(q ->> 'name', CASE q ->> 'code' WHEN 'DEEMED_INTEREST' THEN 'The person owed the company money in this year: is there a deemed interest benefit' WHEN 'LOAN_LATE' THEN 'The amount advanced on ' || (q ->> 'day') || ' was not repaid by ' || (q ->> 'due') || ': what is included in income'
             WHEN 'LOAN_SERIES' THEN 'The advance of ' || (q ->> 'day') || ' follows a repayment of ' || (q ->> 'since') || ': is this a series of loans and repayments' END) ORDER BY n), '[]'::jsonb)
           FROM public.tfai_register_problems(p_company, per) WITH ORDINALITY z (q, n) WHERE q ->> 'code' IN ('DEEMED_INTEREST', 'LOAN_LATE', 'LOAN_SERIES')))),
    '[{"figure": "Movements", "sources": "The general ledger export, the account of each person", "rule": "Functional design R1b, FU-68"},
      {"figure": "What a movement is", "sources": "Your answers on the page Registers", "rule": "SHL-002"},
      {"figure": "Repay by", "sources": "Worked out from the days of the advances and the fiscal years", "rule": "SHL-011; Department of Finance Canada, notice of ways and means motion of April 2023 (page modified 2023-04-17, read 2026-12-24): within one year after the end of the taxation year of the lender"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_owner_paid(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d jsonb;
  m jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'issue', x ->> 'party'), '[]'::jsonb) INTO d FROM jsonb_array_elements((public.tfai_invoice_latest(p_company, 'EXPENSE', per.id)).result -> 'documents') x
    WHERE (x -> 'owner_paid' = 'true'::jsonb OR x ->> 'payment' = 'OWNER_PAID') AND x ->> 'payment' <> 'NOT_NEEDED';
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day, x.ord), '[]'::jsonb) INTO m FROM public.tfai_register_movements(p_company, per.end_date) x WHERE x.day >= per.start_date
     AND CASE WHEN x.class = 'UNRESOLVED' THEN x.hint ELSE x.class END IN ('EXPENSE_PAID_BY_OWNER', 'EXPENSE_REIMBURSEMENT');
  IF d = '[]'::jsonb AND m = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Expenses paid by the owner', ARRAY['A receipt changes the account of the owner only when the ledger holds it. Receipts not in the ledger wait to be posted.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Receipts', 'Date:DATE|Supplier:TEXT|Number:TEXT|Amount:MONEY+|GST/HST credit:MONEY+|Cost:MONEY+|In the ledger:TEXT|Document:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'issue', x -> 'party', coalesce(x ->> 'number', ''), x -> 'value', x -> 'itc', (x ->> 'value')::bigint - coalesce((x ->> 'itc')::bigint, 0), CASE x ->> 'ledger' WHEN 'MATCHED' THEN 'Yes' WHEN 'DIFFERENCE' THEN 'With another amount' WHEN 'PROPOSED' THEN 'Perhaps, to be confirmed' ELSE 'No' END, public.tfai_register_file(p_company, public.tfai_uuid(x ->> 'source_id'))) ORDER BY n), '[]'::jsonb)
           FROM jsonb_array_elements(d) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Account of the owner', 'Person:TEXT|Day:DATE|Description:TEXT|Paid by the owner:MONEY+|Paid back:MONEY+|Status:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'name', x -> 'day', x -> 'descr', CASE WHEN (x ->> 'amount')::bigint > 0 THEN x -> 'amount' END, CASE WHEN (x ->> 'amount')::bigint < 0 THEN to_jsonb(-(x ->> 'amount')::bigint) END, CASE WHEN x ->> 'class' = 'UNRESOLVED' THEN 'Proposal, to be answered' ELSE 'Answered' END) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(m) WITH ORDINALITY z (x, n)))),
    '[{"figure": "Receipts", "sources": "Invoice check of the year, paid by the owner", "rule": "Functional design R1b, FU-48 and FU-68"},
      {"figure": "Account of the owner", "sources": "The general ledger export", "rule": "Functional design R1b, FU-68"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_dividends(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a jsonb;
  g jsonb;
  b jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('c', e.content, 'src', e.source_id, 'gaps', to_jsonb(public.tfai_register_dividend_gaps(e))) ORDER BY e.content ->> 'declared', e.id), '[]'::jsonb) INTO a FROM public.tfai_register_now(p_company, 'DIVIDEND') e
    WHERE (e.content ->> 'declared')::date BETWEEN per.start_date AND per.end_date OR (e.content ->> 'paid')::date BETWEEN per.start_date AND per.end_date;
  SELECT coalesce(jsonb_agg(jsonb_build_object('day', x.entry_date, 'text', x.description, 'account', x.account, 'amount', x.debit - x.credit) ORDER BY x.entry_date, x.ord), '[]'::jsonb) INTO g FROM public.tfai_invoice_gl(p_company, per.start_date, per.end_date) x JOIN public.tfai_invoice_roles(p_company) o ON o.account = x.account
    WHERE concat_ws(' ', o.account, o.name) ~* '\mdividends?\M' AND o.account NOT IN (SELECT i.account FROM public.tfai_register_income_accounts(p_company) i);
  SELECT coalesce(jsonb_agg(x ORDER BY x ->> 'date'), '[]'::jsonb) INTO b FROM public.tfai_invoice_lines(p_company, 'EXPENSE', per.start_date, per.end_date) x WHERE x ->> 'descr' ~* '\mdividends?\M';
  IF a = '[]'::jsonb AND g = '[]'::jsonb AND b = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Dividends declared and paid', ARRAY['A dividend is final only with a resolution on file, the class of the shares and the designation. The system never chooses the designation.', 'The T5 slips are drafts for the CPA and come with the CPA worksheets.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Dividends', 'Recipient:TEXT|Declared:DATE|Paid:DATE|Class of shares:TEXT|Amount:MONEY+|Designation:TEXT|Status:TEXT|Missing:TEXT|Resolution:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{c,recipient}', x #> '{c,declared}', x #> '{c,paid}', x #> '{c,shares}', x #> '{c,amount}', CASE x #>> '{c,designation}' WHEN 'ELIGIBLE' THEN 'Eligible' WHEN 'NOT_ELIGIBLE' THEN 'Not eligible' ELSE 'Open' END, CASE WHEN x -> 'gaps' = '[]'::jsonb THEN 'Final' ELSE 'Not final' END,
           (SELECT coalesce(string_agg(CASE y WHEN 'RESOLUTION' THEN 'Resolution' WHEN 'CLASS' THEN 'Class of shares' ELSE 'Designation' END, ', '), '') FROM jsonb_array_elements_text(x -> 'gaps') y), public.tfai_register_file(p_company, (x ->> 'src')::uuid)) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Ledger', 'Day:DATE|Description:TEXT|Ledger account:TEXT|Amount:MONEY+', (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'day', x -> 'text', x -> 'account', x -> 'amount') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(g) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Bank statements', 'Day:DATE|Description:TEXT|Account:TEXT|Amount:MONEY+', (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'date', x -> 'descr', x -> 'account', x -> 'val') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(b) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Compared', 'What:TEXT|Amount:MONEY', jsonb_build_array(
        jsonb_build_array('Declared in this year, register', (SELECT coalesce(sum((x #>> '{c,amount}')::bigint), 0) FROM jsonb_array_elements(a) x WHERE (x #>> '{c,declared}')::date BETWEEN per.start_date AND per.end_date)),
        jsonb_build_array('Dividend accounts of the ledger', (SELECT coalesce(sum((x ->> 'amount')::bigint), 0) FROM jsonb_array_elements(g) x)),
        jsonb_build_array('Paid in this year, register', (SELECT coalesce(sum((x #>> '{c,amount}')::bigint), 0) FROM jsonb_array_elements(a) x WHERE (x #>> '{c,paid}')::date BETWEEN per.start_date AND per.end_date)),
        jsonb_build_array('Lines of the bank statements that say dividend', (SELECT coalesce(sum((x ->> 'val')::bigint), 0) FROM jsonb_array_elements(b) x))))),
    '[{"figure": "Dividends", "sources": "The register of dividends with the resolutions", "rule": "Functional design R1b, FU-68; SHL-005, SHL-009"},
      {"figure": "Compared", "sources": "The general ledger export and the bank statements", "rule": "Functional design R1b, FU-68"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 3. parties and recurring payments (reports 10 and 11)
CREATE FUNCTION public.tfai_report_parties(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c text := ':TEXT|Documents:INT+|Without tax:MONEY+|GST/HST:MONEY+|Total:MONEY+|Open:MONEY+|Share %:DECIMAL|Remark:TEXT';
  a jsonb;
  b jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_array(p.party, p.documents, p.net, p.tax, p.total, p.open_minor, trim_scale(p.share)::text, CASE WHEN p.share > 25 THEN 'More than a quarter of the total' ELSE '' END)), '[]'::jsonb) INTO a FROM public.tfai_register_parties(p_company, 'INCOME', per.id) p;
  SELECT coalesce(jsonb_agg(jsonb_build_array(p.party, p.documents, p.net, p.tax, p.total, p.open_minor, trim_scale(p.share)::text, CASE WHEN p.share > 25 THEN 'More than a quarter of the total' ELSE '' END)), '[]'::jsonb) INTO b FROM public.tfai_register_parties(p_company, 'EXPENSE', per.id) p;
  IF a = '[]'::jsonb AND b = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Customers and suppliers', ARRAY['Totals of the invoices and receipts of the last invoice check of this year.',
      'T4A: the CRA asks for a slip for services of more than $500 paid in a calendar year, also when the payee is a corporation; goods do not count. You answer for each supplier on the page Registers. A payee outside Canada is a question for the CPA (T4A-NR).'],
    jsonb_build_array(public.tfai_cost_sheet('Customers', 'Customer' || c, a), public.tfai_cost_sheet('Suppliers', 'Supplier' || c, b),
      public.tfai_cost_sheet('T4A question', 'Calendar year:TEXT|Supplier:TEXT|Documents:INT|Paid without tax:MONEY|T4A:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(y::text, q.party, q.documents, q.paid, CASE q.answer WHEN 'YES' THEN 'Yes' WHEN 'NO' THEN 'No' ELSE 'Not answered' END) ORDER BY y, q.paid DESC, q.party), '[]'::jsonb) FROM generate_series(extract(year FROM per.start_date)::int, extract(year FROM least(per.end_date, public.tfai_today()))::int) y CROSS JOIN LATERAL public.tfai_register_payees(p_company, y) q))),
    '[{"figure": "Totals", "sources": "The invoices of folders 27 and 28, last invoice check", "rule": "Functional design R1b, FU-69"},
      {"figure": "T4A question", "sources": "Payments on the bank and card statements and your answers", "rule": "CRA, reporting fees for service (modified 2026-04-14) and fees or other amounts for services (modified 2026-06-25), read 2026-12-24"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_recurring(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE a jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_array(r.payee, CASE r.every WHEN 'WEEK' THEN 'Every week' WHEN 'TWO_WEEKS' THEN 'Every two weeks' WHEN 'MONTH' THEN 'Every month' WHEN 'QUARTER' THEN 'Every quarter' ELSE 'Every year' END, r.account, r.times, r.total, r.last_day, r.last_minor, r.before_minor, r.last_minor - r.before_minor,
           CASE WHEN NOT r.stopped THEN r.next_day END, CASE WHEN r.stopped THEN 'Stopped: expected on ' || r.next_day || ' and not found' WHEN r.last_minor <> r.before_minor THEN 'The amount changed' ELSE '' END) ORDER BY r.stopped, r.payee, r.last_minor DESC), '[]'::jsonb) INTO a
    FROM public.tfai_register_recurring(p_company, least(per.end_date, public.tfai_today())) r WHERE r.last_day >= per.start_date;
  IF a = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Recurring payments', ARRAY['Payments to the same payee at a steady interval on the bank and card statements of the 400 days before the end of the year. Payments to the CRA are in the report about its accounts.'],
    jsonb_build_array(public.tfai_cost_sheet('Recurring payments', 'Payee:TEXT|Rhythm:TEXT|Account:TEXT|Times:INT|Paid in 400 days:MONEY+|Last on:DATE|Last amount:MONEY|Amount before:MONEY|Change:MONEY|Next expected:DATE|Remark:TEXT', a)),
    '[{"figure": "Payments", "sources": "The bank and card statements", "rule": "Functional design R1b, FU-69: three times or more, yearly twice"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 4. CRA, reconciliation and foreign currency (reports 13, 16 and 18)
CREATE FUNCTION public.tfai_report_cra(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE a jsonb;
BEGIN
  WITH x AS (
    SELECT 1 AS o, 'Corporate income tax' AS acc, c.day, c.what, c.period_end, c.amount, c.balance, c.stated, c.note, c.n FROM public.tfai_register_cra(p_company, 'INCOME_TAX', least(per.end_date, public.tfai_today())) WITH ORDINALITY c (day, what, period_end, amount, balance, stated, item_id, note, n)
    UNION ALL SELECT 2, 'Payroll deductions', c.day, c.what, c.period_end, c.amount, c.balance, c.stated, c.note, c.n FROM public.tfai_register_cra(p_company, 'PAYROLL', least(per.end_date, public.tfai_today())) WITH ORDINALITY c (day, what, period_end, amount, balance, stated, item_id, note, n)
    UNION ALL SELECT 3, 'GST/HST', g.day, g.kind, g.to_date, g.amount, g.balance::bigint, e.amount_minor, e.reason, g.n FROM public.tfai_gst_account(p_company) WITH ORDINALITY g (event_id, day, kind, to_date, amount, balance, n) LEFT JOIN public.tfai_gst_event e ON e.id = g.event_id AND e.kind = 'BALANCE' WHERE g.day <= per.end_date
    UNION ALL SELECT 3, 'GST/HST', e.day, e.kind, NULL, 0, (SELECT g.balance::bigint FROM public.tfai_gst_account(p_company) WITH ORDINALITY g (event_id, day, kind, to_date, amount, balance, n) WHERE g.day <= e.day ORDER BY g.n DESC LIMIT 1), e.amount_minor, e.reason, 100000 + e.id
                FROM public.tfai_gst_events(p_company) e WHERE e.kind = 'BALANCE' AND e.day <= per.end_date AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_account(p_company) g WHERE g.event_id = e.id))
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.o, x.day, x.n), '[]'::jsonb) INTO a FROM x;
  IF a = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Accounts with the CRA', ARRAY['A plus is owed to the CRA, a minus is owed to the company. A payment is not a tax cost.', 'An assessment stands with its own amount; a reassessment changes it by the difference. Letters without an entry are not in these figures.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Summary', 'Account:TEXT|Balance at start:MONEY+|Owed or assessed:MONEY+|Paid or refunded:MONEY+|Balance at end:MONEY+|Balance stated by the CRA:MONEY|Stated on:DATE|Difference on that day:MONEY|Remark:TEXT',
        (SELECT jsonb_agg(jsonb_build_array(k.acc, coalesce(q.s, 0), coalesce(q.p, 0), coalesce(q.m, 0), coalesce(q.s, 0) + coalesce(q.p, 0) + coalesce(q.m, 0), t -> 'stated', t ->> 'day', (t ->> 'balance')::bigint - (t ->> 'stated')::bigint,
             CASE WHEN q.n = 0 THEN 'No data' WHEN t IS NULL THEN 'Not compared, no balance stated' WHEN t ->> 'balance' = t ->> 'stated' THEN 'Agrees' ELSE 'Differs' END) ORDER BY k.o)
           FROM (VALUES (1, 'Corporate income tax'), (2, 'Payroll deductions'), (3, 'GST/HST')) k (o, acc)
           CROSS JOIN LATERAL (SELECT count(*) AS n, sum((x ->> 'amount')::bigint) FILTER (WHERE (x ->> 'day')::date < per.start_date)::bigint AS s, sum((x ->> 'amount')::bigint) FILTER (WHERE (x ->> 'day')::date >= per.start_date AND x ->> 'what' NOT IN ('PAID', 'PAYMENT', 'INSTALMENT', 'REMITTED', 'REFUND'))::bigint AS p,
                                      sum((x ->> 'amount')::bigint) FILTER (WHERE (x ->> 'day')::date >= per.start_date AND x ->> 'what' IN ('PAID', 'PAYMENT', 'INSTALMENT', 'REMITTED', 'REFUND'))::bigint AS m FROM jsonb_array_elements(a) x WHERE (x ->> 'o')::int = k.o) q
           LEFT JOIN LATERAL (SELECT x AS t FROM jsonb_array_elements(a) WITH ORDINALITY z (x, i) WHERE (x ->> 'o')::int = k.o AND x ->> 'stated' IS NOT NULL ORDER BY i DESC LIMIT 1) l ON true)),
      public.tfai_cost_sheet('Movements', 'Account:TEXT|Day:DATE|What:TEXT|Period ending:DATE|Amount:MONEY|Balance:MONEY|Stated by the CRA:MONEY|Note:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'acc', x -> 'day', public.tfai_register_word(x ->> 'what'), x -> 'period_end', x -> 'amount', x -> 'balance', x -> 'stated', x -> 'note') ORDER BY i), '[]'::jsonb) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, i) WHERE (x ->> 'day')::date >= per.start_date)),
      public.tfai_cost_sheet('Letters without an entry', 'Received:DATE|File:TEXT', (SELECT coalesce(jsonb_agg(jsonb_build_array(f.uploaded, f.name) ORDER BY f.uploaded, f.name), '[]'::jsonb) FROM public.tfai_register_files(p_company) f WHERE f.folder = 'CRA_REPORT' AND NOT f.used))),
    '[{"figure": "Corporate income tax", "sources": "What you recorded from the letters of the CRA", "rule": "Functional design R1b, FU-70"},
      {"figure": "Payroll deductions", "sources": "The pay runs and their payments on the bank statements", "rule": "Functional design R1b, FU-46 and FU-70"},
      {"figure": "GST/HST", "sources": "Returns, assessments and payments you recorded", "rule": "Functional design R1b, FU-58"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_bank_summary(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE a jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('acc', x.display_name, 'kind', x.kind, 'cur', x.currency, 'month', m::date, 'closing', s.closing_minor, 'end', s.period_end, 'st', q.st, 'led', r.ledger_balance_minor, 'lcur', r.cmp, 'un', q.st ->> 'unexplained') ORDER BY x.display_name, x.id, m), '[]'::jsonb) INTO a
    FROM public.tfai_account x CROSS JOIN generate_series(date_trunc('month', per.start_date), date_trunc('month', least(per.end_date, public.tfai_today())), interval '1 month') m
    LEFT JOIN LATERAL (SELECT z.closing_minor, z.period_end FROM public.tfai_recon_statements(p_company, x.id) z WHERE z.period_end BETWEEN m::date AND (m + interval '1 month')::date - 1 ORDER BY z.period_end DESC LIMIT 1) s ON true
    CROSS JOIN LATERAL (SELECT public.tfai_recon_month_state(p_company, x.id, m::date) AS st) q
    LEFT JOIN LATERAL (SELECT u.ledger_balance_minor, CASE WHEN x.currency = coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') THEN x.currency ELSE NULL END AS cmp FROM public.tfai_recon_run u WHERE u.company_id = p_company AND u.id = (q.st ->> 'run_id')::uuid) r ON true
   WHERE x.company_id = p_company AND x.kind IN ('BANK', 'CARD') AND EXISTS (SELECT 1 FROM public.tfai_recon_statements(p_company, x.id) z WHERE z.period_start <= per.end_date) AND EXISTS (SELECT 1 FROM public.tfai_recon_statements(p_company, x.id) z WHERE z.period_end >= per.start_date);
  IF a = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Bank and card reconciliation', ARRAY['One line for each account and month. The report of a month itself comes from the page Reconciliation.', 'Amounts of an account stand in its own currency.'],
    jsonb_build_array(
      public.tfai_cost_sheet('By month', 'Account:TEXT|Kind:TEXT|Currency:TEXT|Month:TEXT|Statement to:DATE|Closing balance of the statement:DECIMAL|Ledger balance:DECIMAL|Unexplained:DECIMAL|Status:TEXT',
        (SELECT jsonb_agg(jsonb_build_array(x -> 'acc', public.tfai_register_word(x ->> 'kind'), x -> 'cur', to_char((x ->> 'month')::date, 'YYYY-MM'), x -> 'end', public.tfai_minor_decimal((x ->> 'closing')::bigint, x ->> 'cur'), CASE WHEN x ->> 'lcur' IS NOT NULL THEN public.tfai_minor_decimal((x ->> 'led')::bigint, x ->> 'lcur') END, x -> 'un',
             CASE WHEN x ->> 'end' IS NULL THEN 'No statement' ELSE CASE x #>> '{st,state}' WHEN 'NO_RUN' THEN 'Not reconciled' WHEN 'COMPLETE' THEN 'Reconciled' WHEN 'STALE' THEN 'Changed since, run it again' ELSE 'Open items' END END) ORDER BY n) FROM jsonb_array_elements(a) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('By account', 'Account:TEXT|Months:INT|Reconciled:INT|Not reconciled or open:INT|Without a statement:INT',
        (SELECT jsonb_agg(jsonb_build_array(q.a, q.n, q.c, q.o, q.m) ORDER BY q.a) FROM (SELECT x ->> 'acc' AS a, count(*) n, count(*) FILTER (WHERE x ->> 'end' IS NOT NULL AND x #>> '{st,state}' = 'COMPLETE') c, count(*) FILTER (WHERE x ->> 'end' IS NOT NULL AND x #>> '{st,state}' <> 'COMPLETE') o, count(*) FILTER (WHERE x ->> 'end' IS NULL) m FROM jsonb_array_elements(a) x GROUP BY 1) q))),
    '[{"figure": "Statement and ledger balance", "sources": "The statements and the last reconciliation of each month", "rule": "Functional design R1b, FU-24 and FU-70"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_foreign(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f text := coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
  l jsonb;
  d jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_object('day', t.posted_on, 'acc', a.display_name, 'descr', t.description, 'x', v, 'out', public.tfai_line_out(a.kind, t.effect),
           'rate', CASE WHEN (v ->> 'txn_minor')::bigint > 0 THEN round((v ->> 'value_minor')::numeric / power(10::numeric, 2) / ((v ->> 'txn_minor')::numeric / power(10::numeric, c.exponent)), 6) END) ORDER BY t.posted_on, a.display_name, t.line_no, t.id), '[]'::jsonb) INTO l
    FROM public.tfai_account a CROSS JOIN LATERAL public.tfai_recon_statements(p_company, a.id) s JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.statement_id = s.id
    CROSS JOIN LATERAL public.tfai_recon_fx(p_company, t.id, f, (public.tfai_recon_rules_current(p_company)).fx_rates) v LEFT JOIN public.tfai_currency c ON c.code = v ->> 'txn_currency'
   WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD') AND t.posted_on BETWEEN per.start_date AND per.end_date AND t.duplicate_of_id IS NULL AND v IS NOT NULL;
  -- the value of the invoice check is the settled amount once an invoice is paid; the difference needs the value at the rate of the invoice day
  SELECT coalesce(jsonb_agg(jsonb_build_object('side', q.side, 'd', x, 'paid', p.v, 'value', round((x ->> 'total')::numeric * (x #>> '{rate,rate}')::numeric * 100 / power(10::numeric, c.exponent))) ORDER BY x ->> 'issue', x ->> 'party'), '[]'::jsonb) INTO d
    FROM unnest('{EXPENSE,INCOME}'::text[]) q (side) CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(p_company, q.side, per.id)).result -> 'documents') x
    CROSS JOIN LATERAL (SELECT CASE WHEN x ->> 'payment' = 'PAID' THEN round(sum(y.amount))::bigint END AS v FROM public.tfai_register_paid(x, f) y) p
    LEFT JOIN public.tfai_currency c ON c.code = x ->> 'cur' WHERE x ->> 'cur' <> f AND x ->> 'payment' <> 'NOT_NEEDED';
  IF l = '[]'::jsonb AND d = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Foreign currency', ARRAY['The amount settled on the statement wins over a published rate. A line without a rate is listed; no rate is filled in.', 'An exchange difference is shown for an invoice that is fully paid: a plus is a gain for an invoice you issued and a loss for a bill.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Statement lines', 'Date:DATE|Account:TEXT|Description:TEXT|Direction:TEXT|Currency:TEXT|Amount:DECIMAL|Rate:DECIMAL|Day of the rate:DATE|Source of the rate:TEXT|Value in CAD:MONEY',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'day', x -> 'acc', x -> 'descr', CASE WHEN (x ->> 'out')::boolean THEN 'Out' ELSE 'In' END, x #> '{x,txn_currency}', public.tfai_minor_decimal((x #>> '{x,txn_minor}')::bigint, x #>> '{x,txn_currency}'), trim_scale((x ->> 'rate')::numeric)::text, coalesce(x #> '{x,rate_date}', x -> 'day'),
           CASE x #>> '{x,basis}' WHEN 'STATEMENT_SETTLEMENT' THEN 'Amount in CAD on the statement' WHEN 'SETTLEMENT_EVIDENCE' THEN 'Recorded settlement' WHEN 'RATE_RULE' THEN coalesce(x #>> '{x,source}', 'Recorded rate') || CASE WHEN (x #>> '{x,rate_date}')::date < (x ->> 'day')::date - 4 THEN '. Too old for this day: record the rate of the day' ELSE '' END ELSE 'No rate' END, x #> '{x,value_minor}') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(l) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Invoices', 'Date:DATE|Side:TEXT|Party:TEXT|Number:TEXT|Currency:TEXT|Amount:DECIMAL|Rate:DECIMAL|Value in CAD:MONEY|Settled in CAD:MONEY|Exchange difference:MONEY+|Status:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x #> '{d,issue}', CASE x ->> 'side' WHEN 'INCOME' THEN 'Issued' ELSE 'Received' END, x #> '{d,party}', coalesce(x #>> '{d,number}', ''), x #> '{d,cur}', public.tfai_minor_decimal((x #>> '{d,total}')::bigint, x #>> '{d,cur}'),
           trim_scale((x #>> '{d,rate,rate}')::numeric)::text, x -> 'value', x -> 'paid', (x ->> 'paid')::bigint - (x ->> 'value')::bigint, CASE WHEN x ->> 'value' IS NULL THEN 'No rate' ELSE public.tfai_register_word(x #>> '{d,payment}') END) ORDER BY n), '[]'::jsonb)
           FROM jsonb_array_elements(d) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Without a rate', 'Date:DATE|What:TEXT|Currency:TEXT|Amount:DECIMAL',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(q.a, q.b, q.c, q.d) ORDER BY q.a, q.b), '[]'::jsonb) FROM (
           SELECT x ->> 'day' a, x ->> 'descr' b, x #>> '{x,txn_currency}' c, public.tfai_minor_decimal((x #>> '{x,txn_minor}')::bigint, x #>> '{x,txn_currency}') d FROM jsonb_array_elements(l) x WHERE x #>> '{x,value_minor}' IS NULL
           UNION ALL SELECT x #>> '{d,issue}', concat_ws(' ', x #>> '{d,party}', x #>> '{d,number}'), x #>> '{d,cur}', public.tfai_minor_decimal((x #>> '{d,total}')::bigint, x #>> '{d,cur}') FROM jsonb_array_elements(d) x WHERE x ->> 'value' IS NULL) q))),
    '[{"figure": "Value in CAD", "sources": "The statements, recorded settlements and rates", "rule": "OD-074 and OD-075: the rate of the transaction date, the last business day before it for weekends and holidays"},
      {"figure": "Exchange difference", "sources": "Invoice check of the year", "rule": "Functional design R1b, FU-70: settled value less value on the day of the invoice"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 5. management estimates (reports 19 and 20)
CREATE FUNCTION public.tfai_report_results(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from date := date_trunc('month', per.start_date)::date;
  v_months date[];
  v_cols text;
  r jsonb;
  k jsonb;
BEGIN
  v_months := ARRAY(SELECT g::date FROM generate_series(v_from, per.end_date, interval '1 month') g ORDER BY 1);
  SELECT coalesce(jsonb_object_agg(m, public.tfai_register_month_known(p_company, m)), '{}'::jsonb) INTO k FROM (SELECT unnest(v_months) AS m UNION SELECT (unnest(v_months) - interval '1 year')::date) q;
  IF NOT EXISTS (SELECT 1 FROM unnest(v_months) m WHERE (k ->> m::text)::boolean) THEN RETURN NULL; END IF;
  SELECT coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) INTO r FROM public.tfai_register_results(p_company, (v_from - interval '1 year')::date, per.end_date) x;
  v_cols := ':TEXT|' || (SELECT string_agg(to_char(m, 'YYYY-MM') || ':MONEY+', '|' ORDER BY m) FROM unnest(v_months) m) || '|Total:MONEY+';
  RETURN public.tfai_register_spec(p_company, per, 'Monthly results', ARRAY['Management estimate, not a financial statement. Year-end entries of the CPA are not in it.', 'A month that the ledger export does not cover is empty, not zero.', 'Accounts are sorted into income and cost by their type in the chart of accounts.'],
    jsonb_build_array(
      public.tfai_cost_sheet('By month', 'Month:TEXT|Income:MONEY+|Cost:MONEY+|Result:MONEY+|Income one year before:MONEY+|Cost one year before:MONEY+|Result one year before:MONEY+|Bank accounts at month end:MONEY',
        (SELECT jsonb_agg(jsonb_build_array(to_char(m, 'YYYY-MM'), CASE WHEN q.now THEN q.i END, CASE WHEN q.now THEN q.c END, CASE WHEN q.now THEN q.i - q.c END, CASE WHEN q.old THEN q.pi END, CASE WHEN q.old THEN q.pc END, CASE WHEN q.old THEN q.pi - q.pc END, public.tfai_register_cash(p_company, (m + interval '1 month')::date - 1)) ORDER BY m)
           FROM unnest(v_months) m CROSS JOIN LATERAL (SELECT (k ->> m::text)::boolean AS now, (k ->> (m - interval '1 year')::date::text)::boolean AS old,
             coalesce(sum((x ->> 'amount')::bigint) FILTER (WHERE x ->> 'side' = 'INCOME' AND x ->> 'month' = m::text), 0)::bigint AS i, coalesce(sum((x ->> 'amount')::bigint) FILTER (WHERE x ->> 'side' = 'COST' AND x ->> 'month' = m::text), 0)::bigint AS c,
             coalesce(sum((x ->> 'amount')::bigint) FILTER (WHERE x ->> 'side' = 'INCOME' AND x ->> 'month' = (m - interval '1 year')::date::text), 0)::bigint AS pi, coalesce(sum((x ->> 'amount')::bigint) FILTER (WHERE x ->> 'side' = 'COST' AND x ->> 'month' = (m - interval '1 year')::date::text), 0)::bigint AS pc
             FROM jsonb_array_elements(r) x) q)),
      public.tfai_cost_sheet('Income by account', 'Account' || v_cols, public.tfai_register_result_rows(r, 'INCOME', v_months, k)), public.tfai_cost_sheet('Cost by account', 'Account' || v_cols, public.tfai_register_result_rows(r, 'COST', v_months, k))),
    '[{"figure": "Income and cost", "sources": "The general ledger export", "rule": "Functional design R1b, FU-71"}, {"figure": "Bank accounts", "sources": "Closing balances of the statements that end on the last day of the month, accounts in CAD", "rule": "Functional design R1b, FU-71"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_register_result_rows(r jsonb, p_side text, p_months date[], k jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_array(q.a) || q.m || jsonb_build_array(q.t) ORDER BY q.a), '[]'::jsonb) FROM (
    SELECT concat_ws(' ', a.account, nullif(a.name, '')) AS a, a.t, (SELECT jsonb_agg(CASE WHEN (k ->> m::text)::boolean THEN coalesce((SELECT sum((x ->> 'amount')::bigint) FROM jsonb_array_elements(r) x WHERE x ->> 'account' = a.account AND x ->> 'side' = p_side AND x ->> 'month' = m::text), 0) END ORDER BY m) FROM unnest(p_months) m) AS m
      FROM (SELECT x ->> 'account' AS account, min(x ->> 'name') AS name, sum((x ->> 'amount')::bigint)::bigint AS t FROM jsonb_array_elements(r) x WHERE x ->> 'side' = p_side AND (x ->> 'month')::date = ANY (p_months) AND (k ->> (x ->> 'month'))::boolean GROUP BY 1) a) q
$fn$;

CREATE FUNCTION public.tfai_report_forecast(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE f jsonb;
BEGIN
  IF public.tfai_today() NOT BETWEEN per.start_date AND per.end_date THEN RETURN NULL; END IF;
  f := public.tfai_register_forecast(p_company);
  IF f -> 'accounts' = '[]'::jsonb AND f -> 'items' = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_register_spec(p_company, per, 'Cash forecast, 13 weeks', ARRAY['Management estimate from ' || (f ->> 'from') || ' to ' || (f ->> 'to') || '. It holds what is known to come, on the day it is due; new sales and new costs are not in it.', 'Read it together with the sheet Assumptions.'],
    jsonb_build_array(
      public.tfai_cost_sheet('By week', 'Week:INT|From:DATE|To:DATE|In:MONEY+|Out:MONEY+|Balance at end of week:MONEY', (SELECT jsonb_agg(jsonb_build_array(x -> 'week', x -> 'from', x -> 'to', x -> 'in', x -> 'out', x -> 'balance') ORDER BY n) FROM jsonb_array_elements(f -> 'weeks') WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Start', 'Account:TEXT|Statement to:DATE|Balance:MONEY+', (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'account', x -> 'day', x -> 'balance') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(f -> 'accounts') WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('What is in it', 'Week:INT|Day:DATE|What:TEXT|Party:TEXT|In:MONEY+|Out:MONEY+|Remark:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'week', x -> 'day', CASE x ->> 'kind' WHEN 'INVOICE' THEN 'Invoice you issued' WHEN 'BILL' THEN 'Bill to pay' WHEN 'CARD' THEN 'Balance of the card' WHEN 'RECURRING' THEN 'Recurring payment' WHEN 'REMITTANCE' THEN 'Payroll remittance' WHEN 'GST' THEN 'GST/HST' WHEN 'LOAN' THEN 'Loan or lease' WHEN 'DIVIDEND' THEN 'Dividend' ELSE 'Corporate income tax' END,
           x -> 'party', CASE x ->> 'side' WHEN 'IN' THEN x -> 'amount' END, CASE x ->> 'side' WHEN 'OUT' THEN x -> 'amount' END, CASE WHEN x ? 'late' THEN 'Late; the day is an assumption' WHEN x ? 'since' THEN 'Due since the last statement; not seen on one yet' ELSE '' END) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(f -> 'items') WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Assumptions', 'Assumption:TEXT|Number:INT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(CASE x ->> 'code' WHEN 'NO_BALANCE' THEN 'A bank account in CAD has no statement: the balance at the start is not known' WHEN 'OLD_BALANCE' THEN 'The last statement of an account is older than 35 days' WHEN 'LATE' THEN 'Late amounts are paid in one week, late invoices of customers in two weeks'
             WHEN 'CARD_IN_TWO_WEEKS' THEN 'The balance of a card is paid in two weeks; its later payments count on the day of the purchase' WHEN 'NOT_CHECKED' THEN 'Invoices whose payment is not checked or not confirmed are left out' WHEN 'FOREIGN_ACCOUNTS' THEN 'Accounts in another currency are left out'
             WHEN 'FOREIGN_LOANS' THEN 'Loans in another currency are left out' WHEN 'MATURES' THEN 'Investments that mature in this time are left out; they may be renewed' WHEN 'SINCE' THEN 'Payments due between the last statement and today are taken as made; they stand in the first week' WHEN 'DISPUTED' THEN 'Disputed invoices are left out'
             WHEN 'LEASE_NO_END' THEN 'A lease without a rate and a number of payments goes on; enter the number of payments, or a balance of zero when it is over'
             WHEN 'CARD_PAID' THEN 'A payment to a card after its last statement is taken off its balance' ELSE 'The balance of the corporate income tax is paid in one week' END, x -> 'n') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(f -> 'assumptions') WITH ORDINALITY z (x, n)))),
    '[{"figure": "Start", "sources": "The last closing balance of each bank account in CAD", "rule": "Functional design R1b, FU-71"},
      {"figure": "In and out", "sources": "Open invoices, recurring payments, payroll, GST/HST, loans, dividends and the CRA account", "rule": "Functional design R1b, FU-71"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 6. the places it hooks into
CREATE FUNCTION public.tfai_register_lead_days(p_company uuid, p_key text) RETURNS int[]
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT coalesce((SELECT ARRAY(SELECT z::int FROM jsonb_array_elements_text(e.content -> 'lead_days') z) FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e WHERE left(e.item_id::text, 8) = split_part(p_key, '/', 1) AND e.content ? 'lead_days' LIMIT 1), '{90,30,7}') $fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('VEHICLE_COSTS', '23', 'Vehicle parking and tolls', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_vehicle')$a$,
$a$    ('VEHICLE_COSTS', '23', 'Vehicle parking and tolls', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_vehicle'),
    ('FIXED_ASSETS', '01', 'Fixed asset register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_assets'),
    ('DEFERRALS', '02', 'Prepaid and accrued amounts', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_deferrals'),
    ('INVESTMENTS', '03', 'Investments and slips received', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_investments'),
    ('LOANS', '04', 'Loans and leases', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_loans'),
    ('SHAREHOLDER_ACCOUNTS', '05', 'Shareholder accounts', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_shareholders'),
    ('OWNER_PAID', '06', 'Expenses paid by the owner', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_owner_paid'),
    ('DIVIDENDS', '07', 'Dividends declared and paid', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_dividends'),
    ('PARTIES', '10', 'Customers and suppliers', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_parties'),
    ('RECURRING_PAYMENTS', '11', 'Recurring payments', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_recurring'),
    ('CRA_ACCOUNTS', '13', 'Accounts with the CRA', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_cra'),
    ('RECONCILIATION_SUMMARY', '16', 'Bank and card reconciliation', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_bank_summary'),
    ('FOREIGN_CURRENCY', '18', 'Foreign currency', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_foreign'),
    ('MONTHLY_RESULTS', '19', 'Monthly results', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_results'),
    ('CASH_FORECAST', '20', 'Cash forecast 13 weeks', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_forecast')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('REGISTERS_SET', 'EVENT', true, 'Registers: ' || coalesce(d ->> 'entries', '0') || ' entries recorded (' || coalesce(d ->> 'kinds', '') || ').'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'calendar_list', 'calendar_update', 'calendar_mark', 'calendar_set') THEN$a$,
$a$'calendar_list', 'calendar_update', 'calendar_mark', 'calendar_set', 'register_set', 'register_list') THEN$a$],
    ['public.tfai_calendar_rules()',
$a$'2026-12-01', '2026-12-24', 'First version')$a$,
$a$'2026-12-01', '2026-12-24', 'First version'),
    ('SHAREHOLDER-LOAN', 1, 'Shareholder loan repayment', '{"months": 12}',
     'https://fin.canada.ca/drleg-apl/2023/nwmm-amvm-0423-n-eng.html', '2023-04-17', '2026-12-24', 'First version')$a$],
    ['public.tfai_calendar_title(text, text, date, date)',
$a$CASE WHEN p_rule IN ('T4', 'T5') THEN$a$,
$a$CASE WHEN p_rule = 'SHAREHOLDER-LOAN' THEN ', advance of ' || split_part(p_key, '/', 2) WHEN p_rule IN ('T4', 'T5') THEN$a$],
    ['public.tfai_calendar_why(text)',
$a$WHEN 'REPLACED' THEN$a$,
$a$WHEN 'LOAN_REPAID' THEN 'The amount was repaid' WHEN 'REPLACED' THEN$a$],
    ['public.tfai_calendar_expected(uuid, date, date)',
$a$l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM p.pay_date) = k);$a$,
$a$l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM p.pay_date) = k)
        OR q.id = 'T5' AND EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE extract(year FROM (e.content ->> 'paid')::date) = k);$a$],
    ['public.tfai_calendar_expected(uuid, date, date)',
$a$format('The last day of February after the calendar year %s.', k) END;
      RETURN NEXT;
    END LOOP;
  END LOOP;$a$,
$a$format('The last day of February after the calendar year %s.', k) END;
      RETURN NEXT;
    END LOOP;
  END LOOP;

  -- SHL-011: what a shareholder owes; the page Registers names the person and the amount, the calendar does not
  r := public.tfai_calendar_rule('SHAREHOLDER-LOAN');
  rule_id := 'SHAREHOLDER-LOAN'; rule_version := r.version;
  FOR q IN SELECT * FROM public.tfai_register_loan_days(p_company, p_from, p_to) LOOP
    period_key := q.period_key; from_date := q.advanced; to_date := q.year_end; day := q.due;
    state := CASE WHEN q.open THEN 'OPEN' ELSE 'NOT_APPLICABLE' END; why := CASE WHEN NOT q.open THEN 'LOAN_REPAID' END;
    note := CASE WHEN q.open THEN format('One year after the end of the tax year %s in which the money was advanced. The page Registers names the person and the amount. The CPA confirms the day and the exceptions.', q.year_end) ELSE public.tfai_calendar_why(why) || '.' END;
    RETURN NEXT;
  END LOOP;$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$(SELECT min(n) FROM unnest(c.remind_days) n WHERE n >= q.due - v_today AND q.due >= v_today)$a$,
$a$(SELECT min(n) FROM unnest(q.days) n WHERE n >= q.due - v_today AND q.due >= v_today)$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$d.from_date, d.to_date) AS title, d.due FROM$a$,
$a$d.from_date, d.to_date) AS title, d.due,
             CASE WHEN d.rule_id = 'SHAREHOLDER-LOAN' THEN public.tfai_register_lead_days(p_company, d.period_key) ELSE c.remind_days END AS days FROM$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$r.period_to, r.due FROM public.tfai_calendar_remittances(p_company) r) q$a$,
$a$r.period_to, r.due, c.remind_days FROM public.tfai_calendar_remittances(p_company) r) q$a$],
    ['public.tfai_calendar_remind(uuid)',
$a$(SELECT max(n) FROM unnest(c.remind_days) n)$a$,
$a$(SELECT max(n) FROM unnest(q.days) n)$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

-- ---------------------------------------------------------------------------- 7. tools
CREATE FUNCTION public.tfai_tool_register_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('register_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_register_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_register_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_register_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

REVOKE ALL ON FUNCTION
  public.tfai_register_fields(), public.tfai_register_boxes(), public.tfai_register_value(text, text, text, jsonb, text, int), public.tfai_register_now(uuid, text),
  public.tfai_register_check(uuid, uuid, text, jsonb, int), public.tfai_register_name(text, jsonb), public.tfai_register_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_register(uuid, jsonb), public.tfai_register_year_end(uuid, date), public.tfai_register_months(date, date),
  public.tfai_register_ledger(uuid, text, date), public.tfai_register_taken(uuid, jsonb, date), public.tfai_register_asset_year(uuid, jsonb, date, date),
  public.tfai_register_asset_gaps(uuid, uuid), public.tfai_register_deferred(jsonb, date), public.tfai_register_accrued(jsonb, date),
  public.tfai_register_income_accounts(uuid), public.tfai_register_income(uuid, int), public.tfai_register_schedule(jsonb, date), public.tfai_register_paid(jsonb, text),
  public.tfai_register_loan_balance(jsonb, date), public.tfai_register_opening(uuid, jsonb), public.tfai_register_movements(uuid, date),
  public.tfai_register_lots(uuid, uuid, date), public.tfai_register_loan_days(uuid, date, date), public.tfai_register_dividend_gaps(public.tfai_register_entry),
  public.tfai_register_parties(uuid, text, uuid), public.tfai_register_payees(uuid, int), public.tfai_register_rhythm(int[]), public.tfai_register_recurring(uuid, date),
  public.tfai_register_cra(uuid, text, date), public.tfai_register_results(uuid, date, date), public.tfai_register_month_known(uuid, date),
  public.tfai_register_cash(uuid, date), public.tfai_register_forecast(uuid), public.tfai_register_account_gaps(uuid, public.tfai_fiscal_period),
  public.tfai_register_files(uuid), public.tfai_register_documents(uuid), public.tfai_register_problems(uuid, public.tfai_fiscal_period),
  public.tfai_register_json(uuid, public.tfai_register_entry, public.tfai_fiscal_period), public.tfai_register_list_do(uuid, bigint, jsonb),
  public.tfai_register_word(text), public.tfai_register_spec(uuid, public.tfai_fiscal_period, text, text[], jsonb, jsonb), public.tfai_register_file(uuid, uuid),
  public.tfai_register_account_sheet(uuid, public.tfai_fiscal_period, text), public.tfai_report_assets(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_deferrals(uuid, int, public.tfai_fiscal_period), public.tfai_report_investments(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_loans(uuid, int, public.tfai_fiscal_period), public.tfai_report_shareholders(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_owner_paid(uuid, int, public.tfai_fiscal_period), public.tfai_report_dividends(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_parties(uuid, int, public.tfai_fiscal_period), public.tfai_report_recurring(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_cra(uuid, int, public.tfai_fiscal_period), public.tfai_report_bank_summary(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_foreign(uuid, int, public.tfai_fiscal_period), public.tfai_report_results(uuid, int, public.tfai_fiscal_period),
  public.tfai_register_result_rows(jsonb, text, date[], jsonb), public.tfai_report_forecast(uuid, int, public.tfai_fiscal_period),
  public.tfai_register_lead_days(uuid, text), public.tfai_tool_register_set(jsonb), public.tfai_tool_register_list(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_register_set_do(uuid, bigint, jsonb), public.tfai_register_list_do(uuid, bigint, jsonb), public.tfai_tool_register_set(jsonb),
  public.tfai_tool_register_list(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('register_set', 'tfai_tool_register_set', 'DENY_REGISTER_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{entries}',
   'Record entries in the registers of the company, up to 100 in one call. entries: a list of {kind, values, source_id, reason}, or with item_id to change an entry (only the changed values, reason needed), or {item_id, withdraw true, '
   || 'reason} for an entry that was wrong. kind: ASSET (fixed asset), DEFERRAL (prepaid or accrued amount), INVESTMENT, LOAN (loan, lease, credit line, money lent), SHAREHOLDER (person with the ledger account of that person), MOVEMENT '
   || '(key and class of a posting on such an account, from register_list), DIVIDEND, PAYEE (t4a YES or NO for a supplier), CRA (assessment, instalment, amount paid, refund, interest, penalty or balance of the INCOME_TAX or PAYROLL '
   || 'account), SLIP (T5, T3, T5008 or another slip received, from Inbox folder 25-Tax-Form; boxes {box: amount}). register_list gives the fields of each kind and the boxes. Money with a decimal point, days YYYY-MM-DD. Give source_id of '
   || 'the document; leave out what the document does not say, never fill it in. No full account numbers and no SIN. Over MCP the user confirms the batch on the page Decisions.'),
  ('register_list', 'tfai_tool_register_list', 'DENY_REGISTER_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,documents}',
   'The registers of the company for a fiscal year: the open questions first (what a shareholder owes and until when, movements without an answer, dividends without a resolution, slips and CRA letters without an entry, assets missing '
   || 'in the register, investments that mature, differences to the ledger, suppliers without an answer for the T4A), then every entry with what is worked out from it, the postings on the shareholder accounts with their keys, the files '
   || 'in 25-Tax-Form and 29-CRA-Notices, the ledger accounts, and the fields of each kind. documents true adds every document that an entry can name. The reports are ordered with output_request.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES ('register_set', 'tfai_decision_subject_register', 'WP-15');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 56;
UPDATE public.tfai_instance SET schema_head = 56;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
