-- REV-023 H2I-B07, H2J-B01, H2I-B06, H2I-B08 (TFAI-MVP-REV-CHATGPT-023): the call contract tfai_api_call(tool, cred,
-- input) is the one dispatcher (B-19 / S03R-07 unchanged); no runtime-callable function takes a channel argument.
-- A channel (APP or MCP) exists only when a trusted entry point (tfai_web_call, tfai_api_call_bound) recorded it for
-- this transaction through tfai_call_entry_open, a SECURITY DEFINER step that validates the channel's authority (the
-- live web session and the approval allowlist for APP; a well-formed OAuth client id and an authenticated connection
-- for MCP; the build binding for both) and is the only writer of the protected entry table. The dispatcher takes the
-- entry of its own transaction (the tool and identity must match), and checks the binding and the web session again
-- after every lock the call may wait for, before the tool runs and once more after it ran (the authorization
-- linearization point, before commit). The local runtime call records no channel.
-- Executed by tfai_migrator; the functions are owned by tfai_svc.

CREATE TABLE public.tfai_call_entry (
  txid bigint PRIMARY KEY,
  kind text NOT NULL CHECK (kind IN ('APP', 'MCP')),
  tool text NOT NULL,
  user_id bigint NOT NULL,
  connection_id uuid NOT NULL,
  client_id text NOT NULL CHECK (client_id ~ '^[A-Za-z0-9._:-]{1,100}$'),
  binding jsonb NOT NULL,
  session_token_sha256 text CHECK (session_token_sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  CHECK ((kind = 'APP') = (session_token_sha256 IS NOT NULL))
);
CREATE INDEX tfai_call_entry_created_at ON public.tfai_call_entry (created_at);
REVOKE ALL ON public.tfai_call_entry FROM PUBLIC;
GRANT SELECT, INSERT, DELETE ON public.tfai_call_entry TO tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the entry step of a channel: its authority, then one entry for this transaction
CREATE FUNCTION public.tfai_call_entry_open(p_kind text, p_binding jsonb, p_tool text, p_cred jsonb,
                                            p_token_sha256 text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_web_session;
  v_uid bigint;
  v_conn uuid;
  v_client text;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  IF p_kind = 'APP' THEN
    -- the web application offers only the approval tools, as the session's own user and connection
    IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide') THEN
      RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
    END IF;
    SELECT ws.* INTO s FROM public.tfai_web_session ws
      JOIN public.tfai_connection c ON c.id = ws.connection_id AND c.revoked_at IS NULL
      JOIN public.auth_user u ON u.id = ws.user_id AND u.is_active
      JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = ws.deploy_epoch
     WHERE ws.token_sha256 = coalesce(p_token_sha256, '') AND ws.revoked_at IS NULL AND ws.expires_at > clock_timestamp();
    IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
    v_uid := s.user_id;
    v_conn := s.connection_id;
    v_client := 'web-app';
  ELSIF p_kind = 'MCP' THEN
    -- the OAuth client id of the verified grant, refused (never rewritten) when it is missing or malformed
    v_client := coalesce(p_cred->>'client_id', '');
    IF v_client !~ '^[A-Za-z0-9._:-]{1,100}$' THEN
      RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
    END IF;
    v_uid := public.tfai_api_authn(p_cred);
    IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
    v_conn := (p_cred->>'connection_id')::uuid;
  ELSE
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
  END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), p_kind, p_tool, v_uid, v_conn, v_client, p_binding,
          CASE WHEN p_kind = 'APP' THEN p_token_sha256 END)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');  -- one channel entry per transaction
  END IF;
  RETURN jsonb_build_object('ok', true, 'cred', jsonb_build_object('user_id', v_uid::text, 'connection_id', v_conn));
END
$fn$;

-- the dispatcher takes the entry of its own transaction; a mismatched tool or identity refuses the call
CREATE FUNCTION public.tfai_call_entry_take(p_tool text, p_cred jsonb) RETURNS jsonb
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

