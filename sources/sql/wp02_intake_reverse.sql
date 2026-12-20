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
-- the web channel's tool list as WP-09a left it
CREATE OR REPLACE FUNCTION public.tfai_call_entry_app(p_binding jsonb, p_token_sha256 text, p_tool text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  s public.tfai_web_session;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  -- WP-01 (FSD 1.0 FU-11 item 0): the R1a Settings view uses the settings, Skill activation and report choice tools;
  -- WP-09a (FU-33, S12): the reset, archive and deletion requests of the selected company; the status view's backups
  -- and reset log (backup_status)
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel',
                                  'backup_status') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  SELECT ws.* INTO s FROM public.tfai_web_session ws
    JOIN public.tfai_connection c ON c.id = ws.connection_id AND c.revoked_at IS NULL
    JOIN public.auth_user u ON u.id = ws.user_id AND u.is_active
    JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = ws.deploy_epoch
   WHERE ws.token_sha256 = coalesce(p_token_sha256, '') AND ws.revoked_at IS NULL AND ws.expires_at > clock_timestamp();
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'APP', p_tool, s.user_id, s.connection_id, 'web-app', p_binding, p_token_sha256)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true, 'cred', jsonb_build_object('user_id', s.user_id::text,
                                                                   'connection_id', s.connection_id));
END
$function$;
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
-- R1A2-REV-001: the verified call goes; tfai_api_authn and tfai_call_entry_take as H-1 and R23 left them
DROP FUNCTION public.tfai_call_guard(uuid, bigint), public.tfai_call_kind(), public.tfai_intake_gated(uuid);
CREATE OR REPLACE FUNCTION public.tfai_api_authn(p_cred jsonb) RETURNS bigint
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint;
BEGIN
  IF jsonb_typeof(p_cred) <> 'object'
     OR coalesce(p_cred->>'connection_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR coalesce(p_cred->>'user_id', '') !~ '^[1-9][0-9]{0,17}$' THEN
    RETURN NULL;
  END IF;
  SELECT c.user_id INTO v_uid
    FROM public.tfai_connection c JOIN public.auth_user u ON u.id = c.user_id
   WHERE c.id = (p_cred->>'connection_id')::uuid AND c.user_id = (p_cred->>'user_id')::bigint
     AND c.revoked_at IS NULL AND u.is_active;
  RETURN v_uid;
END
$fn$;
CREATE OR REPLACE FUNCTION public.tfai_call_entry_take(p_tool text, p_cred jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e public.tfai_call_entry;
BEGIN
  DELETE FROM public.tfai_call_entry WHERE txid = txid_current() RETURNING * INTO e;
  IF e.txid IS NULL THEN RETURN NULL; END IF;
  IF e.tool IS DISTINCT FROM p_tool OR e.user_id::text IS DISTINCT FROM p_cred->>'user_id'
     OR e.connection_id IS DISTINCT FROM public.tfai_uuid(p_cred->>'connection_id') THEN
    RETURN jsonb_build_object('code', 'E-CHANNEL');
  END IF;
  RETURN to_jsonb(e);
END
$fn$;
RESET ROLE;
DROP TABLE public.tfai_call_verified;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_call_verified', 'tfai_agent_binding', 'tfai_drive_root_request', 'tfai_intake_request',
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
