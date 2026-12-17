-- Reverse of wp09a_reset_records.sql: back to increment D2 (the readable copy, the Daily Log queue with its two signed
-- tools and the status tool removed; the functions of increments C, D1 and D2 as they were). Refused
-- (E-RESET-LOG-HISTORY) once the reset log holds a row, as the reverses of increments D1 and D2: that log and the Daily
-- Log entries made from it are kept (FU-33 (b) step 7), so such a database is not migrated back. The queue holds an entry
-- only for a request the log holds, so it is empty too.
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_reset_log) OR EXISTS (SELECT 1 FROM public.tfai_daily_log_queue) THEN
    RAISE EXCEPTION 'E-RESET-LOG-HISTORY: public.tfai_reset_log holds rows; this database is not migrated back';
  END IF;
END
$chk$;

UPDATE public.tfai_tool SET description = 'The company''s reset, archive and deletion requests: state, backup set, '
  || 'restore verification, preview and deadlines.' WHERE name = 'reset_status';
DELETE FROM public.tfai_tool WHERE name = 'backup_status';

-- the Operator function of increment D1
CREATE OR REPLACE FUNCTION tfai_bk.reset_verify(p_request uuid, p_record jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  r public.tfai_reset_request; s record; v_comp jsonb; v_bad jsonb; v_why text; v_now timestamptz := public.tfai_clock();
  v_res jsonb; v_form text;
BEGIN
  PERFORM public.tfai_reset_expire(NULL);
  SELECT * INTO r FROM public.tfai_reset_request WHERE request_id = p_request FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-NOT-FOUND'); END IF;
  IF r.state <> 'BACKED_UP' THEN RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-STATE', 'state', r.state); END IF;
  IF jsonb_typeof(p_record) IS DISTINCT FROM 'object'
     OR (p_record ->> 'format') IS DISTINCT FROM 'TFAI-RESTORE-VERIFICATION-1' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BK-FORMAT');
  END IF;
  IF (p_record ->> 'set_id') IS DISTINCT FROM r.set_id::text THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-SET', 'set_id', r.set_id);
  END IF;
  v_comp := p_record -> 'company_digests' -> (r.subject_company::text);
  IF jsonb_typeof(v_comp) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-COMPANY', 'company_id', r.subject_company);
  END IF;
  v_form := tfai_bk.reset_record_problem(p_record);
  IF v_form IS NOT NULL THEN  -- W9A2-REV-001: an incomplete record is refused; the request waits
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-RECORD', 'reason', v_form);
  END IF;
  SELECT b.state, b.manifest_sha256, b.data_sha256, b.manifest -> 'instance' ->> 'instance_uid' AS uid INTO s
    FROM tfai_bk.backup_set b WHERE b.set_id = r.set_id;
  IF s.state IS NULL OR s.state NOT IN ('COMPLETE', 'RELEASED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-SET-NOT-IN-DRIVE', 'set_state', s.state);
  END IF;
  v_bad := tfai_bk.digest_diff(r.snapshot, v_comp);
  v_why := CASE
    WHEN (p_record ->> 'result') IS DISTINCT FROM 'VERIFIED' THEN 'the restore was not verified'
    WHEN EXISTS (SELECT 1 FROM jsonb_each(p_record -> 'checks') c WHERE c.value IS DISTINCT FROM 'true'::jsonb)
      THEN 'a restore check failed'
    WHEN (p_record ->> 'manifest_sha256') IS DISTINCT FROM s.manifest_sha256 THEN 'the restored manifest is not the set''s'
    WHEN (p_record ->> 'source_instance_uid') IS DISTINCT FROM s.uid THEN 'the restored set is of another installation'
    WHEN (p_record ->> 'data_sha256') IS DISTINCT FROM s.data_sha256 THEN 'the restored rows are not the set''s'
    WHEN jsonb_array_length(v_bad) > 0 THEN 'the restored company differs from the snapshot'
  END;
  IF v_why IS NOT NULL THEN
    UPDATE public.tfai_reset_request SET state = 'ABORTED_BACKUP_UNVERIFIED', closed_at = v_now,
           detail = detail || jsonb_build_object('code', 'E-RESET-VERIFY-MISMATCH', 'reason', v_why, 'tables', v_bad)
     WHERE request_id = p_request;
    v_res := jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-MISMATCH', 'reason', v_why, 'tables', v_bad,
                                'state', 'ABORTED_BACKUP_UNVERIFIED');
  ELSE
    UPDATE public.tfai_reset_request SET state = 'VERIFIED', verification = p_record,
           verification_sha256 = encode(sha256(convert_to(p_record::text, 'UTF8')), 'hex'), verified_at = v_now
     WHERE request_id = p_request;
    UPDATE tfai_bk.backup_set SET restore_verified_at = coalesce(restore_verified_at, v_now) WHERE set_id = r.set_id;
    v_res := jsonb_build_object('ok', true, 'state', 'VERIFIED', 'set_id', r.set_id,
                                'verification_sha256', encode(sha256(convert_to(p_record::text, 'UTF8')), 'hex'));
  END IF;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'RESET_VERIFY', 'reset_request:' || p_request, v_res);
  RETURN v_res || jsonb_build_object('request_id', p_request);
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.reset_verify(uuid, jsonb) FROM PUBLIC;

GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
-- the six signed tools of increment C
CREATE OR REPLACE FUNCTION tfai_bk.agent_args_ok(p_method text, p_body text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE b jsonb; v_allowed text[];
BEGIN
  IF p_body IS NULL THEN RETURN false; END IF;
  BEGIN
    b := p_body::jsonb;
  EXCEPTION WHEN invalid_text_representation OR untranslatable_character OR character_not_in_repertoire THEN
    RETURN false;
  END;
  IF jsonb_typeof(b) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_allowed := CASE p_method
    WHEN 'agent_backup_begin' THEN ARRAY['company_id', 'batch']
    WHEN 'agent_backup_part' THEN ARRAY['company_id', 'set_id', 'table', 'part_no']
    WHEN 'agent_backup_manifest' THEN ARRAY['company_id', 'set_id']
    WHEN 'agent_backup_complete' THEN ARRAY['company_id', 'set_id', 'report']
    WHEN 'agent_backup_release' THEN ARRAY['company_id', 'set_id', 'drive']
    WHEN 'agent_backup_prune' THEN ARRAY['company_id', 'set_id', 'manifest_sha256', 'trashed'] END;
  IF v_allowed IS NULL OR EXISTS (SELECT 1 FROM jsonb_object_keys(b) k WHERE k <> ALL (v_allowed)) THEN
    RETURN false;
  END IF;
  IF p_method = 'agent_backup_begin' THEN
    RETURN tfai_bk.json_int(b -> 'batch');
  ELSIF p_method = 'agent_backup_part' THEN
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'table') IS NOT DISTINCT FROM 'string'
           AND coalesce((b ->> 'table') ~ '^[a-z_][a-z0-9_]{0,62}$', false) AND tfai_bk.json_int(b -> 'part_no');
  ELSIF p_method = 'agent_backup_manifest' THEN
    RETURN jsonb_typeof(b -> 'set_id') IS NOT DISTINCT FROM 'null' OR tfai_bk.json_uuid(b -> 'set_id');
  ELSIF p_method = 'agent_backup_complete' THEN
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'report') IS NOT DISTINCT FROM 'object';
  ELSIF p_method = 'agent_backup_prune' THEN
    -- "trashed", when present, is true: K4 reports that it moved the authorized set's folder to the Drive trash
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'manifest_sha256') IS NOT DISTINCT FROM 'string'
           AND coalesce((b ->> 'manifest_sha256') ~ '^[0-9a-f]{64}$', false)
           AND coalesce(b -> 'trashed', 'true'::jsonb) = 'true'::jsonb;
  ELSE
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'drive') IS NOT DISTINCT FROM 'object';
  END IF;
END
$f$;

