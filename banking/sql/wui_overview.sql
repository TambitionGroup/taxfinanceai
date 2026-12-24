-- Corrections of the walkthrough as the user (usage issues UL-027 to UL-044; FSD 1.0 Part B FU-11, FU-16, FU-17, FU-21):
-- the Home page and the AI get one overview of a company (documents, months received and missing, accounts, night
-- backup); the Ontario checklist takes the fiscal year and the tax facts the user confirmed in the settings; the first
-- statement of an account is compared with the opening balance entered in the settings; the count of completed
-- reconciliations; names of documents beside their identifiers. Functions only; no data changes.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- What a document, statement or year is called, for a list a person reads
CREATE FUNCTION public.tfai_subject_label(p_company uuid, p_type text, p_id uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_type
    WHEN 'SOURCE' THEN (SELECT s.original_filename::text FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_id)
    WHEN 'STATEMENT' THEN (SELECT a.display_name || ', ' || st.period_start || ' to ' || st.period_end
                             FROM public.tfai_statement st JOIN public.tfai_account a ON a.company_id = st.company_id AND a.id = st.account_id
                            WHERE st.company_id = p_company AND st.id = p_id)
    WHEN 'FISCAL_PERIOD' THEN (SELECT 'Year to ' || f.end_date FROM public.tfai_fiscal_period f
                                WHERE f.company_id = p_company AND f.id = p_id) END
$fn$;

-- One company on one screen: documents, the two latest fiscal years by month, accounts, the last night backup
CREATE FUNCTION public.tfai_worklist_overview(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_docs jsonb;
  v_years jsonb := '[]'::jsonb;
  v_sets jsonb;
  f record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  WITH d AS (
    SELECT s.id, s.original_filename AS name, s.uploaded_at, s.kind::text AS source_kind, r.kind AS read_kind,
           CASE WHEN r.id IS NOT NULL THEN CASE WHEN EXISTS (SELECT 1 FROM public.tfai_extracted_value v
                       WHERE v.company_id = r.company_id AND v.record_id = r.id AND v.present
                         AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id))
                  THEN 'TO_CONFIRM' ELSE 'READ' END
                WHEN EXISTS (SELECT 1 FROM public.tfai_statement x WHERE x.company_id = s.company_id AND x.source_id = s.id)
                  OR EXISTS (SELECT 1 FROM public.tfai_ledger_report x WHERE x.company_id = s.company_id AND x.source_id = s.id)
                  OR EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot x WHERE x.company_id = s.company_id AND x.source_id = s.id)
                  OR EXISTS (SELECT 1 FROM public.tfai_supplier_document x WHERE x.company_id = s.company_id AND x.source_id = s.id)
                  OR EXISTS (SELECT 1 FROM public.tfai_reference_document x WHERE x.company_id = s.company_id AND x.source_id = s.id)
                  THEN 'READ' ELSE 'NOT_READ' END AS state
      FROM public.tfai_source_record s
      LEFT JOIN LATERAL (SELECT * FROM public.tfai_extraction_record e WHERE e.company_id = s.company_id AND e.source_id = s.id
                            AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1) r ON true
     WHERE s.company_id = p_company AND s.integrity_state <> 'REJECTED')
  SELECT jsonb_build_object('received', count(*), 'unread', count(*) FILTER (WHERE d.state = 'NOT_READ'),
           'latest', coalesce((SELECT jsonb_agg(jsonb_build_object('source_id', q.id, 'name', q.name,
                                 'kind', coalesce(q.read_kind, q.source_kind), 'state', q.state, 'received_at', q.uploaded_at)
                                 ORDER BY q.uploaded_at DESC, q.id)
                                 FROM (SELECT * FROM d ORDER BY uploaded_at DESC, id LIMIT 8) q), '[]'::jsonb))
    INTO v_docs FROM d;
  FOR f IN SELECT * FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN'
            ORDER BY x.end_date DESC LIMIT 2 LOOP
    v_years := v_years || jsonb_build_object('period_id', f.id, 'start', f.start_date, 'end', f.end_date, 'status', f.status,
      'rows', coalesce((SELECT jsonb_agg(jsonb_build_object('kind', g.kind, 'account_id', g.account_id, 'name', g.name,
                                                            'slots', g.slots) ORDER BY g.kind <> 'STATEMENT', g.name, g.kind)
        FROM (SELECT s ->> 'kind' AS kind, s ->> 'account_id' AS account_id,
                     (SELECT a.display_name FROM public.tfai_account a WHERE a.company_id = p_company
                        AND a.id = public.tfai_uuid(s ->> 'account_id')) AS name,
                     jsonb_agg(jsonb_build_object('start', s ->> 'slot_start', 'end', s ->> 'slot_end', 'state',
                       CASE WHEN s ->> 'state' = 'MISSING' AND (s ->> 'slot_end')::date >= public.tfai_today() THEN 'NOT_DUE'
                            ELSE s ->> 'state' END) ORDER BY s ->> 'slot_start') AS slots
                FROM jsonb_array_elements(public.tfai_expected_slots(p_company, f.id)) s
               GROUP BY 1, 2, 3) g), '[]'::jsonb));
  END LOOP;
  SELECT jsonb_strip_nulls(jsonb_build_object('state', x ->> 'state', 'completed_at', x ->> 'completed_at',
                                              'released_at', x ->> 'released_at')) INTO v_sets
    FROM jsonb_array_elements(tfai_bk.status_sets()) WITH ORDINALITY q(x, o)
   WHERE x ->> 'completed_at' IS NOT NULL AND x ->> 'state' IN ('COMPLETE', 'RELEASED') ORDER BY o LIMIT 1;
  RETURN jsonb_build_object('documents', v_docs, 'years', v_years,
    'accounts', coalesce((SELECT jsonb_agg(jsonb_build_object('account_id', a.id, 'name', a.display_name, 'currency', a.currency,
                            'last_statement', st.period_end, 'closing_minor', st.closing_minor) ORDER BY a.created_at, a.id)
                            FROM public.tfai_account a
                            LEFT JOIN LATERAL (SELECT x.period_end, x.closing_minor FROM public.tfai_statement x
                                                WHERE x.company_id = a.company_id AND x.account_id = a.id
                                                ORDER BY x.period_end DESC, x.imported_at DESC LIMIT 1) st ON true
                           WHERE a.company_id = p_company AND a.status = 'ACTIVE'), '[]'::jsonb),
    'night_backup', v_sets);
