-- WP-02 increment A, K3 side: on-demand intake by the K4 agent (FSD 1.0 Part B FU-1, FU-2 and FU-25 (3); Annex B §2
-- and §3; INT-016, INT-018, SRC-007, SRC-009, YIN-006, OPS-001; decision TFAI-DEC-R1A-002).
--
--   public.tfai_agent_binding          the agent bound to a company (one ACTIVE binding per company; FU-1 step 3). The
--                                      company's roots stay in the R0 registry public.tfai_drive_root, which is the only
--                                      record of a root and its version (FU-1 "A root change increments its version")
--   public.tfai_drive_root_request     the user names a folder as the company's Inbox or Processed root; K4 reads the
--                                      folder and every current root live and reports them; K3 registers the root with
--                                      the R0 rules (tfai_op_root_register: unique, disjoint in both directions) or
--                                      refuses it. No command-line step (OPS-001)
--   public.tfai_intake_request, public.tfai_intake_item
--                                      FU-2 intake requests and their per-file progress (Annex B §3 table, rev 0.6 CX-09)
--   public.tfai_intake_receipt         one row per Inbox file revision the agent reported: REGISTERED, REJECTED or
--                                      DUPLICATE (FU-2 "Duplicate registration", "Outcome for the operator")
--   public.tfai_intake_report          what K4 reports beside registration: files in a common parent (UNASSIGNED,
--                                      SRC-009), several Processed copies of one file (FU-2 step 2), unanchored and
--                                      orphan native exports (FU-25 (3) N2, N4)
--   public.tfai_native_export_receipt  FU-25 (3) N3: the bytes K4 received from one export, recorded before reuse
--   public.tfai_native_source          FU-25 (3) N6: a Google Doc or Sheet version (file id, version) and its source
--   public.tfai_source_derived         the export artifacts of a native source version (method DRIVE_EXPORT)
--
--   public.tfai_agent_call             the signed agent entry for the intake tools (FU-1 check order 1-6 by
--                                      tfai_agent_check, then 7 E-AGENT-COMPANY and 8 E-ROOT-NOT-CURRENT); EXECUTE:
--                                      tfai_backup, the agent-channel login of K2 (WP-09a), which reaches nothing else
--   public.tfai_intake_wake            K2's wake-up of K4 (FU-2 step 1): the signed body, at most every five minutes,
--                                      at most three attempts; EXECUTE: tfai_backup
--   user tools                         intake_request, intake_status, intake_cancel, agent_bind, agent_unbind,
--                                      drive_root_request
--
-- Byte-identical files keep the R0 H-2 shape (receipt, custody binding ORIGINAL, observation) with verifier_kind
-- APPS_SCRIPT; a Google-native file is a NATIVE_EXPORT source whose evidence is its receipted export artifacts. Both
-- stay processing NEW (extraction pending; FU-3 extraction is WP-03). Executed by tfai_migrator; functions owned by
-- tfai_svc. Nothing here deletes a row. Schema head 10: a Worker built for head 10 has the intake tools.

-- ---------------------------------------------------------------------------- 1. R0 tables: the agent path and native sources
-- receipts name their verifier; a native registration has its own purpose
ALTER TABLE public.tfai_verification_receipt
  ADD COLUMN verifier_kind text NOT NULL DEFAULT 'WSL' CHECK (verifier_kind IN ('WSL', 'APPS_SCRIPT'));
ALTER TABLE public.tfai_verification_receipt DROP CONSTRAINT tfai_verification_receipt_purpose_check;
ALTER TABLE public.tfai_verification_receipt ADD CONSTRAINT tfai_verification_receipt_purpose_check
  CHECK (purpose IN ('ORIGINAL', 'RECOVERED', 'NATIVE_EXPORT'));
ALTER TABLE public.tfai_verification_receipt DROP CONSTRAINT tfai_verification_receipt_check1;
ALTER TABLE public.tfai_verification_receipt ADD CONSTRAINT tfai_verification_receipt_check1
  CHECK ((purpose IN ('ORIGINAL', 'NATIVE_EXPORT')) = (inbox IS NOT NULL));

-- FU-25 (3): the evidence class is set by K3, never by a caller, and never changes
ALTER TABLE public.tfai_source_record
  ADD COLUMN evidence_class text NOT NULL DEFAULT 'BYTE_IDENTICAL'
  CONSTRAINT tfai_source_evidence_class CHECK (evidence_class IN ('BYTE_IDENTICAL', 'NATIVE_EXPORT'));
-- one live source per Inbox file stays the H-2 rule; a native file has one source per version (tfai_native_source)
DROP INDEX public.tfai_source_inbox_live;
CREATE UNIQUE INDEX tfai_source_inbox_live ON public.tfai_source_record (company_id, inbox_file_id)
  WHERE integrity_state <> 'REJECTED' AND evidence_class = 'BYTE_IDENTICAL';

-- the custody binding of a native source: its primary artifact is the copy; the native file has no bytes to bind
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_kind_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_kind_check
  CHECK (kind IN ('ORIGINAL', 'RECOVERED', 'NATIVE_EXPORT'));
ALTER TABLE public.tfai_custody_binding DROP CONSTRAINT tfai_custody_binding_check;
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_check
  CHECK ((kind IN ('ORIGINAL', 'NATIVE_EXPORT')) = (binding_no = 1));
ALTER TABLE public.tfai_custody_binding ADD CONSTRAINT tfai_custody_binding_native
  CHECK (kind <> 'NATIVE_EXPORT' OR inbox_file_id IS NOT NULL);

-- the K4 web-app URL the wake-up is sent to (FU-2 step 1), reported by the agent itself
ALTER TABLE public.tfai_agent ADD COLUMN webapp_url text, ADD COLUMN webapp_url_at timestamptz;
ALTER TABLE public.tfai_agent ADD CONSTRAINT tfai_agent_webapp_url CHECK (webapp_url IS NULL OR (
  webapp_url ~ '^https://script\.google\.com/(a/[A-Za-z0-9.-]{1,100}/)?macros/s/[A-Za-z0-9_-]{10,200}/exec$'
  AND webapp_url_at IS NOT NULL));

INSERT INTO public.tfai_exception_subject (type) VALUES ('INTAKE_REQUEST');
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('file_id'), ('request_id'), ('related_source_id'), ('code'),
  ('revision');

-- ---------------------------------------------------------------------------- 2. tables
CREATE TABLE public.tfai_agent_binding (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,  -- BY DEFAULT: a restore loads the stored ids
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  agent_id uuid NOT NULL REFERENCES public.tfai_agent (id),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'REVOKED')),
  bound_by_id integer NOT NULL REFERENCES public.auth_user (id),
  bound_at timestamptz NOT NULL,
  revoked_at timestamptz,
  revoke_reason text CHECK (revoke_reason IS NULL OR revoke_reason IN ('UNBOUND', 'AGENT_REVOKED')),
  CHECK ((status = 'REVOKED') = (revoked_at IS NOT NULL AND revoke_reason IS NOT NULL))
);
CREATE UNIQUE INDEX tfai_agent_binding_active ON public.tfai_agent_binding (company_id) WHERE status = 'ACTIVE';
CREATE INDEX tfai_agent_binding_agent ON public.tfai_agent_binding (agent_id) WHERE status = 'ACTIVE';

CREATE TABLE public.tfai_drive_root_request (
  id uuid PRIMARY KEY,
  seq bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,  -- the order of requests (the clock may stand still)
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  role text NOT NULL CHECK (role IN ('INBOX', 'PROCESSED')),
  folder_id text NOT NULL CHECK (folder_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  state text NOT NULL CHECK (state IN ('PENDING', 'REGISTERED', 'REFUSED', 'SUPERSEDED')),
  requested_by_id integer NOT NULL REFERENCES public.auth_user (id),
  requested_at timestamptz NOT NULL,
  decided_at timestamptz,
  agent_id uuid,
  refusal_code text CHECK (refusal_code IS NULL OR refusal_code ~ '^E-[A-Z0-9-]{1,60}$'),
  root_id bigint REFERENCES public.tfai_drive_root (id),
  UNIQUE (company_id, id),
  CHECK ((state = 'PENDING') = (decided_at IS NULL)),
  CHECK ((state = 'REGISTERED') = (root_id IS NOT NULL)),
  CHECK ((state = 'REFUSED') = (refusal_code IS NOT NULL))
);
CREATE UNIQUE INDEX tfai_drive_root_request_pending ON public.tfai_drive_root_request (company_id, role)
  WHERE state = 'PENDING';

CREATE TABLE public.tfai_intake_request (
  id uuid PRIMARY KEY,
  seq bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,  -- the order of requests (the clock may stand still)
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  scope text NOT NULL CHECK (scope ~ '^(INBOX|INSTALLATION_UNASSIGNED|YEARLY:[0-9]{4})$'),
  scope_hash text NOT NULL CHECK (scope_hash = encode(sha256(convert_to(scope, 'UTF8')), 'hex')),
  mode text NOT NULL DEFAULT 'INCREMENTAL' CHECK (mode = 'INCREMENTAL'),
  entry_point text NOT NULL CHECK (entry_point IN ('AI_CHAT', 'PROCESS_INBOX', 'UPLOAD_AND_PROCESS', 'YEARLY_INTAKE')),
  state text NOT NULL CHECK (state IN ('REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL', 'DONE', 'FAILED', 'CANCELLED')),
  requested_by_id integer NOT NULL REFERENCES public.auth_user (id),
  requested_at timestamptz NOT NULL,
  wake_attempts smallint NOT NULL DEFAULT 0 CHECK (wake_attempts BETWEEN 0 AND 3),
  last_wake_at timestamptz,
  last_wake_result text CHECK (last_wake_result IS NULL OR last_wake_result IN ('PENDING', 'SENT', 'FAILED')),
  last_progress_at timestamptz,
  run_count integer NOT NULL DEFAULT 0 CHECK (run_count >= 0),
  files_seen integer NOT NULL DEFAULT 0 CHECK (files_seen >= 0),
  files_done integer NOT NULL DEFAULT 0 CHECK (files_done >= 0),
  files_failed integer NOT NULL DEFAULT 0 CHECK (files_failed >= 0),
  last_error text CHECK (last_error IS NULL OR last_error ~ '^E-[A-Z0-9-]{1,60}$'),
  closed_at timestamptz,
  UNIQUE (company_id, id),
  CHECK ((state IN ('DONE', 'FAILED', 'CANCELLED')) = (closed_at IS NOT NULL))
);
-- one open request per company and scope: a second click or AI call is coalesced into it (FU-2)
CREATE UNIQUE INDEX tfai_intake_request_open ON public.tfai_intake_request (company_id, scope_hash)
  WHERE state IN ('REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL');

CREATE TABLE public.tfai_intake_item (
  company_id uuid NOT NULL,
  request_id uuid NOT NULL,
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  revision text NOT NULL CHECK (revision ~ '^[A-Za-z0-9_:.-]{1,200}$'),
  name text NOT NULL DEFAULT '' CHECK (length(name) <= 255),
  kind text NOT NULL CHECK (kind IN ('FILE', 'NATIVE')),
  step text NOT NULL CHECK (step IN ('LISTED', 'COPIED', 'READ', 'REGISTERED', 'PARSED')),
  state text NOT NULL CHECK (state IN ('PENDING', 'DONE', 'FAILED', 'SKIPPED_REGISTERED')),
  error_code text CHECK (error_code IS NULL OR error_code ~ '^E-[A-Z0-9-]{1,60}$'),
  outcome text CHECK (outcome IS NULL OR outcome IN ('REGISTERED', 'REJECTED', 'DUPLICATE')),
  source_id uuid,
  attempts integer NOT NULL DEFAULT 1 CHECK (attempts >= 1),
  updated_at timestamptz NOT NULL,
  PRIMARY KEY (request_id, file_id, revision),
  FOREIGN KEY (company_id, request_id) REFERENCES public.tfai_intake_request (company_id, id),
  CHECK ((state = 'FAILED') = (error_code IS NOT NULL)),
  CHECK ((state = 'DONE') = (outcome IS NOT NULL))
);
CREATE INDEX tfai_intake_item_company ON public.tfai_intake_item (company_id, file_id, revision);

CREATE TABLE public.tfai_intake_receipt (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  request_id uuid,
  inbox_file_id text NOT NULL CHECK (inbox_file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  inbox_revision text NOT NULL CHECK (inbox_revision ~ '^[A-Za-z0-9_:.-]{1,200}$'),
  kind text NOT NULL CHECK (kind IN ('FILE', 'NATIVE')),
  outcome text NOT NULL CHECK (outcome IN ('REGISTERED', 'REJECTED', 'DUPLICATE')),
  reason text CHECK (reason IS NULL OR reason ~ '^E-[A-Z0-9-]{1,60}$'),
  source_id uuid,
  related_source_id uuid,
  sha256 text CHECK (sha256 IS NULL OR sha256 ~ '^[0-9a-f]{64}$'),
  md5 text CHECK (md5 IS NULL OR md5 ~ '^[0-9a-f]{32}$'),
  size_bytes bigint,
  copy_file_id text CHECK (copy_file_id IS NULL OR copy_file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  copy_revision text,
  verifier_kind text NOT NULL CHECK (verifier_kind = 'APPS_SCRIPT'),
  verifier_version text NOT NULL CHECK (verifier_version <> '' AND length(verifier_version) <= 64),
  agent_id uuid NOT NULL,
  recorded_at timestamptz NOT NULL,
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((outcome = 'REJECTED') = (reason IS NOT NULL)),
  CHECK (outcome <> 'REGISTERED' OR (source_id IS NOT NULL AND sha256 IS NOT NULL AND md5 IS NOT NULL
                                     AND size_bytes IS NOT NULL AND copy_file_id IS NOT NULL AND copy_revision IS NOT NULL)),
  CHECK (outcome <> 'DUPLICATE' OR (related_source_id IS NOT NULL AND sha256 IS NOT NULL))
);
-- a revision is registered (or found a duplicate) once; a rejection is recorded once per reason and may be followed by
-- a registration of the same revision once the cause is gone (permissions fixed)
CREATE UNIQUE INDEX tfai_intake_receipt_key ON public.tfai_intake_receipt (company_id, inbox_file_id, inbox_revision)
  WHERE outcome IN ('REGISTERED', 'DUPLICATE');
CREATE UNIQUE INDEX tfai_intake_receipt_rejected ON public.tfai_intake_receipt (company_id, inbox_file_id, inbox_revision,
  reason) WHERE outcome = 'REJECTED';

CREATE TABLE public.tfai_intake_report (
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  request_id uuid NOT NULL,
  code text NOT NULL CHECK (code IN ('UNASSIGNED', 'COPY_DUPLICATES', 'EXPORT_UNANCHORED', 'EXPORT_ORPHAN')),
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  name text NOT NULL DEFAULT '' CHECK (length(name) <= 255),
  detail jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(detail) = 'object'),
  exception_id uuid,
  reported_at timestamptz NOT NULL,
  agent_id uuid NOT NULL,
  UNIQUE (company_id, code, file_id),
  FOREIGN KEY (company_id, request_id) REFERENCES public.tfai_intake_request (company_id, id)
);

CREATE TABLE public.tfai_native_export_receipt (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  version bigint NOT NULL CHECK (version >= 1),
  kind text NOT NULL CHECK (kind IN ('PDF', 'DOCX', 'XLSX')),
  artifact_file_id text NOT NULL CHECK (artifact_file_id ~ '^[A-Za-z0-9_-]{1,200}$' AND artifact_file_id <> file_id),
  size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 10485760),
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  md5 text NOT NULL CHECK (md5 ~ '^[0-9a-f]{32}$'),
  agent_id uuid NOT NULL,
  request_id uuid,
  recorded_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, file_id, version, kind),
  UNIQUE (artifact_file_id)
);

CREATE TABLE public.tfai_native_source (
  company_id uuid NOT NULL,
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  version bigint NOT NULL CHECK (version >= 1),
  mime_type text NOT NULL CHECK (mime_type IN ('application/vnd.google-apps.document',
                                               'application/vnd.google-apps.spreadsheet')),
  modified_time text NOT NULL CHECK (modified_time <> '' AND length(modified_time) <= 40),
  name text NOT NULL,
  source_id uuid NOT NULL UNIQUE,
  registered_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, file_id, version),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id)
);

CREATE TABLE public.tfai_source_derived (
  company_id uuid NOT NULL,
  source_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('PDF', 'DOCX', 'XLSX')),
  method text NOT NULL CHECK (method = 'DRIVE_EXPORT'),
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  revision text NOT NULL CHECK (revision <> '' AND length(revision) <= 200),
  size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 10485760),
  sha256 text NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
  md5 text NOT NULL CHECK (md5 ~ '^[0-9a-f]{32}$'),
  recorded_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, source_id, kind),
  UNIQUE (file_id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id)
);

