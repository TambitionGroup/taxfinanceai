-- A bank or card statement read by an AI host is used without the user's own confirmation when everything about it agrees
-- (OD-109, amending OD-043 for these two kinds; UL-069), and a statement that begins on the day the previous one ended is
-- its continuation, not an overlap (UL-068). Schema head 49.
--
--   second reading   extraction_verify: the host reads the document again from its verified copy and reports every value a
--                    second time. K3 compares the two readings value by value and keeps the result; the values of the
--                    second reading are not kept, only the keys that differ. One second reading per record: two readings
--                    that differ are never settled by a third try, only by a new reading or by the user.
--   acceptance       K3 accepts the reading when the two agree, the record is ACTIVE and BOUND, its check set passed (opening
--                    balance + lines = closing balance, line dates inside the period), no check exception of the source is
--                    open, one active account has its last four digits, kind and currency, and the statement continues the
--                    account: from the statement before it, from the opening balance of the settings, or to the statement
--                    after it. Otherwise the reasons are kept and the values wait for the user, as before.
--   use              tfai_value_usable stays the one predicate. An accepted value stays VALIDATED: CONFIRMED is only ever the
--                    user's own act. It stops being usable when a check exception of its statement opens later, when the
--                    user rejects a value of the record, or when a newer reading replaces the record.
--   not accepted     readings by OCR, investment statements, invoices, receipts, ledger reports: the user confirms them.
--
-- K3 cannot prove that the second reading was made independently of the first. The arithmetic and the continuity of the
-- balances are the control that does not depend on the reader.
--
-- Executed by tfai_migrator; functions owned by tfai_svc. The patches name their anchors exactly.

-- ---------------------------------------------------------------------------- 1. the second reading
CREATE TABLE public.tfai_second_reading (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  record_id uuid NOT NULL,
  values_sha256 text NOT NULL CHECK (values_sha256 ~ '^[0-9a-f]{64}$'),  -- of the record the second reading was compared with
  compared integer NOT NULL CHECK (compared BETWEEN 1 AND 2000),
  differences jsonb NOT NULL CHECK (jsonb_typeof(differences) = 'array'),  -- [{key, difference}], never a value
  method text NOT NULL CHECK (method ~ '^AI:[A-Za-z0-9._-]{1,40}$'),
  method_version text NOT NULL CHECK (method_version ~ '^[A-Za-z0-9][A-Za-z0-9._:@/+-]{0,79}$'),
  processor text NOT NULL CHECK (processor ~ '^host:[A-Za-z0-9._:@-]{1,80}$'),
  observed_sha256 text CHECK (observed_sha256 ~ '^[0-9a-f]{64}$'),
  observed_md5 text CHECK (observed_md5 ~ '^[0-9a-f]{32}$'),
  observed_revision text CHECK (observed_revision <> '' AND length(observed_revision) <= 200),
  read_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  read_at timestamptz NOT NULL,
  -- the result of the latest check; final once accepted
  reasons text[] NOT NULL DEFAULT '{}' CHECK (cardinality(reasons) <= 20),
  checked_at timestamptz,
  account_id uuid,
  basis text CHECK (basis IN ('PREVIOUS_STATEMENT', 'SETTINGS_OPENING_BALANCE', 'NEXT_STATEMENT')),
  accepted_at timestamptz,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, record_id),
  FOREIGN KEY (company_id, record_id) REFERENCES public.tfai_extraction_record (company_id, id),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_account (company_id, id),
  CHECK (accepted_at IS NULL OR (differences = '[]'::jsonb AND cardinality(reasons) = 0 AND account_id IS NOT NULL
                                 AND basis IS NOT NULL AND checked_at IS NOT NULL))
);
INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_second_reading', 'BUSINESS_HISTORY', NULL);
ALTER TABLE public.tfai_second_reading ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_second_reading FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_second_reading_svc_all ON public.tfai_second_reading FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_second_reading FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_second_reading TO tfai_svc;
GRANT UPDATE (reasons, checked_at, account_id, basis, accepted_at) ON public.tfai_second_reading TO tfai_svc;
GRANT DELETE ON public.tfai_second_reading TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset only

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the reading itself never changes; the check result changes until the reading is accepted; no delete (the reset excepted)
CREATE FUNCTION public.tfai_second_reading_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k constant text[] := ARRAY['reasons', 'checked_at', 'account_id', 'basis', 'accepted_at'];
BEGIN
  IF TG_OP = 'DELETE' OR OLD.accepted_at IS NOT NULL OR (to_jsonb(NEW) - k) IS DISTINCT FROM (to_jsonb(OLD) - k) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_second_reading_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_second_reading_guard() TO tfai_migrator;
