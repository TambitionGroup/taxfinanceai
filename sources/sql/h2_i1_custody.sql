-- H-2 implementation part I-1 (DEV-06G): original custody data model and removal of the content store.
-- Design: docs/design/TFAI_H2_Drive_Custody_and_Hardening_Design.md rev 6, §2.2 (registry table and
-- database-side chain rule), §3 (data model), §4.1 steps 1-2 (batch, candidate), §4.2 commit, §5
-- (predicate functions), §12 (removal of R2 / the blob store). Build note: docs/design/TFAI_H2_I1_Build_Note.md.
-- Executed by tfai_migrator; functions owned by tfai_svc.
--
-- Column naming: the design's source `sha256` is the existing column `blob_sha256` (kept to avoid a
-- rename across every module that reads it); `size_bytes` is new on the record.

-- ---------------------------------------------------------------- 1. the content store goes
-- Functions that read tfai_source_blob are dropped or replaced below, before the table itself.
DELETE FROM public.tfai_tool WHERE name IN ('source_register', 'source_download', 'source_upload_authorize');
ALTER TABLE public.tfai_source_record DROP CONSTRAINT tfai_source_record_blob_fk;
DROP TRIGGER tfai_source_record_identity ON public.tfai_source_record;
SET LOCAL ROLE tfai_svc;  -- the owner of the product functions
DROP FUNCTION public.tfai_tool_source_register(jsonb);
DROP FUNCTION public.tfai_tool_source_download(jsonb);
DROP FUNCTION public.tfai_tool_source_upload_authorize(jsonb);
DROP FUNCTION public.tfai_blob_store_check(jsonb);
DROP FUNCTION public.tfai_op_blob_inventory();
DROP FUNCTION public.tfai_source_record_identity();
RESET ROLE;

-- §12: the drop refuses to destroy content. An empty table is dropped; a non-empty one (an instance
-- that registered originals before H-2: synthetic only, D-14) is kept as quarantined history with
-- no product access, and its records become REJECTED below.
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_source_blob) THEN
    ALTER TABLE public.tfai_source_blob RENAME TO tfai_source_blob_quarantined;
    REVOKE ALL ON public.tfai_source_blob_quarantined FROM PUBLIC, tfai_app, tfai_svc;
    DROP POLICY IF EXISTS source_blob_app_select ON public.tfai_source_blob_quarantined;
    DROP POLICY IF EXISTS source_blob_app_insert ON public.tfai_source_blob_quarantined;
    DROP POLICY IF EXISTS tfai_source_blob_svc_select ON public.tfai_source_blob_quarantined;
    COMMENT ON TABLE public.tfai_source_blob_quarantined IS
      'H-2 §12: pre-H-2 content-store registry, quarantined (no product access); its records are REJECTED LEGACY_PRE_H2';
  ELSE
    DROP TABLE public.tfai_source_blob;
  END IF;
END
$do$;

-- ---------------------------------------------------------------- 2. batches and candidates (§4.1)
CREATE TABLE public.tfai_source_batch (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL UNIQUE,
  opened_by_id integer NOT NULL REFERENCES public.auth_user (id),
  opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  note text NOT NULL DEFAULT '' CHECK (length(note) <= 500),
  PRIMARY KEY (company_id, id)
);

-- Existing rows are pre-H-2: they receive REJECTED / LEGACY_PRE_H2 through the column defaults (no
-- trigger fires on ADD COLUMN); the defaults are then switched to the candidate values.
ALTER TABLE public.tfai_source_record
  ADD COLUMN integrity_state text NOT NULL DEFAULT 'REJECTED',
  ADD COLUMN integrity_reason text NOT NULL DEFAULT 'LEGACY_PRE_H2',
  ADD COLUMN size_bytes bigint,
  ADD COLUMN batch_id uuid,
  ADD COLUMN inbox_file_id text,
  ADD COLUMN copy_file_id text,
  ADD COLUMN verified_at timestamptz,
  ADD COLUMN decided_receipt_id uuid,
  ALTER COLUMN blob_sha256 DROP NOT NULL,
  ALTER COLUMN identity_state DROP NOT NULL;
ALTER TABLE public.tfai_source_record
  ALTER COLUMN integrity_state SET DEFAULT 'PENDING',
  ALTER COLUMN integrity_reason SET DEFAULT '';

ALTER TABLE public.tfai_source_record
  ADD CONSTRAINT tfai_source_integrity CHECK (integrity_state IN ('PENDING', 'VERIFIED', 'REJECTED')),
  ADD CONSTRAINT tfai_source_size CHECK (size_bytes IS NULL OR size_bytes BETWEEN 1 AND 20971520),
  ADD CONSTRAINT tfai_source_file_ids CHECK (
    (inbox_file_id IS NULL OR inbox_file_id ~ '^[A-Za-z0-9_-]{1,200}$')
    AND (copy_file_id IS NULL OR copy_file_id ~ '^[A-Za-z0-9_-]{1,200}$')
    AND inbox_file_id IS DISTINCT FROM copy_file_id),
  -- a candidate is a claim: no bytes, identity or text until the Owner-run verifier commits it
  ADD CONSTRAINT tfai_source_pending_shape CHECK (integrity_state <> 'PENDING' OR (
    blob_sha256 IS NULL AND size_bytes IS NULL AND identity_state IS NULL AND related_source_id IS NULL
    AND extracted_text_sha256 IS NULL AND verified_at IS NULL AND decided_receipt_id IS NULL
    AND batch_id IS NOT NULL AND inbox_file_id IS NOT NULL AND copy_file_id IS NOT NULL
    AND processing_state = 'NEW' AND evidence_state = 'UNREVIEWED')),
  ADD CONSTRAINT tfai_source_verified_shape CHECK (integrity_state <> 'VERIFIED' OR (
    blob_sha256 IS NOT NULL AND size_bytes IS NOT NULL AND identity_state IS NOT NULL AND verified_at IS NOT NULL
    AND decided_receipt_id IS NOT NULL AND inbox_file_id IS NOT NULL AND copy_file_id IS NOT NULL)),
  ADD CONSTRAINT tfai_source_reason CHECK ((integrity_state = 'REJECTED') = (integrity_reason <> '')),
  ADD CONSTRAINT tfai_source_batch_fk FOREIGN KEY (company_id, batch_id)
      REFERENCES public.tfai_source_batch (company_id, id);
-- one live source per Inbox file and per copy (a REJECTED candidate frees both for a new copy)
CREATE UNIQUE INDEX tfai_source_inbox_live ON public.tfai_source_record (company_id, inbox_file_id)
  WHERE integrity_state <> 'REJECTED';
CREATE UNIQUE INDEX tfai_source_copy_live ON public.tfai_source_record (copy_file_id)
  WHERE integrity_state <> 'REJECTED';

