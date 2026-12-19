-- Reverse of wp03_formats.sql: no derived sources, containers or full-bytes path; agent CSV and TXT sources are no
-- longer parsed; parser CSV@1 active again; schema head 14. Refused while a derivation, a container, a parse request or
-- a derived source exists: those rows are kept (product rule 5). The texts stored for agent sources and the
-- STATEMENT_CSV kind of agent CSV files stay; they are valid under the reversed rules. The registry row of CSV@2 stays,
-- retired, with any PARSER records that name it (CSV@2 without parse cells reads what CSV@1 reads); the forward
-- migration run again re-activates it after checking its code hash.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_derivation) OR EXISTS (SELECT 1 FROM public.tfai_container)
     OR EXISTS (SELECT 1 FROM public.tfai_parse_request)
     OR EXISTS (SELECT 1 FROM public.tfai_source_record WHERE evidence_class = 'DERIVED') THEN
    RAISE EXCEPTION 'E-FORMATS-HISTORY: derived sources, containers or parse requests exist; the WP-03 increment E migration is not reversed';
  END IF;
END
$do$;
RESET ROLE;

DELETE FROM public.tfai_tool WHERE name = 'parse_request';
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 2;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 1;
DROP TABLE public.tfai_parse_cell, public.tfai_parse_request, public.tfai_container, public.tfai_derivation;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_derivation', 'tfai_container', 'tfai_parse_request',
                                              'tfai_parse_cell');
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('path', 'method');
DROP POLICY tfai_csv_mapping_svc_select ON public.tfai_csv_mapping;
REVOKE SELECT ON public.tfai_csv_mapping FROM tfai_svc;

ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_derived;
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_check
  CHECK ((kind IN ('ORIGINAL', 'NATIVE_EXPORT')) = (binding_no = 1));
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_kind_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_kind_check
  CHECK (kind IN ('ORIGINAL', 'RECOVERED', 'NATIVE_EXPORT'));
ALTER TABLE public.tfai_verification_receipt DROP CONSTRAINT tfai_verification_receipt_purpose_check;
ALTER TABLE public.tfai_verification_receipt ADD CONSTRAINT tfai_verification_receipt_purpose_check
  CHECK (purpose IN ('ORIGINAL', 'RECOVERED', 'NATIVE_EXPORT'));
ALTER TABLE public.tfai_source_record DROP CONSTRAINT tfai_source_evidence_class;
ALTER TABLE public.tfai_source_record ADD CONSTRAINT tfai_source_evidence_class
  CHECK (evidence_class IN ('BYTE_IDENTICAL', 'NATIVE_EXPORT'));

-- the functions are owned by the K3 role: it patches its functions back and drops its own
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text;
  f text;
  pairs text[];
  i int;
  patches jsonb := jsonb_build_array(
    jsonb_build_array('public.tfai_r0_statement_import(jsonb)',
      $a$  IF NOT public.tfai_parse_cells_ready(v_cid, src.id, map.id) THEN  -- WP-03 E1: the full-bytes cells (CSV@2)
    PERFORM public.tfai_parser_masked_refuse(src.id, map.spec, 0,
              ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column', 'currency_column']);
  END IF;$a$,
      $a$  PERFORM public.tfai_parser_masked_refuse(src.id, map.spec, 0,
            ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column', 'currency_column']);$a$,
      $a$    v_f := public.tfai_parse_cells_apply(v_cid, src.id, map.id, i, public.tfai_csv_fields(v_lines[i], v_delim),
                                         col, spec);
    IF cardinality(v_f) < cardinality(v_header) THEN$a$,
      $a$    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) < cardinality(v_header) THEN$a$),
    jsonb_build_array('public.tfai_agent_call(text,jsonb,jsonb,text)',
      $a$                                                'agent_native_source_register', 'agent_report_exception',
                                                'agent_parse_source', 'agent_derived_register', 'agent_container_close')$a$,
      $a$                                                'agent_native_source_register', 'agent_report_exception')$a$,
      $a$      WHEN 'agent_report_exception' THEN public.tfai_agent_report_exception(v_agent, b)
      WHEN 'agent_parse_source' THEN public.tfai_agent_parse_source(v_agent, b)
      WHEN 'agent_derived_register' THEN public.tfai_agent_derived_register(v_agent, b)
      WHEN 'agent_container_close' THEN public.tfai_agent_container_close(v_agent, b) END;$a$,
      $a$      WHEN 'agent_report_exception' THEN public.tfai_agent_report_exception(v_agent, b) END;$a$),
    jsonb_build_array('public.tfai_agent_run_requests(uuid)',
      $a$  RETURN jsonb_build_object('requests', v, 'work', public.tfai_agent_work(p_agent));  -- WP-03 E1$a$,
      $a$  RETURN jsonb_build_object('requests', v);$a$),
    jsonb_build_array('public.tfai_agent_source_register(uuid,jsonb)',
      $a$          clock_timestamp(), NULL, NULL, public.tfai_intake_kind(v_inbox -> 'm1' ->> 'mime_type'), 'NEW',$a$,
      $a$          clock_timestamp(), NULL, NULL, 'DOCUMENT', 'NEW',$a$),
    jsonb_build_array('public.tfai_source_record_transition()',
      $a$  IF ROW(NEW.blob_sha256, NEW.size_bytes, NEW.identity_state, NEW.related_source_id,
         CASE WHEN public.tfai_source_first_text(OLD, NEW) THEN OLD.extracted_text_sha256 ELSE NEW.extracted_text_sha256 END,
         CASE WHEN public.tfai_source_first_text(OLD, NEW) THEN OLD.extractor_version ELSE NEW.extractor_version END,
         NEW.verified_at, NEW.integrity_reason, NEW.decided_receipt_id)  -- WP-03 E1: the first text of an agent source$a$,
      $a$  IF ROW(NEW.blob_sha256, NEW.size_bytes, NEW.identity_state, NEW.related_source_id, NEW.extracted_text_sha256,
         NEW.extractor_version, NEW.verified_at, NEW.integrity_reason, NEW.decided_receipt_id)$a$),
    jsonb_build_array('public.tfai_intake_args_ok(text,text)',
      $a$    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id', 'name', 'detail']
    WHEN 'agent_parse_source' THEN ARRAY['company_id', 'source_id', 'copy_file_id', 'copy_revision', 'bytes_base64',
      'parse_request_id', 'parser_version']
    WHEN 'agent_derived_register' THEN ARRAY['company_id', 'receipt_id', 'parent_source_id', 'method', 'method_version',
      'path', 'name', 'verifier_version', 'release_digest', 'm1_at', 'm2_at', 'root_versions', 'file', 'evidence_class']
    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome', 'code', 'reason', 'members', 'skipped',
      'macro_present'] END;$a$,
      $a$    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id', 'name', 'detail'] END;$a$,
      $a$    WHEN 'agent_parse_source' THEN ARRAY['company_id', 'source_id', 'copy_file_id', 'copy_revision', 'bytes_base64']
    WHEN 'agent_derived_register' THEN ARRAY['company_id', 'parent_source_id', 'method', 'path']
    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome']
