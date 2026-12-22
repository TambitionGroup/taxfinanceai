-- Corrections of the release check TFAI-RR-REL-R1-007 (2026-12-22, REL-R1-FCK-001 to -003; FSD 1.0 Part B FU-3, FU-17,
-- FU-18; INT-015, CORE-007, LED-002, LED-010, NFR-020, NFR-021; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-FCK-001   what a printed total is the total of was inferred from its figures: any sum from the beginning or from
--                    an earlier total passed. Now the row says it, and only that sum passes:
--                      Grand total, Report total   every row above it, and no row below it
--                      Page total                  the rows of its page
--                      Total carried forward,
--                      to date, running total      every row above it
--                      Subtotal, Section total     the rows since the last section
--                      Total <name>                the rows of the account or party of that name; else whole sections above it
--                      Total                       at the end of a page or of the report: every row above it, or its page's
--                    A total that fits none of this is refused, not reinterpreted. As before the last total counts every
--                    row and no row follows it. A total row of an aging is checked when any of its figures is printed, and
--                    a blank cell in it is a zero.
--   REL-R1-FCK-002   every refusal of a closing balance names its row, its account and the rule; long digit runs masked.
--   REL-R1-FCK-003   a second line that claims another end or start of the period counted only in some spellings of its
--                    date. Now any line that speaks of an end, a start or a period and holds a date, a month or a year must
--                    name the same day in a form that reads one way only; else the period settles nothing.
--
-- No table, column, role or tool parameter changes. Schema head 40. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the words of a total's label that name an account, a party or a section
CREATE FUNCTION public.tfai_printed_total_words(p_label text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ARRAY(SELECT w FROM regexp_split_to_table(lower(p_label), '[[:space:][:punct:]]+') w
                WHERE w !~ '^(|(sub)?totals?|sub|for|of|the|this|and|net|ending|closing|balances?|change|debits?|credits?|cad|usd|amounts?|activity|transactions?|movements?|period|accounts?|acct)$')
$fn$;

-- what a printed row says it is the total of; NULL when it is no total. The words decide, never the figures
CREATE FUNCTION public.tfai_printed_total_kind(p_label text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
           WHEN q.l !~ ' (sub ?)?totals? ' THEN NULL
           WHEN q.l ~ ' (grand|report|overall|final|ledger) totals? | totals? (for |of )?(the )?(whole |entire )?(report|ledger|all (accounts|customers|suppliers|vendors)) '
             THEN 'GRAND'
           WHEN q.l ~ ' (carried|brought|running|cumulative|to date|[cb] f|[cb] fwd) ' THEN 'RUNNING'
           WHEN q.l ~ ' page( (no|number))?( [0-9]+)?( of [0-9]+)? (sub ?)?totals? | totals? (for |of |on )?(this |the )?page ' THEN 'PAGE'
           WHEN q.l ~ ' (section|group|category|class|type) (sub ?)?totals? | totals? (for |of )?(this |the )?(section|group) ' THEN 'SECTION'
           WHEN q.l ~ ' sub ?totals? ' THEN 'SUBTOTAL'
           WHEN public.tfai_printed_total_words(q.l) <> '{}' THEN 'NAMED'
           ELSE 'PLAIN' END
    FROM (SELECT ' ' || btrim(regexp_replace(lower(p_label), '[[:space:][:punct:]]+', ' ', 'g')) || ' ' AS l) q
$fn$;

-- the name in "Total for <name>", in lower case; another text as it is
CREATE FUNCTION public.tfai_printed_total_name(p_label text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT lower(btrim(regexp_replace(p_label, '^\s*(sub-?\s*)?totals?(\s+(for|of)\s|\s*[:-]|\s)\s*', '', 'i')))
$fn$;

-- whether a cell that otherwise names an account or a party begins as a total
CREATE FUNCTION public.tfai_printed_total_starts(p_label text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ' ' || btrim(regexp_replace(lower(p_label), '[[:space:][:punct:]]+', ' ', 'g')) || ' '
         ~ '^ ((sub|grand|report|overall|final|ledger|section|group|running|cumulative|page( (no|number))?( [0-9]+)?( of [0-9]+)?) )?(sub)?totals? '
$fn$;

-- the first row that contradicts the totals printed among p_rows; NULL when they agree or none is printed.
-- p_rows [{row, page, v: [figure, ...]}] and p_totals [{row, page, kind, v: [figure, or null for a column the report does not
-- have, ...]}] in the order of their rows (page null: a CSV); p_first: what a total from the beginning may hold besides the
-- rows (an opening balance), [[figure, ...], ...]. kind: tfai_printed_total_kind, or BLANK (the word total in a row without an
-- account: a section's, or the report's when nothing follows it)
CREATE OR REPLACE FUNCTION public.tfai_printed_total_doubt(p_rows jsonb, p_totals jsonb, p_first jsonb) RETURNS int
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_len int := coalesce(jsonb_array_length(p_rows), 0);
  v_none bigint[];
  v_sum bigint[];  -- of the rows above
  v_own bigint[];  -- of those on the page of the total
  v_want bigint[];
  v_starts jsonb;  -- {c: rows above, s: their sums} where a section may begin: at the top and below each section's total
  v_at int := 0;
  v_page_at int := 0;  -- without page numbers: the rows above the last page total
  v_n int;
  v_whole boolean;
  v_ok boolean;
  v_done int;  -- the rows above the last total that counts them all
  v_row int;
  j int;
  t jsonb;
BEGIN
  FOR t IN SELECT x FROM jsonb_array_elements(p_totals) WITH ORDINALITY q(x, o) ORDER BY q.o LOOP
    v_row := (t ->> 'row')::int;
    v_want := ARRAY(SELECT x::bigint FROM jsonb_array_elements_text(t -> 'v') WITH ORDINALITY q(x, o) ORDER BY q.o);
    IF v_none IS NULL THEN
      v_none := array_fill(0::bigint, ARRAY[cardinality(v_want)]);
      v_sum := v_none;
      v_starts := jsonb_build_array(jsonb_build_object('c', 0, 's', to_jsonb(v_none)));
    END IF;
    WHILE v_at < v_len AND (p_rows -> v_at ->> 'row')::int < v_row LOOP
      FOR k IN 1 .. cardinality(v_sum) LOOP
        v_sum[k] := v_sum[k] + (p_rows -> v_at -> 'v' ->> (k - 1))::bigint;
      END LOOP;
      v_at := v_at + 1;
    END LOOP;
    v_own := v_none;
    v_n := 0;
    FOR j IN REVERSE v_at - 1 .. CASE WHEN t ->> 'page' IS NULL THEN v_page_at ELSE 0 END LOOP
      EXIT WHEN p_rows -> j ->> 'page' IS DISTINCT FROM t ->> 'page';
      FOR k IN 1 .. cardinality(v_own) LOOP
        v_own[k] := v_own[k] + (p_rows -> j -> 'v' ->> (k - 1))::bigint;
      END LOOP;
      v_n := v_n + 1;
    END LOOP;
    v_whole := EXISTS (SELECT 1 FROM jsonb_array_elements('[[]]'::jsonb || p_first) f
                        WHERE NOT EXISTS (SELECT 1 FROM generate_subscripts(v_want, 1) k
                                           WHERE v_want[k] <> v_sum[k] + coalesce((f ->> (k - 1))::bigint, 0)));
    v_ok := NOT EXISTS (SELECT 1 FROM generate_subscripts(v_want, 1) k WHERE v_want[k] <> v_own[k]);  -- the page's
    IF t ->> 'kind' IN ('GRAND', 'RUNNING') THEN
      v_ok := v_whole;
    ELSIF t ->> 'kind' = 'PLAIN' THEN
      v_ok := v_whole OR v_ok AND v_n > 0 AND t ->> 'page' IS NOT NULL;
    ELSIF t ->> 'kind' = 'PAGE' THEN
      v_page_at := v_at;
    ELSIF t ->> 'kind' IN ('SECTION', 'SUBTOTAL', 'NAMED', 'BLANK') THEN
      v_ok := false;
      FOR j IN REVERSE jsonb_array_length(v_starts) - 1 .. 0 LOOP
        v_n := (v_starts -> j ->> 'c')::int;
        v_ok := j = 0 AND v_whole OR (v_n < v_at OR t ->> 'kind' = 'NAMED')  -- a named section may be empty
                AND NOT EXISTS (SELECT 1 FROM generate_subscripts(v_want, 1) k
                                 WHERE v_want[k] <> v_sum[k] - (v_starts -> j -> 's' ->> (k - 1))::bigint);
        IF v_ok THEN  -- the sections in it are closed: no later one begins inside it
          v_starts := (SELECT jsonb_agg(q.x ORDER BY q.o) FROM jsonb_array_elements(v_starts) WITH ORDINALITY q(x, o)
                        WHERE q.o <= j + 1) || jsonb_build_object('c', v_at, 's', to_jsonb(v_sum));
        END IF;
        EXIT WHEN v_ok OR t ->> 'kind' <> 'NAMED';  -- only a section with a name of its own may hold others
      END LOOP;
      v_ok := v_ok OR t ->> 'kind' = 'BLANK' AND v_whole AND v_at = v_len;
    ELSE
      v_ok := false;
    END IF;
    IF NOT v_ok THEN RETURN v_row; END IF;
    -- a row below the total of the report, or on the same page below that of the page
    IF v_at < v_len AND (t ->> 'kind' = 'GRAND'
         OR t ->> 'kind' IN ('PLAIN', 'PAGE') AND p_rows -> v_at ->> 'page' IS NOT DISTINCT FROM t ->> 'page'
            AND NOT (t ->> 'kind' = 'PAGE' AND t ->> 'page' IS NULL)) THEN
      RETURN (p_rows -> v_at ->> 'row')::int;
    END IF;
    IF v_whole THEN v_done := v_at; END IF;
  END LOOP;
  IF v_row IS NULL OR v_done = v_len THEN RETURN NULL; END IF;
  RETURN CASE WHEN v_done = v_at THEN (p_rows -> v_at ->> 'row')::int  -- a row below the last total
              ELSE v_row END;  -- the last total leaves rows out
END
$fn$;

DROP FUNCTION public.tfai_ledger_total_rows(jsonb, text, int, boolean);
-- the movements of one account (NULL: of all), above a row (NULL: all), as p_rows of tfai_printed_total_doubt; p_pages: the
-- page of every row of a reading
CREATE FUNCTION public.tfai_ledger_total_rows(p_rows jsonb, p_account text, p_above int, p_net boolean, p_pages jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('row', x -> 'row', 'page', p_pages -> ((x ->> 'row')::int - 1), 'v', CASE
           WHEN p_net THEN jsonb_build_array((x ->> 'dr')::bigint - (x ->> 'cr')::bigint)
           ELSE jsonb_build_array(x -> 'dr', x -> 'cr') END) ORDER BY (x ->> 'n')::int), '[]')
    FROM jsonb_array_elements(p_rows) x
   WHERE (p_account IS NULL OR x ->> 'account' = p_account) AND (p_above IS NULL OR (x ->> 'row')::int < p_above)
$fn$;

-- whether the text above an export's rows names p_date as the end (p_end) or the start of what it covers, in a form that
-- reads one way only: YYYY-MM-DD, or with the month as a word. The line says nothing else: a range ("January 1-March 31,
-- 2026", with or without For, Period or From before it; two dates side by side only after such a label), or one date after
-- its label. Another line that claims another end (start), in any spelling, leaves it open
CREATE OR REPLACE FUNCTION public.tfai_ledger_names_period(p_text text, p_date date, p_end boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH q AS (
    SELECT (ARRAY['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
           )[extract(month FROM p_date)::int] || '[a-z]*\.?' AS m, '0?' || extract(day FROM p_date)::int || '(st|nd|rd|th)?' AS d,
           extract(year FROM p_date)::int AS y,
           '(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?' AS w
  ), a AS (  -- any day of a year, any day without one, and this day in the same two forms
    SELECT '([0-9]{4}-[0-9]{2}-[0-9]{2}|[a-z]{3,9}\.? [0-9]{1,2}(st|nd|rd|th)? [0-9]{4}|[0-9]{1,2}(st|nd|rd|th)? [a-z]{3,9}\.? [0-9]{4})' AS full_any,
           '([a-z]{3,9}\.? [0-9]{1,2}(st|nd|rd|th)?|[0-9]{1,2}(st|nd|rd|th)? [a-z]{3,9}\.?)' AS day_any,
           '(' || p_date::text || '|' || q.m || ' ' || q.d || ' ' || q.y || '|' || q.d || ' ' || q.m || ' ' || q.y || ')' AS full_this,
           '(' || q.m || ' ' || q.d || '|' || q.d || ' ' || q.m || ')' AS day_this,
           '((report(ing)? |accounting |fiscal )?(period|date range|dates|range)( covered)?( from)?|from|between)' AS label,
           '( ?[-–—] ?| to | through | thru | until )' AS sep,
           '^(as (of|at)|to|through|until|ending|ended|end date|date to|to date|(for )?(the )?(report(ing)? |accounting |fiscal )?(period|month|quarter|year)[ -](end|ended|ending|to)( date)?) ' AS before_end,
           '^(from|starting|start date|date from|from date|(the )?(report(ing)? |accounting |fiscal )?period (start|starting|from)( date)?) ' AS before_start,
           -- REL-R1-FCK-003: anything that claims a day, a month or a year, in any spelling (YYYYMMDD is stored masked)
           '([0-9]{1,4}[-/.][0-9]{1,2}[-/.][0-9]{1,4}|[0-9]{8}|\*{4}[0-9]{4}|[0-9]{1,2}(st|nd|rd|th)? ' || q.w || '( [0-9]{4})?|' || q.w
             || ' [0-9]{1,4}(st|nd|rd|th)?( [0-9]{4})?|(19|20)[0-9]{2})' AS claim,
           '([0-9]{1,4}[-/.][0-9]|[0-9]{1,2}(st|nd|rd|th)? ' || q.w || '|' || q.w || ' [0-9])[^ ]*( [0-9]{4})?$' AS another,
           -- this day in a form that reads one way only, or the whole month that it ends or starts
           '(' || p_date::text || '|' || to_char(p_date, 'YYYY[/.]MM[/.]DD') || '|' || to_char(p_date, 'YYYYMMDD') || '|' || q.m || ' '
             || q.d || ' ' || q.y || '|' || q.d || ' ' || q.m || ' ' || q.y
             || CASE WHEN extract(day FROM p_date) > 12 OR extract(day FROM p_date) = extract(month FROM p_date)
                     THEN '|0?' || extract(month FROM p_date) || '[-/.]' || extract(day FROM p_date) || '[-/.]' || q.y
                          || '|0?' || extract(day FROM p_date) || '[-/.]0?' || extract(month FROM p_date) || '[-/.]' || q.y ELSE '' END
             || CASE WHEN extract(day FROM p_date + CASE WHEN p_end THEN 1 ELSE 0 END) = 1 THEN '|' || q.m || ' ' || q.y ELSE '' END
             || ')' AS only_this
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
           ELSE bool_or(l.t ~ (b.range_this || b.full_any || '$') OR l.t ~ (b.before_start || b.full_this || '$')) END
         -- REL-R1-FCK-003: no other line may claim another end (start). A claim is a line with a date, a month or a year that
         -- speaks of an end (a start), of a period, or of two dates; its last (first) date must be this one, read one way only
         AND NOT bool_or(CASE WHEN p_end
               THEN (l.t ~ ('\m(as (of|at)|to|through|thru|until|end|ends|ended|ending|cut-?off)\M.*' || b.claim)
                     OR l.t ~ ('\m(period|range|dates|between|covers|covered|covering)\M.*' || b.claim)
                        AND l.t !~ '\m(from|start|starts|starting|begin|begins|beginning|since) '
                     OR l.t ~ (b.claim || b.sep || b.claim) OR l.t ~ (b.day_any || b.sep || b.full_any)
                     OR l.t ~ ('\m(for|from|start|starts|starting|begin|begins|beginning|period)\M.*' || b.claim || ' (and |- )?' || b.another))
                    AND l.t !~ ('(^|[^0-9a-z])' || b.only_this || '[^0-9]*$')
               ELSE (l.t ~ ('\m(from|start|starts|starting|begin|begins|beginning|since|between)\M.*' || b.claim)
                     OR l.t ~ ('\m(period|range|dates|covers|covered|covering)\M.*' || b.claim)
                        AND l.t !~ '\m(as (of|at)|to|through|thru|until|end|ends|ended|ending) '
                     OR l.t ~ (b.claim || b.sep || b.claim) OR l.t ~ (b.day_any || b.sep || b.full_any)
                     OR l.t ~ ('\m(for|to|period)\M.*' || b.claim || ' (and |- )?' || b.another))
                    AND l.t !~ ('^[^0-9]*(' || b.only_this || '([^0-9]|$)|' || b.day_this || b.sep || ')') END), false)
    FROM l, b
$fn$;
REVOKE ALL ON FUNCTION public.tfai_printed_total_words(text), public.tfai_printed_total_kind(text), public.tfai_printed_total_name(text),
  public.tfai_printed_total_starts(text), public.tfai_ledger_total_rows(jsonb, text, int, boolean, jsonb) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$  v_body text;
$a$,
     $a$  v_body text;
  v_pages jsonb;  -- REL-R1-FCK-001: the page of each row
$a$],
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$')
    INTO v_vals, v_ok, v_n, v_max, v_body
$a$,
     $a$           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$'),
         jsonb_agg((v.locator ->> 'page')::int ORDER BY substring(v.key FROM '^row\.([1-9][0-9]{0,5})$')::int)
           FILTER (WHERE v.key ~ '^row\.[1-9][0-9]{0,5}$')
    INTO v_vals, v_ok, v_n, v_max, v_body, v_pages
$a$],
    ['public.tfai_ledger_reading_do(uuid, jsonb)', $a$'body', v_body, 'usable', v_ok,
$a$,
     $a$'body', v_body, 'pages', v_pages, 'usable', v_ok,
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_endrow jsonb := '{}'::jsonb;  -- REL-R1-FIX-002: account -> the row of its closing balance
$a$,
     $a$  v_endrow jsonb := '{}'::jsonb;  -- REL-R1-FIX-002: account -> the row of its closing balance
  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$balance change|net movement|(^|[^a-z])totals?([^a-z]|$))' THEN
$a$,
     $a$balance change|net movement|(^|[^a-z])(sub-?)?totals?([^a-z]|$))' THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF rd IS NOT NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)'
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning) balance'
$a$,
     $a$        v_tk := public.tfai_printed_total_kind(concat_ws(' ', v_acct, v_text));
        IF v_tk IS NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)' THEN v_tk := 'PLAIN'; END IF;
        IF rd IS NOT NULL AND v_tk IS NOT NULL
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning) balance'
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
            'grand', array_to_string(v_f, ' ') ~* '(^|[^a-z])(grand|report) totals?([^a-z]|$)',
$a$,
     $a$          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
            'text', v_text, 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$                     * (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -1 ELSE 1 END) <> v_amt THEN
              PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i));
