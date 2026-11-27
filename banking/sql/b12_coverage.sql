-- B-12 statement coverage check (FSD 0.3 FC-03.04) and the evidence-reference key registry.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

-- Evidence-reference keys allowed on exceptions: a registry instead of a list inside the validation
-- function (modules add their keys with INSERT; unknown keys stay refused)
CREATE TABLE public.tfai_evidence_ref_key (key text PRIMARY KEY CHECK (key ~ '^[a-z][a-z0-9_]{1,40}$'));
INSERT INTO public.tfai_evidence_ref_key VALUES ('media_type'), ('reason'), ('rules'), ('text_sha256'), ('note'),
  ('computed_closing_minor'), ('closing_minor'), ('currency'), ('difference_minor'), ('snapshot_id'), ('attestation_id'),
  ('readback_id'), ('fields'), ('run_id'), ('failure_code'), ('period_from'), ('period_to'), ('other_statement_id'),
  ('candidate_of');  -- S03R-04 duplicate candidate
REVOKE ALL ON public.tfai_evidence_ref_key FROM PUBLIC;
GRANT SELECT ON public.tfai_evidence_ref_key TO tfai_app, tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_exception_validate() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM 1 FROM public.tfai_exception_subject WHERE type = NEW.subject_type;
    IF NOT FOUND OR NEW.subject_id IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
    END IF;
    IF jsonb_typeof(NEW.evidence_refs) <> 'object' OR EXISTS (
         SELECT 1 FROM jsonb_object_keys(NEW.evidence_refs) k
          WHERE NOT EXISTS (SELECT 1 FROM public.tfai_evidence_ref_key r WHERE r.key = k)) THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    IF (NEW.evidence_refs ? 'rules' AND jsonb_typeof(NEW.evidence_refs -> 'rules') <> 'array')
       OR (NEW.evidence_refs ? 'fields' AND jsonb_typeof(NEW.evidence_refs -> 'fields') <> 'array')
       OR (NEW.evidence_refs ? 'candidate_of' AND public.tfai_uuid(NEW.evidence_refs ->> 'candidate_of') IS NULL)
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

-- FC-03.04: on each new statement, gaps to its neighbours and overlaps with other statements of the
-- same account become MEDIUM exceptions on the new statement; an interval already flagged for the
-- account is not flagged again
CREATE FUNCTION public.tfai_statement_coverage_check() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  v_prev date;
  v_next date;
BEGIN
  FOR r IN SELECT 'COVERAGE_OVERLAP' code, greatest(s.period_start, NEW.period_start) f,
                  least(s.period_end, NEW.period_end) t, s.id other
             FROM public.tfai_statement s
            WHERE s.account_id = NEW.account_id AND s.id <> NEW.id
              AND s.period_start <= NEW.period_end AND s.period_end >= NEW.period_start
           UNION ALL
           SELECT 'COVERAGE_GAP', p.e + 1, NEW.period_start - 1, p.id
             FROM (SELECT id, period_end e FROM public.tfai_statement WHERE account_id = NEW.account_id AND id <> NEW.id
                     AND period_end < NEW.period_start ORDER BY period_end DESC LIMIT 1) p
            WHERE p.e + 1 < NEW.period_start
              AND NOT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.account_id = NEW.account_id AND s.id <> NEW.id
                                AND s.period_start <= NEW.period_start - 1 AND s.period_end >= p.e + 1)
           UNION ALL
           SELECT 'COVERAGE_GAP', NEW.period_end + 1, n.b - 1, n.id
             FROM (SELECT id, period_start b FROM public.tfai_statement WHERE account_id = NEW.account_id AND id <> NEW.id
                     AND period_start > NEW.period_end ORDER BY period_start LIMIT 1) n
            WHERE NEW.period_end + 1 < n.b
              AND NOT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.account_id = NEW.account_id AND s.id <> NEW.id
                                AND s.period_start <= n.b - 1 AND s.period_end >= NEW.period_end + 1)
           ORDER BY 1, 2 LOOP
    CONTINUE WHEN EXISTS (SELECT 1 FROM public.tfai_exception e JOIN public.tfai_statement s ON s.id = e.subject_id
                           WHERE e.subject_type = 'STATEMENT' AND s.account_id = NEW.account_id AND e.code = r.code
                             AND e.evidence_refs->>'period_from' = r.f::text AND e.evidence_refs->>'period_to' = r.t::text);
    PERFORM public.tfai_exc_raise_system(r.code, 'MEDIUM', 'STATEMENT', NEW.id,
      jsonb_build_object('period_from', r.f, 'period_to', r.t, 'other_statement_id', r.other));
  END LOOP;
  RETURN NULL;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_statement_coverage_check() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_statement_coverage_check() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_statement_coverage_check AFTER INSERT ON public.tfai_statement
  FOR EACH ROW EXECUTE FUNCTION public.tfai_statement_coverage_check();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_statement_coverage_check() FROM tfai_migrator;
RESET ROLE;
