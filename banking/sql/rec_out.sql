-- R-086 to R-092 (design section 11), TFAI-DEC-NEXT-004: the five tools of the reconciliation of a fiscal year, and the older functions that read it: what keeps
-- a year from being reviewed, what takes a review back, the order of the work of the AI, and the log.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- what changed since the report before: new differences, those that are settled, and those that look different now
CREATE FUNCTION public.tfai_rec_since(p_old jsonb, p_new jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS (SELECT x, n, x ->> 'key' AS k, public.tfai_rec_sha(x) AS s FROM jsonb_array_elements(p_old -> 'items') WITH ORDINALITY q (x, n) WHERE NOT x ? 'with'),
  b AS (SELECT x, n, x ->> 'key' AS k, public.tfai_rec_sha(x) AS s FROM jsonb_array_elements(p_new -> 'items') WITH ORDINALITY q (x, n) WHERE NOT x ? 'with')
  SELECT jsonb_build_object('new', (SELECT coalesce(jsonb_agg(b.k ORDER BY b.n), '[]'::jsonb) FROM b WHERE NOT EXISTS (SELECT 1 FROM a WHERE a.k = b.k)),
    'changed', (SELECT coalesce(jsonb_agg(b.k ORDER BY b.n), '[]'::jsonb) FROM b JOIN a ON a.k = b.k WHERE a.s <> b.s OR a.x ->> 'group' <> b.x ->> 'group'),
    'settled', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', a.k, 'source', a.x -> 'source', 'group', a.x -> 'group', 'code', a.x -> 'code', 'day', a.x -> 'day', 'text', a.x -> 'text', 'number', a.x -> 'number', 'amount', a.x -> 'amount', 'ledger', a.x -> 'ledger')) ORDER BY a.n), '[]'::jsonb)
                  FROM a WHERE NOT EXISTS (SELECT 1 FROM b WHERE b.k = a.k)))
$fn$;

CREATE FUNCTION public.tfai_reconcile_year_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_exp public.tfai_invoice_run;
  v_inc public.tfai_invoice_run;
  v_old public.tfai_rec_run;
  r public.tfai_rec_run;
  v jsonb;
  v_left bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  PERFORM public.tfai_year_closed(p_company, per);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  v := public.tfai_rec_open(p_company, per);
  IF v <> '[]'::jsonb THEN
    PERFORM public.tfai_refuse('E-REC-OPEN', jsonb_build_object('items', (SELECT jsonb_agg(jsonb_build_object('code', q.code, 'count', q.n) ORDER BY q.o)
      FROM (SELECT x ->> 'code' AS code, sum((x ->> 'count')::int) AS n, min(i) AS o FROM jsonb_array_elements(v) WITH ORDINALITY z (x, i) GROUP BY 1) q)));
  END IF;
  v_exp := public.tfai_invoice_store(p_company, p_user, 'EXPENSE', per);
  v_inc := public.tfai_invoice_store(p_company, p_user, 'INCOME', per);
  v := public.tfai_rec_compute(p_company, per, false, v_exp.result, v_inc.result);
  v_old := public.tfai_rec_latest(p_company, per.id);
  INSERT INTO public.tfai_rec_run (company_id, period_id, fiscal_year, result, result_sha256, facts_sha256, run_by_id, run_at)
  VALUES (p_company, per.id, public.tfai_fiscal_year_no(per),
          v || CASE WHEN v_old.id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('since', public.tfai_rec_since(v_old.result, v) || jsonb_build_object('run_id', v_old.id, 'run_at', v_old.run_at)) END,
          encode(sha256(convert_to(v::text, 'UTF8')), 'hex'), public.tfai_rec_facts(p_company, per), p_user, public.tfai_clock()) RETURNING * INTO r;
  v_left := public.tfai_rec_left(p_company, r);
  PERFORM public.tfai_audit(p_company, p_user, 'YEAR_RECONCILED', 'rec_run:' || r.id, jsonb_build_object('year', r.fiscal_year, 'items', (SELECT sum((c.value ->> 'n')::int) FROM jsonb_each(v -> 'counts') c), 'open', v_left));
  RETURN jsonb_build_object('run_id', r.id, 'run_at', r.run_at, 'fiscal_year', r.fiscal_year, 'period_end', per.end_date, 'counts', v -> 'counts', 'gaps', v -> 'gaps', 'open_differences', v_left);
END
$fn$;

