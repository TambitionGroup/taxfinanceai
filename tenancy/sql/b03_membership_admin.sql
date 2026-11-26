-- B-03: company creation, invitations, membership administration (F-01/F-02).
-- Executed by tfai_migrator. Contract: docs/TFAI_F01_F02_Correction_Contract.md §3-§6.
-- Every function: SECURITY DEFINER, owner tfai_svc, search_path pg_catalog,pg_temp,
-- schema-qualified references, actor taken from tfai_ctx_user_id() only,
-- errors raised as SQLSTATE TFA01 with the error code as message.

ALTER TABLE public.tfai_invitation  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_invitation  FORCE  ROW LEVEL SECURITY;
ALTER TABLE public.tfai_entitlement ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_entitlement FORCE  ROW LEVEL SECURITY;

CREATE POLICY invitation_app_select ON public.tfai_invitation
  FOR SELECT TO tfai_app
  USING (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND ((SELECT public.tfai_ctx_role()) = 'OWNER' OR created_by_id = (SELECT public.tfai_ctx_user_id()))
  );
CREATE POLICY invitation_svc_all ON public.tfai_invitation
  FOR ALL TO tfai_svc USING (true) WITH CHECK (true);

CREATE POLICY entitlement_app_select ON public.tfai_entitlement
  FOR SELECT TO tfai_app USING (user_id = (SELECT public.tfai_ctx_user_id()));
CREATE POLICY entitlement_svc_select ON public.tfai_entitlement
  FOR SELECT TO tfai_svc USING (true);
CREATE POLICY entitlement_operator_all ON public.tfai_entitlement
  FOR ALL TO tfai_migrator USING (true) WITH CHECK (true);

REVOKE ALL ON public.tfai_invitation, public.tfai_entitlement FROM PUBLIC;
-- Runtime may read invitation metadata but never the token hash.
GRANT SELECT (id, company_id, kind, intended_email, role, expires_at, consumed_at, consumed_by_id, created_by_id, created_at)
  ON public.tfai_invitation TO tfai_app;
GRANT SELECT ON public.tfai_entitlement TO tfai_app;
GRANT SELECT, INSERT, UPDATE ON public.tfai_invitation TO tfai_svc;
GRANT SELECT ON public.tfai_entitlement TO tfai_svc;

-- ---------------------------------------------------------------------------
-- Shared guards
CREATE FUNCTION public.tfai_require_actor() RETURNS bigint
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_uid bigint := public.tfai_ctx_user_id();
BEGIN
  IF v_uid IS NULL OR NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = v_uid AND u.is_active) THEN
    RAISE EXCEPTION 'E-AUTH-REQUIRED' USING ERRCODE = 'TFA01';
  END IF;
  RETURN v_uid;
END
$fn$;

CREATE FUNCTION public.tfai_norm_email(p_email text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text := lower(btrim(coalesce(p_email, '')));
BEGIN
  IF length(v) > 254 OR v !~ '^[^@[:space:]]+@[^@[:space:]]+$' THEN
    RAISE EXCEPTION 'E-INPUT-EMAIL' USING ERRCODE = 'TFA01';
  END IF;
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_check_invite_args(p_token_sha256 text, p_ttl_hours integer) RETURNS void
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF p_token_sha256 IS NULL OR p_token_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-INPUT-TOKEN' USING ERRCODE = 'TFA01';
  END IF;
  IF p_ttl_hours IS NULL OR p_ttl_hours < 1 OR p_ttl_hours > 720 THEN
    RAISE EXCEPTION 'E-INPUT-TTL' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_audit(p_company uuid, p_actor bigint, p_action text, p_subject text, p_detail jsonb)
RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_actor, 'USER', p_action, left(p_subject, 200), coalesce(p_detail, '{}'::jsonb));
$fn$;

-- ---------------------------------------------------------------------------
-- FC-01.03 create own company (entitlement COMPANY_CREATE)
CREATE FUNCTION public.tfai_create_company(p_legal_name text) RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_require_actor();
  v_name text := btrim(coalesce(p_legal_name, ''));
  v_cid uuid := gen_random_uuid();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_entitlement e WHERE e.user_id = v_uid AND e.kind = 'COMPANY_CREATE') THEN
    RAISE EXCEPTION 'E-AUTH-ENTITLEMENT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_name = '' OR length(v_name) > 200 THEN
    RAISE EXCEPTION 'E-INPUT-NAME' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_company (id, legal_name, workspace_state, created_by_id)
  VALUES (v_cid, v_name, 'ACTIVE', v_uid);
  INSERT INTO public.tfai_membership (company_id, user_id, role, status, identity_assurance)
  VALUES (v_cid, v_uid, 'OWNER', 'ACTIVE', 'COMPANY_CREATOR');
  PERFORM public.tfai_audit(v_cid, v_uid, 'COMPANY_CREATED', 'company:' || v_cid, jsonb_build_object('workspace_state', 'ACTIVE'));
  RETURN v_cid;
