-- R-093 to R-098, R-176, R-177, R-179 (design section 12), TFAI-DEC-NEXT-004: the eight tools of the CPA papers and the T2 draft, and the older functions that
-- read them: kinds and layouts of reports, the CPA package, what keeps a year from being reviewed, the order of the work of the AI, the log, and the tax calculation.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the work of the AI on the papers of a year (19.5): the list, when it was not made yet or the facts of the year have changed, and each paper that is needed, waits for
-- nothing and was not made yet or was made before the year was opened again
CREATE FUNCTION public.tfai_paper_steps(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (step int, what text, id text, name text)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  i jsonb;
  v_sha text;
  v_report text;
BEGIN
  IF public.tfai_year_stage(p_company, per) <> 'OPEN' THEN RETURN; END IF;
  x := public.tfai_paper_base(p_company, per);
  IF x #>> '{tb,state}' <> 'OK' THEN RETURN; END IF;
  SELECT e.facts_sha256 INTO v_sha FROM public.tfai_paper_event e WHERE e.company_id = p_company AND e.period_id = per.id AND e.actor = 'AI' ORDER BY e.seq DESC LIMIT 1;
  IF v_sha IS DISTINCT FROM public.tfai_paper_facts_sha(public.tfai_paper_facts(p_company, per, x)) THEN
    step := 8; what := 'PAPER_LIST'; id := per.id::text; name := per.year_name; RETURN NEXT;
  END IF;
  FOR i IN SELECT z.v FROM jsonb_array_elements(public.tfai_paper_list(p_company, per, x)) WITH ORDINALITY z (v, n) WHERE z.v ->> 'state' IN ('NEEDED', 'ADDITIONAL') ORDER BY z.n LOOP
    v_report := CASE WHEN i ->> 'kind' = 'FREE' THEN 'FREE_PAPER' ELSE i ->> 'code' END;
    CONTINUE WHEN public.tfai_paper_waits(x, v_report) <> '[]'::jsonb;
    CONTINUE WHEN EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.company_id = p_company AND o.period_id = per.id AND o.report = v_report AND o.variant = CASE WHEN i ->> 'kind' = 'FREE' THEN i ->> 'title' ELSE '' END
        AND o.state IN ('REQUESTED', 'WRITTEN') AND NOT public.tfai_output_outdated(o));
    CONTINUE WHEN public.tfai_paper_spec(p_company, per, x, v_report, i) IS NULL;  -- there is nothing to write in it
    step := 9; what := 'PAPER_MAKE'; id := i ->> 'code'; name := concat_ws(' ', i ->> 'number', i ->> 'title'); RETURN NEXT;
  END LOOP;
END
$fn$;

-- a reason, a question or a title of the list is said in words: the figures come from the ledger, never from the AI
CREATE FUNCTION public.tfai_paper_words(p jsonb, p_key text, p_max int, p_row int) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v text := btrim(coalesce(p ->> p_key, ''));
BEGIN
  IF jsonb_typeof(p -> p_key) IS DISTINCT FROM 'string' OR length(v) NOT BETWEEN 3 AND p_max THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', jsonb_build_object('field', p_key, 'min', 3, 'max', p_max, 'row', p_row)); END IF;
  IF public.tfai_text_has_sin(v) THEN PERFORM public.tfai_refuse('E-INPUT-PRIVATE', jsonb_build_object('field', p_key, 'row', p_row)); END IF;
  IF v ~ '\$\s*[0-9]|[0-9][0-9 ,]*\.[0-9]{2}(?![0-9])|[0-9]{1,3}(,[0-9]{3})+(?![0-9])' THEN PERFORM public.tfai_refuse('E-PAPER-FIGURE', jsonb_build_object('field', p_key, 'row', p_row)); END IF;
  RETURN left(public.tfai_note_mask(v), p_max);
END
$fn$;

-- the accounts of a free paper: each one is an account of the trial balance, named as the trial balance names it
CREATE FUNCTION public.tfai_paper_picked(x jsonb, p_accounts jsonb, p_row int) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a text;
  v text;
  v_out jsonb := '[]'::jsonb;
BEGIN
  IF jsonb_typeof(p_accounts) IS DISTINCT FROM 'array' OR jsonb_array_length(p_accounts) NOT BETWEEN 1 AND 40 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_accounts) q WHERE jsonb_typeof(q) <> 'string') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'accounts', 'row', p_row));
  END IF;
  FOR a IN SELECT * FROM jsonb_array_elements_text(p_accounts) LOOP
    v := NULL;
    SELECT r ->> 'account' INTO v FROM jsonb_array_elements(x -> 'accounts') r WHERE lower(btrim(a)) IN (lower(r ->> 'account'), lower(r ->> 'name')) ORDER BY lower(r ->> 'account') = lower(btrim(a)) DESC LIMIT 1;
    IF v IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'accounts', 'row', p_row)); END IF;
    IF NOT v_out ? v THEN v_out := v_out || to_jsonb(v); END IF;
  END LOOP;
  RETURN v_out;
END
$fn$;

-- a closed or reviewed year keeps its list: the lock is the one of the acts on a year
CREATE FUNCTION public.tfai_paper_unlocked(p_company uuid, per public.tfai_fiscal_period) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-year-lock:' || p_company, 0));
  PERFORM public.tfai_year_closed(p_company, per);
  IF public.tfai_year_stage(p_company, per) <> 'OPEN' THEN PERFORM public.tfai_refuse('E-PAPER-REVIEWED', '{"field": "fiscal_year"}'); END IF;
END
$fn$;

CREATE FUNCTION public.tfai_paper_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_client boolean := public.tfai_is_client(p_user);
  x jsonb;
  v_list jsonb;
  v_facts jsonb;
  v_ai record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  x := public.tfai_paper_base(p_company, per);
  v_list := public.tfai_paper_list(p_company, per, x);
  v_facts := public.tfai_paper_facts(p_company, per, x);
  SELECT e.at, e.facts_sha256 INTO v_ai FROM public.tfai_paper_event e WHERE e.company_id = p_company AND e.period_id = per.id AND e.actor = 'AI' ORDER BY e.seq DESC LIMIT 1;
  RETURN jsonb_strip_nulls(jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.year_name, 'period_from', per.start_date, 'period_end', per.end_date, 'stage', public.tfai_year_stage(p_company, per), 'gate', x -> 'gate',
      'tax', jsonb_build_object('state', x -> 'state', 'missing', x -> 'missing', 'unsupported', x -> 'unsupported'),
      'papers', (SELECT coalesce(jsonb_agg(CASE WHEN v_client AND i.v ->> 'source' = 'AI' THEN i.v - 'reason' - 'fact' - 'question' ELSE i.v END
          || CASE WHEN i.v ->> 'state' IN ('NEEDED', 'ADDITIONAL') THEN jsonb_build_object('waits', public.tfai_paper_waits(x, k.report)) ELSE '{}'::jsonb END
          || CASE WHEN o.j IS NOT NULL THEN jsonb_build_object('output', o.j) ELSE '{}'::jsonb END ORDER BY i.n), '[]'::jsonb)
        FROM jsonb_array_elements(v_list) WITH ORDINALITY i (v, n) CROSS JOIN LATERAL (SELECT CASE WHEN i.v ->> 'kind' = 'FREE' THEN 'FREE_PAPER' ELSE i.v ->> 'code' END AS report, CASE WHEN i.v ->> 'kind' = 'FREE' THEN i.v ->> 'title' ELSE '' END AS variant) k
          LEFT JOIN LATERAL (SELECT public.tfai_output_json(z) - 'totals' AS j FROM public.tfai_output z WHERE z.company_id = p_company AND z.period_id = per.id AND z.report = k.report AND z.variant = k.variant ORDER BY z.version_no DESC LIMIT 1) o ON true),
      'schedules', (SELECT coalesce(jsonb_agg(CASE WHEN v_client AND i.v ->> 'source' = 'AI' THEN i.v - 'reason' - 'fact' ELSE i.v END ORDER BY i.n), '[]'::jsonb) FROM jsonb_array_elements(public.tfai_paper_schedules(p_company, per, x)) WITH ORDINALITY i (v, n)),
      'uncovered', (SELECT coalesce(jsonb_agg(u), '[]'::jsonb) FROM public.tfai_paper_uncovered(p_company, per, x, v_list) u),
      'answered', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', w.code, 'reason', w.reason, 'by', public.tfai_person_name(w.by_id), 'at', w.at) ORDER BY w.code), '[]'::jsonb)
        FROM (SELECT DISTINCT ON (lower(e.code)) e.* FROM public.tfai_paper_event e WHERE e.company_id = p_company AND e.period_id = per.id AND e.kind = 'ACCOUNT' ORDER BY lower(e.code), e.seq DESC) w WHERE w.state = 'NOT_NEEDED'),
      'ai', CASE WHEN v_ai.at IS NOT NULL THEN jsonb_build_object('at', v_ai.at, 'current', v_ai.facts_sha256 = public.tfai_paper_facts_sha(v_facts)) END, 'firm', x -> 'firm', 'blocked', (public.tfai_desk_home(p_company)).code,
      'entries', (SELECT coalesce(jsonb_agg(public.tfai_cpa_adjustment_json(a) - '{period,value_ids,workpaper}'::text[] || jsonb_build_object('no', n.no) ORDER BY n.no), '[]'::jsonb)
        FROM public.tfai_cpa_adjustment a JOIN public.tfai_adjustment_numbers(p_company, per.id) n ON n.id = a.id WHERE a.company_id = p_company AND a.period_id = per.id)))
    || CASE WHEN v_client THEN '{}'::jsonb ELSE jsonb_build_object('chart', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', m.account_code, 'name', nullif(m.account_name, m.account_code), 'type', m.account_type, 'gifi', m.gifi_code, 'basis', m.gifi_basis)) ORDER BY m.line_no), '[]'::jsonb)
         FROM public.tfai_coa_map(p_company) m WHERE m.active), 'facts', v_facts, 'letters', (SELECT jsonb_agg(jsonb_build_object('code', c.code, 'title', c.title, 'paper', c.paper, 'places', to_jsonb(c.places), 'body', coalesce(t.body, public.tfai_letter_standard(c.code)), 'standard', t.body IS NULL,
         'version', coalesce(t.version_no, 0)) ORDER BY c.n) FROM public.tfai_letter_codes() c LEFT JOIN LATERAL (SELECT q.body, q.version_no FROM public.tfai_letter_text q WHERE q.company_id = p_company AND q.code = c.code ORDER BY q.version_no DESC LIMIT 1) t ON true)) END;
END
$fn$;