CREATE FUNCTION public.tfai_reconcile_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  r public.tfai_rec_run;
  w public.tfai_rec_run;
  v jsonb;
  v_items jsonb := '[]'::jsonb;
  v_open jsonb;
  v_out jsonb;
  v_interim boolean := coalesce(p -> 'interim' = 'true'::jsonb, false);
  v_from int := 0;
  v_client boolean := public.tfai_is_client(p_user);
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  IF p ? 'group' AND NOT coalesce(p ->> 'group' = ANY ('{AGREES,DOCUMENTS_ONLY,LEDGER_ONLY,DIFFERS,TWICE,OTHER_RATE,MAILBOX_ONLY,WAITING,EXPLAINED}'::text[]), false) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "group"}'); END IF;
  IF p ? 'source' AND NOT coalesce(p ->> 'source' = ANY ('{BANK,BALANCE,INVOICES,COSTS,PAYROLL,GST,CRA,FILES,MAILBOX}'::text[]), false) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "source"}'); END IF;
  IF p ? 'start' THEN
    IF NOT public.tfai_intake_int(p -> 'start', 0, 1000000) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "start"}'); END IF;
    v_from := (p ->> 'start')::int;
  END IF;
  w := public.tfai_rec_latest(p_company, per.id);
  IF v_interim THEN
    v := public.tfai_rec_compute(p_company, per, true, public.tfai_invoice_compute(p_company, 'EXPENSE', per, '[]'), public.tfai_invoice_compute(p_company, 'INCOME', per, '[]'));
  ELSE
    r := w;
    IF p ? 'run_id' THEN
      SELECT * INTO r FROM public.tfai_rec_run x WHERE x.company_id = p_company AND x.period_id = per.id AND x.id = public.tfai_uuid(p ->> 'run_id');
      IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "run_id"}'); END IF;
    END IF;
    v := r.result;
  END IF;
  IF v IS NOT NULL THEN v_items := public.tfai_rec_state(p_company, per.id, v -> 'items'); END IF;
  v_open := CASE WHEN public.tfai_year_locked(p_company, per.end_date) IS NULL THEN public.tfai_rec_open(p_company, per) ELSE '[]'::jsonb END;
  WITH i AS MATERIALIZED (
    SELECT q.n, q.x ->> 'key' AS key, q.x ->> 'with' AS lead, q.x ->> 'source' AS src, CASE q.x ->> 'state' WHEN 'EXPLAINED' THEN 'EXPLAINED' ELSE q.x ->> 'group' END AS grp, CASE WHEN v_client AND q.x ->> 'state' = 'PROPOSED' THEN 'OPEN' ELSE q.x ->> 'state' END AS state,
           CASE WHEN v_client AND q.x ->> 'state' = 'PROPOSED' THEN (q.x - 'said') || '{"state": "OPEN"}'::jsonb ELSE q.x END AS x FROM jsonb_array_elements(v_items) WITH ORDINALITY q (x, n)),
  l AS MATERIALIZED (SELECT * FROM i WHERE i.lead IS NULL),
  g (code, o) AS (VALUES ('DOCUMENTS_ONLY', 1), ('LEDGER_ONLY', 2), ('DIFFERS', 3), ('TWICE', 4), ('OTHER_RATE', 5), ('MAILBOX_ONLY', 6), ('WAITING', 7), ('EXPLAINED', 8), ('AGREES', 9)),
  a AS (SELECT q.n, q.x ->> 'source' AS src, q.x FROM jsonb_array_elements(coalesce(v -> 'agreed', '[]'::jsonb)) WITH ORDINALITY q (x, n)),
  f AS (
    SELECT row_number() OVER (ORDER BY g.o, l.n) AS no, l.x || jsonb_strip_nulls(jsonb_build_object('mark', CASE WHEN v #> '{since,new}' ? l.key THEN 'NEW' WHEN v #> '{since,changed}' ? l.key THEN 'CHANGED' END, 'parts', (SELECT jsonb_agg(c.x ORDER BY c.n) FROM i c WHERE c.lead = l.key))) AS x
      FROM l JOIN g ON g.code = l.grp WHERE (NOT p ? 'group' OR l.grp = p ->> 'group') AND (NOT p ? 'source' OR l.src = p ->> 'source')
    UNION ALL SELECT row_number() OVER (ORDER BY a.n), a.x || '{"group": "AGREES"}'::jsonb FROM a WHERE p ->> 'group' = 'AGREES' AND (NOT p ? 'source' OR a.src = p ->> 'source'))
  SELECT jsonb_build_object('items', (SELECT coalesce(jsonb_agg(z.x ORDER BY z.no), '[]'::jsonb) FROM (SELECT * FROM f ORDER BY f.no OFFSET v_from LIMIT 100) z), 'total', (SELECT count(*) FROM f), 'start', v_from,
      'left', (SELECT count(*) FROM l WHERE l.state <> 'EXPLAINED' AND l.grp <> 'WAITING'), 'proposed', (SELECT count(*) FROM l WHERE l.state = 'PROPOSED'),
      'groups', (SELECT coalesce(jsonb_object_agg(q.grp, q.n), '{}'::jsonb) FROM (SELECT l.grp, count(*) AS n FROM l GROUP BY 1 UNION ALL SELECT 'AGREES', count(*) FROM a HAVING count(*) > 0) q),
      'counts', (SELECT coalesce(jsonb_object_agg(c.key, jsonb_build_object('n', c.value -> 'n', 'agrees', (SELECT count(*) FROM a WHERE a.src = c.key), 'open', (SELECT count(*) FROM l WHERE l.src = c.key AND l.state <> 'EXPLAINED' AND l.grp <> 'WAITING'),
                 'explained', (SELECT count(*) FROM l WHERE l.src = c.key AND l.state = 'EXPLAINED'), 'with', (SELECT count(*) FROM i WHERE i.src = c.key AND i.lead IS NOT NULL))), '{}'::jsonb) FROM jsonb_each(coalesce(v -> 'counts', '{}'::jsonb)) c))
    INTO v_out;
  RETURN v_out || jsonb_strip_nulls(jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.year_name, 'period_from', per.start_date, 'period_end', per.end_date, 'stage', public.tfai_year_stage(p_company, per), 'interim', v_interim, 'currency', v -> 'currency', 'gaps', v -> 'gaps',
      'next', CASE WHEN (v_out ->> 'total')::int > v_from + 100 THEN v_from + 100 END,
      'run', CASE WHEN r.id IS NOT NULL THEN jsonb_build_object('run_id', r.id, 'run_at', r.run_at, 'by', public.tfai_person_name(r.run_by_id), 'latest', r.id = w.id, 'current', r.id = w.id AND r.facts_sha256 = public.tfai_rec_facts(p_company, per)) END,
      'since', CASE WHEN v ? 'since' THEN jsonb_build_object('run_at', v #> '{since,run_at}', 'new', jsonb_array_length(v #> '{since,new}'), 'changed', jsonb_array_length(v #> '{since,changed}'), 'settled', v #> '{since,settled}') END,
      'open', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(x || jsonb_build_object('name', coalesce(x ->> 'name', (SELECT a.display_name FROM public.tfai_account a WHERE a.company_id = p_company AND a.id::text = x ->> 'account_id')))) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_open) WITH ORDINALITY q (x, n)),
      'open_count', (SELECT coalesce(sum((x ->> 'count')::int), 0) FROM jsonb_array_elements(v_open) x),
      'runs', (SELECT coalesce(jsonb_agg(jsonb_build_object('run_id', q.id, 'run_at', q.run_at, 'by', public.tfai_person_name(q.run_by_id), 'found', (SELECT count(*) FROM jsonb_array_elements(q.result -> 'items') x WHERE NOT x ? 'with' AND x ->> 'group' <> 'EXPLAINED')) ORDER BY q.seq DESC), '[]'::jsonb)
                 FROM (SELECT * FROM public.tfai_rec_run x WHERE x.company_id = p_company AND x.period_id = per.id ORDER BY x.seq DESC LIMIT 24) q),
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account_id', k.account_id, 'name', k.name, 'kind', k.kind, 'currency', k.currency, 'ledger', k.ledger, 'linked', k.linked, 'own', CASE WHEN k.chart_id IS NOT NULL THEN true END)) ORDER BY k.kind, k.name, k.account_id), '[]'::jsonb) FROM public.tfai_rec_link(p_company) k),
      'choices', CASE WHEN NOT v_client THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('account', q.account, 'name', q.name) ORDER BY q.role <> 'BANK', q.account), '[]'::jsonb) FROM (SELECT * FROM public.tfai_rec_accounts(p_company) o ORDER BY o.role <> 'BANK', o.account LIMIT 400) q) END,
      'entries', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'no', n.no, 'day', a.entry_date, 'text', a.description, 'amount', coalesce(a.amount_minor, (SELECT sum((l ->> 'debit_minor')::bigint) FROM jsonb_array_elements(a.lines) l))) ORDER BY n.no), '[]'::jsonb) FROM public.tfai_adjustment_numbers(p_company, per.id) n JOIN public.tfai_cpa_adjustment a ON a.company_id = p_company AND a.id = n.id
                   WHERE a.kind = 'BOOK' AND public.tfai_cpa_adjustment_state_of(a) NOT IN ('WITHDRAWN', 'REQUEST_CANCELLED'))));