-- ---------------------------------------------------------------- 3. root registry (§2.2)
CREATE TABLE public.tfai_drive_root (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,  -- BY DEFAULT: a restore loads the stored ids
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  role text NOT NULL CHECK (role IN ('INBOX', 'PROCESSED', 'EXPORTS')),
  folder_id text NOT NULL CHECK (folder_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  root_version integer NOT NULL CHECK (root_version >= 1),
  chain jsonb NOT NULL CHECK (jsonb_typeof(chain) = 'array' AND jsonb_array_length(chain) >= 1),
  valid_from timestamptz NOT NULL DEFAULT clock_timestamp(),
  valid_to timestamptz,
  registered_by text NOT NULL CHECK (registered_by <> '' AND length(registered_by) <= 200),
  UNIQUE (company_id, role, root_version),
  CHECK (valid_to IS NULL OR valid_to >= valid_from)
);
CREATE UNIQUE INDEX tfai_drive_root_folder_current ON public.tfai_drive_root (folder_id) WHERE valid_to IS NULL;
CREATE UNIQUE INDEX tfai_drive_root_role_current ON public.tfai_drive_root (company_id, role) WHERE valid_to IS NULL;

-- ---------------------------------------------------------------- 4. receipts, bindings, observations (§3)
CREATE TABLE public.tfai_verification_receipt (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL,
  source_id uuid NOT NULL,
  purpose text NOT NULL CHECK (purpose IN ('ORIGINAL', 'RECOVERED')),
  execution_id uuid NOT NULL,
  inbox jsonb,
  copy jsonb NOT NULL,
  m1_at timestamptz NOT NULL,
  m2_at timestamptz NOT NULL,
  root_versions jsonb NOT NULL,
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  md5 text NOT NULL CHECK (md5 ~ '^[0-9a-f]{32}$'),
  size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 20971520),
  verifier_version text NOT NULL CHECK (verifier_version <> '' AND length(verifier_version) <= 64),
  release_digest text NOT NULL CHECK (release_digest ~ '^[0-9a-f]{64}$'),
  receipt_schema_version smallint NOT NULL CHECK (receipt_schema_version >= 1),
  committed_by_id integer NOT NULL REFERENCES public.auth_user (id),
  committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  UNIQUE (company_id, id),
  CHECK (m1_at <= m2_at),
  CHECK ((purpose = 'ORIGINAL') = (inbox IS NOT NULL))
);

CREATE TABLE public.tfai_custody_binding (
  company_id uuid NOT NULL,
  source_id uuid NOT NULL,
  binding_no integer NOT NULL CHECK (binding_no >= 1),
  kind text NOT NULL CHECK (kind IN ('ORIGINAL', 'RECOVERED')),
  copy_file_id text NOT NULL CHECK (copy_file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  copy_head_revision text NOT NULL CHECK (copy_head_revision <> ''),
  copy_size bigint NOT NULL,
  copy_sha256 text NOT NULL CHECK (copy_sha256 ~ '^[0-9a-f]{64}$'),
  inbox_file_id text CHECK (inbox_file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  inbox_head_revision text,
  inbox_size bigint,
  inbox_sha256 text CHECK (inbox_sha256 ~ '^[0-9a-f]{64}$'),
  root_versions jsonb NOT NULL,
  receipt_id uuid NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  PRIMARY KEY (company_id, source_id, binding_no),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, receipt_id) REFERENCES public.tfai_verification_receipt (company_id, id),
  CHECK ((kind = 'ORIGINAL') = (binding_no = 1)),
  CHECK ((kind = 'ORIGINAL') = (inbox_file_id IS NOT NULL AND inbox_head_revision IS NOT NULL
                                AND inbox_size IS NOT NULL AND inbox_sha256 IS NOT NULL)),
  CHECK (kind = 'ORIGINAL' OR (inbox_head_revision IS NULL AND inbox_size IS NULL AND inbox_sha256 IS NULL))
);

CREATE TABLE public.tfai_custody_observation (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,  -- BY DEFAULT: a restore loads the stored ids
  company_id uuid NOT NULL,
  source_id uuid NOT NULL,
  binding_no integer NOT NULL,
  observed_at timestamptz NOT NULL,
  result text NOT NULL CHECK (result IN ('AVAILABLE', 'CHANGED', 'RELOCATED', 'UNAVAILABLE', 'DELETED')),
  chains jsonb NOT NULL DEFAULT '{}'::jsonb,
  root_versions jsonb NOT NULL DEFAULT '{}'::jsonb,
  sweep_run_id uuid,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb,
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  FOREIGN KEY (company_id, source_id, binding_no) REFERENCES public.tfai_custody_binding (company_id, source_id, binding_no)
);
CREATE INDEX tfai_custody_observation_order
  ON public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, id);

-- Operator-set freshness window W (§3), default 7 days.
ALTER TABLE public.tfai_instance
  ADD COLUMN custody_freshness_days smallint NOT NULL DEFAULT 7 CHECK (custody_freshness_days BETWEEN 1 AND 90);

-- ---------------------------------------------------------------- 5. row-level security and grants
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_source_batch', 'tfai_drive_root', 'tfai_verification_receipt',
                           'tfai_custody_binding', 'tfai_custody_observation'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
  -- the runtime reads its own company's custody history; the root registry stays Operator-only (§2.2)
  FOREACH t IN ARRAY ARRAY['tfai_source_batch', 'tfai_verification_receipt', 'tfai_custody_binding',
                           'tfai_custody_observation'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('GRANT SELECT ON public.%I TO tfai_app', t);
  END LOOP;
END
$do$;
CREATE POLICY tfai_source_batch_app_insert ON public.tfai_source_batch FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND opened_by_id = (SELECT public.tfai_ctx_user_id()));
GRANT INSERT ON public.tfai_source_batch TO tfai_app;
GRANT SELECT, INSERT ON public.tfai_source_batch, public.tfai_verification_receipt, public.tfai_custody_binding,
  public.tfai_custody_observation TO tfai_svc;
GRANT SELECT, INSERT, UPDATE ON public.tfai_drive_root TO tfai_svc;

-- the runtime creates candidates only (no bytes, no identity); only the verifier commit (tfai_svc) decides
ALTER POLICY source_record_app_insert ON public.tfai_source_record
  WITH CHECK (
    company_id = (SELECT public.tfai_ctx_company_id())
    AND uploaded_by_id = (SELECT public.tfai_ctx_user_id())
    AND processing_state = 'NEW' AND evidence_state = 'UNREVIEWED' AND state_version = 0
    AND integrity_state = 'PENDING'
  );
CREATE POLICY source_record_svc_all ON public.tfai_source_record FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
GRANT SELECT, UPDATE ON public.tfai_source_record TO tfai_svc;
CREATE POLICY source_text_svc_all ON public.tfai_source_text FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
GRANT SELECT, INSERT ON public.tfai_source_text TO tfai_svc;
CREATE POLICY exception_svc_insert ON public.tfai_exception FOR INSERT TO tfai_svc WITH CHECK (true);
CREATE POLICY exception_svc_select ON public.tfai_exception FOR SELECT TO tfai_svc USING (true);
GRANT SELECT, INSERT ON public.tfai_exception TO tfai_svc;

-- ---------------------------------------------------------------- 6. triggers (table owner)
CREATE FUNCTION public.tfai_h2_append_only() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';  -- §1.4: receipts and custody history are append-only
END
$fn$;
CREATE TRIGGER tfai_verification_receipt_append_only BEFORE UPDATE OR DELETE ON public.tfai_verification_receipt
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_custody_binding_append_only BEFORE UPDATE OR DELETE ON public.tfai_custody_binding
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_custody_observation_append_only BEFORE UPDATE OR DELETE ON public.tfai_custody_observation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_source_batch_append_only BEFORE UPDATE OR DELETE ON public.tfai_source_batch
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();

