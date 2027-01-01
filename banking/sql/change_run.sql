-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the change to own books on the first day of a fiscal year, in five steps (R-269).
-- The steps are kept as a draft and can be left and continued. Everything that is shown is worked out again from the reports, the statements and the answers of the person; only "Take over" writes: the books of that year and of the years after it, one opening
-- entry with the whole trial balance, and beside it one entry for each open invoice, bill and credit, which stands on both sides of the same account (or moves a credit to its own account), so that a payment finds its paper and no balance changes.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- the year
-- why a year cannot be taken over: OWN (books are kept here already), WAVE (there are reports of Wave for it or for a later year), CLOSED, FILED or REVIEWED; NULL when it can
CREATE FUNCTION public.tfai_change_years(p_company uuid) RETURNS TABLE (period_id uuid, year int, start_date date, end_date date, why text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH p AS MATERIALIZED (SELECT f AS per, coalesce(b.source, 'WAVE') AS source FROM public.tfai_fiscal_period f LEFT JOIN public.tfai_book b ON b.company_id = f.company_id AND b.period_id = f.id WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'),
  r AS MATERIALIZED (SELECT max(coalesce(x.coverage_to, x.as_of)) AS last FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind IN ('TRIAL_BALANCE', 'GL_DETAIL'))
  SELECT (p.per).id, public.tfai_fiscal_year_no(p.per), (p.per).start_date, (p.per).end_date,
         CASE WHEN bool_or(p.source = 'OWN') OVER () THEN 'OWN' WHEN r.last >= (p.per).start_date THEN 'WAVE' ELSE nullif(public.tfai_year_stage(p_company, p.per), 'OPEN') END
    FROM p CROSS JOIN r ORDER BY 3
$fn$;
-- the first day that is proposed: the year of today, else the next one, else the last one that can be taken over; without any, the day after the last year. NULL when books are kept here already
CREATE FUNCTION public.tfai_change_next(p_company uuid) RETURNS date LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT y.start_date FROM public.tfai_change_years(p_company) y WHERE y.why IS NULL
                    ORDER BY public.tfai_today() BETWEEN y.start_date AND y.end_date DESC, y.start_date > public.tfai_today() DESC, CASE WHEN y.start_date > public.tfai_today() THEN y.start_date END, y.start_date DESC LIMIT 1),
                  (SELECT max(f.end_date) + 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND NOT EXISTS (SELECT 1 FROM public.tfai_book b WHERE b.company_id = p_company AND b.source = 'OWN')))
$fn$;
-- the change as it stands: its newest row
CREATE FUNCTION public.tfai_change_now(p_company uuid) RETURNS public.tfai_change_over LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x.* FROM public.tfai_change_over x WHERE x.company_id = p_company ORDER BY x.version_no DESC LIMIT 1
$fn$;
-- the day of the take-over: the daily run waits until the day after, so that "Undo" stays possible
CREATE FUNCTION public.tfai_change_fresh(p_company uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT (x.c).state = 'TAKEN' AND ((x.c).set_at AT TIME ZONE 'America/Toronto')::date = public.tfai_today() FROM (SELECT public.tfai_change_now(p_company) AS c) x), false)
$fn$;
-- an account of the standard chart under its own name, else the one that has its code
CREATE FUNCTION public.tfai_change_standard(p_company uuid, p_name text) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.id FROM public.tfai_chart_standard() s JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.state = 'ACTIVE' AND a.grp = s.grp AND (lower(a.name) = lower(s.name) OR a.gifi_code = s.gifi_code AND a.special IS NOT DISTINCT FROM s.special)
   WHERE s.name = p_name ORDER BY lower(a.name) = lower(s.name) DESC, a.origin = 'STANDARD' DESC, lower(a.name) LIMIT 1
$fn$;

-- An account that came with the chart of the earlier program and stands for a bank account or card becomes the account of it: otherwise the chart would open a second one with a longer name. It is found by the rules of the reconciliation, else by the same name.
CREATE FUNCTION public.tfai_change_link(p_company uuid, p_user bigint) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x record; v_id uuid; n int := 0;
BEGIN
  FOR x IN SELECT a.id, a.kind, lower(btrim(a.display_name)) AS name, r.ledger_key FROM public.tfai_account a LEFT JOIN public.tfai_rec_link(p_company) r ON r.account_id = a.id
            WHERE a.company_id = p_company AND a.currency = 'CAD' AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account k WHERE k.company_id = p_company AND k.bank_account_id = a.id) ORDER BY a.display_name, a.id LOOP
    SELECT k.id INTO v_id FROM public.tfai_chart_account k WHERE k.company_id = p_company AND k.state = 'ACTIVE' AND k.origin = 'LEDGER' AND k.bank_account_id IS NULL AND k.purpose IS NULL AND coalesce(k.special, 'BANK') IN ('BANK', 'CARD')
       AND k.grp = CASE WHEN x.kind IN ('BANK', 'OTHER_ASSET') THEN 'ASSET' ELSE 'LIABILITY' END
       AND (lower(btrim(k.name)) = x.name OR x.ledger_key = ANY (ARRAY(SELECT m.source_key FROM public.tfai_account_match m WHERE m.company_id = p_company AND m.account_id = k.id)))
     ORDER BY lower(btrim(k.name)) = x.name, k.id LIMIT 1;
    CONTINUE WHEN v_id IS NULL;
    UPDATE public.tfai_chart_account k SET bank_account_id = x.id, special = CASE WHEN x.kind IN ('BANK', 'OTHER_ASSET') THEN 'BANK' ELSE 'CARD' END, gifi_code = coalesce(k.gifi_code, z.code), gifi_version = CASE WHEN coalesce(k.gifi_code, z.code) IS NOT NULL THEN coalesce(k.gifi_version, public.tfai_gifi_version()) END,
           version_no = k.version_no + 1, reason = 'Change to own books: the account of this bank account or card.', changed_by_id = p_user, changed_at = public.tfai_clock()
      FROM (SELECT CASE WHEN x.kind IN ('BANK', 'OTHER_ASSET') THEN '1002' WHEN x.kind = 'CARD' THEN '2707' END AS code) z WHERE k.company_id = p_company AND k.id = v_id;
    n := n + 1;
  END LOOP;
  RETURN n;
END $fn$;