END
$fn$;

-- what is said about differences of the last report: a person explains or takes back, an AI only proposes
CREATE FUNCTION public.tfai_difference_say(p_company uuid, p_user bigint, p jsonb, p_kind text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period := public.tfai_output_period(p_company, p);
  r public.tfai_rec_run;
  v_state jsonb;
  v_code text := coalesce(p ->> 'reason_code', '');
  v_accept boolean := coalesce(p_kind = 'EXPLAIN' AND p -> 'accept' = 'true'::jsonb, false);  -- the proposed reason, as it stands
  v_reason text;
  v_said text;
  v_adj uuid;
  v_ask jsonb := '{}'::jsonb;
  k text;
  s text;
  x jsonb;
  n int := 0;
BEGIN
  PERFORM public.tfai_year_closed(p_company, per);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  r := public.tfai_rec_latest(p_company, per.id);
  IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "keys"}'); END IF;
  IF jsonb_typeof(p -> 'keys') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'keys') NOT BETWEEN 1 AND 200 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'keys') q WHERE jsonb_typeof(q) <> 'string') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "keys"}'); END IF;
  IF p_kind <> 'WITHDRAW' AND NOT v_accept THEN
    IF v_code <> ALL ('{ADJUSTING_ENTRY,AFTER_YEAR_END,RATE_ACCEPTED,NO_DOCUMENT,BOOKED_ELSEWHERE,OTHER}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "reason_code", "allowed": ["ADJUSTING_ENTRY", "AFTER_YEAR_END", "RATE_ACCEPTED", "NO_DOCUMENT", "BOOKED_ELSEWHERE", "OTHER"]}'); END IF;
    v_reason := public.tfai_note_text(p, 'reason', 400, v_code <> 'OTHER');
    IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3, "max": 400}'); END IF;
    IF v_code = 'ADJUSTING_ENTRY' THEN
      SELECT a.id INTO v_adj FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK' AND a.id = public.tfai_uuid(p ->> 'adjustment_id') AND public.tfai_cpa_adjustment_state_of(a) NOT IN ('WITHDRAWN', 'REQUEST_CANCELLED');
      IF v_adj IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "adjustment_id"}'); END IF;
    END IF;
  END IF;
  v_state := public.tfai_rec_state(p_company, per.id, r.result -> 'items');
  FOR k IN SELECT DISTINCT q FROM jsonb_array_elements_text(p -> 'keys') q ORDER BY q LOOP
    n := n + 1;
    SELECT i INTO x FROM jsonb_array_elements(v_state) i WHERE i ->> 'key' = k AND NOT i ? 'with';
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'keys', 'row', n)); END IF;
    IF v_accept THEN
      IF x ->> 'state' <> 'PROPOSED' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'keys', 'row', n)); END IF;
      SELECT a.reason_code, a.reason, a.adjustment_id INTO v_code, v_reason, v_adj FROM public.tfai_rec_answer a WHERE a.company_id = p_company AND a.period_id = per.id AND a.item_key = k ORDER BY a.seq DESC LIMIT 1;
    END IF;
    IF p_kind = 'WITHDRAW' THEN
      IF NOT (x ? 'said' OR x ->> 'code' = 'ACCEPTED') THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'keys', 'row', n)); END IF;
    ELSIF x ->> 'state' = 'EXPLAINED' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'keys', 'row', n));
    ELSIF v_code = 'RATE_ACCEPTED' AND x ->> 'group' <> 'OTHER_RATE' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason_code', 'row', n)); END IF;
    INSERT INTO public.tfai_rec_answer (company_id, period_id, item_key, item_sha, kind, reason_code, reason, adjustment_id, by_id, at)
    VALUES (p_company, per.id, k, x ->> 'sha', p_kind, CASE WHEN p_kind <> 'WITHDRAW' THEN v_code END, CASE WHEN p_kind <> 'WITHDRAW' THEN v_reason END, v_adj, p_user, public.tfai_clock());
    -- a finding of the check of the invoices gets the same answer there: a person says it once
    v_said := coalesce(v_reason, CASE v_code WHEN 'ADJUSTING_ENTRY' THEN 'Covered by an adjusting entry of the CPA' WHEN 'AFTER_YEAR_END' THEN 'Paid or booked after the end of the year' WHEN 'RATE_ACCEPTED' THEN 'The other exchange rate is accepted'
      WHEN 'NO_DOCUMENT' THEN 'There is no document for this entry' WHEN 'BOOKED_ELSEWHERE' THEN 'Booked in another entry' ELSE 'Taken back on the page Ledger and reports' END);
    s := x ->> 'side';
    IF p_kind <> 'PROPOSE' AND x ? 'problem' AND (CASE p_kind WHEN 'EXPLAIN' THEN EXISTS (SELECT 1 FROM jsonb_array_elements((public.tfai_invoice_latest(p_company, s, per.id)).result -> 'problems') d WHERE d ->> 'subject' = k AND d ->> 'code' = x ->> 'problem')
         ELSE EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, s) d WHERE d.subject = k AND d.question = 'FINDING' AND d.target = x ->> 'problem' AND d.answer = 'ACCEPT') END) THEN
      v_ask := v_ask || jsonb_build_object(s, coalesce(v_ask -> s, '[]'::jsonb) || jsonb_build_array(jsonb_build_object('subject', k, 'question', 'FINDING', 'target', x ->> 'problem', 'answer', CASE p_kind WHEN 'EXPLAIN' THEN 'ACCEPT' ELSE 'REOPEN' END, 'reason', v_said)));
    END IF;
  END LOOP;
  FOR s, x IN SELECT e.key, e.value FROM jsonb_each(v_ask) e LOOP
    PERFORM public.tfai_invoice_answer_do(p_company, p_user, jsonb_build_object('side', s, 'period_end', per.end_date, 'answers', x));
  END LOOP;
  IF p_kind <> 'PROPOSE' THEN PERFORM public.tfai_audit(p_company, p_user, 'DIFFERENCES_EXPLAINED', 'rec_run:' || r.id, jsonb_build_object('year', r.fiscal_year, 'items', n, 'kind', p_kind, 'reason_code', nullif(v_code, ''))); END IF;
  RETURN jsonb_build_object('run_id', r.id, 'answered', n, 'open_differences', public.tfai_rec_left(p_company, r));
