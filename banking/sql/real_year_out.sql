-- Second correction of go-live 1 (TFAI-DEC-NEXT-005): what the work with a real year showed. No new table, no new tool.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- why an invoice does not stand in the list of those without any question; NULL: it does. It waits, nobody decided on it before, the AI read exactly this
-- reading, had no question and noted no doubt on any field, it was not entered as a cost, no check has anything to say, and its fiscal year is open
CREATE FUNCTION public.tfai_invoice_not_clear(p_company uuid, p_source uuid, p_record uuid) RETURNS text
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_extraction_record;
  ai public.tfai_invoice_review;
  c jsonb;
BEGIN
  r := public.tfai_invoice_reading(p_company, p_source);
  IF r.id IS NULL OR r.id IS DISTINCT FROM p_record THEN RETURN 'E-NOT-FOUND'; END IF;
  IF public.tfai_invoice_state(p_company, p_source) <> 'WAITING' THEN RETURN 'E-STATE-TRANSITION'; END IF;
  SELECT * INTO ai FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1;
  IF ai.id IS NULL OR ai.record_id IS DISTINCT FROM r.id OR ai.result <> 'OK' OR ai.points <> '[]'::jsonb OR coalesce(ai.private_cost, false)
     OR EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source AND w.actor = 'PERSON') THEN RETURN 'E-INVOICE-REASON'; END IF;
  IF r.kind <> 'INVOICE' AND public.tfai_cost_of_source(p_company, p_source) IS NOT NULL THEN RETURN 'E-INVOICE-REASON'; END IF;
  c := public.tfai_invoice_checks(p_company, r.id);
  IF c IS NULL OR EXISTS (SELECT 1 FROM jsonb_array_elements(c -> 'findings') z WHERE NOT z ? 'accepted') THEN RETURN 'E-INVOICE-REASON'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_invoice_taken(p_company, r.id) t WHERE public.tfai_year_locked(p_company, t.issue) IS NOT NULL) THEN RETURN 'E-YEAR-LOCKED'; END IF;
  RETURN NULL;
END
$fn$;

