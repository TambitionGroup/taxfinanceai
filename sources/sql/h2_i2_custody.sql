-- H-2 implementation part I-2 (DEV-06G): database side of the Owner-run verifier, sweep, recovery and
-- root registration CLI (§2.2, §4, §6, §7), the consumer predicates (§5), restore release (§10) and the
-- worklist (H2R4-N02). Owner amendment A-1 (D-G1): the verifier actor is the company's OWNER or CPA.
-- Executed by tfai_migrator; functions owned by tfai_svc; Operator functions executable by tfai_migrator only.

CREATE TABLE public.tfai_sweep_run (
  id uuid PRIMARY KEY,
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  mode text NOT NULL CHECK (mode IN ('ROUTINE', 'RESTORE')),
  backup_id uuid,
  started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  finished_at timestamptz,
  counts jsonb,
  window_from timestamptz,
  window_to timestamptz,
  complete boolean,
  CHECK ((mode = 'RESTORE') = (backup_id IS NOT NULL)),
  CHECK ((finished_at IS NULL) = (counts IS NULL) AND (finished_at IS NULL) = (complete IS NULL)),
  UNIQUE (company_id, id)
);
ALTER TABLE public.tfai_sweep_run ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_sweep_run FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_sweep_run_svc_all ON public.tfai_sweep_run FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
CREATE POLICY tfai_sweep_run_app_select ON public.tfai_sweep_run FOR SELECT TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()));
REVOKE ALL ON public.tfai_sweep_run FROM PUBLIC;
GRANT SELECT ON public.tfai_sweep_run TO tfai_app;
GRANT SELECT, INSERT, UPDATE ON public.tfai_sweep_run TO tfai_svc;
ALTER TABLE public.tfai_custody_observation
  ADD CONSTRAINT tfai_custody_observation_sweep_fk FOREIGN KEY (company_id, sweep_run_id)
      REFERENCES public.tfai_sweep_run (company_id, id);

-- a sweep record is finished once and then never changes
CREATE FUNCTION public.tfai_sweep_run_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE' OR OLD.finished_at IS NOT NULL OR NEW.finished_at IS NULL
     OR ROW(NEW.id, NEW.company_id, NEW.mode, NEW.backup_id, NEW.started_at)
        IS DISTINCT FROM ROW(OLD.id, OLD.company_id, OLD.mode, OLD.backup_id, OLD.started_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE TRIGGER tfai_sweep_run_guard BEFORE UPDATE OR DELETE ON public.tfai_sweep_run
  FOR EACH ROW EXECUTE FUNCTION public.tfai_sweep_run_guard();
REVOKE ALL ON FUNCTION public.tfai_sweep_run_guard() FROM PUBLIC;

GRANT SELECT ON public.tfai_restore_obligation, public.tfai_company_quarantine TO tfai_svc;
DO $do$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'tfai_restore_obligation'
                    AND 'tfai_svc' = ANY (roles)) THEN
    CREATE POLICY tfai_restore_obligation_svc_select ON public.tfai_restore_obligation FOR SELECT TO tfai_svc USING (true);
  END IF;
END
$do$;

GRANT CREATE ON SCHEMA public TO tfai_svc;
ALTER FUNCTION public.tfai_sweep_run_guard() OWNER TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- actor (A-1)
CREATE FUNCTION public.tfai_verifier_actor(p_company uuid, p_email text) RETURNS integer
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid integer;
BEGIN
  SELECT u.id INTO v_uid FROM public.auth_user u
    JOIN public.tfai_membership m ON m.user_id = u.id AND m.company_id = p_company AND m.status = 'ACTIVE'
                                 AND m.role IN ('OWNER', 'CPA')
   WHERE u.username = lower(btrim(coalesce(p_email, ''))) AND u.is_active;
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'E-AUTH-VERIFIER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN v_uid;
END
$fn$;

-- §4.2 commit with the A-1 actor (otherwise unchanged from I-1)
CREATE OR REPLACE FUNCTION public.tfai_op_source_verify_commit(p jsonb) RETURNS jsonb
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
  -- actor (Owner amendment A-1): an active account with an active OWNER or CPA membership of this company
  v_uid := public.tfai_verifier_actor(v_cid, p->>'owner_email');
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
  IF public.tfai_verifier_actor(v_cid, p->>'owner_email') IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'E-AUTH-VERIFIER' USING ERRCODE = 'TFA01';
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

