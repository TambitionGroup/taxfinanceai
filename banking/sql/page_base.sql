-- TFAI-DEC-NEXT-002, step 3 of the next version (TFAI-NVR-002: R-033, R-034, R-035, R-043, R-103 and the speed of the pages): what a page needs from the database.
--   one request            tfai_web_page answers everything a page shows in one request: a loop over the calls that a page made one by one until now, so that every call passes the same gates as before
--                          (session, membership, role, parameters, audit). It chooses the company and the fiscal year in the same request.
--   the year switch        "All" or one fiscal year, by its identity; each year says how much waits in it, also in years that are not shown. A client has the switch too.
--   automatic reload       a page that waits for a report asks again by itself; for a client this is not use of the system, and it ends 15 minutes after the last thing the client did.
--   the original           every answer that names a source brings the stored original with it.
--   reasons                a change names its reason from a short list; the change of a file of a year whose return is filed needs one, and the answer shows the filed lines that differ from today's figures.
-- The functions stand here; those that were there before are changed in page_out.sql. Executed by tfai_migrator; functions owned by tfai_svc. Schema head 65.

ALTER TABLE public.tfai_client_use ADD COLUMN counted_txid bigint;  -- the page that has been counted, or that asked again by itself: its other calls count nothing

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. the years of the switch
-- without a choice a page shows the present fiscal year, else the newest
CREATE FUNCTION public.tfai_year_present(p_company uuid) RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' ORDER BY public.tfai_today() BETWEEN f.start_date AND f.end_date DESC, f.end_date DESC LIMIT 1
$fn$;

