-- Reverse of rel_r1_fck.sql: the functions and the tool catalogue as they were at schema head 39. No row depends on this
-- release.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_printed_total_doubt(p_rows jsonb, p_totals jsonb, p_first jsonb) RETURNS int
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_len int := coalesce(jsonb_array_length(p_rows), 0);
  v_sum bigint[];
  v_want bigint[];
  v_marks jsonb := '[]'::jsonb;  -- {c: rows counted, s: their sums} at each total before
  v_at int := 0;
  v_whole boolean;
  v_row int;
  t jsonb;
BEGIN
  FOR t IN SELECT x FROM jsonb_array_elements(p_totals) WITH ORDINALITY q(x, o) ORDER BY q.o LOOP
    v_want := ARRAY(SELECT x::bigint FROM jsonb_array_elements_text(t -> 'v') WITH ORDINALITY q(x, o) ORDER BY q.o);
    v_sum := coalesce(v_sum, array_fill(0::bigint, ARRAY[cardinality(v_want)]));
    WHILE v_at < v_len AND (p_rows -> v_at ->> 'row')::int < (t ->> 'row')::int LOOP
      FOR k IN 1 .. cardinality(v_sum) LOOP
        v_sum[k] := v_sum[k] + (p_rows -> v_at -> 'v' ->> (k - 1))::bigint;
      END LOOP;
      v_at := v_at + 1;
    END LOOP;
    v_row := (t ->> 'row')::int;
    v_whole := EXISTS (SELECT 1 FROM jsonb_array_elements('[[]]'::jsonb || p_first) f
                        WHERE NOT EXISTS (SELECT 1 FROM generate_subscripts(v_want, 1) k
                                           WHERE v_want[k] <> v_sum[k] + coalesce((f ->> (k - 1))::bigint, 0)));
    IF NOT v_whole AND NOT EXISTS (
         SELECT 1 FROM jsonb_array_elements(v_marks) m
          WHERE (m ->> 'c')::int < v_at
            AND NOT EXISTS (SELECT 1 FROM generate_subscripts(v_want, 1) k
                             WHERE v_want[k] <> v_sum[k] - (m -> 's' ->> (k - 1))::bigint)) THEN
      RETURN v_row;
    END IF;
    v_marks := v_marks || jsonb_build_object('c', v_at, 's', to_jsonb(v_sum));
  END LOOP;
  IF NOT v_whole THEN RETURN v_row; END IF;  -- the last total leaves rows out
  IF v_row IS NOT NULL AND v_at < v_len THEN RETURN (p_rows -> v_at ->> 'row')::int; END IF;  -- a row below it
  RETURN NULL;
END
$fn$;

DROP FUNCTION public.tfai_ledger_total_rows(jsonb, text, int, boolean, jsonb);
CREATE FUNCTION public.tfai_ledger_total_rows(p_rows jsonb, p_account text, p_above int, p_net boolean) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('row', x -> 'row', 'v', CASE
           WHEN p_net THEN jsonb_build_array((x ->> 'dr')::bigint - (x ->> 'cr')::bigint)
           ELSE jsonb_build_array(x -> 'dr', x -> 'cr') END) ORDER BY (x ->> 'n')::int), '[]')
    FROM jsonb_array_elements(p_rows) x
   WHERE (p_account IS NULL OR x ->> 'account' = p_account) AND (p_above IS NULL OR (x ->> 'row')::int < p_above)
$fn$;
REVOKE ALL ON FUNCTION public.tfai_ledger_total_rows(jsonb, text, int, boolean) FROM PUBLIC;

