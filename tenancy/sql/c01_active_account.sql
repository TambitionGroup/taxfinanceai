-- C-01 / C-08 (QA-S01-006; FSD 0.3 §3.4, FC-01.07, FC-01.08, FC-01.13; FD03-07).
-- Executed by tfai_migrator. New functions follow the b02/b03 pattern (created
-- by the migrator, trigger and grants attached, then ownership moved to
-- tfai_svc). Existing tfai_svc-owned functions are replaced as tfai_svc
-- (SET LOCAL ROLE; the migrator holds SET, not INHERIT, on tfai_svc).
-- tfai_svc holds CREATE on the schema only for the duration of this migration.
--
-- 1. tfai_ctx_user_id() is NULL unless the account is active. Every read
--    helper and policy derives from it, so a deactivated account reads nothing.
-- 2. The last-Owner rule counts only ACTIVE Owner memberships whose account is
--    active: in tfai_change_membership (primary control), in the deferred
--    backstop on memberships and companies, and in a new deferred backstop on
--    auth_user.is_active (catches any writer, incl. a superuser).
-- 3. tfai_op_set_account_active: the only product path that toggles
--    auth_user.is_active (Operator CLI tfai_account). The confirmation cascade
--    of FC-05.06 is added with B-06 (no confirmations exist before B-06).

GRANT CREATE ON SCHEMA public TO tfai_svc;

-- ---------------------------------------------------------------------------
-- New functions (created by the migrator).
-- 2b. Shared predicate: does this ACTIVE company lack an active-account Owner?
CREATE FUNCTION public.tfai_company_lacks_active_owner(p_company_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = p_company_id AND c.workspace_state = 'ACTIVE')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                      WHERE m.company_id = p_company_id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
                        AND u.is_active)
$fn$;

-- 2d. Backstop on accounts: deactivating an account must not leave any ACTIVE
-- company in which it is an Owner without an active-account Owner.
CREATE FUNCTION public.tfai_check_owner_account() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_membership m
              WHERE m.user_id = OLD.id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
                AND public.tfai_company_lacks_active_owner(m.company_id)) THEN
    RAISE EXCEPTION 'E-AUTH-LAST-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

-- 3. FC-01.13 Operator account deactivation / reactivation.
CREATE FUNCTION public.tfai_op_set_account_active(p_user_id bigint, p_active boolean) RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_current boolean;
BEGIN
  IF p_active IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-ACTION' USING ERRCODE = 'TFA01';
  END IF;
  SELECT u.is_active INTO v_current FROM public.auth_user u WHERE u.id = p_user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-USER-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF v_current = p_active THEN
    RAISE EXCEPTION 'E-INPUT-NOCHANGE' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT p_active THEN
    -- Same lock as tfai_change_membership, taken in id order (no deadlock).
    PERFORM 1 FROM public.tfai_company c
     WHERE c.id IN (SELECT m.company_id FROM public.tfai_membership m
                     WHERE m.user_id = p_user_id AND m.role = 'OWNER' AND m.status = 'ACTIVE')
     ORDER BY c.id FOR UPDATE;
    IF EXISTS (SELECT 1 FROM public.tfai_membership m
                JOIN public.tfai_company c ON c.id = m.company_id AND c.workspace_state = 'ACTIVE'
               WHERE m.user_id = p_user_id AND m.role = 'OWNER' AND m.status = 'ACTIVE'
                 AND NOT EXISTS (SELECT 1 FROM public.tfai_membership o JOIN public.auth_user ou ON ou.id = o.user_id
                                  WHERE o.company_id = m.company_id AND o.role = 'OWNER' AND o.status = 'ACTIVE'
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

-- Triggers on auth_user are created by its owner (the migrator), while the
-- migrator still owns (and may execute) the trigger function.
CREATE CONSTRAINT TRIGGER tfai_auth_user_owner_account
  AFTER UPDATE OF is_active ON public.auth_user
  DEFERRABLE INITIALLY DEFERRED FOR EACH ROW
  WHEN (OLD.is_active AND NOT NEW.is_active)
  EXECUTE FUNCTION public.tfai_check_owner_account();

-- tfai_svc may toggle only is_active. PUBLIC loses EXECUTE before ownership
-- moves; EXECUTE for tfai_migrator is granted by the new owner below (a grant
-- by the owner to itself would be absorbed into the owner entry on transfer).
GRANT UPDATE (is_active) ON public.auth_user TO tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_company_lacks_active_owner(uuid), public.tfai_check_owner_account(),
                       public.tfai_op_set_account_active(bigint, boolean) FROM PUBLIC;
ALTER FUNCTION public.tfai_company_lacks_active_owner(uuid) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_check_owner_account() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_op_set_account_active(bigint, boolean) OWNER TO tfai_svc;

-- ---------------------------------------------------------------------------
-- Replaced functions (owned by tfai_svc; ACLs are preserved by REPLACE).
SET LOCAL ROLE tfai_svc;

-- Operator function: tfai_migrator only (the runtime cannot change accounts).
GRANT EXECUTE ON FUNCTION public.tfai_op_set_account_active(bigint, boolean) TO tfai_migrator;

-- ---------------------------------------------------------------------------
-- 1. Context user: well-formed AND an active account. SECURITY DEFINER so the
-- result never depends on the caller's privileges on auth_user (never raises).
CREATE OR REPLACE FUNCTION public.tfai_ctx_user_id() RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  -- The cast is guarded by CASE: WHERE-clause AND does not guarantee
  -- evaluation order, CASE does (malformed values must deny, never raise).
  SELECT u.id FROM public.auth_user u
   WHERE u.id = CASE WHEN current_setting('app.user_id', true) ~ '^[0-9]{1,18}$'
                     THEN current_setting('app.user_id', true)::bigint END
     AND u.is_active
$fn$;

-- ---------------------------------------------------------------------------
-- 2a. Primary control: an Owner may be revoked or demoted only if another
-- ACTIVE Owner membership with an active account remains.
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

-- 2c. Backstop on memberships and companies (deferred; fires for every writer).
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
  IF public.tfai_company_lacks_active_owner(v_cid) THEN
    RAISE EXCEPTION 'E-AUTH-LAST-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NULL;
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