-- ---------------------------------------------------------------- Operator reads for the CLI
-- §4.1 step 3: the candidates of one batch (any state for --report, PENDING otherwise), with the company's
-- current INBOX and PROCESSED roots
CREATE FUNCTION public.tfai_op_batch(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'batch_id', b.id, 'company_id', b.company_id,
    'roots', (SELECT coalesce(jsonb_object_agg(d.role, jsonb_build_object('folder_id', d.folder_id, 'root_version',
                                                                          d.root_version)), '{}')
                FROM public.tfai_drive_root d WHERE d.company_id = b.company_id AND d.valid_to IS NULL),
    'candidates', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                      'source_id', s.id, 'integrity', s.integrity_state, 'inbox_file_id', s.inbox_file_id,
                      'copy_file_id', s.copy_file_id, 'media_type', s.media_type, 'kind', s.kind,
                      'name', s.original_filename) ORDER BY s.uploaded_at, s.id), '[]')
                     FROM public.tfai_source_record s WHERE s.company_id = b.company_id AND s.batch_id = b.id))
    FROM public.tfai_source_batch b WHERE b.id = public.tfai_uuid(p->>'batch_id')
$fn$;

-- §2.2: every current root (company, role, folder, version), for the registration CLI's live overlap check
CREATE FUNCTION public.tfai_op_root_list() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('company_id', d.company_id, 'role', d.role, 'folder_id', d.folder_id,
                                               'root_version', d.root_version) ORDER BY d.folder_id), '[]')
    FROM public.tfai_drive_root d WHERE d.valid_to IS NULL
$fn$;

-- §6: the active binding of each verified source, oldest confirmation first; RESTORE mode lists the
-- company's complete inventory and marks the sources a restore obligation depends on
CREATE FUNCTION public.tfai_op_custody_worklist(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_restore boolean := coalesce(p->>'mode', 'ROUTINE') = 'RESTORE';
  v_max int := CASE WHEN coalesce(p->>'max', '') ~ '^[0-9]{1,6}$' THEN (p->>'max')::int END;
  v_need uuid[] := '{}';
BEGIN
  IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF v_restore THEN
    v_need := public.tfai_restore_sources(v_cid);
    v_max := NULL;  -- the restore sweep covers the complete inventory
  END IF;
  RETURN jsonb_build_object('company_id', v_cid, 'mode', CASE WHEN v_restore THEN 'RESTORE' ELSE 'ROUTINE' END,
    'backup_id', CASE WHEN v_restore THEN (SELECT backup_id FROM public.tfai_company_quarantine WHERE company_id = v_cid) END,
    'versions', (SELECT coalesce(jsonb_object_agg(d.role, d.root_version), '{}') FROM public.tfai_drive_root d
                  WHERE d.company_id = v_cid AND d.valid_to IS NULL AND d.role IN ('INBOX', 'PROCESSED')),
    'items', (SELECT coalesce(jsonb_agg(x ORDER BY x->>'confirmed_at' NULLS FIRST, x->>'source_id'), '[]') FROM (
      SELECT jsonb_build_object('source_id', s.id, 'binding_no', b.binding_no, 'kind', b.kind,
               'media_type', s.media_type, 'sha256', s.blob_sha256, 'size_bytes', s.size_bytes,
               'copy_file_id', b.copy_file_id, 'copy_head_revision', b.copy_head_revision,
               'inbox_file_id', b.inbox_file_id, 'inbox_head_revision', b.inbox_head_revision,
               'confirmed_at', c.custody_confirmed_at, 'needs_bytes', s.id = ANY (v_need)) x
        FROM public.tfai_source_record s
        JOIN public.tfai_custody_state c ON c.company_id = s.company_id AND c.source_id = s.id
        JOIN public.tfai_custody_binding b ON b.company_id = s.company_id AND b.source_id = s.id
                                          AND b.binding_no = c.active_binding_no
       WHERE s.company_id = v_cid AND s.integrity_state = 'VERIFIED'
       ORDER BY c.custody_confirmed_at NULLS FIRST, s.id
       LIMIT v_max) q));
END
$fn$;

-- ---------------------------------------------------------------- lineage
CREATE FUNCTION public.tfai_proposal_sources(p_proposal uuid) RETURNS uuid[]
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT s.id), '{}') FROM public.tfai_source_record s
   WHERE s.id = ANY (coalesce(public.tfai_proposal_subjects(p_proposal), '{}'))
$fn$;

-- §10: the sources a company's restore obligations depend on (the obligation proposals' lineage)
CREATE FUNCTION public.tfai_restore_sources(p_company uuid) RETURNS uuid[]
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT x), '{}') FROM (
    SELECT unnest(public.tfai_proposal_sources(o.proposal_id)) x
      FROM public.tfai_restore_obligation o JOIN public.tfai_company_quarantine q
        ON q.company_id = o.company_id AND q.backup_id = o.backup_id
     WHERE o.company_id = p_company) s