CREATE OR REPLACE FUNCTION public.tfai_ledger_names_period(p_text text, p_date date, p_end boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH q AS (
    SELECT (ARRAY['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
           )[extract(month FROM p_date)::int] || '[a-z]*\.?' AS m, '0?' || extract(day FROM p_date)::int || '(st|nd|rd|th)?' AS d,
           extract(year FROM p_date)::int AS y
  ), a AS (  -- any day of a year, any day without one, and this day in the same two forms
    SELECT '([0-9]{4}-[0-9]{2}-[0-9]{2}|[a-z]{3,9}\.? [0-9]{1,2}(st|nd|rd|th)? [0-9]{4}|[0-9]{1,2}(st|nd|rd|th)? [a-z]{3,9}\.? [0-9]{4})' AS full_any,
           '([a-z]{3,9}\.? [0-9]{1,2}(st|nd|rd|th)?|[0-9]{1,2}(st|nd|rd|th)? [a-z]{3,9}\.?)' AS day_any,
           '(' || p_date::text || '|' || q.m || ' ' || q.d || ' ' || q.y || '|' || q.d || ' ' || q.m || ' ' || q.y || ')' AS full_this,
           '(' || q.m || ' ' || q.d || '|' || q.d || ' ' || q.m || ')' AS day_this,
           '((report(ing)? |accounting |fiscal )?(period|date range|dates|range)( covered)?( from)?|from|between)' AS label,
           '( ?[-–—] ?| to | through | thru | until )' AS sep,
           '^(as (of|at)|to|through|until|ending|ended|end date|date to|to date|(for )?(the )?(report(ing)? |accounting |fiscal )?(period|month|quarter|year)[ -](end|ended|ending|to)( date)?) ' AS before_end,
           '^(from|starting|start date|date from|from date|(the )?(report(ing)? |accounting |fiscal )?period (start|starting|from)( date)?) ' AS before_start
      FROM q
  ), b AS (  -- a range up to its last date, with any first date or with this one
    SELECT a.*, '^((for )?(the )?(' || a.label || ' )?(' || a.full_any || '|' || a.day_any || ')' || a.sep || '|(for |(for )?(the )?'
                || a.label || ' )(' || a.full_any || '|' || a.day_any || ')( and | ))' AS range_any,
           '^((for )?(the )?(' || a.label || ' )?(' || a.full_this || '|' || a.day_this || ')' || a.sep || '|(for |(for )?(the )?'
                || a.label || ' )(' || a.full_this || '|' || a.day_this || ')( and | ))' AS range_this
      FROM a
  ), l AS (  -- the lines, one space between their words, without quotation marks, commas and colons
    SELECT btrim(regexp_replace(lower(x), '[[:space:]",:]+', ' ', 'g')) AS t FROM regexp_split_to_table(p_text, E'\n') x
  )
  SELECT p_date IS NOT NULL AND coalesce(CASE WHEN p_end
           THEN bool_or(l.t ~ (b.range_any || b.full_this || '$') OR l.t ~ (b.before_end || b.full_this || '$'))
                AND NOT bool_or((l.t ~ (b.range_any || b.full_any || '$') OR l.t ~ (b.before_end || b.full_any || '$'))
                                AND l.t !~ (b.full_this || '$'))
           ELSE bool_or(l.t ~ (b.range_this || b.full_any || '$') OR l.t ~ (b.before_start || b.full_this || '$'))
                AND NOT bool_or((l.t ~ (b.range_any || b.full_any || '$') AND l.t !~ (b.range_this || b.full_any || '$'))
                                OR (l.t ~ (b.before_start || b.full_any || '$') AND l.t !~ (b.full_this || '$'))) END, false)
    FROM l, b
$fn$;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$'body', v_body, 'pages', v_pages, 'usable', v_ok,
$a$,
     $a$'body', v_body, 'usable', v_ok,
$a$],
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$'),
         jsonb_agg((v.locator ->> 'page')::int ORDER BY substring(v.key FROM '^row\.([1-9][0-9]{0,5})$')::int)
           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$')
    INTO v_vals, v_ok, v_n, v_max, v_body, v_pages
$a$,
     $a$           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$')
    INTO v_vals, v_ok, v_n, v_max, v_body
$a$],
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$  v_body text;
  v_pages jsonb;  -- REL-R1-FCK-001: the page of each row
