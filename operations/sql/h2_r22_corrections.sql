-- REV-022 corrections (TFAI-MVP-REV-CHATGPT-022, H2I-B01 to H2I-B08). Executed by tfai_migrator; functions are
-- owned by tfai_svc. Part C-1: H2I-B07 (channel record), H2I-B08 (maintenance fence), H2I-B06 (browser-bound
-- login, session checked in the decision transaction), H2I-B05 (drill company outside every runtime path).

-- schema head 3: the Worker calls tfai_web_call and the browser-bound login functions
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 3;
UPDATE public.tfai_instance SET schema_head = 3;

-- H2I-B06: the login state is bound to the browser that started it (hash of a short-lived cookie value)
DELETE FROM public.tfai_web_login;
ALTER TABLE public.tfai_web_login ADD COLUMN browser_sha256 text NOT NULL CHECK (browser_sha256 ~ '^[0-9a-f]{64}$');

-- H2I-B05: the drill company is outside every runtime (tfai_app) path, not only the bound one: the company
-- switcher and the own-membership bootstrap leave it out; the company context (below) refuses it
ALTER POLICY company_app_select ON public.tfai_company
  USING (
    purpose = 'ORDINARY' AND (
      id = (SELECT public.tfai_ctx_company_id())
      OR ((SELECT public.tfai_ctx_company_id()) IS NULL AND EXISTS (
            SELECT 1 FROM public.tfai_membership m
             WHERE m.company_id = tfai_company.id
               AND m.user_id = (SELECT public.tfai_ctx_user_id())
               AND m.status = 'ACTIVE')))
  );
ALTER POLICY membership_app_select ON public.tfai_membership
  USING (
    company_id = (SELECT public.tfai_ctx_company_id())
    OR ((SELECT public.tfai_ctx_company_id()) IS NULL
        AND user_id = (SELECT public.tfai_ctx_user_id())
        AND status = 'ACTIVE'
        AND NOT (SELECT public.tfai_company_is_drill(company_id)))
  );


-- ---------------------------------------------------------------- C-3: H2I-B05 drill certification and linkage
ALTER TABLE public.tfai_drill_receipt ADD COLUMN deployment_id bigint REFERENCES public.tfai_deployment (id);
ALTER TABLE public.tfai_drill_receipt ADD COLUMN loss_observation_ids jsonb;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- H2I-B05: a runtime login (tfai_app) never gets a drill company as its context; the Operator (tfai_migrator)
-- runs the drill through its own functions
CREATE OR REPLACE FUNCTION public.tfai_ctx_company_id() RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_raw text := current_setting('app.company_id', true);
  v_uid bigint := public.tfai_ctx_user_id();
  v_cid uuid;
BEGIN
  IF v_uid IS NULL OR v_raw IS NULL
     OR v_raw !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN NULL;
  END IF;
  v_cid := v_raw::uuid;
  IF session_user = 'tfai_app' AND EXISTS (SELECT 1 FROM public.tfai_company c
                                            WHERE c.id = v_cid AND c.purpose = 'RECOVERY_DRILL') THEN
    RETURN NULL;
  END IF;
  PERFORM 1 FROM public.tfai_membership m
   WHERE m.company_id = v_cid AND m.user_id = v_uid AND m.status = 'ACTIVE';
  IF FOUND THEN
    RETURN v_cid;
  END IF;
  RETURN NULL;
END
$fn$;

