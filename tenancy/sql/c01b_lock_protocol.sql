-- REV-CHATGPT-006 S01R-01 / S01R-02: one lock protocol for account and membership
-- changes (docs/design/TFAI_C01_Lock_Protocol.md). Executed by tfai_migrator.
--   L1 tfai_company FOR UPDATE (ascending id) -> L2 auth_user (FOR SHARE re-check /
--   FOR UPDATE toggle / FK KEY SHARE) -> L3 tfai_membership / tfai_invitation.
-- Every function re-checks its actor (and acceptance its inviter) after the
-- company lock; the operator toggle locks companies before the account and
-- refuses E-CONFLICT if the Owner set changed meanwhile; both deferred
-- backstops lock the affected companies before evaluating I-02 and refuse
-- owner-affecting changes under REPEATABLE READ (E-ISOLATION).

GRANT CREATE ON SCHEMA public TO tfai_svc;

-- New helper (created by the migrator, then owned by tfai_svc).
CREATE FUNCTION public.tfai_lock_active_actor(p_uid bigint) RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  -- FOR SHARE waits for a concurrent account toggle (FOR UPDATE) and, under
  -- READ COMMITTED, re-evaluates is_active on the committed row version.
  PERFORM 1 FROM public.auth_user u WHERE u.id = p_uid AND u.is_active FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-AUTH-REQUIRED' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_lock_active_actor(bigint) FROM PUBLIC;
ALTER FUNCTION public.tfai_lock_active_actor(bigint) OWNER TO tfai_svc;

SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_create_company(p_legal_name text) RETURNS uuid
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_require_actor();
  v_name text := btrim(coalesce(p_legal_name, ''));
  v_cid uuid := gen_random_uuid();
BEGIN
  PERFORM public.tfai_lock_active_actor(v_uid);  -- L2 (no L1 in this function)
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

