-- Corrections of the release check TFAI-RR-REL-R1-009 (2026-12-22, REL-R1-NCK-001 and -002; FSD 1.0 Part B FU-3, FU-17,
-- FU-18; INT-002, INT-015, CORE-007, LED-002, LED-010, NFR-021; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-NCK-001   the cells of a total row were searched for the words of a page's, a section's, a running or the report's
--                    total, but not for a name: "Total A" in a third cell of the row of B passed as the total of B. Now one
--                    function reads every cell of the row that is no figure and says what the row is the total of. Each cell
--                    must say the same or leave it open; two cells that name different accounts, different sections, or an
--                    account and a page's (section's, running, report's) total are refused. A subtotal with a name counts as
--                    a total with that name. The totals of an aging report and a trial balance are read in the same way, and
--                    the row of an opening or closing balance may not name another account either.
--   REL-R1-NCK-002   a range whose first date is no day, or reads two ways, still settled its end. Now both dates of a range
--                    must be days that read one way, in their order, or the line settles nothing and leaves the period open.
--
-- No table, column, role or tool parameter changes. Schema head 42. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the accounts of a report with the words of their names, for tfai_printed_total_accounts
CREATE FUNCTION public.tfai_printed_total_index(p_accounts text[]) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('a', a, 'w', to_jsonb(public.tfai_printed_total_words(a))) ORDER BY a), '[]')
    FROM (SELECT DISTINCT a FROM unnest(p_accounts) a WHERE a <> '') q
$fn$;

