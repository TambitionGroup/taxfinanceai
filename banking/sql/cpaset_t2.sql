-- R-094, R-095, R-179 (design section 12), TFAI-DEC-NEXT-004: the T2 return in the order of the forms, with the T183, the schedules, the instalments and the open points,
-- and the comparison with the filed return with a reason for each difference. Every line names its source; a line that rests on a missing answer stays empty.
-- Line numbers: CRA, T2 guide T4012 (pages of 2026-05-28) and RC4088 (2023), read 2026-12-27. Where the guide gives no number the line stands without one.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_form_row(p_mark text, p_line text, p_text text, p_entry text, p_amount bigint, p_source text) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('m', p_mark, 'r', jsonb_build_array(p_line, p_text, coalesce(p_entry, ''), p_amount, coalesce(p_source, ''))) $fn$;

CREATE FUNCTION public.tfai_form_sheet(p_name text, p_rows jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_marked_sheet(p_name, 'Line:TEXT|Description:TEXT|Entry:TEXT|Amount:MONEY|Source:TEXT', p_rows) || '{"page": true}'::jsonb $fn$;

-- a line of the calculation as the form shows it: what is deducted stands without a sign. Without a calculation the amount stays empty
CREATE FUNCTION public.tfai_form_step(x jsonb, p_mark text, p_form text, p_code text, p_text text) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_form_row(p_mark, CASE WHEN p_code ~ '^[0-9]' THEN p_code ELSE '' END, coalesce(p_text, s.v ->> 'label'), NULL, (s.v ->> 'amount')::bigint * CASE WHEN p_code IN ('311', '320', '331', '332', '608', '638', '639', '784', '840', '402') THEN -1 ELSE 1 END, coalesce(s.v ->> 'rule', 'Not calculated, see the sheet Open points'))
    FROM (SELECT 1) one LEFT JOIN LATERAL (SELECT z AS v FROM jsonb_array_elements(x -> 'steps') z WHERE z ->> 'form' = p_form AND z ->> 'code' = p_code LIMIT 1) s ON true
$fn$;

-- the accounts of a range of GIFI codes, one line for each code
CREATE FUNCTION public.tfai_form_gifi(p_rows jsonb, p_from text, p_to text, p_sign int) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(public.tfai_form_row('', q.code, q.name, NULL, q.amount, q.source) ORDER BY q.code), '[]'::jsonb)
    FROM (SELECT z ->> 'gifi' AS code, min(z ->> 'name') || CASE WHEN count(*) > 1 THEN ' and ' || (count(*) - 1) || ' more' ELSE '' END AS name, (p_sign * sum((z ->> 'balance')::bigint))::bigint AS amount,
                 'Trial balance, ' || left(string_agg(concat_ws(' ', nullif(z ->> 'account', z ->> 'name'), z ->> 'name'), ', ' ORDER BY z ->> 'account'), 300) || CASE WHEN bool_or(z ->> 'adjusted' <> '0') THEN ', with entries of the CPA' ELSE '' END AS source
            FROM jsonb_array_elements(p_rows) z WHERE z ->> 'gifi' BETWEEN p_from AND p_to GROUP BY 1 HAVING sum((z ->> 'balance')::bigint) <> 0) q
$fn$;

-- 12.11: the opening balance sheet of the first year. An account starts with its balance less the movements of the year. This holds only when the ledger has all
-- movements: then every income and expense account starts at zero. Otherwise the opening balances are not known and the schedule asks for them
CREATE FUNCTION public.tfai_form_opening(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH b AS MATERIALIZED (SELECT q.account, sum(q.debit - q.credit) AS moved FROM public.tfai_book_row(p_company, per.start_date, per.end_date) q GROUP BY 1),
  m AS MATERIALIZED (SELECT k.key, sum(b.moved)::bigint AS moved FROM b CROSS JOIN LATERAL (SELECT public.tfai_book_account_key(p_company, b.account) AS key) k GROUP BY 1),
  a AS MATERIALIZED (SELECT r, (r ->> 'balance')::bigint - coalesce((SELECT m.moved FROM m WHERE m.key = public.tfai_book_account_key(p_company, r ->> 'account')), 0) AS start FROM jsonb_array_elements(x -> 'accounts') r)
  SELECT jsonb_build_object('known', EXISTS (SELECT 1 FROM m) AND NOT EXISTS (SELECT 1 FROM a WHERE a.r ->> 'part' IN ('RV', 'CS', 'EX', 'FM', 'TX') AND a.start <> 0) AND (SELECT coalesce(sum(a.start), 0) = 0 FROM a),
           'rows', (SELECT coalesce(jsonb_agg(a.r || jsonb_build_object('balance', a.start, 'adjusted', 0)), '[]'::jsonb) FROM a WHERE a.r ->> 'part' IN ('CA', 'FA', 'CL', 'LL', 'EQ')))
$fn$;

-- the totals of the GIFI from the accounts with their codes: one place for the schedules and for the comparison with the filed return, so that both say the same.
-- Assets and expenses count with their debit balance, all others with their credit balance. The code of an accumulated amortization stands right after the one of its asset
CREATE FUNCTION public.tfai_form_totals(p_rows jsonb, p_net bigint) RETURNS TABLE (code text, label text, amount bigint)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH q AS MATERIALIZED (SELECT z ->> 'gifi' AS g, (z ->> 'balance')::bigint AS b FROM jsonb_array_elements(p_rows) z WHERE z ->> 'gifi' ~ '^[0-9]{4}$'),
  k AS MATERIALIZED (SELECT q.g, q.b, q.g IN ('1602', '1784', '1786', '1788', '1922') OR (right(q.g, 1) IN ('1', '3', '5', '7', '9') AND q.g NOT IN ('1601', '1783', '1785', '1787', '1921')) AS used FROM q),
  s AS (SELECT coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1000' AND '1599'), 0)::bigint AS cur,
               coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1600' AND '2009' AND NOT k.used), 0)::bigint AS cost, coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1600' AND '2009' AND k.used), 0)::bigint AS worn,
               coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '2010' AND '2179' AND right(k.g, 1) NOT IN ('1', '3', '5', '7', '9')), 0)::bigint AS rights,
               coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '2010' AND '2179' AND right(k.g, 1) IN ('1', '3', '5', '7', '9')), 0)::bigint AS rights_worn,
               coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '2180' AND '2589'), 0)::bigint AS long, coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1000' AND '2599'), 0)::bigint AS assets,
               -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '2600' AND '3139'), 0)::bigint AS soon, -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '3140' AND '3450'), 0)::bigint AS later,
               -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '2600' AND '3499'), 0)::bigint AS debts, -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '3500' AND '3849'), 0)::bigint AS equity,
               -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '3600' AND '3849'), 0)::bigint AS earned, -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '3600' AND '3699' OR k.g = '3849'), 0)::bigint AS opening,
               -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '8000' AND '8089'), 0)::bigint AS sales, -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '7000' AND '8299'), 0)::bigint AS revenue,
               coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '8300' AND '8519'), 0)::bigint AS sold, coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '8520' AND '9368'), 0)::bigint AS running,
               -coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '9370' AND '9899'), 0)::bigint AS farm
          FROM k)
  SELECT v.c, v.l, v.a FROM s CROSS JOIN LATERAL (VALUES
    ('1599', 'Total current assets', s.cur), ('2008', 'Total tangible capital assets', s.cost), ('2009', 'Total accumulated amortization of tangible capital assets', s.worn),
    ('2178', 'Total intangible capital assets', s.rights), ('2179', 'Total accumulated amortization of intangible capital assets', s.rights_worn), ('2589', 'Total long-term assets', s.long),
    ('2599', 'Total assets', s.assets), ('3139', 'Total current liabilities', s.soon), ('3450', 'Total long-term liabilities', s.later), ('3499', 'Total liabilities', s.debts),
    ('3600', 'Retained earnings or deficit', s.earned + p_net), ('3620', 'Total shareholder equity', s.equity + p_net), ('3640', 'Total liabilities and shareholder equity', s.debts + s.equity + p_net),
    ('3660', 'Retained earnings at the start of the year', s.opening), ('3680', 'Net income or loss', p_net), ('3849', 'Retained earnings at the end of the year', s.earned + p_net),
    ('8089', 'Total sales of goods and services', s.sales), ('8299', 'Total revenue', s.revenue), ('8518', 'Cost of sales', s.sold), ('8519', 'Gross profit or loss', s.sales - s.sold),
    ('9367', 'Total operating expenses', s.running), ('9368', 'Total expenses', s.sold + s.running), ('9369', 'Net non-farming income', s.revenue - s.sold - s.running),
    ('9970', 'Net income or loss before taxes', s.revenue - s.sold - s.running + s.farm), ('9999', 'Net income or loss after taxes', p_net)) v (c, l, a)
