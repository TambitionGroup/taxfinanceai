-- Reverse of wp02_intake.sql: no intake tables, tools or agent intake entry; the R0 custody constraints and schema head 9.
DELETE FROM public.tfai_tool WHERE name IN ('intake_request', 'intake_status', 'intake_cancel', 'agent_bind', 'agent_unbind',
                                            'drive_root_request');
DROP TRIGGER tfai_agent_binding_cascade ON public.tfai_agent;
DROP TRIGGER tfai_exception_intake_subject ON public.tfai_exception;
DROP TRIGGER tfai_source_evidence_class_guard ON public.tfai_source_record;
DROP FUNCTION tfai_bk.agent_intake(text, jsonb, jsonb, text), tfai_bk.intake_wake(jsonb, uuid, text);
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_tool_intake_request(jsonb), public.tfai_tool_intake_status(jsonb),
  public.tfai_tool_intake_cancel(jsonb), public.tfai_tool_agent_bind(jsonb), public.tfai_tool_agent_unbind(jsonb),
  public.tfai_tool_drive_root_request(jsonb), public.tfai_intake_status_json(uuid),
  public.tfai_intake_request_do(uuid, bigint, jsonb), public.tfai_intake_cancel_do(uuid, bigint, uuid),
  public.tfai_agent_bind_do(uuid, bigint, text), public.tfai_agent_unbind_do(uuid, bigint),
  public.tfai_drive_root_request_do(uuid, bigint, jsonb), public.tfai_intake_wake(jsonb, uuid, text),
  public.tfai_agent_call(text, jsonb, jsonb, text), public.tfai_agent_report_exception(uuid, jsonb),
  public.tfai_agent_native_source_register(uuid, jsonb), public.tfai_agent_native_export_record(uuid, jsonb),
  public.tfai_native_reason(uuid, jsonb), public.tfai_native_kinds(text), public.tfai_agent_source_register(uuid, jsonb),
  public.tfai_intake_reject(uuid, uuid, integer, uuid, uuid, text, text, text, text, text, text, text, text),
  public.tfai_agent_intake_progress(uuid, jsonb), public.tfai_agent_run_requests(uuid), public.tfai_agent_roots(uuid, jsonb),
  public.tfai_intake_args_ok(text, text), public.tfai_intake_int(jsonb, bigint, bigint),
  public.tfai_intake_identity(uuid, text, text), public.tfai_intake_batch(uuid, uuid, integer),
  public.tfai_intake_raise(uuid, text, text, text, uuid, jsonb),
  public.tfai_intake_item_end(uuid, uuid, text, text, text, text, text, text, uuid), public.tfai_intake_count(uuid),
  public.tfai_intake_open_request(uuid, text), public.tfai_intake_chain_reason(uuid, text, jsonb),
  public.tfai_intake_roots_current(uuid, jsonb), public.tfai_intake_root(uuid, text), public.tfai_intake_bound(uuid, uuid),
  public.tfai_intake_owner(uuid), public.tfai_intake_file_reason(jsonb), public.tfai_intake_native_mime(text),
  public.tfai_intake_media_ok(text);
CREATE OR REPLACE FUNCTION public.tfai_compliance_paths() RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ARRAY['AI_DRIVE_CONNECTOR', 'OPERATOR_COPY', 'VERIFIER', 'EXPORT_WRITER', 'DATABASE_RETENTION',
               'INDEPENDENT_BACKUP', 'DISCONNECTION_HANDLING']
$fn$;
CREATE OR REPLACE FUNCTION public.tfai_gate_compliance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(to_jsonb(NEW)->>'company_id');
BEGIN
  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_sweep_run', 'tfai_custody_binding',
                       'tfai_export_readback', 'tfai_export_destination', 'tfai_export_entry', 'tfai_drive_root') THEN
    PERFORM public.tfai_compliance_require('VERIFIER', v_cid);  -- the read-only client reads every chain
    PERFORM public.tfai_op_operation_require('VERIFIER', v_cid);
  END IF;
  IF TG_TABLE_NAME IN ('tfai_export_destination', 'tfai_export_entry', 'tfai_export_readback')
     OR (TG_TABLE_NAME = 'tfai_drive_root' AND to_jsonb(NEW)->>'role' = 'EXPORTS') THEN
    PERFORM public.tfai_compliance_require('EXPORT_WRITER', v_cid);
    PERFORM public.tfai_op_operation_require('EXPORT_WRITER', v_cid);
  END IF;
  IF TG_TABLE_NAME = 'tfai_backup_attestation' THEN
    PERFORM public.tfai_compliance_require('INDEPENDENT_BACKUP', v_cid);
  END IF;
  RETURN NEW;
END
$fn$;
RESET ROLE;
DROP TABLE public.tfai_source_derived, public.tfai_native_source, public.tfai_native_export_receipt,
  public.tfai_intake_report, public.tfai_intake_receipt, public.tfai_intake_item, public.tfai_intake_request,
  public.tfai_drive_root_request, public.tfai_agent_binding;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_agent_binding_cascade(), public.tfai_exception_intake_subject(), public.tfai_intake_row_guard(),
  public.tfai_agent_binding_guard(), public.tfai_source_evidence_class_guard();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_agent_binding', 'tfai_drive_root_request', 'tfai_intake_request',
  'tfai_intake_item', 'tfai_intake_receipt', 'tfai_intake_report', 'tfai_native_export_receipt', 'tfai_native_source',
  'tfai_source_derived');
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('file_id', 'request_id', 'related_source_id', 'code', 'revision');
DELETE FROM public.tfai_exception_subject WHERE type = 'INTAKE_REQUEST';
REVOKE UPDATE (webapp_url, webapp_url_at) ON public.tfai_agent FROM tfai_svc;
ALTER TABLE public.tfai_agent DROP COLUMN webapp_url, DROP COLUMN webapp_url_at;
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_native;
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_check CHECK ((kind = 'ORIGINAL') = (binding_no = 1));
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_kind_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_kind_check CHECK (kind IN ('ORIGINAL', 'RECOVERED'));
DROP INDEX public.tfai_source_inbox_live;
CREATE UNIQUE INDEX tfai_source_inbox_live ON public.tfai_source_record (company_id, inbox_file_id)
  WHERE integrity_state <> 'REJECTED';
REVOKE SELECT (evidence_class), INSERT (evidence_class) ON public.tfai_source_record FROM tfai_svc;
ALTER TABLE public.tfai_source_record DROP COLUMN evidence_class;
ALTER TABLE public.tfai_verification_receipt DROP CONSTRAINT tfai_verification_receipt_check1;
ALTER TABLE public.tfai_verification_receipt ADD CONSTRAINT tfai_verification_receipt_check1
  CHECK ((purpose = 'ORIGINAL') = (inbox IS NOT NULL));
ALTER TABLE public.tfai_verification_receipt DROP CONSTRAINT tfai_verification_receipt_purpose_check;
ALTER TABLE public.tfai_verification_receipt ADD CONSTRAINT tfai_verification_receipt_purpose_check
  CHECK (purpose IN ('ORIGINAL', 'RECOVERED'));
ALTER TABLE public.tfai_verification_receipt DROP COLUMN verifier_kind;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 9;
UPDATE public.tfai_instance SET schema_head = 9;
