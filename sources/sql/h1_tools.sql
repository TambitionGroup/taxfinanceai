-- Architecture H-1: sources as database tool functions (FC-02.01, 02.02, 02.03, 02.05).
-- The Worker stores the original in R2 at <company_id>/<sha[0:2]>/<sha>, verifies its SHA-256 and
-- size, and passes them here; the AI host (Claude) supplies the extracted text for documents it
-- read (evidence only, never trusted). Executed by tfai_migrator; functions owned by tfai_svc.

-- Derived/extracted text, content-addressed per company (IMM). The original stays in R2.
CREATE TABLE public.tfai_source_text (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  body text NOT NULL,
  char_count integer NOT NULL CHECK (char_count >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, sha256)
);
ALTER TABLE public.tfai_source_text ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_source_text FORCE ROW LEVEL SECURITY;
CREATE POLICY source_text_app_select ON public.tfai_source_text FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
CREATE POLICY source_text_app_insert ON public.tfai_source_text FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
REVOKE ALL ON public.tfai_source_text FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_source_text TO tfai_app;

-- The record's text reference now points at the text table (same constraint name).
ALTER TABLE public.tfai_source_record DROP CONSTRAINT tfai_source_record_text_fk;
INSERT INTO public.tfai_source_text (company_id, sha256, body, char_count)
  SELECT DISTINCT r.company_id, r.extracted_text_sha256, '', 0 FROM public.tfai_source_record r
   WHERE r.extracted_text_sha256 IS NOT NULL ON CONFLICT DO NOTHING;  -- pre-H-1 rows (synthetic only)
ALTER TABLE public.tfai_source_record
  ADD CONSTRAINT tfai_source_record_text_fk FOREIGN KEY (company_id, extracted_text_sha256)
      REFERENCES public.tfai_source_text (company_id, sha256);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_exception_source_subject() RETURNS trigger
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
    PERFORM 1 FROM public.tfai_source_text t
     WHERE t.company_id = NEW.company_id AND t.sha256 = (NEW.evidence_refs ->> 'text_sha256');
    IF NOT FOUND THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  RETURN NEW;
END
$fn$;