-- the registry is versioned: a row is closed once (valid_to) and otherwise never changes
CREATE FUNCTION public.tfai_drive_root_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE' OR OLD.valid_to IS NOT NULL OR NEW.valid_to IS NULL
     OR ROW(NEW.id, NEW.company_id, NEW.role, NEW.folder_id, NEW.root_version, NEW.chain, NEW.valid_from, NEW.registered_by)
        IS DISTINCT FROM ROW(OLD.id, OLD.company_id, OLD.role, OLD.folder_id, OLD.root_version, OLD.chain, OLD.valid_from,
                             OLD.registered_by) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_drive_root_guard BEFORE UPDATE OR DELETE ON public.tfai_drive_root
  FOR EACH ROW EXECUTE FUNCTION public.tfai_drive_root_guard();

-- a new binding must be the next number for its source, and its first observation follows (§3)
CREATE FUNCTION public.tfai_custody_binding_next() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.binding_no <> coalesce((SELECT max(b.binding_no) FROM public.tfai_custody_binding b
                                  WHERE b.company_id = NEW.company_id AND b.source_id = NEW.source_id), 0) + 1 THEN
    RAISE EXCEPTION 'E-CUSTODY-BINDING-ORDER' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_source_record s
                  WHERE s.company_id = NEW.company_id AND s.id = NEW.source_id AND s.integrity_state = 'VERIFIED'
                    AND s.blob_sha256 = NEW.copy_sha256 AND s.size_bytes = NEW.copy_size) THEN
    RAISE EXCEPTION 'E-CUSTODY-BYTES' USING ERRCODE = 'TFA01';  -- a binding only ever holds the proven bytes
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_custody_binding_next BEFORE INSERT ON public.tfai_custody_binding
  FOR EACH ROW EXECUTE FUNCTION public.tfai_custody_binding_next();

-- inserts are candidates only (every writer)
CREATE FUNCTION public.tfai_source_record_insert_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.integrity_state <> 'PENDING' THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_source_record_insert_guard BEFORE INSERT ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_record_insert_guard();

REVOKE ALL ON FUNCTION public.tfai_h2_append_only(), public.tfai_drive_root_guard(), public.tfai_custody_binding_next(),
  public.tfai_source_record_insert_guard() FROM PUBLIC;
GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_h2_append_only() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_drive_root_guard() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_custody_binding_next() OWNER TO tfai_svc;
ALTER FUNCTION public.tfai_source_record_insert_guard() OWNER TO tfai_svc;

SET LOCAL ROLE tfai_svc;

-- Transition trigger (every writer). Integrity: PENDING -> VERIFIED | REJECTED once, alone, setting the
-- verified fields from NULL; nothing else of the content ever changes. Processing and evidence states
-- move only on VERIFIED sources (a candidate is a claim; nothing can use it, §4.1).
CREATE OR REPLACE FUNCTION public.tfai_source_record_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  p_ok boolean;
  e_ok boolean;
  r record;
BEGIN
  IF ROW(NEW.id, NEW.company_id, NEW.original_filename, NEW.media_type, NEW.uploaded_by_id, NEW.uploaded_at, NEW.kind,
         NEW.batch_id, NEW.inbox_file_id, NEW.copy_file_id)
     IS DISTINCT FROM ROW(OLD.id, OLD.company_id, OLD.original_filename, OLD.media_type, OLD.uploaded_by_id,
         OLD.uploaded_at, OLD.kind, OLD.batch_id, OLD.inbox_file_id, OLD.copy_file_id) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.state_version <> OLD.state_version + 1 THEN
    RAISE EXCEPTION 'E-VER-STALE' USING ERRCODE = 'TFA01';
  END IF;

  IF NEW.integrity_state IS DISTINCT FROM OLD.integrity_state THEN
    IF OLD.integrity_state <> 'PENDING' OR NEW.integrity_state NOT IN ('VERIFIED', 'REJECTED')
       OR NEW.processing_state <> OLD.processing_state OR NEW.evidence_state <> OLD.evidence_state THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.integrity_state = 'REJECTED' THEN
      IF ROW(NEW.blob_sha256, NEW.size_bytes, NEW.identity_state, NEW.related_source_id, NEW.extracted_text_sha256,
             NEW.verified_at, NEW.extractor_version) IS DISTINCT FROM
         ROW(OLD.blob_sha256, OLD.size_bytes, OLD.identity_state, OLD.related_source_id, OLD.extracted_text_sha256,
             OLD.verified_at, OLD.extractor_version) THEN
        RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
      END IF;
      RETURN NEW;
    END IF;
    -- VERIFIED: identity is consistent with the other verified sources of the same company
    IF NEW.identity_state = 'UNIQUE' THEN
      RETURN NEW;  -- related_source_id IS NULL by CHECK tfai_source_identity_link
    END IF;
    SELECT s.blob_sha256, s.original_filename, s.integrity_state INTO r
      FROM public.tfai_source_record s WHERE s.company_id = NEW.company_id AND s.id = NEW.related_source_id;
    IF NOT FOUND THEN
      RETURN NEW;  -- no such record in this company: the composite FK rejects the row
    END IF;
    IF r.integrity_state <> 'VERIFIED'
       OR (NEW.identity_state = 'EXACT_DUPLICATE' AND r.blob_sha256 <> NEW.blob_sha256)
       OR (NEW.identity_state = 'CHANGED' AND (r.original_filename <> NEW.original_filename
                                               OR r.blob_sha256 = NEW.blob_sha256)) THEN
      RAISE EXCEPTION 'E-INPUT-IDENTITY' USING ERRCODE = 'TFA01';
    END IF;
    RETURN NEW;
  END IF;

  IF ROW(NEW.blob_sha256, NEW.size_bytes, NEW.identity_state, NEW.related_source_id, NEW.extracted_text_sha256,
         NEW.extractor_version, NEW.verified_at, NEW.integrity_reason, NEW.decided_receipt_id)
     IS DISTINCT FROM ROW(OLD.blob_sha256, OLD.size_bytes, OLD.identity_state, OLD.related_source_id,
         OLD.extracted_text_sha256, OLD.extractor_version, OLD.verified_at, OLD.integrity_reason, OLD.decided_receipt_id) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.integrity_state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-SOURCE-NOT-VERIFIED' USING ERRCODE = 'TFA01';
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

-- ---------------------------------------------------------------- 7. registry helpers (§2.2)
CREATE FUNCTION public.tfai_root_lock_key() RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT hashtextextended('tfai-drive-root-registry', 0) $fn$;

