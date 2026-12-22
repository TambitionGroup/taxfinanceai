-- Correction found while the first-use steps were checked against the deployed release (2026-12-22; FSD 1.0 Part B FU-2,
-- FU-3 item 4, FU-17, FU-18; LED-002, LED-010, SRC-007; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-USE-001   a ledger export that came in through the Drive intake could not be imported. K3 gives every CSV of
--                    the automation agent the kind STATEMENT_CSV (tfai_intake_kind: the agent knows the media type only),
--                    the kind never changes, and snapshot_import, ledger_report_import and trial_balance_import took
--                    LEDGER_SNAPSHOT only (E-INPUT-KIND). Now the first import decides the use of such a file:
--                      - the three ledger imports also take a CSV registered by the agent that no statement was
--                        imported from;
--                      - statement_import refuses a CSV that a ledger import has used (E-INPUT-KIND), so one file is
--                        never both a statement and a ledger export;
--                      - a file whose kind the user declared (source_candidate, the Operator path) keeps the R0 rule;
--                      - both sides take one lock per source, so two imports at the same time cannot both use it.
--                    The kind of the source record is not changed.
--   REL-R1-USE-002   a ledger report that is a PDF could be registered, read by the AI host and confirmed, but no import
--                    took the reading, so no ledger PDF ever became a report or reached a reconciliation (INT-001,
--                    YIN-007, LED-002, LED-010). FU-3 item 4 stands: K3 has no PDF parser; the host reads the Processed
--                    copy, K3 decides the binding and the user confirms every value. Now:
--                      - extraction_submit takes the rows of a table as printed (parameter table, by page): each row is
--                        one value row.<n> (CSV text; row.1 holds the column names);
--                      - ledger_report_import and trial_balance_import take record_id, a LEDGER_EXPORT reading, instead
--                        of source_id. The columns, as-of date, period, currency and account come from the reading and
--                        the rows go through the same code as a CSV export. The checks of the figures run before the
--                        confirmation is asked for: a reading that does not add up is refused naming its row, one that
--                        does but is not confirmed is refused with E-VALUE-UNCONFIRMED. Nothing is stored either way;
--                      - a reading is checked for completeness where a CSV need not be: rows numbered without a gap, an
--                        opening and a closing balance for every account of a GL detail, the total of an aging, debits
--                        equal to credits in a trial balance;
--                      - a corrected reading (supersedes_record_id) of the same file gives a new report; the earlier one
--                        stays and is no longer current.
--   REL-R1-USE-003   a bank or card reconciliation took a journal export with an entry number per row only. A general
--                    ledger report by account has none, so it could not be reconciled against, as CSV or as PDF. A
--                    GL_DETAIL import now also records its rows as a snapshot of form ACCOUNT_LINES, which
--                    reconciliation_run takes when it holds the account; the ledger balance is the report's opening
--                    balance plus its rows. An account stays on one form from month to month (E-SNAPSHOT-NONE, reason
--                    LEDGER_FORM), because the rows of two forms cannot be told to be the same row. The entry compare,
--                    the change requests and the readback still need JOURNAL_LINES. The line "Balance Change" of such a
--                    report is a balance line, not a transaction.
--   REL-R1-USE-004   the CSV reports of a ledger other than the example one could not be imported when they print dates in
--                    another form than YYYY-MM-DD, the account as a heading over its rows, no name over the account column
--                    or a title above the trial balance (LED-001: Wave is the example, not a mandatory vendor). Now
--                    ledger_report_import takes date_format (the forms of a statement mapping), account_sections and
--                    period_start; a column without a name is named by its position (#1); titles above and one-cell lines
--                    below a trial balance are skipped, and so is its total row. An account heading is resolved to the code
--                    of the current chart of accounts when it is one account's code, name or both. What cannot be read for
--                    certain is refused with its row; the same file can then be read by the AI host (REL-R1-USE-002).
--
--
-- The statement and the ledger export import are code of the registered parser (WP-03: a parser version names one
-- code, tfai_parser_current refuses any other): CSV@3 = CSV@2 with this check. CSV@2 is retired; its records keep its
-- name. What a file is read as does not change.
--
-- Every tool keeps its name; ledger_report_import takes four parameters more, trial_balance_import and
-- extraction_submit one each. Schema head 37. Reversible while no report was imported
-- from a reading and no ACCOUNT_LINES snapshot exists.

-- ---------------------------------------------------------------------------- 1. tables (REL-R1-USE-002, -003)
ALTER TABLE public.tfai_ledger_report DROP CONSTRAINT tfai_ledger_report_company_id_source_id_kind_key;
ALTER TABLE public.tfai_ledger_report
  ADD COLUMN record_id uuid,
  ADD COLUMN date_format text,
  ADD COLUMN openings jsonb CHECK (openings IS NULL OR jsonb_typeof(openings) = 'object'),
  ADD CONSTRAINT tfai_ledger_report_record_fk FOREIGN KEY (company_id, record_id)
    REFERENCES public.tfai_extraction_record (company_id, id),
  ADD CONSTRAINT tfai_ledger_report_source_kind_record UNIQUE NULLS NOT DISTINCT (company_id, source_id, kind, record_id);
COMMENT ON COLUMN public.tfai_ledger_report.openings IS
  'GL_DETAIL: account -> opening balance in minor units, debit less credit; null when its side cannot be told';

ALTER TABLE public.tfai_ledger_snapshot DROP CONSTRAINT tfai_ledger_snapshot_company_id_source_id_key;
ALTER TABLE public.tfai_ledger_snapshot DROP CONSTRAINT tfai_ledger_snapshot_form_check;
ALTER TABLE public.tfai_ledger_snapshot DROP CONSTRAINT tfai_ledger_snapshot_check3;
ALTER TABLE public.tfai_ledger_snapshot ALTER COLUMN mapping_id DROP NOT NULL;
ALTER TABLE public.tfai_ledger_snapshot
  ADD COLUMN report_id uuid,
  ADD CONSTRAINT tfai_ledger_snapshot_report_fk FOREIGN KEY (company_id, report_id)
    REFERENCES public.tfai_ledger_report (company_id, id),
  ADD CONSTRAINT tfai_ledger_snapshot_form_check
    CHECK (form IN ('JOURNAL_LINES', 'INVOICE_LIST', 'UNSUPPORTED', 'ACCOUNT_LINES')),
  ADD CONSTRAINT tfai_ledger_snapshot_identity CHECK (form IN ('UNSUPPORTED', 'ACCOUNT_LINES') OR entry_identity IS NOT NULL),
  ADD CONSTRAINT tfai_ledger_snapshot_origin CHECK ((form = 'ACCOUNT_LINES') = (report_id IS NOT NULL)
                                                    AND (form = 'ACCOUNT_LINES') = (mapping_id IS NULL));
CREATE UNIQUE INDEX tfai_ledger_snapshot_source ON public.tfai_ledger_snapshot (company_id, source_id) WHERE report_id IS NULL;
CREATE UNIQUE INDEX tfai_ledger_snapshot_report ON public.tfai_ledger_snapshot (company_id, report_id) WHERE report_id IS NOT NULL;
-- the ACCOUNT_LINES snapshot is written by the K3 import function
GRANT INSERT ON public.tfai_ledger_snapshot, public.tfai_ledger_row TO tfai_svc;
CREATE POLICY tfai_ledger_snapshot_svc_insert ON public.tfai_ledger_snapshot FOR INSERT TO tfai_svc WITH CHECK (report_id IS NOT NULL);
CREATE POLICY tfai_ledger_row_svc_insert ON public.tfai_ledger_row FOR INSERT TO tfai_svc WITH CHECK (true);

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_source_use_do(p_company uuid, p_source uuid, p_use text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_kind text;
  v_agent boolean;
  v_ok boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-use:' || p_company || ':' || p_source, 0));
  SELECT s.kind, coalesce(v.verifier_kind = 'APPS_SCRIPT', false) INTO v_kind, v_agent
    FROM public.tfai_source_record s
    LEFT JOIN public.tfai_verification_receipt v ON v.company_id = s.company_id AND v.id = s.decided_receipt_id
   WHERE s.company_id = p_company AND s.id = p_source;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF p_use = 'LEDGER' THEN
    v_ok := v_kind = 'LEDGER_SNAPSHOT'
         OR (v_kind = 'STATEMENT_CSV' AND v_agent
             AND NOT EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = p_source));
  ELSE
    v_ok := v_kind = 'STATEMENT_CSV'
         AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report t WHERE t.company_id = p_company AND t.source_id = p_source)
         AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot t WHERE t.company_id = p_company AND t.source_id = p_source);
  END IF;
  IF NOT v_ok THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_source_use_do(uuid, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_source_use_do(uuid, uuid, text) TO tfai_app;

-- extraction_submit, parameter table: [{"page": n, "rows": ["<CSV text of one printed row>", ...]}, ...] in reading order,
-- with the confidence (or its reason) of the whole table. Each row becomes the value row.<n>, located by page and line.
CREATE FUNCTION public.tfai_extract_table(p jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t jsonb := p -> 'table';
  v_conf jsonb;
  v_vals jsonb;
BEGIN
  IF NOT p ? 'table' THEN RETURN p; END IF;
  IF jsonb_typeof(t) IS DISTINCT FROM 'object' OR jsonb_typeof(t -> 'pages') IS DISTINCT FROM 'array'
     OR EXISTS (SELECT 1 FROM jsonb_object_keys(t) k WHERE k NOT IN ('pages', 'confidence', 'confidence_reason'))
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(t -> 'pages') g
                 WHERE jsonb_typeof(g) <> 'object' OR jsonb_typeof(g -> 'page') IS DISTINCT FROM 'number'
                    OR jsonb_typeof(g -> 'rows') IS DISTINCT FROM 'array'
                    OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE jsonb_typeof(g) WHEN 'object' THEN g ELSE '{}' END) k
                                WHERE k NOT IN ('page', 'rows')))
     OR (p ? 'values' AND jsonb_typeof(p -> 'values') <> 'array')
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p -> 'values', '[]')) x WHERE x ->> 'key' ~ '^row\.') THEN
    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  v_conf := jsonb_strip_nulls(jsonb_build_object('confidence', t -> 'confidence', 'confidence_reason', t -> 'confidence_reason'));
  SELECT coalesce(jsonb_agg(jsonb_build_object('key', 'row.' || q.n, 'value', q.v,
                                               'locator', jsonb_build_object('page', q.page, 'line', q.line)) || v_conf
                            ORDER BY q.n), '[]') INTO v_vals
    FROM (SELECT row_number() OVER (ORDER BY g.o, w.o) n, g.x -> 'page' page, w.o line, w.v
            FROM jsonb_array_elements(t -> 'pages') WITH ORDINALITY g(x, o),
                 jsonb_array_elements(g.x -> 'rows') WITH ORDINALITY w(v, o)) q;
  RETURN (p - 'table') || jsonb_build_object('values', coalesce(p -> 'values', '[]') || v_vals);
