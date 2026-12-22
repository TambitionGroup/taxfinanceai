-- Reverse of rel_r1_rck.sql: the functions as they were at schema head 40. No row depends on this release.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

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

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_acct := NULL;
      v_known := v_t ->> 'account' = ANY (v_accts) AND coalesce(public.tfai_printed_total_kind(v_t ->> 'account'), '')
                   NOT IN ('GRAND', 'RUNNING', 'PAGE', 'SECTION');
      v_tk := public.tfai_printed_total_kind(v_t ->> 'account', v_t ->> 'text', v_t -> 'cells', v_known);
      IF v_tk NOT IN ('GRAND', 'RUNNING', 'PAGE', 'SECTION', 'OTHER') THEN
        v_acct := public.tfai_printed_total_account(v_t ->> 'account', v_t ->> 'text', v_known, v_accts);
        IF v_acct = '' THEN
          v_tk := 'OTHER';
          v_acct := NULL;
        ELSIF v_acct IS NOT NULL AND v_tk = 'NAMED' THEN  -- the name is that of the account
          v_tk := 'PLAIN';
        END IF;
      END IF;
      v_t := v_t || jsonb_build_object('kind', v_tk);
      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'kind'], to_jsonb(v_tk));
      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND NOT v_known AND (v_tk <> 'NAMED' OR public.tfai_printed_total_names(
             concat_ws(' ', v_t ->> 'account', v_t ->> 'text'), v_t ->> 'above')) $a$,
     $a$      v_acct := NULL;
      IF v_t ->> 'kind' <> 'GRAND' THEN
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
                                              <@ public.tfai_printed_total_words(v_t ->> 'above')) $a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-FIX-001: every printed total. First whose it is. REL-R1-RCK-001: what its words say comes before the account of
    -- its row: a page's, a section's, a running or the report's total is never one account's. Else it is the account that its
    -- row names (also as "Total for <account>"), unless its words name something else; without one the account above it, when
    -- that has no total yet and it is that account's; else a section's or the whole report's
$a$,
     $a$    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else, unless it says it is a page's, a section's, the report's or that of another name, the account above it when that
    -- has no total yet and it is that account's, else the whole report
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            'text', coalesce(v_text, ''), 'cells', to_jsonb(v_f), 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$,
     $a$            'text', v_text, 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
  v_known boolean;  -- REL-R1-RCK-001: the account cell of a total row is an account of the report
  v_name text;
$a$,
     $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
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
      RAISE EXCEPTION 'REL-R1-RCK reverse patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_printed_total_account(text, text, boolean, text[]);
DROP FUNCTION public.tfai_printed_total_names(text, text);
DROP FUNCTION public.tfai_printed_total_kind(text, text, jsonb, boolean);
DROP FUNCTION public.tfai_ledger_printed_day(text, boolean);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 40;
UPDATE public.tfai_instance SET schema_head = 40;
