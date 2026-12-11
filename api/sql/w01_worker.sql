-- DEV-06E Worker, database side (docs/design/TFAI_Worker_Design.md W-04, W-07).
-- Executed by tfai_migrator; functions owned by tfai_svc.

-- W-04: the Worker opens connections only through tfai_api_signin (SECURITY DEFINER)
GRANT INSERT ON public.tfai_connection TO tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- W-04 Google sign-in. The Worker calls this after verifying the id_token (iss, aud, exp, nonce,
-- email_verified). It binds the Google subject (stored hashed) to an already provisioned, active
-- account with that e-mail: no self-registration, one Google subject per account, a revoked
-- connection stays refused. Returns {ok, user_id, connection_id} or {ok:false, code}.
CREATE FUNCTION public.tfai_api_signin(p_provider text, p_subject_sha256 text, p_email text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c public.tfai_connection;
  v_uid bigint;
BEGIN
  IF p_provider IS DISTINCT FROM 'GOOGLE' OR coalesce(p_subject_sha256, '') !~ '^[0-9a-f]{64}$'
     OR p_subject_sha256 = encode(sha256(''::bytea), 'hex') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-SIGNIN-PROVIDER');  -- TEST connections are fixtures only
  END IF;
  -- one sign-in at a time per subject (two first sign-ins must not both bind)
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-signin:' || p_subject_sha256, 0));
  SELECT * INTO c FROM public.tfai_connection WHERE provider = 'GOOGLE' AND subject_sha256 = p_subject_sha256;
  IF FOUND THEN
    IF c.revoked_at IS NOT NULL THEN
      RETURN jsonb_build_object('ok', false, 'code', 'E-SIGNIN-REVOKED');
    END IF;
    PERFORM 1 FROM public.auth_user WHERE id = c.user_id AND is_active;
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-SIGNIN-UNKNOWN'); END IF;
    RETURN jsonb_build_object('ok', true, 'user_id', c.user_id::text, 'connection_id', c.id);
  END IF;
  SELECT id INTO v_uid FROM public.auth_user
   WHERE is_active AND lower(email) = lower(btrim(coalesce(p_email, ''))) AND btrim(coalesce(p_email, '')) <> '';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-SIGNIN-UNKNOWN');  -- accounts come from the Operator CLI
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-signin-user:' || v_uid, 0));
  PERFORM 1 FROM public.tfai_connection WHERE user_id = v_uid AND provider = 'GOOGLE';
  IF FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-SIGNIN-CONFLICT');  -- already bound to another subject
  END IF;
  INSERT INTO public.tfai_connection (user_id, provider, subject_sha256) VALUES (v_uid, 'GOOGLE', p_subject_sha256)
  RETURNING * INTO c;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'USER', 'CONNECTION_OPENED', 'connection:' || c.id, jsonb_build_object('provider', 'GOOGLE'));
  RETURN jsonb_build_object('ok', true, 'user_id', c.user_id::text, 'connection_id', c.id);
END
$fn$;

-- W-07: the authority check before the Worker issues an upload ticket and presigned URL
CREATE FUNCTION public.tfai_tool_source_upload_authorize(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  PERFORM public.tfai_audit('SOURCE_UPLOAD_AUTHORIZED', 'company:' || public.tfai_ctx_company_id(), '{}'::jsonb);
  RETURN jsonb_build_object('company_id', public.tfai_ctx_company_id(), 'max_size_bytes', 20 * 1024 * 1024);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_api_signin(text, text, text), public.tfai_tool_source_upload_authorize(jsonb)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_api_signin(text, text, text), public.tfai_tool_source_upload_authorize(jsonb)
  TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, description) VALUES
  ('source_upload_authorize', 'tfai_tool_source_upload_authorize', 'DENY_SOURCE_UPLOAD', NULL, NULL, false,
   'IMPORT_SOURCES', false, true,
   'Authority check before the MCP Worker issues an upload ticket; the Worker registers the source after verifying the bytes');
