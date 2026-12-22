-- Corrections of the release check TFAI-RR-REL-R1-005 (2026-12-22, REL-R1-UPD-001 to -005 and -009; FSD 1.0 Part B FU-3,
-- FU-17, FU-18; INT-015, CORE-007, LED-002, LED-010, NFR-021; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-UPD-001   an import that names a reading (record_id) did not take the one-use rule of REL-R1-USE-001, so one
--                    file could be a statement and a ledger report. tfai_reading_use_do now decides it for the three
--                    imports that take a reading, under the same lock as the CSV imports: a file a statement came from
--                    gives no ledger report and the reverse, and a kind the user declared is kept.
--   REL-R1-UPD-002   a general ledger whose movements do not lead from the opening to the closing balance passed when a
--                    row of it has no running balance. Every row now counts, with or without a balance cell; the opening
--                    balance plus the movements must be the closing balance for every account that shows both (as it is,
--                    or as credit less debit); an opening balance below rows of its account and a row below its closing
--                    balance are refused with their row.
--   REL-R1-UPD-003   the pages of a reading are consecutive and as many as the reading says the report has, and "pages
--                    a-b" is a value the user confirms; a ledger reading made without the table is not imported. The
--                    printed total of a trial balance must be the total of its debits and of its credits; a reading needs
--                    that row. The totals an account of a general ledger prints must be those of its rows. K3 has no PDF
--                    parser: what the host leaves out of a page it did read, with every printed total left out or still
--                    right, only the user's confirmation can find.
--   REL-R1-UPD-004   an opening balance that is not shown, or whose side cannot be told, was taken as zero in the
--                    reconciliation. It is now unknown: the ledger balance is not available and the month stays incomplete
--                    (LEDGER_BALANCE_UNAVAILABLE). Where the running balance settles the side, the opening balance is
--                    what the figures say it was. An outstanding row of an earlier month is no longer taken for a row
--                    the ledger lost when the report simply starts after it: its amount is in the opening balance.
--   REL-R1-UPD-005   dates that read as day/month and as month/day are taken only when the file settles it: a date of it
--                    that reads one way only, or a period printed above its rows that the other way would leave. Otherwise
--                    the import is refused (E-INPUT, rule DATE_AMBIGUOUS) and the file is read by the AI host with dates
--                    the user confirms. A heading that names two accounts of the chart, and a named column that the
--                    export has twice, are refused.
--
-- Parameter table of extraction_submit takes page_count. No table, column, role or tool changes; the registered parser
-- CSV@3 is the same code. Schema head 38. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the use of a file through a reading: the rule and the lock of tfai_source_use_do, for a file of any media type
CREATE FUNCTION public.tfai_reading_use_do(p_company uuid, p_source uuid, p_use text) RETURNS void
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
    v_ok := (v_kind <> 'STATEMENT_CSV' OR v_agent)
            AND NOT EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = p_source);
  ELSE
    v_ok := v_kind <> 'LEDGER_SNAPSHOT'
            AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report t WHERE t.company_id = p_company AND t.source_id = p_source)
            AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot t WHERE t.company_id = p_company AND t.source_id = p_source);
  END IF;
  IF NOT v_ok THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_reading_use_do(uuid, uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_reading_use_do(uuid, uuid, text) TO tfai_app;

-- whether the text above an export's rows prints a date in a form that reads one way only: YYYY-MM-DD, or with the month
-- as a word ("March 31, 2026", "31 Mar 2026"; the year may be missing from a first day: "January 1-March 31, 2026")
CREATE FUNCTION public.tfai_ledger_prints_date(p_text text, p_date date, p_yearless boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(p_text LIKE '%' || p_date::text || '%'
               OR p_text ~* ('(^|[^a-z])' || q.m || '[a-z]*\.? +0?' || q.d || '(st|nd|rd|th)?,? +' || q.y || '([^0-9]|$)')
               OR p_text ~* ('(^|[^0-9])0?' || q.d || '(st|nd|rd|th)? +' || q.m || '[a-z]*\.?,? +' || q.y || '([^0-9]|$)')
               OR (p_yearless AND p_text ~* ('(^|[^a-z])' || q.m || '[a-z]*\.? +0?' || q.d || ' *(-|–|to[^a-z])')), false)
    FROM (SELECT (ARRAY['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
                 )[extract(month FROM p_date)::int] AS m, extract(day FROM p_date)::int AS d,
                 extract(year FROM p_date)::int AS y) q
$fn$;

-- the first row whose dates read as day/month and as month/day alike when nothing in the file settles which; else null.
-- p_from and p_to count only where the text above the rows prints them
CREATE FUNCTION public.tfai_ledger_date_doubt(p_body text, p_cols jsonb, p_format text, p_from date, p_to date) RETURNS int
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_lines text[] := regexp_split_to_array(regexp_replace(p_body, E'\r\n?', E'\n', 'g'), E'\n');
  v_f text[];
  v_pre text := '';
  v_at int[];
  v_doubt int;
  v_to date;
  v_from date;
  m text[];
  a int;
  b int;
  y int;
  i int;
  c int;
BEGIN
  IF p_format IS NULL OR p_format NOT IN ('%m/%d/%Y', '%d/%m/%Y', '%d-%m-%Y') THEN RETURN NULL; END IF;
  FOR i IN 1 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], ',');
    IF v_at IS NULL THEN  -- the header row, as the import finds it: the first that holds every named column
      SELECT CASE WHEN bool_and(q.o IS NOT NULL) THEN array_agg(q.o ORDER BY e.key) FILTER (WHERE e.key IN ('date', 'due')) END
        INTO v_at
        FROM jsonb_each_text(p_cols) e
        LEFT JOIN LATERAL (SELECT min(u.o)::int o FROM unnest(v_f) WITH ORDINALITY u(h, o)
                            WHERE lower(btrim(CASE WHEN btrim(u.h) = '' THEN '#' || u.o ELSE u.h END)) = lower(btrim(e.value))) q
          ON true
       WHERE e.value <> '(account section)';
      IF v_at IS NOT NULL THEN
        v_to := coalesce(p_to, public.tfai_ledger_preamble_date(v_pre));
        v_from := coalesce(p_from, public.tfai_ledger_preamble_first_date(v_pre));
        v_to := CASE WHEN public.tfai_ledger_prints_date(v_pre, v_to, false) THEN v_to END;
        v_from := CASE WHEN v_from < v_to AND public.tfai_ledger_prints_date(v_pre, v_from, true) THEN v_from END;
      ELSE
        v_pre := v_pre || v_lines[i] || E'\n';
      END IF;
      CONTINUE;
    END IF;
    FOREACH c IN ARRAY v_at LOOP
      m := regexp_match(coalesce(v_f[c], ''), '^\s*([0-9]{1,2})[/-]([0-9]{1,2})[/-]([0-9]{4})\s*$');
      CONTINUE WHEN m IS NULL;
      a := m[1]::int;
      b := m[2]::int;
      y := m[3]::int;
      CONTINUE WHEN a = b OR a = 0 OR b = 0 OR y = 0;
      IF a > 12 OR b > 12 THEN RETURN NULL; END IF;  -- one way only, and the import reads it in p_format or refuses it
      IF c = v_at[1] AND p_cols ? 'date' THEN  -- the day of the entry, read the other way
        IF p_format = '%m/%d/%Y' AND (make_date(y, b, a) > v_to OR make_date(y, b, a) < v_from) THEN RETURN NULL; END IF;
        IF p_format <> '%m/%d/%Y' AND (make_date(y, a, b) > v_to OR make_date(y, a, b) < v_from) THEN RETURN NULL; END IF;
      END IF;
      v_doubt := coalesce(v_doubt, i);
    END LOOP;
  END LOOP;
  RETURN v_doubt;
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_ledger_prints_date(text, date, boolean),
  public.tfai_ledger_date_doubt(text, jsonb, text, date, date) FROM PUBLIC;

-- as in rel_r1_use.sql; NULL when the heading names more than one account of the chart
CREATE OR REPLACE FUNCTION public.tfai_ledger_section_account(p_company uuid, p_text text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE count(DISTINCT l.account_code) WHEN 0 THEN p_text WHEN 1 THEN min(l.account_code) END
    FROM public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL) r
    JOIN public.tfai_coa_line l ON l.company_id = r.company_id AND l.report_id = r.id
   WHERE regexp_replace(upper(p_text), '[^[:alnum:]]+', ' ', 'g') IN (
           SELECT regexp_replace(upper(x), '[^[:alnum:]]+', ' ', 'g')
             FROM unnest(ARRAY[l.account_code, l.account_name, l.account_code || ' ' || l.account_name,
                               l.account_name || ' ' || l.account_code]) x)
$fn$;

DO $do$
DECLARE
  d text;
  x text[];
  pairs text[] := ARRAY[
    -- REL-R1-UPD-001
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002
$a$,
     $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001, -002
  ELSE PERFORM public.tfai_reading_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-UPD-001
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002
$a$,
     $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001, -002
  ELSE PERFORM public.tfai_reading_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-UPD-001
$a$],
    ['public.tfai_statement_from_reading(jsonb)', $a$  IF rd ->> 'state' <> 'ACTIVE' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
$a$,
     $a$  IF rd ->> 'state' <> 'ACTIVE' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_reading_use_do(v_cid, (rd ->> 'source_id')::uuid, 'STATEMENT');  -- REL-R1-UPD-001
$a$],
    -- REL-R1-UPD-002 and -004: every row counts
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_aging bigint;
$a$,
     $a$  v_aging bigint;
  v_pend jsonb := '{}'::jsonb;  -- REL-R1-UPD-002: account -> debits less credits since its last known balance
  v_base jsonb := '{}'::jsonb;  -- account without an opening balance -> first known balance, movements up to it
  v_shown boolean;
  v_totals jsonb := '{}'::jsonb;  -- REL-R1-UPD-003: account -> its printed total debits and credits, of a reading
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        v_amt := coalesce(v_bal, v_dr - v_cr);
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
$a$,
     $a$        v_shown := EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount', 'balance')
                                                                     AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '');
        v_amt := CASE WHEN v_shown THEN coalesce(v_bal, v_dr - v_cr) END;  -- REL-R1-UPD-004: not shown is not zero
        IF rd IS NOT NULL AND v_cols ? 'debit' AND coalesce(v_acct, '') <> '' AND (v_dr <> 0 OR v_cr <> 0)
           AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)' THEN
          v_totals := v_totals || jsonb_build_object(v_acct, jsonb_build_array(v_dr, v_cr));
        END IF;
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ? coalesce(v_acct, '') OR v_opens ? coalesce(v_acct, '') THEN  -- REL-R1-UPD-002: above its rows, once
            PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'rule', 'OPENING_FIRST'));
          END IF;
          IF coalesce(v_acct, '') <> '' AND v_bal IS NULL AND v_amt <> 0 THEN  -- printed as a debit or a credit
            v_sides := v_sides || jsonb_build_object(v_acct, 'DEBIT');
          END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            IF coalesce(v_acct, '') <> '' AND (v_run ->> v_acct) IS NOT NULL AND (v_run ->> v_acct)::bigint <> v_amt THEN