$fn$;

-- the balance sheet by GIFI code, for the end of the year (Schedule 100) and for the opening of the first year (Schedule 101). A part without an account is left out
CREATE FUNCTION public.tfai_form_balance(p_rows jsonb, p_net bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_sum jsonb := (SELECT jsonb_object_agg(t.code, t.amount) FROM public.tfai_form_totals(p_rows, p_net) t);
  v_out jsonb := '[]'::jsonb;
  v_part jsonb;
  k record;
BEGIN
  FOR k IN SELECT * FROM (VALUES (1, 'H', 'Assets', '', '', 1, ''), (2, '', '', '1000', '1599', 1, '1599'), (3, '', '', '1600', '2009', 1, '2008,2009'), (4, '', '', '2010', '2179', 1, '2178,2179'), (5, '', '', '2180', '2589', 1, '2589'), (6, '', '', '2590', '2599', 1, ''), (7, 'T', '', '', '', 1, '2599'),
                                 (8, 'H', 'Liabilities', '', '', 1, ''), (9, '', '', '2600', '3139', -1, '3139'), (10, '', '', '3140', '3450', -1, '3450'), (11, '', '', '3451', '3499', -1, ''), (12, 'T', '', '', '', 1, '3499'),
                                 (13, 'H', 'Shareholder equity', '', '', 1, ''), (14, '', '', '3500', '3599', -1, ''), (15, '', '', '', '', 1, '3600'), (16, 'T', '', '', '', 1, '3620'), (17, 'T', '', '', '', 1, '3640')) v (n, mark, head, a, b, sign, codes) ORDER BY v.n LOOP
    IF k.mark = 'H' THEN v_out := v_out || jsonb_build_array(public.tfai_form_row('H', '', k.head, NULL, NULL, NULL)); CONTINUE; END IF;
    v_part := CASE WHEN k.a <> '' THEN public.tfai_form_gifi(p_rows, k.a, k.b, k.sign) ELSE '[]'::jsonb END;
    v_out := v_out || v_part;
    CONTINUE WHEN k.codes = '' OR (k.a <> '' AND v_part = '[]'::jsonb AND k.codes NOT IN ('1599', '3139'));
    v_out := v_out || (SELECT jsonb_agg(public.tfai_form_row(CASE WHEN k.a <> '' THEN 'S' ELSE k.mark END, t.code, t.label, NULL, t.amount,
        CASE t.code WHEN '2008' THEN 'Sum of the assets above, at cost' WHEN '2009' THEN 'Sum of the accumulated amortization above' WHEN '2178' THEN 'Sum of the assets above, at cost' WHEN '2179' THEN 'Sum of the accumulated amortization above'
          WHEN '2599' THEN 'Sum of all assets' WHEN '3499' THEN 'Sum of all liabilities' WHEN '3600' THEN 'Line 3849' WHEN '3620' THEN 'Sum of the equity' WHEN '3640' THEN 'Lines 3499 and 3620, equal to line 2599' ELSE 'Sum of the lines above' END) ORDER BY t.code)
      FROM public.tfai_form_totals(p_rows, p_net) t WHERE t.code = ANY (string_to_array(k.codes, ',')) AND (t.code NOT IN ('2008', '2009', '2178', '2179') OR t.amount <> 0));
  END LOOP;
  IF v_sum ->> '2599' <> v_sum ->> '3640' THEN v_out := v_out || jsonb_build_array(public.tfai_form_row('', '', 'The balance sheet does not balance', NULL, (v_sum ->> '2599')::bigint - (v_sum ->> '3640')::bigint, 'Lines 2599 and 3640. The trial balance has to be corrected first')); END IF;
  RETURN v_out;
END
$fn$;

CREATE FUNCTION public.tfai_form_retained(p_rows jsonb, p_net bigint) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH t AS (SELECT jsonb_object_agg(q.code, q.amount) AS v FROM public.tfai_form_totals(p_rows, p_net) q),
  d AS (SELECT coalesce(sum((z ->> 'balance')::bigint), 0)::bigint AS paid FROM jsonb_array_elements(p_rows) z WHERE z ->> 'gifi' BETWEEN '3700' AND '3702')
  SELECT jsonb_build_array(public.tfai_form_row('H', '', 'Retained earnings', NULL, NULL, NULL), public.tfai_form_row('', '3660', 'Balance at the start of the year', NULL, (t.v ->> '3660')::bigint, 'Trial balance, codes 3600 to 3699 and 3849'), public.tfai_form_row('', '3680', 'Net income or loss', NULL, p_net, 'Schedule 125, line 9999'),
           public.tfai_form_row('', '3700', 'Dividends declared', NULL, d.paid, 'Trial balance, codes 3700 to 3702'))
      || public.tfai_form_gifi(p_rows, '3703', '3848', -1)
      || jsonb_build_array(public.tfai_form_row('T', '3849', 'Balance at the end of the year', NULL, (t.v ->> '3849')::bigint, 'Lines 3660 and 3680 less 3700, with the other changes')) FROM t CROSS JOIN d
$fn$;

CREATE FUNCTION public.tfai_form_income(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH t AS (SELECT x #> '{tb,rows}' AS r, (SELECT jsonb_object_agg(q.code, q.amount) FROM public.tfai_form_totals(x #> '{tb,rows}', (x #>> '{totals,net}')::bigint) q) AS v),
  p AS (SELECT t.r, t.v, public.tfai_form_gifi(t.r, '8000', '8089', -1) AS sales, public.tfai_form_gifi(t.r, '8300', '8519', 1) AS cost, public.tfai_form_gifi(t.r, '9370', '9899', -1) AS farm FROM t)
  SELECT jsonb_build_array(public.tfai_form_row('H', '', 'Revenue', NULL, NULL, NULL)) || p.sales || CASE WHEN p.sales <> '[]'::jsonb THEN jsonb_build_array(public.tfai_form_row('S', '8089', 'Total sales of goods and services', NULL, (p.v ->> '8089')::bigint, 'Sum of the lines above')) ELSE '[]'::jsonb END
      || public.tfai_form_gifi(p.r, '7000', '7999', -1) || public.tfai_form_gifi(p.r, '8090', '8299', -1) || jsonb_build_array(public.tfai_form_row('T', '8299', 'Total revenue', NULL, (p.v ->> '8299')::bigint, 'Sum of all revenue'))
      || CASE WHEN p.cost <> '[]'::jsonb THEN jsonb_build_array(public.tfai_form_row('H', '', 'Cost of sales', NULL, NULL, NULL)) || p.cost || jsonb_build_array(public.tfai_form_row('S', '8518', 'Cost of sales', NULL, (p.v ->> '8518')::bigint, 'Sum of the lines above'),
           public.tfai_form_row('S', '8519', 'Gross profit or loss', NULL, (p.v ->> '8519')::bigint, 'Line 8089 less 8518')) ELSE '[]'::jsonb END
      || jsonb_build_array(public.tfai_form_row('H', '', 'Operating expenses', NULL, NULL, NULL)) || public.tfai_form_gifi(p.r, '8520', '9368', 1) || jsonb_build_array(public.tfai_form_row('S', '9367', 'Total operating expenses', NULL, (p.v ->> '9367')::bigint, 'Sum of the lines above'),
           public.tfai_form_row('T', '9368', 'Total expenses', NULL, (p.v ->> '9368')::bigint, 'Cost of sales and operating expenses'), public.tfai_form_row('S', '9369', 'Net non-farming income', NULL, (p.v ->> '9369')::bigint, 'Line 8299 less 9368'))
      || CASE WHEN p.farm <> '[]'::jsonb THEN jsonb_build_array(public.tfai_form_row('H', '', 'Farming', NULL, NULL, NULL)) || p.farm ELSE '[]'::jsonb END
      || jsonb_build_array(public.tfai_form_row('S', '9970', 'Net income or loss before taxes', NULL, (p.v ->> '9970')::bigint, 'Line 9369 with the result of farming'), public.tfai_form_row('H', '', 'Income taxes and result', NULL, NULL, NULL)) || public.tfai_form_gifi(p.r, '9970', '9998', 1)
      || jsonb_build_array(public.tfai_form_row('T', '9999', 'Net income or loss after taxes', NULL, (p.v ->> '9999')::bigint, 'Goes to the first line of Schedule 1'))
    FROM p
$fn$;

-- the T183. The guide of the CRA names no line numbers for it; the amounts are the ones of the return
CREATE FUNCTION public.tfai_form_t183(per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_form_sheet('T183', jsonb_build_array(
    public.tfai_form_row('H', '', 'Information return for corporations filing electronically', NULL, NULL, NULL),
    public.tfai_form_row('', '', 'Name of the corporation', x #>> '{who,company}', NULL, 'Settings of the company'), public.tfai_form_row('', '', 'Business number', x #>> '{who,tax_account}', NULL, 'Settings of the company'),
    public.tfai_form_row('', '', 'Tax year', per.start_date || ' to ' || per.end_date, NULL, 'Fiscal year'), public.tfai_form_row('', '', 'E-mail address of the corporation', x #>> '{who,email}', NULL, 'Settings of the company'),
    public.tfai_form_row('H', '', 'Amounts of the return', NULL, NULL, NULL),
    public.tfai_form_row('', '300', 'Net income or loss for income tax purposes', NULL, (x ->> 'net_income')::bigint, 'Schedule 1'), public.tfai_form_step(x, '', 'T2', '700', 'Part I tax payable'), public.tfai_form_row('', '710', 'Part III.1 tax payable', NULL, NULL, 'Not calculated here. The CPA enters it when it applies'),
    public.tfai_form_step(x, '', 'T2', '712', 'Part IV tax payable'), public.tfai_form_row('', '705, 716 to 728', 'Taxes of the other Parts', NULL, NULL, 'Not calculated here. The CPA enters them when they apply'), public.tfai_form_step(x, '', 'T2', '760', 'Net provincial tax payable'),
    public.tfai_form_row('H', '', 'Declaration and authorization', NULL, NULL, NULL),
    public.tfai_form_row('', '', 'Name of the authorized signing officer', NULL, NULL, 'Filled in on signing'), public.tfai_form_row('', '', 'Position', NULL, NULL, 'Filled in on signing'), public.tfai_form_row('', '', 'Signature', NULL, NULL, 'Signed before the return is transmitted'),
    public.tfai_form_row('', '', 'Date', NULL, NULL, 'Filled in on signing'),
    public.tfai_form_row('H', '', 'Transmitter', NULL, NULL, NULL), public.tfai_form_row('', '', 'Name of the firm', x #>> '{firm,firm}', NULL, 'Settings of the CPA firm'), public.tfai_form_row('', '', 'EFILE number', NULL, NULL, 'The CPA enters it'),
    public.tfai_form_row('', '', 'The signed original is kept for at least six years after the day the return was filed. It goes to the CRA only on request.', NULL, NULL, 'CRA, T183CORP page of 2011-05-24, read 2026-12-27'))) || '{"page": false}'::jsonb
$fn$;

CREATE FUNCTION public.tfai_form_pages(per public.tfai_fiscal_period, x jsonb, p_schedules jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  y jsonb := x -> 'answers';
  w jsonb := x -> 'work';
  v_ccpc boolean := (x #>> '{answers,ccpc}') = 'YES';
  v_calc boolean := x ->> 'state' = 'CALCULATED';
  v_cpa text := 'The CPA answers';
  v_enter text := 'Not calculated here. The CPA enters it when it applies';
  v_rate text := '30 2/3%';
  v_general text := CASE WHEN (x #>> '{answers,ccpc}') = 'YES' THEN '638' ELSE '639' END;
  v_350 numeric := (w #>> '{rates,RDTOH_PART}')::numeric;
  v_tax bigint := (x ->> 'taxable')::bigint;
  v_base bigint := CASE WHEN x ->> 'state' = 'CALCULATED' THEN (x ->> 'sbd_base')::bigint END;
  v_aii bigint := CASE WHEN (x #>> '{answers,ccpc}') = 'YES' AND x ->> 'state' = 'CALCULATED' THEN (x ->> 'investment_income')::bigint WHEN x ->> 'state' = 'CALCULATED' THEN 0 END;
  v_one jsonb;
  v_two jsonb;
BEGIN
  v_one := jsonb_build_array(
    public.tfai_form_row('H', '', 'Page 1, identification', NULL, NULL, NULL), public.tfai_form_row('', '001', 'Business number', x #>> '{who,tax_account}', NULL, 'Settings of the company'), public.tfai_form_row('', '002', 'Name of the corporation', x #>> '{who,company}', NULL, 'Settings of the company'),
    public.tfai_form_row('', '010', 'Has the address of the head office changed since the last return?', NULL, NULL, v_cpa), public.tfai_form_row('', '011', 'Head office, street', x #>> '{who,street}', NULL, 'Settings of the company'), public.tfai_form_row('', '015', 'City', x #>> '{who,city}', NULL, 'Settings of the company'),
    public.tfai_form_row('', '016', 'Province', x #>> '{who,province}', NULL, 'Settings of the company'), public.tfai_form_row('', '018', 'Postal code', x #>> '{who,postal}', NULL, 'Settings of the company'),
    public.tfai_form_row('', '020', 'Has the mailing address changed since the last return?', NULL, NULL, v_cpa), public.tfai_form_row('', '030', 'Has the location of the books and records changed since the last return?', NULL, NULL, v_cpa),
    public.tfai_form_row('', '040', 'Type of corporation at the end of the tax year', CASE WHEN v_ccpc THEN '1, Canadian-controlled private corporation' END, NULL, CASE y ->> 'ccpc' WHEN 'YES' THEN 'Answer for the year' WHEN 'NO' THEN 'Not a Canadian-controlled private corporation all year. The CPA chooses the type' ELSE 'The answer is missing' END),
    public.tfai_form_row('', '043', 'Day of a change of the type in the year', NULL, NULL, v_cpa), public.tfai_form_row('', '060', 'First day of the tax year', per.start_date::text, NULL, 'Fiscal year'), public.tfai_form_row('', '061', 'Last day of the tax year', per.end_date::text, NULL, 'Fiscal year'),
    public.tfai_form_row('', '063', 'Has control been acquired since the last tax year?', NULL, NULL, v_cpa), public.tfai_form_row('', '066', 'Is the last day of the tax year a deemed year-end?', NULL, NULL, v_cpa), public.tfai_form_row('', '067', 'Is it a professional corporation that is a member of a partnership?', NULL, NULL, v_cpa),
    public.tfai_form_row('', '070', 'Is this the first return after incorporation?', CASE WHEN x #>> '{who,incorporated}' IS NULL THEN NULL WHEN (x ->> 'first_year')::boolean THEN 'Yes' ELSE 'No' END, NULL, coalesce('Incorporated on ' || (x #>> '{who,incorporated}') || ', settings of the company', 'The day of incorporation is missing in the settings')),
    public.tfai_form_row('', '071', 'Is this the first return after an amalgamation?', NULL, NULL, v_cpa), public.tfai_form_row('', '072', 'Has a subsidiary been wound up in the year?', NULL, NULL, v_cpa), public.tfai_form_row('', '076', 'Is this the last tax year before an amalgamation?', NULL, NULL, v_cpa),
    public.tfai_form_row('', '078', 'Is this the last return up to dissolution?', NULL, NULL, v_cpa), public.tfai_form_row('', '079', 'Functional currency, if an election was made', NULL, NULL, v_cpa),
    public.tfai_form_row('', '080', 'Is the corporation a resident of Canada?', CASE WHEN v_ccpc THEN 'Yes' END, NULL, CASE WHEN v_ccpc THEN 'It is a Canadian-controlled private corporation' ELSE v_cpa END), public.tfai_form_row('', '082', 'Does a non-resident corporation claim an exemption under a tax treaty?', NULL, NULL, v_cpa),
    public.tfai_form_row('', '085', 'Is the corporation exempt from tax?', NULL, NULL, v_cpa), public.tfai_form_row('H', '', 'Page 2, schedules of this return', NULL, NULL, NULL))
    || (SELECT coalesce(jsonb_agg(public.tfai_form_row('', 'Schedule ' || (s ->> 'code'), s ->> 'title', CASE WHEN s ->> 'state' = 'UNCLEAR' THEN 'To be decided' WHEN (s ->> 'calculated')::boolean THEN 'Attached' ELSE 'Needed, not calculated here' END, NULL, coalesce(s ->> 'reason', s ->> 'why')) ORDER BY n), '[]'::jsonb)
          FROM jsonb_array_elements(p_schedules) WITH ORDINALITY z (s, n) WHERE s ->> 'state' <> 'NOT_NEEDED')
    || jsonb_build_array(public.tfai_form_row('H', '', 'Page 3, further information', NULL, NULL, NULL), public.tfai_form_row('', '280', 'Is the corporation inactive?', CASE WHEN (x #>> '{totals,revenue}')::bigint <> 0 THEN 'No' END, NULL, CASE WHEN (x #>> '{totals,revenue}')::bigint <> 0 THEN 'The ledger shows revenue' ELSE v_cpa END),
    public.tfai_form_row('', '284', 'Main products or services', NULL, NULL, v_cpa), public.tfai_form_row('', '285', 'Share of the revenue in percent', NULL, NULL, v_cpa), public.tfai_form_row('', '290', 'Was it a substantive Canadian-controlled private corporation at any time in the year?', NULL, NULL, v_cpa),
    public.tfai_form_row('', '291', 'Did the corporation immigrate to Canada in the year?', NULL, NULL, v_cpa), public.tfai_form_row('', '292', 'Did the corporation emigrate from Canada in the year?', NULL, NULL, v_cpa), public.tfai_form_row('', '293', 'Is it to be considered for quarterly instalments?', NULL, NULL, v_cpa),
    public.tfai_form_row('', '295', 'Construction: were there subcontractors in the year?', NULL, NULL, v_cpa),
    public.tfai_form_row('H', '', 'Page 3, taxable income', NULL, NULL, NULL), public.tfai_form_row('', '300', 'Net income or loss for income tax purposes', NULL, (x ->> 'net_income')::bigint, 'Schedule 1'),
    public.tfai_form_step(x, '', 'T2', '311', 'Deduct: charitable donations'), public.tfai_form_step(x, '', 'T2', '320', 'Deduct: taxable dividends deductible'), public.tfai_form_step(x, '', 'T2', '331', 'Deduct: non-capital losses of other tax years'), public.tfai_form_step(x, '', 'T2', '332', 'Deduct: net capital losses of other tax years'),
    public.tfai_form_row('', '312 to 355', 'Further deductions and additions of this page', NULL, NULL, v_enter), public.tfai_form_step(x, 'T', 'T2', '360', 'Taxable income'));

  v_two := jsonb_build_array(
    public.tfai_form_row('H', '', 'Page 4, small business deduction', NULL, NULL, NULL), public.tfai_form_step(x, '', 'T2', '400', 'Income from active business carried on in Canada'), public.tfai_form_row('', '405', 'Taxable income for this deduction', NULL, CASE WHEN v_ccpc THEN v_tax WHEN v_calc THEN 0 END, 'Line 360'),
    public.tfai_form_step(x, '', 'T2', '410', 'Business limit'), public.tfai_form_row('', '', 'Passive income of the year before', NULL, (y ->> 'aaii')::bigint, 'Answer for the year'), public.tfai_form_row('', '', 'Taxable capital of the year before', NULL, (y ->> 'taxable_capital')::bigint, 'Answer for the year'),
    public.tfai_form_step(x, '', 'T2', '426', 'Reduced business limit'), public.tfai_form_row('', '428', 'Reduced business limit after an assignment', NULL, CASE WHEN v_ccpc AND v_calc THEN (w ->> 'fed_limit')::bigint WHEN v_calc THEN 0 END, 'Line 426. An assignment under subsection 125(3.2) is not known here'),
    public.tfai_form_step(x, 'T', 'T2', '430', 'Small business deduction'),
    public.tfai_form_row('H', '', 'Page 5, general tax reduction', NULL, NULL, NULL), public.tfai_form_row('', '', 'Taxable income', NULL, v_tax, 'Line 360'), public.tfai_form_row('', '', 'Deduct: income with the small business deduction', NULL, v_base, 'The least of lines 400, 405 and 428'),
    public.tfai_form_row('', '', 'Deduct: income of a personal services business', NULL, CASE WHEN v_calc THEN (w ->> 'psb_income')::bigint END, 'Answer for the year'), public.tfai_form_row('', '', 'Deduct: investment income with refundable tax', NULL, CASE WHEN v_calc THEN (w ->> 'ref_base')::bigint END, 'Line 440, at most the income without the small business deduction'),
    public.tfai_form_row('S', '', 'Income for the general tax reduction', NULL, CASE WHEN v_calc THEN greatest(v_tax - v_base - (w ->> 'psb_income')::bigint - (w ->> 'ref_base')::bigint, 0) END, 'The lines above'), public.tfai_form_step(x, 'T', 'T2', v_general, 'General tax reduction'),
    public.tfai_form_row('H', '', 'Page 6, refundable portion of Part I tax', NULL, NULL, NULL), public.tfai_form_row('', '440', 'Aggregate investment income', NULL, v_aii, 'Schedule 7, line 092'), public.tfai_form_row('', '445', 'Foreign investment income', NULL, NULL, 'The records do not separate it. The CPA enters it when it applies'),
    public.tfai_form_row('', '', v_rate || ' of line 440', NULL, round(v_aii * v_350)::bigint, 'Income Tax Act, subsection 129(4)'), public.tfai_form_row('', '', v_rate || ' of taxable income without the small business deduction', NULL, round(greatest(v_tax - v_base, 0) * v_350)::bigint, 'Income Tax Act, subsection 129(4)'),
    public.tfai_form_step(x, '', 'T2', '700', 'Part I tax payable'), public.tfai_form_row('T', '450', 'Refundable portion of Part I tax', NULL, (w #>> '{rdtoh,part1}')::bigint, CASE WHEN v_ccpc THEN 'The least of the three amounts above' ELSE 'Only for a Canadian-controlled private corporation' END),
    public.tfai_form_row('H', '', 'Page 7, refundable dividend tax on hand and dividend refund', NULL, NULL, NULL), public.tfai_form_row('', '', 'Eligible balance at the start of the year, after the refund of the year before', NULL, (w #>> '{rdtoh,e_open}')::bigint, 'Register of tax balances'),
    public.tfai_form_row('', '', 'Add: Part IV tax on eligible dividends', NULL, (w #>> '{rdtoh,part4_e}')::bigint, 'Line 712, by box 24 of the T5 slips'), public.tfai_form_row('S', '530', 'Eligible refundable dividend tax on hand at the end of the year', NULL, (w #>> '{rdtoh,e_end}')::bigint, 'The lines above'),
    public.tfai_form_row('', '', 'Non-eligible balance at the start of the year, after the refund of the year before', NULL, (w #>> '{rdtoh,n_open}')::bigint, 'Register of tax balances'), public.tfai_form_row('', '450', 'Add: refundable portion of Part I tax', NULL, (w #>> '{rdtoh,part1}')::bigint, 'Page 6'),
    public.tfai_form_row('', '', 'Add: other Part IV tax', NULL, (w #>> '{rdtoh,part4_n}')::bigint, 'Line 712'), public.tfai_form_row('S', '545', 'Non-eligible refundable dividend tax on hand at the end of the year', NULL, (w #>> '{rdtoh,n_end}')::bigint, 'The lines above'),
    public.tfai_form_row('', '', 'Eligible dividends paid in the year', NULL, (x #>> '{dividends,eligible}')::bigint, 'Register of dividends'), public.tfai_form_row('', '', 'Other taxable dividends paid in the year', NULL, (x #>> '{dividends,other}')::bigint, 'Register of dividends'), public.tfai_form_step(x, 'T', 'T2', '784', 'Dividend refund'),
    public.tfai_form_row('H', '', 'Page 8, Part I tax', NULL, NULL, NULL), public.tfai_form_step(x, '', 'T2', '550', 'Base amount of Part I tax'), public.tfai_form_step(x, '', 'T2', '560', 'Additional tax on a personal services business'), public.tfai_form_row('', '602', 'Recapture of investment tax credit', NULL, NULL, v_enter),
    public.tfai_form_step(x, '', 'T2', '604', 'Refundable tax on investment income'), public.tfai_form_step(x, '', 'T2', '430', 'Deduct: small business deduction'), public.tfai_form_step(x, '', 'T2', '608', 'Deduct: federal tax abatement'), public.tfai_form_step(x, '', 'T2', v_general, 'Deduct: general tax reduction'),
    public.tfai_form_row('', '616 to 652', 'Further credits and deductions of this page', NULL, NULL, v_enter), public.tfai_form_step(x, 'T', 'T2', '700', 'Part I tax payable'))
   || jsonb_build_array(
    public.tfai_form_row('H', '', 'Page 9, summary of tax and credits', NULL, NULL, NULL), public.tfai_form_step(x, '', 'T2', '700', 'Part I tax payable'), public.tfai_form_row('', '710', 'Part III.1 tax payable', NULL, NULL, v_enter), public.tfai_form_step(x, '', 'T2', '712', 'Part IV tax payable'),
    public.tfai_form_row('', '705, 716 to 728', 'Taxes of the other Parts', NULL, NULL, v_enter), public.tfai_form_row('S', '', 'Total federal tax', NULL, CASE WHEN v_calc THEN (x ->> 'federal')::bigint END, 'Lines 700 and 712'),
    public.tfai_form_row('', '750', 'Province or territory', CASE WHEN y ->> 'establishments' = 'ONTARIO' THEN 'Ontario' END, NULL, CASE WHEN y ? 'establishments' THEN 'Answer for the year' ELSE 'The answer is missing' END), public.tfai_form_step(x, '', 'T2', '760', 'Net provincial tax payable'), public.tfai_form_step(x, 'S', 'T2', '770', 'Total tax payable'),
    public.tfai_form_row('', '780', 'Refund of investment tax credit', NULL, NULL, v_enter), public.tfai_form_step(x, '', 'T2', '784', 'Deduct: dividend refund'), public.tfai_form_row('', '788 to 812', 'Further refunds and credits of this page', NULL, NULL, v_enter), public.tfai_form_step(x, '', 'T2', '840', 'Deduct: tax instalments and payments'),
    public.tfai_form_step(x, 'T', 'T2', 'B', 'Balance: owed, or refund with a minus sign'),
    public.tfai_form_row('', '896', 'Is the balance due three months after the end of the year?', CASE WHEN x ->> 'balance_due' > public.tfai_months_after(per.end_date, 2)::text THEN 'Yes' WHEN v_calc THEN 'No' END, NULL, 'Balance due on ' || (x ->> 'balance_due') || ', calendar of the company'),
    public.tfai_form_row('', '894', 'What to do with a refund', NULL, NULL, v_cpa), public.tfai_form_row('', '920', 'EFILE number of the preparer', NULL, NULL, 'The CPA enters it'),
    public.tfai_form_row('H', '', 'Page 9, certification', NULL, NULL, NULL), public.tfai_form_row('', '950 to 954', 'Name and position of the authorized signing officer', NULL, NULL, 'Filled in on signing'), public.tfai_form_row('', '955', 'Date', NULL, NULL, 'Filled in on signing'),
    public.tfai_form_row('', '956', 'Telephone number', x #>> '{who,phone}', NULL, 'Settings of the company'), public.tfai_form_row('', '', 'Signature', NULL, NULL, 'Stays empty until the return is signed'), public.tfai_form_row('', '957 to 959', 'Contact person, if it is another person', NULL, NULL, v_cpa),
    public.tfai_form_row('', '990', 'Language of correspondence', NULL, NULL, v_cpa));
  RETURN jsonb_build_array(public.tfai_form_sheet('Return pages 1 to 3', v_one), public.tfai_form_sheet('Return pages 4 to 9', v_two));
END
$fn$;

-- Schedule 1: what is added and what is deducted, each without a sign, and the net income of line 300
CREATE FUNCTION public.tfai_form_schedule_1(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH s AS MATERIALIZED (SELECT n, z ->> 'code' AS code, z ->> 'label' AS label, (z ->> 'amount')::bigint AS amount, z ->> 'rule' AS rule, z ->> 'code' BETWEEN '396' AND '499' AS less FROM jsonb_array_elements(x -> 'sch1') WITH ORDINALITY q (z, n) WHERE z ->> 'form' = 'S1')
  SELECT (SELECT jsonb_agg(public.tfai_form_row('', '', s.label, NULL, s.amount, s.rule)) FROM s WHERE s.code = 'A')
      || jsonb_build_array(public.tfai_form_row('H', '', 'Add', NULL, NULL, NULL)) || (SELECT coalesce(jsonb_agg(public.tfai_form_row('', s.code, s.label, NULL, s.amount, s.rule) ORDER BY s.n), '[]'::jsonb) FROM s WHERE s.code <> 'A' AND NOT s.less)
      || jsonb_build_array(public.tfai_form_row('S', '500', 'Total added', NULL, (SELECT coalesce(sum(s.amount), 0)::bigint FROM s WHERE s.code <> 'A' AND NOT s.less), 'Sum of the lines above'), public.tfai_form_row('H', '', 'Deduct', NULL, NULL, NULL))
      || (SELECT coalesce(jsonb_agg(public.tfai_form_row('', s.code, s.label, NULL, -s.amount, s.rule) ORDER BY s.n), '[]'::jsonb) FROM s WHERE s.code <> 'A' AND s.less)
      || jsonb_build_array(public.tfai_form_row('S', '510', 'Total deducted', NULL, (SELECT coalesce(-sum(s.amount), 0)::bigint FROM s WHERE s.code <> 'A' AND s.less), 'Sum of the lines above'),
           public.tfai_form_row('T', '300', 'Net income or loss for income tax purposes', NULL, (x ->> 'net_income')::bigint, 'To line 300 of the return'))
$fn$;

-- Schedule 4: what was carried in, the loss of the year, what is used here and what goes back to the three years before
CREATE FUNCTION public.tfai_form_schedule_4(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH w AS (SELECT x -> 'work' AS w, x ->> 'state' = 'CALCULATED' AS calc),
  v AS (SELECT calc, coalesce((w ->> 'loss_open')::bigint, 0) AS o, (w ->> 'loss_year')::bigint AS y, (w ->> 'loss')::bigint AS u, (w #>> '{loss_back,0}')::bigint AS b1, (w #>> '{loss_back,1}')::bigint AS b2, (w #>> '{loss_back,2}')::bigint AS b3,
               coalesce((w ->> 'caploss_open')::bigint, 0) AS co, round(greatest(-(x ->> 'net_gain')::bigint, 0) * 0.5)::bigint AS cy, (w ->> 'caploss')::bigint AS cu FROM w)
  SELECT jsonb_build_array(public.tfai_form_row('H', '', 'Non-capital losses', NULL, NULL, NULL), public.tfai_form_row('', '102', 'Balance at the start of the year', NULL, v.o, 'Register of tax balances, confirmed balances only. Losses that have expired are not in it'),
      public.tfai_form_row('', '110', 'Loss of the year', NULL, CASE WHEN calc THEN v.y END, 'Line 300 less lines 320 and 332, when it is below zero'), public.tfai_form_row('', '130', 'Deduct: used in this year', NULL, CASE WHEN calc THEN v.u END, 'Line 331'),
      public.tfai_form_row('', '901', 'Deduct: carried back to the first year before', NULL, CASE WHEN calc THEN v.b1 END, 'Answer for the year'), public.tfai_form_row('', '902', 'Deduct: carried back to the second year before', NULL, CASE WHEN calc THEN v.b2 END, 'Answer for the year'),
      public.tfai_form_row('', '903', 'Deduct: carried back to the third year before', NULL, CASE WHEN calc THEN v.b3 END, 'Answer for the year'), public.tfai_form_row('T', '180', 'Balance at the end of the year', NULL, CASE WHEN calc THEN v.o + v.y - v.u - v.b1 - v.b2 - v.b3 END, 'The lines above'),
      public.tfai_form_row('H', '', 'Net capital losses, one half of the capital loss', NULL, NULL, NULL), public.tfai_form_row('', '', 'Balance at the start of the year', NULL, v.co, 'Register of tax balances, confirmed balances only'), public.tfai_form_row('', '', 'Loss of the year', NULL, v.cy, 'One half of the net loss on the disposals of the year'),
      public.tfai_form_row('', '', 'Deduct: used in this year', NULL, CASE WHEN calc THEN v.cu END, 'Line 332'), public.tfai_form_row('T', '', 'Balance at the end of the year', NULL, CASE WHEN calc THEN v.co + v.cy - v.cu END, 'The lines above'),
      public.tfai_form_row('', '', 'The form states capital losses in full. A capital loss carried back is entered by the CPA.', NULL, NULL, 'The CPA answers')) FROM v
$fn$;

CREATE FUNCTION public.tfai_form_schedule_7(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH w AS (SELECT x -> 'work' AS w, x ->> 'state' = 'CALCULATED' AS calc)
  SELECT jsonb_build_array(public.tfai_form_row('H', '', 'Aggregate investment income', NULL, NULL, NULL), public.tfai_form_row('', '002', 'Taxable capital gains', NULL, round(greatest((x ->> 'net_gain')::bigint, 0) * 0.5)::bigint, 'One half of the net gain, sheet Schedule 1, line 113'),
      public.tfai_form_row('', '022', 'Deduct: net capital losses of other years', NULL, CASE WHEN calc THEN (w ->> 'caploss')::bigint END, 'Line 332 of the return'), public.tfai_form_row('', '032', 'Income from property, with the dividends', NULL, (w ->> 'interest')::bigint + greatest((w ->> 'dividends')::bigint, 0), 'Income accounts of the investments in the ledger'),
      public.tfai_form_row('', '062', 'Deduct: taxable dividends deductible', NULL, (w ->> 'deducted')::bigint, 'Line 320 of the return'), public.tfai_form_row('T', '092', 'Aggregate investment income', NULL, CASE WHEN calc THEN (x ->> 'investment_income')::bigint END, 'To line 440 of the return, not below zero'),
      public.tfai_form_row('', '079', 'Foreign investment income', NULL, NULL, 'The records do not separate it. The CPA enters it when it applies'),
      public.tfai_form_row('H', '', 'Income from an active business', NULL, NULL, NULL), public.tfai_form_row('', '', 'Net income for income tax purposes', NULL, (x ->> 'net_income')::bigint, 'Line 300 of the return'), public.tfai_form_step(x, 'T', 'T2', '400', 'Income from active business, to line 400 of the return')) FROM w
$fn$;

CREATE FUNCTION public.tfai_form_schedule_8(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_marked_sheet('Schedule 8', '200 Class:TEXT|201 Opening balance:MONEY|203 Additions:MONEY|225 Of them accelerated:MONEY|207 Proceeds:MONEY|212 Rate in percent:TEXT|213 Recapture:MONEY|215 Terminal loss:MONEY|217 Claim:MONEY|220 Closing balance:MONEY|Source:TEXT',
      coalesce((SELECT jsonb_agg(jsonb_build_object('m', '', 'r', jsonb_build_array(concat_ws(', ', l ->> 'class', l ->> 'vehicle', l ->> 'title'), l -> 'open', l -> 'add', (l ->> 'aiip')::bigint + (l ->> 'riip')::bigint, l -> 'out', coalesce(l ->> 'rate', ''), l -> 'recapture', l -> 'terminal', l -> 'claim', l -> 'close',
          CASE WHEN l ->> 'state' <> 'OK' THEN 'Not worked out, see the sheet Open points' WHEN l ->> 'claim_basis' = 'CPA' THEN 'Register of assets. The claim is the one of the CPA' ELSE 'Register of assets. The largest claim, as a proposal' END)) ORDER BY n) FROM jsonb_array_elements(x #> '{cca,lines}') WITH ORDINALITY z (l, n)), '[]'::jsonb)
      || jsonb_build_array(jsonb_build_object('m', 'T', 'r', (SELECT jsonb_build_array('Total', NULL, sum((l ->> 'add')::bigint), sum((l ->> 'aiip')::bigint + (l ->> 'riip')::bigint), sum((l ->> 'out')::bigint), '', sum((l ->> 'recapture')::bigint), sum((l ->> 'terminal')::bigint), sum((l ->> 'claim')::bigint), NULL, 'Lines 107, 404 and 403 of Schedule 1')
          FROM jsonb_array_elements(x #> '{cca,lines}') l)))) || '{"page": true}'::jsonb
$fn$;

CREATE FUNCTION public.tfai_form_schedule_50(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH h AS (SELECT e.content ->> 'name' AS name, (e.content ->> 'percent')::numeric AS part, coalesce(e.content ->> 'shares', '') AS shares, e.id FROM public.tfai_register_at(p_company, 'SHAREHOLDER', per.end_date) e WHERE (e.content ->> 'percent')::numeric >= 10 ORDER BY 2 DESC, e.id LIMIT 10)
  SELECT public.tfai_marked_sheet('Schedule 50', '100 Name:TEXT|200 Business number:TEXT|300 Social insurance number:TEXT|350 Trust number:TEXT|400 Common shares in percent:TEXT|500 Preferred shares in percent:TEXT|Source:TEXT',
      coalesce((SELECT jsonb_agg(jsonb_build_object('m', '', 'r', jsonb_build_array(h.name, '', '', '', CASE WHEN h.shares ~* 'prefer' THEN '' ELSE trim_scale(h.part)::text END, CASE WHEN h.shares ~* 'prefer' THEN trim_scale(h.part)::text ELSE '' END, concat_ws(', ', 'Register of shareholders', nullif(h.shares, ''), 'the CPA enters the numbers'))) ORDER BY h.part DESC, h.id) FROM h), '[]'::jsonb)) || '{"page": true}'::jsonb
$fn$;

CREATE FUNCTION public.tfai_form_schedule_500(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH w AS (SELECT x -> 'work' AS w, x #> '{work,rates}' AS r, x ->> 'state' = 'CALCULATED' AS calc, x #>> '{answers,ccpc}' = 'YES' AS ccpc),
  p AS (SELECT w.*, trim_scale(round((r ->> 'ON_BASIC')::numeric * 100, 6))::text AS basic, trim_scale(round(((r ->> 'ON_BASIC')::numeric - (r ->> 'ON_SMALL')::numeric) * 100, 6))::text AS less FROM w)
  SELECT jsonb_build_array(public.tfai_form_row('H', '', 'Ontario basic income tax', NULL, NULL, NULL), public.tfai_form_row('', '', 'Taxable income, all of it earned in Ontario', NULL, (x ->> 'taxable')::bigint, 'Line 360 of the return'), public.tfai_form_row('', '', 'Rate in percent', p.basic, NULL, 'Sheet Rates, by days of the year'),
      public.tfai_form_step(x, 'S', 'S5', '270', 'Ontario basic income tax, to Schedule 5'), public.tfai_form_row('H', '', 'Ontario small business deduction', NULL, NULL, NULL), public.tfai_form_step(x, '', 'T2', '400', 'Income from active business'),
      public.tfai_form_row('', '', 'Taxable income', NULL, (x ->> 'taxable')::bigint, 'Line 360 of the return'), public.tfai_form_row('', '', 'Ontario business limit', NULL, CASE WHEN p.calc THEN CASE WHEN p.ccpc THEN (w ->> 'on_limit')::bigint ELSE 0 END END, 'Line 410, reduced by taxable capital only'),
      public.tfai_form_row('S', '', 'The least of the three', NULL, CASE WHEN p.calc THEN (w ->> 'on_base')::bigint END, 'The lines above'), public.tfai_form_row('', '', 'Rate in percent', p.less, NULL, 'Basic rate less the small business rate, sheet Rates, by days of the year'),
      public.tfai_form_step(x, 'S', 'S5', '402', 'Ontario small business deduction, to Schedule 5'), public.tfai_form_step(x, 'T', 'T2', '760', 'Ontario tax')) FROM p
$fn$;

CREATE FUNCTION public.tfai_form_schedule_141(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS (SELECT 'The CPA answers' AS c)
  SELECT jsonb_build_array(public.tfai_form_row('H', '', 'Part 1, the person who prepared or reported on the financial statements', NULL, NULL, NULL), public.tfai_form_row('', '', 'Can the person be identified?', CASE WHEN x #>> '{firm,firm}' IS NOT NULL THEN 'Yes, ' || (x #>> '{firm,firm}') END, NULL, CASE WHEN x #>> '{firm,firm}' IS NOT NULL THEN 'Settings of the CPA firm' ELSE a.c END),
      public.tfai_form_row('', '', 'Has the person a professional designation in accounting?', NULL, NULL, a.c), public.tfai_form_row('', '', 'Is the person connected with the corporation?', NULL, NULL, a.c),
      public.tfai_form_row('H', '', 'Part 2, type of involvement', NULL, NULL, NULL), public.tfai_form_row('', '', 'Type of involvement', 'Compilation engagement', NULL, 'As in paper P01. The CPA confirms it'), public.tfai_form_row('', '099', 'Reservations of the auditor or reviewer', NULL, NULL, 'Asked only for an audit or a review'),
      public.tfai_form_row('H', '', 'Part 4, notes and other information', NULL, NULL, NULL), public.tfai_form_row('', '101', 'Were notes to the financial statements prepared?', 'Yes', NULL, 'Note 1 of paper P01'), public.tfai_form_row('', '104', 'Are subsequent events mentioned in the notes?', NULL, NULL, a.c),
      public.tfai_form_row('', '105', 'Is a revaluation of assets mentioned in the notes?', NULL, NULL, a.c), public.tfai_form_row('', '106', 'Are contingent liabilities mentioned in the notes?', NULL, NULL, a.c), public.tfai_form_row('', '107', 'Are commitments mentioned in the notes?', NULL, NULL, a.c),
      public.tfai_form_row('', '108', 'Has the corporation investments in joint ventures or partnerships?', NULL, NULL, a.c), public.tfai_form_row('', '200', 'Was an impairment or a change in fair value recorded?', NULL, NULL, 'The CPA answers. Lines 210 to 236 follow only after a yes'), public.tfai_form_row('', '265', 'Was the opening equity restated?', NULL, NULL, a.c),
      public.tfai_form_row('H', '', 'Part 5, the person who prepared the return', NULL, NULL, NULL), public.tfai_form_row('', '', 'How the information was prepared', NULL, NULL, a.c)) FROM a
$fn$;

-- The return as paper P04. The order is the one of the filed set: T183, the return, the instalments, the financial statement information, the schedules; then what is
-- still open and the rates. A schedule that the list does not need is left out
CREATE FUNCTION public.tfai_paper_t2(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb := public.tfai_paper_schedules(p_company, per, x);
  i jsonb := public.tfai_tax_instalments(p_company, per, x);
  v_net bigint := (x #>> '{totals,net}')::bigint;
  v_need text[];
  v_open jsonb;
  v_ask jsonb := coalesce(x -> 'questions', '[]'::jsonb) || coalesce(i -> 'questions', '[]'::jsonb);
  v_sheets jsonb;
  v_part jsonb;
BEGIN
  SELECT coalesce(array_agg(z ->> 'code'), '{}'::text[]) INTO v_need FROM jsonb_array_elements(s) z WHERE z ->> 'state' <> 'NOT_NEEDED';
  v_part := public.tfai_form_pages(per, x, s);
  v_sheets := jsonb_build_array(public.tfai_form_t183(per, x)) || v_part
    || jsonb_build_array(public.tfai_cost_sheet('Instalments', 'Every:TEXT|No:INT|Due:DATE|1 Tax of the year:MONEY|2 Year before:MONEY|3 Two years before:MONEY',
         (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_tax_word(r ->> 'every'), r -> 'no', r -> 'day', r -> 'one', r -> 'two', r -> 'three') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(coalesce(i #> '{next,rows}', '[]'::jsonb)) WITH ORDINALITY z (r, n))) || '{"page": true}'::jsonb,
       public.tfai_form_sheet('Schedule 100', public.tfai_form_balance(x #> '{tb,rows}', v_net) || public.tfai_form_retained(x #> '{tb,rows}', v_net)), public.tfai_form_sheet('Schedule 125', public.tfai_form_income(x)), public.tfai_form_sheet('Schedule 141', public.tfai_form_schedule_141(x)));
  IF '101' = ANY (v_need) THEN
    v_open := public.tfai_form_opening(p_company, per, x);
    IF NOT (v_open ->> 'known')::boolean THEN v_ask := v_ask || public.tfai_tax_point('OPENING_SHEET'); END IF;
    v_sheets := v_sheets || public.tfai_form_sheet('Schedule 101', CASE WHEN (v_open ->> 'known')::boolean THEN public.tfai_form_balance(v_open -> 'rows', 0)
      ELSE jsonb_build_array(public.tfai_form_row('T', '2599', 'Total assets', NULL, NULL, 'Not known, see the sheet Open points'), public.tfai_form_row('T', '3499', 'Total liabilities', NULL, NULL, 'Not known, see the sheet Open points'), public.tfai_form_row('T', '3620', 'Total shareholder equity', NULL, NULL, 'Not known, see the sheet Open points')) END);
  END IF;
  v_sheets := v_sheets || public.tfai_form_sheet('Schedule 1', public.tfai_form_schedule_1(x));
  IF '4' = ANY (v_need) THEN v_sheets := v_sheets || public.tfai_form_sheet('Schedule 4', public.tfai_form_schedule_4(x)); END IF;
  IF '5' = ANY (v_need) THEN
    v_sheets := v_sheets || public.tfai_form_sheet('Schedule 5', jsonb_build_array(public.tfai_form_step(x, '', 'S5', '270', 'Ontario basic income tax'), public.tfai_form_step(x, '', 'S5', '402', 'Deduct: Ontario small business deduction'),
      public.tfai_form_row('', '', 'Further Ontario taxes and credits', NULL, NULL, 'Not calculated here. The CPA enters them when they apply'), public.tfai_form_step(x, 'T', 'T2', '760', 'Net Ontario tax, to line 760 of the return')));
  END IF;
  IF '7' = ANY (v_need) THEN v_sheets := v_sheets || public.tfai_form_sheet('Schedule 7', public.tfai_form_schedule_7(x)); END IF;
  IF '8' = ANY (v_need) THEN v_sheets := v_sheets || public.tfai_form_schedule_8(x); END IF;
  IF '24' = ANY (v_need) THEN
    v_sheets := v_sheets || public.tfai_form_sheet('Schedule 24', jsonb_build_array(public.tfai_form_row('', '', 'Why this schedule is attached', 'First return after the incorporation', NULL, 'Settings of the company'), public.tfai_form_row('', '', 'Day of incorporation', x #>> '{who,incorporated}', NULL, 'Settings of the company'),
      public.tfai_form_row('', '', 'Incorporated under', x #>> '{who,law}', NULL, 'Settings of the company'), public.tfai_form_row('', '100', 'Type of operation', NULL, NULL, 'The CPA chooses the code of the form')));
  END IF;
  IF '50' = ANY (v_need) THEN v_sheets := v_sheets || public.tfai_form_schedule_50(p_company, per); END IF;
  IF '500' = ANY (v_need) THEN v_sheets := v_sheets || public.tfai_form_sheet('Schedule 500', public.tfai_form_schedule_500(x)); END IF;
  IF '524' = ANY (v_need) THEN
    v_sheets := v_sheets || public.tfai_form_sheet('Schedule 524', jsonb_build_array(public.tfai_form_row('', '', 'Why this schedule is attached', 'First return after the incorporation', NULL, 'Settings of the company'), public.tfai_form_row('', '100', 'Ontario specialty type', NULL, NULL, 'The CPA chooses the code of the form')));
  END IF;
  v_ask := (SELECT coalesce(jsonb_agg(z || jsonb_build_object('name', concat_ws(', ', 'Needed for the tax', z ->> 'name')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements((x -> 'missing') || (x -> 'unsupported')) WITH ORDINALITY q (z, n)) || v_ask;
  v_sheets := v_sheets || (public.tfai_cost_sheet('Schedules', 'Schedule:TEXT|Title:TEXT|State:TEXT|Reason:TEXT', (SELECT coalesce(jsonb_agg(jsonb_build_array(z ->> 'code', z ->> 'title',
        CASE z ->> 'state' WHEN 'NOT_NEEDED' THEN 'Not needed' WHEN 'UNCLEAR' THEN 'To be decided' ELSE CASE WHEN (z ->> 'calculated')::boolean THEN 'Needed' ELSE 'Needed, not calculated here' END END, coalesce(z ->> 'reason', z ->> 'why')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(s) WITH ORDINALITY q (z, n))) || '{"page": true}'::jsonb)
    || public.tfai_cpa_points(v_ask)
    || public.tfai_cost_sheet('Rates', 'Rate:TEXT|From:DATE|To:DATE|Value:DECIMAL|Source:TEXT|Read:DATE', (SELECT coalesce(jsonb_agg(jsonb_build_array(r.code, r.from_date, r.to_date, trim_scale(round(r.value, 8))::text, r.source, r.read_on) ORDER BY r.code, r.from_date), '[]'::jsonb) FROM public.tfai_tax_rates() r WHERE r.from_date <= per.end_date AND r.to_date >= per.start_date AND r.code NOT LIKE 'T5%'));
  RETURN public.tfai_paper_doc(per, x, 'T2_RETURN', NULL, ARRAY[
      CASE x ->> 'state' WHEN 'CALCULATED' THEN 'The tax is calculated from the trial balance, the registers and the answers for the year.' WHEN 'UNSUPPORTED' THEN 'The tax is not calculated. The reason stands on the sheet Open points.' ELSE 'The tax is not calculated because answers are missing. They stand on the sheet Open points, and every line that rests on them is empty.' END,
      'This draft is not a form for filing. The CPA enters the lines in certified software and confirms each line number and code there. The return is typed in whole dollars, so a line can differ by a dollar.',
      'Instalments of the next year: ' || coalesce(i #>> '{next,why}', 'not known.')], v_sheets,
    jsonb_build_array(jsonb_build_object('figure', 'Schedules 100, 125 and 1', 'sources', 'Trial balance of ' || coalesce(x #>> '{tb,day}', per.end_date::text) || ' with the entries of the CPA, by CRA code', 'rule', 'CRA, RC4088 (2023) and T2 guide T4012 (2026-05-28), read 2026-12-27'),
      jsonb_build_object('figure', 'Return and schedules 4 to 8, 500', 'sources', 'Schedule 1, the answers for the year, the registers of assets, dividends, slips and tax balances', 'rule', 'Each line names its rule; the rates and their pages stand on the sheet Rates'),
      jsonb_build_object('figure', 'Refundable tax and dividend refund', 'sources', 'Register of tax balances, dividends paid, line 450 and Part IV tax', 'rule', 'Income Tax Act, subsections 129(1) and 129(4), Justice Laws page current to 2024-06-11, read 2026-12-27'),
      jsonb_build_object('figure', 'Instalments', 'sources', 'Assessed or filed lines 700 and 760, else the tax calculated here', 'rule', 'CRA, T7B-CORP Corporation Instalment Guide, read 2026-12-24')));
END
$fn$;

-- R-179 (12.4, 12.24): a line that differs from the filed return gets one reason of the list, with the paper that proves it. A reason holds as long as both amounts
-- are the ones it was given for; the filed amount is never changed
CREATE FUNCTION public.tfai_tax_reasons(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF public.tfai_tax_reason
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.* FROM (SELECT DISTINCT ON (r.form, r.code) r.* FROM public.tfai_tax_reason r WHERE r.company_id = p_company AND r.period_id = per.id ORDER BY r.form, r.code, r.seq DESC) q WHERE q.reason IS NOT NULL
$fn$;

CREATE FUNCTION public.tfai_tax_compared(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH c AS MATERIALIZED (SELECT row_number() OVER () AS n, q.* FROM public.tfai_tax_compare(p_company, per, x, 'FILED') q),
  l AS MATERIALIZED (SELECT c.*, r.reason, r.output_id, r.by_id, r.at FROM c LEFT JOIN public.tfai_tax_reasons(p_company, per) r ON c.state = 'DIFFERENT' AND r.form = c.form AND r.code = c.code AND r.stated_minor = c.stated AND r.calculated_minor = c.calculated),
  k AS (SELECT count(*) FILTER (WHERE l.state = 'EQUAL') AS equal, count(*) FILTER (WHERE l.state = 'ROUNDING') AS rounding, count(*) FILTER (WHERE l.state = 'DIFFERENT' AND l.reason IS NOT NULL) AS explained, count(*) FILTER (WHERE l.state = 'DIFFERENT' AND l.reason IS NULL) AS unexplained,
               count(*) FILTER (WHERE l.reason = 'ERROR_SYSTEM') AS system, count(*) FILTER (WHERE l.state = 'NOT_CALCULATED') AS not_calculated, count(*) FILTER (WHERE l.state = 'NOT_FILED') AS not_filed, count(*) FILTER (WHERE l.stated IS NOT NULL) AS filed FROM l)
  SELECT jsonb_build_object('counts', to_jsonb(k), 'ready', k.filed > 0 AND k.unexplained = 0 AND k.system = 0 AND k.not_calculated = 0,
    'lines', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('form', l.form, 'code', l.code, 'label', l.label, 'stated_minor', l.stated, 'calculated_minor', l.calculated, 'difference_minor', l.difference, 'state', l.state, 'source_id', l.source_id, 'reason', l.reason,
        'paper', CASE WHEN l.output_id IS NOT NULL THEN (SELECT jsonb_build_object('output_id', o.id, 'name', o.name, 'report', o.report, 'version', o.version_no) FROM public.tfai_output o WHERE o.company_id = p_company AND o.id = l.output_id) END,
        'by', CASE WHEN l.by_id IS NOT NULL THEN public.tfai_person_name(l.by_id) END, 'at', l.at)) ORDER BY l.n), '[]'::jsonb) FROM l)) FROM k
$fn$;

-- 13.6: the assessment beside the return: only lines that both state count, and only the ones that differ are shown
CREATE FUNCTION public.tfai_tax_noticed(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH t AS MATERIALIZED (SELECT e.content ->> 'basis' AS basis, e.content ->> 'form' AS form, e.content ->> 'code' AS code, (e.content ->> 'amount')::bigint AS amount, e.source_id FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE e.content ->> 'year_end' = per.end_date::text)
  SELECT jsonb_build_object('stated', count(*), 'equal', count(*) FILTER (WHERE f.amount = a.amount), 'lines', coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('form', a.form, 'code', a.code, 'filed_minor', f.amount, 'assessed_minor', a.amount, 'difference_minor', a.amount - f.amount, 'source_id', a.source_id)) ORDER BY a.form, a.code) FILTER (WHERE f.amount IS DISTINCT FROM a.amount), '[]'::jsonb))
    FROM t a LEFT JOIN t f ON f.basis = 'FILED' AND f.form = a.form AND f.code = a.code WHERE a.basis = 'ASSESSED'
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
