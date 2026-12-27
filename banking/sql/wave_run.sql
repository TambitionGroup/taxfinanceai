-- Section 2 of the import of a whole year: the reader of the reports of Wave, its six checks, and what becomes of a report.
-- The reader copies letter by letter and guesses nothing: what it cannot read stops the report and is named with page, account and row.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the days as Wave prints them; a day such as 03/04/2026 can mean two days and is none
CREATE FUNCTION public.tfai_wave_date(p text) RETURNS date
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v int;
BEGIN
  p := btrim(coalesce(p, ''));
  m := regexp_match(p, '^([0-9]{4})-([0-9]{2})-([0-9]{2})$');
  IF m IS NULL THEN
    m := regexp_match(p, '^([A-Za-z]{3,9})\.? ([0-9]{1,2}),? ([0-9]{4})$');
    IF m IS NOT NULL THEN m := ARRAY[m[3], m[1], m[2]];
    ELSE
      m := regexp_match(p, '^([0-9]{1,2}) ([A-Za-z]{3,9})\.?,? ([0-9]{4})$');
      IF m IS NULL THEN RETURN NULL; END IF;
      m := ARRAY[m[3], m[2], m[1]];
    END IF;
    SELECT q.n INTO v FROM unnest('{january,february,march,april,may,june,july,august,september,october,november,december}'::text[]) WITH ORDINALITY q (name, n)
     WHERE lower(m[2]) IN (q.name, left(q.name, 3)) OR (q.n = 9 AND lower(m[2]) = 'sept');
    IF v IS NULL THEN RETURN NULL; END IF;
    m[2] := v::text;
  END IF;
  RETURN make_date(m[1]::int, m[2]::int, m[3]::int);
EXCEPTION WHEN datetime_field_overflow THEN RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_wave_titles() RETURNS TABLE (kind text, re text, n int)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES ('GL_DETAIL', '^account transactions', 1), ('TRIAL_BALANCE', '^trial balance', 2), ('PROFIT_LOSS', '^(profit (and|&) loss|income statement)', 3), ('BALANCE_SHEET', '^balance sheet', 4),
         ('CASH_FLOW', '^(statement of )?cash flows?', 5), ('SALES_TAX', '^sales tax', 6), ('PAYROLL', '^(payroll )?wages? (and|&) tax', 7), ('PAYROLL_BENEFITS', '^(payroll )?benefits? (and|&) deductions?', 8),
         ('INCOME_BY_CUSTOMER', '^income by customer', 9), ('AR_AGING', '^aged receivables', 10), ('PURCHASES_BY_VENDOR', '^purchases by vendor', 11), ('AP_AGING', '^aged payables', 12),
         ('CUSTOMER_CREDITS', '^customer credits', 13), ('ACCOUNT_BALANCES', '^account balances', 14), ('TAX_LINES', '^(income )?tax lines?', 15)
$fn$;

