-- Reverse of wp03_parser.sql: the H-2 registration (text originals stored as verified), the R0 imports and checks
-- as before WP-03 increment B, no parser registry, PARSER records or statement checks; schema head 11. Refused while
-- any PARSER record, any source text stored under WP-03 or any row with its CSV row exists (product rule 5: the schema
-- never drops business history; only the Owner's reset clears a company, after its verified backup).
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $do$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_extraction_record WHERE method = 'PARSER')
     OR EXISTS (SELECT 1 FROM public.tfai_source_record WHERE text_basis IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_txn_line WHERE source_row IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_ledger_row WHERE source_row IS NOT NULL) THEN
    RAISE EXCEPTION 'E-EXTRACTION-HISTORY: WP-03 parser history exists; the WP-03 increment B migration is not reversed';
  END IF;
END
$do$;
RESET ROLE;
DROP TRIGGER tfai_source_text_basis_guard ON public.tfai_source_record;
DROP TRIGGER tfai_extraction_statement_check ON public.tfai_extraction_record;
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$'readbacks', public.tfai_readback_run(v_snap), 'record_id', v_rec);$a$, $a$'readbacks', public.tfai_readback_run(v_snap));$a$,
    $a$  v_rec := public.tfai_parser_record_do(v_cid, public.tfai_ctx_user_id(), 'SNAPSHOT', v_snap);  -- WP-03 (FU-3)
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'ledger snapshot imported');
$a$, $a$  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'ledger snapshot imported');
$a$,
    $a$    VALUES (v_cid, v_snap, i, n, v_group,$a$, $a$    VALUES (v_cid, v_snap, n, v_group,$a$,
    $a$INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, source_row, row_no,$a$, $a$INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, row_no,$a$,
    $a$  spec := map.spec;
  -- WP-03: a cell the parse needs that masking changed is refused, never parsed (E-PARSER-FORMAT, MASKED)
  IF coalesce(spec->>'header_rows', '0') ~ '^[0-9]{1,3}$' THEN
    PERFORM public.tfai_parser_masked_refuse(src.id, spec, coalesce((spec->>'header_rows')::int, 0),
              ARRAY['date_column', 'debit_column', 'credit_column', 'currency_column', 'group_column',
                    'external_key_column', 'account_column', 'invoice_number_column', 'invoice_date_column',
                    'invoice_total_column', 'invoice_tax_column']);
  END IF;
$a$, $a$  spec := map.spec;
$a$,
    $a$  r record;
  v_rec uuid;
BEGIN$a$, $a$  r record;
BEGIN$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_snapshot_import(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse patch of tfai_tool_snapshot_import: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$    PERFORM public.tfai_exc_raise_system('BALANCE_MISMATCH', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('check', 'TOTALS', 'computed_closing_minor', v_open + v_sum, 'closing_minor', v_close,
                         'difference_minor', v_close - (v_open + v_sum)));$a$, $a$    PERFORM public.tfai_exc_raise_system('BALANCE_FAILED', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('computed_closing_minor', v_open + v_sum, 'closing_minor', v_close));$a$,
    $a$    -- WP-03: a line that masking changed adds the hash of its unmasked form, kept at verification (line_digests);
    -- a line masking left alone keeps the R0 identity, so a re-import of an R0 file is still recognized
    ih := ih || encode(sha256(convert_to(CASE WHEN src.line_digests ? i::text
            THEN concat_ws('|', 'tfai-line-v2', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                           v_amt, v_cur, v_desc, v_ref, src.line_digests->>i::text)
            ELSE concat_ws('|', 'tfai-line-v1', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                           v_amt, v_cur, v_desc, v_ref) END, 'UTF8')), 'hex');$a$,
    $a$    ih := ih || encode(sha256(convert_to(concat_ws('|', 'tfai-line-v1', v_cid, acct.id, d[cardinality(d)], e[cardinality(e)],
                                                   v_amt, v_cur, v_desc, v_ref), 'UTF8')), 'hex');$a$,
    $a$a[i], c[i], ds[i], rf[i], v_dup, ih[i], rw[i])$a$, $a$a[i], c[i], ds[i], rf[i], v_dup, ih[i])$a$,
    $a$description, external_ref, duplicate_of_id, identity_sha256, source_row)$a$, $a$description, external_ref, duplicate_of_id, identity_sha256)$a$,
    $a$    CONTINUE WHEN v_amt = 0;
    rw := rw || i;
$a$, $a$    CONTINUE WHEN v_amt = 0;
$a$,
    $a$                            'lines', n, 'checks', v_chk, 'record_id', v_rec);
