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
-- Corrected again before it was merged, after the review TFAI-RR-REL-R1-012 (REL-R1-CLR-001 to -012, build note section 16):
--
--   REL-R1-CLR-001   the label of an opening or closing balance's row is read like that of a total.
--   REL-R1-CLR-002,  a total stands where it says, whatever it prints (tfai_printed_total_place): brought forward above the
--   -005             entries of its page, carried forward below them, and the page numbers of the totals run with the pages.
--   REL-R1-CLR-003   "balance change", "net movement" and "closing balance" say which figure it is, also with the word total.
--   REL-R1-CLR-004,  two currencies, two spans of time, page 3 of 2, more spellings, a currency that is not the report's, and
--   -006             labels that are cut off ("Total to", "Total all").
--   REL-R1-CLR-009   right reports: a ledger without entries, an account's balance carried over a page break, a page total that
--   to -011          prints a balance only, the account "Opening Balance Equity", the caption of a balance change.
--   REL-R1-CLR-012   each label is read once.
--
-- and after the review TFAI-RR-REL-R1-013 (REL-R1-SNT-001 to -012, build note section 17):
--
--   REL-R1-SNT-001   a row that says both closing balance and net movement: its debit and credit are the movement.
--   REL-R1-SNT-002   two currencies, spans or pages in the label of an opening or closing balance without the word total.
--   REL-R1-SNT-003   right labels and reports that were refused: "the three month period", "all transactions", "totals and ending
--   to -009, -012    balance", the total of a report of one account in credit, an account's balance carried over a page break without
--                    its name, "current period change".
--
-- and after the review TFAI-RR-REL-R1-014 (REL-R1-FIN-001 to -009, build note section 18):
--
--   REL-R1-FIN-001   a running total without an account, below the last row of the account above it, is the report's.
--   REL-R1-FIN-002   "net change" and "period change" are a balance change only when the cell says nothing else, and the name of
--   to -004          the row's account says nothing of its figures: the section "4900 Net change in fair value" lost its heading.
--
-- No table, column, role or tool parameter changes. Schema head 44. Reversible at any time.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the spans of time that a label names, each once: YEAR, QUARTER, MONTH, WEEK, PERIOD (REL-R1-CLR-004). "The three month period" is
-- one, and "period 3", "year 2026" or "month end" is a name, not a span (REL-R1-SNT-003). p_text: lower case, without punctuation
CREATE FUNCTION public.tfai_printed_total_spans(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ARRAY(SELECT DISTINCT upper(m[1]) FROM regexp_matches(regexp_replace(regexp_replace(replace(replace(p_text, '#Y', 'year'), '#D', 'period'),
    '\m(year|quarter|month|week)s? (period)\M|\m(year|quarter|month|week) end\M', '\2', 'g'),
    '(?<!\m(this|the) )(?<!\mcurrent )\m(year [0-9]{4}|(quarter|month|week|period) [0-9]{1,2})\M', ' ', 'g'),
    '\m(year|quarter|month|week|period)\M', 'g') m)
$fn$;
REVOKE ALL ON FUNCTION public.tfai_printed_total_spans(text) FROM PUBLIC;

-- one cell of a total row, as in rel_r1_tck.sql, and what it says beside its scope: {dir, span, pop, last: of so many pages}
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
  v_last text;
  v_say jsonb;
  v_spans text[];
  v_all boolean;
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
  l := regexp_replace(l, '\m((carr(y|ied)|br(ing|ought))( (forward|fwd|down))?|[cb] (f|fwd|d)|[cb]f(wd)?) from (the )?(previous|prior|last) page\M', '#I', 'g');
  l := regexp_replace(l, '\m(carr(y|ied)( (forward|fwd|down))?|c (f|fwd|d)|cf(wd)?)( to (the )?next page)?\M', '#O', 'g');
  l := regexp_replace(l, '\m(br(ing|ought)( (forward|fwd|down))?|b (f|fwd|d)|bf(wd)?)\M', '#I', 'g');
  l := regexp_replace(regexp_replace(l, '\m(year to date|ytd)\M', '#Y', 'g'), '\mperiod to date\M', '#D', 'g');
  l := regexp_replace(regexp_replace(l, '\mto date\M', '#U', 'g'), '\m(running|cumulative)\M', '#R', 'g');
  l := regexp_replace(l, '\m(((whole|entire|full) )?(general )?(report|ledger)|grand|overall|final)\M', '#G', 'g');
  l := regexp_replace(regexp_replace(l, '\mall (of )?(the )?accounts\M', '#1', 'g'), '\mall (of )?(the )?(customers|clients|debtors)\M', '#2', 'g');
  l := regexp_replace(regexp_replace(l, '\mall (of )?(the )?(suppliers|vendors|creditors)\M', '#3', 'g'), '\mall (pages|sections|groups)\M', '#L', 'g');
  v_last := substring(l FROM '\mpage(?: (?:no|number))? [0-9]+ of ([0-9]+)\M');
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
  -- REL-R1-CLR-004, -006: one span of time, one currency, a page that can be, and no word that is left hanging
  v_spans := public.tfai_printed_total_spans(l);
  l := regexp_replace(l, '\m((this|the|current) )?(year|quarter|month|week|period)\M', ' ', 'g');
  v_all := l ~ '\mall( of)?( the)? *(#|$)';  -- REL-R1-SNT-004: "all transactions" is the report
  IF cardinality(v_spans) > 1 OR l ~ '\mcad\M.*\musd\M|\musd\M.*\mcad\M' OR v_page::numeric < 1 OR v_last::numeric < v_page::numeric
     OR l ~ '#[ST]' AND l ~ '\m(to|from|by) *$' THEN
    RETURN NULL;
  END IF;
  v_say := jsonb_strip_nulls(jsonb_build_object(
    'dir', CASE WHEN 'I' = ANY (v_marks) THEN 'IN' WHEN 'O' = ANY (v_marks) THEN 'OUT' END,
    'span', v_spans[1], 'last', v_last,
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
  IF v_all AND v_name = '{}' OR v_name <> '{}' AND v_name <@ ARRAY['forward', 'fwd', 'down'] THEN RETURN NULL; END IF;
  RETURN v_say || jsonb_strip_nulls(jsonb_build_object('total', v_total, 'page', v_page, 'own', CASE WHEN v_tags = ARRAY['A'] THEN true END,
    'scope', CASE v_tags[1] WHEN 'R' THEN 'RUNNING' WHEN 'G' THEN 'GRAND' WHEN 'P' THEN 'PAGE' WHEN 'C' THEN 'SECTION' END,
    'name', CASE WHEN v_name <> '{}' THEN array_to_string(v_name, ' ') END));
END
$fn$;

-- the words of an undated row that say opening or closing balance and do not mean one (REL-R1-CLR-010 and -011): the account
-- "Opening Balance Equity"; and what else a balance change is called (REL-R1-SNT-012): the whole cell, because "Net change in
-- fair value" is the name of an account (REL-R1-FIN-002)
CREATE FUNCTION public.tfai_ledger_label(p_text text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT regexp_replace(regexp_replace(regexp_replace(p_text, '\m(opening) (balance equity)\M', '\1-\2', 'gi'),
    '\m(the )?difference between (the )?(starting|opening|beginning)( balances?)? and (the )?(ending|closing) balances?\M', 'Balance change', 'gi'),
    '^([[:space:][:punct:]]*(totals? )?)(net|(current )?period) change(( (for|in|of|during))?( (the|this))?( current)? (period|month|quarter|year|account|balance))?(?=[[:space:][:punct:]]*$)', '\1Balance change', 'i')
$fn$;
REVOKE ALL ON FUNCTION public.tfai_ledger_label(text) FROM PUBLIC;

-- what the words of an undated row say that its balance is: OPEN, CLOSE or NET (a movement), in this order (REL-R1-CLR-003).
-- p_total: it has the word total, which makes a word of these enough
CREATE FUNCTION public.tfai_ledger_row_says(p_row text[], p_total boolean) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT array_remove(ARRAY[
    CASE WHEN q.line ~* '(starting|opening|beginning) balance' THEN 'OPEN' END,
    CASE WHEN q.line ~* '(ending|closing) balance' OR p_total AND q.cells ~* '\mtotals? (ending|closing)[^a-z0-9;]*(;|$)|\m(ending|closing) totals?\M' THEN 'CLOSE' END,
    CASE WHEN q.line ~* 'balance change|net movement' OR p_total AND q.cells ~*
      '\mnet (change|movement|activity)|\mtotals? (movements?|activity)\M|\m(movements?|activity) totals?\M|\mchange in balance' THEN 'NET' END], NULL)
    FROM (SELECT array_to_string(p_row, ' ') AS line, array_to_string(p_row, ' ; ') AS cells) q
$fn$;
REVOKE ALL ON FUNCTION public.tfai_ledger_row_says(text[], boolean) FROM PUBLIC;

-- the first row that contradicts where a total says that it stands, NULL: none (REL-R1-LBL-001, REL-R1-CLR-002, -005).
-- p_rows: {row, account}, the entries; p_totals: {row, dir, no, last} as tfai_printed_total_claim read them, account: only its
-- entries count; p_pages: the page of every row, NULL: not known. What is brought forward stands above the entries of its page,
-- what is carried forward below them. The page numbers that totals print run with the pages (from any first number)
CREATE FUNCTION public.tfai_printed_total_place(p_rows jsonb, p_totals jsonb, p_pages jsonb) RETURNS int
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t jsonb;
  v_row int;
  v_page text;
  v_below int;
  v_shift bigint;
  v_last text;
BEGIN
  IF p_pages IS NULL OR jsonb_typeof(p_pages) <> 'array' THEN RETURN NULL; END IF;
  FOR t IN SELECT q.x FROM jsonb_array_elements(p_totals) q(x) WHERE q.x ->> 'dir' IS NOT NULL OR q.x ->> 'no' IS NOT NULL ORDER BY (q.x ->> 'row')::int LOOP
    v_row := (t ->> 'row')::int;
    v_page := p_pages ->> (v_row - 1);
    CONTINUE WHEN v_page IS NULL;
    IF t ->> 'no' IS NOT NULL THEN
      IF (t ->> 'no')::numeric - v_page::int <> v_shift OR t ->> 'last' <> v_last THEN RETURN v_row; END IF;
      v_shift := (t ->> 'no')::numeric - v_page::int;
      v_last := coalesce(v_last, t ->> 'last');
    END IF;
    IF t ->> 'dir' = 'IN' AND EXISTS (SELECT 1 FROM jsonb_array_elements(p_rows) y WHERE (y ->> 'row')::int < v_row
         AND p_pages ->> ((y ->> 'row')::int - 1) = v_page AND (t ->> 'account' IS NULL OR y ->> 'account' = t ->> 'account')) THEN
      RETURN v_row;
    ELSIF t ->> 'dir' = 'OUT' THEN
      SELECT min((y ->> 'row')::int) INTO v_below FROM jsonb_array_elements(p_rows) y WHERE (y ->> 'row')::int > v_row
         AND p_pages ->> ((y ->> 'row')::int - 1) = v_page AND (t ->> 'account' IS NULL OR y ->> 'account' = t ->> 'account');
      IF v_below IS NOT NULL THEN RETURN v_below; END IF;
    END IF;
  END LOOP;
  RETURN NULL;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_printed_total_place(jsonb, jsonb, jsonb) FROM PUBLIC;

-- the first undated row of a general ledger's reading with a printed figure that is not that of the entries, NULL: none.
-- p_prints: {row, what: OPEN, CLOSE, NET or TOTAL, says: all of tfai_ledger_row_says, total: it has the word total, account: its
-- cell, above: the account above it, bal: the balance column, f: [debit, credit], null: none printed, cells, claim: of a total row,
-- as tfai_printed_total_claim read it, kind and of: whose total it is, when its debit and credit are compared by
-- tfai_printed_total_doubt}. p_net: the report has one amount column instead of debit and credit; p_at: the account's column.
--   OPEN, CLOSE   the balance; debit and credit beside it are the entries' (with or without the opening balance) or the balance
--                 itself, on one side. An opening balance names its account; a closing balance without one is that of the account
--                 above it, and with the word total also the closing balances, debit less credit, of all accounts. The rest of the
--                 label agrees: no other total, not brought forward to a closing or carried forward from an opening balance, no
--                 two currencies, spans of time or pages (REL-R1-SNT-002). Beside a movement in the same label, debit and credit are
--                 the movement (REL-R1-SNT-001); "totals and ending balance" says that they are the entries'
--   NET           the balance column is the closing less the opening balance; debit and credit are each those of the entries, or
--                 one of them is the difference and the other is zero or blank. With the word total also that of all entries
--   TOTAL         the balance column is the closing balance or the movement of its account, the movement in its own row, for a page
--                 that of its entries, or for the whole report the movement or the closing balances of all rows. A running total in
--                 the row of an account is that account's balance so far
CREATE FUNCTION public.tfai_ledger_figure_doubt(p_prints jsonb, p_rows jsonb, p_opens jsonb, p_ends jsonb, p_sides jsonb,
                                                p_net boolean, p_at int, p_index jsonb, p_pages jsonb) RETURNS int
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c_says text := '\m((sub ?)?totals?|carr(y|ied)|br(ing|ought)|[cb] (f|fwd|d)|[cb]f(wd)?|to date|ytd|running|cumulative|grand|overall|all (accounts|customers|clients|debtors|suppliers|vendors|creditors|pages|sections|groups))\M';
  v_sums jsonb := (SELECT coalesce(jsonb_object_agg(q.a, jsonb_build_array(q.dr, q.cr)), '{}') FROM (
    SELECT y ->> 'account' AS a, sum((y ->> 'dr')::bigint) AS dr, sum((y ->> 'cr')::bigint) AS cr FROM jsonb_array_elements(p_rows) y GROUP BY 1) q);
  v_all bigint[] := ARRAY[0];  -- what every closing balance, debit less credit, can add up to: the side of one without entries is not known
  v_last int := (SELECT coalesce(max((y ->> 'row')::int), 0) FROM jsonb_array_elements(p_rows) y);
  x jsonb;
  v_each record;
  v_row int;
  v_what text;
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
  v_try boolean;  -- an account that is only tried: the one above
  v_shown boolean;
  v_move boolean;
  v_ok boolean;
  l text;
BEGIN
  FOR v_each IN SELECT e.value::bigint AS v, CASE p_sides ->> e.key WHEN 'DEBIT' THEN '{1}' WHEN 'CREDIT' THEN '{-1}' ELSE '{1,-1}' END::int[] AS s
                  FROM jsonb_each_text(p_ends) e WHERE e.value IS DISTINCT FROM '0' LOOP
    v_all := ARRAY(SELECT DISTINCT q.t + v_each.v * k.s FROM unnest(v_all) q(t), unnest(v_each.s) k(s));
    IF cardinality(v_all) > 256 OR v_each.v IS NULL THEN v_all := '{}'; END IF;  -- too many to say anything
  END LOOP;
  IF (SELECT count(*) FROM jsonb_object_keys(p_opens || p_ends || v_sums)) = 1 THEN  -- REL-R1-SNT-008: the report of one account
    v_all := v_all || ARRAY(SELECT e.value::bigint FROM jsonb_each_text(p_ends) e WHERE e.value IS NOT NULL);
  END IF;
  FOR x IN SELECT q.x FROM jsonb_array_elements(p_prints) q(x) ORDER BY (q.x ->> 'row')::int LOOP
    v_row := (x ->> 'row')::int;
    v_what := x ->> 'what';
    v_bal := (x ->> 'bal')::bigint;
    v_dr := (x -> 'f' ->> 0)::bigint;
    v_cr := (x -> 'f' ->> 1)::bigint;
    v_flow := v_dr - v_cr;
    a := nullif(x ->> 'account', '');
    v_claim := x -> 'claim';
    v_kind := NULL;
    v_try := false;
    -- two of the three words: only movements beside the closing balance, each in its own columns
    IF jsonb_array_length(x -> 'says') > 1 AND NOT (x -> 'says' = '["CLOSE", "NET"]' AND v_dr IS NOT NULL AND v_bal IS NOT NULL) THEN RETURN v_row; END IF;
    IF v_what IN ('OPEN', 'CLOSE') THEN  -- REL-R1-SNT-002; "period 3 of the year 2026" and "the three month period" are one span each
      l := (SELECT string_agg(regexp_replace(lower(c.t), '[[:space:][:punct:]]+', ' ', 'g'), ' ; ' ORDER BY c.o)
              FROM jsonb_array_elements_text(x -> 'cells') WITH ORDINALITY c(t, o) WHERE c.o IS DISTINCT FROM p_at);
      IF l ~ '\mcad\M.*\musd\M|\musd\M.*\mcad\M|\m(previous|prior|last)\M.*\mnext\M|\mnext\M.*\m(previous|prior|last)\M|\mpage( (no|number))? [0-9]+\M.*\mpage( (no|number))? [0-9]+\M'
         OR EXISTS (SELECT 1 FROM regexp_matches(l, '\mpage(?: (?:no|number))? ([0-9]+)(?: of ([0-9]+))?\M', 'g') m WHERE m[1]::numeric < 1 OR m[2]::numeric < m[1]::numeric)
         OR cardinality(public.tfai_printed_total_spans(l)) > 1 THEN
        RETURN v_row;
      END IF;
    END IF;
    IF v_what = 'CLOSE' AND v_claim ->> 'dir' = 'IN' OR v_claim ->> 'kind' = 'OTHER' THEN RETURN v_row; END IF;
    IF v_what IN ('OPEN', 'CLOSE') AND NOT (a IS NULL AND (x ->> 'total')::boolean) AND EXISTS (
         SELECT 1 FROM jsonb_array_elements_text(x -> 'cells') t WHERE regexp_replace(lower(t), '[[:space:][:punct:]]+', ' ', 'g') ~ c_says) THEN
      -- REL-R1-CLR-001: the cells that speak of a total, or of where the balance comes from or goes to
      v_claim := public.tfai_printed_total_claim((
        SELECT jsonb_agg(CASE WHEN c.o = p_at OR regexp_replace(lower(c.t), '[[:space:][:punct:]]+', ' ', 'g') ~ c_says
                              THEN regexp_replace(c.t, '(starting|opening|beginning|ending|closing) balances?', ' ', 'gi') ELSE '' END ORDER BY c.o)
          FROM jsonb_array_elements_text(x -> 'cells') WITH ORDINALITY c(t, o)), p_at, x ->> 'account', p_index);
      IF v_claim ->> 'kind' NOT IN ('PLAIN', 'SUBTOTAL', 'OWN', 'RUNNING') OR v_claim ->> 'dir' = (CASE v_what WHEN 'OPEN' THEN 'OUT' ELSE 'IN' END) THEN
        RETURN v_row;
      END IF;
      a := coalesce(a, v_claim ->> 'account');
    END IF;
    -- REL-R1-SNT-006: the amount and the balance of the account above, without its name
    CONTINUE WHEN p_net AND v_what = 'CLOSE' AND a IS NULL AND v_claim ->> 'kind' IN ('PLAIN', 'SUBTOTAL', 'OWN') AND v_claim ->> 'account' IS NULL
      AND jsonb_array_length(x -> 'says') = 1 AND v_bal = (p_ends ->> (x ->> 'above'))::bigint
      AND v_flow = (v_sums -> (x ->> 'above') ->> 0)::bigint - (v_sums -> (x ->> 'above') ->> 1)::bigint;
    IF v_what IN ('TOTAL', 'NET') AND v_claim IS NOT NULL OR v_what = 'CLOSE' AND a IS NULL AND (x ->> 'total')::boolean THEN
      v_kind := coalesce(x ->> 'kind', v_claim ->> 'kind');
      a := CASE WHEN x ? 'kind' THEN x ->> 'of' ELSE v_claim ->> 'account' END;
      CONTINUE WHEN x ? 'kind' AND v_bal IS NULL AND (v_what = 'TOTAL' OR v_what = 'NET' AND a IS NULL OR
        EXISTS (SELECT 1 FROM jsonb_array_elements_text(x -> 'cells') t WHERE t ~* '\mtotals? and (the )?(ending|closing) balance'));  -- its debit and credit are compared already
      IF NOT x ? 'kind' AND v_flow <> v_bal THEN RETURN v_row; END IF;
      v_bal := coalesce(v_bal, CASE WHEN v_what <> 'NET' OR a IS NULL THEN v_flow END);
      v_shown := x ->> 'account' = '';
      IF v_kind = 'RUNNING' AND v_what = 'TOTAL' AND (NOT v_shown OR a IS NULL) AND (p_opens || v_sums) ? coalesce(nullif(x ->> 'account', ''), x ->> 'above')
         AND (NOT v_shown OR EXISTS (  -- REL-R1-FIN-001: the account above goes on below this row
           SELECT 1 FROM (SELECT y FROM jsonb_array_elements(p_rows) y UNION ALL SELECT y FROM jsonb_array_elements(p_prints) y WHERE y ->> 'what' = 'CLOSE') q
            WHERE q.y ->> 'account' = x ->> 'above' AND (q.y ->> 'row')::int > v_row)) THEN
        -- REL-R1-CLR-009, REL-R1-SNT-009: an account's balance carried over a page break, that of the account above without a name
        a := coalesce(nullif(x ->> 'account', ''), x ->> 'above');
        SELECT coalesce(sum((y ->> 'dr')::bigint - (y ->> 'cr')::bigint), 0) INTO v_net
          FROM jsonb_array_elements(p_rows) y WHERE y ->> 'account' = a AND (y ->> 'row')::int < v_row;
        v_open := (p_opens ->> a)::bigint;
        CONTINUE WHEN v_open IS NULL AND NOT v_shown OR v_bal = v_open + CASE p_sides ->> a WHEN 'CREDIT' THEN -v_net ELSE v_net END OR x ? 'kind' AND v_bal = v_flow;
        IF NOT v_shown THEN RETURN v_row; END IF;
        a := NULL;
      END IF;
      IF a IS NULL AND (v_kind IN ('PLAIN', 'SUBTOTAL', 'OWN') OR v_kind = 'NAMED' AND coalesce(v_claim -> 'names' ? (x ->> 'above'), false))
         AND NOT x ? 'kind' THEN
        a := x ->> 'above';  -- the account above it, when it is that one's
        v_try := true;
      END IF;
    ELSIF a IS NULL AND v_what <> 'OPEN' THEN
      a := x ->> 'above';
    END IF;
    IF a IS NULL AND v_kind IS NULL OR a IS NOT NULL AND NOT (p_opens ? a OR p_ends ? a OR v_sums ? a) THEN RETURN v_row; END IF;
    v_open := (p_opens ->> a)::bigint;
    v_close := (p_ends ->> a)::bigint;
    CONTINUE WHEN a IS NOT NULL AND NOT v_try AND (v_open IS NULL OR v_close IS NULL);  -- without both it is refused as such
    v_side := CASE p_sides ->> a WHEN 'DEBIT' THEN 1 WHEN 'CREDIT' THEN -1 END;
    v_d := coalesce((v_sums -> a ->> 0)::bigint, 0);
    v_c := coalesce((v_sums -> a ->> 1)::bigint, 0);
    IF jsonb_array_length(x -> 'says') > 1 AND a IS NOT NULL
       AND (v_dr = v_d AND v_cr = v_c OR (v_dr = 0 OR v_cr = 0) AND v_flow = v_d - v_c) IS NOT TRUE THEN  -- REL-R1-SNT-001
      RETURN v_row;
    END IF;
    v_move := coalesce(v_bal = v_close - v_open, true)
      AND coalesce(v_dr = v_d AND v_cr = v_c OR (v_dr = 0 OR v_cr = 0) AND v_flow = v_d - v_c, true);
    IF v_kind IS NOT NULL AND NOT (v_what = 'NET' AND a IS NOT NULL AND NOT v_try) THEN
      IF a IS NOT NULL THEN
        CONTINUE WHEN CASE v_what
          WHEN 'NET' THEN v_open IS NOT NULL AND v_close IS NOT NULL AND v_move
          WHEN 'CLOSE' THEN v_bal = v_close OR x -> 'bal' = 'null' AND v_bal = v_side * v_close
          ELSE v_bal = v_close OR v_bal = v_side * (v_d - v_c) OR v_bal = v_side * v_flow
               OR v_side IS NULL AND (v_bal = v_d - v_c OR abs(v_bal) = abs(v_flow)) END;
        IF NOT v_try OR v_kind = 'OWN' THEN RETURN v_row; END IF;
      END IF;
      CONTINUE WHEN x ? 'kind' AND v_what <> 'CLOSE' AND v_bal = v_flow;
      IF v_kind = 'PAGE' AND v_what <> 'CLOSE' THEN
        CONTINUE WHEN (SELECT bool_and((y ->> 'row')::int < v_row) AND sum((y ->> 'dr')::bigint - (y ->> 'cr')::bigint) = v_bal
                         FROM jsonb_array_elements(p_rows) y WHERE p_pages ->> ((y ->> 'row')::int - 1) = p_pages ->> (v_row - 1));
      ELSIF v_kind IN ('GRAND', 'RUNNING', 'PLAIN') THEN
        SELECT coalesce(sum((y ->> 'dr')::bigint - (y ->> 'cr')::bigint), 0) INTO v_net
          FROM jsonb_array_elements(p_rows) y WHERE (y ->> 'row')::int < v_row;
        CONTINUE WHEN v_what <> 'CLOSE' AND v_bal = v_net AND (v_kind = 'RUNNING' OR v_last < v_row)
                   OR v_what <> 'NET' AND v_bal = ANY (v_all) AND v_last < v_row;
      END IF;
      RETURN v_row;
    END IF;
    -- the balance itself, printed as a debit or a credit
    v_net := CASE v_what WHEN 'OPEN' THEN v_open ELSE v_close END;
    v_shown := (v_dr = 0 OR v_cr = 0) AND (v_flow = v_side * v_net OR v_side IS NULL AND abs(v_flow) = abs(v_net) OR p_net AND v_flow = v_net);
    v_ok := CASE v_what
      WHEN 'OPEN' THEN v_dr IS NULL OR v_shown OR v_dr = 0 AND v_cr = 0 OR v_bal IS NULL AND (v_dr = 0 OR v_cr = 0)
      WHEN 'CLOSE' THEN coalesce(v_bal = v_close, true) AND (
        v_dr IS NULL OR v_shown OR x ? 'kind' OR jsonb_array_length(x -> 'says') > 1
        OR p_net AND v_flow IN (v_d - v_c, v_d - v_c + v_side * v_open)
        OR NOT p_net AND (v_dr = v_d AND v_cr = v_c
                          OR v_dr = v_d + greatest(v_side * v_open, 0) AND v_cr = v_c + greatest(-v_side * v_open, 0)))
      ELSE v_move AND (v_claim IS NOT NULL OR NOT EXISTS (
        SELECT 1 FROM jsonb_array_elements_text(x -> 'cells') WITH ORDINALITY c(t, o), regexp_replace(c.t, '(balance change|net movement)s?', ' ', 'gi') s
         WHERE c.o IS DISTINCT FROM p_at AND CASE WHEN btrim(s) <> '' THEN public.tfai_printed_total_read(s) - ARRAY['own', 'span'] IS DISTINCT FROM '{}'::jsonb END
           AND a <> ALL (public.tfai_printed_total_accounts(s, p_index)))) END;
    IF v_ok IS NOT TRUE THEN RETURN v_row; END IF;
  END LOOP;
  RETURN NULL;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_ledger_figure_doubt(jsonb, jsonb, jsonb, jsonb, jsonb, boolean, int, jsonb, jsonb) FROM PUBLIC;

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
     $a$ELSE jsonb_strip_nulls(jsonb_build_object('kind', v_scope, 'no', v_page, 'cur', v_times[3])) || v_say END;$a$],
    ['public.tfai_printed_total_claim(jsonb, int, text, jsonb)', $a$WHEN v_sub AND NOT v_total THEN 'SUBTOTAL' ELSE 'PLAIN' END, 'account', v_set[1]));$a$,
     $a$WHEN v_sub AND NOT v_total THEN 'SUBTOTAL' ELSE 'PLAIN' END, 'account', v_set[1],
                                               'cur', CASE WHEN v_set IS NULL THEN v_times[3] END));$a$],
    ['public.tfai_printed_total_doubt(jsonb, jsonb, jsonb)', $a$jsonb_array_elements('[[]]'::jsonb || p_first) f$a$,
     $a$jsonb_array_elements('[[]]'::jsonb || CASE WHEN (t ->> 'net')::boolean THEN '[]' ELSE p_first END) f  -- REL-R1-CLR-003$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$  v_nets jsonb := '[]'::jsonb;  -- REL-R1-TCK-001: every row of a balance change or a net movement that prints a figure
$a$,
     $a$  v_prints jsonb[] := '{}';  -- REL-R1-LBL-002: every undated row of a reading that prints a figure
  v_print int[] := '{}';  -- its row -> its place in v_prints
  v_says text[];
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF v_date IS NULL THEN
        -- an undated row$a$,
     $a$      IF v_date IS NULL THEN
        IF array_to_string(v_f, ' ') ~* 'opening balance equity|difference between|(net|period) change' THEN  -- REL-R1-CLR-010, -011, REL-R1-SNT-012
          v_f := ARRAY(SELECT public.tfai_ledger_label(q.x) FROM unnest(v_f) WITH ORDINALITY q(x, o) ORDER BY q.o);
        END IF;
        -- an undated row$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$ THEN v_tk := 'PLAIN'; END IF;
$a$,
     $a$ THEN v_tk := 'PLAIN'; END IF;
        -- REL-R1-CLR-003; the name of the row's account, in its column beside a label or in the label, says nothing (REL-R1-FIN-003)
        v_says := public.tfai_ledger_row_says(ARRAY(
          SELECT CASE WHEN q.o = (col ->> lower(btrim(v_cols ->> 'account')))::int AND EXISTS (
                             SELECT 1 FROM unnest(v_f) WITH ORDINALITY s(x, o)
                              WHERE s.o <> q.o AND s.x ~* '(starting|opening|beginning|ending|closing) balance|balance change|net movement|\mtotals?\M') THEN ''
                      WHEN v_above ~* 'balance change|(net|period) (change|movement|activity)|\m(movements?|activity)\M' THEN replace(q.x, v_above, ' ')
                      ELSE q.x END
            FROM unnest(v_f) WITH ORDINALITY q(x, o) ORDER BY q.o), v_tk IS NOT NULL);
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$          v_totals := v_totals || jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above,
$a$,
     $a$          v_totals := v_totals || jsonb_build_object('row', i, 'net', 'NET' = ANY (v_says), 'account', coalesce(v_acct, ''), 'above', v_above,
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
          v_print[i] := cardinality(v_prints) + 1;
          v_prints[v_print[i]] := jsonb_build_object('row', i, 'account', coalesce(v_acct, ''), 'above', v_above, 'bal', v_bal,
            'what', coalesce(v_says[1], CASE WHEN v_tk IS NOT NULL THEN 'TOTAL' ELSE 'NET' END), 'says', to_jsonb(v_says), 'total', v_tk IS NOT NULL,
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
     $a$    -- what every total row says, and whether it stands where it says (REL-R1-CLR-002, -005). A balance change and a net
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
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_first := public.tfai_printed_total_claim(v_t -> 'cells', (col ->> lower(btrim(v_cols ->> 'account')))::int,
                                                 v_t ->> 'account', v_index);
$a$,
     $a$      v_first := v_prints[v_print[(v_t ->> 'row')::int]] -> 'claim';
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'of'], coalesce(to_jsonb(v_acct), 'null'::jsonb));
    END LOOP;
$a$,
     $a$      v_totals := jsonb_set(v_totals, ARRAY[n::text, 'of'], coalesce(to_jsonb(v_acct), 'null'::jsonb));
      i := v_print[(v_t ->> 'row')::int];
      v_prints[i] := v_prints[i] || jsonb_build_object('kind', v_totals -> n -> 'kind', 'of', v_acct);
    END LOOP;
    -- REL-R1-CLR-003: the net movement of an account may stand on one side: below, by tfai_ledger_figure_doubt
    v_totals := (SELECT coalesce(jsonb_agg(q.x ORDER BY q.o), '[]') FROM jsonb_array_elements(v_totals) WITH ORDINALITY q(x, o)
                  WHERE NOT ((q.x ->> 'net')::boolean AND q.x ->> 'of' IS NOT NULL));
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL$a$,
     $a$    -- REL-R1-LBL-002: every other figure that an undated row of a reading prints
    v_move := public.tfai_ledger_figure_doubt(to_jsonb(v_prints), rows, v_opens, v_ends, v_sides, v_cols ? 'amount',
                                              (col ->> lower(btrim(v_cols ->> 'account')))::int, v_index, rd -> 'pages');
    IF v_move IS NOT NULL THEN
      PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
    END IF;
    v_from := coalesce(v_start, v_from);
    IF v_start IS NOT NULL$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$        FROM (SELECT t.x, t.o, public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o)) q;
