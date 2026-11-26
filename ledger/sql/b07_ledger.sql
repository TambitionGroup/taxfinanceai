-- B-07 ledger snapshots, readback evaluation and reconcile (FSD 0.3 FC-04.02–04.04, FC-05.11, D2-R)
-- as Architecture H-1 tables and tool functions. Financially critical: full defence in depth —
-- RLS, immutable tables, and guard triggers that recompute every readback before it is stored
-- and refuse VERIFIED_POSTED / RECONCILED without their evidence.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

-- FSD §3.2 ledger_designation.snapshot_mapping_id (B-06 left it out): the mapping a snapshot of
-- this ledger is read with. Immutable like the rest of the designation; change = re-designate.
ALTER TABLE public.tfai_ledger_designation ADD COLUMN snapshot_mapping_id uuid;
ALTER TABLE public.tfai_ledger_designation ADD CONSTRAINT tfai_ledger_designation_mapping_fk
  FOREIGN KEY (company_id, snapshot_mapping_id) REFERENCES public.tfai_csv_mapping (company_id, id);

CREATE TABLE public.tfai_ledger_snapshot (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  designation_id uuid NOT NULL,
  ledger_identity text NOT NULL,
  readback_key text NOT NULL CHECK (readback_key IN ('LEDGER_ENTRY_ID', 'TFAI_REFERENCE_IN_MEMO')),
  source_id uuid NOT NULL,
  mapping_id uuid NOT NULL,
  as_of timestamptz NOT NULL,
  period_start date NOT NULL,
  period_end date NOT NULL,
  coverage_basis text NOT NULL CHECK (coverage_basis IN ('EXPORT_HEADER', 'EVIDENCE_SOURCE', 'DECLARED')),
  coverage_evidence_source_id uuid,
  uploaded_by bigint NOT NULL REFERENCES public.auth_user (id),
  uploaded_at timestamptz NOT NULL,
  imported_by bigint NOT NULL REFERENCES public.auth_user (id),
  imported_at timestamptz NOT NULL DEFAULT now(),
  form text NOT NULL CHECK (form IN ('JOURNAL_LINES', 'INVOICE_LIST', 'UNSUPPORTED')),
  entry_identity text CHECK (entry_identity IN ('GROUP_COLUMN', 'EXTERNAL_KEY')),
  account_code_rule text NOT NULL CHECK (account_code_rule IN ('EXACT', 'CASEFOLD')),
  row_count integer NOT NULL CHECK (row_count >= 0),
  source_identity_state text NOT NULL CHECK (source_identity_state IN ('UNIQUE', 'EXACT_DUPLICATE', 'CHANGED')),
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, source_id),
  FOREIGN KEY (company_id, designation_id) REFERENCES public.tfai_ledger_designation (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, mapping_id) REFERENCES public.tfai_csv_mapping (company_id, id),
  FOREIGN KEY (company_id, coverage_evidence_source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK (as_of <= uploaded_at),
  -- period_end ≤ as_of, compared on the UTC calendar with one day for the uploader's time zone
  CHECK (period_start <= period_end AND period_end <= (as_of AT TIME ZONE 'UTC')::date + 1),
  CHECK ((coverage_basis = 'EVIDENCE_SOURCE') = (coverage_evidence_source_id IS NOT NULL)),
  CHECK (form = 'UNSUPPORTED' OR entry_identity IS NOT NULL)
);
CREATE TABLE public.tfai_ledger_row (
  company_id uuid NOT NULL,
  snapshot_id uuid NOT NULL,
  row_no integer NOT NULL CHECK (row_no > 0),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  entry_group_key text CHECK (entry_group_key <> '' AND length(entry_group_key) <= 120),
  external_key text CHECK (external_key <> '' AND length(external_key) <= 120),
  entry_date date NOT NULL,
  account_code text CHECK (length(account_code) <= 120),
  debit_minor bigint CHECK (debit_minor BETWEEN 0 AND 1000000000000000),
  credit_minor bigint CHECK (credit_minor BETWEEN 0 AND 1000000000000000),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  memo text NOT NULL DEFAULT '' CHECK (length(memo) <= 500),
  memo_tokens text[] NOT NULL DEFAULT '{}',
  invoice_number text CHECK (length(invoice_number) <= 60),
  invoice_date date,
  invoice_total_minor bigint,
  invoice_tax_minor bigint,
  PRIMARY KEY (company_id, snapshot_id, row_no), UNIQUE (id),
  FOREIGN KEY (company_id, snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id),
  CHECK ((debit_minor IS NULL) = (credit_minor IS NULL))
);
CREATE TABLE public.tfai_readback (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  proposal_id uuid NOT NULL,
  attestation_id uuid NOT NULL,
  snapshot_id uuid NOT NULL,
  result text NOT NULL CHECK (result IN ('MATCH', 'NO_MATCH', 'MISMATCH', 'DUPLICATE', 'STALE', 'UNSUPPORTED')),
  mismatch_fields jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(mismatch_fields) = 'array'),
  matched_rows jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(matched_rows) = 'array'),
  self_evidenced boolean NOT NULL DEFAULT false,
  ledger_identity text NOT NULL,
  entry_key text,  -- 'G:<group>' or 'K:<external key>': the ledger entry this evaluation resolved to
  evaluated_by bigint NOT NULL REFERENCES public.auth_user (id),
  evaluated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  UNIQUE (company_id, attestation_id, snapshot_id),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  FOREIGN KEY (company_id, attestation_id) REFERENCES public.tfai_posting_attestation (company_id, id),
  FOREIGN KEY (company_id, snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id),
  CHECK ((result = 'MISMATCH') = (jsonb_array_length(mismatch_fields) > 0)),
  CHECK ((result = 'MATCH') = (jsonb_array_length(matched_rows) > 0)),
  CHECK (result <> 'MATCH' OR entry_key IS NOT NULL)
);
-- one ledger entry verifies at most one proposal; one attestation is verified at most once
CREATE UNIQUE INDEX tfai_readback_one_match_per_entry ON public.tfai_readback (company_id, ledger_identity, entry_key)
  WHERE result = 'MATCH';