-- R1A2-REV-001: the verified call of the runtime login. tfai_api_authn and tfai_call_entry_take (definer functions)
-- record, per transaction, the connection a valid credential proved and the channel entry (APP web session or MCP
-- grant proof) that the call took; the privileged helpers of the tools check it (tfai_call_guard, tfai_call_kind)
CREATE TABLE public.tfai_call_verified (
  txid bigint PRIMARY KEY,
  user_id bigint NOT NULL,
  connection_id uuid NOT NULL,
  kind text CHECK (kind IN ('APP', 'MCP')),
  started_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX tfai_call_verified_created_at ON public.tfai_call_verified (created_at);
REVOKE ALL ON public.tfai_call_verified FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.tfai_call_verified TO tfai_svc;

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_call_verified', 'EPHEMERAL_CALL', 'per-call verified credential and channel of tfai_api_call, kept one hour'),
  ('tfai_agent_binding', 'REINIT',
   'exported as history; every binding REVOKED after restore with its agent (trigger tfai_agent_binding_cascade)'),
  ('tfai_drive_root_request', 'BUSINESS_HISTORY', NULL),
  ('tfai_intake_request', 'BUSINESS_HISTORY', NULL),
  ('tfai_intake_item', 'BUSINESS_HISTORY', NULL),
  ('tfai_intake_receipt', 'BUSINESS_HISTORY', NULL),
  ('tfai_intake_report', 'BUSINESS_HISTORY', NULL),
  ('tfai_native_export_receipt', 'BUSINESS_HISTORY', NULL),
  ('tfai_native_source', 'BUSINESS_HISTORY', NULL),
  ('tfai_source_derived', 'BUSINESS_HISTORY', NULL);

-- forced RLS: tenant tables; the definer functions (tfai_svc) read and write them; the runtime (tfai_app) has no grant
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_agent_binding', 'tfai_drive_root_request', 'tfai_intake_request', 'tfai_intake_item',
                           'tfai_intake_receipt', 'tfai_intake_report', 'tfai_native_export_receipt',
                           'tfai_native_source', 'tfai_source_derived'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
END
$do$;
GRANT SELECT, INSERT, UPDATE ON public.tfai_agent_binding, public.tfai_drive_root_request, public.tfai_intake_request,
  public.tfai_intake_item TO tfai_svc;
GRANT SELECT, INSERT ON public.tfai_intake_receipt, public.tfai_intake_report, public.tfai_native_export_receipt,
  public.tfai_native_source, public.tfai_source_derived, public.tfai_source_batch TO tfai_svc;
GRANT SELECT (evidence_class), INSERT (evidence_class) ON public.tfai_source_record TO tfai_svc;
GRANT UPDATE (webapp_url, webapp_url_at) ON public.tfai_agent TO tfai_svc;
-- FU-33 (b) step 6: the reset executor (tfai_bk.reset_execute, owner tfai_bk_owner) clears every company table; the
-- delete guards below skip only the company of the verified request that the executing transaction runs.
GRANT DELETE ON public.tfai_agent_binding, public.tfai_drive_root_request, public.tfai_intake_request,
  public.tfai_intake_item, public.tfai_intake_receipt, public.tfai_intake_report, public.tfai_native_export_receipt,
  public.tfai_native_source, public.tfai_source_derived TO tfai_bk_owner;

-- ---------------------------------------------------------------------------- 3. triggers (table owner)
-- receipts, reports, native receipts, native sources and derived streams are append-only (R0 §1.4 function)
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_h2_append_only() TO tfai_migrator;
RESET ROLE;
CREATE TRIGGER tfai_intake_receipt_append_only BEFORE UPDATE ON public.tfai_intake_receipt
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_intake_receipt_no_delete BEFORE DELETE ON public.tfai_intake_receipt
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_intake_report_append_only BEFORE UPDATE ON public.tfai_intake_report
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_intake_report_no_delete BEFORE DELETE ON public.tfai_intake_report
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_native_export_receipt_append_only BEFORE UPDATE ON public.tfai_native_export_receipt
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_native_export_receipt_no_delete BEFORE DELETE ON public.tfai_native_export_receipt
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_native_source_append_only BEFORE UPDATE ON public.tfai_native_source
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_native_source_no_delete BEFORE DELETE ON public.tfai_native_source
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_source_derived_append_only BEFORE UPDATE ON public.tfai_source_derived
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_source_derived_no_delete BEFORE DELETE ON public.tfai_source_derived
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the evidence class never changes after the insert
CREATE FUNCTION public.tfai_source_evidence_class_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.evidence_class IS DISTINCT FROM OLD.evidence_class THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- a binding row changes once, ACTIVE -> REVOKED, and nothing else of it changes; deletes are refused
CREATE FUNCTION public.tfai_agent_binding_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE' OR OLD.status <> 'ACTIVE' OR NEW.status <> 'REVOKED'
     OR ROW(NEW.id, NEW.company_id, NEW.agent_id, NEW.bound_by_id, NEW.bound_at)
        IS DISTINCT FROM ROW(OLD.id, OLD.company_id, OLD.agent_id, OLD.bound_by_id, OLD.bound_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- the decided fields of a root request are set once; an item that is DONE (or skipped as registered) stays so; a
-- closed intake request stays closed; nothing is deleted
CREATE FUNCTION public.tfai_intake_row_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  IF TG_TABLE_NAME = 'tfai_drive_root_request' THEN
    IF OLD.state <> 'PENDING' OR ROW(NEW.id, NEW.seq, NEW.company_id, NEW.role, NEW.folder_id, NEW.requested_by_id, NEW.requested_at)
       IS DISTINCT FROM ROW(OLD.id, OLD.seq, OLD.company_id, OLD.role, OLD.folder_id, OLD.requested_by_id, OLD.requested_at) THEN
      RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
    END IF;
  ELSIF TG_TABLE_NAME = 'tfai_intake_request' THEN
    IF OLD.closed_at IS NOT NULL OR ROW(NEW.id, NEW.seq, NEW.company_id, NEW.scope, NEW.scope_hash, NEW.mode, NEW.entry_point,
                                        NEW.requested_by_id, NEW.requested_at)
       IS DISTINCT FROM ROW(OLD.id, OLD.seq, OLD.company_id, OLD.scope, OLD.scope_hash, OLD.mode, OLD.entry_point,
                            OLD.requested_by_id, OLD.requested_at) THEN
      RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
    END IF;
  ELSE  -- tfai_intake_item
    IF OLD.state IN ('DONE', 'SKIPPED_REGISTERED')
       OR ROW(NEW.company_id, NEW.request_id, NEW.file_id, NEW.revision, NEW.kind)
          IS DISTINCT FROM ROW(OLD.company_id, OLD.request_id, OLD.file_id, OLD.revision, OLD.kind) THEN
      RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  RETURN NEW;
END
$fn$;

-- an exception about an intake request names a request of its company
CREATE FUNCTION public.tfai_exception_intake_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type = 'INTAKE_REQUEST' AND NOT EXISTS (
       SELECT 1 FROM public.tfai_intake_request r WHERE r.company_id = NEW.company_id AND r.id = NEW.subject_id) THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- "Revoke agent revokes the agent and every binding" (FU-1 step 3): Operator revocation and the restore's
-- reinitialization (BDR §9) both set the agent REVOKED; its bindings follow and their open intake requests end FAILED
CREATE FUNCTION public.tfai_agent_binding_cascade() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_now timestamptz := public.tfai_clock();
BEGIN
  IF NEW.status = 'REVOKED' AND OLD.status IS DISTINCT FROM 'REVOKED' THEN
    UPDATE public.tfai_intake_request r SET state = 'FAILED', closed_at = v_now, last_error = 'E-AGENT-REVOKED'
     WHERE r.state IN ('REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL')
       AND r.company_id IN (SELECT b.company_id FROM public.tfai_agent_binding b
                             WHERE b.agent_id = NEW.id AND b.status = 'ACTIVE');
    UPDATE public.tfai_agent_binding SET status = 'REVOKED', revoked_at = v_now, revoke_reason = 'AGENT_REVOKED'
     WHERE agent_id = NEW.id AND status = 'ACTIVE';
  END IF;
  RETURN NULL;
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_source_evidence_class_guard(), public.tfai_agent_binding_guard(),
  public.tfai_intake_row_guard(), public.tfai_exception_intake_subject(), public.tfai_agent_binding_cascade() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_source_evidence_class_guard(), public.tfai_agent_binding_guard(),
  public.tfai_intake_row_guard(), public.tfai_exception_intake_subject(), public.tfai_agent_binding_cascade()
  TO tfai_migrator;
RESET ROLE;

CREATE TRIGGER tfai_source_evidence_class_guard BEFORE UPDATE ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_evidence_class_guard();
CREATE TRIGGER tfai_agent_binding_guard BEFORE UPDATE ON public.tfai_agent_binding
  FOR EACH ROW EXECUTE FUNCTION public.tfai_agent_binding_guard();
CREATE TRIGGER tfai_agent_binding_no_delete BEFORE DELETE ON public.tfai_agent_binding
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_agent_binding_guard();
CREATE TRIGGER tfai_drive_root_request_guard BEFORE UPDATE ON public.tfai_drive_root_request
  FOR EACH ROW EXECUTE FUNCTION public.tfai_intake_row_guard();
CREATE TRIGGER tfai_drive_root_request_no_delete BEFORE DELETE ON public.tfai_drive_root_request
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_intake_row_guard();
CREATE TRIGGER tfai_intake_request_guard BEFORE UPDATE ON public.tfai_intake_request
  FOR EACH ROW EXECUTE FUNCTION public.tfai_intake_row_guard();
CREATE TRIGGER tfai_intake_request_no_delete BEFORE DELETE ON public.tfai_intake_request
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_intake_row_guard();
CREATE TRIGGER tfai_intake_item_guard BEFORE UPDATE ON public.tfai_intake_item
  FOR EACH ROW EXECUTE FUNCTION public.tfai_intake_row_guard();
CREATE TRIGGER tfai_intake_item_no_delete BEFORE DELETE ON public.tfai_intake_item
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_intake_row_guard();
CREATE TRIGGER tfai_exception_intake_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_intake_subject();
CREATE TRIGGER tfai_agent_binding_cascade AFTER UPDATE OF status ON public.tfai_agent
  FOR EACH ROW EXECUTE FUNCTION public.tfai_agent_binding_cascade();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_source_evidence_class_guard(), public.tfai_agent_binding_guard(),
  public.tfai_intake_row_guard(), public.tfai_exception_intake_subject(), public.tfai_agent_binding_cascade(),
  public.tfai_h2_append_only() FROM tfai_migrator;

-- ---------------------------------------------------------------------------- 3b. compliance: the agent intake path
-- The K4 agent reads Inbox originals and writes Processed copies with the Owner's Google account through Apps Script, and
-- sends metadata and hashes to K3. That is a Google access path of its own (H-2 §11.2): AGENT_INTAKE, decided by the
-- Owner like every other path (tfai_compliance_decide; undecided until then, so agent registration is refused with
-- E-COMPLIANCE-UNDECIDED). The custody gate takes the signed agent channel in place of the Operator operation: a custody
-- row inserted in a session of the tfai_backup login was written by tfai_agent_call after the FU-1 check (that login
-- executes nothing else that writes custody rows).
CREATE OR REPLACE FUNCTION public.tfai_compliance_paths() RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ARRAY['AI_DRIVE_CONNECTOR', 'OPERATOR_COPY', 'VERIFIER', 'EXPORT_WRITER', 'DATABASE_RETENTION',
               'INDEPENDENT_BACKUP', 'DISCONNECTION_HANDLING', 'AGENT_INTAKE']
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_gate_compliance() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(to_jsonb(NEW)->>'company_id');
BEGIN
  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_custody_binding', 'tfai_drive_root')
     AND session_user = 'tfai_backup' THEN
    IF TG_TABLE_NAME = 'tfai_drive_root' AND to_jsonb(NEW)->>'role' NOT IN ('INBOX', 'PROCESSED') THEN
      RAISE EXCEPTION 'E-COMPLIANCE-UNBOUND' USING ERRCODE = 'TFA01';  -- the agent never registers an export root
    END IF;
    PERFORM public.tfai_compliance_require('AGENT_INTAKE', v_cid);  -- WP-02: the signed agent channel
    RETURN NEW;
  END IF;
  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_sweep_run', 'tfai_custody_binding',
                       'tfai_export_readback', 'tfai_export_destination', 'tfai_export_entry', 'tfai_drive_root') THEN
    PERFORM public.tfai_compliance_require('VERIFIER', v_cid);  -- the read-only client reads every chain
    PERFORM public.tfai_op_operation_require('VERIFIER', v_cid);
  END IF;
  IF TG_TABLE_NAME IN ('tfai_export_destination', 'tfai_export_entry', 'tfai_export_readback')
     OR (TG_TABLE_NAME = 'tfai_drive_root' AND to_jsonb(NEW)->>'role' = 'EXPORTS') THEN
    PERFORM public.tfai_compliance_require('EXPORT_WRITER', v_cid);
    PERFORM public.tfai_op_operation_require('EXPORT_WRITER', v_cid);
  END IF;
  IF TG_TABLE_NAME = 'tfai_backup_attestation' THEN
    PERFORM public.tfai_compliance_require('INDEPENDENT_BACKUP', v_cid);
  END IF;
  RETURN NEW;
END
$fn$;

-- ---------------------------------------------------------------------------- 3c. the verified call (R1A2-REV-001)
-- tfai_api_authn (H-1) records the connection a valid credential proved in this transaction; the APP or MCP channel
-- of the call is kept when the same connection took its entry (tfai_call_entry_take) in the same transaction
CREATE OR REPLACE FUNCTION public.tfai_api_authn(p_cred jsonb) RETURNS bigint
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint;
BEGIN
  IF jsonb_typeof(p_cred) <> 'object'
     OR coalesce(p_cred->>'connection_id', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
     OR coalesce(p_cred->>'user_id', '') !~ '^[1-9][0-9]{0,17}$' THEN
    RETURN NULL;
  END IF;
  SELECT c.user_id INTO v_uid
    FROM public.tfai_connection c JOIN public.auth_user u ON u.id = c.user_id
   WHERE c.id = (p_cred->>'connection_id')::uuid AND c.user_id = (p_cred->>'user_id')::bigint
     AND c.revoked_at IS NULL AND u.is_active;
  IF v_uid IS NOT NULL THEN
    DELETE FROM public.tfai_call_verified WHERE created_at < clock_timestamp() - interval '1 hour';
    INSERT INTO public.tfai_call_verified AS t (txid, user_id, connection_id, kind, started_at)
    VALUES (txid_current(), v_uid, (p_cred->>'connection_id')::uuid, NULL, transaction_timestamp())
    ON CONFLICT (txid) DO UPDATE
      SET kind = CASE WHEN t.user_id = EXCLUDED.user_id AND t.connection_id = EXCLUDED.connection_id
                           AND t.started_at = EXCLUDED.started_at THEN t.kind END,
          user_id = EXCLUDED.user_id, connection_id = EXCLUDED.connection_id, started_at = EXCLUDED.started_at,
          created_at = clock_timestamp();
  END IF;
  RETURN v_uid;
END
$fn$;

-- R23 entry handshake, unchanged, and the channel of the entry it took is recorded for the transaction
CREATE OR REPLACE FUNCTION public.tfai_call_entry_take(p_tool text, p_cred jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e public.tfai_call_entry;
BEGIN
  DELETE FROM public.tfai_call_entry WHERE txid = txid_current() RETURNING * INTO e;
  IF e.txid IS NULL THEN RETURN NULL; END IF;
  IF e.tool IS DISTINCT FROM p_tool OR e.user_id::text IS DISTINCT FROM p_cred->>'user_id'
     OR e.connection_id IS DISTINCT FROM public.tfai_uuid(p_cred->>'connection_id') THEN
    RETURN jsonb_build_object('code', 'E-CHANNEL');
  END IF;
  INSERT INTO public.tfai_call_verified AS t (txid, user_id, connection_id, kind, started_at)
  VALUES (e.txid, e.user_id, e.connection_id, e.kind, transaction_timestamp())
  ON CONFLICT (txid) DO UPDATE
    SET user_id = EXCLUDED.user_id, connection_id = EXCLUDED.connection_id, kind = EXCLUDED.kind,
        started_at = EXCLUDED.started_at, created_at = clock_timestamp();
  RETURN to_jsonb(e);
END
$fn$;

-- the guard of every privileged helper the runtime login can execute: on a tfai_app session the helper runs only
-- inside a call whose credential was verified in this transaction, for that call's user and its context company
-- (tfai_ctx_company_id: an ACTIVE membership, never a drill company). Other sessions (the Operator, the agent
-- channel) do not run the runtime's tools and are not affected.
CREATE FUNCTION public.tfai_call_guard(p_company uuid, p_user bigint) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v public.tfai_call_verified;
BEGIN
  IF session_user IS DISTINCT FROM 'tfai_app' THEN RETURN; END IF;
  SELECT * INTO v FROM public.tfai_call_verified
   WHERE txid = txid_current() AND started_at = transaction_timestamp();
  IF NOT FOUND OR v.user_id IS DISTINCT FROM public.tfai_ctx_user_id()
     OR (p_user IS NOT NULL AND p_user IS DISTINCT FROM v.user_id)
     OR (p_company IS NOT NULL AND p_company IS DISTINCT FROM public.tfai_ctx_company_id()) THEN
    RAISE EXCEPTION 'E-CALL-CONTEXT' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- the channel entry of the verified call (APP: the user's web session; MCP: an AI host), NULL without one
CREATE FUNCTION public.tfai_call_kind() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT v.kind FROM public.tfai_call_verified v
   WHERE session_user = 'tfai_app' AND v.txid = txid_current() AND v.started_at = transaction_timestamp()
$fn$;

-- R1A2-REV-008: the data-class gate of the agent path, before anything about a file is kept. While the instance is
-- not REAL, an ordinary company takes no source, no receipt of any kind, no export artifact and no file name; its
-- request keeps only its state and counts, and its items and reports only the opaque file id, revision and code.
CREATE FUNCTION public.tfai_intake_gated(p_company uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (SELECT data_class FROM public.tfai_instance WHERE id = 1) IS DISTINCT FROM 'REAL'
         AND NOT coalesce(public.tfai_company_is_drill(p_company), false)
$fn$;

-- ---------------------------------------------------------------------------- 4. helpers
-- FU-25 (1) formats received as files (Google-native Docs and Sheets take the N1-N6 path)
CREATE FUNCTION public.tfai_intake_media_ok(p_mime text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_mime, '') IN (
    'application/pdf', 'image/jpeg', 'image/png', 'text/csv', 'text/plain', 'text/html', 'message/rfc822',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword',
    'application/vnd.ms-word.document.macroEnabled.12')
$fn$;

CREATE FUNCTION public.tfai_intake_native_mime(p_mime text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_mime, '') LIKE 'application/vnd.google-apps.%'
$fn$;

-- One file of an agent receipt (FU-2 steps 1-4): M1 = M2, not trashed, one parent outside a shared drive, an accepted
-- type, bytes read = size, Drive's checksum equal. Returns '' or the reason (the R0 rule with the FU-25 formats).
CREATE FUNCTION public.tfai_intake_file_reason(f jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m1 jsonb := f->'m1';
BEGIN
  IF m1 IS DISTINCT FROM f->'m2' THEN RETURN 'E-VERIFY-UNSTABLE'; END IF;
  IF coalesce(m1->>'trashed', '') <> 'false' THEN RETURN 'E-VERIFY-TRASHED'; END IF;
  IF coalesce(m1->>'parent_count', '') <> '1' OR coalesce(m1->>'shared_drive', '') <> 'false' THEN
    RETURN 'E-VERIFY-CHAIN';
  END IF;
  IF public.tfai_intake_native_mime(m1->>'mime_type') THEN RETURN 'E-NATIVE-PATH'; END IF;
  IF NOT public.tfai_intake_media_ok(m1->>'mime_type') THEN RETURN 'E-VERIFY-TYPE'; END IF;
  IF coalesce(m1->>'head_revision', '') !~ '^[A-Za-z0-9_:.-]{1,200}$' OR coalesce(m1->>'size', '') !~ '^[0-9]{1,12}$' THEN
    RETURN 'E-VERIFY-METADATA';
  END IF;
  IF (m1->>'size')::bigint > 20971520 THEN RETURN 'E-FMT-SIZE'; END IF;
  IF (f->>'bytes_read')::bigint <> (m1->>'size')::bigint THEN RETURN 'E-VERIFY-PARTIAL-READ'; END IF;
  IF (m1->>'md5') IS NOT NULL AND lower(m1->>'md5') <> f->>'md5' THEN RETURN 'E-VERIFY-CHECKSUM'; END IF;
  RETURN '';
END
$fn$;

-- the single user of the company (OD-058/OR-13: one user, role OWNER), in whose name agent registrations are recorded
CREATE FUNCTION public.tfai_intake_owner(p_company uuid) RETURNS integer
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT m.user_id FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id AND u.is_active
   WHERE m.company_id = p_company AND m.status = 'ACTIVE' AND m.role = 'OWNER'
   ORDER BY m.id LIMIT 1
$fn$;

-- FU-1 races: the agent's authority under the shared agent lock (revocation takes it exclusively), then the ACTIVE
-- binding of the company FOR SHARE (unbinding takes it FOR UPDATE). Check order 6 (again, under the lock) and 7.
CREATE FUNCTION public.tfai_intake_bound(p_agent uuid, p_company uuid) RETURNS bigint
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id bigint; v_block text;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:' || coalesce(p_agent::text, ''), 0));
  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent a WHERE a.id = p_agent AND a.status = 'ACTIVE') THEN
    RAISE EXCEPTION 'E-AGENT-REVOKED' USING ERRCODE = 'TFA01';
  END IF;
  SELECT b.id INTO v_id FROM public.tfai_agent_binding b
   WHERE b.agent_id = p_agent AND b.company_id = p_company AND b.status = 'ACTIVE' FOR SHARE;
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'E-AGENT-COMPANY' USING ERRCODE = 'TFA01';
  END IF;
  -- the Owner's compliance decision on the agent path (shared compliance lock), before any intake write, so that a
  -- refusal leaves a root request pending; then the company row as every runtime writer takes it
  PERFORM public.tfai_compliance_require('AGENT_INTAKE', p_company);
  PERFORM 1 FROM public.tfai_company c WHERE c.id = p_company FOR KEY SHARE;
  v_block := public.tfai_company_write_block(p_company);
  IF v_block IS NOT NULL THEN
    RAISE EXCEPTION '%', v_block USING ERRCODE = 'TFA01';
  END IF;
  RETURN v_id;
END
$fn$;

-- the company's current root of a role, read FOR SHARE (a root change waits for, or is seen by, this registration)
CREATE FUNCTION public.tfai_intake_root(p_company uuid, p_role text) RETURNS public.tfai_drive_root
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_drive_root;
BEGIN
  SELECT * INTO r FROM public.tfai_drive_root d
   WHERE d.company_id = p_company AND d.role = p_role AND d.valid_to IS NULL FOR SHARE;
  RETURN r;
END
$fn$;

-- Check order 8 (E-ROOT-NOT-CURRENT): the Inbox and the Processed root versions a receipt names are both current.
CREATE FUNCTION public.tfai_intake_roots_current(p_company uuid, p_versions jsonb) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE i public.tfai_drive_root; o public.tfai_drive_root;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(public.tfai_root_lock_key());  -- a root registration waits for, or precedes, this
  i := public.tfai_intake_root(p_company, 'INBOX');
  o := public.tfai_intake_root(p_company, 'PROCESSED');
  IF jsonb_typeof(p_versions) IS DISTINCT FROM 'object'
     OR (SELECT count(*) FROM jsonb_object_keys(p_versions)) <> 2
     OR i.id IS NULL OR o.id IS NULL
     OR (p_versions->>'INBOX') IS DISTINCT FROM i.root_version::text
     OR (p_versions->>'PROCESSED') IS DISTINCT FROM o.root_version::text THEN
    RAISE EXCEPTION 'E-ROOT-NOT-CURRENT' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- Where a chain leads: '' (this company's current root of p_role), 'E-AGENT-COMPANY' (a root of another company),
-- 'E-VERIFY-CHAIN' (no root, two roots, or the company's root of the other role)
CREATE FUNCTION public.tfai_intake_chain_reason(p_company uuid, p_role text, p_chain jsonb) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE ids text[]; n int; r public.tfai_drive_root;
BEGIN
  BEGIN
    ids := public.tfai_drive_id_array(p_chain);
  EXCEPTION WHEN SQLSTATE 'TFA01' THEN
    RETURN 'E-VERIFY-CHAIN';
  END;
  SELECT count(*) INTO n FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND d.folder_id = ANY (ids);
  IF n <> 1 THEN RETURN 'E-VERIFY-CHAIN'; END IF;
  SELECT * INTO r FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND d.folder_id = ANY (ids);
  IF r.company_id <> p_company THEN RETURN 'E-AGENT-COMPANY'; END IF;
  IF r.role <> p_role THEN RETURN 'E-VERIFY-CHAIN'; END IF;
  RETURN '';
END
$fn$;

-- the request a call names: of this company and open (a cancelled or closed request takes no more work)
CREATE FUNCTION public.tfai_intake_open_request(p_company uuid, p_request text) RETURNS public.tfai_intake_request
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_intake_request;
BEGIN
  SELECT * INTO r FROM public.tfai_intake_request
   WHERE company_id = p_company AND id = public.tfai_uuid(p_request) FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-INTAKE-REQUEST' USING ERRCODE = 'TFA01';
  END IF;
  IF r.closed_at IS NOT NULL THEN
    RAISE EXCEPTION 'E-INTAKE-CLOSED' USING ERRCODE = 'TFA01';
  END IF;
  RETURN r;
END
$fn$;

-- counters of a request from its items
CREATE FUNCTION public.tfai_intake_count(p_request uuid) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  UPDATE public.tfai_intake_request r
     SET files_seen = c.seen, files_done = c.done, files_failed = c.failed, last_progress_at = public.tfai_clock(),
         wake_attempts = 0
    FROM (SELECT count(*) AS seen, count(*) FILTER (WHERE state IN ('DONE', 'SKIPPED_REGISTERED')) AS done,
                 count(*) FILTER (WHERE state = 'FAILED') AS failed
            FROM public.tfai_intake_item WHERE request_id = p_request) c
   WHERE r.id = p_request
$fn$;

-- one item's end: DONE with the registration outcome, or FAILED with the code (the item row is created if K4 did not
-- list the file first)
CREATE FUNCTION public.tfai_intake_item_end(p_company uuid, p_request uuid, p_file text, p_rev text, p_kind text,
                                            p_name text, p_outcome text, p_code text, p_source uuid) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_state text := CASE WHEN p_outcome IS NOT NULL THEN 'DONE' ELSE 'FAILED' END;
BEGIN
  IF p_request IS NULL THEN RETURN; END IF;
  INSERT INTO public.tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, error_code,
                                       outcome, source_id, updated_at)
  VALUES (p_company, p_request, p_file, p_rev, left(coalesce(p_name, ''), 255), p_kind,
          CASE WHEN v_state = 'DONE' THEN 'REGISTERED' ELSE 'READ' END, v_state,
          CASE WHEN v_state = 'FAILED' THEN p_code END, p_outcome, p_source, public.tfai_clock())
  ON CONFLICT (request_id, file_id, revision) DO UPDATE
     SET step = CASE WHEN v_state = 'DONE' THEN 'REGISTERED' ELSE tfai_intake_item.step END,
         state = v_state, error_code = CASE WHEN v_state = 'FAILED' THEN p_code END, outcome = p_outcome,
         source_id = p_source, attempts = tfai_intake_item.attempts + 1, updated_at = public.tfai_clock()
   WHERE tfai_intake_item.state NOT IN ('DONE', 'SKIPPED_REGISTERED');
  PERFORM public.tfai_intake_count(p_request);
END
$fn$;

-- a targeted item for the user (FU-2 "Outcome for the operator"): one open exception per subject and code
CREATE FUNCTION public.tfai_intake_raise(p_company uuid, p_code text, p_risk text, p_subject_type text, p_subject uuid,
                                         p_refs jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id uuid;
BEGIN
  SELECT e.id INTO v_id FROM public.tfai_exception e
   WHERE e.company_id = p_company AND e.subject_type = p_subject_type AND e.subject_id = p_subject AND e.code = p_code
     AND e.status = 'OPEN' AND e.evidence_refs = coalesce(p_refs, '{}'::jsonb);
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), p_company, p_code, p_risk, p_subject_type, p_subject, coalesce(p_refs, '{}'::jsonb),
          'SYSTEM', NULL, 'OPEN', now(), '', '')
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, NULL, 'SYSTEM', 'EXCEPTION_RAISED', 'exception:' || v_id,
          jsonb_build_object('code', p_code, 'risk', p_risk, 'origin', 'INTAKE',
                             'subject', lower(p_subject_type) || ':' || p_subject));
  RETURN v_id;
END
$fn$;

-- the intake batch of a request (R0 §4.1: every candidate belongs to a batch); the request id is the batch id
CREATE FUNCTION public.tfai_intake_batch(p_company uuid, p_request uuid, p_owner integer) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_batch uuid := coalesce(p_request, gen_random_uuid());
BEGIN
  INSERT INTO public.tfai_source_batch (company_id, id, opened_by_id, note)
  VALUES (p_company, v_batch, p_owner, 'intake request ' || coalesce(p_request::text, '(none)'))
  ON CONFLICT DO NOTHING;
  RETURN v_batch;
END
$fn$;

-- R0 identity (§4.2) of a new verified source among the company's verified sources: the earliest source with the same
-- bytes, else the latest with the same file name
CREATE FUNCTION public.tfai_intake_identity(p_company uuid, p_sha text, p_name text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-identity:' || p_company, 0));
  SELECT id INTO v FROM public.tfai_source_record
   WHERE company_id = p_company AND integrity_state = 'VERIFIED' AND blob_sha256 = p_sha ORDER BY uploaded_at, id LIMIT 1;
  IF v IS NOT NULL THEN
    RETURN jsonb_build_object('identity', 'EXACT_DUPLICATE', 'related', v);
  END IF;
  SELECT id INTO v FROM public.tfai_source_record
   WHERE company_id = p_company AND integrity_state = 'VERIFIED' AND original_filename = p_name
   ORDER BY uploaded_at DESC, id DESC LIMIT 1;
  RETURN jsonb_build_object('identity', CASE WHEN v IS NULL THEN 'UNIQUE' ELSE 'CHANGED' END, 'related', v);
END
$fn$;

-- a JSON number that is a whole number in a range
CREATE FUNCTION public.tfai_intake_int(p jsonb, p_min bigint, p_max bigint) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'number' THEN RETURN false; END IF;
  RETURN (p::text) ~ '^[0-9]{1,15}$' AND (p::text)::bigint BETWEEN p_min AND p_max;
END
$fn$;

-- ---------------------------------------------------------------------------- 5. agent tools
-- The argument shapes of the intake tools (strict: no other key; nested receipts are checked by the tools, E-VERIFY-*).
-- "evidence_class" and "method" are accepted here only so that the tools can refuse them by name (E-METHOD-NOT-CALLER).
CREATE FUNCTION public.tfai_intake_args_ok(p_method text, p_body text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE b jsonb; v_allowed text[]; v_required text[];
BEGIN
  IF p_body IS NULL THEN RETURN false; END IF;
  BEGIN
    b := p_body::jsonb;
  EXCEPTION WHEN invalid_text_representation OR untranslatable_character OR character_not_in_repertoire THEN
    RETURN false;
  END;
  IF jsonb_typeof(b) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_allowed := CASE p_method
    WHEN 'agent_roots' THEN ARRAY['webapp_url', 'report']
    WHEN 'agent_run_requests' THEN ARRAY[]::text[]
    WHEN 'agent_intake_progress' THEN ARRAY['company_id', 'request_id', 'items', 'run_state']
    WHEN 'agent_source_register' THEN ARRAY['company_id', 'request_id', 'receipt_id', 'name', 'verifier_version',
      'release_digest', 'm1_at', 'm2_at', 'root_versions', 'inbox', 'copy', 'reject_reason', 'evidence_class', 'method']
    WHEN 'agent_native_export_record' THEN ARRAY['company_id', 'request_id', 'file_id', 'version', 'kind', 'native',
      'artifact', 'evidence_class', 'method']
    WHEN 'agent_native_source_register' THEN ARRAY['company_id', 'request_id', 'receipt_id', 'verifier_version',
      'release_digest', 'n1_at', 'n4_at', 'root_versions', 'native', 'artifacts', 'reject_reason', 'evidence_class',
      'method']
    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id', 'name', 'detail'] END;
  v_required := CASE p_method
    WHEN 'agent_intake_progress' THEN ARRAY['company_id', 'request_id']
    WHEN 'agent_source_register' THEN ARRAY['company_id', 'receipt_id', 'verifier_version']
    WHEN 'agent_native_export_record' THEN ARRAY['company_id', 'file_id', 'version', 'native']
    WHEN 'agent_native_source_register' THEN ARRAY['company_id', 'receipt_id', 'verifier_version', 'native']
    WHEN 'agent_report_exception' THEN ARRAY['company_id', 'request_id', 'code', 'file_id']
    ELSE ARRAY[]::text[] END;
  IF v_allowed IS NULL OR EXISTS (SELECT 1 FROM jsonb_object_keys(b) k WHERE k <> ALL (v_allowed))
     OR EXISTS (SELECT 1 FROM unnest(v_required) k WHERE NOT b ? k) THEN
    RETURN false;
  END IF;
  IF b ? 'request_id' AND jsonb_typeof(b -> 'request_id') <> 'null'
     AND NOT coalesce((b ->> 'request_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false) THEN
    RETURN false;
  END IF;
  IF p_method = 'agent_roots' THEN
    RETURN (NOT b ? 'webapp_url' OR jsonb_typeof(b -> 'webapp_url') = 'string')
       AND (NOT b ? 'report' OR jsonb_typeof(b -> 'report') = 'object');
  ELSIF p_method = 'agent_intake_progress' THEN
    RETURN (NOT b ? 'items' OR (jsonb_typeof(b -> 'items') = 'array' AND jsonb_array_length(b -> 'items') <= 500))
       AND (NOT b ? 'run_state' OR coalesce(b ->> 'run_state', '') IN ('RUNNING', 'PARTIAL', 'DONE'));
  ELSIF p_method IN ('agent_source_register', 'agent_native_source_register') THEN
    RETURN coalesce((b ->> 'receipt_id') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false)
       AND jsonb_typeof(b -> 'verifier_version') = 'string';
  ELSIF p_method = 'agent_native_export_record' THEN
    -- without "artifact": the N2 lookup of the receipts of (file id, version); "kind" then optional
    RETURN jsonb_typeof(b -> 'file_id') = 'string' AND jsonb_typeof(b -> 'native') = 'object'
       AND (NOT b ? 'kind' OR jsonb_typeof(b -> 'kind') = 'string')
       AND (NOT b ? 'artifact' OR (jsonb_typeof(b -> 'artifact') = 'object' AND b ? 'kind'));
  ELSIF p_method = 'agent_report_exception' THEN
    RETURN jsonb_typeof(b -> 'code') = 'string' AND jsonb_typeof(b -> 'file_id') = 'string'
       AND (NOT b ? 'name' OR jsonb_typeof(b -> 'name') = 'string')
       AND (NOT b ? 'detail' OR jsonb_typeof(b -> 'detail') = 'object');
  END IF;
  RETURN true;
END
$fn$;

-- agent_roots (installation scope). Without "report": the agent's ACTIVE bindings with each company's current roots and
-- pending root requests, every current root of the installation (the inventory K4 reads live for a registration, R0
-- §2.2), and the common parents (SRC-009: a folder that is the parent of the Inbox roots of two or more companies).
-- "webapp_url" records the K4 web-app URL for the wake-up (FU-2 step 1). With "report": K4's live reading of a requested
-- folder and of every current root; K3 registers the root with the R0 rules or refuses the request.
CREATE FUNCTION public.tfai_agent_roots(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  rep jsonb := b -> 'report';
  v_cid uuid;
  q public.tfai_drive_root_request;
  f jsonb;
  v_res jsonb;
  v_code text;
BEGIN
  IF b ? 'webapp_url' THEN
    IF (b ->> 'webapp_url') !~ '^https://script\.google\.com/(a/[A-Za-z0-9.-]{1,100}/)?macros/s/[A-Za-z0-9_-]{10,200}/exec$' THEN
      RAISE EXCEPTION 'E-AGENT-WEBAPP-URL' USING ERRCODE = 'TFA01';
    END IF;
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:' || p_agent::text, 0));
    UPDATE public.tfai_agent SET webapp_url = b ->> 'webapp_url', webapp_url_at = public.tfai_clock()
     WHERE id = p_agent AND status = 'ACTIVE' AND webapp_url IS DISTINCT FROM b ->> 'webapp_url';
  END IF;
  IF rep IS NOT NULL THEN
    v_cid := public.tfai_uuid(rep ->> 'company_id');
    PERFORM public.tfai_intake_bound(p_agent, v_cid);
    SELECT * INTO q FROM public.tfai_drive_root_request
     WHERE company_id = v_cid AND id = public.tfai_uuid(rep ->> 'request_id') FOR UPDATE;
    IF NOT FOUND OR q.state <> 'PENDING' THEN
      RAISE EXCEPTION 'E-ROOT-REQUEST' USING ERRCODE = 'TFA01';
    END IF;
    f := rep -> 'folder';
    IF jsonb_typeof(f) IS DISTINCT FROM 'object' OR jsonb_typeof(rep -> 'current_chains') IS DISTINCT FROM 'object' THEN
      RAISE EXCEPTION 'E-ROOT-INPUT' USING ERRCODE = 'TFA01';
    END IF;
    IF coalesce(f ->> 'status', 'OK') <> 'OK' THEN
      v_code := 'E-ROOT-UNREADABLE';
    ELSE
      BEGIN
        v_res := public.tfai_op_root_register(jsonb_build_object(
          'company_id', v_cid, 'role', q.role, 'folder_id', q.folder_id, 'chain', f -> 'chain',
          'registered_by', 'agent:' || p_agent || ' root request ' || q.id,
          'mime_type', f -> 'mime_type', 'trashed', f -> 'trashed', 'shared_drive', f -> 'shared_drive',
          'parent_count', f -> 'parent_count', 'current_chains', rep -> 'current_chains'));
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN
        GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT;
      END;
    END IF;
    IF v_code IS NULL THEN
      UPDATE public.tfai_drive_root_request SET state = 'REGISTERED', decided_at = public.tfai_clock(), agent_id = p_agent,
             root_id = (v_res ->> 'root_id')::bigint
       WHERE id = q.id;
      RETURN jsonb_build_object('request_id', q.id, 'state', 'REGISTERED', 'role', q.role,
                                'root_version', (v_res ->> 'root_version')::int);
    END IF;
    v_code := CASE WHEN v_code ~ '^E-[A-Z0-9-]{1,60}$' THEN v_code ELSE 'E-ROOT-INPUT' END;
    UPDATE public.tfai_drive_root_request SET state = 'REFUSED', decided_at = public.tfai_clock(), agent_id = p_agent,
           refusal_code = v_code
     WHERE id = q.id;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (v_cid, NULL, 'SYSTEM', 'DRIVE_ROOT_REFUSED', 'drive_root_request:' || q.id,
            jsonb_build_object('code', v_code, 'role', q.role, 'agent_id', p_agent));
    RETURN jsonb_build_object('request_id', q.id, 'state', 'REFUSED', 'role', q.role, 'code', v_code);
  END IF;
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:' || p_agent::text, 0));
  RETURN jsonb_build_object(
    'webapp_url_registered', (SELECT webapp_url IS NOT NULL FROM public.tfai_agent WHERE id = p_agent),
    'companies', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
               'company_id', bd.company_id,
               'roots', coalesce((SELECT jsonb_object_agg(d.role, jsonb_build_object('folder_id', d.folder_id,
                                           'version', d.root_version, 'parent_id', d.chain ->> 0))
                                    FROM public.tfai_drive_root d
                                   WHERE d.company_id = bd.company_id AND d.valid_to IS NULL
                                     AND d.role IN ('INBOX', 'PROCESSED')), '{}'::jsonb),
               'root_requests', coalesce((SELECT jsonb_agg(jsonb_build_object('request_id', q2.id, 'role', q2.role,
                                                                              'folder_id', q2.folder_id)
                                                           ORDER BY q2.seq)
                                            FROM public.tfai_drive_root_request q2
                                           WHERE q2.company_id = bd.company_id AND q2.state = 'PENDING'), '[]'::jsonb))
             ORDER BY bd.company_id)
        FROM public.tfai_agent_binding bd WHERE bd.agent_id = p_agent AND bd.status = 'ACTIVE'), '[]'::jsonb),
    'inventory', coalesce((SELECT jsonb_agg(d.folder_id ORDER BY d.folder_id) FROM public.tfai_drive_root d
                            WHERE d.valid_to IS NULL), '[]'::jsonb),
    'common_parents', coalesce((
      SELECT jsonb_agg(jsonb_build_object('folder_id', p.parent_id, 'roots', p.roots) ORDER BY p.parent_id)
        FROM (SELECT d.chain ->> 0 AS parent_id, jsonb_agg(d.folder_id ORDER BY d.folder_id) AS roots
                FROM public.tfai_drive_root d
               WHERE d.valid_to IS NULL AND d.role = 'INBOX'
               GROUP BY d.chain ->> 0 HAVING count(DISTINCT d.company_id) >= 2) p), '[]'::jsonb));
END
$fn$;

-- agent_run_requests (installation scope): the open intake requests of the agent's bound companies. Each one returned
-- starts (or continues) a run: RUNNING, run_count + 1. K4 calls it again before it ends (end-of-run recheck, FU-2).
CREATE FUNCTION public.tfai_agent_run_requests(p_agent uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-agent:' || p_agent::text, 0));
  WITH o AS (
    SELECT r.id FROM public.tfai_intake_request r
      JOIN public.tfai_agent_binding b ON b.company_id = r.company_id AND b.agent_id = p_agent AND b.status = 'ACTIVE'
     WHERE r.state IN ('REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL')
       AND public.tfai_company_write_block(r.company_id) IS NULL
     ORDER BY r.seq FOR UPDATE OF r),
  u AS (
    UPDATE public.tfai_intake_request r SET state = 'RUNNING', run_count = r.run_count + 1,
           last_progress_at = public.tfai_clock(), wake_attempts = 0
      FROM o WHERE r.id = o.id
    RETURNING r.id, r.company_id, r.scope, r.run_count, r.seq)
  SELECT coalesce(jsonb_agg(jsonb_build_object('request_id', u.id, 'company_id', u.company_id, 'scope', u.scope,
                                               'mode', 'INCREMENTAL', 'run_count', u.run_count)
                            ORDER BY u.seq), '[]'::jsonb)
    INTO v FROM u;
  RETURN jsonb_build_object('requests', v);
END
$fn$;

-- agent_intake_progress (company scope): K4's listing and per-file steps. A listed file whose revision is already
-- registered (or found a duplicate) is SKIPPED_REGISTERED and not processed again (INT-016, YIN-006). K4 may report a
-- step and PENDING, or FAILED with a code; only K3 sets DONE (at registration). run_state PARTIAL (time budget), DONE
-- (end of the run: FAILED when every item failed) or RUNNING.
CREATE FUNCTION public.tfai_agent_intake_progress(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  r public.tfai_intake_request;
  it jsonb;
  v_file text; v_rev text; v_kind text; v_step text; v_state text; v_code text;
  v_done boolean;
  v_items jsonb := '[]'::jsonb;
  v_now timestamptz := public.tfai_clock();
  v_final text;
BEGIN
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  r := public.tfai_intake_open_request(v_cid, b ->> 'request_id');
  FOR it IN SELECT x FROM jsonb_array_elements(coalesce(b -> 'items', '[]'::jsonb)) x LOOP
    v_file := it ->> 'file_id'; v_rev := it ->> 'revision'; v_kind := coalesce(it ->> 'kind', 'FILE');
    v_step := coalesce(it ->> 'step', 'LISTED'); v_state := coalesce(it ->> 'state', 'PENDING'); v_code := it ->> 'error_code';
    IF jsonb_typeof(it) <> 'object' OR coalesce(v_file, '') !~ '^[A-Za-z0-9_-]{1,200}$'
       OR coalesce(v_rev, '') !~ '^[A-Za-z0-9_:.-]{1,200}$' OR v_kind NOT IN ('FILE', 'NATIVE')
       OR v_step NOT IN ('LISTED', 'COPIED', 'READ') OR v_state NOT IN ('PENDING', 'FAILED')
       OR ((v_state = 'FAILED') <> (coalesce(v_code, '') ~ '^E-[A-Z0-9-]{1,60}$'))
       OR EXISTS (SELECT 1 FROM jsonb_object_keys(it) k
                   WHERE k NOT IN ('file_id', 'revision', 'kind', 'name', 'step', 'state', 'error_code')) THEN
      RAISE EXCEPTION 'E-INTAKE-ITEM' USING ERRCODE = 'TFA01';
    END IF;
    v_done := EXISTS (SELECT 1 FROM public.tfai_intake_receipt x
                       WHERE x.company_id = v_cid AND x.inbox_file_id = v_file AND x.inbox_revision = v_rev
                         AND x.outcome IN ('REGISTERED', 'DUPLICATE'));
    INSERT INTO public.tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, error_code,
                                         updated_at)
    VALUES (v_cid, r.id, v_file, v_rev,
            CASE WHEN public.tfai_intake_gated(v_cid) THEN '' ELSE public.tfai_clean_filename(it ->> 'name') END, v_kind,
            CASE WHEN v_done THEN 'REGISTERED' ELSE v_step END,
            CASE WHEN v_done THEN 'SKIPPED_REGISTERED' ELSE v_state END,
            CASE WHEN v_done THEN NULL WHEN v_state = 'FAILED' THEN v_code END, v_now)
    ON CONFLICT (request_id, file_id, revision) DO UPDATE
       SET step = EXCLUDED.step, state = EXCLUDED.state, error_code = EXCLUDED.error_code,
           attempts = tfai_intake_item.attempts + CASE WHEN EXCLUDED.step = 'LISTED' THEN 0 ELSE 1 END,
           updated_at = v_now
     WHERE tfai_intake_item.state NOT IN ('DONE', 'SKIPPED_REGISTERED');
    v_items := v_items || jsonb_build_object('file_id', v_file, 'revision', v_rev,
      'state', (SELECT i.state FROM public.tfai_intake_item i WHERE i.request_id = r.id AND i.file_id = v_file
                   AND i.revision = v_rev));
  END LOOP;
  PERFORM public.tfai_intake_count(r.id);
  IF b ->> 'run_state' = 'PARTIAL' THEN
    UPDATE public.tfai_intake_request SET state = 'PARTIAL' WHERE id = r.id;
  ELSIF b ->> 'run_state' = 'DONE' THEN
    SELECT CASE WHEN files_seen > 0 AND files_failed = files_seen THEN 'FAILED' ELSE 'DONE' END INTO v_final
      FROM public.tfai_intake_request WHERE id = r.id;
    UPDATE public.tfai_intake_request SET state = v_final, closed_at = v_now,
           last_error = CASE WHEN v_final = 'FAILED' THEN coalesce(last_error, 'E-INTAKE-ALL-FAILED') END
     WHERE id = r.id;
  ELSIF b ->> 'run_state' = 'RUNNING' AND r.state <> 'RUNNING' THEN
    UPDATE public.tfai_intake_request SET state = 'RUNNING' WHERE id = r.id;
  END IF;
  RETURN jsonb_build_object('request_id', r.id, 'items', v_items,
    'request', (SELECT jsonb_build_object('state', state, 'files_seen', files_seen, 'files_done', files_done,
                                          'files_failed', files_failed)
                  FROM public.tfai_intake_request WHERE id = r.id));
END
$fn$;

-- a recorded rejection (FU-2 steps 1 and 3: unreadable, checksum, type, size): a REJECTED source with the reason, the
-- rejected receipt as a targeted item; repeated for the same revision and reason it answers ALREADY_REJECTED
CREATE FUNCTION public.tfai_intake_reject(p_agent uuid, p_cid uuid, p_owner integer, p_request uuid, p_receipt uuid,
                                          p_file text, p_rev text, p_kind text, p_name text, p_media text,
                                          p_copy text, p_reason text, p_version text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE x public.tfai_intake_receipt; v_sid uuid; v_media text; v_code text;
BEGIN
  SELECT * INTO x FROM public.tfai_intake_receipt WHERE company_id = p_cid AND inbox_file_id = p_file
     AND inbox_revision = p_rev AND outcome = 'REJECTED' AND reason = p_reason;
  IF FOUND THEN
    PERFORM public.tfai_intake_item_end(p_cid, p_request, p_file, p_rev, p_kind, p_name, 'REJECTED', NULL, x.source_id);
    RETURN jsonb_build_object('outcome', 'ALREADY_REJECTED', 'reason', p_reason, 'source_id', x.source_id,
                              'receipt_id', x.id);
  END IF;
  -- an Inbox file with a live source (a later revision that changed or cannot be read): the receipt and the item are
  -- the live source's; no second candidate for the same Inbox file (R0 tfai_source_inbox_live)
  IF p_kind = 'FILE' THEN
    SELECT id INTO v_sid FROM public.tfai_source_record
     WHERE company_id = p_cid AND inbox_file_id = p_file AND integrity_state <> 'REJECTED'
       AND evidence_class = 'BYTE_IDENTICAL';
  END IF;
  IF v_sid IS NULL THEN
    v_media := CASE WHEN coalesce(p_media, '') ~ '^[a-z0-9.+-]{1,60}/[A-Za-z0-9.+-]{1,60}$' THEN p_media
                    ELSE 'application/octet-stream' END;
    INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                           uploaded_at, identity_state, related_source_id, kind, processing_state,
                                           evidence_state, state_version, extracted_text_sha256, extractor_version,
                                           integrity_state, batch_id, inbox_file_id, copy_file_id, evidence_class)
    VALUES (gen_random_uuid(), p_cid, NULL, public.tfai_clean_filename(p_name), v_media, p_owner, clock_timestamp(),
            NULL, NULL, 'DOCUMENT', 'NEW', 'UNREVIEWED', 0, NULL, '', 'PENDING',
            public.tfai_intake_batch(p_cid, p_request, p_owner),
            p_file, CASE WHEN p_copy ~ '^[A-Za-z0-9_-]{1,200}$' AND p_copy <> p_file
                              AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record s
                                               WHERE s.copy_file_id = p_copy AND s.integrity_state <> 'REJECTED')
                         THEN p_copy ELSE 'none-' || p_receipt END,
            CASE WHEN p_kind = 'NATIVE' THEN 'NATIVE_EXPORT' ELSE 'BYTE_IDENTICAL' END)
    RETURNING id INTO v_sid;
    UPDATE public.tfai_source_record SET integrity_state = 'REJECTED', integrity_reason = left(p_reason, 64),
           decided_receipt_id = p_receipt, state_version = state_version + 1
     WHERE id = v_sid;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (p_cid, NULL, 'SYSTEM', 'SOURCE_REJECTED', 'source:' || v_sid,
            jsonb_build_object('reason', p_reason, 'receipt_id', p_receipt, 'agent_id', p_agent,
                               'verifier_kind', 'APPS_SCRIPT'));
    v_code := 'INTAKE_REJECTED';
  ELSE
    v_code := CASE WHEN p_reason = 'E-INBOX-FILE-CHANGED' THEN 'INBOX_FILE_CHANGED' ELSE 'INTAKE_REJECTED' END;
  END IF;
  INSERT INTO public.tfai_intake_receipt (id, company_id, request_id, inbox_file_id, inbox_revision, kind, outcome, reason,
                                          source_id, verifier_kind, verifier_version, agent_id, recorded_at)
  VALUES (p_receipt, p_cid, p_request, p_file, p_rev, p_kind, 'REJECTED', p_reason, v_sid, 'APPS_SCRIPT', p_version,
          p_agent, public.tfai_clock());
  PERFORM public.tfai_intake_raise(p_cid, v_code, 'MEDIUM', 'SOURCE', v_sid,
                                   jsonb_build_object('reason', p_reason, 'file_id', p_file, 'revision', p_rev));
  PERFORM public.tfai_intake_item_end(p_cid, p_request, p_file, p_rev, p_kind, p_name, 'REJECTED', NULL, v_sid);
  RETURN jsonb_build_object('outcome', 'REJECTED', 'reason', p_reason, 'source_id', v_sid, 'receipt_id', p_receipt);
END
$fn$;

-- agent_source_register (company scope): one Inbox file by the H-2 path with verifier_kind APPS_SCRIPT (Annex B §2
-- "H-2 predicates", §3 steps 1-5). The body is the R0 receipt shape: inbox and copy {file_id, m1, m2, bytes_read,
-- sha256, md5} with Drive metadata (mime_type, head_revision, size, md5, trashed, parent_count, shared_drive, chain),
-- root_versions {INBOX, PROCESSED}, m1_at, m2_at, or reject_reason (a check K4 failed: E-VERIFY-UNREADABLE, ...).
CREATE FUNCTION public.tfai_agent_source_register(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  v_receipt uuid := (b ->> 'receipt_id')::uuid;
  v_req uuid;
  v_inbox jsonb := b -> 'inbox';
  v_copy jsonb := b -> 'copy';
  v_file text := v_inbox ->> 'file_id';
  v_rev text := v_inbox -> 'm1' ->> 'head_revision';
  v_name text := coalesce(b ->> 'name', v_inbox -> 'm1' ->> 'name', '');
  v_ver text := left(b ->> 'verifier_version', 64);
  v_owner integer;
  v_reason text := '';
  v_sha text; v_md5 text; v_size bigint;
  v_m1 timestamptz; v_m2 timestamptz;
  x public.tfai_intake_receipt;
  v_live public.tfai_source_record;
  v_id jsonb;
  v_sid uuid;
  v_exc uuid;
BEGIN
  IF b ? 'evidence_class' OR b ? 'method' THEN
    RAISE EXCEPTION 'E-METHOD-NOT-CALLER' USING ERRCODE = 'TFA01';  -- K3 sets the evidence class (FU-25 (3))
  END IF;
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  IF public.tfai_intake_gated(v_cid) THEN
    RAISE EXCEPTION 'E-DATA-CLASS' USING ERRCODE = 'TFA01';  -- R1A2-REV-008: nothing of the file is kept
  END IF;
  IF b ? 'request_id' AND jsonb_typeof(b -> 'request_id') <> 'null' THEN
    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  IF v_ver IS NULL OR btrim(v_ver) = '' OR jsonb_typeof(v_inbox) IS DISTINCT FROM 'object'
     OR coalesce(v_file, '') !~ '^[A-Za-z0-9_-]{1,200}$' OR coalesce(v_rev, '') !~ '^[A-Za-z0-9_:.-]{1,200}$' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || v_file, 0));
  -- idempotent on the receipt id (a response lost after register: FU-2 "Lost response")
  SELECT * INTO x FROM public.tfai_intake_receipt WHERE id = v_receipt;
  IF FOUND THEN
    IF x.company_id <> v_cid OR x.inbox_file_id <> v_file OR x.inbox_revision <> v_rev THEN
      RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';
    END IF;
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, x.outcome,
                                        CASE WHEN x.outcome = 'REJECTED' THEN x.reason END, x.source_id);
    RETURN jsonb_build_object('outcome', 'ALREADY_' || CASE x.outcome WHEN 'REGISTERED' THEN 'REGISTERED'
                                                       WHEN 'REJECTED' THEN 'REJECTED' ELSE 'DUPLICATE' END,
                              'source_id', x.source_id, 'related_source_id', x.related_source_id, 'reason', x.reason,
                              'receipt_id', x.id);
  END IF;
  -- check order 8: both root versions current (a root moved or replaced during the run: the item fails, FU-2)
  PERFORM public.tfai_intake_roots_current(v_cid, b -> 'root_versions');
  v_owner := public.tfai_intake_owner(v_cid);
  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(b ->> 'reject_reason', '') <> '' THEN
    IF (b ->> 'reject_reason') !~ '^E-[A-Z0-9-]{1,60}$' THEN
      RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
    END IF;
    RETURN public.tfai_intake_reject(p_agent, v_cid, v_owner, v_req, v_receipt, v_file, v_rev, 'FILE', v_name,
                                     v_inbox -> 'm1' ->> 'mime_type', v_copy ->> 'file_id', b ->> 'reject_reason', v_ver);
  END IF;
  IF NOT (public.tfai_verify_file_ok(v_inbox) AND public.tfai_verify_file_ok(v_copy))
     OR coalesce(b ->> 'release_digest', '') !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  BEGIN
    v_m1 := (b ->> 'm1_at')::timestamptz;
    v_m2 := (b ->> 'm2_at')::timestamptz;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END;
  IF v_m1 IS NULL OR v_m2 IS NULL OR v_m1 > v_m2 OR v_m2 > public.tfai_clock() + interval '5 minutes' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  -- a Google Docs Editors file has no bytes to prove (FU-2 amended, FU-25 (3))
  IF public.tfai_intake_native_mime(v_inbox -> 'm1' ->> 'mime_type') THEN
    RAISE EXCEPTION 'E-NATIVE-PATH' USING ERRCODE = 'TFA01';
  END IF;
  -- the file is under this company's Inbox root, and its copy under the company's Processed root (H-2 predicates)
  v_reason := public.tfai_intake_chain_reason(v_cid, 'INBOX', v_inbox -> 'm1' -> 'chain');
  IF v_reason = 'E-AGENT-COMPANY' THEN
    RAISE EXCEPTION 'E-AGENT-COMPANY' USING ERRCODE = 'TFA01';
  END IF;
  IF v_reason = '' THEN
    v_reason := public.tfai_intake_chain_reason(v_cid, 'PROCESSED', v_copy -> 'm1' -> 'chain');
    IF v_reason = 'E-AGENT-COMPANY' THEN v_reason := 'E-VERIFY-CHAIN'; END IF;
  END IF;
  IF v_reason = '' AND (v_copy ->> 'file_id') = v_file THEN v_reason := 'E-VERIFY-FILE-MISMATCH'; END IF;
  IF v_reason = '' THEN v_reason := public.tfai_intake_file_reason(v_inbox); END IF;
  IF v_reason = '' THEN v_reason := public.tfai_intake_file_reason(v_copy); END IF;
  v_sha := v_copy ->> 'sha256'; v_md5 := v_copy ->> 'md5'; v_size := (v_copy ->> 'bytes_read')::bigint;
  IF v_reason = '' AND (v_inbox ->> 'sha256' <> v_sha OR v_inbox ->> 'md5' <> v_md5
                        OR (v_inbox ->> 'bytes_read')::bigint <> v_size) THEN
    v_reason := 'E-VERIFY-COPY-DIFFERS';
  END IF;
  IF v_reason = '' AND (v_copy -> 'm1' ->> 'mime_type') IS DISTINCT FROM (v_inbox -> 'm1' ->> 'mime_type') THEN
    v_reason := 'E-VERIFY-TYPE';
  END IF;
  IF v_reason = '' AND v_size < 1 THEN v_reason := 'E-FMT-SIZE'; END IF;
  IF v_reason = 'E-VERIFY-UNSTABLE' THEN
    -- changed during the read: nothing is recorded, K4 retries at the next run (FU-2 step 4)
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, NULL, v_reason, NULL);
    RETURN jsonb_build_object('outcome', 'RETRY', 'reason', v_reason);
  END IF;
  -- FU-2 "Duplicate registration": an existing receipt of this revision decides
  SELECT * INTO x FROM public.tfai_intake_receipt
   WHERE company_id = v_cid AND inbox_file_id = v_file AND inbox_revision = v_rev AND outcome IN ('REGISTERED', 'DUPLICATE');
  IF FOUND THEN
    IF v_reason = '' AND x.outcome = 'REGISTERED' AND x.sha256 = v_sha AND x.md5 = v_md5 AND x.size_bytes = v_size
       AND x.copy_file_id = v_copy ->> 'file_id' AND x.copy_revision = v_copy -> 'm1' ->> 'head_revision' THEN
      PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, 'REGISTERED', NULL, x.source_id);
      RETURN jsonb_build_object('outcome', 'ALREADY_REGISTERED', 'source_id', x.source_id, 'receipt_id', x.id);
    END IF;
    IF v_reason = '' AND x.outcome = 'DUPLICATE' AND x.sha256 = v_sha THEN
      PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, 'DUPLICATE', NULL, NULL);
      RETURN jsonb_build_object('outcome', 'ALREADY_DUPLICATE', 'related_source_id', x.related_source_id,
                                'receipt_id', x.id);
    END IF;
    v_exc := public.tfai_intake_raise(v_cid, 'RECEIPT_CONFLICT', 'HIGH', 'SOURCE',
                                      coalesce(x.source_id, x.related_source_id),
                                      jsonb_build_object('file_id', v_file, 'revision', v_rev));
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, NULL, 'E-RECEIPT-CONFLICT', NULL);
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (v_cid, NULL, 'SYSTEM', 'AGENT_REFUSED', 'agent:' || p_agent,
            jsonb_build_object('code', 'E-RECEIPT-CONFLICT', 'method', 'agent_source_register', 'receipt_id', x.id,
                               'exception_id', v_exc));
    RETURN jsonb_build_object('ok', false, 'code', 'E-RECEIPT-CONFLICT', 'exception_id', v_exc);
  END IF;
  IF v_reason <> '' THEN
    RETURN public.tfai_intake_reject(p_agent, v_cid, v_owner, v_req, v_receipt, v_file, v_rev, 'FILE', v_name,
                                     v_inbox -> 'm1' ->> 'mime_type', v_copy ->> 'file_id', v_reason, v_ver);
  END IF;
  -- an Inbox file registered at an earlier revision: one live source per Inbox file (R0); the change is an item
  SELECT * INTO v_live FROM public.tfai_source_record
   WHERE company_id = v_cid AND inbox_file_id = v_file AND integrity_state <> 'REJECTED' AND evidence_class = 'BYTE_IDENTICAL';
  IF FOUND THEN
    RETURN public.tfai_intake_reject(p_agent, v_cid, v_owner, v_req, v_receipt, v_file, v_rev, 'FILE', v_name,
                                     v_inbox -> 'm1' ->> 'mime_type', NULL, 'E-INBOX-FILE-CHANGED', v_ver);
  END IF;
  -- the same bytes as a verified source of this company under another file: not registered again; a targeted item
  v_id := public.tfai_intake_identity(v_cid, v_sha, public.tfai_clean_filename(v_name));
  IF v_id ->> 'identity' = 'EXACT_DUPLICATE' THEN
    INSERT INTO public.tfai_intake_receipt (id, company_id, request_id, inbox_file_id, inbox_revision, kind, outcome,
                                            related_source_id, sha256, md5, size_bytes, verifier_kind, verifier_version,
                                            agent_id, recorded_at)
    VALUES (v_receipt, v_cid, v_req, v_file, v_rev, 'FILE', 'DUPLICATE', (v_id ->> 'related')::uuid, v_sha, v_md5, v_size,
            'APPS_SCRIPT', v_ver, p_agent, public.tfai_clock());
    PERFORM public.tfai_intake_raise(v_cid, 'DUPLICATE_SUSPECTED', 'LOW', 'SOURCE', (v_id ->> 'related')::uuid,
                                     jsonb_build_object('file_id', v_file, 'revision', v_rev));
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, 'DUPLICATE', NULL, NULL);
    RETURN jsonb_build_object('outcome', 'DUPLICATE', 'related_source_id', v_id ->> 'related', 'receipt_id', v_receipt);
  END IF;
  -- register: the R0 candidate, verified at once with the receipt, the ORIGINAL binding and its first observation
  INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                         uploaded_at, identity_state, related_source_id, kind, processing_state,
                                         evidence_state, state_version, extracted_text_sha256, extractor_version,
                                         integrity_state, batch_id, inbox_file_id, copy_file_id, evidence_class)
  VALUES (gen_random_uuid(), v_cid, NULL, public.tfai_clean_filename(v_name), v_inbox -> 'm1' ->> 'mime_type', v_owner,
          clock_timestamp(), NULL, NULL, 'DOCUMENT', 'NEW', 'UNREVIEWED', 0, NULL, '', 'PENDING',
          public.tfai_intake_batch(v_cid, v_req, v_owner), v_file, v_copy ->> 'file_id', 'BYTE_IDENTICAL')
  RETURNING id INTO v_sid;
  INSERT INTO public.tfai_verification_receipt (id, company_id, source_id, purpose, execution_id, inbox, copy, m1_at, m2_at,
                                                root_versions, sha256, md5, size_bytes, verifier_version, release_digest,
                                                receipt_schema_version, committed_by_id, verifier_kind)
  VALUES (v_receipt, v_cid, v_sid, 'ORIGINAL', coalesce(v_req, v_receipt), v_inbox, v_copy, v_m1, v_m2,
          b -> 'root_versions', v_sha, v_md5, v_size, v_ver, b ->> 'release_digest', 1, v_owner, 'APPS_SCRIPT');
  UPDATE public.tfai_source_record
     SET integrity_state = 'VERIFIED', blob_sha256 = v_sha, size_bytes = v_size, identity_state = v_id ->> 'identity',
         related_source_id = (v_id ->> 'related')::uuid, verified_at = clock_timestamp(), decided_receipt_id = v_receipt,
         state_version = state_version + 1
   WHERE id = v_sid;
  INSERT INTO public.tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, copy_head_revision,
                                           copy_size, copy_sha256, inbox_file_id, inbox_head_revision, inbox_size,
                                           inbox_sha256, root_versions, receipt_id)
  VALUES (v_cid, v_sid, 1, 'ORIGINAL', v_copy ->> 'file_id', v_copy -> 'm1' ->> 'head_revision', v_size, v_sha, v_file,
          v_rev, v_size, v_sha, b -> 'root_versions', v_receipt);
  INSERT INTO public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, chains,
                                               root_versions, detail)
  VALUES (v_cid, v_sid, 1, v_m2, 'AVAILABLE',
          jsonb_build_object('copy', v_copy -> 'm1' -> 'chain', 'inbox', v_inbox -> 'm1' -> 'chain'), b -> 'root_versions',
          jsonb_build_object('origin', 'VERIFICATION', 'receipt_id', v_receipt, 'verifier_kind', 'APPS_SCRIPT'));
  INSERT INTO public.tfai_intake_receipt (id, company_id, request_id, inbox_file_id, inbox_revision, kind, outcome,
                                          source_id, sha256, md5, size_bytes, copy_file_id, copy_revision, verifier_kind,
                                          verifier_version, agent_id, recorded_at)
  VALUES (v_receipt, v_cid, v_req, v_file, v_rev, 'FILE', 'REGISTERED', v_sid, v_sha, v_md5, v_size,
          v_copy ->> 'file_id', v_copy -> 'm1' ->> 'head_revision', 'APPS_SCRIPT', v_ver, p_agent, public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'SYSTEM', 'SOURCE_VERIFIED', 'source:' || v_sid,
          jsonb_build_object('sha256', v_sha, 'size', v_size, 'identity', v_id ->> 'identity',
                             'related_source_id', v_id ->> 'related', 'receipt_id', v_receipt, 'agent_id', p_agent,
                             'verifier_kind', 'APPS_SCRIPT', 'request_id', v_req));
  PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'FILE', v_name, 'REGISTERED', NULL, v_sid);
  RETURN jsonb_build_object('outcome', 'REGISTERED', 'source_id', v_sid, 'sha256', v_sha, 'size_bytes', v_size,
                            'identity', v_id ->> 'identity', 'related_source_id', v_id ->> 'related',
                            'receipt_id', v_receipt, 'processing', 'NEW');