$a$,
     $a$            IF coalesce(v_acct, '') <> '' AND (v_run ->> v_acct) IS NOT NULL  -- REL-R1-UPD-002: with the rows since
               AND (v_sides ? v_acct OR coalesce((v_pend ->> v_acct)::bigint, 0) = 0)
               AND (v_run ->> v_acct)::bigint + coalesce((v_pend ->> v_acct)::bigint, 0)
                     * (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -1 ELSE 1 END) <> v_amt THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      -- the running balance: debit-normal or credit-normal, from the first row that moves it
      IF v_bal IS NOT NULL THEN
        v_move := v_dr - v_cr;
        IF NOT v_run ? v_acct THEN
          v_run := v_run || jsonb_build_object(v_acct, CASE WHEN v_open IS NOT NULL AND (v_cols ? 'account') IS FALSE
                                                            THEN v_open END);
        END IF;
$a$,
     $a$      IF v_ends ? v_acct THEN  -- REL-R1-UPD-002: a row below its account's closing balance
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'rule', 'CLOSING_LAST'));
      END IF;
      v_move := coalesce((v_pend ->> v_acct)::bigint, 0) + v_dr - v_cr;
      v_pend := v_pend || jsonb_build_object(v_acct, v_move);
      -- the running balance: debit-normal or credit-normal, from the first row that moves it
      IF v_bal IS NOT NULL THEN
        IF NOT v_run ? v_acct THEN
          v_run := v_run || jsonb_build_object(v_acct, CASE WHEN v_open IS NOT NULL AND (v_cols ? 'account') IS FALSE
                                                            THEN v_open END);
        END IF;
        IF (v_run ->> v_acct) IS NULL THEN
          v_base := v_base || jsonb_build_object(v_acct, jsonb_build_array(v_bal, v_move));
        END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF (v_run ->> v_acct) IS NOT NULL AND v_side IS NOT NULL
           AND v_bal <> (v_run ->> v_acct)::bigint + (CASE v_side WHEN 'DEBIT' THEN v_move ELSE -v_move END) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
        END IF;
        v_run := v_run || jsonb_build_object(v_acct, v_bal);
