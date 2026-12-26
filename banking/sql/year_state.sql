-- Second part of the migration: what stands in the way of the review of a fiscal year, the review itself and the state of the year (OPEN, REVIEWED, FILED, CLOSED; TFAI-NVR-002 R-099, R-100).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- R-104: nothing changes in a closed year, for anyone; a filed one still takes entries with a reason
CREATE FUNCTION public.tfai_year_closed(p_company uuid, per public.tfai_fiscal_period) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN
    RAISE EXCEPTION 'E-YEAR-LOCKED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date)::text;
  END IF;
END
$fn$;

-- the lines of a year in another currency, with the rate the value in the currency of the books comes from
CREATE FUNCTION public.tfai_year_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (line_id uuid, account_id uuid, day date, currency text, amount_minor bigint, value_minor bigint, rate_date date)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH c AS MATERIALIZED (SELECT coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') AS func, (public.tfai_recon_rules_current(p_company)).fx_rates AS rates)
  SELECT t.id, t.account_id, t.posted_on, t.currency, t.amount_minor, (q.x ->> 'value_minor')::bigint, (q.x ->> 'rate_date')::date
    FROM c JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.posted_on BETWEEN per.start_date AND per.end_date AND t.duplicate_of_id IS NULL AND t.currency <> c.func
   CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(p_company, t.id, c.func, c.rates) AS x) q
$fn$;