CREATE UNIQUE INDEX tfai_readback_one_match_per_attestation ON public.tfai_readback (company_id, attestation_id)
  WHERE result = 'MATCH';

-- ---------------------------------------------------------------- RLS (R-T, IMM) and grants
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_snapshot', 'tfai_ledger_row', 'tfai_readback'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_insert', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);  -- no UPDATE or DELETE: immutable
  END LOOP;
END
$do$;
INSERT INTO public.tfai_exception_subject VALUES ('PROPOSAL') ON CONFLICT DO NOTHING;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- evidence references carried by readback exceptions
CREATE OR REPLACE FUNCTION public.tfai_exception_validate() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM 1 FROM public.tfai_exception_subject WHERE type = NEW.subject_type;
    IF NOT FOUND OR NEW.subject_id IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
    END IF;
    IF jsonb_typeof(NEW.evidence_refs) <> 'object' THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    FOR k IN SELECT jsonb_object_keys(NEW.evidence_refs) LOOP
      IF k NOT IN ('media_type', 'reason', 'rules', 'text_sha256', 'note', 'computed_closing_minor', 'closing_minor',
                   'currency', 'difference_minor', 'snapshot_id', 'attestation_id', 'readback_id', 'fields') THEN
        RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
      END IF;
    END LOOP;
    IF (NEW.evidence_refs ? 'rules' AND jsonb_typeof(NEW.evidence_refs -> 'rules') <> 'array')
       OR (NEW.evidence_refs ? 'fields' AND jsonb_typeof(NEW.evidence_refs -> 'fields') <> 'array')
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

-- csv_mapping spec schema (FSD §3.2): STATEMENT unchanged from B-05; LEDGER_SNAPSHOT added. A
-- ledger spec lacking key, account, amount or entry_identity is valid but yields form UNSUPPORTED.
CREATE OR REPLACE FUNCTION public.tfai_mapping_valid(p_kind text, p_spec jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF jsonb_typeof(p_spec) IS DISTINCT FROM 'object' THEN
    RETURN false;
  END IF;
  IF p_kind = 'STATEMENT' THEN
    FOR k IN SELECT jsonb_object_keys(p_spec) LOOP
      IF k NOT IN ('date_column', 'date_format', 'description_column', 'amount_column', 'positive_is', 'credit_column',
                   'debit_column', 'external_ref_column', 'currency_column', 'decimal_separator', 'delimiter')
         OR jsonb_typeof(p_spec -> k) <> 'string' THEN
        RETURN false;
      END IF;
    END LOOP;
    IF NOT (p_spec ? 'date_column' AND p_spec ? 'date_format' AND p_spec ? 'description_column') THEN
      RETURN false;
    END IF;
    IF (p_spec ? 'amount_column') = (p_spec ? 'credit_column' OR p_spec ? 'debit_column') THEN
      RETURN false;  -- exactly one amount layout
    END IF;
    IF p_spec ? 'amount_column' AND coalesce(p_spec->>'positive_is', '') NOT IN ('CREDIT', 'DEBIT') THEN
      RETURN false;
    END IF;
    IF NOT p_spec ? 'amount_column' AND NOT (p_spec ? 'credit_column' AND p_spec ? 'debit_column') THEN
      RETURN false;
    END IF;
  ELSIF p_kind = 'LEDGER_SNAPSHOT' THEN
    FOR k IN SELECT jsonb_object_keys(p_spec) LOOP
      IF k NOT IN ('date_column', 'date_format', 'external_key_column', 'memo_column', 'group_column', 'account_column',
                   'debit_column', 'credit_column', 'currency_column', 'entry_identity', 'account_code_rule',
                   'decimal_separator', 'delimiter', 'header_rows', 'period_start_label', 'period_end_label',
                   'invoice_number_column', 'invoice_date_column', 'invoice_total_column', 'invoice_tax_column')
         OR jsonb_typeof(p_spec -> k) <> 'string' OR btrim(p_spec ->> k) = '' THEN
        RETURN false;
      END IF;
    END LOOP;
    IF NOT (p_spec ? 'date_column' AND p_spec ? 'date_format') THEN
      RETURN false;
    END IF;
    IF p_spec ? 'entry_identity' AND p_spec->>'entry_identity' NOT IN ('GROUP_COLUMN', 'EXTERNAL_KEY') THEN
      RETURN false;
    END IF;
    IF p_spec->>'entry_identity' = 'GROUP_COLUMN' AND NOT p_spec ? 'group_column' THEN
      RETURN false;  -- D2-R
    END IF;
    IF p_spec->>'entry_identity' = 'EXTERNAL_KEY' AND NOT p_spec ? 'external_key_column' THEN
      RETURN false;
    END IF;
    IF (p_spec ? 'debit_column') <> (p_spec ? 'credit_column') THEN
      RETURN false;
    END IF;
    IF coalesce(p_spec->>'account_code_rule', 'EXACT') NOT IN ('EXACT', 'CASEFOLD') THEN
      RETURN false;
    END IF;
    IF coalesce(p_spec->>'header_rows', '0') !~ '^([0-9]|1[0-9]|20)$'
       OR (p_spec ? 'period_start_label') <> (p_spec ? 'period_end_label')
       OR (p_spec ? 'period_start_label' AND (p_spec->>'header_rows')::int < 1) THEN
      RETURN false;
    END IF;
  ELSE
    RETURN false;
  END IF;
  IF coalesce(p_spec->>'decimal_separator', '.') NOT IN ('.', ',')
     OR coalesce(p_spec->>'delimiter', ',') NOT IN (',', ';', E'\t', '|') THEN
    RETURN false;
  END IF;
  RETURN true;
END
$fn$;

-- FC-04.01 designation with its snapshot mapping (FD03-02 pending refusal unchanged from B-06)
CREATE OR REPLACE FUNCTION public.tfai_tool_ledger_designate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
  v_map uuid;
  m record;
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  IF prof.version_no IS NULL THEN RAISE EXCEPTION 'E-PROFILE-MISSING' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_proposal WHERE status IN ('APPROVED_PENDING_POSTING', 'POSTED_PENDING_VERIFICATION')) THEN
    RAISE EXCEPTION 'E-LEDGER-PENDING' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'readback_key', '') NOT IN ('LEDGER_ENTRY_ID', 'TFAI_REFERENCE_IN_MEMO')
     OR lower(btrim(coalesce(p->>'ledger_identity', ''))) !~ '^[a-z0-9][a-z0-9._:-]{0,119}$'
     OR btrim(coalesce(p->>'system_name', '')) = '' THEN
    RAISE EXCEPTION 'E-INPUT-DESIGNATION' USING ERRCODE = 'TFA01';
  END IF;
  IF p->>'snapshot_mapping_id' IS NOT NULL THEN
    v_map := public.tfai_uuid(p->>'snapshot_mapping_id');
    SELECT * INTO m FROM public.tfai_csv_mapping WHERE id = v_map AND kind = 'LEDGER_SNAPSHOT';
    IF NOT FOUND THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
    IF m.spec->>'entry_identity' = 'EXTERNAL_KEY' AND p->>'readback_key' <> 'LEDGER_ENTRY_ID' THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';  -- EXTERNAL_KEY identity only with entry IDs (D2-R)
    END IF;
  END IF;
  UPDATE public.tfai_ledger_designation SET superseded_at = now() WHERE superseded_at IS NULL;
  INSERT INTO public.tfai_ledger_designation (company_id, system_name, ledger_identity, readback_key, designated_by,
                                              snapshot_mapping_id)
  VALUES (public.tfai_ctx_company_id(), left(btrim(p->>'system_name'), 80), lower(btrim(p->>'ledger_identity')),
          p->>'readback_key', public.tfai_ctx_user_id(), v_map)
  RETURNING id INTO v_id;
  PERFORM public.tfai_profile_write(prof.fields);  -- the designation is part of the material hash
  PERFORM public.tfai_audit('LEDGER_DESIGNATED', 'designation:' || v_id,
                            jsonb_build_object('ledger_identity', lower(btrim(p->>'ledger_identity')), 'snapshot_mapping_id', v_map));
  RETURN jsonb_build_object('designation_id', v_id);