$a$,
     $a$        IF (v_run ->> v_acct) IS NOT NULL AND (v_side IS NOT NULL OR v_move = 0)
           AND v_bal <> (v_run ->> v_acct)::bigint + (CASE v_side WHEN 'CREDIT' THEN -v_move ELSE v_move END) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
        END IF;
        v_run := v_run || jsonb_build_object(v_acct, v_bal);
        v_pend := v_pend || jsonb_build_object(v_acct, 0);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    IF NOT v_cols ? 'account' THEN
      v_side := v_sides ->> v_acct_param;
      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
$a$,
     $a$    IF NOT v_cols ? 'account' THEN
      v_side := v_sides ->> v_acct_param;
      -- REL-R1-UPD-002: the last running balance with the rows after it that show none
      v_move := coalesce((v_pend ->> v_acct_param)::bigint, 0);
      v_run := v_run || jsonb_build_object(v_acct_param, CASE WHEN v_side IS NOT NULL OR v_move = 0
        THEN (v_run ->> v_acct_param)::bigint + (CASE v_side WHEN 'CREDIT' THEN -v_move ELSE v_move END) END);
      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    v_from := coalesce(v_start, v_from);
$a$,
     $a$    -- REL-R1-UPD-002 and -004, for every account: the opening balance and the movements give the closing balance; an
    -- opening balance that is not shown is what a known side and the first or the closing balance say it was
    FOR v_acct, v_tot IN
      SELECT q.a, coalesce((SELECT sum((x ->> 'dr')::bigint - (x ->> 'cr')::bigint) FROM jsonb_array_elements(rows) x
                             WHERE x ->> 'account' = q.a), 0)
        FROM (SELECT x ->> 'account' a FROM jsonb_array_elements(rows) x
              UNION SELECT jsonb_object_keys(v_opens) UNION SELECT jsonb_object_keys(v_ends)) q ORDER BY q.a
    LOOP
      v_amt := (v_opens ->> v_acct)::bigint;
      v_bal := (v_ends ->> v_acct)::bigint;
      IF v_totals ? v_acct THEN  -- REL-R1-UPD-003: some ledgers count the opening balance in one of the two totals
        SELECT (v_totals -> v_acct ->> 0)::bigint - coalesce(sum((x ->> 'dr')::bigint), 0),
               (v_totals -> v_acct ->> 1)::bigint - coalesce(sum((x ->> 'cr')::bigint), 0) INTO v_dr, v_cr
          FROM jsonb_array_elements(rows) x WHERE x ->> 'account' = v_acct;
        IF NOT (v_dr = 0 AND v_cr IN (0, abs(coalesce(v_amt, 0))) OR v_cr = 0 AND v_dr = abs(coalesce(v_amt, 0))) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'account ' || v_acct,
                                                                            'rule', 'PRINTED_TOTAL'));
        END IF;
      END IF;
      IF v_amt IS NOT NULL AND v_bal IS NOT NULL THEN
        IF NOT v_sides ? v_acct AND v_tot <> 0 THEN
          v_sides := v_sides || jsonb_build_object(v_acct, CASE WHEN v_bal = v_amt - v_tot THEN 'CREDIT' ELSE 'DEBIT' END);
        END IF;
        IF v_bal <> v_amt + (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -v_tot ELSE v_tot END) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'account ' || v_acct,
                                                                            'rule', 'OPENING_PLUS_MOVEMENTS'));
        END IF;
      ELSIF v_amt IS NULL AND rd IS NULL AND v_sides ? v_acct THEN
        v_bal := coalesce((v_base -> v_acct ->> 0)::bigint, v_bal);
        v_tot := coalesce((v_base -> v_acct ->> 1)::bigint, v_tot);
        IF v_bal IS NOT NULL THEN
          v_opens := v_opens || jsonb_build_object(v_acct, v_bal - (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -v_tot
                                                                                            ELSE v_tot END));
        END IF;
      END IF;
    END LOOP;
    v_from := coalesce(v_start, v_from);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$       WHERE NOT (v_opens ? q.a AND v_ends ? q.a);