END
$fn$;

-- the reading of a ledger report as an import takes it: its rows as the text of an export, its column names, as-of date,
-- period start, currency and account, and whether every value is confirmed and usable
CREATE FUNCTION public.tfai_ledger_reading_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_extraction_record;
  k text;
  v_vals jsonb;
  v_ok boolean;
  v_n int;
  v_max int;
  v_body text;
  v_head text[];
  v_asof date;
  v_from date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  FOREACH k IN ARRAY ARRAY['source_id', 'columns', 'as_of', 'currency', 'account_code', 'date_format', 'period_start',
                           'account_sections'] LOOP
    IF p ? k THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', k, 'rule', 'FROM_READING')); END IF;
  END LOOP;
  SELECT * INTO r FROM public.tfai_extraction_record WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "record_id"}'; END IF;
  IF r.kind <> 'LEDGER_EXPORT' OR r.method = 'PARSER' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  IF r.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
  SELECT coalesce(jsonb_object_agg(v.key, v.value) FILTER (WHERE v.key !~ '^row\.'), '{}'),
         coalesce(bool_and(public.tfai_value_usable(v.id)), false),
         count(*) FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$'),
         max(substring(v.key FROM '^row\.([1-9][0-9]{0,5})$')::int),
         string_agg(v.value, E'\n' ORDER BY substring(v.key FROM '^row\.([1-9][0-9]{0,5})$')::int)
           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$')
    INTO v_vals, v_ok, v_n, v_max, v_body
    FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present;
  -- row.1 (the column names) to row.<n> without a gap, one line each: a refusal's "row n" is the value row.<n>
  IF v_n < 1 OR v_n <> v_max OR cardinality(regexp_split_to_array(v_body, E'[\r\n]')) <> v_n THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'record_id', 'rule', 'ROWS'));
  END IF;
  v_head := ARRAY(SELECT lower(btrim(h)) FROM unnest(public.tfai_csv_fields(split_part(v_body, E'\n', 1), ',')) h);
  IF cardinality(v_head) <> (SELECT count(DISTINCT h) FROM unnest(v_head) h) OR '' = ANY (v_head) THEN
    PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row 1'));
  END IF;
  v_asof := public.tfai_iso_date(v_vals ->> 'as_of');
  IF v_asof IS NULL THEN PERFORM public.tfai_refuse('E-SNAPSHOT-ASOF', jsonb_build_object('field', 'as_of')); END IF;
  v_from := public.tfai_iso_date(v_vals ->> 'period_start');
  IF v_from > v_asof OR (v_vals ? 'period_start' AND v_from IS NULL) THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', 'period_start'));
  END IF;
  RETURN jsonb_build_object('record_id', r.id, 'source_id', r.source_id, 'currency', r.currency, 'as_of', v_asof,
                            'period_start', v_from, 'account_code', v_vals ->> 'account_code', 'body', v_body, 'usable', v_ok,
                            'columns', (SELECT jsonb_object_agg(h, h) FROM unnest(v_head) h));