END
$fn$;

-- ---------------------------------------------------------------- helpers
-- whole, delimited, case-sensitive reference tokens TFAI-<uuid>-v<n> (FC-04.03 step 1)
CREATE FUNCTION public.tfai_memo_tokens(p_memo text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT m[2] ORDER BY m[2]), '{}')
    FROM regexp_matches(coalesce(p_memo, ''),
      '(^|[^A-Za-z0-9_-])(TFAI-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-v[1-9][0-9]{0,8})(?![A-Za-z0-9_-])',
      'g') m
$fn$;

CREATE FUNCTION public.tfai_account_canon(p_code text, p_rule text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_rule = 'CASEFOLD' THEN lower(btrim(coalesce(p_code, ''))) ELSE btrim(coalesce(p_code, '')) END
$fn$;

-- the linked bank lines of a proposal are all settled (FC-05.11)
CREATE FUNCTION public.tfai_bank_settled(p_proposal uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS (
    SELECT t.match_state FROM public.tfai_proposal p
      JOIN public.tfai_event_member m ON m.company_id = p.company_id AND m.event_id = p.economic_event_id
                                     AND m.member_type = 'TXN_LINE'
      JOIN public.tfai_txn_line t ON t.company_id = m.company_id AND t.id = m.member_id
     WHERE p.id = p_proposal AND t.duplicate_of_id IS NULL)
  SELECT EXISTS (SELECT 1 FROM l) AND NOT EXISTS (SELECT 1 FROM l WHERE match_state NOT IN ('MATCHED', 'RESOLVED_DIFFERENCE'))
$fn$;

-- FC-04.03 deterministic readback of one attestation against one snapshot. NULL when the pair is
-- not evaluable (proposal not pending verification, older attestation, other ledger, superseded
-- designation). Used by the evaluation and, independently, by the readback insert guard.
CREATE FUNCTION public.tfai_readback_compute(p_attestation uuid, p_snapshot uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_posting_attestation;
  s public.tfai_ledger_snapshot;
  pr public.tfai_proposal;
  v public.tfai_proposal_version;
  base jsonb;
  own text;
  groups text[];
  v_entry_key text;
  carriers int[];
  rows_ int[];
  f text[] := '{}';
  rule text;
BEGIN
  SELECT * INTO a FROM public.tfai_posting_attestation WHERE id = p_attestation;
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = p_snapshot;
  IF a.id IS NULL OR s.id IS NULL OR a.company_id <> s.company_id THEN RETURN NULL; END IF;
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = a.proposal_id;
  IF pr.status <> 'POSTED_PENDING_VERIFICATION' OR pr.current_version_no <> a.version_no
     OR a.ledger_identity <> s.ledger_identity THEN
    RETURN NULL;
  END IF;
  PERFORM 1 FROM public.tfai_ledger_designation WHERE id = s.designation_id AND superseded_at IS NULL;
  IF NOT FOUND THEN RETURN NULL; END IF;  -- rows of a superseded designation are ignored
  SELECT * INTO v FROM public.tfai_proposal_version
   WHERE company_id = pr.company_id AND proposal_id = pr.id AND version_no = a.version_no;
  base := jsonb_build_object('proposal_id', pr.id, 'ledger_identity', s.ledger_identity,
                             'self_evidenced', s.uploaded_by = a.actor_id,
                             'mismatch_fields', '[]'::jsonb, 'matched_rows', '[]'::jsonb, 'entry_key', NULL);
  -- FC-04.04 fresh evidence for t = attested_at
  IF NOT (s.as_of > a.attested_at AND s.uploaded_at > a.attested_at AND s.source_identity_state <> 'EXACT_DUPLICATE') THEN
    RETURN base || '{"result": "STALE"}';
  END IF;
  -- form, and entry identity knowable for every row of the snapshot (D2-R)
  IF s.form <> 'JOURNAL_LINES'  -- INVOICE_LIST comparison arrives with the invoice module; never MATCH before
     OR (s.entry_identity = 'GROUP_COLUMN'
         AND EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND entry_group_key IS NULL))
     OR (s.entry_identity = 'EXTERNAL_KEY'
         AND EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND external_key IS NULL)) THEN
    RETURN base || '{"result": "UNSUPPORTED"}';
  END IF;
  own := 'TFAI-' || pr.id || '-v' || a.version_no;
  -- 1. carrier rows
  SELECT array_agg(row_no ORDER BY row_no) INTO carriers FROM public.tfai_ledger_row
   WHERE snapshot_id = s.id
     AND CASE WHEN s.readback_key = 'LEDGER_ENTRY_ID' THEN external_key = a.external_key ELSE own = ANY (memo_tokens) END;
  IF carriers IS NULL THEN
    RETURN base || '{"result": "NO_MATCH"}';
  END IF;
  -- 2. entry identity
  IF s.entry_identity = 'GROUP_COLUMN' THEN
    SELECT array_agg(DISTINCT entry_group_key ORDER BY entry_group_key) INTO groups
      FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (carriers);
    IF cardinality(groups) > 1 THEN
      RETURN base || '{"result": "DUPLICATE"}';  -- never combined
    END IF;
    v_entry_key := 'G:' || groups[1];
    SELECT array_agg(row_no ORDER BY row_no) INTO rows_ FROM public.tfai_ledger_row
     WHERE snapshot_id = s.id AND entry_group_key = groups[1];
  ELSE
    v_entry_key := 'K:' || a.external_key;
    rows_ := carriers;
  END IF;
  base := base || jsonb_build_object('entry_key', v_entry_key);
  -- an entry already verified for another proposal
  IF EXISTS (SELECT 1 FROM public.tfai_readback b WHERE b.company_id = s.company_id AND b.result = 'MATCH'
               AND b.ledger_identity = s.ledger_identity AND b.entry_key = v_entry_key AND b.proposal_id <> pr.id) THEN
    RETURN base || '{"result": "DUPLICATE"}';
  END IF;
  -- 3. contradiction: another reference or another entry ID inside the entry
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_row r WHERE r.snapshot_id = s.id AND r.row_no = ANY (rows_)
               AND (EXISTS (SELECT 1 FROM unnest(r.memo_tokens) t WHERE t <> own)
                    OR (s.readback_key = 'LEDGER_ENTRY_ID' AND r.external_key IS NOT NULL AND r.external_key <> a.external_key))) THEN
    RETURN base || '{"result": "MISMATCH", "mismatch_fields": ["key"]}';
  END IF;
  -- 4. the complete entry against the approved version: exact, canonical, no tolerance
  rule := s.account_code_rule;
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_)
               AND entry_date <> (v.content->>'entry_date')::date) THEN
    f := f || 'entry_date'::text;
  END IF;
  IF (SELECT array_agg(DISTINCT currency ORDER BY currency) FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_))
     IS DISTINCT FROM (SELECT array_agg(DISTINCT upper(l->>'currency') ORDER BY upper(l->>'currency'))
                         FROM jsonb_array_elements(v.content->'lines') l) THEN
    f := f || 'currency'::text;
  END IF;
  IF (SELECT array_agg(public.tfai_account_canon(account_code, rule) ORDER BY public.tfai_account_canon(account_code, rule))
        FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_))
     IS DISTINCT FROM (SELECT array_agg(public.tfai_account_canon(l->>'account', rule) ORDER BY public.tfai_account_canon(l->>'account', rule))
                         FROM jsonb_array_elements(v.content->'lines') l) THEN
    f := f || 'account'::text;
  END IF;
  IF (SELECT array_agg(debit_minor || '/' || credit_minor ORDER BY debit_minor || '/' || credit_minor)
        FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_))
     IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM (
         SELECT CASE l->>'side' WHEN 'DEBIT' THEN (l->>'amount_minor') || '/0' ELSE '0/' || (l->>'amount_minor') END x
           FROM jsonb_array_elements(v.content->'lines') l) q) THEN
    f := f || 'amount'::text;
  END IF;
  IF (SELECT array_agg(x ORDER BY x) FROM (
        SELECT public.tfai_account_canon(account_code, rule) || '|' || debit_minor || '|' || credit_minor || '|' || currency x
          FROM public.tfai_ledger_row WHERE snapshot_id = s.id AND row_no = ANY (rows_)) q)
     IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM (
        SELECT public.tfai_account_canon(l->>'account', rule) || '|'
               || CASE l->>'side' WHEN 'DEBIT' THEN (l->>'amount_minor') || '|0' ELSE '0|' || (l->>'amount_minor') END
               || '|' || upper(l->>'currency') x
          FROM jsonb_array_elements(v.content->'lines') l) q) THEN
    f := f || 'lines'::text;
  END IF;
  IF cardinality(f) > 0 THEN
    RETURN base || jsonb_build_object('result', 'MISMATCH', 'mismatch_fields', to_jsonb(f));
  END IF;
  RETURN base || jsonb_build_object('result', 'MATCH', 'matched_rows',
    (SELECT jsonb_agg(jsonb_build_object('row_no', r.row_no, 'ledger_row_id', r.id) ORDER BY r.row_no)
       FROM public.tfai_ledger_row r WHERE r.snapshot_id = s.id AND r.row_no = ANY (rows_)));
