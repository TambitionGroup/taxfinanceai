-- Step 6 of the next version, the areas for papers (TFAI-DEC-NEXT-006; R-219, R-220, R-225 to R-227, R-230): one index of files, shown by kind. A paper exists once; an area copies nothing.
--
--   tfai_company_document  what a person says about a company document: its kind, its day and until when it is valid; one row for each version
--   area_banking           each bank, card and investment account with its statements, the months that are missing and the lines that wait
--   area_files             the papers of one area (CRA, slips received, company documents, papers of an earlier year), with the state of each
--   tfai_held              whether the figures of the CPA's work are kept from this person: the client of a CPA sees them after the release, never before
--
-- The table stands in people_base.sql. Executed by tfai_migrator; functions owned by tfai_svc.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the answer without a figure: the year, how far it is, and the papers by name
CREATE FUNCTION public.tfai_held_year(p_company uuid, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF p ?| ARRAY['fiscal_year', 'period_end'] THEN per := public.tfai_output_period(p_company, p); END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('held', true, 'fiscal_year', CASE WHEN per.id IS NOT NULL THEN public.tfai_fiscal_year_no(per) END, 'year_name', per.year_name, 'period_from', per.start_date, 'period_end', per.end_date,
    'stage', CASE WHEN per.id IS NOT NULL THEN public.tfai_year_stage(p_company, per) END));
END
$fn$;
CREATE FUNCTION public.tfai_held_papers(p_company uuid, p jsonb, r jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_held_year(p_company, p) || jsonb_build_object(
    'papers', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', x -> 'code', 'kind', x -> 'kind', 'title', x -> 'title', 'state', x -> 'state', 'output', x -> 'output')) ORDER BY n), '[]'::jsonb)
                 FROM jsonb_array_elements(r -> 'papers') WITH ORDINALITY q (x, n) WHERE x ->> 'state' IN ('NEEDED', 'ADDITIONAL')),
    'schedules', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', x -> 'code', 'title', x -> 'title', 'state', x -> 'state')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(r -> 'schedules') WITH ORDINALITY q (x, n)))
$fn$;

-- the letters of the CPA to the company, each in its newest written version, as text for the CPA's own mail program (R-142): the system sends nothing
CREATE FUNCTION public.tfai_letter_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  RETURN jsonb_strip_nulls(jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.year_name, 'period_from', per.start_date, 'period_end', per.end_date,
    'company', (SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company),
    'gmail', (SELECT k.gmail FROM public.tfai_client k WHERE k.company_id = p_company AND k.state = 'ACTIVE'),
    'letters', (SELECT coalesce(jsonb_agg(jsonb_build_object('output_id', o.id, 'code', o.report, 'title', o.spec -> 'title', 'version', o.version_no, 'written_at', o.closed_at, 'sheets', o.spec -> 'sheets', 'firm', o.spec #> '{head,firm}') ORDER BY k.n), '[]'::jsonb)
                  FROM public.tfai_paper_catalogue() k JOIN LATERAL (SELECT z.* FROM public.tfai_output z WHERE z.company_id = p_company AND z.period_id = per.id AND z.report = k.code AND z.state = 'WRITTEN' ORDER BY z.version_no DESC LIMIT 1) o ON o.spec ->> 'layout' = 'LETTER')));
END
$fn$;

CREATE FUNCTION public.tfai_area_banking_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_from date;
  v_to date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ?| ARRAY['fiscal_year', 'period_end'] THEN
    per := public.tfai_output_period(p_company, p);
    v_from := per.start_date; v_to := per.end_date;
  END IF;
  RETURN (
    WITH s AS MATERIALIZED (
      SELECT x.id, x.account_id, x.source_id, x.period_start, x.period_end, x.opening_minor, x.closing_minor, x.currency, public.tfai_statement_wait(p_company, x.id) AS wait, r.original_filename AS name, r.copy_file_id
        FROM public.tfai_statement x LEFT JOIN public.tfai_source_record r ON r.company_id = p_company AND r.id = x.source_id WHERE x.company_id = p_company),
    y AS (SELECT * FROM s WHERE s.period_start <= coalesce(v_to, 'infinity') AND s.period_end >= coalesce(v_from, '-infinity')),
    l AS (SELECT t.statement_id, count(*) AS lines, count(*) FILTER (WHERE t.confirmation_id IS NULL) AS waiting FROM public.tfai_line_confirm_rows(p_company, v_from, v_to, NULL, NULL) t GROUP BY 1),
    c AS (SELECT y.account_id, y.period_start AS f, y.period_end AS t FROM y),
    k AS (SELECT c.account_id, coalesce(max(c.t) OVER (PARTITION BY c.account_id ORDER BY c.f, c.t ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) + 1, v_from, c.f) AS f, c.f - 1 AS t FROM c
          UNION ALL SELECT c.account_id, max(c.t) + 1, least(coalesce(v_to, public.tfai_today()), public.tfai_today()) FROM c GROUP BY 1)
    SELECT jsonb_strip_nulls(jsonb_build_object('fiscal_year', CASE WHEN per.id IS NOT NULL THEN public.tfai_fiscal_year_no(per) END, 'from', v_from, 'to', v_to)) || jsonb_build_object('accounts', coalesce((SELECT jsonb_agg(
        jsonb_strip_nulls(jsonb_build_object('account_id', a.id, 'name', a.display_name, 'kind', a.kind, 'institution', a.institution, 'currency', a.currency, 'identifier', a.masked_identifier, 'status', a.status,
          'last', (SELECT jsonb_build_object('day', s.period_end, 'balance_minor', s.closing_minor) FROM s WHERE s.account_id = a.id AND s.wait IS NULL ORDER BY s.period_end DESC, s.id LIMIT 1)))
        || jsonb_build_object('statements', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('statement_id', y.id, 'source_id', y.source_id, 'file_id', y.copy_file_id, 'name', y.name, 'from', y.period_start, 'to', y.period_end,
              'opening_minor', y.opening_minor, 'closing_minor', y.closing_minor, 'lines', coalesce(l.lines, 0), 'waiting', nullif(l.waiting, 0), 'problem', y.wait)) ORDER BY y.period_start DESC, y.id), '[]'::jsonb) FROM y LEFT JOIN l ON l.statement_id = y.id WHERE y.account_id = a.id),
            'missing', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', k.f, 'to', k.t) ORDER BY k.f), '[]'::jsonb) FROM k WHERE k.account_id = a.id AND k.f <= k.t))
        ORDER BY lower(a.display_name), a.id) FROM public.tfai_account a WHERE a.company_id = p_company), '[]'::jsonb),
      -- files of the two folders that are not a statement of an account yet
      'files', (SELECT coalesce(jsonb_agg(f.x ORDER BY f.x ->> 'name'), '[]'::jsonb) FROM public.tfai_area_rows(p_company, ARRAY['BANKING', 'INVESTMENT'], per) f
                 WHERE NOT EXISTS (SELECT 1 FROM s WHERE s.source_id::text = f.x ->> 'source_id'))));