END
$fn$;

-- the CSV of a ledger report as the imports read it, line for line: named columns only by position where the export names
-- none (#<n>), dates in p_format as YYYY-MM-DD, the account of a section heading on every row of its section (column
-- "(account section)"), no title above and no one-cell line below a trial balance. A text it cannot place is left as it is
-- for the import to refuse
CREATE FUNCTION public.tfai_ledger_csv_layout(p_company uuid, p_kind text, p_body text, p_cols jsonb, p_format text,
                                              p_sections boolean) RETURNS text
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_lines text[] := regexp_split_to_array(regexp_replace(p_body, E'\r\n?', E'\n', 'g'), E'\n');
  v_f text[];
  col jsonb;
  hi int;
  w int;
  i int;
  c int;
  k text;
  v_sec text;
  v_used boolean := false;  -- the open section has dated rows
  v_closed boolean := false;  -- its total or closing line was read
  v_dated boolean;
  v_filled int;
BEGIN
  FOR i IN 1 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    BEGIN
      v_f := public.tfai_csv_fields(v_lines[i], ',');
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      RETURN p_body;
    END;
    w := cardinality(v_f);
    FOR c IN 1 .. w LOOP
      IF btrim(v_f[c]) = '' THEN v_f[c] := '#' || c; END IF;
    END LOOP;
    SELECT jsonb_object_agg(lower(btrim(q.h)), q.o ORDER BY q.o DESC) INTO col FROM unnest(v_f) WITH ORDINALITY q(h, o);
    IF NOT EXISTS (SELECT 1 FROM jsonb_each_text(p_cols) e
                    WHERE NOT (p_sections AND e.key = 'account') AND NOT col ? lower(btrim(e.value))) THEN
      hi := i;
      EXIT;
    END IF;
  END LOOP;
  IF hi IS NULL THEN RETURN p_body; END IF;
  IF p_sections THEN v_f := v_f || '(account section)'::text; END IF;
  v_lines[hi] := public.tfai_csv_line(v_f);
  IF p_kind = 'TRIAL_BALANCE' THEN
    FOR i IN 1 .. hi - 1 LOOP v_lines[i] := ''; END LOOP;
  END IF;
  FOR i IN hi + 1 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], ',');
    v_filled := (SELECT count(*) FROM unnest(v_f) x WHERE btrim(x) <> '');
    IF p_kind = 'TRIAL_BALANCE' THEN
      IF v_filled <= 1 AND cardinality(v_f) < w THEN v_lines[i] := ''; END IF;
      CONTINUE;
    END IF;
    IF p_sections THEN
      WHILE cardinality(v_f) < w LOOP v_f := v_f || ''::text; END LOOP;
    ELSIF cardinality(v_f) < w THEN
      CONTINUE;
    END IF;
    v_dated := false;
    FOREACH k IN ARRAY ARRAY['date', 'due'] LOOP
      CONTINUE WHEN NOT p_cols ? k;
      c := (col ->> lower(btrim(p_cols ->> k)))::int;
      IF p_format IS NOT NULL AND btrim(v_f[c]) <> '' THEN
        BEGIN
          v_f[c] := public.tfai_parse_date(v_f[c], p_format)::text;
        EXCEPTION WHEN SQLSTATE 'TFA01' THEN NULL;
        END;
      END IF;
      v_dated := v_dated OR (k = 'date' AND public.tfai_ledger_cell_date(v_f[c]) IS NOT NULL);
    END LOOP;
    IF p_sections THEN
      IF v_dated THEN
        IF v_closed THEN  -- a dated row after the total belongs to no heading that was read
          PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i));
        END IF;
        v_used := true;
      ELSIF v_filled = 1 AND array_to_string(v_f, ' ')
              !~* '((starting|opening|beginning|ending|closing) balance|balance change|net movement|(^|[^a-z])totals?([^a-z]|$))' THEN
        -- a heading; not while the section above it has rows and no total or closing line: that text may be a row's
        IF v_used THEN PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i)); END IF;
        v_sec := public.tfai_ledger_section_account(p_company, btrim(array_to_string(v_f, ' ')));
        v_closed := false;
        v_f := array_fill(''::text, ARRAY[w]);
      ELSIF array_to_string(v_f, ' ') ~* '((ending|closing) balance|(^|[^a-z])totals?([^a-z]|$))' THEN
        v_used := false;
        v_closed := true;  -- the undated lines after it (closing balance, balance change) are still of its account
      END IF;
      v_f := v_f || coalesce(v_sec, '');
    END IF;
    v_lines[i] := public.tfai_csv_line(v_f);
  END LOOP;
  RETURN array_to_string(v_lines, E'\n');