CREATE FUNCTION public.tfai_drive_id_array(p jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  out text[];
BEGIN
  IF p IS NULL OR jsonb_typeof(p) <> 'array' OR jsonb_array_length(p) < 1 OR jsonb_array_length(p) > 100 THEN
    RAISE EXCEPTION 'E-INPUT-CHAIN' USING ERRCODE = 'TFA01';
  END IF;
  SELECT array_agg(e ORDER BY o) INTO out FROM jsonb_array_elements_text(p) WITH ORDINALITY AS x(e, o);
  IF EXISTS (SELECT 1 FROM unnest(out) e WHERE e !~ '^[A-Za-z0-9_-]{1,200}$')
     OR (SELECT count(DISTINCT e) FROM unnest(out) e) <> cardinality(out) THEN
    RAISE EXCEPTION 'E-INPUT-CHAIN' USING ERRCODE = 'TFA01';
  END IF;
  RETURN out;
END
$fn$;

-- Chain rule (§2.2): the complete chain (parent .. top of My Drive) holds exactly one current registered
-- root of any company, and it is p_company's current root of p_role. Returns that root's version or NULL.
CREATE FUNCTION public.tfai_chain_root_version(p_company uuid, p_role text, p_chain jsonb) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  ids text[] := public.tfai_drive_id_array(p_chain);
  n int;
  r public.tfai_drive_root;
BEGIN
  SELECT count(*) INTO n FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND d.folder_id = ANY (ids);
  IF n <> 1 THEN RETURN NULL; END IF;
  SELECT * INTO r FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND d.folder_id = ANY (ids);
  IF r.company_id <> p_company OR r.role <> p_role THEN RETURN NULL; END IF;
  RETURN r.root_version;
END
$fn$;

-- every role named in p_versions ({"INBOX": n, "PROCESSED": m}) is p_company's current version
CREATE FUNCTION public.tfai_root_versions_current(p_company uuid, p_versions jsonb) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_typeof(p_versions) = 'object' AND p_versions <> '{}'::jsonb
         AND NOT EXISTS (
           SELECT 1 FROM jsonb_each_text(p_versions) v
            WHERE NOT EXISTS (SELECT 1 FROM public.tfai_drive_root d
                               WHERE d.company_id = p_company AND d.role = v.key AND d.valid_to IS NULL
                                 AND d.root_version::text = v.value))
$fn$;

CREATE FUNCTION public.tfai_custody_window() RETURNS interval
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT make_interval(days => coalesce((SELECT custody_freshness_days FROM public.tfai_instance WHERE id = 1), 7)) $fn$;

-- Operator: register (or replace) a company's root (§2.2). The CLI reads the folder and every chain
-- live and passes what it observed; this function serialises registrations and checks both directions.
CREATE FUNCTION public.tfai_op_root_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_role text := coalesce(p->>'role', '');
  v_folder text := coalesce(p->>'folder_id', '');
  v_chain text[] := public.tfai_drive_id_array(p->'chain');
  v_by text := left(btrim(coalesce(p->>'registered_by', '')), 200);
  v_obs jsonb := coalesce(p->'current_chains', '{}'::jsonb);
  r public.tfai_drive_root;
  v_other text[];
  v_ver int;
  v_id bigint;
BEGIN
  PERFORM pg_advisory_xact_lock(public.tfai_root_lock_key());
  IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF v_role NOT IN ('INBOX', 'PROCESSED', 'EXPORTS') OR v_folder !~ '^[A-Za-z0-9_-]{1,200}$' OR v_by = ''
     OR coalesce(p->>'mime_type', '') <> 'application/vnd.google-apps.folder'
     OR coalesce(p->>'trashed', '') <> 'false' OR coalesce(p->>'shared_drive', '') <> 'false'
     OR coalesce(p->>'parent_count', '') <> '1' THEN
    RAISE EXCEPTION 'E-ROOT-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_folder = ANY (v_chain) THEN
    RAISE EXCEPTION 'E-INPUT-CHAIN' USING ERRCODE = 'TFA01';
  END IF;
  -- the CLI observed exactly the current roots, live, in this registration
  IF jsonb_typeof(v_obs) <> 'object'
     OR (SELECT coalesce(array_agg(k ORDER BY k), '{}') FROM jsonb_object_keys(v_obs) k)
        IS DISTINCT FROM (SELECT coalesce(array_agg(d.folder_id ORDER BY d.folder_id), '{}')
                            FROM public.tfai_drive_root d WHERE d.valid_to IS NULL) THEN
    RAISE EXCEPTION 'E-ROOT-INVENTORY-STALE' USING ERRCODE = 'TFA01';
  END IF;
  FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL LOOP
    IF r.company_id = v_cid AND r.role = v_role THEN
      CONTINUE;  -- the root being replaced is closed below
    END IF;
    v_other := public.tfai_drive_id_array(v_obs -> r.folder_id);
    IF r.folder_id = v_folder OR r.folder_id = ANY (v_chain) OR v_folder = ANY (v_other) THEN
      RAISE EXCEPTION 'E-ROOT-OVERLAP' USING ERRCODE = 'TFA01';  -- either direction (H2R3-B03)
    END IF;
  END LOOP;
  UPDATE public.tfai_drive_root SET valid_to = clock_timestamp()
   WHERE company_id = v_cid AND role = v_role AND valid_to IS NULL;
  SELECT coalesce(max(root_version), 0) + 1 INTO v_ver FROM public.tfai_drive_root WHERE company_id = v_cid AND role = v_role;
  INSERT INTO public.tfai_drive_root (company_id, role, folder_id, root_version, chain, registered_by)
  VALUES (v_cid, v_role, v_folder, v_ver, to_jsonb(v_chain), v_by) RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'OPERATOR', 'DRIVE_ROOT_REGISTERED', 'drive_root:' || v_id,
          jsonb_build_object('role', v_role, 'folder_id', v_folder, 'root_version', v_ver, 'registered_by', v_by,
                             'custody_unconfirmed', v_ver > 1));
  RETURN jsonb_build_object('root_id', v_id, 'company_id', v_cid, 'role', v_role, 'root_version', v_ver);
END
$fn$;

-- ---------------------------------------------------------------- 8. derived custody state (§3) and predicates (§5)
CREATE VIEW public.tfai_custody_state WITH (security_invoker = true) AS
WITH active AS (
  SELECT DISTINCT ON (b.company_id, b.source_id) b.company_id, b.source_id, b.binding_no, b.kind
    FROM public.tfai_custody_binding b
   ORDER BY b.company_id, b.source_id, b.binding_no DESC
), latest AS (
  SELECT DISTINCT ON (o.company_id, o.source_id) o.company_id, o.source_id, o.result, o.observed_at, o.root_versions
    FROM public.tfai_custody_observation o
    JOIN active a ON a.company_id = o.company_id AND a.source_id = o.source_id AND a.binding_no = o.binding_no
   ORDER BY o.company_id, o.source_id, o.observed_at DESC, o.id DESC
), confirmed AS (
  SELECT o.company_id, o.source_id, max(o.observed_at) AS confirmed_at
    FROM public.tfai_custody_observation o
    JOIN active a ON a.company_id = o.company_id AND a.source_id = o.source_id AND a.binding_no = o.binding_no
   WHERE o.result = 'AVAILABLE'
   GROUP BY o.company_id, o.source_id
)
SELECT a.company_id, a.source_id, a.binding_no AS active_binding_no, a.kind AS active_binding_kind,
       CASE WHEN l.result IS NULL THEN 'UNCONFIRMED'
            WHEN l.result <> 'AVAILABLE' THEN l.result
            WHEN NOT public.tfai_root_versions_current(a.company_id, l.root_versions) THEN 'UNCONFIRMED'
            WHEN l.observed_at <= now() - public.tfai_custody_window() THEN 'UNCONFIRMED'
            ELSE 'AVAILABLE' END AS custody_state,
       c.confirmed_at AS custody_confirmed_at
  FROM active a
  LEFT JOIN latest l ON l.company_id = a.company_id AND l.source_id = a.source_id
  LEFT JOIN confirmed c ON c.company_id = a.company_id AND c.source_id = a.source_id;

CREATE FUNCTION public.tfai_source_p_bytes(p_source uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.id = p_source AND s.integrity_state = 'VERIFIED')
$fn$;

