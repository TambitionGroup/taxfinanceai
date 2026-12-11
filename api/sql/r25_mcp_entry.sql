-- REV-025 (TFAI-MVP-REV-CHATGPT-025) advice H2L-N02: the MCP entry step consumes the single-use proof only after the
-- write fence, the binding re-check on a snapshot after it, the tool and the mode; and the Operator can compare the
-- recorded channel key with the Worker's secret without changing it (tfai_channel_key --verify). Executed by
-- tfai_migrator; functions owned by tfai_svc. The signature, the grants and the schema head are unchanged.
-- Privileges, verified by tests/test_h2_r25_corrections.py: tfai_channel_key and tfai_channel_nonce are readable by
-- tfai_svc (the entry step) and by their owner tfai_migrator (the Operator role, which owns every table and can
-- already redefine any function), never by the runtime role tfai_app. (The R24 comments say only tfai_svc reads the
-- key; that omitted the owning Operator role.)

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
  -- REV-025 H2L-N02: the proof is consumed only by a call the dispatcher can run. The write fence (shared, the first
  -- lock of every runtime writer), then on a snapshot after it the binding (a deployment transition takes the fence
  -- exclusively), the tool and, for a mutating tool, the mode; only then the nonce. A read-only call in MAINTENANCE
  -- still records its nonce: single-use bookkeeping of the proof, never a business write.
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  SELECT t.read_only INTO v_ro FROM public.tfai_tool t WHERE t.name = p_tool;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL'); END IF;
  IF NOT v_ro AND (SELECT mode FROM public.tfai_instance WHERE id = 1) = 'MAINTENANCE' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE');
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

CREATE FUNCTION public.tfai_op_channel_key_status() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('set', count(*) = 1, 'fingerprint', max(fingerprint), 'set_at', max(set_at))
  FROM public.tfai_channel_key;
$fn$;

REVOKE ALL ON FUNCTION public.tfai_op_channel_key_status() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_op_channel_key_status() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
