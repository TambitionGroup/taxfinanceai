-- WP-03 increment E1, K3 side: the formats K4 reads and the full-bytes path (FSD 1.0 Part B FU-3 items 1 and 4,
-- FU-25 (1); INT-001 heterogeneous formats, INT-007 ZIP members as their own sources linked to the container,
-- DOC-013 Word files (host path, macros never run), INT-017; Annex B §4 "PARSER path"; NFR-020; decision TFAI-DEC-R1A-002; build note D-28 to D-36).
--
--   text of an agent source       agent_parse_source: K4 sends the bytes (base64) of a CSV or TXT source it registered;
--                                 K3 checks their SHA-256 against the source's custody copy (E-PARSER-BYTES), decodes
--                                 them strictly as UTF-8, scans the text in memory and stores it MASKED
--                                 (ORIGINAL_MASKED, with the per-line digests), as the registration of an uploaded
--                                 text original does. The source moves NEW -> EXTRACTED once.
--   derived sources               evidence class DERIVED: a ZIP member, a MIME part or body of an e-mail message, the
--                                 sanitized HTML body rendered as PDF, or the CSV that Drive conversion made of a
--                                 spreadsheet. K4 writes the derived bytes into the company's Processed root and
--                                 registers them (agent_derived_register); K3 checks the file as it checks a copy,
--                                 binds it (custody binding DERIVED) and records the derivation (tfai_derivation:
--                                 parent, top container, method and version, path, depth).
--   containers                    tfai_container: the end of K4's work on a ZIP, an e-mail, a spreadsheet or a Word
--                                 file (agent_container_close): EXPANDED, REFUSED (a ZIP over its bounds:
--                                 CONTAINER_LIMIT, nothing registered from it; an e-mail over its bounds or malformed:
--                                 MIME_LIMIT or MIME_MALFORMED, the message stays registered) or HOST_PATH (more than
--                                 one sheet, a failed conversion, a Word file: the AI host reads it; a macro-enabled
--                                 file raises MACRO_PRESENT and is read as text only).
--   work list                     agent_run_requests returns, beside the requests, the agent sources still to be
--                                 parsed, expanded, converted or inspected, and the pending parse requests.
--   full-bytes path               a statement CSV whose needed cell masking changed (E-PARSER-FORMAT, MASKED) is
--                                 read once more from its bytes: the user asks for it (tool parse_request); K4 sends
--                                 the bytes; K3 checks them against the custody copy and against the stored masked
--                                 text, and keeps only the needed cells that masking changed, each validated as a date
--                                 or an amount of the mapping (tfai_parse_cell). statement_import then reads those
--                                 cells in place of the masked ones (parser CSV@2). A ledger export is not read on
--                                 this path in R1a (its key cells can be identifiers).
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 15.

-- ---------------------------------------------------------------------------- 1. R0 and WP-02 constraints
ALTER TABLE public.tfai_source_record DROP CONSTRAINT tfai_source_evidence_class;
ALTER TABLE public.tfai_source_record ADD CONSTRAINT tfai_source_evidence_class
  CHECK (evidence_class IN ('BYTE_IDENTICAL', 'NATIVE_EXPORT', 'DERIVED'));
ALTER TABLE public.tfai_verification_receipt DROP CONSTRAINT tfai_verification_receipt_purpose_check;
ALTER TABLE public.tfai_verification_receipt ADD CONSTRAINT tfai_verification_receipt_purpose_check
  CHECK (purpose IN ('ORIGINAL', 'RECOVERED', 'NATIVE_EXPORT', 'DERIVED'));
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_kind_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_kind_check
  CHECK (kind IN ('ORIGINAL', 'RECOVERED', 'NATIVE_EXPORT', 'DERIVED'));
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_check
  CHECK ((kind IN ('ORIGINAL', 'NATIVE_EXPORT', 'DERIVED')) = (binding_no = 1));
-- a derived source keeps the Inbox file of the file it was derived from
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_derived
  CHECK (kind <> 'DERIVED' OR inbox_file_id IS NOT NULL);

-- ---------------------------------------------------------------------------- 2. tables
CREATE TABLE public.tfai_derivation (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL,
  parent_source_id uuid NOT NULL,
  container_source_id uuid NOT NULL,
  method text NOT NULL CHECK (method IN ('ZIP_MEMBER', 'MIME_DECODE', 'EML_TEXT', 'EML_HTML_PDF', 'DRIVE_CONVERT_CSV')),
  method_version text NOT NULL CHECK (method_version ~ '^[A-Za-z0-9_.@-]{1,40}$'),
  path text NOT NULL CHECK (path <> '' AND length(path) <= 500),
  depth integer NOT NULL CHECK (depth BETWEEN 1 AND 6),
  outcome text NOT NULL CHECK (outcome IN ('REGISTERED', 'DUPLICATE')),
  source_id uuid,
  related_source_id uuid,
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 20971520),
  receipt_id uuid NOT NULL UNIQUE,
  agent_id uuid NOT NULL,
  recorded_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id),
  UNIQUE (company_id, parent_source_id, method, path),
  FOREIGN KEY (company_id, parent_source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, container_source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, related_source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((outcome = 'REGISTERED') = (source_id IS NOT NULL AND related_source_id IS NULL)),
  CHECK ((outcome = 'DUPLICATE') = (source_id IS NULL AND related_source_id IS NOT NULL))
);
CREATE UNIQUE INDEX tfai_derivation_source ON public.tfai_derivation (company_id, source_id) WHERE source_id IS NOT NULL;
CREATE INDEX tfai_derivation_container ON public.tfai_derivation (company_id, container_source_id);

CREATE TABLE public.tfai_container (
  company_id uuid NOT NULL,
  source_id uuid NOT NULL,
  family text NOT NULL CHECK (family IN ('ZIP', 'EML', 'SPREADSHEET', 'WORD')),
  outcome text NOT NULL CHECK (outcome IN ('EXPANDED', 'REFUSED', 'HOST_PATH')),
  code text CHECK (code IN ('CONTAINER_LIMIT', 'MIME_LIMIT', 'MIME_MALFORMED', 'MULTI_SHEET', 'CONVERSION_FAILED',
                            'TEXT_ONLY')),
  reason text CHECK (reason ~ '^[A-Z][A-Z_]{1,30}$'),
  macro_present boolean NOT NULL DEFAULT false,
  members integer NOT NULL DEFAULT 0 CHECK (members BETWEEN 0 AND 500),
  skipped integer NOT NULL DEFAULT 0 CHECK (skipped BETWEEN 0 AND 500),
  exception_id uuid,
  agent_id uuid NOT NULL,
  closed_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, source_id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((outcome = 'REFUSED') = (code IN ('CONTAINER_LIMIT', 'MIME_LIMIT', 'MIME_MALFORMED'))),
  CHECK (outcome <> 'EXPANDED' OR code IS NULL)
);