$a$,
     $a$       WHERE (v_opens ->> q.a) IS NULL OR (v_ends ->> q.a) IS NULL;
$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$      v_l := (SELECT public.tfai_recon_ledger_signed(acct.kind, (g.openings ->> v_code)::bigint, NULL)
$a$,
     $a$      -- REL-R1-UPD-004: an opening balance that is not known is not zero; the ledger balance is then not available
      v_l := (SELECT CASE WHEN (g.openings ->> v_code) IS NOT NULL
                          THEN public.tfai_recon_ledger_signed(acct.kind, (g.openings ->> v_code)::bigint, NULL) END
$a$],
    -- an outstanding row dated before the period of a monthly report is not missing from it: it is in the opening
    -- balance, and takes part in the matching like any outstanding row (R1B-REV-004)
    ['public.tfai_recon_inputs(uuid, uuid, date)', $a$  v_add jsonb;
BEGIN
$a$,
     $a$  v_add jsonb;
  v_start date := (SELECT s.period_start FROM public.tfai_ledger_snapshot s WHERE s.company_id = p_company
                      AND s.id = (v ->> 'snapshot_id')::uuid AND s.form = 'ACCOUNT_LINES');  -- REL-R1-UPD-004
BEGIN
$a$],
    ['public.tfai_recon_inputs(uuid, uuid, date)', $a$           'refs', '[]'::jsonb, 'grp', NULL, 'fp', m.fingerprint,
$a$,
     $a$           'refs', coalesce((SELECT to_jsonb(public.tfai_recon_refs(concat_ws(' ', x.memo, x.invoice_number, x.external_key)))
                              FROM public.tfai_ledger_row x WHERE x.company_id = p_company AND x.id = m.member_id
                               AND m.on_date < v_start), '[]'),
           'grp', NULL, 'fp', m.fingerprint,
$a$],
    ['public.tfai_recon_inputs(uuid, uuid, date)', $a$                               ORDER BY lr.month LIMIT 1),
           'not_observed', jsonb_build_object(
             'last_seen_snapshot_id', coalesce(i.evidence #>> '{not_observed,last_seen_snapshot_id}',
                                               earlier.snapshot_id::text),
             'snapshot_id', v ->> 'snapshot_id', 'from_run_id', earlier.id))