-- the channel's authority on a fresh snapshot: the build binding, and for APP the live session (its lock is taken
-- shared and held to commit, so a sign-out waits for this call and every later call sees it)
CREATE FUNCTION public.tfai_call_entry_check(e jsonb) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_binding_ok(e->'binding') THEN RETURN 'E-BINDING-MISMATCH'; END IF;
  IF e->>'kind' = 'APP' AND NOT public.tfai_web_session_verify(e->>'session_token_sha256', (e->>'user_id')::bigint,
                                                                (e->>'connection_id')::uuid) THEN
    RETURN 'E-WEB-SESSION';
  END IF;
  RETURN NULL;
END
$fn$;

DROP FUNCTION public.tfai_api_dispatch(text, jsonb, jsonb, jsonb);

-- the dispatcher of every tool call (B-19 / S03R-07 contract)
CREATE OR REPLACE FUNCTION public.tfai_api_call(p_tool text, p_cred jsonb, p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t record;
  e jsonb;
  v_chk text;
  v_uid bigint;
  v_raw text;
  v_res jsonb;
  v_code text;
  v_msg text;
  v_state text;
  v_subject text;
  v_input jsonb := coalesce(p_input, '{}'::jsonb);
BEGIN
  -- REV-023 H2I-B07/H2J-B01: the channel of this call is the entry its entry point recorded in this transaction
  e := public.tfai_call_entry_take(p_tool, p_cred);
  IF e ? 'code' THEN
    RETURN jsonb_build_object('ok', false, 'code', e->>'code');
  END IF;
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
  -- REV-023 H2I-B06/B08: after every lock the call may have waited for, the channel's binding and session hold
  IF e IS NOT NULL THEN
    v_chk := public.tfai_call_entry_check(e);
    IF v_chk IS NOT NULL THEN
      RETURN jsonb_build_object('ok', false, 'code', v_chk);
    END IF;
  END IF;
  BEGIN
    EXECUTE format('SELECT public.%I($1)', t.fn) INTO v_res USING v_input;
    IF e IS NOT NULL THEN
      -- the linearization point: after the tool's own locks, before commit; a refusal here undoes the tool
      v_chk := public.tfai_call_entry_check(e);
      IF v_chk IS NOT NULL THEN
        RAISE EXCEPTION '%', v_chk USING ERRCODE = 'TFA01';
      END IF;
      -- REV-022 H2I-B07: the channel of a successful write, recorded by the call itself in the same transaction,
      -- as the authenticated user in the validated company context (audit_app_insert)
      IF NOT t.read_only THEN
        PERFORM public.tfai_audit('CALL_CHANNEL', 'tool:' || p_tool, jsonb_build_object(
          'channel', e->>'kind', 'client_id', e->>'client_id', 'connection_id', e->>'connection_id'));
      END IF;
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

-- the MCP entry point of the Worker (H-01 binding)
CREATE OR REPLACE FUNCTION public.tfai_api_call_bound(p_binding jsonb, p_tool text, p_cred jsonb, p_input jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_call_entry_open('MCP', p_binding, p_tool, p_cred, NULL);
BEGIN
  IF NOT (v->>'ok')::boolean THEN RETURN v; END IF;
  RETURN public.tfai_api_call(p_tool, p_cred, p_input);
END
$fn$;

-- the web application's only call path: identity from the live session, approval tools only
CREATE OR REPLACE FUNCTION public.tfai_web_call(p_binding jsonb, p_token_sha256 text, p_tool text, p_input jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_call_entry_open('APP', p_binding, p_tool, NULL, p_token_sha256);
BEGIN
  IF NOT (v->>'ok')::boolean THEN RETURN v; END IF;
  RETURN public.tfai_api_call(p_tool, v->'cred', p_input);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_call_entry_open(text, jsonb, text, jsonb, text), public.tfai_call_entry_take(text, jsonb),
  public.tfai_call_entry_check(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_call_entry_open(text, jsonb, text, jsonb, text), public.tfai_call_entry_take(text, jsonb),
  public.tfai_call_entry_check(jsonb), public.tfai_api_call(text, jsonb, jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
