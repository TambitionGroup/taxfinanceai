-- WP-03 increment B, K3 side: the CSV parser over verified bytes, statement verification (BNK-003) and the end of the
-- verbatim text store (FSD 1.0 Part B FU-3 item 4, FU-25 item 5; Annex B §4 "PARSER path"; INT-002, INT-014, INT-015, BNK-003,
-- NFR-020; closes the Owner-recorded deviation WP01-REV-001; decision TFAI-DEC-R1A-002; build note D-7 to D-9).
--
--   text stream            the verifier hands K3 the text of a text original (CSV, TXT) and K3 checks that its SHA-256
--                          and size are the receipt's. K3 now keeps only the MASKED form of that text
--                          (tfai_source_record.text_basis = ORIGINAL_MASKED), never the verbatim original: masking is
--                          deterministic, so the stored text is a function of the verified bytes. The text scan reads
--                          the unmasked text in memory before it is masked. Rows written before WP-03 are not changed
--                          (product rule 5); text_basis is NULL on them. For each line that masking changes, K3 keeps
--                          the SHA-256 of the unmasked line with the company id (line_digests), the same form as the
--                          R0 line identity, so that two lines that differ only in masked digits keep distinct
--                          identities (S03R-04).
--   public.tfai_parser     the parser registry: id, version, format, the SHA-256 of the definitions of the functions
--                          that make up the parser, status. Rows are installed by this migration only. A parser whose
--                          functions no longer hash to the registered value does not run (E-PARSER-CODE).
--   imports                statement_import and snapshot_import parse the masked text with the registered mapping. A
--                          cell the parse needs that masking changed (a date written DDMMYYYY or DD-MM-YYYY, an integer
--                          amount or key of 8 or more digits) is refused with E-PARSER-FORMAT {reason MASKED, row,
--                          column}: the import never parses a masked value. Such a file is read on the full-bytes path
--                          (agent_parse_source, increment E). Each import then records one PARSER extraction record:
--                          BOUND to the verified Processed copy, method_version CSV@1, one value per parsed figure with
--                          its CSV row.
--   BNK-003                every imported statement is checked: opening + lines = closing (TOTALS), every line date
--                          inside the period (PERIOD), opening = closing of the previous statement of the account and
--                          closing = opening of the next one (CONTINUITY). A failure raises BALANCE_MISMATCH or
--                          CONTINUITY_GAP (HIGH) on the statement; its values stay EXTRACTED, and a PARSER value is
--                          usable only while no such exception of its statement is open. A statement read on the host
--                          path that fails TOTALS or PERIOD raises BALANCE_MISMATCH on its source.
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 12.

-- ---------------------------------------------------------------------------- 1. columns and tables
-- the basis of the stored text of a source; set once, by K3, when the source is verified
ALTER TABLE public.tfai_source_record ADD COLUMN text_basis text
  CHECK (text_basis IN ('ORIGINAL_MASKED', 'DERIVED_MASKED'));
-- per line that masking changed: {"<line number>": sha256('tfai-row-v1|<company>|<unmasked line>')}; set with text_basis
ALTER TABLE public.tfai_source_record ADD COLUMN line_digests jsonb
  CHECK (line_digests IS NULL OR jsonb_typeof(line_digests) = 'object');
-- the CSV row a parsed line came from (the locator of its values); NULL on rows imported before WP-03
ALTER TABLE public.tfai_txn_line ADD COLUMN source_row integer CHECK (source_row > 1);
ALTER TABLE public.tfai_ledger_row ADD COLUMN source_row integer CHECK (source_row > 0);
-- a PARSER record names the statement or ledger snapshot it was parsed into
ALTER TABLE public.tfai_extraction_record ADD COLUMN statement_id uuid, ADD COLUMN snapshot_id uuid,
  ADD FOREIGN KEY (company_id, statement_id) REFERENCES public.tfai_statement (company_id, id),
  ADD FOREIGN KEY (company_id, snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id),
  ADD CONSTRAINT tfai_extraction_record_parsed_into
    CHECK ((method = 'PARSER') = (num_nonnulls(statement_id, snapshot_id) = 1));
CREATE UNIQUE INDEX tfai_extraction_record_statement ON public.tfai_extraction_record (company_id, statement_id)
  WHERE statement_id IS NOT NULL;
CREATE UNIQUE INDEX tfai_extraction_record_snapshot ON public.tfai_extraction_record (company_id, snapshot_id)
  WHERE snapshot_id IS NOT NULL;
-- a parsed statement or ledger export has one value per figure: more than the host path's 2000
ALTER TABLE public.tfai_extracted_value DROP CONSTRAINT tfai_extracted_value_ord_check;
ALTER TABLE public.tfai_extracted_value ADD CONSTRAINT tfai_extracted_value_ord_check CHECK (ord BETWEEN 1 AND 200000);

