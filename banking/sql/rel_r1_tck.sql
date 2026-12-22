-- Correction of the release check TFAI-RR-REL-R1-010 (2026-12-22, REL-R1-TCK-001; FSD 1.0 Part B FU-3, FU-17, FU-18;
-- INT-015, CORE-007, LED-010, NFR-021; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-TCK-001   a total row was searched for known words and the rest of its label was dropped: "Section total Expenses"
--                    beside "Section total Income", or "Grand total Page total" in one cell, passed when the figure fitted.
--                    Now the rule is turned round (the Owner's decision): a label is accepted only when every word of it is
--                    read. tfai_printed_total_read takes one cell apart by a closed list of forms and answers NULL when a word
--                    is left over; tfai_printed_total_claim compares what all cells say. A row that is not read completely, or
--                    whose cells do not agree, is refused with its row, whatever its figure.
--                    In the same way a row "Balance Change" or "Net movement" of a general ledger was passed over with any figure:
--                    now it is compared with its account's balances and entries.
--
-- No table, column, role or tool parameter changes. Schema head 43. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- one cell of a total row, read by a closed list of forms: {total, scope, page, own, name}; {}: it says nothing (a month, a
-- number, a currency, "3 entries"); NULL: not understood. total: TOTAL or SUBTOTAL, when it has that word. scope: GRAND,
-- RUNNING, PAGE or SECTION. page: the number of the page. own: "this account". name: the words that are left, the name of a
-- section or of an account. Not understood: the word total twice, two scopes, a name on both sides of the word total or
-- beside any scope but a section's, and a word that changes what is added up ("excluding", "previous", "pages")
CREATE FUNCTION public.tfai_printed_total_read(p_text text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  -- the words that say nothing of whose total it is; a name of these only is one when the word total stands beside it
  c_neutral text := '^([0-9]+|(jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)|january|february|march|april|may|june|july|august|september|october|november|december|entry|entries|items?|lines?|rows?|records?|counts?|numbers?|no|to|date|as|at|by|from)$';
  l text := ' ' || btrim(regexp_replace(lower(p_text), '[[:space:][:punct:]]+', ' ', 'g')) || ' ';
  v_page text;
  v_tags text[];
  v_left text[];
  v_right text[];
  v_name text[];
  v_total text;
BEGIN
  -- no mark below can stand in the text: its punctuation is gone
  l := regexp_replace(regexp_replace(l, '\msub ?totals?\M', '#S', 'g'), '\mtotals?\M', '#T', 'g');
  l := regexp_replace(l, '\m((carried|brought)( (forward|fwd|down))?|[cb] (f|fwd))( (to|from) (the )?(next|previous|prior|last) page)?\M', '#R', 'g');
  l := regexp_replace(l, '\m(running|cumulative|((year|period) )?to date|ytd)\M', '#R', 'g');
  l := regexp_replace(l, '\m(((whole|entire|full) )?(general )?(report|ledger)|grand|overall|final|all (accounts|customers|suppliers|vendors|pages|sections|groups))\M', '#G', 'g');
  v_page := substring(l FROM '\mpage(?: (?:no|number))? ([0-9]+)\M');
  l := regexp_replace(l, '\mpage( (no|number))?( [0-9]+( of [0-9]+)?)?\M', '#P', 'g');
  l := regexp_replace(l, '\m(section|group|category|class|type)\M', '#C', 'g');
  l := regexp_replace(regexp_replace(l, '\m(this|the) (account|acct)\M', '#A', 'g'), '\m(account|acct) #([ST])', '#A #\2', 'g');
  IF l ~ '#[ST].*#[ST]' OR l ~ '#P.*#P' OR l ~ '#C.*#C'
     OR l ~ '\m(pages|sections|groups|categories|classes|types|reports|ledgers|previous|prior|next|last|not|excl|excluding|exclusive|except|excepting|without|less|minus|plus|before|after|incl|including|partial|part)\M' THEN
    RETURN NULL;
  END IF;
  v_tags := ARRAY(SELECT DISTINCT m[1] FROM regexp_matches(l, '#([RGPCA])', 'g') m);
  IF cardinality(v_tags) > 1 THEN RETURN NULL; END IF;
  v_total := CASE WHEN l ~ '#S' THEN 'SUBTOTAL' WHEN l ~ '#T' THEN 'TOTAL' END;
  l := regexp_replace(regexp_replace(l, '#[RGPCA]', ' ', 'g'), '\m(on|in|all|continued|contd|cont d)\M', ' ', 'g');
  v_left := public.tfai_printed_total_words(split_part(regexp_replace(l, '#[ST]', '#'), '#', 1));
  v_right := public.tfai_printed_total_words(split_part(regexp_replace(l, '#[ST]', '#'), '#', 2));
  v_name := v_left || v_right;
  IF NOT EXISTS (SELECT 1 FROM unnest(v_name) w WHERE w !~ c_neutral)
     AND (v_total IS NULL AND v_tags = '{}' OR v_tags <@ ARRAY['R', 'G'] AND v_tags <> '{}') THEN
    v_name := '{}';  -- "Grand total 2026", or a cell without a total
  ELSIF v_left <> '{}' AND v_right <> '{}' OR v_name <> '{}' AND v_tags <> '{}' AND v_tags <> ARRAY['C'] THEN
    RETURN NULL;
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('total', v_total, 'page', v_page, 'own', CASE WHEN v_tags = ARRAY['A'] THEN true END,
    'scope', CASE v_tags[1] WHEN 'R' THEN 'RUNNING' WHEN 'G' THEN 'GRAND' WHEN 'P' THEN 'PAGE' WHEN 'C' THEN 'SECTION' END,
    'name', CASE WHEN v_name <> '{}' THEN array_to_string(v_name, ' ') END));
END
$fn$;

-- the months, the years and the currencies that a cell of a total row names, for two cells to be compared
CREATE FUNCTION public.tfai_printed_total_times(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ARRAY[(SELECT string_agg(DISTINCT left(m[1], 3), ' ') FROM regexp_matches(lower(p_text),
                  '\m(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\M', 'g') m),
               (SELECT string_agg(DISTINCT m[1], ' ') FROM regexp_matches(p_text, '\m((?:19|20)[0-9]{2})\M', 'g') m),
               (SELECT string_agg(DISTINCT m[1], ' ') FROM regexp_matches(lower(p_text), '\m(cad|usd)\M', 'g') m)]
$fn$;

-- what a total row is the total of, from all its cells but the figures (p_cells; p_at: which one is the account's, NULL: the
-- report has no such column), the account in whose row it stands (p_account) and those of the report (p_index):
-- {kind, account, names}. kind: that of tfai_printed_total_kind; OWN: of the account above it; OTHER: a cell is not understood
-- (tfai_printed_total_read) or two cells do not agree. account: the one it is the total of. names: the accounts that its name
-- can mean, when there are several. The account's own column says in whose row the total stands, not what it is the total of
CREATE OR REPLACE FUNCTION public.tfai_printed_total_claim(p_cells jsonb, p_at int, p_account text, p_index jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c_other jsonb := '{"kind": "OTHER"}';
  v_known boolean;
  v_set text[];  -- the accounts that every cell with an account can mean; NULL: no cell has one
  v_fit text[];
  v_read jsonb;
  v_scope text;
  v_whole boolean := false;  -- a scope and the word total in one cell
  v_page text;
  v_own boolean := false;
  v_named boolean := false;  -- an account is named outside its column, or with the word total
  v_names text[] := '{}';  -- the names that are no account
  v_total boolean := false;
  v_sub boolean := false;
  v_times text[] := ARRAY[NULL, NULL, NULL]::text[];
  t text[];
  v_join text := '';  -- a label may stand in several cells: "Total Office" and "Expenses"
  x text;
  y text;
  i int;
BEGIN
  v_known := EXISTS (SELECT 1 FROM jsonb_array_elements(p_index) q WHERE q ->> 'a' = p_account)
             AND coalesce(public.tfai_printed_total_kind(p_account), '') NOT IN ('GRAND', 'RUNNING', 'PAGE', 'SECTION');
  IF v_known THEN v_set := ARRAY[p_account]; END IF;
  FOR x, i IN SELECT btrim(q.x), q.o FROM jsonb_array_elements_text(p_cells) WITH ORDINALITY q(x, o) ORDER BY q.o LOOP
    CONTINUE WHEN coalesce(x, '') = '' OR v_known AND (i = p_at OR x = p_account);
    v_fit := public.tfai_printed_total_accounts(x, p_index);
    v_read := public.tfai_printed_total_read(x);
    -- an account whose own name has such a word is that account ("Marketing Group total"), but "Page total" is the page's
    IF v_fit <> '{}' AND NOT coalesce(v_read ? 'scope' AND NOT v_read ? 'name', false) THEN
      v_set := CASE WHEN v_set IS NULL THEN v_fit ELSE ARRAY(SELECT unnest(v_set) INTERSECT SELECT unnest(v_fit) ORDER BY 1) END;
      IF v_set = '{}' THEN RETURN c_other; END IF;
      v_named := v_named OR i IS DISTINCT FROM p_at OR public.tfai_printed_total_kind(x) IS NOT NULL;
      v_sub := v_sub OR lower(x) ~ '\msub[^a-z]*totals?\M';
      v_total := v_total OR public.tfai_printed_total_kind(x) IS NOT NULL AND lower(x) !~ '\msub[^a-z]*totals?\M';
      CONTINUE;
    END IF;
    IF v_read IS NULL THEN RETURN c_other; END IF;
    t := public.tfai_printed_total_times(x);
    FOR k IN 1 .. 3 LOOP
      IF v_times[k] <> t[k] THEN RETURN c_other; END IF;
      v_times[k] := coalesce(v_times[k], t[k]);
    END LOOP;
    CONTINUE WHEN v_read = '{}';
    IF v_scope <> v_read ->> 'scope' OR v_page <> v_read ->> 'page' THEN RETURN c_other; END IF;
    v_scope := coalesce(v_scope, v_read ->> 'scope');
    v_page := coalesce(v_page, v_read ->> 'page');
    v_whole := v_whole OR v_read ? 'scope' AND v_read ? 'total';
    v_own := v_own OR v_read ? 'own';
    v_sub := v_sub OR coalesce(v_read ->> 'total' = 'SUBTOTAL', false);
    v_total := v_total OR coalesce(v_read ->> 'total' = 'TOTAL', false);
    IF v_read ? 'name' THEN v_names := v_names || (v_read ->> 'name'); END IF;
    v_join := v_join || ' ' || x;
  END LOOP;
  IF v_names <> '{}' AND NOT v_named AND NOT v_whole THEN  -- the name of an account in several cells
    v_fit := public.tfai_printed_total_accounts(v_join, p_index);
    IF v_fit <> '{}' THEN
      v_set := CASE WHEN v_set IS NULL THEN v_fit ELSE ARRAY(SELECT unnest(v_set) INTERSECT SELECT unnest(v_fit) ORDER BY 1) END;
      IF v_set = '{}' THEN RETURN c_other; END IF;
      v_named := true;
      v_names := '{}';
      v_scope := NULL;
    END IF;
  END IF;
  FOREACH x IN ARRAY v_names LOOP  -- one name only; a section's is not that of an account, nor those of several
    IF public.tfai_printed_total_accounts(x, p_index) <> '{}' OR (
         SELECT public.tfai_printed_total_words(x) <@ array_agg(w) FROM (
           SELECT q ->> 'a' AS a, jsonb_array_elements_text(q -> 'w') AS w FROM jsonb_array_elements(p_index) q
            WHERE q -> 'w' <> '[]' AND q -> 'w' <@ to_jsonb(public.tfai_printed_total_words(x))) s
         HAVING count(DISTINCT a) > 1) THEN
      RETURN c_other;
    END IF;
    FOREACH y IN ARRAY v_names LOOP
      IF NOT public.tfai_printed_total_names(x, y) THEN RETURN c_other; END IF;
    END LOOP;
  END LOOP;
  IF v_own AND (v_scope IS NOT NULL OR v_names <> '{}') OR v_named AND (v_scope IS NOT NULL OR v_names <> '{}') THEN
    RETURN c_other;
  END IF;
  IF v_scope IS NOT NULL THEN
    RETURN CASE WHEN v_names <> '{}' AND v_scope <> 'SECTION' OR v_sub AND v_scope = 'GRAND' THEN c_other
                ELSE jsonb_build_object('kind', v_scope) END;
  END IF;
  IF v_names <> '{}' THEN RETURN '{"kind": "NAMED"}'; END IF;
  IF cardinality(v_set) > 1 THEN RETURN jsonb_build_object('kind', 'NAMED', 'names', to_jsonb(v_set)); END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('kind', CASE WHEN v_own AND v_set IS NULL THEN 'OWN'
                                                           WHEN v_sub AND NOT v_total THEN 'SUBTOTAL' ELSE 'PLAIN' END, 'account', v_set[1]));
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_printed_total_read(text), public.tfai_printed_total_times(text) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_shows jsonb := '[]'::jsonb;  -- every opening and closing balance row of a reading, with its cells
$a$,
     $a$  v_shows jsonb := '[]'::jsonb;  -- every opening and closing balance row of a reading, with its cells
  v_nets jsonb := '[]'::jsonb;  -- REL-R1-TCK-001: every row of a balance change or a net movement that prints a figure
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$,
     $a$        IF rd IS NOT NULL AND v_shown AND v_tk IS NULL
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning|ending|closing) balance' THEN
          v_nets := v_nets || jsonb_build_object('row', i, 'account', coalesce(nullif(v_acct, ''), v_above), 'bal', v_bal, 'net',
            CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                       AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '')
                 THEN v_dr - v_cr END, 'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
$a$,
     $a$    -- REL-R1-TCK-001: a balance change or a net movement is that of the account in its row or above it, from the opening to the
    -- closing balance and by its entries, and its row says nothing else
    SELECT min((x ->> 'row')::int) INTO v_move
      FROM jsonb_array_elements(v_nets) x
     WHERE coalesce(x ->> 'account', '') <> ALL (v_accts)
        OR (x ->> 'bal')::bigint <> (v_ends ->> (x ->> 'account'))::bigint - (v_opens ->> (x ->> 'account'))::bigint
        OR (x ->> 'net')::bigint <> (SELECT coalesce(sum((y ->> 'dr')::bigint - (y ->> 'cr')::bigint), 0) FROM jsonb_array_elements(rows) y
                                      WHERE y ->> 'account' = x ->> 'account')
        OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(x -> 'cells') WITH ORDINALITY c(t, o),
                                 regexp_replace(c.t, '(balance change|net movement)s?', ' ', 'gi') s
                    WHERE c.o IS DISTINCT FROM (col ->> lower(btrim(v_cols ->> 'account')))::int
                      AND public.tfai_printed_total_read(s) - 'own' IS DISTINCT FROM '{}'::jsonb
                      AND x ->> 'account' <> ALL (public.tfai_printed_total_accounts(s, v_index)));
    IF v_move IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
    END IF;
    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_t := v_t || jsonb_build_object('kind', v_tk);
$a$,
     $a$      v_t := v_t || jsonb_build_object('kind', CASE v_tk WHEN 'OWN' THEN 'PLAIN' ELSE v_tk END);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND ($a$,
     $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED', 'OWN') THEN  -- OWN (REL-R1-TCK-001): "this account", the one above or none
        IF v_acct IS NULL AND ($a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_acct := v_t ->> 'above';
        END IF;
      END IF;
$a$,
     $a$          v_acct := v_t ->> 'above';
          v_totals := jsonb_set(v_totals, ARRAY[n::text, 'kind'], v_t -> 'kind');
        END IF;
      END IF;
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
      RAISE EXCEPTION 'REL-R1-TCK patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 43;
UPDATE public.tfai_instance SET schema_head = 43;