END
$fn$;

-- the export kinds of a native type (FU-25 (3) N3): Doc -> PDF and DOCX, Sheet -> XLSX; the first is the primary
CREATE FUNCTION public.tfai_native_kinds(p_mime text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_mime WHEN 'application/vnd.google-apps.document' THEN ARRAY['PDF', 'DOCX']
                     WHEN 'application/vnd.google-apps.spreadsheet' THEN ARRAY['XLSX'] END
$fn$;

-- the native file of a call (N1 metadata): a Google Doc or Sheet, not trashed, one parent outside a shared drive, under
-- this company's Inbox root (another company's root: E-AGENT-COMPANY). Returns '' or the reason.
CREATE FUNCTION public.tfai_native_reason(p_cid uuid, n jsonb) RETURNS text
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v text;
BEGIN
  IF jsonb_typeof(n) IS DISTINCT FROM 'object' OR coalesce(n ->> 'file_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
     OR NOT public.tfai_intake_int(n -> 'version', 1, 999999999999999) THEN
    RETURN 'E-VERIFY-INPUT';
  END IF;
  v := public.tfai_intake_chain_reason(p_cid, 'INBOX', n -> 'chain');
  IF v <> '' THEN RETURN v; END IF;
  IF public.tfai_native_kinds(n ->> 'mime_type') IS NULL THEN RETURN 'E-VERIFY-TYPE'; END IF;
  IF coalesce(n ->> 'trashed', '') <> 'false' THEN RETURN 'E-VERIFY-TRASHED'; END IF;
  IF coalesce(n ->> 'parent_count', '') <> '1' OR coalesce(n ->> 'shared_drive', '') <> 'false' THEN
    RETURN 'E-VERIFY-CHAIN';
  END IF;
  RETURN '';
END
$fn$;

-- agent_native_export_record (company scope; FU-25 (3) N3): the export receipt of one artifact, recorded after K4 wrote
-- the bytes the export call returned into the Processed root and before anything reuses it. The first receipt of a key
-- stands; an equal repeat is ALREADY_RECORDED, a different one E-RECEIPT-CONFLICT.
CREATE FUNCTION public.tfai_agent_native_export_record(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  n jsonb := b -> 'native';
  a jsonb := b -> 'artifact';
  v_req uuid;
  v_reason text;
  v_kind text := b ->> 'kind';
  v_ver bigint;
  x public.tfai_native_export_receipt;
BEGIN
  IF b ? 'evidence_class' OR b ? 'method' THEN
    RAISE EXCEPTION 'E-METHOD-NOT-CALLER' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  IF public.tfai_intake_gated(v_cid) THEN
    RAISE EXCEPTION 'E-DATA-CLASS' USING ERRCODE = 'TFA01';  -- R1A2-REV-008: nothing of the file is kept
  END IF;
  IF b ? 'request_id' AND jsonb_typeof(b -> 'request_id') <> 'null' THEN
    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  IF n ->> 'file_id' IS DISTINCT FROM b ->> 'file_id' OR (n -> 'version') IS DISTINCT FROM (b -> 'version')
     OR coalesce(b ->> 'file_id', '') !~ '^[A-Za-z0-9_-]{1,200}$' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || (b ->> 'file_id'), 0));
  v_reason := public.tfai_native_reason(v_cid, n);
  IF v_reason <> '' THEN
    RAISE EXCEPTION '%', v_reason USING ERRCODE = 'TFA01';
  END IF;
  v_ver := (b ->> 'version')::bigint;
  IF NOT b ? 'artifact' THEN
    -- N2 (FSD 1.0 FU-25 (3)): the receipts recorded at N3 of an earlier run for this (file id, version). Only a
    -- receipted artifact is reused; appProperties on Drive prove nothing.
    RETURN jsonb_build_object('outcome', 'RECEIPTS', 'receipts', coalesce((
      SELECT jsonb_agg(jsonb_build_object('kind', r.kind, 'artifact_file_id', r.artifact_file_id, 'size', r.size_bytes,
                                          'sha256', r.sha256, 'md5', r.md5) ORDER BY r.kind)
        FROM public.tfai_native_export_receipt r
       WHERE r.company_id = v_cid AND r.file_id = b ->> 'file_id' AND r.version = v_ver
         AND (v_kind IS NULL OR r.kind = v_kind)), '[]'::jsonb));
  END IF;
  IF NOT v_kind = ANY (public.tfai_native_kinds(n ->> 'mime_type')) THEN
    RAISE EXCEPTION 'E-VERIFY-TYPE' USING ERRCODE = 'TFA01';
  END IF;
  IF jsonb_typeof(a) IS DISTINCT FROM 'object' OR coalesce(a ->> 'file_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
     OR a ->> 'file_id' = b ->> 'file_id' OR NOT public.tfai_intake_int(a -> 'size', 0, 9007199254740991)
     OR coalesce(a ->> 'sha256', '') !~ '^[0-9a-f]{64}$' OR coalesce(a ->> 'md5', '') !~ '^[0-9a-f]{32}$' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  -- the Drive export limit (FSD 1.0 FU-25 (3) N3: 10 MB, to be re-read in V-18)
  IF (a ->> 'size')::bigint > 10485760 OR (a ->> 'size')::bigint < 1 THEN
    RAISE EXCEPTION 'E-EXPORT-LIMIT' USING ERRCODE = 'TFA01';
  END IF;
  IF public.tfai_intake_chain_reason(v_cid, 'PROCESSED', a -> 'chain') <> '' THEN
    RAISE EXCEPTION 'E-VERIFY-CHAIN' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO x FROM public.tfai_native_export_receipt
   WHERE company_id = v_cid AND file_id = b ->> 'file_id' AND version = v_ver AND kind = v_kind;
  IF FOUND THEN
    IF x.artifact_file_id = a ->> 'file_id' AND x.size_bytes = (a ->> 'size')::bigint AND x.sha256 = a ->> 'sha256'
       AND x.md5 = a ->> 'md5' THEN
      RETURN jsonb_build_object('outcome', 'ALREADY_RECORDED', 'kind', v_kind, 'artifact_file_id', x.artifact_file_id);
    END IF;
    RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';  -- the first receipt stands, nothing overwritten
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_native_export_receipt WHERE artifact_file_id = a ->> 'file_id') THEN
    RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';  -- one artifact is the export of one key
  END IF;
  INSERT INTO public.tfai_native_export_receipt (company_id, file_id, version, kind, artifact_file_id, size_bytes, sha256,
                                                 md5, agent_id, request_id, recorded_at)
  VALUES (v_cid, b ->> 'file_id', v_ver, v_kind, a ->> 'file_id', (a ->> 'size')::bigint, a ->> 'sha256', a ->> 'md5',
          p_agent, v_req, public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'SYSTEM', 'NATIVE_EXPORT_RECEIPT', 'native:' || (b ->> 'file_id') || ':' || v_ver,
          jsonb_build_object('kind', v_kind, 'artifact_file_id', a ->> 'file_id', 'sha256', a ->> 'sha256',
                             'size', (a ->> 'size')::bigint, 'agent_id', p_agent));
  RETURN jsonb_build_object('outcome', 'RECORDED', 'kind', v_kind, 'artifact_file_id', a ->> 'file_id');