$a$,
     $a$                               ORDER BY lr.month LIMIT 1))
           || CASE WHEN m.on_date < v_start THEN '{}'::jsonb ELSE jsonb_build_object('not_observed', jsonb_build_object(
             'last_seen_snapshot_id', coalesce(i.evidence #>> '{not_observed,last_seen_snapshot_id}',
                                               earlier.snapshot_id::text),
             'snapshot_id', v ->> 'snapshot_id', 'from_run_id', earlier.id)) END
$a$],
    -- REL-R1-UPD-003: the pages and the printed totals
    ['public.tfai_extract_table(jsonb)', $a$  IF NOT p ? 'table' THEN RETURN p; END IF;
$a$,
     $a$  -- REL-R1-UPD-003: report_pages is K3's own value; the rows of a ledger export come in the table only
  IF jsonb_typeof(p -> 'values') = 'array' AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(p -> 'values') x
        WHERE x ->> 'key' = 'report_pages'
           OR (NOT p ? 'table' AND x ->> 'key' ~ '^row\.' AND p #>> '{classification,kind}' = 'LEDGER_EXPORT')) THEN
    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT p ? 'table' THEN RETURN p; END IF;
$a$],
    ['public.tfai_extract_table(jsonb)', $a$k NOT IN ('pages', 'confidence', 'confidence_reason'))$a$,
     $a$k NOT IN ('pages', 'page_count', 'confidence', 'confidence_reason'))
     OR NOT public.tfai_intake_int(t -> 'page_count', 1, 100000)$a$],
    ['public.tfai_extract_table(jsonb)', $a$    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  v_conf := $a$,
     $a$    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(t -> 'pages') g WHERE NOT public.tfai_intake_int(g -> 'page', 1, 100000))
     OR jsonb_array_length(t -> 'pages') <> (t ->> 'page_count')::int
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(t -> 'pages') WITH ORDINALITY g(x, o)
                 WHERE (g.x ->> 'page')::int <> (t #>> '{pages,0,page}')::int + g.o - 1) THEN
    PERFORM public.tfai_refuse('E-INPUT-VALUES', jsonb_build_object('field', 'table', 'rule', 'PAGES'));
  END IF;
  v_conf := $a$],
    ['public.tfai_extract_table(jsonb)', $a$jsonb_build_object('values', coalesce(p -> 'values', '[]') || v_vals);$a$,
     $a$jsonb_build_object('values', coalesce(p -> 'values', '[]') || (
    jsonb_build_object('key', 'report_pages', 'value', (t #>> '{pages,0,page}') || '-' || (t #>> '{pages,-1,page}'),
                       'locator', jsonb_build_object('page', t #> '{pages,-1,page}')) || v_conf) || v_vals);$a$],
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$  IF v_n < 1 OR v_n <> v_max OR $a$,
     $a$  IF v_n < 1 OR v_n <> v_max OR NOT v_vals ? 'report_pages' OR $a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_sum bigint := 0;
BEGIN
$a$,
     $a$  v_sum bigint := 0;
  v_drs bigint := 0;  -- REL-R1-UPD-003: the totals of the accounts, and the last total row as printed
  v_crs bigint := 0;
  v_printed bigint[];
  v_shown boolean;
BEGIN
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
    CONTINUE WHEN v_acct ~* '^(grand )?totals?$';  -- read as an account it would count every figure twice
$a$,
     $a$    v_shown := EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'balance')
                                                                 AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '');
    CONTINUE WHEN v_acct = '' AND NOT v_shown;  -- a heading or a blank line
    IF v_acct ~* '^(grand )?totals?$' OR (v_acct = '' AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)') THEN
      CONTINUE WHEN NOT v_shown;
      v_printed := CASE WHEN v_cols ? 'balance'
        THEN ARRAY[public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'balance')))::int], v_cur)]
        ELSE ARRAY[public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'debit')))::int], v_cur),
                   public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'credit')))::int], v_cur)] END;
      CONTINUE;  -- read as an account it would count every figure twice
    END IF;
    IF v_acct = '' THEN  -- figures of no account
      IF rd IS NOT NULL THEN PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i)); END IF;
      CONTINUE;
    END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    v_sum := v_sum + v_dr - v_cr;