$a$,
     $a$                     * (CASE v_sides ->> v_acct WHEN 'CREDIT' THEN -1 ELSE 1 END) <> v_amt THEN
              PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object(  -- REL-R1-FCK-002: with its account
                'field', 'row ' || i, 'account', v_acct, 'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'rule', 'CLOSING_LAST'));
$a$,
     $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || i, 'account', v_acct,
                                                                          'rule', 'CLOSING_LAST'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || (v_endrow ->> v_acct_param)));
$a$,
     $a$        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object(
          'field', 'row ' || (v_endrow ->> v_acct_param), 'account', v_acct_param, 'rule', 'OPENING_PLUS_MOVEMENTS'));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else the account above it when that has no total yet and it is that account's, else the whole report
$a$,
     $a$    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else, unless it says it is a page's, a section's, the report's or that of another name, the account above it when that
    -- has no total yet and it is that account's, else the whole report
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF NOT (v_t ->> 'grand')::boolean THEN
        SELECT a INTO v_acct FROM unnest(v_accts) a
         WHERE a = v_t ->> 'account'
            OR lower(a) = lower(btrim(regexp_replace(v_t ->> 'account', '^\s*(sub-?\s*)?totals?(\s+(for|of)\s|\s*[:-]|\s)\s*', '', 'i')))
         ORDER BY a = v_t ->> 'account' DESC, a LIMIT 1;
        IF v_acct IS NULL AND NOT EXISTS (
$a$,
     $a$      IF v_t ->> 'kind' <> 'GRAND' THEN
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
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$                 v_cols ? 'amount'), jsonb_build_array(v_t),
$a$,
     $a$                 v_cols ? 'amount', rd -> 'pages'), jsonb_build_array(v_t),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        public.tfai_ledger_total_rows(rows, v_acct, NULL, v_cols ? 'amount'),
