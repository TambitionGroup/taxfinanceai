-- Reverse of wp04_reference.sql: no reference documents, links, trial balance reports or opening baselines; the earlier
-- functions get their increment B and C text back (inverse patches, in reverse order); the extraction kinds of WP-03
-- only; schema head 19. Refused once any of that history exists (product rule 5: the schema never drops business
-- history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_reference_document) OR EXISTS (SELECT 1 FROM public.tfai_reference_link)
     OR EXISTS (SELECT 1 FROM public.tfai_ledger_report) OR EXISTS (SELECT 1 FROM public.tfai_opening_baseline)
     OR EXISTS (SELECT 1 FROM public.tfai_extraction_record
                 WHERE kind IN ('TAX_RETURN', 'ASSESSMENT_NOTICE', 'CPA_FINAL_STATEMENTS'))
     OR EXISTS (SELECT 1 FROM public.tfai_exception WHERE code IN ('OPENING_DIFFERENCE', 'POST_FINALIZATION_CHANGE')) THEN
    RAISE EXCEPTION 'E-REFERENCE-HISTORY: references, trial balances, baselines or their exceptions exist; the WP-04 increment D migration is not reversed';
  END IF;
END
$chk$;
DO $do$
DECLARE
  patches text[] := ARRAY[
    'public.tfai_extraction_submit_do(uuid,bigint,jsonb)',
    $a$'^(BANK_STATEMENT|CARD_STATEMENT|INVESTMENT_STATEMENT|LEDGER_EXPORT|INVOICE|BILL|RECEIPT|OTHER|UNCLASSIFIED)$'$a$,
    $a$'^(BANK_STATEMENT|CARD_STATEMENT|INVESTMENT_STATEMENT|LEDGER_EXPORT|INVOICE|BILL|RECEIPT|OTHER|UNCLASSIFIED|TAX_RETURN|ASSESSMENT_NOTICE|CPA_FINAL_STATEMENTS)$'$a$,
    'public.tfai_extraction_submit_keyed(uuid,bigint,jsonb)',
    $a$      RETURN jsonb_build_object('outcome', 'CONFLICT', 'code', 'E-FACT-CONFLICT', 'record_id', d ->> 'existing',$a$,
    $a$      PERFORM public.tfai_reference_post_final(p_company, (d ->> 'source_id')::uuid, d ->> 'existing',
                                               d ->> 'new_sha256');  -- WP-04 D: a filed reference
      RETURN jsonb_build_object('outcome', 'CONFLICT', 'code', 'E-FACT-CONFLICT', 'record_id', d ->> 'existing',$a$,
    'public.tfai_expected_slot(uuid,uuid,text,uuid,text,date,date)',
    $a$  ELSE
    v_state := 'CAPABILITY_NOT_DELIVERED';
  END IF;$a$,
    $a$  ELSE
    SELECT x.state, x.documents INTO v_state, v_docs
      FROM public.tfai_expected_slot_year(p_company, p_period, p_kind, p_end) x;  -- WP-04 D
  END IF;$a$,
    'public.tfai_coverage_json(uuid,public.tfai_fiscal_period)',
    $a$    'pipeline', public.tfai_pipeline_counts(p_company, per, v_slots),$a$,
    $a$    'before_baseline', public.tfai_before_baseline(p_company, per),  -- WP-04 D (SET-011)
    'opening_baseline', public.tfai_opening_baseline_summary(p_company, per.id),
    'pipeline', public.tfai_pipeline_counts(p_company, per, v_slots),$a$,
    'public.tfai_coverage_json(uuid,public.tfai_fiscal_period)',
    $a$e.code LIKE 'DOCUMENT\_%')$a$,
    $a$(e.code LIKE 'DOCUMENT\_%' OR e.code IN ('OPENING_DIFFERENCE', 'POST_FINALIZATION_CHANGE')))$a$,
    'public.tfai_intake_run_close_do(uuid,bigint,jsonb)',
    $a$  r.closed_at := public.tfai_clock();$a$,
    $a$  IF (SELECT f.status FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = r.period_id) = 'OPEN'
  THEN  -- WP-04 D: the opening baseline of an open year
    v_sum := v_sum || jsonb_build_object('opening_baseline', public.tfai_opening_baseline_evaluate(
                                           p_company, r.period_id, p_user, 'intake run ' || r.id));
  END IF;
  r.closed_at := public.tfai_clock();$a$];
  d text;
  i int;
