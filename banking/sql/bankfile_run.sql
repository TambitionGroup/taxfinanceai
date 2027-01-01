-- Step 7 of the next version (TFAI-DEC-NEXT-007, R-268): the statement files of the banks, OFX, QBO and QFX. The bank gives every line a number, so a line that comes twice is recognised; what a file says is checked
-- before a line is taken over: its currency, its account, and its balance against the statement before and the statement after. A file that does not fit stops with its figures, and nothing of it is taken over.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- 1. what the file says
-- the bytes as text: UTF-8, else the character set that these files name in their head
CREATE FUNCTION public.tfai_ofx_decode(p bytea) RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN coalesce(public.tfai_format_utf8(p), convert_from(p, 'WIN1252'));
EXCEPTION WHEN character_not_in_repertoire OR untranslatable_character OR data_exception THEN RETURN NULL;
END $fn$;
CREATE FUNCTION public.tfai_ofx_tag(p_text text, p_tag text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT nullif(btrim(regexp_replace(replace(replace(replace(replace(replace(replace(replace(substring(p_text FROM '(?i)<' || p_tag || '>([^<\r\n]*)'), '&nbsp;', ' '), '&#39;', ''''), '&apos;', ''''), '&quot;', '"'), '&lt;', '<'), '&gt;', '>'), '&amp;', '&'), '[[:space:]]+', ' ', 'g')), '')
$fn$;
CREATE FUNCTION public.tfai_ofx_day(p text) RETURNS date LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p ~ '^[0-9]{8}' THEN public.tfai_iso_date(substr(p, 1, 4) || '-' || substr(p, 5, 2) || '-' || substr(p, 7, 2)) END
$fn$;
-- the standard allows a comma or a point before the cents
CREATE FUNCTION public.tfai_ofx_amount(p text) RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN q.v ~ '^[+-]?[0-9]{1,13}(\.[0-9]{1,6})?$' THEN q.v::numeric END
    FROM (SELECT regexp_replace(rtrim(CASE WHEN r.v ~ '^[+-]?[0-9]*,[0-9]{1,2}$' THEN replace(r.v, ',', '.') WHEN r.v ~ '^[+-]?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$' THEN replace(r.v, ',', '')
                                           WHEN r.v ~ '^[+-]?[0-9]{1,3}(\.[0-9]{3})+,[0-9]{1,2}$' THEN replace(replace(r.v, '.', ''), ',', '.') ELSE r.v END, '.'), '^([+-]?)\.', '\10.') AS v
            FROM (SELECT replace(p, ' ', '') AS v) r) q
$fn$;
-- {stop, line} when it cannot be read, else {kind BANK|CARD, currency, last4, mark, from, to, balance, balance_day, count, lines [{n, d day, a amount, t words, r cheque number, k the number of the bank, kept as a digest}]}.
-- The number of the account is not kept, only its last four digits, as everywhere; the mark knows the same account of the same bank again.
CREATE FUNCTION public.tfai_ofx_read(p_text text) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_parts text[] := regexp_split_to_array(p_text, '(?i)<STMTTRN>');
  v_head text := v_parts[1];
  v_tail text := (regexp_split_to_array(p_text, '(?i)<LEDGERBAL>'))[2];
  v_card boolean := p_text ~* '<CCSTMTRS>';
  v_many int := (SELECT count(*) FROM regexp_matches(p_text, '(?i)<(STMTRS|CCSTMTRS)>', 'g'));
  v_digits text := regexp_replace(coalesce(public.tfai_ofx_tag(v_head, 'ACCTID'), ''), '[^0-9]', '', 'g');
  v_lines jsonb;
  v_bad int;
BEGIN
  IF p_text !~* '<OFX>' THEN RETURN '{"stop": "FORMAT"}'; END IF;
  IF v_many = 0 THEN RETURN CASE WHEN p_text ~* '<INVSTMTRS>' THEN '{"stop": "INVESTMENT"}'::jsonb ELSE '{"stop": "FORMAT"}'::jsonb END; END IF;
  IF v_many > 1 THEN RETURN jsonb_build_object('stop', 'SEVERAL_ACCOUNTS', 'number', v_many); END IF;
  IF cardinality(v_parts) > 5001 THEN RETURN jsonb_build_object('stop', 'TOO_MANY', 'number', cardinality(v_parts) - 1); END IF;
  IF public.tfai_ofx_tag(v_head, 'CURDEF') !~ '^[A-Za-z]{3}$' OR public.tfai_ofx_tag(v_head, 'CURDEF') IS NULL THEN RETURN '{"stop": "NO_CURRENCY"}'; END IF;
  IF public.tfai_ofx_amount(public.tfai_ofx_tag(v_tail, 'BALAMT')) IS NULL THEN RETURN '{"stop": "NO_BALANCE"}'; END IF;
  WITH t AS MATERIALIZED (SELECT u.n::int - 1 AS n, regexp_replace(u.s, '(?i)(</STMTTRN>|</BANKTRANLIST>|<LEDGERBAL>|<AVAILBAL>).*$', '') AS s FROM unnest(v_parts) WITH ORDINALITY u (s, n) WHERE u.n > 1),
  x AS MATERIALIZED (SELECT t.n, public.tfai_ofx_day(public.tfai_ofx_tag(t.s, 'DTPOSTED')) AS d, public.tfai_ofx_amount(public.tfai_ofx_tag(t.s, 'TRNAMT')) AS a, public.tfai_ofx_tag(t.s, 'FITID') AS f, public.tfai_ofx_tag(t.s, 'NAME') AS name,
                            public.tfai_ofx_tag(t.s, 'MEMO') AS memo, public.tfai_ofx_tag(t.s, 'CHECKNUM') AS r, initcap(public.tfai_ofx_tag(t.s, 'TRNTYPE')) AS kind FROM t),
  y AS MATERIALIZED (SELECT x.*, left(public.tfai_mask_digits(coalesce(CASE WHEN x.name IS NULL THEN x.memo WHEN x.memo IS NULL OR strpos(lower(x.name), lower(x.memo)) > 0 THEN x.name WHEN strpos(lower(x.memo), lower(x.name)) = 1 THEN x.memo ELSE x.name || ' ' || x.memo END, x.kind, 'Transaction')), 500) AS t FROM x)
  SELECT min(y.n) FILTER (WHERE y.d IS NULL OR y.a IS NULL),
         coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('n', y.n, 'd', y.d, 'a', y.a::text, 't', y.t, 'r', left(public.tfai_mask_digits(y.r), 120), 'k', left(encode(sha256(convert_to('tfai-number-v1|' || y.f2, 'UTF8')), 'hex'), 32))) ORDER BY y.n), '[]'::jsonb) INTO v_bad, v_lines
    FROM (SELECT y.*, coalesce(y.f, concat_ws('|', '#', y.d, y.a, y.t, row_number() OVER (PARTITION BY y.f IS NULL, y.d, y.a, y.t ORDER BY y.n))) AS f2 FROM y) y;  -- a bank that numbers nothing: the day, the amount, the words and the how-manieth of them
  IF v_bad IS NOT NULL THEN RETURN jsonb_build_object('stop', 'LINE', 'line', v_bad); END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('kind', CASE WHEN v_card THEN 'CARD' ELSE 'BANK' END, 'currency', upper(public.tfai_ofx_tag(v_head, 'CURDEF')), 'last4', CASE WHEN length(v_digits) >= 4 THEN right(v_digits, 4) END,
    'mark', left(encode(sha256(convert_to(concat_ws('|', 'tfai-bank-v1', public.tfai_ofx_tag(v_head, 'BANKID'), public.tfai_ofx_tag(v_head, 'ORG'), CASE WHEN v_card THEN 'CARD' ELSE coalesce(upper(public.tfai_ofx_tag(v_head, 'ACCTTYPE')), 'BANK') END), 'UTF8')), 'hex'), 16) || ':' || right(v_digits, 4),
    'from', public.tfai_ofx_day(public.tfai_ofx_tag(v_head, 'DTSTART')), 'to', public.tfai_ofx_day(public.tfai_ofx_tag(v_head, 'DTEND')), 'balance', public.tfai_ofx_amount(public.tfai_ofx_tag(v_tail, 'BALAMT'))::text,
    'balance_day', public.tfai_ofx_day(public.tfai_ofx_tag(v_tail, 'DTASOF')), 'count', cardinality(v_parts) - 1, 'lines', v_lines));
END $fn$;

-- ---------------------------------------------------------------- 2. where it belongs, and whether it fits
CREATE FUNCTION public.tfai_bank_file_now(p_company uuid, p_source uuid) RETURNS public.tfai_statement_file LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT f FROM public.tfai_statement_file f WHERE f.company_id = p_company AND f.source_id = p_source ORDER BY f.version_no DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_bank_file_state(p_company uuid, p_source uuid) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT f.state FROM public.tfai_statement_file f WHERE f.company_id = p_company AND f.source_id = p_source ORDER BY f.version_no DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_bank_file_kinds(p_kind text) RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE p_kind WHEN 'CARD' THEN '{CARD}'::text[] ELSE '{BANK,OTHER_ASSET,OTHER_LIABILITY}'::text[] END
$fn$;
-- the accounts to which the file can belong: named by the last four digits, of a kind that fits; several of them only when the currency does not decide either
CREATE FUNCTION public.tfai_bank_file_accounts(p_company uuid, c jsonb) RETURNS uuid[] LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH a AS MATERIALIZED (SELECT x.id, x.currency = c ->> 'currency' AS fits FROM public.tfai_account x WHERE x.company_id = p_company AND x.status = 'ACTIVE' AND x.kind = ANY (public.tfai_bank_file_kinds(c ->> 'kind'))
                             AND public.tfai_account_carries(p_company, x.id, c ->> 'last4', (c ->> 'from')::date, (c ->> 'to')::date))
  SELECT coalesce(array_agg(a.id ORDER BY a.id) FILTER (WHERE a.fits), array_agg(a.id ORDER BY a.id), '{}') FROM a
$fn$;
-- the account of the last file with the same mark
CREATE FUNCTION public.tfai_bank_file_known(p_company uuid, c jsonb) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT f.account_id FROM public.tfai_statement_file f JOIN public.tfai_statement_file o ON o.company_id = f.company_id AND o.source_id = f.source_id AND o.version_no = 1 JOIN public.tfai_account a ON a.company_id = f.company_id AND a.id = f.account_id
   WHERE f.company_id = p_company AND f.state IN ('TAKEN', 'REPEATED') AND o.content ->> 'mark' = c ->> 'mark' AND a.status = 'ACTIVE' AND a.kind = ANY (public.tfai_bank_file_kinds(c ->> 'kind')) ORDER BY f.set_at DESC, f.source_id LIMIT 1
$fn$;
-- Every line of the file with its amount as the balance of the account sees it, and the line of an earlier statement that it repeats: known by the number of the bank, else, on a day that a statement covers, by day and amount, one for one.
CREATE FUNCTION public.tfai_bank_file_lines(p_company uuid, p_account uuid, p_sign int, p_exponent int, c jsonb)
RETURNS TABLE (n int, day date, minor bigint, says text, cheque text, number_key text, line_id uuid, statement_id uuid, by_number boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH x AS MATERIALIZED (SELECT DISTINCT ON (q.key) q.* FROM (
      SELECT (l ->> 'n')::int AS n, (l ->> 'd')::date AS day, (round((l ->> 'a')::numeric * (10::numeric ^ p_exponent), 0) * p_sign)::bigint AS minor, l ->> 't' AS says, coalesce(l ->> 'r', '') AS cheque,
             encode(sha256(convert_to(concat_ws('|', 'tfai-line-number-v1', p_company, p_account, l ->> 'k', l ->> 'd', (l ->> 'a')::numeric), 'UTF8')), 'hex') AS key
        FROM jsonb_array_elements(c -> 'lines') l) q WHERE q.minor <> 0 ORDER BY q.key, q.n),
  k AS MATERIALIZED (SELECT x.*, t.id AS line_id, t.statement_id FROM x LEFT JOIN public.tfai_line_number m ON m.company_id = p_company AND m.account_id = p_account AND m.number_key = x.key LEFT JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = m.line_id),
  o AS MATERIALIZED (SELECT t.id, t.statement_id, t.posted_on, CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END AS minor, row_number() OVER (PARTITION BY t.posted_on, t.effect, t.amount_minor ORDER BY t.statement_id, t.line_no) AS nth
                       FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.account_id = p_account AND t.duplicate_of_id IS NULL AND t.posted_on BETWEEN (SELECT min(k.day) FROM k) AND (SELECT max(k.day) FROM k)
                        AND NOT EXISTS (SELECT 1 FROM k WHERE k.line_id = t.id)),
  u AS MATERIALIZED (SELECT k.*, row_number() OVER (PARTITION BY k.day, k.minor ORDER BY k.n) AS nth FROM k WHERE k.line_id IS NULL)
  SELECT k.n, k.day, k.minor, k.says, k.cheque, k.key, k.line_id, k.statement_id, true FROM k WHERE k.line_id IS NOT NULL
  UNION ALL SELECT u.n, u.day, u.minor, u.says, u.cheque, u.key, o.id, o.statement_id, false FROM u LEFT JOIN o ON o.posted_on = u.day AND o.minor = u.minor AND o.nth = u.nth
$fn$;
-- the balance that the settings give for the day on which the account begins
CREATE FUNCTION public.tfai_account_opening(p_company uuid, p_account uuid, p_currency text, p_day date) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_parse_minor(a ->> 'F-066', p_currency) FROM (SELECT (public.tfai_settings_accepted(p_company)).content -> 'accounts' AS x) s CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.x) = 'array' THEN s.x ELSE '[]'::jsonb END) a
   WHERE public.tfai_uuid(a ->> 'account_id') = p_account AND a ->> 'F-066' IS NOT NULL AND public.tfai_iso_date(a ->> 'F-065') = p_day LIMIT 1
$fn$;
-- One try. It writes the statement when everything fits, else it says why not and writes nothing. p_account and p_owed are what a person chose (OWED: the balance of the card is owed; CREDIT: the bank owes it).
CREATE FUNCTION public.tfai_bank_file_try(p_company uuid, p_source uuid, p_user integer, c jsonb, p_account uuid, p_owed text, OUT state text, OUT reason text, OUT account_id uuid, OUT statement_id uuid, OUT figures jsonb) LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  a public.tfai_account;
  pv public.tfai_statement;
  nx public.tfai_statement;
  mid public.tfai_statement;
  v_ids uuid[];
  v_exp int;
  v_owes boolean;
  v_rows jsonb;
  v_first date;
  v_last date;
  v_min date;
  v_max date;
  v_df date;
  v_dt date;
  v_from date;
  v_to date;
  v_new int;
  v_old int;
  v_sum bigint;
  v_later bigint;
  v_bal bigint;
  v_open bigint;
  v_close bigint;
  v_close2 bigint;
  v_base bigint;
  v_n int;
  v_bad jsonb;
BEGIN
  state := 'STOPPED';
  figures := jsonb_strip_nulls(jsonb_build_object('number', c -> 'number', 'line', c -> 'line'));
  IF c ? 'stop' THEN reason := c ->> 'stop'; RETURN; END IF;
  -- the account
  account_id := coalesce(p_account, public.tfai_bank_file_known(p_company, c));
  IF account_id IS NULL THEN
    v_ids := public.tfai_bank_file_accounts(p_company, c);
    IF cardinality(v_ids) <> 1 THEN
      state := 'WAITING'; reason := CASE WHEN cardinality(v_ids) = 0 THEN 'ACCOUNT_NONE' ELSE 'ACCOUNT_SEVERAL' END;
      figures := jsonb_strip_nulls(jsonb_build_object('last4', c -> 'last4', 'currency', c -> 'currency')); RETURN;
    END IF;
    account_id := v_ids[1];
  END IF;
  SELECT x.* INTO a FROM public.tfai_account x WHERE x.company_id = p_company AND x.id = tfai_bank_file_try.account_id;
  IF a.currency <> c ->> 'currency' THEN
    reason := 'CURRENCY'; figures := jsonb_build_object('currency', c ->> 'currency', 'account_currency', a.currency); RETURN;
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-account-lines:' || a.id, 0));
  SELECT y.exponent INTO v_exp FROM public.tfai_currency y WHERE y.code = a.currency;
  v_owes := a.kind IN ('CARD', 'OTHER_LIABILITY');
  SELECT min((l ->> 'n')::int) INTO v_n FROM jsonb_array_elements(c -> 'lines') l WHERE (l ->> 'a')::numeric * (10::numeric ^ v_exp) <> trunc((l ->> 'a')::numeric * (10::numeric ^ v_exp));
  IF v_n IS NOT NULL THEN reason := 'LINE'; figures := jsonb_build_object('line', v_n); RETURN; END IF;
  -- what is new in it
  SELECT coalesce(jsonb_agg(to_jsonb(q) || jsonb_build_object('inside', EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id AND q.day BETWEEN s.period_start AND s.period_end)) ORDER BY q.n), '[]'::jsonb), min(q.day), max(q.day),
         count(*) FILTER (WHERE q.line_id IS NULL), count(*) FILTER (WHERE q.line_id IS NOT NULL), min(q.day) FILTER (WHERE q.line_id IS NULL), max(q.day) FILTER (WHERE q.line_id IS NULL), coalesce(sum(q.minor) FILTER (WHERE q.line_id IS NULL), 0)
    INTO v_rows, v_min, v_max, v_new, v_old, v_first, v_last, v_sum FROM public.tfai_bank_file_lines(p_company, a.id, CASE WHEN v_owes THEN -1 ELSE 1 END, v_exp, c) q;
  v_df := least((c ->> 'from')::date, v_min);
  v_dt := greatest(least((c ->> 'to')::date, public.tfai_today()), v_max, v_df);
  IF v_df IS NULL THEN reason := 'EMPTY'; figures := '{}'; RETURN; END IF;
  figures := jsonb_build_object('lines', v_new + v_old, 'new', v_new, 'repeated', v_old, 'from', v_df, 'to', v_dt);
  IF v_new = 0 THEN
    -- no new line: days that no statement covers yet are taken as days without a movement; today is not over
    SELECT max(g.d) INTO v_to FROM (SELECT q.d::date AS d FROM generate_series(v_df::timestamp, least(v_dt, public.tfai_today() - 1)::timestamp, interval '1 day') q (d)) g WHERE NOT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id AND g.d BETWEEN s.period_start AND s.period_end);
    IF v_to IS NULL THEN
      state := 'REPEATED'; PERFORM public.tfai_bank_file_numbers(p_company, a.id, p_source, v_rows); RETURN;
    END IF;
    v_from := greatest(v_df, (SELECT max(s.period_end) + 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id AND s.period_end < v_to));
    v_first := v_from; v_last := v_to;
  END IF;
  SELECT s.* INTO pv FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id AND s.period_end <= v_first ORDER BY s.period_end DESC, s.period_start DESC, s.imported_at DESC, s.id DESC LIMIT 1;
  SELECT s.* INTO nx FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id AND s.period_start >= v_last AND s.id IS DISTINCT FROM pv.id ORDER BY s.period_start, s.period_end, s.imported_at DESC, s.id DESC LIMIT 1;
  IF v_new > 0 THEN
    -- a line on a day that a statement covers already, and that statement does not have it: only the first and the last day of a statement can be shared
    SELECT jsonb_agg(jsonb_build_object('day', r ->> 'day', 'says', r ->> 'says', 'minor', (r ->> 'minor')::bigint) ORDER BY (r ->> 'n')::int) INTO v_bad FROM jsonb_array_elements(v_rows) r
     WHERE r ->> 'line_id' IS NULL AND (r ->> 'inside')::boolean AND NOT coalesce((r ->> 'day')::date = pv.period_end AND pv.period_start < pv.period_end, false) AND NOT coalesce((r ->> 'day')::date = nx.period_start AND nx.period_start < nx.period_end, false);
    IF v_bad IS NOT NULL THEN reason := 'INSIDE'; figures := figures || jsonb_build_object('count', jsonb_array_length(v_bad), 'rows', jsonb_path_query_array(v_bad, '$[0 to 9]')); RETURN; END IF;
    SELECT s.* INTO mid FROM public.tfai_statement s WHERE s.company_id = p_company AND s.account_id = a.id AND s.id IS DISTINCT FROM pv.id AND s.id IS DISTINCT FROM nx.id AND s.period_start <= v_last AND s.period_end >= v_first ORDER BY s.period_start LIMIT 1;
    IF mid.id IS NOT NULL THEN reason := 'AROUND'; figures := figures || jsonb_build_object('between_from', mid.period_start, 'between_to', mid.period_end); RETURN; END IF;
    v_from := CASE WHEN pv.period_end = v_first THEN v_first WHEN pv.period_end >= v_df - 1 THEN pv.period_end + 1 ELSE v_df END;
    v_to := CASE WHEN nx.period_start = v_last THEN v_last WHEN nx.period_start <= v_dt + 1 THEN nx.period_start - 1 ELSE v_dt END;
    IF v_from = v_to AND (pv.period_end = v_from OR nx.period_start = v_to) THEN reason := 'SAME_DAY'; figures := figures || jsonb_build_object('day', v_to); RETURN; END IF;
  END IF;
  IF public.tfai_year_locked(p_company, v_from) IS NOT NULL OR public.tfai_year_locked(p_company, v_to) IS NOT NULL THEN
    reason := 'YEAR_CLOSED'; figures := figures || jsonb_build_object('day', coalesce(public.tfai_year_locked(p_company, v_from), public.tfai_year_locked(p_company, v_to))); RETURN;
  END IF;
  -- the balance: the one of the file is of its last day; lines of later statements come off it
  v_bal := round((c ->> 'balance')::numeric * (10::numeric ^ v_exp), 0)::bigint;
  SELECT coalesce(sum((r ->> 'minor')::bigint), 0) INTO v_later FROM jsonb_array_elements(v_rows) r JOIN public.tfai_statement s ON s.company_id = p_company AND s.id = (r ->> 'statement_id')::uuid WHERE s.id IS DISTINCT FROM pv.id AND s.period_start >= v_to;
  v_open := CASE WHEN pv.period_end >= v_from - 1 THEN pv.closing_minor WHEN pv.id IS NULL THEN public.tfai_account_opening(p_company, a.id, a.currency, v_from) END;
  v_base := CASE WHEN nx.period_start <= v_to + 1 THEN nx.opening_minor END;
  v_close := CASE WHEN v_owes THEN -v_bal ELSE v_bal END - v_later;
  IF v_owes AND v_bal <> 0 THEN
    -- by the standard an amount owed is negative; some banks write it without the sign. What is known decides, and where nothing is known, a person
    v_close2 := v_bal - v_later;
    IF v_open IS NOT NULL OR v_base IS NOT NULL THEN
      IF v_close2 = coalesce(v_open + v_sum, v_base) OR (v_close <> coalesce(v_open + v_sum, v_base) AND abs(v_close2 - coalesce(v_open + v_sum, v_base)) < abs(v_close - coalesce(v_open + v_sum, v_base))) THEN v_close := v_close2; END IF;
    ELSIF p_owed IS NOT NULL THEN v_close := CASE p_owed WHEN 'OWED' THEN abs(v_bal) ELSE -abs(v_bal) END - v_later;
    ELSIF v_bal > 0 THEN state := 'WAITING'; reason := 'CARD_BALANCE'; figures := figures || jsonb_build_object('balance', v_bal); RETURN;
    END IF;
  END IF;
  IF v_open IS NULL AND ((c ->> 'balance_day')::date > greatest(v_dt, (c ->> 'to')::date) OR (c ->> 'balance_day')::date < v_max) THEN reason := 'BALANCE_DAY'; figures := figures || jsonb_build_object('day', c ->> 'balance_day'); RETURN; END IF;
  figures := figures || jsonb_strip_nulls(jsonb_build_object('from', v_from, 'to', v_to, 'opening', coalesce(v_open, v_close - v_sum), 'opening_from', CASE WHEN v_open IS NULL THEN 'FILE' WHEN pv.id IS NULL THEN 'SETTINGS' ELSE 'STATEMENT' END, 'sum', v_sum, 'closing', v_close));
  IF v_open IS NOT NULL AND v_open + v_sum <> v_close THEN reason := 'BALANCE'; figures := figures || jsonb_build_object('computed', v_open + v_sum, 'difference', v_close - v_open - v_sum); RETURN; END IF;
  IF v_base IS NOT NULL AND v_base <> v_close THEN reason := 'NEXT_BALANCE'; figures := figures || jsonb_build_object('next', v_base, 'next_day', nx.period_start, 'difference', v_base - v_close); RETURN; END IF;
  -- it fits: the statement with its new lines
  INSERT INTO public.tfai_statement (company_id, account_id, source_id, period_start, period_end, opening_minor, closing_minor, computed_closing_minor, currency, balance_state, imported_by)
  VALUES (p_company, a.id, p_source, v_from, v_to, v_close - v_sum, v_close, v_close, a.currency, 'BALANCED', p_user) RETURNING id INTO statement_id;
  WITH r AS MATERIALIZED (SELECT q ->> 'number_key' AS k, (q ->> 'day')::date AS day, (q ->> 'minor')::bigint AS minor, q ->> 'says' AS says, q ->> 'cheque' AS cheque, row_number() OVER (ORDER BY (q ->> 'day')::date, CASE WHEN (v_rows #>> '{0,day}')::date > (v_rows #>> '{-1,day}')::date THEN -(q ->> 'n')::int ELSE (q ->> 'n')::int END) AS nth
                            FROM jsonb_array_elements(v_rows) q WHERE q ->> 'line_id' IS NULL),
  i AS (INSERT INTO public.tfai_txn_line (company_id, statement_id, account_id, source_id, line_no, posted_on, effect, amount_minor, currency, description, external_ref, identity_sha256)
        SELECT p_company, tfai_bank_file_try.statement_id, a.id, p_source, r.nth, r.day, CASE WHEN r.minor > 0 THEN 'INCREASE' ELSE 'DECREASE' END, abs(r.minor), a.currency, r.says, r.cheque, encode(sha256(convert_to(concat_ws('|', 'tfai-line-v4', p_company, a.id, r.k), 'UTF8')), 'hex') FROM r RETURNING id, line_no)
  INSERT INTO public.tfai_line_number (company_id, account_id, number_key, line_id, source_id) SELECT p_company, a.id, r.k, i.id, p_source FROM r JOIN i ON i.line_no = r.nth;
  PERFORM public.tfai_bank_file_numbers(p_company, a.id, p_source, v_rows);
  IF a.currency <> (public.tfai_profile_current(p_company)).fields ->> 'functional_currency' THEN  -- as the lines of every statement in a foreign currency
    PERFORM public.tfai_recon_raise(p_company, 'FX_UNSUPPORTED', 'MEDIUM', 'TXN_LINE', t.id, jsonb_build_object('currency', a.currency)) FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = tfai_bank_file_try.statement_id;
  END IF;
  PERFORM public.tfai_statement_verify_do(p_company, statement_id, true);
  state := 'TAKEN'; reason := NULL;
END $fn$;
-- a line that was found by its day and amount gets the number of the bank, so that the next file knows it at once
CREATE FUNCTION public.tfai_bank_file_numbers(p_company uuid, p_account uuid, p_source uuid, p_rows jsonb) RETURNS void LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  INSERT INTO public.tfai_line_number (company_id, account_id, number_key, line_id, source_id)
  SELECT p_company, p_account, r ->> 'number_key', (r ->> 'line_id')::uuid, p_source FROM jsonb_array_elements(p_rows) r WHERE r ->> 'line_id' IS NOT NULL AND NOT (r ->> 'by_number')::boolean ON CONFLICT DO NOTHING
$fn$;
-- one try with its row: who, when, and what came out
CREATE FUNCTION public.tfai_bank_file_put(p_company uuid, p_source uuid, p_user integer, p_person boolean, c jsonb, p_account uuid, p_owed text) RETURNS public.tfai_statement_file LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  t record;
  f public.tfai_statement_file;
  v_code text;
BEGIN
  BEGIN
    SELECT * INTO t FROM public.tfai_bank_file_try(p_company, p_source, p_user, c, p_account, p_owed);
  EXCEPTION WHEN SQLSTATE 'TFA01' OR data_exception OR integrity_constraint_violation THEN
    v_code := CASE WHEN SQLSTATE = 'TFA01' THEN left(SQLERRM, 60) ELSE 'E-DATA' END;
    SELECT 'STOPPED'::text AS state, 'REFUSED'::text AS reason, p_account AS account_id, NULL::uuid AS statement_id, jsonb_build_object('code', v_code) AS figures INTO t;
  END;
  INSERT INTO public.tfai_statement_file (company_id, source_id, version_no, state, reason, account_id, statement_id, content, figures, set_by_id, set_at)
  SELECT p_company, p_source, coalesce(max(x.version_no), 0) + 1, t.state, t.reason, t.account_id, t.statement_id, CASE WHEN count(*) = 0 THEN c END, t.figures || CASE WHEN p_account IS NOT NULL THEN '{"chosen": true}'::jsonb ELSE '{}'::jsonb END, p_user, public.tfai_clock()
    FROM public.tfai_statement_file x WHERE x.company_id = p_company AND x.source_id = p_source RETURNING * INTO f;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, CASE WHEN p_person THEN p_user END, CASE WHEN p_person THEN 'USER' ELSE 'SYSTEM' END, CASE f.state WHEN 'TAKEN' THEN 'STATEMENT_IMPORTED' ELSE 'STATEMENT_NOT_IMPORTED' END, CASE f.state WHEN 'TAKEN' THEN 'statement:' || f.statement_id ELSE 'source:' || p_source END,
          jsonb_strip_nulls(jsonb_build_object('source_id', p_source, 'account_id', f.account_id, 'state', f.state, 'reason', f.reason, 'lines', f.figures -> 'new', 'repeated', f.figures -> 'repeated')));
  RETURN f;
END $fn$;
-- the agent stored the text of a new file: when it is a statement file of a bank, it is taken in with the same step
CREATE FUNCTION public.tfai_bank_file_take(p_company uuid, p_source uuid, p_text text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_user int := public.tfai_intake_owner(p_company);
BEGIN
  IF v_user IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_source AND s.media_type = 'application/x-ofx') THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-use:' || p_company || ':' || p_source, 0));
  IF public.tfai_bank_file_state(p_company, p_source) IS NULL THEN PERFORM public.tfai_bank_file_put(p_company, p_source, v_user, false, public.tfai_ofx_read(p_text), NULL, NULL); END IF;
END $fn$;

-- ---------------------------------------------------------------- 3. what a person sees and does
CREATE FUNCTION public.tfai_bank_file_json(p_company uuid, f public.tfai_statement_file) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('source_id', f.source_id, 'version_no', f.version_no, 'state', f.state, 'reason', f.reason, 'account_id', f.account_id, 'account', a.display_name, 'statement_id', f.statement_id, 'currency', o.content ->> 'currency', 'last4', o.content ->> 'last4',
           'kind', o.content ->> 'kind', 'from', coalesce(f.figures ->> 'from', o.content ->> 'from'), 'to', coalesce(f.figures ->> 'to', o.content ->> 'to'), 'count', o.content -> 'count', 'figures', f.figures, 'note', f.note, 'name', s.original_filename, 'at', f.set_at, 'by', public.tfai_person_name(f.set_by_id)))
         || CASE WHEN f.reason LIKE 'ACCOUNT%' OR f.reason = 'CURRENCY' THEN jsonb_build_object('accounts', (
              SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.display_name, 'last4', right(x.masked_identifier, 4), 'currency', x.currency) ORDER BY lower(x.display_name), x.id), '[]'::jsonb) FROM public.tfai_account x
               WHERE x.company_id = p_company AND x.status = 'ACTIVE' AND x.currency = o.content ->> 'currency' AND x.kind = ANY (public.tfai_bank_file_kinds(o.content ->> 'kind')))) ELSE '{}'::jsonb END
    FROM public.tfai_statement_file o JOIN public.tfai_source_record s ON s.company_id = o.company_id AND s.id = o.source_id LEFT JOIN public.tfai_account a ON a.company_id = p_company AND a.id = f.account_id
   WHERE o.company_id = p_company AND o.source_id = f.source_id AND o.version_no = 1
