-- Correction of the release check TFAI-RR-REL-R1-011 (2026-12-23, REL-R1-LBL-001 and -002; FSD 1.0 Part B FU-3, FU-17, FU-18;
-- INT-015, CORE-007, LED-010, NFR-021; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-LBL-001   the words of a scope were read and then only the scope was kept: "Total carried forward brought forward" or
--                    "Year to date total" beside "Period to date total" passed. Now a cell also says its direction (IN: brought
--                    forward, OUT: carried forward), its span (YEAR, PERIOD) and whose totals it adds up (ACCOUNTS, CUSTOMERS,
--                    SUPPLIERS). Two that differ, in one cell or in two, a word said twice, and customers or suppliers in a
--                    report that is not theirs refuse the row; "Grand total all accounts" stays what it is. A total brought
--                    forward stands above the rows of its page, one carried forward not in the midst of them.
--   REL-R1-LBL-002   a balance change with 30.00 in debit and 15.00 in credit passed for entries of 20.00 and 5.00, because only
--                    the difference was compared. The builder looked for every printed figure of an undated row that is compared
--                    with nothing, and found more: the balance column of a total row, debit and credit beside an opening or a
--                    closing balance, and any figure in an opening or closing row without an account. Now
--                    tfai_ledger_figure_doubt compares each of them, or the row is refused.
--
-- No table, column, role or tool parameter changes. Schema head 44. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- one cell of a total row, as in rel_r1_tck.sql, and what it says beside its scope: {dir, span, pop}
CREATE OR REPLACE FUNCTION public.tfai_printed_total_read(p_text text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  -- the words that say nothing of whose total it is; a name of these only is one when the word total stands beside it
  c_neutral text := '^([0-9]+|(jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)|january|february|march|april|may|june|july|august|september|october|november|december|entry|entries|items?|lines?|rows?|records?|counts?|numbers?|no|to|date|as|at|by|from)$';
  l text := ' ' || btrim(regexp_replace(lower(p_text), '[[:space:][:punct:]]+', ' ', 'g')) || ' ';
  v_page text;
  v_marks text[];
  v_say jsonb;
  v_tags text[];
  v_left text[];
  v_right text[];
  v_name text[];
  v_total text;
BEGIN
  -- no mark below can stand in the text: its punctuation is gone
  l := regexp_replace(regexp_replace(l, '\msub ?totals?\M', '#S', 'g'), '\mtotals?\M', '#T', 'g');
  -- REL-R1-LBL-001: I brought forward, O carried forward, Y the year to date, D the period to date, U to date, R running; G the
  -- report, 1 to 3 whose totals it adds up, L all its parts. A word said twice is not understood
  IF EXISTS (SELECT 1 FROM regexp_matches(l, '\m(grand|overall|final|report|ledger|running|cumulative)\M', 'g') m
              GROUP BY m[1] HAVING count(*) > 1) THEN
    RETURN NULL;
  END IF;
  l := regexp_replace(l, '\m((carried|brought)( (forward|fwd|down))?|[cb] (f|fwd)) from (the )?(previous|prior|last) page\M', '#I', 'g');
  l := regexp_replace(l, '\m(carried( (forward|fwd|down))?|c (f|fwd))( to (the )?next page)?\M', '#O', 'g');
  l := regexp_replace(l, '\m(brought( (forward|fwd|down))?|b (f|fwd))\M', '#I', 'g');
  l := regexp_replace(regexp_replace(l, '\m(year to date|ytd)\M', '#Y', 'g'), '\mperiod to date\M', '#D', 'g');
  l := regexp_replace(regexp_replace(l, '\mto date\M', '#U', 'g'), '\m(running|cumulative)\M', '#R', 'g');
  l := regexp_replace(l, '\m(((whole|entire|full) )?(general )?(report|ledger)|grand|overall|final)\M', '#G', 'g');
  l := regexp_replace(regexp_replace(l, '\mall accounts\M', '#1', 'g'), '\mall customers\M', '#2', 'g');
  l := regexp_replace(regexp_replace(l, '\mall (suppliers|vendors)\M', '#3', 'g'), '\mall (pages|sections|groups)\M', '#L', 'g');
  v_page := substring(l FROM '\mpage(?: (?:no|number))? ([0-9]+)\M');
  l := regexp_replace(l, '\mpage( (no|number))?( [0-9]+( of [0-9]+)?)?\M', '#P', 'g');
  l := regexp_replace(l, '\m(section|group|category|class|type)\M', '#C', 'g');
  l := regexp_replace(regexp_replace(l, '\m(this|the) (account|acct)\M', '#A', 'g'), '\m(account|acct) #([ST])', '#A #\2', 'g');
  IF l ~ '#[ST].*#[ST]' OR l ~ '#P.*#P' OR l ~ '#C.*#C'
     OR l ~ '\m(pages|sections|groups|categories|classes|types|reports|ledgers|previous|prior|next|last|not|excl|excluding|exclusive|except|excepting|without|less|minus|plus|before|after|incl|including|partial|part)\M' THEN
    RETURN NULL;
  END IF;
  v_marks := ARRAY(SELECT m[1] FROM regexp_matches(l, '#([A-Z0-9])', 'g') m);
  IF EXISTS (SELECT 1 FROM unnest(ARRAY['I|O', 'Y|D|U', 'R', '1|2|3', 'L', 'A']) g
              WHERE (SELECT count(*) FROM unnest(v_marks) k WHERE k ~ ('^(' || g || ')$')) > 1) THEN
    RETURN NULL;
  END IF;
  v_say := jsonb_strip_nulls(jsonb_build_object(
    'dir', CASE WHEN 'I' = ANY (v_marks) THEN 'IN' WHEN 'O' = ANY (v_marks) THEN 'OUT' END,
    'span', CASE WHEN 'Y' = ANY (v_marks) THEN 'YEAR' WHEN 'D' = ANY (v_marks) THEN 'PERIOD' END,
    'pop', CASE WHEN '1' = ANY (v_marks) THEN 'ACCOUNTS' WHEN '2' = ANY (v_marks) THEN 'CUSTOMERS' WHEN '3' = ANY (v_marks) THEN 'SUPPLIERS' END));
  l := regexp_replace(regexp_replace(l, '#[IOYDU]', '#R', 'g'), '#[123L]', '#G', 'g');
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
  RETURN v_say || jsonb_strip_nulls(jsonb_build_object('total', v_total, 'page', v_page, 'own', CASE WHEN v_tags = ARRAY['A'] THEN true END,
    'scope', CASE v_tags[1] WHEN 'R' THEN 'RUNNING' WHEN 'G' THEN 'GRAND' WHEN 'P' THEN 'PAGE' WHEN 'C' THEN 'SECTION' END,
    'name', CASE WHEN v_name <> '{}' THEN array_to_string(v_name, ' ') END));
END
$fn$;

-- the first undated row of a general ledger's reading with a printed figure that is not that of the entries, NULL: none.
-- p_prints: {row, what: OPEN, CLOSE, NET or TOTAL, total: it has the word total, account: its cell, above: the account above it,
-- bal: the balance column, f: [debit, credit], NULL: none printed, cells, kind and of: as tfai_printed_total_claim read it}.
-- p_net: the report has one amount column instead of debit and credit; p_at: the account's column. The debit and credit of a
-- total row are compared by tfai_printed_total_doubt, everything else here:
--   OPEN, CLOSE   the balance; debit and credit beside it are the entries' (with or without the opening balance) or the balance
--                 itself, on one side. An opening balance names its account; a closing balance without one is that of the account
--                 above it
--   NET           the balance column is the closing less the opening balance; debit and credit are each those of the entries, or
--                 one of them is the difference and the other is zero or blank
--   TOTAL         the balance column is the closing balance or the movement of its account, the movement in its own row, or for the
--                 whole report the movement or the closing balances, debit less credit, of all rows
CREATE FUNCTION public.tfai_ledger_figure_doubt(p_prints jsonb, p_rows jsonb, p_opens jsonb, p_ends jsonb, p_sides jsonb,
                                                p_net boolean, p_at int, p_index jsonb) RETURNS int
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_sums jsonb := (SELECT coalesce(jsonb_object_agg(q.a, jsonb_build_array(q.dr, q.cr)), '{}') FROM (
    SELECT y ->> 'account' AS a, sum((y ->> 'dr')::bigint) AS dr, sum((y ->> 'cr')::bigint) AS cr FROM jsonb_array_elements(p_rows) y GROUP BY 1) q);
  v_all bigint := (  -- every closing balance, debit less credit; NULL: the side of one is not known
    SELECT CASE WHEN bool_and(coalesce(e.value = '0' OR e.value IS NOT NULL AND p_sides ? e.key, false)) THEN
      sum(CASE p_sides ->> e.key WHEN 'CREDIT' THEN -e.value::bigint ELSE e.value::bigint END) END FROM jsonb_each_text(p_ends) e);
  v_last int := (SELECT max((y ->> 'row')::int) FROM jsonb_array_elements(p_rows) y);
  x jsonb;
  v_row int;
  v_claim jsonb;
  v_kind text;
  a text;
  v_bal bigint;
  v_dr bigint;
  v_cr bigint;
  v_flow bigint;
  v_open bigint;
  v_close bigint;
  v_side int;  -- 1: a debit balance is shown without a sign, -1: a credit balance is; NULL: not known
  v_d bigint;
  v_c bigint;
  v_net bigint;
  v_shown boolean;
  v_ok boolean;
BEGIN
  FOR x IN SELECT q.x FROM jsonb_array_elements(p_prints) q(x) ORDER BY (q.x ->> 'row')::int LOOP
    v_row := (x ->> 'row')::int;
    v_bal := (x ->> 'bal')::bigint;
    v_dr := (x -> 'f' ->> 0)::bigint;
    v_cr := (x -> 'f' ->> 1)::bigint;
    v_flow := v_dr - v_cr;
    a := nullif(x ->> 'account', '');
    v_kind := NULL;
    IF x ->> 'what' = 'TOTAL' OR x ->> 'what' = 'CLOSE' AND a IS NULL AND (x ->> 'total')::boolean THEN
      IF x ? 'kind' THEN  -- its debit and credit are compared already
        CONTINUE WHEN v_bal IS NULL;
        v_kind := x ->> 'kind';
        a := x ->> 'of';
      ELSE
        IF v_flow <> v_bal THEN RETURN v_row; END IF;
        v_bal := coalesce(v_bal, v_flow);
        v_flow := NULL;
        v_claim := public.tfai_printed_total_claim(x -> 'cells', p_at, x ->> 'account', p_index);
        v_kind := v_claim ->> 'kind';
        IF v_kind = 'OTHER' OR v_claim ->> 'pop' <> 'ACCOUNTS' THEN RETURN v_row; END IF;
        a := v_claim ->> 'account';
      END IF;
    ELSIF a IS NULL AND x ->> 'what' <> 'OPEN' THEN
      a := x ->> 'above';
    END IF;
    IF v_kind IS NOT NULL AND a IS NULL AND NOT x ? 'kind'
       AND (v_kind IN ('PLAIN', 'SUBTOTAL', 'OWN') OR v_kind = 'NAMED' AND coalesce(v_claim -> 'names' ? (x ->> 'above'), false)) THEN
      a := x ->> 'above';  -- the account above it, when it is that one's
      v_ok := true;
    ELSE
      v_ok := false;  -- used below: an account that is only tried
    END IF;
    IF a IS NULL AND v_kind IS NULL OR a IS NOT NULL AND NOT (p_opens ? a OR p_ends ? a OR v_sums ? a) THEN RETURN v_row; END IF;
    v_open := (p_opens ->> a)::bigint;
    v_close := (p_ends ->> a)::bigint;
    v_side := CASE p_sides ->> a WHEN 'DEBIT' THEN 1 WHEN 'CREDIT' THEN -1 END;
    v_d := coalesce((v_sums -> a ->> 0)::bigint, 0);
    v_c := coalesce((v_sums -> a ->> 1)::bigint, 0);
    IF v_kind IS NOT NULL THEN
      IF a IS NOT NULL AND (v_bal = v_close OR v_bal = v_side * (v_d - v_c) OR v_bal = v_side * v_flow
                            OR v_side IS NULL AND (v_bal = v_d - v_c OR abs(v_bal) = abs(v_flow))) THEN
        CONTINUE;
      END IF;
      IF a IS NOT NULL AND NOT v_ok OR v_kind = 'OWN' THEN RETURN v_row; END IF;
      SELECT coalesce(sum((y ->> 'dr')::bigint - (y ->> 'cr')::bigint), 0) INTO v_net
        FROM jsonb_array_elements(p_rows) y WHERE (y ->> 'row')::int < v_row;
      CONTINUE WHEN v_bal = v_flow;
      CONTINUE WHEN v_kind IN ('GRAND', 'RUNNING', 'PLAIN') AND (v_bal = v_net AND (v_kind = 'RUNNING' OR v_last < v_row)
                                                                 OR v_bal = v_all AND v_last < v_row);
      RETURN v_row;
    END IF;
    CONTINUE WHEN v_open IS NULL AND a IS NOT NULL OR v_close IS NULL;  -- an account without both is refused as such
    -- the balance itself, printed as a debit or a credit
    v_net := CASE x ->> 'what' WHEN 'OPEN' THEN v_open ELSE v_close END;
    v_shown := (v_dr = 0 OR v_cr = 0) AND (v_flow = v_side * v_net OR v_side IS NULL AND abs(v_flow) = abs(v_net) OR p_net AND v_flow = v_net);
    v_ok := CASE x ->> 'what'
      WHEN 'OPEN' THEN v_dr IS NULL OR v_shown OR v_dr = 0 AND v_cr = 0 OR v_bal IS NULL AND (v_dr = 0 OR v_cr = 0)
      WHEN 'CLOSE' THEN coalesce(v_bal = v_close, true) AND (
        v_dr IS NULL OR v_shown OR x ? 'kind'
        OR p_net AND v_flow IN (v_d - v_c, v_d - v_c + v_side * v_open)
        OR NOT p_net AND (v_dr = v_d AND v_cr = v_c
                          OR v_dr = v_d + greatest(v_side * v_open, 0) AND v_cr = v_c + greatest(-v_side * v_open, 0)))
      ELSE coalesce(v_bal = v_close - v_open, true)
        AND coalesce(v_dr = v_d AND v_cr = v_c OR (v_dr = 0 OR v_cr = 0) AND v_flow = v_d - v_c, true)
        AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(x -> 'cells') WITH ORDINALITY c(t, o),
                                      regexp_replace(c.t, '(balance change|net movement)s?', ' ', 'gi') s
                         WHERE c.o IS DISTINCT FROM p_at AND public.tfai_printed_total_read(s) - 'own' IS DISTINCT FROM '{}'::jsonb
                           AND a <> ALL (public.tfai_printed_total_accounts(s, p_index))) END;
    IF v_ok IS NOT TRUE THEN RETURN v_row; END IF;
  END LOOP;
  RETURN NULL;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_ledger_figure_doubt(jsonb, jsonb, jsonb, jsonb, jsonb, boolean, int, jsonb) FROM PUBLIC;

-- all patches of one function together: between two of them it would name variables it does not have
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$  v_scope text;
$a$,
     $a$  v_scope text;
  v_say jsonb := '{}';  -- REL-R1-LBL-001: dir, span and pop, as tfai_printed_total_read says them
$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$    v_scope := coalesce(v_scope, v_read ->> 'scope');
$a$,
     $a$    IF EXISTS (SELECT 1 FROM jsonb_each_text(v_say) e WHERE e.value <> v_read ->> e.key) THEN RETURN c_other; END IF;
    v_say := v_say || (v_read - ARRAY['total', 'scope', 'page', 'own', 'name']);
    v_scope := coalesce(v_scope, v_read ->> 'scope');
$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$ELSE jsonb_build_object('kind', v_scope) END;$a$,
     $a$ELSE jsonb_build_object('kind', v_scope) || v_say END;$a$],
    ['public.tfai_printed_total_doubt(jsonb, jsonb, jsonb)', $a$      v_ok := v_whole;
$a$,
     $a$      -- REL-R1-LBL-001: what is brought forward stands above the rows of its page
      v_ok := v_whole AND NOT (t ->> 'dir' = 'IN' AND t ->> 'page' IS NOT NULL AND v_n > 0) IS TRUE;
$a$],
    ['public.tfai_printed_total_doubt(jsonb, jsonb, jsonb)', $a$    IF v_at < v_len AND (t ->> 'kind' = 'GRAND'
$a$,
     $a$    IF v_at < v_len AND (t ->> 'kind' = 'GRAND' OR t ->> 'dir' = 'OUT' AND v_n > 0 AND p_rows -> v_at ->> 'page' = t ->> 'page'
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_nets jsonb := '[]'::jsonb;  -- REL-R1-TCK-001: every row of a balance change or a net movement that prints a figure
$a$,
     $a$  v_prints jsonb := '[]'::jsonb;  -- REL-R1-LBL-002: every undated row of a reading that prints a figure
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        IF rd IS NOT NULL AND v_shown AND v_tk IS NULL
           AND array_to_string(v_f, ' ') !~* '(starting|opening|beginning|ending|closing) balance' THEN
          v_nets := v_nets || jsonb_build_object('row', i, 'account', coalesce(nullif(v_acct, ''), v_above), 'bal', v_bal, 'net',
            CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                       AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '')
                 THEN v_dr - v_cr END, 'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
$a$,
     $a$        IF rd IS NOT NULL AND v_shown THEN
          v_prints := v_prints || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above, 'bal', v_bal,
            'what', CASE WHEN array_to_string(v_f, ' ') ~* '(starting|opening|beginning) balance' THEN 'OPEN'
                         WHEN array_to_string(v_f, ' ') ~* '(ending|closing) balance' THEN 'CLOSE'
                         WHEN v_tk IS NOT NULL THEN 'TOTAL' ELSE 'NET' END, 'total', v_tk IS NOT NULL,
            'f', CASE WHEN EXISTS (SELECT 1 FROM jsonb_each_text(v_cols) e WHERE e.key IN ('debit', 'credit', 'amount')
                                                                            AND btrim(v_f[(col ->> lower(btrim(e.value)))::int]) <> '')
                      THEN jsonb_build_array(v_dr, v_cr) END,
            'cells', public.tfai_printed_total_cells(v_f, v_marks, cardinality(v_head)));
        END IF;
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
$a$,
     $a$    -- a balance change and a net movement (REL-R1-TCK-001) are compared below, by tfai_ledger_figure_doubt
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_tk := v_first ->> 'kind';
$a$,
     $a$      IF v_first ->> 'pop' <> 'ACCOUNTS' THEN v_first := '{"kind": "OTHER"}'; END IF;  -- REL-R1-LBL-001
      v_tk := v_first ->> 'kind';
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'kind'], to_jsonb(v_tk));
$a$,
     $a$      v_totals := jsonb_set(v_totals, ARRAY[n::text], v_totals -> n || jsonb_strip_nulls(jsonb_build_object('kind', v_tk, 'dir', v_first -> 'dir')));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL$a$,
     $a$    -- REL-R1-LBL-002: every other figure that an undated row of a reading prints
    v_move := public.tfai_ledger_figure_doubt((
        SELECT jsonb_agg(p.x || coalesce((SELECT jsonb_build_object('kind', t -> 'kind', 'of', t -> 'of') FROM jsonb_array_elements(v_totals) t
                                           WHERE t -> 'row' = p.x -> 'row'), '{}')) FROM jsonb_array_elements(v_prints) p(x)),
      rows, v_opens, v_ends, v_sides, v_cols ? 'amount', (col ->> lower(btrim(v_cols ->> 'account')))::int, v_index);
    IF v_move IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
    END IF;
    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        FROM (SELECT t.x, t.o, public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$,
     $a$        FROM (SELECT t.x, t.o, CASE WHEN l.c ->> 'pop' NOT IN ('ACCOUNTS', CASE v_kind WHEN 'AR_AGING' THEN 'CUSTOMERS' ELSE 'SUPPLIERS' END)
                                    THEN '{"kind": "OTHER"}' ELSE l.c END AS c  -- REL-R1-LBL-001
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o),
                     LATERAL (SELECT public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c) l) q;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
$a$,
     $a$  v_tk text;  -- REL-R1-FCK-001: what a total row says it is the total of
  v_claim jsonb;
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      k := public.tfai_printed_total_claim($a$,
     $a$      v_claim := public.tfai_printed_total_claim($a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$cardinality(v_head) END), NULL, NULL, '[]') ->> 'kind';
$a$,
     $a$cardinality(v_head) END), NULL, NULL, '[]');
      k := CASE WHEN v_claim ->> 'pop' <> 'ACCOUNTS' THEN 'OTHER' ELSE v_claim ->> 'kind' END;  -- REL-R1-LBL-001
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_totals := v_totals || jsonb_build_object('row', i, 'kind',$a$,
     $a$      v_totals := v_totals || jsonb_build_object('row', i, 'dir', v_claim -> 'dir', 'kind',$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1-LBL patch of %: the anchor is not found exactly once: %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 44;
UPDATE public.tfai_instance SET schema_head = 44;
