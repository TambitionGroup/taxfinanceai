-- Reverse of wp04_coverage.sql: no expected-document marks, coverage report or company knowledge; the run's close
-- no longer evaluates coverage; schema head 18. Refused once a mark, a knowledge version or a gap exception exists
-- (product rule 5: the schema never drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_expected_mark) OR EXISTS (SELECT 1 FROM public.tfai_company_knowledge)
     OR EXISTS (SELECT 1 FROM public.tfai_exception WHERE subject_type = 'FISCAL_PERIOD') THEN
    RAISE EXCEPTION 'E-COVERAGE-HISTORY: marks, knowledge or gap exceptions exist; the WP-04 increment C migration is not reversed';
  END IF;
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_intake_run_close_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_intake_run;
  prev public.tfai_intake_run;
  v_sum jsonb;
  v_new jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  SELECT * INTO r FROM public.tfai_intake_run
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'run_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.state <> 'OPEN' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  v_sum := public.tfai_intake_run_summary(r);
  IF r.repeats_run_id IS NOT NULL THEN
    SELECT * INTO prev FROM public.tfai_intake_run WHERE company_id = p_company AND id = r.repeats_run_id;
    SELECT coalesce(jsonb_agg(d ORDER BY d ->> 'source_id'), '[]'::jsonb) INTO v_new
      FROM jsonb_array_elements(v_sum -> 'documents') d
     WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(prev.summary -> 'documents') o
                        WHERE o ->> 'source_id' = d ->> 'source_id');
    v_sum := v_sum || jsonb_build_object('against_run', jsonb_build_object(
      'run_id', prev.id, 'new_documents', v_new,
      'counts_before', prev.summary -> 'counts', 'no_new_facts', jsonb_array_length(v_new) = 0
        AND (v_sum -> 'counts' -> 'extracted') = (prev.summary -> 'counts' -> 'extracted')));
  END IF;
  r.closed_at := public.tfai_clock();
  v_sum := v_sum || jsonb_build_object('state', 'CLOSED', 'closed_at', r.closed_at);
  UPDATE public.tfai_intake_run SET state = 'CLOSED', closed_by_id = p_user, closed_at = r.closed_at, summary = v_sum
   WHERE company_id = p_company AND id = r.id;
  PERFORM public.tfai_audit(p_company, p_user, 'INTAKE_RUN_CLOSED', 'intake_run:' || r.id,
                            jsonb_build_object('counts', v_sum -> 'counts', 'against_run', v_sum -> 'against_run'));
  RETURN v_sum;
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_tool WHERE name IN ('coverage_report', 'expected_document_mark', 'knowledge_regenerate',
                                            'knowledge_get');
DROP TRIGGER tfai_exception_period_subject ON public.tfai_exception;
DROP FUNCTION public.tfai_tool_coverage_report(jsonb), public.tfai_tool_expected_document_mark(jsonb),
  public.tfai_tool_knowledge_regenerate(jsonb), public.tfai_tool_knowledge_get(jsonb),
  public.tfai_coverage_report_do(uuid, jsonb), public.tfai_expected_document_mark_do(uuid, bigint, jsonb),
  public.tfai_knowledge_regenerate_do(uuid, bigint), public.tfai_knowledge_get_do(uuid, jsonb),
  public.tfai_company_knowledge_json(public.tfai_company_knowledge), public.tfai_company_knowledge_build(uuid),
  public.tfai_period_of_input(uuid, jsonb), public.tfai_coverage_evaluate(uuid, uuid, bigint, text),
  public.tfai_coverage_json(uuid, public.tfai_fiscal_period),
  public.tfai_pipeline_counts(uuid, public.tfai_fiscal_period, jsonb), public.tfai_expected_refs(jsonb),
  public.tfai_expected_gap_code(text), public.tfai_expected_slots(uuid, uuid),
  public.tfai_expected_slot(uuid, uuid, text, uuid, text, date, date), public.tfai_expected_document(uuid, uuid),
  public.tfai_expected_kinds(), public.tfai_exception_period_subject();
DROP TABLE public.tfai_expected_mark, public.tfai_company_knowledge;
DROP FUNCTION public.tfai_expected_mark_guard(), public.tfai_company_knowledge_guard();
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_expected_mark', 'tfai_company_knowledge');
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('expected_kind', 'account_id');
DELETE FROM public.tfai_exception_subject WHERE type = 'FISCAL_PERIOD';
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 18;
UPDATE public.tfai_instance SET schema_head = 18;