-- R-176: the AI names the papers and schedules of the year, each with a reason and a fact of the year. It counts at once; what a person has chosen stays before it
CREATE FUNCTION public.tfai_paper_propose_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  x jsonb;
  v_list jsonb;
  v_schedules jsonb;
  v_facts jsonb;
  v_sha text;
  v_batch uuid := gen_random_uuid();
  v_rows jsonb := '[]'::jsonb;
  v_seen text[] := '{}';
  v_same boolean;
  r jsonb;
  i jsonb;
  n int := 0;
  v_kind text;
  v_code text;
  v_state text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  PERFORM public.tfai_paper_unlocked(p_company, per);
  IF jsonb_typeof(p -> 'papers') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'papers') NOT BETWEEN 1 AND 60 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'papers') q WHERE jsonb_typeof(q) <> 'object') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "papers", "min": 1, "max": 60}'); END IF;
  x := public.tfai_paper_base(p_company, per);
  IF x #>> '{tb,state}' <> 'OK' THEN PERFORM public.tfai_refuse('E-PAPER-WAITS', jsonb_build_object('field', 'papers', 'items', jsonb_build_array(jsonb_build_object('code', x #> '{tb,state}', 'count', 1)))); END IF;
  v_list := public.tfai_paper_list(p_company, per, x);
  v_schedules := public.tfai_paper_schedules(p_company, per, x);
  v_facts := public.tfai_paper_facts(p_company, per, x);
  v_sha := public.tfai_paper_facts_sha(v_facts);
  FOR r IN SELECT z.v FROM jsonb_array_elements(p -> 'papers') WITH ORDINALITY z (v, o) ORDER BY z.o LOOP
    n := n + 1;
    v_kind := coalesce(r ->> 'kind', '');
    v_state := coalesce(r ->> 'state', '');
    v_code := btrim(coalesce(r ->> 'code', ''));
    IF v_kind NOT IN ('PAPER', 'SCHEDULE', 'FREE') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'row', n, 'allowed', '["PAPER", "SCHEDULE", "FREE"]'::jsonb)); END IF;
    IF v_state NOT IN ('NEEDED', 'NOT_NEEDED') OR (v_kind = 'FREE' AND v_state <> 'NEEDED') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'state', 'row', n, 'allowed', CASE v_kind WHEN 'FREE' THEN '["NEEDED"]'::jsonb ELSE '["NEEDED", "NOT_NEEDED"]'::jsonb END)); END IF;
    r := jsonb_build_object('kind', v_kind, 'state', v_state, 'reason', public.tfai_paper_words(r, 'reason', 400, n), 'fact', coalesce(r ->> 'fact', ''))
      || CASE WHEN v_kind = 'FREE' THEN jsonb_build_object('title', public.tfai_paper_words(r, 'title', 60, n), 'question', public.tfai_paper_words(r, 'question', 400, n), 'accounts', public.tfai_paper_picked(x, r -> 'accounts', n)) ELSE '{}'::jsonb END;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_facts) f WHERE f ->> 'key' = r ->> 'fact') THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'fact', 'row', n)); END IF;
    IF v_kind = 'FREE' THEN
      IF r ->> 'title' !~ '^[A-Za-z0-9][A-Za-z0-9 _.-]{2,59}$' THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', jsonb_build_object('field', 'title', 'row', n, 'min', 3, 'max', 60)); END IF;
      v_code := r ->> 'title';
    ELSE
      i := NULL;
      SELECT z.v INTO i FROM jsonb_array_elements(CASE v_kind WHEN 'PAPER' THEN v_list ELSE v_schedules END) z (v) WHERE z.v ->> 'kind' = v_kind AND z.v ->> 'code' = v_code;
      IF i IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'code', 'row', n)); END IF;
      IF v_state = 'NOT_NEEDED' AND i ? 'fixed' THEN PERFORM public.tfai_refuse('E-PAPER-FIXED', jsonb_build_object('field', 'code', 'row', n)); END IF;
    END IF;
    IF v_kind || ':' || lower(v_code) = ANY (v_seen) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'code', 'row', n)); END IF;
    v_seen := v_seen || (v_kind || ':' || lower(v_code));
    v_rows := v_rows || jsonb_build_array(r || jsonb_build_object('code', v_code));
  END LOOP;
  -- the same list once more is no new one
  WITH b AS (SELECT e.* FROM public.tfai_paper_event e WHERE e.company_id = p_company AND e.period_id = per.id AND e.actor = 'AI' AND e.batch = (SELECT y.batch FROM public.tfai_paper_event y WHERE y.company_id = p_company AND y.period_id = per.id AND y.actor = 'AI' ORDER BY y.seq DESC LIMIT 1))
  SELECT coalesce((SELECT bool_and(b.facts_sha256 = v_sha) FROM b), false)
     AND (SELECT jsonb_agg(z.w ORDER BY z.w::text) FROM (SELECT jsonb_strip_nulls(jsonb_build_object('kind', b.kind, 'code', b.code, 'state', b.state, 'reason', b.reason, 'fact', b.fact, 'title', b.title, 'question', b.question, 'accounts', b.accounts)) AS w FROM b) z)
       = (SELECT jsonb_agg(z.w ORDER BY z.w::text) FROM jsonb_array_elements(v_rows) z (w)) INTO v_same;
  IF NOT coalesce(v_same, false) THEN
    INSERT INTO public.tfai_paper_event (company_id, period_id, actor, batch, kind, code, state, title, accounts, question, reason, fact, facts_sha256, by_id, at)
    SELECT p_company, per.id, 'AI', v_batch, z.w ->> 'kind', z.w ->> 'code', z.w ->> 'state', z.w ->> 'title', z.w -> 'accounts', z.w ->> 'question', z.w ->> 'reason', z.w ->> 'fact', v_sha, p_user, public.tfai_clock() FROM jsonb_array_elements(v_rows) WITH ORDINALITY z (w, o) ORDER BY z.o;
    PERFORM public.tfai_audit(p_company, p_user, 'PAPER_LIST_PROPOSED', 'fiscal_period:' || per.id, jsonb_build_object('year', per.year_name, 'items', n));
    v_list := public.tfai_paper_list(p_company, per, x);
  END IF;
  RETURN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date, 'unchanged', coalesce(v_same, false), 'items', n,
      'needed', (SELECT count(*) FROM jsonb_array_elements(v_list) z (v) WHERE z.v ->> 'state' IN ('NEEDED', 'ADDITIONAL')), 'kept_by_a_person', (SELECT count(*) FROM jsonb_array_elements(v_list) z (v) WHERE z.v ->> 'source' = 'PERSON'),
      'uncovered', (SELECT coalesce(jsonb_agg(u), '[]'::jsonb) FROM public.tfai_paper_uncovered(p_company, per, x, v_list) u));
END
$fn$;

-- the CPA or the owner adds or takes away a paper or a schedule, answers that an account needs no paper, or leaves it to the list again
CREATE FUNCTION public.tfai_paper_choose_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  x jsonb;
  v_items jsonb;
  v_kind text := coalesce(p ->> 'kind', '');
  v_state text := coalesce(p ->> 'state', '');
  v_new boolean := p ->> 'kind' = 'FREE' AND p ? 'title';
  v_batch uuid := gen_random_uuid();
  v_reason text;
  v_title text;
  v_question text;
  v_accounts jsonb;
  v_code text;
  e public.tfai_paper_event;
  i jsonb;
  k text;
  n int := 0;
  v_done int := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF v_kind NOT IN ('PAPER', 'SCHEDULE', 'FREE', 'ACCOUNT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "kind", "allowed": ["PAPER", "SCHEDULE", "FREE", "ACCOUNT"]}'); END IF;
  IF v_state NOT IN ('NEEDED', 'NOT_NEEDED', 'DEFAULT') OR (v_kind = 'ACCOUNT' AND v_state = 'NEEDED') OR (v_new AND v_state <> 'NEEDED') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state", "allowed": ["NEEDED", "NOT_NEEDED", "DEFAULT"]}'); END IF;
  per := public.tfai_output_period(p_company, p);
  PERFORM public.tfai_paper_unlocked(p_company, per);
  x := public.tfai_paper_base(p_company, per);
  IF v_state <> 'DEFAULT' THEN v_reason := public.tfai_note_text(p, 'reason', 400); IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3, "max": 400}'); END IF; END IF;
  IF v_new THEN
    v_title := btrim(coalesce(p ->> 'title', ''));
    IF v_title !~ '^[A-Za-z0-9][A-Za-z0-9 _.-]{2,59}$' THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "title", "min": 3, "max": 60}'); END IF;
    v_question := public.tfai_note_text(p, 'question', 400);
    IF length(v_question) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "question", "min": 3, "max": 400}'); END IF;
    v_accounts := public.tfai_paper_picked(x, p -> 'accounts', NULL);
    p := p || jsonb_build_object('codes', jsonb_build_array(v_title));
  END IF;
  IF jsonb_typeof(p -> 'codes') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'codes') NOT BETWEEN 1 AND 60 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'codes') q WHERE jsonb_typeof(q) <> 'string') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "codes", "min": 1, "max": 60}'); END IF;
  v_items := CASE v_kind WHEN 'SCHEDULE' THEN public.tfai_paper_schedules(p_company, per, x) WHEN 'ACCOUNT' THEN '[]'::jsonb ELSE public.tfai_paper_list(p_company, per, x) END;
  FOR k IN SELECT btrim(z.v) FROM jsonb_array_elements_text(p -> 'codes') WITH ORDINALITY z (v, o) ORDER BY z.o LOOP
    n := n + 1;
    v_code := NULL;
    IF v_kind = 'ACCOUNT' THEN
      SELECT r ->> 'account' INTO v_code FROM jsonb_array_elements(x -> 'accounts') r WHERE r ->> 'part' IN ('CA', 'FA', 'CL', 'LL', 'EQ') AND (r ->> 'balance')::bigint <> 0 AND lower(k) = lower(r ->> 'account') LIMIT 1;
    ELSE
      i := NULL;
      SELECT z.v INTO i FROM jsonb_array_elements(v_items) z (v) WHERE z.v ->> 'kind' = v_kind AND lower(z.v ->> 'code') = lower(k);
      v_code := coalesce(i ->> 'code', CASE WHEN v_new THEN v_title END);
      IF i ? 'fixed' AND v_state <> 'NEEDED' THEN PERFORM public.tfai_refuse('E-PAPER-FIXED', jsonb_build_object('field', 'codes', 'row', n)); END IF;
    END IF;
    IF v_code IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'codes', 'row', n)); END IF;
    IF v_kind = 'FREE' AND v_state = 'NEEDED' AND NOT v_new THEN v_title := i ->> 'title'; v_question := i ->> 'question'; v_accounts := i -> 'accounts'; END IF;
    SELECT * INTO e FROM public.tfai_paper_event y WHERE y.company_id = p_company AND y.period_id = per.id AND y.actor = 'PERSON' AND y.kind = v_kind AND lower(y.code) = lower(v_code) ORDER BY y.seq DESC LIMIT 1;
    CONTINUE WHEN (e.id IS NULL AND v_state = 'DEFAULT') OR (e.state = v_state AND e.reason IS NOT DISTINCT FROM v_reason AND e.accounts IS NOT DISTINCT FROM v_accounts AND e.question IS NOT DISTINCT FROM v_question);
    INSERT INTO public.tfai_paper_event (company_id, period_id, actor, batch, kind, code, state, title, accounts, question, reason, by_id, at)
    VALUES (p_company, per.id, 'PERSON', v_batch, v_kind, v_code, v_state, v_title, v_accounts, v_question, v_reason, p_user, public.tfai_clock());
    v_done := v_done + 1;
  END LOOP;
  IF v_done > 0 THEN PERFORM public.tfai_audit(p_company, p_user, 'PAPERS_CHOSEN', 'fiscal_period:' || per.id, jsonb_strip_nulls(jsonb_build_object('year', per.year_name, 'items', v_done, 'state', v_state, 'reason', v_reason))); END IF;
  RETURN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date, 'changed', v_done, 'uncovered', (SELECT count(*) FROM public.tfai_paper_uncovered(p_company, per, x, public.tfai_paper_list(p_company, per, x))));
