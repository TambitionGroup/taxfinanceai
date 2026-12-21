-- WP-06 increment A, K3: the ledger's report exports as dated snapshots (FSD 1.0 Part B FU-18, Annex B §21; LED-002,
-- LED-010, YIN-007; decision TFAI-DEC-R1B-001).
--
--   report kinds             tfai_ledger_report (WP-04: TRIAL_BALANCE) gains GL_DETAIL, AR_AGING, AP_AGING and
--                            CHART_OF_ACCOUNTS. Each is parsed from a registered LEDGER_SNAPSHOT CSV with the columns
--                            the call names (the registered column mapping of LED-010 is that list, kept on the
--                            report); one report per source and kind, immutable; the same export again returns the
--                            report (outcome UNCHANGED) and loads nothing. The R0 snapshot_import (JOURNAL_LINES,
--                            INVOICE_LIST, readback) is unchanged (WP-06 plan point 1)
--   header and as-of         the header row is the first row that holds every named column; rows above it are the
--                            export's preamble. The as-of date is the call's as_of, else the last ISO date of the
--                            preamble ("As of 2026-12-31", "2026-01-01 to 2026-12-31"); none: E-SNAPSHOT-ASOF and
--                            nothing is loaded. Columns the header lacks: E-MAP-INVALID naming each one
--   GL_DETAIL                every dated row of an account: date, account (column, or the call's account_code for a
--                            one-account export), description, debit and credit (or one signed amount) and the running
--                            balance when exported. A row without a date that reads starting, opening or beginning
--                            balance gives the opening; ending or closing balance gives the closing. The running
--                            balance must follow the rows (debit-normal or credit-normal, taken from the first row
--                            that moves it) and end at the export's closing: otherwise E-LEDGER-BALANCE naming the row.
--                            A running balance whose side cannot be told (credit-normal opening with an ambiguous sign)
--                            is refused the same way, never guessed. R1B-REV-011: an undated row is a structural row
--                            only when it reads as a balance or total line, or carries no amount and an empty date
--                            cell (a heading); a row whose date cell holds something that is not a date is refused
--                            (E-INPUT, rule INVALID_DATE), and an undated row with an amount that is not a balance or
--                            total line (a debit, credit or balance) is refused (E-INPUT, rule UNDATED_AMOUNT), both naming the row; nothing is
--                            silently skipped
--   AR_AGING, AP_AGING       one row per party (and document when exported) with the total and the age buckets the
--                            export has; buckets must add up to the total; total rows are skipped
--   CHART_OF_ACCOUNTS        code, name, type, active and the GIFI code when exported (four digits); a code twice is
--                            refused. WP-06 increment B builds the account map from it
--   current                  per kind (and per account for GL_DETAIL) the report with the newest as-of is current;
--                            of two with the same as-of the later import. An older as-of never replaces a newer one;
--                            both are kept (LED-002)
--   status                   ledger_snapshot_status: per kind the current report, its as-of, age in days, coverage
--                            and source, every report of the kind, and the warnings: the newest older than the age
--                            limit (default 31 days, max_age_days), and a year-end trial balance or aging missing
--                            after a fiscal year ended (LED-002, LED-006). The R0 journal exports are listed too
--   coverage                 GL_DETAIL, AR_AGING, AP_AGING and CHART_OF_ACCOUNTS are delivered kinds of the WP-04
--                            coverage report: a year's slot is RECEIVED by a report of the kind as of the year end.
--                            R1B-REV-011: the GL_DETAIL slot is RECEIVED only when every required account is covered
--                            for every day of the fiscal year by the GL exports' coverage (an all-account export covers
--                            every account for its range). The required accounts are those with an amount on the
--                            year-end trial balance, else the active accounts of the chart of accounts; with neither,
--                            only an all-account export can cover the year. Otherwise the slot is MISSING and its
--                            documents end with {kind: COVERAGE_GAPS, required_accounts_basis, gaps: [{account_code,
--                            ranges: [{from, to}]}]}
--   tools                    ledger_report_import, ledger_snapshot_status
--
-- No Wave API is called: every ledger input is a file export (FSD FU-18, API read CONDITIONAL). Executed by
-- tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 28.
-- ---------------------------------------------------------------------------- 1. tables
ALTER TABLE public.tfai_ledger_report DROP CONSTRAINT tfai_ledger_report_kind_check;
ALTER TABLE public.tfai_ledger_report ADD CONSTRAINT tfai_ledger_report_kind_check
  CHECK (kind IN ('TRIAL_BALANCE', 'GL_DETAIL', 'AR_AGING', 'AP_AGING', 'CHART_OF_ACCOUNTS'));
ALTER TABLE public.tfai_ledger_report
  ADD COLUMN coverage_from date,
  ADD COLUMN coverage_to date,
  ADD COLUMN account_code text CHECK (account_code IS NULL OR length(btrim(account_code)) BETWEEN 1 AND 120),
  ADD COLUMN opening_minor bigint,
  ADD COLUMN closing_minor bigint,
  ADD COLUMN balance_side text CHECK (balance_side IS NULL OR balance_side IN ('DEBIT', 'CREDIT')),
  ADD COLUMN asof_basis text CHECK (asof_basis IS NULL OR asof_basis IN ('EXPORT_HEADER', 'DECLARED')),
  ADD CONSTRAINT tfai_ledger_report_coverage CHECK (coverage_from IS NULL OR coverage_to IS NULL
                                                    OR coverage_from <= coverage_to);
CREATE INDEX tfai_ledger_report_current ON public.tfai_ledger_report (company_id, kind, account_code, as_of, seq);

