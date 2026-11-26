-- B-08 exceptions register (FSD 0.3 §3.2 exception, §4.8, FC-09.01/09.02). Executed by tfai_migrator.
-- R-T; MUT(status, resolved_by_id, resolved_at, resolution_reason, resolution_evidence,
-- assignee_id, next_review_on); OPEN -> RESOLVED only; reason required; evidence required and
-- Owner only for HIGH/CRITICAL (policy WITH CHECK + trigger); no DELETE for anyone at runtime.
ALTER TABLE public.tfai_exception ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_exception FORCE ROW LEVEL SECURITY;

CREATE POLICY exception_app_select ON public.tfai_exception FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY exception_app_insert ON public.tfai_exception FOR INSERT TO tfai_app
  WITH CHECK (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND status = 'OPEN' AND resolved_by_id IS NULL AND resolved_at IS NULL
    AND ((raised_by_kind = 'SYSTEM' AND raised_by_id IS NULL)
         OR (raised_by_kind = 'USER' AND raised_by_id = (SELECT public.tfai_ctx_user_id())))
  );
CREATE POLICY exception_app_update ON public.tfai_exception FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()))
  WITH CHECK (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND (risk NOT IN ('HIGH', 'CRITICAL') OR (SELECT public.tfai_ctx_role()) = 'OWNER')
    AND (resolved_by_id IS NULL OR resolved_by_id = (SELECT public.tfai_ctx_user_id()))
  );

REVOKE ALL ON public.tfai_exception FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_exception TO tfai_app;
GRANT UPDATE (status, resolved_by_id, resolved_at, resolution_reason, resolution_evidence, assignee_id, next_review_on)
  ON public.tfai_exception TO tfai_app;

CREATE FUNCTION public.tfai_exception_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF ROW(NEW.company_id, NEW.code, NEW.risk, NEW.subject_type, NEW.subject_id, NEW.evidence_refs,
         NEW.raised_by_kind, NEW.raised_by_id, NEW.raised_at)
     IS DISTINCT FROM ROW(OLD.company_id, OLD.code, OLD.risk, OLD.subject_type, OLD.subject_id, OLD.evidence_refs,
                          OLD.raised_by_kind, OLD.raised_by_id, OLD.raised_at) THEN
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
CREATE TRIGGER tfai_exception_transition BEFORE UPDATE ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_transition();
REVOKE ALL ON FUNCTION public.tfai_exception_transition() FROM PUBLIC;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_exception_transition() OWNER TO tfai_svc;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