END
$fn$;

-- the firm that signs the papers. A field that is left out keeps its value, an empty one is cleared
CREATE FUNCTION public.tfai_cpa_firm_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f public.tfai_cpa_firm;
  g public.tfai_cpa_firm;
  k record;
  v text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-cpa-firm:' || p_company, 0));
  SELECT * INTO f FROM public.tfai_cpa_firm z WHERE z.company_id = p_company ORDER BY z.version_no DESC LIMIT 1;
  g := f;
  FOR k IN SELECT * FROM (VALUES ('firm', 2, 120), ('cpa_name', 2, 120), ('address', 3, 300), ('email', 3, 120)) q (field, least, most) LOOP
    CONTINUE WHEN NOT p ? k.field;
    v := public.tfai_note_text(p, k.field, k.most, true);
    IF length(v) < k.least OR (k.field = 'email' AND v !~ '^[^\s@]+@[^\s@]+\.[^\s@]+$') THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', jsonb_build_object('field', k.field, 'min', k.least, 'max', k.most)); END IF;
    IF k.field = 'firm' THEN g.firm := v; ELSIF k.field = 'cpa_name' THEN g.cpa_name := v; ELSIF k.field = 'address' THEN g.address := v; ELSE g.email := v; END IF;
  END LOOP;
  IF p ? 'phone' THEN  -- a phone number is a long run of digits: it is checked here, the common check would cover it
    v := nullif(btrim(coalesce(p ->> 'phone', '')), '');
    IF v !~ '^[0-9+() .x-]{7,40}$' OR public.tfai_text_has_sin(v) THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "phone", "min": 7, "max": 40}'); END IF;
    g.phone := v;
  END IF;
  IF (g.firm, g.cpa_name, g.address, g.phone, g.email) IS DISTINCT FROM (f.firm, f.cpa_name, f.address, f.phone, f.email) THEN
    INSERT INTO public.tfai_cpa_firm (company_id, version_no, firm, cpa_name, address, phone, email, set_by_id, set_at) VALUES (p_company, coalesce(f.version_no, 0) + 1, g.firm, g.cpa_name, g.address, g.phone, g.email, p_user, public.tfai_clock());
    PERFORM public.tfai_audit(p_company, p_user, 'CPA_FIRM_SET', 'cpa_firm:' || (coalesce(f.version_no, 0) + 1), jsonb_strip_nulls(jsonb_build_object('name', g.firm)));
  END IF;
  RETURN jsonb_build_object('firm', public.tfai_cpa_firm_now(p_company), 'version', (SELECT coalesce(max(z.version_no), 0) FROM public.tfai_cpa_firm z WHERE z.company_id = p_company));
END
$fn$;

-- R-097 (12.9): the text of a letter. Amounts and days are never typed: they stand in places that the system fills. An empty text is the standard text again
CREATE FUNCTION public.tfai_letter_text_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c record;
  t public.tfai_letter_text;
  v text;
  v_place text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO c FROM public.tfai_letter_codes() q WHERE q.code = p ->> 'code';
  IF c.code IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'code', 'allowed', (SELECT jsonb_agg(q.code ORDER BY q.n) FROM public.tfai_letter_codes() q))); END IF;
  IF jsonb_typeof(p -> 'body') IS DISTINCT FROM 'string' THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "body", "min": 20, "max": 12000}'); END IF;
  v := nullif(btrim(replace(p ->> 'body', E'\r', ''), E' \n\t'), '');
  IF v IS NOT NULL THEN
    IF length(v) NOT BETWEEN 20 AND 12000 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "body", "min": 20, "max": 12000}'); END IF;
    IF public.tfai_text_has_sin(v) THEN PERFORM public.tfai_refuse('E-INPUT-PRIVATE', '{"field": "body"}'); END IF;
    IF v ~* '\$\s*[0-9]|[0-9]\.[0-9]{2}(?![0-9])|[0-9]{1,3}(,[0-9]{3})+(?![0-9])|[0-9]{4}-[0-9]{2}-[0-9]{2}|[0-9]{1,2}/[0-9]{1,2}/[0-9]{2,4}|\m(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)\.?\s+[0-9]|[0-9]\s+(january|february|march|april|june|july|august|september|october|november|december)\M' THEN
      PERFORM public.tfai_refuse('E-LETTER-AMOUNT', '{"field": "body"}');
    END IF;
    SELECT m[1] INTO v_place FROM regexp_matches(v, '\{([^{}\n]*)\}', 'g') m WHERE NOT m[1] = ANY (c.places) LIMIT 1;
    IF FOUND OR regexp_replace(v, '\{[^{}\n]*\}', '', 'g') ~ '[{}]' THEN PERFORM public.tfai_refuse('E-LETTER-PLACE', jsonb_build_object('field', 'body', 'allowed', to_jsonb(c.places))); END IF;
    IF 'table' = ANY (c.places) AND ((SELECT count(*) FROM regexp_matches(v, '\{table\}', 'g')) <> 1 OR v !~ '(^|\n)[ \t]*\{table\}[ \t]*(\n|$)') THEN PERFORM public.tfai_refuse('E-LETTER-PLACE', '{"field": "body", "allowed": ["table"], "number": 1}'); END IF;
    IF v = btrim(public.tfai_letter_standard(c.code), E' \n\t') THEN v := NULL; END IF;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-letter-text:' || p_company, 0));
  SELECT * INTO t FROM public.tfai_letter_text q WHERE q.company_id = p_company AND q.code = c.code ORDER BY q.version_no DESC LIMIT 1;
  IF t.body IS DISTINCT FROM v THEN
    INSERT INTO public.tfai_letter_text (company_id, code, version_no, body, set_by_id, set_at) VALUES (p_company, c.code, coalesce(t.version_no, 0) + 1, v, p_user, public.tfai_clock()) RETURNING * INTO t;
    PERFORM public.tfai_audit(p_company, p_user, 'LETTER_TEXT_SET', 'letter_text:' || t.id, jsonb_build_object('name', c.title, 'version', t.version_no, 'standard', v IS NULL));
  END IF;
  RETURN jsonb_build_object('code', c.code, 'title', c.title, 'version', coalesce(t.version_no, 0), 'standard', v IS NULL, 'body', coalesce(v, public.tfai_letter_standard(c.code)));
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_letter_text(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('letter', (SELECT jsonb_build_object('code', c.code, 'title', c.title, 'body', public.tfai_letter_body(p_company, c.code), 'version', (SELECT max(t.version_no) FROM public.tfai_letter_text t WHERE t.company_id = p_company AND t.code = c.code)) FROM public.tfai_letter_codes() c WHERE c.code = p ->> 'code')) $fn$;

-- R-093 (12.1, 12.7): makes one paper, several, or all that the year needs. A paper with a changed result is a new version, one without a change stays
CREATE FUNCTION public.tfai_paper_make_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  x jsonb;
  v_list jsonb;
  v_out jsonb := '[]'::jsonb;
  i jsonb;
  k text;
  n int := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  PERFORM public.tfai_year_closed(p_company, per);
  x := public.tfai_paper_base(p_company, per);
  SELECT coalesce(jsonb_agg(z.v ORDER BY z.n), '[]'::jsonb) INTO v_list FROM jsonb_array_elements(public.tfai_paper_list(p_company, per, x)) WITH ORDINALITY z (v, n) WHERE z.v ->> 'state' IN ('NEEDED', 'ADDITIONAL');
  IF p ? 'codes' THEN
    IF jsonb_typeof(p -> 'codes') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'codes') NOT BETWEEN 1 AND 60 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'codes') q WHERE jsonb_typeof(q) <> 'string') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "codes", "min": 1, "max": 60}'); END IF;
    FOR k IN SELECT z.v FROM jsonb_array_elements_text(p -> 'codes') WITH ORDINALITY z (v, o) ORDER BY z.o LOOP
      n := n + 1;
      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_list) z (v) WHERE lower(z.v ->> 'code') = lower(btrim(k))) THEN PERFORM public.tfai_refuse('E-PAPER-NOT-LISTED', jsonb_build_object('field', 'codes', 'row', n)); END IF;
    END LOOP;
    SELECT jsonb_agg(z.v ORDER BY z.n) INTO v_list FROM jsonb_array_elements(v_list) WITH ORDINALITY z (v, n) WHERE EXISTS (SELECT 1 FROM jsonb_array_elements_text(p -> 'codes') c (v) WHERE lower(btrim(c.v)) = lower(z.v ->> 'code'));
  END IF;
  FOR i IN SELECT z.v FROM jsonb_array_elements(v_list) WITH ORDINALITY z (v, n) ORDER BY z.n LOOP
    v_out := v_out || jsonb_build_array(public.tfai_paper_order(p_company, p_user, per, x, i));
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_out) o WHERE o ->> 'state' <> 'WAITS') THEN  -- 11.12, 12.13: nothing is made from a year that still waits
    PERFORM public.tfai_refuse('E-PAPER-WAITS', jsonb_build_object('field', 'codes', 'items', (SELECT jsonb_agg(jsonb_build_object('code', q.code, 'count', q.n) ORDER BY q.o) FROM (
        SELECT w.v ->> 'code' AS code, max((w.v ->> 'count')::bigint) AS n, min(w.o) AS o FROM jsonb_array_elements(v_out) z CROSS JOIN LATERAL jsonb_array_elements(z -> 'waits') WITH ORDINALITY w (v, o) GROUP BY 1) q)));
  END IF;
  RETURN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date, 'papers', v_out, 'blocked', (public.tfai_desk_home(p_company)).code);
END
$fn$;

