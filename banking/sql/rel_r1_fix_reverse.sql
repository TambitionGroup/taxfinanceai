-- Reverse of rel_r1_fix.sql: the functions and the tool catalogue as they were at schema head 38. No row depends on this
-- release.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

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
REVOKE ALL ON FUNCTION public.tfai_ledger_prints_date(text, date, boolean) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_refusal_detail(text)', $a$'exception_id', 'items', 'account']$a$,
     $a$'exception_id', 'items']$a$],
    ['public.tfai_ledger_date_doubt(text, jsonb, text, date, date)', $a$        v_to := CASE WHEN public.tfai_ledger_names_period(v_pre, v_to, true) THEN v_to END;  -- REL-R1-FIX-003
        v_from := CASE WHEN v_from < v_to AND public.tfai_ledger_names_period(v_pre, v_from, false) THEN v_from END;
$a$,
     $a$        v_to := CASE WHEN public.tfai_ledger_prints_date(v_pre, v_to, false) THEN v_to END;
        v_from := CASE WHEN v_from < v_to AND public.tfai_ledger_prints_date(v_pre, v_from, true) THEN v_from END;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  i := public.tfai_printed_total_doubt(v_rows, v_totals, '[]');
  IF i IS NOT NULL OR rd IS NOT NULL AND v_totals = '[]'::jsonb THEN
    PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', coalesce('row ' || i, 'total'),
                                                                      'rule', 'PRINTED_TOTAL'));
  END IF;
$a$,
     $a$  IF v_printed IS NULL AND rd IS NOT NULL OR v_printed <> (CASE WHEN v_cols ? 'balance' THEN ARRAY[v_sum]
                                                                 ELSE ARRAY[v_drs, v_crs] END) THEN
    PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total', 'rule', 'PRINTED_TOTAL'));
  END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    IF v_shown THEN
      v_rows := v_rows || jsonb_build_object('row', i, 'v', CASE WHEN v_cols ? 'balance' THEN jsonb_build_array(v_bal)
                                                                 ELSE jsonb_build_array(v_dr, v_cr) END);
    END IF;
$a$,
     $a$    v_drs := v_drs + v_dr;
    v_crs := v_crs + v_cr;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_totals := v_totals || jsonb_build_object('row', i, 'v', CASE WHEN v_cols ? 'balance'
        THEN jsonb_build_array(public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'balance')))::int], v_cur))
        ELSE jsonb_build_array(public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'debit')))::int], v_cur),
                               public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'credit')))::int], v_cur)) END);
$a$,
     $a$      v_printed := CASE WHEN v_cols ? 'balance'
        THEN ARRAY[public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'balance')))::int], v_cur)]
        ELSE ARRAY[public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'debit')))::int], v_cur),
                   public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'credit')))::int], v_cur)] END;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_rows jsonb := '[]'::jsonb;  -- REL-R1-UPD-003, REL-R1-FIX-001: the figures of the accounts, and every total row as printed
  v_totals jsonb := '[]'::jsonb;
  v_shown boolean;
