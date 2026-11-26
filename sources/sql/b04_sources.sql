-- B-04 sources (FSD 0.3 §3.1 keys/RLS/immutability classes, §3.2 source_blob/source_record, §4.4).
-- Executed by tfai_migrator. First composite company keys: every child -> parent reference
-- carries company_id, so a row can never reference another company's parent (T01-03.2).

-- Composite keys
ALTER TABLE public.tfai_source_record
  ADD CONSTRAINT tfai_source_record_blob_fk FOREIGN KEY (company_id, blob_sha256)
      REFERENCES public.tfai_source_blob (company_id, sha256),
  ADD CONSTRAINT tfai_source_record_related_fk FOREIGN KEY (company_id, related_source_id)
      REFERENCES public.tfai_source_record (company_id, id);

-- RLS (R-T), enabled and forced
ALTER TABLE public.tfai_source_blob ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_source_blob FORCE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_source_record ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_source_record FORCE ROW LEVEL SECURITY;

CREATE POLICY source_blob_app_select ON public.tfai_source_blob FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY source_blob_app_insert ON public.tfai_source_blob FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));

CREATE POLICY source_record_app_select ON public.tfai_source_record FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY source_record_app_insert ON public.tfai_source_record FOR INSERT TO tfai_app
  WITH CHECK (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND uploaded_by_id = (SELECT public.tfai_ctx_user_id())
    AND processing_state = 'NEW' AND evidence_state = 'UNREVIEWED' AND state_version = 0
  );
CREATE POLICY source_record_app_update ON public.tfai_source_record FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()))
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));

-- Grants: blob IMM (S, I); record content IMM, MUT(processing_state, evidence_state, state_version)
REVOKE ALL ON public.tfai_source_blob, public.tfai_source_record FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_source_blob TO tfai_app;
GRANT SELECT, INSERT ON public.tfai_source_record TO tfai_app;
GRANT UPDATE (processing_state, evidence_state, state_version) ON public.tfai_source_record TO tfai_app;

-- Transition trigger (every writer): §4.4 table, content immutable, version + 1 exactly
CREATE FUNCTION public.tfai_source_record_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  p_ok boolean;
  e_ok boolean;
BEGIN
  IF ROW(NEW.id, NEW.company_id, NEW.blob_sha256, NEW.original_filename, NEW.media_type, NEW.uploaded_by_id,
         NEW.uploaded_at, NEW.identity_state, NEW.related_source_id, NEW.kind, NEW.extracted_text_sha256,
         NEW.extractor_version)
     IS DISTINCT FROM ROW(OLD.id, OLD.company_id, OLD.blob_sha256, OLD.original_filename, OLD.media_type,
         OLD.uploaded_by_id, OLD.uploaded_at, OLD.identity_state, OLD.related_source_id, OLD.kind,
         OLD.extracted_text_sha256, OLD.extractor_version) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.state_version <> OLD.state_version + 1 THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  p_ok := NEW.processing_state = OLD.processing_state
       OR (OLD.processing_state, NEW.processing_state) IN (('NEW', 'EXTRACTED'), ('NEW', 'EXTRACTION_FAILED'),
          ('EXTRACTED', 'PROCESSED'), ('EXTRACTED', 'UNRESOLVED'), ('UNRESOLVED', 'PROCESSED'));
  e_ok := NEW.evidence_state = OLD.evidence_state
       OR OLD.evidence_state = 'UNREVIEWED'
       OR NEW.evidence_state = 'UNSUPPORTED'
       OR (OLD.evidence_state, NEW.evidence_state) IN (('PARTIALLY_VERIFIED', 'VERIFIED'),
          ('PARTIALLY_VERIFIED', 'CONFLICTING'), ('CONFLICTING', 'VERIFIED'));
  IF NOT (p_ok AND e_ok) OR (NEW.processing_state = OLD.processing_state AND NEW.evidence_state = OLD.evidence_state) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_source_record_transition BEFORE UPDATE ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_record_transition();

CREATE FUNCTION public.tfai_source_blob_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;
CREATE TRIGGER tfai_source_blob_immutable BEFORE UPDATE OR DELETE ON public.tfai_source_blob
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_blob_immutable();
CREATE TRIGGER tfai_source_record_no_delete BEFORE DELETE ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_blob_immutable();

REVOKE ALL ON FUNCTION public.tfai_source_record_transition(), public.tfai_source_blob_immutable() FROM PUBLIC;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_source_record_transition() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_source_blob_immutable() OWNER TO tfai_svc;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