-- ---- step 2: the trial balance of the day before
CREATE FUNCTION public.tfai_change_trial(p_company uuid, p_day date) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r public.tfai_ledger_report; w public.tfai_wave_report; v_dr bigint; v_cr bigint;
BEGIN
  SELECT x.* INTO r FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of = p_day ORDER BY x.seq DESC LIMIT 1;
  IF r.id IS NOT NULL THEN
    SELECT coalesce(sum(l.debit_minor), 0), coalesce(sum(l.credit_minor), 0) INTO v_dr, v_cr FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = r.id;
    RETURN jsonb_build_object('state', CASE WHEN v_dr = v_cr THEN 'READ' ELSE 'UNEQUAL' END, 'report_id', r.id, 'source_id', r.source_id, 'rows', r.row_count, 'debit_minor', v_dr, 'credit_minor', v_cr, 'difference_minor', v_dr - v_cr);
  END IF;
  SELECT x.* INTO w FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.period_to = p_day AND x.state IN ('STOPPED', 'WAITING') ORDER BY x.seq DESC LIMIT 1;
  IF w.id IS NULL THEN RETURN '{"state": "MISSING"}'; END IF;
  SELECT coalesce(sum((z.value ->> 'dr')::bigint), 0), coalesce(sum((z.value ->> 'cr')::bigint), 0) INTO v_dr, v_cr FROM jsonb_array_elements(CASE WHEN jsonb_typeof(w.data #> '{rd,rows}') = 'array' THEN w.data #> '{rd,rows}' ELSE '[]' END) z;
  RETURN jsonb_build_object('state', CASE WHEN w.state = 'WAITING' THEN 'WAITING' WHEN v_dr <> v_cr THEN 'UNEQUAL' ELSE 'STOPPED' END, 'source_id', w.source_id, 'rows', jsonb_array_length(coalesce(w.data #> '{rd,rows}', '[]')), 'debit_minor', v_dr, 'credit_minor', v_cr, 'difference_minor', v_dr - v_cr);
END $fn$;
-- The entries of the CPA that this trial balance does not have, or of which it is not clear. For a year before the last one the general ledger of that year says it, as the balances of that year do.
-- taken: a person adds it to the opening balances; left: a person says that the trial balance has it. Both answers hold for the trial balance they were given for: a newer one can have the entry, and then it would count twice.
CREATE FUNCTION public.tfai_change_cpa(p_company uuid, p_day date, p_report uuid, c jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', q.id, 'day', q.entry_date, 'text', nullif(q.description, ''), 'reference', q.reference, 'source_id', q.source_id, 'place', q.place, 'taken', v.same AND coalesce(c -> 'cpa', '[]') ? q.id::text, 'left', CASE WHEN q.place = 'UNCLEAR' AND v.same AND coalesce(c -> 'cpa_left', '[]') ? q.id::text THEN true END,
           'lines', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', z.value -> 'account', 'debit_minor', (z.value ->> 'debit_minor')::bigint, 'credit_minor', (z.value ->> 'credit_minor')::bigint)) ORDER BY z.n) FROM jsonb_array_elements(q.lines) WITH ORDINALITY z (value, n)))) ORDER BY q.entry_date, q.created_at, q.id), '[]'::jsonb)
    FROM (SELECT a.*, public.tfai_adjustment_place(p_company, a, CASE WHEN f.end_date = p_day THEN p_report ELSE public.tfai_adjustment_report(p_company, a, 'GL_DETAIL') END) ->> 'place' AS place
            FROM public.tfai_cpa_adjustment a JOIN public.tfai_fiscal_period f ON f.company_id = a.company_id AND f.id = a.period_id
           WHERE a.company_id = p_company AND a.kind = 'BOOK' AND f.status <> 'WITHDRAWN' AND f.end_date <= p_day) q CROSS JOIN (SELECT coalesce(c ->> 'cpa_report' = p_report::text, false) AS same) v
   WHERE q.place IN ('NOT_IN_LEDGER', 'UNCLEAR')
$fn$;

-- ---- step 3: every account of the trial balance against one account here
-- What a person chose comes first, then what a person matched before, the accounts of invoices, GST/HST, payroll and open questions, the bank account or card, the match with the imported chart, the same name, the words, and an account with the same CRA code when there is only one.
-- ref is the account here, or NEW:<key> for an account that is taken over under its own name; value is the same as the choice of a form. Without ref a person has to decide.
CREATE FUNCTION public.tfai_change_rows(p_company uuid, p_report uuid, c jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH own AS MATERIALIZED (SELECT a.* FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE'),
  mt AS MATERIALIZED (SELECT DISTINCT ON (m.source_key) m.source_key, m.account_id, m.basis FROM public.tfai_account_match m WHERE m.company_id = p_company ORDER BY m.source_key, m.version_no DESC),
  mp AS MATERIALIZED (SELECT lower(btrim(m.account_code)) AS key, lower(btrim(m.account_name)) AS name, m.account_type AS type, m.gifi_code AS gifi, m.line_no FROM public.tfai_coa_map(p_company) m),
  bk AS MATERIALIZED (SELECT r.chart_id, r.ledger_key, lower(btrim(r.name)) AS name FROM public.tfai_rec_link(p_company) r WHERE r.chart_id IS NOT NULL),
  t AS MATERIALIZED (SELECT lower(btrim(l.account_code)) AS key, min(l.line_no) AS n, min(btrim(l.account_code)) AS code, min(nullif(btrim(l.account_name), '')) AS name, sum(coalesce(l.debit_minor, 0) - coalesce(l.credit_minor, 0))::bigint AS amount
                       FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = p_report GROUP BY 1),
  k AS MATERIALIZED (SELECT z.key, min(z.text) AS text, sum(z.amount)::bigint AS amount FROM (
                       SELECT coalesce((SELECT t.key FROM t WHERE t.key = s.key OR lower(t.name) IN (s.key, lower(btrim(s.text))) ORDER BY t.key = s.key DESC, t.n LIMIT 1), s.key) AS key, s.text, s.amount
                         FROM (SELECT public.tfai_book_account_key(p_company, l.value ->> 'account') AS key, btrim(l.value ->> 'account') AS text, coalesce((l.value ->> 'debit_minor')::bigint, 0) - coalesce((l.value ->> 'credit_minor')::bigint, 0) AS amount
                                 FROM public.tfai_cpa_adjustment a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l WHERE a.company_id = p_company AND a.kind = 'BOOK' AND coalesce(c -> 'cpa', '[]') ? a.id::text) s) z GROUP BY 1),
  u AS (SELECT coalesce(t.key, k.key) AS key, t.n, coalesce(t.code, k.text) AS code, coalesce(t.name, t.code, k.text) AS name, coalesce(t.amount, 0) AS ledger, coalesce(k.amount, 0) AS cpa FROM t FULL JOIN k ON k.key = t.key),
  w AS (SELECT u.*, m.type, m.gifi, public.tfai_chart_group(m.gifi, m.type) AS guess, lower(concat_ws(' ', u.code, u.name, m.type)) AS words, row_number() OVER (ORDER BY u.n NULLS LAST, u.key) AS no, count(*) OVER (PARTITION BY lower(u.name)) AS same
          FROM u LEFT JOIN LATERAL (SELECT mp.* FROM mp WHERE mp.key = u.key OR mp.name IN (u.key, lower(u.name)) ORDER BY mp.key = u.key DESC, mp.line_no LIMIT 1) m ON true),
  r AS (SELECT w.*, c #>> ARRAY['accounts', w.key] AS said,
               CASE WHEN w.words ~ '\m(suspense|to be clarified)\M' THEN 'CLARIFY' WHEN w.words ~ '\m(accounts?|trade) receivables?\M' THEN 'RECEIVABLE' WHEN w.words ~ '\m(accounts?|trade) payables?\M' THEN 'PAYABLE' WHEN coalesce(w.guess, '') NOT IN ('INCOME', 'EXPENSE') AND w.words ~ '\m(gst|hst)\M' THEN 'HST'
                    WHEN coalesce(w.guess, '') NOT IN ('INCOME', 'EXPENSE', 'ASSET') AND w.words ~ '\mpayroll (liabilit|deduction|remittance|source|tax)' THEN 'PAYROLL' WHEN w.guess = 'LIABILITY' AND w.words ~ '\mvacation pay' THEN 'VACATION' END AS purpose FROM w),
  p AS (SELECT r.*, q.id, q.basis, o.name AS own_name, o.names, o.grp, o.gifi_code, v.title, CASE WHEN r.said ~ '^NEW:(ASSET|LIABILITY|EQUITY|INCOME|EXPENSE)$' AND NOT EXISTS (SELECT 1 FROM own o WHERE lower(o.name) = lower(v.title)) THEN split_part(r.said, ':', 2) END AS fresh
          FROM r CROSS JOIN LATERAL (SELECT btrim(left(r.name, 100)) || CASE WHEN r.same > 1 AND r.code <> r.name THEN ' ' || left(r.code, 19) ELSE '' END AS title) v
          LEFT JOIN LATERAL (
            SELECT z.id, z.basis FROM (
              SELECT 1 AS ord, 'CHOSEN' AS basis, CASE WHEN r.said LIKE 'NEW:%' THEN (SELECT o.id FROM own o WHERE lower(o.name) = lower(v.title) AND o.grp = split_part(r.said, ':', 2)) ELSE public.tfai_uuid(r.said) END AS id
              UNION ALL SELECT 2, 'MATCH', mt.account_id FROM mt WHERE mt.source_key = r.key AND mt.basis = 'PERSON'
              UNION ALL SELECT 3, 'PURPOSE', o.id FROM own o WHERE o.purpose = r.purpose
              UNION ALL SELECT 4, 'BANK', bk.chart_id FROM bk WHERE bk.ledger_key = r.key OR bk.name IN (r.key, lower(r.name))
              UNION ALL SELECT 5, 'MATCH', mt.account_id FROM mt WHERE mt.source_key = r.key
              UNION ALL SELECT 6, 'NAME', o.id FROM own o WHERE lower(o.name) IN (r.key, lower(r.name))
              UNION ALL SELECT 7, 'WORDS', o.id FROM own o WHERE CASE WHEN r.words ~ '\mretained earnings\M' THEN o.special = 'RETAINED' WHEN r.words ~ '\m(common shares?|share capital|capital stock)\M' THEN lower(o.name) = 'common shares' ELSE false END
              UNION ALL SELECT 8, 'CODE', min(o.id::text)::uuid FROM own o WHERE o.gifi_code = r.gifi AND o.special IS NULL AND o.purpose IS NULL HAVING count(*) = 1) z
             WHERE z.id IN (SELECT own.id FROM own) AND (r.said IS NULL OR z.ord = 1) ORDER BY z.ord, z.id LIMIT 1) q ON true
          LEFT JOIN own o ON o.id = q.id)
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('n', p.no, 'key', p.key, 'code', CASE WHEN p.code <> p.name THEN p.code END, 'source', p.code, 'name', p.name, 'ledger_minor', p.ledger, 'cpa_minor', nullif(p.cpa, 0), 'amount_minor', p.ledger + p.cpa,
           'ref', coalesce(p.id::text, CASE WHEN p.fresh IS NOT NULL THEN 'NEW:' || p.key END), 'value', coalesce(p.id::text, 'NEW:' || p.fresh), 'basis', CASE WHEN p.fresh IS NOT NULL THEN 'NEW' ELSE p.basis END, 'group', coalesce(p.grp, p.fresh), 'guess', p.guess,
           'own', coalesce(p.own_name, CASE WHEN p.fresh IS NOT NULL THEN p.title END), 'title', p.title, 'names', p.names,
           'gifi', CASE WHEN p.id IS NOT NULL THEN p.gifi_code WHEN p.fresh = public.tfai_chart_group(p.gifi, NULL) THEN p.gifi END)) ORDER BY p.no), '[]'::jsonb) FROM p
$fn$;

-- ---- step 4: open invoices and bills
-- The rows of the aging report of that day: from a report with columns, or from a report of Wave that was kept as it is. In the second the headings say which column is which; totals are left out, a name that stands alone belongs to the rows below it.
CREATE FUNCTION public.tfai_change_aging(p_company uuid, p_side text, p_day date) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text := CASE p_side WHEN 'INCOME' THEN 'AR_AGING' ELSE 'AP_AGING' END; r public.tfai_ledger_report; w public.tfai_wave_report; x record; v_rows jsonb := '[]'; v_party text; v_who text; v_cell text; v_money text := '^\(?-? ?\$? ?-?[0-9][0-9,]*(\.[0-9]{1,2})?\)?$';
  i_party int; i_number int; i_day int; i_due int; i_total int;
BEGIN
  SELECT z.* INTO r FROM public.tfai_ledger_report z WHERE z.company_id = p_company AND z.kind = v_kind AND z.as_of = p_day ORDER BY z.seq DESC LIMIT 1;
  SELECT z.* INTO w FROM public.tfai_wave_report z WHERE z.company_id = p_company AND z.kind = v_kind AND z.state = 'KEPT' AND coalesce(z.period_to, z.period_from) = p_day ORDER BY z.seq DESC LIMIT 1;
  IF r.id IS NOT NULL AND (w.id IS NULL OR r.imported_at >= w.read_at) THEN
    RETURN jsonb_build_object('source_id', r.source_id, 'rows', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('party', btrim(l.party), 'number', nullif(btrim(l.document_number), ''), 'day', l.document_date, 'due', l.due_date, 'total', l.total_minor)) ORDER BY l.line_no), '[]'::jsonb)
                                                                   FROM public.tfai_ledger_aging_line l WHERE l.company_id = p_company AND l.report_id = r.id AND l.total_minor <> 0));
  END IF;
  IF w.id IS NULL THEN RETURN NULL; END IF;
  FOR x IN SELECT ARRAY(SELECT btrim(q.v) FROM jsonb_array_elements_text(z.value -> 'cells') WITH ORDINALITY q (v, n) ORDER BY q.n) AS c FROM jsonb_array_elements(CASE WHEN jsonb_typeof(w.data #> '{rd,rows}') = 'array' THEN w.data #> '{rd,rows}' ELSE '[]' END) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    IF i_total IS NULL THEN
      SELECT min(q.n) FILTER (WHERE q.v ~* '^(customer|client|vendor|supplier|name|party)s?( name)?$'), min(q.n) FILTER (WHERE q.v ~* '^((invoice|bill|document|doc|reference)s?( ?(number|no\.?|#))?|number|no\.?|#)$'), min(q.n) FILTER (WHERE q.v ~* '^((invoice|bill|issue|document) )?date$'),
             min(q.n) FILTER (WHERE q.v ~* '^(due|due date|date due)$'), max(q.n) FILTER (WHERE q.v ~* '^(total.*|balance( due)?|amount due|open|open (amount|balance)|outstanding|unpaid)$')
        INTO i_party, i_number, i_day, i_due, i_total FROM unnest(x.c) WITH ORDINALITY q (v, n);
      IF i_party IS NULL OR cardinality(x.c) < 2 THEN i_total := NULL; ELSE i_total := coalesce(i_total, cardinality(x.c)); END IF;
      CONTINUE;
    END IF;
    v_who := coalesce(x.c[i_party], '');
    CONTINUE WHEN EXISTS (SELECT 1 FROM unnest(x.c) q (v) WHERE q.v ~* '^(grand |sub)?total');
    v_cell := coalesce(x.c[i_total], '');
    IF v_cell !~ v_money THEN v_party := coalesce(nullif(v_who, ''), v_party); CONTINUE; END IF;
    IF public.tfai_report_minor(v_cell, 'CAD') <> 0 THEN
      v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('party', left(coalesce(nullif(v_who, ''), v_party), 120), 'number', CASE WHEN i_number IS NOT NULL THEN left(nullif(x.c[i_number], ''), 120) END,
        'day', CASE WHEN i_day IS NOT NULL THEN public.tfai_wave_date(x.c[i_day]) END, 'due', CASE WHEN i_due IS NOT NULL THEN public.tfai_wave_date(x.c[i_due]) END, 'total', public.tfai_report_minor(v_cell, 'CAD'))));
    END IF;
    v_party := coalesce(nullif(v_who, ''), v_party);
  END LOOP;
  RETURN jsonb_build_object('source_id', w.source_id, 'rows', v_rows);
END $fn$;
-- the reviewed invoices up to that day, each with what was open of it then: its value less the payments that the invoice check of the years before found
CREATE FUNCTION public.tfai_change_known(p_company uuid, p_side text, p_day date) RETURNS TABLE (source_id text, party text, pkey text, number text, nkey text, day date, due date, currency text, total bigint, tax bigint, value bigint, open bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH q AS MATERIALIZED (SELECT DISTINCT ON (d.value ->> 'id') d.value ->> 'id' AS id, d.value AS d FROM public.tfai_fiscal_period f CROSS JOIN LATERAL (SELECT (public.tfai_invoice_latest(p_company, p_side, f.id)).result AS r) z
                             CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(z.r -> 'documents') = 'array' THEN z.r -> 'documents' ELSE '[]' END) d WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date <= p_day ORDER BY 1, f.start_date DESC)
  SELECT x.d ->> 'source_id', x.d ->> 'party', x.d ->> 'pkey', x.d ->> 'number', x.d ->> 'nkey', (x.d ->> 'issue')::date, (x.d ->> 'due')::date, x.d ->> 'cur', (x.d ->> 'total')::bigint, (x.d ->> 'tax')::bigint, v.value,
         CASE WHEN q.d ->> 'payment' IN ('OWNER_PAID', 'NOT_NEEDED', 'PAID_NO_LINE') OR (x.d ->> 'owner_paid')::boolean THEN 0
              ELSE v.value - coalesce((SELECT sum(least((p.value ->> 'cad')::bigint, v.value)) FROM jsonb_array_elements(CASE WHEN jsonb_typeof(q.d -> 'paid') = 'array' THEN q.d -> 'paid' ELSE '[]' END) p WHERE (p.value ->> 'date')::date <= p_day), 0)::bigint END
    FROM (SELECT d FROM public.tfai_invoice_documents(p_company, p_side, (p_day - interval '3 years')::date, p_day) d) x LEFT JOIN q ON q.id = x.d ->> 'id'
   CROSS JOIN LATERAL (SELECT coalesce((q.d ->> 'value')::bigint, round((x.d ->> 'total')::numeric * (x.d ->> 'fx')::numeric)::bigint) AS value) v
   WHERE x.d ->> 'review' = 'ACCEPTED' AND NOT (x.d ->> 'dup')::boolean AND x.d ->> 'source_id' IS NOT NULL
$fn$;
-- What is proposed: every row of the aging report with the invoice that is known here. A row without a number is the total of a party: the known open invoices of that party stand in its place when their sum is the same.
CREATE FUNCTION public.tfai_change_proposed(p_company uuid, p_side text, p_day date) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE g jsonb := public.tfai_change_aging(p_company, p_side, p_day); v_known jsonb; x record; k jsonb; v_some jsonb; v_rows jsonb := '[]'; v_more jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.day, z.party, z.number, z.source_id), '[]'::jsonb) INTO v_known FROM public.tfai_change_known(p_company, p_side, p_day) z;
  IF g IS NULL THEN
    SELECT jsonb_agg(z.value) INTO v_some FROM jsonb_array_elements(v_known) z WHERE (z.value ->> 'open')::bigint <> 0;
    RETURN jsonb_build_object('from', CASE WHEN v_some IS NULL THEN 'NONE' ELSE 'KNOWN' END, 'rows', (SELECT coalesce(jsonb_agg(public.tfai_change_said(z.value, (z.value ->> 'open')::bigint) ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements(coalesce(v_some, '[]')) WITH ORDINALITY z (value, n)));
  END IF;
  FOR x IN SELECT z.value AS r, public.tfai_supplier_key(z.value ->> 'party') AS pkey, public.tfai_supplier_key(z.value ->> 'number') AS nkey, (z.value ->> 'total')::bigint AS total FROM jsonb_array_elements(g -> 'rows') WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    SELECT coalesce(jsonb_agg(z.value ORDER BY z.n), '[]'::jsonb) INTO v_some FROM jsonb_array_elements(v_known) WITH ORDINALITY z (value, n)
     WHERE (z.value ->> 'pkey' = x.pkey OR public.tfai_party_in(z.value ->> 'party', x.r ->> 'party')) AND CASE WHEN x.nkey IS NOT NULL THEN z.value ->> 'nkey' = x.nkey ELSE (z.value ->> 'open')::bigint <> 0 END;
    IF x.nkey IS NOT NULL AND jsonb_array_length(v_some) >= 1 THEN
      k := v_some -> 0;
      v_rows := v_rows || jsonb_build_array(public.tfai_change_said(k || jsonb_strip_nulls(jsonb_build_object('number', x.r -> 'number')), x.total));
    ELSIF x.nkey IS NULL AND jsonb_array_length(v_some) >= 1 AND (SELECT sum((z.value ->> 'open')::bigint) FROM jsonb_array_elements(v_some) z) = x.total THEN
      SELECT jsonb_agg(public.tfai_change_said(z.value, (z.value ->> 'open')::bigint) ORDER BY z.n) INTO v_more FROM jsonb_array_elements(v_some) WITH ORDINALITY z (value, n);
      v_rows := v_rows || v_more;
    ELSE
      v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('party', x.r -> 'party', 'number', x.r -> 'number', 'day', x.r -> 'day', 'due', x.r -> 'due', 'currency', 'CAD', 'amount', public.tfai_minor_decimal(x.total, 'CAD'))));
    END IF;
  END LOOP;
  RETURN jsonb_build_object('from', 'AGING', 'source_id', g -> 'source_id', 'rows', v_rows);