END
$fn$;

-- agent_native_source_register (company scope; FU-25 (3) N6): the native file version and its receipted artifacts.
-- "native" carries the N1 metadata (file_id, version, modified_time, mime_type, name, trashed, parent_count,
-- shared_drive, chain) and "m4" its N4 re-read; each artifact {kind, file_id, revision, size, sha256, md5, drive_md5,
-- chain} must equal its receipt (E-EXPORT-UNANCHORED otherwise). Evidence class NATIVE_EXPORT, set here.
CREATE FUNCTION public.tfai_agent_native_source_register(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  v_receipt uuid := (b ->> 'receipt_id')::uuid;
  n jsonb := b -> 'native';
  v_arts jsonb := b -> 'artifacts';
  v_ver text := left(b ->> 'verifier_version', 64);
  v_req uuid;
  v_owner integer;
  v_reason text;
  v_file text; v_version bigint; v_rev text; v_kinds text[]; v_mime text;
  v_n1 timestamptz; v_n4 timestamptz;
  a jsonb;
  v_primary jsonb;
  rx public.tfai_intake_receipt;
  ns public.tfai_native_source;
  v_id jsonb;
  v_sid uuid;
  v_exc uuid;
  v_same boolean;
BEGIN
  IF b ? 'evidence_class' OR b ? 'method' THEN
    RAISE EXCEPTION 'E-METHOD-NOT-CALLER' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  IF public.tfai_intake_gated(v_cid) THEN
    RAISE EXCEPTION 'E-DATA-CLASS' USING ERRCODE = 'TFA01';  -- R1A2-REV-008: nothing of the file is kept
  END IF;
  IF b ? 'request_id' AND jsonb_typeof(b -> 'request_id') <> 'null' THEN
    v_req := (public.tfai_intake_open_request(v_cid, b ->> 'request_id')).id;
  END IF;
  IF v_ver IS NULL OR btrim(v_ver) = '' OR jsonb_typeof(n) IS DISTINCT FROM 'object'
     OR coalesce(n ->> 'file_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
     OR NOT public.tfai_intake_int(n -> 'version', 1, 999999999999999) THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  v_file := n ->> 'file_id'; v_version := (n ->> 'version')::bigint; v_rev := 'version:' || v_version;
  v_mime := n ->> 'mime_type'; v_kinds := public.tfai_native_kinds(v_mime);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || v_file, 0));
  SELECT * INTO rx FROM public.tfai_intake_receipt WHERE id = v_receipt;
  IF FOUND THEN
    IF rx.company_id <> v_cid OR rx.inbox_file_id <> v_file OR rx.inbox_revision <> v_rev THEN
      RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';
    END IF;
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'NATIVE', n ->> 'name', rx.outcome,
                                        CASE WHEN rx.outcome = 'REJECTED' THEN rx.reason END, rx.source_id);
    RETURN jsonb_build_object('outcome', 'ALREADY_' || rx.outcome, 'source_id', rx.source_id, 'reason', rx.reason,
                              'receipt_id', rx.id);
  END IF;
  PERFORM public.tfai_intake_roots_current(v_cid, b -> 'root_versions');
  v_owner := public.tfai_intake_owner(v_cid);
  IF v_owner IS NULL THEN
    RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01';
  END IF;
  v_reason := public.tfai_native_reason(v_cid, n);
  IF v_reason IN ('E-AGENT-COMPANY', 'E-VERIFY-INPUT') THEN
    RAISE EXCEPTION '%', v_reason USING ERRCODE = 'TFA01';
  END IF;
  IF v_reason = '' AND coalesce(b ->> 'reject_reason', '') <> '' THEN
    IF (b ->> 'reject_reason') !~ '^E-[A-Z0-9-]{1,60}$' THEN
      RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
    END IF;
    v_reason := b ->> 'reject_reason';  -- N1 or N5 failed in K4 (not found, forbidden, an altered artifact)
  END IF;
  IF v_reason <> '' THEN
    RETURN public.tfai_intake_reject(p_agent, v_cid, v_owner, v_req, v_receipt, v_file, v_rev, 'NATIVE', n ->> 'name',
                                     v_mime, NULL, v_reason, v_ver);
  END IF;
  BEGIN
    v_n1 := (b ->> 'n1_at')::timestamptz;
    v_n4 := (b ->> 'n4_at')::timestamptz;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END;
  IF v_n1 IS NULL OR v_n4 IS NULL OR v_n1 > v_n4 OR v_n4 > public.tfai_clock() + interval '5 minutes'
     OR coalesce(b ->> 'release_digest', '') !~ '^[0-9a-f]{64}$'
     OR jsonb_typeof(n -> 'm4') IS DISTINCT FROM 'object' OR coalesce(n ->> 'modified_time', '') = ''
     OR length(n ->> 'modified_time') > 40 OR jsonb_typeof(v_arts) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  -- N4: the version and modified time did not change between N1 and N4; nothing is registered, the next run starts again
  IF (n -> 'm4' -> 'version') IS DISTINCT FROM (n -> 'version')
     OR (n -> 'm4' ->> 'modified_time') IS DISTINCT FROM (n ->> 'modified_time') THEN
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'NATIVE', n ->> 'name', NULL, 'E-NATIVE-CHANGED', NULL);
    RETURN jsonb_build_object('outcome', 'RETRY', 'reason', 'E-NATIVE-CHANGED');
  END IF;
  -- N6: exactly the kinds of the type, each equal to its receipt (file id, size, SHA-256, MD5), Drive's MD5 equal too,
  -- under the company's Processed root
  IF jsonb_array_length(v_arts) <> cardinality(v_kinds)
     OR (SELECT array_agg(x ->> 'kind' ORDER BY x ->> 'kind') FROM jsonb_array_elements(v_arts) x)
        IS DISTINCT FROM (SELECT array_agg(k ORDER BY k) FROM unnest(v_kinds) k) THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  FOR a IN SELECT x FROM jsonb_array_elements(v_arts) x LOOP
    IF jsonb_typeof(a) <> 'object' OR coalesce(a ->> 'file_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
       OR coalesce(a ->> 'revision', '') = '' OR length(a ->> 'revision') > 200
       OR NOT public.tfai_intake_int(a -> 'size', 0, 9007199254740991) THEN
      RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.tfai_native_export_receipt r
                    WHERE r.company_id = v_cid AND r.file_id = v_file AND r.version = v_version AND r.kind = a ->> 'kind'
                      AND r.artifact_file_id = a ->> 'file_id' AND r.size_bytes = (a ->> 'size')::bigint
                      AND r.sha256 = a ->> 'sha256' AND r.md5 = a ->> 'md5' AND r.md5 = lower(a ->> 'drive_md5')) THEN
      RAISE EXCEPTION 'E-EXPORT-UNANCHORED' USING ERRCODE = 'TFA01';
    END IF;
    IF public.tfai_intake_chain_reason(v_cid, 'PROCESSED', a -> 'chain') <> '' THEN
      RAISE EXCEPTION 'E-VERIFY-CHAIN' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  -- duplicate key (company, file id, version): the same artifacts -> ALREADY_REGISTERED; others -> E-RECEIPT-CONFLICT
  SELECT * INTO ns FROM public.tfai_native_source WHERE company_id = v_cid AND file_id = v_file AND version = v_version;
  IF FOUND THEN
    SELECT count(*) = cardinality(v_kinds) INTO v_same FROM jsonb_array_elements(v_arts) a2
      JOIN public.tfai_source_derived d ON d.company_id = v_cid AND d.source_id = ns.source_id AND d.kind = a2 ->> 'kind'
                                       AND d.file_id = a2 ->> 'file_id' AND d.sha256 = a2 ->> 'sha256'
                                       AND d.size_bytes = (a2 ->> 'size')::bigint;
    IF v_same THEN
      PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'NATIVE', n ->> 'name', 'REGISTERED', NULL,
                                          ns.source_id);
      RETURN jsonb_build_object('outcome', 'ALREADY_REGISTERED', 'source_id', ns.source_id);
    END IF;
    v_exc := public.tfai_intake_raise(v_cid, 'RECEIPT_CONFLICT', 'HIGH', 'SOURCE', ns.source_id,
                                      jsonb_build_object('file_id', v_file, 'revision', v_rev));
    PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'NATIVE', n ->> 'name', NULL, 'E-RECEIPT-CONFLICT', NULL);
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (v_cid, NULL, 'SYSTEM', 'AGENT_REFUSED', 'agent:' || p_agent,
            jsonb_build_object('code', 'E-RECEIPT-CONFLICT', 'method', 'agent_native_source_register',
                               'exception_id', v_exc));
    RETURN jsonb_build_object('ok', false, 'code', 'E-RECEIPT-CONFLICT', 'exception_id', v_exc);
  END IF;
  SELECT x INTO v_primary FROM jsonb_array_elements(v_arts) x WHERE x ->> 'kind' = v_kinds[1];
  v_id := public.tfai_intake_identity(v_cid, v_primary ->> 'sha256', public.tfai_clean_filename(n ->> 'name'));
  INSERT INTO public.tfai_source_record (id, company_id, blob_sha256, original_filename, media_type, uploaded_by_id,
                                         uploaded_at, identity_state, related_source_id, kind, processing_state,
                                         evidence_state, state_version, extracted_text_sha256, extractor_version,
                                         integrity_state, batch_id, inbox_file_id, copy_file_id, evidence_class)
  VALUES (gen_random_uuid(), v_cid, NULL, public.tfai_clean_filename(n ->> 'name'), v_mime, v_owner, clock_timestamp(),
          NULL, NULL, 'DOCUMENT', 'NEW', 'UNREVIEWED', 0, NULL, '', 'PENDING', public.tfai_intake_batch(v_cid, v_req, v_owner),
          v_file, v_primary ->> 'file_id', 'NATIVE_EXPORT')
  RETURNING id INTO v_sid;
  INSERT INTO public.tfai_verification_receipt (id, company_id, source_id, purpose, execution_id, inbox, copy, m1_at, m2_at,
                                                root_versions, sha256, md5, size_bytes, verifier_version, release_digest,
                                                receipt_schema_version, committed_by_id, verifier_kind)
  VALUES (v_receipt, v_cid, v_sid, 'NATIVE_EXPORT', coalesce(v_req, v_receipt), n, v_primary, v_n1, v_n4,
          b -> 'root_versions', v_primary ->> 'sha256', v_primary ->> 'md5', (v_primary ->> 'size')::bigint, v_ver,
          b ->> 'release_digest', 1, v_owner, 'APPS_SCRIPT');
  UPDATE public.tfai_source_record
     SET integrity_state = 'VERIFIED', blob_sha256 = v_primary ->> 'sha256', size_bytes = (v_primary ->> 'size')::bigint,
         identity_state = v_id ->> 'identity', related_source_id = (v_id ->> 'related')::uuid,
         verified_at = clock_timestamp(), decided_receipt_id = v_receipt, state_version = state_version + 1
   WHERE id = v_sid;
  INSERT INTO public.tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, copy_head_revision,
                                           copy_size, copy_sha256, inbox_file_id, root_versions, receipt_id)
  VALUES (v_cid, v_sid, 1, 'NATIVE_EXPORT', v_primary ->> 'file_id', v_primary ->> 'revision',
          (v_primary ->> 'size')::bigint, v_primary ->> 'sha256', v_file, b -> 'root_versions', v_receipt);
  INSERT INTO public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, chains,
                                               root_versions, detail)
  VALUES (v_cid, v_sid, 1, v_n4, 'AVAILABLE', jsonb_build_object('copy', v_primary -> 'chain', 'inbox', n -> 'chain'),
          b -> 'root_versions',
          jsonb_build_object('origin', 'VERIFICATION', 'receipt_id', v_receipt, 'verifier_kind', 'APPS_SCRIPT',
                             'evidence_class', 'NATIVE_EXPORT'));
  INSERT INTO public.tfai_source_derived (company_id, source_id, kind, method, file_id, revision, size_bytes, sha256, md5,
                                          recorded_at)
  SELECT v_cid, v_sid, x ->> 'kind', 'DRIVE_EXPORT', x ->> 'file_id', x ->> 'revision', (x ->> 'size')::bigint,
         x ->> 'sha256', x ->> 'md5', public.tfai_clock()
    FROM jsonb_array_elements(v_arts) x;
  INSERT INTO public.tfai_native_source (company_id, file_id, version, mime_type, modified_time, name, source_id,
                                         registered_at)
  VALUES (v_cid, v_file, v_version, v_mime, n ->> 'modified_time', public.tfai_clean_filename(n ->> 'name'), v_sid,
          public.tfai_clock());
  INSERT INTO public.tfai_intake_receipt (id, company_id, request_id, inbox_file_id, inbox_revision, kind, outcome,
                                          source_id, sha256, md5, size_bytes, copy_file_id, copy_revision, verifier_kind,
                                          verifier_version, agent_id, recorded_at)
  VALUES (v_receipt, v_cid, v_req, v_file, v_rev, 'NATIVE', 'REGISTERED', v_sid, v_primary ->> 'sha256',
          v_primary ->> 'md5', (v_primary ->> 'size')::bigint, v_primary ->> 'file_id', v_primary ->> 'revision',
          'APPS_SCRIPT', v_ver, p_agent, public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (v_cid, NULL, 'SYSTEM', 'SOURCE_VERIFIED', 'source:' || v_sid,
          jsonb_build_object('evidence_class', 'NATIVE_EXPORT', 'file_id', v_file, 'version', v_version,
                             'artifacts', (SELECT jsonb_agg(jsonb_build_object('kind', x ->> 'kind', 'sha256', x ->> 'sha256')
                                                            ORDER BY x ->> 'kind') FROM jsonb_array_elements(v_arts) x),
                             'receipt_id', v_receipt, 'agent_id', p_agent, 'request_id', v_req));
  PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev, 'NATIVE', n ->> 'name', 'REGISTERED', NULL, v_sid);
  RETURN jsonb_build_object('outcome', 'REGISTERED', 'source_id', v_sid, 'evidence_class', 'NATIVE_EXPORT',
                            'version', v_version, 'receipt_id', v_receipt, 'processing', 'NEW');
