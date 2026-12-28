-- The way back of real_reports_out.sql. It is refused while a record uses one of the new currencies.
DO $cur$ BEGIN
  DELETE FROM public.tfai_currency WHERE code IN ('AUD', 'BRL', 'CHF', 'CNY', 'HKD', 'IDR', 'INR', 'KRW', 'MXN', 'MYR', 'NOK', 'NZD', 'PEN', 'PLN', 'SEK', 'SGD', 'THB', 'TRY', 'TWD', 'ZAR');
EXCEPTION WHEN foreign_key_violation THEN RAISE EXCEPTION 'E-CURRENCY-HISTORY: a record uses a currency that this step brought';
END $cur$;
ALTER TABLE public.tfai_fx_request DROP CONSTRAINT tfai_fx_request_currencies_check, ADD CONSTRAINT tfai_fx_request_currencies_check CHECK (cardinality(currencies) BETWEEN 1 AND 20);
UPDATE public.tfai_tool SET types = types - 'fiscal_year' WHERE name IN ('check_list', 'invoice_documents', 'ledger_papers', 'office_area_list', 'office_area_set', 'year_check', 'year_files', 'year_lock_list', 'year_lock_set', 'year_review', 'year_review_set');
UPDATE public.tfai_tool SET types = types - 'after_line' WHERE name = 'ledger_papers';
UPDATE public.tfai_tool SET types = types - 'files' WHERE name = 'inbox_decide';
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
  v_group text;              -- "Under: Asset > Cash and Bank": the group that the PDF prints below the name of an account
  v_under boolean := false;  -- the report has such lines
  v_was text; v_now text;    -- what the line before was, and what this one is
  v_head text;
  b_two boolean := false;    -- two headings one below the other
  v_top boolean := false; b_top boolean := false;  -- the first line of a page
  v_wait boolean := false;   -- "Balance Change" whose amount stands on the next line
  b_sum boolean;
BEGIN
$a$,
$a$  v_rule text;
BEGIN
$a$],
    ['public.tfai_wave_read(text,text)',
$a$      v_pages := v_pages + 1; v_top := true;
$a$,
$a$      v_pages := v_pages + 1;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$    m := regexp_match(t, '^page ([0-9]{1,5}) ?(?:of|/) ?([0-9]{1,5})$', 'i');
    -- the two lines at the foot of a page: "Account Transactions - <company> Created on <day>" and "Date Range: <day> to <day> Page 1 / 85"
    IF m IS NULL AND v_kind IS NOT NULL THEN m := regexp_match(t, '^date range\M.*\mpage ([0-9]{1,5}) ?(?:of|/) ?([0-9]{1,5})$', 'i'); END IF;
    IF m IS NOT NULL THEN v_said := m[2]::int; CONTINUE; END IF;
    CONTINUE WHEN v_kind IS NOT NULL AND starts_with(lower(t), lower(v_title)) AND t ~* '\m(created|generated|printed) on\M.*[0-9]{4}$';
$a$,
$a$    m := regexp_match(t, '^page ([0-9]+) of ([0-9]+)$', 'i');
    IF m IS NOT NULL THEN v_said := m[2]::int; CONTINUE; END IF;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$    s_lab := coalesce(s_lab, '');
    IF v_kind = 'GL_DETAIL' THEN
      b_top := v_top; v_top := false;
      IF v_group IS NOT NULL AND s_lab <> v_group AND strpos(s_lab, v_group) > 0 THEN  -- at the top of a page the group can run into the line below it
        s_lab := btrim(regexp_replace(replace(s_lab, v_group, ' '), '\s+', ' ', 'g'));
        IF starts_with(s_text, v_group) THEN s_text := btrim(substr(s_text, length(v_group) + 1)); END IF;
      END IF;
    END IF;
$a$,
$a$    s_lab := coalesce(s_lab, '');
$a$],
    ['public.tfai_wave_read(text,text)',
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
$a$,
$a$    v := CASE WHEN d IS NOT NULL THEN 'ROW' WHEN s_lab ~* '(starting|opening|beginning) balance' THEN 'OPEN' WHEN s_lab ~* '\mtotals?\M|(ending|closing) balance' AND s_dr || s_cr || s_bal <> '' THEN 'TOTAL'
              WHEN s_lab ~* '(balance|net) (change|movement)' THEN 'CHANGE' WHEN s_dr || s_cr || s_bal = '' THEN 'HEAD' END;
    IF v IS NULL THEN v_rule := CASE WHEN s_date ~ '[0-9]' THEN 'DATE' ELSE 'UNDATED' END; EXIT; END IF;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$s_name := left(coalesce(m[2], s_lab), 120);
      IF v_was = 'UNDER' AND s_name IS DISTINCT FROM a_name AND a_rows = 0 AND a_open IS NULL AND NOT a_total THEN v_rule := 'UNDATED'; EXIT; END IF;  -- the group on two lines
      b_two := coalesce(v_was = 'HEAD' AND (b_two OR s_lab <> v_head), false); v_head := s_lab;
    ELSE
$a$,
$a$s_name := left(coalesce(m[2], s_lab), 120);
    ELSE
$a$],
    ['public.tfai_wave_read(text,text)',
$a$(v = 'HEAD' AND a_total AND a_rows + coalesce(a_open, 0) <> 0
        AND NOT (v_under AND b_top AND s_name IS NOT DISTINCT FROM a_name))) THEN  -- the name again at the top of a page: the account goes on, also between its total and its balance change$a$,
