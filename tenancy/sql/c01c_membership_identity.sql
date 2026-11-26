-- REV-CHATGPT-007 S01R-02-R: a membership's company and user are immutable for
-- every writer (including a superuser). The deferred last-Owner backstop checks
-- the company of the changed row; reassigning a row to another company would
-- otherwise leave the old company without an Owner while the new one passes.
-- Membership changes are expressed as status/role updates or new rows only.
-- Executed by tfai_migrator (owner of tfai_membership).
CREATE FUNCTION public.tfai_membership_identity_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-MEMBERSHIP-IMMUTABLE' USING ERRCODE = 'TFA01',
    DETAIL = 'tfai_membership.company_id and user_id cannot change; revoke and create a new membership';
END
$fn$;
CREATE TRIGGER tfai_membership_identity_immutable
  BEFORE UPDATE OF company_id, user_id ON public.tfai_membership
  FOR EACH ROW
  WHEN (OLD.company_id IS DISTINCT FROM NEW.company_id OR OLD.user_id IS DISTINCT FROM NEW.user_id)
  EXECUTE FUNCTION public.tfai_membership_identity_immutable();
REVOKE ALL ON FUNCTION public.tfai_membership_identity_immutable() FROM PUBLIC;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_membership_identity_immutable() OWNER TO tfai_svc;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
