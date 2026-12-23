-- Reverse of rel_r1_tck.sql: the functions as they were at schema head 42. No row depends on this release.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_printed_total_claim(p_cells jsonb, p_at int, p_account text, p_index jsonb) RETURNS jsonb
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

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_acct := v_t ->> 'above';
          v_totals := jsonb_set(v_totals, ARRAY[n::text, 'kind'], v_t -> 'kind');
        END IF;
      END IF;
$a$,
     $a$          v_acct := v_t ->> 'above';
        END IF;
      END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED', 'OWN') THEN  -- OWN (REL-R1-TCK-001): "this account", the one above or none
        IF v_acct IS NULL AND ($a$,
     $a$      IF v_tk IN ('PLAIN', 'SUBTOTAL', 'NAMED') THEN
        IF v_acct IS NULL AND ($a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_t := v_t || jsonb_build_object('kind', CASE v_tk WHEN 'OWN' THEN 'PLAIN' ELSE v_tk END);
$a$,
     $a$      v_t := v_t || jsonb_build_object('kind', v_tk);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-TCK-001: a balance change or a net movement is that of the account in its row or above it, from the opening to the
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
$a$,
     $a$    FOR n IN 0 .. jsonb_array_length(v_totals) - 1 LOOP
      v_t := v_totals -> n;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF rd IS NOT NULL AND v_shown AND v_tk IS NULL
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning|ending|closing) balance' THEN
          v_nets := v_nets || jsonb_build_object('row', i, 'account', coalesce(nullif(v_acct, ''), v_above), 'bal', v_bal, 'net',
            CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                       AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '')
                 THEN v_dr - v_cr END, 'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$,
     $a$        IF array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN
          IF v_pend ?$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_shows jsonb := '[]'::jsonb;  -- every opening and closing balance row of a reading, with its cells
  v_nets jsonb := '[]'::jsonb;  -- REL-R1-TCK-001: every row of a balance change or a net movement that prints a figure
$a$,
     $a$  v_shows jsonb := '[]'::jsonb;  -- every opening and closing balance row of a reading, with its cells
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
      RAISE EXCEPTION 'REL-R1-TCK reverse patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_printed_total_read(text);
DROP FUNCTION public.tfai_printed_total_times(text);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 42;
UPDATE public.tfai_instance SET schema_head = 42;