CREATE OR REPLACE FUNCTION tfai_bk.agent_entry(p_method text, p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_chk jsonb; v_agent uuid; b jsonb; v_res jsonb; v_c bytea; v_msg text; v_code text;
BEGIN
  v_chk := public.tfai_agent_check(p_binding, p_method, 'INSTALLATION', p_env, p_body,
                                   tfai_bk.agent_args_ok(p_method, p_body));
  IF (v_chk ->> 'ok') IS DISTINCT FROM 'true' THEN RETURN v_chk; END IF;
  v_agent := (v_chk ->> 'agent_id')::uuid;
  b := v_chk -> 'body';
  IF p_method = 'agent_backup_begin' THEN PERFORM tfai_bk.abandon_revoked(v_agent); END IF;
  BEGIN
    IF p_method = 'agent_backup_begin' THEN
      v_res := tfai_bk.begin(v_agent, (b ->> 'batch')::integer);
    ELSIF p_method = 'agent_backup_part' THEN
      v_c := tfai_bk.part(v_agent, (b ->> 'set_id')::uuid, b ->> 'table', (b ->> 'part_no')::integer);
      v_res := jsonb_build_object('set_id', b ->> 'set_id', 'table', b ->> 'table', 'part_no', (b ->> 'part_no')::integer,
                                  'cipher_sha256', encode(sha256(v_c), 'hex'),
                                  'cipher_b64', translate(encode(v_c, 'base64'), E'\n', ''));
    ELSIF p_method = 'agent_backup_manifest' THEN
      IF jsonb_typeof(b -> 'set_id') = 'string' THEN
        v_res := jsonb_build_object('set_id', b ->> 'set_id',
                                    'manifest_text', tfai_bk.manifest(v_agent, (b ->> 'set_id')::uuid));
      ELSE
        v_res := tfai_bk.staged(v_agent);
      END IF;
    ELSIF p_method = 'agent_backup_complete' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.complete(v_agent, (b ->> 'set_id')::uuid, b -> 'report'));
    ELSIF p_method = 'agent_backup_release' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.release(v_agent, (b ->> 'set_id')::uuid, b -> 'drive'));
    ELSIF p_method = 'agent_backup_prune' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.prune(v_agent, (b ->> 'set_id')::uuid, b ->> 'manifest_sha256',
                                                           coalesce((b ->> 'trashed')::boolean, false)));
    ELSE
      RAISE EXCEPTION 'E-AGENT-MALFORMED: unknown tool %', p_method;  -- not reachable: agent_args_ok
    END IF;
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    v_code := btrim(split_part(v_msg, ':', 1));
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
    VALUES (v_agent, 'REFUSED', CASE WHEN tfai_bk.json_uuid(b -> 'set_id') THEN (b ->> 'set_id')::uuid END,
            jsonb_build_object('code', v_code, 'method', p_method));
    RETURN jsonb_build_object('ok', false, 'code', v_code,
                              'detail', nullif(btrim(substr(v_msg, length(split_part(v_msg, ':', 1)) + 2)), ''));
  END;
  RETURN jsonb_build_object('ok', true, 'result', v_res);
END
$f$;
DROP FUNCTION tfai_bk.agent_daily_log_next(jsonb, jsonb, text), tfai_bk.agent_daily_log_ack(jsonb, jsonb, text),
  tfai_bk.daily_log_next(uuid, integer), tfai_bk.daily_log_ack(uuid, bigint, text), tfai_bk.status_sets();
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- the functions of increments D1 and D2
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
  -- WP-09a (FU-33, S12): the reset, archive and deletion requests of the selected company
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel') THEN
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
            'cleared', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared' END,
            'cleared_rows', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared_rows' END,
            'cleared_total', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared_total' END,
            'company_state', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'company_state' END,
            'archived', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'archived' END)));
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_reset_json(p_request uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object(
           'request_id', r.request_id, 'company_id', r.subject_company, 'legal_name', r.legal_name, 'action', r.action,
           'scope', r.scope, 'state', r.state, 'requested_at', r.requested_at,
           'backup_due', CASE WHEN r.state = 'REQUESTED' THEN r.requested_at + interval '24 hours' END,
           'set_id', r.set_id,
           'drive_location', CASE WHEN r.set_id IS NOT NULL THEN 'TFAI-Backups/' || r.set_id || '/' END,
           'snapshot_sha256', r.snapshot_sha256, 'backed_up_at', r.backed_up_at,
           'verification_due', CASE WHEN r.state = 'BACKED_UP' THEN r.backed_up_at + interval '24 hours' END,
           'verification_sha256', r.verification_sha256, 'verified_at', r.verified_at,
           'preview_sha256', r.preview_sha256, 'preview_at', r.preview_at,
           'confirm_by', CASE WHEN r.state = 'VERIFIED' THEN r.preview_at + interval '15 minutes' END,
           'confirmed_at', r.confirmed_at, 'closed_at', r.closed_at,
           'overdue', CASE WHEN r.state = 'REQUESTED' THEN public.tfai_clock() > r.requested_at + interval '24 hours'
                           WHEN r.state = 'BACKED_UP' THEN public.tfai_clock() > r.backed_up_at + interval '24 hours' END,
           'code', r.detail ->> 'code', 'reason', r.detail ->> 'reason', 'tables', r.detail -> 'tables',
           'cleared', r.detail -> 'cleared'))
    FROM public.tfai_reset_request r WHERE r.request_id = p_request
$fn$;
DROP FUNCTION public.tfai_tool_backup_status(jsonb), public.tfai_backup_status_json(),
  public.tfai_reset_copy_json(jsonb), public.tfai_daily_log_entry(public.tfai_reset_request);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_daily_log_queue';
DROP TABLE public.tfai_daily_log_queue;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_daily_log_queue_guard();
RESET ROLE;