-- everything that has to be settled before "Reviewed" (13.1, 13.9, 13.10): one element per point, each with what leads to it
CREATE FUNCTION public.tfai_year_open(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH s AS MATERIALIZED (SELECT x.id, x.account_id, x.period_start, x.period_end, public.tfai_statement_wait(p_company, x.id) AS wait FROM public.tfai_statement x WHERE x.company_id = p_company AND x.period_start <= per.end_date AND x.period_end >= per.start_date),
  l AS MATERIALIZED (SELECT r.*, s.wait FROM public.tfai_line_confirm_rows(p_company, per.start_date, per.end_date, NULL, NULL) r LEFT JOIN s ON s.id = r.statement_id),
  own AS (SELECT EXISTS (SELECT 1 FROM public.tfai_book b WHERE b.company_id = p_company AND b.period_id = per.id AND b.source = 'OWN') AS yes),
  tb AS MATERIALIZED (SELECT public.tfai_tax_tb(p_company, per) AS j FROM own WHERE NOT own.yes),
  run AS MATERIALIZED (SELECT s.side, public.tfai_invoice_latest(p_company, s.side, per.id) AS r FROM (VALUES ('EXPENSE'), ('INCOME')) s (side)),
  q (o, point) AS (
    SELECT 1, jsonb_build_object('code', 'STATEMENT_OPEN', 'statement_id', s.id, 'account_id', s.account_id, 'from', s.period_start, 'to', s.period_end, 'reason', s.wait) FROM s WHERE s.wait IS NOT NULL
    UNION ALL SELECT 2, jsonb_build_object('code', 'LINES_UNCONFIRMED', 'statement_id', l.statement_id, 'account_id', l.account_id, 'count', count(*), 'from', min(l.posted_on), 'to', max(l.posted_on))
      FROM l WHERE l.confirmation_id IS NULL AND l.wait IS NULL GROUP BY l.statement_id, l.account_id
    UNION ALL SELECT 3, jsonb_build_object('code', 'LINE_NEEDS_ANSWER', 'line_id', l.line_id, 'statement_id', l.statement_id, 'account_id', l.account_id, 'day', l.posted_on, 'text', l.description, 'amount_minor', greatest(l.in_minor, l.out_minor), 'currency', l.currency)
      FROM l WHERE l.confirmation_id IS NOT NULL AND l.class = 'UNRESOLVED'
    UNION ALL SELECT 4, jsonb_strip_nulls(jsonb_build_object('code', 'NOT_RECONCILED', 'account_id', i -> 'account_id', 'reason', coalesce(i ->> 'detail', i ->> 'state')))
      FROM jsonb_array_elements(public.tfai_close_checklist(p_company, per, per.start_date, per.end_date)) i WHERE i ->> 'item' = 'RECONCILIATION' AND i ->> 'state' <> 'SATISFIED'
    UNION ALL SELECT 5, CASE WHEN (run.r).id IS NULL THEN jsonb_build_object('code', 'INVOICES_NOT_CHECKED', 'side', run.side) ELSE jsonb_build_object('code', 'INVOICES_OPEN', 'side', run.side, 'count', (run.r).result #> '{counts,problems}') END
      FROM run WHERE (run.r).id IS NULL OR ((run.r).result #>> '{counts,problems}')::int > 0
    UNION ALL SELECT 6, jsonb_build_object('code', 'EXCEPTION_OPEN', 'exception_id', e -> 'exception_id', 'reason', e -> 'code')
      FROM jsonb_array_elements(public.tfai_close_high_critical(p_company, per.start_date, per.end_date) #> '{evidence,exceptions}') e
    UNION ALL SELECT 7, jsonb_build_object('code', 'OFFICE_AREAS_WAITING', 'count', count(*)) FROM public.tfai_office_area a
     WHERE a.company_id = p_company AND a.state = 'WAITING' AND a.valid_from <= per.end_date AND a.valid_to >= per.start_date HAVING count(*) > 0
    UNION ALL SELECT 8, jsonb_strip_nulls(jsonb_build_object('code', tb.j ->> 'state', 'day', tb.j -> 'day')) FROM tb WHERE tb.j ->> 'state' <> 'OK'
    UNION ALL SELECT 9, jsonb_build_object('code', 'ACCOUNT_WITHOUT_CODE', 'account', concat_ws(' ', x ->> 'account', nullif(x ->> 'name', x ->> 'account'))) FROM tb CROSS JOIN LATERAL jsonb_array_elements(tb.j -> 'rows') x WHERE x ->> 'gifi' IS NULL
    UNION ALL SELECT 9, jsonb_build_object('code', 'ACCOUNT_WITHOUT_CODE', 'account', c.name, 'chart_account_id', c.id) FROM own JOIN public.tfai_chart_account c ON own.yes AND c.company_id = p_company AND c.gifi_code IS NULL
     WHERE EXISTS (SELECT 1 FROM public.tfai_entry e JOIN public.tfai_entry_line z ON z.company_id = e.company_id AND z.entry_id = e.id WHERE e.company_id = p_company AND e.period_id = per.id AND z.account_id = c.id)
    UNION ALL SELECT 10, jsonb_build_object('code', 'RATE_MISSING', 'line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor) FROM public.tfai_year_rates(p_company, per) x WHERE x.value_minor IS NULL)
  SELECT coalesce(jsonb_agg(q.point ORDER BY q.o, q.point ->> 'day', q.point ->> 'from', q.point::text), '[]'::jsonb) FROM q
$fn$;

-- the same points counted by kind, in their order
CREATE FUNCTION public.tfai_year_open_counts(p_open jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'count', q.n) ORDER BY q.o), '[]'::jsonb)
    FROM (SELECT x ->> 'code' AS code, count(*) AS n, min(i) AS o FROM jsonb_array_elements(p_open) WITH ORDINALITY z (x, i) GROUP BY 1) q
$fn$;

-- the amounts at a rate more than seven days older than their day: listed with the review, they do not stop it
CREATE FUNCTION public.tfai_year_old_rates(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', x.line_id, 'account_id', x.account_id, 'day', x.day, 'currency', x.currency, 'amount_minor', x.amount_minor, 'value_minor', x.value_minor, 'rate_date', x.rate_date) ORDER BY x.day, x.line_id), '[]'::jsonb)
    FROM public.tfai_year_rates(p_company, per) x WHERE x.rate_date < x.day - 7
$fn$;

-- Everything a review looked at, as one mark: another mark later means that something of the year changed, and the review is out of date. What is recorded after the review on purpose is not in it: the filed
-- return, the notice of the CRA and the figures of both. The sale of an asset after the year does not change the year.
CREATE FUNCTION public.tfai_year_facts(p_company uuid, per public.tfai_fiscal_period) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(concat_ws(E'\n',
    per.start_date, per.end_date, (SELECT b.source FROM public.tfai_book b WHERE b.company_id = p_company AND b.period_id = per.id),
    public.tfai_tax_tb(p_company, per)::text,
    (SELECT string_agg(concat_ws('|', t.id, t.version_no, t.duplicate_of_id, (SELECT max(c.version_no) FROM public.tfai_line_class c WHERE c.company_id = t.company_id AND c.line_id = t.id),
                                 (SELECT max(x.version_no) FROM public.tfai_line_fx x WHERE x.company_id = t.company_id AND x.line_id = t.id)), ';' ORDER BY t.id)
       FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.posted_on BETWEEN per.start_date AND per.end_date),
    (SELECT string_agg(concat_ws('|', x.line_id, x.value_minor), ';' ORDER BY x.line_id) FROM public.tfai_year_rates(p_company, per) x),
    (SELECT string_agg(concat_ws('|', d.id, d.values_sha256, r.state), ';' ORDER BY d.id) FROM (SELECT s.id, s.record_id, s.values_sha256, s.issue_date FROM public.tfai_supplier_document s WHERE s.company_id = p_company
                          UNION ALL SELECT c.id, c.record_id, c.values_sha256, c.issue_date FROM public.tfai_customer_invoice c WHERE c.company_id = p_company) d
       JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = d.record_id WHERE d.issue_date BETWEEN per.start_date AND per.end_date),
    (public.tfai_invoice_latest(p_company, 'EXPENSE', per.id)).result_sha256, (public.tfai_invoice_latest(p_company, 'INCOME', per.id)).result_sha256,
    (SELECT string_agg(concat_ws('|', l.id, l.state), ';' ORDER BY l.id) FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
      WHERE l.company_id = p_company AND t.pay_date BETWEEN per.start_date AND per.end_date),
    (SELECT string_agg(s.id::text, ';' ORDER BY s.id) FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.effective_from <= per.end_date),
    (SELECT string_agg(concat_ws('|', a.id, a.state), ';' ORDER BY a.id) FROM public.tfai_office_area a WHERE a.company_id = p_company AND a.valid_from <= per.end_date AND a.valid_to >= per.start_date),
    (SELECT string_agg(g.id::text, ';' ORDER BY g.id) FROM public.tfai_gst_event g WHERE g.company_id = p_company AND coalesce(g.to_date, g.day) BETWEEN per.start_date AND per.end_date AND g.kind NOT IN ('FILED', 'ASSESSED')),
    (SELECT string_agg(e.kind || (CASE WHEN coalesce(e.content ->> 'disposed', e.content ->> 'sold') > per.end_date::text THEN e.content - '{disposed,sold,proceeds,proceeds_cad}'::text[] ELSE e.content END)::text, ';' ORDER BY e.item_id)
       FROM unnest('{ASSET,DEFERRAL,INVESTMENT,LOAN,SHAREHOLDER,MOVEMENT,DIVIDEND,PAYEE,SLIP,TAX_YEAR,CCA_CLASS,ASSOCIATE}'::text[]) k CROSS JOIN LATERAL public.tfai_register_at(p_company, k, per.end_date) e
      WHERE coalesce((SELECT min(v.value) FROM jsonb_each_text(e.content) v WHERE v.value ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'), '') <= per.end_date::text),
    (SELECT string_agg(e.id::text, ';' ORDER BY e.id) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id)), 'UTF8')), 'hex')
$fn$;

CREATE FUNCTION public.tfai_year_review_last(p_company uuid, p_period uuid) RETURNS public.tfai_year_review
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT * FROM public.tfai_year_review r WHERE r.company_id = p_company AND r.period_id = p_period ORDER BY r.id DESC LIMIT 1 $fn$;

CREATE FUNCTION public.tfai_year_stage(p_company uuid, per public.tfai_fiscal_period) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_year_review;
BEGIN
  IF public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN RETURN 'CLOSED'; END IF;
  IF public.tfai_year_state(p_company, per) = 'FINALIZED' OR public.tfai_year_lock_json(p_company, per) -> 'filed' <> 'null' THEN RETURN 'FILED'; END IF;
  r := public.tfai_year_review_last(p_company, per.id);
  RETURN CASE WHEN r.act = 'REVIEWED' AND r.facts_sha256 = public.tfai_year_facts(p_company, per) THEN 'REVIEWED' ELSE 'OPEN' END;
END
$fn$;

CREATE FUNCTION public.tfai_year_review_json(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_year_review := public.tfai_year_review_last(p_company, per.id);
  v_open jsonb := public.tfai_year_open(p_company, per);
BEGIN
  RETURN jsonb_build_object('period_id', per.id, 'fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.year_name, 'period_start', per.start_date, 'period_end', per.end_date,
    'stage', public.tfai_year_stage(p_company, per),
    'review', CASE WHEN r.act = 'REVIEWED' THEN jsonb_strip_nulls(jsonb_build_object('at', r.acted_at, 'by', (SELECT nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), '') FROM public.auth_user u WHERE u.id = r.acted_by_id), 'note', r.note,
                'out_of_date', r.facts_sha256 <> public.tfai_year_facts(p_company, per))) END,
    'missing', (SELECT coalesce(jsonb_agg(x ORDER BY i), '[]'::jsonb) FROM jsonb_array_elements(v_open) WITH ORDINALITY z (x, i) WHERE i <= 500), 'missing_counts', public.tfai_year_open_counts(v_open), 'old_rates', public.tfai_year_old_rates(p_company, per),
    'history', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('act', h.act, 'at', h.acted_at, 'by', (SELECT nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), '') FROM public.auth_user u WHERE u.id = h.acted_by_id), 'note', h.note, 'old_rates', nullif(jsonb_array_length(h.shown -> 'old_rates'), 0)))
                         ORDER BY h.id DESC), '[]'::jsonb) FROM public.tfai_year_review h WHERE h.company_id = p_company AND h.period_id = per.id));