END
$fn$;

-- evaluate every pending attestation of the snapshot's ledger that this snapshot has not yet seen
CREATE FUNCTION public.tfai_readback_run(p_snapshot uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_ledger_snapshot;
  r record;
  res jsonb;
  v_id uuid;
  v_refs jsonb;
  out jsonb := '[]'::jsonb;
BEGIN
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = p_snapshot;
  FOR r IN SELECT a.id att, a.proposal_id FROM public.tfai_posting_attestation a
             JOIN public.tfai_proposal p ON p.company_id = a.company_id AND p.id = a.proposal_id
                                        AND p.current_version_no = a.version_no
            WHERE p.status = 'POSTED_PENDING_VERIFICATION' AND a.ledger_identity = s.ledger_identity
              AND NOT EXISTS (SELECT 1 FROM public.tfai_readback b WHERE b.attestation_id = a.id AND b.snapshot_id = s.id)
            ORDER BY a.proposal_id
              FOR UPDATE OF p LOOP
    res := public.tfai_readback_compute(r.att, s.id);
    CONTINUE WHEN res IS NULL;
    INSERT INTO public.tfai_readback (company_id, proposal_id, attestation_id, snapshot_id, result, mismatch_fields,
                                      matched_rows, self_evidenced, ledger_identity, entry_key, evaluated_by)
    VALUES (s.company_id, r.proposal_id, r.att, s.id, res->>'result', res->'mismatch_fields', res->'matched_rows',
            (res->>'self_evidenced')::boolean, res->>'ledger_identity', res->>'entry_key', public.tfai_ctx_user_id())
    RETURNING id INTO v_id;
    v_refs := jsonb_build_object('snapshot_id', s.id, 'attestation_id', r.att, 'readback_id', v_id);
    CASE res->>'result'
      WHEN 'STALE' THEN
        PERFORM public.tfai_exc_raise_system('SNAPSHOT_STALE', 'INFO', 'PROPOSAL', r.proposal_id, v_refs);
      WHEN 'UNSUPPORTED' THEN
        PERFORM public.tfai_exc_raise_system('READBACK_UNSUPPORTED', 'MEDIUM', 'PROPOSAL', r.proposal_id, v_refs);
      WHEN 'DUPLICATE' THEN
        PERFORM public.tfai_exc_raise_system('READBACK_DUPLICATE', 'HIGH', 'PROPOSAL', r.proposal_id, v_refs);
      WHEN 'MISMATCH' THEN
        PERFORM public.tfai_exc_raise_system('READBACK_MISMATCH', 'HIGH', 'PROPOSAL', r.proposal_id,
                                             v_refs || jsonb_build_object('fields', res->'mismatch_fields'));
      WHEN 'MATCH' THEN
        PERFORM public.tfai_set_status(r.proposal_id, 'VERIFIED_POSTED');
        PERFORM public.tfai_audit('PROPOSAL_VERIFIED_POSTED', 'proposal:' || r.proposal_id, v_refs);
      ELSE NULL;  -- NO_MATCH: the export may not yet contain the entry
    END CASE;
    IF (res->>'self_evidenced')::boolean THEN
      PERFORM public.tfai_exc_raise_system('SELF_EVIDENCED', 'INFO', 'PROPOSAL', r.proposal_id, v_refs);
    END IF;
    PERFORM public.tfai_audit('READBACK_EVALUATED', 'proposal:' || r.proposal_id,
                              v_refs || jsonb_build_object('result', res->>'result'));
    out := out || jsonb_build_object('readback_id', v_id, 'proposal_id', r.proposal_id, 'attestation_id', r.att,
                                     'result', res->>'result', 'mismatch_fields', res->'mismatch_fields');
  END LOOP;
  RETURN out;
END
$fn$;

-- ---------------------------------------------------------------- tools
-- FC-04.02 import a ledger snapshot with the current designation's mapping, then evaluate (04.03)
CREATE FUNCTION public.tfai_tool_snapshot_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  src record;
  d public.tfai_ledger_designation;
  map public.tfai_csv_mapping;
  spec jsonb;
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
  v_asof timestamptz;
  v_basis text := coalesce(p->>'coverage_basis', '');
  v_ev uuid;
  v_start date;
  v_end date;
  v_lines text[];
  v_header text[];
  v_f text[];
  col jsonb := '{}'::jsonb;
  v_delim text;
  v_dec text;
  v_hrows int;
  v_form text;
  v_key_ok boolean;
  v_identity text;
  v_snap uuid := gen_random_uuid();
  v_count int := 0;
  v_cur text;
  v_raw text;
  v_debit bigint;
  v_credit bigint;
  v_group text;
  v_ext text;
  v_acct text;
  v_inv_no text;
  i int;
  n int := 0;
  r record;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  SELECT s.*, t.body INTO src FROM public.tfai_source_record s
    LEFT JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.id = public.tfai_uuid(p->>'source_id') FOR UPDATE OF s;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  IF src.processing_state <> 'EXTRACTED' OR src.body IS NULL THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- one snapshot per source; no text: refused
  END IF;
  SELECT * INTO d FROM public.tfai_ledger_designation WHERE superseded_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-LEDGER-UNDESIGNATED' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO map FROM public.tfai_csv_mapping WHERE id = d.snapshot_mapping_id AND kind = 'LEDGER_SNAPSHOT';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  spec := map.spec;
  BEGIN
    v_asof := (p->>'as_of')::timestamptz;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-SNAPSHOT-ASOF' USING ERRCODE = 'TFA01';
  END;
  IF v_asof IS NULL OR v_asof > src.uploaded_at THEN RAISE EXCEPTION 'E-SNAPSHOT-ASOF' USING ERRCODE = 'TFA01'; END IF;
  IF v_basis NOT IN ('EXPORT_HEADER', 'EVIDENCE_SOURCE', 'DECLARED') THEN
    RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  v_delim := coalesce(spec->>'delimiter', ',');
  v_dec := coalesce(spec->>'decimal_separator', '.');
  v_hrows := coalesce((spec->>'header_rows')::int, 0);
  v_lines := regexp_split_to_array(regexp_replace(src.body, E'\r\n?', E'\n', 'g'), E'\n');
  -- coverage period: export header via the mapping, a linked evidence source, or typed by the uploader
  IF v_basis = 'EXPORT_HEADER' THEN
    IF NOT spec ? 'period_start_label' THEN RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01'; END IF;
    FOR i IN 1 .. least(v_hrows, cardinality(v_lines)) LOOP
      v_f := public.tfai_csv_fields(v_lines[i], v_delim);
      IF cardinality(v_f) >= 2 AND lower(btrim(v_f[1])) = lower(spec->>'period_start_label') THEN
        v_start := public.tfai_parse_date(btrim(v_f[2]), spec->>'date_format');
      ELSIF cardinality(v_f) >= 2 AND lower(btrim(v_f[1])) = lower(spec->>'period_end_label') THEN
        v_end := public.tfai_parse_date(btrim(v_f[2]), spec->>'date_format');
      END IF;
    END LOOP;
  ELSE
    BEGIN
      v_start := (p->>'period_start')::date;
      v_end := (p->>'period_end')::date;
    EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01';
    END;
    IF v_basis = 'EVIDENCE_SOURCE' THEN
      SELECT id INTO v_ev FROM public.tfai_source_record WHERE id = public.tfai_uuid(p->>'coverage_evidence_source_id')
         AND id <> src.id;
      IF NOT FOUND THEN RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01'; END IF;
    END IF;
  END IF;
  IF v_start IS NULL OR v_end IS NULL OR v_start > v_end OR v_end > (v_asof AT TIME ZONE 'UTC')::date + 1 THEN
    RAISE EXCEPTION 'E-SNAPSHOT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  IF cardinality(v_lines) <= v_hrows THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  v_header := public.tfai_csv_fields(v_lines[v_hrows + 1], v_delim);
  FOR i IN 1 .. cardinality(v_header) LOOP
    col := col || jsonb_build_object(lower(btrim(v_header[i])), i);
  END LOOP;
  FOR r IN SELECT key, value FROM jsonb_each_text(spec) WHERE key LIKE '%\_column' LOOP
    IF NOT col ? lower(btrim(r.value)) THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
  END LOOP;
  -- form (D2-R): the readback key, a declared entry identity and the lines the comparison needs
  v_key_ok := CASE d.readback_key WHEN 'LEDGER_ENTRY_ID' THEN spec ? 'external_key_column' ELSE spec ? 'memo_column' END;
  v_identity := spec->>'entry_identity';
  IF v_identity IS NULL OR NOT v_key_ok
     OR (d.readback_key = 'TFAI_REFERENCE_IN_MEMO' AND v_identity <> 'GROUP_COLUMN')
     OR (v_identity = 'EXTERNAL_KEY' AND d.readback_key <> 'LEDGER_ENTRY_ID') THEN
    v_form := 'UNSUPPORTED';
  ELSIF spec ? 'account_column' AND spec ? 'debit_column' THEN
    v_form := 'JOURNAL_LINES';
  ELSIF spec ? 'invoice_number_column' AND spec ? 'invoice_total_column' THEN
    v_form := 'INVOICE_LIST';
  ELSE
    v_form := 'UNSUPPORTED';
  END IF;
  FOR i IN v_hrows + 2 .. cardinality(v_lines) LOOP
    IF btrim(v_lines[i]) <> '' THEN v_count := v_count + 1; END IF;
  END LOOP;
  INSERT INTO public.tfai_ledger_snapshot (company_id, id, designation_id, ledger_identity, readback_key, source_id,
    mapping_id, as_of, period_start, period_end, coverage_basis, coverage_evidence_source_id, uploaded_by, uploaded_at,
    imported_by, form, entry_identity, account_code_rule, row_count, source_identity_state)
  VALUES (v_cid, v_snap, d.id, d.ledger_identity, d.readback_key, src.id, map.id, v_asof, v_start, v_end, v_basis, v_ev,
          src.uploaded_by_id, src.uploaded_at, public.tfai_ctx_user_id(), v_form, v_identity,
          coalesce(spec->>'account_code_rule', 'EXACT'), v_count, src.identity_state);
  -- rows: any parse error aborts the whole import; nothing is truncated into a false key
  FOR i IN v_hrows + 2 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) < cardinality(v_header) THEN RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01'; END IF;
    n := n + 1;
    v_cur := CASE WHEN spec ? 'currency_column' THEN upper(btrim(v_f[(col->>lower(spec->>'currency_column'))::int]))
                  ELSE coalesce(prof.fields->>'functional_currency', 'CAD') END;
    PERFORM 1 FROM public.tfai_currency WHERE code = v_cur;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01'; END IF;
    v_group := CASE WHEN spec ? 'group_column' THEN nullif(btrim(v_f[(col->>lower(spec->>'group_column'))::int]), '') END;
    v_ext := CASE WHEN spec ? 'external_key_column'
                  THEN nullif(btrim(v_f[(col->>lower(spec->>'external_key_column'))::int]), '') END;
    v_acct := CASE WHEN spec ? 'account_column' THEN btrim(v_f[(col->>lower(spec->>'account_column'))::int]) END;
    v_inv_no := CASE WHEN spec ? 'invoice_number_column'
                     THEN nullif(btrim(v_f[(col->>lower(spec->>'invoice_number_column'))::int]), '') END;
    IF length(v_group) > 120 OR length(v_ext) > 120 OR length(v_acct) > 120 OR length(v_inv_no) > 60 THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
    END IF;
    v_debit := NULL;
    v_credit := NULL;
    IF spec ? 'debit_column' THEN
      v_raw := btrim(v_f[(col->>lower(spec->>'debit_column'))::int]);
      v_debit := CASE WHEN v_raw = '' THEN 0 ELSE public.tfai_parse_minor(replace(v_raw, v_dec, '.'), v_cur) END;
      v_raw := btrim(v_f[(col->>lower(spec->>'credit_column'))::int]);
      v_credit := CASE WHEN v_raw = '' THEN 0 ELSE public.tfai_parse_minor(replace(v_raw, v_dec, '.'), v_cur) END;
      IF v_debit < 0 OR v_credit < 0 THEN RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01'; END IF;
    END IF;
    v_raw := CASE WHEN spec ? 'memo_column' THEN v_f[(col->>lower(spec->>'memo_column'))::int] ELSE '' END;
    INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, row_no, entry_group_key, external_key, entry_date,
      account_code, debit_minor, credit_minor, currency, memo, memo_tokens, invoice_number, invoice_date,
      invoice_total_minor, invoice_tax_minor)
    VALUES (v_cid, v_snap, n, v_group, v_ext,
      public.tfai_parse_date(btrim(v_f[(col->>lower(spec->>'date_column'))::int]), spec->>'date_format'),
      v_acct, v_debit, v_credit, v_cur,
      left(public.tfai_mask_digits(btrim(v_raw)), 500),  -- tokens are read before masking
      public.tfai_memo_tokens(v_raw), v_inv_no,
      CASE WHEN spec ? 'invoice_date_column' THEN public.tfai_parse_date(
        btrim(v_f[(col->>lower(spec->>'invoice_date_column'))::int]), spec->>'date_format') END,
      CASE WHEN spec ? 'invoice_total_column' THEN public.tfai_parse_minor(
        replace(btrim(v_f[(col->>lower(spec->>'invoice_total_column'))::int]), v_dec, '.'), v_cur) END,
      CASE WHEN spec ? 'invoice_tax_column' THEN public.tfai_parse_minor(
        replace(btrim(v_f[(col->>lower(spec->>'invoice_tax_column'))::int]), v_dec, '.'), v_cur) END);
  END LOOP;
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'ledger snapshot imported');
  PERFORM public.tfai_audit('SNAPSHOT_IMPORTED', 'snapshot:' || v_snap,
    jsonb_build_object('source_id', src.id, 'rows', n, 'form', v_form, 'as_of', v_asof, 'coverage_basis', v_basis,
                       'source_identity', src.identity_state));
  RETURN jsonb_build_object('snapshot_id', v_snap, 'form', v_form, 'row_count', n,
                            'fresh_source', src.identity_state <> 'EXACT_DUPLICATE',
                            'readbacks', public.tfai_readback_run(v_snap));