END
$fn$;

-- agent_report_exception (company scope): what K4 found beside registration. UNASSIGNED (a file in a common parent,
-- SRC-009; only for an INSTALLATION_UNASSIGNED request) and COPY_DUPLICATES (FU-2 step 2) raise a targeted item;
-- EXPORT_UNANCHORED and EXPORT_ORPHAN (FU-25 (3) N2, N4) are listed in the status view. Once per (code, file).
CREATE FUNCTION public.tfai_agent_report_exception(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  r public.tfai_intake_request;
  v_code text := b ->> 'code';
  v_file text := b ->> 'file_id';
  v_id bigint;
  v_exc uuid;
BEGIN
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  r := public.tfai_intake_open_request(v_cid, b ->> 'request_id');
  IF v_code NOT IN ('UNASSIGNED', 'COPY_DUPLICATES', 'EXPORT_UNANCHORED', 'EXPORT_ORPHAN')
     OR coalesce(v_file, '') !~ '^[A-Za-z0-9_-]{1,200}$'
     OR (v_code = 'UNASSIGNED' AND r.scope <> 'INSTALLATION_UNASSIGNED') THEN
    RAISE EXCEPTION 'E-INTAKE-REPORT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT id, exception_id INTO v_id, v_exc FROM public.tfai_intake_report
   WHERE company_id = v_cid AND code = v_code AND file_id = v_file;
  IF FOUND THEN
    RETURN jsonb_build_object('outcome', 'ALREADY_REPORTED', 'report_id', v_id, 'exception_id', v_exc);
  END IF;
  IF v_code IN ('UNASSIGNED', 'COPY_DUPLICATES') THEN
    v_exc := public.tfai_intake_raise(v_cid, CASE v_code WHEN 'UNASSIGNED' THEN 'UNASSIGNED_FILE'
                                                         ELSE 'PROCESSED_COPY_DUPLICATES' END,
                                      'LOW', 'INTAKE_REQUEST', r.id, jsonb_build_object('file_id', v_file));
  END IF;
  INSERT INTO public.tfai_intake_report (company_id, request_id, code, file_id, name, detail, exception_id, reported_at,
                                         agent_id)
  VALUES (v_cid, r.id, v_code, v_file,
          CASE WHEN public.tfai_intake_gated(v_cid) THEN '' ELSE public.tfai_clean_filename(b ->> 'name') END,
          CASE WHEN public.tfai_intake_gated(v_cid) THEN '{}'::jsonb
               ELSE coalesce(public.tfai_mask_digits((b -> 'detail')::text)::jsonb, '{}'::jsonb) END,
          v_exc, public.tfai_clock(), p_agent)
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('outcome', 'REPORTED', 'report_id', v_id, 'exception_id', v_exc);
END
$fn$;

-- The signed entry of the intake tools for K2's agent module (login tfai_backup): the FU-1 check (1-6), then the tool.
-- A refusal of the tool (E-...) rolls back the tool alone and is audited as AGENT_REFUSED (FU-1 "every refusal is
-- audited"); an item named by the body ends FAILED with the code, and E-ROOT-NOT-CURRENT also fails the request (FU-2
-- "Root moved or replaced during a run"). Any other error propagates (K2 answers 503; K4 retries at its next run).
CREATE FUNCTION public.tfai_agent_call(p_method text, p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_scope text := CASE WHEN p_method IN ('agent_roots', 'agent_run_requests') THEN 'INSTALLATION' ELSE 'COMPANY' END;
  v_chk jsonb;
  v_agent uuid;
  b jsonb;
  v_res jsonb;
  v_code text;
  v_cid uuid;
  v_req uuid;
  v_file text;
  v_rev text;
BEGIN
  v_chk := public.tfai_agent_check(p_binding, p_method, v_scope, p_env, p_body,
                                   p_method IN ('agent_roots', 'agent_run_requests', 'agent_intake_progress',
                                                'agent_source_register', 'agent_native_export_record',
                                                'agent_native_source_register', 'agent_report_exception')
                                   AND public.tfai_intake_args_ok(p_method, p_body));
  IF (v_chk ->> 'ok') IS DISTINCT FROM 'true' THEN RETURN v_chk; END IF;
  v_agent := (v_chk ->> 'agent_id')::uuid;
  b := v_chk -> 'body';
  BEGIN
    v_res := CASE p_method
      WHEN 'agent_roots' THEN public.tfai_agent_roots(v_agent, b)
      WHEN 'agent_run_requests' THEN public.tfai_agent_run_requests(v_agent)
      WHEN 'agent_intake_progress' THEN public.tfai_agent_intake_progress(v_agent, b)
      WHEN 'agent_source_register' THEN public.tfai_agent_source_register(v_agent, b)
      WHEN 'agent_native_export_record' THEN public.tfai_agent_native_export_record(v_agent, b)
      WHEN 'agent_native_source_register' THEN public.tfai_agent_native_source_register(v_agent, b)
      WHEN 'agent_report_exception' THEN public.tfai_agent_report_exception(v_agent, b) END;
  EXCEPTION WHEN SQLSTATE 'TFA01' OR raise_exception THEN
    GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT;
    v_code := btrim(split_part(v_code, ':', 1));
    IF v_code !~ '^E-[A-Z0-9-]{1,60}$' THEN v_code := 'E-AGENT-TOOL'; END IF;
    v_cid := public.tfai_uuid(coalesce(b ->> 'company_id', b -> 'report' ->> 'company_id'));
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (CASE WHEN EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) THEN v_cid END, NULL, 'SYSTEM',
            'AGENT_REFUSED', 'agent:' || v_agent, jsonb_build_object('code', v_code, 'method', p_method));
    -- the named item and request record the refusal when the agent is still bound to the company
    v_req := public.tfai_uuid(b ->> 'request_id');
    v_file := coalesce(b -> 'inbox' ->> 'file_id', b -> 'native' ->> 'file_id');
    v_rev := coalesce(b -> 'inbox' -> 'm1' ->> 'head_revision',
                      CASE WHEN public.tfai_intake_int(b -> 'native' -> 'version', 1, 999999999999999)
                           THEN 'version:' || (b -> 'native' ->> 'version') END);
    IF v_req IS NOT NULL AND v_code NOT IN ('E-AGENT-COMPANY', 'E-AGENT-REVOKED', 'E-INTAKE-REQUEST', 'E-INTAKE-CLOSED')
       AND EXISTS (SELECT 1 FROM public.tfai_agent_binding bd WHERE bd.agent_id = v_agent AND bd.company_id = v_cid
                      AND bd.status = 'ACTIVE')
       AND EXISTS (SELECT 1 FROM public.tfai_intake_request r WHERE r.id = v_req AND r.company_id = v_cid
                      AND r.closed_at IS NULL) THEN
      IF p_method IN ('agent_source_register', 'agent_native_source_register')
         AND coalesce(v_file, '') ~ '^[A-Za-z0-9_-]{1,200}$' AND coalesce(v_rev, '') ~ '^[A-Za-z0-9_:.-]{1,200}$' THEN
        PERFORM public.tfai_intake_item_end(v_cid, v_req, v_file, v_rev,
                                            CASE WHEN p_method = 'agent_source_register' THEN 'FILE' ELSE 'NATIVE' END,
                                            CASE WHEN v_code <> 'E-DATA-CLASS'
                                                 THEN coalesce(b ->> 'name', b -> 'native' ->> 'name') END,
                                            NULL, v_code, NULL);
      END IF;
      IF v_code = 'E-ROOT-NOT-CURRENT' THEN
        UPDATE public.tfai_intake_request SET state = 'FAILED', closed_at = public.tfai_clock(), last_error = v_code
         WHERE id = v_req;
      END IF;
    END IF;
    RETURN jsonb_build_object('ok', false, 'code', v_code);
  END;
  IF v_res ? 'ok' THEN RETURN v_res; END IF;  -- a recorded refusal (E-RECEIPT-CONFLICT with its exception)
  RETURN jsonb_build_object('ok', true, 'result', v_res);
END
$fn$;

-- ---------------------------------------------------------------------------- 6. the wake-up (FU-2 step 1)
-- K2 asks after an intake request or an intake status call: when the company's open request is due a wake-up (never
-- sent, or no agent activity for five minutes, at most three attempts), K3 records the attempt and returns the URL and
-- the body to POST: {agent_id, ts, nonce, sig}, sig = hex(HMAC-SHA256(agent key, "TFAI-WAKE-1\n" + agent_id + "\n" + ts
-- + "\n" + nonce)). No file data, no instruction (FU-2). K2 then reports SENT or FAILED (p_report).
CREATE FUNCTION public.tfai_intake_wake(p_binding jsonb, p_request uuid, p_report text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_intake_request;
  g record;
  v_now timestamptz;
  v_ts text;
  v_nonce text;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF NOT coalesce(public.tfai_binding_ok(p_binding), false) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  v_now := public.tfai_clock();
  SELECT * INTO r FROM public.tfai_intake_request WHERE id = p_request FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-INTAKE-REQUEST'); END IF;
  IF p_report IS NOT NULL THEN
    IF p_report NOT IN ('SENT', 'FAILED') OR r.last_wake_result IS DISTINCT FROM 'PENDING' THEN
      RETURN jsonb_build_object('ok', false, 'code', 'E-INTAKE-WAKE');
    END IF;
    UPDATE public.tfai_intake_request SET last_wake_result = p_report,
           state = CASE WHEN p_report = 'SENT' AND state = 'REQUESTED' THEN 'WAKE_SENT' ELSE state END
     WHERE id = r.id AND closed_at IS NULL;
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('request_id', r.id, 'wake', p_report));
  END IF;
  IF r.closed_at IS NOT NULL OR r.wake_attempts >= 3
     OR greatest(r.last_wake_at, r.last_progress_at) > v_now - interval '5 minutes' THEN
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('request_id', r.id, 'due', false,
                              'process_now', r.closed_at IS NULL AND r.wake_attempts >= 3));
  END IF;
  SELECT a.id, a.webapp_url, s.hmac_key INTO g
    FROM public.tfai_agent_binding bd JOIN public.tfai_agent a ON a.id = bd.agent_id AND a.status = 'ACTIVE'
    JOIN public.tfai_agent_secret s ON s.agent_id = a.id
   WHERE bd.company_id = r.company_id AND bd.status = 'ACTIVE';
  IF g.id IS NULL OR g.webapp_url IS NULL THEN
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('request_id', r.id, 'due', false,
                              'process_now', true, 'reason', CASE WHEN g.id IS NULL THEN 'NO_AGENT' ELSE 'NO_WEBAPP_URL' END));
  END IF;
  v_ts := floor(extract(epoch FROM v_now))::bigint::text;
  v_nonce := replace(gen_random_uuid()::text, '-', '');  -- 122 random bits; single use is checked by K4
  UPDATE public.tfai_intake_request SET wake_attempts = wake_attempts + 1, last_wake_at = v_now,
         last_wake_result = 'PENDING'
   WHERE id = r.id;
  RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object(
    'request_id', r.id, 'due', true, 'attempt', r.wake_attempts + 1, 'url', g.webapp_url,
    'body', jsonb_build_object('agent_id', g.id, 'ts', v_ts, 'nonce', v_nonce,
                               'sig', encode(public.tfai_hmac_sha256(g.hmac_key, convert_to(
                                 'TFAI-WAKE-1' || E'\n' || g.id || E'\n' || v_ts || E'\n' || v_nonce, 'UTF8')), 'hex'))));