-- one press of a person for the list they see (Owner, 2026-12-28): each invoice is looked at again and decided as by its own press; one that is no longer
-- without a question, or that a check refuses, is left as it was and named
CREATE FUNCTION public.tfai_invoice_accept_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  z record;
  k record;
  o jsonb;
  v_code text;
  v_source uuid;
  v_done uuid[] := '{}';
  v_numbers jsonb := '[]'::jsonb;
  v_left jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF p ->> 'mark' IS DISTINCT FROM 'ACCEPTED' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "mark", "allowed": ["ACCEPTED"]}'); END IF;
  IF p ?| ARRAY['source_id', 'values', 'side', 'account', 'cost', 'document_kind', 'reason', 'reason_code', 'note', 'next_number'] OR jsonb_typeof(p -> 'invoices') <> 'array' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "invoices"}'); END IF;
  IF jsonb_array_length(p -> 'invoices') NOT BETWEEN 1 AND 50 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "invoices", "min": 1, "max": 50}'); END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'invoices') x WHERE jsonb_typeof(x) <> 'object' OR public.tfai_uuid(x ->> 'source_id') IS NULL OR public.tfai_uuid(x ->> 'record_id') IS NULL)
     OR (SELECT count(DISTINCT lower(x ->> 'source_id')) FROM jsonb_array_elements(p -> 'invoices') x) <> jsonb_array_length(p -> 'invoices') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "invoices"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  FOR z IN SELECT x.v, x.n FROM jsonb_array_elements(p -> 'invoices') WITH ORDINALITY x (v, n) ORDER BY x.n LOOP
    v_source := public.tfai_uuid(z.v ->> 'source_id');
    v_code := public.tfai_invoice_not_clear(p_company, v_source, public.tfai_uuid(z.v ->> 'record_id'));
    IF v_code IS NULL THEN
      BEGIN
        o := public.tfai_invoice_decide_do(p_company, p_user, jsonb_build_object('mark', 'ACCEPTED', 'source_id', v_source, 'in_list', true));
        v_done := v_done || v_source;
        v_numbers := v_numbers || jsonb_build_array(o -> 'number');
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN
        v_code := SQLERRM;
      END;
    END IF;
    IF v_code IS NOT NULL THEN
      v_left := v_left || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('source_id', v_source, 'code', v_code, 'name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = v_source))));
    END IF;
  END LOOP;
  FOR k IN SELECT DISTINCT d.side, f0.id, f0.end_date FROM (SELECT 'EXPENSE' AS side, issue_date FROM public.tfai_supplier_document WHERE company_id = p_company AND source_id = ANY (v_done)
             UNION SELECT 'INCOME', issue_date FROM public.tfai_customer_invoice WHERE company_id = p_company AND source_id = ANY (v_done)) d
      JOIN public.tfai_fiscal_period f0 ON f0.company_id = p_company AND f0.status <> 'WITHDRAWN' AND d.issue_date BETWEEN f0.start_date - 180 AND f0.end_date + 90
     WHERE (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, f) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = k.id;
  END LOOP;
  RETURN jsonb_build_object('outcome', CASE WHEN cardinality(v_done) > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'accepted', cardinality(v_done), 'numbers', v_numbers, 'left', v_left);
END
$fn$;

-- the accounts that take a CRA code: those of the chart of accounts; while no chart was read, those of the trial balances and of the entries of the CPA
CREATE FUNCTION public.tfai_gifi_map(p_company uuid)
  RETURNS TABLE (account_code text, account_name text, account_type text, active boolean, gifi_code text, gifi_basis text, line_no integer, report_id uuid)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH t AS MATERIALIZED (SELECT x.id, x.as_of, x.seq FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE'
                             AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL) r WHERE r.id IS NOT NULL)),
  b AS MATERIALIZED (SELECT btrim(l.account_code) AS code, btrim(l.account_name) AS name, t.id, t.as_of, t.seq, l.line_no AS n FROM t JOIN public.tfai_ledger_report_line l ON l.company_id = p_company AND l.report_id = t.id),
  a AS (
    SELECT 1 AS part, b.* FROM b
    UNION ALL
    SELECT 2, btrim(l ->> 'account'), btrim(l ->> 'account'), w.id, w.as_of, w.seq, 0 FROM (SELECT * FROM t ORDER BY t.as_of DESC, t.seq DESC LIMIT 1) w
      JOIN public.tfai_cpa_adjustment j ON j.company_id = p_company AND j.kind = 'BOOK' CROSS JOIN LATERAL jsonb_array_elements(j.lines) l
     WHERE NOT EXISTS (SELECT 1 FROM b WHERE lower(b.name) = lower(btrim(l ->> 'account')))),
  d AS (SELECT DISTINCT ON (lower(a.code)) a.* FROM a WHERE a.code <> '' ORDER BY lower(a.code), a.part, a.as_of DESC, a.seq DESC, a.n)
  SELECT m.account_code, m.account_name, m.account_type, m.active, m.gifi_code, m.gifi_basis, m.line_no, m.report_id FROM public.tfai_coa_map(p_company) m
  UNION ALL
  SELECT d.code, d.name, '', true, g.gifi_code, CASE WHEN g.gifi_code IS NOT NULL THEN 'USER' END, (row_number() OVER (ORDER BY d.part, d.as_of DESC, d.seq DESC, d.n, d.code))::integer, d.id
    FROM d LEFT JOIN LATERAL (SELECT x.gifi_code FROM public.tfai_coa_gifi x WHERE x.company_id = p_company AND x.account_code = d.code ORDER BY x.version_no DESC LIMIT 1) g ON true
$fn$;

-- the codes of several accounts with one reason: all of them or none
CREATE FUNCTION public.tfai_coa_gifi_list(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  z record;
  o jsonb;
  v_seen text[] := '{}';
  v_code text;
  v_new int := 0;
BEGIN
  IF p ? 'account_code' OR p ? 'gifi_code' OR jsonb_typeof(p -> 'codes') <> 'array' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "codes"}'); END IF;
  IF jsonb_array_length(p -> 'codes') NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "codes", "min": 1, "max": 200}'); END IF;
  FOR z IN SELECT x.v, x.n FROM jsonb_array_elements(p -> 'codes') WITH ORDINALITY x (v, n) ORDER BY x.n LOOP
    v_code := btrim(coalesce(z.v ->> 'account_code', ''));
    IF jsonb_typeof(z.v) <> 'object' OR v_code = '' OR v_code = ANY (v_seen) OR coalesce(z.v ->> 'gifi_code', '') !~ '^[0-9]{4}$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'codes', 'row', z.n)); END IF;
    IF NOT EXISTS (SELECT 1 FROM public.tfai_gifi_map(p_company) m WHERE m.account_code = v_code) THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'codes', 'row', z.n)); END IF;
    v_seen := v_seen || v_code;
    o := public.tfai_coa_gifi_set_do(p_company, p_user, jsonb_build_object('account_code', v_code, 'gifi_code', z.v ->> 'gifi_code', 'reason', p ->> 'reason'));
    v_new := v_new + (o ->> 'outcome' = 'RECORDED')::int;
  END LOOP;
  RETURN jsonb_build_object('outcome', CASE WHEN v_new > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'accounts', cardinality(v_seen), 'recorded', v_new);
END
$fn$;

-- a total counts only while every account with a balance has a kind: by its CRA code or by its type in the chart of accounts
CREATE FUNCTION public.tfai_tax_tb_known(p_tb jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(p_tb ->> 'state' = 'OK', false) AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_tb -> 'rows') z WHERE z ->> 'side' = 'UNKNOWN' AND (z ->> 'balance')::bigint <> 0)
$fn$;