END
$fn$;
-- The fiscal year of a tax year and the tax facts, as the user confirmed them in the settings
CREATE FUNCTION public.tfai_checklist_basis(p_company uuid, p_year integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t jsonb := coalesce((public.tfai_settings_accepted(p_company)).content -> 'tax', '{}'::jsonb);
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN jsonb_build_object(
    'facts', jsonb_strip_nulls(jsonb_build_object('ccpc_status', t -> 'F-030', 'hst_registered', t -> 'F-036')),
    'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f
               WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'),
    'period', (SELECT jsonb_build_object('start', f.start_date, 'end', f.end_date) FROM public.tfai_fiscal_period f
                WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date) = p_year
                ORDER BY f.end_date DESC LIMIT 1));
END
$fn$;
-- How many account months of the year are reconciled
CREATE FUNCTION public.tfai_reconciled_months(p_company uuid, p_slots jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('complete', count(*) FILTER (WHERE m.s ->> 'state' = 'COMPLETE'), 'expected', count(*))
    FROM (SELECT public.tfai_recon_month_state(p_company, q.a, q.d) AS s
            FROM (SELECT DISTINCT public.tfai_uuid(x ->> 'account_id') AS a, d::date AS d
                    FROM jsonb_array_elements(p_slots) x,
                         generate_series(date_trunc('month', (x ->> 'slot_start')::date), (x ->> 'slot_end')::date, interval '1 month') d
                   WHERE x ->> 'kind' = 'STATEMENT') q) m
$fn$;
REVOKE ALL ON FUNCTION public.tfai_subject_label(uuid, text, uuid), public.tfai_worklist_overview(uuid),
  public.tfai_checklist_basis(uuid, integer), public.tfai_reconciled_months(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_subject_label(uuid, text, uuid), public.tfai_worklist_overview(uuid),
  public.tfai_checklist_basis(uuid, integer) TO tfai_app;


CREATE FUNCTION public.tfai_missing_periods(p_company uuid, p_account uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('from', s ->> 'slot_start', 'to', s ->> 'slot_end') ORDER BY s ->> 'slot_start'),
                          '[]'::jsonb)
            FROM public.tfai_fiscal_period f, jsonb_array_elements(public.tfai_expected_slots(p_company, f.id)) s
           WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND s ->> 'kind' = 'STATEMENT'
             AND public.tfai_uuid(s ->> 'account_id') = p_account AND s ->> 'state' = 'MISSING'
             AND (s ->> 'slot_end')::date < public.tfai_today());
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_missing_periods(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_missing_periods(uuid, uuid) TO tfai_app;

-- the changed lines of existing functions, each by an exact anchor
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'decision_list', 'decision_confirm', 'decision_decline') THEN$a$,
$a$'decision_list', 'decision_confirm', 'decision_decline',
                                  'worklist') THEN  -- the Home page: UL-031
   $a$],
    ['public.tfai_tool_worklist(jsonb)',
$a$    || jsonb_build_object('settings', ($a$,
$a$    || jsonb_build_object('overview', public.tfai_worklist_overview(public.tfai_ctx_company_id()))  -- UL-031
    || jsonb_build_object('settings', ($a$],
    ['public.tfai_r0_worklist(jsonb)',
$a$    SELECT jsonb_build_object(
      'covered',$a$,
$a$    SELECT jsonb_build_object(
      'basis', 'OPERATOR_ATTESTATION',  -- the night backup is in overview.night_backup: UL-034
      'covered',$a$],
    ['public.tfai_r0_checklist_ontario(jsonb)',
$a$  v_all_missing text[] := '{}';
BEGIN
$a$,
$a$  v_all_missing text[] := '{}';
  v_basis jsonb := public.tfai_checklist_basis(public.tfai_ctx_company_id(), CASE WHEN p->>'tax_year' ~ '^[0-9]{4}$' THEN (p->>'tax_year')::int END);  -- UL-027, UL-028
BEGIN
$a$],
    ['public.tfai_r0_checklist_ontario(jsonb)',
$a$'missing_facts', jsonb_build_array('tax_year'), 'items', '[]'::jsonb);$a$,
$a$'missing_facts', jsonb_build_array('tax_year'), 'known_years', v_basis->'years', 'items', '[]'::jsonb);$a$],
    ['public.tfai_r0_checklist_ontario(jsonb)',
$a$  IF prof.version_no IS NOT NULL THEN  -- fiscal period of the tax year from the company profile
$a$,
$a$  v_facts := (v_basis->'facts') || v_facts;  -- a fact given in the call wins over the confirmed settings
  IF jsonb_typeof(v_basis->'period') = 'object' THEN  -- the fiscal year of the settings
    v_start := (v_basis->'period'->>'start')::date;
    v_end := (v_basis->'period'->>'end')::date;
    v_months := (extract(year FROM age(v_end + 1, v_start)) * 12 + extract(month FROM age(v_end + 1, v_start)))::int;
    v_short := v_start > (v_end + 1 - interval '1 year')::date;
  ELSIF prof.version_no IS NOT NULL THEN  -- without one, from the company profile
$a$],
    ['public.tfai_pipeline_counts(uuid, public.tfai_fiscal_period, jsonb)',
$a$    'documents_received', cardinality(v_docs),
$a$,
$a$    'documents_received', cardinality(v_docs),
    'documents_undated', (SELECT count(*) FROM public.tfai_source_record sr  -- UL-030: not read yet, or no date in them
                           WHERE sr.company_id = p_company AND sr.integrity_state <> 'REJECTED'
                             AND public.tfai_iso_date(public.tfai_source_document_date(p_company, sr.id) ->> 'date') IS NULL),
$a$],
    ['public.tfai_pipeline_counts(uuid, public.tfai_fiscal_period, jsonb)',
$a$    -- filled by later packets; until then the count is not available and the year cannot pass the items that need it
    'reconciliations_complete', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'WP-05'),
    'cpa_package', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'WP-06'));$a$,
$a$    'reconciliations', public.tfai_reconciled_months(p_company, p_slots),
    'cpa_package', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'R2'));$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$  nx public.tfai_statement;