END
$fn$;

-- ---------------------------------------------------------------------------- 7. user tools (tfai_app, invoker)
-- the definer bodies (owner tfai_svc): the request context is the caller's (tfai_ctx_*)
CREATE FUNCTION public.tfai_intake_status_json(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN (
  WITH o AS (SELECT * FROM public.tfai_intake_request r WHERE r.company_id = p_company
              ORDER BY (r.closed_at IS NULL) DESC, r.seq DESC LIMIT 1)
  SELECT jsonb_build_object(
    'binding', (SELECT jsonb_build_object('agent_id', bd.agent_id, 'bound_at', bd.bound_at,
                                          'webapp_registered', a.webapp_url IS NOT NULL)
                  FROM public.tfai_agent_binding bd JOIN public.tfai_agent a ON a.id = bd.agent_id
                 WHERE bd.company_id = p_company AND bd.status = 'ACTIVE'),
    'roots', coalesce((SELECT jsonb_object_agg(d.role, jsonb_build_object('folder_id', d.folder_id,
                                                                          'version', d.root_version))
                         FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.valid_to IS NULL
                          AND d.role IN ('INBOX', 'PROCESSED')), '{}'::jsonb),
    'root_requests', coalesce((SELECT jsonb_agg(jsonb_build_object('request_id', q.id, 'role', q.role,
                                 'folder_id', q.folder_id, 'state', q.state, 'code', q.refusal_code,
                                 'requested_at', q.requested_at, 'decided_at', q.decided_at) ORDER BY q.seq DESC)
                                 FROM (SELECT * FROM public.tfai_drive_root_request q0 WHERE q0.company_id = p_company
                                        ORDER BY q0.seq DESC LIMIT 4) q), '[]'::jsonb),
    'request', (SELECT jsonb_build_object('request_id', o.id, 'scope', o.scope, 'mode', o.mode,
                         'entry_point', o.entry_point, 'state', o.state, 'requested_at', o.requested_at,
                         'run_count', o.run_count, 'files_seen', o.files_seen, 'files_done', o.files_done,
                         'files_failed', o.files_failed, 'last_error', o.last_error, 'wake_attempts', o.wake_attempts,
                         'last_wake_at', o.last_wake_at, 'last_progress_at', o.last_progress_at, 'closed_at', o.closed_at,
                         'process_now', o.closed_at IS NULL AND o.wake_attempts >= 3,
                         'items', coalesce((SELECT jsonb_agg(jsonb_build_object('file_id', i.file_id,
                                     'revision', i.revision, 'name', i.name, 'kind', i.kind, 'step', i.step,
                                     'state', i.state, 'outcome', i.outcome, 'error_code', i.error_code,
                                     'source_id', i.source_id, 'attempts', i.attempts) ORDER BY i.updated_at, i.file_id)
                                     FROM public.tfai_intake_item i WHERE i.request_id = o.id), '[]'::jsonb),
                         'capabilities', jsonb_build_object('registration', 'DELIVERED',
                                     'extraction', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED',
                                     'proposal', 'INCOMPLETE_CAPABILITY_NOT_DELIVERED'))
                  FROM o),
    'reports', coalesce((SELECT jsonb_agg(jsonb_build_object('code', p.code, 'file_id', p.file_id, 'name', p.name,
                                                            'reported_at', p.reported_at, 'exception_id', p.exception_id)
                                          ORDER BY p.reported_at DESC)
                           FROM public.tfai_intake_report p WHERE p.company_id = p_company), '[]'::jsonb),
    'wake_due', EXISTS (SELECT 1 FROM o WHERE o.closed_at IS NULL AND o.wake_attempts < 3
                          AND coalesce(greatest(o.last_wake_at, o.last_progress_at), '-infinity')
                              <= public.tfai_clock() - interval '5 minutes')));
END
$fn$;

CREATE FUNCTION public.tfai_intake_request_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_scope text := coalesce(p ->> 'scope', 'INBOX');
  v_entry text;
  r public.tfai_intake_request;
  v_id uuid := gen_random_uuid();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_scope !~ '^(INBOX|INSTALLATION_UNASSIGNED|YEARLY:[0-9]{4})$' THEN
    RAISE EXCEPTION 'E-INPUT-SCOPE' USING ERRCODE = 'TFA01';
  END IF;
  v_entry := CASE WHEN v_scope LIKE 'YEARLY:%' THEN 'YEARLY_INTAKE'
                  WHEN public.tfai_ctx_signin_at() IS NULL THEN 'AI_CHAT'
                  WHEN coalesce(p ->> 'entry', 'PROCESS_INBOX') = 'UPLOAD_AND_PROCESS' THEN 'UPLOAD_AND_PROCESS'
                  ELSE 'PROCESS_INBOX' END;
  IF p ? 'entry' AND coalesce(p ->> 'entry', '') NOT IN ('PROCESS_INBOX', 'UPLOAD_AND_PROCESS') THEN
    RAISE EXCEPTION 'E-INPUT-ENTRY' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN
    RAISE EXCEPTION 'E-INTAKE-NO-AGENT' USING ERRCODE = 'TFA01';  -- bind the automation agent first (FU-1 step 3)
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-request:' || p_company, 0));
  SELECT * INTO r FROM public.tfai_intake_request
   WHERE company_id = p_company AND scope_hash = encode(sha256(convert_to(v_scope, 'UTF8')), 'hex')
     AND state IN ('REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL');
  IF FOUND THEN
    RETURN jsonb_build_object('request_id', r.id, 'state', r.state, 'scope', r.scope, 'coalesced', true);
  END IF;
  INSERT INTO public.tfai_intake_request (id, company_id, scope, scope_hash, entry_point, state, requested_by_id,
                                          requested_at)
  VALUES (v_id, p_company, v_scope, encode(sha256(convert_to(v_scope, 'UTF8')), 'hex'), v_entry, 'REQUESTED', p_user,
          public.tfai_clock());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'INTAKE_REQUESTED', 'intake_request:' || v_id,
          jsonb_build_object('scope', v_scope, 'entry_point', v_entry));
  RETURN jsonb_build_object('request_id', v_id, 'state', 'REQUESTED', 'scope', v_scope, 'coalesced', false);