$fn$;

CREATE FUNCTION public.tfai_require_bytes(p_sources uuid[]) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM unnest(coalesce(p_sources, '{}')) x WHERE x IS NOT NULL AND NOT public.tfai_source_p_bytes(x)) THEN
    RAISE EXCEPTION 'E-SOURCE-NOT-VERIFIED' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_require_recoverable(p_sources uuid[]) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require_bytes(p_sources);
  IF EXISTS (SELECT 1 FROM unnest(coalesce(p_sources, '{}')) x
              WHERE x IS NOT NULL AND NOT public.tfai_source_p_recoverable(x)) THEN
    RAISE EXCEPTION 'E-EVIDENCE-NOT-RECOVERABLE' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- ---------------------------------------------------------------- §5 consumers, checked in the action's own transaction
-- P_BYTES: the source columns named in the trigger arguments (statement and snapshot import, manual record,
-- delivery preparation and attestation, release disposition evidence)
CREATE FUNCTION public.tfai_gate_bytes() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r jsonb := to_jsonb(NEW);
  o jsonb := CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE '{}'::jsonb END;
  c text;
  v uuid[] := '{}';
BEGIN
  FOREACH c IN ARRAY TG_ARGV LOOP
    IF r->>c IS NOT NULL AND r->>c IS DISTINCT FROM o->>c THEN
      v := v || (r->>c)::uuid;
    END IF;
  END LOOP;
  PERFORM public.tfai_require_bytes(v);
  RETURN NEW;
END
$fn$;

-- a workpaper line cites a source only when its source_type is SOURCE
CREATE FUNCTION public.tfai_gate_workpaper_citation() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.source_type = 'SOURCE' THEN
    PERFORM public.tfai_require_bytes(ARRAY[NEW.source_id]);
  END IF;
  RETURN NEW;
END
$fn$;

-- P_RECOVERABLE: approval, posting attestation and reconciliation of a proposal need its whole lineage
CREATE FUNCTION public.tfai_gate_proposal_recoverable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  n jsonb := to_jsonb(NEW);  -- one function for three tables: fields are read by name, never from a missing column
BEGIN
  IF TG_TABLE_NAME = 'tfai_confirmation' AND n->>'decision' IS DISTINCT FROM 'APPROVE' THEN
    RETURN NEW;
  END IF;
  IF TG_TABLE_NAME = 'tfai_proposal'
     AND NOT (n->>'status' = 'RECONCILED' AND to_jsonb(OLD)->>'status' IS DISTINCT FROM 'RECONCILED') THEN
    RETURN NEW;
  END IF;
  PERFORM public.tfai_require_recoverable(public.tfai_proposal_sources(
    public.tfai_uuid(CASE WHEN TG_TABLE_NAME = 'tfai_proposal' THEN n->>'id' ELSE n->>'proposal_id' END)));
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_gate_custody_event() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require_recoverable(ARRAY[NEW.evidence_source_id]);
  RETURN NEW;
END
$fn$;

-- §10: a company leaves restore quarantine only after a complete restore sweep of this backup and with
-- every source its restore obligations depend on recoverable (the release snapshot's source too)
CREATE FUNCTION public.tfai_gate_release() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT (NEW.state = 'RELEASED' AND OLD.state IS DISTINCT FROM 'RELEASED') THEN
    RETURN NEW;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_sweep_run r WHERE r.company_id = NEW.company_id AND r.mode = 'RESTORE'
                    AND r.backup_id = NEW.backup_id AND r.complete) THEN
    RAISE EXCEPTION 'E-RESTORE-SWEEP-REQUIRED' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_require_recoverable(public.tfai_restore_sources(NEW.company_id)
    || ARRAY(SELECT s.source_id FROM public.tfai_ledger_snapshot s WHERE s.id = NEW.release_snapshot_id));
  RETURN NEW;
END
$fn$;