$fn$;
-- the files of the days shown; one that waits or stopped is shown until it is settled, also when its days are not known
CREATE FUNCTION public.tfai_bank_files(p_company uuid, p_from date, p_to date, p_account uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH f AS MATERIALIZED (SELECT DISTINCT ON (x.source_id) x AS r FROM public.tfai_statement_file x WHERE x.company_id = p_company ORDER BY x.source_id, x.version_no DESC),
  j AS (SELECT (f.r).state IN ('WAITING', 'STOPPED') AS open, (f.r).set_at, (f.r).source_id, public.tfai_bank_file_json(p_company, f.r) AS j FROM f WHERE p_account IS NULL OR (f.r).account_id IS NULL OR (f.r).account_id = p_account),
  k AS (SELECT j.* FROM j WHERE coalesce((j.j ->> 'from')::date <= coalesce(p_to, 'infinity') AND (j.j ->> 'to')::date >= coalesce(p_from, '-infinity'), j.open) ORDER BY j.open DESC, j.set_at DESC, j.source_id LIMIT 100)
  SELECT coalesce(jsonb_agg(k.j ORDER BY k.open DESC, k.set_at DESC, k.source_id), '[]'::jsonb) FROM k
$fn$;
CREATE FUNCTION public.tfai_bank_files_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_source uuid := public.tfai_uuid(p ->> 'source_id');
  v_act text := p ->> 'action';
  f public.tfai_statement_file;
  c jsonb;
  a public.tfai_account;
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF v_act IS NULL OR v_act NOT IN ('AGAIN', 'ACCOUNT', 'OWED', 'CREDIT', 'ASIDE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-source-use:' || p_company || ':' || v_source, 0));
  f := public.tfai_bank_file_now(p_company, v_source);
  IF f.source_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  IF f.version_no IS DISTINCT FROM public.tfai_int_field(p, 'version_no', 1, 100000) OR f.state IN ('TAKEN', 'REPEATED') OR (v_act = 'ASIDE' AND f.state = 'SET_ASIDE') OR (v_act IN ('OWED', 'CREDIT') AND f.reason IS DISTINCT FROM 'CARD_BALANCE') THEN
    PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', f.version_no, 'state', f.state));
  END IF;
  SELECT o.content INTO c FROM public.tfai_statement_file o WHERE o.company_id = p_company AND o.source_id = v_source AND o.version_no = 1;
  IF v_act = 'ASIDE' THEN
    v_note := btrim(coalesce(p ->> 'reason', ''));
    IF length(v_note) < 3 THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'))); END IF;
    v_note := public.tfai_note_text(p, 'reason', 400);
    INSERT INTO public.tfai_statement_file (company_id, source_id, version_no, state, account_id, figures, note, set_by_id, set_at) VALUES (p_company, v_source, f.version_no + 1, 'SET_ASIDE', f.account_id, f.figures, v_note, p_user, public.tfai_clock()) RETURNING * INTO f;
    PERFORM public.tfai_audit(p_company, p_user, 'STATEMENT_SET_ASIDE', 'source:' || v_source, jsonb_build_object('reason', v_note));
    RETURN jsonb_build_object('outcome', f.state, 'file', public.tfai_bank_file_json(p_company, f));
  END IF;
  IF v_act = 'ACCOUNT' THEN
    SELECT x.* INTO a FROM public.tfai_account x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'account_id') AND x.status = 'ACTIVE';
    IF a.id IS NULL OR c ? 'stop' THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('account', 'F-509', 'Choose an account of the list.'))); END IF;
    IF a.currency <> c ->> 'currency' THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('account', 'F-509', format('The file is in %s, the account in %s.', c ->> 'currency', a.currency)))); END IF;
    IF a.kind <> ALL (public.tfai_bank_file_kinds(c ->> 'kind')) THEN
      PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('account', 'F-509', CASE c ->> 'kind' WHEN 'CARD' THEN 'The file is of a credit card. Choose a credit card.' ELSE 'The file is of a bank account. Choose a bank account.' END)));
    END IF;
  ELSIF f.account_id IS NOT NULL AND (f.figures ? 'chosen' OR v_act IN ('OWED', 'CREDIT')) AND f.reason IS DISTINCT FROM 'CURRENCY' THEN
    SELECT x.* INTO a FROM public.tfai_account x WHERE x.company_id = p_company AND x.id = f.account_id AND x.status = 'ACTIVE';
  END IF;
  f := public.tfai_bank_file_put(p_company, v_source, p_user::int, true, c, a.id, CASE WHEN v_act IN ('OWED', 'CREDIT') THEN v_act END);
  RETURN jsonb_build_object('outcome', f.state, 'file', public.tfai_bank_file_json(p_company, f));