-- a name without its legal form and signs, for the comparison with the printed name of the company
CREATE FUNCTION public.tfai_wave_name(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT btrim(regexp_replace(regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', ' ', 'g'), '( (inc|incorporated|ltd|limited|corp|corporation|co|company))+ *$', ''))
$fn$;

-- the text as printed lines with their cells: a CSV file (cells may hold line breaks), or what the reader of the agent wrote down of a PDF
CREATE FUNCTION public.tfai_wave_lines(p_text text) RETURNS TABLE (n int, page int, line int, cells text[])
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l text;
  v_open text;  -- a line that ends within quotation marks goes on
  v_pdf boolean := starts_with(p_text, '#TFAI-PDF@1,');
  v_first int;
  i int := 0;
BEGIN
  FOR l IN SELECT x FROM regexp_split_to_table(regexp_replace(p_text, E'^\ufeff|\r', '', 'g'), E'\n') x LOOP
    i := i + 1;
    IF v_open IS NULL THEN v_first := i; ELSE l := v_open || E'\n' || l; v_open := NULL; END IF;
    IF (length(l) - length(replace(l, '"', ''))) % 2 = 1 THEN
      v_open := l;
      CONTINUE;
    END IF;
    CONTINUE WHEN btrim(l, ', ') = '' OR (v_pdf AND i = 1);
    n := v_first;
    cells := public.tfai_csv_fields(l, ',');
    IF v_pdf AND cells[1] <> '#PAGE' THEN
      page := cells[1]::int;
      cells := cells[2:];
      line := line + 1;
    ELSIF v_pdf THEN
      page := cells[2]::int;
      line := 0;
    ELSE
      page := NULL;
      line := v_first;
    END IF;
    RETURN NEXT;
  END LOOP;
  IF v_open IS NOT NULL THEN  -- a quotation mark that never ends
    n := v_first; line := v_first; cells := ARRAY[U&'\FFFD'];
    RETURN NEXT;
  END IF;
END
$fn$;

-- What the report says: kind, title, company, period, basis; for a general ledger and a trial balance its accounts and rows, for another report its lines.
-- error: the first thing that could not be read.
CREATE FUNCTION public.tfai_wave_read(p_text text, p_cur text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  c text[];
  l text[];
  t text;
  v text;
  m text[];
  v_kind text;
  v_title text;
  v_from date;
  v_to date;
  v_basis text;
  v_pre text[] := '{}';
  h boolean := false;
  i_date int; i_text int; i_dr int; i_cr int; i_bal int; i_no int; i_name int;
  v_pages int := 0;
  v_said int;                -- "Page 1 of 85"
  pg jsonb[] := '{}';        -- per page: lines that begin with a day, as the reader of the PDF counted them
  a jsonb[] := '{}';         -- the accounts that are finished
  rows jsonb[] := '{}';
  others jsonb[] := '{}';
  a_no text; a_name text; a_page int; a_line int; a_open bigint; a_dr bigint; a_cr bigint; a_end bigint; a_change bigint; a_rows int; a_on boolean := false; a_total boolean;
  s_date text; s_no text; s_name text; s_text text; s_lab text; s_dr text; s_cr text; s_bal text;
  d date;
  x_dr bigint; x_cr bigint; x_bal bigint;
  g jsonb;                   -- the total of the whole report, when it is printed
  v_err jsonb;
  v_rule text;
BEGIN
  FOR r IN SELECT * FROM public.tfai_wave_lines(p_text) LOOP
    c := r.cells;
    IF c[1] = '#PAGE' THEN
      v_pages := v_pages + 1;
      pg := pg || jsonb_build_object('page', r.page, 'dated', nullif(c[4], '')::int);
      CONTINUE;
    END IF;
    t := btrim(regexp_replace(array_to_string(c, ' '), '\s+', ' ', 'g'));
    CONTINUE WHEN t = '';
    IF strpos(t, U&'\FFFD') > 0 THEN v_rule := 'UNREADABLE'; EXIT; END IF;
    m := regexp_match(t, '^page ([0-9]+) of ([0-9]+)$', 'i');
    IF m IS NOT NULL THEN v_said := m[2]::int; CONTINUE; END IF;
    CONTINUE WHEN t ~* '^(page [0-9]+|(created|generated|printed) on\M.*)$';
    IF v_kind IS NULL OR (NOT h AND cardinality(v_pre) < 12) THEN
      IF v_kind IS NULL THEN
        SELECT z.kind INTO v_kind FROM public.tfai_wave_titles() z WHERE lower(t) ~ z.re ORDER BY z.n LIMIT 1;
        IF v_kind IS NOT NULL THEN v_title := left(t, 200); v_pre := v_pre || t; CONTINUE; END IF;
        IF cardinality(v_pre) >= 12 THEN EXIT; END IF;  -- not a report that is known here
      END IF;
      v := regexp_replace(t, '^(date range|for the period|period|from|as of|as at)[: ]*', '', 'i');
      m := regexp_split_to_array(v, '\s+(to|through|[-–])\s+', 'i');
      IF cardinality(m) = 2 AND public.tfai_wave_date(m[1]) IS NOT NULL AND public.tfai_wave_date(m[2]) IS NOT NULL THEN
        v_from := public.tfai_wave_date(m[1]); v_to := public.tfai_wave_date(m[2]); v_pre := v_pre || t;
        CONTINUE;
      ELSIF t ~* '^as (of|at)\M' AND public.tfai_wave_date(v) IS NOT NULL THEN
        v_to := public.tfai_wave_date(v); v_pre := v_pre || t;
        CONTINUE;
      ELSIF t ~* '^(report (type|basis)|basis)\M' THEN
        v_basis := CASE WHEN t ~* 'accrual' THEN 'ACCRUAL' WHEN t ~* 'cash|paid' THEN 'CASH' END; v_pre := v_pre || t;
        CONTINUE;
      END IF;
    END IF;
    l := ARRAY(SELECT btrim(regexp_replace(lower(q.x), '[(]?\s*in business currency\s*[)]?|\s+', ' ', 'g')) FROM unnest(c) WITH ORDINALITY q (x, o) ORDER BY q.o);
    IF v_kind IN ('GL_DETAIL', 'TRIAL_BALANCE') AND EXISTS (SELECT 1 FROM unnest(l) q WHERE q ~ '^debits?$') AND EXISTS (SELECT 1 FROM unnest(l) q WHERE q ~ '^credits?$') THEN
      h := true;
      SELECT min(o) FILTER (WHERE x ~ '^date'), min(o) FILTER (WHERE x ~ '^(description|details|memo)'), min(o) FILTER (WHERE x ~ '^debits?$'), min(o) FILTER (WHERE x ~ '^credits?$'), min(o) FILTER (WHERE x ~ '^(running )?balance'),
             min(o) FILTER (WHERE x ~ '^account (number|no|code|id)|^(number|code)$'), min(o) FILTER (WHERE x ~ '^(account|account name|accounts|name)$')
        INTO i_date, i_text, i_dr, i_cr, i_bal, i_no, i_name FROM unnest(l) WITH ORDINALITY q (x, o);
      IF v_kind = 'GL_DETAIL' AND i_date IS NULL THEN v_rule := 'COLUMNS'; EXIT; END IF;
      CONTINUE;
    END IF;
    IF NOT h AND cardinality(v_pre) < 12 AND cardinality(ARRAY(SELECT 1 FROM unnest(c) q WHERE btrim(q) <> '')) = 1 AND t !~ '^[-$(]*[0-9][0-9,]*\.[0-9]{2}\)?$' AND (v_kind IN ('GL_DETAIL', 'TRIAL_BALANCE') OR v_to IS NULL) THEN
      v_pre := v_pre || t;  -- the name of the company and other words above the table
      CONTINUE;
    END IF;
    CONTINUE WHEN t = ANY (v_pre);  -- printed again at the top of a page
    EXIT WHEN v_kind IS NULL;  -- a table without a title above it
    IF v_kind NOT IN ('GL_DETAIL', 'TRIAL_BALANCE') THEN
      h := true;
      others := others || jsonb_strip_nulls(jsonb_build_object('n', cardinality(others) + 1, 'page', r.page, 'line', r.line, 'cells', (SELECT jsonb_agg(left(public.tfai_mask_digits(btrim(q.x)), 300) ORDER BY q.o) FROM unnest(c) WITH ORDINALITY q (x, o))));
      CONTINUE;
    END IF;
    IF NOT h THEN v_rule := 'COLUMNS'; EXIT; END IF;
    s_date := btrim(coalesce(c[i_date], '')); s_no := btrim(coalesce(c[i_no], '')); s_name := btrim(coalesce(c[i_name], '')); s_text := btrim(regexp_replace(coalesce(c[i_text], ''), '\s+', ' ', 'g'));
    s_dr := btrim(coalesce(c[i_dr], '')); s_cr := btrim(coalesce(c[i_cr], '')); s_bal := btrim(coalesce(c[i_bal], ''));
    s_lab := btrim(regexp_replace((SELECT string_agg(btrim(q.x), ' ' ORDER BY q.o) FROM unnest(c) WITH ORDINALITY q (x, o) WHERE btrim(q.x) <> '' AND q.o NOT IN (i_dr, i_cr, coalesce(i_bal, 0))), '\s+', ' ', 'g'));
    s_lab := coalesce(s_lab, '');
    BEGIN
      x_dr := CASE WHEN s_dr IN ('-', '–', '—') THEN 0 ELSE public.tfai_report_minor(s_dr, p_cur) END;
      x_cr := CASE WHEN s_cr IN ('-', '–', '—') THEN 0 ELSE public.tfai_report_minor(s_cr, p_cur) END;
      x_bal := CASE WHEN s_bal = '' THEN NULL WHEN s_bal IN ('-', '–', '—') THEN 0 ELSE public.tfai_report_minor(s_bal, p_cur) END;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN v_rule := 'AMOUNT'; EXIT;
    END;
    IF v_kind = 'TRIAL_BALANCE' THEN
      IF s_lab ~* '^totals?\M' OR (s_lab = '' AND s_dr || s_cr <> '') THEN
        g := jsonb_build_object('dr', x_dr, 'cr', x_cr);
      ELSIF s_dr || s_cr <> '' THEN
        IF x_dr < 0 OR x_cr < 0 THEN v_rule := 'AMOUNT'; EXIT; END IF;
        IF s_no = '' THEN m := regexp_match(s_lab, '^([0-9]{3,8})\s*[-–:]?\s+(\S.*)$'); s_no := coalesce(m[1], ''); s_lab := coalesce(m[2], s_lab); END IF;
        rows := rows || jsonb_build_object('n', cardinality(rows) + 1, 'row', r.n, 'page', r.page, 'line', r.line, 'account', left(coalesce(nullif(s_no, ''), nullif(s_name, ''), s_lab), 120), 'name', left(coalesce(nullif(s_name, ''), s_lab), 200), 'dr', x_dr, 'cr', x_cr);
      END IF;  -- else the name of a group
      CONTINUE;
    END IF;
    d := public.tfai_wave_date(s_date);
    v := CASE WHEN d IS NOT NULL THEN 'ROW' WHEN s_lab ~* '(starting|opening|beginning) balance' THEN 'OPEN' WHEN s_lab ~* '\mtotals?\M|(ending|closing) balance' AND s_dr || s_cr || s_bal <> '' THEN 'TOTAL'
              WHEN s_lab ~* '(balance|net) (change|movement)' THEN 'CHANGE' WHEN s_dr || s_cr || s_bal = '' THEN 'HEAD' END;
    IF v IS NULL THEN v_rule := CASE WHEN s_date ~ '[0-9]' THEN 'DATE' ELSE 'UNDATED' END; EXIT; END IF;
    -- the account: its heading, or its own cells on every line
    IF v = 'HEAD' THEN
      s_lab := btrim(regexp_replace(s_lab, '\s*[(](continued|cont\.?)[)]\s*$', '', 'i'));
      IF s_date ~ '^[0-9]+[/.-][0-9]+[/.-][0-9]+$' THEN v_rule := 'DATE'; EXIT; END IF;
      m := regexp_match(s_lab, '^([0-9]{3,8})\s*[-–:]?\s+(\S.*)$');
      s_no := coalesce(m[1], ''); s_name := left(coalesce(m[2], s_lab), 120);
    ELSE
      s_no := CASE WHEN s_no ~* 'balance|total|change' THEN '' ELSE s_no END; s_name := CASE WHEN s_name ~* '(starting|opening|beginning|ending|closing|balance|net) (balance|change|movement)|^totals?\M' THEN '' ELSE s_name END;
    END IF;
    IF (v = 'HEAD' OR s_no || s_name <> '') AND (NOT a_on OR (s_name <> '' AND a_name IS NOT NULL AND s_name <> a_name) OR (s_no <> '' AND a_no IS NOT NULL AND s_no <> a_no) OR (v = 'HEAD' AND a_total AND a_rows + coalesce(a_open, 0) <> 0)) THEN
      IF a_on AND (a_rows > 0 OR a_open IS NOT NULL OR a_total) THEN
        a := a || jsonb_build_object('i', cardinality(a), 'no', a_no, 'name', a_name, 'page', a_page, 'line', a_line, 'open', a_open, 'dr', a_dr, 'cr', a_cr, 'end', a_end, 'change', a_change, 'rows', a_rows, 'total', a_total);
      END IF;  -- a heading without anything below it is the name of a group
      a_on := true; a_no := nullif(s_no, ''); a_name := nullif(s_name, ''); a_page := r.page; a_line := r.line; a_open := NULL; a_dr := NULL; a_cr := NULL; a_end := NULL; a_change := NULL; a_rows := 0; a_total := false;
    ELSIF a_on THEN
      a_no := coalesce(a_no, nullif(s_no, '')); a_name := coalesce(a_name, nullif(s_name, ''));
    END IF;
    CONTINUE WHEN v = 'HEAD';
    IF NOT a_on OR (v = 'TOTAL' AND a_total AND s_dr || s_cr <> '') THEN
      IF v = 'TOTAL' THEN g := jsonb_build_object('dr', x_dr, 'cr', x_cr); CONTINUE; END IF;
      v_rule := 'NO_ACCOUNT'; EXIT;
    END IF;
    IF v = 'OPEN' THEN
      IF a_rows > 0 OR a_open IS NOT NULL THEN v_rule := 'NO_ACCOUNT'; EXIT; END IF;  -- the balance of another account whose heading is missing
      a_open := coalesce(x_bal, CASE WHEN s_dr || s_cr <> '' THEN x_dr - x_cr END);
    ELSIF v = 'ROW' THEN
      IF a_total THEN v_rule := 'NO_ACCOUNT'; EXIT; END IF;  -- rows below the total: their account is missing
      IF x_dr < 0 OR x_cr < 0 OR s_dr || s_cr = '' THEN v_rule := 'AMOUNT'; EXIT; END IF;
      a_rows := a_rows + 1; a_page := r.page; a_line := r.line;
      rows := rows || jsonb_build_object('n', cardinality(rows) + 1, 'row', r.n, 'page', r.page, 'line', r.line, 'i', cardinality(a), 'date', d, 'text', left(public.tfai_mask_digits(s_text), 500), 'dr', x_dr, 'cr', x_cr, 'bal', x_bal);
    ELSIF v = 'TOTAL' THEN
      IF s_dr || s_cr <> '' THEN a_dr := x_dr; a_cr := x_cr; END IF;
      a_end := coalesce(x_bal, a_end); a_total := true;
    ELSE
      a_change := coalesce(x_bal, CASE WHEN s_dr || s_cr <> '' THEN x_dr - x_cr END);
    END IF;
  END LOOP;
  IF v_rule IS NOT NULL THEN v_err := jsonb_strip_nulls(jsonb_build_object('rule', v_rule, 'page', r.page, 'row', r.line, 'account', coalesce(a_name, a_no))); END IF;
  IF a_on AND (a_rows > 0 OR a_open IS NOT NULL OR a_total) THEN
    a := a || jsonb_build_object('i', cardinality(a), 'no', a_no, 'name', a_name, 'page', a_page, 'line', a_line, 'open', a_open, 'dr', a_dr, 'cr', a_cr, 'end', a_end, 'change', a_change, 'rows', a_rows, 'total', a_total);
  END IF;
  RETURN jsonb_build_object('kind', v_kind, 'title', v_title, 'from', v_from, 'to', v_to, 'basis', v_basis, 'pages', nullif(v_pages, 0), 'said', v_said, 'top', to_jsonb(v_pre), 'dated', to_jsonb(pg),
    'accounts', (SELECT coalesce(jsonb_agg(q.x || jsonb_build_object('key', left(coalesce(q.x ->> 'no', q.x ->> 'name'), 120)) ORDER BY q.o), '[]'::jsonb) FROM unnest(a) WITH ORDINALITY q (x, o)),
    'rows', to_jsonb(CASE WHEN v_kind IN ('GL_DETAIL', 'TRIAL_BALANCE') THEN rows ELSE others END), 'total', g, 'error', v_err);
END
$fn$;

-- The checks 1 to 5 of a report that was read (rd), and the side of each account. p_per is the fiscal year of the folder, p_last the day on which the
-- file came in. A result is PASS, FAIL or NONE (it cannot be made).
CREATE FUNCTION public.tfai_wave_check(p_company uuid, p_medium text, p_per public.tfai_fiscal_period, p_last date, rd jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb := '[]'::jsonb;     -- what failed: check, rule, and where
  v_kind text := rd ->> 'kind';
  v_from date := (rd ->> 'from')::date;
  v_to date := (rd ->> 'to')::date;
  v_gl boolean := rd ->> 'kind' = 'GL_DETAIL';
  v_names text[];
  v_company text;
  v_sides jsonb := '{}'::jsonb;
  v_none int[] := '{}';
  v_dr bigint;
  v_cr bigint;
  x jsonb;
BEGIN
  -- 1: the right report
  SELECT array_agg(q.x) FILTER (WHERE q.x <> '') INTO v_names FROM (SELECT public.tfai_wave_name(c.legal_name) AS x FROM public.tfai_company c WHERE c.id = p_company
    UNION SELECT public.tfai_wave_name(z.v) FROM public.tfai_profile_current(p_company) o CROSS JOIN LATERAL (VALUES (o.fields ->> 'legal_name'), (o.fields ->> 'operating_name')) z (v)) q;
  SELECT q.x INTO v_company FROM jsonb_array_elements_text(rd -> 'top') WITH ORDINALITY q (x, o) WHERE public.tfai_wave_name(q.x) = ANY (v_names) ORDER BY q.o LIMIT 1;
  IF v_company IS NULL THEN  -- the line that would be the name
    v_company := (SELECT q.x FROM jsonb_array_elements_text(rd -> 'top') WITH ORDINALITY q (x, o) WHERE q.x IS DISTINCT FROM rd ->> 'title' AND q.x !~* '^(date range|for the period|period|from|as of|as at|report|basis)\M' AND q.x !~ '[0-9]{4}' ORDER BY q.o LIMIT 1);
    IF p_medium = 'AI' THEN v_none := v_none || 1;  -- the person compares it with the original
    ELSE f := f || jsonb_strip_nulls(jsonb_build_object('no', 1, 'rule', CASE WHEN v_company IS NULL THEN 'COMPANY_MISSING' ELSE 'COMPANY' END, 'found', left(v_company, 64))); END IF;
  END IF;
  IF v_gl OR v_kind = 'TRIAL_BALANCE' THEN
    IF v_to IS NULL OR (v_gl AND v_from IS NULL) THEN f := f || '{"no": 1, "rule": "PERIOD_MISSING"}'::jsonb;
    ELSIF p_per.id IS NULL THEN f := f || '{"no": 1, "rule": "YEAR_UNKNOWN"}'::jsonb;
    ELSIF (CASE WHEN v_gl THEN v_from > p_per.start_date OR NOT (v_to >= p_per.end_date OR (p_per.end_date >= p_last AND v_to >= p_per.start_date)) ELSE v_to NOT BETWEEN p_per.start_date AND p_per.end_date END) THEN
      f := f || jsonb_strip_nulls(jsonb_build_object('no', 1, 'rule', 'PERIOD', 'from', v_from, 'to', v_to));
    END IF;
    IF rd ->> 'basis' = 'CASH' THEN f := f || '{"no": 1, "rule": "BASIS"}'::jsonb; END IF;
  END IF;
  -- 2: complete
  IF jsonb_typeof(rd -> 'error') = 'object' THEN
    f := f || ((rd -> 'error') || '{"no": 2}'::jsonb);
    v_none := v_none || ARRAY[3, 4, 5];
  ELSIF v_gl THEN
    IF (rd ->> 'said')::int <> (rd ->> 'pages')::int THEN f := f || jsonb_build_object('no', 2, 'rule', 'PAGES', 'expected', rd -> 'said', 'found', rd -> 'pages'); END IF;
    SELECT jsonb_build_object('no', 2, 'rule', 'PAGE_ROWS', 'page', p.page, 'expected', p.dated, 'found', p.read) INTO x FROM (
      SELECT (q ->> 'page')::int AS page, (q ->> 'dated')::int AS dated, (SELECT count(*) FROM jsonb_array_elements(rd -> 'rows') w WHERE w ->> 'page' = q ->> 'page') AS read FROM jsonb_array_elements(rd -> 'dated') q) p WHERE p.dated <> p.read ORDER BY p.page LIMIT 1;
    IF x IS NOT NULL THEN f := f || x; END IF;
    WITH a AS MATERIALIZED (
      SELECT (q ->> 'i')::int AS i, q ->> 'key' AS key, coalesce(q ->> 'name', q ->> 'no') AS name, (q ->> 'open')::bigint AS opens, (q ->> 'dr')::bigint AS dr, (q ->> 'cr')::bigint AS cr, (q ->> 'end')::bigint AS ends, (q ->> 'total')::boolean AS total, (q ->> 'page')::int AS page, (q ->> 'line')::int AS line
        FROM jsonb_array_elements(rd -> 'accounts') q),
    r AS MATERIALIZED (
      SELECT w.*, coalesce(lag(w.bal) OVER (PARTITION BY w.i ORDER BY w.n), a.opens) AS prev FROM (
        SELECT (q ->> 'n')::int AS n, (q ->> 'i')::int AS i, (q ->> 'page')::int AS page, (q ->> 'line')::int AS line, (q ->> 'date')::date AS day, (q ->> 'dr')::bigint AS dr, (q ->> 'cr')::bigint AS cr, (q ->> 'bal')::bigint AS bal FROM jsonb_array_elements(rd -> 'rows') q) w JOIN a ON a.i = w.i),
    s AS MATERIALIZED (
      SELECT a.*, coalesce(k.dr, 0) AS sdr, coalesce(k.cr, 0) AS scr,
             CASE WHEN k.plus < k.minus THEN 1 WHEN k.minus < k.plus THEN -1 WHEN k.dr <> k.cr AND a.opens + k.dr - k.cr = a.ends THEN 1 WHEN k.dr <> k.cr AND a.opens - k.dr + k.cr = a.ends THEN -1 END AS side
        FROM a LEFT JOIN (SELECT r.i, sum(r.dr)::bigint AS dr, sum(r.cr)::bigint AS cr, count(*) FILTER (WHERE r.bal <> r.prev + r.dr - r.cr) AS plus, count(*) FILTER (WHERE r.bal <> r.prev - r.dr + r.cr) AS minus FROM r GROUP BY r.i) k ON k.i = a.i),
    b AS (  -- the first row of each account that does not follow from the one before
      SELECT DISTINCT ON (r.i) r.i, r.page, r.line, s.key, s.name, r.day, r.prev + coalesce(s.side, 1) * (r.dr - r.cr) AS want, r.bal,
             -- the printed total of the account differs by the same amount: a row is missing here, or the amount of this row is another one
             (s.dr - s.cr) - (s.sdr - s.scr) = coalesce(s.side, 1) * (r.bal - r.prev) - (r.dr - r.cr) AS gap
        FROM r JOIN s ON s.i = r.i WHERE r.prev IS NOT NULL AND r.bal <> r.prev + coalesce(s.side, 1) * (r.dr - r.cr) ORDER BY r.i, r.n),
    z (no, o, d) AS (
      SELECT 2, s.i, jsonb_build_object('rule', 'ACCOUNT_NOT_ENDED', 'page', s.page, 'account', s.name, 'row', s.line) FROM s WHERE NOT s.total
      UNION ALL SELECT 2, min(s.i), jsonb_build_object('rule', 'ACCOUNT_TWICE', 'page', max(s.page), 'account', s.key) FROM s GROUP BY lower(s.key), s.key HAVING count(*) > 1
      UNION ALL SELECT 2, 0, '{"rule": "NO_ROWS"}'::jsonb WHERE NOT EXISTS (SELECT 1 FROM s)
      UNION ALL SELECT 2, b.i, jsonb_build_object('rule', 'ROW_MISSING_OR_CHANGED', 'page', b.page, 'account', b.name, 'row', b.line) FROM b WHERE b.gap
      UNION ALL SELECT 2, s.i, jsonb_build_object('rule', 'ROW_MISSING_OR_CHANGED', 'page', s.page, 'account', s.name, 'row', s.line) FROM s WHERE s.dr - s.cr <> s.sdr - s.scr AND NOT EXISTS (SELECT 1 FROM b WHERE b.i = s.i AND b.gap)
      UNION ALL SELECT 3, b.i, jsonb_build_object('rule', 'BALANCE', 'page', b.page, 'account', b.name, 'row', b.line, 'expected', b.want, 'found', b.bal) FROM b
      UNION ALL SELECT 4, s.i, jsonb_build_object('rule', 'ACCOUNT_TOTAL', 'page', s.page, 'account', s.name, 'expected', s.dr - s.cr, 'found', s.sdr - s.scr) FROM s WHERE s.dr <> s.sdr OR s.cr <> s.scr
      UNION ALL SELECT 4, s.i, jsonb_build_object('rule', 'ACCOUNT_END', 'page', s.page, 'account', s.name, 'expected', s.ends, 'found', s.opens + coalesce(s.side, 1) * (s.sdr - s.scr)) FROM s WHERE s.ends <> s.opens + coalesce(s.side, 1) * (s.sdr - s.scr) AND NOT coalesce(s.dr <> s.sdr OR s.cr <> s.scr, false)
      UNION ALL SELECT 4, r.n, jsonb_build_object('rule', 'DATE_OUTSIDE', 'page', r.page, 'account', s.name, 'row', r.line, 'day', r.day) FROM r JOIN s ON s.i = r.i WHERE r.day NOT BETWEEN v_from AND v_to
      UNION ALL SELECT 4, 100000 + (q.day - v_from), jsonb_build_object('rule', 'DAY', 'day', q.day, 'expected', q.dr, 'found', q.cr) FROM (SELECT r.day, sum(r.dr) AS dr, sum(r.cr) AS cr FROM r GROUP BY r.day) q WHERE q.dr <> q.cr)
    SELECT f || coalesce((SELECT jsonb_agg(jsonb_strip_nulls(w.d) || jsonb_build_object('no', w.no) ORDER BY w.no, w.o) FROM (SELECT z.*, row_number() OVER (PARTITION BY z.no ORDER BY z.o) AS k FROM z) w WHERE w.k <= 5), '[]'::jsonb),
           (SELECT coalesce(jsonb_object_agg(s.key, CASE s.side WHEN 1 THEN 'DEBIT' ELSE 'CREDIT' END) FILTER (WHERE s.side IS NOT NULL), '{}'::jsonb) FROM s) INTO f, v_sides;
  END IF;
  IF v_kind = 'TRIAL_BALANCE' THEN
    v_none := v_none || ARRAY[3, 4];
    IF jsonb_array_length(rd -> 'rows') = 0 THEN f := f || '{"no": 2, "rule": "NO_ROWS"}'::jsonb; END IF;
  END IF;
  -- 5: the whole report
  IF (v_gl OR v_kind = 'TRIAL_BALANCE') AND 5 <> ALL (v_none) THEN
    SELECT coalesce(sum((q ->> 'dr')::bigint), 0)::bigint, coalesce(sum((q ->> 'cr')::bigint), 0)::bigint INTO v_dr, v_cr FROM jsonb_array_elements(rd -> 'rows') q;
    IF v_dr <> v_cr THEN f := f || jsonb_build_object('no', 5, 'rule', 'WHOLE', 'expected', v_dr, 'found', v_cr); END IF;
    IF (rd #>> '{total,dr}')::bigint <> v_dr OR (rd #>> '{total,cr}')::bigint <> v_cr THEN f := f || jsonb_build_object('no', 5, 'rule', 'WHOLE_TOTAL', 'expected', rd #> '{total,dr}', 'found', v_dr); END IF;
  END IF;
  RETURN jsonb_build_object('company', left(v_company, 200), 'sides', v_sides, 'checks', (
    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('no', n, 'result', CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(f) q WHERE (q ->> 'no')::int = n) THEN 'FAIL' WHEN n = ANY (v_none) OR NOT (v_gl OR v_kind = 'TRIAL_BALANCE' OR n = 1) THEN 'NONE' ELSE 'PASS' END,
      'found', (SELECT jsonb_agg(q - 'no' ORDER BY o) FROM jsonb_array_elements(f) WITH ORDINALITY y (q, o) WHERE (q ->> 'no')::int = n))) ORDER BY n) FROM generate_series(1, 5) n));
END
$fn$;

-- the opening balances of a general ledger as debit less credit; a side that its rows did not show may have become known by a trial balance since
CREATE FUNCTION public.tfai_wave_opens(p_company uuid, p_report uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT jsonb_object_agg(e.key, CASE WHEN jsonb_typeof(e.value) = 'null' THEN coalesce(w.data -> 'openings' -> e.key, e.value) ELSE e.value END) FROM jsonb_each(r.openings) e), '{}'::jsonb)
    FROM public.tfai_ledger_report r LEFT JOIN public.tfai_wave_report w ON w.company_id = p_company AND w.report_id = r.id AND w.state = 'USED' WHERE r.company_id = p_company AND r.id = p_report
$fn$;

-- Check 6: a general ledger that was taken in, against the trial balance of the last day it covers. It is made each time it is asked, so it follows a trial balance that comes later.
CREATE FUNCTION public.tfai_wave_second(p_company uuid, p_report uuid, p_accounts jsonb DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  g public.tfai_ledger_report;
  t public.tfai_ledger_report;
  v_start date;
  v_accounts jsonb := p_accounts;
  v jsonb;
BEGIN
  SELECT * INTO g FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.id = p_report AND x.kind = 'GL_DETAIL' AND x.account_code IS NULL;
  IF NOT FOUND THEN RETURN NULL; END IF;
  -- the end of the newest fiscal year that lies in the report, else its last day
  SELECT x.* INTO t FROM public.tfai_ledger_report x JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.status <> 'WITHDRAWN' AND x.as_of BETWEEN f.start_date AND f.end_date
   WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of BETWEEN g.coverage_from AND g.coverage_to AND (x.as_of = f.end_date OR x.as_of = g.coverage_to) ORDER BY x.as_of DESC, x.seq DESC LIMIT 1;
  IF t.id IS NULL THEN RETURN jsonb_build_object('state', 'NONE'); END IF;
  SELECT f.start_date INTO v_start FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND t.as_of BETWEEN f.start_date AND f.end_date ORDER BY f.start_date LIMIT 1;
  IF v_accounts IS NULL THEN SELECT w.data -> 'accounts' INTO v_accounts FROM public.tfai_wave_report w WHERE w.company_id = p_company AND w.report_id = g.id AND w.state = 'USED' ORDER BY w.seq LIMIT 1; END IF;
  WITH n AS MATERIALIZED (SELECT DISTINCT ON (lower(q ->> 'key')) lower(q ->> 'key') AS k, lower(coalesce(q ->> 'name', q ->> 'key')) AS name FROM jsonb_array_elements(coalesce(v_accounts, '[]'::jsonb)) q),
  m AS (SELECT lower(btrim(l.account_code)) AS k, min(btrim(l.account_code)) AS account, sum(l.debit_minor - l.credit_minor)::bigint AS moved, coalesce(sum(l.debit_minor - l.credit_minor) FILTER (WHERE l.entry_date >= v_start), 0)::bigint AS year
          FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = g.id AND l.entry_date <= t.as_of GROUP BY 1),
  o AS (SELECT lower(btrim(e.key)) AS k, min(btrim(e.key)) AS account, bool_or(jsonb_typeof(e.value) = 'null') AS unknown, sum(CASE WHEN jsonb_typeof(e.value) = 'number' THEN (e.value #>> '{}')::bigint ELSE 0 END)::bigint AS opens FROM jsonb_each(public.tfai_wave_opens(p_company, g.id)) e GROUP BY 1),
  l AS MATERIALIZED (SELECT coalesce(m.k, o.k) AS k, coalesce(n.name, m.k, o.k) AS name, coalesce(m.account, o.account) AS account, coalesce(o.unknown, false) AS unknown, coalesce(o.opens, 0) + coalesce(m.moved, 0) AS amount, coalesce(m.year, 0) AS year
          FROM m FULL JOIN o ON o.k = m.k LEFT JOIN n ON n.k = coalesce(m.k, o.k)),
  b AS MATERIALIZED (SELECT lower(btrim(x.account_code)) AS k, lower(coalesce(nullif(btrim(x.account_name), ''), btrim(x.account_code))) AS name, min(btrim(x.account_code)) AS account, sum(x.debit_minor - x.credit_minor)::bigint AS amount
          FROM public.tfai_ledger_report_line x WHERE x.company_id = p_company AND x.report_id = t.id GROUP BY 1, 2),
  j AS MATERIALIZED (SELECT coalesce(l.account, b.account) AS account, l.k IS NULL AS only_trial, coalesce(l.unknown, false) AS unknown, coalesce(l.amount, 0) AS ledger, coalesce(l.year, 0) AS year, coalesce(b.amount, 0) AS trial
          FROM l FULL JOIN (SELECT x.*, coalesce((SELECT y.k FROM l y WHERE y.k = x.k LIMIT 1), (SELECT min(y.k) FROM l y WHERE y.name = x.name), x.k) AS at FROM b x) b ON b.at = l.k),  -- by its code, else by its name
  -- an account of income or cost begins each year at zero in a trial balance; what it held before stands there as the profit of earlier years
  p AS (SELECT coalesce(sum(j.ledger - j.year) FILTER (WHERE NOT j.unknown AND j.trial <> j.ledger AND j.trial = j.year), 0)::bigint AS earlier FROM j),
  d AS (SELECT j.* FROM j WHERE NOT j.only_trial AND NOT j.unknown AND j.trial NOT IN (j.ledger, j.year)),
  -- an account without any row in the period may be left out of the general ledger; it is named, it is no difference: rows that are missing break the days
  u AS (SELECT j.* FROM j CROSS JOIN p WHERE j.only_trial AND j.trial <> 0 AND j.trial <> p.earlier)
  SELECT jsonb_build_object('state', CASE WHEN EXISTS (SELECT 1 FROM d) THEN 'DIFFERS' ELSE 'SAME' END, 'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', q.account, 'ledger', q.ledger, 'trial', q.trial) ORDER BY q.account), '[]'::jsonb) FROM (SELECT * FROM d ORDER BY d.account LIMIT 50) q),
    'absent', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', q.account, 'trial', q.trial) ORDER BY q.account), '[]'::jsonb) FROM (SELECT * FROM u ORDER BY u.account LIMIT 50) q)) INTO v;
  RETURN v || jsonb_build_object('day', t.as_of, 'report_id', t.id);
END
$fn$;

-- The opening balances of a general ledger that was read, as debit less credit. The side of an account without movements is not printed: the trial balance
-- shows it, or the one choice of sides with which all openings together are zero; else it stays unknown.
CREATE FUNCTION public.tfai_wave_openings(p_company uuid, rd jsonb, p_sides jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a record;
  v jsonb := '{}'::jsonb;
  v_keys text[] := '{}';
  v_amounts bigint[] := '{}';
  v_sum bigint := 0;
  v_gap boolean := false;
  v_trial uuid;
  v_day date;
  v_hits int := 0;
  v_hit int;
  s bigint;
  c int;
BEGIN
  SELECT x.id, x.as_of INTO v_trial, v_day FROM public.tfai_ledger_report x JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.status <> 'WITHDRAWN' AND x.as_of = f.end_date
   WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of BETWEEN (rd ->> 'from')::date AND (rd ->> 'to')::date ORDER BY x.as_of DESC, x.seq DESC LIMIT 1;
  FOR a IN
    WITH m AS (SELECT (q ->> 'i')::int AS i, sum((q ->> 'dr')::bigint - (q ->> 'cr')::bigint) FILTER (WHERE (q ->> 'date')::date <= v_day)::bigint AS moved FROM jsonb_array_elements(rd -> 'rows') q GROUP BY 1),
    b AS (SELECT lower(btrim(l.account_code)) AS k, lower(btrim(l.account_name)) AS name, sum(l.debit_minor - l.credit_minor)::bigint AS amount FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = v_trial GROUP BY 1, 2)
    SELECT q ->> 'key' AS key, (q ->> 'open')::bigint AS opens, coalesce(m.moved, 0) AS moved, (SELECT b.amount FROM b WHERE b.k = lower(q ->> 'key') OR b.name = lower(q ->> 'name') ORDER BY b.k = lower(q ->> 'key') DESC LIMIT 1) AS trial
      FROM jsonb_array_elements(rd -> 'accounts') WITH ORDINALITY y (q, o) LEFT JOIN m ON m.i = (q ->> 'i')::int ORDER BY y.o LOOP
    s := CASE WHEN a.opens = 0 THEN 0 WHEN p_sides ->> a.key = 'DEBIT' THEN a.opens WHEN p_sides ->> a.key = 'CREDIT' THEN -a.opens
              WHEN a.opens + a.moved = a.trial THEN a.opens WHEN a.moved - a.opens = a.trial THEN -a.opens END;
    v := v || jsonb_build_object(a.key, s);
    v_sum := v_sum + coalesce(s, 0);
    IF a.opens IS NULL THEN v_gap := true; ELSIF s IS NULL THEN v_keys := v_keys || a.key; v_amounts := v_amounts || a.opens; END IF;
  END LOOP;
  c := cardinality(v_keys);
  IF NOT v_gap AND c BETWEEN 1 AND 12 THEN
    FOR i IN 0 .. (1 << c) - 1 LOOP
      s := v_sum;
      FOR j IN 1 .. c LOOP s := s + CASE WHEN (i >> (j - 1)) & 1 = 1 THEN -v_amounts[j] ELSE v_amounts[j] END; END LOOP;
      IF s = 0 THEN v_hits := v_hits + 1; v_hit := i; END IF;
    END LOOP;
    IF v_hits = 1 THEN
      FOR j IN 1 .. c LOOP v := v || jsonb_build_object(v_keys[j], CASE WHEN (v_hit >> (j - 1)) & 1 = 1 THEN -v_amounts[j] ELSE v_amounts[j] END); END LOOP;
    END IF;
  END IF;
  RETURN v;
END
$fn$;

-- What a new version changes against the one before, for the days that both cover (n: the new rows, as they are stored)
CREATE FUNCTION public.tfai_wave_changes(p_company uuid, p_before uuid, p_after uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT greatest(b.coverage_from, a.coverage_from) AS d1, least(b.coverage_to, a.coverage_to) AS d2, b.kind FROM public.tfai_ledger_report b JOIN public.tfai_ledger_report a ON a.company_id = p_company AND a.id = p_after WHERE b.company_id = p_company AND b.id = p_before),
  l AS MATERIALIZED (
    SELECT x.report_id = p_after AS new, x.line_no AS n, x.source_row AS row, x.entry_date AS day, btrim(x.account_code) AS account, btrim(x.description) AS text, x.debit_minor AS dr, x.credit_minor AS cr
      FROM d JOIN public.tfai_ledger_detail_line x ON x.company_id = p_company AND x.report_id IN (p_before, p_after) AND x.entry_date BETWEEN d.d1 AND d.d2 WHERE d.kind = 'GL_DETAIL'
    UNION ALL
    SELECT x.report_id = p_after, x.line_no, x.source_row, NULL, btrim(x.account_code), btrim(x.account_name), x.debit_minor, x.credit_minor FROM d JOIN public.tfai_ledger_report_line x ON x.company_id = p_company AND x.report_id IN (p_before, p_after) WHERE d.kind = 'TRIAL_BALANCE'),
  k AS (SELECT l.*, row_number() OVER (PARTITION BY l.new, l.day, lower(l.account), l.text, l.dr, l.cr ORDER BY l.n) AS nth FROM l),
  o AS (SELECT k.*, row_number() OVER (PARTITION BY k.new, k.day, lower(k.account), k.text ORDER BY k.n) AS place FROM k  -- a row that the other version does not have
         WHERE NOT EXISTS (SELECT 1 FROM k q WHERE q.new <> k.new AND q.day IS NOT DISTINCT FROM k.day AND lower(q.account) = lower(k.account) AND q.text = k.text AND q.dr = k.dr AND q.cr = k.cr AND q.nth = k.nth)),
  p AS (SELECT CASE WHEN b.n IS NULL THEN 'ADDED' WHEN a.n IS NULL THEN 'MISSING' ELSE 'CHANGED' END AS what, coalesce(a.day, b.day) AS day, coalesce(a.account, b.account) AS account, coalesce(a.text, b.text) AS text, a.row, b.dr - b.cr AS before, a.dr - a.cr AS after, coalesce(a.n, b.n) AS n
          FROM (SELECT * FROM o WHERE o.new) a FULL JOIN (SELECT * FROM o WHERE NOT o.new) b ON coalesce(b.day, '-infinity') = coalesce(a.day, '-infinity') AND lower(b.account) = lower(a.account) AND b.text = a.text AND b.place = a.place)
  SELECT jsonb_build_object('before', p_before, 'added', count(*) FILTER (WHERE p.what = 'ADDED'), 'missing', count(*) FILTER (WHERE p.what = 'MISSING'), 'changed', count(*) FILTER (WHERE p.what = 'CHANGED'),
    'rows', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(q) - 'n') ORDER BY q.day, q.account, q.n), '[]'::jsonb) FROM (SELECT * FROM p ORDER BY p.day, p.account, p.n LIMIT 200) q)) FROM p