END
$fn$;

CREATE FUNCTION public.tfai_snapshot_json(s public.tfai_ledger_snapshot) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('snapshot_id', s.id, 'source_id', s.source_id, 'designation_id', s.designation_id,
           'ledger_identity', s.ledger_identity, 'as_of', s.as_of,
           'age_seconds', greatest(0, floor(extract(epoch FROM now() - s.as_of)))::bigint,
           'period_start', s.period_start, 'period_end', s.period_end, 'coverage_basis', s.coverage_basis,
           'coverage_evidence_source_id', s.coverage_evidence_source_id, 'uploaded_by', s.uploaded_by,
           'uploaded_at', s.uploaded_at, 'imported_by', s.imported_by, 'form', s.form, 'entry_identity', s.entry_identity,
           'row_count', s.row_count, 'fresh_source', s.source_identity_state <> 'EXACT_DUPLICATE',
           'designation_superseded', EXISTS (SELECT 1 FROM public.tfai_ledger_designation d
                                              WHERE d.id = s.designation_id AND d.superseded_at IS NOT NULL))
$fn$;

CREATE FUNCTION public.tfai_tool_snapshot_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_ledger_snapshot;
BEGIN
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = public.tfai_uuid(p->>'snapshot_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_snapshot_json(s) || CASE WHEN (p->>'include_rows')::boolean IS TRUE THEN jsonb_build_object('rows',
    (SELECT coalesce(jsonb_agg(jsonb_build_object('ledger_row_id', r.id, 'row_no', r.row_no, 'entry_group_key', r.entry_group_key,
              'external_key', r.external_key, 'entry_date', r.entry_date, 'account_code', r.account_code,
              'debit_minor', r.debit_minor, 'credit_minor', r.credit_minor, 'currency', r.currency, 'memo', r.memo,
              'references', to_jsonb(r.memo_tokens)) ORDER BY r.row_no), '[]')
       FROM public.tfai_ledger_row r WHERE r.snapshot_id = s.id)) ELSE '{}'::jsonb END;