$a$,
     $a$    v_sum := v_sum + v_dr - v_cr;
    v_drs := v_drs + v_dr;
    v_crs := v_crs + v_cr;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NOT NULL THEN
    IF n = 0 OR v_sum <> 0 THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'DEBITS_EQUAL_CREDITS'));
    END IF;
$a$,
     $a$  IF v_printed IS NULL AND rd IS NOT NULL OR v_printed <> (CASE WHEN v_cols ? 'balance' THEN ARRAY[v_sum]
                                                                 ELSE ARRAY[v_drs, v_crs] END) THEN
    PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'PRINTED_TOTAL'));
  END IF;
  IF rd IS NOT NULL THEN
    IF n = 0 OR v_sum <> 0 THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'DEBITS_EQUAL_CREDITS'));
    END IF;
$a$],
    -- REL-R1-UPD-005: nothing that reads two ways is taken
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  END IF;
$a$,
     $a$    PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
    i := public.tfai_ledger_date_doubt(src.body, v_cols, v_fmt, v_start, v_asof);
    IF i IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'row ' || i, 'rule', 'DATE_AMBIGUOUS'));
    END IF;
  END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  -- the as-of date: the call's, else the preamble's last date (LED-002, YIN-007)
$a$,
     $a$  SELECT array_agg(e.value ORDER BY e.key) INTO v_missing FROM jsonb_each_text(v_cols) e
   WHERE (SELECT count(*) FROM unnest(v_head) h WHERE lower(btrim(h)) = lower(btrim(e.value))) > 1;
  IF v_missing IS NOT NULL THEN  -- a named column the export has twice
    PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('fields', to_jsonb(v_missing)));
  END IF;
  -- the as-of date: the call's, else the preamble's last date (LED-002, YIN-007)
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('column', k)::text;
    END IF;