-- ---------------------------------------------------------------- §6 sweep (Operator)
CREATE FUNCTION public.tfai_op_sweep_start(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_mode text := coalesce(p->>'mode', 'ROUTINE');
  v_backup uuid;
  v_id uuid := gen_random_uuid();
BEGIN
  IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) OR v_mode NOT IN ('ROUTINE', 'RESTORE') THEN
    RAISE EXCEPTION 'E-SWEEP-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF v_mode = 'RESTORE' THEN
    SELECT backup_id INTO v_backup FROM public.tfai_company_quarantine WHERE company_id = v_cid AND state = 'QUARANTINED';
    IF v_backup IS NULL OR v_backup IS DISTINCT FROM public.tfai_uuid(p->>'backup_id') THEN
      RAISE EXCEPTION 'E-SWEEP-RESTORE-SCOPE' USING ERRCODE = 'TFA01';  -- only the restored, quarantined company
    END IF;
  END IF;
  INSERT INTO public.tfai_sweep_run (id, company_id, mode, backup_id) VALUES (v_id, v_cid, v_mode, v_backup);
  RETURN jsonb_build_object('sweep_run_id', v_id, 'company_id', v_cid, 'mode', v_mode, 'backup_id', v_backup);
END
$fn$;

-- one file of an observation: '' when it matches the binding, else the result it implies
CREATE FUNCTION public.tfai_observe_file(p_company uuid, p_role text, f jsonb, p_rev text, p_sha text) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF f IS NULL OR jsonb_typeof(f) <> 'object' THEN
    RETURN 'UNAVAILABLE';
  END IF;
  IF coalesce(f->>'status', 'OK') IN ('NOT_FOUND', 'FORBIDDEN') THEN
    RETURN 'UNAVAILABLE';  -- a 404 never means deleted
  END IF;
  IF f->'m1'->>'trashed' = 'true' THEN
    RETURN 'DELETED';
  END IF;
  IF f->'m1'->>'head_revision' IS DISTINCT FROM p_rev
     OR (f->'m1'->>'sha256' IS NOT NULL AND lower(f->'m1'->>'sha256') <> p_sha)
     OR (f->>'sha256' IS NOT NULL AND f->>'sha256' <> p_sha) THEN
    RETURN 'CHANGED';
  END IF;
  IF coalesce(f->'m1'->>'parent_count', '') <> '1' OR coalesce(f->'m1'->>'shared_drive', '') <> 'false'
     OR public.tfai_chain_root_version(p_company, p_role, f->'m1'->'chain') IS NULL THEN
    RETURN 'RELOCATED';
  END IF;
  RETURN '';
END
$fn$;