$fn$;

-- What becomes of a report that was read. p_sure: a person confirmed the whole reading.
CREATE FUNCTION public.tfai_wave_put(p_company uuid, p_user bigint, p_source uuid, p_record uuid, p_medium text, p_cur text, rd jsonb, p_sure boolean) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  w public.tfai_wave_report;
  prev public.tfai_wave_report;
  r public.tfai_ledger_report;
  per public.tfai_fiscal_period;
  v_who bigint := coalesce(p_user, public.tfai_intake_owner(p_company));
  v_kind text := rd ->> 'kind';
  v_gl boolean := rd ->> 'kind' = 'GL_DETAIL';
  v_last date;
  ck jsonb;
  v_checks jsonb;
  v_state text;
  v_from date := (rd ->> 'from')::date;
  v_to date := (rd ->> 'to')::date;
  v_rows jsonb := '[]'::jsonb;
  v_opens jsonb;
  v_left jsonb;
  v_sha text;
  v_report uuid;
  v_changes jsonb;
  v_two jsonb;
  v_code text;
  v_id uuid;
  g record;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-wave:' || p_company, 0));
  SELECT * INTO w FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.source_id = p_source AND x.record_id IS NOT DISTINCT FROM p_record FOR UPDATE;
  IF w.state IN ('USED', 'KEPT', 'SAME') THEN RETURN w.id; END IF;
  SELECT (s.uploaded_at AT TIME ZONE 'America/Toronto')::date INTO v_last FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_source;
  per := public.tfai_folder_period(p_company, public.tfai_source_folder(p_company, p_source) ->> 'path');
  ck := public.tfai_wave_check(p_company, p_medium, per, v_last, rd);
  v_checks := ck -> 'checks';
  IF v_kind IN ('GL_DETAIL', 'TRIAL_BALANCE') THEN
    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('n', q -> 'n', 'row', q -> 'row', 'page', q -> 'page', 'line', q -> 'line', 'date', q -> 'date', 'account', CASE WHEN v_gl THEN rd #>> ARRAY['accounts', q ->> 'i', 'key'] ELSE q ->> 'account' END,
             'name', q -> 'name', 'text', q -> 'text', 'dr', q -> 'dr', 'cr', q -> 'cr', 'bal', q -> 'bal')) ORDER BY o), '[]'::jsonb) INTO v_rows FROM jsonb_array_elements(rd -> 'rows') WITH ORDINALITY y (q, o);
    SELECT encode(sha256(convert_to(concat_ws(E'\n', v_kind, v_from, v_to, p_cur, (SELECT string_agg(concat_ws('|', q ->> 'date', upper(q ->> 'account'), CASE WHEN v_gl THEN q ->> 'text' END, q ->> 'dr', q ->> 'cr'), E'\n' ORDER BY o) FROM jsonb_array_elements(v_rows) WITH ORDINALITY y (q, o)),
             (SELECT string_agg(concat_ws('|', upper(q ->> 'key'), q ->> 'open'), E'\n' ORDER BY o) FROM jsonb_array_elements(rd -> 'accounts') WITH ORDINALITY y (q, o))), 'UTF8')), 'hex') INTO v_sha;
  ELSE
    SELECT encode(sha256(convert_to(concat_ws(E'\n', v_kind, v_from, v_to, (SELECT string_agg((q -> 'cells')::text, E'\n' ORDER BY o) FROM jsonb_array_elements(rd -> 'rows') WITH ORDINALITY y (q, o))), 'UTF8')), 'hex') INTO v_sha;
  END IF;
  v_state := CASE WHEN v_checks @> '[{"result": "FAIL"}]' THEN 'STOPPED' WHEN p_medium = 'AI' AND NOT p_sure THEN 'WAITING' WHEN v_kind IN ('GL_DETAIL', 'TRIAL_BALANCE') THEN 'USED' ELSE 'KEPT' END;
  IF v_state IN ('USED', 'KEPT') THEN
    SELECT x.* INTO prev FROM public.tfai_wave_report x LEFT JOIN public.tfai_ledger_report z ON z.company_id = p_company AND z.id = x.report_id
     WHERE x.company_id = p_company AND x.kind = v_kind AND x.state = v_state AND x.source_id <> p_source
       AND CASE WHEN v_state = 'KEPT' THEN x.period_from IS NOT DISTINCT FROM v_from AND x.period_to IS NOT DISTINCT FROM v_to WHEN v_gl THEN x.period_from <= v_to AND x.period_to >= v_from ELSE x.period_to = v_to END
     ORDER BY z.seq DESC NULLS LAST, x.seq DESC LIMIT 1;
  END IF;
  IF v_state = 'USED' THEN
    BEGIN
      IF p_medium = 'CSV' THEN PERFORM public.tfai_source_use_do(p_company, p_source, 'LEDGER'); ELSE PERFORM public.tfai_reading_use_do(p_company, p_source, 'LEDGER'); END IF;
      IF v_gl THEN
        v_opens := public.tfai_wave_openings(p_company, rd, ck -> 'sides');
        v_to := greatest(least(v_to, v_last), v_from, (SELECT max((q ->> 'date')::date) FROM jsonb_array_elements(v_rows) q));  -- a report of a running year reaches to the day on which it came
        v_left := public.tfai_ledger_open_days(p_company, v_from, v_to, v_rows, v_opens, (SELECT coalesce(jsonb_object_agg(k, 'DEBIT'), '{}'::jsonb) FROM jsonb_object_keys(v_opens) k));
        IF v_left IS NOT NULL THEN v_rows := v_left -> 'rows'; v_opens := v_left -> 'openings'; v_from := (v_left ->> 'from')::date; v_to := (v_left ->> 'to')::date; END IF;
      END IF;
      IF prev.content_sha256 = v_sha AND (NOT v_gl OR (SELECT z.left_out FROM public.tfai_ledger_report z WHERE z.company_id = p_company AND z.id = prev.report_id) IS NOT DISTINCT FROM nullif(v_left -> 'left_out', 'null'::jsonb)) THEN
        v_state := 'SAME'; v_report := prev.report_id;
      ELSE
        v_report := gen_random_uuid();
        INSERT INTO public.tfai_ledger_report (company_id, id, kind, source_id, as_of, currency, columns, row_count, lines_sha256, imported_by_id, imported_at, coverage_from, coverage_to, asof_basis, record_id, openings, left_out)
        VALUES (p_company, v_report, v_kind, p_source, v_to, p_cur, jsonb_build_object('reader', 'WAVE@1', 'medium', p_medium), jsonb_array_length(v_rows), v_sha, v_who, public.tfai_clock(), CASE WHEN v_gl THEN v_from END, CASE WHEN v_gl THEN v_to END, 'EXPORT_HEADER', p_record, v_opens, v_left -> 'left_out');
        IF v_gl THEN
          INSERT INTO public.tfai_ledger_detail_line (company_id, report_id, line_no, source_row, entry_date, account_code, description, debit_minor, credit_minor, balance_minor)
          SELECT p_company, v_report, (q ->> 'n')::int, (q ->> 'row')::int, (q ->> 'date')::date, q ->> 'account', coalesce(q ->> 'text', ''), (q ->> 'dr')::bigint, (q ->> 'cr')::bigint, (q ->> 'bal')::bigint FROM jsonb_array_elements(v_rows) q;
        ELSE
          INSERT INTO public.tfai_ledger_report_line (company_id, report_id, line_no, source_row, account_code, account_name, debit_minor, credit_minor)
          SELECT p_company, v_report, (q ->> 'n')::int, (q ->> 'row')::int, q ->> 'account', coalesce(q ->> 'name', ''), (q ->> 'dr')::bigint, (q ->> 'cr')::bigint FROM jsonb_array_elements(v_rows) q;
        END IF;
        v_two := public.tfai_wave_second(p_company, v_report, rd -> 'accounts');
        IF v_two ->> 'state' = 'DIFFERS' THEN RAISE EXCEPTION 'E-LEDGER-BALANCE' USING ERRCODE = 'TFA01'; END IF;
        v_changes := CASE WHEN prev.report_id IS NOT NULL THEN public.tfai_wave_changes(p_company, prev.report_id, v_report) END;
        PERFORM public.tfai_audit(p_company, v_who, CASE WHEN v_gl THEN 'LEDGER_REPORT_IMPORTED' ELSE 'TRIAL_BALANCE_IMPORTED' END, 'ledger_report:' || v_report,
                                  jsonb_strip_nulls(jsonb_build_object('kind', CASE WHEN v_gl THEN v_kind END, 'source_id', p_source, 'as_of', v_to, 'rows', jsonb_array_length(v_rows), 'lines_sha256', v_sha)));
        IF v_gl THEN PERFORM public.tfai_ledger_account_snapshot_do(p_company, v_who, v_report); END IF;
      END IF;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN  -- nothing of the report stays
      GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT;
      v_state := 'STOPPED'; v_report := NULL; v_changes := NULL;
      v_checks := v_checks || CASE WHEN v_two ->> 'state' = 'DIFFERS' THEN jsonb_build_object('no', 6, 'result', 'FAIL', 'found', (SELECT jsonb_agg(jsonb_build_object('rule', 'SECOND', 'account', q -> 'account', 'day', v_two -> 'day', 'expected', q -> 'trial', 'found', q -> 'ledger') ORDER BY o) FROM jsonb_array_elements(v_two -> 'accounts') WITH ORDINALITY y (q, o)))
        ELSE jsonb_build_object('no', 0, 'result', 'FAIL', 'found', jsonb_build_array(jsonb_build_object('rule', v_code))) END;
    END;
  ELSIF v_state = 'KEPT' AND prev.content_sha256 = v_sha THEN v_state := 'SAME';
  END IF;
  v_id := coalesce(w.id, gen_random_uuid());
  INSERT INTO public.tfai_wave_report (company_id, id, source_id, record_id, medium, kind, title, company_name, period_from, period_to, basis, currency, state, checks, data, rows, pages, content_sha256, report_id, changes, read_at, confirmed_by_id, confirmed_at)
  VALUES (p_company, v_id, p_source, p_record, p_medium, v_kind, left(rd ->> 'title', 200), ck ->> 'company', (rd ->> 'from')::date, (rd ->> 'to')::date, rd ->> 'basis', p_cur, v_state, v_checks,
          jsonb_strip_nulls(jsonb_build_object('accounts', rd -> 'accounts', 'total', nullif(rd -> 'total', 'null'::jsonb), 'openings', CASE WHEN v_gl AND v_state = 'USED' THEN v_opens END)) || CASE WHEN v_state IN ('USED', 'SAME') THEN '{}'::jsonb ELSE jsonb_build_object('rd', rd) END,
          jsonb_array_length(rd -> 'rows'), (rd ->> 'pages')::int, v_sha, v_report, v_changes, public.tfai_clock(), CASE WHEN p_sure THEN v_who END, CASE WHEN p_sure THEN public.tfai_clock() END)
  ON CONFLICT (id) DO UPDATE SET kind = excluded.kind, title = excluded.title, company_name = excluded.company_name, period_from = excluded.period_from, period_to = excluded.period_to, basis = excluded.basis, currency = excluded.currency, medium = excluded.medium,
    state = excluded.state, checks = excluded.checks, data = excluded.data, rows = excluded.rows, pages = excluded.pages, content_sha256 = excluded.content_sha256, report_id = excluded.report_id, changes = excluded.changes, read_at = excluded.read_at,
    confirmed_by_id = excluded.confirmed_by_id, confirmed_at = excluded.confirmed_at;
  IF w.state IS DISTINCT FROM v_state THEN
    PERFORM public.tfai_audit(p_company, v_who, 'WAVE_REPORT_' || v_state, 'wave_report:' || v_id, jsonb_strip_nulls(jsonb_build_object('source_id', p_source, 'kind', v_kind, 'medium', p_medium, 'report_id', v_report,
      'rule', (SELECT q #>> '{found,0,rule}' FROM jsonb_array_elements(v_checks) q WHERE q ->> 'result' = 'FAIL' LIMIT 1))));
  END IF;
  IF v_kind = 'TRIAL_BALANCE' AND v_state = 'USED' THEN
    SELECT * INTO r FROM public.tfai_ledger_report z WHERE z.company_id = p_company AND z.id = v_report;
    -- a changed trial balance of a year whose return is filed: the filed year stays as it is, the change is raised
    IF prev.report_id IS NOT NULL AND (public.tfai_fiscal_period_at(p_company, r.as_of)).status = 'FINALIZED' THEN
      PERFORM public.tfai_intake_raise(p_company, 'POST_FINALIZATION_CHANGE', 'HIGH', 'FISCAL_PERIOD', (public.tfai_fiscal_period_at(p_company, r.as_of)).id, jsonb_build_object('trial_balance_id', r.id, 'previous_trial_balance_id', prev.report_id));
    END IF;
    -- it shows the side of openings that were unknown, and a general ledger that differed from the one before is tried again
    FOR g IN SELECT x.* FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.kind = 'GL_DETAIL' AND r.as_of BETWEEN x.period_from AND x.period_to ORDER BY x.seq LOOP
      IF g.state = 'USED' THEN
        UPDATE public.tfai_wave_report x SET data = x.data || jsonb_build_object('openings', q.v) FROM (
          SELECT jsonb_object_agg(e.key, CASE WHEN jsonb_typeof(e.value) <> 'null' THEN e.value ELSE coalesce((SELECT to_jsonb(CASE WHEN z.opens + z.moved = z.trial THEN z.opens WHEN z.moved - z.opens = z.trial THEN -z.opens END) FROM (
              SELECT (SELECT (y ->> 'open')::bigint FROM jsonb_array_elements(g.data -> 'accounts') y WHERE y ->> 'key' = e.key) AS opens,
                     (SELECT coalesce(sum(l.debit_minor - l.credit_minor), 0)::bigint FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = g.report_id AND lower(btrim(l.account_code)) = lower(e.key) AND l.entry_date <= r.as_of) AS moved,
                     (SELECT sum(l.debit_minor - l.credit_minor)::bigint FROM public.tfai_ledger_report_line l WHERE l.company_id = p_company AND l.report_id = r.id
                         AND (lower(btrim(l.account_code)) = lower(e.key) OR lower(btrim(l.account_name)) = (SELECT lower(y ->> 'name') FROM jsonb_array_elements(g.data -> 'accounts') y WHERE y ->> 'key' = e.key))) AS trial) z), 'null'::jsonb) END) AS v
            FROM jsonb_each(g.data -> 'openings') e) q
         WHERE x.company_id = p_company AND x.id = g.id AND q.v IS NOT NULL;
      ELSIF g.state = 'STOPPED' AND g.checks @> '[{"no": 6, "result": "FAIL"}]' THEN
        PERFORM public.tfai_wave_put(p_company, p_user, g.source_id, g.record_id, g.medium, g.currency, g.data -> 'rd', g.confirmed_at IS NOT NULL);
      END IF;
    END LOOP;
  END IF;
  RETURN v_id;
END
$fn$;

CREATE FUNCTION public.tfai_wave_currency(p_company uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT c.code FROM public.tfai_currency c WHERE c.code = (SELECT o.fields ->> 'functional_currency' FROM public.tfai_profile_current(p_company) o)), 'CAD')
$fn$;

-- A file of the folder of the ledger reports whose text has just come in. A report that is not known here stays with the files that wait; no fault of a report stops the intake.
CREATE FUNCTION public.tfai_wave_take(p_company uuid, p_source uuid, p_text text) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  rd jsonb;
  v_cur text;
BEGIN
  IF public.tfai_source_folder_kind(p_company, p_source) IS DISTINCT FROM 'LEDGER_REPORT' OR public.tfai_intake_owner(p_company) IS NULL THEN RETURN; END IF;
  v_cur := public.tfai_wave_currency(p_company);
  rd := public.tfai_wave_read(p_text, v_cur);
  IF rd ->> 'kind' IS NOT NULL THEN PERFORM public.tfai_wave_put(p_company, NULL, p_source, NULL, CASE WHEN starts_with(p_text, '#TFAI-PDF@1,') THEN 'PDF' ELSE 'CSV' END, v_cur, rd, false); END IF;
EXCEPTION WHEN SQLSTATE 'TFA01' OR data_exception THEN RETURN;
END
$fn$;

-- A PDF without text: it waits for the AI, and the program does not try it again
CREATE FUNCTION public.tfai_wave_picture(p_company uuid, p_source uuid, p_why text, p_pages int) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  INSERT INTO public.tfai_wave_report (company_id, source_id, medium, currency, state, checks, pages, read_at)
  VALUES (p_company, p_source, 'AI', public.tfai_wave_currency(p_company), 'WAITING', jsonb_build_array(jsonb_build_object('no', 0, 'result', 'NONE', 'found', jsonb_build_array(jsonb_build_object('rule', p_why)))), p_pages, public.tfai_clock())
  ON CONFLICT DO NOTHING
$fn$;

-- The reading that an AI handed in: the same reader and the same checks; what they cannot see, a person confirms
CREATE FUNCTION public.tfai_wave_reading(p_company uuid, p_record uuid) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b jsonb;
  h text[];
  v_text text;
  v_src uuid;
  rd jsonb;
BEGIN
  b := public.tfai_ledger_reading_do(p_company, jsonb_build_object('record_id', p_record));
  v_src := public.tfai_uuid(b ->> 'source_id');
  IF public.tfai_source_folder_kind(p_company, v_src) IS DISTINCT FROM 'LEDGER_REPORT' THEN RETURN; END IF;
  h := ARRAY(SELECT lower(btrim(q)) FROM unnest(public.tfai_csv_fields(split_part(b ->> 'body', E'\n', 1), ',')) q);
  IF NOT EXISTS (SELECT 1 FROM unnest(h) q WHERE q ~ '^debits?\M') OR NOT EXISTS (SELECT 1 FROM unnest(h) q WHERE q ~ '^credits?\M') OR b ->> 'account_code' IS NOT NULL THEN RETURN; END IF;  -- the way of the other reports
  SELECT E'#TFAI-PDF@1,1\n#PAGE,1,0,\n1,' || CASE WHEN EXISTS (SELECT 1 FROM unnest(h) q WHERE q ~ '^date') THEN 'Account Transactions' || E'\n1,Date Range: ' || coalesce(b ->> 'period_start', '?') || ' to ' || (b ->> 'as_of') ELSE E'Trial Balance\n1,As of ' || (b ->> 'as_of') END || E'\n'
         || string_agg(CASE WHEN q.o > 1 AND (b -> 'pages' ->> (q.o - 1)::int) IS DISTINCT FROM (b -> 'pages' ->> (q.o - 2)::int) THEN '#PAGE,' || coalesce(b -> 'pages' ->> (q.o - 1)::int, '1') || E',0,\n' ELSE '' END || coalesce(b -> 'pages' ->> (q.o - 1)::int, '1') || ',' || q.x, E'\n' ORDER BY q.o)
    INTO v_text FROM regexp_split_to_table(b ->> 'body', E'\n') WITH ORDINALITY q (x, o);
  rd := public.tfai_wave_read(v_text, b ->> 'currency');
  IF rd ->> 'kind' IS NULL THEN RETURN; END IF;
  UPDATE public.tfai_wave_report x SET record_id = p_record WHERE x.company_id = p_company AND x.source_id = v_src AND x.medium = 'AI' AND x.state IN ('WAITING', 'STOPPED');  -- a newer reading takes the place of one that was not used
  PERFORM public.tfai_wave_put(p_company, NULL, v_src, p_record, 'AI', b ->> 'currency', rd - 'pages', false);
EXCEPTION WHEN SQLSTATE 'TFA01' OR data_exception THEN RETURN;
END
$fn$;

-- A report that is only kept: where its period fits a fiscal year, its figures are compared with the transactions of that year. No fit is no difference.
CREATE FUNCTION public.tfai_wave_compare(p_company uuid, w public.tfai_wave_report) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_per uuid;
  v jsonb;
BEGIN
  IF w.state <> 'KEPT' OR w.kind NOT IN ('PROFIT_LOSS', 'BALANCE_SHEET', 'ACCOUNT_BALANCES', 'AR_AGING', 'AP_AGING') THEN RETURN jsonb_build_object('state', 'NONE'); END IF;
  SELECT f.id INTO v_per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date = w.period_to AND (w.kind <> 'PROFIT_LOSS' OR f.start_date = w.period_from)
     AND EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.account_code IS NULL AND r.coverage_from <= f.start_date AND r.coverage_to >= f.end_date) LIMIT 1;
  IF v_per IS NULL THEN RETURN jsonb_build_object('state', 'NO_PERIOD'); END IF;
  WITH l AS MATERIALIZED (  -- a line with a name and one amount; of an aging report the total of all
    SELECT y.o, lower(btrim(regexp_replace(q -> 'cells' ->> 0, '^[0-9]{3,8}\s*[-–:]?\s+', ''))) AS name, q -> 'cells' ->> 0 AS account,
           (SELECT array_agg(btrim(c.x) ORDER BY c.n) FROM jsonb_array_elements_text(q -> 'cells') WITH ORDINALITY c (x, n) WHERE c.n > 1 AND btrim(c.x) ~ '^[-($]*[0-9][0-9,]*\.[0-9]{2}\)?$') AS amounts
      FROM jsonb_array_elements(w.data #> '{rd,rows}') WITH ORDINALITY y (q, o)),
  b AS MATERIALIZED (SELECT x.*, c.special, c.name AS title FROM public.tfai_book_balance(p_company, v_per) x LEFT JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = x.account_id),
  k AS (
    SELECT l.o, b.account, public.tfai_report_minor(l.amounts[1], w.currency) AS shown,
           CASE WHEN b.grp IN ('LIABILITY', 'EQUITY', 'INCOME') THEN -1 ELSE 1 END * CASE WHEN w.kind = 'PROFIT_LOSS' THEN b.moved ELSE b.opening + b.moved END AS kept
      FROM l JOIN b ON l.name IN (lower(b.account), lower(b.title)) WHERE w.kind NOT IN ('AR_AGING', 'AP_AGING') AND cardinality(l.amounts) = 1 AND (w.kind <> 'PROFIT_LOSS' OR b.grp IN ('INCOME', 'EXPENSE'))
    UNION ALL
    SELECT l.o, z.account, public.tfai_report_minor(l.amounts[cardinality(l.amounts)], w.currency), z.kept
      FROM (SELECT * FROM l WHERE l.name ~ '^(grand )?total' AND l.amounts IS NOT NULL ORDER BY l.o DESC LIMIT 1) l
      JOIN (SELECT min(b.account) AS account, sum((b.opening + b.moved) * CASE w.kind WHEN 'AR_AGING' THEN 1 ELSE -1 END)::bigint AS kept FROM b WHERE b.special = CASE w.kind WHEN 'AR_AGING' THEN 'RECEIVABLE' ELSE 'PAYABLE' END HAVING count(*) > 0) z ON w.kind IN ('AR_AGING', 'AP_AGING'))
  SELECT jsonb_build_object('state', CASE WHEN count(*) FILTER (WHERE k.kept IS NOT NULL) = 0 THEN 'NONE' WHEN count(*) FILTER (WHERE k.shown <> k.kept) > 0 THEN 'DIFFERS' ELSE 'SAME' END, 'lines', count(k.kept),
           'accounts', coalesce(jsonb_agg(jsonb_build_object('account', k.account, 'report', k.shown, 'ledger', k.kept) ORDER BY k.o) FILTER (WHERE k.shown <> k.kept), '[]'::jsonb)) INTO v FROM k;
  RETURN v;
EXCEPTION WHEN SQLSTATE 'TFA01' THEN RETURN jsonb_build_object('state', 'NONE');
END
$fn$;

-- The rows of the general ledger that are dated before the first fiscal year, with the answer that the CPA or the owner gave
CREATE FUNCTION public.tfai_early_rows(p_company uuid) RETURNS TABLE (report_id uuid, line_no int, key text, entry_date date, account text, description text, debit bigint, credit bigint, nth int, answer text, ord bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH f AS MATERIALIZED (SELECT min(x.start_date) AS day FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN'),
  r AS MATERIALIZED (SELECT x.id, x.seq, upper(btrim(x.account_code)) AS account, x.coverage_from AS d1, x.coverage_to AS d2 FROM public.tfai_ledger_report x CROSS JOIN f WHERE x.company_id = p_company AND x.kind = 'GL_DETAIL' AND x.coverage_from < f.day AND x.coverage_to >= f.day),
  l AS (SELECT r.id, r.seq, d.line_no, d.entry_date, btrim(d.account_code) AS account, btrim(d.description) AS description, d.debit_minor AS debit, d.credit_minor AS credit,
               row_number() OVER (PARTITION BY d.entry_date, lower(btrim(d.account_code)), btrim(d.description), d.debit_minor, d.credit_minor ORDER BY r.seq, d.line_no)::int AS nth
          FROM r CROSS JOIN f JOIN public.tfai_ledger_detail_line d ON d.company_id = p_company AND d.report_id = r.id AND d.entry_date < f.day
         WHERE NOT EXISTS (SELECT 1 FROM r n WHERE n.seq > r.seq AND d.entry_date BETWEEN n.d1 AND n.d2 AND (n.account IS NULL OR n.account = upper(btrim(d.account_code)))))
  SELECT l.id, l.line_no, encode(sha256(convert_to(concat_ws('|', l.entry_date, lower(l.account), l.description, l.debit, l.credit, l.nth), 'UTF8')), 'hex'), l.entry_date, l.account, l.description, l.debit, l.credit, l.nth,
         (SELECT e.answer FROM public.tfai_early_row e WHERE e.company_id = p_company AND e.entry_date = l.entry_date AND lower(e.account) = lower(l.account) AND e.description = l.description AND e.debit_minor = l.debit AND e.credit_minor = l.credit AND e.nth = l.nth ORDER BY e.seq DESC LIMIT 1),
         row_number() OVER (ORDER BY l.entry_date, l.seq, l.line_no)
    FROM l
$fn$;

-- What the first fiscal year opens with, out of a report that reaches over its first day: the opening of the report and the rows before that day, without those
-- that the CPA counts to the year. Income and expenses of earlier days are retained earnings.
CREATE FUNCTION public.tfai_early_opening(p_company uuid, p_first date) RETURNS TABLE (name text, amount bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT x.id, x.seq FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'GL_DETAIL' AND p_first BETWEEN x.coverage_from AND x.coverage_to),
  e AS MATERIALIZED (SELECT * FROM public.tfai_early_rows(p_company)),
  o AS (SELECT DISTINCT ON (lower(btrim(q.key))) lower(btrim(q.key)) AS k, btrim(q.key) AS name, CASE WHEN jsonb_typeof(q.value) = 'number' THEN (q.value #>> '{}')::bigint END AS amount
          FROM r CROSS JOIN LATERAL jsonb_each(public.tfai_wave_opens(p_company, r.id)) q ORDER BY lower(btrim(q.key)), r.seq DESC),
  a AS (SELECT o.k, o.name, o.amount, 1 AS n FROM o UNION ALL SELECT lower(e.account), min(e.account), sum(e.debit - e.credit)::bigint, 1 FROM e WHERE e.answer IS DISTINCT FROM 'YEAR' GROUP BY 1),
  s AS (SELECT a.k, min(a.name) AS name, CASE WHEN bool_and(a.amount IS NOT NULL) THEN sum(a.amount)::bigint END AS amount FROM a GROUP BY 1)
  SELECT s.name, s.amount FROM s ORDER BY s.k
$fn$;

CREATE FUNCTION public.tfai_early_row_answer_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_n int;
  v_all boolean := coalesce(p ->> 'all' = 'true', false);
  v_first date;
  v_reason text;
  v_filed jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF p ->> 'answer' IS NULL OR p ->> 'answer' NOT IN ('YEAR', 'OPENING') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "answer", "allowed": ["YEAR", "OPENING"]}'); END IF;
  IF NOT v_all AND (jsonb_typeof(p -> 'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'rows') NOT BETWEEN 1 AND 2000) THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "rows"}'); END IF;
  SELECT min(f.start_date) INTO v_first FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN';
  IF public.tfai_year_locked(p_company, v_first) IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('period_end', public.tfai_year_locked(p_company, v_first))); END IF;
  v_reason := public.tfai_change_reason(p, true);
  v_filed := public.tfai_filed_of(p_company, ARRAY[v_first]);
  IF v_filed ? 'filed' AND v_reason IS NULL THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  INSERT INTO public.tfai_early_row (company_id, entry_date, account, description, debit_minor, credit_minor, nth, answer, answered_by_id, answered_at)
  SELECT p_company, e.entry_date, e.account, e.description, e.debit, e.credit, e.nth, p ->> 'answer', p_user, public.tfai_clock()
    FROM public.tfai_early_rows(p_company) e WHERE e.answer IS DISTINCT FROM p ->> 'answer' AND CASE WHEN v_all THEN e.answer IS NULL ELSE p -> 'rows' ? e.key END ORDER BY e.ord;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  IF v_n = 0 THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "rows"}'); END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'EARLY_ROWS_ANSWERED', 'early_row:' || v_n, jsonb_strip_nulls(jsonb_build_object('answer', p ->> 'answer', 'rows', v_n, 'reason', v_reason)));
  RETURN jsonb_build_object('answer', p ->> 'answer', 'rows', v_n) || v_filed;
END
$fn$;

-- One confirmation of a whole reading. The caller names the content that was shown.
CREATE FUNCTION public.tfai_ledger_reading_confirm_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  w public.tfai_wave_report;
  r public.tfai_extraction_record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-wave:' || p_company, 0));
  SELECT * INTO w FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'report_id') FOR UPDATE;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "report_id"}'); END IF;
  IF w.state <> 'WAITING' OR w.record_id IS NULL THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', '{"field": "report_id"}'); END IF;
  IF w.content_sha256 IS DISTINCT FROM p ->> 'content_sha256' THEN RAISE EXCEPTION 'E-VALUE-CHANGED' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO r FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.id = w.record_id FOR UPDATE;
  IF r.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
  UPDATE public.tfai_extracted_value v SET state = 'CONFIRMED', confirmed_by_id = p_user, confirmed_at = public.tfai_clock(), confirmed_sha256 = v.value_sha256, confirmed_record_sha256 = r.values_sha256
   WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED');
  PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_READING_CONFIRMED', 'wave_report:' || w.id, jsonb_build_object('record_id', r.id, 'rows', w.rows, 'content_sha256', w.content_sha256));
  PERFORM public.tfai_wave_put(p_company, p_user, w.source_id, w.record_id, 'AI', w.currency, w.data -> 'rd', true);
  SELECT * INTO w FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.id = w.id;
  RETURN jsonb_strip_nulls(jsonb_build_object('report_id', w.id, 'state', w.state, 'rows', w.rows, 'checks', w.checks));
END
$fn$;

-- One press for the whole year: every file that waits in its Inbox folder is accepted, what stopped is tried again, and the pictures go to the AI.
-- What is processed already is not touched, so the press can be repeated at any time.
CREATE FUNCTION public.tfai_year_import_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  w public.tfai_wave_report;
  v_no int;
  v_files int := 0;
  v_again int := 0;
  v_solved int := 0;
  v_filed jsonb := '{}'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  per := public.tfai_output_period(p_company, p);
  v_no := public.tfai_fiscal_year_no(per);
  IF public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('year', v_no, 'period_end', per.end_date)); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_inbox_pick(p_company, jsonb_build_object('year', v_no::text)) f WHERE f.gone_at IS NULL AND f.state = 'WAITING' AND NOT public.tfai_inbox_receipt(p_company, f.file_id, NULL)) THEN
    v_filed := public.tfai_inbox_decide_do(p_company, p_user, jsonb_build_object('decision', 'ACCEPT', 'all', true, 'year', v_no::text) || jsonb_strip_nulls(jsonb_build_object('reason', p -> 'reason', 'reason_code', p -> 'reason_code')));
    v_files := (v_filed ->> 'files')::int;
  END IF;
  PERFORM public.tfai_inbox_order_reading(p_company);
  FOR w IN SELECT x.* FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.state = 'STOPPED' AND x.data ? 'rd' AND (public.tfai_source_folder(p_company, x.source_id) ->> 'year')::int = v_no ORDER BY x.seq LOOP
    v_again := v_again + 1;
    PERFORM public.tfai_wave_put(p_company, p_user, w.source_id, w.record_id, w.medium, w.currency, w.data -> 'rd', w.confirmed_at IS NOT NULL);
    IF EXISTS (SELECT 1 FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.id = w.id AND x.state <> 'STOPPED') THEN v_solved := v_solved + 1; END IF;
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'YEAR_IMPORT', 'fiscal_period:' || per.id, jsonb_build_object('fiscal_year', v_no, 'files', v_files, 'again', v_again, 'solved', v_solved));
  RETURN jsonb_build_object('fiscal_year', v_no, 'files', v_files, 'again', v_again, 'solved', v_solved) || (v_filed - ARRAY['decision', 'files']);
