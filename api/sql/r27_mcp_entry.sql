-- REV-027 (TFAI-MVP-REV-CHATGPT-027) H2M-B01 / H2I-B07: the MCP entry step refuses any transaction that is not READ
-- COMMITTED (E-CHANNEL-ISOLATION, before any read or write), so the key read after the fence is always the version
-- committed before the fence was granted; the key is read with FOR SHARE. With the exclusive fence of the rotation
-- (REV-026), no proof made with a key is admitted after the rotation that replaced it commits. Executed by
-- tfai_migrator; functions owned by tfai_svc. Signature, grants and schema head unchanged.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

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
  -- REV-027 H2M-B01: the isolation contract of the entry step, fail closed. Only READ COMMITTED takes a new snapshot
  -- for each statement, so the key, the binding and the nonces are read as of after the fence (a REPEATABLE READ or
  -- SERIALIZABLE transaction could hold a snapshot from before a key rotation). Nothing is read or written before.
  IF current_setting('transaction_isolation') <> 'read committed' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL-ISOLATION');
  END IF;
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
  -- REV-027 H2M-B01: a locking read of the current key version (it also waits for an uncommitted rotation)
  SELECT key INTO v_key FROM public.tfai_channel_key WHERE id = 1 FOR SHARE;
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

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