END
$fn$;

-- the papers of some folders: the processed copies, then what lies in the Inbox and was not taken over yet
CREATE FUNCTION public.tfai_area_rows(p_company uuid, p_kinds text[], per public.tfai_fiscal_period) RETURNS TABLE (x jsonb) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('source_id', q.id, 'file_id', q.copy_file_id, 'name', q.name, 'kind', q.kind, 'year', q.year, 'got', q.got::date, 'state', CASE WHEN r.id IS NULL THEN 'TO_READ' ELSE 'READ' END,
           'record_id', r.id, 'read_as', r.kind, 'day', public.tfai_source_document_date(p_company, q.id) ->> 'date',
           'registered', (SELECT d.document_type FROM public.tfai_reference_document d WHERE d.company_id = p_company AND d.source_id = q.id ORDER BY d.registered_at DESC, d.id LIMIT 1),
           'document', (SELECT jsonb_strip_nulls(jsonb_build_object('kind', d.kind, 'title', d.title, 'day', d.day, 'valid_to', d.valid_to, 'version_no', d.version_no)) FROM public.tfai_company_document d WHERE d.company_id = p_company AND d.source_id = q.id ORDER BY d.version_no DESC LIMIT 1)))
    FROM public.tfai_papers(p_company) q
    LEFT JOIN LATERAL (SELECT e.id, e.kind FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = q.id AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1) r ON true
   WHERE q.kind = ANY (p_kinds) AND (per.id IS NULL OR q.year IS NULL OR q.year = public.tfai_fiscal_year_no(per))
  UNION ALL
  SELECT jsonb_strip_nulls(jsonb_build_object('file_id', f.file_id, 'name', f.name, 'kind', h.h ->> 'kind', 'year', (h.h ->> 'year')::int, 'got', f.first_seen::date, 'state', CASE f.state WHEN 'ACCEPTED' THEN 'TAKING' ELSE f.state END, 'reason', f.reason, 'inbox', true))
    FROM public.tfai_inbox_file f CROSS JOIN LATERAL (SELECT public.tfai_folder_hint(f.folder) AS h) h
   WHERE f.company_id = p_company AND f.gone_at IS NULL AND h.h ->> 'kind' = ANY (p_kinds) AND f.state <> 'REMOVED' AND NOT public.tfai_inbox_receipt(p_company, f.file_id, f.revision)
     AND (per.id IS NULL OR h.h ->> 'year' IS NULL OR (h.h ->> 'year')::int = public.tfai_fiscal_year_no(per))
