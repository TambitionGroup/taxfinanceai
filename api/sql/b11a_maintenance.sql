-- B-11A minimum maintenance mode (FSD 0.3 FC-10.10, §4.10, I-14; D5) for the H-1 call contract,
-- and the writer lock order (C-01 lock protocol, T05-17). Replaces tfai_api_call from
-- h1_api_call.sql with two changes for writing tools: (1) the shared backup lock before reading the
-- instance mode; (2) the context company row FOR KEY SHARE before any tool work, so a membership
-- change (company FOR UPDATE, then proposals) and a writer (proposal, then the deferred FK KEY SHARE
-- on the company at COMMIT) can no longer wait for each other in a cycle. Tools that take the company
-- lock themselves (locks_company) are exempt, else two of them would deadlock upgrading the lock.
-- Reviewed SQL context boundary (tests/test_static_inventory.py).
-- Executed by tfai_migrator; functions owned by tfai_svc.

ALTER TABLE public.tfai_tool ADD COLUMN locks_company boolean NOT NULL DEFAULT false;
UPDATE public.tfai_tool SET locks_company = true WHERE name IN ('member_invite', 'membership_change');

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- L1 (weak) for every company-scoped writer: FOR KEY SHARE conflicts only with FOR UPDATE, i.e. with
-- membership changes and account toggles, never with another writer (SECURITY DEFINER: row locks
-- need UPDATE privilege, which the runtime does not have on companies)
CREATE FUNCTION public.tfai_lock_company_for_write() RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $lk$
BEGIN
  PERFORM 1 FROM public.tfai_company c WHERE c.id = public.tfai_ctx_company_id() FOR KEY SHARE;
END
$lk$;
REVOKE ALL ON FUNCTION public.tfai_lock_company_for_write() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_lock_company_for_write() TO tfai_app;

-- the one lock key shared by every writer (shared) and by maintenance and backup (exclusive)
CREATE FUNCTION public.tfai_backup_lock_key() RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $k$
  SELECT hashtextextended('tfai-backup-lock', 0)
$k$;
REVOKE ALL ON FUNCTION public.tfai_backup_lock_key() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_backup_lock_key() TO tfai_app, tfai_migrator;

CREATE OR REPLACE FUNCTION public.tfai_api_call(p_tool text, p_cred jsonb, p_input jsonb) RETURNS jsonb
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
    IF t.needs_company AND NOT t.locks_company THEN
      PERFORM public.tfai_lock_company_for_write();
    END IF;
  END IF;
  BEGIN
    EXECUTE format('SELECT public.%I($1)', t.fn) INTO v_res USING v_input;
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

REVOKE ALL ON FUNCTION public.tfai_api_call(text, jsonb, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_api_call(text, jsonb, jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