$a$,
     $a$      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('column', k)::text;
    END IF;
    IF (SELECT count(*) FROM unnest(v_head) h WHERE lower(btrim(h)) = lower(btrim(k))) > 1 THEN  -- the export has it twice
      PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('fields', jsonb_build_array(k)));
    END IF;
$a$],
    ['public.tfai_ledger_csv_layout(uuid, text, text, jsonb, text, boolean)', $a$        v_sec := public.tfai_ledger_section_account(p_company, btrim(array_to_string(v_f, ' ')));
$a$,
     $a$        v_sec := public.tfai_ledger_section_account(p_company, btrim(array_to_string(v_f, ' ')));
        IF v_sec IS NULL THEN PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i)); END IF;
$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs LOOP
    d := pg_get_functiondef(x[1]::regprocedure);
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-UPD patch of %: the anchor is not found exactly once: %', x[1], x[2];
    END IF;
    EXECUTE replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- the tool catalogue: what a host has to send now
UPDATE public.tfai_tool SET description = replace(replace(description,
         'account, name, debit, credit (a total row has an empty account)',
         'account, name, debit, credit (the printed total row kept as the last one, with the account Total; the total of a section with an empty account)'),
         'the opening and closing balance rows kept, undated)',
         'the opening balance, total and closing balance rows kept, undated, above and below the rows of their account)')
 WHERE name IN ('ledger_report_import', 'trial_balance_import');
UPDATE public.tfai_tool SET description = description
  || ' Dates that read as day/month and as month/day alike are refused (DATE_AMBIGUOUS) unless the export settles it: read '
  || 'that export with extraction_submit too, with the dates as YYYY-MM-DD for the user to confirm.'
 WHERE name = 'ledger_report_import';
UPDATE public.tfai_tool SET description = replace(description,
         '{pages: [{page, rows: [one CSV text per printed row, ...]}], confidence}',
         '{pages: [{page, rows: [one CSV text per printed row, ...]}], page_count, confidence}')
  || ' Every page of the report is listed once, in order, with its page number in the document (rows [] when it prints '
  || 'none); page_count is how many pages the report has.'
 WHERE name = 'extraction_submit';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 38;
UPDATE public.tfai_instance SET schema_head = 38;
