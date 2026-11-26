-- Architecture H-1 call contract (docs/architecture/TFAI_Architecture_Delta_H1_Serverless_MCP.md §2).
-- Executed by tfai_migrator. The MCP Worker runs exactly one statement per tool call as tfai_app:
--   SELECT public.tfai_api_call(tool, cred, input)
-- tfai_api_call (SECURITY INVOKER) authenticates the connection through a SECURITY DEFINER helper,
-- sets the transaction-local context, checks company membership (same validation as the web
-- middleware), dispatches to the catalogued tool function (SECURITY INVOKER: RLS applies), and turns
-- a refusal into {ok:false, code} plus a DENY audit event after the tool's work rolled back.

-- Connections: a verified sign-in of one user through the Worker (OAuth subject stored hashed).
CREATE TABLE public.tfai_connection (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id bigint NOT NULL REFERENCES public.auth_user (id),
  provider text NOT NULL CHECK (provider IN ('GOOGLE', 'TEST')),
  subject_sha256 text NOT NULL CHECK (subject_sha256 ~ '^[0-9a-f]{64}$'),
  created_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz,
  UNIQUE (provider, subject_sha256)
);
REVOKE ALL ON public.tfai_connection FROM PUBLIC;
GRANT SELECT ON public.tfai_connection TO tfai_svc;  -- non-tenant; runtime has no grant (read via tfai_api_authn)

-- Authority matrix (mirror of tenancy.authority; a test asserts they are equal).
CREATE TABLE public.tfai_authority (
  action text PRIMARY KEY CHECK (action ~ '^[A-Z][A-Z_]+$'),
  roles text[] NOT NULL CHECK (roles <@ ARRAY['OWNER', 'USER', 'CPA']::text[] AND cardinality(roles) > 0),
  pending_allowed boolean NOT NULL
);
INSERT INTO public.tfai_authority (action, roles, pending_allowed) VALUES
  ('MANAGE_MEMBERSHIP', '{OWNER}', false),
  ('MANAGE_SETTINGS', '{OWNER}', false),
  ('PROPOSE_SETTINGS_CHANGE', '{OWNER,USER,CPA}', true),
  ('IMPORT_SOURCES', '{OWNER,USER,CPA}', true),
  ('RUN_ACTIVE_SKILL', '{OWNER,USER,CPA}', false),
  ('EDIT_DRAFT', '{OWNER,USER,CPA}', true),
  ('RECORD_POSTING_ATTESTATION', '{OWNER,USER,CPA}', false),
  ('RECORD_CPA_CONCLUSION', '{CPA}', false),
  ('CONFIRM_PROPOSAL', '{OWNER}', false),
  ('ACTIVATE_SKILL', '{OWNER}', false),
  ('RELEASE_QUARANTINE', '{OWNER}', false),
  ('RECORD_INVOICE_SEND', '{OWNER}', false),
  ('DRAFT_EXPORT', '{OWNER,USER,CPA}', true),
  ('FULL_EXPORT', '{OWNER}', false),
  ('RAISE_EXCEPTION', '{OWNER,USER,CPA}', true),
  ('RESOLVE_EXCEPTION', '{OWNER,USER,CPA}', true),
  ('RESOLVE_EXCEPTION_HIGH', '{OWNER}', false),
  ('RESOLVE_MATCH_DIFFERENCE', '{OWNER}', false);
REVOKE ALL ON public.tfai_authority FROM PUBLIC;
GRANT SELECT ON public.tfai_authority TO tfai_app, tfai_svc;  -- global reference, read-only

-- Tool catalogue (route/command inventory, T05-09): the only functions tfai_api_call dispatches to.
CREATE TABLE public.tfai_tool (
  name text PRIMARY KEY CHECK (name ~ '^[a-z][a-z0-9_]{2,62}$'),
  fn text NOT NULL UNIQUE CHECK (fn ~ '^tfai_tool_[a-z0-9_]+$'),
  needs_company boolean NOT NULL DEFAULT true,
  deny_action text NOT NULL CHECK (deny_action ~ '^DENY_[A-Z_]+$'),
  subject_prefix text CHECK (subject_prefix ~ '^[a-z_]+$'),
  subject_key text CHECK (subject_key ~ '^[a-z_]+$'),
  read_only boolean NOT NULL DEFAULT false,
  description text NOT NULL
);
REVOKE ALL ON public.tfai_tool FROM PUBLIC;
GRANT SELECT ON public.tfai_tool TO tfai_app;  -- global reference, read-only

