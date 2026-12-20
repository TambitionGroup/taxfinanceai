-- Reverse of wp04_intake_runs.sql: no intake runs, run tools or keyed reruns; extraction_submit calls the WP-03 body
-- directly again; schema head 17. Refused once a run exists (product rule 5: the schema never drops business history;
-- only the Owner's reset clears a company, after its verified backup).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_intake_run) THEN
    RAISE EXCEPTION 'E-INTAKE-RUN-HISTORY: intake runs exist; the WP-04 increment B migration is not reversed';
  END IF;
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_tool_extraction_submit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_extraction_submit_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM public.tfai_tool WHERE name IN ('intake_run_start', 'intake_run_status', 'intake_run_close');
DROP FUNCTION public.tfai_tool_intake_run_start(jsonb), public.tfai_tool_intake_run_status(jsonb),
  public.tfai_tool_intake_run_close(jsonb), public.tfai_intake_run_start_do(uuid, bigint, jsonb),
  public.tfai_intake_run_status_do(uuid, jsonb), public.tfai_intake_run_close_do(uuid, bigint, jsonb),
  public.tfai_intake_run_summary(public.tfai_intake_run), public.tfai_intake_run_date(jsonb, text),
  public.tfai_intake_capabilities(), public.tfai_source_document_date(uuid, uuid),
  public.tfai_extraction_submit_keyed(uuid, bigint, jsonb);
DROP TABLE public.tfai_intake_run;
DROP FUNCTION public.tfai_intake_run_guard();
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_intake_run';
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('existing_values_sha256', 'new_values_sha256');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 17;
UPDATE public.tfai_instance SET schema_head = 17;
