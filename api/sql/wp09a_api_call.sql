-- WP-09a part 2 call contract (FSD 1.0 FU-33 (b) steps 1 and 5; OPS-015, OPS-016), the WP-01 dispatcher
-- (api/sql/wp01_api_call.sql, the reverse of this file) with three additions:
-- 1. app.signin_at: the sign-in time of the web session that made this call's channel entry (tfai_call_signin_at), empty
--    on any other channel; the reset tools read it (tfai_ctx_signin_at) for "web app only" and "sign-in of the last
--    five minutes";
-- 2. a company with an open reset, archive or deletion request is frozen: every writer of the company that is not one
--    of the request's own tools (tfai_tool.while_frozen) is refused with E-COMPANY-FROZEN, after the company lock, so
--    a request (FOR UPDATE of the company row) and a writer (FOR KEY SHARE) are ordered;
-- 3. a writer that takes the company lock itself (locks_company) is checked again after it ran, under its own lock.
-- Everything else is the WP-01 text unchanged. Executed by tfai_migrator; the function stays owned by tfai_svc.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_api_call(p_tool text, p_cred jsonb, p_input jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  t record;
  e jsonb;
  v_chk text;
  v_uid bigint;
  v_raw text;
  v_res jsonb;
  v_code text;
  v_msg text;
  v_detail text;
  v_extra jsonb := '{}'::jsonb;
  v_bad text;
  v_state text;
  v_subject text;
  v_input jsonb := coalesce(p_input, '{}'::jsonb);
BEGIN
  -- REV-023 H2I-B07: the channel of this call is the entry its entry point recorded in this transaction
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
  -- WP-09a: the sign-in time of this call's web session (FU-33 step 1 and F-134), empty on any other channel
  PERFORM set_config('app.signin_at', public.tfai_call_signin_at(e), true);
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
  -- WP-01 GATE-006: a tool that declares its parameters refuses any other one (for example a "capacity" value)
  IF t.params IS NOT NULL THEN
    SELECT k INTO v_bad FROM jsonb_object_keys(v_input) k
     WHERE k <> 'company_id' AND NOT (k = ANY (t.params)) ORDER BY k LIMIT 1;
    IF v_bad IS NOT NULL THEN
      v_subject := coalesce(t.subject_prefix, 'company') || ':' ||
                   left(coalesce(v_input->>coalesce(t.subject_key, 'company_id'), 'unknown'), 64);
      PERFORM public.tfai_deny(t.deny_action, v_subject, 'E-PARAM-UNKNOWN',
                               jsonb_build_object('tool', p_tool, 'param', left(v_bad, 64)));
      RETURN jsonb_build_object('ok', false, 'code', 'E-PARAM-UNKNOWN', 'param', left(v_bad, 64));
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
    -- WP-09a (FU-33 (b) step 1): the company of an open reset, archive or deletion request takes no other write
    IF t.needs_company AND NOT t.while_frozen AND public.tfai_company_frozen(public.tfai_ctx_company_id()) THEN
      PERFORM public.tfai_deny(t.deny_action, coalesce(t.subject_prefix, 'company') || ':' ||
                               left(coalesce(v_input->>coalesce(t.subject_key, 'company_id'), 'unknown'), 64),
                               'E-COMPANY-FROZEN', jsonb_build_object('tool', p_tool));
      RETURN jsonb_build_object('ok', false, 'code', 'E-COMPANY-FROZEN');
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
    -- WP-09a: a writer that locks the company itself is checked again under its own lock
    IF NOT t.read_only AND t.needs_company AND t.locks_company AND NOT t.while_frozen
       AND public.tfai_company_frozen(public.tfai_ctx_company_id()) THEN
      RAISE EXCEPTION 'E-COMPANY-FROZEN' USING ERRCODE = 'TFA01';
    END IF;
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
      GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT, v_detail = PG_EXCEPTION_DETAIL;
      v_extra := public.tfai_refusal_detail(v_detail);  -- WP-01: E-FIELD-RULE names its rule (FU-27 item 4)
    WHEN insufficient_privilege THEN
      GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
      IF v_msg NOT LIKE '%row-level security policy%' THEN
        RAISE;
      END IF;
      v_code := 'E-AUTH-ROLE';  -- authority no longer holds at write time (S02R-05)
  END;
  v_subject := coalesce(t.subject_prefix, 'company') || ':' ||
               left(coalesce(v_input->>coalesce(t.subject_key, 'company_id'), 'unknown'), 64);
  PERFORM public.tfai_deny(t.deny_action, v_subject, v_code, jsonb_build_object('tool', p_tool) || v_extra);
  RETURN jsonb_build_object('ok', false, 'code', v_code) || v_extra;
END
$function$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