-- GL detail rows (LED-010); debit and credit as exported, the running balance when exported
CREATE TABLE public.tfai_ledger_detail_line (
  company_id uuid NOT NULL,
  report_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  source_row integer NOT NULL CHECK (source_row > 0),
  entry_date date NOT NULL,
  account_code text NOT NULL CHECK (length(btrim(account_code)) BETWEEN 1 AND 120),
  description text NOT NULL DEFAULT '' CHECK (length(description) <= 500),
  debit_minor bigint NOT NULL CHECK (debit_minor BETWEEN 0 AND 1000000000000000),
  credit_minor bigint NOT NULL CHECK (credit_minor BETWEEN 0 AND 1000000000000000),
  balance_minor bigint,
  PRIMARY KEY (company_id, report_id, line_no),
  FOREIGN KEY (company_id, report_id) REFERENCES public.tfai_ledger_report (company_id, id)
);
-- AR and AP aging rows
CREATE TABLE public.tfai_ledger_aging_line (
  company_id uuid NOT NULL,
  report_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  source_row integer NOT NULL CHECK (source_row > 0),
  party text NOT NULL CHECK (length(btrim(party)) BETWEEN 1 AND 200),
  document_number text CHECK (document_number IS NULL OR length(document_number) <= 60),
  document_date date,
  due_date date,
  total_minor bigint NOT NULL,
  buckets jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(buckets) = 'object'),
  PRIMARY KEY (company_id, report_id, line_no),
  FOREIGN KEY (company_id, report_id) REFERENCES public.tfai_ledger_report (company_id, id)
);
-- chart-of-accounts rows as exported
CREATE TABLE public.tfai_coa_line (
  company_id uuid NOT NULL,
  report_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  source_row integer NOT NULL CHECK (source_row > 0),
  account_code text NOT NULL CHECK (length(btrim(account_code)) BETWEEN 1 AND 120),
  account_name text NOT NULL DEFAULT '' CHECK (length(account_name) <= 200),
  account_type text NOT NULL DEFAULT '' CHECK (length(account_type) <= 80),
  active boolean NOT NULL,
  gifi_code text CHECK (gifi_code IS NULL OR gifi_code ~ '^[0-9]{4}$'),
  PRIMARY KEY (company_id, report_id, line_no), UNIQUE (company_id, report_id, account_code),
  FOREIGN KEY (company_id, report_id) REFERENCES public.tfai_ledger_report (company_id, id)
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_ledger_detail_line', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_aging_line', 'BUSINESS_HISTORY', NULL), ('tfai_coa_line', 'BUSINESS_HISTORY', NULL);

-- forced RLS: read and written only by the K3 definer functions; the runtime has no grant; rows never change
DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_detail_line', 'tfai_ledger_aging_line', 'tfai_coa_line'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)',
                   t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
  END LOOP;
END
$rls$;

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the last ISO date of a text (the export's preamble), or NULL
CREATE FUNCTION public.tfai_ledger_preamble_date(p_text text) RETURNS date
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v date;
BEGIN
  FOR m IN SELECT regexp_matches(coalesce(p_text, ''), '([0-9]{4}-[0-9]{2}-[0-9]{2})', 'g') LOOP
    v := coalesce(public.tfai_iso_date(m[1]), v);
  END LOOP;
  RETURN v;
END
$fn$;

-- the first ISO date of a text, or NULL
CREATE FUNCTION public.tfai_ledger_preamble_first_date(p_text text) RETURNS date
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_iso_date((regexp_match(coalesce(p_text, ''), '([0-9]{4}-[0-9]{2}-[0-9]{2})'))[1])
$fn$;

-- a date cell of an export: ISO, or empty (NULL); anything else is not a date (NULL)
CREATE FUNCTION public.tfai_ledger_cell_date(p_text text) RETURNS date
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN btrim(coalesce(p_text, '')) ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
              THEN public.tfai_iso_date(btrim(p_text)) END
$fn$;

-- the columns each kind takes: required keys, and the keys that may be named
CREATE FUNCTION public.tfai_ledger_report_columns(p_kind text, OUT required text[], OUT allowed text[])
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_kind
           WHEN 'GL_DETAIL' THEN ARRAY['date']
           WHEN 'AR_AGING' THEN ARRAY['party', 'total']
           WHEN 'AP_AGING' THEN ARRAY['party', 'total']
           WHEN 'CHART_OF_ACCOUNTS' THEN ARRAY['code', 'name'] END,
         CASE p_kind
           WHEN 'GL_DETAIL' THEN ARRAY['date', 'account', 'description', 'debit', 'credit', 'amount', 'balance']
           WHEN 'AR_AGING' THEN ARRAY['party', 'document', 'date', 'due', 'total', 'current', 'days_1_30',
                                      'days_31_60', 'days_61_90', 'days_over_90']
           WHEN 'AP_AGING' THEN ARRAY['party', 'document', 'date', 'due', 'total', 'current', 'days_1_30',
                                      'days_31_60', 'days_61_90', 'days_over_90']
           WHEN 'CHART_OF_ACCOUNTS' THEN ARRAY['code', 'name', 'type', 'active', 'gifi'] END
$fn$;

-- the report as the tools show it: kind, as-of, age in days, coverage, source, figures
CREATE FUNCTION public.tfai_ledger_report_json(r public.tfai_ledger_report) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'report_id', r.id, 'kind', r.kind, 'source_id', r.source_id, 'as_of', r.as_of, 'asof_basis', r.asof_basis,
    'age_days', public.tfai_clock()::date - r.as_of, 'currency', r.currency,
    'coverage', CASE WHEN r.coverage_from IS NOT NULL OR r.coverage_to IS NOT NULL
                     THEN jsonb_build_object('from', r.coverage_from, 'to', r.coverage_to) END,
    'account_code', r.account_code, 'row_count', r.row_count, 'lines_sha256', r.lines_sha256,
    'opening', CASE WHEN r.opening_minor IS NOT NULL THEN public.tfai_minor_decimal(r.opening_minor, r.currency) END,
    'closing', CASE WHEN r.closing_minor IS NOT NULL THEN public.tfai_minor_decimal(r.closing_minor, r.currency) END,
    'balance_side', r.balance_side, 'columns', r.columns, 'imported_at', r.imported_at))