CREATE TABLE public.tfai_parser (
  id text NOT NULL CHECK (id ~ '^[A-Z][A-Z0-9_]{1,30}$'),
  version integer NOT NULL CHECK (version >= 1),
  format text NOT NULL CHECK (format IN ('CSV', 'TXT')),
  functions text[] NOT NULL CHECK (cardinality(functions) BETWEEN 1 AND 40),
  code_sha256 text NOT NULL CHECK (code_sha256 ~ '^[0-9a-f]{64}$'),
  status text NOT NULL CHECK (status IN ('ACTIVE', 'RETIRED')),
  installed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (id, version)
);
CREATE UNIQUE INDEX tfai_parser_one_active ON public.tfai_parser (id) WHERE status = 'ACTIVE';
INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_parser', 'BUSINESS_HISTORY', NULL);
REVOKE ALL ON public.tfai_parser FROM PUBLIC;
GRANT SELECT ON public.tfai_parser TO tfai_svc, tfai_app;

-- exception evidence of the statement checks
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('check'), ('opening_minor'), ('other_closing_minor'),
  ('lines_outside');

-- the K3 functions read the parsed rows they record (forced RLS: a read policy for the function owner)
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_statement', 'tfai_ledger_snapshot', 'tfai_ledger_row', 'tfai_account'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_svc USING (true)', t || '_svc_select', t);
  END LOOP;
END
$do$;
GRANT SELECT ON public.tfai_statement, public.tfai_txn_line, public.tfai_ledger_snapshot, public.tfai_ledger_row,
  public.tfai_account TO tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 2. masking keeps TFAI references
-- A TFAI reference (TFAI-<uuid>-v<n>, written by the user into a ledger memo) carries no account number. It is kept
-- whole, as the UUID inside it already was, so that the ledger readback still finds it in a masked memo.
CREATE OR REPLACE FUNCTION public.tfai_mask_kept() RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT '(?<![A-Za-z0-9_-])TFAI-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-v[1-9][0-9]{0,8}(?![A-Za-z0-9_-])'
      || '|(?<![0-9A-Za-z-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![0-9A-Za-z-])'
      || '|(?<![0-9-])[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])(?![0-9]|-[0-9])'
      || '|(?<![0-9])[0-9]{9}RT[0-9]{4}(?![0-9])'
      || '|(?<![0-9A-Za-z])(?:[0-9a-f]{64}|[0-9a-f]{40})(?![0-9A-Za-z])'
$fn$;

-- ---------------------------------------------------------------------------- 3. the stored text
-- text_basis and line_digests: NULL at insert; set once with the verification (PENDING -> VERIFIED), never changed after
CREATE FUNCTION public.tfai_source_text_basis_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.text_basis IS NOT NULL OR NEW.line_digests IS NOT NULL THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  ELSIF (NEW.text_basis IS DISTINCT FROM OLD.text_basis OR NEW.line_digests IS DISTINCT FROM OLD.line_digests)
        AND NOT (OLD.text_basis IS NULL AND OLD.integrity_state = 'PENDING' AND NEW.integrity_state = 'VERIFIED') THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- The registration (H-2 verify commit, as amended): the text of a text original, checked against the receipt as
-- before, is scanned unmasked in memory and then stored masked; a derived text (PDF) was already masked. The patch is
-- applied to the installed definition and fails if an anchor is not found exactly once.
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  v_fail text;
$a$, $a$  v_fail text;
  v_basis text;
  v_digests jsonb;
$a$,
    $a$    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    IF v_text_sha <> v_sha THEN
      v_text := public.tfai_mask_digits(v_text);
      v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    END IF;