GRANT CREATE ON SCHEMA public TO tfai_svc;

CREATE FUNCTION public.tfai_api_authn(p_cred jsonb) RETURNS bigint
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint;
BEGIN
  IF jsonb_typeof(p_cred) <> 'object'
     OR coalesce(p_cred->>'connection_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR coalesce(p_cred->>'user_id', '') !~ '^[1-9][0-9]{0,17}$' THEN
    RETURN NULL;
  END IF;
  SELECT c.user_id INTO v_uid
    FROM public.tfai_connection c JOIN public.auth_user u ON u.id = c.user_id
   WHERE c.id = (p_cred->>'connection_id')::uuid AND c.user_id = (p_cred->>'user_id')::bigint
     AND c.revoked_at IS NULL AND u.is_active;
  RETURN v_uid;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_api_authn(jsonb) FROM PUBLIC;
ALTER FUNCTION public.tfai_api_authn(jsonb) OWNER TO tfai_svc;

CREATE FUNCTION public.tfai_require(p_action text) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a record;
  v_role text := public.tfai_ctx_role();
  v_state text;
BEGIN
  SELECT * INTO a FROM public.tfai_authority WHERE action = p_action;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'unknown authority action %', p_action;  -- a defect, not a refusal
  END IF;
  IF v_role IS NULL THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT v_role = ANY (a.roles) THEN
    RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01';
  END IF;
  SELECT workspace_state INTO v_state FROM public.tfai_company WHERE id = public.tfai_ctx_company_id();
  IF v_state IS DISTINCT FROM 'ACTIVE' AND NOT a.pending_allowed THEN
    RAISE EXCEPTION 'E-WS-PENDING' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- DENY event (FSD §9.1): company-level while the context company is valid, else instance-level
-- with the company in the detail (the context is no longer valid, e.g. membership revoked).
CREATE FUNCTION public.tfai_deny(p_action text, p_subject text, p_code text, p_detail jsonb DEFAULT '{}'::jsonb)
RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_detail jsonb := coalesce(p_detail, '{}'::jsonb) || jsonb_build_object('code', left(p_code, 48));
BEGIN
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, public.tfai_ctx_user_id(), 'USER', p_action, left(p_subject, 200), v_detail);
END
$fn$;

CREATE FUNCTION public.tfai_audit(p_action text, p_subject text, p_detail jsonb DEFAULT '{}'::jsonb)
RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), 'USER', p_action, left(p_subject, 200),
          coalesce(p_detail, '{}'::jsonb));
$fn$;

CREATE FUNCTION public.tfai_api_call(p_tool text, p_cred jsonb, p_input jsonb) RETURNS jsonb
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
  -- instance mode (B-11A): mutating tools are refused in MAINTENANCE
  IF NOT t.read_only THEN
    SELECT mode INTO v_state FROM public.tfai_instance WHERE id = 1;
    IF v_state = 'MAINTENANCE' THEN
      RETURN jsonb_build_object('ok', false, 'code', 'E-MAINTENANCE');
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

REVOKE ALL ON FUNCTION public.tfai_require(text), public.tfai_deny(text, text, text, jsonb),
  public.tfai_audit(text, text, jsonb), public.tfai_api_call(text, jsonb, jsonb) FROM PUBLIC;
ALTER FUNCTION public.tfai_require(text) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_deny(text, text, text, jsonb) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_audit(text, text, jsonb) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_api_call(text, jsonb, jsonb) OWNER TO tfai_svc;
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_api_authn(jsonb), public.tfai_require(text),
  public.tfai_deny(text, text, text, jsonb), public.tfai_audit(text, text, jsonb),
  public.tfai_api_call(text, jsonb, jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
