-- Reverse of rel_r1_upd.sql: the functions and the tool catalogue as they were at schema head 37. No row depends on this
-- release: a report imported at head 38 is complete at head 37 (its opening balances are stored in the same column).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  d text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_csv_layout(uuid, text, text, jsonb, text, boolean)', $a$        v_sec := public.tfai_ledger_section_account(p_company, btrim(array_to_string(v_f, ' ')));
        IF v_sec IS NULL THEN PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i)); END IF;
$a$,
     $a$        v_sec := public.tfai_ledger_section_account(p_company, btrim(array_to_string(v_f, ' ')));
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('column', k)::text;
    END IF;
    IF (SELECT count(*) FROM unnest(v_head) h WHERE lower(btrim(h)) = lower(btrim(k))) > 1 THEN  -- the export has it twice
      PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('fields', jsonb_build_array(k)));
    END IF;
$a$,
     $a$      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('column', k)::text;
    END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  SELECT array_agg(e.value ORDER BY e.key) INTO v_missing FROM jsonb_each_text(v_cols) e
   WHERE (SELECT count(*) FROM unnest(v_head) h WHERE lower(btrim(h)) = lower(btrim(e.value))) > 1;
  IF v_missing IS NOT NULL THEN  -- a named column the export has twice
    PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('fields', to_jsonb(v_missing)));
  END IF;
  -- the as-of date: the call's, else the preamble's last date (LED-002, YIN-007)
$a$,
     $a$  -- the as-of date: the call's, else the preamble's last date (LED-002, YIN-007)
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
    i := public.tfai_ledger_date_doubt(src.body, v_cols, v_fmt, v_start, v_asof);
    IF i IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'row ' || i, 'rule', 'DATE_AMBIGUOUS'));
    END IF;
  END IF;
$a$,
     $a$    PERFORM public.tfai_source_csv_check(src.id);  -- verified bytes, the text is the file
  END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF v_printed IS NULL AND rd IS NOT NULL OR v_printed <> (CASE WHEN v_cols ? 'balance' THEN ARRAY[v_sum]
                                                                 ELSE ARRAY[v_drs, v_crs] END) THEN
    PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'PRINTED_TOTAL'));
  END IF;
  IF rd IS NOT NULL THEN
    IF n = 0 OR v_sum <> 0 THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'DEBITS_EQUAL_CREDITS'));
    END IF;
$a$,
     $a$  IF rd IS NOT NULL THEN
    IF n = 0 OR v_sum <> 0 THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'DEBITS_EQUAL_CREDITS'));
    END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    v_sum := v_sum + v_dr - v_cr;
    v_drs := v_drs + v_dr;
    v_crs := v_crs + v_cr;
$a$,
     $a$    v_sum := v_sum + v_dr - v_cr;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    v_shown := EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'balance')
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
$a$,
     $a$    CONTINUE WHEN v_acct = '';  -- a heading or total line without an account code
    CONTINUE WHEN v_acct ~* '^(grand )?totals?$';  -- read as an account it would count every figure twice
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_sum bigint := 0;
  v_drs bigint := 0;  -- REL-R1-UPD-003: the totals of the accounts, and the last total row as printed
  v_crs bigint := 0;
  v_printed bigint[];
  v_shown boolean;
BEGIN
$a$,
     $a$  v_sum bigint := 0;