END
$fn$;
CREATE FUNCTION public.tfai_difference_explain_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_difference_say(p_company, p_user, p, CASE WHEN p -> 'withdraw' = 'true'::jsonb THEN 'WITHDRAW' ELSE 'EXPLAIN' END);
END
$fn$;
CREATE FUNCTION public.tfai_difference_propose_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN public.tfai_difference_say(p_company, p_user, p, 'PROPOSE');
END
$fn$;

-- the lines of one report of the ledger, from a line on
CREATE FUNCTION public.tfai_ledger_paper_lines(p_company uuid, p_report uuid, p_after int, p_limit int) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(z)) ORDER BY z.no), '[]'::jsonb) FROM (
    SELECT * FROM (
      SELECT l.line_no AS no, NULL::date AS day, l.account_code AS account, l.account_name AS name, l.debit_minor AS debit, l.credit_minor AS credit, NULL::bigint AS balance, NULL::date AS due
        FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = p_report
      UNION ALL SELECT l.line_no, l.entry_date, l.account_code, l.description, l.debit_minor, l.credit_minor, l.balance_minor, NULL
        FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = p_report
      UNION ALL SELECT l.line_no, l.document_date, l.document_number, l.party, NULL, NULL, l.total_minor, l.due_date
        FROM public.tfai_ledger_aging_line l WHERE l.company_id = p_company AND l.report_id = p_report
      UNION ALL SELECT l.row_no, l.entry_date, l.account_code, l.memo, l.debit_minor, l.credit_minor, NULL, NULL
        FROM public.tfai_ledger_row l WHERE l.company_id = p_company AND l.snapshot_id = p_report) u
     WHERE u.no > p_after ORDER BY u.no LIMIT p_limit) z