-- the accounts that a cell can mean, also as "Total for <account>": the one written like it, else each with the same words
-- (tfai_printed_total_names); {}: none
CREATE FUNCTION public.tfai_printed_total_accounts(p_text text, p_index jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH e AS (SELECT x ->> 'a' AS a FROM jsonb_array_elements(p_index) x
              WHERE lower(x ->> 'a') IN (lower(btrim(p_text)), public.tfai_printed_total_name(p_text)))
  SELECT CASE WHEN EXISTS (SELECT 1 FROM e) THEN ARRAY(SELECT a FROM e ORDER BY a)
              ELSE ARRAY(SELECT x ->> 'a' FROM jsonb_array_elements(p_index) x
                          WHERE x -> 'w' ?| public.tfai_printed_total_words(p_text)
                            AND public.tfai_printed_total_names(p_text, x ->> 'a') ORDER BY 1) END
$fn$;

-- the cells of a row in the columns p_marks, the others blank; p_width: a cell beyond that many columns as well
CREATE FUNCTION public.tfai_printed_total_cells(p_row text[], p_marks int[], p_width int) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_agg(CASE WHEN o = ANY (p_marks) OR o > p_width THEN x ELSE '' END ORDER BY o) FROM unnest(p_row) WITH ORDINALITY q(x, o)
$fn$;

-- what a total row is the total of, from all its cells but the figures (p_cells; p_at: which one is the account's, NULL: the
-- report has no such column), the account in whose row it stands (p_account) and those of the report (p_index):
-- {kind, account, names}. kind: tfai_printed_total_kind; OTHER: two cells do not agree. account: the one it is the total of.
-- names: the accounts that its name can mean, when there are several. A cell without the word total is an account of the
-- report, a part of the total's name, or says nothing (a month, a number, "3 entries")
CREATE FUNCTION public.tfai_printed_total_claim(p_cells jsonb, p_at int, p_account text, p_index jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c_scope text[] := ARRAY['GRAND', 'RUNNING', 'PAGE', 'SECTION'];
  c_other jsonb := '{"kind": "OTHER"}';
  v_known boolean;
  v_set text[];  -- the accounts that every cell with an account can mean; NULL: no cell has one
  v_fit text[];
  v_scope text;
  v_name text;  -- a total's name that is no account
  v_named boolean := false;  -- a total with the name of an account
  v_free boolean := false;  -- a name in a cell without the word total
  v_total boolean := false;
  v_sub boolean := false;
  v_join text := '';  -- a label may stand in several cells: "Section" and "Total"
  v_rest text;
  k text;
  x text;
  i int;
BEGIN
  v_known := EXISTS (SELECT 1 FROM jsonb_array_elements(p_index) q WHERE q ->> 'a' = p_account)
             AND coalesce(public.tfai_printed_total_kind(p_account), '') <> ALL (c_scope);
  IF v_known THEN v_set := ARRAY[p_account]; END IF;
  FOR x, i IN SELECT btrim(q.x), q.o FROM jsonb_array_elements_text(p_cells) WITH ORDINALITY q(x, o) ORDER BY q.o LOOP
    CONTINUE WHEN coalesce(x, '') = '' OR v_known AND (i = p_at OR x = p_account);
    v_fit := public.tfai_printed_total_accounts(x, p_index);
    k := public.tfai_printed_total_kind(x);
    IF k = ANY (c_scope) THEN
      -- what is left of its words: an account whose own name has such a word ("Marketing Group total"), or a second claim
      v_rest := regexp_replace(' ' || btrim(regexp_replace(lower(x), '[[:space:][:punct:]]+', ' ', 'g')) || ' ',
                               ' (page( (no|number))?( [0-9]+)?( of [0-9]+)?|[cb] (f|fwd)) ', ' ', 'g');
      v_rest := regexp_replace(v_rest, '\m(grand|report|overall|final|ledger|whole|entire|all|customers|suppliers|vendors|carried'
                                       '|brought|forward|fwd|running|cumulative|to|date|on|section|group|category|class|type)\M', ' ', 'g');
      IF v_fit = '{}' OR public.tfai_printed_total_words(v_rest) = '{}' THEN
        IF v_scope <> k OR public.tfai_printed_total_words(v_rest) <> '{}'
                           AND public.tfai_printed_total_accounts(v_rest, p_index) <> '{}' THEN
          RETURN c_other;
        END IF;
        v_scope := k;
        CONTINUE;
      END IF;
      k := 'NAMED';
    END IF;
    IF v_fit <> '{}' THEN
      v_set := CASE WHEN v_set IS NULL THEN v_fit ELSE ARRAY(SELECT unnest(v_set) INTERSECT SELECT unnest(v_fit) ORDER BY 1) END;
      IF v_set = '{}' THEN RETURN c_other; END IF;
      v_named := v_named OR k IS NOT NULL;
    ELSE
      v_join := v_join || ' ' || x;
      IF k IS NULL THEN
        v_free := v_free OR EXISTS (SELECT 1 FROM unnest(public.tfai_printed_total_words(x)) w
          WHERE w !~ '^([0-9]+|(jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)|january|february|march|april|may|june|july|august|september|october|november|december|entry|entries|items?|lines?|rows?|records?|counts?|numbers?|no|to|date|as|at|on|in|by|from|all)$');
      ELSIF public.tfai_printed_total_words(x) <> '{}' THEN
        IF v_name IS NOT NULL AND NOT public.tfai_printed_total_names(x, v_name) THEN RETURN c_other; END IF;
        v_name := coalesce(v_name, x);
      END IF;
    END IF;
    v_sub := v_sub OR k IS NOT NULL AND lower(x) ~ '\msub[^a-z]*totals?\M';
    v_total := v_total OR k IS NOT NULL AND lower(x) !~ '\msub[^a-z]*totals?\M';
  END LOOP;
  IF v_scope IS NULL AND public.tfai_printed_total_kind(v_join) = ANY (c_scope) THEN
    v_scope := public.tfai_printed_total_kind(v_join);
  END IF;
  IF v_scope IS NOT NULL THEN
    IF v_named OR v_name IS NOT NULL AND v_scope <> 'SECTION' OR v_sub AND v_scope = 'GRAND' THEN RETURN c_other; END IF;
    RETURN jsonb_build_object('kind', v_scope);
  END IF;
  IF (v_free OR v_name IS NOT NULL) AND NOT v_named THEN  -- the name of an account in two cells
    v_fit := public.tfai_printed_total_accounts(v_join, p_index);
    IF v_fit <> '{}' THEN
      v_set := CASE WHEN v_set IS NULL THEN v_fit ELSE ARRAY(SELECT unnest(v_set) INTERSECT SELECT unnest(v_fit) ORDER BY 1) END;
      IF v_set = '{}' THEN RETURN c_other; END IF;
      v_free := false;
      v_name := NULL;
    END IF;
  END IF;
  IF v_free OR v_name IS NOT NULL THEN
    RETURN CASE WHEN v_named THEN c_other ELSE '{"kind": "NAMED"}' END;
  END IF;
  IF cardinality(v_set) > 1 THEN RETURN jsonb_build_object('kind', 'NAMED', 'names', to_jsonb(v_set)); END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('kind', CASE WHEN v_sub AND NOT v_total THEN 'SUBTOTAL' ELSE 'PLAIN' END,
                                              'account', v_set[1]));
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_printed_total_index(text[]), public.tfai_printed_total_cells(text[], int[], int), public.tfai_printed_total_accounts(text, jsonb),
  public.tfai_printed_total_claim(jsonb, int, text, jsonb) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_known boolean;  -- REL-R1-RCK-001: the account cell of a total row is an account of the report
  v_name text;
$a$,
     $a$  v_index jsonb;  -- REL-R1-NCK-001: the accounts (parties) of the report with the words of their names
  v_marks int[];  -- the columns that hold no figure
  v_shows jsonb := '[]'::jsonb;  -- every opening and closing balance row of a reading, with its cells
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
$a$,
     $a$  v_marks := ARRAY(SELECT c FROM generate_subscripts(v_head, 1) c WHERE c <> ALL (ARRAY(
    SELECT (col ->> lower(btrim(e.value)))::int FROM jsonb_each_text(v_cols) e
     WHERE e.key NOT IN ('date', 'account', 'description', 'party', 'document', 'due'))));
  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF v_tk IS NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)' THEN v_tk := 'PLAIN'; END IF;
