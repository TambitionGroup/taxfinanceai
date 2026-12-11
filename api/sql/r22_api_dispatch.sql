-- REV-022 H2I-B07 (TFAI-MVP-REV-CHATGPT-022): the call contract becomes tfai_api_dispatch(tool, cred, input, channel),
-- the B-19 / S03R-07 contract unchanged plus two steps: an APP call needs the live web session of this user and
-- connection, checked and locked in the call's transaction (H2I-B06); after a successful write the call itself
-- records its channel (APP or MCP with the OAuth client id) as the authenticated user in the validated company
-- context. There is no separate channel writer. tfai_api_call is the dispatcher without a channel (local runtime).
-- Executed by tfai_migrator; the functions are owned by tfai_svc.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- H2I-B07: the dispatcher of every tool call. The channel (APP with its web session, or MCP with the OAuth
-- client id) is recorded by the dispatcher itself after the tool succeeded; there is no separate writer.
CREATE FUNCTION public.tfai_api_dispatch(p_tool text, p_cred jsonb, p_input jsonb, p_channel jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t record;
  v_uid bigint;
  v_raw text;
  v_res jsonb;
  v_code text;
  v_msg text;
  v_state text;
  v_subject text;
  v_input jsonb := coalesce(p_input, '{}'::jsonb);
BEGIN
  SELECT * INTO t FROM public.tfai_tool WHERE name = p_tool;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  IF jsonb_typeof(v_input) <> 'object' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT-JSON');
  END IF;
  v_uid := public.tfai_api_authn(p_cred);
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED');
  END IF;
  PERFORM set_config('app.user_id', v_uid::text, true);
  -- REV-013 S03R-07: the authenticated logical connection (session) of this call, for live-run relay
  PERFORM set_config('app.connection_id', (p_cred->>'connection_id')::uuid::text, true);
  PERFORM set_config('app.company_id', '', true);
  -- REV-022 H2I-B06/B07: an APP call needs the live web session of this user and connection, checked and
  -- locked (shared) in this transaction, so a sign-out or expiry cannot slip between check and commit
  IF p_channel->>'kind' = 'APP' AND NOT public.tfai_web_session_verify(p_channel->>'session_token_sha256', v_uid,
                                                                      (p_cred->>'connection_id')::uuid) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION');
  END IF;
  IF t.needs_company THEN
    v_raw := left(coalesce(v_input->>'company_id', ''), 64);
    PERFORM set_config('app.company_id', v_raw, true);
    IF public.tfai_ctx_company_id() IS NULL THEN  -- not an ACTIVE member: same refusal as an absent company
      PERFORM public.tfai_deny('DENY_COMPANY_ACCESS', 'company:' || v_raw, 'E-NOT-FOUND',
                               jsonb_build_object('tool', p_tool));
      RETURN jsonb_build_object('ok', false, 'code', 'E-NOT-FOUND');
    END IF;
  END IF;
  -- instance mode (B-11A): every writer holds the shared backup lock for its whole transaction and
  -- then reads the mode, so a mode change (exclusive lock) waits for in-flight writers and every
  -- later writer sees it (I-14). Mutating tools are refused in MAINTENANCE.
  IF NOT t.read_only THEN
    PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
    SELECT mode INTO v_state FROM public.tfai_instance WHERE id = 1;
    IF v_state = 'MAINTENANCE' THEN
      RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE');
    END IF;
    -- B-19 (§4.11): in a restored instance, a quarantined company (and every company-less writer)
    -- may use only the quarantine allowlist; everything else is refused and audited, never replayed
    IF v_state = 'RESTORED_QUARANTINE' AND NOT t.quarantine_allowed
       AND (NOT t.needs_company OR public.tfai_company_quarantined(public.tfai_ctx_company_id())) THEN
      PERFORM public.tfai_deny(t.deny_action, coalesce(t.subject_prefix, 'company') || ':' ||
                               left(coalesce(v_input->>coalesce(t.subject_key, 'company_id'), 'unknown'), 64),
                               'E-QUAR-FROZEN', jsonb_build_object('tool', p_tool));
      RETURN jsonb_build_object('ok', false, 'code', 'E-QUAR-FROZEN');
    END IF;
    IF t.needs_company AND NOT t.locks_company THEN
      PERFORM public.tfai_lock_company_for_write();
    END IF;
  END IF;
  BEGIN
    EXECUTE format('SELECT public.%I($1)', t.fn) INTO v_res USING v_input;
    -- REV-022 H2I-B07: the channel of a successful write, recorded by the call itself in the same
    -- transaction, as the authenticated user in the validated company context (audit_app_insert)
    IF p_channel IS NOT NULL AND NOT t.read_only THEN
      PERFORM public.tfai_audit('CALL_CHANNEL', 'tool:' || p_tool, jsonb_build_object(
        'channel', CASE WHEN p_channel->>'kind' = 'APP' THEN 'APP' ELSE 'MCP' END,
        'client_id', left(regexp_replace(coalesce(p_channel->>'client_id', ''), '[^A-Za-z0-9._:-]', '', 'g'), 100),
        'connection_id', p_cred->>'connection_id'));
    END IF;
    RETURN jsonb_build_object('ok', true) || coalesce(v_res, '{}'::jsonb);
  EXCEPTION
    WHEN SQLSTATE 'TFA01' THEN
      GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT;
    WHEN insufficient_privilege THEN
      GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
      IF v_msg NOT LIKE '%row-level security policy%' THEN
        RAISE;
      END IF;
      v_code := 'E-AUTH-ROLE';  -- authority no longer holds at write time (S02R-05)
  END;
  v_subject := coalesce(t.subject_prefix, 'company') || ':' ||
               left(coalesce(v_input->>coalesce(t.subject_key, 'company_id'), 'unknown'), 64);
  PERFORM public.tfai_deny(t.deny_action, v_subject, v_code, jsonb_build_object('tool', p_tool));
  RETURN jsonb_build_object('ok', false, 'code', v_code);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_api_call(p_tool text, p_cred jsonb, p_input jsonb) RETURNS jsonb
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_api_dispatch(p_tool, p_cred, p_input, NULL)
$fn$;

REVOKE ALL ON FUNCTION public.tfai_api_dispatch(text, jsonb, jsonb, jsonb), public.tfai_api_call(text, jsonb, jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_api_dispatch(text, jsonb, jsonb, jsonb), public.tfai_api_call(text, jsonb, jsonb)
  TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