CREATE FUNCTION public.tfai_source_p_recoverable(p_source uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_source_p_bytes(p_source)
         AND EXISTS (SELECT 1 FROM public.tfai_custody_state c WHERE c.source_id = p_source
                        AND c.custody_state = 'AVAILABLE' AND c.custody_confirmed_at > now() - public.tfai_custody_window())
$fn$;

-- ---------------------------------------------------------------- 9. tools: batch and candidate (§4.1)
CREATE FUNCTION public.tfai_tool_source_batch_open(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_id uuid := public.tfai_uuid(p->>'batch_id');
  v_found uuid;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-BATCH' USING ERRCODE = 'TFA01';
  END IF;
  SELECT company_id INTO v_found FROM public.tfai_source_batch WHERE id = v_id;
  IF FOUND THEN
    RETURN jsonb_build_object('batch_id', v_id, 'created', false);  -- idempotent (another company's id: not visible)
  END IF;
  BEGIN
    INSERT INTO public.tfai_source_batch (company_id, id, opened_by_id, note)
    VALUES (v_cid, v_id, public.tfai_ctx_user_id(), left(coalesce(p->>'note', ''), 500));
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'E-INPUT-BATCH' USING ERRCODE = 'TFA01';  -- taken by another company
  END;
  PERFORM public.tfai_audit('SOURCE_BATCH_OPENED', 'source_batch:' || v_id, '{}'::jsonb);
  RETURN jsonb_build_object('batch_id', v_id, 'created', true);
END
$fn$;

CREATE FUNCTION public.tfai_tool_source_candidate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_batch uuid := public.tfai_uuid(p->>'batch_id');
  v_inbox text := coalesce(p->>'inbox_file_id', '');
  v_copy text := coalesce(p->>'copy_file_id', '');
  v_name text := public.tfai_clean_filename(p->>'name');
  v_media text := lower(coalesce(p->>'media_type', ''));
  v_kind text := coalesce(p->>'kind', '');
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF v_batch IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_source_batch WHERE id = v_batch) THEN
    RAISE EXCEPTION 'E-INPUT-BATCH' USING ERRCODE = 'TFA01';
  END IF;
  IF v_inbox !~ '^[A-Za-z0-9_-]{1,200}$' OR v_copy !~ '^[A-Za-z0-9_-]{1,200}$' OR v_inbox = v_copy THEN
    RAISE EXCEPTION 'E-INPUT-FILE' USING ERRCODE = 'TFA01';
  END IF;
  IF v_media NOT IN ('text/csv', 'text/plain', 'application/pdf') THEN
    RAISE EXCEPTION 'E-INPUT-MEDIA' USING ERRCODE = 'TFA01';  -- §4.2: Google-native types and shortcuts refused
  END IF;
  IF v_kind = '' THEN
    v_kind := CASE WHEN v_media = 'text/csv' THEN 'STATEMENT_CSV' ELSE 'DOCUMENT' END;
  END IF;
  IF v_kind NOT IN ('DOCUMENT', 'STATEMENT_CSV', 'LEDGER_SNAPSHOT', 'INVOICE_ARTIFACT', 'MANUAL_ATTACHMENT')
     OR (v_kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT') AND v_media <> 'text/csv') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  BEGIN
    INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                           uploaded_at, identity_state, related_source_id, kind, processing_state,
                                           evidence_state, state_version, extracted_text_sha256, extractor_version,
                                           integrity_state, batch_id, inbox_file_id, copy_file_id)
    VALUES (gen_random_uuid(), v_cid, NULL, v_name, v_media, public.tfai_ctx_user_id(), clock_timestamp(), NULL, NULL,
            v_kind, 'NEW', 'UNREVIEWED', 0, NULL, '', 'PENDING', v_batch, v_inbox, v_copy)
    RETURNING id INTO v_id;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'E-SOURCE-CANDIDATE-EXISTS' USING ERRCODE = 'TFA01';  -- a live source already holds the file
  END;
  PERFORM public.tfai_audit('SOURCE_CANDIDATE', 'source:' || v_id,
    jsonb_build_object('batch_id', v_batch, 'inbox_file_id', v_inbox, 'copy_file_id', v_copy, 'media_type', v_media,
                       'kind', v_kind));
  RETURN jsonb_build_object('source_id', v_id, 'integrity', 'PENDING', 'batch_id', v_batch);
END
$fn$;

-- ---------------------------------------------------------------- 10. verifier commit (§4.2, Operator)
CREATE FUNCTION public.tfai_verify_file_ok(f jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_typeof(f) = 'object'
     AND coalesce(f->>'file_id', '') ~ '^[A-Za-z0-9_-]{1,200}$'
     AND jsonb_typeof(f->'m1') = 'object' AND jsonb_typeof(f->'m2') = 'object'
     AND coalesce(f->>'sha256', '') ~ '^[0-9a-f]{64}$' AND coalesce(f->>'md5', '') ~ '^[0-9a-f]{32}$'
     AND coalesce(f->>'bytes_read', '') ~ '^[0-9]{1,9}$'
$fn$;

-- One file of a verification (§4.2 step 4): M1 = M2 on every field and chain, not trashed, byte count = size,
-- provider checksums equal where present, an accepted type. Returns '' or the rejection code.
CREATE FUNCTION public.tfai_verify_file_reason(f jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m1 jsonb := f->'m1';
  m2 jsonb := f->'m2';
BEGIN
  IF m1 IS DISTINCT FROM m2 THEN RETURN 'E-VERIFY-UNSTABLE'; END IF;
  IF coalesce(m1->>'trashed', '') <> 'false' THEN RETURN 'E-VERIFY-TRASHED'; END IF;
  IF coalesce(m1->>'parent_count', '') <> '1' OR coalesce(m1->>'shared_drive', '') <> 'false' THEN
    RETURN 'E-VERIFY-CHAIN';
  END IF;
  IF coalesce(m1->>'mime_type', '') NOT IN ('text/csv', 'text/plain', 'application/pdf') THEN
    RETURN 'E-VERIFY-TYPE';
  END IF;
  IF coalesce(m1->>'head_revision', '') = '' OR coalesce(m1->>'size', '') !~ '^[0-9]{1,9}$' THEN
    RETURN 'E-VERIFY-METADATA';
  END IF;
  IF (f->>'bytes_read')::bigint <> (m1->>'size')::bigint THEN RETURN 'E-VERIFY-PARTIAL-READ'; END IF;
  IF (m1->>'sha256') IS NOT NULL AND lower(m1->>'sha256') <> f->>'sha256' THEN RETURN 'E-VERIFY-CHECKSUM'; END IF;
  IF (m1->>'md5') IS NOT NULL AND lower(m1->>'md5') <> f->>'md5' THEN RETURN 'E-VERIFY-CHECKSUM'; END IF;
  RETURN '';
END
$fn$;

-- The verifier commit runs without a request context (Operator); it writes audit events and exceptions
-- for the explicit company and Owner, never through tenant settings.
CREATE FUNCTION public.tfai_exc_raise_for(p_company uuid, p_actor integer, p_code text, p_risk text, p_subject_id uuid,
                                          p_refs jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), p_company, p_code, p_risk, 'SOURCE', p_subject_id, coalesce(p_refs, '{}'::jsonb), 'SYSTEM',
          NULL, 'OPEN', now(), '', '')
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_actor, 'EXCEPTION_RAISED', 'exception:' || v_id,
    jsonb_build_object('code', p_code, 'risk', p_risk, 'origin', 'SYSTEM', 'subject', 'source:' || p_subject_id));
  RETURN v_id;
END
$fn$;

CREATE FUNCTION public.tfai_source_decide_rejected(p_company uuid, p_actor integer, p_source uuid, p_receipt uuid,
                                                   p_reason text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  UPDATE public.tfai_source_record
     SET integrity_state = 'REJECTED', integrity_reason = left(p_reason, 64), decided_receipt_id = p_receipt,
         state_version = state_version + 1
   WHERE id = p_source;
  PERFORM public.tfai_audit(p_company, p_actor, 'SOURCE_REJECTED', 'source:' || p_source,
                            jsonb_build_object('reason', left(p_reason, 64), 'receipt_id', p_receipt));
  RETURN jsonb_build_object('source_id', p_source, 'integrity', 'REJECTED', 'reason', left(p_reason, 64),
                            'receipt_id', p_receipt);
END
$fn$;

-- Operator: commit one candidate's verification (§4.2). Input (built by the verifier, I-2):
--   receipt_id, execution_id, source_id, company_id, owner_email, verifier_version, release_digest,
--   receipt_schema_version, m1_at, m2_at, root_versions {INBOX, PROCESSED},
--   inbox and copy: {file_id, m1, m2 (files.get metadata incl. chain), bytes_read, sha256, md5},
--   text (text/csv, text/plain: the strictly decoded bytes; PDF: extracted text or absent),
--   extraction {state: OK | FAILED, reason, extractor}, reject_reason (a check the verifier failed locally).
-- Idempotent on receipt_id. Any failed check makes the candidate REJECTED (terminal) with the reason.
CREATE FUNCTION public.tfai_op_source_verify_commit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_receipt uuid := public.tfai_uuid(p->>'receipt_id');
  v_exec uuid := public.tfai_uuid(p->>'execution_id');
  v_sid uuid := public.tfai_uuid(p->>'source_id');
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_inbox jsonb := p->'inbox';
  v_copy jsonb := p->'copy';
  v_rv jsonb := p->'root_versions';
  v_text text := p->>'text';
  s public.tfai_source_record;
  v_uid integer;
  v_reason text := '';
  v_sha text;
  v_size bigint;
  v_md5 text;
  v_iv int;
  v_pv int;
  v_identity text;
  v_related uuid;
  v_text_sha text;
  v_ok boolean;
  v_fail text;
  v_scan jsonb;
  v_m1 timestamptz;
  v_m2 timestamptz;
  k text;
BEGIN
  IF v_receipt IS NULL OR v_exec IS NULL OR v_sid IS NULL OR v_cid IS NULL THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO s FROM public.tfai_source_record WHERE id = v_sid AND company_id = v_cid FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  -- idempotent on the receipt id (uncertain commit, duplicate submission: H2R3-N04)
  IF s.decided_receipt_id = v_receipt THEN
    RETURN jsonb_build_object('source_id', s.id, 'integrity', s.integrity_state, 'reason', s.integrity_reason,
                              'receipt_id', v_receipt, 'idempotent', true);
  END IF;
  IF s.integrity_state <> 'PENDING' THEN
    RAISE EXCEPTION 'E-SOURCE-NOT-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_verification_receipt WHERE id = v_receipt)
     OR EXISTS (SELECT 1 FROM public.tfai_source_record WHERE decided_receipt_id = v_receipt) THEN
    RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';
  END IF;
  -- actor: the Owner (an active account with an active OWNER membership of this company)
  SELECT u.id INTO v_uid FROM public.auth_user u
    JOIN public.tfai_membership m ON m.user_id = u.id AND m.company_id = v_cid AND m.status = 'ACTIVE' AND m.role = 'OWNER'
   WHERE u.username = lower(btrim(coalesce(p->>'owner_email', ''))) AND u.is_active;
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  IF (SELECT mode FROM public.tfai_instance WHERE id = 1) = 'MAINTENANCE' THEN
    RAISE EXCEPTION 'E-MAINTENANCE' USING ERRCODE = 'TFA01';
  END IF;

  IF coalesce(p->>'reject_reason', '') <> '' THEN  -- the verifier failed a local check (M1 != M2, encoding, ...)
    IF p->>'reject_reason' !~ '^E-[A-Z0-9-]{1,60}$' THEN
      RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
    END IF;
    RETURN public.tfai_source_decide_rejected(v_cid, v_uid, v_sid, v_receipt, p->>'reject_reason');
  END IF;

  IF NOT (public.tfai_verify_file_ok(v_inbox) AND public.tfai_verify_file_ok(v_copy))
     OR coalesce(p->>'verifier_version', '') = '' OR coalesce(p->>'release_digest', '') !~ '^[0-9a-f]{64}$'
     OR coalesce(p->>'receipt_schema_version', '') !~ '^[0-9]{1,4}$' OR jsonb_typeof(v_rv) <> 'object' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  BEGIN
    v_m1 := (p->>'m1_at')::timestamptz;
    v_m2 := (p->>'m2_at')::timestamptz;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END;
  IF v_m1 IS NULL OR v_m2 IS NULL OR v_m1 > v_m2 THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;

  -- the observed files are the candidate's files
  IF v_inbox->>'file_id' <> s.inbox_file_id OR v_copy->>'file_id' <> s.copy_file_id THEN
    v_reason := 'E-VERIFY-FILE-MISMATCH';
  END IF;
  IF v_reason = '' THEN v_reason := public.tfai_verify_file_reason(v_inbox); END IF;
  IF v_reason = '' THEN v_reason := public.tfai_verify_file_reason(v_copy); END IF;
  v_sha := v_copy->>'sha256';
  v_md5 := v_copy->>'md5';
  v_size := (v_copy->>'bytes_read')::bigint;
  IF v_reason = '' AND (v_inbox->>'sha256' <> v_sha OR (v_inbox->>'bytes_read')::bigint <> v_size) THEN
    v_reason := 'E-VERIFY-COPY-DIFFERS';  -- both files' SHA-256 and size must be equal
  END IF;
  IF v_reason = '' AND (v_size < 1 OR v_size > 20 * 1024 * 1024) THEN
    v_reason := 'E-FMT-SIZE';
  END IF;
  IF v_reason = '' AND (v_copy->'m1'->>'mime_type' <> s.media_type OR v_inbox->'m1'->>'mime_type' <> s.media_type) THEN
    v_reason := 'E-VERIFY-TYPE';
  END IF;
  -- chain rule on the observed complete chains, against the current registry (§2.2)
  IF v_reason = '' THEN
    v_iv := public.tfai_chain_root_version(v_cid, 'INBOX', v_inbox->'m1'->'chain');
    v_pv := public.tfai_chain_root_version(v_cid, 'PROCESSED', v_copy->'m1'->'chain');
    IF v_iv IS NULL OR v_pv IS NULL THEN
      v_reason := 'E-VERIFY-CHAIN';
    ELSIF v_rv IS DISTINCT FROM jsonb_build_object('INBOX', v_iv, 'PROCESSED', v_pv) THEN
      v_reason := 'E-VERIFY-ROOT-VERSION';  -- the registry changed since the verifier read it
    END IF;
  END IF;
  -- text: a text original is its verified bytes, strictly decoded (BOM kept, no line-ending normalisation)
  IF v_reason = '' AND s.media_type IN ('text/csv', 'text/plain')
     AND (v_text IS NULL OR encode(sha256(convert_to(v_text, 'UTF8')), 'hex') <> v_sha
          OR octet_length(convert_to(v_text, 'UTF8')) <> v_size) THEN
    v_reason := 'E-VERIFY-TEXT';
  END IF;
  IF v_reason <> '' THEN
    RETURN public.tfai_source_decide_rejected(v_cid, v_uid, v_sid, v_receipt, v_reason);
  END IF;

  -- identity within this company, against verified sources only (L0 lock as before)
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || v_cid, 0));
  -- the actor is re-checked under the lock: authority lost while waiting decides nothing (rolls back)
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u
                   JOIN public.tfai_membership m ON m.user_id = u.id AND m.company_id = v_cid AND m.status = 'ACTIVE'
                                                AND m.role = 'OWNER'
                  WHERE u.id = v_uid AND u.is_active) THEN
    RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  SELECT id INTO v_related FROM public.tfai_source_record
   WHERE company_id = v_cid AND integrity_state = 'VERIFIED' AND blob_sha256 = v_sha ORDER BY uploaded_at, id LIMIT 1;
  IF FOUND THEN
    v_identity := 'EXACT_DUPLICATE';
  ELSE
    SELECT id INTO v_related FROM public.tfai_source_record
     WHERE company_id = v_cid AND integrity_state = 'VERIFIED' AND original_filename = s.original_filename
     ORDER BY uploaded_at DESC, id DESC LIMIT 1;
    v_identity := CASE WHEN FOUND THEN 'CHANGED' ELSE 'UNIQUE' END;
  END IF;

  -- extraction: text originals always; PDF text is evidence only, masked (T03-12), or the extraction failed
  v_fail := left(coalesce(p->'extraction'->>'reason', ''), 200);
  v_ok := v_text IS NOT NULL AND btrim(v_text) <> '' AND coalesce(p->'extraction'->>'state', 'OK') = 'OK';
  IF v_ok THEN
    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    IF v_text_sha <> v_sha THEN
      v_text := public.tfai_mask_digits(v_text);
      v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    END IF;
    INSERT INTO public.tfai_source_text (company_id, sha256, body, char_count)
    VALUES (v_cid, v_text_sha, v_text, length(v_text)) ON CONFLICT DO NOTHING;
  ELSIF v_fail = '' THEN
    v_fail := 'no text extracted';
  END IF;

  INSERT INTO public.tfai_verification_receipt (id, company_id, source_id, purpose, execution_id, inbox, copy, m1_at, m2_at,
                                                root_versions, sha256, md5, size_bytes, verifier_version, release_digest,
                                                receipt_schema_version, committed_by_id)
  VALUES (v_receipt, v_cid, v_sid, 'ORIGINAL', v_exec, v_inbox, v_copy, v_m1, v_m2, v_rv, v_sha, v_md5, v_size,
          left(p->>'verifier_version', 64), p->>'release_digest', (p->>'receipt_schema_version')::smallint, v_uid);
  UPDATE public.tfai_source_record
     SET integrity_state = 'VERIFIED', blob_sha256 = v_sha, size_bytes = v_size, identity_state = v_identity,
         related_source_id = v_related, extracted_text_sha256 = v_text_sha,
         extractor_version = left(coalesce(p->'extraction'->>'extractor', CASE WHEN v_ok THEN 'verifier' ELSE '' END), 40),
         verified_at = clock_timestamp(), decided_receipt_id = v_receipt, state_version = state_version + 1
   WHERE id = v_sid;
  INSERT INTO public.tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, copy_head_revision,
                                           copy_size, copy_sha256, inbox_file_id, inbox_head_revision, inbox_size,
                                           inbox_sha256, root_versions, receipt_id)
  VALUES (v_cid, v_sid, 1, 'ORIGINAL', v_copy->>'file_id', v_copy->'m1'->>'head_revision', v_size, v_sha,
          v_inbox->>'file_id', v_inbox->'m1'->>'head_revision', v_size, v_sha, v_rv, v_receipt);
  INSERT INTO public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, chains,
                                               root_versions, detail)
  VALUES (v_cid, v_sid, 1, v_m2, 'AVAILABLE',
          jsonb_build_object('copy', v_copy->'m1'->'chain', 'inbox', v_inbox->'m1'->'chain'), v_rv,
          jsonb_build_object('origin', 'VERIFICATION', 'receipt_id', v_receipt));
  PERFORM public.tfai_audit(v_cid, v_uid, 'SOURCE_VERIFIED', 'source:' || v_sid,
    jsonb_build_object('sha256', v_sha, 'size', v_size, 'identity', v_identity, 'related_source_id', v_related,
                       'receipt_id', v_receipt, 'execution_id', v_exec));
  UPDATE public.tfai_source_record
     SET processing_state = CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END, state_version = state_version + 1
   WHERE id = v_sid;
  PERFORM public.tfai_audit(v_cid, v_uid, 'SOURCE_EXTRACTED', 'source:' || v_sid,
    jsonb_build_object('dimension', 'processing', 'from', 'NEW',
                       'to', CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END, 'version', s.state_version + 2,
                       'reason', CASE WHEN v_ok THEN 'extracted' ELSE v_fail END));
  IF s.kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT') THEN
    PERFORM public.tfai_source_csv_check(v_sid);  -- S03R-05 re-run by the database
  END IF;
  IF NOT v_ok THEN
    PERFORM public.tfai_exc_raise_for(v_cid, v_uid, 'UNSUPPORTED_FORMAT', 'MEDIUM', v_sid,
                                      jsonb_build_object('media_type', s.media_type, 'reason', v_fail));
  ELSE
    v_scan := public.tfai_scan(v_text);
    FOR k IN SELECT jsonb_object_keys(v_scan) LOOP
      PERFORM public.tfai_exc_raise_for(v_cid, v_uid, k, CASE WHEN k = 'BANK_DETAIL_CHANGE' THEN 'HIGH' ELSE 'MEDIUM' END,
                                        v_sid, jsonb_build_object('rules', v_scan -> k, 'text_sha256', v_text_sha));
    END LOOP;
  END IF;
  RETURN jsonb_build_object('source_id', v_sid, 'integrity', 'VERIFIED', 'sha256', v_sha, 'size_bytes', v_size,
                            'identity', v_identity, 'related_source_id', v_related, 'receipt_id', v_receipt,
                            'processing', CASE WHEN v_ok THEN 'EXTRACTED' ELSE 'EXTRACTION_FAILED' END);