$fn$;

-- ledger_report_import: one GL detail, aging or chart-of-accounts export (LED-002, LED-010, YIN-007)
CREATE FUNCTION public.tfai_ledger_report_import_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  src record;
  v_kind text := p ->> 'kind';
  v_cols jsonb := p -> 'columns';
  v_req text[];
  v_allowed text[];
  v_cur text := upper(coalesce(p ->> 'currency', 'CAD'));
  v_asof date := public.tfai_intake_run_date(p, 'as_of');
  v_basis text := 'DECLARED';
  v_acct_param text := nullif(btrim(coalesce(p ->> 'account_code', '')), '');
  v_lines text[];
  v_head text[];
  v_f text[];
  col jsonb := '{}'::jsonb;
  v_missing text[] := '{}';
  v_pre text := '';
  hi int;
  i int;
  k text;
  rows jsonb := '[]'::jsonb;
  v_row jsonb;
  n int := 0;
  v_id uuid := gen_random_uuid();
  v_sha text;
  v_date date;
  v_dr bigint;
  v_cr bigint;
  v_amt bigint;
  v_bal bigint;
  v_acct text;
  v_text text;
  v_open bigint;
  v_close bigint;
  v_side text;
  v_sides jsonb := '{}'::jsonb;  -- account -> DEBIT or CREDIT (from its first moving row)
  v_run jsonb := '{}'::jsonb;  -- account -> running balance
  v_move bigint;
  v_from date;
  v_to date;
  v_pre_from date;
  v_tot bigint;
  v_bk jsonb;
  v_bsum bigint;
  v_active boolean;
  v_gifi text;
  r public.tfai_ledger_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_kind IS NULL OR v_kind NOT IN ('GL_DETAIL', 'AR_AGING', 'AP_AGING', 'CHART_OF_ACCOUNTS') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind'));
  END IF;
  SELECT c.required, c.allowed INTO v_req, v_allowed FROM public.tfai_ledger_report_columns(v_kind) c;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_currency WHERE code = v_cur) THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'currency'));
  END IF;
  IF jsonb_typeof(v_cols) IS DISTINCT FROM 'object'
     OR EXISTS (SELECT 1 FROM jsonb_each(v_cols) e
                 WHERE e.key <> ALL (v_allowed) OR jsonb_typeof(e.value) <> 'string'
                    OR length(e.value #>> '{}') NOT BETWEEN 1 AND 80)
     OR EXISTS (SELECT 1 FROM unnest(v_req) q WHERE NOT v_cols ? q) THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'columns'));
  END IF;
  IF v_kind = 'GL_DETAIL' THEN
    IF (v_cols ? 'amount') = (v_cols ? 'debit' OR v_cols ? 'credit') OR (v_cols ? 'debit') <> (v_cols ? 'credit') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'columns'));
    END IF;
    IF NOT v_cols ? 'account' AND v_acct_param IS NULL THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account_code'));
    END IF;
    IF v_acct_param IS NOT NULL AND length(v_acct_param) > 120 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account_code'));
    END IF;
  ELSIF v_acct_param IS NOT NULL THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account_code'));
  END IF;
  SELECT s.*, t.body INTO src FROM public.tfai_source_record s
    LEFT JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.company_id = p_company AND s.id = public.tfai_uuid(p ->> 'source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "source_id"}'; END IF;
  IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  -- the same export again: the report it gave (YIN-007: no second snapshot)
  SELECT * INTO r FROM public.tfai_ledger_report WHERE company_id = p_company AND source_id = src.id AND kind = v_kind;
  IF FOUND THEN
    IF r.columns = v_cols AND r.currency = v_cur AND (v_asof IS NULL OR r.as_of = v_asof)
       AND r.account_code IS NOT DISTINCT FROM (CASE WHEN v_cols ? 'account' THEN NULL ELSE v_acct_param END) THEN
      RETURN public.tfai_ledger_report_json(r) || jsonb_build_object('outcome', 'UNCHANGED');
    END IF;
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('report_id', r.id)::text;
  END IF;
  IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  v_lines := regexp_split_to_array(regexp_replace(src.body, E'\r\n?', E'\n', 'g'), E'\n');
  -- the header row: the first that holds every named column; the rows above it are the preamble
  hi := NULL;
  FOR i IN 1 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_head := public.tfai_csv_fields(v_lines[i], ',');
    col := '{}'::jsonb;
    FOR n IN 1 .. cardinality(v_head) LOOP
      IF NOT col ? lower(btrim(v_head[n])) THEN col := col || jsonb_build_object(lower(btrim(v_head[n])), n); END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE NOT col ? lower(btrim(e.value))) THEN
      hi := i;
      EXIT;
    END IF;
    v_pre := v_pre || v_lines[i] || E'\n';
  END LOOP;
  IF hi IS NULL THEN
    -- the columns the export lacks: those absent from the row that holds the most of them
    SELECT coalesce(array_agg(e.value ORDER BY e.key), '{}') INTO v_missing
      FROM jsonb_each_text(v_cols) e
     WHERE NOT EXISTS (
       SELECT 1 FROM (SELECT x.l FROM unnest(v_lines) x(l) WHERE btrim(x.l) <> ''
                       ORDER BY (SELECT count(*) FROM jsonb_each_text(v_cols) e2, unnest(public.tfai_csv_fields(x.l, ',')) h
                                  WHERE lower(btrim(h)) = lower(btrim(e2.value))) DESC LIMIT 1) best,
                      unnest(public.tfai_csv_fields(best.l, ',')) h2
        WHERE lower(btrim(h2)) = lower(btrim(e.value)));
    PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('fields', to_jsonb(v_missing)));
  END IF;
  -- the as-of date: the call's, else the preamble's last date (LED-002, YIN-007)
  IF v_asof IS NULL THEN
    v_asof := public.tfai_ledger_preamble_date(v_pre);
    v_basis := 'EXPORT_HEADER';
  END IF;
  IF v_asof IS NULL THEN PERFORM public.tfai_refuse('E-SNAPSHOT-ASOF', jsonb_build_object('field', 'as_of')); END IF;
  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
  -- the rows
  FOR i IN hi + 1 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], ',');
    IF cardinality(v_f) < cardinality(v_head) THEN
      PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i));
    END IF;
    IF v_kind = 'GL_DETAIL' THEN
      v_date := public.tfai_ledger_cell_date(v_f[(col ->> lower(btrim(v_cols ->> 'date')))::int]);
      v_acct := CASE WHEN v_cols ? 'account' THEN btrim(v_f[(col ->> lower(btrim(v_cols ->> 'account')))::int])
                     ELSE v_acct_param END;
      v_text := CASE WHEN v_cols ? 'description'
                     THEN left(public.tfai_mask_digits(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'description')))::int])), 500)
                     ELSE '' END;
      IF v_cols ? 'amount' THEN
        v_amt := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'amount')))::int], v_cur);
        v_dr := greatest(v_amt, 0);
        v_cr := greatest(-v_amt, 0);
      ELSE
        v_dr := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'debit')))::int], v_cur);
        v_cr := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'credit')))::int], v_cur);
        IF v_dr < 0 OR v_cr < 0 THEN
          PERFORM public.tfai_refuse('E-INPUT-AMOUNT', jsonb_build_object('field', 'row ' || i));
        END IF;
      END IF;
      v_bal := CASE WHEN v_cols ? 'balance'
                         AND btrim(v_f[(col ->> lower(btrim(v_cols ->> 'balance')))::int]) <> ''
                    THEN public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'balance')))::int], v_cur) END;
      IF v_date IS NULL THEN
        -- an undated row: the opening or closing balance line (of the export, or of the account it names in a
        -- multi-account export), or a total, or a heading without an amount (skipped). R1B-REV-011: anything else is a
        -- transaction row that cannot be read, refused with its row
        IF array_to_string(v_f, ' ') !~* '((starting|opening|beginning|ending|closing) balance|(^|[^a-z])totals?([^a-z]|$))' THEN
          IF btrim(v_f[(col ->> lower(btrim(v_cols ->> 'date')))::int]) <> '' THEN
            PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'row ' || i, 'rule', 'INVALID_DATE'));
          END IF;
          IF v_dr <> 0 OR v_cr <> 0 OR v_bal IS NOT NULL THEN
            PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'row ' || i, 'rule', 'UNDATED_AMOUNT'));
          END IF;
        END IF;
        v_amt := coalesce(v_bal, v_dr - v_cr);
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_cols ? 'account' THEN
            IF coalesce(v_acct, '') <> '' THEN v_run := v_run || jsonb_build_object(v_acct, v_amt); END IF;
          ELSE
            v_open := v_amt;
          END IF;
        ELSIF array_to_string(v_f, ' ') ~* '(ending|closing) balance' THEN
          IF v_cols ? 'account' THEN
            IF coalesce(v_acct, '') <> '' AND (v_run ->> v_acct) IS NOT NULL AND (v_run ->> v_acct)::bigint <> v_amt THEN
              PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
            END IF;
          ELSE
            v_close := v_amt;
          END IF;
        END IF;
        CONTINUE;
      END IF;
      IF v_acct IS NULL OR v_acct = '' OR length(v_acct) > 120 THEN
        PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i));
      END IF;
      -- the running balance: debit-normal or credit-normal, from the first row that moves it
      IF v_bal IS NOT NULL THEN
        v_move := v_dr - v_cr;
        IF NOT v_run ? v_acct THEN
          v_run := v_run || jsonb_build_object(v_acct, CASE WHEN v_open IS NOT NULL AND (v_cols ? 'account') IS FALSE
                                                            THEN v_open END);
        END IF;
        v_side := v_sides ->> v_acct;
        IF v_side IS NULL AND v_move <> 0 AND (v_run ->> v_acct) IS NOT NULL THEN
          v_side := CASE WHEN v_bal = (v_run ->> v_acct)::bigint + v_move THEN 'DEBIT'
                         WHEN v_bal = (v_run ->> v_acct)::bigint - v_move THEN 'CREDIT' END;
          IF v_side IS NULL THEN
            PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
          END IF;
          v_sides := v_sides || jsonb_build_object(v_acct, v_side);
        END IF;
        IF (v_run ->> v_acct) IS NOT NULL AND v_side IS NOT NULL
           AND v_bal <> (v_run ->> v_acct)::bigint + (CASE v_side WHEN 'DEBIT' THEN v_move ELSE -v_move END) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
        END IF;
        v_run := v_run || jsonb_build_object(v_acct, v_bal);
      END IF;
      n := n + 1;
      v_from := least(v_from, v_date);
      v_to := greatest(v_to, v_date);
      rows := rows || jsonb_build_array(jsonb_build_object('n', n, 'row', i, 'date', v_date, 'account', v_acct,
                                                           'text', v_text, 'dr', v_dr, 'cr', v_cr, 'bal', v_bal));
    ELSIF v_kind IN ('AR_AGING', 'AP_AGING') THEN
      v_text := btrim(v_f[(col ->> lower(btrim(v_cols ->> 'party')))::int]);
      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
      v_tot := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'total')))::int], v_cur);
      v_bk := '{}'::jsonb;
      v_bsum := 0;
      FOREACH k IN ARRAY ARRAY['current', 'days_1_30', 'days_31_60', 'days_61_90', 'days_over_90'] LOOP
        IF v_cols ? k THEN
          v_amt := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> k)))::int], v_cur);
          v_bk := v_bk || jsonb_build_object(k, v_amt);
          v_bsum := v_bsum + v_amt;
        END IF;
      END LOOP;
      IF v_bk <> '{}'::jsonb AND v_bsum <> v_tot THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
      END IF;
      n := n + 1;
      rows := rows || jsonb_build_array(jsonb_build_object(
        'n', n, 'row', i, 'party', left(public.tfai_mask_digits(v_text), 200),
        'doc', CASE WHEN v_cols ? 'document'
                    THEN nullif(left(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'document')))::int]), 60), '') END,
        'date', CASE WHEN v_cols ? 'date'
                     THEN public.tfai_ledger_cell_date(v_f[(col ->> lower(btrim(v_cols ->> 'date')))::int]) END,
        'due', CASE WHEN v_cols ? 'due'
                    THEN public.tfai_ledger_cell_date(v_f[(col ->> lower(btrim(v_cols ->> 'due')))::int]) END,
        'total', v_tot, 'buckets', v_bk));
    ELSE  -- CHART_OF_ACCOUNTS
      v_acct := btrim(v_f[(col ->> lower(btrim(v_cols ->> 'code')))::int]);
      CONTINUE WHEN v_acct = '';
      IF length(v_acct) > 120 THEN PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i)); END IF;
      IF EXISTS (SELECT 1 FROM jsonb_array_elements(rows) x WHERE upper(x ->> 'code') = upper(v_acct)) THEN
        PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i));
      END IF;
      v_text := CASE WHEN v_cols ? 'active' THEN lower(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'active')))::int])) END;
      v_active := CASE WHEN v_text IS NULL OR v_text IN ('', 'true', 'yes', 'y', 'active', '1') THEN true
                       WHEN v_text IN ('false', 'no', 'n', 'inactive', 'archived', '0') THEN false END;
      IF v_active IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'row ' || i)); END IF;
      v_gifi := CASE WHEN v_cols ? 'gifi' THEN nullif(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'gifi')))::int]), '') END;
      IF v_gifi IS NOT NULL AND v_gifi !~ '^[0-9]{4}$' THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'row ' || i));
      END IF;
      n := n + 1;
      rows := rows || jsonb_build_array(jsonb_build_object(
        'n', n, 'row', i, 'code', v_acct,
        'name', left(public.tfai_mask_digits(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'name')))::int])), 200),
        'type', CASE WHEN v_cols ? 'type'
                     THEN left(btrim(v_f[(col ->> lower(btrim(v_cols ->> 'type')))::int]), 80) ELSE '' END,
        'active', v_active, 'gifi', v_gifi));
    END IF;
  END LOOP;
  IF v_kind = 'GL_DETAIL' THEN
    -- the export's closing balance: the closing line, else the last running balance (one-account export)
    IF NOT v_cols ? 'account' THEN
      v_side := v_sides ->> v_acct_param;
      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'closing'));
      END IF;
      IF v_close IS NOT NULL AND v_open IS NOT NULL THEN
        v_move := coalesce((SELECT sum((x ->> 'dr')::bigint - (x ->> 'cr')::bigint) FROM jsonb_array_elements(rows) x), 0);
        IF v_close <> v_open + (CASE WHEN v_side = 'CREDIT' THEN -v_move ELSE v_move END)
           AND (v_side IS NOT NULL OR v_close <> v_open - v_move) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'closing'));
        END IF;
      END IF;
      v_close := coalesce(v_close, (v_run ->> v_acct_param)::bigint);
    ELSE
      v_open := NULL;
      v_close := NULL;
      v_side := NULL;
    END IF;
    v_from := coalesce(CASE WHEN v_basis = 'EXPORT_HEADER' AND v_pre_from < v_asof THEN v_pre_from END, v_from);
    v_to := v_asof;
  END IF;
  SELECT encode(sha256(convert_to(coalesce(string_agg(x::text, E'\n' ORDER BY (x ->> 'n')::int), ''), 'UTF8')), 'hex')
    INTO v_sha FROM jsonb_array_elements(rows) x;
  INSERT INTO public.tfai_ledger_report (company_id, id, kind, source_id, as_of, currency, columns, row_count,
                                         lines_sha256, imported_by_id, imported_at, coverage_from, coverage_to,
                                         account_code, opening_minor, closing_minor, balance_side, asof_basis)
  VALUES (p_company, v_id, v_kind, src.id, v_asof, v_cur, v_cols, n, v_sha, p_user, public.tfai_clock(), v_from, v_to,
          CASE WHEN v_kind = 'GL_DETAIL' AND NOT v_cols ? 'account' THEN v_acct_param END, v_open, v_close, v_side,
          v_basis);
  IF v_kind = 'GL_DETAIL' THEN
    INSERT INTO public.tfai_ledger_detail_line (company_id, report_id, line_no, source_row, entry_date, account_code,
                                                description, debit_minor, credit_minor, balance_minor)
    SELECT p_company, v_id, (x ->> 'n')::int, (x ->> 'row')::int, (x ->> 'date')::date, x ->> 'account', x ->> 'text',
           (x ->> 'dr')::bigint, (x ->> 'cr')::bigint, (x ->> 'bal')::bigint
      FROM jsonb_array_elements(rows) x;
  ELSIF v_kind IN ('AR_AGING', 'AP_AGING') THEN
    INSERT INTO public.tfai_ledger_aging_line (company_id, report_id, line_no, source_row, party, document_number,
                                               document_date, due_date, total_minor, buckets)
    SELECT p_company, v_id, (x ->> 'n')::int, (x ->> 'row')::int, x ->> 'party', x ->> 'doc', (x ->> 'date')::date,
           (x ->> 'due')::date, (x ->> 'total')::bigint, x -> 'buckets'
      FROM jsonb_array_elements(rows) x;
  ELSE
    INSERT INTO public.tfai_coa_line (company_id, report_id, line_no, source_row, account_code, account_name,
                                      account_type, active, gifi_code)
    SELECT p_company, v_id, (x ->> 'n')::int, (x ->> 'row')::int, x ->> 'code', x ->> 'name', x ->> 'type',
           (x ->> 'active')::boolean, x ->> 'gifi'
      FROM jsonb_array_elements(rows) x;
  END IF;
  SELECT * INTO r FROM public.tfai_ledger_report WHERE company_id = p_company AND id = v_id;
  PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_REPORT_IMPORTED', 'ledger_report:' || v_id,
                            jsonb_build_object('kind', v_kind, 'source_id', src.id, 'as_of', v_asof, 'rows', n,
                                               'lines_sha256', v_sha));
  RETURN public.tfai_ledger_report_json(r)
         || jsonb_build_object('current', public.tfai_ledger_report_is_current(p_company, r), 'outcome', 'RECORDED');
