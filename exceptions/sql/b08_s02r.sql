-- REV-CHATGPT-009 corrections to B-08 (S02R-01, S02R-07). Executed by tfai_migrator.
--   * subject types fail closed: only SOURCE is supported until later modules register more
--     (the sources module validates that a SOURCE subject exists in the same company);
--   * evidence_refs: a JSON object with known keys only (later modules extend the list);
--   * assignee, when set, must hold an ACTIVE membership of the company on an active account;
--   * insert carries no resolution metadata; the exception id is immutable.
-- Role enforcement for HIGH/CRITICAL resolution stays in the service and the RLS update
-- policy (WITH CHECK on the membership role); the transition trigger enforces reason,
-- evidence and finality, not the role.

CREATE FUNCTION public.tfai_is_active_member(p_company_id uuid, p_user_id bigint) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id
                  WHERE m.company_id = p_company_id AND m.user_id = p_user_id AND m.status = 'ACTIVE'
                    AND u.is_active)
$fn$;

CREATE FUNCTION public.tfai_exception_validate() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.subject_type NOT IN ('SOURCE') OR NEW.subject_id IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
    END IF;
    IF jsonb_typeof(NEW.evidence_refs) <> 'object' THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    FOR k IN SELECT jsonb_object_keys(NEW.evidence_refs) LOOP
      IF k NOT IN ('media_type', 'reason', 'rules', 'text_sha256', 'note') THEN
        RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
      END IF;
    END LOOP;
    IF (NEW.evidence_refs ? 'rules' AND jsonb_typeof(NEW.evidence_refs -> 'rules') <> 'array')
       OR (NEW.evidence_refs ? 'text_sha256'
           AND (NEW.evidence_refs ->> 'text_sha256') !~ '^[0-9a-f]{64}$') THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.resolution_reason <> '' OR NEW.resolution_evidence <> '' THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF NEW.assignee_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id)
     AND NOT public.tfai_is_active_member(NEW.company_id, NEW.assignee_id) THEN
    RAISE EXCEPTION 'E-INPUT-ASSIGNEE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_exception_validate BEFORE INSERT OR UPDATE ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_validate();

ALTER POLICY exception_app_insert ON public.tfai_exception
  WITH CHECK (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND status = 'OPEN' AND resolved_by_id IS NULL AND resolved_at IS NULL
    AND resolution_reason = '' AND resolution_evidence = ''
    AND ((raised_by_kind = 'SYSTEM' AND raised_by_id IS NULL)
         OR (raised_by_kind = 'USER' AND raised_by_id = (SELECT public.tfai_ctx_user_id())))
  );

REVOKE ALL ON FUNCTION public.tfai_is_active_member(uuid, bigint), public.tfai_exception_validate() FROM PUBLIC;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_is_active_member(uuid, bigint) OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_exception_validate() OWNER TO tfai_svc;

SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_is_active_member(uuid, bigint) TO tfai_app;
CREATE OR REPLACE FUNCTION public.tfai_exception_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF ROW(NEW.id, NEW.company_id, NEW.code, NEW.risk, NEW.subject_type, NEW.subject_id, NEW.evidence_refs,
         NEW.raised_by_kind, NEW.raised_by_id, NEW.raised_at)
     IS DISTINCT FROM ROW(OLD.id, OLD.company_id, OLD.code, OLD.risk, OLD.subject_type, OLD.subject_id,
                          OLD.evidence_refs, OLD.raised_by_kind, OLD.raised_by_id, OLD.raised_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  IF OLD.status = 'RESOLVED' THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- resolution is final
  END IF;
  IF NEW.status = 'OPEN' THEN
    IF NEW.resolved_by_id IS NOT NULL OR NEW.resolved_at IS NOT NULL
       OR NEW.resolution_reason <> '' OR NEW.resolution_evidence <> '' THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
    RETURN NEW;  -- assignment / review-date maintenance on an open exception
  END IF;
  IF btrim(NEW.resolution_reason) = '' THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.risk IN ('HIGH', 'CRITICAL') AND btrim(NEW.resolution_evidence) = '' THEN
    RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.resolved_by_id IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-ACTOR' USING ERRCODE = 'TFA01';
  END IF;
  NEW.resolved_at := now();
  RETURN NEW;
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