-- H2I-B08: every runtime write outside the tool dispatcher passes the same maintenance fence as a mutating
-- tool: the shared backup lock for the whole transaction (a mode change waits for it), then the mode
CREATE FUNCTION public.tfai_runtime_write_open() RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  RETURN (SELECT mode FROM public.tfai_instance WHERE id = 1) IS DISTINCT FROM 'MAINTENANCE';
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_dcr_reserve(p_binding jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_day date := (public.tfai_clock() AT TIME ZONE 'UTC')::date;
  v_used integer;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  IF NOT public.tfai_runtime_write_open() THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE');
  END IF;
  INSERT INTO public.tfai_dcr_day AS d (day, used) VALUES (v_day, 1)
  ON CONFLICT (day) DO UPDATE SET used = d.used + 1 WHERE d.used < 20
  RETURNING d.used INTO v_used;
  IF v_used IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-DCR-LIMIT');
  END IF;
  RETURN jsonb_build_object('ok', true, 'used', v_used, 'day', v_day);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_api_signin_bound(p_binding jsonb, p_provider text, p_subject_sha256 text,
                                                        p_email text)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  IF NOT public.tfai_runtime_write_open() THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE');
  END IF;
  RETURN public.tfai_api_signin(p_provider, p_subject_sha256, p_email);
END
$fn$;

-- H2I-B06/B08: browser-bound, fenced login state
DROP FUNCTION public.tfai_web_login_begin(jsonb, text, text, text);
DROP FUNCTION public.tfai_web_login_take(jsonb, text);
CREATE FUNCTION public.tfai_web_login_begin(p_binding jsonb, p_state_sha256 text, p_browser_sha256 text, p_nonce text,
                                            p_verifier text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH'); END IF;
  IF NOT public.tfai_runtime_write_open() THEN RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE'); END IF;
  IF coalesce(p_state_sha256, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_browser_sha256, '') !~ '^[0-9a-f]{64}$'
     OR length(coalesce(p_nonce, '')) < 16 OR length(coalesce(p_verifier, '')) < 43 THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT');
  END IF;
  DELETE FROM public.tfai_web_login WHERE created_at < clock_timestamp() - interval '10 minutes';
  INSERT INTO public.tfai_web_login (state_sha256, browser_sha256, nonce, code_verifier)
  VALUES (p_state_sha256, p_browser_sha256, p_nonce, p_verifier);
  RETURN jsonb_build_object('ok', true);
END
$fn$;

-- single use: the state is deleted when it is presented, whether or not the browser matches
CREATE FUNCTION public.tfai_web_login_take(p_binding jsonb, p_state_sha256 text, p_browser_sha256 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_web_login;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH'); END IF;
  IF NOT public.tfai_runtime_write_open() THEN RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE'); END IF;
  DELETE FROM public.tfai_web_login WHERE state_sha256 = coalesce(p_state_sha256, '') RETURNING * INTO l;
  IF l.state_sha256 IS NULL OR l.created_at < clock_timestamp() - interval '10 minutes'
     OR l.browser_sha256 IS DISTINCT FROM p_browser_sha256 THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-STATE');
  END IF;
  RETURN jsonb_build_object('ok', true, 'nonce', l.nonce, 'verifier', l.code_verifier);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_web_session_open(p_binding jsonb, p_subject_sha256 text, p_token_sha256 text,
                                                        p_csrf_sha256 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH'); END IF;
  IF NOT public.tfai_runtime_write_open() THEN RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE'); END IF;
  s := public.tfai_api_signin('GOOGLE', p_subject_sha256, '');
  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;
  IF coalesce(p_token_sha256, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_csrf_sha256, '') !~ '^[0-9a-f]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT');
  END IF;
  INSERT INTO public.tfai_web_session (token_sha256, user_id, connection_id, csrf_sha256, deploy_epoch, expires_at)
  VALUES (p_token_sha256, (s->>'user_id')::int, (s->>'connection_id')::uuid, p_csrf_sha256,
          (SELECT deploy_epoch FROM public.tfai_instance WHERE id = 1), clock_timestamp() + interval '8 hours');
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, (s->>'user_id')::int, 'USER', 'WEB_SESSION_OPENED', 'connection:' || (s->>'connection_id'),
          jsonb_build_object('channel', 'APP'));
  RETURN jsonb_build_object('ok', true, 'user_id', s->>'user_id');
END
$fn$;

-- sign-out takes the session lock exclusively: it waits for an APP call that already checked the session,
-- and every later call sees the revocation. Sign-out is a revocation and is not fenced by maintenance.
CREATE OR REPLACE FUNCTION public.tfai_web_session_close(p_binding jsonb, p_token_sha256 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-web-session:' || coalesce(p_token_sha256, ''), 0));
  UPDATE public.tfai_web_session SET revoked_at = clock_timestamp()
   WHERE token_sha256 = coalesce(p_token_sha256, '') AND revoked_at IS NULL;
  RETURN jsonb_build_object('ok', true);
END
$fn$;

-- H2I-B06: the live-session check of an APP call, holding the session lock (shared) until commit
CREATE FUNCTION public.tfai_web_session_verify(p_token_sha256 text, p_user bigint, p_connection uuid) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF coalesce(p_token_sha256, '') !~ '^[0-9a-f]{64}$' THEN RETURN false; END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-web-session:' || p_token_sha256, 0));
  RETURN EXISTS (
    SELECT 1 FROM public.tfai_web_session s
      JOIN public.tfai_connection c ON c.id = s.connection_id AND c.revoked_at IS NULL
      JOIN public.auth_user u ON u.id = s.user_id AND u.is_active
      JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = s.deploy_epoch
     WHERE s.token_sha256 = p_token_sha256 AND s.user_id = p_user AND s.connection_id = p_connection
       AND s.revoked_at IS NULL AND s.expires_at > clock_timestamp());
END
$fn$;

-- H2I-B07: the dispatcher tfai_api_dispatch and the tfai_api_call wrapper are in api/sql/r22_api_dispatch.sql
-- (the reviewed call-contract boundary, tests/test_static_inventory.py REVIEWED_SQL_BOUNDARY).

CREATE OR REPLACE FUNCTION public.tfai_api_call_bound(p_binding jsonb, p_tool text, p_cred jsonb, p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  RETURN public.tfai_api_dispatch(p_tool, p_cred, p_input,
                                  jsonb_build_object('kind', 'MCP', 'client_id', coalesce(p_cred->>'client_id', '')));
END
$fn$;

-- H2I-B06: the web application's only call path: the identity comes from the live session (not from the
-- Worker), the session is re-checked in the transaction of the call, and only the approval tools are offered
CREATE FUNCTION public.tfai_web_call(p_binding jsonb, p_token_sha256 text, p_tool text, p_input jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  IF p_tool NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  s := public.tfai_web_session_get(p_binding, p_token_sha256);
  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;
  RETURN public.tfai_api_dispatch(p_tool, jsonb_build_object('user_id', s->>'user_id', 'connection_id', s->>'connection_id'),
                                  p_input, jsonb_build_object('kind', 'APP', 'client_id', 'web-app',
                                                              'session_token_sha256', p_token_sha256));
END
$fn$;

DROP FUNCTION public.tfai_api_channel_record(jsonb, text, jsonb, text);

REVOKE ALL ON FUNCTION public.tfai_runtime_write_open(), public.tfai_web_login_begin(jsonb, text, text, text, text),
  public.tfai_web_login_take(jsonb, text, text), public.tfai_web_session_verify(text, bigint, uuid),
  public.tfai_web_call(jsonb, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_runtime_write_open(), public.tfai_web_login_begin(jsonb, text, text, text, text),
  public.tfai_web_login_take(jsonb, text, text), public.tfai_web_session_verify(text, bigint, uuid),
  public.tfai_web_call(jsonb, text, text, jsonb) TO tfai_app;

-- ---------------------------------------------------------------- C-2: H2I-B03 compliance
-- A path is usable only when the latest record PERMITS it. Never decided or UNRESOLVED refuses, except for the
-- synthetic recovery drill (a RECOVERY_DRILL company while the instance is SYNTHETIC), which runs before the
-- decision may exist. REOPENED, PROHIBITED and NOT_USED refuse everywhere, the drill included. The check holds
-- the compliance lock (shared) to the end of its transaction; a decision or reopen takes it exclusively, so it
-- waits for commits that already checked and every later commit sees it.
CREATE FUNCTION public.tfai_compliance_require(p_path text, p_company uuid) RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v text;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-compliance', 0));
  v := public.tfai_compliance_status(p_path);
  IF v = 'PERMITTED' THEN RETURN; END IF;
  IF v = 'REOPENED' THEN RAISE EXCEPTION 'E-COMPLIANCE-REOPENED' USING ERRCODE = 'TFA01'; END IF;
  IF v IN ('PROHIBITED', 'NOT_USED') THEN RAISE EXCEPTION 'E-COMPLIANCE-PATH' USING ERRCODE = 'TFA01'; END IF;
  IF public.tfai_company_is_drill(p_company)
     AND (SELECT data_class FROM public.tfai_instance WHERE id = 1) = 'SYNTHETIC' THEN
    RETURN;  -- the synthetic drill exception (§11.1)
  END IF;
  IF v = 'UNRESOLVED' THEN RAISE EXCEPTION 'E-COMPLIANCE-UNRESOLVED' USING ERRCODE = 'TFA01'; END IF;
  RAISE EXCEPTION 'E-COMPLIANCE-UNDECIDED' USING ERRCODE = 'TFA01';
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_compliance_require(p_path text) RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_compliance_require(p_path, NULL::uuid)
$fn$;

-- the Operator start check: the path, the company it is for (directly, or through a batch or an export), and the
-- decision's Google account and project ids, which the command compares with its configuration before any
-- Google call
CREATE OR REPLACE FUNCTION public.tfai_op_compliance_check(p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  d public.tfai_compliance_event;
BEGIN
  IF NOT coalesce(p->>'path', '') = ANY (public.tfai_compliance_paths()) THEN
    RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_cid IS NULL AND p ? 'batch_id' THEN
    SELECT company_id INTO v_cid FROM public.tfai_source_batch WHERE id = public.tfai_uuid(p->>'batch_id');
  END IF;
  IF v_cid IS NULL AND p ? 'export_id' THEN
    SELECT company_id INTO v_cid FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  END IF;
  IF coalesce(p->>'setup', '') = 'true' THEN
    -- tfai_drive_login (no company data): a PERMITTED path, or before any usable decision in a SYNTHETIC instance
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-compliance', 0));
    IF public.tfai_compliance_status(p->>'path') IS DISTINCT FROM 'PERMITTED' AND NOT (
         coalesce(public.tfai_compliance_status(p->>'path'), 'UNRESOLVED') = 'UNRESOLVED'
         AND (SELECT data_class FROM public.tfai_instance WHERE id = 1) = 'SYNTHETIC') THEN
      PERFORM public.tfai_compliance_require(p->>'path', NULL::uuid);  -- raises the refusal code
    END IF;
  ELSE
    PERFORM public.tfai_compliance_require(p->>'path', v_cid);
  END IF;
  SELECT * INTO d FROM public.tfai_compliance_event WHERE kind = 'DECIDE' ORDER BY id DESC LIMIT 1;
  RETURN jsonb_build_object('path', p->>'path', 'status', public.tfai_compliance_status(p->>'path'),
                            'company_id', v_cid, 'decision_id', d.id, 'google_account', d.google_account,
                            'cloud_project_ids', coalesce(d.cloud_project_ids, '[]'::jsonb));
END
$fn$;

-- commit-transaction checks: every credential path an Operator write used, for the company of the row
CREATE OR REPLACE FUNCTION public.tfai_gate_compliance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(to_jsonb(NEW)->>'company_id');
BEGIN
  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_sweep_run', 'tfai_custody_binding',
                       'tfai_export_readback', 'tfai_export_destination', 'tfai_export_entry', 'tfai_drive_root') THEN
    PERFORM public.tfai_compliance_require('VERIFIER', v_cid);  -- the read-only client reads every chain
  END IF;
  IF TG_TABLE_NAME IN ('tfai_export_destination', 'tfai_export_entry', 'tfai_export_readback')
     OR (TG_TABLE_NAME = 'tfai_drive_root' AND to_jsonb(NEW)->>'role' = 'EXPORTS') THEN
    PERFORM public.tfai_compliance_require('EXPORT_WRITER', v_cid);
  END IF;
  IF TG_TABLE_NAME = 'tfai_backup_attestation' THEN
    PERFORM public.tfai_compliance_require('INDEPENDENT_BACKUP', v_cid);
  END IF;
  RETURN NEW;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_compliance_decide(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  d jsonb := p->'decision';
  k text;
  v_id bigint;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-compliance', 0));  -- REV-022 H2I-B03: waits for checked commits
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(d) <> 'object' OR jsonb_typeof(d->'paths') <> 'object'
     OR (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(d->'paths') x)
        IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM unnest(public.tfai_compliance_paths()) x)
     OR NOT public.tfai_email_ok(lower(coalesce(d->>'google_account', '')))
     OR jsonb_typeof(d->'cloud_project_ids') <> 'array' OR jsonb_array_length(d->'cloud_project_ids') = 0
     OR jsonb_typeof(d->'documents') <> 'array' OR jsonb_array_length(d->'documents') = 0
     OR jsonb_typeof(d->'lifecycle') <> 'object'
     OR NOT (d->'lifecycle' ? 'accounting_retention') OR NOT (d->'lifecycle' ? 'on_disconnection') THEN
    RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';  -- every path, account, project, document, lifecycle
  END IF;
  FOR k IN SELECT jsonb_object_keys(d->'paths') LOOP
    IF d->'paths'->>k NOT IN ('PERMITTED', 'NOT_USED', 'PROHIBITED', 'UNRESOLVED') THEN
      RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(d->'documents') x
              WHERE coalesce(x->>'url', '') !~ '^https://' OR coalesce(x->>'version', '') = ''
                 OR coalesce(x->>'sha256', '') !~ '^[0-9a-f]{64}$') THEN
    RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';  -- URL, version or date, SHA-256 of the text read
  END IF;
  INSERT INTO public.tfai_compliance_event (kind, decided_by_id, paths, google_account, cloud_project_ids, documents,
                                            lifecycle, reason)
  VALUES ('DECIDE', v_uid, d->'paths', lower(d->>'google_account'), d->'cloud_project_ids', d->'documents',
          d->'lifecycle', left(coalesce(d->>'note', ''), 2000))
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'COMPLIANCE_DECIDED', 'compliance:' || v_id, jsonb_build_object('paths', d->'paths'));
  RETURN jsonb_build_object('compliance_event_id', v_id, 'paths', d->'paths');
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_compliance_reopen(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_paths jsonb := '{}'::jsonb;
  k text;
  v_id bigint;
  v_reason text := left(btrim(coalesce(p->>'reason', '')), 2000);
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-compliance', 0));  -- REV-022 H2I-B03: waits for checked commits
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p->'paths') <> 'array' OR jsonb_array_length(p->'paths') = 0 OR v_reason = '' THEN
    RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  FOR k IN SELECT jsonb_array_elements_text(p->'paths') LOOP
    IF NOT k = ANY (public.tfai_compliance_paths()) THEN RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01'; END IF;
    v_paths := v_paths || jsonb_build_object(k, 'REOPENED');
  END LOOP;
  -- the Claude Drive connector cannot be switched off here: the Owner confirms having disconnected it in Claude
  IF v_paths ? 'CLAUDE_DRIVE_CONNECTOR' AND coalesce(p->>'connector_disconnected', '') <> 'true' THEN
    RAISE EXCEPTION 'E-COMPLIANCE-CONNECTOR' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_compliance_event (kind, decided_by_id, paths, reason, connector_disconnected_confirmed)
  VALUES ('REOPEN', v_uid, v_paths, v_reason, coalesce(p->>'connector_disconnected', '') = 'true')
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'COMPLIANCE_REOPENED', 'compliance:' || v_id, jsonb_build_object('paths', v_paths));
  RETURN jsonb_build_object('compliance_event_id', v_id, 'paths', v_paths);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_compliance_require(text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_compliance_require(text, uuid) TO tfai_app, tfai_migrator;

-- ---------------------------------------------------------------- C-3: H2I-B05 drill certification and linkage
-- The receipt certifies an observed loss and a recovery from the attested backup, on the recorded deployment of
-- this release: for every verified drill source, (1) the latest attestation of the drill company covers it,
-- (2) after that attestation a custody observation recorded its loss (DELETED, UNAVAILABLE or CHANGED) on an
-- earlier binding, (3) after that loss a RECOVERED binding holds exactly the attested and proven bytes, and
-- (4) it is recoverable now. The latest deployment record must be this release, epoch and contract digest.
CREATE OR REPLACE FUNCTION public.tfai_op_drill_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_uid integer;
  a public.tfai_backup_attestation;
  i public.tfai_instance;
  d public.tfai_deployment;
  v_sources uuid[];
  v_rec jsonb;
  v_loss jsonb;
  v_hashes jsonb;
  v_id uuid;
  v_sid uuid;
  v_sha text;
  v_cov text;
  v_receipt uuid;
  o public.tfai_custody_observation;
BEGIN
  IF NOT public.tfai_company_is_drill(v_cid) THEN RAISE EXCEPTION 'E-DRILL-COMPANY' USING ERRCODE = 'TFA01'; END IF;
  SELECT u.id INTO v_uid FROM public.auth_user u JOIN public.tfai_membership m ON m.user_id = u.id
   WHERE m.company_id = v_cid AND m.role = 'OWNER' AND m.status = 'ACTIVE' AND u.is_active
     AND u.username = lower(btrim(coalesce(p->>'owner_email', '')));
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'procedure_version', '') = '' OR coalesce(p->>'release_id', '') = '' THEN
    RAISE EXCEPTION 'E-DRILL-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1;
  SELECT * INTO d FROM public.tfai_deployment ORDER BY id DESC LIMIT 1;
  IF d.id IS NULL OR d.release_id IS DISTINCT FROM p->>'release_id' OR d.deploy_epoch IS DISTINCT FROM i.deploy_epoch
     OR d.contract_digest IS DISTINCT FROM public.tfai_contract_digest() THEN
    RAISE EXCEPTION 'E-DRILL-DEPLOYMENT: the drill runs on the recorded deployment of this release' USING ERRCODE = 'TFA01';
  END IF;
  SELECT array_agg(id ORDER BY id) INTO v_sources FROM public.tfai_source_record
   WHERE company_id = v_cid AND integrity_state = 'VERIFIED';
  IF v_sources IS NULL THEN RAISE EXCEPTION 'E-DRILL-INCOMPLETE: no verified source' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO a FROM public.tfai_backup_attestation WHERE company_id = v_cid ORDER BY attested_at DESC, id DESC LIMIT 1;
  IF NOT FOUND OR EXISTS (SELECT 1 FROM unnest(v_sources) s WHERE NOT EXISTS (
       SELECT 1 FROM public.tfai_backup_coverage c WHERE c.attestation_id = a.id AND c.source_id = s)) THEN
    RAISE EXCEPTION 'E-DRILL-INCOMPLETE: the backup does not hold every drill source' USING ERRCODE = 'TFA01';
  END IF;
  -- per source: the first loss observed after the attestation, then a recovery of the attested bytes after it
  v_rec := '[]'::jsonb;
  v_loss := '[]'::jsonb;
  FOR v_sid, v_sha, v_cov IN
    SELECT s.id, s.blob_sha256, c.sha256 FROM public.tfai_source_record s
      JOIN public.tfai_backup_coverage c ON c.attestation_id = a.id AND c.source_id = s.id
     WHERE s.id = ANY (v_sources) ORDER BY s.id LOOP
    SELECT obs.* INTO o FROM public.tfai_custody_observation obs
     WHERE obs.source_id = v_sid AND obs.result IN ('DELETED', 'UNAVAILABLE', 'CHANGED') AND obs.observed_at > a.attested_at
     ORDER BY obs.id LIMIT 1;
    IF o.id IS NULL THEN
      RAISE EXCEPTION 'E-DRILL-INCOMPLETE: no loss of a drill source was observed after the backup' USING ERRCODE = 'TFA01';
    END IF;
    SELECT b.receipt_id INTO v_receipt FROM public.tfai_custody_binding b
     WHERE b.source_id = v_sid AND b.kind = 'RECOVERED' AND b.binding_no > o.binding_no AND b.created_at > o.recorded_at
       AND b.copy_sha256 = v_sha
     ORDER BY b.binding_no LIMIT 1;
    IF v_receipt IS NULL OR v_cov IS DISTINCT FROM v_sha OR NOT public.tfai_source_p_recoverable(v_sid) THEN
      RAISE EXCEPTION 'E-DRILL-INCOMPLETE: a drill source was not recovered from the backup after its loss'
        USING ERRCODE = 'TFA01';
    END IF;
    v_rec := v_rec || to_jsonb(v_receipt);
    v_loss := v_loss || to_jsonb(o.id);
    o := NULL;
    v_receipt := NULL;
  END LOOP;
  SELECT jsonb_object_agg(s.id, s.blob_sha256) INTO v_hashes FROM public.tfai_source_record s WHERE s.id = ANY (v_sources);
  INSERT INTO public.tfai_drill_receipt (company_id, recorded_by_id, procedure_version, release_id, instance_uid,
                                         contract_digest, deploy_epoch, backup_attestation_id, manifest_sha256,
                                         recovery_binding_ids, expected_hashes, deployment_id, loss_observation_ids)
  VALUES (v_cid, v_uid, p->>'procedure_version', p->>'release_id', i.instance_uid, public.tfai_contract_digest(),
          i.deploy_epoch, a.id, a.manifest_sha256, v_rec, v_hashes, d.id, v_loss)
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, v_uid, 'OPERATOR', 'DRILL_RECORDED', 'drill:' || v_id, jsonb_build_object('sources', array_length(v_sources, 1)));
  RETURN jsonb_build_object('drill_receipt_id', v_id, 'sources', array_length(v_sources, 1), 'manifest_sha256',
                            a.manifest_sha256, 'recovery_binding_ids', v_rec, 'loss_observation_ids', v_loss,
                            'deployment_id', d.id);
END
$fn$;

-- the admission state names the drill's own attestation (the backup the drill restored from)
CREATE OR REPLACE FUNCTION public.tfai_op_admission_state() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT * FROM public.tfai_drill_receipt ORDER BY recorded_at DESC, id DESC LIMIT 1)
  SELECT jsonb_build_object(
    'instance', (SELECT jsonb_build_object('instance_uid', i.instance_uid, 'deploy_epoch', i.deploy_epoch,
                                           'data_class', i.data_class, 'contract_digest', public.tfai_contract_digest(),
                                           'schema_head', i.schema_head, 'mode', i.mode)
                   FROM public.tfai_instance i WHERE i.id = 1),
    'deployment', (SELECT to_jsonb(d) FROM public.tfai_deployment d ORDER BY d.id DESC LIMIT 1),
    'backup_attestation', (SELECT jsonb_build_object('id', a.id, 'company_id', a.company_id, 'attested_at', a.attested_at,
                                                     'manifest_sha256', a.manifest_sha256, 'covered', a.covered,
                                                     'latest_of_company', NOT EXISTS (
                                                       SELECT 1 FROM public.tfai_backup_attestation n
                                                        WHERE n.company_id = a.company_id
                                                          AND (n.attested_at, n.id) > (a.attested_at, a.id)))
                             FROM public.tfai_backup_attestation a JOIN r ON a.id = r.backup_attestation_id),
    'drill_receipt', (SELECT to_jsonb(r) FROM r),
    'compliance', (SELECT to_jsonb(e) FROM public.tfai_compliance_event e ORDER BY e.id DESC LIMIT 1))
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_admit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  i public.tfai_instance;
  d public.tfai_deployment;
  r public.tfai_drill_receipt;
  c public.tfai_compliance_event;
  v_att uuid;
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_bundle text := coalesce(p->>'bundle_sha256', '');
  v_id uuid;