END
$fn$;

-- the current report of a kind (and account): newest as-of, then the later import (LED-002)
CREATE FUNCTION public.tfai_ledger_report_current(p_company uuid, p_kind text, p_account text)
  RETURNS public.tfai_ledger_report
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_ledger_report
   WHERE company_id = p_company AND kind = p_kind AND account_code IS NOT DISTINCT FROM p_account
   ORDER BY as_of DESC, seq DESC LIMIT 1
$fn$;

CREATE FUNCTION public.tfai_ledger_report_is_current(p_company uuid, r public.tfai_ledger_report) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (public.tfai_ledger_report_current(p_company, r.kind, r.account_code)).id = r.id
$fn$;

-- ledger_snapshot_status: the current snapshot of each kind with as-of, age and coverage; every report; warnings
CREATE FUNCTION public.tfai_ledger_snapshot_status_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_max int;
  v_today date := public.tfai_clock()::date;
  v_kinds jsonb := '[]'::jsonb;
  v_warn jsonb := '[]'::jsonb;
  k text;
  cur public.tfai_ledger_report;
  per record;
  j record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF p ? 'max_age_days' THEN
    IF jsonb_typeof(p -> 'max_age_days') <> 'number' OR (p ->> 'max_age_days') !~ '^[0-9]{1,4}$'
       OR (p ->> 'max_age_days')::int NOT BETWEEN 1 AND 3660 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'max_age_days'));
    END IF;
  END IF;
  v_max := coalesce((p ->> 'max_age_days')::int, 31);
  -- the R0 journal exports of the current designation
  SELECT s.id, s.as_of::date AS as_of, s.period_start, s.period_end, s.source_id, s.form
    INTO j FROM public.tfai_ledger_snapshot s
   WHERE s.company_id = p_company AND s.form = 'JOURNAL_LINES'
   ORDER BY s.as_of DESC, s.imported_at DESC LIMIT 1;
  IF j.id IS NOT NULL THEN
    v_kinds := v_kinds || jsonb_build_array(jsonb_build_object(
      'kind', 'JOURNAL_LINES', 'current', jsonb_build_object(
        'snapshot_id', j.id, 'as_of', j.as_of, 'age_days', v_today - j.as_of, 'source_id', j.source_id,
        'coverage', jsonb_build_object('from', j.period_start, 'to', j.period_end)),
      'count', (SELECT count(*) FROM public.tfai_ledger_snapshot s WHERE s.company_id = p_company
                                                                      AND s.form = 'JOURNAL_LINES')));
    IF v_today - j.as_of > v_max THEN
      v_warn := v_warn || jsonb_build_array(jsonb_build_object('warning', 'SNAPSHOT_OLD', 'kind', 'JOURNAL_LINES',
                                                               'as_of', j.as_of, 'age_days', v_today - j.as_of));
    END IF;
  END IF;
  FOR cur IN
    SELECT DISTINCT ON (x.kind, x.account_code) x.*
      FROM public.tfai_ledger_report x WHERE x.company_id = p_company
     ORDER BY x.kind, x.account_code, x.as_of DESC, x.seq DESC
  LOOP
    k := cur.kind;
    v_kinds := v_kinds || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
      'kind', k, 'account_code', cur.account_code, 'current', public.tfai_ledger_report_json(cur),
      'reports', (SELECT jsonb_agg(jsonb_build_object('report_id', x.id, 'as_of', x.as_of, 'source_id', x.source_id,
                                                      'imported_at', x.imported_at, 'current', x.id = cur.id)
                                   ORDER BY x.as_of DESC, x.seq DESC)
                    FROM public.tfai_ledger_report x
                   WHERE x.company_id = p_company AND x.kind = k
                     AND x.account_code IS NOT DISTINCT FROM cur.account_code))));
    IF v_today - cur.as_of > v_max THEN
      v_warn := v_warn || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'warning', 'SNAPSHOT_OLD', 'kind', k, 'account_code', cur.account_code, 'as_of', cur.as_of,
        'age_days', v_today - cur.as_of)));
    END IF;
  END LOOP;
  -- a year-end trial balance or aging missing after a fiscal year ended
  FOR per IN SELECT f.id, f.label, f.end_date FROM public.tfai_fiscal_period f
              WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date < v_today
              ORDER BY f.end_date LOOP
    FOREACH k IN ARRAY ARRAY['TRIAL_BALANCE', 'AR_AGING', 'AP_AGING'] LOOP
      IF NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = k
                                                                AND x.as_of = per.end_date) THEN
        v_warn := v_warn || jsonb_build_array(jsonb_build_object('warning', 'YEAR_END_SNAPSHOT_MISSING', 'kind', k,
                                                                 'period', per.label, 'as_of', per.end_date));
      END IF;
    END LOOP;
  END LOOP;
  RETURN jsonb_build_object('max_age_days', v_max, 'today', v_today, 'kinds', v_kinds, 'warnings', v_warn);