$a$,
     $a$  v_body text;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      -- REL-R1-FCK-001: a total that names a party is the sum of that party's rows, any other one is the report's
      SELECT jsonb_agg(CASE WHEN q.of IS NULL THEN q.x ELSE q.x || jsonb_build_object('of', q.of, 'kind', 'PLAIN') END ORDER BY q.o)
        INTO v_totals
        FROM (SELECT t.x, t.o, CASE WHEN t.x ->> 'kind' = 'NAMED' THEN (
                SELECT min(lower(y ->> 'party')) FROM jsonb_array_elements(rows) y WHERE lower(y ->> 'party')
                         = lower(left(public.tfai_mask_digits(public.tfai_printed_total_name(t.x ->> 'text')), 200))) END AS of
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_totals) t WHERE NOT t ? 'of') THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'total'));
      END IF;
      FOR v_text IN SELECT DISTINCT t ->> 'of' FROM jsonb_array_elements(v_totals) t ORDER BY 1 LOOP
        v_move := public.tfai_printed_total_doubt((
          SELECT jsonb_agg(jsonb_build_object('row', x -> 'row', 'page', rd -> 'pages' -> ((x ->> 'row')::int - 1),
                   'v', jsonb_build_array(x -> 'total',
                   coalesce(x #> '{buckets,current}', '0'), coalesce(x #> '{buckets,days_1_30}', '0'),
                   coalesce(x #> '{buckets,days_31_60}', '0'), coalesce(x #> '{buckets,days_61_90}', '0'),
                   coalesce(x #> '{buckets,days_over_90}', '0'))) ORDER BY (x ->> 'n')::int)
            FROM jsonb_array_elements(rows) x WHERE v_text IS NULL OR lower(x ->> 'party') = v_text),
          (SELECT jsonb_agg(q.x ORDER BY q.o) FROM jsonb_array_elements(v_totals) WITH ORDINALITY q(x, o)
            WHERE q.x ->> 'of' IS NOT DISTINCT FROM v_text), '[]');
        IF v_move IS NOT NULL THEN
          PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
        END IF;
      END LOOP;
$a$,
     $a$      v_move := public.tfai_printed_total_doubt((
        SELECT jsonb_agg(jsonb_build_object('row', x -> 'row', 'v', jsonb_build_array(x -> 'total',
                 coalesce(x #> '{buckets,current}', '0'), coalesce(x #> '{buckets,days_1_30}', '0'),
                 coalesce(x #> '{buckets,days_31_60}', '0'), coalesce(x #> '{buckets,days_61_90}', '0'),
                 coalesce(x #> '{buckets,days_over_90}', '0'))) ORDER BY (x ->> 'n')::int)
          FROM jsonb_array_elements(rows) x), v_totals, '[]');
      IF v_move IS NOT NULL THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
      END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_tk := CASE WHEN rd IS NULL THEN CASE WHEN v_text ~* '^total' THEN 'PLAIN' END
                   WHEN public.tfai_printed_total_starts(v_text) THEN public.tfai_printed_total_kind(v_text) END;
      IF rd IS NOT NULL AND (v_tk IS NOT NULL OR v_text = '') THEN
        -- REL-R1-FIX-001, REL-R1-FCK-001: every total row that prints any figure, with its buckets; a blank cell is a zero
        SELECT jsonb_agg(CASE WHEN v_cols ? q.k THEN public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> q.k)))::int], v_cur)
                         END ORDER BY q.o),
               bool_or(v_cols ? q.k AND btrim(v_f[(col ->> lower(btrim(v_cols ->> q.k)))::int]) <> '') INTO v_first, v_shown
          FROM unnest(ARRAY['total', 'current', 'days_1_30', 'days_31_60', 'days_61_90', 'days_over_90']) WITH ORDINALITY q(k, o);
        IF v_shown AND v_tk IS NULL THEN  -- figures of no party
          PERFORM public.tfai_refuse('E-MAP-INVALID', jsonb_build_object('field', 'row ' || i));
        END IF;
        IF v_shown THEN
          v_totals := v_totals || jsonb_build_object('row', i, 'text', v_text, 'kind', v_tk,
                                                     'page', rd -> 'pages' -> (i - 1), 'v', v_first);
        END IF;
      END IF;
      CONTINUE WHEN v_text = '' OR v_tk IS NOT NULL;
$a$,
     $a$      IF rd IS NOT NULL AND v_text ~* '^total' THEN  -- REL-R1-FIX-001: every total row, with its buckets
        v_first := (SELECT jsonb_agg(CASE WHEN v_cols ? q.k AND btrim(v_f[(col ->> lower(btrim(v_cols ->> q.k)))::int]) <> ''
                             THEN public.tfai_report_minor(v_f[(col ->> lower(btrim(v_cols ->> q.k)))::int], v_cur) END ORDER BY q.o)
                      FROM unnest(ARRAY['total', 'current', 'days_1_30', 'days_31_60', 'days_61_90', 'days_over_90'])
                           WITH ORDINALITY q(k, o));
        IF jsonb_strip_nulls(jsonb_build_object('t', v_first -> 0)) <> '{}'::jsonb THEN
          v_totals := v_totals || jsonb_build_object('row', i, 'v', v_first);
        END IF;
      END IF;
      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        public.tfai_ledger_total_rows(rows, v_acct, NULL, v_cols ? 'amount', rd -> 'pages'),
$a$,
     $a$        public.tfai_ledger_total_rows(rows, v_acct, NULL, v_cols ? 'amount'),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$                 v_cols ? 'amount', rd -> 'pages'), jsonb_build_array(v_t),
$a$,
     $a$                 v_cols ? 'amount'), jsonb_build_array(v_t),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_t ->> 'kind' <> 'GRAND' THEN
        SELECT a INTO v_acct FROM unnest(v_accts) a
         WHERE a = v_t ->> 'account'
            OR lower(a) = public.tfai_printed_total_name(v_t ->> 'account')
            OR v_t ->> 'account' = '' AND lower(a) = public.tfai_printed_total_name(v_t ->> 'text')
         ORDER BY a = v_t ->> 'account' DESC, a LIMIT 1;
        IF v_acct IS NOT NULL AND v_t ->> 'kind' = 'NAMED' THEN  -- the name is that of the account
          v_totals := jsonb_set(v_totals, ARRAY[n::text, 'kind'], '"PLAIN"');
        END IF;
        IF v_acct IS NULL AND v_t ->> 'kind' NOT IN ('PAGE', 'SECTION') AND NOT (
             v_t ->> 'kind' = 'NAMED' AND NOT public.tfai_printed_total_words(concat_ws(' ', v_t ->> 'account', v_t ->> 'text'))
                                              <@ public.tfai_printed_total_words(v_t ->> 'above')) AND NOT EXISTS (
$a$,
     $a$      IF NOT (v_t ->> 'grand')::boolean THEN
        SELECT a INTO v_acct FROM unnest(v_accts) a
         WHERE a = v_t ->> 'account'
            OR lower(a) = lower(btrim(regexp_replace(v_t ->> 'account', '^\s*(sub-?\s*)?totals?(\s+(for|of)\s|\s*[:-]|\s)\s*', '', 'i')))
         ORDER BY a = v_t ->> 'account' DESC, a LIMIT 1;
        IF v_acct IS NULL AND NOT EXISTS (
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else, unless it says it is a page's, a section's, the report's or that of another name, the account above it when that
    -- has no total yet and it is that account's, else the whole report
$a$,
     $a$    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else the account above it when that has no total yet and it is that account's, else the whole report
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object(
          'field', 'row ' || (v_endrow ->> v_acct_param), 'account', v_acct_param, 'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$,
     $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || (v_endrow ->> v_acct_param)));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'account', v_acct,
                                                                          'rule', 'CLOSING_LAST'));
$a$,
     $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'rule', 'CLOSING_LAST'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$                     * (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -1 ELSE 1 END) <> v_amt THEN
              PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object(  -- REL-R1-FCK-002: with its account
                'field', 'row ' || i, 'account', v_acct, 'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$,
     $a$                     * (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -1 ELSE 1 END) <> v_amt THEN
              PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
            'text', v_text, 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$,
     $a$          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
            'grand', array_to_string(v_f, ' ') ~* '(^|[^a-z])(grand|report) totals?([^a-z]|$)',
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        v_tk := public.tfai_printed_total_kind(concat_ws(' ', v_acct, v_text));
        IF v_tk IS NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)' THEN v_tk := 'PLAIN'; END IF;
        IF rd IS NOT NULL AND v_tk IS NOT NULL
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning) balance'
$a$,
     $a$        IF rd IS NOT NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)'
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning) balance'
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$balance change|net movement|(^|[^a-z])(sub-?)?totals?([^a-z]|$))' THEN
$a$,
     $a$balance change|net movement|(^|[^a-z])totals?([^a-z]|$))' THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_endrow jsonb := '{}'::jsonb;  -- REL-R1-FIX-002: account -> the row of its closing balance
  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$,
     $a$  v_endrow jsonb := '{}'::jsonb;  -- REL-R1-FIX-002: account -> the row of its closing balance
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_rows := v_rows || jsonb_build_object('row', i, 'page', rd -> 'pages' -> (i - 1), 'v',
                  CASE WHEN v_cols ? 'balance' THEN jsonb_build_array(v_bal) ELSE jsonb_build_array(v_dr, v_cr) END);