-- one observation of a source's active binding (§6). The CLI passes what it read; the database decides the result.
CREATE FUNCTION public.tfai_op_custody_observe(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_run public.tfai_sweep_run;
  v_sid uuid := public.tfai_uuid(p->>'source_id');
  b public.tfai_custody_binding;
  s public.tfai_source_record;
  v_copy text;
  v_inbox text := '';
  v_res text;
  v_at timestamptz;
  v_versions jsonb;
  v_last timestamptz;
  v_exc uuid;
BEGIN
  SELECT * INTO v_run FROM public.tfai_sweep_run WHERE id = public.tfai_uuid(p->>'sweep_run_id') FOR UPDATE;
  IF NOT FOUND OR v_run.finished_at IS NOT NULL THEN
    RAISE EXCEPTION 'E-SWEEP-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO s FROM public.tfai_source_record WHERE id = v_sid AND company_id = v_run.company_id;
  IF NOT FOUND OR s.integrity_state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO b FROM public.tfai_custody_binding WHERE company_id = s.company_id AND source_id = s.id
   ORDER BY binding_no DESC LIMIT 1;
  IF b.binding_no IS DISTINCT FROM (p->>'binding_no')::int THEN
    RAISE EXCEPTION 'E-SWEEP-BINDING' USING ERRCODE = 'TFA01';  -- only the active binding is observed
  END IF;
  BEGIN
    v_at := (p->>'observed_at')::timestamptz;
  EXCEPTION WHEN others THEN
    RAISE EXCEPTION 'E-SWEEP-INPUT' USING ERRCODE = 'TFA01';
  END;
  IF v_at IS NULL OR v_at > clock_timestamp() + interval '5 minutes' THEN
    RAISE EXCEPTION 'E-SWEEP-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF p ? 'copy' AND p->'copy' ? 'sha256' AND coalesce(p->'copy'->>'bytes_read', '') !~ '^[0-9]{1,9}$' THEN
    RAISE EXCEPTION 'E-SWEEP-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  v_copy := public.tfai_observe_file(s.company_id, 'PROCESSED', p->'copy', b.copy_head_revision, b.copy_sha256);
  IF v_copy = '' AND p->'copy' ? 'sha256' AND (p->'copy'->>'bytes_read')::bigint <> b.copy_size THEN
    v_copy := 'CHANGED';
  END IF;
  IF b.kind = 'ORIGINAL' THEN
    v_inbox := public.tfai_observe_file(s.company_id, 'INBOX', p->'inbox', b.inbox_head_revision, b.inbox_sha256);
  END IF;
  v_res := CASE WHEN 'DELETED' IN (v_copy, v_inbox) THEN 'DELETED'
                WHEN 'CHANGED' IN (v_copy, v_inbox) THEN 'CHANGED'
                WHEN 'RELOCATED' IN (v_copy, v_inbox) THEN 'RELOCATED'
                WHEN 'UNAVAILABLE' IN (v_copy, v_inbox) THEN 'UNAVAILABLE'
                ELSE 'AVAILABLE' END;
  -- §2.2: an AVAILABLE observation confirms the binding under the company's current root versions
  SELECT jsonb_object_agg(d.role, d.root_version) INTO v_versions FROM public.tfai_drive_root d
   WHERE d.company_id = s.company_id AND d.valid_to IS NULL
     AND d.role IN ('PROCESSED', CASE WHEN b.kind = 'ORIGINAL' THEN 'INBOX' END);
  SELECT max(o.observed_at) INTO v_last FROM public.tfai_custody_observation o
   WHERE o.company_id = s.company_id AND o.source_id = s.id AND o.binding_no = b.binding_no AND o.result = 'AVAILABLE';
  INSERT INTO public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, chains,
                                               root_versions, sweep_run_id, detail)
  VALUES (s.company_id, s.id, b.binding_no, v_at, v_res,
          jsonb_build_object('copy', p->'copy'->'m1'->'chain', 'inbox', p->'inbox'->'m1'->'chain'),
          coalesce(v_versions, '{}'), v_run.id,
          jsonb_build_object('copy', nullif(v_copy, ''), 'inbox', nullif(v_inbox, ''),
                             'bytes_verified', p->'copy' ? 'sha256' AND v_copy = '',
                             'copy_status', p->'copy'->>'status', 'inbox_status', p->'inbox'->>'status'));
  IF v_res IN ('CHANGED', 'RELOCATED', 'DELETED')
     OR (v_res = 'UNAVAILABLE' AND (v_last IS NULL OR v_last <= now() - public.tfai_custody_window())) THEN
    IF NOT EXISTS (SELECT 1 FROM public.tfai_exception e WHERE e.company_id = s.company_id AND e.subject_type = 'SOURCE'
                      AND e.subject_id = s.id AND e.code = 'SOURCE_INTEGRITY' AND e.status = 'OPEN') THEN
      INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                         raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                         resolution_evidence)
      VALUES (gen_random_uuid(), s.company_id, 'SOURCE_INTEGRITY', 'HIGH', 'SOURCE', s.id, '{}'::jsonb, 'SYSTEM', NULL,
              'OPEN', now(), '', '')
      RETURNING id INTO v_exc;
      INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
      VALUES (s.company_id, NULL, 'OPERATOR', 'EXCEPTION_RAISED', 'exception:' || v_exc,
              jsonb_build_object('code', 'SOURCE_INTEGRITY', 'risk', 'HIGH', 'origin', 'SWEEP', 'subject', 'source:' || s.id,
                                 'result', v_res, 'sweep_run_id', v_run.id));
    END IF;
  END IF;
  RETURN jsonb_build_object('source_id', s.id, 'binding_no', b.binding_no, 'result', v_res, 'exception_id', v_exc,
                            'bytes_verified', p->'copy' ? 'sha256' AND v_copy = '');
END
$fn$;