$a$, $a$    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    -- WP-03 (WP01-REV-001, NFR-020): K3 keeps no verbatim original. The scan reads the text before masking, in memory;
    -- a text original (its hash is the receipt's) is stored masked as ORIGINAL_MASKED, a derived text as DERIVED_MASKED
    v_scan := public.tfai_scan(v_text);
    v_basis := CASE WHEN v_text_sha = v_sha THEN 'ORIGINAL_MASKED' ELSE 'DERIVED_MASKED' END;
    -- S03R-04: the line identity keeps the digits masking removes, as a hash of the unmasked line (never the line)
    IF v_basis = 'ORIGINAL_MASKED' THEN
      SELECT jsonb_object_agg(u.n::text, encode(sha256(convert_to(concat_ws('|', 'tfai-row-v1', v_cid, u.l), 'UTF8')), 'hex'))
        INTO v_digests
        FROM unnest(regexp_split_to_array(regexp_replace(v_text, E'\r\n?', E'\n', 'g'), E'\n')) WITH ORDINALITY u(l, n)
       WHERE public.tfai_mask_digits(u.l) <> u.l;
    END IF;
    v_text := public.tfai_mask_digits(v_text);
    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
$a$,
    $a$related_source_id = v_related, extracted_text_sha256 = v_text_sha,$a$,
    $a$related_source_id = v_related, extracted_text_sha256 = v_text_sha, text_basis = v_basis,
         line_digests = v_digests,$a$,
    $a$    v_scan := public.tfai_scan(v_text);
    FOR k IN$a$, $a$    FOR k IN$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_op_source_verify_commit(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_op_source_verify_commit: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- S03R-05, as amended: the parsed text of a CSV source is its verified original (rows written before WP-03), or the
-- masked form of it that K3 stored at verification (ORIGINAL_MASKED). Either way the body still hashes to its key,
-- and a masked body has no run left that the masking step would mask (NFR-020 (b)).
CREATE OR REPLACE FUNCTION public.tfai_source_csv_check(p_source uuid) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM 1 FROM public.tfai_source_record s
    JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.id = p_source AND s.integrity_state = 'VERIFIED' AND s.kind IN ('STATEMENT_CSV', 'LEDGER_SNAPSHOT')
     AND encode(sha256(convert_to(t.body, 'UTF8')), 'hex') = t.sha256 AND t.char_count = length(t.body)
     AND CASE WHEN s.text_basis IS NULL
              THEN s.extracted_text_sha256 = s.blob_sha256 AND octet_length(convert_to(t.body, 'UTF8')) = s.size_bytes
              ELSE s.text_basis = 'ORIGINAL_MASKED' AND cardinality(public.tfai_digit_runs(t.body)) = 0 END;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;

-- the refusal detail of E-PARSER-FORMAT names the reason, the row and the column
CREATE OR REPLACE FUNCTION public.tfai_refusal_detail(p_detail text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  j jsonb;
BEGIN
  IF p_detail IS NULL OR p_detail !~ '^\{"[a-z_]+": ' THEN RETURN '{}'::jsonb; END IF;
  j := p_detail::jsonb;  -- set only by tfai_field_require and tfai_refuse, always a JSON object
  RETURN coalesce((SELECT jsonb_object_agg(k, CASE WHEN jsonb_typeof(j->k) = 'string' THEN to_jsonb(left(j->>k, 64))
                                                   ELSE j->k END)
                   FROM unnest(ARRAY['rule', 'field', 'param', 'fields', 'version_no', 'reason', 'row', 'column']) k
                  WHERE j ? k), '{}'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 4. the parser registry
-- the SHA-256 of the definitions of a parser's functions, in the registered order
CREATE FUNCTION public.tfai_parser_code_sha256(p_functions text[]) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(string_agg(pg_get_functiondef(f::regprocedure), E'\n' ORDER BY n), 'UTF8')), 'hex')
    FROM unnest(p_functions) WITH ORDINALITY u(f, n)
$fn$;

-- the active version of a parser, as <id>@<version>, if its code is the registered code; otherwise refused
CREATE FUNCTION public.tfai_parser_current(p_id text) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_parser;
BEGIN
  SELECT * INTO r FROM public.tfai_parser WHERE id = p_id AND status = 'ACTIVE';
  IF NOT FOUND OR public.tfai_parser_code_sha256(r.functions) IS DISTINCT FROM r.code_sha256 THEN
    RAISE EXCEPTION 'E-PARSER-CODE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN r.id || '@' || r.version;
END
$fn$;

-- the first cell the parse needs that masking changed: {row, column}, or NULL. Only a text stored masked from an
-- original that masking changed can have one; a masked run is **** followed by four digits.
CREATE FUNCTION public.tfai_parser_masked_cell(p_source uuid, p_spec jsonb, p_header_rows int, p_columns text[])
  RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
  v_lines text[];
  v_header text[];
  v_f text[];
  v_delim text := coalesce(p_spec->>'delimiter', ',');
  col jsonb := '{}'::jsonb;
  k text;
  i int;
  j int;
BEGIN
  SELECT r.text_basis, r.extracted_text_sha256, r.blob_sha256, t.body INTO s FROM public.tfai_source_record r
    JOIN public.tfai_source_text t ON t.company_id = r.company_id AND t.sha256 = r.extracted_text_sha256
   WHERE r.id = p_source;
  IF NOT FOUND OR s.text_basis IS DISTINCT FROM 'ORIGINAL_MASKED' OR s.extracted_text_sha256 = s.blob_sha256 THEN
    RETURN NULL;
  END IF;
  v_lines := regexp_split_to_array(regexp_replace(s.body, E'\r\n?', E'\n', 'g'), E'\n');
  -- header rows of a ledger export: the period labels and their values
  FOR i IN 1 .. least(p_header_rows, cardinality(v_lines)) LOOP
    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) >= 2 AND lower(btrim(v_f[1])) IN (lower(p_spec->>'period_start_label'),
                                                          lower(p_spec->>'period_end_label'))
       AND v_f[2] ~ '\*{4}[0-9]{4}' THEN
      RETURN jsonb_build_object('row', i, 'column', left(btrim(v_f[1]), 64));
    END IF;
  END LOOP;
  IF cardinality(v_lines) <= p_header_rows THEN RETURN NULL; END IF;
  v_header := public.tfai_csv_fields(v_lines[p_header_rows + 1], v_delim);
  FOR i IN 1 .. cardinality(v_header) LOOP
    col := col || jsonb_build_object(lower(btrim(v_header[i])), i);
  END LOOP;
  FOR i IN p_header_rows + 2 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '' OR v_lines[i] !~ '\*{4}[0-9]{4}';
    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    FOREACH k IN ARRAY p_columns LOOP
      CONTINUE WHEN NOT p_spec ? k;
      j := (col->>lower(btrim(p_spec->>k)))::int;
      IF j IS NOT NULL AND j <= cardinality(v_f) AND v_f[j] ~ '\*{4}[0-9]{4}' THEN
        RETURN jsonb_build_object('row', i, 'column', left(btrim(v_header[j]), 64));
      END IF;
    END LOOP;
  END LOOP;
  RETURN NULL;
END
$fn$;

-- refuses the parse when a needed cell was changed by masking (E-PARSER-FORMAT {reason MASKED, row, column})
CREATE FUNCTION public.tfai_parser_masked_refuse(p_source uuid, p_spec jsonb, p_header_rows int, p_columns text[])
  RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cell jsonb := public.tfai_parser_masked_cell(p_source, p_spec, p_header_rows, p_columns);
BEGIN
  IF v_cell IS NOT NULL THEN
    PERFORM public.tfai_refuse('E-PARSER-FORMAT', jsonb_build_object('reason', 'MASKED') || v_cell);
  END IF;
END
$fn$;

-- an amount in minor units as a decimal text (the currency's exponent)
CREATE FUNCTION public.tfai_minor_decimal(p_minor bigint, p_currency text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT round(p_minor::numeric / (10::numeric ^ c.exponent), c.exponent)::text
    FROM public.tfai_currency c WHERE c.code = p_currency
$fn$;

-- ---------------------------------------------------------------------------- 5. statement checks and PARSER records
-- a K3 check exception (one open exception per subject, code and evidence)
CREATE FUNCTION public.tfai_check_raise(p_company uuid, p_code text, p_subject_type text, p_subject uuid,
                                        p_refs jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id uuid;
BEGIN
  SELECT e.id INTO v_id FROM public.tfai_exception e
   WHERE e.company_id = p_company AND e.subject_type = p_subject_type AND e.subject_id = p_subject AND e.code = p_code
     AND e.status = 'OPEN' AND e.evidence_refs = p_refs;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  INSERT INTO public.tfai_exception (id, company_id, code, risk, subject_type, subject_id, evidence_refs,
                                     raised_by_kind, raised_by_id, status, raised_at, resolution_reason,
                                     resolution_evidence)
  VALUES (gen_random_uuid(), p_company, p_code, 'HIGH', p_subject_type, p_subject, p_refs, 'SYSTEM', NULL, 'OPEN',
          now(), '', '')
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, NULL, 'SYSTEM', 'EXCEPTION_RAISED', 'exception:' || v_id,
          jsonb_build_object('code', p_code, 'risk', 'HIGH', 'origin', 'STATEMENT_CHECK',
                             'subject', lower(p_subject_type) || ':' || p_subject));
  RETURN v_id;
END
$fn$;

-- BNK-003 over an imported statement (FU-25 item 5): TOTALS (from the import), PERIOD and CONTINUITY with the previous
-- and the next statement of the account (periods that do not overlap). PERIOD and CONTINUITY failures raise their
-- exceptions here when p_raise (the import raised the TOTALS one); a gap with the next statement is raised on the next
-- statement. Returns {check_set, passed[], failed[{check, ...}]} for this statement.
CREATE FUNCTION public.tfai_statement_verify_do(p_company uuid, p_statement uuid, p_raise boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  st public.tfai_statement;
  pv public.tfai_statement;
  nx public.tfai_statement;
  v_out int;
  passed text[] := '{}';
  failed jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  SELECT * INTO st FROM public.tfai_statement WHERE company_id = p_company AND id = p_statement;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF st.balance_state = 'BALANCED' THEN
    passed := passed || 'TOTALS'::text;
  ELSE
    failed := failed || jsonb_build_object('check', 'TOTALS', 'computed_closing_minor', st.computed_closing_minor,
                                           'closing_minor', st.closing_minor);
  END IF;
  SELECT count(*) INTO v_out FROM public.tfai_txn_line
   WHERE company_id = p_company AND statement_id = st.id AND (posted_on < st.period_start OR posted_on > st.period_end);
  IF v_out = 0 THEN
    passed := passed || 'PERIOD'::text;
  ELSE
    failed := failed || jsonb_build_object('check', 'PERIOD', 'lines_outside', v_out);
    IF p_raise THEN PERFORM public.tfai_check_raise(p_company, 'BALANCE_MISMATCH', 'STATEMENT', st.id,
      jsonb_build_object('check', 'PERIOD', 'period_from', st.period_start, 'period_to', st.period_end,
                         'lines_outside', v_out)); END IF;
  END IF;
  SELECT * INTO pv FROM public.tfai_statement
   WHERE company_id = p_company AND account_id = st.account_id AND id <> st.id AND period_end < st.period_start
   ORDER BY period_end DESC, imported_at DESC, id DESC LIMIT 1;
  SELECT * INTO nx FROM public.tfai_statement
   WHERE company_id = p_company AND account_id = st.account_id AND id <> st.id AND period_start > st.period_end
   ORDER BY period_start, imported_at DESC, id DESC LIMIT 1;
  IF pv.id IS NULL OR pv.closing_minor = st.opening_minor THEN
    passed := passed || 'CONTINUITY'::text;
  ELSE
    failed := failed || jsonb_build_object('check', 'CONTINUITY', 'other_statement_id', pv.id,
                                           'opening_minor', st.opening_minor, 'other_closing_minor', pv.closing_minor);
    IF p_raise THEN PERFORM public.tfai_check_raise(p_company, 'CONTINUITY_GAP', 'STATEMENT', st.id,
      jsonb_build_object('other_statement_id', pv.id, 'opening_minor', st.opening_minor,
                         'other_closing_minor', pv.closing_minor, 'difference_minor', st.opening_minor - pv.closing_minor,
                         'currency', st.currency)); END IF;
  END IF;
  IF p_raise AND nx.id IS NOT NULL AND nx.opening_minor <> st.closing_minor THEN
    PERFORM public.tfai_check_raise(p_company, 'CONTINUITY_GAP', 'STATEMENT', nx.id,
      jsonb_build_object('other_statement_id', st.id, 'opening_minor', nx.opening_minor,
                         'other_closing_minor', st.closing_minor, 'difference_minor', nx.opening_minor - st.closing_minor,
                         'currency', nx.currency));
  END IF;
  RETURN jsonb_build_object('check_set', 'TFAI-CHK-1', 'passed', to_jsonb(passed), 'failed', failed);
END
$fn$;

-- The PARSER record of an import (FU-3 "PARSER path"): BOUND to the source's verified Processed copy, method PARSER,
-- method_version and processor from the registry, one value per parsed figure with its CSV row. A statement's values
-- are VALIDATED when every BNK-003 check passed, otherwise EXTRACTED with the failed checks named; a ledger export's
-- values are VALIDATED (its parse is the check: any row that does not parse refuses the whole import). A source
-- without a verified copy (registered before H-2) or a line without its CSV row gets no record (NULL).
CREATE FUNCTION public.tfai_parser_record_do(p_company uuid, p_user bigint, p_subject text, p_id uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  st public.tfai_statement;
  sn public.tfai_ledger_snapshot;
  src public.tfai_source_record;
  b public.tfai_custody_binding;
  v_source uuid;
  v_kind text;
  v_cur text;
  v_parser text;
  v_vals jsonb;
  v_valid jsonb;
  v_ok boolean;
  v_id uuid := gen_random_uuid();
  v_now timestamptz := clock_timestamp();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF p_subject = 'STATEMENT' THEN
    SELECT * INTO st FROM public.tfai_statement WHERE company_id = p_company AND id = p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    v_source := st.source_id;
    v_cur := st.currency;
    SELECT CASE a.kind WHEN 'CARD' THEN 'CARD_STATEMENT' WHEN 'BANK' THEN 'BANK_STATEMENT' ELSE 'BANK_STATEMENT' END
      INTO v_kind FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = st.account_id;
    IF EXISTS (SELECT 1 FROM public.tfai_txn_line WHERE company_id = p_company AND statement_id = st.id
                AND source_row IS NULL) THEN
      RETURN NULL;
    END IF;
    SELECT coalesce(jsonb_agg(x ORDER BY (x->>'ord')::int), '[]'::jsonb) INTO v_vals FROM (
      SELECT jsonb_build_object('ord', 2 * l.line_no - 1, 'key', 'line.' || l.line_no || '.date', 'present', true,
                                'value', l.posted_on::text, 'locator', jsonb_build_object('row', l.source_row)) x
        FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.statement_id = st.id
      UNION ALL
      SELECT jsonb_build_object('ord', 2 * l.line_no, 'key', 'line.' || l.line_no || '.amount', 'present', true,
                                'value', public.tfai_minor_decimal(CASE l.effect WHEN 'INCREASE' THEN l.amount_minor
                                                                  ELSE -l.amount_minor END, l.currency),
                                'locator', jsonb_build_object('row', l.source_row))
        FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.statement_id = st.id) q;
    v_valid := public.tfai_statement_verify_do(p_company, st.id, false)
               || jsonb_build_object('inputs', jsonb_build_object(
                    'opening', public.tfai_minor_decimal(st.opening_minor, st.currency),
                    'closing', public.tfai_minor_decimal(st.closing_minor, st.currency),
                    'period_start', st.period_start, 'period_end', st.period_end));
  ELSIF p_subject = 'SNAPSHOT' THEN
    SELECT * INTO sn FROM public.tfai_ledger_snapshot WHERE company_id = p_company AND id = p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    v_source := sn.source_id;
    v_kind := 'LEDGER_EXPORT';
    IF EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE company_id = p_company AND snapshot_id = sn.id
                AND source_row IS NULL) THEN
      RETURN NULL;
    END IF;
    SELECT min(currency) INTO v_cur FROM public.tfai_ledger_row WHERE company_id = p_company AND snapshot_id = sn.id;
    SELECT coalesce(jsonb_agg(x ORDER BY (x->>'ord')::int), '[]'::jsonb) INTO v_vals FROM (
      SELECT jsonb_build_object('ord', 2 * r.row_no - 1, 'key', 'row.' || r.row_no || '.date', 'present', true,
                                'value', r.entry_date::text, 'locator', jsonb_build_object('row', r.source_row)) x
        FROM public.tfai_ledger_row r WHERE r.company_id = p_company AND r.snapshot_id = sn.id
      UNION ALL
      SELECT jsonb_build_object('ord', 2 * r.row_no, 'key', 'row.' || r.row_no || '.amount', 'present', true,
                                'value', public.tfai_minor_decimal(coalesce(r.debit_minor, 0) - coalesce(r.credit_minor, 0),
                                                                   r.currency),
                                'locator', jsonb_build_object('row', r.source_row))
        FROM public.tfai_ledger_row r WHERE r.company_id = p_company AND r.snapshot_id = sn.id
         AND (r.debit_minor IS NOT NULL OR r.credit_minor IS NOT NULL)
      UNION ALL
      SELECT jsonb_build_object('ord', 2 * r.row_no, 'key', 'row.' || r.row_no || '.total', 'present', true,
                                'value', public.tfai_minor_decimal(r.invoice_total_minor, r.currency),
                                'locator', jsonb_build_object('row', r.source_row))
        FROM public.tfai_ledger_row r WHERE r.company_id = p_company AND r.snapshot_id = sn.id
         AND r.debit_minor IS NULL AND r.credit_minor IS NULL AND r.invoice_total_minor IS NOT NULL) q;
    v_valid := jsonb_build_object('check_set', 'TFAI-CHK-1', 'passed', '["FORMAT"]'::jsonb, 'failed', '[]'::jsonb);
  ELSE
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_extraction_record WHERE company_id = p_company
                AND (statement_id = p_id OR snapshot_id = p_id)) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- one PARSER record per import
  END IF;
  SELECT * INTO src FROM public.tfai_source_record WHERE company_id = p_company AND id = v_source;
  SELECT * INTO b FROM public.tfai_custody_binding WHERE company_id = p_company AND source_id = v_source
   ORDER BY binding_no DESC LIMIT 1;
  IF NOT FOUND OR b.copy_sha256 IS DISTINCT FROM src.blob_sha256 OR v_cur IS NULL THEN
    RETURN NULL;
  END IF;
  PERFORM public.tfai_source_csv_check(src.id);
  v_parser := public.tfai_parser_current('CSV');
  v_valid := v_valid || jsonb_build_object('values_sha256', public.tfai_values_sha256(v_vals), 'currency', v_cur);
  v_ok := jsonb_array_length(v_valid -> 'failed') = 0;
  INSERT INTO public.tfai_extraction_record (company_id, id, source_id, kind, classification, copy_file_id,
         copy_revision, observed_sha256, observed_md5, observed_revision, binding, binding_reason, method,
         method_version, processor, currency, account_last4, limitations, validation, values_sha256, state,
         supersedes_id, created_by_task, created_by_id, created_at, statement_id, snapshot_id)
  VALUES (p_company, v_id, src.id, v_kind,
          jsonb_build_object('basis', 'IMPORT', 'source_kind', src.kind, 'text_basis', src.text_basis),
          b.copy_file_id, b.copy_head_revision, src.blob_sha256, NULL, b.copy_head_revision, 'BOUND', NULL, 'PARSER',
          v_parser, 'parser:' || v_parser, v_cur, NULL, '{}', v_valid, v_valid ->> 'values_sha256', 'ACTIVE', NULL,
          NULL, p_user, v_now, CASE WHEN p_subject = 'STATEMENT' THEN p_id END,
          CASE WHEN p_subject = 'SNAPSHOT' THEN p_id END);
  INSERT INTO public.tfai_extracted_value (company_id, id, record_id, ord, key, field_rule, present, value,
         value_sha256, locator, confidence, confidence_reason, validation, state, validated_sha256)
  SELECT p_company, gen_random_uuid(), v_id, (y ->> 'ord')::int, y ->> 'key', NULL, true, y ->> 'value',
         encode(sha256(convert_to(y ->> 'value', 'UTF8')), 'hex'), y -> 'locator', NULL, 'deterministic parser',
         jsonb_build_object('check_set', 'TFAI-CHK-1', 'values_sha256', v_valid ->> 'values_sha256',
                            'failed', to_jsonb(ARRAY(SELECT f ->> 'check' FROM jsonb_array_elements(v_valid -> 'failed') f))),
         CASE WHEN v_ok THEN 'VALIDATED' ELSE 'EXTRACTED' END,
         CASE WHEN v_ok THEN encode(sha256(convert_to(y ->> 'value', 'UTF8')), 'hex') END
    FROM jsonb_array_elements(v_vals) y;
  PERFORM public.tfai_audit(p_company, p_user, 'EXTRACTION_PARSED', 'source:' || src.id,
    jsonb_build_object('record_id', v_id, 'method_version', v_parser, lower(p_subject) || '_id', p_id,
                       'values', jsonb_array_length(v_vals), 'validated', v_ok));
  RETURN v_id;
END
$fn$;

-- a statement read on the host path is checked the same way: a failed TOTALS or PERIOD raises BALANCE_MISMATCH on
-- its source (continuity needs the account, which the reconciliation of R1b links)
CREATE FUNCTION public.tfai_extraction_statement_check() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb;
BEGIN
  IF NEW.method <> 'PARSER' AND NEW.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT') THEN
    FOR f IN SELECT x FROM jsonb_array_elements(NEW.validation -> 'failed') x
              WHERE x ->> 'check' IN ('TOTALS', 'PERIOD') LOOP
      PERFORM public.tfai_check_raise(NEW.company_id, 'BALANCE_MISMATCH', 'SOURCE', NEW.source_id,
                                      jsonb_build_object('check', f ->> 'check', 'record_id', NEW.id));
    END LOOP;
  END IF;
  RETURN NEW;
END
$fn$;

-- FU-3 "Enforcement at every entry point", as amended by FU-25: a VALIDATED PARSER value of a statement is usable only
-- while no BALANCE_MISMATCH or CONTINUITY_GAP of that statement is unresolved (the next statement's gap is found when
-- the earlier statement is imported later)
CREATE OR REPLACE FUNCTION public.tfai_value_usable(p_value uuid) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(NULL, NULL);  -- R1A2-REV-001
  RETURN (
  SELECT coalesce((
    SELECT r.state = 'ACTIVE' AND v.present
           AND encode(sha256(convert_to(v.value, 'UTF8')), 'hex') = v.value_sha256
           AND CASE v.state
                 WHEN 'CONFIRMED' THEN v.confirmed_sha256 = v.value_sha256
                                       AND v.confirmed_record_sha256 = r.values_sha256
                 WHEN 'VALIDATED' THEN v.validated_sha256 = v.value_sha256 AND r.binding = 'BOUND'
                                       AND r.method = 'PARSER'
                                       AND NOT EXISTS (SELECT 1 FROM public.tfai_exception e
                                                        WHERE e.company_id = r.company_id AND e.subject_type = 'STATEMENT'
                                                          AND e.subject_id = r.statement_id AND e.status <> 'RESOLVED'
                                                          AND e.code IN ('BALANCE_MISMATCH', 'CONTINUITY_GAP',
                                                                         'BALANCE_FAILED'))
                 ELSE false END
      FROM public.tfai_extracted_value v
      JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
     WHERE v.id = p_value
       AND (session_user IS DISTINCT FROM 'tfai_app' OR v.company_id = public.tfai_ctx_company_id())), false)
  );
END
$fn$;

-- ---------------------------------------------------------------------------- 6. the R0 parse, as amended
-- statement import: a needed cell changed by masking is refused; the CSV row of each line is kept (locator); a failed
-- balance raises BALANCE_MISMATCH (FU-25) with the check and the difference; the BNK-003 checks and the PARSER record
-- are written with the import, so a direct call of tfai_r0_statement_import bypasses none of them
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  rf text[] := '{}';
$a$, $a$  rf text[] := '{}';
  rw int[] := '{}';
  v_chk jsonb;
  v_rec uuid;
$a$,
    $a$  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05
$a$, $a$  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05
  -- WP-03: a cell the parse needs that masking changed is refused, never parsed (E-PARSER-FORMAT, MASKED)
  PERFORM public.tfai_parser_masked_refuse(src.id, map.spec, 0,
            ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column', 'currency_column']);
$a$,
    $a$  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'statement imported');
$a$, $a$  -- WP-03: the BNK-003 checks (FU-25 item 5) and the PARSER record (FU-3)
  v_chk := public.tfai_statement_verify_do(v_cid, v_sid, true);
  v_rec := public.tfai_parser_record_do(v_cid, public.tfai_ctx_user_id(), 'STATEMENT', v_sid);
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'statement imported');
$a$,
    $a$                            'lines', n);
END$a$, $a$                            'lines', n, 'checks', v_chk, 'record_id', v_rec);
END$a$,
    $a$    CONTINUE WHEN v_amt = 0;