CREATE OR REPLACE FUNCTION public.tfai_create_client_company(p_legal_name text, p_owner_email text,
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
  PERFORM public.tfai_lock_active_actor(v_uid);  -- L2 (no L1 in this function)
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

CREATE OR REPLACE FUNCTION public.tfai_invite_member(p_company_id uuid, p_email text, p_role text,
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
  SELECT c.workspace_state INTO v_state FROM public.tfai_company c WHERE c.id = p_company_id FOR UPDATE;  -- L1
  PERFORM public.tfai_lock_active_actor(v_uid);  -- L2: actor re-checked after serialization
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

CREATE OR REPLACE FUNCTION public.tfai_accept_invitation(p_token_sha256 text) RETURNS uuid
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
  -- Lock protocol: company (L1), then accounts (L2), then the invitation row (L3).
  SELECT * INTO v_inv FROM public.tfai_invitation i WHERE i.token_sha256 = p_token_sha256;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  SELECT c.workspace_state INTO v_state FROM public.tfai_company c WHERE c.id = v_inv.company_id FOR UPDATE;  -- L1
  PERFORM public.tfai_lock_active_actor(v_uid);  -- L2: acceptor re-checked after serialization
  PERFORM 1 FROM public.auth_user u WHERE u.id = v_inv.created_by_id FOR SHARE;  -- L2: inviter account
  SELECT * INTO v_inv FROM public.tfai_invitation i WHERE i.id = v_inv.id FOR UPDATE;  -- L3, re-read
  IF v_inv.consumed_at IS NOT NULL THEN
    RAISE EXCEPTION 'E-INV-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  IF v_inv.expires_at <= now() THEN
    RAISE EXCEPTION 'E-INV-EXPIRED' USING ERRCODE = 'TFA01';
  END IF;
  SELECT lower(u.email) INTO v_email FROM public.auth_user u WHERE u.id = v_uid;
  IF v_email IS DISTINCT FROM v_inv.intended_email THEN
    RAISE EXCEPTION 'E-INV-RECIPIENT' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_membership m
              WHERE m.company_id = v_inv.company_id AND m.user_id = v_uid AND m.status = 'ACTIVE') THEN
    RAISE EXCEPTION 'E-INV-MEMBER' USING ERRCODE = 'TFA01';  -- no self-promotion through invitations
  END IF;
  -- Inviter eligibility: ACTIVE membership AND active account (S01R-01).
  SELECT m.role INTO v_creator_role FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
   WHERE m.company_id = v_inv.company_id AND m.user_id = v_inv.created_by_id AND m.status = 'ACTIVE' AND u.is_active;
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

CREATE OR REPLACE FUNCTION public.tfai_change_membership(p_company_id uuid, p_membership_id bigint,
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
  -- Serialize every membership change and account deactivation affecting this
  -- company. Statements below run after the lock and see committed changes.
  SELECT c.workspace_state INTO v_state FROM public.tfai_company c WHERE c.id = p_company_id FOR UPDATE;  -- L1
  PERFORM public.tfai_lock_active_actor(v_uid);  -- L2: actor re-checked after serialization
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
    SELECT count(*) INTO v_other_owners
      FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
     WHERE m.company_id = p_company_id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
       AND m.id <> v_target.id AND u.is_active;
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

-- FC-01.13 operator toggle: L1 (Owner companies, ascending) -> L2 (account).
CREATE OR REPLACE FUNCTION public.tfai_op_set_account_active(p_user_id bigint, p_active boolean) RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_current boolean;
  v_set uuid[] := '{}';
  v_set2 uuid[];
BEGIN
  IF p_active IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-ACTION' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = p_user_id) THEN
    RAISE EXCEPTION 'E-USER-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT p_active THEN
    SELECT coalesce(array_agg(DISTINCT m.company_id ORDER BY m.company_id), '{}') INTO v_set
      FROM public.tfai_membership m
     WHERE m.user_id = p_user_id AND m.role = 'OWNER' AND m.status = 'ACTIVE';
    PERFORM 1 FROM public.tfai_company c WHERE c.id = ANY (v_set) ORDER BY c.id FOR UPDATE;  -- L1
  END IF;
  SELECT u.is_active INTO v_current FROM public.auth_user u WHERE u.id = p_user_id FOR UPDATE;  -- L2
  IF v_current = p_active THEN
    RAISE EXCEPTION 'E-INPUT-NOCHANGE' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT p_active THEN
    SELECT coalesce(array_agg(DISTINCT m.company_id ORDER BY m.company_id), '{}') INTO v_set2
      FROM public.tfai_membership m
     WHERE m.user_id = p_user_id AND m.role = 'OWNER' AND m.status = 'ACTIVE';
    IF NOT (v_set2 <@ v_set) THEN
      -- A promotion or acceptance committed between enumeration and locking.
      RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01';
    END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_company c
                WHERE c.id = ANY (v_set2) AND c.workspace_state = 'ACTIVE'
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_membership o JOIN public.auth_user ou ON ou.id = o.user_id
                                   WHERE o.company_id = c.id AND o.role = 'OWNER' AND o.status = 'ACTIVE'
                                     AND o.user_id <> p_user_id AND ou.is_active)) THEN
      RAISE EXCEPTION 'E-AUTH-LAST-OWNER-ACCOUNT' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  UPDATE public.auth_user SET is_active = p_active WHERE id = p_user_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', CASE WHEN p_active THEN 'ACCOUNT_REACTIVATED' ELSE 'ACCOUNT_DEACTIVATED' END,
          'user:' || p_user_id, '{}'::jsonb);
END
$fn$;

-- Backstops (deferred; every writer). L1 before the predicate; REPEATABLE READ refused.
CREATE OR REPLACE FUNCTION public.tfai_check_owner_present() RETURNS trigger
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
  IF current_setting('transaction_isolation') = 'repeatable read' THEN
    RAISE EXCEPTION 'E-ISOLATION' USING ERRCODE = 'TFA01',
      DETAIL = 'owner-affecting changes require READ COMMITTED or SERIALIZABLE';
  END IF;
  PERFORM 1 FROM public.tfai_company c WHERE c.id = v_cid FOR UPDATE;  -- L1: serialize concurrent writers
  IF public.tfai_company_lacks_active_owner(v_cid) THEN
    RAISE EXCEPTION 'E-AUTH-LAST-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_check_owner_account() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF current_setting('transaction_isolation') = 'repeatable read' THEN
    RAISE EXCEPTION 'E-ISOLATION' USING ERRCODE = 'TFA01',
      DETAIL = 'owner-affecting changes require READ COMMITTED or SERIALIZABLE';
  END IF;
  PERFORM 1 FROM public.tfai_company c
   WHERE c.id IN (SELECT m.company_id FROM public.tfai_membership m
                   WHERE m.user_id = OLD.id AND m.role = 'OWNER' AND m.status = 'ACTIVE')
   ORDER BY c.id FOR UPDATE;  -- L1, ascending
  IF EXISTS (SELECT 1 FROM public.tfai_membership m
              WHERE m.user_id = OLD.id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
                AND public.tfai_company_lacks_active_owner(m.company_id)) THEN
    RAISE EXCEPTION 'E-AUTH-LAST-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
