-- Reverse of rel_r1_lbl.sql: the functions as they were at schema head 43. No row depends on this release.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_printed_total_read(p_text text) RETURNS jsonb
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

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_ledger_csv_layout(uuid, text, text, jsonb, text, boolean)', $a$      ELSIF v_filled = 1 AND public.tfai_ledger_label(array_to_string(v_f, ' '))  -- REL-R1-CLR-010
$a$,
     $a$      ELSIF v_filled = 1 AND array_to_string(v_f, ' ')
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  i := coalesce(public.tfai_printed_total_place(v_rows, v_totals, rd -> 'pages'), public.tfai_printed_total_doubt(v_rows, v_totals, '[]'));$a$,
     $a$  i := public.tfai_printed_total_doubt(v_rows, v_totals, '[]');$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_totals := v_totals || jsonb_build_object('row', i, 'dir', v_claim -> 'dir', 'no', v_claim -> 'no', 'last', v_claim -> 'last', 'kind',$a$,
     $a$      v_totals := v_totals || jsonb_build_object('row', i, 'kind',$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$cardinality(v_head) END), NULL, NULL, '[]');
      k := CASE WHEN v_claim ->> 'pop' <> 'ACCOUNTS' OR v_claim ->> 'cur' <> lower(v_cur) THEN 'OTHER' ELSE v_claim ->> 'kind' END;  -- REL-R1-LBL-001
$a$,
     $a$cardinality(v_head) END), NULL, NULL, '[]') ->> 'kind';
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_claim := public.tfai_printed_total_claim($a$,
     $a$      k := public.tfai_printed_total_claim($a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
  v_claim jsonb;
$a$,
     $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_move := public.tfai_printed_total_place(rows, v_totals, rd -> 'pages');  -- REL-R1-CLR-005
      IF v_move IS NOT NULL THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
      END IF;
      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_totals) t WHERE NOT t ? 'of') THEN
$a$,
     $a$      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_totals) t WHERE NOT t ? 'of') THEN
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        FROM (SELECT t.x, t.o, CASE WHEN l.c ->> 'pop' NOT IN ('ACCOUNTS', CASE v_kind WHEN 'AR_AGING' THEN 'CUSTOMERS' ELSE 'SUPPLIERS' END)
                                      OR l.c ->> 'cur' <> lower(v_cur)
                                    THEN '{"kind": "OTHER"}' ELSE l.c END AS c  -- REL-R1-LBL-001
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o),
                     LATERAL (SELECT public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c) l) q;
$a$,
     $a$        FROM (SELECT t.x, t.o, public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- REL-R1-LBL-002: every other figure that an undated row of a reading prints
    v_move := public.tfai_ledger_figure_doubt(to_jsonb(v_prints), rows, v_opens, v_ends, v_sides, v_cols ? 'amount',
                                              (col ->> lower(btrim(v_cols ->> 'account')))::int, v_index, rd -> 'pages');
    IF v_move IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
    END IF;
    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL$a$,
     $a$    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'of'], coalesce(to_jsonb(v_acct), 'null'::jsonb));
      i := v_print[(v_t ->> 'row')::int];
      v_prints[i] := v_prints[i] || jsonb_build_object('kind', v_totals -> n -> 'kind', 'of', v_acct);
    END LOOP;
    -- REL-R1-CLR-003: the net movement of an account may stand on one side: below, by tfai_ledger_figure_doubt
    v_totals := (SELECT coalesce(jsonb_agg(q.x ORDER BY q.o), '[]') FROM jsonb_array_elements(v_totals) WITH ORDINALITY q(x, o)
                  WHERE NOT ((q.x ->> 'net')::boolean AND q.x ->> 'of' IS NOT NULL));
$a$,
     $a$      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'of'], coalesce(to_jsonb(v_acct), 'null'::jsonb));
    END LOOP;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_first := v_prints[v_print[(v_t ->> 'row')::int]] -> 'claim';
$a$,
     $a$      v_first := public.tfai_printed_total_claim(v_t -> 'cells', (col ->> lower(btrim(v_cols ->> 'account')))::int,
                                                 v_t ->> 'account', v_index);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    -- what every total row says, and whether it stands where it says (REL-R1-CLR-002, -005). A balance change and a net
    -- movement (REL-R1-TCK-001) are compared below, by tfai_ledger_figure_doubt
    FOR n IN 1 .. cardinality(v_prints) LOOP
      CONTINUE WHEN NOT (v_prints[n] ->> 'total')::boolean OR v_prints[n] ->> 'what' = 'OPEN';
      v_first := public.tfai_printed_total_claim(v_prints[n] -> 'cells', (col ->> lower(btrim(v_cols ->> 'account')))::int,
                                                 v_prints[n] ->> 'account', v_index);
      IF v_first ->> 'pop' <> 'ACCOUNTS' OR v_first ->> 'cur' <> lower(v_cur) THEN v_first := '{"kind": "OTHER"}'; END IF;  -- REL-R1-LBL-001
      v_prints[n] := v_prints[n] || jsonb_build_object('claim', v_first);
    END LOOP;
    v_move := public.tfai_printed_total_place(rows, (
      SELECT jsonb_agg((x -> 'claim') || jsonb_build_object('row', x -> 'row', 'account',
                         CASE WHEN x ->> 'account' = ANY (v_accts) AND x -> 'f' = 'null' THEN x -> 'account' END))
        FROM unnest(v_prints) x WHERE x ? 'claim'), rd -> 'pages');
    IF v_move IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
    END IF;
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
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF rd IS NOT NULL AND v_shown THEN
          v_print[i] := cardinality(v_prints) + 1;
          v_prints[v_print[i]] := jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above, 'bal', v_bal,
            'what', coalesce(v_says[1], CASE WHEN v_tk IS NOT NULL THEN 'TOTAL' ELSE 'NET' END), 'says', to_jsonb(v_says), 'total', v_tk IS NOT NULL,
            'f', CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                            AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '')
                      THEN jsonb_build_array(v_dr, v_cr) END,
            'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
