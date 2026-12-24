-- WP-17 (FU-53 and FU-54): the documents nobody issues (the rent of a month, the allowance of a month), the problems of home and
-- vehicle, and one ledger instruction per month for what the owner paid.

-- ---------------------------------------------------------------------------- 1. the documents of the system (FU-53, OFC-003, OFC-005, OFC-010, OFC-015, VEH-007)
-- p_docs: the documents of the register. A rent invoice of a month takes the place of the agreed rent. The id is the same in every run,
-- so an answer and an instruction stay with their month, and no month is ever proposed twice.
CREATE FUNCTION public.tfai_cost_documents(p_company uuid, p_docs jsonb, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  g record;
  x jsonb;
  s jsonb;
  m date;
  d date;
  v_reg boolean;
  v_total bigint;
  v_tax bigint;
  v_share numeric;
  v_id uuid;
  v_ans jsonb;
  v_cost text;
  v_basis text;
BEGIN
  IF coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') <> 'CAD' THEN RETURN; END IF;
  g := public.tfai_gst_registration(p_company);
  FOR x IN
    SELECT jsonb_build_object('use', 'RENT', 'month', q.m, 'day', least(q.m + coalesce((q.c #>> '{rent,day}')::int, 1) - 1, (q.m + interval '1 month' - interval '1 day')::date), 'set', q.c)
      FROM (SELECT z::date AS m, public.tfai_cost_setting_on(p_company, 'OFFICE', z::date) AS c FROM generate_series(date_trunc('month', p_from), p_to::timestamp, interval '1 month') z) q
     WHERE q.c -> 'rent' IS NOT NULL
    UNION ALL
    SELECT jsonb_build_object('use', 'ALLOWANCE', 'month', v -> 'from', 'day', v -> 'to', 'set', v) FROM public.tfai_vehicle_months(p_company, p_from, p_to) v WHERE v ->> 'state' = 'READY' AND (v ->> 'amount')::bigint > 0
  LOOP
    d := (x ->> 'day')::date;
    m := date_trunc('month', d);
    s := x -> 'set';
    CONTINUE WHEN d NOT BETWEEN p_from AND p_to OR d > public.tfai_today();
    v_reg := coalesce(g.registered AND (g.since IS NULL OR d >= g.since), true);
    v_id := md5(concat_ws('|', 'tfai-cost-v1', p_company, x ->> 'use', m))::uuid;
    SELECT coalesce(jsonb_object_agg(a.question || ':' || a.target, jsonb_build_object('answer', a.answer, 'value', a.value)), '{}'::jsonb) INTO v_ans FROM public.tfai_invoice_answers(p_company, 'EXPENSE') a WHERE a.subject = 'DOC:' || v_id;
    v_basis := NULL;
    IF x ->> 'use' = 'RENT' THEN
      CONTINUE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(p_docs) o WHERE o ->> 'use' = 'RENT' AND NOT (o ->> 'dup')::boolean AND date_trunc('month', coalesce(o ->> 'service_from', o ->> 'issue')::date) = m);
      v_total := (s #>> '{rent,amount_minor}')::bigint;
      v_tax := 0;  -- the rent of a home is exempt (Excise Tax Act, Schedule V, Part I, section 6)
      v_share := public.tfai_office_share(p_company, 'RENT', m, (m + interval '1 month' - interval '1 day')::date);
      v_basis := 'OFFICE';
      IF v_share IS NULL THEN v_share := public.tfai_office_share(p_company, 'RENT', m, m); END IF;
    ELSE
      v_total := (s ->> 'amount')::bigint;
      -- the allowance counts as tax included (Excise Tax Act s. 174): 13/113 when at least 90% of the use is in Ontario, else 5/105 (CRA, GST/HST Memorandum 9-3)
      v_tax := CASE WHEN NOT v_reg THEN 0 WHEN (s ->> 'ontario_90')::boolean THEN round(v_total * 13 / 113::numeric) ELSE round(v_total * 5 / 105::numeric) END;
      v_share := 100;
    END IF;
    v_cost := v_ans #>> '{COST:,answer}';
    IF v_cost IS NOT NULL THEN v_share := CASE v_cost WHEN 'COMPANY' THEN 100 WHEN 'PERSONAL' THEN 0 ELSE (v_ans #>> '{COST:,value,percent}')::numeric END; v_basis := NULL; END IF;
    v_cost := CASE v_share WHEN 100 THEN 'COMPANY' WHEN 0 THEN 'PERSONAL' ELSE 'MIXED' END;
    RETURN NEXT jsonb_build_object('id', v_id, 'record_id', NULL, 'source_id', CASE x ->> 'use' WHEN 'RENT' THEN s #>> '{rent,source_id}' ELSE s ->> 'source_id' END, 'kind', x ->> 'use',
      'party', CASE x ->> 'use' WHEN 'RENT' THEN s #>> '{rent,landlord}' ELSE 'Vehicle allowance' END, 'pkey', CASE x ->> 'use' WHEN 'RENT' THEN public.tfai_supplier_key(s #>> '{rent,landlord}') ELSE 'VEHICLEALLOWANCE' END,
      'number', to_char(m, 'YYYY-MM'), 'nkey', NULL, 'issue', d, 'due', CASE x ->> 'use' WHEN 'RENT' THEN d END, 'cur', 'CAD', 'sub', v_total - v_tax, 'tax', v_tax, 'other_tax', 0, 'tip', 0, 'total', v_total, 'fx', 1, 'rate', NULL,
      'cost', v_cost, 'share', v_share, 'cost_kind', 'EXPENSE', 'itc_share', CASE WHEN v_tax > 0 THEN v_share / 100 ELSE 0 END, 'registered', v_reg, 'tax_computed', v_tax > 0,
      'owner_paid', x ->> 'use' = 'ALLOWANCE', 'owner_pays', x ->> 'use' = 'RENT' AND s #>> '{rent,payer}' = 'OWNER', 'paid_mark', false, 'no_entry', false, 'dup', false, 'status', nullif(v_ans #>> '{STATUS:,answer}', 'NORMAL'),
      'registry', NULL, 'token', v_ans #>> '{INSTRUCTION:,value,token}', 'findings', '[]'::jsonb, 'use', x ->> 'use', 'service_from', CASE x ->> 'use' WHEN 'RENT' THEN m ELSE (s ->> 'from')::date END,
      'service_to', (m + interval '1 month' - interval '1 day')::date, 'share_basis', v_basis);
  END LOOP;
END
$fn$;

-- what the use of a bill adds to its check: the use, the days, the share, who pays, the findings. Called by tfai_invoice_documents
CREATE FUNCTION public.tfai_cost_check(p_company uuid, p_text text, p_answer text, p_buyer text, p_issue date, p_from date, p_to date,
                                       OUT use text, OUT share numeric, OUT owner_pays boolean, OUT known_buyer boolean, OUT findings jsonb)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o jsonb;
  v jsonb;
  a date := coalesce(p_from, p_issue);
  b date := coalesce(p_to, p_from, p_issue);
  v_cover datemultirange;
BEGIN
  findings := '[]'::jsonb;
  use := nullif(coalesce(p_answer, public.tfai_cost_use(p_text)), 'NONE');
  owner_pays := false;
  known_buyer := false;
  IF use = ANY (public.tfai_cost_uses('HOME')) THEN
    o := public.tfai_cost_setting_on(p_company, 'OFFICE', b);
    share := public.tfai_office_share(p_company, use, a, b);
    owner_pays := coalesce(CASE WHEN use = 'RENT' THEN o #>> '{rent,payer}' END, o ->> 'payer') = 'OWNER';
    IF share IS NULL AND EXISTS (SELECT 1 FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'OFFICE') THEN findings := '[{"code": "OFFICE_SHARE_MISSING"}]'; END IF;
    IF o #> '{rent,includes}' ? use THEN findings := findings || '[{"code": "INCLUDED_IN_RENT"}]'::jsonb; END IF;
  ELSIF use = ANY (public.tfai_cost_uses('VEHICLE')) THEN
    o := public.tfai_cost_setting_on(p_company, 'VEHICLE', p_issue);
    owner_pays := coalesce(o ->> 'payer' = 'OWNER', false);
    IF use = 'VEHICLE_COST' AND o ->> 'owner' = 'OWNER' THEN findings := '[{"code": "IN_ALLOWANCE"}]'; END IF;
    IF use IN ('TOLL', 'PARKING') AND o ->> 'owner' = 'OWNER' THEN  -- no business trip on the days of the bill, although a report covers them
      IF use = 'TOLL' AND p_from IS NULL THEN a := p_issue - 45; END IF;
      SELECT range_agg(daterange(r.from_date, r.to_date, '[]')) INTO v_cover FROM public.tfai_mileage_reports(p_company) r WHERE r.state = 'READY';
      IF v_cover @> daterange(a, greatest(a, b), '[]') AND NOT EXISTS (SELECT 1 FROM public.tfai_mileage_trips(p_company, a, b) t WHERE t.day BETWEEN a AND b AND t.class <> 'PERSONAL') THEN
        findings := '[{"code": "NO_TRIP"}]';
      END IF;
    END IF;
  END IF;
  IF p_buyer IS NOT NULL AND use IS NOT NULL THEN
    v := o -> 'names';
    known_buyer := EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(v, '[]'::jsonb)) n WHERE strpos(public.tfai_supplier_key(p_buyer), public.tfai_supplier_key(n)) > 0);
  END IF;
  owner_pays := coalesce(owner_pays, false);
END
$fn$;

-- ---------------------------------------------------------------------------- 2. the problems of home and vehicle (FU-53, OFC-014, VEH-005, VEH-006, VEH-013, VEH-018)
CREATE FUNCTION public.tfai_cost_problems(p_company uuid, per public.tfai_fiscal_period, p_docs jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_today date := public.tfai_today();
  v_months jsonb := (SELECT coalesce(jsonb_agg(m), '[]'::jsonb) FROM public.tfai_vehicle_months(p_company, per.start_date, per.end_date) m);
  v_out jsonb := '[]'::jsonb;
  r record;
BEGIN
  -- a report that is not read completely, and what was seen in the others
  FOR r IN SELECT q.*, s.original_filename AS name FROM public.tfai_mileage_reports(p_company) q JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = q.source_id
            WHERE q.state = 'OPEN' OR daterange(q.from_date, q.to_date, '[]') && daterange(per.start_date, per.end_date, '[]') ORDER BY q.id LOOP
    IF r.state = 'OPEN' THEN
      v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'MILEAGE_NOT_READ', 'subject', 'COST:REPORT-' || r.id, 'source_id', r.source_id, 'party', r.name, 'detail', (SELECT string_agg(f ->> 'code', ', ') FROM jsonb_array_elements(r.findings) f)));
    ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(r.findings) f WHERE f ->> 'code' IN ('DISTANCE_ODD', 'TOTAL_DIFFERS')) THEN
      v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'MILEAGE_CHECK', 'subject', 'COST:REPORT-' || r.id, 'source_id', r.source_id, 'party', r.name,
        'detail', (SELECT string_agg(concat_ws(' ', f ->> 'code', f ->> 'count', (f ->> 'total') || ' / ' || (f ->> 'sum')), ', ') FROM jsonb_array_elements(r.findings) f WHERE f ->> 'code' IN ('DISTANCE_ODD', 'TOTAL_DIFFERS'))));
    END IF;
  END LOOP;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'VEHICLE') THEN
    IF EXISTS (SELECT 1 FROM public.tfai_mileage_reports(p_company)) THEN v_out := v_out || '[{"code": "VEHICLE_NOT_SET", "subject": "COST:VEHICLE"}]'::jsonb; END IF;
  END IF;
  -- home costs, and nothing said about the home: one question for all of them (a company with its own office accepts it once)
  IF NOT EXISTS (SELECT 1 FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'OFFICE') THEN
    SELECT count(*) AS n, sum((d ->> 'value')::bigint) AS v INTO r FROM jsonb_array_elements(p_docs) d WHERE d ->> 'use' = ANY (public.tfai_cost_uses('HOME')) AND d ->> 'cost' = 'COMPANY' AND NOT (d ->> 'dup')::boolean;
    IF r.n > 0 THEN v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'OFFICE_NOT_SET', 'subject', 'COST:OFFICE', 'amount', r.v, 'cur', 'CAD', 'detail', r.n || ' documents')); END IF;
  END IF;
  -- days without a report: asked when that part of the year has ended (one report for each calendar year part)
  FOR r IN SELECT left(m ->> 'month', 4) AS y, min(m ->> 'from') AS a, max(m ->> 'to') AS b, string_agg(m ->> 'month', ', ' ORDER BY m ->> 'month') AS months FROM jsonb_array_elements(v_months) m WHERE m ->> 'state' = 'MISSING' GROUP BY 1 ORDER BY 1 LOOP
    IF least(per.end_date, make_date(r.y::int, 12, 31)) < v_today THEN
      v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'MILEAGE_MISSING', 'subject', 'COST:MILEAGE-' || r.a || '-' || r.b, 'date', r.a, 'detail', r.months));
    END IF;
  END LOOP;
  FOR r IN SELECT left(m ->> 'month', 4) AS y, bool_or(m ->> 'state' = 'HELD') AS held, bool_or(m ->> 'state' = 'NO_RATE') AS norate, bool_or(m ->> 'state' = 'MISSING' OR m ->> 'state' = 'OPEN_TRIPS') AS other FROM jsonb_array_elements(v_months) m GROUP BY 1 ORDER BY 1 LOOP
    IF r.held AND NOT r.other THEN v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'KM_BEFORE_UNKNOWN', 'subject', 'COST:KM-' || r.y, 'detail', r.y)); END IF;
    IF r.norate THEN v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'VEHICLE_RATE_MISSING', 'subject', 'COST:RATE-' || r.y, 'detail', r.y)); END IF;
  END LOOP;
  -- trips whose class the file does not say, one question for each group; trips marked business without a purpose, one line
  IF jsonb_array_length(v_months) > 0 THEN
    v_out := v_out || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', 'TRIPS_UNRESOLVED', 'subject', q.subject, 'party', nullif(q.words, ''), 'date', q.a, 'detail',
        q.n || ' trips, ' || trim_scale(q.km) || ' km, ' || q.a || ' to ' || q.b || CASE WHEN q.words = '' THEN coalesce(': ' || q.places, '') ELSE '' END)) ORDER BY q.a, q.subject), '[]'::jsonb)
      FROM (SELECT t.subject, t.words, min(t.day) AS a, max(t.day) AS b, count(*) AS n, sum(t.km) AS km, left(string_agg(DISTINCT t.place_to, '; '), 200) AS places
              FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t WHERE t.day BETWEEN per.start_date AND per.end_date AND t.class = 'UNRESOLVED' GROUP BY 1, 2) q);
    SELECT count(*) AS n, sum(t.km) AS km INTO r FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t WHERE t.day BETWEEN per.start_date AND per.end_date AND t.class = 'BUSINESS' AND t.purpose = '';
    IF r.n > 0 THEN v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'TRIPS_NO_PURPOSE', 'subject', 'COST:PURPOSE-' || per.id, 'detail', r.n || ' trips, ' || trim_scale(r.km) || ' km')); END IF;
  END IF;
  -- parking without a word about the tax: no credit is assumed
  SELECT count(*) AS n, sum((d ->> 'value')::bigint) AS v INTO r FROM jsonb_array_elements(p_docs) d WHERE d ->> 'use' = 'PARKING' AND (d ->> 'tax')::bigint = 0 AND NOT (d ->> 'dup')::boolean AND (d ->> 'share')::numeric > 0;
  IF r.n > 0 THEN v_out := v_out || jsonb_build_array(jsonb_build_object('code', 'PARKING_TAX_UNKNOWN', 'subject', 'COST:PARKING-' || per.id || '-' || r.n, 'amount', r.v, 'cur', 'CAD', 'detail', r.n || ' documents')); END IF;
  -- a series of bills with a hole in it
  v_out := v_out || (
    WITH d AS (SELECT x ->> 'pkey' AS k, x ->> 'use' AS u, min(x ->> 'party') OVER (PARTITION BY x ->> 'pkey', x ->> 'use') AS party, (x ->> 'issue')::date AS i FROM jsonb_array_elements(p_docs) x
                WHERE x ->> 'use' IN ('ELECTRICITY', 'GAS', 'WATER', 'INTERNET', 'TOLL') AND x ->> 'kind' <> 'RENT' AND NOT (x ->> 'dup')::boolean),
    g AS (SELECT d.*, lead(i) OVER (PARTITION BY k, u ORDER BY i) AS nxt, count(*) OVER (PARTITION BY k, u) AS n FROM d),
    med AS (SELECT k, u, percentile_disc(0.5) WITHIN GROUP (ORDER BY nxt - i) AS step FROM g WHERE nxt > i GROUP BY 1, 2)
    SELECT coalesce(jsonb_agg(jsonb_build_object('code', 'COST_DOCUMENT_GAP', 'subject', 'COST:GAP-' || left(md5(g.k || g.u), 16) || '-' || g.i, 'party', g.party, 'date', g.i,
             'detail', 'after ' || g.i || coalesce(', next ' || g.nxt, ', none since')) ORDER BY g.party, g.i), '[]'::jsonb)
      FROM g JOIN med USING (k, u) WHERE g.n >= 3 AND med.step BETWEEN 20 AND 130 AND coalesce(g.nxt, least(per.end_date, v_today - 20)) - g.i > med.step * 1.6);
  RETURN v_out;