-- the accounts with a balance that no total of the CRA codes can hold: they have no code of four digits, or one of no known kind
CREATE FUNCTION public.tfai_form_uncoded(p_rows jsonb) RETURNS SETOF jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT z FROM jsonb_array_elements(p_rows) z WHERE (z ->> 'balance')::bigint <> 0 AND (coalesce(z ->> 'gifi', '') !~ '^[0-9]{4}$' OR z ->> 'side' = 'UNKNOWN')
$fn$;

-- the first line of a schedule with empty totals says why
CREATE FUNCTION public.tfai_form_empty(p_rows jsonb) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN count(*) > 0 THEN jsonb_build_array(public.tfai_form_row('', '', 'Accounts with a balance and without a CRA code: ' || count(*) || '. A total that they can belong to is empty', NULL, NULL, 'See the sheet Open points')) ELSE '[]'::jsonb END FROM public.tfai_form_uncoded(p_rows)
$fn$;
REVOKE ALL ON FUNCTION public.tfai_invoice_not_clear(uuid, uuid, uuid), public.tfai_invoice_accept_list_do(uuid, bigint, jsonb), public.tfai_gifi_map(uuid), public.tfai_coa_gifi_list(uuid, bigint, jsonb), public.tfai_tax_tb_known(jsonb), public.tfai_form_uncoded(jsonb), public.tfai_form_empty(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_invoice_accept_list_do(uuid, bigint, jsonb) TO tfai_app;
-- Each piece replaces one place of the function as it is at schema head 79; a place that is not there exactly once stops the migration.
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$r.kind NOT IN ('COMPANY_PAPER', 'CRA_LETTER', 'INVOICE', 'BILL', 'RECEIPT')$a$,
$a$r.kind NOT IN ('COMPANY_PAPER', 'CRA_LETTER', 'INVOICE', 'BILL', 'RECEIPT', 'OTHER')$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_invoice_review_rows(p_company, NULL, per) r WHERE r.state = 'WAITING' HAVING count(*) > 0$a$,
$a$FROM public.tfai_invoice_review_rows(p_company, NULL, per) r WHERE r.state = 'WAITING'
       AND NOT coalesce(r.issue < (SELECT min(f.start_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'), false) HAVING count(*) > 0  -- one dated before the first fiscal year belongs to no year: it stays on the page of the review$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$(public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int = y.no HAVING count(*) > 0
    UNION ALL SELECT 11,$a$,
$a$(public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int = y.no
       AND (w.kind IS NULL OR w.kind = 'GL_DETAIL' OR (w.kind = 'TRIAL_BALANCE' AND coalesce(w.period_to BETWEEN per.start_date AND per.end_date, true))) HAVING count(*) > 0  -- only a report whose figures the reconciliation uses
    UNION ALL SELECT 11,$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$jsonb_build_object('code', 'EARLY_ROWS', 'count', count(*))$a$,
$a$jsonb_build_object('code', 'EARLY_ROWS', 'count', count(*), 'year', coalesce(per.year_name, public.tfai_fiscal_year_no(per)::text))$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$coalesce(c.account_type, '') AS type,$a$,
$a$coalesce(nullif(c.account_type, ''), (SELECT CASE m.grp WHEN 'EXPENSE' THEN 'Expense' WHEN 'INCOME' THEN 'Income' END FROM matched m WHERE m.source_key = lower(a.account)), '') AS type,$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$  n AS (SELECT a.account, coalesce(c.account_name, '')$a$,
$a$  -- the account of the own chart that a name of the ledger was given to: its group, and the bank account or card it stands for
  matched AS MATERIALIZED (SELECT q.source_key, k.grp, k.bank_account_id FROM (SELECT DISTINCT ON (m.source_key) m.source_key, m.account_id FROM public.tfai_account_match m WHERE m.company_id = p_company ORDER BY m.source_key, m.version_no DESC) q
                             JOIN public.tfai_chart_account k ON k.company_id = p_company AND k.id = q.account_id),
  n AS (SELECT a.account, coalesce(c.account_name, '')$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$FROM jsonb_each_text((public.tfai_recon_rules_current(p_company)).ledger_accounts)),$a$,
$a$FROM jsonb_each_text((public.tfai_recon_rules_current(p_company)).ledger_accounts)
           UNION SELECT m.source_key FROM matched m WHERE m.bank_account_id IS NOT NULL),$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$subcontract\w*|office|legal|accounting)\M') THEN 'COST'$a$,
$a$subcontract\w*|office|legal|accounting|parking|allowances?(?! for)|mileage|fuel|gas|gasoline|maintenance|leases?|leasing|subscriptions?|internet|phone|postage|courier|training|dues|licen[cs]es?)\M') THEN 'COST'$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$  g AS (SELECT * FROM public.tfai_gst_registration(p_company)),
$a$,
$a$  g AS (SELECT * FROM public.tfai_gst_registration(p_company)),
  -- without the review and the check of the invoices nobody knows whom the company paid: then the answer is open, not no
  inv AS MATERIALIZED (SELECT i.issue, i.state FROM public.tfai_invoice_review_rows(p_company, 'EXPENSE', NULL::public.tfai_fiscal_period) i),
  w AS MATERIALIZED (SELECT c.y, (SELECT count(*) FROM inv WHERE inv.state = 'WAITING' AND coalesce(extract(year FROM inv.issue)::int, c.y) = c.y) AS waits,
        EXISTS (SELECT 1 FROM inv JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.status <> 'WITHDRAWN' AND inv.issue BETWEEN f.start_date AND f.end_date
                 WHERE inv.state = 'ACCEPTED' AND extract(year FROM inv.issue)::int = c.y AND (public.tfai_invoice_latest(p_company, 'EXPENSE', f.id)).id IS NULL) AS unchecked FROM c),
$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$WHEN q.open > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.yes > 0 THEN$a$,
$a$WHEN q.open > 0 OR c.waits > 0 OR c.unchecked THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.yes > 0 THEN$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$q.open || ' supplier(s) not answered.' ELSE 'No supplier$a$,
$a$q.open || ' supplier(s) not answered.' WHEN c.waits > 0 THEN c.waits || ' invoice(s) wait for the review.' WHEN c.unchecked THEN 'The invoices are not checked yet.' ELSE 'No supplier$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$CASE WHEN q.yes + q.open > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T4A drafts' FROM c CROSS$a$,
$a$CASE WHEN q.yes + q.open > 0 OR c.waits > 0 OR c.unchecked THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T4A drafts' FROM w c CROSS$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$SELECT 5, 'T4A_NR', c.y, c.y::text, CASE WHEN q.n > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.n > 0 THEN 'Whether a supplier is outside Canada and worked in Canada is not recorded.' ELSE 'No supplier above $500.' END, CASE WHEN q.n > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, ''
      FROM c CROSS$a$,
$a$SELECT 5, 'T4A_NR', c.y, c.y::text, CASE WHEN q.n > 0 OR c.waits > 0 OR c.unchecked THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.n > 0 THEN 'Whether a supplier is outside Canada and worked in Canada is not recorded.' WHEN c.waits > 0 THEN c.waits || ' invoice(s) wait for the review.' WHEN c.unchecked THEN 'The invoices are not checked yet.' ELSE 'No supplier above $500.' END, CASE WHEN q.n > 0 OR c.waits > 0 OR c.unchecked THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, ''
      FROM w c CROSS$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$(o.supplier_key = d.party_key AND (o.number_key = d.number_key
$a$,
$a$(o.supplier_key = d.party_key AND ((o.number_key = d.number_key AND NOT (abs(d.issue_date - o.issue_date) > 300 AND o.total_minor <> d.total_minor))  -- the number of a policy or an account comes back each year with another amount
$a$],
    ['public.tfai_supdoc_duplicates(uuid, public.tfai_supplier_document)',
$a$AND o.number_key = d.number_key THEN 'SAME_NUMBER' END)$a$,
$a$AND o.number_key = d.number_key AND NOT (abs(o.issue_date - d.issue_date) > 300 AND o.total_minor <> d.total_minor) THEN 'SAME_NUMBER' END)$a$],
    ['public.tfai_supplier_key(text)',
$a$  SELECT nullif(left(regexp_replace(upper(coalesce(p_text, '')), '[^A-Z0-9]', '', 'g'), 200), '')$a$,
$a$  -- a name without any Latin letter or digit has its own key: X and 32 digits of the hash of its letters
  SELECT coalesce(nullif(left(regexp_replace(upper(coalesce(p_text, '')), '[^A-Z0-9]', '', 'g'), 200), ''),
    (SELECT 'X' || upper(left(encode(sha256(convert_to(z.w, 'UTF8')), 'hex'), 32)) FROM (SELECT regexp_replace(upper(coalesce(p_text, '')), '[\u0001-\u00BF\u2000-\u2BFF\u3000-\u303F\uFE30-\uFE4F\uFF00-\uFF0F\uFF1A-\uFF20\uFF3B-\uFF40\uFF5B-\uFF65\uFFE0-\uFFFF]', '', 'g') AS w) z WHERE z.w <> ''))$a$],
    ['public.tfai_ai_steps_do(uuid, bigint, jsonb)',
$a$     WHERE x.kind = 'TIMESHEET_PAYROLL' AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g$a$,
$a$     WHERE x.kind = 'TIMESHEET_PAYROLL' AND EXISTS (SELECT 1 FROM public.tfai_employee m WHERE m.company_id = p_company)  -- a timesheet belongs to an employee
       AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g$a$],
    ['public.tfai_check_ledger(uuid, bigint, public.tfai_fiscal_period)',
$a$'account', q.accounts #>> '{0,account}'$a$,
$a$'account', (SELECT string_agg(z.a ->> 'account', ', ' ORDER BY z.n) FROM jsonb_array_elements(q.accounts) WITH ORDINALITY z (a, n))$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$' does not agree with the trial balance of ' || q.day || '.' END$a$,
$a$' does not agree with the trial balance of ' || q.day || '. Accounts that differ: ' || (SELECT string_agg(z.a ->> 'account', ', ' ORDER BY z.n) FROM jsonb_array_elements(q.accounts) WITH ORDINALITY z (a, n)) || '.' END$a$],
    ['public.tfai_tax_compare_do(uuid, bigint, jsonb)',
$a$'compared', public.tfai_tax_compared(p_company, per, x),$a$,
$a$'compared', public.tfai_tax_compared(p_company, per, x),
      'trial_balance', CASE WHEN x #>> '{tb,source_id}' IS NOT NULL THEN jsonb_build_object('source_id', x #> '{tb,source_id}', 'day', x #> '{tb,day}', 'name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = (x #>> '{tb,source_id}')::uuid)) END,$a$],
    ['public.tfai_year_import_list_do(uuid, bigint, jsonb)',
$a$    'early', CASE WHEN per.start_date$a$,
$a$    -- rows before the first fiscal year without an answer, and the year in which they are answered
    'early_open', (SELECT jsonb_build_object('rows', n.n, 'fiscal_year', public.tfai_fiscal_year_no(f.y), 'period_end', (f.y).end_date) FROM (SELECT q AS y FROM public.tfai_fiscal_period q WHERE q.company_id = p_company AND q.status <> 'WITHDRAWN' ORDER BY q.start_date LIMIT 1) f
                     CROSS JOIN (SELECT count(*) AS n FROM public.tfai_early_rows(p_company) e WHERE e.answer IS NULL) n WHERE n.n > 0),
    'early', CASE WHEN per.start_date$a$],
    ['public.tfai_invoice_decide_do(uuid, bigint, jsonb)',
$a$     WHERE (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP$a$,
$a$     WHERE NOT p ? 'in_list' AND (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP  -- a list makes them once, at its end$a$],
    ['public.tfai_invoice_decide_do(uuid, bigint, jsonb)',
$a$jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'title', left(v_title, 120)$a$,
$a$jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'list', p -> 'in_list', 'title', left(v_title, 120)$a$],
    ['public.tfai_tool_invoice_mark(jsonb)',
$a$  RETURN public.tfai_invoice_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);$a$,
$a$  IF p ? 'invoices' THEN RETURN public.tfai_invoice_accept_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  RETURN public.tfai_invoice_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p - 'in_list');$a$],
    ['public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb)',
$a$  v_only boolean := coalesce(p ->> 'filter', '') = 'QUESTION';$a$,
$a$  v_only boolean := coalesce(p ->> 'filter', '') = 'QUESTION';
  v_clear jsonb := '[]'::jsonb;
  v_more boolean := false;
  k record;$a$],
    ['public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb)',
$a$  IF v_pick IS NULL OR p ? 'after' THEN$a$,
$a$  IF p ->> 'filter' = 'CLEAR' THEN  -- the list of those without any question: at most 50 at a time
    FOR k IN SELECT q.x FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (x, n) WHERE q.x ->> 'state' = 'WAITING' AND q.x ->> 'ai' = 'OK' ORDER BY q.n LOOP
      CONTINUE WHEN public.tfai_invoice_not_clear(p_company, (k.x ->> 'source_id')::uuid, (k.x ->> 'record_id')::uuid) IS NOT NULL;
      IF jsonb_array_length(v_clear) = 50 THEN v_more := true; EXIT; END IF;
      v_clear := v_clear || jsonb_build_array(k.x - '{state,ai,question,given}'::text[] || jsonb_strip_nulls(jsonb_build_object(
        'account', (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = (k.x ->> 'source_id')::uuid AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1),
        'copy_file_id', (SELECT r.copy_file_id FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.id = (k.x ->> 'record_id')::uuid))));
    END LOOP;
    RETURN jsonb_build_object('rows', v_rows, 'filter', 'CLEAR', 'clear', v_clear, 'clear_more', v_more,
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a WHERE a.account IN (SELECT z ->> 'account' FROM jsonb_array_elements(v_clear) z)));
  END IF;
  IF v_pick IS NULL OR p ? 'after' THEN$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_coa_map(p_company) m ORDER BY lower(m.account_code), m.line_no)$a$,
$a$FROM public.tfai_gifi_map(p_company) m ORDER BY lower(m.account_code), m.line_no)$a$],
    ['public.tfai_paper_list_do(uuid, bigint, jsonb)',
$a$FROM public.tfai_coa_map(p_company) m WHERE m.active)$a$,
$a$FROM public.tfai_gifi_map(p_company) m WHERE m.active)$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$  IF r.id IS NULL THEN
$a$,
$a$  IF r.id IS NULL THEN r := public.tfai_ledger_report_current(p_company, 'TRIAL_BALANCE', NULL); END IF;  -- without a chart the accounts of the trial balances
  IF r.id IS NULL THEN
$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$INTO v_accts FROM public.tfai_coa_map(p_company) m;$a$,
$a$INTO v_accts FROM public.tfai_gifi_map(p_company) m;$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$    'state', 'MAPPED',$a$,
$a$    'state', CASE r.kind WHEN 'TRIAL_BALANCE' THEN 'TRIAL_BALANCE' ELSE 'MAPPED' END,$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$FROM public.tfai_coa_map(p_company) m));$a$,
$a$FROM public.tfai_gifi_map(p_company) m));$a$],
    ['public.tfai_coa_gifi_set_do(uuid, bigint, jsonb)',
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
$a$,
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'codes' THEN RETURN public.tfai_coa_gifi_list(p_company, p_user, p); END IF;
$a$],
    ['public.tfai_coa_gifi_set_do(uuid, bigint, jsonb)',
$a$  r := public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL);
  IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
  SELECT * INTO m FROM public.tfai_coa_map(p_company) x WHERE x.account_code = v_code;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
