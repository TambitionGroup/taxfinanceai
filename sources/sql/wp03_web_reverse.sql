-- Reverse of wp03_web.sql: the web channel's tool list as WP-02 left it, extraction_get without the review list;
-- schema head 15. Nothing is stored by the forward migration, so the reverse is never refused.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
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
  -- and reset log (backup_status); WP-02 (FU-1 step 3, FU-2 "Status"): the Inbox view's status, Process Inbox, Cancel
  -- and Bind the automation agent
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel',
                                  'backup_status', 'intake_status', 'intake_request', 'intake_cancel',
                                  'agent_bind') THEN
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

-- extraction_get: one record, or the records of a source (newest first)
CREATE OR REPLACE FUNCTION public.tfai_extraction_get_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_rec uuid := public.tfai_uuid(p ->> 'record_id');
  v_src uuid := public.tfai_uuid(p ->> 'source_id');
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF v_rec IS NOT NULL THEN
    PERFORM 1 FROM public.tfai_extraction_record WHERE company_id = p_company AND id = v_rec;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    RETURN jsonb_build_object('records', jsonb_build_array(public.tfai_extraction_json(v_rec)));
  END IF;
  IF v_src IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM 1 FROM public.tfai_source_record WHERE company_id = p_company AND id = v_src;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('records', coalesce((SELECT jsonb_agg(public.tfai_extraction_json(r.id) ORDER BY r.seq DESC)
                                                   FROM public.tfai_extraction_record r
                                                  WHERE r.company_id = p_company AND r.source_id = v_src), '[]'::jsonb));
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET params = '{record_id,source_id}',
  description = 'The extraction records of a source document (or one record): method, binding, checks, and each value with its '
    || 'locator, state and whether it may be used.'
 WHERE name = 'extraction_get';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 15;
UPDATE public.tfai_instance SET schema_head = 15;