$a$,
     $a$        FROM (SELECT t.x, t.o, CASE WHEN l.c ->> 'pop' NOT IN ('ACCOUNTS', CASE v_kind WHEN 'AR_AGING' THEN 'CUSTOMERS' ELSE 'SUPPLIERS' END)
                                      OR l.c ->> 'cur' <> lower(v_cur)
                                    THEN '{"kind": "OTHER"}' ELSE l.c END AS c  -- REL-R1-LBL-001
                FROM jsonb_array_elements(v_totals) WITH ORDINALITY t(x, o),
                     LATERAL (SELECT public.tfai_printed_total_claim(t.x -> 'cells', NULL, NULL, v_index) AS c) l) q;
$a$],
    ['public.tfai_ledger_report_import_do(uuid, bigint, jsonb)', $a$      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_totals) t WHERE NOT t ? 'of') THEN
$a$,
     $a$      v_move := public.tfai_printed_total_place(rows, v_totals, rd -> 'pages');  -- REL-R1-CLR-005
      IF v_move IS NOT NULL THEN
        PERFORM public.tfai_refuse('E-LEDGER-BALANCE', jsonb_build_object('field', 'row ' || v_move, 'rule', 'PRINTED_TOTAL'));
      END IF;
      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_totals) t WHERE NOT t ? 'of') THEN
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
      k := CASE WHEN v_claim ->> 'pop' <> 'ACCOUNTS' OR v_claim ->> 'cur' <> lower(v_cur) THEN 'OTHER' ELSE v_claim ->> 'kind' END;  -- REL-R1-LBL-001
$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$      v_totals := v_totals || jsonb_build_object('row', i, 'kind',$a$,
     $a$      v_totals := v_totals || jsonb_build_object('row', i, 'dir', v_claim -> 'dir', 'no', v_claim -> 'no', 'last', v_claim -> 'last', 'kind',$a$],
    ['public.tfai_trial_balance_import_do(uuid, bigint, jsonb)', $a$  i := public.tfai_printed_total_doubt(v_rows, v_totals, '[]');$a$,
     $a$  i := coalesce(public.tfai_printed_total_place(v_rows, v_totals, rd -> 'pages'), public.tfai_printed_total_doubt(v_rows, v_totals, '[]'));$a$],
    ['public.tfai_ledger_csv_layout(uuid, text, text, jsonb, text, boolean)', $a$      ELSIF v_filled = 1 AND array_to_string(v_f, ' ')
$a$,
     $a$      ELSIF v_filled = 1 AND public.tfai_ledger_label(array_to_string(v_f, ' '))  -- REL-R1-CLR-010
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