$a$,
$a$  SELECT * INTO m FROM public.tfai_gifi_map(p_company) x WHERE x.account_code = v_code;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
  r.id := m.report_id;
$a$],
    ['public.tfai_decision_subject_coa_gifi(uuid, jsonb)',
$a$  SELECT jsonb_build_object('account_code', p ->> 'account_code',$a$,
$a$  SELECT CASE WHEN jsonb_typeof(p -> 'codes') = 'array' THEN jsonb_build_object('codes', (
    SELECT jsonb_agg(jsonb_build_array(x.v ->> 'account_code', m.report_id, m.active, m.gifi_code, m.gifi_basis, (SELECT max(g.version_no) FROM public.tfai_coa_gifi g WHERE g.company_id = p_company AND g.account_code = m.account_code)) ORDER BY x.n)
      FROM jsonb_array_elements(p -> 'codes') WITH ORDINALITY x (v, n) LEFT JOIN public.tfai_gifi_map(p_company) m ON m.account_code = btrim(coalesce(x.v ->> 'account_code', '')))) ELSE jsonb_build_object('account_code', p ->> 'account_code',$a$],
    ['public.tfai_decision_subject_coa_gifi(uuid, jsonb)',
$a$FROM public.tfai_coa_map(p_company) m
$a$,
$a$FROM public.tfai_gifi_map(p_company) m
$a$],
    ['public.tfai_decision_subject_coa_gifi(uuid, jsonb)',
$a$AND g.account_code = btrim(coalesce(p ->> 'account_code', ''))))$a$,
$a$AND g.account_code = btrim(coalesce(p ->> 'account_code', '')))) END$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$t AS (SELECT x -> 'totals' AS t WHERE x #>> '{tb,state}' = 'OK')$a$,
$a$t AS (SELECT x -> 'totals' AS t WHERE public.tfai_tax_tb_known(x -> 'tb'))$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$WHERE l ->> 'code' ~ '^[0-9]' AND x #>> '{tb,state}' = 'OK')$a$,
$a$WHERE l ->> 'code' ~ '^[0-9]' AND public.tfai_tax_tb_known(x -> 'tb'))$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN$a$,
$a$FROM g WHERE public.tfai_tax_tb_known(x -> 'tb') AND g.code NOT IN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  v_ok boolean := tb ->> 'state' = 'OK';$a$,
$a$  v_ok boolean := tb ->> 'state' = 'OK';
  v_part boolean := tb ->> 'state' = 'OK' AND NOT public.tfai_tax_tb_known(tb);  -- an account of unknown kind: the figures below rest on a part of the books, none of them is shown$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  IF v_ok AND v_net < 0 THEN$a$,