$a$,
     $a$        public.tfai_ledger_total_rows(rows, v_acct, NULL, v_cols ? 'amount', rd -> 'pages'),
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
      CONTINUE WHEN v_text = '' OR v_text ~* '^total';
$a$,
     $a$      v_tk := CASE WHEN rd IS NULL THEN CASE WHEN v_text ~* '^total' THEN 'PLAIN' END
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
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_move := public.tfai_printed_total_doubt((
        SELECT jsonb_agg(jsonb_build_object('row', x -> 'row', 'v', jsonb_build_array(x -> 'total',
                 coalesce(x #> '{buckets,current}', '0'), coalesce(x #> '{buckets,days_1_30}', '0'),
                 coalesce(x #> '{buckets,days_31_60}', '0'), coalesce(x #> '{buckets,days_61_90}', '0'),
                 coalesce(x #> '{buckets,days_over_90}', '0'))) ORDER BY (x ->> 'n')::int)
          FROM jsonb_array_elements(rows) x), v_totals, '[]');
      IF v_move IS NOT NULL THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
      END IF;
$a$,
     $a$      -- REL-R1-FCK-001: a total that names a party is the sum of that party's rows, any other one is the report's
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
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_shown boolean;
$a$,
     $a$  v_shown boolean;
  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    IF v_acct ~* '^(grand )?totals?$' OR (v_acct = '' AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)') THEN
      CONTINUE WHEN NOT v_shown;
      v_totals := v_totals || jsonb_build_object('row', i, 'v', CASE WHEN v_cols ? 'balance'
$a$,
     $a$    v_tk := public.tfai_printed_total_kind(CASE WHEN v_acct <> '' THEN v_acct ELSE regexp_replace(array_to_string(v_f, ' '),
                                                                                       '[-$(]*[0-9][0-9.,]*\)?( |$)', ' ', 'g') END);
    IF v_acct <> '' AND (v_tk = 'NAMED' OR NOT public.tfai_printed_total_starts(v_acct)) THEN v_tk := NULL; END IF;  -- an account
    IF v_tk IS NOT NULL THEN
      CONTINUE WHEN NOT v_shown;
      -- without an account the word total alone is a section's, or that of the report when nothing follows it
      v_totals := v_totals || jsonb_build_object('row', i, 'kind', CASE WHEN v_acct = '' AND v_tk = 'PLAIN' THEN 'BLANK' ELSE v_tk END,
                                                 'page', rd -> 'pages' -> (i - 1), 'v', CASE WHEN v_cols ? 'balance'
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_rows := v_rows || jsonb_build_object('row', i, 'v', CASE WHEN v_cols ? 'balance' THEN jsonb_build_array(v_bal)
                                                                 ELSE jsonb_build_array(v_dr, v_cr) END);
$a$,
     $a$      v_rows := v_rows || jsonb_build_object('row', i, 'page', rd -> 'pages' -> (i - 1), 'v',
                  CASE WHEN v_cols ? 'balance' THEN jsonb_build_array(v_bal) ELSE jsonb_build_array(v_dr, v_cr) END);
$a$],
    ['public.tfai_refusal_detail(text)', $a$THEN to_jsonb(left(j->>k, 64))
$a$,
     $a$THEN to_jsonb(left(CASE WHEN k IN ('field', 'account')
                                                     THEN public.tfai_mask_digits(j->>k) ELSE j->>k END, 64))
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
      RAISE EXCEPTION 'REL-R1-FCK patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET description = replace(replace(replace(description,
         'a total of the whole report with the account Grand total)',
         'a total of the whole report with the account Grand total, of a page Page total, of a section Subtotal)'),
         '(AR_AGING, AP_AGING; the total row kept)',
         '(AR_AGING, AP_AGING; every total row kept, named as printed)'),
         'the total of a section with an empty account)',
         'the total of a section with an empty account, of a page with the account Page total)')
 WHERE name IN ('ledger_report_import', 'trial_balance_import');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 40;
UPDATE public.tfai_instance SET schema_head = 40;