CREATE FUNCTION public.tfai_op_sweep_finish(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_sweep_run;
  v_counts jsonb;
  v_complete boolean;
BEGIN
  SELECT * INTO r FROM public.tfai_sweep_run WHERE id = public.tfai_uuid(p->>'sweep_run_id') FOR UPDATE;
  IF NOT FOUND OR r.finished_at IS NOT NULL THEN
    RAISE EXCEPTION 'E-SWEEP-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT jsonb_build_object(
           'checked', count(*), 'unchanged', count(*) FILTER (WHERE o.result = 'AVAILABLE'),
           'changed', count(*) FILTER (WHERE o.result = 'CHANGED'), 'relocated', count(*) FILTER (WHERE o.result = 'RELOCATED'),
           'unavailable', count(*) FILTER (WHERE o.result = 'UNAVAILABLE'), 'deleted', count(*) FILTER (WHERE o.result = 'DELETED'),
           'skipped', CASE WHEN coalesce(p->>'skipped', '0') ~ '^[0-9]{1,9}$' THEN (p->>'skipped')::int ELSE 0 END)
    INTO v_counts FROM public.tfai_custody_observation o WHERE o.sweep_run_id = r.id;
  -- RESTORE: every verified source observed in this run, and every obligation source byte-verified (§6, §10)
  v_complete := r.mode = 'ROUTINE' OR (
    NOT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = r.company_id AND s.integrity_state = 'VERIFIED'
                   AND NOT EXISTS (SELECT 1 FROM public.tfai_custody_observation o WHERE o.sweep_run_id = r.id
                                      AND o.source_id = s.id))
    AND NOT EXISTS (SELECT 1 FROM unnest(public.tfai_restore_sources(r.company_id)) x
                     WHERE NOT EXISTS (SELECT 1 FROM public.tfai_custody_observation o WHERE o.sweep_run_id = r.id
                                          AND o.source_id = x AND (o.detail->>'bytes_verified')::boolean)));
  UPDATE public.tfai_sweep_run
     SET finished_at = clock_timestamp(), counts = v_counts, complete = v_complete,
         window_from = (SELECT min(observed_at) FROM public.tfai_custody_observation WHERE sweep_run_id = r.id),
         window_to = (SELECT max(observed_at) FROM public.tfai_custody_observation WHERE sweep_run_id = r.id)
   WHERE id = r.id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (r.company_id, NULL, 'OPERATOR', 'SOURCE_SWEEP', 'sweep_run:' || r.id,
          v_counts || jsonb_build_object('mode', r.mode, 'backup_id', r.backup_id, 'complete', v_complete));
  RETURN jsonb_build_object('sweep_run_id', r.id, 'counts', v_counts, 'complete', v_complete);
END
$fn$;

-- ---------------------------------------------------------------- §7 recovery (Operator)
CREATE FUNCTION public.tfai_op_source_recover_commit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_receipt uuid := public.tfai_uuid(p->>'receipt_id');
  v_exec uuid := public.tfai_uuid(p->>'execution_id');
  v_cid uuid := public.tfai_uuid(p->>'company_id');
  v_copy jsonb := p->'copy';
  s public.tfai_source_record;
  b public.tfai_custody_binding;
  v_uid integer;
  v_reason text;
  v_pv int;
  v_m1 timestamptz;
  v_m2 timestamptz;
  v_no int;