$a$, $a$    CONTINUE WHEN v_amt = 0;
    rw := rw || i;
$a$,
    $a$description, external_ref, duplicate_of_id, identity_sha256)$a$,
    $a$description, external_ref, duplicate_of_id, identity_sha256, source_row)$a$,
    $a$a[i], c[i], ds[i], rf[i], v_dup, ih[i])$a$, $a$a[i], c[i], ds[i], rf[i], v_dup, ih[i], rw[i])$a$,
    $a$    ih := ih || encode(sha256(convert_to(concat_ws('|', 'tfai-line-v1', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                                                   v_amt, v_cur, v_desc, v_ref), 'UTF8')), 'hex');$a$,
    $a$    -- WP-03: a line that masking changed adds the hash of its unmasked form, kept at verification (line_digests);
    -- a line masking left alone keeps the R0 identity, so a re-import of an R0 file is still recognized
    ih := ih || encode(sha256(convert_to(CASE WHEN src.line_digests ? i::text
            THEN concat_ws('|', 'tfai-line-v2', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                           v_amt, v_cur, v_desc, v_ref, src.line_digests->>i::text)
            ELSE concat_ws('|', 'tfai-line-v1', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                           v_amt, v_cur, v_desc, v_ref) END, 'UTF8')), 'hex');$a$,
    $a$    PERFORM public.tfai_exc_raise_system('BALANCE_FAILED', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('computed_closing_minor', v_open + v_sum, 'closing_minor', v_close));$a$,
    $a$    PERFORM public.tfai_exc_raise_system('BALANCE_MISMATCH', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('check', 'TOTALS', 'computed_closing_minor', v_open + v_sum, 'closing_minor', v_close,
                         'difference_minor', v_close - (v_open + v_sum)));$a$];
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