END
$fn$;

-- ---------------------------------------------------------------------------- 3. one instruction for a month (FU-54, OFC-009, OFC-010, OFC-015, VEH-014, VEH-016)
-- the account of a use: said here, else in the settings, else the only cost account there is
CREATE FUNCTION public.tfai_cost_account(p_company uuid, p_use text, p_given text, p_ask boolean) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text := coalesce(nullif(btrim(p_given), ''), public.tfai_cost_setting_on(p_company, CASE WHEN p_use = ANY (public.tfai_cost_uses('HOME')) THEN 'OFFICE' ELSE 'VEHICLE' END, date '2100-01-01') #>> ARRAY['accounts', p_use]);
BEGIN
  IF v IS NULL AND p_ask THEN
    IF (SELECT count(*) FROM public.tfai_invoice_roles(p_company) r WHERE r.role = 'COST') <> 1 THEN
      PERFORM public.tfai_refuse('E-INVOICE-ACCOUNT', jsonb_build_object('field', 'accounts', 'rule', p_use, 'items', (SELECT coalesce(jsonb_agg(q.account ORDER BY q.account), '[]'::jsonb) FROM (SELECT r.account FROM public.tfai_invoice_roles(p_company) r WHERE r.role = 'COST' ORDER BY 1 LIMIT 20) q)));
    END IF;
  END IF;
  RETURN CASE WHEN v IS NULL AND NOT p_ask THEN NULL ELSE public.tfai_invoice_account(p_company, 'COST', v, 'accounts') END;
END
$fn$;

-- what waits for an instruction: paid by the owner, for a known use, missing in the ledger, and without an open question
CREATE FUNCTION public.tfai_cost_waiting(p_result jsonb) RETURNS SETOF jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT d || jsonb_build_object('month', left(d ->> 'issue', 7), 'held', EXISTS (SELECT 1 FROM jsonb_array_elements(d -> 'findings') f WHERE NOT f ? 'accepted'))
    FROM jsonb_array_elements(p_result -> 'documents') d
   WHERE d ->> 'use' IS NOT NULL AND d ->> 'ledger' = 'MISSING' AND d ->> 'payment' = 'OWNER_PAID' AND (d ->> 'share')::numeric > 0 AND d ->> 'value' IS NOT NULL
$fn$;

CREATE FUNCTION public.tfai_cost_entry_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  r public.tfai_invoice_run;
  c public.tfai_ledger_change_request;
  g record;
  u text;
  v_acc jsonb := '{}'::jsonb;
  v_tax text;
  v_owner text;
  v_lines jsonb;
  v_out jsonb := '[]'::jsonb;
  v_held int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF p ? 'months' AND (jsonb_typeof(p -> 'months') <> 'array' OR jsonb_array_length(p -> 'months') NOT BETWEEN 1 AND 24 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'months') q WHERE q #>> '{}' !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$')) THEN
    PERFORM public.tfai_refuse('E-INPUT', '{"field": "months"}');
  END IF;
  IF p ? 'accounts' AND jsonb_typeof(p -> 'accounts') <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "accounts"}'); END IF;
  r := public.tfai_invoice_store(p_company, p_user, 'EXPENSE', per);  -- the figures of now
  FOR u IN SELECT DISTINCT w ->> 'use' FROM public.tfai_cost_waiting(r.result) w WHERE NOT (w ->> 'held')::boolean AND (NOT p ? 'months' OR p -> 'months' ? (w ->> 'month')) ORDER BY 1 LOOP
    v_acc := v_acc || jsonb_build_object(u, public.tfai_cost_account(p_company, u, p #>> ARRAY['accounts', u], true));
  END LOOP;
  FOR g IN
    SELECT w ->> 'month' AS month, sum((w ->> 'itc')::bigint) AS tax, sum(round((w ->> 'value')::bigint * (w ->> 'share')::numeric / 100))::bigint AS total, array_agg(w ->> 'id' ORDER BY w ->> 'id') AS ids,
           string_agg(DISTINCT lower(replace(w ->> 'use', '_', ' ')), ', ') AS uses
      FROM public.tfai_cost_waiting(r.result) w WHERE NOT (w ->> 'held')::boolean AND (NOT p ? 'months' OR p -> 'months' ? (w ->> 'month')) GROUP BY 1 ORDER BY 1
  LOOP
    v_owner := coalesce(v_owner, public.tfai_invoice_account(p_company, 'SHAREHOLDER', p ->> 'other_account', 'other_account'));
    SELECT jsonb_agg(jsonb_build_object('account', q.account, 'debit_minor', q.net, 'credit_minor', 0) ORDER BY q.account) INTO v_lines FROM (
      SELECT v_acc ->> (w ->> 'use') AS account, sum(round((w ->> 'value')::bigint * (w ->> 'share')::numeric / 100) - (w ->> 'itc')::bigint)::bigint AS net
        FROM public.tfai_cost_waiting(r.result) w WHERE w ->> 'id' = ANY (g.ids) GROUP BY 1) q;
    IF g.tax > 0 THEN
      v_tax := coalesce(v_tax, public.tfai_invoice_account(p_company, 'TAX', p ->> 'tax_account', 'tax_account'));
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', v_tax, 'debit_minor', g.tax, 'credit_minor', 0));
    END IF;
    v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', v_owner, 'debit_minor', 0, 'credit_minor', g.total));
    c := public.tfai_ledger_change_create(p_company, p_user, 'USER', NULL, NULL, least((to_date(g.month, 'YYYY-MM') + interval '1 month' - interval '1 day')::date, per.end_date, public.tfai_today()), 'CAD', v_lines,
      'Costs of ' || g.month || ' that the owner paid for the company: ' || g.uses || '.');
    INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
      SELECT p_company, 'EXPENSE', 'DOC:' || i, 'INSTRUCTION', '', 'INSTRUCTED', jsonb_build_object('request_id', c.id, 'token', c.token), 'Ledger instruction for the costs of ' || g.month, p_user, public.tfai_clock() FROM unnest(g.ids) i;
    v_out := v_out || jsonb_build_array(public.tfai_ledger_change_json(c) || jsonb_build_object('month', g.month, 'documents', cardinality(g.ids)));
  END LOOP;
  v_held := (SELECT count(*) FROM public.tfai_cost_waiting(r.result) w WHERE (w ->> 'held')::boolean);
  IF v_out = '[]'::jsonb THEN PERFORM public.tfai_refuse('E-COST-NOTHING', jsonb_build_object('field', 'months', 'max', v_held)); END IF;
  PERFORM public.tfai_invoice_store(p_company, p_user, 'EXPENSE', per);
  RETURN jsonb_build_object('entries', v_out, 'held', v_held);
END
$fn$;

-- ---------------------------------------------------------------------------- 4. what the page and an AI host see (FU-54, OFC-011)
CREATE FUNCTION public.tfai_cost_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  r public.tfai_invoice_run;
  v_docs jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT p ?| ARRAY['fiscal_year', 'period_end'] THEN  -- the year last checked, else the present one, else the newest
    p := p || coalesce((SELECT jsonb_build_object('fiscal_year', extract(year FROM f.end_date)::int, 'period_end', f.end_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'
      ORDER BY f.id = (SELECT x.period_id FROM public.tfai_invoice_run x WHERE x.company_id = p_company ORDER BY x.seq DESC LIMIT 1) DESC NULLS LAST, public.tfai_clock()::date BETWEEN f.start_date AND f.end_date DESC, f.end_date DESC LIMIT 1), '{}'::jsonb);
  END IF;
  per := public.tfai_output_period(p_company, p);
  r := public.tfai_invoice_latest(p_company, 'EXPENSE', per.id);
  v_docs := (SELECT coalesce(jsonb_agg(d ORDER BY d ->> 'issue', d ->> 'use', d ->> 'id'), '[]'::jsonb) FROM jsonb_array_elements(r.result -> 'documents') d WHERE d ->> 'use' IS NOT NULL);
  RETURN jsonb_build_object('fiscal_year', extract(year FROM per.end_date)::int, 'from', per.start_date, 'to', per.end_date, 'checked_at', r.run_at,
    'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'),
    'office', (SELECT coalesce(jsonb_agg(jsonb_build_object('effective_from', s.effective_from, 'reason', s.reason, 'set_at', s.set_at) || s.content ORDER BY s.effective_from DESC, s.id DESC), '[]'::jsonb) FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'OFFICE'),
    'vehicle', (SELECT coalesce(jsonb_agg(jsonb_build_object('effective_from', s.effective_from, 'reason', s.reason, 'set_at', s.set_at) || s.content ORDER BY s.effective_from DESC, s.id DESC), '[]'::jsonb) FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'VEHICLE'),
    'rates', (SELECT coalesce(jsonb_agg(public.tfai_vehicle_rate(p_company, y) ORDER BY y), '[]'::jsonb) FROM generate_series(extract(year FROM per.start_date)::int, extract(year FROM per.end_date)::int) y WHERE public.tfai_vehicle_rate(p_company, y) IS NOT NULL),
    'reports', (SELECT coalesce(jsonb_agg(jsonb_build_object('report_id', q.id, 'source_id', q.source_id, 'name', s.original_filename, 'state', q.state, 'basis', q.basis, 'from', q.from_date, 'to', q.to_date, 'trips', jsonb_array_length(q.trips), 'findings', q.findings) ORDER BY q.from_date, q.id), '[]'::jsonb)
                  FROM public.tfai_mileage_reports(p_company) q JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = q.source_id),
    'months', (SELECT coalesce(jsonb_agg(m), '[]'::jsonb) FROM public.tfai_vehicle_months(p_company, per.start_date, per.end_date) m),
    'documents', v_docs, 'waiting', (SELECT coalesce(jsonb_agg(jsonb_build_object('month', q.month, 'use', q.use, 'documents', q.n, 'amount', q.v, 'held', q.h) ORDER BY q.month, q.use), '[]'::jsonb)
                  FROM (SELECT w ->> 'month' AS month, w ->> 'use' AS use, count(*) AS n, sum(round((w ->> 'value')::bigint * (w ->> 'share')::numeric / 100)) AS v, count(*) FILTER (WHERE (w ->> 'held')::boolean) AS h FROM public.tfai_cost_waiting(r.result) w GROUP BY 1, 2) q),
    'instructions', (SELECT coalesce(jsonb_agg(public.tfai_ledger_change_json(c) ORDER BY c.entry_date, c.id), '[]'::jsonb) FROM public.tfai_ledger_change_request c
                      WHERE c.company_id = p_company AND c.id::text IN (SELECT d ->> 'request_id' FROM jsonb_array_elements(v_docs) d WHERE d ->> 'ledger' = 'INSTRUCTED')),
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name, 'kind', a.role) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a WHERE a.role IN ('COST', 'ASSET', 'TAX', 'SHAREHOLDER')))
    || CASE WHEN coalesce((p ->> 'trips')::boolean, false) THEN jsonb_build_object('trips', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(t)) ORDER BY t.day, t.key), '[]'::jsonb) FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t WHERE t.day BETWEEN per.start_date AND per.end_date)) ELSE '{}'::jsonb END;
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_cost(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('settings', (SELECT max(s.id) FROM public.tfai_cost_setting s WHERE s.company_id = p_company),
    'report', CASE WHEN p ? 'source_id' THEN (SELECT max(m.id) FROM public.tfai_mileage_report m WHERE m.company_id = p_company AND m.source_id = public.tfai_uuid(p ->> 'source_id')) END,
    'result', CASE WHEN p ? 'fiscal_year' THEN (SELECT r.result_sha256 FROM public.tfai_invoice_run r WHERE r.company_id = p_company AND r.side = 'EXPENSE' ORDER BY r.seq DESC LIMIT 1) END))
$fn$;