END
$fn$;

CREATE FUNCTION public.tfai_wave_json(p_company uuid, w public.tfai_wave_report) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('report_id', w.id, 'source_id', w.source_id, 'name', s.original_filename, 'copy_file_id', s.copy_file_id, 'medium', w.medium, 'kind', w.kind, 'title', w.title, 'company', w.company_name,
    'from', w.period_from, 'to', w.period_to, 'basis', w.basis, 'currency', w.currency, 'state', w.state, 'rows', w.rows, 'pages', w.pages, 'content_sha256', w.content_sha256, 'ledger_report_id', w.report_id, 'read_at', w.read_at, 'confirmed_at', w.confirmed_at,
    'checks', w.checks, 'changes', w.changes, 'left_out', CASE WHEN w.state = 'USED' THEN (SELECT r.left_out FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.id = w.report_id) END,
    'unread', CASE WHEN w.medium = 'AI' AND w.record_id IS NULL THEN true END,
    'second', CASE WHEN w.kind = 'GL_DETAIL' AND w.state = 'USED' THEN public.tfai_wave_second(p_company, w.report_id) END, 'compare', CASE WHEN w.state = 'KEPT' THEN public.tfai_wave_compare(p_company, w) END))
    FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = w.source_id
$fn$;

CREATE FUNCTION public.tfai_year_import_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  w public.tfai_wave_report;
  v_no int;
  v_at int := 0;
  v_rows jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'after_line' THEN
    IF NOT public.tfai_intake_int(p -> 'after_line', 0, 10000000) THEN PERFORM public.tfai_refuse('E-INPUT-NUMBER', '{"field": "after_line"}'); END IF;
    v_at := (p ->> 'after_line')::int;
  END IF;
  IF p ? 'report_id' THEN  -- one report with its lines as they were read
    SELECT * INTO w FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'report_id');
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "report_id"}'); END IF;
    SELECT coalesce(jsonb_agg(CASE WHEN q ? 'i' THEN q - 'i' || jsonb_build_object('account', w.data #> ARRAY['rd', 'accounts', q ->> 'i', 'key']) ELSE q END ORDER BY o), '[]'::jsonb) INTO v_rows
      FROM (SELECT y.q, y.o FROM jsonb_array_elements(w.data #> '{rd,rows}') WITH ORDINALITY y (q, o) WHERE y.o > v_at ORDER BY y.o LIMIT 500) z;
    RETURN jsonb_build_object('report', public.tfai_wave_json(p_company, w), 'accounts', coalesce(w.data -> 'accounts', '[]'::jsonb), 'lines', v_rows, 'next', CASE WHEN jsonb_array_length(v_rows) = 500 THEN v_at + 500 END);
  END IF;
  per := public.tfai_output_period(p_company, p);
  v_no := public.tfai_fiscal_year_no(per);
  RETURN jsonb_build_object('fiscal_year', v_no, 'period_end', per.end_date, 'locked', public.tfai_year_locked(p_company, per.end_date) IS NOT NULL,
    -- every file of the year: found = processed + waiting + refused
    'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('kind', k.kind, 'found', k.found, 'processed', k.processed, 'waiting', k.found - k.processed - k.refused, 'refused', k.refused, 'names', k.names) ORDER BY k.kind), '[]'::jsonb) FROM (
        SELECT z.kind, count(*) AS found, count(*) FILTER (WHERE z.state = 'PROCESSED') AS processed, count(*) FILTER (WHERE z.state = 'REFUSED') AS refused, jsonb_agg(jsonb_build_object('name', z.name, 'state', z.state, 'reason', z.reason) ORDER BY z.state DESC, z.name) AS names
          FROM (SELECT coalesce(public.tfai_folder_hint(f.folder) ->> 'kind', 'OTHER') AS kind, f.name, f.reason,
                       CASE WHEN public.tfai_inbox_receipt(p_company, f.file_id, f.revision) THEN 'PROCESSED' WHEN f.state IN ('REJECTED', 'CORRECTION') OR public.tfai_inbox_receipt(p_company, f.file_id, NULL) THEN 'REFUSED' ELSE 'WAITING' END AS state
                  FROM public.tfai_inbox_pick(p_company, jsonb_build_object('year', v_no::text)) f WHERE f.gone_at IS NULL) z GROUP BY z.kind) k),
    'reports', (SELECT coalesce(jsonb_agg(public.tfai_wave_json(p_company, x) ORDER BY x.state = 'STOPPED' DESC, x.state = 'WAITING' DESC, x.kind, x.seq DESC), '[]'::jsonb) FROM public.tfai_wave_report x WHERE x.company_id = p_company AND (public.tfai_source_folder(p_company, x.source_id) ->> 'year')::int = v_no),
    'not_known', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', f.source_id, 'name', f.name, 'copy_file_id', f.copy_file_id)), '[]'::jsonb) FROM public.tfai_ledger_files_open(p_company, per.start_date, per.end_date) f
                    WHERE NOT EXISTS (SELECT 1 FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.source_id = f.source_id)),
    'early', CASE WHEN per.start_date = (SELECT min(f.start_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN') THEN
        (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', e.key, 'day', e.entry_date, 'account', e.account, 'text', e.description, 'debit', e.debit, 'credit', e.credit, 'answer', e.answer)) ORDER BY e.ord), '[]'::jsonb) FROM (SELECT * FROM public.tfai_early_rows(p_company) q ORDER BY q.ord LIMIT 1000) e) ELSE '[]'::jsonb END,
    -- files that wait for the AI, and since when: it may not answer, and nothing is lost by that
    'reading', (SELECT jsonb_build_object('files', count(*), 'since', min(t.created_at)) FROM public.tfai_work_task t CROSS JOIN LATERAL jsonb_array_elements(t.pins -> 'sources') q
                 WHERE t.company_id = p_company AND t.state NOT IN ('DONE', 'CANCELLED', 'TIMED_OUT') AND (public.tfai_source_folder(p_company, public.tfai_uuid(q ->> 'source_id')) ->> 'year')::int = v_no
                   AND NOT EXISTS (SELECT 1 FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.source_id = public.tfai_uuid(q ->> 'source_id'))));
END
$fn$;

-- The remark for the trial balance paper and the difference report: a general ledger of this year without a trial balance of its last day, or one that does not agree with it
CREATE FUNCTION public.tfai_wave_remark(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (code text, report_id uuid, name text, day date, accounts jsonb)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE v.s ->> 'state' WHEN 'NONE' THEN 'NO_SECOND_REPORT' ELSE 'SECOND_REPORT_DIFFERS' END, w.id, s.original_filename, (v.s ->> 'day')::date, v.s -> 'accounts'
    FROM (SELECT x.* FROM public.tfai_wave_report x JOIN public.tfai_ledger_report z ON z.company_id = p_company AND z.id = x.report_id WHERE x.company_id = p_company AND x.kind = 'GL_DETAIL' AND x.state = 'USED'
             AND z.coverage_from <= per.end_date AND z.coverage_to >= per.start_date ORDER BY z.seq DESC LIMIT 1) w
    JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = w.source_id CROSS JOIN LATERAL (SELECT public.tfai_wave_second(p_company, w.report_id) AS s) v WHERE v.s ->> 'state' IN ('NONE', 'DIFFERS')
$fn$;

-- The trial balance paper of a year whose general ledger is there and whose trial balance is not: the balances of the ledger, and the remark
CREATE FUNCTION public.tfai_wave_trial(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_cpa_spec(p_company, per, 'Trial balance', ARRAY['Balances of the general ledger on ' || per.end_date || ', from the file ' || m.name || '.', 'Checked without a second report: ' || m.name || '.',
      CASE WHEN b.unknown THEN 'The opening balance of some accounts is not known, so their balance is empty.' WHEN b.off = 0 THEN 'Debits equal credits.' ELSE 'Debits and credits differ by ' || public.tfai_minor_decimal(b.off, 'CAD') || '.' END],
    jsonb_build_array(public.tfai_cost_sheet('Trial balance', 'Account:TEXT|GIFI:TEXT|Debit:MONEY+|Credit:MONEY+|CPA entries, debit less credit:MONEY+|Balance, debit less credit:MONEY+', b.rows)),
    '[{"figure": "Debit, credit", "sources": "The general ledger exported from the ledger: opening balance and entries of the fiscal year", "rule": "TFAI-NVR-002, R-070"}]'::jsonb)
    FROM (SELECT q.name FROM public.tfai_wave_remark(p_company, per) q WHERE q.code = 'NO_SECOND_REPORT') m
    CROSS JOIN LATERAL (SELECT jsonb_agg(jsonb_build_array(x.account, coalesce(x.gifi_code, ''), CASE WHEN x.opening IS NOT NULL THEN greatest(x.opening + x.moved, 0) END, CASE WHEN x.opening IS NOT NULL THEN greatest(-x.opening - x.moved, 0) END, x.adjusted, x.closing) ORDER BY x.account) AS rows, sum(x.opening + x.moved)::bigint AS off, bool_or(x.opening IS NULL) AS unknown
                          FROM public.tfai_book_balance(p_company, per.id) x WHERE x.opening + x.moved IS DISTINCT FROM 0 OR x.adjusted <> 0) b
   WHERE b.rows IS NOT NULL
$fn$;

-- a PDF of the folder of the ledger reports that the reader of the agent has not tried yet
CREATE FUNCTION public.tfai_wave_due(p_company uuid, p_source uuid, p_media text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT p_media = 'application/pdf' AND coalesce(public.tfai_source_folder_kind(p_company, p_source) = 'LEDGER_REPORT', false) AND NOT EXISTS (SELECT 1 FROM public.tfai_wave_report x WHERE x.company_id = p_company AND x.source_id = p_source)
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