END
$fn$;

CREATE FUNCTION public.tfai_tool_readback_evaluate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_ledger_snapshot;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  SELECT * INTO s FROM public.tfai_ledger_snapshot WHERE id = public.tfai_uuid(p->>'snapshot_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_designation WHERE id = s.designation_id AND superseded_at IS NOT NULL) THEN
    RETURN jsonb_build_object('snapshot_id', s.id, 'designation_superseded', true, 'readbacks', '[]'::jsonb);
  END IF;
  RETURN jsonb_build_object('snapshot_id', s.id, 'designation_superseded', false, 'readbacks', public.tfai_readback_run(s.id));
END
$fn$;

CREATE FUNCTION public.tfai_tool_readback_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p->>'proposal_id');
BEGIN
  PERFORM 1 FROM public.tfai_proposal WHERE id = v_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('proposal_id', v_id, 'readbacks', (
    SELECT coalesce(jsonb_agg(jsonb_build_object('readback_id', b.id, 'snapshot_id', b.snapshot_id,
             'attestation_id', b.attestation_id, 'confirmation_id', a.confirmation_id, 'external_key', a.external_key,
             'result', b.result, 'mismatch_fields', b.mismatch_fields, 'matched_rows', b.matched_rows,
             'self_evidenced', b.self_evidenced, 'evaluated_at', b.evaluated_at, 'snapshot', public.tfai_snapshot_json(s))
             ORDER BY b.evaluated_at, b.id), '[]')
      FROM public.tfai_readback b
      JOIN public.tfai_posting_attestation a ON a.company_id = b.company_id AND a.id = b.attestation_id
      JOIN public.tfai_ledger_snapshot s ON s.company_id = b.company_id AND s.id = b.snapshot_id
     WHERE b.proposal_id = v_id));