$fn$;

CREATE FUNCTION public.tfai_area_files_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_area text := coalesce(p ->> 'area', '');
  v_kinds text[];
  v jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kinds := CASE v_area WHEN 'CRA' THEN '{CRA_REPORT}' WHEN 'SLIPS' THEN '{TAX_SLIP}' WHEN 'COMPANY' THEN '{CORPORATION}' WHEN 'CPA' THEN '{CPA_REPORT,CRA_REPORT}' END::text[];
  IF v_kinds IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "area", "allowed": ["CRA", "SLIPS", "COMPANY", "CPA"]}'); END IF;
  IF p ?| ARRAY['fiscal_year', 'period_end'] THEN per := public.tfai_output_period(p_company, p); END IF;
  SELECT jsonb_build_object('area', v_area, 'today', public.tfai_today(), 'files', coalesce(jsonb_agg(f.x ORDER BY f.x ->> 'year' DESC NULLS LAST, coalesce(f.x ->> 'day', f.x ->> 'got') DESC, f.x ->> 'name'), '[]'::jsonb)) INTO v
    FROM (SELECT * FROM public.tfai_area_rows(p_company, v_kinds, per) LIMIT 1000) f;
  IF per.id IS NOT NULL THEN v := v || jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per)); END IF;
  IF v_area = 'SLIPS' THEN  -- what was entered from them, by calendar year, with the meaning of each box
    v := v || jsonb_build_object('slips', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('item_id', e.item_id, 'source_id', e.source_id, 'type', e.content ->> 'type', 'issuer', e.content ->> 'issuer', 'tax_year', (e.content ->> 'tax_year')::int, 'currency', e.content ->> 'currency',
        'file', s.original_filename, 'file_id', s.copy_file_id,
        'boxes', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('box', b.key, 'value', b.value, 'title', t.title, 'role', t.role)) ORDER BY b.key) FROM jsonb_each(CASE jsonb_typeof(e.content -> 'boxes') WHEN 'object' THEN e.content -> 'boxes' ELSE '{}'::jsonb END) b
                    LEFT JOIN public.tfai_register_boxes() t ON t.slip = e.content ->> 'type' AND t.box = b.key))) ORDER BY (e.content ->> 'tax_year')::int DESC, e.content ->> 'type', e.content ->> 'issuer', e.id), '[]'::jsonb)
      FROM public.tfai_register_entry e LEFT JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = e.source_id
     WHERE e.company_id = p_company AND e.kind = 'SLIP' AND e.state = 'ACTIVE' AND NOT EXISTS (SELECT 1 FROM public.tfai_register_entry n WHERE n.company_id = p_company AND n.item_id = e.item_id AND n.version_no > e.version_no)));
  END IF;
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_company_document_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_source uuid := public.tfai_uuid(p ->> 'source_id');
  v_kind text := coalesce(p ->> 'kind', '');
  v_day date := public.tfai_iso_date(p ->> 'day');
  v_to date := public.tfai_iso_date(p ->> 'valid_to');
  v_title text;
  v_name text;
  d public.tfai_company_document;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  v_title := public.tfai_note_text(p, 'title', 200, true);
  SELECT q.name INTO v_name FROM public.tfai_papers(p_company) q WHERE q.id = v_source AND q.kind = 'CORPORATION';
  IF v_name IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  IF v_kind NOT IN ('ARTICLES', 'REGISTRATION', 'BUSINESS_NUMBER', 'MINUTES', 'CONTRACT', 'INSURANCE', 'OTHER') THEN
    PERFORM public.tfai_refuse('E-INPUT', '{"field": "kind", "allowed": ["ARTICLES", "REGISTRATION", "BUSINESS_NUMBER", "MINUTES", "CONTRACT", "INSURANCE", "OTHER"]}');
  END IF;
  IF nullif(p ->> 'day', '') IS NOT NULL AND (v_day IS NULL OR v_day < date '1900-01-01' OR v_day > public.tfai_today() + 366) THEN PERFORM public.tfai_refuse('E-INPUT-DATE', '{"field": "day"}'); END IF;
  IF nullif(p ->> 'valid_to', '') IS NOT NULL AND (v_to IS NULL OR v_to < coalesce(v_day, date '1900-01-01') OR v_to > date '2200-12-31') THEN PERFORM public.tfai_refuse('E-INPUT-DATE', '{"field": "valid_to"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-company-document:' || p_company, 0));
  SELECT * INTO d FROM public.tfai_company_document x WHERE x.company_id = p_company AND x.source_id = v_source ORDER BY x.version_no DESC LIMIT 1;
  IF d.source_id IS NULL OR (d.kind, d.title, d.day, d.valid_to) IS DISTINCT FROM (v_kind, v_title, v_day, v_to) THEN
    INSERT INTO public.tfai_company_document (company_id, source_id, version_no, kind, title, day, valid_to, set_by_id, set_at) VALUES (p_company, v_source, coalesce(d.version_no, 0) + 1, v_kind, v_title, v_day, v_to, p_user, public.tfai_clock()) RETURNING * INTO d;
    PERFORM public.tfai_audit(p_company, p_user, 'COMPANY_DOCUMENT_SET', 'source:' || v_source, jsonb_build_object('name', v_name, 'kind', v_kind));
  END IF;
  RETURN jsonb_build_object('source_id', v_source, 'name', v_name, 'kind', d.kind, 'version_no', d.version_no);
