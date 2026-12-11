-- REV-024 H2I-B07 (TFAI-MVP-REV-CHATGPT-024): no runtime-callable function selects a channel. Each channel has its
-- own SECURITY DEFINER entry step with its own authority, and nothing else writes a channel entry:
--   APP (tfai_call_entry_app): the live web session (its token hash, which tfai_app cannot read), the approval
--        allowlist and the binding;
--   MCP (tfai_call_entry_mcp): a proof by the Worker of the verified OAuth grant of this call: HMAC-SHA256 with the
--        channel key (a Worker secret and an Operator-set database key that only tfai_svc reads) over the instance,
--        the client id, the user, the connection, the tool, a timestamp (two minutes) and a single-use nonce; and the
--        binding. A runtime login without the key cannot attribute a call to an MCP client.
-- The dispatcher tfai_api_call (api/sql/r23_api_dispatch.sql) is unchanged: it takes the entry of its transaction
-- and checks the binding and the session after every lock. Executed by tfai_migrator; functions owned by tfai_svc.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DROP FUNCTION public.tfai_web_call(jsonb, text, text, jsonb);
DROP FUNCTION public.tfai_api_call_bound(jsonb, text, jsonb, jsonb);
DROP FUNCTION public.tfai_call_entry_open(text, jsonb, text, jsonb, text);

CREATE FUNCTION public.tfai_call_entry_app(p_binding jsonb, p_token_sha256 text, p_tool text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_web_session;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide') THEN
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
$fn$;

CREATE FUNCTION public.tfai_call_entry_mcp(p_binding jsonb, p_tool text, p_cred jsonb, p_proof jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint;
  v_key bytea;
  v_client text := coalesce(p_proof->>'client_id', '');
  v_nonce text := lower(coalesce(p_proof->>'nonce', ''));
  v_ts text := coalesce(p_proof->>'ts', '');
  v_msg text;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  v_uid := public.tfai_api_authn(p_cred);
  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
  SELECT key INTO v_key FROM public.tfai_channel_key WHERE id = 1;
  IF v_key IS NULL OR jsonb_typeof(p_proof) IS DISTINCT FROM 'object'
     OR v_client !~ '^[A-Za-z0-9._:-]{1,100}$' OR v_nonce !~ '^[0-9a-f]{32,64}$' OR v_ts !~ '^[0-9]{1,12}$'
     OR abs(extract(epoch FROM clock_timestamp()) - v_ts::bigint) > 120
     OR coalesce(p_proof->>'mac', '') !~ '^[0-9a-f]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
  END IF;
  v_msg := concat_ws('|', 'TFAI-MCP-1', (SELECT instance_uid::text FROM public.tfai_instance WHERE id = 1), v_client,
                     v_uid::text, lower(p_cred->>'connection_id'), p_tool, v_ts, v_nonce);
  IF encode(public.tfai_hmac_sha256(v_key, convert_to(v_msg, 'UTF8')), 'hex') <> p_proof->>'mac' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
  END IF;
  DELETE FROM public.tfai_channel_nonce WHERE seen_at < clock_timestamp() - interval '10 minutes';
  INSERT INTO public.tfai_channel_nonce (nonce) VALUES (v_nonce) ON CONFLICT (nonce) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;  -- a replayed proof
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'MCP', p_tool, v_uid, (p_cred->>'connection_id')::uuid, v_client, p_binding, NULL)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true);
END
$fn$;

-- the MCP entry point of the Worker (H-01 binding, the grant proof)
CREATE FUNCTION public.tfai_api_call_bound(p_binding jsonb, p_tool text, p_cred jsonb, p_input jsonb, p_proof jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_call_entry_mcp(p_binding, p_tool, p_cred, p_proof);
BEGIN
  IF NOT (v->>'ok')::boolean THEN RETURN v; END IF;
  RETURN public.tfai_api_call(p_tool, p_cred, p_input);
END
$fn$;

-- the web application's only call path: identity from the live session, approval tools only
CREATE FUNCTION public.tfai_web_call(p_binding jsonb, p_token_sha256 text, p_tool text, p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_call_entry_app(p_binding, p_token_sha256, p_tool);
BEGIN
  IF NOT (v->>'ok')::boolean THEN RETURN v; END IF;
  RETURN public.tfai_api_call(p_tool, v->'cred', p_input);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_call_entry_app(jsonb, text, text), public.tfai_call_entry_mcp(jsonb, text, jsonb, jsonb),
  public.tfai_api_call_bound(jsonb, text, jsonb, jsonb, jsonb), public.tfai_web_call(jsonb, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_call_entry_app(jsonb, text, text), public.tfai_call_entry_mcp(jsonb, text, jsonb, jsonb),
  public.tfai_api_call_bound(jsonb, text, jsonb, jsonb, jsonb), public.tfai_web_call(jsonb, text, text, jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_hmac_sha256(bytea, bytea) TO tfai_svc;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