END $fn$;
CREATE FUNCTION public.tfai_tool_bank_files_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_bank_files_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- ---------------------------------------------------------------- 4. the places that know the kinds of files
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_intake_media_ok(text)', $a$'text/csv', 'text/plain', 'text/html'$a$, $a$'text/csv', 'text/plain', 'application/x-ofx', 'text/html'$a$],
    ['public.tfai_format_action(text,bigint)', $a$WHEN p_mime IN ('text/csv', 'text/plain') THEN$a$, $a$WHEN p_mime IN ('text/csv', 'text/plain', 'application/x-ofx') THEN$a$],
    ['public.tfai_upload_type(text)', $a$WHEN 'doc' THEN 'application/msword' END$a$, $a$WHEN 'doc' THEN 'application/msword' WHEN 'ofx' THEN 'application/x-ofx' WHEN 'qbo' THEN 'application/x-ofx' WHEN 'qfx' THEN 'application/x-ofx' END$a$],
    ['public.tfai_agent_parse_source(uuid,jsonb)', $a$(s.media_type NOT IN ('text/csv', 'text/plain') AND (b ? 'parse_request_id' OR$a$, $a$(s.media_type NOT IN ('text/csv', 'text/plain') AND (b ? 'parse_request_id' OR s.media_type <> 'application/x-ofx' AND$a$],
    ['public.tfai_agent_parse_source(uuid,jsonb)', $a$  v_text := public.tfai_format_utf8(v_bytes);
  IF v_text IS NULL THEN$a$, $a$  v_text := CASE WHEN s.media_type = 'application/x-ofx' THEN public.tfai_ofx_decode(v_bytes) ELSE public.tfai_format_utf8(v_bytes) END;
  IF v_text IS NULL THEN$a$],
    ['public.tfai_format_text_store(uuid,uuid,text,text)', $a$  k text;
BEGIN$a$, $a$  k text;
  v_whole text := p_text;
BEGIN$a$],
    ['public.tfai_format_text_store(uuid,uuid,text,text)', $a$  PERFORM public.tfai_wave_take(p_company, p_source, p_text);$a$, $a$  PERFORM public.tfai_wave_take(p_company, p_source, p_text);
  PERFORM public.tfai_bank_file_take(p_company, p_source, v_whole);$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)', $a$NOT EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = x.id)$a$, $a$NOT EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = x.id) AND public.tfai_bank_file_state(p_company, x.id) IS NULL$a$],
    ['public.tfai_inbox_order_reading(uuid)', $a$AND public.tfai_work_source_ok(p_company, s.id, s.blob_sha256)$a$, $a$AND public.tfai_work_source_ok(p_company, s.id, s.blob_sha256) AND s.media_type <> 'application/x-ofx'$a$],
    ['public.tfai_source_document_date(uuid,uuid)', $a$  SELECT r.id INTO v_rec FROM public.tfai_extraction_record r$a$, $a$  SELECT (f.content ->> 'from')::date AS period_start, (f.content ->> 'to')::date AS period_end INTO s FROM public.tfai_statement_file f WHERE f.company_id = p_company AND f.source_id = p_source AND f.version_no = 1 AND f.content ->> 'to' IS NOT NULL;
  IF FOUND THEN RETURN jsonb_build_object('date', s.period_end, 'start', s.period_start, 'basis', 'STATEMENT_PERIOD'); END IF;
  SELECT r.id INTO v_rec FROM public.tfai_extraction_record r$a$],
    ['public.tfai_rec_compute(uuid,public.tfai_fiscal_period,boolean,jsonb,jsonb)', $a$THEN NULL WHEN x.record_id IS NULL THEN 'NOT_READ' WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') THEN 'NOT_ENTERED' END$a$,
      $a$THEN NULL WHEN public.tfai_bank_file_state(p_company, x.id) IN ('REPEATED', 'SET_ASIDE') THEN NULL WHEN public.tfai_bank_file_state(p_company, x.id) IS NOT NULL THEN 'NOT_ENTERED' WHEN x.record_id IS NULL THEN 'NOT_READ' WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') THEN 'NOT_ENTERED' END$a$],
    ['public.tfai_rec_facts(uuid,public.tfai_fiscal_period)', $a$tfai_reading_waits(p_company, per, '{INVESTMENT_STATEMENT}') w), '')$a$, $a$tfai_reading_waits(p_company, per, '{INVESTMENT_STATEMENT}') w), '') || coalesce((SELECT string_agg(concat_ws('|', f.source_id, f.version_no), ';' ORDER BY f.source_id, f.version_no) FROM public.tfai_statement_file f WHERE f.company_id = p_company), '')$a$],
    ['public.tfai_line_extras(uuid,date,date,uuid,jsonb)', $a$  SELECT jsonb_build_object(
    'accounts', $a$, $a$  SELECT jsonb_build_object(
    'files', public.tfai_bank_files(p_company, p_from, p_to, p_account),
    'accounts', $a$],
    ['public.tfai_home_waits(uuid)', $a$    'lines_clarify', $a$, $a$    'bank_files', (SELECT count(*) FROM (SELECT DISTINCT ON (f.source_id) f.state FROM public.tfai_statement_file f WHERE f.company_id = p_company ORDER BY f.source_id, f.version_no DESC) x WHERE x.state IN ('WAITING', 'STOPPED')),
    'lines_clarify', $a$],
    ['public.tfai_call_entry_app(jsonb,text,text)', $a$'book_check'$a$, $a$'book_check', 'bank_files_do'$a$],
    -- a statement can come in by the agent, where no person is signed in: the gap is written down for the company of the statement
    ['public.tfai_statement_coverage_check()', $a$    PERFORM public.tfai_exc_raise_system(r.code$a$, $a$    IF public.tfai_ctx_company_id() IS NULL THEN PERFORM public.tfai_recon_raise(NEW.company_id, r.code, 'MEDIUM', 'STATEMENT', NEW.id, jsonb_build_object('period_from', r.f, 'period_to', r.t, 'other_statement_id', r.other)); CONTINUE; END IF;
    PERFORM public.tfai_exc_raise_system(r.code$a$],
    -- of two checks that were written in the same moment, always the same one is named
    ['public.tfai_statement_wait(uuid,uuid)', $a$ORDER BY e.raised_at, e.id LIMIT 1$a$, $a$ORDER BY e.raised_at, array_position(ARRAY['BALANCE_MISMATCH', 'BALANCE_FAILED', 'CONTINUITY_GAP', 'STATEMENT_CHANGED', 'STATEMENT_OVERLAP', 'COVERAGE_OVERLAP'], e.code::text), e.id LIMIT 1$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END $do$;
DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(ofx_|bank_file|account_opening$|tool_bank_files_)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_bank_files_|bank_files_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('bank_files_do', 'tfai_tool_bank_files_do', true, 'DENY_BANK_FILES_DO', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{action,source_id,version_no,account_id,reason}', '{"version_no": {"type": "integer"}}', 'NO', 'ANY',
   'Only for a person in the web app: settle an OFX, QBO or QFX statement of a bank that waits or was stopped (line_confirm_list shows such files). ACCOUNT names the account it belongs to; OWED or CREDIT says what the balance of a card means; AGAIN checks it once more, for example after the statement before it has arrived; ASIDE with a reason leaves it out. None of its lines counts before a person has confirmed them.');
