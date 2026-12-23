-- Reverse of wui_overview.sql: the functions as they were at schema head 44. No row depends on this release.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_knowledge_get_do(uuid, jsonb)',
$a$  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01',
    DETAIL = CASE WHEN p ? 'version_no' THEN '{"field": "version_no"}' ELSE '{"reason": "NOT_GENERATED_YET_USE_KNOWLEDGE_REGENERATE"}' END; END IF;$a$,
$a$  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_exc_view(uuid, uuid)',
$a$           'next_review_on', e.next_review_on,
           'subject_label', public.tfai_subject_label(e.company_id, e.subject_type, e.subject_id),
$a$,
$a$           'next_review_on', e.next_review_on,
$a$],
    ['public.tfai_extraction_json(uuid)',
$a$'source_id', r.source_id, 'source_name', public.tfai_subject_label(r.company_id, 'SOURCE', r.source_id), 'kind', r.kind,$a$,
$a$'source_id', r.source_id, 'kind', r.kind,$a$],
    ['public.tfai_extraction_get_do(uuid, jsonb)',
$a$'source_id', q.source_id, 'source_name', public.tfai_subject_label(p_company, 'SOURCE', q.source_id), 'kind', q.kind,$a$,
$a$'source_id', q.source_id, 'kind', q.kind,$a$],
    ['public.tfai_tool_statement_coverage(jsonb)',
$a$'gaps', v_gaps, 'overlaps', v_overlaps,
    -- the gaps above lie between statements; these are the periods of the fiscal years without a complete statement: UL-029
    'missing_periods', public.tfai_missing_periods(public.tfai_ctx_company_id(), v_acct));$a$,
$a$'gaps', v_gaps, 'overlaps', v_overlaps);$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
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
  IF p_raise AND nx.id IS NOT NULL AND nx.opening_minor$a$,
$a$  IF p_raise AND nx.id IS NOT NULL AND nx.opening_minor$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$  nx public.tfai_statement;
  v_base bigint;  -- the opening balance entered in the settings: UL-033
$a$,
$a$  nx public.tfai_statement;
$a$],
    ['public.tfai_pipeline_counts(uuid, public.tfai_fiscal_period, jsonb)',
$a$    'reconciliations', public.tfai_reconciled_months(p_company, p_slots),
    'cpa_package', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'R2'));$a$,
$a$    -- filled by later packets; until then the count is not available and the year cannot pass the items that need it
    'reconciliations_complete', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'WP-05'),
    'cpa_package', jsonb_build_object('state', 'NOT_YET_AVAILABLE', 'delivered_by', 'WP-06'));$a$],
    ['public.tfai_pipeline_counts(uuid, public.tfai_fiscal_period, jsonb)',
$a$    'documents_received', cardinality(v_docs),
    'documents_undated', (SELECT count(*) FROM public.tfai_source_record sr  -- UL-030: not read yet, or no date in them
                           WHERE sr.company_id = p_company AND sr.integrity_state <> 'REJECTED'
                             AND public.tfai_iso_date(public.tfai_source_document_date(p_company, sr.id) ->> 'date') IS NULL),
$a$,
$a$    'documents_received', cardinality(v_docs),
$a$],
    ['public.tfai_r0_checklist_ontario(jsonb)',
$a$  v_facts := (v_basis->'facts') || v_facts;  -- a fact given in the call wins over the confirmed settings
  IF jsonb_typeof(v_basis->'period') = 'object' THEN  -- the fiscal year of the settings
    v_start := (v_basis->'period'->>'start')::date;
    v_end := (v_basis->'period'->>'end')::date;
    v_months := (extract(year FROM age(v_end + 1, v_start)) * 12 + extract(month FROM age(v_end + 1, v_start)))::int;
    v_short := v_start > (v_end + 1 - interval '1 year')::date;
  ELSIF prof.version_no IS NOT NULL THEN  -- without one, from the company profile
$a$,
$a$  IF prof.version_no IS NOT NULL THEN  -- fiscal period of the tax year from the company profile
$a$],
    ['public.tfai_r0_checklist_ontario(jsonb)',
$a$'missing_facts', jsonb_build_array('tax_year'), 'known_years', v_basis->'years', 'items', '[]'::jsonb);$a$,
$a$'missing_facts', jsonb_build_array('tax_year'), 'items', '[]'::jsonb);$a$],
    ['public.tfai_r0_checklist_ontario(jsonb)',
$a$  v_all_missing text[] := '{}';
  v_basis jsonb := public.tfai_checklist_basis(public.tfai_ctx_company_id(), CASE WHEN p->>'tax_year' ~ '^[0-9]{4}$' THEN (p->>'tax_year')::int END);  -- UL-027, UL-028
BEGIN
$a$,
$a$  v_all_missing text[] := '{}';
BEGIN
$a$],
    ['public.tfai_r0_worklist(jsonb)',
$a$    SELECT jsonb_build_object(
      'basis', 'OPERATOR_ATTESTATION',  -- the night backup is in overview.night_backup: UL-034
      'covered',$a$,
$a$    SELECT jsonb_build_object(
      'covered',$a$],
    ['public.tfai_tool_worklist(jsonb)',
$a$    || jsonb_build_object('overview', public.tfai_worklist_overview(public.tfai_ctx_company_id()))  -- UL-031
    || jsonb_build_object('settings', ($a$,
$a$    || jsonb_build_object('settings', ($a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'decision_list', 'decision_confirm', 'decision_decline',
                                  'worklist') THEN  -- the Home page: UL-031
   $a$,
$a$'decision_list', 'decision_confirm', 'decision_decline') THEN$a$]];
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

DROP FUNCTION public.tfai_missing_periods(uuid, uuid), public.tfai_worklist_overview(uuid), public.tfai_subject_label(uuid, text, uuid),
  public.tfai_checklist_basis(uuid, integer), public.tfai_reconciled_months(uuid, jsonb);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- CSV@3 is the active parser again; the row of CSV@4 stays, retired, with any PARSER records that name it
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 4;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 3;
DELETE FROM public.tfai_evidence_ref_key WHERE key = 'settings_opening_minor';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 44;
UPDATE public.tfai_instance SET schema_head = 44;