$a$, ''));
  p jsonb;
BEGIN
  FOR p IN SELECT x FROM jsonb_array_elements(patches) x LOOP
    f := p ->> 0;
    d := pg_get_functiondef(f::regprocedure);
    FOR i IN 1 .. (jsonb_array_length(p) - 1) / 2 LOOP
      IF (length(d) - length(replace(d, p ->> (2 * i - 1), ''))) / length(p ->> (2 * i - 1)) <> 1 THEN
        RAISE EXCEPTION 'WP-03 reverse patch of %: anchor % is not found exactly once', f, i;
      END IF;
      d := replace(d, p ->> (2 * i - 1), p ->> (2 * i));
    END LOOP;
    -- the args check: the three tool shapes are cut out between their first line and the report shape
    IF f = 'public.tfai_intake_args_ok(text,text)' THEN
      d := regexp_replace(d, E'  ELSIF p_method = ''agent_parse_source'' THEN\\n.*?(  ELSIF p_method = ''agent_report_exception'' THEN)',
                          E'\\1', 's');
    END IF;
    EXECUTE d;
  END LOOP;
END
$do$;

CREATE OR REPLACE FUNCTION public.tfai_source_text_basis_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.text_basis IS NOT NULL OR NEW.line_digests IS NOT NULL THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  ELSIF (NEW.text_basis IS DISTINCT FROM OLD.text_basis OR NEW.line_digests IS DISTINCT FROM OLD.line_digests)
        AND NOT (OLD.text_basis IS NULL AND OLD.integrity_state = 'PENDING' AND NEW.integrity_state = 'VERIFIED') THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_intake_media_ok(p_mime text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_mime, '') IN (
    'application/pdf', 'image/jpeg', 'image/png', 'text/csv', 'text/plain', 'text/html', 'message/rfc822',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
    'application/vnd.ms-word.document.macroEnabled.12')
$fn$;

DROP FUNCTION public.tfai_tool_parse_request(jsonb), public.tfai_parse_request_do(uuid, bigint, jsonb),
  public.tfai_parse_cells_apply(uuid, uuid, uuid, integer, text[], jsonb, jsonb),
  public.tfai_parse_cells_ready(uuid, uuid, uuid), public.tfai_agent_work(uuid),
  public.tfai_agent_container_close(uuid, jsonb), public.tfai_agent_derived_register(uuid, jsonb),
  public.tfai_agent_parse_source(uuid, jsonb), public.tfai_format_cells(text, text, jsonb),
  public.tfai_format_text_failed(uuid, uuid, text), public.tfai_format_text_store(uuid, uuid, text, text),
  public.tfai_format_utf8(bytea), public.tfai_format_bytes(text, text), public.tfai_format_binding(uuid, uuid),
  public.tfai_source_first_text(public.tfai_source_record, public.tfai_source_record),
  public.tfai_format_family(text), public.tfai_format_action(text, bigint), public.tfai_intake_kind(text),
  public.tfai_parse_request_guard(), public.tfai_formats_immutable();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 14;
UPDATE public.tfai_instance SET schema_head = 14;