$a$,
     $a$  v_drs bigint := 0;  -- REL-R1-UPD-003: the totals of the accounts, and the last total row as printed
  v_crs bigint := 0;
  v_printed bigint[];
  v_shown boolean;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    ELSIF v_kind IN ('AR_AGING', 'AP_AGING') THEN
      IF v_totals = '[]'::jsonb OR rows = '[]'::jsonb THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total'));
      END IF;
      v_move := public.tfai_printed_total_doubt((
        SELECT jsonb_agg(jsonb_build_object('row', x -> 'row', 'v', jsonb_build_array(x -> 'total',
                 coalesce(x #> '{buckets,current}', '0'), coalesce(x #> '{buckets,days_1_30}', '0'),
                 coalesce(x #> '{buckets,days_31_60}', '0'), coalesce(x #> '{buckets,days_61_90}', '0'),
                 coalesce(x #> '{buckets,days_over_90}', '0'))) ORDER BY (x ->> 'n')::int)
          FROM jsonb_array_elements(rows) x), v_totals, '[]');
      IF v_move IS NOT NULL THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
      END IF;
    END IF;
$a$,
     $a$    ELSIF v_kind IN ('AR_AGING', 'AP_AGING')
          AND v_aging IS DISTINCT FROM (SELECT sum((x ->> 'total')::bigint)::bigint FROM jsonb_array_elements(rows) x) THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total'));
    END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF rd IS NOT NULL AND v_text ~* '^total' THEN  -- REL-R1-FIX-001: every total row, with its buckets
        v_first := (SELECT jsonb_agg(CASE WHEN v_cols ? q.k AND btrim(v_f[(col ->> lower(btrim(v_cols ->> q.k)))::int]) <> ''
                             THEN public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> q.k)))::int], v_cur) END ORDER BY q.o)
                      FROM unnest(ARRAY['total', 'current', 'days_1_30', 'days_31_60', 'days_61_90', 'days_over_90'])
                           WITH ORDINALITY q(k, o));
        IF jsonb_strip_nulls(jsonb_build_object('t', v_first -> 0)) <> '{}'::jsonb THEN
          v_totals := v_totals || jsonb_build_object('row', i, 'v', v_first);
        END IF;
      END IF;
$a$,
     $a$      IF rd IS NOT NULL AND v_text ~* '^total' THEN
        v_aging := public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> 'total')))::int], v_cur);
      END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    END LOOP;
    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else the account above it when that has no total yet and it is that account's, else the whole report
    v_accts := ARRAY(SELECT x ->> 'account' FROM jsonb_array_elements(rows) x
                     UNION SELECT jsonb_object_keys(v_opens) UNION SELECT jsonb_object_keys(v_ends));
    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
      v_acct := NULL;
      IF NOT (v_t ->> 'grand')::boolean THEN
        SELECT a INTO v_acct FROM unnest(v_accts) a
         WHERE a = v_t ->> 'account'
            OR lower(a) = lower(btrim(regexp_replace(v_t ->> 'account', '^\s*(sub-?\s*)?totals?(\s+(for|of)\s|\s*[:-]|\s)\s*', '', 'i')))
         ORDER BY a = v_t ->> 'account' DESC, a LIMIT 1;
        IF v_acct IS NULL AND NOT EXISTS (
             SELECT 1 FROM jsonb_array_elements(v_totals) WITH ORDINALITY q(x, o)
              WHERE q.o <= n AND q.x ->> 'of' = v_t ->> 'above'
                AND (q.x ->> 'row')::int > coalesce((SELECT max((y ->> 'row')::int) FROM jsonb_array_elements(rows) y
                       WHERE y ->> 'account' = v_t ->> 'above' AND (y ->> 'row')::int < (v_t ->> 'row')::int), 0))
           AND public.tfai_printed_total_doubt(public.tfai_ledger_total_rows(rows, v_t ->> 'above', (v_t ->> 'row')::int,
                 v_cols ? 'amount'), jsonb_build_array(v_t),
                 public.tfai_ledger_total_opening(v_opens, v_sides, v_t ->> 'above', v_cols ? 'amount')) IS NULL THEN
          v_acct := v_t ->> 'above';
        END IF;
      END IF;
      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'of'], coalesce(to_jsonb(v_acct), 'null'::jsonb));
    END LOOP;
    FOR v_acct IN SELECT DISTINCT x ->> 'of' FROM jsonb_array_elements(v_totals) x ORDER BY 1 LOOP
      v_move := public.tfai_printed_total_doubt(
        public.tfai_ledger_total_rows(rows, v_acct, NULL, v_cols ? 'amount'),
        (SELECT jsonb_agg(q.x ORDER BY q.o) FROM jsonb_array_elements(v_totals) WITH ORDINALITY q(x, o)
          WHERE q.x ->> 'of' IS NOT DISTINCT FROM v_acct),
        public.tfai_ledger_total_opening(v_opens, v_sides, v_acct, v_cols ? 'amount'));
      IF v_move IS NOT NULL THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_strip_nulls(jsonb_build_object(
          'field', 'row ' || v_move, 'account', v_acct, 'rule', 'PRINTED_TOTAL')));
      END IF;
    END LOOP;
    v_from := coalesce(v_start, v_from);
$a$,
     $a$    END LOOP;
    v_from := coalesce(v_start, v_from);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$           AND (v_side IS NOT NULL OR v_close <> v_open - v_move) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object(
            'field', 'row ' || (v_endrow ->> v_acct_param), 'account', v_acct_param, 'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$,
     $a$           AND (v_side IS NOT NULL OR v_close <> v_open - v_move) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'closing'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || (v_endrow ->> v_acct_param)));