END
$fn$;

-- tool wrappers
CREATE FUNCTION public.tfai_tool_ledger_report_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_ledger_report_import_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_snapshot_status(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_ledger_snapshot_status_do(public.tfai_ctx_company_id(), p);
END
$fn$;

-- the coverage slots: the four ledger kinds are delivered (the WP-04 increment D list, with WP-06's kinds)
CREATE OR REPLACE FUNCTION public.tfai_expected_kinds()
  RETURNS TABLE (kind text, scope text, delivered boolean, delivered_by text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('STATEMENT', 'ACCOUNT', true, 'R0 statement_import'),
         ('GL_DETAIL', 'LEDGER', true, 'WP-06 ledger_report_import'),
         ('TRIAL_BALANCE', 'LEDGER', true, 'WP-04 trial_balance_import'),
         ('AR_AGING', 'LEDGER', true, 'WP-06 ledger_report_import'),
         ('AP_AGING', 'LEDGER', true, 'WP-06 ledger_report_import'),
         ('CHART_OF_ACCOUNTS', 'LEDGER', true, 'WP-06 ledger_report_import'),
         ('CPA_FINAL_STATEMENTS', 'FILED_YEAR', true, 'WP-04 reference_register'),
         ('T2_RETURN', 'FILED_YEAR', true, 'WP-04 reference_register'),
         ('PAYROLL', 'PAYROLL', false, 'R5')
$fn$;

-- R1B-REV-011: the GL_DETAIL slot of a fiscal year from the coverage of the GL exports (see the header)
CREATE FUNCTION public.tfai_gl_year_coverage(p_company uuid, p_period uuid, p_end date)
  RETURNS TABLE (state text, documents jsonb)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_start date;
  v_year datemultirange;
  v_all datemultirange;
  v_acc datemultirange;
  v_req text[];
  v_basis text;
  v_gaps jsonb := '[]'::jsonb;
  v_tb uuid;
  a text;
BEGIN
  SELECT f.start_date INTO v_start FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = p_period;
  v_start := coalesce(v_start, p_end);
  v_year := datemultirange(daterange(v_start, p_end, '[]'));
  -- the GL exports whose coverage meets the year
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'report_id', t.id, 'source_id', t.source_id, 'as_of', t.as_of, 'account_code', t.account_code,
           'coverage_from', coalesce(t.coverage_from, t.coverage_to, t.as_of), 'coverage_to', coalesce(t.coverage_to, t.as_of),
           'sha256', sr.blob_sha256)) ORDER BY t.seq), '[]'::jsonb)
    INTO documents
    FROM public.tfai_ledger_report t
    JOIN public.tfai_source_record sr ON sr.company_id = t.company_id AND sr.id = t.source_id
   WHERE t.company_id = p_company AND t.kind = 'GL_DETAIL'
     AND coalesce(t.coverage_from, t.coverage_to, t.as_of) <= p_end AND coalesce(t.coverage_to, t.as_of) >= v_start;
  IF jsonb_array_length(documents) = 0 THEN
    state := 'MISSING';
    RETURN NEXT;
    RETURN;
  END IF;
  SELECT coalesce(range_agg(daterange(coalesce(t.coverage_from, t.coverage_to, t.as_of), coalesce(t.coverage_to, t.as_of),
                                      '[]')), '{}'::datemultirange)
    INTO v_all FROM public.tfai_ledger_report t
   WHERE t.company_id = p_company AND t.kind = 'GL_DETAIL' AND t.account_code IS NULL;
  -- the accounts the year must cover: the year-end trial balance's, else the chart of accounts' active ones
  SELECT r.id INTO v_tb FROM public.tfai_ledger_report r
   WHERE r.company_id = p_company AND r.kind = 'TRIAL_BALANCE' AND r.as_of = p_end ORDER BY r.seq DESC LIMIT 1;
  IF v_tb IS NOT NULL THEN
    v_basis := 'TRIAL_BALANCE';
    SELECT coalesce(array_agg(DISTINCT btrim(l.account_code)), '{}') INTO v_req FROM public.tfai_ledger_report_line l
     WHERE l.company_id = p_company AND l.report_id = v_tb AND (l.debit_minor <> 0 OR l.credit_minor <> 0);
  ELSE
    SELECT r.id INTO v_tb FROM public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL) r;
    IF v_tb IS NOT NULL THEN
      v_basis := 'CHART_OF_ACCOUNTS';
      SELECT coalesce(array_agg(DISTINCT btrim(l.account_code)), '{}') INTO v_req FROM public.tfai_coa_line l
       WHERE l.company_id = p_company AND l.report_id = v_tb AND l.active;
    END IF;
  END IF;
  IF v_basis IS NULL THEN  -- no list of accounts: only an all-account export covers the year
    IF NOT isempty(v_year - v_all) THEN
      v_gaps := jsonb_build_array(jsonb_build_object('account_code', NULL, 'ranges', public.tfai_date_gaps(v_year - v_all)));
    END IF;
  ELSE
    FOREACH a IN ARRAY v_req LOOP
      SELECT v_all + coalesce(range_agg(daterange(coalesce(t.coverage_from, t.coverage_to, t.as_of),
                                                  coalesce(t.coverage_to, t.as_of), '[]')), '{}'::datemultirange)
        INTO v_acc FROM public.tfai_ledger_report t
       WHERE t.company_id = p_company AND t.kind = 'GL_DETAIL' AND upper(btrim(t.account_code)) = upper(a);
      IF NOT isempty(v_year - v_acc) THEN
        v_gaps := v_gaps || jsonb_build_object('account_code', a, 'ranges', public.tfai_date_gaps(v_year - v_acc));
      END IF;
    END LOOP;
  END IF;
  IF jsonb_array_length(v_gaps) = 0 THEN
    state := 'RECEIVED';
  ELSE
    state := 'MISSING';
    documents := documents || jsonb_build_array(jsonb_build_object(
      'kind', 'COVERAGE_GAPS', 'required_accounts_basis', coalesce(v_basis, 'UNKNOWN'),
      'gaps', (SELECT jsonb_agg(g ORDER BY g ->> 'account_code') FROM jsonb_array_elements(v_gaps) g)));
  END IF;
  RETURN NEXT;
