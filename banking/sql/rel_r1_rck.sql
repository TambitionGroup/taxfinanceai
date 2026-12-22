-- Corrections of the release check TFAI-RR-REL-R1-008 (2026-12-22, REL-R1-RCK-001 and -002; FSD 1.0 Part B FU-3, FU-17,
-- FU-18; INT-002, INT-015, CORE-007, LED-002, LED-010, NFR-021; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-RCK-001   a total that says it is a page's, a section's, a running or the report's total was still checked
--                    against one account when its row also held an account. Now what the words say comes first: the account
--                    of the row counts only for a total whose words leave it open (Total, Subtotal, Total <that account>).
--                    A total with the name of something else is checked as that. Every text cell of the row is read, and
--                    two cells that say different things are refused.
--   REL-R1-RCK-002   a line with two dates counted as naming the end of the period when its last date was that day, also
--                    when that was the day of printing. Now a line above the rows is read as a whole: one label with its
--                    date, or one range, and nothing else that could be a date or a limit. Every line that could hold a
--                    date must be such a line and agree, or say that it was printed (generated, ...) on its only date;
--                    anything else leaves the period open, and dates that read two ways are refused as before.
--
-- No table, column, role or tool parameter changes. Schema head 41. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- what a total row says it is the total of, from every text cell of the row (p_cells). p_label: the cell of its account,
-- p_known: that cell only says where the row stands (an account of the report), p_text: its description. OTHER: two cells
-- disagree
CREATE FUNCTION public.tfai_printed_total_kind(p_label text, p_text text, p_cells jsonb, p_known boolean) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH c AS (
    SELECT x, o FROM jsonb_array_elements_text(p_cells) WITH ORDINALITY q(x, o)
     WHERE x ~* '[a-z]' AND NOT (p_known AND btrim(x) = p_label)
  ), k AS (
    SELECT ARRAY(SELECT DISTINCT public.tfai_printed_total_kind(x) FROM c
                  WHERE public.tfai_printed_total_kind(x) IN ('GRAND', 'RUNNING', 'PAGE', 'SECTION')) AS sure,
           public.tfai_printed_total_kind(CASE WHEN p_known THEN p_text ELSE concat_ws(' ', p_label, p_text) END) AS own,
           public.tfai_printed_total_kind((SELECT string_agg(x, ' ' ORDER BY o) FROM c)) AS whole
  )
  SELECT CASE WHEN cardinality(sure) > 1 THEN 'OTHER'
              WHEN cardinality(sure) = 1 THEN sure[1]
              WHEN own IN ('GRAND', 'RUNNING', 'PAGE', 'SECTION') THEN own
              WHEN whole IN ('GRAND', 'RUNNING', 'PAGE', 'SECTION') THEN whole
              ELSE coalesce(own, whole, 'PLAIN') END
    FROM k
$fn$;

-- whether a total's own words name this account: the same words, where either may leave out the account's number; or its
-- number alone. "Total Expenses" is not the total of Office Expenses
CREATE FUNCTION public.tfai_printed_total_names(p_text text, p_account text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (tn = '{}' OR an = '{}' OR tn <@ an AND an <@ tn)
         AND (tw <> '{}' AND tw <@ aw AND aw <@ tw OR (tw = '{}' OR aw = '{}') AND tn <> '{}' AND an <> '{}')
    FROM (SELECT ARRAY(SELECT w FROM unnest(t) w WHERE w ~ '^[0-9]+$') AS tn, ARRAY(SELECT w FROM unnest(t) w WHERE w !~ '^[0-9]+$') AS tw,
                 ARRAY(SELECT w FROM unnest(a) w WHERE w ~ '^[0-9]+$') AS an, ARRAY(SELECT w FROM unnest(a) w WHERE w !~ '^[0-9]+$') AS aw
            FROM (SELECT public.tfai_printed_total_words(p_text) AS t, public.tfai_printed_total_words(p_account) AS a) q) r
$fn$;

-- the account that a total's row names, with its account cell or with its words ("Total for <account>"); NULL: none, or the
-- words name something else; '': the cell and the words name two accounts
CREATE FUNCTION public.tfai_printed_total_account(p_label text, p_text text, p_known boolean, p_accounts text[]) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN lower(l) <> lower(t) THEN ''
              WHEN t IS NULL AND p_known AND public.tfai_printed_total_kind(p_text) = 'NAMED'
                   AND NOT public.tfai_printed_total_names(p_text, l) THEN NULL
              ELSE coalesce(l, t) END
    FROM (SELECT CASE WHEN p_known THEN p_label ELSE (SELECT min(a) FROM unnest(p_accounts) a
                                                       WHERE lower(a) = public.tfai_printed_total_name(p_label)) END AS l,
                 (SELECT min(a) FROM unnest(p_accounts) a WHERE public.tfai_printed_total_kind(p_text) = 'NAMED'
                                                            AND lower(a) = public.tfai_printed_total_name(p_text)) AS t) q
$fn$;

-- the day of a date printed with its year (lower case, no commas), NULL when it reads two ways or is no day. A month with its
-- year is its first or (p_last) its last day
CREATE FUNCTION public.tfai_ledger_printed_day(p_text text, p_last boolean) RETURNS date
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  y int;
  mo int;
  d int;
BEGIN
  m := regexp_match(p_text, '^([0-9]{1,4})[-/.]([0-9]{1,2})[-/.]([0-9]{1,4})$');
  IF m IS NOT NULL THEN
    IF length(m[1]) = 4 AND length(m[3]) <= 2 THEN
      y := m[1]; mo := m[2]; d := m[3];
    ELSIF length(m[3]) = 4 AND length(m[1]) <= 2 AND (m[1]::int > 12 OR m[2]::int > 12 OR m[1]::int = m[2]::int) THEN
      y := m[3]; mo := least(m[1]::int, m[2]::int); d := greatest(m[1]::int, m[2]::int);
    ELSE
      RETURN NULL;
    END IF;
  ELSE
    m := regexp_match(p_text, '^(?:([0-9]{1,2})(?:st|nd|rd|th)? )?([a-z]{3})[a-z]*\.?(?: ([0-9]{1,2})(?:st|nd|rd|th)?)? ([0-9]{4})$');
    IF m IS NULL OR m[1] IS NOT NULL AND m[3] IS NOT NULL THEN RETURN NULL; END IF;
    y := m[4];
    mo := array_position(ARRAY['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'], m[2]);
    d := coalesce(m[1], m[3])::int;
    IF d IS NULL AND mo IS NOT NULL THEN
      RETURN (make_date(y, mo, 1) + CASE WHEN p_last THEN interval '1 month - 1 day' ELSE interval '0' END)::date;
    END IF;
  END IF;
  RETURN make_date(y, mo, d);
EXCEPTION WHEN datetime_field_overflow THEN
  RETURN NULL;
END
$fn$;

-- whether the text above an export's rows names p_date as the end (p_end) or the start of what it covers, in a form that
-- reads one way only: YYYY-MM-DD, or with the month as a word. That line says nothing else: a range ("January 1-March 31,
-- 2026", with or without For, Period or From before it; two dates side by side only after such a label), or one date after
-- its label. Every other line that could hold a date must agree with it (REL-R1-RCK-002): it is a range or one date after
-- its label, in any spelling that reads one way only, with nothing else in the line that could be a date or a limit, or the
-- same date alone, or the day on which the report was printed
CREATE OR REPLACE FUNCTION public.tfai_ledger_names_period(p_text text, p_date date, p_end boolean) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c_month text := '(jan(uary)?|feb(ruary)?|mar(ch)?|apr(il)?|may|june?|july?|aug(ust)?|sept?(ember)?|oct(ober)?|nov(ember)?|dec(ember)?)';
  c_num text := '[0-9]{1,4}[-/.][0-9]{1,2}[-/.][0-9]{1,4}';
  c_day text := '(' || c_num || '|[0-9]{1,2}(st|nd|rd|th)? ' || c_month || '\M\.?( [0-9]{4})?|' || c_month
                || '\M\.? ([0-9]{1,2}(st|nd|rd|th)?( [0-9]{4})?|[0-9]{4}))';
  c_sep text := '( ?[-–—] ?| to | through | thru | until )';
  c_per text := '(report(ing)? |accounting |fiscal )?(period|date range|dates|range)( covered)?';
  c_label text := '(for |(for )?(the )?(' || c_per || '( from)?|from|between) )';
  c_ended text := '(for )?(the )?(report(ing)? |accounting |fiscal )?(period|month|quarter|year)[ -](end|ended|ending|to)( date)?';
  c_range text := '\m(' || c_label || '?' || c_day || c_sep || c_day || '|' || c_label || c_day || '( and | )' || c_day || ')(?![0-9])';
  c_to text := '\m(as (of|at)|to|through|thru|until|ends?|ending|ended|end date|date to|to date|cut-?off( date)?|' || c_ended
               || '|(for )?(the )?([0-9]{1,2} |[a-z]+ )?(months|weeks|days) (ended|ending)) ' || c_day || '(?![0-9])';
  c_from text := '\m((' || c_per || ' )?(from|starts?|starting|start date|date from|from date|begins?|beginning|since)( date)?) '
                 || c_day || '(?![0-9])';
  c_one text := '\m(for |(for )?(the )?(' || c_per || '|month)( of)? )' || c_day || '(?![0-9])';
  c_print text := '\m((print|report|run) date|date printed|printed|generated|created|prepared|exported|downloaded|issued|produced|run)'
                  || '( by [a-z.]+( [a-z.]+){0,4} on)?( (date|on|at))* ' || c_day
                  || '(t| (at )?)?([0-9]{1,2}( [0-9]{2}){1,2}( ?[ap]\.?m\M\.?)?)?(?![0-9])';
  -- the only forms that settle the period, as before
  c_sure text := '([0-9]{4}-[0-9]{2}-[0-9]{2}|[a-z]{3,9}\.? [0-9]{1,2}(st|nd|rd|th)? [0-9]{4}|[0-9]{1,2}(st|nd|rd|th)? [a-z]{3,9}\.? [0-9]{4})';
  c_sure_to text := '^(as (of|at)|to|through|until|ending|ended|end date|date to|to date|' || c_ended || ') ' || c_sure || '$';
  c_sure_from text := '^(from|starting|start date|date from|from date|(the )?(report(ing)? |accounting |fiscal )?period (start|starting|from)( date)?) '
                      || c_sure || '$';
  c_limit text := '\m(as (of|at)|to|through|thru|until|end|ends|ended|ending|cut-?off|periods?|range|dates|between|covers?|covered|covering'
                  || '|from|start|starts|started|starting|begin|begins|beginning|since)\M';
  v_found boolean := false;
  v_core text;
  v_kind text;
  v_rest text;
  v_first date;
  v_last date;
  v_days text[];
  t text;
BEGIN
  IF p_date IS NULL THEN RETURN false; END IF;
  FOR t IN SELECT btrim(regexp_replace(lower(x), '[[:space:]",:]+', ' ', 'g')) FROM regexp_split_to_table(p_text, E'\n') x LOOP
    -- a line that could hold a date: three numbers, a month and a number, or a word of a limit and either
    CONTINUE WHEN NOT (t ~ ('(^|[^0-9])' || c_num || '($|[^0-9])') OR t ~ ('(\m|[0-9])' || c_month || '(\M|[0-9])') AND t ~ '[0-9]'
                       OR t ~ (c_limit || '|\m(fiscal|years?|quarters?|months?)\M') AND (t ~ '[0-9]' OR t ~ ('\m' || c_month || '\M')));
    t := regexp_replace(t, ' and for the (period|month|quarter|year) then ended\M', '');
    -- printed on its only date
    CONTINUE WHEN t ~ c_print AND regexp_replace(t, c_print, ' ') !~ ('[0-9]|\m' || c_month || '\M')
                  AND t !~ '\m(as (of|at)|through|thru|until|end|ends|ended|ending|cut-?off|periods?|range|dates|between|cover[a-z]*)\M';
    v_kind := CASE WHEN t ~ ('^' || c_day || '$') THEN 'ALONE' WHEN t ~ c_range THEN 'RANGE' WHEN t ~ c_to THEN 'TO'
                   WHEN t ~ c_from THEN 'FROM' WHEN t ~ c_one THEN 'ONE' END;
    IF v_kind IS NULL THEN RETURN false; END IF;
    v_core := regexp_substr(t, CASE v_kind WHEN 'ALONE' THEN c_day WHEN 'RANGE' THEN c_range WHEN 'TO' THEN c_to
                                           WHEN 'FROM' THEN c_from ELSE c_one END);
    v_rest := btrim(left(t, strpos(t, v_core) - 1) || ' ' || substr(t, strpos(t, v_core) + length(v_core)));
    IF v_rest ~ ('[0-9]|' || c_limit || '|\m' || c_month || '\M') THEN RETURN false; END IF;
    v_days := ARRAY(SELECT x[1] FROM regexp_matches(v_core, '(' || c_day || ')', 'g') WITH ORDINALITY q(x, o) ORDER BY q.o);
    v_first := NULL;
    v_last := NULL;
    IF v_kind = 'RANGE' THEN
      v_last := public.tfai_ledger_printed_day(v_days[2], true);
      v_first := public.tfai_ledger_printed_day(v_days[1], false);
      IF v_first IS NULL AND v_days[1] !~ '[0-9]{4}' AND v_last IS NOT NULL THEN  -- its year is that of the end, or the one before
        v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || extract(year FROM v_last)::int, false);
        IF v_first > v_last THEN
          v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || (extract(year FROM v_last)::int - 1), false);
        END IF;
      END IF;
      IF v_first > v_last THEN RETURN false; END IF;
    ELSIF v_kind = 'FROM' THEN
      v_first := public.tfai_ledger_printed_day(v_days[1], false);
    ELSE
      v_last := public.tfai_ledger_printed_day(v_days[1], true);
      IF v_kind = 'ONE' THEN
        v_first := public.tfai_ledger_printed_day(v_days[1], false);
        IF v_first = v_last THEN v_first := NULL; END IF;  -- a day, not a month
      END IF;
    END IF;
    IF v_kind = 'ALONE' THEN
      IF v_last IS DISTINCT FROM p_date THEN RETURN false; END IF;
    ELSIF p_end THEN
      IF v_kind = 'FROM' THEN
        IF v_first IS NULL OR v_first > p_date THEN RETURN false; END IF;
      ELSIF v_last IS DISTINCT FROM p_date THEN
        RETURN false;
      END IF;
    ELSIF v_kind = 'TO' OR v_kind = 'ONE' AND v_first IS NULL THEN
      IF v_last IS NULL OR v_last < p_date THEN RETURN false; END IF;
    ELSIF v_first IS DISTINCT FROM p_date THEN
      RETURN false;
    END IF;
    v_found := v_found OR v_rest = '' AND CASE
      WHEN v_kind = 'RANGE' THEN v_days[2] ~ ('^' || c_sure || '$')
           AND (p_end OR v_days[1] ~ ('^' || c_sure || '$') OR v_days[1] !~ '[0-9]{4}')
      WHEN p_end THEN t ~ c_sure_to
      ELSE t ~ c_sure_from END;
  END LOOP;
  RETURN v_found;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_printed_total_kind(text, text, jsonb, boolean), public.tfai_printed_total_names(text, text),
  public.tfai_printed_total_account(text, text, boolean, text[]), public.tfai_ledger_printed_day(text, boolean) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$,
     $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
  v_known boolean;  -- REL-R1-RCK-001: the account cell of a total row is an account of the report
  v_name text;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            'text', v_text, 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$,
     $a$            'text', coalesce(v_text, ''), 'cells', to_jsonb(v_f), 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-FIX-001: every printed total. First whose it is: the account its row names (also as "Total for <account>"),
    -- else, unless it says it is a page's, a section's, the report's or that of another name, the account above it when that
    -- has no total yet and it is that account's, else the whole report
$a$,
     $a$    -- REL-R1-FIX-001: every printed total. First whose it is. REL-R1-RCK-001: what its words say comes before the account of
    -- its row: a page's, a section's, a running or the report's total is never one account's. Else it is the account that its
    -- row names (also as "Total for <account>"), unless its words name something else; without one the account above it, when
    -- that has no total yet and it is that account's; else a section's or the whole report's
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_acct := NULL;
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
                                              <@ public.tfai_printed_total_words(v_t ->> 'above')) $a$,
     $a$      v_acct := NULL;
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
             concat_ws(' ', v_t ->> 'account', v_t ->> 'text'), v_t ->> 'above')) $a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-RCK patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 41;
UPDATE public.tfai_instance SET schema_head = 41;