CREATE TABLE public.tfai_parse_request (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL,
  source_id uuid NOT NULL,
  mapping_id uuid NOT NULL,
  state text NOT NULL CHECK (state IN ('PENDING', 'DONE', 'FAILED')),
  intake_request_id uuid,
  cells integer CHECK (cells BETWEEN 0 AND 200000),
  error_code text CHECK (error_code ~ '^E-[A-Z0-9-]{1,60}$'),
  error_detail jsonb CHECK (error_detail IS NULL OR jsonb_typeof(error_detail) = 'object'),
  requested_by_id integer NOT NULL,
  requested_at timestamptz NOT NULL,
  completed_at timestamptz,
  agent_id uuid,
  PRIMARY KEY (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((state = 'PENDING') = (completed_at IS NULL)),
  CHECK ((state = 'FAILED') = (error_code IS NOT NULL)),
  CHECK ((state = 'DONE') = (cells IS NOT NULL))
);
CREATE UNIQUE INDEX tfai_parse_request_open ON public.tfai_parse_request (company_id, source_id, mapping_id)
  WHERE state IN ('PENDING', 'DONE');

-- the needed cells of a statement CSV that masking changed, read from the verified bytes: a date of the mapping's
-- format or an amount (never a description, a reference or any other cell)
CREATE TABLE public.tfai_parse_cell (
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  row_no integer NOT NULL CHECK (row_no > 1),
  column_key text NOT NULL CHECK (column_key IN ('date_column', 'amount_column', 'credit_column', 'debit_column')),
  value text NOT NULL CHECK (value ~ '^[0-9+./-]{1,30}$'),
  PRIMARY KEY (company_id, request_id, row_no, column_key),
  FOREIGN KEY (company_id, request_id) REFERENCES public.tfai_parse_request (company_id, id)
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_derivation', 'BUSINESS_HISTORY', NULL),
  ('tfai_container', 'BUSINESS_HISTORY', NULL),
  ('tfai_parse_request', 'BUSINESS_HISTORY', NULL),
  ('tfai_parse_cell', 'BUSINESS_HISTORY', NULL);

-- forced RLS: tenant tables read and written only by the K3 functions; the runtime has no grant
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_derivation', 'tfai_container', 'tfai_parse_request', 'tfai_parse_cell'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
END
$do$;
GRANT SELECT, INSERT ON public.tfai_derivation, public.tfai_container, public.tfai_parse_cell TO tfai_svc;
GRANT SELECT, INSERT, UPDATE ON public.tfai_parse_request TO tfai_svc;
-- FU-33 (b) step 6: the reset executor clears every company table
GRANT DELETE ON public.tfai_derivation, public.tfai_container, public.tfai_parse_request, public.tfai_parse_cell
  TO tfai_bk_owner;
-- the parse request reads the mapping the user names
CREATE POLICY tfai_csv_mapping_svc_select ON public.tfai_csv_mapping FOR SELECT TO tfai_svc USING (true);
GRANT SELECT ON public.tfai_csv_mapping TO tfai_svc;

-- exception evidence of the container checks
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('path'), ('method');

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 3. helpers
-- FU-25 (1) formats received as files: a ZIP archive is a container (the WP-02 list and the two names Drive gives it)
CREATE OR REPLACE FUNCTION public.tfai_intake_media_ok(p_mime text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_mime, '') IN (
    'application/pdf', 'image/jpeg', 'image/png', 'text/csv', 'text/plain', 'text/html', 'message/rfc822',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
    'application/vnd.ms-word.document.macroEnabled.12', 'application/zip', 'application/x-zip-compressed')
$fn$;

-- the source kind of an agent file: a CSV is read as a statement export (FU-3 item 4); every other file is a document
CREATE FUNCTION public.tfai_intake_kind(p_mime text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_mime = 'text/csv' THEN 'STATEMENT_CSV' ELSE 'DOCUMENT' END
$fn$;

-- what K4 still has to do with a verified agent source: PARSE (CSV, TXT up to 5 MiB), EXPAND (ZIP, e-mail), CONVERT
-- (spreadsheet), INSPECT (Word); NULL when nothing
CREATE FUNCTION public.tfai_format_action(p_mime text, p_size bigint) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_mime IN ('text/csv', 'text/plain') THEN CASE WHEN p_size <= 5242880 THEN 'PARSE' END
    WHEN p_mime IN ('application/zip', 'application/x-zip-compressed', 'message/rfc822') THEN 'EXPAND'
    WHEN p_mime IN ('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel')
      THEN 'CONVERT'
    WHEN p_mime IN ('application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
                    'application/vnd.ms-word.document.macroEnabled.12') THEN 'INSPECT' END
$fn$;

-- the container family of a media type
CREATE FUNCTION public.tfai_format_family(p_mime text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_mime IN ('application/zip', 'application/x-zip-compressed') THEN 'ZIP'
    WHEN p_mime = 'message/rfc822' THEN 'EML'
    WHEN p_mime IN ('application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel')
      THEN 'SPREADSHEET'
    WHEN p_mime IN ('application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
                    'application/vnd.ms-word.document.macroEnabled.12') THEN 'WORD' END
$fn$;

-- the first text of a verified source, set once by K3 when the source moves NEW -> EXTRACTED (agent_parse_source)
CREATE FUNCTION public.tfai_source_first_text(o public.tfai_source_record, n public.tfai_source_record) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT o.integrity_state = 'VERIFIED' AND n.integrity_state = 'VERIFIED' AND o.evidence_class IN ('BYTE_IDENTICAL', 'DERIVED')
     AND o.extracted_text_sha256 IS NULL AND n.extracted_text_sha256 IS NOT NULL AND o.text_basis IS NULL
     AND n.text_basis = 'ORIGINAL_MASKED' AND o.extractor_version = '' AND n.extractor_version <> ''
     AND o.processing_state = 'NEW' AND n.processing_state = 'EXTRACTED'
$fn$;

-- text_basis and line_digests: NULL at insert; set once, with the verification (PENDING -> VERIFIED) or with the first
-- text of a verified agent source (NEW -> EXTRACTED); never changed after
CREATE OR REPLACE FUNCTION public.tfai_source_text_basis_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.text_basis IS NOT NULL OR NEW.line_digests IS NOT NULL THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  ELSIF (NEW.text_basis IS DISTINCT FROM OLD.text_basis OR NEW.line_digests IS DISTINCT FROM OLD.line_digests)
        AND NOT (OLD.text_basis IS NULL AND OLD.integrity_state = 'PENDING' AND NEW.integrity_state = 'VERIFIED')
        AND NOT public.tfai_source_first_text(OLD, NEW) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- the R0 transition trigger: the text hash and the extractor of a verified source change only with its first text
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  IF ROW(NEW.blob_sha256, NEW.size_bytes, NEW.identity_state, NEW.related_source_id, NEW.extracted_text_sha256,
         NEW.extractor_version, NEW.verified_at, NEW.integrity_reason, NEW.decided_receipt_id)$a$,
    $a$  IF ROW(NEW.blob_sha256, NEW.size_bytes, NEW.identity_state, NEW.related_source_id,
         CASE WHEN public.tfai_source_first_text(OLD, NEW) THEN OLD.extracted_text_sha256 ELSE NEW.extracted_text_sha256 END,
         CASE WHEN public.tfai_source_first_text(OLD, NEW) THEN OLD.extractor_version ELSE NEW.extractor_version END,
         NEW.verified_at, NEW.integrity_reason, NEW.decided_receipt_id)  -- WP-03 E1: the first text of an agent source$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_source_record_transition()'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_source_record_transition: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the latest custody binding of a source
CREATE FUNCTION public.tfai_format_binding(p_company uuid, p_source uuid) RETURNS public.tfai_custody_binding
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_custody_binding WHERE company_id = p_company AND source_id = p_source
   ORDER BY binding_no DESC LIMIT 1
$fn$;

-- the bytes K4 sent (base64) when their SHA-256 is the custody copy's, or NULL (E-PARSER-BYTES)
CREATE FUNCTION public.tfai_format_bytes(p_b64 text, p_sha text) RETURNS bytea
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v bytea;
BEGIN
  IF p_b64 IS NULL OR length(p_b64) > 7000000 THEN
    RAISE EXCEPTION 'E-PARSER-SIZE' USING ERRCODE = 'TFA01';
  END IF;
  BEGIN
    v := decode(p_b64, 'base64');
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'E-PARSER-INPUT' USING ERRCODE = 'TFA01';
  END;
  IF octet_length(v) > 5242880 THEN
    RAISE EXCEPTION 'E-PARSER-SIZE' USING ERRCODE = 'TFA01';
  END IF;
  IF encode(sha256(v), 'hex') IS DISTINCT FROM p_sha THEN
    RETURN NULL;
  END IF;
  RETURN v;
END
$fn$;

-- strict UTF-8 text of the bytes (the BOM kept, no line-ending normalisation), or NULL
CREATE FUNCTION public.tfai_format_utf8(p bytea) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RETURN convert_from(p, 'UTF8');
EXCEPTION WHEN others THEN
  RETURN NULL;
END
$fn$;

-- ---------------------------------------------------------------------------- 4. the text of an agent source
-- The text is scanned unmasked, in memory; the lines masking changes keep their digest; the text is stored masked
-- (ORIGINAL_MASKED: its bytes are the source's own); the source moves NEW -> EXTRACTED; the scan raises its items.
CREATE FUNCTION public.tfai_format_text_store(p_company uuid, p_source uuid, p_text text, p_extractor text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_source_record;
  v_scan jsonb := public.tfai_scan(p_text);
  v_digests jsonb;
  v_masked text;
  v_sha text;
  k text;
BEGIN
  SELECT * INTO s FROM public.tfai_source_record WHERE company_id = p_company AND id = p_source FOR UPDATE;
  SELECT jsonb_object_agg(u.n::text, encode(sha256(convert_to(concat_ws('|', 'tfai-row-v1', p_company, u.l), 'UTF8')), 'hex'))
    INTO v_digests
    FROM unnest(regexp_split_to_array(regexp_replace(p_text, E'\r\n?', E'\n', 'g'), E'\n')) WITH ORDINALITY u(l, n)
   WHERE public.tfai_mask_digits(u.l) <> u.l;
  v_masked := public.tfai_mask_digits(p_text);
  v_sha := encode(sha256(convert_to(v_masked, 'UTF8')), 'hex');
  INSERT INTO public.tfai_source_text (company_id, sha256, body, char_count)
  VALUES (p_company, v_sha, v_masked, length(v_masked)) ON CONFLICT DO NOTHING;
  UPDATE public.tfai_source_record
     SET extracted_text_sha256 = v_sha, text_basis = 'ORIGINAL_MASKED', line_digests = v_digests,
         extractor_version = left(p_extractor, 40), processing_state = 'EXTRACTED', state_version = state_version + 1
   WHERE company_id = p_company AND id = p_source;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, NULL, 'SYSTEM', 'SOURCE_EXTRACTED', 'source:' || p_source,
          jsonb_build_object('dimension', 'processing', 'from', 'NEW', 'to', 'EXTRACTED', 'version', s.state_version + 1,
                             'reason', 'extracted', 'text_sha256', v_sha, 'extractor', left(p_extractor, 40)));
  IF s.kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT') THEN
    PERFORM public.tfai_source_csv_check(p_source);  -- S03R-05
  END IF;
  FOR k IN SELECT jsonb_object_keys(v_scan) LOOP
    PERFORM public.tfai_intake_raise(p_company, k, CASE WHEN k = 'BANK_DETAIL_CHANGE' THEN 'HIGH' ELSE 'MEDIUM' END,
                                     'SOURCE', p_source, jsonb_build_object('rules', v_scan -> k, 'text_sha256', v_sha));
  END LOOP;
  RETURN jsonb_build_object('outcome', 'EXTRACTED', 'source_id', p_source, 'text_sha256', v_sha,
                            'scan', to_jsonb(ARRAY(SELECT jsonb_object_keys(v_scan))));
END
$fn$;

-- the source cannot be read as text: EXTRACTION_FAILED with a targeted item (as a PDF without text, R0)
CREATE FUNCTION public.tfai_format_text_failed(p_company uuid, p_source uuid, p_reason text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE s public.tfai_source_record;
BEGIN
  SELECT * INTO s FROM public.tfai_source_record WHERE company_id = p_company AND id = p_source FOR UPDATE;
  UPDATE public.tfai_source_record SET processing_state = 'EXTRACTION_FAILED', state_version = state_version + 1
   WHERE company_id = p_company AND id = p_source;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, NULL, 'SYSTEM', 'SOURCE_EXTRACTED', 'source:' || p_source,
          jsonb_build_object('dimension', 'processing', 'from', 'NEW', 'to', 'EXTRACTION_FAILED',
                             'version', s.state_version + 1, 'reason', p_reason));
  PERFORM public.tfai_intake_raise(p_company, 'UNSUPPORTED_FORMAT', 'MEDIUM', 'SOURCE', p_source,
                                   jsonb_build_object('media_type', s.media_type, 'reason', p_reason));
  RETURN jsonb_build_object('outcome', 'EXTRACTION_FAILED', 'source_id', p_source, 'reason', p_reason);
END
$fn$;

-- the needed cells of a statement mapping that masking changed, read from the full text and validated (a date of the
-- mapping's format, an amount); returns {"cells": [...]} or {"error": {row, column, reason}}
CREATE FUNCTION public.tfai_format_cells(p_full text, p_masked text, p_spec jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_full text[] := regexp_split_to_array(regexp_replace(p_full, E'\r\n?', E'\n', 'g'), E'\n');
  v_mask text[] := regexp_split_to_array(regexp_replace(p_masked, E'\r\n?', E'\n', 'g'), E'\n');
  v_delim text := coalesce(p_spec->>'delimiter', ',');
  v_dec text := coalesce(p_spec->>'decimal_separator', '.');
  v_header text[];
  ff text[];
  fm text[];
  col jsonb := '{}'::jsonb;
  k text;
  v text;
  i int;
  j int;
  out jsonb := '[]'::jsonb;
BEGIN
  IF cardinality(v_full) <> cardinality(v_mask) THEN
    RETURN jsonb_build_object('error', jsonb_build_object('reason', 'TEXT_DIFFERS'));
  END IF;
  v_header := public.tfai_csv_fields(v_mask[1], v_delim);
  FOR i IN 1 .. cardinality(v_header) LOOP
    col := col || jsonb_build_object(lower(btrim(v_header[i])), i);
  END LOOP;
  FOR i IN 2 .. cardinality(v_full) LOOP
    CONTINUE WHEN v_full[i] = v_mask[i];
    ff := public.tfai_csv_fields(v_full[i], v_delim);
    fm := public.tfai_csv_fields(v_mask[i], v_delim);
    IF cardinality(ff) <> cardinality(fm) THEN
      RETURN jsonb_build_object('error', jsonb_build_object('reason', 'TEXT_DIFFERS', 'row', i));
    END IF;
    FOREACH k IN ARRAY ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column'] LOOP
      CONTINUE WHEN NOT p_spec ? k;
      j := (col->>lower(btrim(p_spec->>k)))::int;
      CONTINUE WHEN j IS NULL OR j > cardinality(ff) OR ff[j] = fm[j];
      v := btrim(ff[j]);
      IF k <> 'date_column' THEN v := replace(v, v_dec, '.'); END IF;  -- the import reads '.' as it reads the separator
      BEGIN
        IF k = 'date_column' THEN
          PERFORM public.tfai_parse_date(v, p_spec->>'date_format');
        ELSIF v <> '' AND v !~ '^[+-]?[0-9]{1,16}(\.[0-9]{1,4})?$' THEN
          RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01';
        END IF;
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN
        RETURN jsonb_build_object('error', jsonb_build_object('reason', 'INVALID', 'row', i,
                                                              'column', left(btrim(v_header[j]), 64)));
      END;
      IF v !~ '^[0-9+./-]{1,30}$' THEN  -- a date or amount the mapping reads with a separator K3 does not keep
        RETURN jsonb_build_object('error', jsonb_build_object('reason', 'INVALID', 'row', i,
                                                              'column', left(btrim(v_header[j]), 64)));
      END IF;
      out := out || jsonb_build_object('row', i, 'column_key', k, 'value', v);
    END LOOP;
  END LOOP;
  RETURN jsonb_build_object('cells', out);
END
$fn$;

-- ---------------------------------------------------------------------------- 5. agent tools
-- agent_parse_source (company scope; FSD 1.0 Annex B §4 "PARSER path"): the bytes of one verified agent source K4 read
-- from its custody copy {company_id, source_id, copy_file_id, copy_revision, bytes_base64, parse_request_id?}. K3
-- computes their SHA-256: it must be the custody copy's (E-PARSER-BYTES). Without parse_request_id: the first text of a
-- CSV or TXT source (NEW, no text). With it: the full-bytes read of a pending parse request.
CREATE FUNCTION public.tfai_agent_parse_source(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  v_sid uuid := public.tfai_uuid(b ->> 'source_id');
  s public.tfai_source_record;
  bd public.tfai_custody_binding;
  q public.tfai_parse_request;
  m record;
  v_bytes bytea;
  v_text text;
  v_body text;
  v_cells jsonb;
  v_res jsonb;
BEGIN
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  SELECT * INTO s FROM public.tfai_source_record WHERE company_id = v_cid AND id = v_sid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF s.integrity_state <> 'VERIFIED' OR s.media_type NOT IN ('text/csv', 'text/plain') THEN
    RAISE EXCEPTION 'E-PARSER-SOURCE' USING ERRCODE = 'TFA01';
  END IF;
  -- R1A2-REV-005: a member is read only once its container closed EXPANDED (a container left open or refused
  -- releases nothing registered from it)
  IF EXISTS (SELECT 1 FROM public.tfai_derivation d WHERE d.company_id = v_cid AND d.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation d
                       JOIN public.tfai_container c ON c.company_id = d.company_id AND c.source_id = d.parent_source_id
                      WHERE d.company_id = v_cid AND d.source_id = s.id AND c.outcome = 'EXPANDED') THEN
    RAISE EXCEPTION 'E-CONTAINER-STATE' USING ERRCODE = 'TFA01';
  END IF;
  bd := public.tfai_format_binding(v_cid, v_sid);
  IF bd.copy_file_id IS DISTINCT FROM b ->> 'copy_file_id' OR bd.copy_head_revision IS DISTINCT FROM b ->> 'copy_revision' THEN
    RAISE EXCEPTION 'E-PARSER-COPY' USING ERRCODE = 'TFA01';  -- not the current custody copy of the source
  END IF;
  IF b ? 'parse_request_id' THEN
    SELECT * INTO q FROM public.tfai_parse_request
     WHERE company_id = v_cid AND id = public.tfai_uuid(b ->> 'parse_request_id') AND source_id = v_sid FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-PARSE-REQUEST' USING ERRCODE = 'TFA01'; END IF;
    IF q.state <> 'PENDING' THEN
      RETURN jsonb_build_object('outcome', 'ALREADY_' || q.state, 'parse_request_id', q.id, 'cells', q.cells,
                                'code', q.error_code);
    END IF;
    v_bytes := public.tfai_format_bytes(b ->> 'bytes_base64', bd.copy_sha256);
    IF v_bytes IS NULL THEN
      RAISE EXCEPTION 'E-PARSER-BYTES' USING ERRCODE = 'TFA01';  -- not the custody copy's bytes: the request waits
    END IF;
    v_text := public.tfai_format_utf8(v_bytes);
    SELECT t.body INTO v_body FROM public.tfai_source_text t
     WHERE t.company_id = v_cid AND t.sha256 = s.extracted_text_sha256;
    SELECT * INTO m FROM public.tfai_csv_mapping WHERE company_id = v_cid AND id = q.mapping_id;
    IF v_text IS NULL OR v_body IS NULL OR public.tfai_mask_digits(v_text) <> v_body THEN
      v_cells := jsonb_build_object('error', jsonb_build_object('reason', 'BYTES_DIFFER'), 'code', 'E-PARSER-BYTES');
    ELSE
      v_cells := public.tfai_format_cells(v_text, v_body, m.spec);
    END IF;
    IF v_cells ? 'error' THEN
      UPDATE public.tfai_parse_request
         SET state = 'FAILED', error_code = coalesce(v_cells ->> 'code', 'E-PARSER-FORMAT'),
             error_detail = v_cells -> 'error', completed_at = public.tfai_clock(), agent_id = p_agent
       WHERE company_id = v_cid AND id = q.id;
      v_res := jsonb_build_object('outcome', 'FAILED', 'parse_request_id', q.id,
                                  'code', coalesce(v_cells ->> 'code', 'E-PARSER-FORMAT'), 'detail', v_cells -> 'error');
    ELSE
      INSERT INTO public.tfai_parse_cell (company_id, request_id, row_no, column_key, value)
      SELECT v_cid, q.id, (c ->> 'row')::int, c ->> 'column_key', c ->> 'value'
        FROM jsonb_array_elements(v_cells -> 'cells') c;
      UPDATE public.tfai_parse_request
         SET state = 'DONE', cells = jsonb_array_length(v_cells -> 'cells'), completed_at = public.tfai_clock(),
             agent_id = p_agent
       WHERE company_id = v_cid AND id = q.id;
      v_res := jsonb_build_object('outcome', 'DONE', 'parse_request_id', q.id,
                                  'cells', jsonb_array_length(v_cells -> 'cells'));
    END IF;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (v_cid, NULL, 'SYSTEM', 'PARSE_REQUEST_' || (v_res ->> 'outcome'), 'source:' || v_sid,
            jsonb_build_object('parse_request_id', q.id, 'mapping_id', q.mapping_id, 'cells', v_res -> 'cells',
                               'code', v_res -> 'code', 'agent_id', p_agent));
    RETURN v_res;
  END IF;
  IF s.processing_state <> 'NEW' OR s.extracted_text_sha256 IS NOT NULL THEN
    RETURN jsonb_build_object('outcome', 'ALREADY_' || s.processing_state, 'source_id', v_sid);
  END IF;
  IF s.evidence_class NOT IN ('BYTE_IDENTICAL', 'DERIVED')
     OR NOT EXISTS (SELECT 1 FROM public.tfai_verification_receipt r WHERE r.id = s.decided_receipt_id
                       AND r.verifier_kind = 'APPS_SCRIPT') THEN
    RAISE EXCEPTION 'E-PARSER-SOURCE' USING ERRCODE = 'TFA01';
  END IF;
  v_bytes := public.tfai_format_bytes(b ->> 'bytes_base64', bd.copy_sha256);
  IF v_bytes IS NULL THEN
    RAISE EXCEPTION 'E-PARSER-BYTES' USING ERRCODE = 'TFA01';  -- not the bytes of the custody copy: nothing changes
  END IF;
  v_text := public.tfai_format_utf8(v_bytes);
  IF v_text IS NULL THEN
    RETURN public.tfai_format_text_failed(v_cid, v_sid, 'ENCODING');
  END IF;
  IF v_text !~ '[^[:space:]]' THEN
    RETURN public.tfai_format_text_failed(v_cid, v_sid, 'EMPTY');
  END IF;
  RETURN public.tfai_format_text_store(v_cid, v_sid, v_text, 'k4:' || left(coalesce(b ->> 'parser_version', 'TEXT@1'), 36));
END
$fn$;

-- agent_derived_register (company scope): one file K4 derived from a verified source and wrote into the company's
-- Processed root {company_id, receipt_id, parent_source_id, method, method_version, path, name, verifier_version,
-- release_digest, m1_at, m2_at, root_versions, file (the copy shape of agent_source_register)}. Without "file": the
-- derivation already recorded for (parent, method, path), if any, so that K4 does not write the file twice.
-- Bounds (FSD 1.0 FU-25 (1), INT-017): a ZIP nests at most 2 deep, holds at most 500 members and 50 MiB; an e-mail
-- at most 100 parts nested at most 5 deep; a refused container takes no member (E-CONTAINER-LIMIT).
CREATE FUNCTION public.tfai_agent_derived_register(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  v_receipt uuid := public.tfai_uuid(b ->> 'receipt_id');
  v_method text := b ->> 'method';
  v_path text := left(btrim(public.tfai_mask_digits(regexp_replace(coalesce(b ->> 'path', ''), '[[:cntrl:]]', '', 'g'))),
                      500);
  v_copy jsonb := b -> 'file';
  v_ver text := left(b ->> 'verifier_version', 64);
  p public.tfai_source_record;
  pd public.tfai_derivation;
  x public.tfai_derivation;
  ct public.tfai_container;
  v_top uuid;
  v_depth int;
  v_mime text;
  v_family text;
  v_reason text;
  v_sha text; v_md5 text; v_size bigint;
  v_m1 timestamptz; v_m2 timestamptz;
  v_owner integer;
  v_id jsonb;
  v_sid uuid;
  v_name text;
BEGIN
  IF b ? 'evidence_class' THEN
    RAISE EXCEPTION 'E-METHOD-NOT-CALLER' USING ERRCODE = 'TFA01';  -- K3 sets the evidence class (FU-25 (3))
  END IF;
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  SELECT * INTO p FROM public.tfai_source_record WHERE company_id = v_cid AND id = public.tfai_uuid(b ->> 'parent_source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF v_path = '' OR coalesce(v_method, '') NOT IN ('ZIP_MEMBER', 'MIME_DECODE', 'EML_TEXT', 'EML_HTML_PDF',
                                                   'DRIVE_CONVERT_CSV') THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-derivation:' || v_cid || ':' || p.id, 0));
  SELECT * INTO x FROM public.tfai_derivation
   WHERE company_id = v_cid AND parent_source_id = p.id AND method = v_method AND path = v_path;
  IF v_copy IS NULL THEN  -- the lookup
    RETURN CASE WHEN x.id IS NULL THEN jsonb_build_object('outcome', 'NONE')
                ELSE jsonb_build_object('outcome', 'ALREADY_' || x.outcome, 'source_id', x.source_id,
                                        'related_source_id', x.related_source_id, 'file_id', x.file_id,
                                        'sha256', x.sha256) END;
  END IF;
  IF v_receipt IS NULL OR v_ver IS NULL OR btrim(v_ver) = '' OR NOT public.tfai_verify_file_ok(v_copy)
     OR coalesce(b ->> 'method_version', '') !~ '^[A-Za-z0-9_.@-]{1,40}$'
     OR coalesce(b ->> 'release_digest', '') !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  v_sha := v_copy ->> 'sha256'; v_md5 := v_copy ->> 'md5'; v_size := (v_copy ->> 'bytes_read')::bigint;
  -- the same derivation reported again: its first registration stands
  IF x.id IS NOT NULL OR EXISTS (SELECT 1 FROM public.tfai_derivation WHERE receipt_id = v_receipt) THEN
    IF x.id IS NOT NULL AND x.sha256 = v_sha AND (x.receipt_id = v_receipt OR x.file_id = v_copy ->> 'file_id'
                                                  OR NOT EXISTS (SELECT 1 FROM public.tfai_derivation
                                                                  WHERE receipt_id = v_receipt)) THEN
      RETURN jsonb_build_object('outcome', 'ALREADY_' || x.outcome, 'source_id', x.source_id,
                                'related_source_id', x.related_source_id, 'receipt_id', x.receipt_id);
    END IF;
    RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_intake_roots_current(v_cid, b -> 'root_versions');
  v_owner := public.tfai_intake_owner(v_cid);
  IF v_owner IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  -- the parent: a verified source of the company whose format the method reads
  v_family := public.tfai_format_family(p.media_type);
  IF p.integrity_state <> 'VERIFIED'
     OR NOT ((v_method = 'ZIP_MEMBER' AND v_family = 'ZIP')
             OR (v_method IN ('MIME_DECODE', 'EML_TEXT', 'EML_HTML_PDF') AND v_family = 'EML')
             OR (v_method = 'DRIVE_CONVERT_CSV' AND v_family = 'SPREADSHEET')) THEN
    RAISE EXCEPTION 'E-DERIVED-PARENT' USING ERRCODE = 'TFA01';
  END IF;
  -- the top container and the depth
  SELECT * INTO pd FROM public.tfai_derivation WHERE company_id = v_cid AND source_id = p.id;
  v_top := coalesce(pd.container_source_id, p.id);
  v_depth := coalesce(pd.depth, 0) + 1;
  -- a closed parent takes no more members; a refused container (here or above) none at all
  SELECT * INTO ct FROM public.tfai_container WHERE company_id = v_cid AND source_id = p.id;
  IF ct.outcome = 'REFUSED' OR EXISTS (SELECT 1 FROM public.tfai_container c WHERE c.company_id = v_cid
                                         AND c.source_id = v_top AND c.outcome = 'REFUSED') THEN
    RAISE EXCEPTION 'E-CONTAINER-LIMIT' USING ERRCODE = 'TFA01';
  END IF;
  IF ct.outcome IS NOT NULL THEN
    RAISE EXCEPTION 'E-CONTAINER-CLOSED' USING ERRCODE = 'TFA01';
  END IF;
  IF (v_family = 'ZIP' AND (v_depth > 2
        OR (SELECT count(*) FROM public.tfai_derivation WHERE company_id = v_cid AND container_source_id = v_top) >= 500
        OR (SELECT coalesce(sum(size_bytes), 0) FROM public.tfai_derivation
             WHERE company_id = v_cid AND container_source_id = v_top) + v_size > 52428800))
     OR (v_family = 'EML' AND (v_depth > 5
        OR (SELECT count(*) FROM public.tfai_derivation WHERE company_id = v_cid AND container_source_id = v_top) >= 100))
  THEN
    RAISE EXCEPTION 'E-CONTAINER-LIMIT' USING ERRCODE = 'TFA01';
  END IF;
  -- the derived file: under the company's Processed root, stable between the two reads, of an accepted type
  BEGIN
    v_m1 := (b ->> 'm1_at')::timestamptz;
    v_m2 := (b ->> 'm2_at')::timestamptz;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END;
  IF v_m1 IS NULL OR v_m2 IS NULL OR v_m1 > v_m2 OR v_m2 > public.tfai_clock() + interval '5 minutes' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  v_reason := public.tfai_intake_chain_reason(v_cid, 'PROCESSED', v_copy -> 'm1' -> 'chain');
  IF v_reason = 'E-AGENT-COMPANY' THEN v_reason := 'E-VERIFY-CHAIN'; END IF;
  IF v_reason = '' THEN v_reason := public.tfai_intake_file_reason(v_copy); END IF;
  v_mime := v_copy -> 'm1' ->> 'mime_type';
  IF v_reason = '' AND ((v_method = 'DRIVE_CONVERT_CSV' AND v_mime <> 'text/csv')
                        OR (v_method = 'EML_TEXT' AND v_mime <> 'text/plain')
                        OR (v_method = 'EML_HTML_PDF' AND v_mime <> 'application/pdf')) THEN
    v_reason := 'E-VERIFY-TYPE';
  END IF;
  IF v_reason = '' AND ((v_copy ->> 'file_id') IN (p.inbox_file_id, p.copy_file_id)
                        OR EXISTS (SELECT 1 FROM public.tfai_custody_binding c WHERE c.copy_file_id = v_copy ->> 'file_id')) THEN
    v_reason := 'E-VERIFY-FILE-MISMATCH';
  END IF;
  IF v_reason = '' AND v_size < 1 THEN v_reason := 'E-FMT-SIZE'; END IF;
  IF v_reason <> '' THEN
    RAISE EXCEPTION '%', v_reason USING ERRCODE = 'TFA01';  -- nothing is recorded; K4 reports the member as skipped
  END IF;
  v_name := public.tfai_clean_filename(coalesce(b ->> 'name', regexp_replace(v_path, '^.*[/:]', '')));
  -- the same bytes as a verified source of this company: not registered again; a targeted item (as WP-02)
  v_id := public.tfai_intake_identity(v_cid, v_sha, v_name);
  IF v_id ->> 'identity' = 'EXACT_DUPLICATE' THEN
    INSERT INTO public.tfai_derivation (company_id, id, parent_source_id, container_source_id, method, method_version,
                                        path, depth, outcome, source_id, related_source_id, file_id, sha256, size_bytes,
                                        receipt_id, agent_id, recorded_at)
    VALUES (v_cid, gen_random_uuid(), p.id, v_top, v_method, b ->> 'method_version', v_path, v_depth, 'DUPLICATE', NULL,
            (v_id ->> 'related')::uuid, v_copy ->> 'file_id', v_sha, v_size, v_receipt, p_agent, public.tfai_clock());
    PERFORM public.tfai_intake_raise(v_cid, 'DUPLICATE_SUSPECTED', 'LOW', 'SOURCE', (v_id ->> 'related')::uuid,
                                     jsonb_build_object('file_id', v_copy ->> 'file_id', 'path', v_path));
    RETURN jsonb_build_object('outcome', 'DUPLICATE', 'related_source_id', v_id ->> 'related', 'receipt_id', v_receipt);
  END IF;
  INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                         uploaded_at, identity_state, related_source_id, kind, processing_state,
                                         evidence_state, state_version, extracted_text_sha256, extractor_version,
                                         integrity_state, batch_id, inbox_file_id, copy_file_id, evidence_class)
  VALUES (gen_random_uuid(), v_cid, NULL, v_name, v_mime, v_owner, clock_timestamp(), NULL, NULL,
          public.tfai_intake_kind(v_mime), 'NEW', 'UNREVIEWED', 0, NULL, '', 'PENDING', p.batch_id, p.inbox_file_id,
          v_copy ->> 'file_id', 'DERIVED')
  RETURNING id INTO v_sid;
  INSERT INTO public.tfai_verification_receipt (id, company_id, source_id, purpose, execution_id, inbox, copy, m1_at, m2_at,
                                                root_versions, sha256, md5, size_bytes, verifier_version, release_digest,
                                                receipt_schema_version, committed_by_id, verifier_kind)
  VALUES (v_receipt, v_cid, v_sid, 'DERIVED', v_receipt, NULL, v_copy, v_m1, v_m2, b -> 'root_versions', v_sha, v_md5,
          v_size, v_ver, b ->> 'release_digest', 1, v_owner, 'APPS_SCRIPT');
  UPDATE public.tfai_source_record
     SET integrity_state = 'VERIFIED', blob_sha256 = v_sha, size_bytes = v_size, identity_state = v_id ->> 'identity',
         related_source_id = (v_id ->> 'related')::uuid, verified_at = clock_timestamp(), decided_receipt_id = v_receipt,
         state_version = state_version + 1
   WHERE id = v_sid;
  INSERT INTO public.tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, copy_head_revision,
                                           copy_size, copy_sha256, inbox_file_id, root_versions, receipt_id)
  VALUES (v_cid, v_sid, 1, 'DERIVED', v_copy ->> 'file_id', v_copy -> 'm1' ->> 'head_revision', v_size, v_sha,
          p.inbox_file_id, b -> 'root_versions', v_receipt);
  INSERT INTO public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, chains,
                                               root_versions, detail)
  VALUES (v_cid, v_sid, 1, v_m2, 'AVAILABLE', jsonb_build_object('copy', v_copy -> 'm1' -> 'chain'), b -> 'root_versions',
          jsonb_build_object('origin', 'VERIFICATION', 'receipt_id', v_receipt, 'verifier_kind', 'APPS_SCRIPT',
                             'evidence_class', 'DERIVED'));
  INSERT INTO public.tfai_derivation (company_id, id, parent_source_id, container_source_id, method, method_version, path,
                                      depth, outcome, source_id, related_source_id, file_id, sha256, size_bytes,
                                      receipt_id, agent_id, recorded_at)
  VALUES (v_cid, gen_random_uuid(), p.id, v_top, v_method, b ->> 'method_version', v_path, v_depth, 'REGISTERED', v_sid,
          NULL, v_copy ->> 'file_id', v_sha, v_size, v_receipt, p_agent, public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'SYSTEM', 'SOURCE_VERIFIED', 'source:' || v_sid,
          jsonb_build_object('evidence_class', 'DERIVED', 'parent_source_id', p.id, 'container_source_id', v_top,
                             'method', v_method, 'method_version', b ->> 'method_version', 'path', v_path,
                             'sha256', v_sha, 'size', v_size, 'identity', v_id ->> 'identity', 'receipt_id', v_receipt,
                             'agent_id', p_agent));
  RETURN jsonb_build_object('outcome', 'REGISTERED', 'source_id', v_sid, 'evidence_class', 'DERIVED',
                            'kind', public.tfai_intake_kind(v_mime), 'identity', v_id ->> 'identity',
                            'container_source_id', v_top, 'depth', v_depth, 'receipt_id', v_receipt,
                            'processing', 'NEW');
END
$fn$;

-- agent_container_close (company scope): the end of K4's work on a ZIP, an e-mail, a spreadsheet or a Word file
-- {company_id, source_id, outcome, code, reason, members, skipped, macro_present}. REFUSED: a ZIP over its bounds
-- (CONTAINER_LIMIT) or an e-mail over its bounds or malformed (MIME_LIMIT, MIME_MALFORMED), with nothing derived from
-- it; a targeted item on the container. HOST_PATH: the AI host reads the file. A macro-enabled Word file, or a Word
-- file K4 found a macro project in, raises MACRO_PRESENT: it is read as text only, never run.
CREATE FUNCTION public.tfai_agent_container_close(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  s public.tfai_source_record;
  x public.tfai_container;
  v_family text;
  v_outcome text := b ->> 'outcome';
  v_code text := nullif(b ->> 'code', '');
  v_reason text := nullif(b ->> 'reason', '');
  v_members int := coalesce((b ->> 'members')::int, 0);
  v_skipped int := coalesce((b ->> 'skipped')::int, 0);
  v_macro boolean := coalesce((b ->> 'macro_present')::boolean, false);
  v_exc uuid;
  v_direct int;
BEGIN
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  SELECT * INTO s FROM public.tfai_source_record WHERE company_id = v_cid AND id = public.tfai_uuid(b ->> 'source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  v_family := public.tfai_format_family(s.media_type);
  v_macro := v_macro OR s.media_type = 'application/vnd.ms-word.document.macroEnabled.12';
  IF s.integrity_state <> 'VERIFIED' OR v_family IS NULL
     OR NOT ((v_family = 'ZIP' AND (v_outcome = 'EXPANDED' AND v_code IS NULL
                                    OR v_outcome = 'REFUSED' AND v_code = 'CONTAINER_LIMIT'))
             OR (v_family = 'EML' AND (v_outcome = 'EXPANDED' AND v_code IS NULL
                                       OR v_outcome = 'REFUSED' AND v_code IN ('MIME_LIMIT', 'MIME_MALFORMED')))
             OR (v_family = 'SPREADSHEET' AND (v_outcome = 'EXPANDED' AND v_code IS NULL
                                               OR v_outcome = 'HOST_PATH' AND v_code IN ('MULTI_SHEET',
                                                                                          'CONVERSION_FAILED')))
             OR (v_family = 'WORD' AND v_outcome = 'HOST_PATH' AND v_code = 'TEXT_ONLY'))
     OR coalesce(v_reason, 'X') !~ '^[A-Z][A-Z_]{1,30}$' AND v_reason IS NOT NULL
     OR v_members NOT BETWEEN 0 AND 500 OR v_skipped NOT BETWEEN 0 AND 500 THEN
    RAISE EXCEPTION 'E-CONTAINER-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-derivation:' || v_cid || ':' || s.id, 0));
  SELECT * INTO x FROM public.tfai_container WHERE company_id = v_cid AND source_id = s.id;
  IF FOUND THEN
    IF x.outcome = v_outcome AND x.code IS NOT DISTINCT FROM v_code THEN
      RETURN jsonb_build_object('outcome', 'ALREADY_CLOSED', 'state', x.outcome, 'exception_id', x.exception_id);
    END IF;
    RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT count(*) INTO v_direct FROM public.tfai_derivation WHERE company_id = v_cid AND parent_source_id = s.id;
  -- a refused container has nothing registered from it (FSD 1.0 FU-25 (1): the whole container is refused)
  IF v_outcome = 'REFUSED' AND v_direct > 0 THEN
    RAISE EXCEPTION 'E-CONTAINER-STATE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_outcome = 'EXPANDED' AND v_direct > v_members THEN
    RAISE EXCEPTION 'E-CONTAINER-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_outcome = 'REFUSED' THEN
    v_exc := public.tfai_intake_raise(v_cid, v_code, 'MEDIUM', 'SOURCE', s.id,
                                      jsonb_build_object('reason', coalesce(v_reason, 'LIMIT')));
  ELSIF v_code = 'CONVERSION_FAILED' THEN
    v_exc := public.tfai_intake_raise(v_cid, 'CONVERSION_FAILED', 'LOW', 'SOURCE', s.id,
                                      jsonb_build_object('reason', coalesce(v_reason, 'CONVERSION')));
  END IF;
  IF v_macro THEN
    v_exc := coalesce(v_exc, public.tfai_intake_raise(v_cid, 'MACRO_PRESENT', 'MEDIUM', 'SOURCE', s.id,
                                                      jsonb_build_object('media_type', s.media_type)));
  END IF;
  INSERT INTO public.tfai_container (company_id, source_id, family, outcome, code, reason, macro_present, members, skipped,
                                     exception_id, agent_id, closed_at)
  VALUES (v_cid, s.id, v_family, v_outcome, v_code, v_reason, v_macro, v_members, v_skipped, v_exc, p_agent,
          public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'SYSTEM', 'CONTAINER_CLOSED', 'source:' || s.id,
          jsonb_build_object('family', v_family, 'outcome', v_outcome, 'code', v_code, 'reason', v_reason,
                             'members', v_members, 'registered', v_direct, 'skipped', v_skipped,
                             'macro_present', v_macro, 'exception_id', v_exc, 'agent_id', p_agent));
  RETURN jsonb_build_object('outcome', 'CLOSED', 'state', v_outcome, 'registered', v_direct, 'exception_id', v_exc);
END
$fn$;

-- the work K4 still has for the companies bound to the agent: verified agent sources not yet parsed, expanded, converted or
-- inspected, and pending parse requests (at most 100, oldest first). A derived source is listed only once its parent
-- container closed EXPANDED; with its depth and what its top container already holds, so that K4 checks a container's
-- bounds whole before it registers any member (R1A2-REV-004/005).
CREATE FUNCTION public.tfai_agent_work(p_agent uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(w.item ORDER BY w.at, w.sid), '[]'::jsonb) FROM (
    SELECT * FROM (
      SELECT s.uploaded_at AS at, s.id AS sid,
             jsonb_build_object('company_id', s.company_id, 'source_id', s.id,
                                'action', public.tfai_format_action(s.media_type, s.size_bytes),
                                'media_type', s.media_type, 'size', s.size_bytes, 'name', s.original_filename,
                                'copy_file_id', bd.copy_file_id, 'copy_revision', bd.copy_head_revision,
                                'derived', s.evidence_class = 'DERIVED', 'depth', coalesce(dd.depth, 0),
                                'container_members', tot.members, 'container_bytes', tot.bytes) AS item
        FROM public.tfai_source_record s
        JOIN public.tfai_verification_receipt r ON r.id = s.decided_receipt_id AND r.verifier_kind = 'APPS_SCRIPT'
        CROSS JOIN LATERAL public.tfai_format_binding(s.company_id, s.id) bd
        LEFT JOIN public.tfai_derivation dd ON dd.company_id = s.company_id AND dd.source_id = s.id
        CROSS JOIN LATERAL (SELECT count(*) AS members, coalesce(sum(t.size_bytes), 0) AS bytes
                              FROM public.tfai_derivation t
                             WHERE t.company_id = s.company_id
                               AND t.container_source_id = coalesce(dd.container_source_id, s.id)
                               AND t.parent_source_id <> s.id) tot
       WHERE s.company_id IN (SELECT b.company_id FROM public.tfai_agent_binding b
                                WHERE b.agent_id = p_agent AND b.status = 'ACTIVE'
                                  AND public.tfai_company_write_block(b.company_id) IS NULL)
         AND s.integrity_state = 'VERIFIED' AND s.processing_state = 'NEW'
         AND s.evidence_class IN ('BYTE_IDENTICAL', 'DERIVED')
         AND public.tfai_format_action(s.media_type, s.size_bytes) IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM public.tfai_container c WHERE c.company_id = s.company_id AND c.source_id = s.id)
         AND (dd.id IS NULL OR EXISTS (SELECT 1 FROM public.tfai_container pc
                                        WHERE pc.company_id = s.company_id AND pc.source_id = dd.parent_source_id
                                          AND pc.outcome = 'EXPANDED'))
      UNION ALL
      SELECT q.requested_at, q.id,
             jsonb_build_object('company_id', q.company_id, 'source_id', q.source_id, 'action', 'FULL_PARSE',
                                'parse_request_id', q.id, 'media_type', s.media_type, 'size', s.size_bytes,
                                'name', s.original_filename, 'copy_file_id', bd.copy_file_id,
                                'copy_revision', bd.copy_head_revision, 'derived', s.evidence_class = 'DERIVED')
        FROM public.tfai_parse_request q
        JOIN public.tfai_source_record s ON s.company_id = q.company_id AND s.id = q.source_id
        CROSS JOIN LATERAL public.tfai_format_binding(s.company_id, s.id) bd
       WHERE q.company_id IN (SELECT b.company_id FROM public.tfai_agent_binding b
                                WHERE b.agent_id = p_agent AND b.status = 'ACTIVE'
                                  AND public.tfai_company_write_block(b.company_id) IS NULL)
         AND q.state = 'PENDING') u
    ORDER BY u.at, u.sid LIMIT 100) w
$fn$;

-- ---------------------------------------------------------------------------- 6. the full-bytes path
-- parse_request: the user asks that a statement CSV whose needed cells masking changed be read once more from its
-- verified bytes with a mapping. Joins the open request of the same source and mapping; wakes the agent through the
-- company's INBOX intake request. Calling it again shows the request's state.
CREATE FUNCTION public.tfai_parse_request_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_source_record;
  q public.tfai_parse_request;
  v_map uuid := public.tfai_uuid(p ->> 'mapping_id');
  v_intake jsonb;
  v_id uuid := gen_random_uuid();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  SELECT * INTO s FROM public.tfai_source_record WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_csv_mapping WHERE company_id = p_company AND id = v_map AND kind = 'STATEMENT') THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF s.kind <> 'STATEMENT_CSV' OR s.integrity_state <> 'VERIFIED' OR s.processing_state <> 'EXTRACTED'
     OR s.text_basis IS DISTINCT FROM 'ORIGINAL_MASKED' OR s.extracted_text_sha256 = s.blob_sha256 THEN
    PERFORM public.tfai_refuse('E-PARSE-NOT-NEEDED', jsonb_build_object('field', 'source_id'));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-parse-request:' || p_company || ':' || s.id, 0));
  SELECT * INTO q FROM public.tfai_parse_request
   WHERE company_id = p_company AND source_id = s.id AND mapping_id = v_map AND state IN ('PENDING', 'DONE');
  IF FOUND THEN
    RETURN jsonb_build_object('parse_request_id', q.id, 'state', q.state, 'cells', q.cells,
                              'request_id', q.intake_request_id, 'coalesced', true);
  END IF;
  v_intake := public.tfai_intake_request_do(p_company, p_user, jsonb_build_object('scope', 'INBOX'));
  INSERT INTO public.tfai_parse_request (company_id, id, source_id, mapping_id, state, intake_request_id,
                                         requested_by_id, requested_at)
  VALUES (p_company, v_id, s.id, v_map, 'PENDING', (v_intake ->> 'request_id')::uuid, p_user, public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'PARSE_REQUESTED', 'source:' || s.id,
          jsonb_build_object('parse_request_id', v_id, 'mapping_id', v_map, 'intake_request_id', v_intake ->> 'request_id'));
  RETURN jsonb_build_object('parse_request_id', v_id, 'state', 'PENDING', 'request_id', v_intake ->> 'request_id',
                            'coalesced', false,
                            'previous', (SELECT jsonb_build_object('parse_request_id', f.id, 'code', f.error_code,
                                                                   'detail', f.error_detail)
                                           FROM public.tfai_parse_request f
                                          WHERE f.company_id = p_company AND f.source_id = s.id AND f.mapping_id = v_map
                                            AND f.state = 'FAILED' ORDER BY f.requested_at DESC LIMIT 1));
END
$fn$;

CREATE FUNCTION public.tfai_tool_parse_request(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_parse_request_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- the parse of a statement import has the full-bytes cells of (source, mapping)
CREATE FUNCTION public.tfai_parse_cells_ready(p_company uuid, p_source uuid, p_mapping uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT EXISTS (SELECT 1 FROM public.tfai_parse_request q
                  WHERE q.company_id = p_company AND q.source_id = p_source AND q.mapping_id = p_mapping
                    AND q.state = 'DONE')
  );
END
$fn$;

-- the fields of one CSV row with the full-bytes cells in place of the masked ones
CREATE FUNCTION public.tfai_parse_cells_apply(p_company uuid, p_source uuid, p_mapping uuid, p_row integer,
                                              p_fields text[], p_col jsonb, p_spec jsonb) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f text[] := p_fields;
  c record;
  j int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  FOR c IN SELECT pc.column_key, pc.value FROM public.tfai_parse_cell pc
             JOIN public.tfai_parse_request q ON q.company_id = pc.company_id AND q.id = pc.request_id
            WHERE q.company_id = p_company AND q.source_id = p_source AND q.mapping_id = p_mapping AND q.state = 'DONE'
              AND pc.row_no = p_row LOOP
    j := (p_col ->> lower(btrim(p_spec ->> c.column_key)))::int;
    IF j IS NOT NULL AND j <= cardinality(f) THEN
      f[j] := c.value;
    END IF;
  END LOOP;
  RETURN f;
END
$fn$;

-- statement import (CSV@2): with the full-bytes cells of its source and mapping, the masked needed cells are read from
-- them instead of being refused; the description and the reference stay masked
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  PERFORM public.tfai_parser_masked_refuse(src.id, map.spec, 0,
            ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column', 'currency_column']);$a$,
    $a$  IF NOT public.tfai_parse_cells_ready(v_cid, src.id, map.id) THEN  -- WP-03 E1: the full-bytes cells (CSV@2)
    PERFORM public.tfai_parser_masked_refuse(src.id, map.spec, 0,
              ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column', 'currency_column']);
  END IF;$a$,
    $a$    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) < cardinality(v_header) THEN$a$,
    $a$    v_f := public.tfai_parse_cells_apply(v_cid, src.id, map.id, i, public.tfai_csv_fields(v_lines[i], v_delim),
                                         col, spec);
    IF cardinality(v_f) < cardinality(v_header) THEN$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_r0_statement_import(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_r0_statement_import: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- ---------------------------------------------------------------------------- 7. the WP-02 agent entry
DO $do$
DECLARE
  d text;
  f text;
  pairs text[];
  i int;
BEGIN
  -- the argument shapes of the three new tools
  f := 'public.tfai_intake_args_ok(text,text)';
  pairs := ARRAY[
    $a$    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id', 'name', 'detail'] END;$a$,
    $a$    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id', 'name', 'detail']
    WHEN 'agent_parse_source' THEN ARRAY['company_id', 'source_id', 'copy_file_id', 'copy_revision', 'bytes_base64',
      'parse_request_id', 'parser_version']
    WHEN 'agent_derived_register' THEN ARRAY['company_id', 'receipt_id', 'parent_source_id', 'method', 'method_version',
      'path', 'name', 'verifier_version', 'release_digest', 'm1_at', 'm2_at', 'root_versions', 'file', 'evidence_class']
    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome', 'code', 'reason', 'members', 'skipped',
      'macro_present'] END;$a$,
    $a$    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id']
$a$,
    $a$    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id']
    WHEN 'agent_parse_source' THEN ARRAY['company_id', 'source_id', 'copy_file_id', 'copy_revision', 'bytes_base64']
    WHEN 'agent_derived_register' THEN ARRAY['company_id', 'parent_source_id', 'method', 'path']
    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome']
$a$,
    $a$  ELSIF p_method = 'agent_report_exception' THEN$a$,
    $a$  ELSIF p_method = 'agent_parse_source' THEN
    RETURN coalesce((b ->> 'source_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false)
       AND jsonb_typeof(b -> 'copy_file_id') = 'string' AND jsonb_typeof(b -> 'copy_revision') = 'string'
       AND jsonb_typeof(b -> 'bytes_base64') = 'string'
       AND (NOT b ? 'parse_request_id'
            OR coalesce((b ->> 'parse_request_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false))
       AND (NOT b ? 'parser_version' OR coalesce((b ->> 'parser_version') ~ '^[A-Za-z0-9_.@-]{1,36}$', false));
  ELSIF p_method = 'agent_derived_register' THEN
    -- without "file": the lookup of (parent, method, path)
    RETURN coalesce((b ->> 'parent_source_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false)
       AND jsonb_typeof(b -> 'method') = 'string' AND jsonb_typeof(b -> 'path') = 'string'
       AND (NOT b ? 'name' OR jsonb_typeof(b -> 'name') = 'string')
       AND (NOT b ? 'file' OR (jsonb_typeof(b -> 'file') = 'object'
            AND coalesce((b ->> 'receipt_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false)
            AND jsonb_typeof(b -> 'verifier_version') = 'string' AND jsonb_typeof(b -> 'method_version') = 'string'));
  ELSIF p_method = 'agent_container_close' THEN
    RETURN coalesce((b ->> 'source_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false)
       AND coalesce(b ->> 'outcome', '') IN ('EXPANDED', 'REFUSED', 'HOST_PATH')
       AND (NOT b ? 'code' OR jsonb_typeof(b -> 'code') IN ('string', 'null'))
       AND (NOT b ? 'reason' OR jsonb_typeof(b -> 'reason') IN ('string', 'null'))
       AND (NOT b ? 'members' OR public.tfai_intake_int(b -> 'members', 0, 500))
       AND (NOT b ? 'skipped' OR public.tfai_intake_int(b -> 'skipped', 0, 500))
       AND (NOT b ? 'macro_present' OR jsonb_typeof(b -> 'macro_present') = 'boolean');
  ELSIF p_method = 'agent_report_exception' THEN$a$];
  d := pg_get_functiondef(f::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of %: anchor % is not found exactly once', f, i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;

  -- the signed entry dispatches them
  f := 'public.tfai_agent_call(text,jsonb,jsonb,text)';
  pairs := ARRAY[
    $a$                                                'agent_native_source_register', 'agent_report_exception')$a$,
    $a$                                                'agent_native_source_register', 'agent_report_exception',
                                                'agent_parse_source', 'agent_derived_register', 'agent_container_close')$a$,
    $a$      WHEN 'agent_report_exception' THEN public.tfai_agent_report_exception(v_agent, b) END;$a$,
    $a$      WHEN 'agent_report_exception' THEN public.tfai_agent_report_exception(v_agent, b)
      WHEN 'agent_parse_source' THEN public.tfai_agent_parse_source(v_agent, b)
      WHEN 'agent_derived_register' THEN public.tfai_agent_derived_register(v_agent, b)
      WHEN 'agent_container_close' THEN public.tfai_agent_container_close(v_agent, b) END;$a$];
  d := pg_get_functiondef(f::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of %: anchor % is not found exactly once', f, i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;

  -- the run hands K4 its work beside the requests
  f := 'public.tfai_agent_run_requests(uuid)';
  pairs := ARRAY[
    $a$  RETURN jsonb_build_object('requests', v);$a$,
    $a$  RETURN jsonb_build_object('requests', v, 'work', public.tfai_agent_work(p_agent));  -- WP-03 E1$a$];
  d := pg_get_functiondef(f::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of %: anchor % is not found exactly once', f, i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;

  -- an agent CSV is registered as a statement export (FU-3 item 4)
  f := 'public.tfai_agent_source_register(uuid,jsonb)';
  pairs := ARRAY[
    $a$  VALUES (gen_random_uuid(), v_cid, NULL, public.tfai_clean_filename(v_name), v_inbox -> 'm1' ->> 'mime_type', v_owner,
          clock_timestamp(), NULL, NULL, 'DOCUMENT', 'NEW',$a$,
    $a$  VALUES (gen_random_uuid(), v_cid, NULL, public.tfai_clean_filename(v_name), v_inbox -> 'm1' ->> 'mime_type', v_owner,
          clock_timestamp(), NULL, NULL, public.tfai_intake_kind(v_inbox -> 'm1' ->> 'mime_type'), 'NEW',$a$];
  d := pg_get_functiondef(f::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of %: anchor % is not found exactly once', f, i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- parse requests are updated only from PENDING to DONE or FAILED, once
CREATE FUNCTION public.tfai_parse_request_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF OLD.state <> 'PENDING' OR NEW.state NOT IN ('DONE', 'FAILED')
     OR ROW(NEW.company_id, NEW.id, NEW.source_id, NEW.mapping_id, NEW.intake_request_id, NEW.requested_by_id,
            NEW.requested_at)
        IS DISTINCT FROM ROW(OLD.company_id, OLD.id, OLD.source_id, OLD.mapping_id, OLD.intake_request_id,
                             OLD.requested_by_id, OLD.requested_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- derivations, containers and parse cells are append-only; the Owner's reset clears them with the company
CREATE FUNCTION public.tfai_formats_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_intake_kind(text), public.tfai_format_action(text, bigint),
  public.tfai_format_family(text), public.tfai_format_binding(uuid, uuid), public.tfai_format_bytes(text, text),
  public.tfai_format_utf8(bytea), public.tfai_format_text_store(uuid, uuid, text, text),
  public.tfai_format_text_failed(uuid, uuid, text), public.tfai_format_cells(text, text, jsonb),
  public.tfai_agent_parse_source(uuid, jsonb), public.tfai_agent_derived_register(uuid, jsonb),
  public.tfai_agent_container_close(uuid, jsonb), public.tfai_agent_work(uuid),
  public.tfai_parse_request_do(uuid, bigint, jsonb), public.tfai_tool_parse_request(jsonb),
  public.tfai_parse_cells_ready(uuid, uuid, uuid),
  public.tfai_parse_cells_apply(uuid, uuid, uuid, integer, text[], jsonb, jsonb),
  public.tfai_source_first_text(public.tfai_source_record, public.tfai_source_record) FROM PUBLIC;
-- the runtime's entry point, and what the invoker statement import calls
GRANT EXECUTE ON FUNCTION public.tfai_parse_request_do(uuid, bigint, jsonb), public.tfai_tool_parse_request(jsonb),
  public.tfai_parse_cells_ready(uuid, uuid, uuid),
  public.tfai_parse_cells_apply(uuid, uuid, uuid, integer, text[], jsonb, jsonb) TO tfai_app;
-- the R0 transition trigger and the text guard run for every writer of a source record
GRANT EXECUTE ON FUNCTION public.tfai_source_first_text(public.tfai_source_record, public.tfai_source_record)
  TO tfai_app, tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 8. triggers
CREATE TRIGGER tfai_derivation_append_only BEFORE UPDATE ON public.tfai_derivation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_formats_immutable();
CREATE TRIGGER tfai_derivation_no_delete BEFORE DELETE ON public.tfai_derivation
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_formats_immutable();
CREATE TRIGGER tfai_container_append_only BEFORE UPDATE ON public.tfai_container
  FOR EACH ROW EXECUTE FUNCTION public.tfai_formats_immutable();
CREATE TRIGGER tfai_container_no_delete BEFORE DELETE ON public.tfai_container
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_formats_immutable();
CREATE TRIGGER tfai_parse_cell_append_only BEFORE UPDATE ON public.tfai_parse_cell
  FOR EACH ROW EXECUTE FUNCTION public.tfai_formats_immutable();
CREATE TRIGGER tfai_parse_cell_no_delete BEFORE DELETE ON public.tfai_parse_cell
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_formats_immutable();
CREATE TRIGGER tfai_parse_request_guard BEFORE UPDATE ON public.tfai_parse_request
  FOR EACH ROW EXECUTE FUNCTION public.tfai_parse_request_guard();
CREATE TRIGGER tfai_parse_request_no_delete BEFORE DELETE ON public.tfai_parse_request
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_formats_immutable();

-- every trigger exists: no role executes the trigger functions directly
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_formats_immutable(), public.tfai_parse_request_guard() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 9. the parser of this release
-- CSV@2: CSV@1 with the full-bytes cells read by the statement import. CSV@1 is retired; its records keep their name.
-- After a reverse and a new install, the retired CSV@2 row its records name is active again only if the code is the
-- same code (its SHA-256); otherwise the install stops (a parser version names one code).
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 1;
DO $do$
DECLARE
  r public.tfai_parser;
BEGIN
  SELECT * INTO r FROM public.tfai_parser WHERE id = 'CSV' AND version = 2;
  IF FOUND AND public.tfai_parser_code_sha256(r.functions) IS DISTINCT FROM r.code_sha256 THEN
    RAISE EXCEPTION 'E-PARSER-CODE: the retired parser CSV@2 names other code; the WP-03 increment E migration stops';
  END IF;
END
$do$;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 2;
INSERT INTO public.tfai_parser (id, version, format, functions, code_sha256, status)
SELECT 'CSV', 2, 'CSV', f, public.tfai_parser_code_sha256(f), 'ACTIVE'
  FROM (SELECT ARRAY['public.tfai_r0_statement_import(jsonb)', 'public.tfai_tool_snapshot_import(jsonb)',
                     'public.tfai_csv_fields(text,text)', 'public.tfai_parse_date(text,text)',
                     'public.tfai_parse_minor(text,text)', 'public.tfai_mask_digits(text)', 'public.tfai_mask_runs(text)',
                     'public.tfai_mask_kept()', 'public.tfai_mask_amount(text,text)', 'public.tfai_memo_tokens(text)',
                     'public.tfai_source_csv_check(uuid)', 'public.tfai_parser_masked_cell(uuid,jsonb,integer,text[])',
                     'public.tfai_parser_masked_refuse(uuid,jsonb,integer,text[])',
                     'public.tfai_statement_verify_do(uuid,uuid,boolean)',
                     'public.tfai_parser_record_do(uuid,bigint,text,uuid)', 'public.tfai_minor_decimal(bigint,text)',
                     'public.tfai_parse_cells_ready(uuid,uuid,uuid)',
                     'public.tfai_parse_cells_apply(uuid,uuid,uuid,integer,text[],jsonb,jsonb)']
       ) q(f)
 WHERE NOT EXISTS (SELECT 1 FROM public.tfai_parser WHERE id = 'CSV' AND version = 2);

-- ---------------------------------------------------------------------------- 10. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('parse_request', 'tfai_tool_parse_request', 'DENY_PARSE_REQUEST', 'source', 'source_id', false, 'IMPORT_SOURCES',
   false, false, '{source_id,mapping_id}',
   'Ask the automation agent to read a statement CSV of the selected company once more from its verified bytes, when '
   || 'statement_import refused it with E-PARSER-FORMAT (reason MASKED): a date or amount the mapping needs was '
   || 'changed by masking. Only those dates and amounts are kept; run statement_import again once the request is DONE. '
   || 'Calling it again shows the state of the request. Nothing is posted, paid or filed.');

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 15
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 15;
UPDATE public.tfai_instance SET schema_head = 15;