-- R-096 (12.4, 12.6, 13.6): the return of the year line by line beside the filed one, the assessment beside the filed one, and what the reconciliation found on the year
CREATE FUNCTION public.tfai_tax_compare_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  x jsonb;
  r public.tfai_rec_run;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  x := public.tfai_paper_base(p_company, per);
  r := public.tfai_rec_latest(p_company, per.id);
  RETURN jsonb_strip_nulls(jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.year_name, 'period_from', per.start_date, 'period_end', per.end_date, 'stage', public.tfai_year_stage(p_company, per), 'gate', x -> 'gate',
      'tax', jsonb_build_object('state', x -> 'state', 'missing', x -> 'missing', 'unsupported', x -> 'unsupported'), 'compared', public.tfai_tax_compared(p_company, per, x), 'notice', public.tfai_tax_noticed(p_company, per),
      'papers', (SELECT coalesce(jsonb_agg(jsonb_build_object('output_id', q.id, 'name', q.name, 'report', q.report, 'version', q.version_no) ORDER BY q.name), '[]'::jsonb)
        FROM (SELECT DISTINCT ON (o.report, o.variant) o.id, o.name, o.report, o.version_no FROM public.tfai_output o JOIN public.tfai_output_kinds() k ON k.report = o.report AND k.basis <> 'EVENT' WHERE o.company_id = p_company AND o.period_id = per.id AND o.state IN ('REQUESTED', 'WRITTEN') ORDER BY o.report, o.variant, o.version_no DESC) q),
      'findings', CASE WHEN r.id IS NOT NULL THEN jsonb_build_object('run_id', r.id, 'run_at', r.run_at, 'current', r.facts_sha256 = public.tfai_rec_facts(p_company, per), 'items', (SELECT coalesce(jsonb_agg(z.v - 'said' - 'sha' ORDER BY z.n), '[]'::jsonb)
          FROM jsonb_array_elements(public.tfai_rec_state(p_company, per.id, r.result -> 'items')) WITH ORDINALITY z (v, n) WHERE NOT z.v ? 'with' AND z.v ->> 'state' <> 'EXPLAINED' AND z.v ->> 'group' IN ('DOCUMENTS_ONLY', 'LEDGER_ONLY', 'DIFFERS', 'TWICE', 'OTHER_RATE'))) END));
END
$fn$;

CREATE FUNCTION public.tfai_tax_difference_explain_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  x jsonb;
  c jsonb;
  l jsonb;
  k text;
  n int := 0;
  v_reason text := nullif(coalesce(p ->> 'reason', ''), '');
  v_output uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF v_reason <> ALL ('{ADJUSTMENT_MISSING,OTHER_ANSWER,ERROR_FILED,ERROR_SYSTEM}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "reason", "allowed": ["ADJUSTMENT_MISSING", "OTHER_ANSWER", "ERROR_FILED", "ERROR_SYSTEM"]}'); END IF;
  IF jsonb_typeof(p -> 'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'lines') NOT BETWEEN 1 AND 200 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'lines') q WHERE jsonb_typeof(q) <> 'string') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "lines", "min": 1, "max": 200}'); END IF;
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-year-lock:' || p_company, 0));
  PERFORM public.tfai_year_closed(p_company, per);
  IF v_reason IS NOT NULL THEN  -- 12.24: a reason stands with the paper that proves it
    SELECT o.id INTO v_output FROM public.tfai_output o JOIN public.tfai_output_kinds() q ON q.report = o.report AND q.basis <> 'EVENT' WHERE o.company_id = p_company AND o.period_id = per.id AND o.id = public.tfai_uuid(p ->> 'output_id') AND o.state IN ('REQUESTED', 'WRITTEN');
    IF v_output IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "output_id"}'); END IF;
  END IF;
  x := public.tfai_paper_base(p_company, per);
  c := public.tfai_tax_compared(p_company, per, x);
  FOR k IN SELECT DISTINCT btrim(q) FROM jsonb_array_elements_text(p -> 'lines') q ORDER BY 1 LOOP
    n := n + 1;
    l := NULL;
    SELECT z.v INTO l FROM jsonb_array_elements(c -> 'lines') z (v) WHERE (z.v ->> 'form') || ' ' || (z.v ->> 'code') = k;
    IF l IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', jsonb_build_object('field', 'lines', 'row', n)); END IF;
    IF l ->> 'state' <> 'DIFFERENT' OR (v_reason IS NULL AND NOT l ? 'reason') THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'lines', 'row', n)); END IF;
    INSERT INTO public.tfai_tax_reason (company_id, period_id, form, code, reason, output_id, stated_minor, calculated_minor, by_id, at)
    VALUES (p_company, per.id, l ->> 'form', l ->> 'code', v_reason, v_output, (l ->> 'stated_minor')::bigint, (l ->> 'calculated_minor')::bigint, p_user, public.tfai_clock());
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'TAX_DIFFERENCES_EXPLAINED', 'fiscal_period:' || per.id, jsonb_strip_nulls(jsonb_build_object('year', per.year_name, 'items', n, 'reason_code', v_reason)));
  RETURN jsonb_build_object('answered', n, 'compared', public.tfai_tax_compared(p_company, per, x) - 'lines');
END
$fn$;

-- R-101: an entry of the CPA that a person types in, with a reference to what it rests on. The same entry again changes nothing
CREATE FUNCTION public.tfai_cpa_adjustment_enter_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_cpa_adjustment;
  per public.tfai_fiscal_period;
  c public.tfai_ledger_change_request;
  v_kind text := p ->> 'kind';
  v_date date := public.tfai_iso_date(p ->> 'entry_date');
  v_ref text;
  v_desc text;
  v_why text;
  v_src uuid;
  v_filed jsonb;
  v_lines jsonb := '[]';
  v_amt bigint;
  v_dr bigint;
  v_cr bigint;
  v_sum bigint := 0;
  l jsonb;
  n int := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_kind IS NULL OR v_kind NOT IN ('BOOK', 'TAX_ONLY') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "kind", "allowed": ["BOOK", "TAX_ONLY"]}'); END IF;
  IF v_date IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "entry_date"}'); END IF;
  v_ref := public.tfai_note_text(p, 'reference', 120);
  IF length(v_ref) < 2 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reference", "min": 2, "max": 120}'); END IF;
  v_desc := public.tfai_note_text(p, 'description', 400);
  v_why := public.tfai_change_reason(p, true);
  IF nullif(p -> 'evidence_source_id', 'null'::jsonb) IS NOT NULL THEN
    SELECT x.id INTO v_src FROM public.tfai_source_record x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'evidence_source_id');
    IF v_src IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "evidence_source_id"}'); END IF;
  END IF;
  per := public.tfai_fiscal_period_at(p_company, v_date);
  IF per.id IS NULL THEN RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', 'entry_date', 'date', v_date)::text; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_cpa_adjustment:' || p_company));  -- one entry of the CPA at a time
  PERFORM public.tfai_year_closed(p_company, per);
  v_filed := public.tfai_filed_of(p_company, ARRAY[v_date]);
  IF v_filed ? 'filed' AND v_why IS NULL THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  IF v_kind = 'BOOK' THEN
    IF jsonb_typeof(p -> 'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'lines') NOT BETWEEN 2 AND 50 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "lines", "min": 2, "max": 50}'); END IF;
    FOR l IN SELECT x FROM jsonb_array_elements(p -> 'lines') x LOOP
      n := n + 1;
      IF jsonb_typeof(l) <> 'object' OR length(btrim(coalesce(l ->> 'account', ''))) NOT BETWEEN 1 AND 120 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account', 'row', n)); END IF;
      BEGIN
        v_dr := CASE WHEN btrim(coalesce(l ->> 'debit', '')) = '' THEN 0 ELSE public.tfai_parse_minor(l ->> 'debit', 'CAD') END;
        v_cr := CASE WHEN btrim(coalesce(l ->> 'credit', '')) = '' THEN 0 ELSE public.tfai_parse_minor(l ->> 'credit', 'CAD') END;
      EXCEPTION WHEN sqlstate 'TFA01' THEN
        v_dr := NULL;
      END;
      IF v_dr IS NULL OR v_dr < 0 OR v_cr < 0 OR (v_dr > 0) = (v_cr > 0) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'row', n)); END IF;
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', btrim(l ->> 'account'), 'debit_minor', v_dr, 'credit_minor', v_cr));
      v_sum := v_sum + v_dr - v_cr;
    END LOOP;
    IF v_sum <> 0 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'rule', 'BALANCED', 'difference', v_sum)); END IF;
  ELSE
    BEGIN
      v_amt := public.tfai_parse_minor(p ->> 'amount', 'CAD');
    EXCEPTION WHEN sqlstate 'TFA01' THEN
      v_amt := NULL;
    END;
    IF v_amt IS NULL OR v_amt = 0 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "amount"}'); END IF;
  END IF;
  SELECT x.* INTO a FROM public.tfai_cpa_adjustment x WHERE x.company_id = p_company AND x.record_id IS NULL AND x.kind = v_kind AND x.entry_date = v_date AND x.reference = v_ref AND x.description = v_desc
     AND x.lines IS NOT DISTINCT FROM CASE WHEN v_kind = 'BOOK' THEN v_lines END AND x.amount_minor IS NOT DISTINCT FROM v_amt AND public.tfai_cpa_adjustment_state_of(x) <> 'WITHDRAWN' ORDER BY x.created_at LIMIT 1;
  IF a.id IS NOT NULL THEN RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'UNCHANGED') || v_filed; END IF;
  IF v_kind = 'BOOK' THEN c := public.tfai_ledger_change_create(p_company, p_user, 'CPA_ADJUSTMENT', NULL, NULL, v_date, 'CAD', v_lines, left('CPA adjustment ' || v_ref || ': ' || v_desc, 400)); END IF;
  INSERT INTO public.tfai_cpa_adjustment (company_id, id, period_id, record_id, source_id, locator, kind, entry_date, currency, lines, amount_minor, description, value_ids, change_request_id, workpaper_id, reference, created_by_id, created_at)
  VALUES (p_company, gen_random_uuid(), per.id, NULL, v_src, 'hand_' || (SELECT count(*) + 1 FROM public.tfai_cpa_adjustment x WHERE x.company_id = p_company AND x.record_id IS NULL), v_kind, v_date, 'CAD',
          CASE WHEN v_kind = 'BOOK' THEN v_lines END, v_amt, v_desc, '{}', c.id, NULL, v_ref, p_user, public.tfai_clock()) RETURNING * INTO a;
  INSERT INTO public.tfai_cpa_adjustment_state (company_id, adjustment_id, version_no, state, set_by_id, set_at) VALUES (p_company, a.id, 1, 'IDENTIFIED', p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'CPA_ADJUSTMENT_RECORDED', 'cpa_adjustment:' || a.id, jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'locator', a.locator, 'period', per.label, 'request_id', c.id, 'reason', v_why)));
  RETURN public.tfai_cpa_adjustment_json(a) || jsonb_build_object('outcome', 'RECORDED') || v_filed;
END
$fn$;