$fn$;

CREATE FUNCTION public.tfai_ledger_account_link_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_account;
  o record;
  cur public.tfai_recon_rules;
  v_text text;
  v_acc jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  SELECT * INTO a FROM public.tfai_account x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'account_id') AND x.kind IN ('BANK', 'CARD');
  IF a.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "account_id"}'); END IF;
  v_text := public.tfai_note_text(p, 'ledger_account', 120, true);  -- empty: the account has none any more
  cur := public.tfai_recon_rules_current(p_company);
  v_acc := cur.ledger_accounts - a.id::text;
  IF v_text IS NOT NULL THEN
    SELECT x.account, x.key INTO o FROM public.tfai_rec_accounts(p_company) x WHERE lower(x.account) = lower(v_text) ORDER BY x.account = v_text DESC, x.account LIMIT 1;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "ledger_account"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_rec_link(p_company) k WHERE k.account_id <> a.id AND k.ledger_key = o.key) THEN PERFORM public.tfai_refuse('E-LEDGER-ACCOUNT-USED', '{"field": "ledger_account"}'); END IF;
    v_acc := v_acc || jsonb_build_object(a.id::text, o.account);
  END IF;
  IF v_acc <> cur.ledger_accounts THEN
    INSERT INTO public.tfai_recon_rules (company_id, version_no, tolerances, materiality_minor, fx_rates, ledger_accounts, rules_sha256, reason, set_by_id, set_at)
    VALUES (p_company, cur.version_no + 1, cur.tolerances, cur.materiality_minor, cur.fx_rates, v_acc,
            encode(sha256(convert_to(jsonb_build_object('tolerances', cur.tolerances, 'materiality_minor', cur.materiality_minor, 'fx_rates', cur.fx_rates, 'ledger_accounts', v_acc)::text, 'UTF8')), 'hex'), 'Account of the ledger chosen', p_user, now());
    PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_ACCOUNT_LINKED', 'account:' || a.id, jsonb_strip_nulls(jsonb_build_object('name', a.display_name, 'ledger', v_acc ->> a.id::text, 'version_no', cur.version_no + 1)));
  END IF;
  RETURN jsonb_build_object('account_id', a.id, 'ledger_account', v_acc -> a.id::text);