END
$fn$;

-- the days of a multirange as inclusive ranges
CREATE FUNCTION public.tfai_date_gaps(p datemultirange) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('from', lower(r), 'to', upper(r) - 1) ORDER BY lower(r)), '[]'::jsonb)
    FROM unnest(p) r
$fn$;

-- the yearly slot of a ledger kind: received by a report of the kind as of the year end (WP-04 D handled the trial
-- balance only; R1B-REV-011: GL detail by its coverage); patched by exact anchor, the reverse applies the inverse
DO $do$
DECLARE
  v_def text := pg_get_functiondef('public.tfai_expected_slot_year(uuid,uuid,text,date)'::regprocedure);
  v_old0 text := $a$  IF p_kind = 'TRIAL_BALANCE' THEN$a$;
  v_new0 text := $a$  IF p_kind = 'GL_DETAIL' THEN  -- R1B-REV-011: by coverage of the required accounts and days
    SELECT x.state, x.documents INTO state, documents FROM public.tfai_gl_year_coverage(p_company, p_period, p_end) x;
    RETURN NEXT;
    RETURN;
  ELSIF p_kind IN ('TRIAL_BALANCE', 'AR_AGING', 'AP_AGING', 'CHART_OF_ACCOUNTS') THEN  -- WP-06 A$a$;
  v_old1 text := $a$           count(DISTINCT sr.blob_sha256)
      INTO documents, state
      FROM public.tfai_ledger_report t$a$;
  v_new1 text := $a$           -- one export per account scope (a GL detail export per account is not a duplicate)  -- WP-06 A
           CASE WHEN count(*) = 0 THEN 0
                ELSE count(DISTINCT sr.blob_sha256) - count(DISTINCT coalesce(t.account_code, '')) + 1 END
      INTO documents, state
      FROM public.tfai_ledger_report t$a$;
  v_old2 text := $a$     WHERE t.company_id = p_company AND t.kind = 'TRIAL_BALANCE' AND t.as_of = p_end;$a$;
  v_new2 text := $a$     WHERE t.company_id = p_company AND t.kind = p_kind AND t.as_of = p_end;$a$;
