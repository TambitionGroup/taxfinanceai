-- Go-live 1, first correction from the test with a real year (TFAI-DEC-NEXT-005): the PDF "Account Transactions" as Wave really prints it, a report that
-- was stopped is read again from its text, the currencies of the Bank of Canada, and arguments that were published as text but are numbers or lists.

-- 1. The currencies whose rate the Bank of Canada publishes every business day (Valet API, group FX_RATES_DAILY, read 2026-12-28); the places are those of ISO 4217.
INSERT INTO public.tfai_currency (code, exponent, name, table_version) VALUES
  ('AUD', 2, 'Australian dollar', 2), ('BRL', 2, 'Brazilian real', 2), ('CHF', 2, 'Swiss franc', 2), ('CNY', 2, 'Chinese renminbi', 2),
  ('HKD', 2, 'Hong Kong dollar', 2), ('IDR', 2, 'Indonesian rupiah', 2), ('INR', 2, 'Indian rupee', 2), ('KRW', 0, 'South Korean won', 2),
  ('MXN', 2, 'Mexican peso', 2), ('MYR', 2, 'Malaysian ringgit', 2), ('NOK', 2, 'Norwegian krone', 2), ('NZD', 2, 'New Zealand dollar', 2),
  ('PEN', 2, 'Peruvian new sol', 2), ('PLN', 2, 'Polish zloty', 2), ('SEK', 2, 'Swedish krona', 2), ('SGD', 2, 'Singapore dollar', 2),
  ('THB', 2, 'Thai baht', 2), ('TRY', 2, 'Turkish lira', 2), ('TWD', 2, 'Taiwanese dollar', 2), ('ZAR', 2, 'South African rand', 2);
-- one question to the Bank holds every currency in use: more than twenty are possible now
ALTER TABLE public.tfai_fx_request DROP CONSTRAINT tfai_fx_request_currencies_check, ADD CONSTRAINT tfai_fx_request_currencies_check CHECK (cardinality(currencies) BETWEEN 1 AND 60);

-- 2. The reader. Below the name of each account stands its group; at the top of a page both are printed again; the amount of "Balance Change" stands on the next
-- line, then a line without an amount; two lines at the foot of each page. MYR and THB were not published from 2020 to April 2026, PLN is new since then.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_wave_read(text,text)',
$a$  v_rule text;
BEGIN
$a$,
$a$  v_rule text;
  v_group text;              -- "Under: Asset > Cash and Bank": the group that the PDF prints below the name of an account
  v_under boolean := false;  -- the report has such lines
  v_was text; v_now text;    -- what the line before was, and what this one is
  v_head text;
  b_two boolean := false;    -- two headings one below the other
  v_top boolean := false; b_top boolean := false;  -- the first line of a page
  v_wait boolean := false;   -- "Balance Change" whose amount stands on the next line
  b_sum boolean;