END
$fn$;

-- FC-05.11 VERIFIED_POSTED → RECONCILED once the linked bank line is MATCHED or RESOLVED_DIFFERENCE
CREATE FUNCTION public.tfai_tool_proposal_reconcile(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  pr := public.tfai_lock_proposal(p);
  IF pr.status <> 'VERIFIED_POSTED' OR NOT public.tfai_bank_settled(pr.id) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_set_status(pr.id, 'RECONCILED');
  PERFORM public.tfai_audit('PROPOSAL_RECONCILED', 'proposal:' || pr.id, '{}'::jsonb);
  RETURN public.tfai_proposal_json(pr.id);
END
$fn$;

-- ---------------------------------------------------------------- guards
-- a readback is stored only as the deterministic function computes it, now
CREATE FUNCTION public.tfai_readback_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  res jsonb := public.tfai_readback_compute(NEW.attestation_id, NEW.snapshot_id);
BEGIN
  IF res IS NULL OR (res->>'proposal_id')::uuid <> NEW.proposal_id OR res->>'result' <> NEW.result
     OR res->'mismatch_fields' <> NEW.mismatch_fields OR res->'matched_rows' <> NEW.matched_rows
     OR (res->>'self_evidenced')::boolean <> NEW.self_evidenced OR res->>'ledger_identity' <> NEW.ledger_identity
     OR res->>'entry_key' IS DISTINCT FROM NEW.entry_key THEN
    RAISE EXCEPTION 'E-READBACK-GUARD' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- VERIFIED_POSTED only with a MATCH readback of the attested version; RECONCILED only when settled
CREATE FUNCTION public.tfai_proposal_posted_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.status = 'VERIFIED_POSTED' AND NOT EXISTS (
       SELECT 1 FROM public.tfai_readback b JOIN public.tfai_posting_attestation a
           ON a.company_id = b.company_id AND a.id = b.attestation_id
        WHERE b.company_id = NEW.company_id AND b.proposal_id = NEW.id AND b.result = 'MATCH'
          AND a.version_no = NEW.current_version_no) THEN
    RAISE EXCEPTION 'E-READBACK-GUARD' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.status = 'RECONCILED' AND NOT public.tfai_bank_settled(NEW.id) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_memo_tokens', 'tfai_account_canon', 'tfai_bank_settled', 'tfai_readback_compute',
                'tfai_readback_run', 'tfai_tool_snapshot_import', 'tfai_snapshot_json', 'tfai_tool_snapshot_get',
                'tfai_tool_readback_evaluate', 'tfai_tool_readback_list', 'tfai_tool_proposal_reconcile') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_readback_guard(), public.tfai_proposal_posted_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_readback_guard(), public.tfai_proposal_posted_guard() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_readback_guard BEFORE INSERT ON public.tfai_readback
  FOR EACH ROW EXECUTE FUNCTION public.tfai_readback_guard();