END
$fn$;

-- FC-01.04 CPA creates OWNER_PENDING client with first-Owner invitation
CREATE FUNCTION public.tfai_create_client_company(p_legal_name text, p_owner_email text,
                                                  p_token_sha256 text, p_ttl_hours integer)
RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_require_actor();
  v_name text := btrim(coalesce(p_legal_name, ''));
  v_email text;
  v_cid uuid := gen_random_uuid();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_entitlement e WHERE e.user_id = v_uid AND e.kind = 'CPA_CLIENT_CREATE') THEN
    RAISE EXCEPTION 'E-AUTH-ENTITLEMENT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_name = '' OR length(v_name) > 200 THEN
    RAISE EXCEPTION 'E-INPUT-NAME' USING ERRCODE = 'TFA01';
  END IF;
  v_email := public.tfai_norm_email(p_owner_email);
  PERFORM public.tfai_check_invite_args(p_token_sha256, p_ttl_hours);
  IF EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = v_uid AND lower(u.email) = v_email) THEN
    RAISE EXCEPTION 'E-INV-SELF' USING ERRCODE = 'TFA01';  -- CPA cannot be the intended first Owner
  END IF;
  INSERT INTO public.tfai_company (id, legal_name, workspace_state, created_by_id)
  VALUES (v_cid, v_name, 'OWNER_PENDING', v_uid);
  INSERT INTO public.tfai_membership (company_id, user_id, role, status, identity_assurance)
  VALUES (v_cid, v_uid, 'CPA', 'ACTIVE', 'COMPANY_CREATOR');
  INSERT INTO public.tfai_invitation (id, company_id, kind, token_sha256, intended_email, role, expires_at, created_by_id)
  VALUES (gen_random_uuid(), v_cid, 'FIRST_OWNER', p_token_sha256, v_email, 'OWNER',
          now() + make_interval(hours => p_ttl_hours), v_uid);
  PERFORM public.tfai_audit(v_cid, v_uid, 'COMPANY_CREATED', 'company:' || v_cid,
                            jsonb_build_object('workspace_state', 'OWNER_PENDING'));
  PERFORM public.tfai_audit(v_cid, v_uid, 'INVITATION_CREATED', 'company:' || v_cid,
                            jsonb_build_object('kind', 'FIRST_OWNER', 'role', 'OWNER', 'intended_email', v_email));
  RETURN v_cid;
END
$fn$;

-- FC-01.06 Owner invites a member (ACTIVE company only)
CREATE FUNCTION public.tfai_invite_member(p_company_id uuid, p_email text, p_role text,
                                          p_token_sha256 text, p_ttl_hours integer)
RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_require_actor();
  v_state text;
  v_role text;
  v_email text;
  v_iid uuid := gen_random_uuid();
BEGIN
  IF p_role IS NULL OR p_role NOT IN ('OWNER', 'USER', 'CPA') THEN
    RAISE EXCEPTION 'E-ROLE-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  IF p_company_id IS NULL OR p_company_id IS DISTINCT FROM public.tfai_ctx_company_id() THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  SELECT c.workspace_state INTO v_state FROM public.tfai_company c WHERE c.id = p_company_id FOR UPDATE;
  SELECT m.role INTO v_role FROM public.tfai_membership m
   WHERE m.company_id = p_company_id AND m.user_id = v_uid AND m.status = 'ACTIVE';
  IF v_role IS DISTINCT FROM 'OWNER' THEN
    RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_state <> 'ACTIVE' THEN
    RAISE EXCEPTION 'E-WS-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  v_email := public.tfai_norm_email(p_email);
  PERFORM public.tfai_check_invite_args(p_token_sha256, p_ttl_hours);
  INSERT INTO public.tfai_invitation (id, company_id, kind, token_sha256, intended_email, role, expires_at, created_by_id)
  VALUES (v_iid, p_company_id, 'MEMBER', p_token_sha256, v_email, p_role,
          now() + make_interval(hours => p_ttl_hours), v_uid);
  PERFORM public.tfai_audit(p_company_id, v_uid, 'INVITATION_CREATED', 'invitation:' || v_iid,
                            jsonb_build_object('kind', 'MEMBER', 'role', p_role, 'intended_email', v_email));
  RETURN v_iid;