BEGIN
  FOR i IN REVERSE cardinality(patches) / 3 .. 1 LOOP
    d := pg_get_functiondef(patches[3 * i - 2]::regprocedure);
    IF (length(d) - length(replace(d, patches[3 * i], ''))) / length(patches[3 * i]) <> 1 THEN
      RAISE EXCEPTION 'WP-04 D reverse patch of %: anchor is not found exactly once', patches[3 * i - 2];
    END IF;
    EXECUTE replace(d, patches[3 * i], patches[3 * i - 1]);
  END LOOP;
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_expected_kinds()
  RETURNS TABLE (kind text, scope text, delivered boolean, delivered_by text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('STATEMENT', 'ACCOUNT', true, 'R0 statement_import'),
         ('GL_DETAIL', 'LEDGER', false, 'WP-06'),
         ('TRIAL_BALANCE', 'LEDGER', false, 'WP-04 increment D'),
         ('AR_AGING', 'LEDGER', false, 'WP-06'),
         ('AP_AGING', 'LEDGER', false, 'WP-06'),
         ('CHART_OF_ACCOUNTS', 'LEDGER', false, 'WP-06'),
         ('CPA_FINAL_STATEMENTS', 'FILED_YEAR', false, 'WP-04 increment D'),
         ('T2_RETURN', 'FILED_YEAR', false, 'WP-04 increment D'),
         ('PAYROLL', 'PAYROLL', false, 'R5')
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_tool WHERE name IN ('trial_balance_import', 'reference_register', 'reference_link_record',
  'reference_list', 'opening_baseline_evaluate', 'opening_baseline_get');
DROP TRIGGER tfai_reference_supersede_guard ON public.tfai_extraction_record;
DROP FUNCTION public.tfai_tool_trial_balance_import(jsonb), public.tfai_tool_reference_register(jsonb),
  public.tfai_tool_reference_link_record(jsonb), public.tfai_tool_reference_list(jsonb),
  public.tfai_tool_opening_baseline_evaluate(jsonb), public.tfai_tool_opening_baseline_get(jsonb),
  public.tfai_expected_slot_year(uuid, uuid, text, date), public.tfai_before_baseline(uuid, public.tfai_fiscal_period),
  public.tfai_opening_baseline_get_do(uuid, jsonb), public.tfai_opening_baseline_evaluate_do(uuid, bigint, jsonb),
  public.tfai_opening_baseline_evaluate(uuid, uuid, bigint, text), public.tfai_opening_baseline_summary(uuid, uuid),
  public.tfai_opening_baseline_rows(uuid, uuid), public.tfai_opening_baseline_compute(uuid, public.tfai_fiscal_period),
  public.tfai_baseline_cpa_lines(uuid, public.tfai_reference_document),
  public.tfai_trial_balance_import_do(uuid, bigint, jsonb), public.tfai_report_minor(text, text),
  public.tfai_reference_list_do(uuid, jsonb), public.tfai_carryforwards(uuid, uuid),
  public.tfai_fiscal_period_prior(uuid, public.tfai_fiscal_period), public.tfai_reference_link_record_do(uuid, bigint, jsonb),
  public.tfai_reference_register_do(uuid, bigint, jsonb), public.tfai_reference_json(public.tfai_reference_document),
  public.tfai_reference_value(uuid, uuid, text), public.tfai_reference_post_final(uuid, uuid, text, text);
DROP TABLE public.tfai_opening_baseline, public.tfai_reference_link, public.tfai_reference_document,
  public.tfai_ledger_report_line, public.tfai_ledger_report;
DROP FUNCTION public.tfai_reference_guard(), public.tfai_reference_supersede_guard(), public.tfai_ledger_report_guard();
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_ledger_report', 'tfai_ledger_report_line',
  'tfai_reference_document', 'tfai_reference_link', 'tfai_opening_baseline');
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('account_code', 'cpa_final_minor', 'ledger_opening_minor',
  'reference_id', 'trial_balance_id', 'previous_trial_balance_id');
ALTER TABLE public.tfai_extraction_record DROP CONSTRAINT tfai_extraction_record_kind_check;
ALTER TABLE public.tfai_extraction_record ADD CONSTRAINT tfai_extraction_record_kind_check CHECK (kind IN (
  'BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT', 'LEDGER_EXPORT', 'INVOICE', 'BILL', 'RECEIPT', 'OTHER',
  'UNCLASSIFIED'));
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 19;
UPDATE public.tfai_instance SET schema_head = 19;