$a$,
     $a$      IF v_close IS NOT NULL AND (v_run ->> v_acct_param) IS NOT NULL AND (v_run ->> v_acct_param)::bigint <> v_close THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'closing'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object(  -- REL-R1-FIX-002: the closing row
            'field', 'row ' || (v_endrow ->> v_acct), 'account', v_acct, 'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$,
     $a$          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'account ' || v_acct,
                                                                            'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_bal := (v_ends ->> v_acct)::bigint;
$a$,
     $a$      v_bal := (v_ends ->> v_acct)::bigint;
      IF v_totals ? v_acct THEN  -- REL-R1-UPD-003: some ledgers count the opening balance in one of the two totals
        SELECT (v_totals -> v_acct ->> 0)::bigint - coalesce(sum((x ->> 'dr')::bigint), 0),
               (v_totals -> v_acct ->> 1)::bigint - coalesce(sum((x ->> 'cr')::bigint), 0) INTO v_dr, v_cr
          FROM jsonb_array_elements(rows) x WHERE x ->> 'account' = v_acct;
        IF NOT (v_dr = 0 AND v_cr IN (0, abs(coalesce(v_amt, 0))) OR v_cr = 0 AND v_dr = abs(coalesce(v_amt, 0))) THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'account ' || v_acct,
                                                                            'rule', 'PRINTED_TOTAL'));
        END IF;
      END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      n := n + 1;
      v_above := v_acct;
      v_from := least(v_from, v_date);
$a$,
     $a$      n := n + 1;
      v_from := least(v_from, v_date);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          IF coalesce(v_acct, '') <> '' THEN
            IF v_ends ? v_acct AND (v_ends ->> v_acct)::bigint IS DISTINCT FROM v_amt THEN  -- REL-R1-FIX-001: printed twice
              PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'account', v_acct,
                                                                                'rule', 'CLOSING_LAST'));
            END IF;
            v_ends := v_ends || jsonb_build_object(v_acct, v_amt);
            v_endrow := v_endrow || jsonb_build_object(v_acct, i);
            v_above := v_acct;
          END IF;
$a$,
     $a$          IF coalesce(v_acct, '') <> '' THEN v_ends := v_ends || jsonb_build_object(v_acct, v_amt); END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          IF coalesce(v_acct, '') <> '' THEN
            v_opens := v_opens || jsonb_build_object(v_acct, v_amt);
            v_above := v_acct;
          END IF;
$a$,
     $a$          IF coalesce(v_acct, '') <> '' THEN v_opens := v_opens || jsonb_build_object(v_acct, v_amt); END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF rd IS NOT NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)'
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning) balance'
           AND NOT (v_cols ? 'amount' AND array_to_string(v_f, ' ') ~* '(ending|closing) balance')
           AND EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                 AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '') THEN
          -- REL-R1-FIX-001: a printed 0.00 is a total; a cell left blank beside a printed one is none on that side
          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
            'grand', array_to_string(v_f, ' ') ~* '(^|[^a-z])(grand|report) totals?([^a-z]|$)',
            'v', CASE WHEN v_cols ? 'amount' THEN jsonb_build_array(v_dr - v_cr) ELSE jsonb_build_array(v_dr, v_cr) END);
        END IF;
$a$,
     $a$        IF rd IS NOT NULL AND v_cols ? 'debit' AND coalesce(v_acct, '') <> '' AND (v_dr <> 0 OR v_cr <> 0)
           AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)' THEN
          v_totals := v_totals || jsonb_build_object(v_acct, jsonb_build_array(v_dr, v_cr));
        END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_totals jsonb := '[]'::jsonb;  -- REL-R1-UPD-003, REL-R1-FIX-001: every total row of a reading that prints a figure
$a$,
     $a$  v_totals jsonb := '{}'::jsonb;  -- REL-R1-UPD-003: account -> its printed total debits and credits, of a reading
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_above text;  -- REL-R1-FIX-001: the account of the last row, opening or closing balance read
  v_accts text[];
  v_first jsonb;
  v_t jsonb;
  v_endrow jsonb := '{}'::jsonb;  -- REL-R1-FIX-002: account -> the row of its closing balance
$a$,
     $a$  v_aging bigint;
$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-FIX reverse patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_printed_total_doubt(jsonb, jsonb, jsonb);
DROP FUNCTION public.tfai_ledger_total_rows(jsonb, text, int, boolean);
DROP FUNCTION public.tfai_ledger_total_opening(jsonb, jsonb, text, boolean);
DROP FUNCTION public.tfai_ledger_names_period(text, date, boolean);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET description = replace(replace(description,
         'the opening balance, total and closing balance rows kept, undated, above and below the rows of their account; a total of the whole report with the account Grand total)',
         'the opening balance, total and closing balance rows kept, undated, above and below the rows of their account)'),
         'unless the export settles it (one date that reads one way only, or a line above the rows that names its period): read ',
         'unless the export settles it: read ')
 WHERE name IN ('ledger_report_import', 'trial_balance_import');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 38;
UPDATE public.tfai_instance SET schema_head = 38;