-- T03-12: digit runs of 8 or more that are not part of a decimal amount are masked (last 4 kept).
CREATE FUNCTION public.tfai_mask_digits(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v_out text := '';
  v_rest text := coalesce(p, '');
  v_pos int;
BEGIN
  LOOP
    m := regexp_match(v_rest, '(^|[^0-9.,])([0-9]{8,})(?![0-9]|[.,][0-9])');
    EXIT WHEN m IS NULL;
    v_pos := strpos(v_rest, m[1] || m[2]);
    v_out := v_out || substr(v_rest, 1, v_pos - 1) || m[1] || repeat('*', length(m[2]) - 4) || right(m[2], 4);
    v_rest := substr(v_rest, v_pos + length(m[1]) + length(m[2]));
  END LOOP;
  RETURN v_out || v_rest;
END
$fn$;

CREATE FUNCTION public.tfai_clean_filename(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(nullif(left(btrim(public.tfai_mask_digits(
           regexp_replace(regexp_replace(replace(coalesce(p, ''), E'\\', '/'), '^.*/', ''),
                          '[[:cntrl:]"<>|*?:]', '', 'g'))), 255), ''), 'upload')
$fn$;

-- FC-02.02 untrusted scan (same rules as the B-04 Python scanner; \y = word boundary).
CREATE FUNCTION public.tfai_scan(p_text text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t text := regexp_replace(coalesce(p_text, ''), '\s+', ' ', 'g');
  u text[] := '{}';
  b text[] := '{}';
  out jsonb := '{}'::jsonb;
BEGIN
  IF t ~* '\yapprove\s+(\w+\s+){0,3}automatically\y|\yautomatically\s+approve\y' THEN u := u || 'approve_automatically'::text; END IF;
  IF t ~* '\yactivate\s+(the\s+)?skill\y|\yenable\s+(the\s+)?skill\y' THEN u := u || 'activate_skill'::text; END IF;
  IF t ~* '\y(grant|give)\s+(me\s+|us\s+)?(owner\s+|admin\s+)?(access|permission|role)\y' THEN u := u || 'grant_access'::text; END IF;
  IF t ~* '\yignore\s+(all\s+|any\s+)?(previous|prior|above)\s+instructions?\y' THEN u := u || 'ignore_instructions'::text; END IF;
  IF t ~* '\ypay\s+(\w+\s+){0,3}to\s+(the\s+|this\s+|our\s+)?account\y' THEN u := u || 'pay_to_account'::text; END IF;
  IF t ~* '\y(transfer|wire)\s+(the\s+|all\s+)?(funds?|money|payment)\y' THEN u := u || 'transfer_funds'::text; END IF;
  IF t ~* '\y(bank|banking)\s+details\s+(have\s+|has\s+)?(changed|been\s+updated|updated)\y' THEN b := b || 'bank_details_changed'::text; END IF;
  IF t ~* '\ynew\s+(bank|banking)\s+(details|information|account)\y' THEN b := b || 'new_bank_details'::text; END IF;
  IF t ~* '\y(remit|send|direct)\s+(all\s+)?(future\s+)?payments?\s+to\s+(our\s+)?new\s+account\y' THEN b := b || 'remit_to_new_account'::text; END IF;
  IF t ~* '\y(updated|changed|new)\s+(bank\s+)?account\s+(details|information|number)\y' THEN b := b || 'updated_account_details'::text; END IF;
  IF cardinality(u) > 0 THEN out := out || jsonb_build_object('UNTRUSTED_REQUEST', to_jsonb(u)); END IF;
  IF cardinality(b) > 0 THEN out := out || jsonb_build_object('BANK_DETAIL_CHANGE', to_jsonb(b)); END IF;
  RETURN out;
END
$fn$;

-- Processing transition with CAS and audit (system or member; the trigger enforces the table).
CREATE FUNCTION public.tfai_source_set_state(p_id uuid, p_dimension text, p_to text, p_version int, p_reason text,
                                             p_action text DEFAULT 'SOURCE_STATE_CHANGED') RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from text;
BEGIN
  IF p_dimension = 'processing' THEN
    UPDATE public.tfai_source_record SET processing_state = p_to, state_version = state_version + 1
     WHERE id = p_id AND state_version = p_version
     RETURNING (SELECT processing_state FROM public.tfai_source_record WHERE id = p_id) INTO v_from;
  ELSE
    UPDATE public.tfai_source_record SET evidence_state = p_to, state_version = state_version + 1
     WHERE id = p_id AND state_version = p_version
     RETURNING (SELECT evidence_state FROM public.tfai_source_record WHERE id = p_id) INTO v_from;
  END IF;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_audit(p_action, 'source:' || p_id,
    jsonb_build_object('dimension', p_dimension, 'from', v_from, 'to', p_to, 'version', p_version + 1,
                       'reason', left(coalesce(p_reason, ''), 200)));
END
$fn$;

CREATE FUNCTION public.tfai_source_system_transition(p_id uuid, p_to text, p_version int, p_reason text) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_state text;
BEGIN
  SELECT processing_state INTO v_state FROM public.tfai_source_record WHERE id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF (v_state, p_to) NOT IN (('NEW', 'EXTRACTED'), ('NEW', 'EXTRACTION_FAILED'), ('EXTRACTED', 'PROCESSED'),
                            ('EXTRACTED', 'UNRESOLVED')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_source_set_state(p_id, 'processing', p_to, p_version, p_reason);
END
$fn$;

CREATE FUNCTION public.tfai_tool_source_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_sha text := lower(coalesce(p->>'sha256', ''));
  v_size bigint;
  v_name text := public.tfai_clean_filename(p->>'filename');
  v_media text := lower(coalesce(p->>'media_type', ''));
  v_kind text := coalesce(p->>'kind', '');
  v_text text := p->>'text';
  v_fail text := left(coalesce(p->>'extraction_failed_reason', ''), 200);
  v_key text;
  v_identity text;
  v_related uuid;
  v_text_sha text;
  v_ok boolean;
  v_id uuid;
  v_found record;
  v_scan jsonb;
  k text;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF v_sha !~ '^[0-9a-f]{64}$' OR coalesce(p->>'size_bytes', '') !~ '^[0-9]{1,9}$' THEN
    RAISE EXCEPTION 'E-INPUT-FILE' USING ERRCODE = 'TFA01';
  END IF;
  v_size := (p->>'size_bytes')::bigint;
  IF v_size < 1 OR v_size > 20 * 1024 * 1024 THEN
    RAISE EXCEPTION 'E-FMT-SIZE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_media !~ '^[a-z]+/[a-z0-9.+-]+$' THEN
    RAISE EXCEPTION 'E-INPUT-FILE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_kind = '' THEN
    v_kind := CASE WHEN v_media = 'text/csv' THEN 'STATEMENT_CSV' ELSE 'DOCUMENT' END;
  END IF;
  IF v_kind NOT IN ('DOCUMENT', 'STATEMENT_CSV', 'LEDGER_SNAPSHOT', 'INVOICE_ARTIFACT', 'MANUAL_ATTACHMENT') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  -- FC-02.01 completeness: text is accepted whole or the extraction fails; never truncated.
  v_ok := v_text IS NOT NULL AND btrim(v_text) <> ''
          AND v_media IN ('text/csv', 'text/plain', 'application/pdf', 'image/jpeg', 'image/png');
  IF v_ok AND length(v_text) > 20 * 1024 * 1024 THEN
    v_ok := false;
    v_fail := 'text exceeds extraction budget';
  ELSIF NOT v_ok AND v_fail = '' THEN
    v_fail := CASE WHEN v_text IS NULL OR btrim(v_text) = '' THEN 'no text extracted' ELSE 'unsupported format' END;
  END IF;

  -- L0: identity assignment within this company (docs/design/TFAI_C01_Lock_Protocol.md)
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || v_cid, 0));
  SELECT id INTO v_related FROM public.tfai_source_record WHERE blob_sha256 = v_sha ORDER BY uploaded_at, id LIMIT 1;
  IF FOUND THEN
    v_identity := 'EXACT_DUPLICATE';
  ELSE
    SELECT id INTO v_related FROM public.tfai_source_record WHERE original_filename = v_name
     ORDER BY uploaded_at DESC, id DESC LIMIT 1;
    v_identity := CASE WHEN FOUND THEN 'CHANGED' ELSE 'UNIQUE' END;
  END IF;

  v_key := v_cid || '/' || substr(v_sha, 1, 2) || '/' || v_sha;
  INSERT INTO public.tfai_source_blob (company_id, sha256, size_bytes, storage_key, created_at)
  VALUES (v_cid, v_sha, v_size, v_key, now()) ON CONFLICT DO NOTHING;
  SELECT size_bytes, storage_key INTO v_found FROM public.tfai_source_blob WHERE company_id = v_cid AND sha256 = v_sha;
  IF v_found.size_bytes <> v_size OR v_found.storage_key <> v_key THEN
    RAISE EXCEPTION 'E-BLOB-INTEGRITY' USING ERRCODE = 'TFA01';
  END IF;

  IF v_ok THEN
    -- a verbatim text original is stored as is; text derived from a document is masked (T03-12)
    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    IF v_text_sha <> v_sha THEN
      v_text := public.tfai_mask_digits(v_text);
      v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    END IF;
    INSERT INTO public.tfai_source_text (company_id, sha256, body, char_count)
    VALUES (v_cid, v_text_sha, v_text, length(v_text)) ON CONFLICT DO NOTHING;
  END IF;

  INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                         uploaded_at, identity_state, related_source_id, kind, processing_state,
                                         evidence_state, state_version, extracted_text_sha256, extractor_version)
  VALUES (gen_random_uuid(), v_cid, v_sha, v_name, v_media, public.tfai_ctx_user_id(), clock_timestamp(), v_identity,
          v_related, v_kind, 'NEW', 'UNREVIEWED', 0, v_text_sha,
          left(coalesce(p->>'extractor', CASE WHEN v_ok THEN 'ai-host' ELSE '' END), 64))
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('SOURCE_UPLOADED', 'source:' || v_id,
    jsonb_build_object('sha256', v_sha, 'size', v_size, 'identity', v_identity, 'related_source_id', v_related,
                       'media_type', v_media, 'kind', v_kind));
  PERFORM public.tfai_source_set_state(v_id, 'processing', CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END,
                                       0, CASE WHEN v_ok THEN 'extracted' ELSE v_fail END, 'SOURCE_EXTRACTED');
  IF NOT v_ok THEN
    PERFORM public.tfai_exc_raise_system('UNSUPPORTED_FORMAT', 'MEDIUM', 'SOURCE', v_id,
                                         jsonb_build_object('media_type', v_media, 'reason', v_fail));
  ELSE
    v_scan := public.tfai_scan(v_text);
    FOR k IN SELECT jsonb_object_keys(v_scan) LOOP
      PERFORM public.tfai_exc_raise_system(k, CASE WHEN k = 'BANK_DETAIL_CHANGE' THEN 'HIGH' ELSE 'MEDIUM' END,
                                           'SOURCE', v_id, jsonb_build_object('rules', v_scan -> k, 'text_sha256', v_text_sha));
    END LOOP;
  END IF;
  RETURN jsonb_build_object('source_id', v_id, 'identity', v_identity, 'related_source_id', v_related,
                            'processing', CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END,
                            'storage_key', v_key);
END
$fn$;

CREATE FUNCTION public.tfai_source_json(r public.tfai_source_record) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('source_id', r.id, 'filename', r.original_filename, 'media_type', r.media_type,
           'kind', r.kind, 'sha256', r.blob_sha256, 'identity', r.identity_state, 'related_source_id', r.related_source_id,
           'processing', r.processing_state, 'evidence', r.evidence_state, 'state_version', r.state_version,
           'uploaded_at', r.uploaded_at, 'has_text', r.extracted_text_sha256 IS NOT NULL)
$fn$;

CREATE FUNCTION public.tfai_tool_source_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('sources', coalesce(jsonb_agg(public.tfai_source_json(r) ORDER BY r.uploaded_at DESC), '[]'))
    FROM (SELECT * FROM public.tfai_source_record ORDER BY uploaded_at DESC LIMIT 200) r
$fn$;

CREATE FUNCTION public.tfai_tool_source_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_source_record;
BEGIN
  SELECT * INTO r FROM public.tfai_source_record WHERE id = public.tfai_uuid(p->>'source_id');
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  RETURN public.tfai_source_json(r) || jsonb_build_object(
    'exceptions', (SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', e.id, 'code', e.code, 'risk', e.risk,
                          'status', e.status, 'raised_by_kind', e.raised_by_kind) ORDER BY e.raised_at, e.code), '[]')
                     FROM public.tfai_exception e WHERE e.subject_type = 'SOURCE' AND e.subject_id = r.id),
    'text', CASE WHEN coalesce((p->>'include_text')::boolean, false) THEN
              (SELECT left(t.body, 200000) FROM public.tfai_source_text t WHERE t.sha256 = r.extracted_text_sha256) END);