END
$fn$;

CREATE FUNCTION public.tfai_intake_cancel_do(p_company uuid, p_user bigint, p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_intake_request;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO r FROM public.tfai_intake_request WHERE company_id = p_company AND id = p_request FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.closed_at IS NOT NULL THEN RAISE EXCEPTION 'E-INTAKE-CLOSED' USING ERRCODE = 'TFA01'; END IF;
  UPDATE public.tfai_intake_request SET state = 'CANCELLED', closed_at = public.tfai_clock() WHERE id = r.id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'INTAKE_CANCELLED', 'intake_request:' || r.id, jsonb_build_object('from', r.state));
  RETURN jsonb_build_object('request_id', r.id, 'state', 'CANCELLED');
END
$fn$;

CREATE FUNCTION public.tfai_agent_bind_do(p_company uuid, p_user bigint, p_agent text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_agent uuid; bd public.tfai_agent_binding; v_id bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p_agent IS NULL THEN  -- the installation's only active agent
    SELECT CASE WHEN count(*) = 1 THEN min(id::text)::uuid END INTO v_agent FROM public.tfai_agent WHERE status = 'ACTIVE';
  ELSE
    v_agent := public.tfai_uuid(p_agent);
  END IF;
  IF v_agent IS NULL THEN RAISE EXCEPTION 'E-INPUT-AGENT' USING ERRCODE = 'TFA01'; END IF;
  -- the agent row FOR SHARE: a revocation (which updates it) waits for this binding, or this sees it revoked
  PERFORM 1 FROM public.tfai_agent WHERE id = v_agent AND status = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-INPUT-AGENT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-agent-binding:' || p_company, 0));
  SELECT * INTO bd FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE';
  IF FOUND THEN
    IF bd.agent_id = v_agent THEN
      RETURN jsonb_build_object('binding_id', bd.id, 'agent_id', v_agent, 'state', 'ALREADY_BOUND');
    END IF;
    RAISE EXCEPTION 'E-AGENT-BOUND' USING ERRCODE = 'TFA01';  -- unbind the other agent first
  END IF;
  INSERT INTO public.tfai_agent_binding (company_id, agent_id, bound_by_id, bound_at)
  VALUES (p_company, v_agent, p_user, public.tfai_clock()) RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'AGENT_BOUND', 'agent:' || v_agent, jsonb_build_object('binding_id', v_id));
  RETURN jsonb_build_object('binding_id', v_id, 'agent_id', v_agent, 'state', 'BOUND');