$a$,
     $a$        IF v_tk IS NULL AND public.tfai_printed_total_kind(array_to_string(v_f, ' ')) IS NOT NULL THEN v_tk := 'PLAIN'; END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            'text', coalesce(v_text, ''), 'cells', to_jsonb(v_f), 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$,
     $a$            'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)), 'page', rd -> 'pages' -> (i - 1),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$,
     $a$        IF rd IS NOT NULL AND v_acct <> '' AND array_to_string(v_f, ' ') ~* '(starting|opening|beginning|ending|closing) balance' THEN
          v_shows := v_shows || jsonb_build_object('row', i, 'account', v_acct,
                                                   'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_totals := v_totals || jsonb_build_object('row', i, 'text', v_text, 'kind', v_tk,
                                                     'page', rd -> 'pages' -> (i - 1), 'v', v_first);
$a$,
     $a$          v_totals := v_totals || jsonb_build_object('row', i, 'kind', v_tk, 'cells', public.tfai_printed_total_cells(  -- as its parties
              ARRAY(SELECT left(public.tfai_mask_digits(c), 200) FROM unnest(v_f) WITH ORDINALITY q(c, o) ORDER BY o),
              v_marks, cardinality(v_head)),
                                                     'page', rd -> 'pages' -> (i - 1), 'v', v_first);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-FIX-001: every printed total. First whose it is. REL-R1-RCK-001: what its words say comes before the account of
    -- its row: a page's, a section's, a running or the report's total is never one account's. Else it is the account that its
    -- row names (also as "Total for <account>"), unless its words name something else; without one the account above it, when
    -- that has no total yet and it is that account's; else a section's or the whole report's
$a$,
     $a$    -- REL-R1-FIX-001: every printed total. First whose it is, by every cell of its row (REL-R1-RCK-001, REL-R1-NCK-001:
    -- tfai_printed_total_claim); when they leave it open the account above it, when that has no total yet and it is that
    -- account's; else a section's or the whole report's
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
$a$,
     $a$    v_index := public.tfai_printed_total_index(v_accts);
    -- REL-R1-NCK-001: no other cell of an opening or closing balance's row names another account
    SELECT min((x ->> 'row')::int) INTO v_move
      FROM jsonb_array_elements(v_shows) x, jsonb_array_elements_text(x -> 'cells') WITH ORDINALITY c(t, o),
           regexp_replace(c.t, '(starting|opening|beginning|ending|closing) balances?', ' ', 'gi') s
     WHERE c.o IS DISTINCT FROM (col ->> lower(btrim(v_cols ->> 'account')))::int AND btrim(s) <> ''
       AND x ->> 'account' <> ALL (public.tfai_printed_total_accounts(s, v_index))
       AND public.tfai_printed_total_accounts(s, v_index) <> '{}';
    IF v_move IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'OPENING_AND_CLOSING'));
    END IF;
    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