CREATE TRIGGER tfai_proposal_posted_guard BEFORE UPDATE OF status ON public.tfai_proposal
  FOR EACH ROW WHEN (NEW.status IS DISTINCT FROM OLD.status AND NEW.status IN ('VERIFIED_POSTED', 'RECONCILED'))
  EXECUTE FUNCTION public.tfai_proposal_posted_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_readback_guard(), public.tfai_proposal_posted_guard() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, description) VALUES
  ('snapshot_import', 'tfai_tool_snapshot_import', 'DENY_SNAPSHOT_IMPORT', 'source', 'source_id', false,
   'Import a ledger snapshot (LEDGER_SNAPSHOT source, designated mapping, as_of and coverage period) and evaluate readback.'),
  ('snapshot_get', 'tfai_tool_snapshot_get', 'DENY_SNAPSHOT_READ', 'snapshot', 'snapshot_id', true,
   'Snapshot age, uploader, coverage basis and form; optionally its rows.'),
  ('readback_evaluate', 'tfai_tool_readback_evaluate', 'DENY_READBACK_EVALUATE', 'snapshot', 'snapshot_id', false,
   'Evaluate pending attestations against a snapshot of the current designation (deterministic, no tolerance).'),
  ('readback_list', 'tfai_tool_readback_list', 'DENY_READBACK_READ', 'proposal', 'proposal_id', true,
   'Readback results of a proposal with linked source, confirmation, attestation and ledger rows.'),
  ('proposal_reconcile', 'tfai_tool_proposal_reconcile', 'DENY_PROPOSAL_RECONCILE', 'proposal', 'proposal_id', false,
   'VERIFIED_POSTED to RECONCILED once the linked bank line is MATCHED or RESOLVED_DIFFERENCE.');