-- ledger snapshot import: the CSV row of each row is kept; a needed cell changed by masking is refused; the PARSER
-- record is written with the import
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  r record;
BEGIN$a$, $a$  r record;
  v_rec uuid;
BEGIN$a$,
    $a$  spec := map.spec;
$a$, $a$  spec := map.spec;
  -- WP-03: a cell the parse needs that masking changed is refused, never parsed (E-PARSER-FORMAT, MASKED)
  IF coalesce(spec->>'header_rows', '0') ~ '^[0-9]{1,3}$' THEN
    PERFORM public.tfai_parser_masked_refuse(src.id, spec, coalesce((spec->>'header_rows')::int, 0),
              ARRAY['date_column', 'debit_column', 'credit_column', 'currency_column', 'group_column',
                    'external_key_column', 'account_column', 'invoice_number_column', 'invoice_date_column',
                    'invoice_total_column', 'invoice_tax_column']);
  END IF;
$a$,
    $a$INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, row_no,$a$,
    $a$INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, source_row, row_no,$a$,
    $a$    VALUES (v_cid, v_snap, n, v_group,$a$, $a$    VALUES (v_cid, v_snap, i, n, v_group,$a$,
    $a$  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'ledger snapshot imported');
$a$, $a$  v_rec := public.tfai_parser_record_do(v_cid, public.tfai_ctx_user_id(), 'SNAPSHOT', v_snap);  -- WP-03 (FU-3)
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'ledger snapshot imported');
$a$,
    $a$'readbacks', public.tfai_readback_run(v_snap));$a$,
    $a$'readbacks', public.tfai_readback_run(v_snap), 'record_id', v_rec);$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_snapshot_import(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_snapshot_import: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

RESET ROLE;

-- ---------------------------------------------------------------------------- 8. triggers and grants
ALTER FUNCTION public.tfai_source_text_basis_guard() OWNER TO tfai_svc;
CREATE TRIGGER tfai_source_text_basis_guard BEFORE INSERT OR UPDATE ON public.tfai_source_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_source_text_basis_guard();
CREATE TRIGGER tfai_extraction_statement_check AFTER INSERT ON public.tfai_extraction_record
  FOR EACH ROW EXECUTE FUNCTION public.tfai_extraction_statement_check();

SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_source_text_basis_guard(), public.tfai_parser_code_sha256(text[]),
  public.tfai_parser_current(text), public.tfai_parser_masked_cell(uuid, jsonb, integer, text[]),
  public.tfai_minor_decimal(bigint, text), public.tfai_check_raise(uuid, text, text, uuid, jsonb),
  public.tfai_statement_verify_do(uuid, uuid, boolean), public.tfai_parser_record_do(uuid, bigint, text, uuid),
  public.tfai_parser_masked_refuse(uuid, jsonb, integer, text[]), public.tfai_extraction_statement_check() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_parser_masked_cell(uuid, jsonb, integer, text[]),
  public.tfai_parser_masked_refuse(uuid, jsonb, integer, text[]), public.tfai_minor_decimal(bigint, text),
  public.tfai_statement_verify_do(uuid, uuid, boolean), public.tfai_parser_record_do(uuid, bigint, text, uuid)
  TO tfai_app;
-- the migration takes the parser's code hash (section 9)
GRANT EXECUTE ON FUNCTION public.tfai_parser_code_sha256(text[]) TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 9. the parser of this release
-- CSV@1: the R0 parse as amended (statement and ledger export with a registered mapping), the field, date and amount
-- readers, the masking step, the masked-cell check and the record writer. Its code hash is taken now, from the
-- definitions as installed.
INSERT INTO public.tfai_parser (id, version, format, functions, code_sha256, status)
SELECT 'CSV', 1, 'CSV', f, public.tfai_parser_code_sha256(f), 'ACTIVE'
  FROM (SELECT ARRAY['public.tfai_r0_statement_import(jsonb)', 'public.tfai_tool_snapshot_import(jsonb)',
                     'public.tfai_csv_fields(text,text)', 'public.tfai_parse_date(text,text)',
                     'public.tfai_parse_minor(text,text)', 'public.tfai_mask_digits(text)', 'public.tfai_mask_runs(text)',
                     'public.tfai_mask_kept()', 'public.tfai_mask_amount(text,text)', 'public.tfai_memo_tokens(text)',
                     'public.tfai_source_csv_check(uuid)', 'public.tfai_parser_masked_cell(uuid,jsonb,integer,text[])',
                     'public.tfai_parser_masked_refuse(uuid,jsonb,integer,text[])',
                     'public.tfai_statement_verify_do(uuid,uuid,boolean)',
                     'public.tfai_parser_record_do(uuid,bigint,text,uuid)', 'public.tfai_minor_decimal(bigint,text)']
       ) q(f);

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 12
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 12;
UPDATE public.tfai_instance SET schema_head = 12;