$a$  IF v_ok AND NOT v_part AND v_net < 0 THEN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$    v_ask := v_ask || public.tfai_tax_point('DONATION_LIMIT', NULL, v_donation); v_donation$a$,
$a$    IF NOT v_part THEN v_ask := v_ask || public.tfai_tax_point('DONATION_LIMIT', NULL, v_donation); END IF; v_donation$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NET_CAPITAL_LOSS'), v_caploss - v_left);$a$,
$a$IF NOT v_part THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NET_CAPITAL_LOSS'), v_caploss - v_left); END IF;$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NON_CAPITAL_LOSS'), v_loss - v_left);$a$,
$a$IF NOT v_part THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NON_CAPITAL_LOSS'), v_loss - v_left); END IF;$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  IF v_ok AND v_more > 0 THEN$a$,
$a$  IF v_ok AND NOT v_part AND v_more > 0 THEN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$(t ->> 'assets')::bigint >= 1000000000))) q (n, code, bad)$a$,
$a$(t ->> 'assets')::bigint >= 1000000000)),
      (8, 'KIND_UNKNOWN', v_part)) q (n, code, bad)$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'totals', t, 'sch1', v_one, 'net_income', CASE WHEN v_ok THEN v_net END,$a$,
$a$'totals', CASE WHEN v_part THEN (SELECT jsonb_object_agg(e.key, CASE WHEN e.key = 'unknown' THEN e.value ELSE 'null'::jsonb END) FROM jsonb_each(t) e) ELSE t END,
    'sch1', CASE WHEN v_part THEN (SELECT jsonb_agg(CASE WHEN z ->> 'code' IN ('A', '101', '102', '104', '111', '112', '121', '401', '300') THEN z || '{"amount": null}'::jsonb ELSE z END ORDER BY n) FROM jsonb_array_elements(v_one) WITH ORDINALITY q (z, n)) ELSE v_one END,
    'net_income', CASE WHEN v_ok AND NOT v_part THEN v_net END,$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'tax_expense', (t ->> 'tax')::bigint,$a$,