END $fn$;

-- a known invoice as a row of the list; the open amount is in Canadian dollars, as in the reports
CREATE FUNCTION public.tfai_change_said(k jsonb, p_open bigint) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('party', k -> 'party', 'number', k -> 'number', 'day', k -> 'day', 'due', k -> 'due', 'currency', k -> 'currency', 'source_id', k -> 'source_id', 'cad', CASE WHEN k ->> 'currency' <> 'CAD' THEN public.tfai_minor_decimal(p_open, 'CAD') END,
    'amount', public.tfai_minor_decimal(CASE WHEN k ->> 'currency' = 'CAD' THEN p_open WHEN p_open = (k ->> 'value')::bigint THEN (k ->> 'total')::bigint ELSE round((k ->> 'total')::numeric * p_open / nullif((k ->> 'value')::numeric, 0))::bigint END, k ->> 'currency')))
$fn$;
-- an amount that may have a minus in front: its text without decimals that say nothing, and what is wrong with it
CREATE FUNCTION public.tfai_change_amount(p_company uuid, p_field text, p_currency text, p_value jsonb, OUT minor bigint, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t text := btrim(replace(coalesce(p_value #>> '{}', ''), chr(8722), '-')); v jsonb; v_less boolean; v_dec int;
BEGIN
  v_less := t ~ '^\(.+\)$' OR t ~ '^(CA|US)?\$? ?-';
  t := CASE WHEN t ~ '^\(.+\)$' THEN btrim(t, '() ') WHEN v_less THEN replace(t, '-', '') ELSE t END;
  SELECT x.v, x.faults INTO v, faults FROM public.tfai_sale_value(p_company, p_field, 'AMOUNT', 'F-511', to_jsonb(t)) x;
  IF v IS NULL THEN RETURN; END IF;
  SELECT c.exponent INTO v_dec FROM public.tfai_currency c WHERE c.code = p_currency;
  IF scale(trim_scale((v #>> '{}')::numeric)) > v_dec THEN faults := public.tfai_trade_fault(p_field, 'F-511', 'An amount in ' || p_currency || ' has at most ' || v_dec || ' decimals.'); RETURN; END IF;
  minor := ((v #>> '{}')::numeric * 10::numeric ^ v_dec)::bigint * CASE WHEN v_less THEN -1 ELSE 1 END;
END $fn$;
-- The rows of one side as they are checked: faults are values that cannot be kept; missing names what a person still has to enter. An amount with a minus is a credit of that customer or at that supplier.
CREATE FUNCTION public.tfai_change_papers(p_company uuid, p_side text, p_day date, p_rows jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_known jsonb; x record; y record; w jsonb; f jsonb; m jsonb; k jsonb; v_at text; v_rows jsonb := '[]'; v_faults jsonb := '[]'; v_miss jsonb; v_sum bigint := 0; v_bad int := 0; v_minor bigint; v_cad bigint; v_cur text; v_dec int; n int := 0;
BEGIN
  SELECT coalesce(jsonb_object_agg(z.source_id, to_jsonb(z)), '{}'::jsonb) INTO v_known FROM public.tfai_change_known(p_company, p_side, p_day - 1) z;
  FOR x IN SELECT z.value AS r, z.n FROM jsonb_array_elements(p_rows) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    CONTINUE WHEN jsonb_typeof(x.r) <> 'object' OR NOT EXISTS (SELECT 1 FROM jsonb_each_text(x.r) q WHERE q.key IN ('party', 'number', 'day', 'due', 'amount', 'cad') AND btrim(coalesce(q.value, '')) <> '');
    n := n + 1; v_at := 'rows_' || x.n || '_'; m := jsonb_build_object('n', n); v_miss := '[]'; v_minor := NULL; v_cad := NULL;
    FOR y IN SELECT * FROM (VALUES ('party', 'LINE:120'), ('number', 'LINE:120'), ('day', 'DATE'), ('due', 'DATE'), ('currency', 'CUR')) q (field, spec) LOOP
      SELECT q.v, q.faults INTO w, f FROM public.tfai_sale_value(p_company, v_at || y.field, y.spec, 'F-511', x.r -> y.field) q;
      v_faults := v_faults || f;
      IF w IS NOT NULL THEN m := m || jsonb_build_object(y.field, w); END IF;
    END LOOP;
    v_cur := coalesce(m ->> 'currency', 'CAD'); m := m || jsonb_build_object('currency', v_cur);
    IF (m ->> 'day')::date >= p_day THEN v_faults := v_faults || public.tfai_trade_fault(v_at || 'day', 'F-511', 'Enter a day before ' || p_day || '.');
    ELSIF (m ->> 'due')::date < (m ->> 'day')::date THEN v_faults := v_faults || public.tfai_trade_fault(v_at || 'due', 'F-511', 'The due date is before the day of the invoice.'); END IF;
    SELECT q.minor, q.faults INTO v_minor, f FROM public.tfai_change_amount(p_company, v_at || 'amount', v_cur, x.r -> 'amount') q;
    v_faults := v_faults || f;
    IF v_cur = 'CAD' THEN v_cad := v_minor;
    ELSE
      SELECT q.minor, q.faults INTO v_cad, f FROM public.tfai_change_amount(p_company, v_at || 'cad', 'CAD', x.r -> 'cad') q;
      v_faults := v_faults || f;
      IF v_cad IS NULL AND f = '[]'::jsonb AND v_minor <> 0 AND m ? 'day' THEN
        v_cad := sign(v_minor) * public.tfai_fx_value(abs(v_minor), public.tfai_fx_lookup(p_company, v_cur, (m ->> 'day')::date, 'INVOICE') ->> 'rate', v_cur, 'CAD');
        IF v_cad IS NOT NULL THEN m := m || '{"rated": true}'; END IF;
      END IF;
      IF sign(v_cad) <> sign(v_minor) THEN v_faults := v_faults || public.tfai_trade_fault(v_at || 'cad', 'F-511', 'Both amounts have a minus, or none of them.'); END IF;
    END IF;
    IF NOT m ? 'party' THEN v_miss := v_miss || '"party"'::jsonb; END IF;
    IF NOT m ? 'day' THEN v_miss := v_miss || '"day"'::jsonb; END IF;
    IF coalesce(v_minor, 0) = 0 THEN v_miss := v_miss || '"amount"'::jsonb; ELSIF coalesce(v_cad, 0) = 0 THEN v_miss := v_miss || '"cad"'::jsonb; END IF;
    k := v_known -> lower(btrim(x.r ->> 'source_id'));
    m := m || jsonb_strip_nulls(jsonb_build_object('amount', public.tfai_minor_decimal(v_minor, v_cur), 'amount_minor', v_minor, 'cad', CASE WHEN v_cur <> 'CAD' THEN public.tfai_minor_decimal(v_cad, 'CAD') END, 'cad_minor', v_cad, 'source_id', k -> 'source_id', 'missing', nullif(v_miss, '[]'::jsonb),
      'gst_minor', CASE WHEN v_cur = 'CAD' AND k ->> 'currency' = 'CAD' AND (k ->> 'total')::bigint = v_minor AND v_minor > 0 THEN nullif((k ->> 'tax')::bigint, 0) END));
    v_sum := v_sum + coalesce(v_cad, 0); v_bad := v_bad + CASE WHEN v_miss <> '[]'::jsonb THEN 1 ELSE 0 END;
    v_rows := v_rows || jsonb_build_array(m);
  END LOOP;
  RETURN jsonb_build_object('rows', v_rows, 'faults', v_faults, 'missing', v_bad, 'sum_minor', v_sum);
END $fn$;

-- ---- step 5: the plan and its checks
-- every bank account, card, loan and investment account against its first statement; amounts as the statement shows them (a card and a loan: what is owed)
CREATE FUNCTION public.tfai_change_banks(p_company uuid, p_day date, c jsonb, p_balances jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x record; s record; v_sign int; v_cad bigint; v_stated bigint; v_typed bigint; v_have bigint; v_soft boolean; v_why text; v_out jsonb := '[]';
BEGIN
  FOR x IN SELECT a.id, a.kind, a.currency, a.display_name, b.id AS chart FROM public.tfai_account a JOIN public.tfai_chart_account b ON b.company_id = a.company_id AND b.bank_account_id = a.id AND b.state = 'ACTIVE' WHERE a.company_id = p_company ORDER BY lower(a.display_name), a.id LOOP
    v_sign := CASE WHEN x.kind IN ('CARD', 'OTHER_LIABILITY') THEN -1 ELSE 1 END;
    SELECT coalesce(sum(q.amount), 0) * v_sign INTO v_cad FROM jsonb_to_recordset(p_balances) q (ref text, amount bigint) WHERE q.ref = x.chart::text;
    SELECT z.* INTO s FROM public.tfai_recon_statements(p_company, x.id) z WHERE z.period_end >= p_day - 1 ORDER BY z.period_end = p_day - 1 DESC, z.period_start, z.period_end, z.id LIMIT 1;
    v_soft := coalesce(s.period_start > p_day, false);
    v_stated := CASE WHEN s.period_end = p_day - 1 THEN s.closing_minor
                     ELSE s.opening_minor + coalesce((SELECT sum(CASE WHEN l.effect = 'INCREASE' THEN l.amount_minor ELSE - l.amount_minor END) FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.statement_id = s.id AND l.posted_on < p_day), 0)::bigint END;
    v_typed := CASE WHEN x.currency <> 'CAD' THEN (c #>> ARRAY['foreign', x.id::text])::bigint END;
    v_have := CASE WHEN x.currency = 'CAD' THEN v_cad ELSE coalesce(v_typed, v_stated, CASE WHEN v_cad = 0 THEN 0 END) END;
    v_why := CASE WHEN v_have IS NULL THEN 'FOREIGN_MISSING' WHEN x.currency <> 'CAD' AND v_have <> 0 AND sign(v_have) <> sign(v_cad) THEN 'FOREIGN_VALUE' WHEN v_stated IS NULL THEN 'NO_STATEMENT' WHEN v_have <> v_stated THEN CASE WHEN v_soft THEN 'LATER' ELSE 'DIFFERENCE' END END;
    v_out := v_out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('account_id', x.id, 'chart_id', x.chart, 'name', x.display_name, 'kind', x.kind, 'currency', x.currency, 'state', CASE WHEN v_why IS NULL THEN 'OK' WHEN v_why IN ('NO_STATEMENT', 'LATER') THEN 'NOTE' ELSE 'STOP' END, 'why', v_why,
      'books_minor', v_have, 'cad_minor', CASE WHEN x.currency <> 'CAD' THEN v_cad END, 'statement_minor', v_stated, 'difference_minor', CASE WHEN v_why = 'DIFFERENCE' THEN v_have - v_stated END, 'from', s.period_start, 'to', s.period_end, 'source_id', s.source_id, 'typed', CASE WHEN v_typed IS NOT NULL THEN public.tfai_minor_decimal(v_typed, x.currency) END)));
  END LOOP;
  RETURN v_out || coalesce((SELECT jsonb_agg(jsonb_build_object('name', b.name, 'names', b.names, 'currency', 'CAD', 'state', 'NOTE', 'why', 'NOT_LINKED', 'books_minor', q.amount) ORDER BY b.name) FROM jsonb_to_recordset(p_balances) q (ref text, amount bigint)
                              JOIN public.tfai_chart_account b ON b.company_id = p_company AND b.id = public.tfai_uuid(q.ref) AND b.special IN ('BANK', 'CARD') AND b.bank_account_id IS NULL WHERE q.amount <> 0), '[]'::jsonb);
END $fn$;
-- The trial balance against the closing balances of the year before, account by account, with the entries of the CPA. The accounts of that year are brought to the accounts chosen here; where several belong together they are compared in one sum.
-- open: how many of them have no known balance here, because an earlier year is missing; they are not compared.
CREATE FUNCTION public.tfai_change_prior(p_company uuid, p_prior uuid, p_rows jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH mt AS MATERIALIZED (SELECT DISTINCT ON (m.source_key) m.source_key, m.account_id::text AS id FROM public.tfai_account_match m WHERE m.company_id = p_company ORDER BY m.source_key, m.version_no DESC),
  r AS MATERIALIZED (SELECT x.key, x.name, coalesce(x.ref, 'KEY:' || x.key) AS ref, x.amount_minor AS amount, mt.id AS old FROM jsonb_to_recordset(p_rows) x (key text, name text, ref text, amount_minor bigint) LEFT JOIN mt ON mt.source_key = x.key),
  c AS MATERIALIZED (SELECT row_number() OVER (ORDER BY lower(b.account), b.account_id) AS n, b.account_id::text AS id, b.account AS name, b.closing AS amount FROM public.tfai_book_balance(p_company, p_prior) b),
  e AS MATERIALIZED (SELECT DISTINCT c.n, r.ref FROM c JOIN r ON CASE WHEN c.id IS NOT NULL THEN r.old = c.id OR r.ref = c.id ELSE lower(btrim(c.name)) IN (r.key, lower(r.name)) END),
  g AS MATERIALIZED (SELECT e.ref, min(l.leader) AS leader FROM e JOIN (SELECT e.n, min(e.ref) AS leader FROM e GROUP BY 1) l ON l.n = e.n GROUP BY 1),
  was AS (SELECT q.leader, sum(q.amount)::bigint AS amount, bool_or(q.amount IS NULL) AS unknown, string_agg(q.name, ', ' ORDER BY q.n) AS name FROM (SELECT c.n, c.name, c.amount, coalesce(min(g.leader), c.id, 'N:' || c.n) AS leader FROM c LEFT JOIN e ON e.n = c.n LEFT JOIN g ON g.ref = e.ref GROUP BY c.n, c.name, c.amount, c.id) q GROUP BY 1),
  now AS (SELECT coalesce(g.leader, r.ref) AS leader, sum(r.amount)::bigint AS amount, min(r.name) AS name FROM r LEFT JOIN g ON g.ref = r.ref GROUP BY 1)
  SELECT jsonb_build_object('open', count(*) FILTER (WHERE was.unknown), 'items', coalesce(jsonb_agg(jsonb_build_object('name', coalesce(a.name, now.name, was.name), 'names', a.names, 'here_minor', coalesce(now.amount, 0), 'prior_minor', coalesce(was.amount, 0), 'difference_minor', coalesce(now.amount, 0) - coalesce(was.amount, 0))
           ORDER BY lower(coalesce(a.name, now.name, was.name))) FILTER (WHERE coalesce(now.amount, 0) <> coalesce(was.amount, 0) AND NOT coalesce(was.unknown, false)), '[]'::jsonb))
    FROM was FULL JOIN now ON now.leader = was.leader LEFT JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = public.tfai_uuid(coalesce(now.leader, was.leader))
$fn$;
CREATE FUNCTION public.tfai_change_plan(p_company uuid, h public.tfai_change_over) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period; c jsonb := h.content; v_new boolean := h.content ->> 'kind' = 'NEW'; v_day date; v_why text; t jsonb; v_cpa jsonb := '[]'; v_rows jsonb := '[]'; v_bal jsonb := '[]'; v_papers jsonb := '{}'; v_kept uuid; k jsonb := '[]'; z jsonb; v_side text; v_lines jsonb; v_banks jsonb; v_open int;
  v_have bigint; v_until date; v_shares bigint; v_names jsonb; v_prior uuid; v_unknown int; v_short boolean; v_ask int;
BEGIN
  SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = h.period_id;
  v_day := per.start_date;
  SELECT CASE WHEN y.period_id IS NULL THEN 'WITHDRAWN' ELSE y.why END INTO v_why FROM (SELECT 1) o LEFT JOIN public.tfai_change_years(p_company) y ON y.period_id = h.period_id;
  IF v_why IS NOT NULL THEN k := k || jsonb_build_array(jsonb_build_object('code', 'YEAR', 'state', 'STOP', 'why', v_why, 'next_day', public.tfai_change_next(p_company))); END IF;
  SELECT a.id INTO v_kept FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.special = 'RETAINED' AND a.state = 'ACTIVE';
  IF v_new THEN
    v_shares := coalesce((c ->> 'shares')::bigint, 0);
    IF v_shares > 0 THEN v_bal := jsonb_build_array(jsonb_build_object('ref', public.tfai_change_standard(p_company, 'Owner owes the company'), 'amount', v_shares), jsonb_build_object('ref', public.tfai_change_standard(p_company, 'Common shares'), 'amount', - v_shares)); END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_bal) q WHERE q.value ->> 'ref' IS NULL) THEN k := k || '[{"code": "ACCOUNTS", "state": "STOP", "open": 1, "lines": 2}]'; END IF;
  ELSE
    t := public.tfai_change_trial(p_company, v_day - 1);
    k := k || jsonb_build_array(t || jsonb_build_object('code', 'TRIAL', 'state', CASE WHEN t ->> 'state' = 'READ' THEN 'OK' ELSE 'STOP' END, 'why', t -> 'state'));
    IF t ? 'report_id' THEN
      v_cpa := public.tfai_change_cpa(p_company, v_day - 1, (t ->> 'report_id')::uuid, c);
      -- an entry that was added here counts only while the trial balance does not have it
      c := c || jsonb_build_object('cpa', (SELECT coalesce(jsonb_agg(q.value -> 'id'), '[]'::jsonb) FROM jsonb_array_elements(v_cpa) q WHERE (q.value ->> 'taken')::boolean));
      v_rows := public.tfai_change_rows(p_company, (t ->> 'report_id')::uuid, c);
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('ref', q.ref, 'amount', q.amount, 'of', q.names) ORDER BY q.n), '[]'::jsonb) INTO v_bal FROM (
      SELECT CASE WHEN r."group" IN ('INCOME', 'EXPENSE') THEN v_kept::text ELSE r.ref END AS ref, sum(r.amount_minor)::bigint AS amount, min(r.n) AS n, string_agg(r.name, ', ' ORDER BY r.n) AS names
        FROM jsonb_to_recordset(v_rows) r (n int, ref text, name text, "group" text, amount_minor bigint) WHERE r.ref IS NOT NULL GROUP BY 1) q;
    FOREACH v_side IN ARRAY ARRAY['INCOME', 'EXPENSE'] LOOP
      z := CASE WHEN c #> ARRAY['papers', v_side] IS NOT NULL THEN jsonb_build_object('from', 'PERSON', 'rows', c #> ARRAY['papers', v_side]) ELSE public.tfai_change_proposed(p_company, v_side, v_day - 1) END;
      z := z || public.tfai_change_papers(p_company, v_side, v_day, z -> 'rows');
      SELECT coalesce(sum(q.amount), 0) * CASE v_side WHEN 'INCOME' THEN 1 ELSE -1 END INTO v_have FROM jsonb_to_recordset(v_bal) q (ref text, amount bigint) JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = public.tfai_uuid(q.ref) AND a.purpose = CASE v_side WHEN 'INCOME' THEN 'RECEIVABLE' ELSE 'PAYABLE' END;
      v_papers := v_papers || jsonb_build_object(v_side, z || jsonb_build_object('account_minor', v_have));
    END LOOP;
  END IF;
  v_banks := public.tfai_change_banks(p_company, v_day, c, v_bal);
  -- the lines of the opening entry; an account in another currency carries its own amount beside the Canadian one
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', q.ref, 'debit_minor', CASE WHEN q.amount > 0 THEN q.amount END, 'credit_minor', CASE WHEN q.amount < 0 THEN - q.amount END, 'note', left('Trial balance: ' || q.of, 400))
           || CASE WHEN b.currency <> 'CAD' AND b.books_minor <> 0 THEN jsonb_build_object('foreign_minor', abs(b.books_minor), 'currency', b.currency, 'rate_source', 'OWN', 'rate', round(abs(q.amount) / 100.0 / (abs(b.books_minor) / 10::numeric ^ u.exponent), 8)) ELSE '{}'::jsonb END) ORDER BY q.n), '[]'::jsonb) INTO v_lines
    FROM (SELECT x.value ->> 'ref' AS ref, (x.value ->> 'amount')::bigint AS amount, x.value ->> 'of' AS of, x.n FROM jsonb_array_elements(v_bal) WITH ORDINALITY x (value, n)) q
    LEFT JOIN jsonb_to_recordset(v_banks) b (chart_id text, currency text, books_minor bigint) ON b.chart_id = q.ref LEFT JOIN public.tfai_currency u ON u.code = b.currency WHERE q.amount <> 0;
  IF NOT v_new AND t ? 'report_id' THEN
    SELECT count(*) INTO v_open FROM jsonb_array_elements(v_rows) q WHERE NOT q.value ? 'ref' AND (q.value ->> 'amount_minor')::bigint <> 0;
    k := k || jsonb_build_array(jsonb_build_object('code', 'ACCOUNTS', 'state', CASE WHEN v_open > 0 OR jsonb_array_length(v_lines) > 200 THEN 'STOP' ELSE 'OK' END, 'open', v_open, 'lines', jsonb_array_length(v_lines)));
    FOREACH v_side IN ARRAY ARRAY['INCOME', 'EXPENSE'] LOOP
      z := v_papers -> v_side;
      k := k || jsonb_build_array(jsonb_build_object('code', CASE v_side WHEN 'INCOME' THEN 'INVOICES' ELSE 'BILLS' END, 'state', CASE WHEN z -> 'sum_minor' <> z -> 'account_minor' OR (z ->> 'missing')::int > 0 OR z -> 'faults' <> '[]'::jsonb THEN 'STOP' ELSE 'OK' END,
        'papers_minor', z -> 'sum_minor', 'account_minor', z -> 'account_minor', 'difference_minor', (z ->> 'sum_minor')::bigint - (z ->> 'account_minor')::bigint, 'missing', (z ->> 'missing')::int + (SELECT count(DISTINCT split_part(q.value ->> 'field', '_', 2)) FROM jsonb_array_elements(z -> 'faults') q)));
    END LOOP;
  END IF;
  IF v_new OR t ? 'report_id' THEN
    k := k || jsonb_build_array(jsonb_build_object('code', 'BANK', 'items', v_banks, 'state', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(v_banks) q WHERE q.value ->> 'state' = 'STOP') THEN 'STOP' WHEN v_banks = '[]'::jsonb OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_banks) q WHERE q.value ->> 'state' = 'NOTE') THEN 'NOTE' ELSE 'OK' END));
  END IF;
  IF NOT v_new AND t ? 'report_id' THEN
    z := NULL; v_unknown := 0;
    SELECT f.id INTO v_prior FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.end_date = v_day - 1 AND f.status <> 'WITHDRAWN'
       AND EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.account_code IS NULL AND f.start_date BETWEEN r.coverage_from AND r.coverage_to);
    IF v_prior IS NOT NULL THEN
      z := public.tfai_change_prior(p_company, v_prior, v_rows); v_unknown := (z ->> 'open')::int; z := z -> 'items';
      SELECT max(r.coverage_to) INTO v_until FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.coverage_to < v_day;
    ELSIF v_cpa <> '[]'::jsonb THEN
      -- without a ledger of that year its closing balances are this trial balance with the entries of the CPA that it does not have
      SELECT coalesce(jsonb_agg(jsonb_build_object('name', coalesce(b.own, b.name), 'names', b.names, 'here_minor', coalesce(a.amount_minor, 0), 'prior_minor', b.amount_minor, 'difference_minor', coalesce(a.amount_minor, 0) - b.amount_minor) ORDER BY lower(coalesce(b.own, b.name)), b.key), '[]'::jsonb) INTO z
        FROM jsonb_to_recordset(public.tfai_change_rows(p_company, (t ->> 'report_id')::uuid, c || jsonb_build_object('cpa', (SELECT coalesce(jsonb_agg(q.value -> 'id'), '[]'::jsonb) FROM jsonb_array_elements(v_cpa) q WHERE (q.value ->> 'taken')::boolean OR q.value ->> 'place' = 'NOT_IN_LEDGER')))) b (key text, name text, own text, names jsonb, amount_minor bigint)
        LEFT JOIN jsonb_to_recordset(v_rows) a (key text, amount_minor bigint) ON a.key = b.key WHERE coalesce(a.amount_minor, 0) <> b.amount_minor;
    END IF;
    v_short := z <> '[]'::jsonb AND v_until < v_day - 1;
    SELECT count(*) INTO v_ask FROM jsonb_array_elements(v_cpa) q WHERE q.value ->> 'place' = 'UNCLEAR' AND NOT (q.value ->> 'taken')::boolean AND NOT q.value ? 'left';
    k := k || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('code', 'PRIOR', 'state', CASE WHEN v_ask > 0 THEN 'STOP' WHEN z IS NULL OR v_short OR z = '[]'::jsonb AND v_unknown > 0 THEN 'NOTE' WHEN z = '[]'::jsonb THEN 'OK' ELSE 'STOP' END, 'why', CASE WHEN z IS NULL THEN 'NONE' WHEN v_short THEN 'SHORT' END,
      'until', CASE WHEN v_short THEN v_until END, 'open', nullif(v_unknown, 0), 'items', z, 'ask', nullif(v_ask, 0), 'cpa', nullif((SELECT count(*) FROM jsonb_array_elements(v_cpa) q WHERE q.value ->> 'place' = 'NOT_IN_LEDGER' AND NOT (q.value ->> 'taken')::boolean), 0))));
    SELECT coalesce(sum(q.amount), 0) INTO v_have FROM jsonb_to_recordset(v_bal) q (ref text, amount bigint) JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = public.tfai_uuid(q.ref) AND a.special = 'CLARIFY';
    k := k || jsonb_build_array(jsonb_build_object('code', 'CLARIFY', 'state', CASE WHEN v_have = 0 THEN 'OK' ELSE 'NOTE' END, 'amount_minor', v_have));
    SELECT coalesce(jsonb_agg(DISTINCT r.own), '[]'::jsonb) INTO v_names FROM jsonb_to_recordset(v_rows) r (ref text, own text, gifi text, "group" text, amount_minor bigint) LEFT JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = public.tfai_uuid(r.ref) WHERE r.ref IS NOT NULL AND r.gifi IS NULL AND r.amount_minor <> 0 AND a.special IS DISTINCT FROM 'CLARIFY';
    k := k || jsonb_build_array(jsonb_build_object('code', 'CODES', 'state', CASE WHEN v_names = '[]'::jsonb THEN 'OK' ELSE 'NOTE' END, 'names', v_names));
  END IF;
  z := jsonb_strip_nulls(jsonb_build_object('first_day', v_day, 'last_day', v_day - 1, 'end_day', per.end_date, 'year', public.tfai_fiscal_year_no(per), 'kind', c -> 'kind', 'trial', t, 'cpa', v_cpa, 'rows', v_rows, 'papers', v_papers, 'banks', v_banks, 'checks', k, 'lines', v_lines, 'shares_minor', v_shares, 'series', c -> 'series',
    'total_minor', (SELECT coalesce(sum((q.value ->> 'debit_minor')::bigint), 0) FROM jsonb_array_elements(v_lines) q), 'ready', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(k) q WHERE q.value ->> 'state' = 'STOP')));
  RETURN z || jsonb_build_object('seen', encode(sha256(convert_to(z::text, 'UTF8')), 'hex'));
