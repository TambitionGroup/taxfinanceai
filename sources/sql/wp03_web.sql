-- WP-03 increment F1, K3 side of the R1a web views (FSD 1.0 Part B FU-11 item 0, FU-3 item 2, FU-21, FU-32 item 5;
-- INT-015, EXC-005, NFR-021; decision TFAI-DEC-R1A-002; build note D-39 to D-42).
--
--   web channel tool list         tfai_call_entry_app gains the seven tools of the three WP-03 views: Confirmation
--                                 (extraction_get, extraction_confirm), Worklist and exceptions (exception_list) and
--                                 Trace (workpaper_list, workpaper_get, figure_trace, and figure_attest: R1A2-REV-007). Raising, resolving or
--                                 dispositioning an exception, submitting an extraction and parse requests stay in the
--                                 AI chat.
--   extraction_get review list    with {"review": "NEEDS_CONFIRMATION"} and no record or source: the active records of
--                                 the selected company with values that still need the user's confirmation, newest
--                                 first (at most 100), each with its count of such values. The Confirmation view lists
--                                 them; the record and source forms are unchanged.
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 16.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. the web channel's tool list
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
  -- and Bind the automation agent; WP-03 (FU-11 item 0, FU-3, FU-21, FU-32): the Confirmation view
  -- (extraction_get, extraction_confirm), the Worklist and exceptions view (exception_list) and the Trace view
  -- (workpaper_list, workpaper_get, figure_trace; figure_attest, R1A2-REV-007)
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel',
                                  'backup_status', 'intake_status', 'intake_request', 'intake_cancel',
                                  'agent_bind', 'extraction_get', 'extraction_confirm', 'exception_list',
                                  'workpaper_list', 'workpaper_get', 'figure_trace', 'figure_attest') THEN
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

-- ---------------------------------------------------------------------------- 2. extraction_get: the review list
-- extraction_get: one record, the records of a source (newest first), or the active records of the company whose
-- values still need the user's confirmation (review NEEDS_CONFIRMATION; the Confirmation view's list)
CREATE OR REPLACE FUNCTION public.tfai_extraction_get_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_rec uuid := public.tfai_uuid(p ->> 'record_id');
  v_src uuid := public.tfai_uuid(p ->> 'source_id');
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p ? 'review' THEN
    IF p ->> 'review' IS DISTINCT FROM 'NEEDS_CONFIRMATION' OR p ? 'record_id' OR p ? 'source_id' THEN
      RAISE EXCEPTION 'E-INPUT-FILTER' USING ERRCODE = 'TFA01';
    END IF;
    RETURN jsonb_build_object('records', coalesce((
      SELECT jsonb_agg(jsonb_build_object('record_id', q.id, 'source_id', q.source_id, 'kind', q.kind,
                                          'method', q.method, 'binding', q.binding, 'created_at', q.created_at,
                                          'pending', q.pending) ORDER BY q.seq DESC)
        FROM (SELECT r.id, r.source_id, r.kind, r.method, r.binding, r.created_at, r.seq,
                     (SELECT count(*) FROM public.tfai_extracted_value v
                       WHERE v.company_id = r.company_id AND v.record_id = r.id AND v.present
                         AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id)) AS pending
                FROM public.tfai_extraction_record r
               WHERE r.company_id = p_company AND r.state = 'ACTIVE'
                 AND EXISTS (SELECT 1 FROM public.tfai_extracted_value v
                              WHERE v.company_id = r.company_id AND v.record_id = r.id AND v.present
                                AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id))
               ORDER BY r.seq DESC LIMIT 100) q), '[]'::jsonb));
  END IF;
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

UPDATE public.tfai_tool SET params = '{record_id,source_id,review}',
  description = 'The extraction records of a source document (or one record): method, binding, checks, and each value '
    || 'with its locator, state and whether it may be used. With review NEEDS_CONFIRMATION and no record or source: '
    || 'the records whose values still wait for the user''s confirmation.'
 WHERE name = 'extraction_get';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 16;
UPDATE public.tfai_instance SET schema_head = 16;
