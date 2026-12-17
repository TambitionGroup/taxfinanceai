-- WP-00 review TFAI-RR-R1A-WP00-001, finding WP00-REV-001 (FSD 1.0 FU-35; SET-001, SET-012): one user per
-- installation, enforced where an account is reactivated. Migration 0013 refuses an installation that already serves a
-- second person, but the Operator's reactivation (tfai_account --reactivate) could still make a second account active
-- afterwards. tfai_op_set_account_active now refuses a reactivation while any other account is active or holds an
-- ACTIVE membership (E-SECOND-USER), before anything changes; every account row is locked in ascending id order first
-- (L2, docs/design/TFAI_C01_Lock_Protocol.md), so two reactivations cannot both pass. Deactivation is unchanged
-- (E-AUTH-LAST-OWNER-ACCOUNT stays). Executed by tfai_migrator; the function stays owned by tfai_svc (ACLs are
-- preserved by REPLACE).

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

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
  IF p_active THEN
    PERFORM 1 FROM public.auth_user u ORDER BY u.id FOR UPDATE;  -- L2, every account (WP00-REV-001)
  END IF;
  SELECT u.is_active INTO v_current FROM public.auth_user u WHERE u.id = p_user_id FOR UPDATE;  -- L2
  IF v_current = p_active THEN
    RAISE EXCEPTION 'E-INPUT-NOCHANGE' USING ERRCODE = 'TFA01';
  END IF;
  -- WP00-REV-001 (FU-35): one user per installation; nothing has changed yet
  IF p_active AND (EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id <> p_user_id AND u.is_active)
                   OR EXISTS (SELECT 1 FROM public.tfai_membership m WHERE m.user_id <> p_user_id AND m.status = 'ACTIVE')) THEN
    RAISE EXCEPTION 'E-SECOND-USER' USING ERRCODE = 'TFA01',
      DETAIL = 'Another account is active or holds an ACTIVE membership; one user per installation (FSD 1.0 FU-35). '
               'Nothing was changed.';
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

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
