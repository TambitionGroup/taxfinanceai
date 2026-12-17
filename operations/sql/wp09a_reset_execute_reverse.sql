-- Reverse of wp09a_reset_execute.sql: the request executes nothing again (WP-09a increment D1): the executor, the
-- company tables' DELETE grants of the backup owner, the archive and deletion states, the guards' reset exception and the
-- functions and descriptions of increment D1. Refused (E-RESET-LOG-HISTORY) once the reset log holds a row, as the
-- reverse of increment D1: that log is kept (FU-33 (b) step 7), so such a database is not migrated back.
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_reset_log) THEN
    RAISE EXCEPTION 'E-RESET-LOG-HISTORY: public.tfai_reset_log holds rows; this database is not migrated back';
  END IF;
END
$chk$;

UPDATE public.tfai_tool SET description =
  'Second confirmation of a verified request: the company''s legal name typed exactly, the backup set and preview '
  || 'hash, and a sign-in of the last five minutes; the company''s data is compared with the snapshot first. In this '
  || 'build the request ends here and nothing is cleared.'
 WHERE name = 'reset_confirm';
UPDATE public.tfai_tool SET description = 'The caller''s companies (company switcher).' WHERE name = 'company_list';

GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
DROP FUNCTION tfai_bk.reset_execute(uuid);
CREATE OR REPLACE FUNCTION tfai_bk.installation_year_end() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT CASE WHEN count(*) > 0 AND count(ye) = count(*) AND count(DISTINCT ye) = 1 THEN min(ye) END
    FROM (SELECT (SELECT lpad(v.content #>> '{fiscal,F-050}', 2, '0') || '-' || lpad(v.content #>> '{fiscal,F-051}', 2, '0')
                    FROM public.tfai_settings_version v
                   WHERE v.company_id = c.id AND v.state = 'ACCEPTED'
                     AND (v.content #>> '{fiscal,F-050}') ~ '^[0-9]{1,2}$' AND (v.content #>> '{fiscal,F-051}') ~ '^[0-9]{1,2}$') AS ye
            FROM public.tfai_company c WHERE c.purpose = 'ORDINARY') q
$f$;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;
REVOKE UPDATE (workspace_state, archived_at) ON public.tfai_company FROM tfai_bk_owner;
DO $grant$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname::text AS tbl FROM pg_class c
            WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relrowsecurity
              AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id'
                                                         AND NOT a.attisdropped)
            ORDER BY 1 LOOP
    EXECUTE format('REVOKE DELETE ON public.%I FROM tfai_bk_owner', r.tbl);
  END LOOP;
END
$grant$;

SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_audit_immutable(), public.tfai_h2_append_only(), public.tfai_drive_root_guard(),
  public.tfai_sweep_run_guard(), public.tfai_source_blob_immutable() TO tfai_migrator;
RESET ROLE;
DROP TRIGGER tfai_audit_no_delete ON public.tfai_audit_event;
DROP TRIGGER tfai_audit_no_update_delete ON public.tfai_audit_event;
CREATE TRIGGER tfai_audit_no_update_delete BEFORE DELETE OR UPDATE ON public.tfai_audit_event
  FOR EACH ROW EXECUTE FUNCTION public.tfai_audit_immutable();
DROP TRIGGER tfai_backup_attestation_no_delete ON public.tfai_backup_attestation;
DROP TRIGGER tfai_backup_attestation_immutable ON public.tfai_backup_attestation;
CREATE TRIGGER tfai_backup_attestation_immutable BEFORE DELETE OR UPDATE ON public.tfai_backup_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_backup_coverage_no_delete ON public.tfai_backup_coverage;
DROP TRIGGER tfai_backup_coverage_immutable ON public.tfai_backup_coverage;
CREATE TRIGGER tfai_backup_coverage_immutable BEFORE DELETE OR UPDATE ON public.tfai_backup_coverage
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_custody_binding_no_delete ON public.tfai_custody_binding;
DROP TRIGGER tfai_custody_binding_append_only ON public.tfai_custody_binding;
CREATE TRIGGER tfai_custody_binding_append_only BEFORE DELETE OR UPDATE ON public.tfai_custody_binding
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
DROP TRIGGER tfai_custody_observation_no_delete ON public.tfai_custody_observation;
DROP TRIGGER tfai_custody_observation_append_only ON public.tfai_custody_observation;
CREATE TRIGGER tfai_custody_observation_append_only BEFORE DELETE OR UPDATE ON public.tfai_custody_observation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
DROP TRIGGER tfai_drive_root_no_delete ON public.tfai_drive_root;
DROP TRIGGER tfai_drive_root_guard ON public.tfai_drive_root;
CREATE TRIGGER tfai_drive_root_guard BEFORE DELETE OR UPDATE ON public.tfai_drive_root
  FOR EACH ROW EXECUTE FUNCTION public.tfai_drive_root_guard();
DROP TRIGGER tfai_export_no_delete ON public.tfai_export;
DROP TRIGGER tfai_export_immutable ON public.tfai_export;
CREATE TRIGGER tfai_export_immutable BEFORE DELETE OR UPDATE ON public.tfai_export
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_export_completion_no_delete ON public.tfai_export_completion;
DROP TRIGGER tfai_export_completion_immutable ON public.tfai_export_completion;
CREATE TRIGGER tfai_export_completion_immutable BEFORE DELETE OR UPDATE ON public.tfai_export_completion
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_export_destination_no_delete ON public.tfai_export_destination;
DROP TRIGGER tfai_export_destination_immutable ON public.tfai_export_destination;
CREATE TRIGGER tfai_export_destination_immutable BEFORE DELETE OR UPDATE ON public.tfai_export_destination
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_export_entry_no_delete ON public.tfai_export_entry;
DROP TRIGGER tfai_export_entry_immutable ON public.tfai_export_entry;
CREATE TRIGGER tfai_export_entry_immutable BEFORE DELETE OR UPDATE ON public.tfai_export_entry
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_export_item_no_delete ON public.tfai_export_item;
DROP TRIGGER tfai_export_item_immutable ON public.tfai_export_item;
CREATE TRIGGER tfai_export_item_immutable BEFORE DELETE OR UPDATE ON public.tfai_export_item
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_export_readback_no_delete ON public.tfai_export_readback;
DROP TRIGGER tfai_export_readback_immutable ON public.tfai_export_readback;
CREATE TRIGGER tfai_export_readback_immutable BEFORE DELETE OR UPDATE ON public.tfai_export_readback
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
DROP TRIGGER tfai_source_batch_no_delete ON public.tfai_source_batch;
DROP TRIGGER tfai_source_batch_append_only ON public.tfai_source_batch;
CREATE TRIGGER tfai_source_batch_append_only BEFORE DELETE OR UPDATE ON public.tfai_source_batch
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
DROP TRIGGER tfai_reset_request_executed ON public.tfai_reset_request;
DROP TRIGGER tfai_source_record_no_delete ON public.tfai_source_record;
CREATE TRIGGER tfai_source_record_no_delete BEFORE DELETE ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_blob_immutable();
DROP TRIGGER tfai_sweep_run_no_delete ON public.tfai_sweep_run;
DROP TRIGGER tfai_sweep_run_guard ON public.tfai_sweep_run;
CREATE TRIGGER tfai_sweep_run_guard BEFORE DELETE OR UPDATE ON public.tfai_sweep_run
  FOR EACH ROW EXECUTE FUNCTION public.tfai_sweep_run_guard();
DROP TRIGGER tfai_verification_receipt_no_delete ON public.tfai_verification_receipt;
DROP TRIGGER tfai_verification_receipt_append_only ON public.tfai_verification_receipt;
CREATE TRIGGER tfai_verification_receipt_append_only BEFORE DELETE OR UPDATE ON public.tfai_verification_receipt
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_audit_immutable(), public.tfai_h2_append_only(), public.tfai_drive_root_guard(),
  public.tfai_sweep_run_guard(), public.tfai_source_blob_immutable() FROM tfai_migrator;
RESET ROLE;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_reset_log_step() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_step text;
BEGIN
  IF TG_OP = 'INSERT' OR NEW.state IS DISTINCT FROM OLD.state THEN
    v_step := NEW.state;
  ELSIF NEW.preview_at IS DISTINCT FROM OLD.preview_at THEN
    v_step := 'PREVIEWED';
  ELSE
    RETURN NULL;
  END IF;
  INSERT INTO public.tfai_reset_log (request_id, subject_company, legal_name, action, scope, user_id, step, set_id,
                                     drive_location, manifest_sha256, verification_sha256, detail)
  VALUES (NEW.request_id, NEW.subject_company, NEW.legal_name, NEW.action, NEW.scope, NEW.user_id, v_step, NEW.set_id,
          CASE WHEN NEW.set_id IS NOT NULL THEN 'TFAI-Backups/' || NEW.set_id || '/' END,
          NEW.verification ->> 'manifest_sha256', NEW.verification_sha256,
          jsonb_strip_nulls(jsonb_build_object(
            'code', CASE WHEN v_step IN ('CANCELLED', 'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN NEW.detail ->> 'code' END,
            'reason', CASE WHEN v_step IN ('CANCELLED', 'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN NEW.detail ->> 'reason' END,
            'tables', CASE WHEN v_step IN ('ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN NEW.detail -> 'tables' END,
            'snapshot_sha256', NEW.snapshot_sha256, 'audit_max_id', NEW.audit_max_id,
            'preview_sha256', CASE WHEN v_step IN ('PREVIEWED', 'CONFIRMED') THEN NEW.preview_sha256 END,
            'counts', CASE WHEN v_step IN ('PREVIEWED', 'CONFIRMED') THEN NEW.preview -> 'classes' END,
            'cleared', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared' END)));
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_reset_status_json() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'company_id', public.tfai_ctx_company_id(),
    'frozen', EXISTS (SELECT 1 FROM public.tfai_reset_request r WHERE r.subject_company = public.tfai_ctx_company_id()
                         AND r.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')),
    'requests', (SELECT coalesce(jsonb_agg(public.tfai_reset_json(q.request_id) ORDER BY q.requested_at DESC, q.request_id), '[]')
                   FROM (SELECT r.request_id, r.requested_at FROM public.tfai_reset_request r
                          WHERE r.subject_company = public.tfai_ctx_company_id()
                          ORDER BY r.requested_at DESC, r.request_id LIMIT 20) q))
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_reset_open(p_action text, p_scope text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_id uuid;
BEGIN
  IF v_cid IS NULL THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  -- the backup of step 2 needs a registered public key and an active backup agent (FU-7)
  IF NOT tfai_bk.reset_ready() THEN
    RAISE EXCEPTION 'E-RESET-NO-BACKUP' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_lock_company_for_membership();
  PERFORM public.tfai_reset_expire(v_cid);
  IF EXISTS (SELECT 1 FROM public.tfai_reset_request
              WHERE subject_company = v_cid AND state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')) THEN
    RAISE EXCEPTION 'E-RESET-OPEN' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_reset_request (subject_company, legal_name, action, scope, user_id, instance_epoch, state,
                                         requested_at)
  SELECT v_cid, c.legal_name, p_action, p_scope, public.tfai_ctx_user_id(), i.instance_epoch, 'REQUESTED',
         public.tfai_clock()
    FROM public.tfai_company c CROSS JOIN public.tfai_instance i WHERE c.id = v_cid AND i.id = 1
  RETURNING request_id INTO v_id;
  PERFORM public.tfai_audit('RESET_REQUESTED', 'reset_request:' || v_id,
                            jsonb_build_object('action', p_action, 'scope', p_scope));
  RETURN jsonb_build_object('request', public.tfai_reset_json(v_id));
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_reset_preview_make(p_request uuid) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_reset_request;
  v_now timestamptz := public.tfai_clock();
  v jsonb;
BEGIN
  PERFORM public.tfai_reset_expire(public.tfai_ctx_company_id());
  SELECT * INTO r FROM public.tfai_reset_request
   WHERE request_id = p_request AND subject_company = public.tfai_ctx_company_id() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF r.state NOT IN ('REQUESTED', 'BACKED_UP', 'VERIFIED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-CLOSED', 'request', public.tfai_reset_json(r.request_id));
  END IF;
  IF r.state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-RESET-NOT-VERIFIED' USING ERRCODE = 'TFA01';
  END IF;
  SELECT jsonb_build_object(
           'request_id', r.request_id, 'company_id', r.subject_company, 'legal_name', r.legal_name, 'action', r.action,
           'scope', r.scope, 'set_id', r.set_id, 'drive_location', 'TFAI-Backups/' || r.set_id || '/',
           'snapshot_sha256', r.snapshot_sha256, 'verification_sha256', r.verification_sha256,
           'clears_records', r.action IN ('RESET', 'DELETE'), 'removes_company', r.action = 'DELETE',
           'drive_originals', 'KEPT',
           'tables', coalesce(jsonb_agg(jsonb_build_object('table', t.k, 'class', t.v ->> 'class',
                                                           'rows', (t.v ->> 'rows')::bigint) ORDER BY t.k COLLATE "C"), '[]'),
           'classes', (SELECT coalesce(jsonb_object_agg(c.class, c.n), '{}') FROM (
                         SELECT x.v ->> 'class' AS class, sum((x.v ->> 'rows')::bigint) AS n
                           FROM jsonb_each(r.snapshot -> 'tables') x(k, v) GROUP BY 1) c),
           'total_rows', coalesce(sum((t.v ->> 'rows')::bigint), 0),
           'prepared_at', v_now)
    INTO v FROM jsonb_each(r.snapshot -> 'tables') t(k, v);
  UPDATE public.tfai_reset_request
     SET preview = v, preview_sha256 = encode(sha256(convert_to(v::text, 'UTF8')), 'hex'), preview_at = v_now
   WHERE request_id = p_request;
  PERFORM public.tfai_audit('RESET_PREVIEWED', 'reset_request:' || p_request,
                            jsonb_build_object('preview_sha256', encode(sha256(convert_to(v::text, 'UTF8')), 'hex')));
  RETURN jsonb_build_object('preview', v, 'preview_sha256', encode(sha256(convert_to(v::text, 'UTF8')), 'hex'),
                            'confirm_by', v_now + interval '15 minutes');
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_reset_confirm_do(p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_reset_request;
  v_now timestamptz := public.tfai_clock();
  v_bad jsonb;
  v_id uuid := public.tfai_reset_id(p -> 'request_id');
BEGIN
  PERFORM public.tfai_lock_company_for_membership();
  PERFORM public.tfai_reset_expire(public.tfai_ctx_company_id());
  SELECT * INTO r FROM public.tfai_reset_request
   WHERE request_id = v_id AND subject_company = public.tfai_ctx_company_id() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF r.state NOT IN ('REQUESTED', 'BACKED_UP', 'VERIFIED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-CLOSED', 'request', public.tfai_reset_json(r.request_id));
  END IF;
  IF r.state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-RESET-NOT-VERIFIED' USING ERRCODE = 'TFA01';
  END IF;
  IF p ->> 'set_id' IS DISTINCT FROM r.set_id::text THEN
    PERFORM public.tfai_refuse('E-RESET-BINDING', jsonb_build_object('field', 'set_id'));
  END IF;
  IF r.preview_sha256 IS NULL OR p ->> 'preview_sha256' IS DISTINCT FROM r.preview_sha256 THEN
    PERFORM public.tfai_refuse('E-RESET-PREVIEW-CHANGED', jsonb_build_object('field', 'preview_sha256'));
  END IF;
  IF v_now > r.preview_at + interval '15 minutes' THEN
    RAISE EXCEPTION 'E-RESET-CONFIRM-EXPIRED' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_field_require('F-133', p -> 'typed_name');
  IF p ->> 'typed_name' IS DISTINCT FROM r.legal_name THEN
    PERFORM public.tfai_refuse('E-RESET-NAME-MISMATCH', jsonb_build_object('rule', 'F-133'));
  END IF;
  v_bad := tfai_bk.reset_stale(v_id);
  IF jsonb_array_length(v_bad) > 0 THEN
    UPDATE public.tfai_reset_request SET state = 'ABORTED_STALE', closed_at = v_now,
           detail = detail || jsonb_build_object('code', 'E-RESET-STALE-BACKUP', 'tables', v_bad,
                                                 'reason', 'the company''s data differs from the backup snapshot')
     WHERE request_id = v_id;
    PERFORM public.tfai_audit('RESET_STALE', 'reset_request:' || v_id, jsonb_build_object('tables', v_bad));
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-STALE-BACKUP', 'tables', v_bad,
                              'request', public.tfai_reset_json(v_id));
  END IF;
  UPDATE public.tfai_reset_request SET state = 'CONFIRMED', confirmed_at = v_now, closed_at = v_now,
         detail = detail || jsonb_build_object('cleared', false)
   WHERE request_id = v_id;
  PERFORM public.tfai_audit('RESET_CONFIRMED', 'reset_request:' || v_id,
                            jsonb_build_object('set_id', r.set_id, 'preview_sha256', r.preview_sha256, 'cleared', false));
  RETURN jsonb_build_object('outcome', 'CONFIRMED', 'cleared', false,
                            'note', 'This build ends the request at FSD FU-33 (b) step 5: nothing was cleared.',
                            'request', public.tfai_reset_json(v_id));
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_tool_company_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('companies', coalesce(jsonb_agg(jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name,
           'workspace_state', c.workspace_state, 'role', m.role) ORDER BY c.legal_name, c.id), '[]'))
    FROM public.tfai_company c JOIN public.tfai_membership m ON m.company_id = c.id
   WHERE m.user_id = public.tfai_ctx_user_id() AND m.status = 'ACTIVE'
$fn$;

DROP FUNCTION public.tfai_reset_clearing(uuid), public.tfai_reset_effect(text, text), public.tfai_company_write_block(uuid),
  public.tfai_reset_request_executed_guard();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_reset_request DROP CONSTRAINT tfai_reset_request_executed;
ALTER TABLE public.tfai_reset_request DROP COLUMN executed_xid;
ALTER TABLE public.tfai_company DROP CONSTRAINT tfai_company_archived_state;
ALTER TABLE public.tfai_company DROP COLUMN archived_at;
ALTER TABLE public.tfai_company DROP CONSTRAINT tfai_company_state;
ALTER TABLE public.tfai_company ADD CONSTRAINT tfai_company_state CHECK (workspace_state IN ('OWNER_PENDING', 'ACTIVE'));