BEGIN
  IF v_receipt IS NULL OR v_exec IS NULL OR v_cid IS NULL THEN
    RAISE EXCEPTION 'E-VERIFY-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO s FROM public.tfai_source_record WHERE id = public.tfai_uuid(p->>'source_id') AND company_id = v_cid FOR UPDATE;
  IF NOT FOUND OR s.integrity_state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_verification_receipt WHERE id = v_receipt AND source_id = s.id AND purpose = 'RECOVERED') THEN
    SELECT * INTO b FROM public.tfai_custody_binding WHERE receipt_id = v_receipt;
    RETURN jsonb_build_object('source_id', s.id, 'binding_no', b.binding_no, 'receipt_id', v_receipt, 'idempotent', true);
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_verification_receipt WHERE id = v_receipt)
     OR EXISTS (SELECT 1 FROM public.tfai_source_record WHERE decided_receipt_id = v_receipt) THEN
    RAISE EXCEPTION 'E-RECEIPT-CONFLICT' USING ERRCODE = 'TFA01';
  END IF;
  v_uid := public.tfai_verifier_actor(v_cid, p->>'owner_email');
  IF (SELECT mode FROM public.tfai_instance WHERE id = 1) = 'MAINTENANCE' THEN
    RAISE EXCEPTION 'E-MAINTENANCE' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT public.tfai_verify_file_ok(v_copy) OR coalesce(p->>'verifier_version', '') = ''
     OR coalesce(p->>'release_digest', '') !~ '^[0-9a-f]{64}$' OR coalesce(p->>'receipt_schema_version', '') !~ '^[0-9]{1,4}$' THEN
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
  -- step 1: the local backup file hashed to the source's proven bytes; step 3: the new copy verified (§4.2)
  IF coalesce(p->>'local_sha256', '') <> s.blob_sha256 OR coalesce(p->>'local_size', '') <> s.size_bytes::text THEN
    RAISE EXCEPTION 'E-RECOVER-HASH' USING ERRCODE = 'TFA01';  -- nothing changes; the previous binding stays active
  END IF;
  v_reason := public.tfai_verify_file_reason(v_copy);
  IF v_reason = '' AND (v_copy->>'sha256' <> s.blob_sha256 OR (v_copy->>'bytes_read')::bigint <> s.size_bytes) THEN
    v_reason := 'E-RECOVER-HASH';
  END IF;
  IF v_reason = '' AND v_copy->'m1'->>'mime_type' <> s.media_type THEN
    v_reason := 'E-VERIFY-TYPE';
  END IF;
  IF v_reason = '' THEN
    v_pv := public.tfai_chain_root_version(v_cid, 'PROCESSED', v_copy->'m1'->'chain');
    IF v_pv IS NULL THEN
      v_reason := 'E-VERIFY-CHAIN';
    ELSIF p->'root_versions' IS DISTINCT FROM jsonb_build_object('PROCESSED', v_pv) THEN
      v_reason := 'E-VERIFY-ROOT-VERSION';
    END IF;
  END IF;
  IF v_reason <> '' THEN
    RAISE EXCEPTION '%', v_reason USING ERRCODE = 'TFA01';  -- nothing changes; the previous binding stays active
  END IF;
  SELECT coalesce(max(binding_no), 0) + 1 INTO v_no FROM public.tfai_custody_binding
   WHERE company_id = v_cid AND source_id = s.id;
  INSERT INTO public.tfai_verification_receipt (id, company_id, source_id, purpose, execution_id, inbox, copy, m1_at, m2_at,
                                                root_versions, sha256, md5, size_bytes, verifier_version, release_digest,
                                                receipt_schema_version, committed_by_id)
  VALUES (v_receipt, v_cid, s.id, 'RECOVERED', v_exec, NULL, v_copy, v_m1, v_m2, p->'root_versions', s.blob_sha256,
          v_copy->>'md5', s.size_bytes, left(p->>'verifier_version', 64), p->>'release_digest',
          (p->>'receipt_schema_version')::smallint, v_uid);
  INSERT INTO public.tfai_custody_binding (company_id, source_id, binding_no, kind, copy_file_id, copy_head_revision,
                                           copy_size, copy_sha256, root_versions, receipt_id)
  VALUES (v_cid, s.id, v_no, 'RECOVERED', v_copy->>'file_id', v_copy->'m1'->>'head_revision', s.size_bytes, s.blob_sha256,
          p->'root_versions', v_receipt);
  INSERT INTO public.tfai_custody_observation (company_id, source_id, binding_no, observed_at, result, chains, root_versions,
                                               detail)
  VALUES (v_cid, s.id, v_no, v_m2, 'AVAILABLE', jsonb_build_object('copy', v_copy->'m1'->'chain'), p->'root_versions',
          jsonb_build_object('origin', 'RECOVERY', 'receipt_id', v_receipt));
  PERFORM public.tfai_audit(v_cid, v_uid, 'SOURCE_RECOVERED', 'source:' || s.id,
    jsonb_build_object('binding_no', v_no, 'receipt_id', v_receipt, 'copy_file_id', v_copy->>'file_id'));
  RETURN jsonb_build_object('source_id', s.id, 'binding_no', v_no, 'receipt_id', v_receipt, 'custody', 'AVAILABLE');
END
$fn$;