END$a$, $a$                            'lines', n);
END$a$,
    $a$  -- WP-03: the BNK-003 checks (FU-25 item 5) and the PARSER record (FU-3)
  v_chk := public.tfai_statement_verify_do(v_cid, v_sid, true);
  v_rec := public.tfai_parser_record_do(v_cid, public.tfai_ctx_user_id(), 'STATEMENT', v_sid);
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'statement imported');
$a$, $a$  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'statement imported');
$a$,
    $a$  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05
  -- WP-03: a cell the parse needs that masking changed is refused, never parsed (E-PARSER-FORMAT, MASKED)
  PERFORM public.tfai_parser_masked_refuse(src.id, map.spec, 0,
            ARRAY['date_column', 'amount_column', 'credit_column', 'debit_column', 'currency_column']);
$a$, $a$  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05
$a$,
    $a$  rf text[] := '{}';
  rw int[] := '{}';
  v_chk jsonb;
  v_rec uuid;
$a$, $a$  rf text[] := '{}';
$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_r0_statement_import(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse patch of tfai_r0_statement_import: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$    FOR k IN$a$, $a$    v_scan := public.tfai_scan(v_text);
    FOR k IN$a$,
    $a$related_source_id = v_related, extracted_text_sha256 = v_text_sha, text_basis = v_basis,
         line_digests = v_digests,$a$, $a$related_source_id = v_related, extracted_text_sha256 = v_text_sha,$a$,
    $a$    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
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
$a$, $a$    v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    IF v_text_sha <> v_sha THEN
      v_text := public.tfai_mask_digits(v_text);
      v_text_sha := encode(sha256(convert_to(v_text, 'UTF8')), 'hex');
    END IF;
$a$,
    $a$  v_fail text;
  v_basis text;
  v_digests jsonb;
$a$, $a$  v_fail text;
$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_op_source_verify_commit(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 reverse patch of tfai_op_source_verify_commit: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

CREATE OR REPLACE FUNCTION public.tfai_mask_kept() RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT '(?<![0-9A-Za-z-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![0-9A-Za-z-])'
      || '|(?<![0-9-])[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])(?![0-9]|-[0-9])'
      || '|(?<![0-9])[0-9]{9}RT[0-9]{4}(?![0-9])'
      || '|(?<![0-9A-Za-z])(?:[0-9a-f]{64}|[0-9a-f]{40})(?![0-9A-Za-z])'
$fn$;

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
                   FROM unnest(ARRAY['rule', 'field', 'param', 'fields', 'version_no']) k WHERE j ? k), '{}'::jsonb);
END
$fn$;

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
                 ELSE false END
      FROM public.tfai_extracted_value v
      JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
     WHERE v.id = p_value
       AND (session_user IS DISTINCT FROM 'tfai_app' OR v.company_id = public.tfai_ctx_company_id())), false)
  );
END
$fn$;

DROP FUNCTION public.tfai_source_text_basis_guard(), public.tfai_parser_current(text),
  public.tfai_parser_code_sha256(text[]), public.tfai_parser_masked_refuse(uuid, jsonb, integer, text[]),
  public.tfai_parser_masked_cell(uuid, jsonb, integer, text[]), public.tfai_parser_record_do(uuid, bigint, text, uuid),
  public.tfai_statement_verify_do(uuid, uuid, boolean), public.tfai_extraction_statement_check(),
  public.tfai_check_raise(uuid, text, text, uuid, jsonb), public.tfai_minor_decimal(bigint, text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DROP TABLE public.tfai_parser;
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_parser';
DELETE FROM public.tfai_evidence_ref_key WHERE key IN ('check', 'opening_minor', 'other_closing_minor', 'lines_outside');
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_statement', 'tfai_ledger_snapshot', 'tfai_ledger_row', 'tfai_account'] LOOP
    EXECUTE format('DROP POLICY %I ON public.%I', t || '_svc_select', t);
  END LOOP;
END
$do$;
-- tfai_svc read tfai_txn_line before (its svc policy and grant stay)
REVOKE SELECT ON public.tfai_statement, public.tfai_ledger_snapshot, public.tfai_ledger_row, public.tfai_account
  FROM tfai_svc;
ALTER TABLE public.tfai_extracted_value DROP CONSTRAINT tfai_extracted_value_ord_check;
ALTER TABLE public.tfai_extracted_value ADD CONSTRAINT tfai_extracted_value_ord_check CHECK (ord BETWEEN 1 AND 2000);
DROP INDEX public.tfai_extraction_record_statement, public.tfai_extraction_record_snapshot;
ALTER TABLE public.tfai_extraction_record DROP COLUMN statement_id, DROP COLUMN snapshot_id;
ALTER TABLE public.tfai_ledger_row DROP COLUMN source_row;
ALTER TABLE public.tfai_txn_line DROP COLUMN source_row;
ALTER TABLE public.tfai_source_record DROP COLUMN line_digests;
ALTER TABLE public.tfai_source_record DROP COLUMN text_basis;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 11;
UPDATE public.tfai_instance SET schema_head = 11;