$a$(v = 'HEAD' AND a_total AND a_rows + coalesce(a_open, 0) <> 0)) THEN$a$],
    ['public.tfai_wave_read(text,text)',
$a$a_rows := 0; a_total := false; v_group := NULL; v_wait := false;
$a$,
$a$a_rows := 0; a_total := false;
$a$],
    ['public.tfai_wave_read(text,text)',
$a$      a_change := coalesce(x_bal, CASE WHEN s_dr || s_cr <> '' THEN x_dr - x_cr END, a_change);
      v_wait := a_change IS NULL;
$a$,
$a$      a_change := coalesce(x_bal, CASE WHEN s_dr || s_cr <> '' THEN x_dr - x_cr END);
$a$],
    ['public.tfai_year_import_do(uuid,bigint,jsonb)',
$a$w.medium, w.currency, coalesce((  -- the text that is held is read again: the program may have learned the layout since
      SELECT public.tfai_wave_read(b.body, w.currency) FROM public.tfai_source_record s JOIN public.tfai_source_text b ON b.company_id = s.company_id AND b.sha256 = s.extracted_text_sha256
       WHERE w.medium <> 'AI' AND s.company_id = p_company AND s.id = w.source_id), w.data -> 'rd'), w.confirmed_at$a$,
$a$w.medium, w.currency, w.data -> 'rd', w.confirmed_at$a$],
    ['public.tfai_fx_published()',
$a$  VALUES ('AUD', date '2017-01-03'), ('BRL', date '2017-01-03'), ('CHF', date '2017-01-03'), ('CNY', date '2017-01-03'), ('EUR', date '2017-01-03'), ('GBP', date '2017-01-03'),
         ('HKD', date '2017-01-03'), ('IDR', date '2017-01-03'), ('INR', date '2017-01-03'), ('JPY', date '2017-01-03'), ('KRW', date '2017-01-03'), ('MXN', date '2017-01-03'),
         ('MYR', date '2026-05-01'), ('NOK', date '2017-01-03'), ('NZD', date '2017-01-03'), ('PEN', date '2017-01-03'), ('PLN', date '2026-05-01'), ('SEK', date '2017-01-03'),
         ('SGD', date '2017-01-03'), ('THB', date '2026-05-01'), ('TRY', date '2017-01-03'), ('TWD', date '2017-01-03'), ('USD', date '2017-01-03'), ('ZAR', date '2017-01-03')$a$,
$a$  VALUES ('EUR', date '2017-01-03'), ('GBP', date '2017-01-03'), ('JPY', date '2017-01-03'), ('USD', date '2017-01-03')$a$]];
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
CREATE OR REPLACE FUNCTION public.tfai_mask_kept() RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT '(?<![A-Za-z0-9_-])TFAI-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}-v[1-9][0-9]{0,8}(?![A-Za-z0-9_-])'
      || '|(?<![0-9A-Za-z-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![0-9A-Za-z-])'
      || '|(?<![0-9-])[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])(?![0-9]|-[0-9])'
      || '|(?<![0-9])[0-9]{9}RT[0-9]{4}(?![0-9])'
      || '|(?<![0-9A-Za-z])(?:[0-9a-f]{64}|[0-9a-f]{40})(?![0-9A-Za-z])'
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 78;
UPDATE public.tfai_instance SET schema_head = 78;