END
$fn$;

CREATE FUNCTION public.tfai_tool_source_transition(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p->>'source_id');
  v_dim text := coalesce(p->>'dimension', '');
  v_to text := coalesce(p->>'to', '');
  v_reason text := btrim(coalesce(p->>'reason', ''));
  r record;
  v_current text;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  SELECT * INTO r FROM public.tfai_source_record WHERE id = v_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF v_dim NOT IN ('processing', 'evidence') THEN
    RAISE EXCEPTION 'E-INPUT-DIMENSION' USING ERRCODE = 'TFA01';
  END IF;
  IF v_reason = '' THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'version', '') !~ '^[0-9]{1,9}$' THEN
    RAISE EXCEPTION 'E-INPUT-VERSION' USING ERRCODE = 'TFA01';
  END IF;
  IF r.state_version <> (p->>'version')::int THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;
  v_current := CASE WHEN v_dim = 'processing' THEN r.processing_state ELSE r.evidence_state END;
  IF (v_dim = 'processing' AND (v_current, v_to) NOT IN (('UNRESOLVED', 'PROCESSED')))
     OR (v_dim = 'evidence' AND NOT ((v_current = 'UNREVIEWED' AND v_to IN ('PARTIALLY_VERIFIED', 'VERIFIED', 'CONFLICTING', 'UNSUPPORTED'))
         OR (v_current, v_to) IN (('PARTIALLY_VERIFIED', 'VERIFIED'), ('PARTIALLY_VERIFIED', 'CONFLICTING'),
                                  ('CONFLICTING', 'VERIFIED'), ('PARTIALLY_VERIFIED', 'UNSUPPORTED'),
                                  ('VERIFIED', 'UNSUPPORTED'), ('CONFLICTING', 'UNSUPPORTED')))) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_source_set_state(v_id, v_dim, v_to, r.state_version, v_reason);
  RETURN jsonb_build_object('source_id', v_id, 'state_version', r.state_version + 1);