-- ---------------------------------------------------------------- worklist (H2R4-N02)
ALTER FUNCTION public.tfai_tool_worklist(jsonb) RENAME TO tfai_worklist_b09;
CREATE FUNCTION public.tfai_tool_worklist(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_worklist_b09(p) || jsonb_build_object('sources', (
    SELECT jsonb_build_object(
      'verification', jsonb_build_object('pending', count(*) FILTER (WHERE s.integrity_state = 'PENDING'),
                                         'verified', count(*) FILTER (WHERE s.integrity_state = 'VERIFIED'),
                                         'rejected', count(*) FILTER (WHERE s.integrity_state = 'REJECTED')),
      'recoverability', jsonb_build_object(
          'recoverable', count(*) FILTER (WHERE s.integrity_state = 'VERIFIED' AND public.tfai_source_p_recoverable(s.id)),
          'not_recoverable', count(*) FILTER (WHERE s.integrity_state = 'VERIFIED' AND NOT public.tfai_source_p_recoverable(s.id)),
          'oldest_confirmation', (SELECT min(c.custody_confirmed_at) FROM public.tfai_custody_state c
                                   WHERE c.company_id = public.tfai_ctx_company_id())))
      FROM public.tfai_source_record s WHERE s.company_id = public.tfai_ctx_company_id()))
$fn$;

-- full export (§5): every verified source of the company must be recoverable
ALTER FUNCTION public.tfai_full_export() RENAME TO tfai_full_export_body;
CREATE FUNCTION public.tfai_full_export() RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require_recoverable(ARRAY(SELECT s.id FROM public.tfai_source_record s
                                                 WHERE s.company_id = public.tfai_ctx_company_id()
                                                   AND s.integrity_state = 'VERIFIED'));
  RETURN public.tfai_full_export_body();
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_verifier_actor(uuid, text), public.tfai_op_batch(jsonb), public.tfai_op_root_list(),
  public.tfai_op_custody_worklist(jsonb), public.tfai_proposal_sources(uuid), public.tfai_restore_sources(uuid),
  public.tfai_require_bytes(uuid[]), public.tfai_require_recoverable(uuid[]), public.tfai_gate_bytes(),
  public.tfai_gate_workpaper_citation(), public.tfai_gate_proposal_recoverable(), public.tfai_gate_custody_event(),
  public.tfai_gate_release(), public.tfai_op_sweep_start(jsonb), public.tfai_observe_file(uuid, text, jsonb, text, text),
  public.tfai_op_custody_observe(jsonb), public.tfai_op_sweep_finish(jsonb), public.tfai_op_source_recover_commit(jsonb),
  public.tfai_tool_worklist(jsonb), public.tfai_full_export() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_proposal_sources(uuid), public.tfai_restore_sources(uuid),
  public.tfai_require_bytes(uuid[]), public.tfai_require_recoverable(uuid[]), public.tfai_gate_bytes(),
  public.tfai_gate_workpaper_citation(), public.tfai_gate_proposal_recoverable(), public.tfai_gate_custody_event(),
  public.tfai_gate_release(), public.tfai_tool_worklist(jsonb), public.tfai_full_export() TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_op_batch(jsonb), public.tfai_op_root_list(), public.tfai_op_custody_worklist(jsonb),
  public.tfai_op_sweep_start(jsonb), public.tfai_op_custody_observe(jsonb), public.tfai_op_sweep_finish(jsonb),
  public.tfai_op_source_recover_commit(jsonb) TO tfai_migrator;
-- the table owner creates the gate triggers below
GRANT EXECUTE ON FUNCTION public.tfai_gate_bytes(), public.tfai_gate_workpaper_citation(),
  public.tfai_gate_proposal_recoverable(), public.tfai_gate_custody_event(), public.tfai_gate_release() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- the consumer gates (triggers created by the table owner)
CREATE TRIGGER tfai_gate_statement_bytes BEFORE INSERT ON public.tfai_statement
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('source_id');
CREATE TRIGGER tfai_gate_snapshot_bytes BEFORE INSERT ON public.tfai_ledger_snapshot
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('source_id', 'coverage_evidence_source_id');
CREATE TRIGGER tfai_gate_manual_record_bytes BEFORE INSERT ON public.tfai_manual_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('source_id');
CREATE TRIGGER tfai_gate_delivery_comparison_bytes BEFORE INSERT ON public.tfai_delivery_comparison
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('artifact_source_id');
CREATE TRIGGER tfai_gate_invoice_delivery_bytes BEFORE INSERT ON public.tfai_invoice_delivery
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('artifact_source_id');
CREATE TRIGGER tfai_gate_delivery_attestation_bytes BEFORE INSERT ON public.tfai_delivery_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('evidence_source_id');
CREATE TRIGGER tfai_gate_release_disposition_bytes BEFORE INSERT ON public.tfai_release_disposition
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('evidence_source_id');
CREATE TRIGGER tfai_gate_task_run_bytes BEFORE INSERT OR UPDATE OF response_source_id ON public.tfai_task_run
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_bytes('response_source_id');
CREATE TRIGGER tfai_gate_workpaper_citation BEFORE INSERT ON public.tfai_workpaper_line
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_workpaper_citation();
CREATE TRIGGER tfai_gate_confirmation_recoverable BEFORE INSERT ON public.tfai_confirmation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_proposal_recoverable();
CREATE TRIGGER tfai_gate_attestation_recoverable BEFORE INSERT ON public.tfai_posting_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_proposal_recoverable();
CREATE TRIGGER tfai_gate_reconcile_recoverable BEFORE UPDATE OF status ON public.tfai_proposal
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_proposal_recoverable();
CREATE TRIGGER tfai_gate_custody_event_recoverable BEFORE INSERT ON public.tfai_custody_event
  FOR EACH ROW WHEN (NEW.evidence_source_id IS NOT NULL) EXECUTE FUNCTION public.tfai_gate_custody_event();
CREATE TRIGGER tfai_gate_release BEFORE UPDATE OF state ON public.tfai_company_quarantine
  FOR EACH ROW EXECUTE FUNCTION public.tfai_gate_release();
