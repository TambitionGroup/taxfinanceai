-- Reverse of rel_r1_nck.sql: the functions as they were at schema head 41. No row depends on this release.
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
REVOKE ALL ON FUNCTION public.tfai_printed_total_kind(text, text, jsonb, boolean),
  public.tfai_printed_total_account(text, text, boolean, text[]) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_names_period(text, date, boolean)', $a$      IF v_first IS NULL AND v_days[1] !~ '[0-9]{4}' AND v_last IS NOT NULL THEN  -- its year is that of the end, or the one before
        v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || extract(year FROM v_last)::int, false);
        IF v_first IS NULL OR v_first > v_last THEN
          v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || (extract(year FROM v_last)::int - 1), false);
          IF v_first <= v_last - interval '1 year' THEN RETURN false; END IF;  -- February 29 of the year before, passed over
        END IF;
      END IF;
      IF v_first IS NULL OR v_last IS NULL OR v_first > v_last THEN RETURN false; END IF;  -- REL-R1-NCK-002: two days, in order
$a$,
     $a$      IF v_first IS NULL AND v_days[1] !~ '[0-9]{4}' AND v_last IS NOT NULL THEN  -- its year is that of the end, or the one before
        v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || extract(year FROM v_last)::int, false);
        IF v_first > v_last THEN
          v_first := public.tfai_ledger_printed_day(v_days[1] || ' ' || (extract(year FROM v_last)::int - 1), false);
        END IF;
      END IF;
      IF v_first > v_last THEN RETURN false; END IF;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$    IF v_tk IS NOT NULL THEN
      CONTINUE WHEN NOT v_shown;
      -- REL-R1-NCK-001: its other cells must not say something else
      k := public.tfai_printed_total_claim(public.tfai_printed_total_cells(v_f, ARRAY(
             SELECT c FROM generate_subscripts(v_head, 1) c WHERE c = (col ->> lower(btrim(v_cols ->> 'account')))::int
                                                               OR c = (col ->> lower(btrim(v_cols ->> 'name')))::int),
             CASE WHEN rd IS NOT NULL THEN cardinality(v_head) END), NULL, NULL, '[]') ->> 'kind';
      IF k NOT IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN v_tk := k; END IF;