END
$fn$;

CREATE FUNCTION public.tfai_csv_line(p_fields text[]) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT string_agg(CASE WHEN f ~ '[",]' THEN '"' || replace(f, '"', '""') || '"' ELSE f END, ',' ORDER BY o)
    FROM unnest(p_fields) WITH ORDINALITY q(f, o)
$fn$;

-- the account a heading names: the code of the one account of the current chart whose code, name, or code and name it is,
-- else the heading itself
CREATE FUNCTION public.tfai_ledger_section_account(p_company uuid, p_text text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN count(DISTINCT l.account_code) = 1 THEN min(l.account_code) ELSE p_text END
    FROM public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL) r
    JOIN public.tfai_coa_line l ON l.company_id = r.company_id AND l.report_id = r.id
   WHERE regexp_replace(upper(p_text), '[^[:alnum:]]+', ' ', 'g') IN (
           SELECT regexp_replace(upper(x), '[^[:alnum:]]+', ' ', 'g')
             FROM unnest(ARRAY[l.account_code, l.account_name, l.account_code || ' ' || l.account_name,
                               l.account_name || ' ' || l.account_code]) x)
$fn$;

-- the rows of a GL detail report as an ACCOUNT_LINES snapshot of the designated ledger (none designated: none recorded;
-- the same import again records it once a ledger is designated). Its period never ends after the file was uploaded
CREATE FUNCTION public.tfai_ledger_account_snapshot_do(p_company uuid, p_user bigint, p_report uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_ledger_report;
  d public.tfai_ledger_designation;
  s public.tfai_source_record;
  v_id uuid;
  v_asof timestamptz;
  v_end date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO r FROM public.tfai_ledger_report WHERE company_id = p_company AND id = p_report AND kind = 'GL_DETAIL';
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT x.id INTO v_id FROM public.tfai_ledger_snapshot x WHERE x.company_id = p_company AND x.report_id = r.id;
  IF FOUND THEN RETURN v_id; END IF;
  SELECT * INTO d FROM public.tfai_ledger_designation x WHERE x.company_id = p_company AND x.superseded_at IS NULL;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO s FROM public.tfai_source_record x WHERE x.company_id = p_company AND x.id = r.source_id;
  v_asof := least((r.as_of + 1)::timestamp AT TIME ZONE 'America/Toronto' - interval '1 second', s.uploaded_at);
  v_end := least(coalesce(r.coverage_to, r.as_of), (v_asof AT TIME ZONE 'America/Toronto')::date);
  IF r.coverage_from IS NULL OR r.coverage_from > v_end THEN RETURN NULL; END IF;
  v_id := gen_random_uuid();
  INSERT INTO public.tfai_ledger_snapshot (company_id, id, designation_id, ledger_identity, readback_key, source_id,
    mapping_id, report_id, as_of, period_start, period_end, coverage_basis, uploaded_by, uploaded_at, imported_by, form,
    entry_identity, account_code_rule, row_count, source_identity_state)
  VALUES (p_company, v_id, d.id, d.ledger_identity, d.readback_key, r.source_id, NULL, r.id, v_asof, r.coverage_from, v_end,
          coalesce(r.asof_basis, 'DECLARED'), s.uploaded_by_id, s.uploaded_at, p_user, 'ACCOUNT_LINES', NULL, 'EXACT',
          r.row_count, s.identity_state);
  INSERT INTO public.tfai_ledger_row (company_id, snapshot_id, row_no, source_row, entry_date, account_code, debit_minor,
    credit_minor, currency, memo, memo_tokens)
  SELECT p_company, v_id, l.line_no, l.source_row, l.entry_date, l.account_code, l.debit_minor, l.credit_minor, r.currency,
         l.description, public.tfai_memo_tokens(l.description)
    FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = r.id;
  RETURN v_id;
END
$fn$;

-- whether a snapshot can answer for an account code: a journal export covers every account; a report covers those it lists
CREATE FUNCTION public.tfai_recon_snapshot_has(s public.tfai_ledger_snapshot, p_code text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT s.form = 'JOURNAL_LINES'
      OR (s.form = 'ACCOUNT_LINES'
          AND (EXISTS (SELECT 1 FROM public.tfai_ledger_report r
                        WHERE r.company_id = s.company_id AND r.id = s.report_id AND r.openings ? p_code)
               OR EXISTS (SELECT 1 FROM public.tfai_ledger_row x
                           WHERE x.company_id = s.company_id AND x.snapshot_id = s.id AND x.account_code = p_code)))
$fn$;
REVOKE ALL ON FUNCTION public.tfai_extract_table(jsonb), public.tfai_ledger_reading_do(uuid, jsonb),
  public.tfai_ledger_account_snapshot_do(uuid, bigint, uuid), public.tfai_csv_line(text[]),
  public.tfai_ledger_csv_layout(uuid, text, text, jsonb, text, boolean), public.tfai_ledger_section_account(uuid, text),
  public.tfai_recon_snapshot_has(public.tfai_ledger_snapshot, text) FROM PUBLIC;


DO $do$
DECLARE
  d text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_tool_snapshot_import(jsonb)', $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$,
     $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$,
     $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$IF src.kind <> 'LEDGER_SNAPSHOT' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;$a$,
     $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$],
    ['public.tfai_r0_statement_import(jsonb)', $a$IF src.kind <> 'STATEMENT_CSV' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;  -- S03R-04$a$,
     $a$PERFORM public.tfai_source_use_do(v_cid, src.id, 'STATEMENT');  -- S03R-04, REL-R1-USE-001$a$],
    -- REL-R1-USE-002 and -003
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  r public.tfai_ledger_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
$a$,
     $a$  r public.tfai_ledger_report;
  rd jsonb;  -- REL-R1-USE-002: the reading, when the call names one
  v_opens jsonb := '{}'::jsonb;  -- account -> opening balance as shown
  v_ends jsonb := '{}'::jsonb;  -- account -> closing balance as shown
  v_aging bigint;
  v_start date := public.tfai_intake_run_date(p, 'period_start');  -- REL-R1-USE-004
  v_fmt text := p ->> 'date_format';
  v_sect boolean := coalesce((p ->> 'account_sections')::boolean, false);
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'record_id' THEN
    rd := public.tfai_ledger_reading_do(p_company, p);
    p := p || jsonb_build_object('source_id', rd ->> 'source_id');
    v_cols := rd -> 'columns';
    v_cur := rd ->> 'currency';
    v_asof := (rd ->> 'as_of')::date;
    v_acct_param := nullif(btrim(coalesce(rd ->> 'account_code', '')), '');
    v_start := (rd ->> 'period_start')::date;
  END IF;
  IF v_fmt NOT IN ('%Y-%m-%d', '%Y/%m/%d', '%m/%d/%Y', '%d/%m/%Y', '%d-%m-%Y', '%Y%m%d') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'date_format'));
  END IF;
  IF v_start IS NOT NULL AND rd IS NULL AND v_kind IS DISTINCT FROM 'GL_DETAIL' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'period_start'));
  END IF;
  IF v_sect THEN
    IF v_kind IS DISTINCT FROM 'GL_DETAIL' OR v_acct_param IS NOT NULL OR v_cols ? 'account' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account_sections'));
    END IF;
    v_cols := v_cols || '{"account": "(account section)"}';
  END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$WHERE company_id = p_company AND source_id = src.id AND kind = v_kind;
  IF FOUND THEN$a$,
     $a$WHERE company_id = p_company AND source_id = src.id AND kind = v_kind
     AND record_id IS NOT DISTINCT FROM (rd ->> 'record_id')::uuid;
  IF FOUND AND (r.date_format IS DISTINCT FROM v_fmt OR v_start <> r.coverage_from) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('report_id', r.id)::text;
  END IF;
  IF FOUND THEN$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      RETURN public.tfai_ledger_report_json(r) || jsonb_build_object('outcome', 'UNCHANGED');$a$,
     $a$      RETURN public.tfai_ledger_report_json(r) || jsonb_build_object('outcome', 'UNCHANGED')
             || jsonb_strip_nulls(jsonb_build_object('record_id', r.record_id,
                  'snapshot_id', public.tfai_ledger_account_snapshot_do(p_company, p_user, r.id)));$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  v_lines := regexp_split_to_array(regexp_replace(src.body,$a$,
     $a$  IF rd IS NULL THEN
    IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
    PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  END IF;
  v_lines := regexp_split_to_array(regexp_replace(CASE
      WHEN rd IS NOT NULL THEN rd ->> 'body'
      WHEN v_sect OR v_fmt IS NOT NULL OR EXISTS (
        SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.value ~ '^#')
      THEN public.tfai_ledger_csv_layout(p_company, v_kind, src.body, v_cols, v_fmt, v_sect) ELSE src.body END,$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
$a$,
     $a$  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
  IF rd IS NOT NULL THEN
    v_basis := 'EXPORT_HEADER';  -- the dates the document prints, confirmed by the user
    IF v_kind = 'GL_DETAIL' AND v_start IS NULL THEN
      PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', 'period_start'));
    END IF;
  END IF;
  IF v_start > v_asof THEN PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', 'period_start')); END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$(starting|opening|beginning|ending|closing) balance|(^|[^a-z])totals?$a$,
     $a$(starting|opening|beginning|ending|closing) balance|balance change|net movement|(^|[^a-z])totals?$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            IF coalesce(v_acct, '') <> '' THEN v_run := v_run || jsonb_build_object(v_acct, v_amt); END IF;
          ELSE
            v_open := v_amt;
          END IF;$a$,
     $a$            IF coalesce(v_acct, '') <> '' THEN v_run := v_run || jsonb_build_object(v_acct, v_amt); END IF;
          ELSE
            v_open := v_amt;
          END IF;
          IF coalesce(v_acct, '') <> '' THEN v_opens := v_opens || jsonb_build_object(v_acct, v_amt); END IF;$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            v_close := v_amt;
          END IF;
$a$,
     $a$            v_close := v_amt;
          END IF;
          IF coalesce(v_acct, '') <> '' THEN v_ends := v_ends || jsonb_build_object(v_acct, v_amt); END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
$a$,
     $a$      IF rd IS NOT NULL AND v_text ~* '^total' THEN
        v_aging := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'total')))::int], v_cur);
      END IF;
      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    v_to := v_asof;
  END IF;