END
$fn$;

CREATE FUNCTION public.tfai_agent_unbind_do(p_company uuid, p_user bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE bd public.tfai_agent_binding; v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO bd FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  UPDATE public.tfai_agent_binding SET status = 'REVOKED', revoked_at = v_now, revoke_reason = 'UNBOUND' WHERE id = bd.id;
  UPDATE public.tfai_intake_request SET state = 'FAILED', closed_at = v_now, last_error = 'E-AGENT-COMPANY'
   WHERE company_id = p_company AND state IN ('REQUESTED', 'WAKE_SENT', 'RUNNING', 'PARTIAL');
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'AGENT_UNBOUND', 'agent:' || bd.agent_id, jsonb_build_object('binding_id', bd.id));
  RETURN jsonb_build_object('binding_id', bd.id, 'agent_id', bd.agent_id, 'state', 'REVOKED');
END
$fn$;

CREATE FUNCTION public.tfai_drive_root_request_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_role text := coalesce(p ->> 'root', ''); v_folder text := btrim(coalesce(p ->> 'folder_id', ''));
        v_id uuid := gen_random_uuid(); v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_role NOT IN ('INBOX', 'PROCESSED') THEN RAISE EXCEPTION 'E-INPUT-ROOT' USING ERRCODE = 'TFA01'; END IF;
  IF v_folder !~ '^[A-Za-z0-9_-]{10,200}$' THEN RAISE EXCEPTION 'E-INPUT-FOLDER' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = v_role
                AND d.valid_to IS NULL AND d.folder_id = v_folder) THEN
    RETURN jsonb_build_object('state', 'ALREADY_REGISTERED', 'role', v_role);
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-root-request:' || p_company, 0));
  UPDATE public.tfai_drive_root_request SET state = 'SUPERSEDED', decided_at = v_now
   WHERE company_id = p_company AND role = v_role AND state = 'PENDING';
  INSERT INTO public.tfai_drive_root_request (id, company_id, role, folder_id, state, requested_by_id, requested_at)
  VALUES (v_id, p_company, v_role, v_folder, 'PENDING', p_user, v_now);
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'DRIVE_ROOT_REQUESTED', 'drive_root_request:' || v_id,
          jsonb_build_object('role', v_role, 'folder_id', v_folder));
  RETURN jsonb_build_object('request_id', v_id, 'role', v_role, 'state', 'PENDING');
END
$fn$;

-- the tools (invoker, tfai_app): authority, then the definer body for the request's company and user
CREATE FUNCTION public.tfai_tool_intake_request(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  v := public.tfai_intake_request_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  RETURN v || jsonb_build_object('wake_due', (public.tfai_intake_status_json(public.tfai_ctx_company_id()) -> 'wake_due'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_intake_status(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_intake_status_json(public.tfai_ctx_company_id());
END
$fn$;

CREATE FUNCTION public.tfai_tool_intake_cancel(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_req uuid := public.tfai_uuid(p ->> 'request_id');
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF v_req IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_intake_cancel_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), v_req);
END
$fn$;

CREATE FUNCTION public.tfai_tool_agent_bind(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  RETURN public.tfai_agent_bind_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p ->> 'agent_id');
END
$fn$;

CREATE FUNCTION public.tfai_tool_agent_unbind(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  RETURN public.tfai_agent_unbind_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id());
END
$fn$;

CREATE FUNCTION public.tfai_tool_drive_root_request(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  RETURN public.tfai_drive_root_request_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- the web channel's tool list (REV-024 entry point): WP-09a's list plus the Inbox view's four tools. The page has buttons
-- and hidden fields only; a Drive folder is named through drive_root_request in the AI chat (field rule table unchanged).
CREATE OR REPLACE FUNCTION public.tfai_call_entry_app(p_binding jsonb, p_token_sha256 text, p_tool text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  s public.tfai_web_session;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  -- WP-01 (FSD 1.0 FU-11 item 0): the R1a Settings view uses the settings, Skill activation and report choice tools;
  -- WP-09a (FU-33, S12): the reset, archive and deletion requests of the selected company; the status view's backups
  -- and reset log (backup_status); WP-02 (FU-1 step 3, FU-2 "Status"): the Inbox view's status, Process Inbox, Cancel
  -- and Bind the automation agent
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel',
                                  'backup_status', 'intake_status', 'intake_request', 'intake_cancel',
                                  'agent_bind') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  SELECT ws.* INTO s FROM public.tfai_web_session ws
    JOIN public.tfai_connection c ON c.id = ws.connection_id AND c.revoked_at IS NULL
    JOIN public.auth_user u ON u.id = ws.user_id AND u.is_active
    JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = ws.deploy_epoch
   WHERE ws.token_sha256 = coalesce(p_token_sha256, '') AND ws.revoked_at IS NULL AND ws.expires_at > clock_timestamp();
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'APP', p_tool, s.user_id, s.connection_id, 'web-app', p_binding, p_token_sha256)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true, 'cred', jsonb_build_object('user_id', s.user_id::text,
                                                                   'connection_id', s.connection_id));
END
$function$;

-- ---------------------------------------------------------------------------- 8. grants
REVOKE ALL ON FUNCTION public.tfai_call_guard(uuid, bigint), public.tfai_call_kind(), public.tfai_intake_gated(uuid),
  public.tfai_intake_media_ok(text), public.tfai_intake_native_mime(text),
  public.tfai_intake_file_reason(jsonb), public.tfai_intake_owner(uuid), public.tfai_intake_bound(uuid, uuid),
  public.tfai_intake_root(uuid, text), public.tfai_intake_roots_current(uuid, jsonb),
  public.tfai_intake_chain_reason(uuid, text, jsonb), public.tfai_intake_open_request(uuid, text),
  public.tfai_intake_count(uuid), public.tfai_intake_item_end(uuid, uuid, text, text, text, text, text, text, uuid),
  public.tfai_intake_raise(uuid, text, text, text, uuid, jsonb), public.tfai_intake_batch(uuid, uuid, integer),
  public.tfai_intake_identity(uuid, text, text), public.tfai_intake_int(jsonb, bigint, bigint),
  public.tfai_intake_args_ok(text, text), public.tfai_agent_roots(uuid, jsonb), public.tfai_agent_run_requests(uuid),
  public.tfai_agent_intake_progress(uuid, jsonb),
  public.tfai_intake_reject(uuid, uuid, integer, uuid, uuid, text, text, text, text, text, text, text, text),
  public.tfai_agent_source_register(uuid, jsonb), public.tfai_native_kinds(text), public.tfai_native_reason(uuid, jsonb),
  public.tfai_agent_native_export_record(uuid, jsonb), public.tfai_agent_native_source_register(uuid, jsonb),
  public.tfai_agent_report_exception(uuid, jsonb), public.tfai_agent_call(text, jsonb, jsonb, text),
  public.tfai_intake_wake(jsonb, uuid, text), public.tfai_intake_status_json(uuid),
  public.tfai_intake_request_do(uuid, bigint, jsonb), public.tfai_intake_cancel_do(uuid, bigint, uuid),
  public.tfai_agent_bind_do(uuid, bigint, text), public.tfai_agent_unbind_do(uuid, bigint),
  public.tfai_drive_root_request_do(uuid, bigint, jsonb), public.tfai_tool_intake_request(jsonb),
  public.tfai_tool_intake_status(jsonb), public.tfai_tool_intake_cancel(jsonb), public.tfai_tool_agent_bind(jsonb),
  public.tfai_tool_agent_unbind(jsonb), public.tfai_tool_drive_root_request(jsonb) FROM PUBLIC;
-- K2's agent module (the agent-channel login of WP-09a) reaches them through its own schema (tfai_bk, below)
GRANT EXECUTE ON FUNCTION public.tfai_agent_call(text, jsonb, jsonb, text), public.tfai_intake_wake(jsonb, uuid, text)
  TO tfai_bk_owner;
-- the runtime reaches the tools and their definer bodies
GRANT EXECUTE ON FUNCTION public.tfai_intake_status_json(uuid), public.tfai_intake_request_do(uuid, bigint, jsonb),
  public.tfai_intake_cancel_do(uuid, bigint, uuid), public.tfai_agent_bind_do(uuid, bigint, text),
  public.tfai_agent_unbind_do(uuid, bigint), public.tfai_drive_root_request_do(uuid, bigint, jsonb),
  public.tfai_tool_intake_request(jsonb), public.tfai_tool_intake_status(jsonb), public.tfai_tool_intake_cancel(jsonb),
  public.tfai_tool_agent_bind(jsonb), public.tfai_tool_agent_unbind(jsonb), public.tfai_tool_drive_root_request(jsonb)
  TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- the entry points of the tfai_backup login (it has no USAGE on public; WP-09a §9): signed intake tools and the wake-up
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
CREATE FUNCTION tfai_bk.agent_intake(p_method text, p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT public.tfai_agent_call(p_method, p_binding, p_env, p_body) $f$;
CREATE FUNCTION tfai_bk.intake_wake(p_binding jsonb, p_request uuid, p_report text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT public.tfai_intake_wake(p_binding, p_request, p_report) $f$;
REVOKE ALL ON FUNCTION tfai_bk.agent_intake(text, jsonb, jsonb, text), tfai_bk.intake_wake(jsonb, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.agent_intake(text, jsonb, jsonb, text), tfai_bk.intake_wake(jsonb, uuid, text)
  TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- 9. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('intake_request', 'tfai_tool_intake_request', 'DENY_INTAKE_REQUEST', NULL, NULL, false, 'IMPORT_SOURCES', false,
   false, '{scope,entry}',
   'Ask the automation agent to register the files in the selected company''s Drive Inbox (scope INBOX, '
   || 'INSTALLATION_UNASSIGNED for a common parent, or YEARLY:<year>). A second request for the same scope joins the '
   || 'open one. Registration only: nothing is posted, paid or filed.'),
  ('intake_status', 'tfai_tool_intake_status', 'DENY_INTAKE_READ', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{}',
   'The company''s automation agent, Drive roots, the open or last intake request with the progress of each document, '
   || 'and the documents reported beside registration.'),
  ('intake_cancel', 'tfai_tool_intake_cancel', 'DENY_INTAKE_CANCEL', 'intake_request', 'request_id', false,
   'IMPORT_SOURCES', false, false, '{request_id}',
   'Cancel an open intake request of the company; files already registered stay registered.'),
  ('agent_bind', 'tfai_tool_agent_bind', 'DENY_AGENT_BIND', NULL, NULL, false, 'MANAGE_SETTINGS', false, false,
   '{agent_id}',
   'Bind the installation''s automation agent (or the one named) to the selected company, so that it can register the '
   || 'company''s Inbox files.'),
  ('agent_unbind', 'tfai_tool_agent_unbind', 'DENY_AGENT_UNBIND', NULL, NULL, false, 'MANAGE_SETTINGS', false, false, '{}',
   'End the automation agent''s binding to the selected company; its open intake requests end with it.'),
  ('drive_root_request', 'tfai_tool_drive_root_request', 'DENY_DRIVE_ROOT_REQUEST', NULL, NULL, false, 'MANAGE_SETTINGS',
   false, false, '{root,folder_id}',
   'Name a Google Drive folder as the selected company''s Inbox or Processed root. The automation agent reads the '
   || 'folder and registers it at its next run if it overlaps no other root.');

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 10
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 10;
UPDATE public.tfai_instance SET schema_head = 10;
