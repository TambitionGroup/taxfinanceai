-- Reverse of wp06_reports.sql: the ledger report kinds of WP-04 only (TRIAL_BALANCE); schema head 27. Refused once a
-- GL detail, aging or chart-of-accounts report exists (product rule 5: the schema never drops business history; only
-- the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_report WHERE kind <> 'TRIAL_BALANCE') THEN
    RAISE EXCEPTION 'E-LEDGER-HISTORY: ledger reports of WP-06 kinds exist; the WP-06 increment A migration is not reversed';
  END IF;
END
$chk$;
DO $do$
DECLARE
  v_def text := pg_get_functiondef('public.tfai_expected_slot_year(uuid,uuid,text,date)'::regprocedure);
  v_old0 text := $a$  IF p_kind = 'GL_DETAIL' THEN  -- R1B-REV-011: by coverage of the required accounts and days
    SELECT x.state, x.documents INTO state, documents FROM public.tfai_gl_year_coverage(p_company, p_period, p_end) x;
    RETURN NEXT;
    RETURN;
  ELSIF p_kind IN ('TRIAL_BALANCE', 'AR_AGING', 'AP_AGING', 'CHART_OF_ACCOUNTS') THEN  -- WP-06 A$a$;
  v_new0 text := $a$  IF p_kind = 'TRIAL_BALANCE' THEN$a$;
  v_old1 text := $a$           -- one export per account scope (a GL detail export per account is not a duplicate)  -- WP-06 A
           CASE WHEN count(*) = 0 THEN 0
                ELSE count(DISTINCT sr.blob_sha256) - count(DISTINCT coalesce(t.account_code, '')) + 1 END
      INTO documents, state
      FROM public.tfai_ledger_report t$a$;
  v_new1 text := $a$           count(DISTINCT sr.blob_sha256)
      INTO documents, state
      FROM public.tfai_ledger_report t$a$;
  v_old2 text := $a$     WHERE t.company_id = p_company AND t.kind = p_kind AND t.as_of = p_end;$a$;
  v_new2 text := $a$     WHERE t.company_id = p_company AND t.kind = 'TRIAL_BALANCE' AND t.as_of = p_end;$a$;
BEGIN
  IF (length(v_def) - length(replace(v_def, v_old0, ''))) / length(v_old0) <> 1
     OR (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1
     OR (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_expected_slot_year';
  END IF;
  EXECUTE replace(replace(replace(v_def, v_old0, v_new0), v_old1, v_new1), v_old2, v_new2);
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_expected_kinds()
  RETURNS TABLE (kind text, scope text, delivered boolean, delivered_by text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('STATEMENT', 'ACCOUNT', true, 'R0 statement_import'),
         ('GL_DETAIL', 'LEDGER', false, 'WP-06'),
         ('TRIAL_BALANCE', 'LEDGER', true, 'WP-04 trial_balance_import'),
         ('AR_AGING', 'LEDGER', false, 'WP-06'),
         ('AP_AGING', 'LEDGER', false, 'WP-06'),
         ('CHART_OF_ACCOUNTS', 'LEDGER', false, 'WP-06'),
         ('CPA_FINAL_STATEMENTS', 'FILED_YEAR', true, 'WP-04 reference_register'),
         ('T2_RETURN', 'FILED_YEAR', true, 'WP-04 reference_register'),
         ('PAYROLL', 'PAYROLL', false, 'R5')
$fn$;
DROP FUNCTION public.tfai_tool_ledger_report_import(jsonb), public.tfai_tool_ledger_snapshot_status(jsonb),
  public.tfai_ledger_snapshot_status_do(uuid, jsonb), public.tfai_ledger_report_import_do(uuid, bigint, jsonb),
  public.tfai_ledger_report_is_current(uuid, public.tfai_ledger_report),
  public.tfai_ledger_report_current(uuid, text, text), public.tfai_ledger_report_json(public.tfai_ledger_report),
  public.tfai_ledger_report_columns(text), public.tfai_ledger_cell_date(text),
  public.tfai_ledger_preamble_first_date(text), public.tfai_ledger_preamble_date(text),
  public.tfai_gl_year_coverage(uuid, uuid, date), public.tfai_date_gaps(datemultirange);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_tool WHERE name IN ('ledger_report_import', 'ledger_snapshot_status');
DROP TABLE public.tfai_coa_line;
DROP TABLE public.tfai_ledger_aging_line;
DROP TABLE public.tfai_ledger_detail_line;
DROP INDEX public.tfai_ledger_report_current;
ALTER TABLE public.tfai_ledger_report DROP CONSTRAINT tfai_ledger_report_coverage,
  DROP COLUMN coverage_from, DROP COLUMN coverage_to, DROP COLUMN account_code, DROP COLUMN opening_minor,
  DROP COLUMN closing_minor, DROP COLUMN balance_side, DROP COLUMN asof_basis;
ALTER TABLE public.tfai_ledger_report DROP CONSTRAINT tfai_ledger_report_kind_check;
ALTER TABLE public.tfai_ledger_report ADD CONSTRAINT tfai_ledger_report_kind_check CHECK (kind IN ('TRIAL_BALANCE'));
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_ledger_detail_line', 'tfai_ledger_aging_line', 'tfai_coa_line');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 27;
UPDATE public.tfai_instance SET schema_head = 27;