-- what waits in each fiscal year; what belongs to no year (a file outside a year folder, a question without a day) stands on Home and is not counted here
CREATE FUNCTION public.tfai_year_waiting(p_company uuid, p_client boolean) RETURNS TABLE (period_id uuid, waiting bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH per AS (SELECT f.id, f.start_date, f.end_date, public.tfai_fiscal_year_no(f) AS no, row_number() OVER (PARTITION BY public.tfai_fiscal_year_no(f) ORDER BY f.start_date) AS nth
                 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'),
  todo AS (SELECT t.kind, t.ref FROM public.tfai_client_todo t WHERE p_client AND t.company_id = p_company AND t.state = 'OPEN' AND t.ref <> ''),
  by_day (day) AS (
    SELECT public.tfai_iso_date(public.tfai_exception_span(p_company, e) ->> 'to') FROM public.tfai_exception e
     WHERE NOT p_client AND e.company_id = p_company AND e.status = 'OPEN' AND NOT EXISTS (SELECT 1 FROM public.tfai_exception_disposition d WHERE d.company_id = p_company AND d.exception_id = e.id)
    UNION ALL SELECT public.tfai_iso_date(public.tfai_source_document_date(p_company, r.source_id) ->> 'date') FROM public.tfai_extraction_record r  -- a reading that waits for its confirmation
     WHERE NOT p_client AND r.company_id = p_company AND r.state = 'ACTIVE' AND EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED')
           AND NOT public.tfai_value_usable(v.id))
    UNION ALL SELECT a.valid_to FROM public.tfai_office_area a WHERE NOT p_client AND a.company_id = p_company AND a.state = 'WAITING'
    UNION ALL SELECT public.tfai_iso_date(d.input ->> 'period_end') FROM public.tfai_user_decision d WHERE NOT p_client AND d.company_id = p_company AND d.state = 'PENDING' AND d.input ? 'period_end'
    UNION ALL SELECT public.tfai_iso_date(public.tfai_source_document_date(p_company, public.tfai_uuid(t.ref)) ->> 'date') FROM todo t WHERE t.kind = 'INVOICE'
    UNION ALL SELECT public.tfai_iso_date(t.ref) FROM todo t WHERE t.kind = 'OFFICE'),
  by_no (no) AS (
    SELECT (public.tfai_folder_hint(f.folder) ->> 'year')::int FROM public.tfai_inbox_file f WHERE NOT p_client AND f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING'
    UNION ALL SELECT (d.input ->> 'fiscal_year')::int FROM public.tfai_user_decision d WHERE NOT p_client AND d.company_id = p_company AND d.state = 'PENDING' AND NOT d.input ? 'period_end' AND d.input ->> 'fiscal_year' ~ '^[0-9]{4}$'
    UNION ALL SELECT (public.tfai_folder_hint(f.folder) ->> 'year')::int FROM todo t JOIN public.tfai_inbox_file f ON f.company_id = p_company AND f.file_id = t.ref WHERE t.kind = 'INBOX'),
  runs AS (SELECT DISTINCT ON (i.side, i.period_id) i.period_id, (i.result #>> '{counts,problems}')::bigint AS n FROM public.tfai_invoice_run i WHERE NOT p_client AND i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC),
  q (id, n) AS (
    SELECT per.id, 1 FROM by_day JOIN per ON by_day.day BETWEEN per.start_date AND per.end_date
    UNION ALL SELECT per.id, 1 FROM by_no JOIN per ON per.no = by_no.no AND per.nth = 1
    UNION ALL SELECT per.id, runs.n FROM runs JOIN per ON per.id = runs.period_id WHERE runs.n > 0
    UNION ALL SELECT per.id, 1 FROM per CROSS JOIN LATERAL jsonb_array_elements(public.tfai_expected_slots(p_company, per.id)) s  -- a paper that should be there by now
     WHERE public.tfai_year_locked(p_company, per.end_date) IS NULL AND s ->> 'state' = 'MISSING' AND (s ->> 'slot_end')::date < public.tfai_today())
  SELECT q.id, sum(q.n)::bigint FROM q GROUP BY 1
$fn$;

-- one fiscal year of the Home page: which papers of each account and each kind are there and which are missing
CREATE FUNCTION public.tfai_overview_year(p_company uuid, f public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('period_id', f.id, 'start', f.start_date, 'end', f.end_date, 'name', f.year_name, 'status', f.status,
      'rows', coalesce((SELECT jsonb_agg(jsonb_build_object('kind', g.kind, 'account_id', g.account_id, 'name', g.name,
                                                            'slots', g.slots) ORDER BY g.kind <> 'STATEMENT', g.name, g.kind)
        FROM (SELECT s ->> 'kind' AS kind, s ->> 'account_id' AS account_id,
                     (SELECT a.display_name FROM public.tfai_account a WHERE a.company_id = p_company
                        AND a.id = public.tfai_uuid(s ->> 'account_id')) AS name,
                     jsonb_agg(jsonb_build_object('start', s ->> 'slot_start', 'end', s ->> 'slot_end', 'state',
                       CASE WHEN s ->> 'state' = 'MISSING' AND (s ->> 'slot_end')::date >= public.tfai_today() THEN 'NOT_DUE'
                            ELSE s ->> 'state' END) ORDER BY s ->> 'slot_start') AS slots
                FROM jsonb_array_elements(public.tfai_expected_slots(p_company, f.id)) s
               GROUP BY 1, 2, 3) g), '[]'::jsonb))
$fn$;

CREATE FUNCTION public.tfai_worklist_year_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN public.tfai_overview_year(p_company, public.tfai_output_period(p_company, p));
END
$fn$;

-- ---------------------------------------------------------------------------- 2. the original of a record
CREATE FUNCTION public.tfai_originals(p_company uuid, p_answer jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_object_agg(s.id, jsonb_build_object('file_id', s.copy_file_id, 'name', s.original_filename)), '{}'::jsonb) FROM public.tfai_source_record s
   WHERE s.company_id = p_company AND s.copy_file_id IS NOT NULL AND s.id IN (SELECT public.tfai_uuid(x #>> '{}') FROM jsonb_path_query(p_answer, 'strict $.**.source_id', '{}', true) x WHERE jsonb_typeof(x) = 'string')
$fn$;

-- What a proposed decision acts on, in words: the files, documents, bank lines, open items and records that its input names by an
-- identifier (each with its source, so that the original opens). Of a list of files the first 200 are named.
CREATE FUNCTION public.tfai_decision_about(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH u AS (SELECT DISTINCT public.tfai_uuid(x #>> '{}') AS id FROM jsonb_path_query(p, 'strict $.**', '{}', true) x WHERE jsonb_typeof(x) = 'string' AND length(x #>> '{}') = 36),
  f AS (SELECT z.name, z.folder FROM public.tfai_inbox_file z WHERE z.company_id = p_company
           AND z.file_id IN (SELECT e ->> 'file_id' FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p -> 'files') = 'array' THEN p -> 'files' ELSE '[]'::jsonb END) e) ORDER BY z.folder, z.name LIMIT 200),
  a (n, o, v) AS (
    SELECT 1, f.folder || '/' || f.name, jsonb_build_object('file', f.name, 'folder', nullif(f.folder, '')) FROM f
    UNION ALL
    SELECT 2, s.original_filename, jsonb_build_object('document', s.original_filename, 'source_id', s.id) FROM u JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = u.id
    UNION ALL
    SELECT 3, l.posted_on::text || lpad(l.line_no::text, 6, '0'), jsonb_build_object('account', c.display_name, 'date', l.posted_on, 'description', l.description, 'amount_minor', CASE l.effect WHEN 'DECREASE' THEN - l.amount_minor ELSE l.amount_minor END, 'currency', l.currency, 'source_id', l.source_id)
      FROM u JOIN public.tfai_txn_line l ON l.company_id = p_company AND l.id = u.id JOIN public.tfai_account c ON c.company_id = p_company AND c.id = l.account_id
    UNION ALL
    SELECT 4, i.item_no::text, jsonb_build_object('bank_amount_minor', i.bank_minor, 'ledger_amount_minor', i.ledger_minor, 'difference_minor', i.difference_minor, 'currency', i.currency, 'lines',
             (SELECT jsonb_agg(jsonb_build_object('date', m.on_date, 'description', coalesce(l.description, g.memo), 'amount_minor', m.signed_minor, 'currency', i.currency) ORDER BY m.side, m.on_date, m.member_id) FROM public.tfai_recon_member m
                LEFT JOIN public.tfai_txn_line l ON m.side = 'BANK' AND l.company_id = p_company AND l.id = m.member_id LEFT JOIN public.tfai_ledger_row g ON m.side = 'LEDGER' AND g.company_id = p_company AND g.id = m.member_id
               WHERE m.company_id = p_company AND m.item_id = i.id))
      FROM u JOIN public.tfai_recon_item i ON i.company_id = p_company AND i.id = u.id
    UNION ALL
    SELECT 5, t.period_start::text, jsonb_build_object('account', c.display_name, 'from', t.period_start, 'to', t.period_end, 'source_id', t.source_id)
      FROM u JOIN public.tfai_statement t ON t.company_id = p_company AND t.id = u.id JOIN public.tfai_account c ON c.company_id = p_company AND c.id = t.account_id
    UNION ALL
    SELECT 6, c.display_name, jsonb_build_object('account', c.display_name) FROM u JOIN public.tfai_account c ON c.company_id = p_company AND c.id = u.id
    UNION ALL
    SELECT 7, c.name, jsonb_build_object('ledger_account', c.name, 'gifi_code', c.gifi_code) FROM u JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = u.id
    UNION ALL
    SELECT 8, s.original_filename, jsonb_build_object('document', s.original_filename, 'source_id', s.id)
      FROM u JOIN (SELECT r.id, r.source_id FROM public.tfai_ledger_report r WHERE r.company_id = p_company UNION ALL SELECT q.id, q.source_id FROM public.tfai_ledger_snapshot q WHERE q.company_id = p_company
                   UNION ALL SELECT w.id, w.source_id FROM public.tfai_extraction_record w WHERE w.company_id = p_company) d ON d.id = u.id
      JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = d.source_id
    UNION ALL
    SELECT 9, d.entry_date::text, jsonb_build_object('date', d.entry_date, 'description', nullif(d.description, ''), 'amount_minor', d.amount_minor, 'currency', d.currency, 'source_id', d.source_id)
      FROM u JOIN public.tfai_cpa_adjustment d ON d.company_id = p_company AND d.id = u.id
    UNION ALL
    SELECT 10, g.name, jsonb_build_object('kind', g.kind, 'entry', g.name) FROM u CROSS JOIN LATERAL (SELECT z.kind, public.tfai_register_name(z.kind, z.content) AS name FROM public.tfai_register_entry z
       WHERE z.company_id = p_company AND z.item_id = u.id ORDER BY z.version_no DESC LIMIT 1) g
    UNION ALL
    SELECT 11, e.code, jsonb_build_object('employee', e.code || coalesce(' ' || (SELECT z.data ->> 'name' FROM public.tfai_employee_version z WHERE z.company_id = p_company AND z.employee_id = e.id ORDER BY z.version_no DESC LIMIT 1), ''))
      FROM public.tfai_employee e WHERE e.company_id = p_company AND (e.id IN (SELECT u.id FROM u) OR e.code = p ->> 'employee_code' OR e.id IN (SELECT t.employee_id FROM u JOIN public.tfai_timesheet t ON t.company_id = p_company AND t.id = u.id))
    UNION ALL
    SELECT 12, t.start_date::text, jsonb_build_object('from', t.start_date, 'to', t.end_date, 'pay_date', t.pay_date) FROM public.tfai_pay_period t
     WHERE t.company_id = p_company AND (t.id IN (SELECT u.id FROM u) OR t.id IN (SELECT q.period_id FROM u JOIN public.tfai_timesheet q ON q.company_id = p_company AND q.id = u.id))
    UNION ALL
    SELECT 13, t.id::text, jsonb_build_object('todo', t.title) FROM public.tfai_client_todo t WHERE t.company_id = p_company AND t.id::text = p ->> 'todo_id'
    UNION ALL
    SELECT 14, o.id::text, jsonb_build_object('from', o.valid_from, 'to', o.valid_to, 'business_area', o.business_area, 'total_area', o.total_area, 'unit', o.unit) FROM public.tfai_office_area o WHERE o.company_id = p_company AND o.id::text = p ->> 'area_id'
    UNION ALL
    SELECT 15, d.id::text, jsonb_build_object('deadline', public.tfai_calendar_title(d.rule_id, d.period_key, d.from_date, d.to_date), 'due', d.due) FROM public.tfai_deadline d WHERE d.company_id = p_company AND d.id::text = p ->> 'deadline_id')
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(b.v) ORDER BY b.n, b.o), '[]'::jsonb) FROM (SELECT min(a.n) AS n, min(a.o) AS o, a.v FROM a GROUP BY a.v) b
$fn$;

-- ---------------------------------------------------------------------------- 3. the reason of a change, and a year whose return is filed
CREATE FUNCTION public.tfai_change_reasons() RETURNS TABLE (n int, code text, words text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES (1, 'WRONG_ACCOUNT', 'Wrong account'), (2, 'WRONG_AMOUNT', 'Wrong amount'), (3, 'WRONG_DATE', 'Wrong date or year'), (4, 'WRONG_TEXT', 'Wrong name or description'), (5, 'RECORDED_TWICE', 'Recorded twice'),
         (6, 'LATE_DOCUMENT', 'A document arrived later'), (7, 'WRONG_DOCUMENT', 'Wrong or unreadable document'), (8, 'CPA_ENTRY', 'Entry of the CPA'), (9, 'CRA_NOTICE', 'Notice of the CRA'), (10, 'OTHER', 'Another reason')
$fn$;

-- reason_code from the list, reason in own words, or both; OTHER needs own words
CREATE FUNCTION public.tfai_change_reason(p jsonb, p_optional boolean DEFAULT false) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_words text := public.tfai_note_text(p, 'reason', 400, p_optional OR p ? 'reason_code');
  v_list text;
BEGIN
  IF NOT p ? 'reason_code' THEN RETURN v_words; END IF;
  SELECT r.words INTO v_list FROM public.tfai_change_reasons() r WHERE r.code = p ->> 'reason_code';
  IF v_list IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason_code', 'allowed', (SELECT jsonb_agg(r.code ORDER BY r.n) FROM public.tfai_change_reasons() r))); END IF;
  IF p ->> 'reason_code' = 'OTHER' THEN
    IF coalesce(length(v_words), 0) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3}'); END IF;
    RETURN v_words;
  END IF;
  RETURN left(concat_ws(': ', v_list, v_words), 400);
END
$fn$;

-- the lines of the filed return that differ from today's figures: "lines_recorded" false says that the lines of the return were not recorded yet
CREATE FUNCTION public.tfai_filed_differs(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_yes boolean := EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE e.content ->> 'year_end' = per.end_date::text AND e.content ->> 'basis' = 'FILED');
BEGIN
  RETURN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.year_name, 'period_end', per.end_date, 'lines_recorded', v_yes,
    'lines', CASE WHEN v_yes THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('form', q.form, 'line', q.code, 'label', q.label, 'stated', q.stated, 'calculated', q.calculated, 'difference', q.difference)), '[]'::jsonb)
                                     FROM public.tfai_tax_compare(p_company, per, public.tfai_tax_calc(p_company, per), 'FILED') q WHERE q.state = 'DIFFERENT') ELSE '[]'::jsonb END);
END
$fn$;

-- the return is filed and the year is not closed: work goes on with a reason
CREATE FUNCTION public.tfai_year_filed(p_company uuid, per public.tfai_fiscal_period) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_year_locked(p_company, per.end_date) IS NULL AND (public.tfai_year_state(p_company, per) = 'FINALIZED' OR public.tfai_year_lock_json(p_company, per) -> 'filed' <> 'null')
$fn$;

-- the same for the filed years among some days: what a change there puts beside its answer; an empty object when no return is filed
CREATE FUNCTION public.tfai_filed_of(p_company uuid, p_days date[]) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN count(*) = 0 THEN '{}'::jsonb ELSE jsonb_build_object('filed', jsonb_agg(public.tfai_filed_differs(p_company, f) ORDER BY f.start_date)) END FROM public.tfai_fiscal_period f
   WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND EXISTS (SELECT 1 FROM unnest(p_days) d WHERE d BETWEEN f.start_date AND f.end_date) AND public.tfai_year_filed(p_company, f)
$fn$;

-- a change in a filed year without a reason: the refusal names the year, the reasons to choose from and the filed lines that differ
CREATE FUNCTION public.tfai_reason_needed(p_filed jsonb) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_refuse('E-REASON-MISSING', jsonb_build_object('field', 'reason_code', 'year', p_filed #> '{filed,0,fiscal_year}', 'period_end', p_filed #> '{filed,0,period_end}',
    'allowed', (SELECT jsonb_agg(r.code ORDER BY r.n) FROM public.tfai_change_reasons() r), 'items', p_filed #> '{filed,0,lines}'));
END
$fn$;

-- the fiscal year that the folder of a file names
CREATE FUNCTION public.tfai_folder_period(p_company uuid, p_folder text) RETURNS public.tfai_fiscal_period
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT f FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND public.tfai_fiscal_year_no(f) = (public.tfai_folder_hint(p_folder) ->> 'year')::int ORDER BY f.start_date LIMIT 1
$fn$;

-- ---------------------------------------------------------------------------- 4. one request for a page
-- a page that asks again by itself: nothing is counted for a client, and it ends 15 minutes after the last call that was
CREATE FUNCTION public.tfai_page_auto(p_binding jsonb, p_token_sha256 text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb := public.tfai_web_session_get(p_binding, p_token_sha256);
BEGIN
  IF s -> 'ok' IS DISTINCT FROM 'true'::jsonb THEN RETURN s ->> 'code'; END IF;
  IF NOT public.tfai_is_client((s ->> 'user_id')::bigint) THEN RETURN NULL; END IF;
  UPDATE public.tfai_client_use u SET counted_txid = txid_current() FROM public.tfai_client c
   WHERE c.user_id = (s ->> 'user_id')::bigint AND u.company_id = c.company_id AND u.month = public.tfai_client_month() AND u.last_at > public.tfai_clock() - interval '15 minutes';
  RETURN CASE WHEN FOUND THEN NULL ELSE 'E-PAGE-IDLE' END;
END
$fn$;

-- the company that Home shows first: the one whose settings are furthest, then by name
CREATE FUNCTION public.tfai_page_company(p_user bigint) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  RETURN (SELECT c.id FROM public.tfai_company c JOIN public.tfai_membership m ON m.company_id = c.id AND m.user_id = p_user AND m.status = 'ACTIVE'
           WHERE c.archived_at IS NULL ORDER BY coalesce((SELECT max(s.version_no) FROM public.tfai_settings_version s WHERE s.company_id = c.id AND s.state = 'ACCEPTED'), 0) DESC, c.legal_name, c.id LIMIT 1);
END
$fn$;

-- p: company, or_first (Home without a company: the first one), year (the name of a year, "all" or nothing), archived, auto, reads [{name, tool, input, year, ref}].
--   year   how a read takes the chosen year. FY: fiscal_year and period_end; LIST: the same, but nothing when "All" is chosen; END: period_end; PAY: year and period_end; FOLDER: the number of the year folder, nothing for "All"
--   ref    {parameter: [name of an earlier read, path into its answer...]}: a read whose value is not there is left out
CREATE FUNCTION public.tfai_web_page(p_binding jsonb, p_token_sha256 text, p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
  v_companies jsonb;
  v_account jsonb;
  v_company jsonb;
  v_home text;
  v_years jsonb := '[]'::jsonb;
  v_year jsonb;
  v_pick text := p ->> 'year';
  v_all boolean;
  v_client boolean;
  v_code text;
  r jsonb;
  v_in jsonb;
  k text;
  v_ref jsonb;
  t public.tfai_tool;
  v_done jsonb := '{}'::jsonb;
  v_out jsonb := '[]'::jsonb;
BEGIN
  IF jsonb_typeof(p -> 'reads') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'reads') > 24 THEN RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT', 'field', 'reads'); END IF;
  IF p -> 'auto' = 'true'::jsonb THEN
    v_code := public.tfai_page_auto(p_binding, p_token_sha256);
    IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  END IF;
  v := public.tfai_web_call(p_binding, p_token_sha256, 'company_list', CASE WHEN p -> 'archived' = 'true'::jsonb THEN '{"include_archived": "true"}' ELSE '{}' END::jsonb);
  IF v -> 'ok' IS DISTINCT FROM 'true'::jsonb THEN RETURN v; END IF;
  v_companies := v -> 'companies';
  v_account := v - '{ok,companies}'::text[];  -- what this account may do in this installation
  v_client := public.tfai_is_client(public.tfai_ctx_user_id());
  SELECT c INTO v_company FROM jsonb_array_elements(v_companies) c WHERE c ->> 'company_id' = p ->> 'company'
     AND NOT (p -> 'or_first' IS NOT DISTINCT FROM 'true'::jsonb AND c -> 'archived' IS NOT DISTINCT FROM 'true'::jsonb);  -- Home shows a company at work
  IF v_company IS NULL AND p -> 'or_first' = 'true'::jsonb THEN
    v_home := public.tfai_page_company(public.tfai_ctx_user_id());  -- on its own: inside the condition it could run before this call is seen as verified
    SELECT c INTO v_company FROM jsonb_array_elements(v_companies) c WHERE c ->> 'company_id' = v_home;
  END IF;
  IF v_company IS NOT NULL THEN
    v := public.tfai_web_call(p_binding, p_token_sha256, 'fiscal_period_list', jsonb_build_object('company_id', v_company -> 'company_id', 'waiting', true));
    IF v -> 'ok' IS DISTINCT FROM 'true'::jsonb THEN RETURN v; END IF;
    v_years := v -> 'periods';
    v_pick := coalesce(v_pick, p -> 'years' ->> (v_company ->> 'company_id'));  -- the year named in the address, else the one this browser kept for this company
    SELECT y INTO v_year FROM jsonb_array_elements(v_years) y WHERE y ->> 'name' = v_pick;
    IF v_year IS NULL THEN SELECT y INTO v_year FROM jsonb_array_elements(v_years) y WHERE y -> 'present' = 'true'::jsonb; END IF;
  END IF;
  v_all := coalesce(v_pick, '') = 'all';
  -- a page of a company that is not the user's: nothing of it is asked below, and the page offers the user's own companies
  FOR r IN SELECT z FROM jsonb_array_elements(p -> 'reads') WITH ORDINALITY q (z, i) ORDER BY i LOOP
    SELECT * INTO t FROM public.tfai_tool x WHERE x.name = r ->> 'tool';
    -- a page only reads; to read a task may also stop one whose time has run out (WP-07)
    IF t.name IS NULL OR NOT (t.read_only OR t.name = 'task_get') THEN RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT', 'field', 'reads'); END IF;
    v_in := coalesce(r -> 'input', '{}'::jsonb);
    CONTINUE WHEN t.needs_company AND v_company IS NULL;
    IF t.needs_company THEN v_in := v_in || jsonb_build_object('company_id', v_company -> 'company_id'); END IF;
    IF v_year IS NOT NULL THEN
      v_in := v_in || CASE WHEN r ->> 'year' = 'FY' OR (r ->> 'year' = 'LIST' AND NOT v_all) THEN jsonb_build_object('fiscal_year', v_year -> 'year', 'period_end', v_year -> 'end')
                           WHEN r ->> 'year' = 'END' THEN jsonb_build_object('period_end', v_year -> 'end') WHEN r ->> 'year' = 'PAY' THEN jsonb_build_object('year', v_year -> 'year', 'period_end', v_year -> 'end')
                           WHEN r ->> 'year' = 'FOLDER' AND NOT v_all THEN jsonb_build_object('year', v_year ->> 'year') ELSE '{}'::jsonb END;
    END IF;
    v_code := NULL;
    FOR k, v_ref IN SELECT e.key, e.value FROM jsonb_each(coalesce(r -> 'ref', '{}'::jsonb)) e LOOP
      v_ref := v_done #> ARRAY(SELECT jsonb_array_elements_text(v_ref));
      IF coalesce(v_ref, 'null'::jsonb) = 'null'::jsonb THEN v_code := 'SKIP'; ELSE v_in := v_in || jsonb_build_object(k, v_ref); END IF;
    END LOOP;
    CONTINUE WHEN v_code IS NOT NULL;
    -- what a client may not read is not even tried: the page shows it grey, and nobody did anything that belongs in the log
    v := CASE WHEN v_client AND t.client_use = 'NO' THEN '{"ok": false, "code": "E-AUTH-ROLE"}'::jsonb ELSE public.tfai_web_call(p_binding, p_token_sha256, t.name, v_in) END;
    IF v ->> 'code' IN ('E-WEB-SESSION', 'E-CLIENT-LIMIT', 'E-BINDING-MISMATCH') THEN RETURN v; END IF;
    v_done := v_done || jsonb_build_object(r ->> 'name', v);
    v_out := v_out || jsonb_build_array(jsonb_build_object('name', r ->> 'name', 'tool', t.name, 'input', v_in, 'result', v));
  END LOOP;
  RETURN jsonb_strip_nulls(jsonb_build_object('ok', true, 'company', v_company, 'year', v_year)) || jsonb_build_object('companies', v_companies, 'account', v_account, 'client', v_client, 'years', v_years, 'all', v_all, 'results', v_out);
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