BEGIN
  IF (length(v_def) - length(replace(v_def, v_old0, ''))) / length(v_old0) <> 1
     OR (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1
     OR (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_expected_slot_year';
  END IF;
  EXECUTE replace(replace(replace(v_def, v_old0, v_new0), v_old1, v_new1), v_old2, v_new2);
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_ledger_report_import_do(uuid, bigint, jsonb),
  public.tfai_ledger_snapshot_status_do(uuid, jsonb), public.tfai_tool_ledger_report_import(jsonb),
  public.tfai_tool_ledger_snapshot_status(jsonb), public.tfai_ledger_report_json(public.tfai_ledger_report),
  public.tfai_ledger_report_current(uuid, text, text),
  public.tfai_ledger_report_is_current(uuid, public.tfai_ledger_report),
  public.tfai_ledger_report_columns(text), public.tfai_ledger_preamble_date(text),
  public.tfai_ledger_preamble_first_date(text), public.tfai_ledger_cell_date(text),
  public.tfai_gl_year_coverage(uuid, uuid, date), public.tfai_date_gaps(datemultirange) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_ledger_report_import_do(uuid, bigint, jsonb),
  public.tfai_ledger_snapshot_status_do(uuid, jsonb), public.tfai_tool_ledger_report_import(jsonb),
  public.tfai_tool_ledger_snapshot_status(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- nothing in these rows changes; no delete except the Owner's reset (the WP-04 guard of the trial balance lines)
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_reference_guard() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;
DO $trg$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_detail_line', 'tfai_ledger_aging_line', 'tfai_coa_line'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.tfai_reference_guard()',
                   t || '_guard', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON public.%I FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) '
                   'EXECUTE FUNCTION public.tfai_reference_guard()', t || '_no_delete', t);
  END LOOP;
END
$trg$;
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_reference_guard() FROM tfai_migrator;
RESET ROLE;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('ledger_report_import', 'tfai_tool_ledger_report_import', 'DENY_LEDGER_REPORT_IMPORT', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{source_id,kind,columns,as_of,currency,account_code}',
   'Import a ledger report export (GL_DETAIL, AR_AGING, AP_AGING or CHART_OF_ACCOUNTS) from a registered ledger CSV '
   || 'as a dated snapshot: columns names the export''s header of each field; the as-of date comes from the export''s '
   || 'heading or the call. The same export again changes nothing; an older as-of never becomes current.'),
  ('ledger_snapshot_status', 'tfai_tool_ledger_snapshot_status', 'DENY_LEDGER_SNAPSHOT_STATUS', NULL, NULL, true,
   'IMPORT_SOURCES', false, true, '{max_age_days}',
   'The ledger snapshots of the company: for each kind the current one with as-of, age in days and coverage, every '
   || 'report of the kind, and warnings for a snapshot older than the age limit (default 31 days) or a year-end '
   || 'trial balance or aging missing after the year ended.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 28;
UPDATE public.tfai_instance SET schema_head = 28;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