END
$fn$;

-- FC-01.05 accept invitation (pre-provisioned, signed-in intended recipient)
CREATE FUNCTION public.tfai_accept_invitation(p_token_sha256 text) RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_require_actor();
  v_inv public.tfai_invitation%ROWTYPE;
  v_state text;
  v_creator_role text;
  v_email text;
BEGIN
  IF p_token_sha256 IS NULL OR p_token_sha256 !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO v_inv FROM public.tfai_invitation i WHERE i.token_sha256 = p_token_sha256 FOR UPDATE;
  IF NOT FOUND OR v_inv.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  IF v_inv.expires_at <= now() THEN
    RAISE EXCEPTION 'E-INV-EXPIRED' USING ERRCODE = 'TFA01';
  END IF;
  SELECT lower(u.email) INTO v_email FROM public.auth_user u WHERE u.id = v_uid;
  IF v_email IS DISTINCT FROM v_inv.intended_email THEN
    RAISE EXCEPTION 'E-INV-RECIPIENT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT c.workspace_state INTO v_state FROM public.tfai_company c WHERE c.id = v_inv.company_id FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.tfai_membership m
              WHERE m.company_id = v_inv.company_id AND m.user_id = v_uid AND m.status = 'ACTIVE') THEN
    RAISE EXCEPTION 'E-INV-MEMBER' USING ERRCODE = 'TFA01';  -- no self-promotion through invitations
  END IF;
  SELECT m.role INTO v_creator_role FROM public.tfai_membership m
   WHERE m.company_id = v_inv.company_id AND m.user_id = v_inv.created_by_id AND m.status = 'ACTIVE';
  IF v_inv.kind = 'FIRST_OWNER' THEN
    IF v_state <> 'OWNER_PENDING' OR v_creator_role IS NULL THEN
      RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';
    END IF;
  ELSE
    IF v_state <> 'ACTIVE' OR v_creator_role IS DISTINCT FROM 'OWNER' THEN
      RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';  -- inviter lost Owner authority
    END IF;
  END IF;
  INSERT INTO public.tfai_membership (company_id, user_id, role, status, identity_assurance, granted_by_id)
  VALUES (v_inv.company_id, v_uid, v_inv.role, 'ACTIVE', 'INVITE_TOKEN_ONLY', v_inv.created_by_id);
  IF v_inv.kind = 'FIRST_OWNER' THEN
    UPDATE public.tfai_company SET workspace_state = 'ACTIVE' WHERE id = v_inv.company_id;
  END IF;
  UPDATE public.tfai_invitation SET consumed_at = now(), consumed_by_id = v_uid WHERE id = v_inv.id;
  PERFORM public.tfai_audit(v_inv.company_id, v_uid, 'INVITATION_ACCEPTED', 'invitation:' || v_inv.id,
                            jsonb_build_object('kind', v_inv.kind, 'role', v_inv.role,
                                               'identity_assurance', 'INVITE_TOKEN_ONLY'));
  RETURN v_inv.company_id;
END
$fn$;

-- FC-01.07 change role / revoke (Owner; serialized on the company row)
CREATE FUNCTION public.tfai_change_membership(p_company_id uuid, p_membership_id bigint,
                                              p_action text, p_new_role text)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_require_actor();
  v_state text;
  v_caller_role text;
  v_target public.tfai_membership%ROWTYPE;
  v_other_owners integer;