RESET ROLE;
CREATE TRIGGER tfai_second_reading_guard BEFORE UPDATE ON public.tfai_second_reading
  FOR EACH ROW EXECUTE FUNCTION public.tfai_second_reading_guard();
CREATE TRIGGER tfai_second_reading_no_delete BEFORE DELETE ON public.tfai_second_reading
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_second_reading_guard();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_second_reading_guard() FROM tfai_migrator;

-- ---------------------------------------------------------------------------- 2. functions
-- b continues a on a shared day (UL-068): b begins on the day a ends and opens with the balance a closed with. The bank
-- prints the closing day of one statement as the opening day of the next; every line stands on one of the two only.
CREATE FUNCTION public.tfai_statement_abuts(a public.tfai_statement, b public.tfai_statement) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(b.period_start = a.period_end AND a.period_start < b.period_start AND a.period_end < b.period_end
                  AND a.closing_minor = b.opening_minor, false)
$fn$;

-- one value of the two readings: amounts and dates by their value, text by its letters and digits, a declared
-- identifier exactly
CREATE FUNCTION public.tfai_reading_same(p_key text, p_a text, p_b text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(CASE
    WHEN p_a = p_b THEN true
    WHEN public.tfai_extract_field_rule(p_key) IS NOT NULL THEN false
    WHEN public.tfai_extract_key_type(p_key) = 'AMOUNT' THEN
      CASE WHEN btrim(p_a) ~ '^-?[0-9]{1,15}([.][0-9]{1,4})?$' AND btrim(p_b) ~ '^-?[0-9]{1,15}([.][0-9]{1,4})?$'
           THEN btrim(p_a)::numeric = btrim(p_b)::numeric ELSE false END
    WHEN public.tfai_extract_key_type(p_key) = 'DATE' THEN public.tfai_iso_date(p_a) = public.tfai_iso_date(p_b)
    ELSE regexp_replace(upper(p_a), '[[:space:][:punct:]]', '', 'g') = regexp_replace(upper(p_b), '[[:space:][:punct:]]', '', 'g')
  END, false)
$fn$;

-- whether a record's reading is accepted and still holds: the predicate tfai_value_usable asks for an AI reading
CREATE FUNCTION public.tfai_second_reading_holds(p_company uuid, p_record uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (
    SELECT 1 FROM public.tfai_extraction_record r
      JOIN public.tfai_second_reading q ON q.company_id = r.company_id AND q.record_id = r.id
     WHERE r.company_id = p_company AND r.id = p_record AND r.state = 'ACTIVE' AND r.binding = 'BOUND'
       AND r.method LIKE 'AI:%' AND r.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT')
       AND q.accepted_at IS NOT NULL AND q.values_sha256 = r.values_sha256
       AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v
                        WHERE v.company_id = r.company_id AND v.record_id = r.id AND v.state = 'REJECTED')
       AND NOT EXISTS (SELECT 1 FROM public.tfai_exception e
                         JOIN public.tfai_statement s ON s.company_id = e.company_id AND s.id = e.subject_id
                        WHERE e.company_id = r.company_id AND e.subject_type = 'STATEMENT' AND s.record_id = r.id
                          AND e.status <> 'RESOLVED'
                          AND e.code IN ('BALANCE_MISMATCH', 'CONTINUITY_GAP', 'BALANCE_FAILED')))
$fn$;

-- what the user and the host see of it
CREATE FUNCTION public.tfai_second_reading_json(p_company uuid, p_record uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('agrees', q.differences = '[]'::jsonb, 'compared', q.compared, 'differences', q.differences,
                            'method', q.method, 'method_version', q.method_version, 'read_at', q.read_at,
                            'accepted_at', q.accepted_at, 'basis', q.basis, 'reasons', to_jsonb(q.reasons),
                            'holds', public.tfai_second_reading_holds(p_company, p_record))
    FROM public.tfai_second_reading q WHERE q.company_id = p_company AND q.record_id = p_record
$fn$;

-- Why a reading may not be accepted now, or the basis on which it may: {account_id, basis, reasons[]}. Reads only.
CREATE FUNCTION public.tfai_second_reading_check(p_company uuid, p_record uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_extraction_record;
  q public.tfai_second_reading;
  v_vals jsonb;
  v_reasons text[] := '{}';
  v_ids uuid[];
  acct public.tfai_account;
  st public.tfai_statement;  -- the statement this reading would give
  pv public.tfai_statement;
  nx public.tfai_statement;
  v_base bigint;
  v_basis text;
BEGIN
  SELECT * INTO r FROM public.tfai_extraction_record WHERE company_id = p_company AND id = p_record;
  SELECT * INTO q FROM public.tfai_second_reading WHERE company_id = p_company AND record_id = p_record;
  IF q.differences <> '[]'::jsonb OR q.values_sha256 IS DISTINCT FROM r.values_sha256 THEN
    v_reasons := v_reasons || 'READINGS_DIFFER'::text;
  END IF;
  IF r.binding <> 'BOUND' THEN v_reasons := v_reasons || 'COPY_NOT_PROVEN'::text; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id
                AND v.state = 'REJECTED') THEN
    v_reasons := v_reasons || 'VALUE_REJECTED'::text;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_exception e
              WHERE e.company_id = p_company AND e.subject_type = 'SOURCE' AND e.subject_id = r.source_id
                AND e.status <> 'RESOLVED' AND e.code IN ('BALANCE_MISMATCH', 'DOCUMENT_TOTAL_MISMATCH', 'CURRENCY_ARITHMETIC',
                                                          'INCOMPLETE_STATEMENT')) THEN
    v_reasons := v_reasons || 'SOURCE_EXCEPTION_OPEN'::text;
  END IF;
  IF jsonb_array_length(r.validation -> 'failed') > 0
     OR NOT (r.validation -> 'passed') @> '["FORMAT", "REQUIRED", "TOTALS", "PERIOD"]'::jsonb THEN
    -- without balances and a period that hold, the account's other statements cannot be compared
    RETURN jsonb_build_object('reasons', to_jsonb(v_reasons || 'CHECK_FAILED'::text));
  END IF;
  IF EXISTS (SELECT 1 FROM (SELECT substring(v.key FROM '^line\.([^.]+)\.') AS n,
                                   bool_or(v.key ~ '\.date$') AND bool_or(v.key ~ '\.amount$') AS whole
                              FROM public.tfai_extracted_value v
                             WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.key LIKE 'line.%'
                             GROUP BY 1) l WHERE NOT l.whole) THEN
    v_reasons := v_reasons || 'LINE_INCOMPLETE'::text;  -- a line without its date or its amount would be lost
  END IF;
  SELECT coalesce(array_agg(a.id), '{}') INTO v_ids FROM public.tfai_account a
   WHERE a.company_id = p_company AND a.status = 'ACTIVE' AND right(a.masked_identifier, 4) = r.account_last4;
  IF cardinality(v_ids) <> 1 THEN
    RETURN jsonb_build_object('reasons', to_jsonb(v_reasons || CASE cardinality(v_ids) WHEN 0 THEN 'ACCOUNT_UNKNOWN'
                                                                                       ELSE 'ACCOUNT_AMBIGUOUS' END));
  END IF;
  SELECT * INTO acct FROM public.tfai_account WHERE company_id = p_company AND id = v_ids[1];
  IF (r.kind = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN v_reasons := v_reasons || 'ACCOUNT_KIND_DIFFERS'::text; END IF;
  IF r.currency <> acct.currency THEN
    RETURN jsonb_build_object('reasons', to_jsonb(v_reasons || 'ACCOUNT_CURRENCY_DIFFERS'::text));
  END IF;
  SELECT jsonb_object_agg(v.key, v.value) INTO v_vals FROM public.tfai_extracted_value v
   WHERE v.company_id = p_company AND v.record_id = r.id AND v.present
     AND v.key IN ('period_start', 'period_end', 'opening_balance', 'closing_balance');
  st.id := r.id;
  st.period_start := public.tfai_iso_date(v_vals ->> 'period_start');
  st.period_end := public.tfai_iso_date(v_vals ->> 'period_end');
  BEGIN
    st.opening_minor := public.tfai_reading_minor(v_vals ->> 'opening_balance', acct.currency);
    st.closing_minor := public.tfai_reading_minor(v_vals ->> 'closing_balance', acct.currency);
  EXCEPTION WHEN SQLSTATE 'TFA01' THEN  -- an amount the currency cannot hold, such as a third decimal in CAD
    RETURN jsonb_build_object('reasons', to_jsonb(v_reasons || 'AMOUNT_FORMAT'::text));
  END;
  -- the account's other statements: the same choice of the one before and the one after as TFAI-CHK-1
  IF EXISTS (SELECT 1 FROM public.tfai_statement m
              WHERE m.company_id = p_company AND m.account_id = acct.id
                AND daterange(m.period_start, m.period_end, '[]') && daterange(st.period_start, st.period_end, '[]')
                AND NOT public.tfai_statement_abuts(m, st) AND NOT public.tfai_statement_abuts(st, m)) THEN
    v_reasons := v_reasons || 'PERIOD_OVERLAPS'::text;
  END IF;
  SELECT m.* INTO pv FROM public.tfai_statement m
   WHERE m.company_id = p_company AND m.account_id = acct.id AND m.period_start < st.period_start
     AND m.period_end <= st.period_start ORDER BY m.period_end DESC, m.imported_at DESC, m.id DESC LIMIT 1;
  SELECT m.* INTO nx FROM public.tfai_statement m
   WHERE m.company_id = p_company AND m.account_id = acct.id AND m.period_end > st.period_end
     AND m.period_start >= st.period_end ORDER BY m.period_start, m.imported_at DESC, m.id DESC LIMIT 1;
  IF pv.id IS NOT NULL THEN
    IF pv.period_end < st.period_start - 1 THEN
      v_reasons := v_reasons || 'PREVIOUS_STATEMENT_MISSING'::text;
    ELSIF pv.closing_minor <> st.opening_minor THEN
      v_reasons := v_reasons || 'OPENING_BALANCE_DIFFERS'::text;
    ELSE
      v_basis := 'PREVIOUS_STATEMENT';
    END IF;
  ELSE
    SELECT public.tfai_parse_minor(a ->> 'F-066', acct.currency) INTO v_base
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof((public.tfai_settings_accepted(p_company)).content -> 'accounts') = 'array'
                                     THEN (public.tfai_settings_accepted(p_company)).content -> 'accounts' ELSE '[]'::jsonb END) a
     WHERE public.tfai_uuid(a ->> 'account_id') = acct.id AND a ->> 'F-066' IS NOT NULL
       AND public.tfai_iso_date(a ->> 'F-065') = st.period_start;
    IF v_base IS NOT NULL AND v_base <> st.opening_minor THEN
      v_reasons := v_reasons || 'OPENING_BALANCE_DIFFERS'::text;
    ELSIF v_base IS NOT NULL THEN
      v_basis := 'SETTINGS_OPENING_BALANCE';
    END IF;
  END IF;
  IF nx.id IS NOT NULL AND nx.period_start <= st.period_end + 1 THEN
    IF nx.opening_minor <> st.closing_minor THEN
      v_reasons := v_reasons || 'CLOSING_BALANCE_DIFFERS'::text;
    ELSIF v_basis IS NULL AND pv.id IS NULL AND v_base IS NULL THEN
      v_basis := 'NEXT_STATEMENT';
    END IF;
  END IF;
  IF v_basis IS NULL AND cardinality(v_reasons) = 0 THEN v_reasons := v_reasons || 'PREVIOUS_STATEMENT_MISSING'::text; END IF;
  RETURN jsonb_build_object('account_id', acct.id, 'basis', v_basis, 'reasons', to_jsonb(v_reasons));
END
$fn$;

-- The check applied: accept, or keep the reasons. Called by extraction_verify and by the import of the reading, so that a
-- statement that waited for the one before it is accepted when its turn comes. Returns the reasons left (NULL: there is no
-- second reading).
CREATE FUNCTION public.tfai_second_reading_accept(p_company uuid, p_user bigint, p_record uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q public.tfai_second_reading;
  c jsonb;
  v_reasons text[];
  v_ok boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM 1 FROM public.tfai_extraction_record WHERE company_id = p_company AND id = p_record AND state = 'ACTIVE' FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO q FROM public.tfai_second_reading WHERE company_id = p_company AND record_id = p_record FOR UPDATE;
  IF NOT FOUND THEN RETURN NULL; END IF;
  IF q.accepted_at IS NOT NULL THEN RETURN '[]'::jsonb; END IF;
  c := public.tfai_second_reading_check(p_company, p_record);
  v_reasons := ARRAY(SELECT jsonb_array_elements_text(c -> 'reasons'));
  v_ok := cardinality(v_reasons) = 0;
  UPDATE public.tfai_second_reading SET reasons = v_reasons, checked_at = public.tfai_clock(),
         account_id = public.tfai_uuid(c ->> 'account_id'), basis = CASE WHEN v_ok THEN c ->> 'basis' END,
         accepted_at = CASE WHEN v_ok THEN public.tfai_clock() END
   WHERE company_id = p_company AND id = q.id;
  IF v_ok OR v_reasons IS DISTINCT FROM q.reasons OR q.checked_at IS NULL THEN
    PERFORM public.tfai_audit(CASE WHEN v_ok THEN 'READING_ACCEPTED' ELSE 'READING_NOT_ACCEPTED' END,
                              'extraction_record:' || p_record,
                              jsonb_build_object('basis', c ->> 'basis', 'reasons', to_jsonb(v_reasons),
                                                 'values_sha256', q.values_sha256));
  END IF;
  RETURN to_jsonb(v_reasons);
END
$fn$;

-- the account an accepted reading was checked against: the only one it may be imported into, unless the user confirmed
-- every value (NULL: no such limit)
CREATE FUNCTION public.tfai_second_reading_account(p_company uuid, p_user bigint, p_record uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN (SELECT q.account_id FROM public.tfai_second_reading q
           WHERE q.company_id = p_company AND q.record_id = p_record AND q.accepted_at IS NOT NULL
             AND EXISTS (SELECT 1 FROM public.tfai_extracted_value v
                          WHERE v.company_id = p_company AND v.record_id = p_record AND v.present AND v.state <> 'CONFIRMED'));
END
$fn$;

-- extraction_verify: the second reading of a bank or card statement, and its comparison with the first
CREATE FUNCTION public.tfai_extraction_verify_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_extraction_record;
  v_host text;
  v_model text;
  v_copy text;
  v_bind jsonb;
  v_two jsonb := '{}'::jsonb;  -- key -> value of the second reading, as it would be stored
  v_diff jsonb := '[]'::jsonb;
  v_n int := 0;
  v_missing text;
  x jsonb;
  k text;
  t text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO r FROM public.tfai_extraction_record
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF r.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
  IF r.kind NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR r.method NOT LIKE 'AI:%' THEN
    PERFORM public.tfai_refuse('E-INPUT-KIND', jsonb_build_object('field', CASE WHEN r.method LIKE 'AI:%' THEN 'kind' ELSE 'method' END));
  END IF;
  IF p ? 'values' THEN
    IF EXISTS (SELECT 1 FROM public.tfai_second_reading q WHERE q.company_id = p_company AND q.record_id = r.id) THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- one second reading per record
    END IF;
    IF jsonb_typeof(p -> 'values') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'values') NOT BETWEEN 1 AND 2000 THEN
      RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
    END IF;
    v_host := public.tfai_extract_opt(p, 'host', '^[A-Za-z0-9._-]{1,40}$', 'E-INPUT-METHOD');
    v_model := public.tfai_extract_opt(p, 'model', '^[A-Za-z0-9][A-Za-z0-9._:@/+-]{0,79}$', 'E-INPUT-METHOD');
    IF v_host IS NULL OR v_model IS NULL THEN RAISE EXCEPTION 'E-INPUT-METHOD' USING ERRCODE = 'TFA01'; END IF;
    -- the second reading is of the same verified copy, proven by its hash or revision; one that is not is not recorded
    v_copy := public.tfai_extract_opt(p, 'copy_file_id', '^[A-Za-z0-9_-]{1,200}$', 'E-EXTRACT-COPY');
    v_bind := public.tfai_extract_binding(p_company, r.source_id, v_copy,
                public.tfai_extract_opt(p, 'observed_sha256', '^[0-9a-f]{64}$', 'E-INPUT-OBSERVED'),
                public.tfai_extract_opt(p, 'observed_md5', '^[0-9a-f]{32}$', 'E-INPUT-OBSERVED'),
                public.tfai_extract_opt(p, 'observed_revision', '^[^\s]{1,200}$', 'E-INPUT-OBSERVED'));
    IF v_copy IS DISTINCT FROM r.copy_file_id OR v_bind ->> 'binding' <> 'BOUND' THEN
      RAISE EXCEPTION 'E-EXTRACT-COPY' USING ERRCODE = 'TFA01';
    END IF;
    FOR x IN SELECT * FROM jsonb_array_elements(p -> 'values') LOOP
      IF jsonb_typeof(x) <> 'object' THEN RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01'; END IF;
      k := public.tfai_extract_opt(x, 'key', '^[a-z][a-z0-9_]{0,39}(\.[a-z0-9_]{1,40}){0,3}$', 'E-INPUT-VALUES');
      IF k IS NULL OR v_two ? k OR (x ? 'absent' AND jsonb_typeof(x -> 'absent') <> 'boolean') THEN
        RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
      END IF;
      CONTINUE WHEN (x -> 'absent') = 'true'::jsonb AND NOT x ? 'value';
      t := x ->> 'value';
      -- a value in a wrong form is a mistake of the call, not a second reading that differs
      IF jsonb_typeof(x -> 'value') IS DISTINCT FROM 'string' OR length(t) NOT BETWEEN 1 AND 2000
         OR (public.tfai_extract_key_type(k) = 'AMOUNT' AND NOT public.tfai_field_valid('F-070', to_jsonb(t)))
         OR (public.tfai_extract_key_type(k) = 'DATE' AND public.tfai_iso_date(t) IS NULL) THEN
        PERFORM public.tfai_refuse('E-INPUT-VALUES', jsonb_build_object('field', k));
      END IF;
      v_two := v_two || jsonb_build_object(k, CASE WHEN public.tfai_extract_field_rule(k) IS NULL
                                                   THEN public.tfai_mask_digits(t) ELSE t END);
    END LOOP;
    -- every value of the head of the statement is read again; one that is left out is a mistake of the call too
    SELECT v.key INTO v_missing FROM public.tfai_extracted_value v
     WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.key NOT LIKE 'line.%' AND NOT v_two ? v.key
     ORDER BY v.ord LIMIT 1;
    IF v_missing IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT-VALUES', jsonb_build_object('field', v_missing)); END IF;
    -- the statement's identity
    IF p ->> 'kind' IS NULL OR p ->> 'account_last4' IS NULL THEN
      PERFORM public.tfai_refuse('E-INPUT-VALUES', jsonb_build_object('field', CASE WHEN p ->> 'kind' IS NULL THEN 'kind' ELSE 'account_last4' END));
    END IF;
    IF p ->> 'kind' <> r.kind THEN v_diff := v_diff || jsonb_build_object('key', 'kind', 'difference', 'DIFFERENT'); END IF;
    IF p ->> 'account_last4' IS DISTINCT FROM r.account_last4 THEN
      v_diff := v_diff || jsonb_build_object('key', 'account_last4', 'difference', 'DIFFERENT');
    END IF;
    IF upper(coalesce(p ->> 'currency', 'CAD')) <> r.currency THEN
      v_diff := v_diff || jsonb_build_object('key', 'currency', 'difference', 'DIFFERENT');
    END IF;
    -- every value of the first reading, then the lines and the balances only the second has
    FOR x IN SELECT jsonb_build_object('key', v.key, 'value', v.value) FROM public.tfai_extracted_value v
              WHERE v.company_id = p_company AND v.record_id = r.id AND v.present ORDER BY v.ord LOOP
      v_n := v_n + 1;
      k := x ->> 'key';
      IF NOT v_two ? k THEN
        v_diff := v_diff || jsonb_build_object('key', k, 'difference', 'ONLY_IN_FIRST');
      ELSIF NOT public.tfai_reading_same(k, x ->> 'value', v_two ->> k) THEN
        v_diff := v_diff || jsonb_build_object('key', k, 'difference', 'DIFFERENT');
      END IF;
    END LOOP;
    v_diff := v_diff || (SELECT coalesce(jsonb_agg(jsonb_build_object('key', q.k, 'difference', 'ONLY_IN_SECOND') ORDER BY q.k), '[]'::jsonb)
                           FROM jsonb_object_keys(v_two) q(k)
                          WHERE (q.k ~ '^line\.[^.]+\.(date|amount)$'
                                 OR q.k IN ('period_start', 'period_end', 'opening_balance', 'closing_balance'))
                            AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company
                                               AND v.record_id = r.id AND v.present AND v.key = q.k));
    INSERT INTO public.tfai_second_reading (company_id, id, record_id, values_sha256, compared, differences, method,
           method_version, processor, observed_sha256, observed_md5, observed_revision, read_by_id, read_at)
    VALUES (p_company, gen_random_uuid(), r.id, r.values_sha256, v_n, v_diff, 'AI:' || v_host, v_model,
            'host:' || coalesce(current_setting('app.connection_id', true), 'local'), p ->> 'observed_sha256',
            p ->> 'observed_md5', p ->> 'observed_revision', p_user, public.tfai_clock());
    PERFORM public.tfai_audit('EXTRACTION_VERIFY', 'extraction_record:' || r.id,
                              jsonb_build_object('compared', v_n, 'differences', jsonb_array_length(v_diff),
                                                 'method', 'AI:' || v_host));
  ELSIF NOT EXISTS (SELECT 1 FROM public.tfai_second_reading q WHERE q.company_id = p_company AND q.record_id = r.id) THEN
    -- what has to be read again, without the first reading's values
    RETURN jsonb_build_object('record_id', r.id, 'source_id', r.source_id, 'copy_file_id', r.copy_file_id, 'needs', 'SECOND_READING',
      'head_keys', (SELECT coalesce(jsonb_agg(v.key ORDER BY v.ord), '[]'::jsonb) FROM public.tfai_extracted_value v
                     WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.key NOT LIKE 'line.%'),
      'line_fields', (SELECT coalesce(jsonb_agg(DISTINCT substring(v.key FROM '^line\.[^.]+\.(.+)$')), '[]'::jsonb)
                        FROM public.tfai_extracted_value v
                       WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.key LIKE 'line.%'),
      'first_line', (SELECT substring(v.key FROM '^line\.([^.]+)\.') FROM public.tfai_extracted_value v
                      WHERE v.company_id = p_company AND v.record_id = r.id AND v.key LIKE 'line.%' ORDER BY v.ord LIMIT 1));
  END IF;
  PERFORM public.tfai_second_reading_accept(p_company, p_user, r.id);
  RETURN jsonb_build_object('record_id', r.id, 'source_id', r.source_id,
                            'accepted', public.tfai_second_reading_holds(p_company, r.id),
                            'second_reading', public.tfai_second_reading_json(p_company, r.id));
END
$fn$;

CREATE FUNCTION public.tfai_tool_extraction_verify(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_extraction_verify_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- ---------------------------------------------------------------------------- 3. patches of earlier functions
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_value_usable(uuid)',
$a$                                       AND r.method = 'PARSER'
                                       AND NOT EXISTS ($a$,
$a$                                       AND CASE WHEN r.method <> 'PARSER' THEN  -- an accepted reading: OD-109
                                         public.tfai_second_reading_holds(r.company_id, r.id) ELSE
                                       NOT EXISTS ($a$],
    ['public.tfai_value_usable(uuid)',
$a$                                                                         'BALANCE_FAILED'))
$a$,
$a$                                                                         'BALANCE_FAILED')) END
$a$],
    ['public.tfai_extraction_json(uuid)',
$a$'task_id', r.created_by_task, 'created_at', r.created_at,
$a$,
$a$'task_id', r.created_by_task, 'created_at', r.created_at,
    'second_reading', public.tfai_second_reading_json(r.company_id, r.id),
$a$],
    ['public.tfai_extraction_get_do(uuid, jsonb)',
$a$'pending', q.pending) ORDER BY q.seq DESC)$a$,
$a$'pending', q.pending,
                                          'second_reading', public.tfai_second_reading_json(p_company, q.id)) ORDER BY q.seq DESC)$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$  rd := public.tfai_statement_reading_do(v_cid, public.tfai_uuid(p ->> 'record_id'));