$a$,
     $a$    IF v_tk IS NOT NULL THEN
      CONTINUE WHEN NOT v_shown;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_index := public.tfai_printed_total_index(ARRAY(SELECT lower(y ->> 'party') FROM jsonb_array_elements(rows) y));
      SELECT jsonb_agg(CASE WHEN q.c ? 'account' THEN q.x || jsonb_build_object('of', q.c -> 'account', 'kind', 'PLAIN')
                            WHEN q.c ->> 'kind' IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN q.x  -- as its party cell says
                            ELSE q.x || q.c END ORDER BY q.o)
        INTO v_totals
        FROM (SELECT t.x, t.o, public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$,
     $a$      SELECT jsonb_agg(CASE WHEN q.of IS NULL THEN q.x ELSE q.x || jsonb_build_object('of', q.of, 'kind', 'PLAIN') END ORDER BY q.o)
        INTO v_totals
        FROM (SELECT t.x, t.o, CASE WHEN t.x ->> 'kind' = 'NAMED' THEN (
                SELECT min(lower(y ->> 'party')) FROM jsonb_array_elements(rows) y WHERE lower(y ->> 'party')
                         = lower(left(public.tfai_mask_digits(public.tfai_printed_total_name(t.x ->> 'text')), 200))) END AS of
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND (v_tk <> 'NAMED' OR v_first -> 'names' ? (v_t ->> 'above')) AND NOT EXISTS (
$a$,
     $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND NOT v_known AND (v_tk <> 'NAMED' OR public.tfai_printed_total_names(
             concat_ws(' ', v_t ->> 'account', v_t ->> 'text'), v_t ->> 'above')) AND NOT EXISTS (
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_first := public.tfai_printed_total_claim(v_t -> 'cells', (col ->> lower(btrim(v_cols ->> 'account')))::int,
                                                 v_t ->> 'account', v_index);
      v_tk := v_first ->> 'kind';
      v_acct := v_first ->> 'account';
$a$,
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
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    v_index := public.tfai_printed_total_index(v_accts);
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
$a$,
     $a$    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-FIX-001: every printed total. First whose it is, by every cell of its row (REL-R1-RCK-001, REL-R1-NCK-001:
    -- tfai_printed_total_claim); when they leave it open the account above it, when that has no total yet and it is that
    -- account's; else a section's or the whole report's
$a$,
     $a$    -- REL-R1-FIX-001: every printed total. First whose it is. REL-R1-RCK-001: what its words say comes before the account of
    -- its row: a page's, a section's, a running or the report's total is never one account's. Else it is the account that its
    -- row names (also as "Total for <account>"), unless its words name something else; without one the account above it, when
    -- that has no total yet and it is that account's; else a section's or the whole report's
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_totals := v_totals || jsonb_build_object('row', i, 'kind', v_tk, 'cells', public.tfai_printed_total_cells(  -- as its parties
              ARRAY(SELECT left(public.tfai_mask_digits(c), 200) FROM unnest(v_f) WITH ORDINALITY q(c, o) ORDER BY o),
              v_marks, cardinality(v_head)),
                                                     'page', rd -> 'pages' -> (i - 1), 'v', v_first);
$a$,
     $a$          v_totals := v_totals || jsonb_build_object('row', i, 'text', v_text, 'kind', v_tk,
                                                     'page', rd -> 'pages' -> (i - 1), 'v', v_first);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF rd IS NOT NULL AND v_acct <> '' AND array_to_string(v_f, ' ') ~* '(starting|opening|beginning|ending|closing) balance' THEN
          v_shows := v_shows || jsonb_build_object('row', i, 'account', v_acct,
                                                   'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$,
     $a$        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$            'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)), 'page', rd -> 'pages' -> (i - 1),
$a$,
     $a$            'text', coalesce(v_text, ''), 'cells', to_jsonb(v_f), 'kind', v_tk, 'page', rd -> 'pages' -> (i - 1),
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF v_tk IS NULL AND public.tfai_printed_total_kind(array_to_string(v_f, ' ')) IS NOT NULL THEN v_tk := 'PLAIN'; END IF;
$a$,
     $a$        IF v_tk IS NULL AND array_to_string(v_f, ' ') ~* '(^|[^a-z])totals?([^a-z]|$)' THEN v_tk := 'PLAIN'; END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_marks := ARRAY(SELECT c FROM generate_subscripts(v_head, 1) c WHERE c <> ALL (ARRAY(
    SELECT (col ->> lower(btrim(e.value)))::int FROM jsonb_each_text(v_cols) e
     WHERE e.key NOT IN ('date', 'account', 'description', 'party', 'document', 'due'))));
  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
$a$,
     $a$  v_pre_from := public.tfai_ledger_preamble_first_date(v_pre);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_index jsonb;  -- REL-R1-NCK-001: the accounts (parties) of the report with the words of their names
  v_marks int[];  -- the columns that hold no figure
  v_shows jsonb := '[]'::jsonb;  -- every opening and closing balance row of a reading, with its cells
$a$,
     $a$  v_known boolean;  -- REL-R1-RCK-001: the account cell of a total row is an account of the report
  v_name text;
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
      RAISE EXCEPTION 'REL-R1-NCK reverse patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_printed_total_claim(jsonb, int, text, jsonb);
DROP FUNCTION public.tfai_printed_total_accounts(text, jsonb);
DROP FUNCTION public.tfai_printed_total_index(text[]);
DROP FUNCTION public.tfai_printed_total_cells(text[], int[], int);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 41;
UPDATE public.tfai_instance SET schema_head = 41;