END
$fn$;

CREATE FUNCTION public.tfai_year_review_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ?| ARRAY['fiscal_year', 'period_end'] THEN RETURN public.tfai_year_review_json(p_company, public.tfai_output_period(p_company, p)); END IF;
  RETURN jsonb_build_object('years', (SELECT coalesce(jsonb_agg(jsonb_build_object('period_id', f.id, 'fiscal_year', public.tfai_fiscal_year_no(f), 'year_name', f.year_name, 'period_start', f.start_date, 'period_end', f.end_date,
    'stage', public.tfai_year_stage(p_company, f)) ORDER BY f.start_date DESC), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_year_review(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_year_review_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_year_review_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  r public.tfai_year_review;
  v_act text := coalesce(p ->> 'act', '');
  v_note text;
  v_open jsonb;
  v_facts text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_act NOT IN ('REVIEWED', 'WITHDRAWN') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "act", "allowed": ["REVIEWED", "WITHDRAWN"]}'); END IF;
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-year-lock:' || p_company, 0));
  PERFORM public.tfai_year_closed(p_company, per);
  r := public.tfai_year_review_last(p_company, per.id);
  v_facts := public.tfai_year_facts(p_company, per);
  IF v_act = 'WITHDRAWN' THEN
    IF r.act IS DISTINCT FROM 'REVIEWED' THEN PERFORM public.tfai_refuse('E-REVIEW-NONE', '{"field": "act"}'); END IF;
    v_note := public.tfai_note_text(p, 'note', 400);
  ELSE
    IF r.act = 'REVIEWED' AND r.facts_sha256 = v_facts THEN PERFORM public.tfai_refuse('E-REVIEW-DONE', '{"field": "act"}'); END IF;
    v_open := public.tfai_year_open(p_company, per);
    IF v_open <> '[]' THEN  -- 13.1: the points are named, the year does not count as reviewed
      PERFORM public.tfai_refuse('E-REVIEW-OPEN', jsonb_build_object('items', public.tfai_year_open_counts(v_open)));
    END IF;
    v_note := public.tfai_note_text(p, 'note', 400, true);
  END IF;
  INSERT INTO public.tfai_year_review (company_id, period_id, act, facts_sha256, shown, note, acted_by_id, acted_at)
  VALUES (p_company, per.id, v_act, v_facts, jsonb_build_object('old_rates', public.tfai_year_old_rates(p_company, per)), v_note, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, CASE v_act WHEN 'REVIEWED' THEN 'YEAR_REVIEWED' ELSE 'YEAR_REVIEW_WITHDRAWN' END, 'fiscal_period:' || per.id, jsonb_strip_nulls(jsonb_build_object('year', per.year_name, 'reason', v_note)));
  RETURN public.tfai_year_review_json(p_company, per);
END
$fn$;

-- the decision card is made void when the year changes before it is confirmed
CREATE FUNCTION public.tfai_decision_subject_year_review(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('year', (SELECT jsonb_build_object('name', f.year_name, 'from', f.start_date, 'to', f.end_date, 'facts', public.tfai_year_facts(p_company, f), 'last', (public.tfai_year_review_last(p_company, f.id)).id)
    FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND (p ->> 'fiscal_year' IS NULL OR public.tfai_fiscal_year_no(f)::text = p ->> 'fiscal_year')
     AND (p ->> 'period_end' IS NULL OR f.end_date::text = p ->> 'period_end') ORDER BY f.end_date DESC LIMIT 1))
$fn$;

CREATE FUNCTION public.tfai_tool_year_review_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('year_review_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_year_review_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