-- R-133 (18.3): one instalment of the GST/HST for the to-do on the Home page and in the calendar: its amount, what is already paid of it, and the reporting period it
-- rests on. Where the records give no amount, the reason stands there instead: an amount is never guessed
CREATE FUNCTION public.tfai_instalment_due(p_company uuid, p_rule text, p_to date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from date;
  v_end date;
  v jsonb;
  d jsonb;
BEGIN
  IF p_rule IS DISTINCT FROM 'GST-INSTALMENT' OR p_to IS NULL THEN RETURN '{}'; END IF;
  SELECT f.start_date, f.end_date INTO v_from, v_end FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND p_to BETWEEN f.start_date AND f.end_date ORDER BY f.start_date DESC LIMIT 1;
  IF v_from IS NULL THEN  -- the year after the last one on record
    SELECT max(f.end_date) + 1, public.tfai_months_after(max(f.end_date), 12) INTO v_from, v_end FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN';
  END IF;
  v := public.tfai_gst_instalments(p_company, v_from, v_end);
  SELECT x INTO d FROM jsonb_array_elements(coalesce(v -> 'dates', '[]'::jsonb)) x WHERE (x ->> 'quarter_end')::date = p_to;
  IF d IS NULL THEN RETURN jsonb_build_object('no_amount', coalesce(v ->> 'why', CASE WHEN v ->> 'state' <> 'REQUIRED' THEN v ->> 'state' END, 'NO_YEAR')); END IF;
  RETURN jsonb_build_object('amount', d -> 'amount', 'paid', d -> 'paid', 'basis', v -> 'basis', 'basis_to', v -> 'before');
END
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('ARCHIVE_ZIP', '00', 'Archive', '90-Archive/YYYY', '{ZIP}', 'EVENT', NULL)$a$,
$a$    ('ARCHIVE_ZIP', '00', 'Archive', '90-Archive/YYYY', '{ZIP}', 'EVENT', NULL),
    ('FINANCIAL_STATEMENTS', 'P01', 'Financial statements', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('ADJUSTED_TRIAL_BALANCE', 'P02', 'Trial balance and adjusting entries', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('SHAREHOLDER_ADVANCES', 'P03', 'Shareholder advances', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('T2_RETURN', 'P04', 'T2 return with T183', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('LETTER_T2', 'P05', 'Letter - T2 filing and payment', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('LETTER_TAX_INSTALMENTS', 'P06', 'Letter - corporate tax instalments', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('HST_INSTALMENT_INSTRUCTIONS', 'P07', 'Letter - HST instalment instructions', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('LETTER_HST_INSTALMENTS', 'P08', 'Letter - HST instalments', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('LETTER_HST_PAYMENT', 'P09', 'Letter - payment of the HST return', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('GST_WORKING_COPY', 'P10', 'GST-HST return working copy', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('ENGAGEMENT_LETTERS', 'P11', 'Engagement and representation letters', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('COURTESY_LETTER', 'P12', 'Legal courtesy letter', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('PAPER_INVENTORY', 'P21', 'Inventory and cost of sales', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_RECEIVABLES', 'P22', 'Receivables and doubtful accounts', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_INVESTMENTS', 'P23', 'Investments', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_LOANS', 'P24', 'Loans and interest', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_ASSETS', 'P25', 'Assets and capital cost allowance', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_LEASES', 'P26', 'Leases', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_PREPAID', 'P27', 'Prepaid and accrued costs', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_PAYROLL', 'P28', 'Payroll against ledger and CRA payments', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_GST', 'P29', 'GST-HST against ledger and returns', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_RELATED_PARTIES', 'P30', 'Transactions with related parties', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_CURRENCY', 'P31', 'Foreign currency', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_DIVIDENDS', 'P32', 'Dividends', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_PAYABLES', 'P33', 'Payables and accrued liabilities', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('FREE_PAPER', 'P40', 'Paper', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL)$a$],
    ['public.tfai_output_request_do(uuid,bigint,jsonb)',
$a$WHERE x.report = p ->> 'report' AND x.basis <> 'EVENT';$a$,
$a$WHERE x.report = p ->> 'report' AND x.basis NOT IN ('EVENT', 'PAPER');$a$],
    ['public.tfai_output_request_do(uuid,bigint,jsonb)',
$a$FROM public.tfai_output_kinds() x WHERE x.basis <> 'EVENT'))::text;$a$,
$a$FROM public.tfai_output_kinds() x WHERE x.basis NOT IN ('EVENT', 'PAPER')))::text;$a$],
    ['public.tfai_output_order(uuid,bigint,text,integer,text,jsonb,uuid)',
$a$CASE WHEN k.basis IN ('FISCAL', 'CALENDAR') THEN v_year END$a$,
$a$CASE WHEN k.basis IN ('FISCAL', 'CALENDAR', 'PAPER') THEN v_year END$a$],
    ['public.tfai_output_list_do(uuid,bigint,jsonb)',
$a$FROM public.tfai_output_kinds() k WHERE k.basis <> 'EVENT'),$a$,
$a$FROM public.tfai_output_kinds() k WHERE k.basis NOT IN ('EVENT', 'PAPER')),$a$],
    ['public.tfai_year_relabel(uuid,jsonb)',
$a$AND k.report = o.report AND k.basis IN ('FISCAL', 'EVENT');$a$,
$a$AND k.report = o.report AND k.basis IN ('FISCAL', 'EVENT', 'PAPER');$a$],
    ['public.tfai_year_relabel(uuid,jsonb)',
$a$k.report = o.report AND k.basis IN ('FISCAL', 'EVENT') AND f.company_id = p_company$a$,
$a$k.report = o.report AND k.basis IN ('FISCAL', 'EVENT', 'PAPER') AND f.company_id = p_company$a$],
    ['public.tfai_year_relabel(uuid,jsonb)',
$a$CASE WHEN k.basis = 'FISCAL' AND o.state = 'REQUESTED' AND o.tries = 0$a$,
$a$CASE WHEN k.basis IN ('FISCAL', 'PAPER') AND o.state = 'REQUESTED' AND o.tries = 0$a$],
    ['public.tfai_output_totals(jsonb)',
$a$     OR coalesce(s ->> 'layout', 'SLIP') NOT IN ('FORM', 'SLIP') OR (s ->> 'layout' = 'FORM' AND jsonb_array_length(s -> 'sheets') <> 1) THEN$a$,
$a$     OR coalesce(s ->> 'layout', 'SLIP') NOT IN ('FORM', 'SLIP', 'PAPER', 'LETTER') OR (s ->> 'layout' = 'FORM' AND jsonb_array_length(s -> 'sheets') <> 1)
     OR (s ->> 'layout' IN ('PAPER', 'LETTER') AND (coalesce(btrim(s ->> 'draft'), '') = '' OR jsonb_typeof(s -> 'head') IS DISTINCT FROM 'object' OR coalesce(btrim(s #>> '{head,company}'), '') = '')) THEN$a$],
    ['public.tfai_output_totals(jsonb)',
$a$       OR jsonb_array_length(sh -> 'rows') > 20000$a$,
$a$       OR jsonb_array_length(sh -> 'rows') > 20000 OR (sh ? 'page' AND jsonb_typeof(sh -> 'page') <> 'boolean')
       OR (sh ? 'text' AND (sh -> 'text' <> 'true'::jsonb OR jsonb_array_length(sh -> 'columns') <> 1 OR sh #>> '{columns,0,type}' IS DISTINCT FROM 'TEXT'))
       OR (sh ? 'marks' AND CASE WHEN jsonb_typeof(sh -> 'marks') = 'array' THEN jsonb_array_length(sh -> 'marks') <> jsonb_array_length(sh -> 'rows') OR EXISTS (SELECT 1 FROM jsonb_array_elements(sh -> 'marks') m WHERE m NOT IN ('""', '"H"', '"S"', '"T"')) ELSE true END)$a$],
    ['public.tfai_cpa_collect(uuid,bigint,public.tfai_fiscal_period)',
$a$  FOR k IN SELECT q.*, o.title, o.basis FROM public.tfai_cpa_papers() q JOIN$a$,
$a$  v_out := v_out || public.tfai_paper_package(p_company, p_user, per);  -- the papers of the year stand first
  FOR k IN SELECT q.*, o.title, o.basis FROM public.tfai_cpa_papers() q JOIN$a$],
    ['public.tfai_cpa_step(uuid[])',
$a$INTO v_gaps FROM jsonb_array_elements(k.papers) p JOIN public.tfai_cpa_papers() q ON q.report = p ->> 'report' AND q.needed
$a$,
$a$INTO v_gaps FROM jsonb_array_elements(k.papers) p
              JOIN (SELECT y.report, y.n FROM public.tfai_cpa_papers() y WHERE y.needed UNION ALL SELECT y.code, y.n - 100 FROM public.tfai_paper_catalogue() y) q ON q.report = p ->> 'report'
$a$],
    ['public.tfai_cpa_step(uuid[])',
$a$WHERE x.id IS NULL OR x.state = 'FAILED';
$a$,
$a$WHERE (x.id IS NULL AND (q.n > 0 OR p ->> 'reason' IS DISTINCT FROM 'NO_DATA')) OR x.state = 'FAILED';
$a$],
    ['public.tfai_cpa_why(text)',
$a$WHEN 'YEAR_END' THEN 'No trial balance of the last day of the fiscal year'$a$,
$a$WHEN 'YEAR_END' THEN 'No trial balance of the last day of the fiscal year' WHEN 'PAPER_WAITS' THEN 'Waits for an open point of the year'$a$],
    ['public.tfai_year_open(uuid,public.tfai_fiscal_period)',
$a$FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ? 'provisional')$a$,
$a$FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ? 'provisional'
    UNION ALL SELECT 12, x FROM public.tfai_paper_points(p_company, per) x)$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)',
$a$AND i ->> 'state' = 'OPEN' AND NOT i ? 'with' AND NOT i ? 'back'),$a$,
$a$AND i ->> 'state' = 'OPEN' AND NOT i ? 'with' AND NOT i ? 'back'
    UNION ALL SELECT k.step, k.what, k.id, k.name FROM public.tfai_paper_steps(p_company, per) k),$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)',
$a$(7, 'DIFFERENCES', '{2,3,5}')),$a$,
$a$(7, 'DIFFERENCES', '{2,3,5}'), (8, 'PAPER_LIST', '{5}'), (9, 'PAPER_MAKE', '{7,8}')),$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'difference_propose', 'ledger_account_link', $a$,
$a$'difference_propose', 'ledger_account_link', 'paper_list', 'paper_propose', 'paper_choose', 'paper_make', 'cpa_firm_set', 'letter_text_set', 'tax_compare', 'tax_difference_explain', 'coa_gifi_set', 'cpa_adjustment_record', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('PAPER_LIST_PROPOSED', 'EVENT', true, 'The list of the CPA papers of fiscal year ' || coalesce(d ->> 'year', '') || ' was worked out: ' || coalesce(d ->> 'items', '0') || ' entries.'),
      ('PAPERS_CHOSEN', 'EVENT', true, 'CPA papers of fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'items', '0') || CASE d ->> 'state' WHEN 'NEEDED' THEN ' added' WHEN 'NOT_NEEDED' THEN ' set to not needed' ELSE ' left to the list again' END || coalesce(': ' || (d ->> 'reason'), '.')),
      ('CPA_FIRM_SET', 'EVENT', true, 'The details of the CPA firm were changed' || coalesce(': ' || (d ->> 'name'), '') || '.'),
      ('LETTER_TEXT_SET', 'EVENT', true, 'The text of the letter ' || coalesce(d ->> 'name', '') || CASE WHEN d ->> 'standard' = 'true' THEN ' is the standard text again.' ELSE ' was changed, version ' || coalesce(d ->> 'version', '') || '.' END),
      ('TAX_DIFFERENCES_EXPLAINED', 'EVENT', true, 'Comparison with the filed return, fiscal year ' || coalesce(d ->> 'year', '') || ': the reason of ' || coalesce(d ->> 'items', '0') || CASE WHEN d ? 'reason_code' THEN ' lines was recorded.' ELSE ' lines was taken back.' END),
      ('LINES_CONFIRMED', 'EVENT', true, $a$],
    ['public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment)',
$a$    'description', nullif(a.description, ''),
$a$,
$a$    'description', nullif(a.description, ''), 'reference', a.reference,
$a$],
    ['public.tfai_cpa_adjustment_state_of(public.tfai_cpa_adjustment)',
$a$              ELSE w.state END
$a$,
$a$              WHEN a.record_id IS NULL THEN 'IN_TAX_WORKPAPER'  -- typed in: it stands in Schedule 1
              ELSE w.state END
$a$],
    ['public.tfai_cpa_adjustment_withdraw_do(uuid,bigint,jsonb)',
$a$  IF v_state NOT IN ('IDENTIFIED', 'REQUEST_CANCELLED') THEN
$a$,
$a$  IF v_state NOT IN ('IDENTIFIED', 'REQUEST_CANCELLED') AND NOT (v_state = 'IN_TAX_WORKPAPER' AND a.record_id IS NULL) THEN
$a$],
    ['public.tfai_tool_cpa_adjustment_record(jsonb)',
$a$  IF v_action NOT IN ('RECORD', 'WITHDRAW', 'DECLARE_NONE') THEN
$a$,
$a$  IF v_action NOT IN ('RECORD', 'ENTER', 'WITHDRAW', 'DECLARE_NONE') THEN
$a$],
    ['public.tfai_tool_cpa_adjustment_record(jsonb)',
$a$  IF v_action = 'WITHDRAW' THEN  -- R1B-REV-009
$a$,
$a$  IF v_action = 'ENTER' THEN RETURN public.tfai_cpa_adjustment_enter_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  IF v_action = 'WITHDRAW' THEN  -- R1B-REV-009
$a$],
    ['public.tfai_calendar_deadline_json(public.tfai_deadline,boolean)',
$a$    || CASE WHEN p_full THEN jsonb_build_object('changes',$a$,
$a$    || CASE WHEN d.state = 'OPEN' THEN public.tfai_instalment_due(d.company_id, d.rule_id, d.to_date) ELSE '{}'::jsonb END
    || CASE WHEN p_full THEN jsonb_build_object('changes',$a$],
    ['public.tfai_home_waits(uuid)',
$a$'due', d.due, 'days', d.due - public.tfai_today()) AS j$a$,
$a$'due', d.due, 'days', d.due - public.tfai_today()) || public.tfai_instalment_due(p_company, d.rule_id, d.to_date) AS j$a$],
    ['public.tfai_home_waits(uuid)',
$a$'due', r.due, 'days', r.due - public.tfai_today())$a$,
$a$'due', r.due, 'days', r.due - public.tfai_today(), 'amount', r.open_minor)$a$],
    ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)',
$a$WHERE (l.k, l.debit, l.credit) = (w.k, w.credit, w.debit)) AS other_side FROM w GROUP BY 1, 2, 3, 4)
$a$,
$a$WHERE (l.k, l.debit, l.credit) = (w.k, w.credit, w.debit)) AS other_side,
               (SELECT CASE WHEN w.debit > 0 THEN sum(l.n * (l.debit - l.credit)) < 0 ELSE sum(l.n * (l.debit - l.credit)) > 0 END FROM l WHERE l.k = w.k) AS back FROM w GROUP BY 1, 2, 3, 4),
  -- new rows of one day the other way round on both sides of the entry, whatever their amounts: it may be taken back in part. With no rows of then, only from the day of the entry on
  part AS (SELECT EXISTS (SELECT 1 FROM c WHERE c.more > 0 AND c.back AND (v_had OR c.day >= a.entry_date) GROUP BY c.day HAVING bool_or(c.debit > 0) AND bool_or(c.credit > 0)) AS back)
$a$],
    ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)',