$a$,
$a$  v_wait := public.tfai_second_reading_accept(v_cid, public.tfai_ctx_user_id(), public.tfai_uuid(p ->> 'record_id'));  -- OD-109
  rd := public.tfai_statement_reading_do(v_cid, public.tfai_uuid(p ->> 'record_id'));
$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$  v_func text;
BEGIN
$a$,
$a$  v_func text;
  v_wait jsonb;
BEGIN
$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));$a$,
$a$PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id')
      || CASE WHEN v_wait ->> 0 IS NOT NULL THEN jsonb_build_object('reason', v_wait ->> 0) ELSE '{}'::jsonb END);$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN
$a$,
$a$  IF public.tfai_second_reading_account(v_cid, public.tfai_ctx_user_id(), public.tfai_uuid(p ->> 'record_id')) <> acct.id THEN
    PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', '{"field": "account_id", "reason": "ACCEPTED_FOR_ANOTHER_ACCOUNT"}'::jsonb);
  END IF;
  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN
$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$AND period_end < st.period_start
$a$,
$a$AND period_start < st.period_start
     AND period_end <= st.period_start  -- a shared day: UL-068
$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$AND period_start > st.period_end
$a$,
$a$AND period_end > st.period_end
     AND period_start >= st.period_end
$a$],
    ['public.tfai_statement_gap_fill()',
$a$AND nx.period_start > NEW.period_end
$a$,
$a$AND nx.period_start >= NEW.period_end AND nx.period_end > NEW.period_end
$a$],
    ['public.tfai_statement_gap_fill()',
$a$AND m.period_end < nx.period_start)$a$,
$a$AND m.period_end <= nx.period_start AND m.period_start < nx.period_start)$a$],
    ['public.tfai_statement_chain(uuid, uuid)',
$a$&& daterange(st.period_start, st.period_end, '[]')
$a$,
$a$&& daterange(st.period_start, st.period_end, '[]')
              AND NOT public.tfai_statement_abuts(m, st) AND NOT public.tfai_statement_abuts(st, m)  -- UL-068
$a$],
    ['public.tfai_statement_coverage_check()',
$a$AND s.period_start <= NEW.period_end AND s.period_end >= NEW.period_start
$a$,
$a$AND s.period_start <= NEW.period_end AND s.period_end >= NEW.period_start
              AND NOT public.tfai_statement_abuts(s, NEW) AND NOT public.tfai_statement_abuts(NEW, s)  -- UL-068
$a$],
    ['public.tfai_expected_slot(uuid, uuid, text, uuid, text, date, date)',
$a$ELSIF v_prev_end IS NOT NULL AND s.period_start <= v_prev_end THEN$a$,
$a$ELSIF v_prev_end IS NOT NULL AND s.period_start <= v_prev_end
            AND NOT EXISTS (SELECT 1 FROM public.tfai_statement a, public.tfai_statement b  -- UL-068
                             WHERE a.company_id = p_company AND a.account_id = p_account AND a.period_end = v_prev_end
                               AND b.company_id = p_company AND b.id = s.id AND public.tfai_statement_abuts(a, b)) THEN$a$],
    ['public.tfai_tool_statement_coverage(jsonb)',
$a$ELSIF v_max IS NOT NULL AND s.period_start <= v_max THEN$a$,
$a$ELSIF v_max IS NOT NULL AND s.period_start <= v_max
          AND NOT (SELECT public.tfai_statement_abuts(a, b) FROM public.tfai_statement a, public.tfai_statement b  -- UL-068
                    WHERE a.id = v_max_id AND b.id = s.id) THEN$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)',