END $fn$;

-- ---- the calls of the web app
CREATE FUNCTION public.tfai_change_put(p_company uuid, p_user bigint, p_period uuid, p_state text, p_content jsonb, p_entry bigint, p_reason text, p_step text) RETURNS public.tfai_change_over LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE h public.tfai_change_over;
BEGIN
  INSERT INTO public.tfai_change_over (company_id, version_no, period_id, state, content, entry_no, reason, set_by_id, set_at)
  VALUES (p_company, coalesce((public.tfai_change_now(p_company)).version_no, 0) + 1, p_period, p_state, p_content, p_entry, p_reason, p_user, public.tfai_clock()) RETURNING * INTO h;
  PERFORM public.tfai_audit(p_company, p_user, CASE p_state WHEN 'TAKEN' THEN 'CHANGE_OVER_TAKEN' WHEN 'UNDONE' THEN 'CHANGE_OVER_UNDONE' ELSE 'CHANGE_OVER_STEP' END, 'fiscal_period:' || p_period, jsonb_strip_nulls(jsonb_build_object('step', p_step, 'version_no', h.version_no, 'entry_no', p_entry,
    'day', (SELECT f.start_date FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period), 'papers', jsonb_array_length(p_content #> '{taken,bills}'))));
  RETURN h;
END $fn$;
-- "Take over": the books of the year and of every later year, the accounts, the opening entry, one entry for each open invoice, bill and credit
CREATE FUNCTION public.tfai_change_take(p_company uuid, p_user bigint, h public.tfai_change_over, p_seen text) RETURNS public.tfai_change_over LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period; q jsonb := public.tfai_change_plan(p_company, h); v_day date := (q ->> 'first_day')::date; v_reason text := 'Change to own books from ' || (q ->> 'first_day') || '.'; x record; v_map jsonb := '{}'; v_lines jsonb; v_entry bigint; v_bills jsonb := '[]'; v_id uuid; v_party uuid;
  v_who text; v_one text; v_two text; v_rate jsonb; e jsonb; v_cad bigint; v_minor bigint; v_gst bigint; v_credit boolean; v_no int; v_says text;
BEGIN
  IF q ->> 'seen' IS DISTINCT FROM p_seen THEN PERFORM public.tfai_refuse('E-VALUE-CHANGED', '{"field": "seen"}'); END IF;
  IF NOT (q ->> 'ready')::boolean THEN
    PERFORM public.tfai_refuse('E-CHANGE-OVER', jsonb_strip_nulls(jsonb_build_object('reason', 'STOPS', 'next', (SELECT z.value ->> 'next_day' FROM jsonb_array_elements(q -> 'checks') z WHERE z.value ->> 'code' = 'YEAR'), 'items', (SELECT jsonb_agg(concat_ws(' ', z.value ->> 'code', CASE z.value ->> 'code'
      WHEN 'TRIAL' THEN public.tfai_minor_decimal((z.value ->> 'debit_minor')::bigint, 'CAD') || ' ' || public.tfai_minor_decimal((z.value ->> 'credit_minor')::bigint, 'CAD') WHEN 'ACCOUNTS' THEN z.value ->> 'open'
      WHEN 'BANK' THEN (SELECT nullif(concat_ws(' ', public.tfai_minor_decimal((b.value ->> 'books_minor')::bigint, b.value ->> 'currency'), public.tfai_minor_decimal((b.value ->> 'statement_minor')::bigint, b.value ->> 'currency')), '') FROM jsonb_array_elements(z.value -> 'items') b WHERE b.value ->> 'state' = 'STOP' LIMIT 1)
      WHEN 'PRIOR' THEN coalesce((SELECT public.tfai_minor_decimal((b.value ->> 'here_minor')::bigint, 'CAD') || ' ' || public.tfai_minor_decimal((b.value ->> 'prior_minor')::bigint, 'CAD') FROM jsonb_array_elements(z.value -> 'items') b LIMIT 1), 'UNCLEAR ' || (z.value ->> 'ask'))
      WHEN 'YEAR' THEN z.value ->> 'why' ELSE public.tfai_minor_decimal((z.value ->> 'papers_minor')::bigint, 'CAD') || ' ' || public.tfai_minor_decimal((z.value ->> 'account_minor')::bigint, 'CAD') END) ORDER BY z.n)
      FROM jsonb_array_elements(q -> 'checks') WITH ORDINALITY z (value, n) WHERE z.value ->> 'state' = 'STOP'))));
  END IF;
  SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = h.period_id;
  FOR x IN SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.start_date >= per.start_date ORDER BY f.start_date LOOP
    INSERT INTO public.tfai_book (company_id, period_id, set_at) VALUES (p_company, x.id, public.tfai_clock()) ON CONFLICT DO NOTHING;
    PERFORM public.tfai_book_source_set_do(p_company, p_user, x.id, 'OWN', v_reason);
  END LOOP;
  -- the accounts that are taken over under their own name, then the accounts of the earlier books against the ones here
  FOR x IN SELECT r.value AS r FROM jsonb_array_elements(q -> 'rows') WITH ORDINALITY r (value, n) WHERE r.value ->> 'ref' LIKE 'NEW:%' ORDER BY r.n LOOP
    v_id := gen_random_uuid();
    PERFORM public.tfai_chart_account_set_do(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('action', 'SAVE', 'new_id', v_id, 'name', x.r -> 'title', 'group', x.r -> 'group', 'gifi_code', x.r -> 'gifi', 'reason', v_reason)));
    v_map := v_map || jsonb_build_object(x.r ->> 'ref', v_id);
  END LOOP;
  INSERT INTO public.tfai_account_match (company_id, source_key, version_no, source_name, account_id, basis, reason, set_by_id, set_at)
  SELECT p_company, r.key, coalesce(m.version_no, 0) + 1, left(r.source, 120), r.account_id, 'PERSON', v_reason, p_user, public.tfai_clock()
    FROM (SELECT z.key, z.source, coalesce(v_map ->> z.ref, z.ref)::uuid AS account_id FROM jsonb_to_recordset(q -> 'rows') z (key text, source text, ref text) WHERE z.ref IS NOT NULL) r
    LEFT JOIN LATERAL (SELECT a.version_no, a.account_id FROM public.tfai_account_match a WHERE a.company_id = p_company AND a.source_key = r.key ORDER BY a.version_no DESC LIMIT 1) m ON true WHERE m.account_id IS DISTINCT FROM r.account_id;
  SELECT jsonb_agg(z.value || jsonb_build_object('account', coalesce(v_map -> (z.value ->> 'account'), z.value -> 'account')) ORDER BY z.n) INTO v_lines FROM jsonb_array_elements(q -> 'lines') WITH ORDINALITY z (value, n);
  v_entry := public.tfai_act_book(p_company, p_user, 'OPENING', v_day::text, 'OPENING', v_day, 'Opening balances', v_lines, NULL, v_reason);
  FOR x IN SELECT s.side, z.value AS r FROM (VALUES ('INCOME', 1), ('EXPENSE', 2)) s (side, n) CROSS JOIN LATERAL jsonb_array_elements(coalesce(q #> ARRAY['papers', s.side, 'rows'], '[]')) WITH ORDINALITY z (value, n) ORDER BY s.n, z.n LOOP
    v_credit := (x.r ->> 'amount_minor')::bigint < 0; v_minor := abs((x.r ->> 'amount_minor')::bigint); v_cad := abs((x.r ->> 'cad_minor')::bigint); v_gst := coalesce((x.r ->> 'gst_minor')::bigint, 0);
    v_who := x.r ->> 'currency'; v_rate := '{}';
    IF v_who <> 'CAD' THEN SELECT jsonb_build_object('currency', v_who, 'rate', round(v_cad / 100.0 / (v_minor / 10::numeric ^ c.exponent), 8)::text, 'rate_source', 'OWN') INTO v_rate FROM public.tfai_currency c WHERE c.code = v_who; END IF;
    v_party := public.tfai_bill_who(p_company, p_user, x.side, jsonb_build_object('name', x.r -> 'party', 'currency', v_who));
    SELECT coalesce(max(b.no), 0) + 1 INTO v_no FROM public.tfai_bill b WHERE b.company_id = p_company;
    v_id := gen_random_uuid();
    v_says := CASE WHEN v_credit THEN 'Open credit note ' WHEN x.side = 'INCOME' THEN 'Open invoice ' ELSE 'Open bill ' END || public.tfai_bill_number(v_no, x.r ->> 'number');
    v_one := CASE x.side WHEN 'INCOME' THEN 'RECEIVABLE' ELSE CASE WHEN v_credit THEN 'SUPPLIER_CREDIT' ELSE 'PAYABLE' END END;
    v_two := CASE x.side WHEN 'EXPENSE' THEN 'PAYABLE' ELSE CASE WHEN v_credit THEN 'DEPOSIT' ELSE 'RECEIVABLE' END END;
    -- the side of the account that carries the paper itself has its party and its own currency; the other side takes the same amount out of the total of the opening entry
    SELECT jsonb_agg(jsonb_strip_nulls((z.value - 'account') || jsonb_build_object('account_id', public.tfai_book_account(p_company, p_user, z.value ->> 'account'))) ORDER BY z.n) INTO v_lines FROM jsonb_array_elements(
      public.tfai_settle_line(v_one, 'debit_minor', v_cad, v_minor, CASE WHEN v_one = 'RECEIVABLE' AND NOT v_credit OR v_one = 'SUPPLIER_CREDIT' THEN v_rate ELSE '{}' END, CASE WHEN v_one = 'RECEIVABLE' AND NOT v_credit OR v_one = 'SUPPLIER_CREDIT' THEN jsonb_build_object('party', left(x.r ->> 'party', 200)) ELSE '{}' END)
      || public.tfai_settle_line(v_two, 'credit_minor', v_cad, v_minor, CASE WHEN v_two = 'PAYABLE' AND NOT v_credit OR v_two = 'DEPOSIT' THEN v_rate ELSE '{}' END, CASE WHEN v_two = 'PAYABLE' AND NOT v_credit OR v_two = 'DEPOSIT' THEN jsonb_build_object('party', left(x.r ->> 'party', 200)) ELSE '{}' END)) WITH ORDINALITY z (value, n);
    e := public.tfai_entry_write(p_company, p_user, jsonb_build_object('kind', 'OPENING', 'date', v_day, 'description', left(v_says, 400), 'origin', 'PROGRAM', 'lines', v_lines));
    INSERT INTO public.tfai_bill (company_id, id, version_no, no, side, kind, state, source_id, party_id, number, day, due, currency, total_minor, content, figures, entry_no, origin, reason, set_by_id, set_at)
    VALUES (p_company, v_id, 1, v_no, x.side, CASE WHEN v_credit THEN 'CREDIT' ELSE 'BILL' END, 'POSTED', NULL, v_party, x.r ->> 'number', (x.r ->> 'day')::date, (x.r ->> 'due')::date, v_who, v_minor, jsonb_build_object('opening', jsonb_strip_nulls(jsonb_build_object('first', v_day, 'source_id', x.r -> 'source_id'))),
      jsonb_strip_nulls(jsonb_build_object('currency', v_who, 'total', v_minor, 'net', v_minor - v_gst, 'gst', nullif(v_gst, 0), 'tax', nullif(v_gst, 0), 'value', v_cad, 'cad', CASE WHEN v_who <> 'CAD' THEN jsonb_build_object('rate', v_rate -> 'rate', 'rate_date', v_day, 'from', 'OWN', 'total', v_cad) END)),
      (e ->> 'entry_no')::bigint, 'PERSON', NULL, p_user, public.tfai_clock());
    v_bills := v_bills || to_jsonb(v_id::text);
  END LOOP;
  -- an account that came with the chart of the earlier program and gave its place to another one here is put away
  UPDATE public.tfai_chart_account k SET state = 'ARCHIVED', version_no = k.version_no + 1, reason = v_reason, changed_by_id = p_user, changed_at = public.tfai_clock()
   WHERE k.company_id = p_company AND k.state = 'ACTIVE' AND k.origin = 'LEDGER' AND k.purpose IS NULL AND public.tfai_acct_kept(p_company, k) IS NULL
     AND EXISTS (SELECT 1 FROM public.tfai_account_match m WHERE m.company_id = p_company AND m.account_id = k.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_account_match m WHERE m.company_id = p_company AND m.account_id = k.id AND NOT EXISTS (SELECT 1 FROM public.tfai_account_match z WHERE z.company_id = p_company AND z.source_key = m.source_key AND z.version_no > m.version_no));
  IF h.content ? 'series' THEN PERFORM public.tfai_invoice_series_set_do(p_company, p_user, h.content -> 'series'); END IF;
  RETURN public.tfai_change_put(p_company, p_user, h.period_id, 'TAKEN', h.content || jsonb_build_object('taken', jsonb_build_object('bills', v_bills, 'seen', p_seen, 'total_minor', q -> 'total_minor')), v_entry, NULL, 'TAKE');
END $fn$;
-- the entries from the first day on that are not the opening itself: while there is one, the change stays
CREATE FUNCTION public.tfai_change_later(p_company uuid, h public.tfai_change_over) RETURNS bigint[] LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(array_agg(z.entry_no ORDER BY z.entry_no), '{}') FROM (SELECT DISTINCT ON (e.entry_no) e.entry_no, e.state, e.entry_date FROM public.tfai_entry e WHERE e.company_id = p_company ORDER BY e.entry_no, e.version_no DESC) z
   WHERE z.state = 'POSTED' AND z.entry_date >= (SELECT f.start_date FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = h.period_id) AND z.entry_no IS DISTINCT FROM h.entry_no
     AND NOT EXISTS (SELECT 1 FROM public.tfai_bill b WHERE b.company_id = p_company AND b.entry_no = z.entry_no AND h.content #> '{taken,bills}' ? b.id::text)
$fn$;
CREATE FUNCTION public.tfai_change_undo(p_company uuid, p_user bigint, h public.tfai_change_over, p_reason text) RETURNS public.tfai_change_over LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_later bigint[] := public.tfai_change_later(p_company, h); v_day date; x record; b public.tfai_bill;
BEGIN
  IF cardinality(v_later) > 0 THEN PERFORM public.tfai_refuse('E-CHANGE-OVER', jsonb_build_object('reason', 'BOOKED', 'number', cardinality(v_later), 'items', to_jsonb(v_later[1:5]))); END IF;
  SELECT f.start_date INTO v_day FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = h.period_id;
  FOR b IN SELECT DISTINCT ON (z.no) z.* FROM public.tfai_bill z WHERE z.company_id = p_company AND h.content #> '{taken,bills}' ? z.id::text ORDER BY z.no, z.version_no DESC LOOP
    IF b.state = 'POSTED' THEN PERFORM public.tfai_bill_void(p_company, p_user, b, p_reason); END IF;
  END LOOP;
  IF h.entry_no IS NOT NULL THEN PERFORM public.tfai_act_book(p_company, p_user, 'OPENING', v_day::text, 'OPENING', v_day, NULL, NULL, NULL, p_reason); END IF;
  FOR x IN SELECT f.id FROM public.tfai_fiscal_period f JOIN public.tfai_book k ON k.company_id = f.company_id AND k.period_id = f.id AND k.source = 'OWN' WHERE f.company_id = p_company AND f.start_date >= v_day ORDER BY f.start_date DESC LOOP
    PERFORM public.tfai_book_source_set_do(p_company, p_user, x.id, 'WAVE', p_reason);
  END LOOP;
  RETURN public.tfai_change_put(p_company, p_user, h.period_id, 'UNDONE', h.content, NULL, p_reason, 'UNDO');
END $fn$;
-- START chooses the year; ACCOUNTS, PAPERS, CPA and NEW keep one answer each; TAKE and UNDO belong to a person in the web app.
CREATE FUNCTION public.tfai_change_act_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  a text := upper(coalesce(p ->> 'action', '')); h public.tfai_change_over; c jsonb; x record; y record; v_day date; v_next date; v_books text; v_side text; f jsonb := '[]'; w jsonb; v_rows jsonb; v_reason text; v_minor bigint; v_text text; v_period uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF a <> ALL ('{START,ACCOUNTS,PAPERS,CPA,NEW,TAKE,UNDO}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["START", "ACCOUNTS", "PAPERS", "CPA", "NEW", "TAKE", "UNDO"]}'); END IF;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF a IN ('TAKE', 'UNDO') THEN
    PERFORM public.tfai_web_only();
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-register:' || p_company, 0));
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF a IN ('TAKE', 'UNDO') THEN PERFORM pg_advisory_xact_lock(hashtextextended('tfai-year-lock:' || p_company, 0)); END IF;
  h := public.tfai_change_now(p_company); c := coalesce(h.content, '{}'); v_period := h.period_id;
  IF a = 'START' THEN
    v_day := public.tfai_iso_date(p ->> 'first_day'); v_books := upper(coalesce(nullif(p ->> 'books', ''), 'WAVE')); v_next := public.tfai_change_next(p_company);
    SELECT z.* INTO y FROM public.tfai_change_years(p_company) z WHERE z.start_date = v_day;
    IF EXISTS (SELECT 1 FROM public.tfai_book k WHERE k.company_id = p_company AND k.source = 'OWN') THEN PERFORM public.tfai_refuse('E-CHANGE-OVER', '{"reason": "OWN"}'); END IF;
    IF y.period_id IS NULL OR y.why IS NOT NULL THEN
      f := f || public.tfai_trade_fault('first_day', 'F-510', CASE WHEN v_next IS NULL THEN 'Add the fiscal year in the settings first.' WHEN EXISTS (SELECT 1 FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.start_date = v_next AND z.status <> 'WITHDRAWN') THEN 'The next possible day is ' || v_next || '.' ELSE 'The next possible day is ' || v_next || '. Add this fiscal year in the settings first.' END);
    END IF;
    IF v_books <> ALL ('{WAVE,NEW}'::text[]) THEN f := f || public.tfai_trade_fault('books', 'F-510', 'Choose an entry of the list.');
    ELSIF v_books = 'NEW' AND EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind IN ('TRIAL_BALANCE', 'GL_DETAIL')) THEN f := f || public.tfai_trade_fault('books', 'F-510', 'There are reports of earlier books. Choose the other entry.'); END IF;
    IF f <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', f)); END IF;
    PERFORM public.tfai_change_link(p_company, p_user);
    PERFORM public.tfai_chart_open(p_company, p_user);
    IF h.state = 'DRAFT' AND h.period_id = y.period_id AND c ->> 'kind' = v_books THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'state', h.state, 'version_no', h.version_no, 'first_day', v_day); END IF;
    c := (CASE WHEN h.period_id = y.period_id THEN c - 'taken' ELSE c - ARRAY['taken', 'papers', 'foreign', 'cpa', 'cpa_left', 'cpa_report'] END) || jsonb_build_object('kind', v_books); v_period := y.period_id;
  ELSE
    IF h.version_no IS NULL OR h.state <> (CASE a WHEN 'UNDO' THEN 'TAKEN' ELSE 'DRAFT' END) OR h.version_no IS DISTINCT FROM (CASE WHEN p ->> 'version_no' ~ '^[0-9]{1,8}$' THEN (p ->> 'version_no')::int END) THEN
      PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_strip_nulls(jsonb_build_object('version_no', h.version_no, 'state', coalesce(h.state, 'NONE'))));
    END IF;
    SELECT z.start_date INTO v_day FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = h.period_id;
    IF a IN ('ACCOUNTS', 'PAPERS', 'CPA') AND c ->> 'kind' = 'NEW' OR a = 'NEW' AND c ->> 'kind' <> 'NEW' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action"}'); END IF;
    IF a IN ('ACCOUNTS', 'CPA') THEN w := public.tfai_change_trial(p_company, v_day - 1); IF NOT w ? 'report_id' THEN PERFORM public.tfai_refuse('E-CHANGE-OVER', jsonb_build_object('reason', 'TRIAL', 'state', w -> 'state')); END IF; END IF;
    IF a IN ('ACCOUNTS', 'CPA') AND c ->> 'cpa_report' <> w ->> 'report_id' THEN c := c - ARRAY['cpa', 'cpa_left', 'cpa_report']; END IF;
  END IF;
  IF a = 'ACCOUNTS' THEN
    v_rows := public.tfai_change_rows(p_company, (w ->> 'report_id')::uuid, c);
    FOR x IN SELECT z.n, z.value ->> 'key' AS key, btrim(coalesce(z.value ->> 'account', '')) AS said, r.value AS r FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p -> 'rows') = 'array' THEN p -> 'rows' ELSE '[]' END) WITH ORDINALITY z (value, n) LEFT JOIN jsonb_array_elements(v_rows) r ON r.value ->> 'key' = z.value ->> 'key' ORDER BY z.n LOOP
      IF x.r IS NULL THEN PERFORM public.tfai_refuse('E-VALUE-CHANGED', '{"field": "rows"}'); END IF;
      CONTINUE WHEN x.said = coalesce(x.r ->> 'value', '');
      IF x.said LIKE 'NEW:%' THEN
        IF x.said !~ '^NEW:(ASSET|LIABILITY|EQUITY|INCOME|EXPENSE)$' THEN f := f || public.tfai_trade_fault('account_' || x.n, 'F-511', 'Choose an account.');
        ELSIF EXISTS (SELECT 1 FROM public.tfai_chart_account k WHERE k.company_id = p_company AND k.state = 'ACTIVE' AND lower(k.name) = lower(x.r ->> 'title')) THEN f := f || public.tfai_trade_fault('account_' || x.n, 'F-511', 'An account with this name exists here. Choose it in the list.'); END IF;
      ELSIF x.said <> '' AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account k WHERE k.company_id = p_company AND k.state = 'ACTIVE' AND k.id = public.tfai_uuid(x.said)) THEN f := f || public.tfai_trade_fault('account_' || x.n, 'F-511', 'Choose an account.'); END IF;
      c := c || jsonb_build_object('accounts', coalesce(c -> 'accounts', '{}') || jsonb_build_object(x.key, x.said));
    END LOOP;
    FOR x IN SELECT z.n, k.id, k.currency, z.value -> 'amount' AS said FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p -> 'foreign') = 'array' THEN p -> 'foreign' ELSE '[]' END) WITH ORDINALITY z (value, n) LEFT JOIN public.tfai_account k ON k.company_id = p_company AND k.id = public.tfai_uuid(z.value ->> 'account_id') AND k.currency <> 'CAD' ORDER BY z.n LOOP
      IF x.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "account_id"}'); END IF;
      SELECT q.minor, q.faults INTO v_minor, w FROM public.tfai_change_amount(p_company, 'foreign_' || x.n, x.currency, x.said) q;
      f := f || w;
      c := c || jsonb_build_object('foreign', CASE WHEN v_minor IS NULL THEN coalesce(c -> 'foreign', '{}') - x.id::text ELSE coalesce(c -> 'foreign', '{}') || jsonb_build_object(x.id::text, v_minor) END);
    END LOOP;
  ELSIF a = 'PAPERS' THEN
    v_side := upper(coalesce(p ->> 'side', ''));
    IF v_side NOT IN ('INCOME', 'EXPENSE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "side", "allowed": ["INCOME", "EXPENSE"]}'); END IF;
    IF p ? 'rows' THEN
      IF jsonb_typeof(p -> 'rows') <> 'array' OR jsonb_array_length(p -> 'rows') > 300 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "rows", "max": 300}'); END IF;
      w := public.tfai_change_papers(p_company, v_side, v_day, p -> 'rows'); f := w -> 'faults';
      SELECT coalesce(jsonb_agg(CASE WHEN z.value ? 'rated' THEN z.value - 'cad' ELSE z.value END - ARRAY['n', 'rated', 'missing', 'amount_minor', 'cad_minor', 'gst_minor'] ORDER BY z.n), '[]'::jsonb) INTO v_rows FROM jsonb_array_elements(w -> 'rows') WITH ORDINALITY z (value, n);
      c := c || jsonb_build_object('papers', coalesce(c -> 'papers', '{}') || jsonb_build_object(v_side, v_rows));
    ELSE c := c || jsonb_build_object('papers', coalesce(c -> 'papers', '{}') - v_side); END IF;
  ELSIF a = 'CPA' THEN
    v_text := lower(btrim(coalesce(p ->> 'entry', '')));
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.tfai_change_cpa(p_company, v_day - 1, (w ->> 'report_id')::uuid, c)) z WHERE z.value ->> 'id' = v_text) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "entry"}'); END IF;
    SELECT jsonb_object_agg(z.k, CASE WHEN (upper(coalesce(p ->> 'take', '')) = 'NO') IS DISTINCT FROM (z.k = 'cpa_left') THEN z.v - v_text WHEN z.v ? v_text THEN z.v ELSE z.v || to_jsonb(v_text) END) || jsonb_build_object('cpa_report', w -> 'report_id') INTO w FROM (SELECT q.k, coalesce(c -> q.k, '[]') AS v FROM unnest('{cpa,cpa_left}'::text[]) q (k)) z;
    c := c || w;
  ELSIF a = 'NEW' THEN
    w := coalesce(p -> 'values', '{}');
    SELECT q.minor, q.faults INTO v_minor, f FROM public.tfai_change_amount(p_company, 'shares', 'CAD', w -> 'shares') q;
    IF v_minor < 0 THEN f := f || public.tfai_trade_fault('shares', 'F-511', 'Enter an amount from 0.00 to 999,999,999.99.'); END IF;
    c := c || jsonb_build_object('shares', coalesce(v_minor, 0));
    v_rows := public.tfai_invoice_series_json(p_company);
    FOR x IN SELECT z.key, btrim(coalesce(w ->> lower(z.key), '')) AS said, z.value ->> 'prefix' AS was, (z.value ->> 'used')::boolean AS used FROM jsonb_each(v_rows) z ORDER BY z.key LOOP
      IF x.said = '' OR x.said = x.was THEN c := c || jsonb_build_object('series', coalesce(c -> 'series', '{}') || jsonb_build_object(lower(x.key), x.was)); CONTINUE; END IF;
      IF x.said !~ '^[A-Za-z][A-Za-z0-9]{0,5}$' THEN f := f || public.tfai_trade_fault(lower(x.key), 'F-511', 'Enter a letter and up to 5 more letters or digits.');
      ELSIF x.used THEN f := f || public.tfai_trade_fault(lower(x.key), 'F-511', 'Invoices have numbers with ' || x.was || ' already. It cannot change.'); END IF;
      c := c || jsonb_build_object('series', coalesce(c -> 'series', '{}') || jsonb_build_object(lower(x.key), x.said));
    END LOOP;
    IF lower(c #>> '{series,income}') = lower(c #>> '{series,expense}') THEN f := f || public.tfai_trade_fault('income', 'F-511', 'Choose two different beginnings.'); END IF;
  ELSIF a = 'TAKE' THEN h := public.tfai_change_take(p_company, p_user, h, p ->> 'seen');
  ELSIF a = 'UNDO' THEN
    v_reason := public.tfai_note_text(p, 'reason', 400, true);
    IF length(coalesce(v_reason, '')) < 3 THEN f := public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'); ELSE h := public.tfai_change_undo(p_company, p_user, h, v_reason); END IF;
  END IF;
  IF f <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', f)); END IF;
  IF a NOT IN ('TAKE', 'UNDO') THEN
    IF a <> 'START' AND c = h.content THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'state', h.state, 'version_no', h.version_no, 'first_day', v_day); END IF;
    h := public.tfai_change_put(p_company, p_user, v_period, 'DRAFT', c, NULL, NULL, a);
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('outcome', CASE a WHEN 'TAKE' THEN 'BOOKED' ELSE 'RECORDED' END, 'state', h.state, 'version_no', h.version_no, 'first_day', v_day, 'entry_no', h.entry_no, 'papers', CASE a WHEN 'TAKE' THEN jsonb_array_length(h.content #> '{taken,bills}') END));
END $fn$;
CREATE FUNCTION public.tfai_tool_change_over_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_change_act_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_change_get_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE h public.tfai_change_over; r jsonb; q jsonb; v_next date; v_own date; v_later bigint[]; v_state text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  h := public.tfai_change_now(p_company); v_next := public.tfai_change_next(p_company);
  SELECT min(y.start_date) INTO v_own FROM public.tfai_book_years(p_company) y;
  v_state := CASE WHEN h.state = 'TAKEN' OR h.state = 'DRAFT' AND v_own IS NULL THEN h.state WHEN v_own IS NOT NULL THEN 'OWN' ELSE 'NONE' END;
  r := jsonb_build_object('state', v_state, 'today', public.tfai_today(), 'may', public.tfai_line_confirm_right(p_company, p_user), 'version_no', h.version_no, 'next_day', v_next, 'next_known', EXISTS (SELECT 1 FROM public.tfai_change_years(p_company) y WHERE y.start_date = v_next),
    'years', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('fiscal_year', y.year, 'from', y.start_date, 'to', y.end_date, 'why', y.why)) ORDER BY y.start_date), '[]'::jsonb) FROM public.tfai_change_years(p_company) y),
    'undone', CASE WHEN h.state = 'UNDONE' THEN jsonb_build_object('by', public.tfai_person_name(h.set_by_id), 'at', h.set_at, 'reason', h.reason) END,
    'books', CASE WHEN v_state = 'NONE' THEN coalesce(h.content ->> 'kind', CASE WHEN NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind IN ('TRIAL_BALANCE', 'GL_DETAIL'))
                                                          AND public.tfai_iso_date((public.tfai_settings_accepted(p_company)).content #>> '{profile,F-016}') >= v_next THEN 'NEW' ELSE 'WAVE' END) END);
  IF v_state = 'DRAFT' THEN
    q := public.tfai_change_plan(p_company, h);
    r := r || jsonb_build_object('plan', q - 'lines', 'series', public.tfai_invoice_series_json(p_company), 'currencies', (SELECT jsonb_agg(c.code ORDER BY c.code <> 'CAD', c.code <> 'USD', c.code) FROM public.tfai_currency c), 'accounts', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account_id', a.id, 'name', a.name, 'names', nullif(a.names, '{}'::jsonb), 'group', a.grp, 'gifi_code', a.gifi_code))
      ORDER BY array_position('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[], a.grp), a.gifi_code NULLS LAST, lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE'));
  ELSIF v_state = 'TAKEN' THEN
    v_later := public.tfai_change_later(p_company, h);
    r := r || jsonb_build_object('taken', jsonb_strip_nulls(jsonb_build_object('first_day', (SELECT f.start_date FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = h.period_id), 'kind', h.content -> 'kind', 'entry_no', h.entry_no, 'total_minor', h.content #> '{taken,total_minor}', 'by', public.tfai_person_name(h.set_by_id), 'at', h.set_at,
      'invoices', (SELECT count(DISTINCT b.id) FROM public.tfai_bill b WHERE b.company_id = p_company AND b.side = 'INCOME' AND h.content #> '{taken,bills}' ? b.id::text), 'bills', (SELECT count(DISTINCT b.id) FROM public.tfai_bill b WHERE b.company_id = p_company AND b.side = 'EXPENSE' AND h.content #> '{taken,bills}' ? b.id::text),
      'later', cardinality(v_later), 'later_nos', to_jsonb(v_later[1:5]))));
  ELSIF v_state = 'OWN' THEN r := r || jsonb_build_object('taken', jsonb_build_object('first_day', v_own)); END IF;
  r := jsonb_strip_nulls(r);
  RETURN r || jsonb_build_object('originals', public.tfai_originals(p_company, r));
END $fn$;
CREATE FUNCTION public.tfai_tool_change_over_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_change_get_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- ---- the functions of the earlier steps that learn of the change
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    -- a year goes back to the outside ledger once every entry of it is taken out
    ['public.tfai_book_guard()', $a$EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = NEW.company_id AND e.period_id = NEW.period_id)$a$,
      $a$EXISTS (SELECT 1 FROM (SELECT DISTINCT ON (z.entry_no) z.state, z.period_id FROM public.tfai_entry z WHERE z.company_id = NEW.company_id ORDER BY z.entry_no, z.version_no DESC) e WHERE e.period_id = NEW.period_id AND e.state = 'POSTED')$a$],
    ['public.tfai_call_entry_app(jsonb,text,text)', $a$'book_entries_do'$a$, $a$'book_entries_do', 'change_over_get', 'change_over_do'$a$],
    ['public.tfai_log_rule(text,jsonb)', $a$      ('BOOK_SOURCE_SET', 'EVENT', true,$a$, $a$      ('CHANGE_OVER_TAKEN', 'EVENT', true, 'The books are kept here from ' || (d ->> 'day') || '. The opening balances are entry ' || coalesce(d ->> 'entry_no', '-') || '.'),
      ('CHANGE_OVER_UNDONE', 'EVENT', true, 'The change to own books from ' || (d ->> 'day') || ' was taken back.'),
      ('BOOK_SOURCE_SET', 'EVENT', true,$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END $do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
           AND p.proname ~ '^tfai_(change_(years|next|now|fresh|standard|link|trial|cpa|rows|aging|known|proposed|said|amount|papers|banks|prior|plan|put|take|later|undo|act_do|get_do)$|tool_change_over_(get|do)$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(change_(act|get)_do|tool_change_over_(get|do))\(' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('change_over_get', 'tfai_tool_change_over_get', true, 'DENY_CHANGE_OVER_GET', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{}', '{}', 'READ', 'ANY',
   'The change from an outside ledger to own books: the years with the reason why one cannot be taken over, the next possible first day, and for a change that was begun the trial balance, each account of it with its account here, the open invoices and bills, the CPA entries that the outside ledger does not show, and every check with its figures. Read only.'),
  ('change_over_do', 'tfai_tool_change_over_do', true, 'DENY_CHANGE_OVER_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,version_no,first_day,books,rows,foreign,side,entry,take,values,seen,reason}', '{"version_no": {"type": "integer"}, "rows": {"type": "array"}, "foreign": {"type": "array"}, "values": {"type": "object"}}', 'NO', 'ANY',
   'Prepare the change to own books step by step with the version_no of change_over_get: START (first_day, books WAVE or NEW), ACCOUNTS (rows with key and account, foreign with account_id and amount), PAPERS (side INCOME or EXPENSE, rows with party, number, day, due, currency, amount; without rows the reports are read again), CPA (entry, take YES or NO), NEW (values shares, expense, income). TAKE with seen, and UNDO with a reason, belong to a person in the web app.');