END
$fn$;

-- ---------------------------------------------------------------- 11. functions that read the old store
-- S03R-05: the parsed text of a machine-readable source is its verified original (same hash and size).
CREATE OR REPLACE FUNCTION public.tfai_source_csv_check(p_source uuid) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM 1 FROM public.tfai_source_record s
    JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.id = p_source AND s.integrity_state = 'VERIFIED' AND s.kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT')
     AND s.extracted_text_sha256 = s.blob_sha256
     AND encode(sha256(convert_to(t.body, 'UTF8')), 'hex') = t.sha256
     AND octet_length(convert_to(t.body, 'UTF8')) = s.size_bytes AND t.char_count = length(t.body);
  IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_source_json(r public.tfai_source_record) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('source_id', r.id, 'filename', r.original_filename, 'media_type', r.media_type,
           'kind', r.kind, 'integrity', r.integrity_state, 'integrity_reason', nullif(r.integrity_reason, ''),
           'sha256', r.blob_sha256, 'size_bytes', r.size_bytes, 'identity', r.identity_state,
           'related_source_id', r.related_source_id, 'processing', r.processing_state, 'evidence', r.evidence_state,
           'state_version', r.state_version, 'uploaded_at', r.uploaded_at, 'verified_at', r.verified_at,
           'batch_id', r.batch_id, 'inbox_file_id', r.inbox_file_id, 'copy_file_id', r.copy_file_id,
           'has_text', r.extracted_text_sha256 IS NOT NULL,
           'custody', (SELECT jsonb_build_object('state', c.custody_state, 'confirmed_at', c.custody_confirmed_at,
                                                 'binding_no', c.active_binding_no, 'binding_kind', c.active_binding_kind)
                         FROM public.tfai_custody_state c WHERE c.company_id = r.company_id AND c.source_id = r.id))