$a$,
     $a$    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL AND EXISTS (SELECT 1 FROM jsonb_array_elements(rows) x
                                        WHERE (x ->> 'date')::date NOT BETWEEN v_start AND v_asof) THEN
      PERFORM public.tfai_refuse('E-SNAPSHOT-PERIOD', jsonb_build_object('field', (
        SELECT 'row ' || (x ->> 'row') FROM jsonb_array_elements(rows) x
         WHERE (x ->> 'date')::date NOT BETWEEN v_start AND v_asof ORDER BY (x ->> 'n')::int LIMIT 1)));
    END IF;
    v_to := v_asof;
  END IF;
  IF rd IS NOT NULL THEN
    -- nothing of the document may be missing: every account from its opening to its closing balance; an aging's total
    IF v_kind = 'GL_DETAIL' THEN
      SELECT min(q.a) INTO v_text
        FROM (SELECT x ->> 'account' a FROM jsonb_array_elements(rows) x
              UNION SELECT jsonb_object_keys(v_opens) UNION SELECT jsonb_object_keys(v_ends)) q
       WHERE NOT (v_opens ? q.a AND v_ends ? q.a);
      IF v_text IS NOT NULL OR v_opens = '{}'::jsonb OR NOT v_cols ? 'balance' THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', coalesce('account ' || v_text, 'balance'),
                                                                          'rule', 'OPENING_AND_CLOSING'));
      END IF;
    ELSIF v_kind IN ('AR_AGING', 'AP_AGING')
          AND v_aging IS DISTINCT FROM (SELECT sum((x ->> 'total')::bigint)::bigint FROM jsonb_array_elements(rows) x) THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total'));
    END IF;
    IF NOT (rd ->> 'usable')::boolean THEN  -- the figures add up; the user's confirmation is what is missing
      PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));
    END IF;
  END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$                                         account_code, opening_minor, closing_minor, balance_side, asof_basis)$a$,
     $a$                                         account_code, opening_minor, closing_minor, balance_side, asof_basis,
                                         record_id, openings, date_format)$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_basis);