$a$'tax_expense', CASE WHEN NOT v_part THEN (t ->> 'tax')::bigint END,$a$],
    ['public.tfai_tax_says()',
$a$    ('NEED_CAPITAL', 'Taxable capital of the year before'),$a$,
$a$    ('NEED_CAPITAL', 'Taxable capital of the year before'), ('KIND_UNKNOWN', 'An account with a balance has neither a known CRA code nor a type. Until it has one, no total and no tax is worked out.'),$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$coalesce(f.bcap, 0) > 0 THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.net < 0$a$,
$a$coalesce(f.bcap, 0) > 0 THEN 'APPLICABLE' WHEN f.t ->> 'net' IS NULL THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.net < 0$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$ELSE 'No loss of this year and no confirmed loss of earlier years.' END$a$,
$a$WHEN f.t ->> 'net' IS NULL THEN 'The result of the year is not known.' ELSE 'No loss of this year and no confirmed loss of earlier years.' END$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$(510, '510', 'Ontario corporate minimum tax', CASE WHEN f.y ->> 'associated' = 'NO' THEN$a$,
$a$(510, '510', 'Ontario corporate minimum tax', CASE WHEN f.y ->> 'associated' = 'NO' AND f.t ->> 'assets' IS NOT NULL THEN$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$       CASE WHEN f.y ->> 'associated' = 'NO' THEN CASE WHEN (f.t ->> 'assets')$a$,
$a$       CASE WHEN f.t ->> 'assets' IS NULL THEN 'The assets and the revenue of the year are not known.' WHEN f.y ->> 'associated' = 'NO' THEN CASE WHEN (f.t ->> 'assets')$a$],
    ['public.tfai_form_totals(jsonb, bigint)',
$a$  s AS (SELECT coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1000' AND '1599'), 0)$a$,
$a$  -- an account with a balance and without a known code: the totals that its kind belongs to are not known, with an unknown kind none is
  h AS MATERIALIZED (SELECT DISTINCT CASE coalesce(z ->> 'side', CASE WHEN z ->> 'part' IN ('CA', 'FA') THEN 'ASSET' WHEN z ->> 'part' IN ('CL', 'LL') THEN 'LIABILITY' WHEN z ->> 'part' = 'EQ' THEN 'EQUITY' END)
                                                          WHEN 'ASSET' THEN '{1599,2008,2009,2178,2179,2589,2599}' WHEN 'LIABILITY' THEN '{3139,3450,3499,3640}' WHEN 'EQUITY' THEN '{3600,3620,3640,3660,3849}'
                                                          WHEN 'REVENUE' THEN '{8089,8299,8519,9369,9970}' WHEN 'EXPENSE' THEN '{8518,8519,9367,9368,9369,9970}' END::text[] AS codes FROM public.tfai_form_uncoded(p_rows) z),
  s AS (SELECT coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1000' AND '1599'), 0)$a$],
    ['public.tfai_form_totals(jsonb, bigint)',
$a$  SELECT v.c, v.l, v.a FROM s CROSS JOIN$a$,
$a$  SELECT v.c, v.l, CASE WHEN NOT EXISTS (SELECT 1 FROM h WHERE h.codes IS NULL OR v.c = ANY (h.codes)) THEN v.a END FROM s CROSS JOIN$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)::bigint + (t.t ->> 'net')::bigint, false)$a$,
$a$('3600', 'Retained earnings with the result of the year', (SELECT q.amount FROM public.tfai_form_totals(x #> '{tb,rows}', (t.t ->> 'net')::bigint) q WHERE q.code = '3600'), false)$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)::bigint + (t.t ->> 'net')::bigint, true)$a$,
$a$('3849', 'Retained earnings, end', (SELECT q.amount FROM public.tfai_form_totals(x #> '{tb,rows}', (t.t ->> 'net')::bigint) q WHERE q.code = '3849'), true)$a$],
    ['public.tfai_form_schedule_1(jsonb)',
$a$(SELECT coalesce(sum(s.amount), 0)::bigint FROM s WHERE s.code <> 'A' AND NOT s.less)$a$,
$a$(SELECT CASE WHEN coalesce(bool_and(s.amount IS NOT NULL), true) THEN coalesce(sum(s.amount), 0)::bigint END FROM s WHERE s.code <> 'A' AND NOT s.less)$a$],
    ['public.tfai_form_schedule_1(jsonb)',
$a$(SELECT coalesce(-sum(s.amount), 0)::bigint FROM s WHERE s.code <> 'A' AND s.less)$a$,
$a$(SELECT CASE WHEN coalesce(bool_and(s.amount IS NOT NULL), true) THEN coalesce(-sum(s.amount), 0)::bigint END FROM s WHERE s.code <> 'A' AND s.less)$a$],
    ['public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb)',
$a$public.tfai_form_sheet('Schedule 100', public.tfai_form_balance($a$,
$a$public.tfai_form_sheet('Schedule 100', public.tfai_form_empty(x #> '{tb,rows}') || public.tfai_form_balance($a$],
    ['public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb)',
$a$public.tfai_form_sheet('Schedule 125', public.tfai_form_income(x))$a$,
$a$public.tfai_form_sheet('Schedule 125', public.tfai_form_empty(x #> '{tb,rows}') || public.tfai_form_income(x))$a$],
    ['public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb)',
$a$THEN public.tfai_form_balance(v_open -> 'rows', 0)$a$,
$a$THEN public.tfai_form_empty(v_open -> 'rows') || public.tfai_form_balance(v_open -> 'rows', 0)$a$],
    ['public.tfai_form_opening(uuid, public.tfai_fiscal_period, jsonb)',
$a$a.r ->> 'part' IN ('RV', 'CS', 'EX', 'FM', 'TX') AND a.start <> 0$a$,
$a$a.r ->> 'part' NOT IN ('CA', 'FA', 'CL', 'LL', 'EQ') AND a.start <> 0$a$],
    ['public.tfai_invoice_review_rows(uuid, text, public.tfai_fiscal_period)',
$a$a.result, a.result IS DISTINCT FROM 'OK'$a$,
$a$a.result, a.result IS DISTINCT FROM 'OK' OR a.points <> '[]'::jsonb$a$],
    ['public.tfai_invoice_review_rows(uuid, text, public.tfai_fiscal_period)',
$a$LEFT JOIN LATERAL (SELECT w.result FROM public.tfai_invoice_review w$a$,
$a$LEFT JOIN LATERAL (SELECT w.result, w.points FROM public.tfai_invoice_review w$a$]];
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
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET params = '{source_id,mark,note,side,values,account,cost,document_kind,reason,reason_code,next_number,invoices}', types = '{"values": {"type": "object"}, "next_number": {"type": "boolean"}, "invoices": {"type": "array"}}',
  description = 'The decision of a person on one invoice, in the web app only: ACCEPTED (it counts and gets its number; values holds the fields that were corrected), REPLACE (a corrected one is requested), REJECTED or NOT_INVOICE with document_kind. A change after a decision needs a reason. invoices ([{source_id, record_id}], up to 50, instead of source_id) accepts the marked ones of the list without a question.' WHERE name = 'invoice_mark';
UPDATE public.tfai_tool SET description = 'The invoices of one fiscal year, or all of them, with the state of the review: waiting, accepted, rejected, to be replaced or not an invoice, and the number each one got. view REVIEW gives the invoices to review with one of them in full: the one of source_id, else the first that waits; after names the one before it, filter QUESTION leaves only those with a question, filter CLEAR lists those without any.' WHERE name = 'invoice_documents';
UPDATE public.tfai_tool SET params = '{account_code,gifi_code,reason,codes}', types = '{"codes": {"type": "array"}}',
  description = 'Record the GIFI code (four digits, or null to clear it) of one account of the map, with a reason; codes ([{account_code, gifi_code}], up to 200) records several with one reason and one decision. Each record is a new version; the ledger''s chart of accounts is not changed. The user''s decision, confirmed in the web app (over MCP it awaits that confirmation).' WHERE name = 'coa_gifi_set';
UPDATE public.tfai_tool SET description = 'The account map of the company from its newest chart-of-accounts export, or while there is none from its trial balances: every account with code, name, type, active and GIFI code (and whether the code is the export''s or the user''s), the snapshot it comes from, and the GIFI coverage: how many accounts have a code and which do not.' WHERE name = 'coa_map_get';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 80;
UPDATE public.tfai_instance SET schema_head = 80;