$a$,
$a$  nx public.tfai_statement;
  v_base bigint;  -- the opening balance entered in the settings: UL-033
$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$  IF p_raise AND nx.id IS NOT NULL AND nx.opening_minor$a$,
$a$  IF pv.id IS NULL THEN
    SELECT public.tfai_parse_minor(a ->> 'F-066', st.currency) INTO v_base
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof((public.tfai_settings_accepted(p_company)).content -> 'accounts') = 'array'
                                     THEN (public.tfai_settings_accepted(p_company)).content -> 'accounts' ELSE '[]'::jsonb END) a
     WHERE public.tfai_uuid(a ->> 'account_id') = st.account_id AND a ->> 'F-066' IS NOT NULL
       AND public.tfai_iso_date(a ->> 'F-065') = st.period_start;
    IF v_base IS NOT NULL AND v_base <> st.opening_minor THEN
      failed := failed || jsonb_build_object('check', 'OPENING_BASELINE', 'opening_minor', st.opening_minor,
                                             'settings_opening_minor', v_base);
      IF p_raise THEN PERFORM public.tfai_check_raise(p_company, 'CONTINUITY_GAP', 'STATEMENT', st.id,
        jsonb_build_object('check', 'OPENING_BASELINE', 'opening_minor', st.opening_minor, 'settings_opening_minor', v_base,
                           'difference_minor', st.opening_minor - v_base, 'currency', st.currency)); END IF;
    ELSIF v_base IS NOT NULL THEN
      passed := passed || 'OPENING_BASELINE'::text;
    END IF;
  END IF;
  IF p_raise AND nx.id IS NOT NULL AND nx.opening_minor$a$],
    ['public.tfai_tool_statement_coverage(jsonb)',
$a$'gaps', v_gaps, 'overlaps', v_overlaps);$a$,
$a$'gaps', v_gaps, 'overlaps', v_overlaps,
    -- the gaps above lie between statements; these are the periods of the fiscal years without a complete statement: UL-029
    'missing_periods', public.tfai_missing_periods(public.tfai_ctx_company_id(), v_acct));$a$],
    ['public.tfai_extraction_get_do(uuid, jsonb)',
$a$'source_id', q.source_id, 'kind', q.kind,$a$,
$a$'source_id', q.source_id, 'source_name', public.tfai_subject_label(p_company, 'SOURCE', q.source_id), 'kind', q.kind,$a$],
    ['public.tfai_extraction_json(uuid)',
$a$'source_id', r.source_id, 'kind', r.kind,$a$,
$a$'source_id', r.source_id, 'source_name', public.tfai_subject_label(r.company_id, 'SOURCE', r.source_id), 'kind', r.kind,$a$],
    ['public.tfai_exc_view(uuid, uuid)',
$a$           'next_review_on', e.next_review_on,
$a$,
$a$           'next_review_on', e.next_review_on,
           'subject_label', public.tfai_subject_label(e.company_id, e.subject_type, e.subject_id),
$a$],
    ['public.tfai_knowledge_get_do(uuid, jsonb)',
$a$  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;$a$,
$a$  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01',
    DETAIL = CASE WHEN p ? 'version_no' THEN '{"field": "version_no"}' ELSE '{"reason": "NOT_GENERATED_YET_USE_KNOWLEDGE_REGENERATE"}' END; END IF;$a$]];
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

INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('settings_opening_minor');  -- the opening baseline check: UL-033

-- CSV@4: the statement checks are code of the registered CSV parser, and a parser version names one code. After a reverse
-- and a new install the retired CSV@4 row its records name is active again only if the code is the same code.
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 3;
DO $do$
DECLARE
  r public.tfai_parser;
BEGIN
  SELECT * INTO r FROM public.tfai_parser WHERE id = 'CSV' AND version = 4;
  IF FOUND AND public.tfai_parser_code_sha256(r.functions) IS DISTINCT FROM r.code_sha256 THEN
    RAISE EXCEPTION 'E-PARSER-CODE: the retired parser CSV@4 names other code; the overview migration stops';
  END IF;
END
$do$;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 4;
INSERT INTO public.tfai_parser (id, version, format, functions, code_sha256, status)
SELECT 'CSV', 4, 'CSV', functions, public.tfai_parser_code_sha256(functions), 'ACTIVE'
  FROM public.tfai_parser
 WHERE id = 'CSV' AND version = 3 AND NOT EXISTS (SELECT 1 FROM public.tfai_parser WHERE id = 'CSV' AND version = 4);

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 45;
UPDATE public.tfai_instance SET schema_head = 45;