$a$WHERE s.period_start <= v_me AND s.period_end >= v_me ORDER BY$a$,
$a$WHERE s.period_start <= v_me AND s.period_end >= v_me
     -- the month ends on a day two statements share: the later one has the day's lines (UL-068)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_recon_statements(p_company, p_account) n
                      WHERE n.period_start = v_me AND public.tfai_statement_abuts(s, n))
   ORDER BY$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_statement_abuts(public.tfai_statement, public.tfai_statement),
  public.tfai_reading_same(text, text, text), public.tfai_second_reading_holds(uuid, uuid),
  public.tfai_second_reading_json(uuid, uuid), public.tfai_second_reading_check(uuid, uuid),
  public.tfai_second_reading_accept(uuid, bigint, uuid), public.tfai_second_reading_account(uuid, bigint, uuid),
  public.tfai_extraction_verify_do(uuid, bigint, jsonb), public.tfai_tool_extraction_verify(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_statement_abuts(public.tfai_statement, public.tfai_statement),
  public.tfai_second_reading_accept(uuid, bigint, uuid), public.tfai_second_reading_account(uuid, bigint, uuid),
  public.tfai_extraction_verify_do(uuid, bigint, jsonb), public.tfai_tool_extraction_verify(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 4. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('extraction_verify', 'tfai_tool_extraction_verify', 'DENY_EXTRACTION_VERIFY', 'extraction_record', 'record_id', false,
   'IMPORT_SOURCES', false, false,
   '{record_id,copy_file_id,kind,account_last4,currency,values,host,model,observed_sha256,observed_md5,observed_revision}',
   'The second reading of a bank or card statement that extraction_submit recorded. Call it with record_id alone first: it '
   || 'names the keys to read (head_keys, line_fields, the number of the first line). Then open the document again, read '
   || 'every value from the page and not from the first reading, and call it with kind, account_last4, currency and values '
   || '[{key, value}], the lines numbered in printed order. When both readings agree, the balances add up and the statement '
   || 'continues the account, the reading is accepted and statement_import may use it without the user''s confirmation. '
   || 'Otherwise the reasons are named: correct a wrong first reading with extraction_submit, import an earlier statement '
   || 'that is missing first, or ask the user to confirm on the Confirmation page. One second reading per record; '
   || 'afterwards record_id alone checks again.');
UPDATE public.tfai_tool SET description = description
  || ' A bank or card statement needs no confirmation once extraction_verify accepted it.'
 WHERE name = 'extraction_submit';

-- CSV@5: TFAI-CHK-1 is code of the registered CSV parser, and a parser version names one code. After a reverse and a new
-- install the retired CSV@5 row its records name is active again only if the code is the same code.
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 4;
DO $do$
DECLARE
  r public.tfai_parser;
BEGIN
  SELECT * INTO r FROM public.tfai_parser WHERE id = 'CSV' AND version = 5;
  IF FOUND AND public.tfai_parser_code_sha256(r.functions) IS DISTINCT FROM r.code_sha256 THEN
    RAISE EXCEPTION 'E-PARSER-CODE: the retired parser CSV@5 names other code; the statement acceptance migration stops';
  END IF;
END
$do$;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 5;
INSERT INTO public.tfai_parser (id, version, format, functions, code_sha256, status)
SELECT 'CSV', 5, 'CSV', functions, public.tfai_parser_code_sha256(functions), 'ACTIVE'
  FROM public.tfai_parser
 WHERE id = 'CSV' AND version = 4 AND NOT EXISTS (SELECT 1 FROM public.tfai_parser WHERE id = 'CSV' AND version = 5);

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 49;
UPDATE public.tfai_instance SET schema_head = 49;