$a$,
     $a$      v_rows := v_rows || jsonb_build_object('row', i, 'v', CASE WHEN v_cols ? 'balance' THEN jsonb_build_array(v_bal)
                                                                 ELSE jsonb_build_array(v_dr, v_cr) END);
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    v_tk := public.tfai_printed_total_kind(CASE WHEN v_acct <> '' THEN v_acct ELSE regexp_replace(array_to_string(v_f, ' '),
                                                                                       '[-$(]*[0-9][0-9.,]*\)?( |$)', ' ', 'g') END);
    IF v_acct <> '' AND (v_tk = 'NAMED' OR NOT public.tfai_printed_total_starts(v_acct)) THEN v_tk := NULL; END IF;  -- an account
    IF v_tk IS NOT NULL THEN
      CONTINUE WHEN NOT v_shown;
      -- without an account the word total alone is a section's, or that of the report when nothing follows it
      v_totals := v_totals || jsonb_build_object('row', i, 'kind', CASE WHEN v_acct = '' AND v_tk = 'PLAIN' THEN 'BLANK' ELSE v_tk END,
                                                 'page', rd -> 'pages' -> (i - 1), 'v', CASE WHEN v_cols ? 'balance'
$a$,
     $a$    IF v_acct ~* '^(grand )?totals?$' OR (v_acct = '' AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)') THEN
      CONTINUE WHEN NOT v_shown;
      v_totals := v_totals || jsonb_build_object('row', i, 'v', CASE WHEN v_cols ? 'balance'
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_shown boolean;
  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$,
     $a$  v_shown boolean;
$a$],
    ['public.tfai_refusal_detail(text)', $a$THEN to_jsonb(left(CASE WHEN k IN ('field', 'account')
                                                     THEN public.tfai_mask_digits(j->>k) ELSE j->>k END, 64))
$a$,
     $a$THEN to_jsonb(left(j->>k, 64))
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
      RAISE EXCEPTION 'REL-R1-FCK reverse patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_printed_total_kind(text);
DROP FUNCTION public.tfai_printed_total_words(text);
DROP FUNCTION public.tfai_printed_total_name(text);
DROP FUNCTION public.tfai_printed_total_starts(text);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET description = replace(replace(replace(description,
         'the total of a section with an empty account, of a page with the account Page total)',
         'the total of a section with an empty account)'),
         '(AR_AGING, AP_AGING; every total row kept, named as printed)',
         '(AR_AGING, AP_AGING; the total row kept)'),
         'a total of the whole report with the account Grand total, of a page Page total, of a section Subtotal)',
         'a total of the whole report with the account Grand total)')
 WHERE name IN ('ledger_report_import', 'trial_balance_import');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 39;
UPDATE public.tfai_instance SET schema_head = 39;