$fn$;

REVOKE ALL ON FUNCTION public.tfai_root_lock_key(), public.tfai_drive_id_array(jsonb),
  public.tfai_chain_root_version(uuid, text, jsonb), public.tfai_root_versions_current(uuid, jsonb),
  public.tfai_custody_window(), public.tfai_op_root_register(jsonb), public.tfai_source_p_bytes(uuid),
  public.tfai_source_p_recoverable(uuid), public.tfai_tool_source_batch_open(jsonb),
  public.tfai_tool_source_candidate(jsonb), public.tfai_verify_file_ok(jsonb), public.tfai_verify_file_reason(jsonb),
  public.tfai_exc_raise_for(uuid, integer, text, text, uuid, jsonb),
  public.tfai_source_decide_rejected(uuid, integer, uuid, uuid, text), public.tfai_op_source_verify_commit(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_root_versions_current(uuid, jsonb), public.tfai_custody_window(),
  public.tfai_source_p_bytes(uuid), public.tfai_source_p_recoverable(uuid), public.tfai_tool_source_batch_open(jsonb),
  public.tfai_tool_source_candidate(jsonb) TO tfai_app;
-- Operator only: registry and verification decisions (never the runtime, never an MCP tool)
GRANT EXECUTE ON FUNCTION public.tfai_op_root_register(jsonb), public.tfai_op_source_verify_commit(jsonb) TO tfai_migrator;
GRANT SELECT ON public.tfai_custody_state TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, quarantine_allowed,
                              description) VALUES
  ('source_batch_open', 'tfai_tool_source_batch_open', 'DENY_SOURCE_UPLOAD', NULL, NULL, false, 'IMPORT_SOURCES', true,
   'Open (idempotently) a registration batch after the Owner confirmed the batch plan for files in 20-Inbox. '
   'Arguments: batch_id (uuid chosen by the caller), note (optional).'),
  ('source_candidate', 'tfai_tool_source_candidate', 'DENY_SOURCE_UPLOAD', NULL, NULL, false, 'IMPORT_SOURCES', true,
   'Record a candidate: an Inbox original and its server-side copy in 30-Processed. A candidate is a claim and '
   'cannot be used until the Owner runs the verifier. Arguments: batch_id, inbox_file_id, copy_file_id, name, '
   'media_type (text/csv, text/plain or application/pdf), kind (optional).');