END
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_ledger_paper_list_do(uuid,bigint,jsonb)',
$a$    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(z)) ORDER BY z.no), '[]'::jsonb) INTO v_lines FROM (
      SELECT * FROM (
        SELECT l.line_no AS no, NULL::date AS day, l.account_code AS account, l.account_name AS name, l.debit_minor AS debit, l.credit_minor AS credit, NULL::bigint AS balance, NULL::date AS due
          FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = q.report_id
        UNION ALL SELECT l.line_no, l.entry_date, l.account_code, l.description, l.debit_minor, l.credit_minor, l.balance_minor, NULL
          FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = q.report_id
        UNION ALL SELECT l.line_no, l.document_date, l.document_number, l.party, NULL, NULL, l.total_minor, l.due_date
          FROM public.tfai_ledger_aging_line l WHERE l.company_id = p_company AND l.report_id = q.report_id
        UNION ALL SELECT l.row_no, l.entry_date, l.account_code, l.memo, l.debit_minor, l.credit_minor, NULL, NULL
          FROM public.tfai_ledger_row l WHERE l.company_id = p_company AND l.snapshot_id = q.report_id) u
       WHERE u.no > v_at ORDER BY u.no LIMIT 500) z;
$a$,
$a$    v_lines := public.tfai_ledger_paper_lines(p_company, q.report_id, v_at, 500);
$a$],
    ['public.tfai_ledger_paper_list_do(uuid,bigint,jsonb)',
$a$  IF p ? 'report_id' THEN
$a$,
$a$  IF p ? 'day' THEN
    IF public.tfai_iso_date(p ->> 'day') IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-DATE', '{"field": "day"}'); END IF;
    RETURN jsonb_build_object('fiscal_year', v_year, 'day', p -> 'day', 'entries', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(z)) ORDER BY z.no), '[]'::jsonb) FROM (
      SELECT row_number() OVER (ORDER BY b.origin, b.entry_no, b.description, b.debit = 0, b.account, b.debit, b.credit) AS no, b.entry_date AS day, b.account, b.description AS name, nullif(b.debit, 0) AS debit, nullif(b.credit, 0) AS credit, b.entry_no AS entry, nullif(b.origin, 'WAVE') AS origin
        FROM public.tfai_book_row(p_company, public.tfai_iso_date(p ->> 'day'), public.tfai_iso_date(p ->> 'day')) b ORDER BY 1 LIMIT 500) z));
  END IF;
  IF p ? 'report_id' THEN
$a$],
    ['public.tfai_ledger_paper_list_do(uuid,bigint,jsonb)',
$a$jsonb_agg(jsonb_strip_nulls(to_jsonb(x)) ORDER BY x.fiscal_year DESC NULLS LAST, x.kind$a$,
$a$jsonb_agg(jsonb_strip_nulls(to_jsonb(x)) || CASE WHEN p -> 'content' = 'true'::jsonb AND NOT x.newer THEN jsonb_build_object('lines', public.tfai_ledger_paper_lines(p_company, x.report_id, 0, 40)) ELSE '{}'::jsonb END ORDER BY x.fiscal_year DESC NULLS LAST, x.kind$a$],
    ['public.tfai_year_open(uuid,public.tfai_fiscal_period)',
$a$    UNION ALL SELECT 4, jsonb_strip_nulls(jsonb_build_object('code', 'NOT_RECONCILED', 'account_id', i -> 'account_id', 'reason', coalesce(i ->> 'detail', i ->> 'state')))
      FROM jsonb_array_elements(public.tfai_close_checklist(p_company, per, per.start_date, per.end_date)) i WHERE i ->> 'item' = 'RECONCILIATION' AND i ->> 'state' <> 'SATISFIED'
$a$,
$a$    UNION ALL SELECT 4, x FROM public.tfai_rec_points(p_company, per) x
$a$],
    ['public.tfai_year_facts(uuid,public.tfai_fiscal_period)',
$a$    (SELECT string_agg(e.id::text, ';' ORDER BY e.id) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id)), 'UTF8')), 'hex')$a$,
$a$    (SELECT string_agg(e.id::text, ';' ORDER BY e.id) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id),
    (public.tfai_rec_latest(p_company, per.id)).result_sha256, (SELECT max(a.seq) FROM public.tfai_rec_answer a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind <> 'PROPOSE'),
    (SELECT string_agg(concat_ws('|', e.id, e.status, (SELECT extract(epoch FROM max(d.disposed_at)) FROM public.tfai_exception_disposition d WHERE d.company_id = p_company AND d.exception_id = e.id)), ';' ORDER BY e.id) FROM public.tfai_exception e
      WHERE e.company_id = p_company AND public.tfai_iso_date(public.tfai_exception_span(p_company, e) ->> 'to') BETWEEN per.start_date AND per.end_date),
    (SELECT string_agg(concat_ws('|', t.subject, t.class), ';' ORDER BY t.subject) FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t),
    (SELECT string_agg(concat_ws('|', i.item_id, i.version_no), ';' ORDER BY i.item_id) FROM public.tfai_cost_item_now(p_company) i WHERE i.from_date <= per.end_date AND i.to_date >= per.start_date)), 'UTF8')), 'hex')$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)',