$a$,
     $a$        IF rd IS NOT NULL AND v_shown AND v_tk IS NULL
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning|ending|closing) balance' THEN
          v_nets := v_nets || jsonb_build_object('row', i, 'account', coalesce(nullif(v_acct, ''), v_above), 'bal', v_bal, 'net',
            CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                       AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '')
                 THEN v_dr - v_cr END, 'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_totals := v_totals || jsonb_build_object('row', i, 'net', 'NET' = ANY (v_says), 'account', coalesce(v_acct, ''), 'above', v_above,
$a$,
     $a$          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$ THEN v_tk := 'PLAIN'; END IF;
        -- REL-R1-CLR-003; the name of the row's account, in its column beside a label or in the label, says nothing (REL-R1-FIN-003)
        v_says := public.tfai_ledger_row_says(ARRAY(
          SELECT CASE WHEN q.o = (col ->> lower(btrim(v_cols ->> 'account')))::int AND EXISTS (
                             SELECT 1 FROM unnest(v_f) WITH ORDINALITY s(x, o)
                              WHERE s.o <> q.o AND s.x ~* '(starting|opening|beginning|ending|closing) balance|balance change|net movement|\mtotals?\M') THEN ''
                      WHEN v_above ~* 'balance change|(net|period) (change|movement|activity)|\m(movements?|activity)\M' THEN replace(q.x, v_above, ' ')
                      ELSE q.x END
            FROM unnest(v_f) WITH ORDINALITY q(x, o) ORDER BY q.o), v_tk IS NOT NULL);
$a$,
     $a$ THEN v_tk := 'PLAIN'; END IF;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_date IS NULL THEN
        IF array_to_string(v_f, ' ') ~* 'opening balance equity|difference between|(net|period) change' THEN  -- REL-R1-CLR-010, -011, REL-R1-SNT-012
          v_f := ARRAY(SELECT public.tfai_ledger_label(q.x) FROM unnest(v_f) WITH ORDINALITY q(x, o) ORDER BY q.o);
        END IF;
        -- an undated row$a$,
     $a$      IF v_date IS NULL THEN
        -- an undated row$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_prints jsonb[] := '{}';  -- REL-R1-LBL-002: every undated row of a reading that prints a figure
  v_print int[] := '{}';  -- its row -> its place in v_prints
  v_says text[];
$a$,
     $a$  v_nets jsonb := '[]'::jsonb;  -- REL-R1-TCK-001: every row of a balance change or a net movement that prints a figure
$a$],
    ['public.tfai_printed_total_doubt(jsonb, jsonb, jsonb)', $a$jsonb_array_elements('[[]]'::jsonb || CASE WHEN (t ->> 'net')::boolean THEN '[]' ELSE p_first END) f  -- REL-R1-CLR-003$a$,
     $a$jsonb_array_elements('[[]]'::jsonb || p_first) f$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$WHEN v_sub AND NOT v_total THEN 'SUBTOTAL' ELSE 'PLAIN' END, 'account', v_set[1],
                                               'cur', CASE WHEN v_set IS NULL THEN v_times[3] END));$a$,
     $a$WHEN v_sub AND NOT v_total THEN 'SUBTOTAL' ELSE 'PLAIN' END, 'account', v_set[1]));$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$ELSE jsonb_strip_nulls(jsonb_build_object('kind', v_scope, 'no', v_page, 'cur', v_times[3])) || v_say END;$a$,
     $a$ELSE jsonb_build_object('kind', v_scope) END;$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$    IF EXISTS (SELECT 1 FROM jsonb_each_text(v_say) e WHERE e.value <> v_read ->> e.key) THEN RETURN c_other; END IF;
    v_say := v_say || (v_read - ARRAY['total', 'scope', 'page', 'own', 'name']);
    v_scope := coalesce(v_scope, v_read ->> 'scope');
$a$,
     $a$    v_scope := coalesce(v_scope, v_read ->> 'scope');
$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$  v_scope text;
  v_say jsonb := '{}';  -- REL-R1-LBL-001: dir, span and pop, as tfai_printed_total_read says them
$a$,
     $a$  v_scope text;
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
      RAISE EXCEPTION 'REL-R1-LBL reverse patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

DROP FUNCTION public.tfai_ledger_figure_doubt(jsonb, jsonb, jsonb, jsonb, jsonb, boolean, int, jsonb, jsonb),
  public.tfai_printed_total_place(jsonb, jsonb, jsonb), public.tfai_ledger_row_says(text[], boolean), public.tfai_ledger_label(text),
  public.tfai_printed_total_spans(text);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 43;
UPDATE public.tfai_instance SET schema_head = 43;