BEGIN
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1 FOR UPDATE;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF i.data_class <> 'SYNTHETIC' THEN RAISE EXCEPTION 'E-ADMIT-STATE: already admitted' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'authorization', '') <> 'ADMIT REAL DATA ' || i.instance_uid || ' ' || v_bundle
     OR v_bundle !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-ADMIT-AUTHORIZATION' USING ERRCODE = 'TFA01';
  END IF;
  -- every version the bundle names is still the current one (a newer backup, a compliance reopen, another epoch or
  -- release makes the bundle stale)
  SELECT * INTO d FROM public.tfai_deployment ORDER BY id DESC LIMIT 1;
  SELECT * INTO r FROM public.tfai_drill_receipt ORDER BY recorded_at DESC, id DESC LIMIT 1;
  SELECT * INTO c FROM public.tfai_compliance_event ORDER BY id DESC LIMIT 1;
  -- REV-022 H2I-B05: the attestation is the drill's own, still the latest of the drill company, and the drill ran
  -- on this deployment of this instance
  SELECT a.id INTO v_att FROM public.tfai_backup_attestation a
   WHERE a.id = r.backup_attestation_id AND a.company_id = r.company_id
     AND NOT EXISTS (SELECT 1 FROM public.tfai_backup_attestation n
                      WHERE n.company_id = a.company_id AND (n.attested_at, n.id) > (a.attested_at, a.id));
  IF d.id IS DISTINCT FROM (p->>'deployment_id')::bigint OR d.release_id IS DISTINCT FROM p->>'release_id'
     OR d.contract_digest IS DISTINCT FROM public.tfai_contract_digest() OR d.deploy_epoch IS DISTINCT FROM i.deploy_epoch
     OR i.deploy_epoch IS DISTINCT FROM (p->>'deploy_epoch')::int
     OR r.id IS DISTINCT FROM public.tfai_uuid(p->>'drill_receipt_id') OR r.release_id IS DISTINCT FROM d.release_id
     OR r.deploy_epoch IS DISTINCT FROM i.deploy_epoch OR r.contract_digest IS DISTINCT FROM d.contract_digest
     OR r.deployment_id IS DISTINCT FROM d.id OR r.instance_uid IS DISTINCT FROM i.instance_uid
     OR v_att IS NULL
     OR c.id IS DISTINCT FROM (p->>'compliance_event_id')::bigint OR c.kind IS DISTINCT FROM 'DECIDE'
     OR v_att IS DISTINCT FROM public.tfai_uuid(p->>'backup_attestation_id') THEN
    RAISE EXCEPTION 'E-ADMIT-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_each_text(c.paths) x WHERE x.value NOT IN ('PERMITTED', 'NOT_USED'))
     OR coalesce(c.paths->>'VERIFIER', '') <> 'PERMITTED' THEN
    RAISE EXCEPTION 'E-ADMIT-COMPLIANCE' USING ERRCODE = 'TFA01';  -- UNRESOLVED is never PERMITTED
  END IF;
  INSERT INTO public.tfai_admission (instance_uid, bundle_sha256, review_list_sha256, release_id, deployment_id,
                                     backup_attestation_id, drill_receipt_id, compliance_event_id, deploy_epoch,
                                     contract_digest, admitted_by_id)
  VALUES (i.instance_uid, v_bundle, p->>'review_list_sha256', d.release_id, d.id, v_att, r.id, c.id, i.deploy_epoch,
          d.contract_digest, v_uid)
  RETURNING id INTO v_id;
  UPDATE public.tfai_instance SET data_class = 'REAL' WHERE id = 1;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'REAL_DATA_ADMITTED', 'admission:' || v_id,
          jsonb_build_object('bundle_sha256', v_bundle, 'release_id', d.release_id));
  RETURN jsonb_build_object('admission_id', v_id, 'data_class', 'REAL');