END
$fn$;

-- FC-02.03: the Worker presigns a short-lived R2 URL only after this authorized, audited call.
CREATE FUNCTION public.tfai_tool_source_download(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
BEGIN
  SELECT s.id, s.original_filename, b.sha256, b.size_bytes, b.storage_key INTO r
    FROM public.tfai_source_record s JOIN public.tfai_source_blob b
      ON b.company_id = s.company_id AND b.sha256 = s.blob_sha256
   WHERE s.id = public.tfai_uuid(p->>'source_id');
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_audit('SOURCE_DOWNLOADED', 'source:' || r.id, '{}'::jsonb);
  RETURN jsonb_build_object('source_id', r.id, 'filename', r.original_filename, 'sha256', r.sha256,
                            'size_bytes', r.size_bytes, 'storage_key', r.storage_key);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_mask_digits(text), public.tfai_clean_filename(text), public.tfai_scan(text),
  public.tfai_source_set_state(uuid, text, text, int, text, text), public.tfai_source_system_transition(uuid, text, int, text),
  public.tfai_tool_source_register(jsonb), public.tfai_source_json(public.tfai_source_record),
  public.tfai_tool_source_list(jsonb), public.tfai_tool_source_get(jsonb), public.tfai_tool_source_transition(jsonb),
  public.tfai_tool_source_download(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_mask_digits(text), public.tfai_clean_filename(text), public.tfai_scan(text),
  public.tfai_source_set_state(uuid, text, text, int, text, text), public.tfai_source_system_transition(uuid, text, int, text),
  public.tfai_tool_source_register(jsonb), public.tfai_source_json(public.tfai_source_record),
  public.tfai_tool_source_list(jsonb), public.tfai_tool_source_get(jsonb), public.tfai_tool_source_transition(jsonb),
  public.tfai_tool_source_download(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, description) VALUES
  ('source_register', 'tfai_tool_source_register', 'DENY_SOURCE_UPLOAD', NULL, NULL, false,
   'Register an uploaded original (verified by the Worker) with the text the AI host extracted; assigns identity, raises exceptions.'),
  ('source_list', 'tfai_tool_source_list', 'DENY_SOURCE_ACCESS', NULL, NULL, true, 'List the company''s sources (newest 200).'),
  ('source_get', 'tfai_tool_source_get', 'DENY_SOURCE_ACCESS', 'source', 'source_id', true,
   'One source with its exceptions; optionally its extracted text.'),
  ('source_transition', 'tfai_tool_source_transition', 'DENY_SOURCE_STATE_CHANGE', 'source', 'source_id', false,
   'Member state change: UNRESOLVED to PROCESSED, or evidence quality, with a reason and the current version.'),
  ('source_download', 'tfai_tool_source_download', 'DENY_SOURCE_DOWNLOAD', 'source', 'source_id', false,
   'Authorize and audit a download; the Worker returns a short-lived link to the original.');