BEGIN
$a$],
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$  IF v_n < 1 OR v_n <> v_max OR NOT v_vals ? 'report_pages' OR $a$,
     $a$  IF v_n < 1 OR v_n <> v_max OR $a$],
    ['public.tfai_extract_table(jsonb)', $a$jsonb_build_object('values', coalesce(p -> 'values', '[]') || (
    jsonb_build_object('key', 'report_pages', 'value', (t #>> '{pages,0,page}') || '-' || (t #>> '{pages,-1,page}'),
                       'locator', jsonb_build_object('page', t #> '{pages,-1,page}')) || v_conf) || v_vals);$a$,
     $a$jsonb_build_object('values', coalesce(p -> 'values', '[]') || v_vals);$a$],
    ['public.tfai_extract_table(jsonb)', $a$    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(t -> 'pages') g WHERE NOT public.tfai_intake_int(g -> 'page', 1, 100000))
     OR jsonb_array_length(t -> 'pages') <> (t ->> 'page_count')::int
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(t -> 'pages') WITH ORDINALITY g(x, o)
                 WHERE (g.x ->> 'page')::int <> (t #>> '{pages,0,page}')::int + g.o - 1) THEN
    PERFORM public.tfai_refuse('E-INPUT-VALUES', jsonb_build_object('field', 'table', 'rule', 'PAGES'));
  END IF;
  v_conf := $a$,
     $a$    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  v_conf := $a$],
    ['public.tfai_extract_table(jsonb)', $a$k NOT IN ('pages', 'page_count', 'confidence', 'confidence_reason'))
     OR NOT public.tfai_intake_int(t -> 'page_count', 1, 100000)$a$,
     $a$k NOT IN ('pages', 'confidence', 'confidence_reason'))$a$],
    ['public.tfai_extract_table(jsonb)', $a$  -- REL-R1-UPD-003: report_pages is K3's own value; the rows of a ledger export come in the table only
  IF jsonb_typeof(p -> 'values') = 'array' AND EXISTS (
       SELECT 1 FROM jsonb_array_elements(p -> 'values') x
        WHERE x ->> 'key' = 'report_pages'
           OR (NOT p ? 'table' AND x ->> 'key' ~ '^row\.' AND p #>> '{classification,kind}' = 'LEDGER_EXPORT')) THEN
    RAISE EXCEPTION 'E-INPUT-VALUES' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT p ? 'table' THEN RETURN p; END IF;
$a$,
     $a$  IF NOT p ? 'table' THEN RETURN p; END IF;
$a$],
    ['public.tfai_recon_inputs(uuid, uuid, date)', $a$                               ORDER BY lr.month LIMIT 1))
           || CASE WHEN m.on_date < v_start THEN '{}'::jsonb ELSE jsonb_build_object('not_observed', jsonb_build_object(
             'last_seen_snapshot_id', coalesce(i.evidence #>> '{not_observed,last_seen_snapshot_id}',
                                               earlier.snapshot_id::text),
             'snapshot_id', v ->> 'snapshot_id', 'from_run_id', earlier.id)) END
$a$,
     $a$                               ORDER BY lr.month LIMIT 1),
           'not_observed', jsonb_build_object(
             'last_seen_snapshot_id', coalesce(i.evidence #>> '{not_observed,last_seen_snapshot_id}',
                                               earlier.snapshot_id::text),
             'snapshot_id', v ->> 'snapshot_id', 'from_run_id', earlier.id))
$a$],
    ['public.tfai_recon_inputs(uuid, uuid, date)', $a$           'refs', coalesce((SELECT to_jsonb(public.tfai_recon_refs(concat_ws(' ', x.memo, x.invoice_number, x.external_key)))
                              FROM public.tfai_ledger_row x WHERE x.company_id = p_company AND x.id = m.member_id
                               AND m.on_date < v_start), '[]'),
           'grp', NULL, 'fp', m.fingerprint,
$a$,
     $a$           'refs', '[]'::jsonb, 'grp', NULL, 'fp', m.fingerprint,
$a$],
    ['public.tfai_recon_inputs(uuid, uuid, date)', $a$  v_add jsonb;
  v_start date := (SELECT s.period_start FROM public.tfai_ledger_snapshot s WHERE s.company_id = p_company
                      AND s.id = (v ->> 'snapshot_id')::uuid AND s.form = 'ACCOUNT_LINES');  -- REL-R1-UPD-004
BEGIN
$a$,
     $a$  v_add jsonb;
BEGIN
$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)', $a$      -- REL-R1-UPD-004: an opening balance that is not known is not zero; the ledger balance is then not available
      v_l := (SELECT CASE WHEN (g.openings ->> v_code) IS NOT NULL
                          THEN public.tfai_recon_ledger_signed(acct.kind, (g.openings ->> v_code)::bigint, NULL) END
$a$,
     $a$      v_l := (SELECT public.tfai_recon_ledger_signed(acct.kind, (g.openings ->> v_code)::bigint, NULL)
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$       WHERE (v_opens ->> q.a) IS NULL OR (v_ends ->> q.a) IS NULL;
$a$,
     $a$       WHERE NOT (v_opens ? q.a AND v_ends ? q.a);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-UPD-002 and -004, for every account: the opening balance and the movements give the closing balance; an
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
$a$,
     $a$    v_from := coalesce(v_start, v_from);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    IF NOT v_cols ? 'account' THEN
      v_side := v_sides ->> v_acct_param;
      -- REL-R1-UPD-002: the last running balance with the rows after it that show none
      v_move := coalesce((v_pend ->> v_acct_param)::bigint, 0);
      v_run := v_run || jsonb_build_object(v_acct_param, CASE WHEN v_side IS NOT NULL OR v_move = 0
        THEN (v_run ->> v_acct_param)::bigint + (CASE v_side WHEN 'CREDIT' THEN -v_move ELSE v_move END) END);
      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
$a$,
     $a$    IF NOT v_cols ? 'account' THEN
      v_side := v_sides ->> v_acct_param;
      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF (v_run ->> v_acct) IS NOT NULL AND (v_side IS NOT NULL OR v_move = 0)
           AND v_bal <> (v_run ->> v_acct)::bigint + (CASE v_side WHEN 'CREDIT' THEN -v_move ELSE v_move END) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
        END IF;
        v_run := v_run || jsonb_build_object(v_acct, v_bal);
        v_pend := v_pend || jsonb_build_object(v_acct, 0);
$a$,
     $a$        IF (v_run ->> v_acct) IS NOT NULL AND v_side IS NOT NULL
           AND v_bal <> (v_run ->> v_acct)::bigint + (CASE v_side WHEN 'DEBIT' THEN v_move ELSE -v_move END) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
        END IF;
        v_run := v_run || jsonb_build_object(v_acct, v_bal);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_ends ? v_acct THEN  -- REL-R1-UPD-002: a row below its account's closing balance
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
$a$,
     $a$      -- the running balance: debit-normal or credit-normal, from the first row that moves it
      IF v_bal IS NOT NULL THEN
        v_move := v_dr - v_cr;
        IF NOT v_run ? v_acct THEN
          v_run := v_run || jsonb_build_object(v_acct, CASE WHEN v_open IS NOT NULL AND (v_cols ? 'account') IS FALSE
                                                            THEN v_open END);
        END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            IF coalesce(v_acct, '') <> '' AND (v_run ->> v_acct) IS NOT NULL  -- REL-R1-UPD-002: with the rows since
               AND (v_sides ? v_acct OR coalesce((v_pend ->> v_acct)::bigint, 0) = 0)
               AND (v_run ->> v_acct)::bigint + coalesce((v_pend ->> v_acct)::bigint, 0)
                     * (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -1 ELSE 1 END) <> v_amt THEN
$a$,
     $a$            IF coalesce(v_acct, '') <> '' AND (v_run ->> v_acct) IS NOT NULL AND (v_run ->> v_acct)::bigint <> v_amt THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        v_shown := EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount', 'balance')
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
$a$,
     $a$        v_amt := coalesce(v_bal, v_dr - v_cr);
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_aging bigint;
  v_pend jsonb := '{}'::jsonb;  -- REL-R1-UPD-002: account -> debits less credits since its last known balance
  v_base jsonb := '{}'::jsonb;  -- account without an opening balance -> first known balance, movements up to it
  v_shown boolean;
  v_totals jsonb := '{}'::jsonb;  -- REL-R1-UPD-003: account -> its printed total debits and credits, of a reading
$a$,
     $a$  v_aging bigint;
$a$],
    ['public.tfai_statement_from_reading(jsonb)', $a$  IF rd ->> 'state' <> 'ACTIVE' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_reading_use_do(v_cid, (rd ->> 'source_id')::uuid, 'STATEMENT');  -- REL-R1-UPD-001
$a$,
     $a$  IF rd ->> 'state' <> 'ACTIVE' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001, -002
  ELSE PERFORM public.tfai_reading_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-UPD-001
$a$,
     $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER');  -- REL-R1-USE-001, -002
  ELSE PERFORM public.tfai_reading_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-UPD-001
$a$,
     $a$  IF rd IS NULL THEN PERFORM public.tfai_source_use_do(p_company, src.id, 'LEDGER'); END IF;  -- REL-R1-USE-001, -002
$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs LOOP
    d := pg_get_functiondef(x[1]::regprocedure);
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-UPD reverse patch of %: the anchor is not found exactly once: %', x[1], x[2];
    END IF;
    EXECUTE replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

CREATE OR REPLACE FUNCTION public.tfai_ledger_section_account(p_company uuid, p_text text) RETURNS text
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

DROP FUNCTION public.tfai_reading_use_do(uuid, uuid, text);
DROP FUNCTION public.tfai_ledger_date_doubt(text, jsonb, text, date, date);
DROP FUNCTION public.tfai_ledger_prints_date(text, date, boolean);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET description = left(description, strpos(description, ' Dates that read as day/month and as') - 1)
 WHERE name = 'ledger_report_import';
UPDATE public.tfai_tool SET description = replace(replace(description,
         'account, name, debit, credit (the printed total row kept as the last one, with the account Total; the total of a section with an empty account)',
         'account, name, debit, credit (a total row has an empty account)'),
         'the opening balance, total and closing balance rows kept, undated, above and below the rows of their account)',
         'the opening and closing balance rows kept, undated)')
 WHERE name IN ('ledger_report_import', 'trial_balance_import');
UPDATE public.tfai_tool SET description = replace(left(description, strpos(description, ' Every page of the report is listed') - 1),
         ', page_count, confidence}', ', confidence}')
 WHERE name = 'extraction_submit';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 37;
UPDATE public.tfai_instance SET schema_head = 37;
