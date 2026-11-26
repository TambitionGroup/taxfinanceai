-- REV-CHATGPT-009 corrections to B-04 (S02R-01, S02R-07). Executed by tfai_migrator.
--   * derived text blob: composite company FK (nullable; MATCH SIMPLE);
--   * identity consistency at insert: EXACT_DUPLICATE links a same-company record with the
--     same bytes; CHANGED links a same-company record with the same filename and other bytes
--     (a link to another company's record is left to the composite FK, which rejects it);
--   * a transition changes exactly one state dimension;
--   * SOURCE exception subjects must be an existing record of the same company, and a
--     text_sha256 evidence link an existing blob of the same company.

ALTER TABLE public.tfai_source_record
  ADD CONSTRAINT tfai_source_record_text_fk FOREIGN KEY (company_id, extracted_text_sha256)
      REFERENCES public.tfai_source_blob (company_id, sha256);

GRANT CREATE ON SCHEMA public TO tfai_svc;

CREATE FUNCTION public.tfai_source_record_identity() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
BEGIN
  IF NEW.identity_state = 'UNIQUE' THEN
    RETURN NEW;  -- related_source_id IS NULL by CHECK tfai_source_identity_link
  END IF;
  SELECT s.blob_sha256, s.original_filename INTO r
    FROM public.tfai_source_record s
   WHERE s.company_id = NEW.company_id AND s.id = NEW.related_source_id;
  IF NOT FOUND THEN
    RETURN NEW;  -- no such record in this company: the composite FK rejects the row
  END IF;
  IF NEW.identity_state = 'EXACT_DUPLICATE' AND r.blob_sha256 <> NEW.blob_sha256 THEN
    RAISE EXCEPTION 'E-INPUT-IDENTITY' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.identity_state = 'CHANGED'
     AND (r.original_filename <> NEW.original_filename OR r.blob_sha256 = NEW.blob_sha256) THEN
    RAISE EXCEPTION 'E-INPUT-IDENTITY' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_source_record_identity BEFORE INSERT ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_record_identity();

CREATE FUNCTION public.tfai_exception_source_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type <> 'SOURCE' THEN
    RETURN NEW;
  END IF;
  PERFORM 1 FROM public.tfai_source_record s WHERE s.company_id = NEW.company_id AND s.id = NEW.subject_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.evidence_refs ? 'text_sha256' THEN
    PERFORM 1 FROM public.tfai_source_blob b
     WHERE b.company_id = NEW.company_id AND b.sha256 = (NEW.evidence_refs ->> 'text_sha256');
    IF NOT FOUND THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_exception_source_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_source_subject();

REVOKE ALL ON FUNCTION public.tfai_source_record_identity(), public.tfai_exception_source_subject() FROM PUBLIC;
ALTER FUNCTION public.tfai_source_record_identity() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_exception_source_subject() OWNER TO tfai_svc;

-- Transition trigger: same rules as b04_sources.sql, plus exactly one dimension per change.
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_source_record_transition() RETURNS trigger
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
  IF (NEW.processing_state <> OLD.processing_state) = (NEW.evidence_state <> OLD.evidence_state) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- none, or both at once
  END IF;
  p_ok := NEW.processing_state = OLD.processing_state
       OR (OLD.processing_state, NEW.processing_state) IN (('NEW', 'EXTRACTED'), ('NEW', 'EXTRACTION_FAILED'),
          ('EXTRACTED', 'PROCESSED'), ('EXTRACTED', 'UNRESOLVED'), ('UNRESOLVED', 'PROCESSED'));
  e_ok := NEW.evidence_state = OLD.evidence_state
       OR OLD.evidence_state = 'UNREVIEWED'
       OR NEW.evidence_state = 'UNSUPPORTED'
       OR (OLD.evidence_state, NEW.evidence_state) IN (('PARTIALLY_VERIFIED', 'VERIFIED'),
          ('PARTIALLY_VERIFIED', 'CONFLICTING'), ('CONFLICTING', 'VERIFIED'));
  IF NOT (p_ok AND e_ok) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