END
$fn$;

-- R-144: the companies of a person who keeps books, in the order of the next year-end, each with what is missing, what waits, the oldest year that is still open, the next date of the CRA and the AI cost of the month
CREATE FUNCTION public.tfai_work_overview_do(p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_today date := public.tfai_today();
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  RETURN jsonb_build_object('today', v_today, 'companies', (
    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('company_id', c.id, 'code', public.tfai_company_code(c.id), 'legal_name', c.legal_name, 'role', m.role, 'next_end', ye.day,
             'open_year', CASE WHEN oy.id IS NOT NULL THEN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(oy), 'year_name', oy.year_name, 'end', oy.end_date, 'stage', oy_stage.s) END,
             'missing', nullif(w.missing, 0), 'inbox', nullif(w.inbox, 0), 'exceptions', nullif(w.exceptions, 0), 'letters', nullif(w.letters, 0), 'questions', nullif(w.questions, 0), 'answered', nullif(w.answered, 0), 'asked', nullif(w.asked, 0), 'unread', nullif(public.tfai_message_unread(c.id, p_user), 0),
             'cra', CASE WHEN d.due IS NOT NULL THEN jsonb_build_object('rule', d.rule, 'from', d.f, 'to', d.t, 'due', d.due, 'days', d.due - v_today) END,
             'ai', (SELECT sum(coalesce(k.spent, k.reserved))::bigint FROM public.tfai_ai_call k WHERE k.of_company = c.id AND k.payer_id = p_user AND k.month = public.tfai_ai_month())))
             ORDER BY ye.day NULLS LAST, lower(c.legal_name), c.id), '[]'::jsonb)
      FROM public.tfai_membership m JOIN public.tfai_company c ON c.id = m.company_id AND c.workspace_state = 'ACTIVE' AND c.archived_at IS NULL
      -- the day on which the present fiscal year ends; without an entered present year, the last one carried forward
      LEFT JOIN LATERAL (SELECT CASE WHEN f.end_date >= v_today THEN f.end_date ELSE (f.end_date + make_interval(years => ceil((v_today - f.end_date) / 365.25)::int))::date END AS day
                           FROM public.tfai_fiscal_period f WHERE f.company_id = c.id AND f.status <> 'WITHDRAWN' ORDER BY f.end_date < v_today, abs(f.end_date - v_today), f.id LIMIT 1) ye ON true
      -- the oldest year that is over and neither filed nor closed
      LEFT JOIN LATERAL (SELECT f.* FROM public.tfai_fiscal_period f WHERE f.company_id = c.id AND f.status <> 'WITHDRAWN' AND f.end_date < v_today AND public.tfai_year_stage(c.id, f) NOT IN ('FILED', 'CLOSED') ORDER BY f.end_date LIMIT 1) oy ON true
      LEFT JOIN LATERAL (SELECT public.tfai_year_stage(c.id, f) AS s FROM public.tfai_fiscal_period f WHERE f.company_id = c.id AND f.id = oy.id) oy_stage ON true
      CROSS JOIN LATERAL (SELECT
          (SELECT count(*) FROM public.tfai_fiscal_period f CROSS JOIN LATERAL jsonb_array_elements(public.tfai_expected_slots(c.id, f.id)) z (x)
            WHERE f.company_id = c.id AND f.status NOT IN ('WITHDRAWN', 'FINALIZED') AND f.start_date <= v_today AND public.tfai_year_locked(c.id, f.end_date) IS NULL
              AND z.x ->> 'kind' = 'STATEMENT' AND z.x ->> 'state' = 'MISSING' AND (z.x ->> 'slot_end')::date < v_today) AS missing,
          (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = c.id AND f.gone_at IS NULL AND f.state = 'WAITING') AS inbox,
          (SELECT count(*) FROM public.tfai_exception e WHERE e.company_id = c.id AND e.status = 'OPEN') AS exceptions,
          -- the letters of tfai_cra_letters(), without the check of the one company of a call: this answer is about all of them
          (SELECT count(*) FROM public.tfai_source_record s LEFT JOIN LATERAL (SELECT public.tfai_folder_hint(public.tfai_item_folder(c.id, i.file_id, i.folder)) ->> 'kind' AS kind FROM public.tfai_intake_item i
                                                                                WHERE i.company_id = c.id AND i.source_id = s.id AND i.folder <> '' ORDER BY i.updated_at DESC, i.request_id LIMIT 1) h ON true
            WHERE s.company_id = c.id AND s.integrity_state = 'VERIFIED'
              AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record n WHERE n.company_id = c.id AND n.related_source_id = s.id AND n.identity_state = 'CHANGED' AND n.integrity_state = 'VERIFIED')
              AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation d WHERE d.company_id = c.id AND d.source_id = s.id)
              AND NOT EXISTS (SELECT 1 FROM public.tfai_cra_notice n WHERE n.company_id = c.id AND n.source_id = s.id AND n.state = 'ACTIVE')
              AND (coalesce(h.kind, public.tfai_folder_hint(public.tfai_store_source_folder(c.id, s.id)) ->> 'kind') = 'CRA_REPORT' OR (SELECT e.kind FROM public.tfai_extraction_record e WHERE e.company_id = c.id AND e.source_id = s.id AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1) IN ('CRA_LETTER', 'ASSESSMENT_NOTICE'))) AS letters,
          (SELECT count(*) FROM public.tfai_message q WHERE q.company_id = c.id AND q.kind = 'QUESTION' AND NOT EXISTS (SELECT 1 FROM public.tfai_message a WHERE a.company_id = c.id AND a.answer_to = q.id AND a.state = 'SENT')) AS questions,
          (SELECT count(*) FROM public.tfai_client_todo t WHERE t.company_id = c.id AND t.state = 'ANSWERED') AS answered,
          (SELECT count(*) FROM public.tfai_client_todo t WHERE t.company_id = c.id AND t.state IN ('OPEN', 'POSTPONED')) AS asked) w
      LEFT JOIN LATERAL (SELECT q.* FROM (SELECT x.rule_id AS rule, x.from_date AS f, x.to_date AS t, x.due FROM public.tfai_deadline x WHERE x.company_id = c.id AND x.state = 'OPEN' AND x.due IS NOT NULL
                                          UNION ALL SELECT 'REMITTANCE', r.period_from, r.period_to, r.due FROM public.tfai_calendar_remittances(c.id) r) q ORDER BY q.due, q.rule LIMIT 1) d ON true
     WHERE m.user_id = p_user AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'CPA')));
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
