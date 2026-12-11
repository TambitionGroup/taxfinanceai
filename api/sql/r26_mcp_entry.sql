-- REV-026 (TFAI-MVP-REV-CHATGPT-026) H2M-B01: the MCP entry step checks the proof (key, freshness, MAC) only after
-- the write fence, on the clock of the moment of consumption, and again after the nonce insert; a key rotation takes
-- the fence exclusively, so a key is valid exactly until the rotation commits. Advice H2M-N01 is in the CLI docstring.
-- The clock is tfai_clock(): clock_timestamp(), unless the Operator injects a time (tfai_clock_override, written only
-- by tfai_migrator; tests only). Executed by tfai_migrator; functions owned by tfai_svc. Signatures, grants and the
-- schema head are unchanged.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_channel_fresh(p_ts bigint) RETURNS boolean
LANGUAGE sql VOLATILE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT abs(extract(epoch FROM public.tfai_clock()) - p_ts) <= 120
$fn$;
REVOKE ALL ON FUNCTION public.tfai_channel_fresh(bigint) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.tfai_call_entry_mcp(p_binding jsonb, p_tool text, p_cred jsonb, p_proof jsonb) RETURNS jsonb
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
  v_ro boolean;
BEGIN
  -- REV-026 H2M-B01: the write fence first (shared, the first lock of every runtime writer), and every check of the
  -- proof after it, on the clock of the moment of consumption: a call that waited behind a backup, a mode change, a
  -- deployment transition or a key rotation (each exclusive) is judged as of when it proceeds. Refusals before the
  -- nonce consume nothing.
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  v_uid := public.tfai_api_authn(p_cred);
  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
  SELECT key INTO v_key FROM public.tfai_channel_key WHERE id = 1;
  IF v_key IS NULL OR jsonb_typeof(p_proof) IS DISTINCT FROM 'object'
     OR v_client !~ '^[A-Za-z0-9._:-]{1,100}$' OR v_nonce !~ '^[0-9a-f]{32,64}$' OR v_ts !~ '^[0-9]{1,12}$'
     OR NOT public.tfai_channel_fresh(v_ts::bigint)
     OR coalesce(p_proof->>'mac', '') !~ '^[0-9a-f]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
  END IF;
  v_msg := concat_ws('|', 'TFAI-MCP-1', (SELECT instance_uid::text FROM public.tfai_instance WHERE id = 1), v_client,
                     v_uid::text, lower(p_cred->>'connection_id'), p_tool, v_ts, v_nonce);
  IF encode(public.tfai_hmac_sha256(v_key, convert_to(v_msg, 'UTF8')), 'hex') <> p_proof->>'mac' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
  END IF;
  SELECT t.read_only INTO v_ro FROM public.tfai_tool t WHERE t.name = p_tool;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL'); END IF;
  IF NOT v_ro AND (SELECT mode FROM public.tfai_instance WHERE id = 1) = 'MAINTENANCE' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE');
  END IF;
  -- single use: a nonce is kept for 10 minutes, far longer than any proof that is still fresh can be old (a proof
  -- consumed while fresh has a nonce at most 2 x 120 s old while the proof stays fresh), so the cleanup never removes
  -- the nonce of a proof that could pass the freshness check
  DELETE FROM public.tfai_channel_nonce WHERE seen_at < public.tfai_clock() - interval '10 minutes';
  INSERT INTO public.tfai_channel_nonce (nonce, seen_at) VALUES (v_nonce, public.tfai_clock())
  ON CONFLICT (nonce) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;  -- a replayed proof
  -- the insert may have waited for a concurrent call with the same nonce that then rolled back: still fresh now
  IF NOT public.tfai_channel_fresh(v_ts::bigint) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL');
  END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'MCP', p_tool, v_uid, (p_cred->>'connection_id')::uuid, v_client, p_binding, NULL)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_channel_key_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_hex text := lower(coalesce(p->>'key_hex', ''));
  v_fp text;
  v_rotated boolean;
BEGIN
  IF v_hex !~ '^[0-9a-f]{64}$' THEN RAISE EXCEPTION 'E-CHANNEL-KEY-INPUT' USING ERRCODE = 'TFA01'; END IF;
  -- REV-026 H2M-B01: exclusive write fence: waits for every call that validated its proof with the old key, and every
  -- later call sees the new one
  PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());
  v_fp := left(encode(sha256(convert_to('tfai-channel-key:' || v_hex, 'UTF8')), 'hex'), 12);
  v_rotated := EXISTS (SELECT 1 FROM public.tfai_channel_key);
  IF v_rotated AND coalesce(p->>'rotate', '') <> 'true' THEN
    RAISE EXCEPTION 'E-CHANNEL-KEY-SET: a key is set; pass --rotate to replace it' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_channel_key (id, key, fingerprint) VALUES (1, decode(v_hex, 'hex'), v_fp)
  ON CONFLICT (id) DO UPDATE SET key = EXCLUDED.key, set_at = clock_timestamp(), fingerprint = EXCLUDED.fingerprint;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'CHANNEL_KEY_SET', 'instance:1',
          jsonb_build_object('fingerprint', v_fp, 'rotated', v_rotated));
  RETURN jsonb_build_object('fingerprint', v_fp, 'rotated', v_rotated);
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