$a$AND EXISTS (SELECT 1 FROM c WHERE c.other_side AND c.more <> 0)) AS fits,$a$,
$a$AND (EXISTS (SELECT 1 FROM c WHERE c.other_side AND c.more <> 0) OR (SELECT part.back FROM part))) AS fits,$a$],
    ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)',
$a$(c.marks > 0 OR c.other_side))) OR bool_and(h.is_now > h.was)$a$,
$a$(c.marks > 0 OR c.other_side))) OR (SELECT part.back FROM part) OR bool_and(h.is_now > h.was)$a$],
    ['public.tfai_tax_rates()',
$a$completing-t5-slip.html'))$a$,
$a$completing-t5-slip.html'),
    ('L', 'https://laws-lois.justice.gc.ca/eng/acts/I-3.3/section-129.html'))$a$],
    ['public.tfai_tax_rates()',
$a$s.url, date '2026-12-24' FROM (VALUES$a$,
$a$s.url, CASE WHEN k = 'L' THEN date '2026-12-27' ELSE date '2026-12-24' END FROM (VALUES$a$],
    ['public.tfai_tax_rates()',
$a$('T5_OTHER_CREDIT', '2022-01-01', '2027-12-31', 0.090301, 'S')) v (code, f, t, value, k)$a$,
$a$('T5_OTHER_CREDIT', '2022-01-01', '2027-12-31', 0.090301, 'S'), ('RDTOH_PART', '2022-04-07', '2027-12-31', 92.0 / 300, 'L')) v (code, f, t, value, k)$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$v_total bigint; v_paid bigint; v_ne bigint;$a$,
$a$v_total bigint; v_paid bigint; v_ne bigint;
  v_se bigint; v_p4e bigint := 0; v_p4n bigint := 0; v_r1 bigint := 0; v_re bigint; v_rn bigint; v_back bigint[] := '{0,0,0}'; v_have bigint; v_more bigint := 0;$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$coalesce((e.content #>> '{boxes,24}')::bigint, 0)), 0)::bigint INTO v_slip FROM$a$,
$a$coalesce((e.content #>> '{boxes,24}')::bigint, 0)), 0)::bigint, coalesce(sum((e.content #>> '{boxes,24}')::bigint), 0)::bigint INTO v_slip, v_se FROM$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  v_taxable := greatest(v_net - v_donation - v_ded - v_loss - v_caploss, 0);
$a$,
$a$  v_taxable := greatest(v_net - v_donation - v_ded - v_loss - v_caploss, 0);
  -- a loss of this year goes back at most as far as it reaches, the first year before first
  v_left := greatest(v_ded + v_caploss - v_net, 0);
  FOR i IN 1..3 LOOP
    v_have := greatest(coalesce((y ->> ('loss_back_' || i))::bigint, 0), 0);
    v_back[i] := least(v_have, v_left); v_more := v_more + v_have - v_back[i]; v_left := v_left - v_back[i];
  END LOOP;
  IF v_ok AND v_more > 0 THEN v_ask := v_ask || public.tfai_tax_point('LOSS_BACK_ABOVE', NULL, v_more); END IF;
$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$    -- the refund rests on confirmed balances at the start; eligible dividends draw on ERDTOH, the others on NERDTOH and then on what is left
$a$,
$a$    -- the refund rests on the balances at the end of the year: the confirmed ones at the start with the refundable tax of this year. Eligible dividends draw on ERDTOH, the others on NERDTOH and then on what is left
$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$    v_refund := least(round((dv ->> 'eligible')::bigint * f), coalesce(v_e, 0));
    v_refund := v_refund + least(round((dv ->> 'other')::bigint * f), coalesce(v_n, 0) + coalesce(v_e, 0) - v_refund);
    IF (dv ->> 'eligible')::bigint + (dv ->> 'other')::bigint > 0 THEN$a$,
$a$    IF v_ccpc THEN v_r1 := greatest(least(round(v_aii * (rt ->> 'RDTOH_PART')::numeric), round(greatest(v_taxable - v_sbd_base, 0) * (rt ->> 'RDTOH_PART')::numeric), v_part1), 0); END IF;
    v_p4e := CASE WHEN v_slip > 0 THEN round(v_part4 * v_se::numeric / v_slip) ELSE 0 END; v_p4n := v_part4 - v_p4e;
    v_re := coalesce(v_e, 0) + v_p4e; v_rn := coalesce(v_n, 0) + v_r1 + v_p4n;
    IF v_first OR v_e IS NOT NULL OR v_n IS NOT NULL THEN
      v_refund := least(round((dv ->> 'eligible')::bigint * f), v_re);
      v_refund := v_refund + least(round((dv ->> 'other')::bigint * f), v_rn + v_re - v_refund);
    ELSE v_refund := 0; END IF;
    IF (dv ->> 'eligible')::bigint + (dv ->> 'other')::bigint > 0 AND NOT (v_first AND v_e IS NULL AND v_n IS NULL) THEN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$(24, 'T2', '638', 'General tax reduction', -v_general,$a$,
$a$(24, 'T2', CASE WHEN v_ccpc THEN '638' ELSE '639' END, 'General tax reduction', -v_general,$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'Lines 550, 560 and 604 less 430, 608 and 638'$a$,
$a$CASE WHEN v_ccpc THEN 'Lines 550, 560 and 604 less 430, 608 and 638' ELSE 'Lines 550, 560 and 604 less 430, 608 and 639' END$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'38 1/3% of taxable dividends paid, at most the confirmed RDTOH'$a$,
$a$'38 1/3% of taxable dividends paid, at most the RDTOH at the end of the year'$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'first_year', v_first, 'days', v_days, 'questions', v_ask);$a$,
$a$'first_year', v_first, 'days', v_days, 'questions', v_ask,
    'work', jsonb_build_object('interest', v_int, 'dividends', v_div, 'deducted', v_ded, 'caploss', v_caploss, 'caploss_open', public.tfai_tax_balance(p_company, 'NET_CAPITAL_LOSS', per), 'loss', v_loss, 'loss_open', public.tfai_tax_balance(p_company, 'NON_CAPITAL_LOSS', per),
      'loss_year', greatest(v_ded + v_caploss - v_net, 0), 'loss_back', to_jsonb(v_back), 'donation', v_donation, 'active', v_active, 'fed_limit', v_l_fed, 'on_limit', v_l_on, 'on_base', v_on_base, 'ref_base', v_ref_base, 'psb_income', v_psb_income, 'rates', rt,
      'rdtoh', CASE WHEN v_state = 'CALCULATED' THEN jsonb_build_object('part1', v_r1, 'part4_e', v_p4e, 'part4_n', v_p4n, 'e_open', v_e, 'n_open', v_n, 'e_end', CASE WHEN v_first OR v_e IS NOT NULL OR v_n IS NOT NULL THEN v_re END, 'n_end', CASE WHEN v_first OR v_e IS NOT NULL OR v_n IS NOT NULL THEN v_rn END) END));$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$'608', '638', '784', '840', '402')$a$,
$a$'608', '638', '639', '784', '840', '402')$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$  SELECT 'GIFI', g.code, g.label, g.amount, false FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN ('2599', '3499', '3600', '3620', '3849', '8299', '9368', '9999') AND g.amount <> 0
$a$,
$a$  SELECT 'GIFI', g.code, g.label, CASE WHEN g.code BETWEEN '3700' AND '3702' THEN -g.amount ELSE g.amount END, false FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN (SELECT q.code FROM public.tfai_form_totals('[]'::jsonb, 0) q) AND g.amount <> 0
$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code IN ('3600', '3849')), 0)$a$,
$a$('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code IN ('3600', '3849')), 0)$a$,
$a$('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('9999', 'Net income after taxes', (t.t ->> 'net')::bigint, false)) v (code, label, amount, soft)
$a$,
$a$('9999', 'Net income after taxes', (t.t ->> 'net')::bigint, false)) v (code, label, amount, soft)
  UNION ALL  -- the other totals of the GIFI: compared when the filed return names them
  SELECT 'GIFI', q.code, q.label, q.amount, NOT EXISTS (SELECT 1 FROM g WHERE g.code = q.code AND g.amount <> 0) FROM t CROSS JOIN LATERAL public.tfai_form_totals(x #> '{tb,rows}', (t.t ->> 'net')::bigint) q
   WHERE q.code NOT IN ('2599', '3499', '3600', '3620', '3849', '8299', '9368', '9999')
  UNION ALL  -- lines that repeat or lead to another one
  SELECT v.form, v.code, v.label, v.amount, true FROM t CROSS JOIN LATERAL (SELECT x -> 'work' AS w, x ->> 'state' = 'CALCULATED' AS calc, x #>> '{answers,ccpc}' = 'YES' AS ccpc, CASE WHEN (x ->> 'first_year')::boolean THEN 0 END::bigint AS none) c CROSS JOIN LATERAL (VALUES
      ('S1', '500', 'Total added to the net income of the books', (SELECT coalesce(sum((l ->> 'amount')::bigint), 0)::bigint FROM jsonb_array_elements(x -> 'sch1') l WHERE l ->> 'form' = 'S1' AND l ->> 'code' <> 'A' AND l ->> 'code' NOT BETWEEN '396' AND '499')),
      ('S1', '510', 'Total deducted from the net income of the books', (SELECT coalesce(-sum((l ->> 'amount')::bigint), 0)::bigint FROM jsonb_array_elements(x -> 'sch1') l WHERE l ->> 'form' = 'S1' AND l ->> 'code' BETWEEN '396' AND '499')),
      ('T2', '405', 'Taxable income for the small business deduction', CASE WHEN c.calc THEN CASE WHEN c.ccpc THEN (x ->> 'taxable')::bigint ELSE 0 END END), ('T2', '428', 'Reduced business limit after an assignment', CASE WHEN c.calc THEN CASE WHEN c.ccpc THEN (c.w ->> 'fed_limit')::bigint ELSE 0 END END),
      ('T2', '440', 'Aggregate investment income', CASE WHEN c.calc THEN CASE WHEN c.ccpc THEN (x ->> 'investment_income')::bigint ELSE 0 END END), ('T2', '450', 'Refundable portion of Part I tax', (c.w #>> '{rdtoh,part1}')::bigint),
      ('T2', '530', 'Eligible refundable dividend tax on hand at the end of the year', (c.w #>> '{rdtoh,e_end}')::bigint), ('T2', '545', 'Non-eligible refundable dividend tax on hand at the end of the year', (c.w #>> '{rdtoh,n_end}')::bigint),
      ('S4', '102', 'Non-capital losses at the start of the year', coalesce((c.w ->> 'loss_open')::bigint, c.none)), ('S4', '110', 'Non-capital loss of the year', CASE WHEN c.calc THEN (c.w ->> 'loss_year')::bigint END), ('S4', '130', 'Non-capital losses used in the year', CASE WHEN c.calc THEN (c.w ->> 'loss')::bigint END),
      ('S4', '180', 'Non-capital losses at the end of the year', CASE WHEN c.calc THEN coalesce((c.w ->> 'loss_open')::bigint, c.none) + (c.w ->> 'loss_year')::bigint - (c.w ->> 'loss')::bigint - (c.w #>> '{loss_back,0}')::bigint - (c.w #>> '{loss_back,1}')::bigint - (c.w #>> '{loss_back,2}')::bigint END),
      ('S4', '901', 'Loss carried back to the first year before', CASE WHEN c.calc THEN (c.w #>> '{loss_back,0}')::bigint END), ('S4', '902', 'Loss carried back to the second year before', CASE WHEN c.calc THEN (c.w #>> '{loss_back,1}')::bigint END), ('S4', '903', 'Loss carried back to the third year before', CASE WHEN c.calc THEN (c.w #>> '{loss_back,2}')::bigint END),
      ('S7', '002', 'Taxable capital gains', round(greatest((x ->> 'net_gain')::bigint, 0) * 0.5)::bigint), ('S7', '022', 'Net capital losses of other years', CASE WHEN c.calc THEN (c.w ->> 'caploss')::bigint END), ('S7', '032', 'Income from property', (c.w ->> 'interest')::bigint + greatest((c.w ->> 'dividends')::bigint, 0)),
      ('S7', '062', 'Taxable dividends deductible', (c.w ->> 'deducted')::bigint), ('S7', '092', 'Aggregate investment income', CASE WHEN c.calc THEN (x ->> 'investment_income')::bigint END)) v (form, code, label, amount) WHERE v.amount IS NOT NULL
$a$],
    ['public.tfai_tax_says()',
$a$('RDTOH_YEAR', 'The refundable tax of this year is not added to the RDTOH. The dividend refund rests on the confirmed balance at the start.')$a$,
$a$('RDTOH_YEAR', 'The dividend refund rests on the confirmed RDTOH at the start of the year, after the refund of the year before, with the refundable tax of this year. The CPA confirms the balance.')$a$],
    ['public.tfai_tax_says()',
$a$    ('DIVIDEND_OPEN', 'A dividend is not final and is not counted.'),$a$,
$a$    ('LOSS_BACK_ABOVE', 'More is carried back to earlier years than the loss of this year. The amount above it is not used.'), ('OPENING_SHEET', 'The opening balance sheet of the first year is not known from the ledger. The CPA enters Schedule 101.'),
    ('DIVIDEND_OPEN', 'A dividend is not final and is not counted.'),$a$],
    ['public.tfai_report_t2_draft(uuid, integer, public.tfai_fiscal_period)',
$a$WHEN 'next_tax' THEN 'Tax expected for the next year' ELSE 'Note'$a$,
$a$WHEN 'next_tax' THEN 'Tax expected for the next year' WHEN 'loss_back_1' THEN 'Loss carried back to the first year before' WHEN 'loss_back_2' THEN 'Loss carried back to the second year before' WHEN 'loss_back_3' THEN 'Loss carried back to the third year before' ELSE 'Note'$a$],
    ['public.tfai_register_fields()',
$a$('TAX_YEAR', 15, 'next_tax', 'MONEY', false), $a$,
$a$('TAX_YEAR', 15, 'next_tax', 'MONEY', false), ('TAX_YEAR', 16, 'loss_back_1', 'MONEY', false), ('TAX_YEAR', 17, 'loss_back_2', 'MONEY', false), ('TAX_YEAR', 18, 'loss_back_3', 'MONEY', false), $a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$       CASE f.y ->> 'associated' WHEN 'YES' THEN 'The business limit is shared with an associated corporation.' WHEN 'NO' THEN 'No associated corporation, by the answer for the year.' ELSE 'The answer on associated corporations is missing.' END),
$a$,
$a$       CASE f.y ->> 'associated' WHEN 'YES' THEN 'The business limit is shared with an associated corporation.' WHEN 'NO' THEN 'No associated corporation, by the answer for the year.' ELSE 'The answer on associated corporations is missing.' END),
    (24, '24', 'First-time filer after incorporation, amalgamation or winding-up', f.first, f.firstwhy),
$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$    (100, '100', 'Balance sheet information', 'APPLICABLE', 'Every return.'), (125,$a$,
$a$    (100, '100', 'Balance sheet information', 'APPLICABLE', 'Every return.'), (101, '101', 'Opening balance sheet information', f.first, f.firstwhy), (125,$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$ELSE 'The assets and revenue of associated corporations count and are not known.' END))
$a$,
$a$ELSE 'The assets and revenue of associated corporations count and are not known.' END),
    (524, '524', 'Ontario specialty types', f.first, f.firstwhy))
$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$           public.tfai_tax_balance(p_company, 'GRIP', per) AS grip,$a$,
$a$           CASE WHEN nullif((public.tfai_settings_accepted(p_company)).content #>> '{profile,F-016}', '') IS NULL THEN 'UNCERTAIN' WHEN (x ->> 'first_year')::boolean THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END AS first,
           CASE WHEN nullif((public.tfai_settings_accepted(p_company)).content #>> '{profile,F-016}', '') IS NULL THEN 'The day of incorporation is missing in the settings.' WHEN (x ->> 'first_year')::boolean THEN 'The first tax year after the incorporation.' ELSE 'Not the first tax year after the incorporation.' END AS firstwhy,
           public.tfai_tax_balance(p_company, 'GRIP', per) AS grip,$a$]];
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
CREATE FUNCTION public.tfai_tool_paper_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_paper_propose(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_paper_propose_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_paper_choose(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_paper_choose_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_paper_make(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_paper_make_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_cpa_firm_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_cpa_firm_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_letter_text_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('letter_text_set', p);
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_letter_text_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_tax_compare(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_tax_compare_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_tax_difference_explain(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_tax_difference_explain_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('paper_list', 'tfai_tool_paper_list', true, 'DENY_PAPER_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'READ', 'ANY',
        'The CPA papers and T2 schedules of a fiscal year, each needed, not needed or additional with its reason, who said so, what it waits for and its newest version; accounts of the balance sheet that no paper covers; the facts of the year (key, value) that a reason of paper_propose can name; the CPA firm; and the text of each letter with the places that the system fills. suggested marks a further paper whose accounts have a balance.'),
       ('paper_propose', 'tfai_tool_paper_propose', true, 'DENY_PAPER_PROPOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,papers}', '{"fiscal_year": {"type": "integer"}, "papers": {"items": {"type": "object"}, "type": "array"}}', 'NO', 'ANY',
        'Name the papers and T2 schedules that this company needs for the fiscal year. papers is the whole list: rows of kind PAPER or SCHEDULE with code, state (NEEDED or NOT_NEEDED), reason in words and fact (a key from paper_list); what is not named follows the standard list. If no paper of the catalogue fits: kind FREE with title, accounts, question, reason and fact. It counts at once; what a person has chosen stays. Never write a figure: amounts come from the ledger.'),
       ('paper_choose', 'tfai_tool_paper_choose', true, 'DENY_PAPER_CHOOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,kind,codes,state,reason,title,accounts,question}', '{"fiscal_year": {"type": "integer"}, "codes": {"items": {"type": "string"}, "type": "array"}, "accounts": {"items": {"type": "string"}, "type": "array"}}', 'NO', 'CPA_FIRST',
        'Add papers or schedules to the list of the year (state NEEDED), take them off (NOT_NEEDED) or leave them to the list again (DEFAULT), with the reason; kind FREE with title, accounts and question makes a paper of its own; kind ACCOUNT with NOT_NEEDED says that an account needs no paper. Only the entry of the CPA or the owner in the web app counts; an AI uses paper_propose.'),
       ('paper_make', 'tfai_tool_paper_make', true, 'DENY_PAPER_MAKE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,codes}', '{"fiscal_year": {"type": "integer"}, "codes": {"items": {"type": "string"}, "type": "array"}}', 'NO', 'CPA_FIRST',
        'Make the CPA papers of a fiscal year from its ledger as PDF, and XLSX where it has tables: those named in codes, or all that the list needs. The answer says for each one whether it was ordered, is unchanged, has nothing to show or waits, and for what. Refused with E-PAPER-WAITS when every one of them waits. A changed result is a new version. All are drafts for the CPA.'),
       ('cpa_firm_set', 'tfai_tool_cpa_firm_set', true, 'DENY_CPA_FIRM_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{firm,cpa_name,address,phone,email}', '{}', 'NO', 'CPA_FIRST',
        'Name of the CPA firm and of the CPA, address, phone and e-mail address as they stand on papers and letters. A field that is left out keeps its value, an empty one is cleared. Only the entry of the CPA or the owner in the web app counts.'),
       ('letter_text_set', 'tfai_tool_letter_text_set', true, 'DENY_LETTER_TEXT_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{code,body}', '{}', 'NO', 'CPA_FIRST',
        'Change the text of a letter (code from paper_list, letters). Amounts and days are never typed: they stand in places such as {balance_due} that the system fills; places names those the letter has, and {table} stands on a line of its own. A line that begins with # is a heading. An empty body is the standard text again. Called by an AI, it becomes a proposal that a person confirms.'),
       ('tax_compare', 'tfai_tool_tax_compare', true, 'DENY_TAX_COMPARE', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'READ', 'ANY',
        'The T2 draft of a fiscal year beside the filed return, line by line: EQUAL, ROUNDING (one dollar at most), DIFFERENT with the recorded reason and its paper, NOT_CALCULATED, NOT_FILED; ready is true when no line is without a reason and none is an error of the system. Also the notice of assessment beside the filed return, and what the reconciliation found on that year. Amounts are in cents; filed amounts are never changed.'),
       ('tax_difference_explain', 'tfai_tool_tax_difference_explain', true, 'DENY_TAX_DIFFERENCE_EXPLAIN', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,lines,reason,output_id}', '{"fiscal_year": {"type": "integer"}, "lines": {"items": {"type": "string"}, "type": "array"}}', 'NO', 'CPA_FIRST',
        'Give the reason of lines that differ from the filed return (lines as form and code, for example T2 360): ADJUSTMENT_MISSING, OTHER_ANSWER, ERROR_FILED or ERROR_SYSTEM, with output_id of the paper of that year that proves it; an empty reason takes it back. Only the entry of the CPA or the owner in the web app counts.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES ('letter_text_set', 'tfai_decision_subject_letter_text', 'NEXT-5-PAPERS');
UPDATE public.tfai_tool SET params = params || '{entry_date,description,reference,lines,amount}'::text[], types = types || '{"lines": {"items": {"type": "object"}, "type": "array"}}', description = description || ' action ENTER: an entry typed in by hand, with kind, entry_date, reference (what it rests on, for example a notice of the CRA) and description; BOOK with lines (account, debit or credit), TAX_ONLY with amount; evidence_source_id names the document.' WHERE name = 'cpa_adjustment_record';

SET LOCAL ROLE tfai_svc;  -- the functions belong to it: only the owner takes rights away
REVOKE ALL ON FUNCTION
  public.tfai_lead_group(text, text),
  public.tfai_lead_line(text, text),
  public.tfai_paper_catalogue(),
  public.tfai_paper_cover(text, text, text, text, text, boolean),
  public.tfai_paper_accounts(uuid, jsonb, jsonb),
  public.tfai_letter_codes(),
  public.tfai_letter_standard(text),
  public.tfai_letter_body(uuid, text),
  public.tfai_letter_fill(text, jsonb),
  public.tfai_letter_sheets(text, text, jsonb),
  public.tfai_cpa_firm_now(uuid),
  public.tfai_paper_gate(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_light(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_base(uuid, public.tfai_fiscal_period),
  public.tfai_paper_list(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_schedule_calculated(text),
  public.tfai_paper_schedules(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_uncovered(uuid, public.tfai_fiscal_period, jsonb, jsonb),
  public.tfai_paper_points(uuid, public.tfai_fiscal_period),
  public.tfai_paper_facts(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_facts_sha(jsonb),
  public.tfai_paper_doc(public.tfai_fiscal_period, jsonb, text, text, text[], jsonb, jsonb),
  public.tfai_letter_doc(jsonb, text, jsonb, jsonb),
  public.tfai_letter_day(date),
  public.tfai_letter_money(bigint),
  public.tfai_letter_values(public.tfai_fiscal_period, jsonb),
  public.tfai_marked_sheet(text, text, jsonb),
  public.tfai_paper_entries(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_trial(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_statement_rows(jsonb),
  public.tfai_paper_statements(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_shareholder(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_paper_letter(uuid, public.tfai_fiscal_period, jsonb, text),
  public.tfai_paper_gst(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_rec_word(text),
  public.tfai_paper_lead(uuid, public.tfai_fiscal_period, jsonb, text, jsonb),
  public.tfai_paper_waits(jsonb, text),
  public.tfai_paper_spec(uuid, public.tfai_fiscal_period, jsonb, text, jsonb),
  public.tfai_paper_order(uuid, bigint, public.tfai_fiscal_period, jsonb, jsonb),
  public.tfai_paper_package(uuid, bigint, public.tfai_fiscal_period),
  public.tfai_form_row(text, text, text, text, bigint, text),
  public.tfai_form_sheet(text, jsonb),
  public.tfai_form_step(jsonb, text, text, text, text),
  public.tfai_form_gifi(jsonb, text, text, int),
  public.tfai_form_opening(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_form_totals(jsonb, bigint),
  public.tfai_form_balance(jsonb, bigint),
  public.tfai_form_retained(jsonb, bigint),
  public.tfai_form_income(jsonb),
  public.tfai_form_t183(public.tfai_fiscal_period, jsonb),
  public.tfai_form_pages(public.tfai_fiscal_period, jsonb, jsonb),
  public.tfai_form_schedule_1(jsonb),
  public.tfai_form_schedule_4(jsonb),
  public.tfai_form_schedule_7(jsonb),
  public.tfai_form_schedule_8(jsonb),
  public.tfai_form_schedule_50(uuid, public.tfai_fiscal_period),
  public.tfai_form_schedule_500(jsonb),
  public.tfai_form_schedule_141(jsonb),
  public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_tax_reasons(uuid, public.tfai_fiscal_period),
  public.tfai_tax_compared(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_tax_noticed(uuid, public.tfai_fiscal_period),
  public.tfai_paper_steps(uuid, public.tfai_fiscal_period),
  public.tfai_paper_words(jsonb, text, int, int),
  public.tfai_paper_picked(jsonb, jsonb, int),
  public.tfai_paper_unlocked(uuid, public.tfai_fiscal_period),
  public.tfai_paper_list_do(uuid, bigint, jsonb),
  public.tfai_paper_propose_do(uuid, bigint, jsonb),
  public.tfai_paper_choose_do(uuid, bigint, jsonb),
  public.tfai_cpa_firm_set_do(uuid, bigint, jsonb),
  public.tfai_letter_text_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_letter_text(uuid, jsonb),
  public.tfai_paper_make_do(uuid, bigint, jsonb),
  public.tfai_tax_compare_do(uuid, bigint, jsonb),
  public.tfai_tax_difference_explain_do(uuid, bigint, jsonb),
  public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb),
  public.tfai_instalment_due(uuid, text, date),
  public.tfai_tool_paper_list(jsonb),
  public.tfai_tool_paper_propose(jsonb),
  public.tfai_tool_paper_choose(jsonb),
  public.tfai_tool_paper_make(jsonb),
  public.tfai_tool_cpa_firm_set(jsonb),
  public.tfai_tool_letter_text_set(jsonb),
  public.tfai_tool_tax_compare(jsonb),
  public.tfai_tool_tax_difference_explain(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_paper_list_do(uuid, bigint, jsonb),
  public.tfai_paper_propose_do(uuid, bigint, jsonb),
  public.tfai_paper_choose_do(uuid, bigint, jsonb),
  public.tfai_cpa_firm_set_do(uuid, bigint, jsonb),
  public.tfai_letter_text_set_do(uuid, bigint, jsonb),
  public.tfai_paper_make_do(uuid, bigint, jsonb),
  public.tfai_tax_compare_do(uuid, bigint, jsonb),
  public.tfai_tax_difference_explain_do(uuid, bigint, jsonb),
  public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb),
  public.tfai_tool_paper_list(jsonb),
  public.tfai_tool_paper_propose(jsonb),
  public.tfai_tool_paper_choose(jsonb),
  public.tfai_tool_paper_make(jsonb),
  public.tfai_tool_cpa_firm_set(jsonb),
  public.tfai_tool_letter_text_set(jsonb),
  public.tfai_tool_tax_compare(jsonb),
  public.tfai_tool_tax_difference_explain(jsonb) TO tfai_app;
RESET ROLE;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 78;
UPDATE public.tfai_instance SET schema_head = 78;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