$a$,
     $a$          v_basis, (rd ->> 'record_id')::uuid,
          CASE WHEN v_kind = 'GL_DETAIL' THEN (  -- debit less credit; the side as the account's rows showed it
            SELECT coalesce(jsonb_object_agg(e.key, CASE WHEN e.value = '0'::jsonb THEN e.value
                                                         WHEN v_sides ->> e.key = 'DEBIT' THEN e.value
                                                         WHEN v_sides ->> e.key = 'CREDIT' THEN to_jsonb(-(e.value)::bigint)
                                                         ELSE 'null'::jsonb END), '{}')
              FROM jsonb_each(v_opens) e) END, v_fmt);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$         || jsonb_build_object('current', public.tfai_ledger_report_is_current(p_company, r), 'outcome', 'RECORDED');$a$,
     $a$         || jsonb_build_object('current', public.tfai_ledger_report_is_current(p_company, r), 'outcome', 'RECORDED')
         || jsonb_strip_nulls(jsonb_build_object('record_id', r.record_id,
              'snapshot_id', public.tfai_ledger_account_snapshot_do(p_company, p_user, r.id)));$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  r public.tfai_ledger_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
$a$,
     $a$  r public.tfai_ledger_report;
  rd jsonb;  -- REL-R1-USE-002: the reading, when the call names one
  v_sum bigint := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  IF p ? 'record_id' THEN
    rd := public.tfai_ledger_reading_do(p_company, p);
    p := p || jsonb_build_object('source_id', rd ->> 'source_id');
    v_cols := rd -> 'columns';
    v_cur := rd ->> 'currency';
    v_asof := (rd ->> 'as_of')::date;
  END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001$a$,
     $a$IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$AND source_id = src.id AND kind = 'TRIAL_BALANCE';$a$,
     $a$AND source_id = src.id AND kind = 'TRIAL_BALANCE'
     AND record_id IS NOT DISTINCT FROM (rd ->> 'record_id')::uuid;$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05: verified bytes, the text is the file
  v_lines := regexp_split_to_array(regexp_replace(src.body,$a$,
     $a$  IF rd IS NULL THEN
    IF src.body IS NULL THEN RAISE EXCEPTION 'E-INPUT-SOURCE-TEXT' USING ERRCODE = 'TFA01'; END IF;
    PERFORM public.tfai_source_csv_check(src.id);  -- S03R-05: verified bytes, the text is the file
  END IF;
  v_lines := regexp_split_to_array(regexp_replace(CASE
      WHEN rd IS NOT NULL THEN rd ->> 'body'
      ELSE public.tfai_ledger_csv_layout(p_company, 'TRIAL_BALANCE', src.body, v_cols, NULL, false) END,$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$                                         lines_sha256, imported_by_id, imported_at)
  VALUES (p_company, v_id, 'TRIAL_BALANCE', src.id, v_asof, v_cur, v_cols, 0, repeat('0', 64), p_user,
          public.tfai_clock());$a$,
     $a$                                         lines_sha256, imported_by_id, imported_at, record_id)
  VALUES (p_company, v_id, 'TRIAL_BALANCE', src.id, v_asof, v_cur, v_cols, 0, repeat('0', 64), p_user,
          public.tfai_clock(), (rd ->> 'record_id')::uuid);$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
$a$,
     $a$    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
    CONTINUE WHEN v_acct ~* '^(grand )?totals?$';  -- read as an account it would count every figure twice
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    n := n + 1;
    INSERT INTO public.tfai_ledger_report_line$a$,
     $a$    n := n + 1;
    v_sum := v_sum + v_dr - v_cr;
    INSERT INTO public.tfai_ledger_report_line$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  SELECT encode(sha256(convert_to(coalesce(string_agg(upper(btrim(l.account_code)) || '|' || l.debit_minor || '|'$a$,
     $a$  IF rd IS NOT NULL THEN
    IF n = 0 OR v_sum <> 0 THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'DEBITS_EQUAL_CREDITS'));
    END IF;
    IF NOT (rd ->> 'usable')::boolean THEN  -- the figures add up; the user's confirmation is what is missing
      PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));
    END IF;
  END IF;
  SELECT encode(sha256(convert_to(coalesce(string_agg(upper(btrim(l.account_code)) || '|' || l.debit_minor || '|'$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$  snap public.tfai_ledger_snapshot;
$a$,
     $a$  snap public.tfai_ledger_snapshot;
  v_form text;  -- REL-R1-USE-003: the form of ledger export the account's other months were reconciled with
$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$  SELECT s.* INTO snap FROM public.tfai_ledger_snapshot s JOIN public.tfai_ledger_designation d
      ON d.company_id = s.company_id AND d.id = s.designation_id AND d.superseded_at IS NULL
   WHERE s.company_id = p_company AND s.form = 'JOURNAL_LINES' AND s.period_start <= p_month AND s.period_end >= v_me
   ORDER BY s.as_of DESC, s.imported_at DESC, s.id DESC LIMIT 1;
  IF NOT FOUND THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'NO_COVERING_SNAPSHOT'));
  END IF;
$a$,
     $a$  SELECT s.form INTO v_form FROM public.tfai_recon_run r JOIN public.tfai_ledger_snapshot s
      ON s.company_id = r.company_id AND s.id = r.snapshot_id
   WHERE r.company_id = p_company AND r.account_id = p_account AND r.month <> p_month
   ORDER BY r.month DESC, r.run_no DESC LIMIT 1;
  SELECT s.* INTO snap FROM public.tfai_ledger_snapshot s JOIN public.tfai_ledger_designation d
      ON d.company_id = s.company_id AND d.id = s.designation_id AND d.superseded_at IS NULL
   WHERE s.company_id = p_company AND s.period_start <= p_month AND s.period_end >= v_me
     AND public.tfai_recon_snapshot_has(s, v_code)
   ORDER BY (s.form IS NOT DISTINCT FROM v_form) DESC, s.as_of DESC, s.imported_at DESC, s.id DESC LIMIT 1;
  IF NOT FOUND THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'NO_COVERING_SNAPSHOT'));
  ELSIF snap.form <> v_form THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'LEDGER_FORM'));
  END IF;
$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$  IF v_first IS NOT NULL AND snap.period_start <= v_first THEN
$a$,
     $a$  IF snap.form = 'ACCOUNT_LINES' THEN  -- REL-R1-USE-003: the report's opening balance plus its rows
    IF v_cstate = 'SINGLE' THEN
      v_l := (SELECT public.tfai_recon_ledger_signed(acct.kind, (g.openings ->> v_code)::bigint, NULL)
                FROM public.tfai_ledger_report g WHERE g.company_id = p_company AND g.id = snap.report_id)
             + coalesce((SELECT sum(r.signed) FROM public.tfai_recon_rows(p_company, snap.id, v_code, acct.kind) r
                          WHERE r.entry_date <= v_me), 0);
    END IF;
  ELSIF v_first IS NOT NULL AND snap.period_start <= v_first THEN
$a$],
    ['public.tfai_extraction_submit_do(uuid, bigint, jsonb)', $a$  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  -- FU-3 (S3R2-01)$a$,
     $a$  PERFORM public.tfai_call_guard(p_company, p_user);  -- R1A2-REV-001
  p := public.tfai_extract_table(p);  -- REL-R1-USE-002
  -- FU-3 (S3R2-01)$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs LOOP
    d := pg_get_functiondef(x[1]::regprocedure);
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-USE-001 patch of %: the anchor is not found exactly once', x[1];
    END IF;
    EXECUTE replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue (REL-R1-USE-002)
UPDATE public.tfai_tool SET params = params || '{record_id}', description = description
  || ' For a report that is a PDF, pass record_id' || CASE name WHEN 'ledger_report_import' THEN ' and kind' ELSE '' END
  || ' only: the LEDGER_EXPORT reading of extraction_submit whose table has the columns ' || CASE name
       WHEN 'trial_balance_import' THEN 'account, name, debit, credit (a total row has an empty account).'
       ELSE 'date, account, description, debit, credit, balance (GL_DETAIL: dates as YYYY-MM-DD, the account on every row, '
         || 'the opening and closing balance rows kept, undated); party, document, date, due, current, days_1_30, '
         || 'days_31_60, days_61_90, days_over_90, total (AR_AGING, AP_AGING; the total row kept); or code, name, type, '
         || 'active, gifi (CHART_OF_ACCOUNTS). Leave out a column the report does not print. An account is written the same '
         || 'way in every report: its code, or its name when the ledger prints no codes.' END
  || ' Call it before asking the user to confirm: it checks the figures first and answers E-VALUE-UNCONFIRMED when only '
  || 'the confirmation is missing.'
 WHERE name IN ('ledger_report_import', 'trial_balance_import');
UPDATE public.tfai_tool SET params = params || '{date_format,period_start,account_sections}', description = description
  || ' For a CSV: date_format when its dates are not YYYY-MM-DD (%m/%d/%Y, %d/%m/%Y, %d-%m-%Y, %Y/%m/%d, %Y%m%d); '
  || 'period_start, the first day of a GL_DETAIL report whose heading does not print it as YYYY-MM-DD; account_sections '
  || 'true, without an account column, when each account is a heading above its rows; a column without a name is named by '
  || 'its position (#1). A layout that is still refused is read like a PDF: extraction_submit, then record_id.'
 WHERE name = 'ledger_report_import';
UPDATE public.tfai_tool SET params = params || '{table}', description = description
  || ' A ledger report is read as a table: {pages: [{page, rows: [one CSV text per printed row, ...]}], confidence}, the '
  || 'first row the column names, with the values as_of, period_start and, for a one-account report without an account '
  || 'column, account_code beside it.'
 WHERE name = 'extraction_submit';

-- CSV@3. After a reverse and a new install, the retired CSV@3 row its records name is active again only if the code is
-- the same code; otherwise the install stops (as WP-03 increment E does for CSV@2).
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 2;
DO $do$
DECLARE
  r public.tfai_parser;
BEGIN
  SELECT * INTO r FROM public.tfai_parser WHERE id = 'CSV' AND version = 3;
  IF FOUND AND public.tfai_parser_code_sha256(r.functions) IS DISTINCT FROM r.code_sha256 THEN
    RAISE EXCEPTION 'E-PARSER-CODE: the retired parser CSV@3 names other code; the REL-R1-USE-001 migration stops';
  END IF;
END
$do$;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 3;
INSERT INTO public.tfai_parser (id, version, format, functions, code_sha256, status)
SELECT 'CSV', 3, 'CSV', q.f, public.tfai_parser_code_sha256(q.f), 'ACTIVE'
  FROM (SELECT functions || ARRAY['public.tfai_source_use_do(uuid,uuid,text)'] AS f
          FROM public.tfai_parser WHERE id = 'CSV' AND version = 2) q
 WHERE NOT EXISTS (SELECT 1 FROM public.tfai_parser WHERE id = 'CSV' AND version = 3);

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 37;
UPDATE public.tfai_instance SET schema_head = 37;