$a$public.tfai_iso_date(z.j ->> 'to') BETWEEN per.start_date AND per.end_date),
$a$,
$a$public.tfai_iso_date(z.j ->> 'to') BETWEEN per.start_date AND per.end_date
    UNION ALL SELECT 7, 'RECONCILE', per.id::text, per.year_name FROM (SELECT public.tfai_rec_latest(p_company, per.id) AS r) k
     WHERE public.tfai_year_locked(p_company, per.end_date) IS NULL AND ((k.r).id IS NULL OR (k.r).facts_sha256 <> public.tfai_rec_facts(p_company, per)) AND public.tfai_rec_open(p_company, per) = '[]'::jsonb
    UNION ALL SELECT 7, 'EXPLAIN_DIFFERENCE', i ->> 'key', coalesce(i ->> 'text', i ->> 'code') FROM (SELECT public.tfai_rec_latest(p_company, per.id) AS r) k CROSS JOIN LATERAL jsonb_array_elements(public.tfai_rec_state(p_company, per.id, (k.r).result -> 'items')) i
     WHERE public.tfai_year_locked(p_company, per.end_date) IS NULL AND i ->> 'state' = 'OPEN' AND NOT i ? 'with' AND NOT i ? 'back'),
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'ai_steps', 'cra_notice_list', 'cra_notice_set', 'settings_fill', $a$,
$a$'ai_steps', 'cra_notice_list', 'cra_notice_set', 'settings_fill', 'reconcile_year', 'reconcile_list', 'difference_explain', 'difference_propose', 'ledger_account_link', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('YEAR_RECONCILED', 'EVENT', true, 'Fiscal year ' || coalesce(d ->> 'year', '') || ' reconciled with the ledger: ' || coalesce(d ->> 'items', '0') || ' items compared, ' || coalesce(d ->> 'open', '0') || ' differences open.'),
      ('DIFFERENCES_EXPLAINED', 'EVENT', true, 'Fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'items', '0') || CASE d ->> 'kind' WHEN 'WITHDRAW' THEN ' reasons for differences taken back.' ELSE ' differences explained.' END),
      ('LEDGER_ACCOUNT_LINKED', 'EVENT', true, 'Account ' || coalesce(d ->> 'name', '') || CASE WHEN d ->> 'ledger' IS NULL THEN ' has no account in the ledger any more.' ELSE ' is account ' || (d ->> 'ledger') || ' of the ledger.' END),
      ('LINES_CONFIRMED', 'EVENT', true, $a$]];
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
CREATE FUNCTION public.tfai_tool_reconcile_year(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_reconcile_year_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_reconcile_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_reconcile_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_difference_explain(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_difference_explain_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_difference_propose(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_difference_propose_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_ledger_account_link(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_ledger_account_link_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('reconcile_year', 'tfai_tool_reconcile_year', true, 'DENY_RECONCILE_YEAR', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'NO', 'CPA_FIRST',
        'Reconcile a fiscal year with its ledger: confirmed bank and card lines and the balances at the end of the year, reviewed invoices, costs of home and vehicle, payroll runs, amounts settled with the CRA, the files of the year and the mailbox. Refused with E-REC-OPEN while a confirmation or a review of the year is open (items names them). Each run is kept; reconcile_list shows its report.'),
       ('reconcile_list', 'tfai_tool_reconcile_list', true, 'DENY_RECONCILE_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,interim,run_id,group,source,start}', '{"fiscal_year": {"type": "integer"}, "interim": {"type": "boolean"}, "start": {"type": "integer"}}', 'READ', 'ANY',
        'The report of the last reconciliation of a fiscal year, or of an earlier one (run_id), 100 items at a time (start): counts of each source, items by group (DOCUMENTS_ONLY, LEDGER_ONLY, DIFFERS, TWICE, OTHER_RATE, MAILBOX_ONLY, EXPLAINED, and AGREES when it is asked for), what changed since the report before, what is still open before the year can be reconciled, and the account of the ledger of each bank account. Amounts are in cents. interim true shows the state of now with what waits for a confirmation: it is not complete and serves nothing else.'),
       ('difference_explain', 'tfai_tool_difference_explain', true, 'DENY_DIFFERENCE_EXPLAIN', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,keys,reason_code,reason,adjustment_id,accept,withdraw}', '{"fiscal_year": {"type": "integer"}, "keys": {"items": {"type": "string"}, "type": "array"}, "accept": {"type": "boolean"}, "withdraw": {"type": "boolean"}}', 'NO', 'CPA_FIRST',
        'Give the reason of differences of the last reconciliation (keys from reconcile_list): ADJUSTING_ENTRY with adjustment_id, AFTER_YEAR_END, RATE_ACCEPTED, NO_DOCUMENT, BOOKED_ELSEWHERE or OTHER with reason. accept true takes the proposed reasons as they stand, withdraw true takes the reason back or does not accept a proposal. Only the entry of the CPA or the owner in the web app counts; an AI uses difference_propose.'),
       ('difference_propose', 'tfai_tool_difference_propose', true, 'DENY_DIFFERENCE_PROPOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,keys,reason_code,reason,adjustment_id}', '{"fiscal_year": {"type": "integer"}, "keys": {"items": {"type": "string"}, "type": "array"}}', 'NO', 'ANY',
        'Propose the reason of differences of the last reconciliation, with the same fields as difference_explain. Say in reason what shows it. The difference stays open and is marked with the proposal until a person accepts it or writes another reason.'),
       ('ledger_account_link', 'tfai_tool_ledger_account_link', true, 'DENY_LEDGER_ACCOUNT_LINK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{account_id,ledger_account}', '{}', 'NO', 'CPA_FIRST',
        'Say which account of the ledger a bank account or card is (account_id from account_list, ledger_account as the ledger names it); without ledger_account it has none any more. Only the entry of the CPA or the owner in the web app counts.');
UPDATE public.tfai_tool SET params = params || '{content,day}'::text[], types = types || '{"content": {"type": "boolean"}}'::jsonb,
       description = description || ' content true adds the first 40 lines of each export in force; day gives the entries that count in the ledger on one day.' WHERE name = 'ledger_papers';

SET LOCAL ROLE tfai_svc;  -- the functions belong to it: only the owner takes rights away
REVOKE ALL ON FUNCTION
  public.tfai_rec_words(text),
  public.tfai_rec_rate(bigint, bigint, text, text),
  public.tfai_rec_accounts(uuid),
  public.tfai_rec_link(uuid),
  public.tfai_rec_rows(uuid, date, date),
  public.tfai_rec_subset(bigint, text[], bigint[]),
  public.tfai_rec_match(jsonb, jsonb),
  public.tfai_rec_items(text, jsonb, jsonb, jsonb, date, date, boolean, text),
  public.tfai_adjustment_numbers(uuid, uuid),
  public.tfai_rec_invoices(uuid, text, jsonb, jsonb),
  public.tfai_rec_compute(uuid, public.tfai_fiscal_period, boolean, jsonb, jsonb),
  public.tfai_rec_sha(jsonb),
  public.tfai_rec_latest(uuid, uuid),
  public.tfai_rec_state(uuid, uuid, jsonb),
  public.tfai_rec_open(uuid, public.tfai_fiscal_period),
  public.tfai_rec_facts(uuid, public.tfai_fiscal_period),
  public.tfai_rec_left(uuid, public.tfai_rec_run),
  public.tfai_rec_points(uuid, public.tfai_fiscal_period),
  public.tfai_rec_since(jsonb, jsonb),
  public.tfai_reconcile_year_do(uuid, bigint, jsonb),
  public.tfai_reconcile_list_do(uuid, bigint, jsonb),
  public.tfai_difference_say(uuid, bigint, jsonb, text),
  public.tfai_difference_explain_do(uuid, bigint, jsonb),
  public.tfai_difference_propose_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_lines(uuid, uuid, int, int),
  public.tfai_ledger_account_link_do(uuid, bigint, jsonb),
  public.tfai_tool_reconcile_year(jsonb),
  public.tfai_tool_reconcile_list(jsonb),
  public.tfai_tool_difference_explain(jsonb),
  public.tfai_tool_difference_propose(jsonb),
  public.tfai_tool_ledger_account_link(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_reconcile_year_do(uuid, bigint, jsonb),
  public.tfai_reconcile_list_do(uuid, bigint, jsonb),
  public.tfai_difference_explain_do(uuid, bigint, jsonb),
  public.tfai_difference_propose_do(uuid, bigint, jsonb),
  public.tfai_ledger_account_link_do(uuid, bigint, jsonb),
  public.tfai_tool_reconcile_year(jsonb),
  public.tfai_tool_reconcile_list(jsonb),
  public.tfai_tool_difference_explain(jsonb),
  public.tfai_tool_difference_propose(jsonb),
  public.tfai_tool_ledger_account_link(jsonb) TO tfai_app;
RESET ROLE;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 77;
UPDATE public.tfai_instance SET schema_head = 77;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