$a$],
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
$a$,
     $a$      v_first := public.tfai_printed_total_claim(v_t -> 'cells', (col ->> lower(btrim(v_cols ->> 'account')))::int,
                                                 v_t ->> 'account', v_index);
      v_tk := v_first ->> 'kind';
      v_acct := v_first ->> 'account';
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND NOT v_known AND (v_tk <> 'NAMED' OR public.tfai_printed_total_names(
             concat_ws(' ', v_t ->> 'account', v_t ->> 'text'), v_t ->> 'above')) AND NOT EXISTS (
$a$,
     $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND (v_tk <> 'NAMED' OR v_first -> 'names' ? (v_t ->> 'above')) AND NOT EXISTS (
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      SELECT jsonb_agg(CASE WHEN q.of IS NULL THEN q.x ELSE q.x || jsonb_build_object('of', q.of, 'kind', 'PLAIN') END ORDER BY q.o)
        INTO v_totals
        FROM (SELECT t.x, t.o, CASE WHEN t.x ->> 'kind' = 'NAMED' THEN (
                SELECT min(lower(y ->> 'party')) FROM jsonb_array_elements(rows) y WHERE lower(y ->> 'party')
                         = lower(left(public.tfai_mask_digits(public.tfai_printed_total_name(t.x ->> 'text')), 200))) END AS of
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$,
     $a$      v_index := public.tfai_printed_total_index(ARRAY(SELECT lower(y ->> 'party') FROM jsonb_array_elements(rows) y));
      SELECT jsonb_agg(CASE WHEN q.c ? 'account' THEN q.x || jsonb_build_object('of', q.c -> 'account', 'kind', 'PLAIN')
                            WHEN q.c ->> 'kind' IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN q.x  -- as its party cell says
                            ELSE q.x || q.c END ORDER BY q.o)
        INTO v_totals
        FROM (SELECT t.x, t.o, public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    IF v_tk IS NOT NULL THEN
      CONTINUE WHEN NOT v_shown;
$a$,
     $a$    IF v_tk IS NOT NULL THEN
      CONTINUE WHEN NOT v_shown;
      -- REL-R1-NCK-001: its other cells must not say something else
      k := public.tfai_printed_total_claim(public.tfai_printed_total_cells(v_f, ARRAY(
             SELECT c FROM generate_subscripts(v_head, 1) c WHERE c = (col ->> lower(btrim(v_cols ->> 'account')))::int
                                                               OR c = (col ->> lower(btrim(v_cols ->> 'name')))::int),
             CASE WHEN rd IS NOT NULL THEN cardinality(v_head) END), NULL, NULL, '[]') ->> 'kind';
      IF k NOT IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN v_tk := k; END IF;
$a$],
    ['public.tfai_ledger_names_period(text, date, boolean)', $a$      IF v_first IS NULL AND v_days[1] !~ '[0-9]{4}' AND v_last IS NOT NULL THEN  -- its year is that of the end, or the one before
        v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || extract(year FROM v_last)::int, false);
        IF v_first > v_last THEN
          v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || (extract(year FROM v_last)::int - 1), false);
        END IF;
      END IF;
      IF v_first > v_last THEN RETURN false; END IF;
$a$,
     $a$      IF v_first IS NULL AND v_days[1] !~ '[0-9]{4}' AND v_last IS NOT NULL THEN  -- its year is that of the end, or the one before
        v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || extract(year FROM v_last)::int, false);
        IF v_first IS NULL OR v_first > v_last THEN
          v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || (extract(year FROM v_last)::int - 1), false);
          IF v_first <= v_last - interval '1 year' THEN RETURN false; END IF;  -- February 29 of the year before, passed over
        END IF;
      END IF;
      IF v_first IS NULL OR v_last IS NULL OR v_first > v_last THEN RETURN false; END IF;  -- REL-R1-NCK-002: two days, in order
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
      RAISE EXCEPTION 'REL-R1-NCK patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_printed_total_account(text, text, boolean, text[]);
DROP FUNCTION public.tfai_printed_total_kind(text, text, jsonb, boolean);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 42;
UPDATE public.tfai_instance SET schema_head = 42;
