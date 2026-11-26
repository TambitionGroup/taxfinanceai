-- B-02: tenant isolation (F-01 correction). Executed by tfai_migrator.
-- Contract: docs/TFAI_F01_F02_Correction_Contract.md §2-§3, §7.

-- New functions never grant EXECUTE to PUBLIC by default.
ALTER DEFAULT PRIVILEGES FOR ROLE tfai_migrator REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- ---------------------------------------------------------------------------
-- Context helpers. Malformed values yield NULL (deny), never a cast error.
CREATE FUNCTION public.tfai_ctx_user_id() RETURNS bigint
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN current_setting('app.user_id', true) ~ '^[0-9]{1,18}$'
              THEN current_setting('app.user_id', true)::bigint END
$fn$;

-- Validated company context: the setting is honoured only if the context user
-- holds an ACTIVE membership in that company. Runs as tfai_svc, whose policy on
-- tfai_membership is USING (true); it never evaluates the caller's policy, so
-- policies that call it are not recursive.
CREATE FUNCTION public.tfai_ctx_company_id() RETURNS uuid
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
  PERFORM 1 FROM public.tfai_membership m
   WHERE m.company_id = v_cid AND m.user_id = v_uid AND m.status = 'ACTIVE';
  IF FOUND THEN
    RETURN v_cid;
  END IF;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_ctx_role() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT m.role FROM public.tfai_membership m
   WHERE m.company_id = public.tfai_ctx_company_id()
     AND m.user_id = public.tfai_ctx_user_id()
     AND m.status = 'ACTIVE'
$fn$;

-- ---------------------------------------------------------------------------
-- Row-level security: enabled and forced (applies to the table owner too).
ALTER TABLE public.tfai_company     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_company     FORCE  ROW LEVEL SECURITY;
ALTER TABLE public.tfai_membership  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_membership  FORCE  ROW LEVEL SECURITY;
ALTER TABLE public.tfai_audit_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_audit_event FORCE  ROW LEVEL SECURITY;

-- Membership (own-membership bootstrap, non-recursive):
--  * no validated company context: the caller's own rows only;
--  * validated company context: that company's rows only.
CREATE POLICY membership_app_select ON public.tfai_membership
  FOR SELECT TO tfai_app
  USING (
    company_id = (SELECT public.tfai_ctx_company_id())
    OR ((SELECT public.tfai_ctx_company_id()) IS NULL AND user_id = (SELECT public.tfai_ctx_user_id()))
  );
CREATE POLICY membership_svc_all ON public.tfai_membership
  FOR ALL TO tfai_svc USING (true) WITH CHECK (true);

-- Company: the validated context company, or (no context) companies where the
-- caller has an ACTIVE membership (company switcher).
CREATE POLICY company_app_select ON public.tfai_company
  FOR SELECT TO tfai_app
  USING (
    id = (SELECT public.tfai_ctx_company_id())
    OR ((SELECT public.tfai_ctx_company_id()) IS NULL AND EXISTS (
          SELECT 1 FROM public.tfai_membership m
           WHERE m.company_id = tfai_company.id
             AND m.user_id = (SELECT public.tfai_ctx_user_id())
             AND m.status = 'ACTIVE'))
  );
CREATE POLICY company_svc_all ON public.tfai_company
  FOR ALL TO tfai_svc USING (true) WITH CHECK (true);

-- Audit: tenant-specific rows need validated context; runtime may append only
-- as itself, either to its context company or as an instance-level event.
CREATE POLICY audit_app_select ON public.tfai_audit_event
  FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY audit_app_insert ON public.tfai_audit_event
  FOR INSERT TO tfai_app
  WITH CHECK (
    actor_kind = 'USER'
    AND actor_user_id = (SELECT public.tfai_ctx_user_id())
    AND (company_id IS NULL OR company_id = (SELECT public.tfai_ctx_company_id()))
  );
CREATE POLICY audit_svc_insert ON public.tfai_audit_event
  FOR INSERT TO tfai_svc WITH CHECK (true);
CREATE POLICY audit_operator_select ON public.tfai_audit_event
  FOR SELECT TO tfai_migrator USING (company_id IS NULL);
CREATE POLICY audit_operator_insert ON public.tfai_audit_event
  FOR INSERT TO tfai_migrator WITH CHECK (company_id IS NULL AND actor_kind = 'OPERATOR');

CREATE FUNCTION public.tfai_audit_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-AUDIT-APPEND-ONLY' USING ERRCODE = 'TFA01';
END
$fn$;
CREATE TRIGGER tfai_audit_no_update_delete BEFORE UPDATE OR DELETE ON public.tfai_audit_event
  FOR EACH ROW EXECUTE FUNCTION public.tfai_audit_immutable();
CREATE TRIGGER tfai_audit_no_truncate BEFORE TRUNCATE ON public.tfai_audit_event
  FOR EACH STATEMENT EXECUTE FUNCTION public.tfai_audit_immutable();

-- ---------------------------------------------------------------------------
-- Grants. Runtime: read-only on company/membership; append-only on audit.
REVOKE ALL ON public.tfai_company, public.tfai_membership, public.tfai_audit_event FROM PUBLIC;
GRANT SELECT ON public.tfai_company, public.tfai_membership TO tfai_app;
GRANT SELECT, INSERT ON public.tfai_audit_event TO tfai_app;
GRANT USAGE ON SEQUENCE public.tfai_audit_event_id_seq TO tfai_app, tfai_svc;
GRANT SELECT, INSERT, UPDATE ON public.tfai_company, public.tfai_membership TO tfai_svc;
GRANT INSERT ON public.tfai_audit_event TO tfai_svc;
GRANT USAGE ON SEQUENCE public.tfai_membership_id_seq TO tfai_svc;
GRANT SELECT ON public.auth_user TO tfai_svc;

-- Function EXECUTE grants first (the migrator loses grant rights once
-- ownership moves), then ownership. tfai_svc needs CREATE on the schema only
-- while ownership is reassigned; it is revoked immediately afterwards.
REVOKE ALL ON FUNCTION public.tfai_ctx_user_id(), public.tfai_ctx_company_id(),
                       public.tfai_ctx_role(), public.tfai_audit_immutable() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_ctx_user_id(), public.tfai_ctx_company_id(),
                          public.tfai_ctx_role() TO tfai_app;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_ctx_user_id()     OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_ctx_company_id()  OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_ctx_role()        OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_audit_immutable() OWNER TO tfai_svc;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