UPDATE public.tfai_tool SET description = 'One source with its integrity, custody and exceptions; optionally its text.'
 WHERE name = 'source_get';

-- ---------------------------------------------------------------- 12. full export without the content store (§12)
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_full_export() RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  t record;
  v_text text;
  files jsonb := '{}'::jsonb;
  originals jsonb;
  v_sums text;
  v_label text := CASE WHEN public.tfai_company_quarantined(v_cid) THEN 'FULL EXPORT — QUARANTINED' ELSE 'FULL EXPORT' END;
  v_tables text[] := '{}';
BEGIN
  FOR t IN SELECT c.relname FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
            WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname LIKE 'tfai\_%' AND c.relrowsecurity
              AND c.relname NOT IN ('tfai_company', 'tfai_invitation')  -- company row and invitations: below, without token hashes
              AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id' AND NOT a.attisdropped)
              AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
                                AND NOT has_column_privilege(c.oid, a.attnum, 'SELECT'))
            ORDER BY c.relname LOOP
    EXECUTE format('SELECT coalesce(string_agg(x::text || E''\n'', '''' ORDER BY x::text), '''') FROM ('
                   'SELECT to_jsonb(r) || %s AS x FROM public.%I r WHERE r.company_id = $1) q',
                   CASE WHEN t.relname IN ('tfai_confirmation', 'tfai_skill_activation', 'tfai_template_activation')
                        THEN '''{"non_executable": true}''::jsonb' ELSE '''{}''::jsonb' END, t.relname)
      INTO v_text USING v_cid;
    files := files || jsonb_build_object('tables/' || t.relname || '.jsonl', v_text);
    v_tables := v_tables || t.relname::text;
  END LOOP;
  files := files || jsonb_build_object(
    'company.json', (SELECT jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name, 'workspace_state',
                       c.workspace_state, 'created_at', c.created_at)::text FROM public.tfai_company c WHERE c.id = v_cid),
    'members.json', public.tfai_tool_member_list('{}'::jsonb)::text);
  -- H-2 §12: the originals are listed by hash with their Drive copy; their bytes are not in this export
  -- (the evidence package with the bytes is written by the export writer, H-2 §8)
  SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', s.id, 'sha256', s.blob_sha256, 'size_bytes', s.size_bytes,
                                               'copy_file_id', b.copy_file_id, 'binding_no', b.binding_no)
                            ORDER BY s.blob_sha256, s.id), '[]')
    INTO originals FROM public.tfai_source_record s
    JOIN public.tfai_custody_state c ON c.company_id = s.company_id AND c.source_id = s.id
    JOIN public.tfai_custody_binding b ON b.company_id = s.company_id AND b.source_id = s.id
                                      AND b.binding_no = c.active_binding_no
   WHERE s.company_id = v_cid AND s.integrity_state = 'VERIFIED';
  files := files || jsonb_build_object('originals.json', originals::text);
  files := files || jsonb_build_object('README.md',
    '# ' || v_label || E'\n\nCompany: ' || v_cid || E'\nGenerated: ' || now() || E'\n\n'
    || E'- `tables/<table>.jsonl`: every row of this company, one JSON object per line.\n'
    || E'- `company.json`, `members.json`: the company and its memberships and invitations (no token hashes).\n'
    || E'- `originals.json`: every verified original by SHA-256 and size with its Google Drive copy (30-Processed); '
    || E'the bytes are not in this export (H-2 evidence package: export writer).\n'
    || E'- Confirmations and activations carry `non_executable: true`: they are history and authorize nothing.\n'
    || E'- Not included: password hashes, sessions, invitation token hashes, connections and other secrets.\n'
    || E'- Nothing was deleted; the export is not stored by the product.\n\nTables: ' || array_to_string(v_tables, ', ')
    || E'\n');
  SELECT string_agg(h || '  ' || n, E'\n' ORDER BY n) || E'\n' INTO v_sums FROM (
    SELECT public.tfai_sha256_text(value) h, key n FROM jsonb_each_text(files)
    UNION ALL SELECT o->>'sha256', 'drive/' || (o->>'copy_file_id') FROM jsonb_array_elements(originals) o) s;
  IF public.tfai_export_secret_found(files::text || v_sums) THEN
    RAISE EXCEPTION 'E-EXPORT-SECRET' USING ERRCODE = 'TFA01';  -- nothing leaves
  END IF;
  RETURN jsonb_build_object('label', v_label, 'company_id', v_cid, 'generated_at', now(), 'files', files,
                            'SHA256SUMS', v_sums, 'originals', originals, 'secret_scan', 'CLEAN');
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