END
$fn$;

-- ---------------------------------------------------------------- C-4: H2I-B01 registry serialization
-- Every chain check takes the registry lock (shared) for the rest of its transaction before it reads the registry,
-- so a root registration (exclusive lock) waits for commits that already checked chains, and every later check
-- sees it. The verifier's observations are live (no ancestor cache, sources/custody.py Chains).
CREATE OR REPLACE FUNCTION public.tfai_chain_root_version(p_company uuid, p_role text, p_chain jsonb) RETURNS integer
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  ids text[] := public.tfai_drive_id_array(p_chain);
  n int;
  r public.tfai_drive_root;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());
  SELECT count(*) INTO n FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND d.folder_id = ANY (ids);
  IF n <> 1 THEN RETURN NULL; END IF;
  SELECT * INTO r FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND d.folder_id = ANY (ids);
  IF r.company_id <> p_company OR r.role <> p_role THEN RETURN NULL; END IF;
  RETURN r.root_version;
END
$fn$;

-- ---------------------------------------------------------------- C-4: H2I-B02 export authorization and failures
-- before every upload (a resumed one included): the bound destination, observed live by the read-only verifier,
-- is a folder directly under the company's current EXPORTS root, of the root generation it was bound under
CREATE FUNCTION public.tfai_op_export_destination_check(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  d public.tfai_export_destination;
  r public.tfai_drive_root;
  o jsonb := coalesce(p->'observed', '{}'::jsonb);
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO d FROM public.tfai_export_destination WHERE export_id = x.id;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-EXPORT-DESTINATION' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO r FROM public.tfai_drive_root WHERE company_id = x.company_id AND role = 'EXPORTS' AND valid_to IS NULL;
  IF NOT FOUND OR r.root_version <> d.exports_root_version THEN
    RAISE EXCEPTION 'E-EXPORT-ROOT-CHANGED' USING ERRCODE = 'TFA01';  -- bound under another root generation
  END IF;
  IF coalesce(o->>'mime_type', '') <> 'application/vnd.google-apps.folder' OR coalesce(o->>'trashed', '') <> 'false'
     OR coalesce(o->>'parent_count', '') <> '1' OR coalesce(o->>'shared_drive', '') <> 'false'
     OR o->'chain'->>0 IS DISTINCT FROM r.folder_id
     OR public.tfai_chain_root_version(x.company_id, 'EXPORTS', o->'chain') IS DISTINCT FROM r.root_version THEN
    RAISE EXCEPTION 'E-EXPORT-DESTINATION-MOVED' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('export_id', x.id, 'folder_id', d.folder_id, 'exports_root_version', r.root_version);
END
$fn$;

-- before a source item is uploaded: the full verifier contract on the copy just read (M1 = M2 with live chains,
-- not trashed, one parent, size and checksums), the active binding's file, under the company's current PROCESSED
-- root, with exactly the frozen bytes
CREATE FUNCTION public.tfai_op_export_source_check(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  i public.tfai_export_item;
  b public.tfai_custody_binding;
  f jsonb := p->'observed';
  v_reason text;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO i FROM public.tfai_export_item WHERE export_id = x.id AND item = coalesce(p->>'item', '');
  IF NOT FOUND OR i.state <> 'EXPORTABLE' OR i.source_id IS NULL THEN
    RAISE EXCEPTION 'E-EXPORT-ITEM' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT public.tfai_verify_file_ok(f) THEN RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO b FROM public.tfai_custody_binding WHERE company_id = x.company_id AND source_id = i.source_id
   ORDER BY binding_no DESC LIMIT 1;
  v_reason := public.tfai_verify_file_reason(f);
  IF v_reason = '' AND f->>'file_id' IS DISTINCT FROM b.copy_file_id THEN v_reason := 'E-EXPORT-SOURCE-FILE'; END IF;
  IF v_reason = '' AND public.tfai_chain_root_version(x.company_id, 'PROCESSED', f->'m1'->'chain') IS DISTINCT FROM (
       SELECT d.root_version FROM public.tfai_drive_root d WHERE d.company_id = x.company_id AND d.role = 'PROCESSED'
          AND d.valid_to IS NULL) THEN
    v_reason := 'E-EXPORT-SOURCE-CHAIN';
  END IF;
  IF v_reason = '' AND (f->>'sha256' <> i.expected_sha256 OR (f->>'bytes_read')::bigint <> i.expected_size) THEN
    v_reason := 'E-EXPORT-SOURCE-CHANGED';
  END IF;
  IF v_reason <> '' THEN RAISE EXCEPTION '%', v_reason USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('item', i.item, 'ok', true);
END
$fn$;

-- a readback that could not read the file (gone or no longer readable) is recorded as a failed readback, so an
-- earlier successful one is no longer current
CREATE FUNCTION public.tfai_op_export_readback_failure(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x public.tfai_export;
  e public.tfai_export_entry;
  d public.tfai_export_destination;
  v_exec uuid := public.tfai_uuid(p->>'execution_id');
  v_reason text := coalesce(p->>'reason', '');
  v_id bigint;
BEGIN
  SELECT * INTO x FROM public.tfai_export WHERE id = public.tfai_uuid(p->>'export_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-export:' || x.id::text, 0));
  SELECT * INTO e FROM public.tfai_export_entry WHERE export_id = x.id AND item = coalesce(p->>'item', '')
   ORDER BY generation DESC LIMIT 1;
  IF NOT FOUND OR e.generation IS DISTINCT FROM (p->>'generation')::int THEN
    RAISE EXCEPTION 'E-EXPORT-READBACK-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_exec IS NULL OR v_reason NOT IN ('E-EXPORT-READBACK-NOT_FOUND', 'E-EXPORT-READBACK-FORBIDDEN') THEN
    RAISE EXCEPTION 'E-EXPORT-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO d FROM public.tfai_export_destination WHERE export_id = x.id;
  INSERT INTO public.tfai_export_readback (company_id, export_id, item, generation, dest_file_id, destination_folder_id,
                                           exports_root_version, execution_id, ok, reason, observed)
  VALUES (x.company_id, x.id, e.item, e.generation, e.dest_file_id, d.folder_id, d.exports_root_version, v_exec, false,
          v_reason, '{}'::jsonb)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('readback_id', v_id, 'item', e.item, 'generation', e.generation, 'ok', false,
                            'reason', v_reason);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_op_export_destination_check(jsonb), public.tfai_op_export_source_check(jsonb),
  public.tfai_op_export_readback_failure(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_op_export_destination_check(jsonb), public.tfai_op_export_source_check(jsonb),
  public.tfai_op_export_readback_failure(jsonb) TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