BEGIN
  IF p_action IS NULL OR p_action NOT IN ('REVOKE', 'CHANGE_ROLE') THEN
    RAISE EXCEPTION 'E-INPUT-ACTION' USING ERRCODE = 'TFA01';
  END IF;
  IF p_action = 'CHANGE_ROLE' AND (p_new_role IS NULL OR p_new_role NOT IN ('OWNER', 'USER', 'CPA')) THEN
    RAISE EXCEPTION 'E-ROLE-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  IF p_company_id IS NULL OR p_company_id IS DISTINCT FROM public.tfai_ctx_company_id() THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  -- Serialize every membership change of this company. Statements below run
  -- after the lock and therefore see all previously committed changes.
  SELECT c.workspace_state INTO v_state FROM public.tfai_company c WHERE c.id = p_company_id FOR UPDATE;
  SELECT m.role INTO v_caller_role FROM public.tfai_membership m
   WHERE m.company_id = p_company_id AND m.user_id = v_uid AND m.status = 'ACTIVE';
  IF v_caller_role IS DISTINCT FROM 'OWNER' THEN
    RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_state <> 'ACTIVE' THEN
    RAISE EXCEPTION 'E-WS-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO v_target FROM public.tfai_membership m
   WHERE m.id = p_membership_id AND m.company_id = p_company_id AND m.status = 'ACTIVE' FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF p_action = 'CHANGE_ROLE' AND v_target.user_id = v_uid THEN
    RAISE EXCEPTION 'E-AUTH-SELF-ROLE' USING ERRCODE = 'TFA01';
  END IF;
  IF p_action = 'CHANGE_ROLE' AND v_target.role = p_new_role THEN
    RAISE EXCEPTION 'E-INPUT-NOCHANGE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_target.role = 'OWNER' AND (p_action = 'REVOKE' OR p_new_role <> 'OWNER') THEN
    SELECT count(*) INTO v_other_owners FROM public.tfai_membership m
     WHERE m.company_id = p_company_id AND m.role = 'OWNER' AND m.status = 'ACTIVE' AND m.id <> v_target.id;
    IF v_other_owners = 0 THEN
      RAISE EXCEPTION 'E-AUTH-LAST-OWNER' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF p_action = 'REVOKE' THEN
    UPDATE public.tfai_membership SET status = 'REVOKED', revoked_at = now(), revoked_by_id = v_uid
     WHERE id = v_target.id;
    PERFORM public.tfai_audit(p_company_id, v_uid, 'MEMBERSHIP_REVOKED', 'membership:' || v_target.id,
                              jsonb_build_object('user_id', v_target.user_id, 'role', v_target.role));
  ELSE
    UPDATE public.tfai_membership SET role = p_new_role WHERE id = v_target.id;
    PERFORM public.tfai_audit(p_company_id, v_uid, 'MEMBERSHIP_ROLE_CHANGED', 'membership:' || v_target.id,
                              jsonb_build_object('user_id', v_target.user_id, 'from', v_target.role, 'to', p_new_role));
  END IF;
END
$fn$;

-- Backstop (not the primary control): an ACTIVE company must always have an
-- ACTIVE Owner at commit. Fires for every writer incl. superuser. SECURITY
-- DEFINER is required: a deferred trigger runs at COMMIT as the session user,
-- whose RLS view (e.g. an accepting USER without company context) cannot see
-- the other memberships (defect DEV-D01). Not callable directly (returns trigger).
CREATE FUNCTION public.tfai_check_owner_present() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_cid uuid;
BEGIN
  IF TG_TABLE_NAME = 'tfai_company' THEN
    v_cid := NEW.id;
  ELSIF TG_OP = 'DELETE' THEN
    v_cid := OLD.company_id;
  ELSE
    v_cid := NEW.company_id;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = v_cid AND c.workspace_state = 'ACTIVE')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_membership m
                      WHERE m.company_id = v_cid AND m.role = 'OWNER' AND m.status = 'ACTIVE') THEN
    RAISE EXCEPTION 'E-AUTH-LAST-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;
CREATE CONSTRAINT TRIGGER tfai_membership_owner_present
  AFTER INSERT OR UPDATE OR DELETE ON public.tfai_membership
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_check_owner_present();
CREATE CONSTRAINT TRIGGER tfai_company_owner_present
  AFTER INSERT OR UPDATE OF workspace_state ON public.tfai_company
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_check_owner_present();

-- ---------------------------------------------------------------------------
-- EXECUTE grants, then ownership (see b02_rls.sql for ordering rationale).
REVOKE ALL ON FUNCTION
  public.tfai_require_actor(), public.tfai_norm_email(text), public.tfai_check_invite_args(text, integer),
  public.tfai_audit(uuid, bigint, text, text, jsonb),
  public.tfai_create_company(text), public.tfai_create_client_company(text, text, text, integer),
  public.tfai_invite_member(uuid, text, text, text, integer), public.tfai_accept_invitation(text),
  public.tfai_change_membership(uuid, bigint, text, text), public.tfai_check_owner_present()
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_create_company(text), public.tfai_create_client_company(text, text, text, integer),
  public.tfai_invite_member(uuid, text, text, text, integer), public.tfai_accept_invitation(text),
  public.tfai_change_membership(uuid, bigint, text, text)
TO tfai_app;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_require_actor() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_norm_email(text) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_check_invite_args(text, integer) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_audit(uuid, bigint, text, text, jsonb) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_create_company(text) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_create_client_company(text, text, text, integer) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_invite_member(uuid, text, text, text, integer) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_accept_invitation(text) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_change_membership(uuid, bigint, text, text) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_check_owner_present() OWNER TO tfai_svc;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