BEGIN
$a$],
    ['public.tfai_wave_read(text,text)',
$a$      v_pages := v_pages + 1;
$a$,
$a$      v_pages := v_pages + 1; v_top := true;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$    m := regexp_match(t, '^page ([0-9]+) of ([0-9]+)$', 'i');
    IF m IS NOT NULL THEN v_said := m[2]::int; CONTINUE; END IF;
$a$,
$a$    m := regexp_match(t, '^page ([0-9]{1,5}) ?(?:of|/) ?([0-9]{1,5})$', 'i');
    -- the two lines at the foot of a page: "Account Transactions - <company> Created on <day>" and "Date Range: <day> to <day> Page 1 / 85"
    IF m IS NULL AND v_kind IS NOT NULL THEN m := regexp_match(t, '^date range\M.*\mpage ([0-9]{1,5}) ?(?:of|/) ?([0-9]{1,5})$', 'i'); END IF;
    IF m IS NOT NULL THEN v_said := m[2]::int; CONTINUE; END IF;
    CONTINUE WHEN v_kind IS NOT NULL AND starts_with(lower(t), lower(v_title)) AND t ~* '\m(created|generated|printed) on\M.*[0-9]{4}$';
$a$],
    ['public.tfai_wave_read(text,text)',
$a$    s_lab := coalesce(s_lab, '');
$a$,
$a$    s_lab := coalesce(s_lab, '');
    IF v_kind = 'GL_DETAIL' THEN
      b_top := v_top; v_top := false;
      IF v_group IS NOT NULL AND s_lab <> v_group AND strpos(s_lab, v_group) > 0 THEN  -- at the top of a page the group can run into the line below it
        s_lab := btrim(regexp_replace(replace(s_lab, v_group, ' '), '\s+', ' ', 'g'));
        IF starts_with(s_text, v_group) THEN s_text := btrim(substr(s_text, length(v_group) + 1)); END IF;
      END IF;
    END IF;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$    v := CASE WHEN d IS NOT NULL THEN 'ROW' WHEN s_lab ~* '(starting|opening|beginning) balance' THEN 'OPEN' WHEN s_lab ~* '\mtotals?\M|(ending|closing) balance' AND s_dr || s_cr || s_bal <> '' THEN 'TOTAL'
              WHEN s_lab ~* '(balance|net) (change|movement)' THEN 'CHANGE' WHEN s_dr || s_cr || s_bal = '' THEN 'HEAD' END;
    IF v IS NULL THEN v_rule := CASE WHEN s_date ~ '[0-9]' THEN 'DATE' ELSE 'UNDATED' END; EXIT; END IF;
$a$,
$a$    b_sum := s_dr || s_cr || s_bal <> '';
    v := CASE WHEN d IS NOT NULL THEN 'ROW' WHEN s_lab ~* '^under: ?\S' AND NOT b_sum THEN 'UNDER' WHEN s_lab ~* '^difference between (starting|opening|beginning) and (ending|closing) balances?$' THEN 'DIFFERENCE'
              WHEN v_wait AND s_dr || s_cr = '' AND s_bal <> '' AND (s_lab = '' OR s_lab = v_group) THEN 'CHANGE'
              -- with groups the words alone are a label; words more without an amount are the name of an account
              WHEN s_lab ~* '(starting|opening|beginning) balance' AND (b_sum OR NOT v_under OR s_lab ~* '^(starting|opening|beginning) balance$') THEN 'OPEN' WHEN s_lab ~* '\mtotals?\M|(ending|closing) balance' AND b_sum THEN 'TOTAL'
              WHEN s_lab ~* '(balance|net) (change|movement)' AND (b_sum OR NOT v_under OR s_lab ~* '^(balance|net) (change|movement)$') THEN 'CHANGE' WHEN NOT b_sum THEN 'HEAD' END;
    IF v IS NULL THEN v_rule := CASE WHEN s_date ~ '[0-9]' THEN 'DATE' ELSE 'UNDATED' END; EXIT; END IF;
    v_was := v_now; v_now := v;
    IF v = 'UNDER' THEN  -- it belongs to the one heading right above it; a name on two lines is not put together
      IF NOT a_on OR b_two OR (v_was IS DISTINCT FROM 'HEAD' AND s_lab IS DISTINCT FROM v_group) THEN v_rule := 'UNDATED'; EXIT; END IF;
      v_group := s_lab; v_under := true;
      CONTINUE;
    END IF;
    CONTINUE WHEN v = 'DIFFERENCE';
$a$],
    ['public.tfai_wave_read(text,text)',
$a$s_name := left(coalesce(m[2], s_lab), 120);
    ELSE
$a$,
$a$s_name := left(coalesce(m[2], s_lab), 120);
      IF v_was = 'UNDER' AND s_name IS DISTINCT FROM a_name AND a_rows = 0 AND a_open IS NULL AND NOT a_total THEN v_rule := 'UNDATED'; EXIT; END IF;  -- the group on two lines
      b_two := coalesce(v_was = 'HEAD' AND (b_two OR s_lab <> v_head), false); v_head := s_lab;
    ELSE
$a$],
    ['public.tfai_wave_read(text,text)',
$a$(v = 'HEAD' AND a_total AND a_rows + coalesce(a_open, 0) <> 0)) THEN$a$,
$a$(v = 'HEAD' AND a_total AND a_rows + coalesce(a_open, 0) <> 0
        AND NOT (v_under AND b_top AND s_name IS NOT DISTINCT FROM a_name))) THEN  -- the name again at the top of a page: the account goes on, also between its total and its balance change$a$],
    ['public.tfai_wave_read(text,text)',
$a$a_rows := 0; a_total := false;
$a$,
$a$a_rows := 0; a_total := false; v_group := NULL; v_wait := false;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$      a_change := coalesce(x_bal, CASE WHEN s_dr || s_cr <> '' THEN x_dr - x_cr END);
$a$,
$a$      a_change := coalesce(x_bal, CASE WHEN s_dr || s_cr <> '' THEN x_dr - x_cr END, a_change);
      v_wait := a_change IS NULL;
$a$],
    ['public.tfai_year_import_do(uuid,bigint,jsonb)',
$a$w.medium, w.currency, w.data -> 'rd', w.confirmed_at$a$,
$a$w.medium, w.currency, coalesce((  -- the text that is held is read again: the program may have learned the layout since
      SELECT public.tfai_wave_read(b.body, w.currency) FROM public.tfai_source_record s JOIN public.tfai_source_text b ON b.company_id = s.company_id AND b.sha256 = s.extracted_text_sha256
       WHERE w.medium <> 'AI' AND s.company_id = p_company AND s.id = w.source_id), w.data -> 'rd'), w.confirmed_at$a$],
    ['public.tfai_fx_published()',
$a$  VALUES ('EUR', date '2017-01-03'), ('GBP', date '2017-01-03'), ('JPY', date '2017-01-03'), ('USD', date '2017-01-03')$a$,
$a$  VALUES ('AUD', date '2017-01-03'), ('BRL', date '2017-01-03'), ('CHF', date '2017-01-03'), ('CNY', date '2017-01-03'), ('EUR', date '2017-01-03'), ('GBP', date '2017-01-03'),
         ('HKD', date '2017-01-03'), ('IDR', date '2017-01-03'), ('INR', date '2017-01-03'), ('JPY', date '2017-01-03'), ('KRW', date '2017-01-03'), ('MXN', date '2017-01-03'),
         ('MYR', date '2026-05-01'), ('NOK', date '2017-01-03'), ('NZD', date '2017-01-03'), ('PEN', date '2017-01-03'), ('PLN', date '2026-05-01'), ('SEK', date '2017-01-03'),
         ('SGD', date '2017-01-03'), ('THB', date '2026-05-01'), ('TRY', date '2017-01-03'), ('TWD', date '2017-01-03'), ('USD', date '2017-01-03'), ('ZAR', date '2017-01-03')$a$],
    ['public.tfai_extracted_value_insert()', $a$NEW.value := public.tfai_mask_digits(NEW.value);$a$, $a$NEW.value := public.tfai_mask_name(NEW.value);$a$],
    ['public.tfai_extraction_submit_do(uuid,bigint,jsonb)', $a$v_value := public.tfai_mask_digits(v_value);$a$, $a$v_value := public.tfai_mask_name(v_value);$a$],
    ['public.tfai_invoice_reread(uuid,bigint,public.tfai_extraction_record,text,text,jsonb)', $a$THEN public.tfai_mask_digits(q.value) ELSE$a$, $a$THEN public.tfai_mask_name(q.value) ELSE$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;
-- the name of a numbered company keeps its number: 8 to 10 digits, a province or Canada, and the legal form. Any other run of 8 or more digits in the value is masked as
-- before. Only the values that are read from a document use it: tfai_mask_digits() is part of the registered parser of statements and stays as it is.
CREATE FUNCTION public.tfai_mask_name(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k constant text := '(?<![0-9])(?<![0-9][ -])(?:[0-9]{8,10}|[0-9]{4}-[0-9]{4}) (?:[Oo][Nn][Tt][Aa][Rr][Ii][Oo]|[Cc][Aa][Nn][Aa][Dd][Aa]|[Qq][Uu][Éé][Bb][Ee][Cc]|[Qq][Uu][Ee][Bb][Ee][Cc]|[Aa][Ll][Bb][Ee][Rr][Tt][Aa]|[Mm][Aa][Nn][Ii][Tt][Oo][Bb][Aa]|[Ss][Aa][Ss][Kk][Aa][Tt][Cc][Hh][Ee][Ww][Aa][Nn]|[Nn][Oo][Vv][Aa] [Ss][Cc][Oo][Tt][Ii][Aa]|[Nn][Ee][Ww] [Bb][Rr][Uu][Nn][Ss][Ww][Ii][Cc][Kk]|[Bb]\.[Cc]\.|[Bb][Cc]),? (?:[Ii][Nn][Cc]|[Ii][Nn][Cc][Oo][Rr][Pp][Oo][Rr][Aa][Tt][Ee][Dd]|[Ll][Tt][Dd]|[Ll][Ii][Mm][Ii][Tt][Ee][Dd]|[Ll][Tt][Ee][Ee]|[Ll][Tt][Éé][Ee]|[Ll][Ii][Mm][Ii][Tt][Éé][Ee]|[Cc][Oo][Rr][Pp]|[Cc][Oo][Rr][Pp][Oo][Rr][Aa][Tt][Ii][Oo][Nn]|[Uu][Ll][Cc])(?![0-9A-Za-z])';
  pieces text[] := regexp_split_to_array(coalesce(p, ''), k);
  kept text[];
  v_out text;
BEGIN
  SELECT coalesce(array_agg(x[1] ORDER BY n), '{}') INTO kept FROM regexp_matches(coalesce(p, ''), '(' || k || ')', 'g') WITH ORDINALITY t(x, n);
  v_out := public.tfai_mask_digits(pieces[1]);
  FOR i IN 1 .. cardinality(kept) LOOP
    v_out := v_out || kept[i] || public.tfai_mask_digits(pieces[i + 1]);
  END LOOP;
  RETURN v_out;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_mask_name(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_mask_name(text) TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- 3. The types of arguments: the database takes a number or a list, and the catalogue said text, so an AI host could not send it.
UPDATE public.tfai_tool SET types = types || '{"fiscal_year": {"type": "integer"}}' WHERE name IN ('check_list', 'invoice_documents', 'ledger_papers', 'office_area_list', 'office_area_set', 'year_check', 'year_files', 'year_lock_list', 'year_lock_set', 'year_review', 'year_review_set');
UPDATE public.tfai_tool SET types = types || '{"after_line": {"type": "integer"}}' WHERE name = 'ledger_papers';
UPDATE public.tfai_tool SET types = types || '{"files": {"type": "array"}}' WHERE name = 'inbox_decide';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 79;
UPDATE public.tfai_instance SET schema_head = 79;
