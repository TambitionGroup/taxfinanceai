-- The chart of accounts (R-098, R-099, R-196, R-197): five groups, each account with the code of the CRA guide RC4088 (GIFI); a list that is ready when a company keeps its books
-- here, and the accounts of the outside ledger taken over from its chart. A name of the ledger belongs to one account, so the rows of both kinds of books come together in one table.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the edition of the guide the codes come from
CREATE FUNCTION public.tfai_gifi_version() RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT 'RC4088 Rev. 23'::text $fn$;

-- The accounts that are ready at the start. "seen": the name of the code was read in the text of the guide itself (web page, Rev. 23, and a copy of Rev. 21, both 2026-12-26). The listing of the
-- guide could be read by a program only up to code 1185, and its running text puts prepaid expenses on line 1483 while the listing in use puts them on 1484: a CPA confirms the whole table.
-- Three accounts have no code yet; none is guessed.
CREATE FUNCTION public.tfai_chart_standard() RETURNS TABLE (ord integer, name text, zh_hans text, zh_hant text, grp text, gifi_code text, special text, seen boolean)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM (VALUES
    (101, 'Cash', '现金', '現金', 'ASSET', '1001', 'CASH', true),
    (102, 'Bank accounts in Canadian dollars', '加元银行账户', '加元銀行帳戶', 'ASSET', '1002', NULL, true),
    (103, 'Customers owe us', '客户欠款', '客戶欠款', 'ASSET', '1060', 'RECEIVABLE', true),
    (104, 'Doubtful accounts', '坏账准备', '呆帳準備', 'ASSET', '1061', NULL, true),
    (105, 'Inventory', '存货', '存貨', 'ASSET', '1120', NULL, true),
    (106, 'Investments', '投资', '投資', 'ASSET', '1180', NULL, true),
    (107, 'Prepaid expenses', '预付费用', '預付費用', 'ASSET', '1484', NULL, false),
    (108, 'HST refund due', '应收 HST 退税', '應收 HST 退稅', 'ASSET', '1483', 'TAX', false),
    (109, 'Owner owes the company', '股东欠公司', '股東欠公司', 'ASSET', '1300', 'PERSON', false),
    (110, 'Vehicles', '车辆', '車輛', 'ASSET', '1742', NULL, false),
    (111, 'Vehicles, depreciation to date', '车辆累计折旧', '車輛累計折舊', 'ASSET', '1743', NULL, false),
    (112, 'Computers', '电脑', '電腦', 'ASSET', '1774', NULL, false),
    (113, 'Computers, depreciation to date', '电脑累计折旧', '電腦累計折舊', 'ASSET', '1775', NULL, false),
    (114, 'Furniture', '家具', '傢俱', 'ASSET', '1787', NULL, false),
    (115, 'Furniture, depreciation to date', '家具累计折旧', '傢俱累計折舊', 'ASSET', '1788', NULL, false),
    (116, 'Machinery', '机器设备', '機器設備', 'ASSET', '1740', NULL, false),
    (117, 'Machinery, depreciation to date', '机器设备累计折旧', '機器設備累計折舊', 'ASSET', '1741', NULL, false),
    (118, 'Leasehold improvements', '租入房产装修', '租賃物業裝修', 'ASSET', '1918', NULL, false),
    (119, 'Leasehold improvements, depreciation to date', '租入房产装修累计折旧', '租賃物業裝修累計折舊', 'ASSET', '1919', NULL, false),
    (120, 'To be clarified', '待查明', '待查明', 'ASSET', NULL, 'CLARIFY', false),
    (201, 'We owe suppliers', '应付供应商', '應付供應商', 'LIABILITY', '2620', 'PAYABLE', false),
    (202, 'Credit cards', '信用卡', '信用卡', 'LIABILITY', '2707', NULL, false),
    (203, 'HST and payroll deductions owed', '应付 HST 和工资代扣款', '應付 HST 和薪資代扣款', 'LIABILITY', '2680', 'TAX', false),
    (204, 'Short-term loans', '短期借款', '短期借款', 'LIABILITY', '2700', NULL, false),
    (205, 'Company owes the owner', '公司欠股东', '公司欠股東', 'LIABILITY', '2780', 'PERSON', false),
    (206, 'Dividends declared, not yet paid', '已宣布未支付的股息', '已宣布未支付的股息', 'LIABILITY', NULL, NULL, false),
    (207, 'Income received in advance', '预收款', '預收款', 'LIABILITY', '2960', NULL, false),
    (208, 'Long-term loans', '长期借款', '長期借款', 'LIABILITY', '3140', NULL, false),
    (301, 'Common shares', '普通股', '普通股', 'EQUITY', '3500', NULL, false),
    (302, 'Contributed surplus', '资本公积', '資本公積', 'EQUITY', '3540', NULL, false),
    (303, 'Retained earnings', '留存收益', '保留盈餘', 'EQUITY', '3600', 'RETAINED', false),
    (304, 'Dividends', '股息', '股息', 'EQUITY', '3700', NULL, false),
    (401, 'Sales and services', '销售和服务收入', '銷售和服務收入', 'INCOME', '8000', NULL, false),
    (402, 'Commission', '佣金收入', '佣金收入', 'INCOME', '8120', NULL, false),
    (403, 'Rent received', '租金收入', '租金收入', 'INCOME', '8140', NULL, false),
    (404, 'Interest and investment income', '利息和投资收入', '利息和投資收入', 'INCOME', '8090', NULL, false),
    (405, 'Government grants', '政府补助', '政府補助', 'INCOME', '8242', NULL, false),
    (406, 'Other income', '其他收入', '其他收入', 'INCOME', '8230', NULL, false),
    (407, 'Exchange differences', '汇兑差额', '匯兌差額', 'INCOME', NULL, NULL, false),
    (501, 'Purchases', '采购', '採購', 'EXPENSE', '8320', NULL, false),
    (502, 'Subcontractors', '分包费用', '分包費用', 'EXPENSE', '9110', NULL, false),
    (503, 'Wages', '工资', '薪資', 'EXPENSE', '9060', NULL, false),
    (504, 'Benefits', '员工福利', '員工福利', 'EXPENSE', '8620', NULL, false),
    (505, 'Advertising', '广告费', '廣告費', 'EXPENSE', '8520', NULL, false),
    (506, 'Meals', '餐费', '餐費', 'EXPENSE', '8523', NULL, false),
    (507, 'Bank fees and interest', '银行费用和利息', '銀行費用和利息', 'EXPENSE', '8710', NULL, false),
    (508, 'Business licences', '营业执照费用', '營業執照費用', 'EXPENSE', '8760', NULL, true),
    (509, 'Insurance', '保险费', '保險費', 'EXPENSE', '8690', NULL, true),
    (510, 'Office', '办公费用', '辦公費用', 'EXPENSE', '8810', NULL, false),
    (511, 'Professional fees', '专业服务费', '專業服務費', 'EXPENSE', '8860', NULL, false),
    (512, 'Rent', '租金', '租金', 'EXPENSE', '8910', NULL, true),
    (513, 'Repairs', '维修费', '維修費', 'EXPENSE', '8960', NULL, false),
    (514, 'Computer costs', '电脑费用', '電腦費用', 'EXPENSE', '9150', NULL, false),
    (515, 'Property tax', '房产税', '房產稅', 'EXPENSE', '9180', NULL, true),
    (516, 'Travel', '差旅费', '差旅費', 'EXPENSE', '9200', NULL, false),
    (517, 'Vehicle costs', '车辆费用', '車輛費用', 'EXPENSE', NULL, NULL, false),
    (518, 'Depreciation', '折旧', '折舊', 'EXPENSE', '8670', NULL, false),
    (519, 'Bad debts', '坏账', '呆帳', 'EXPENSE', '8590', NULL, false),
    (520, 'Other', '其他费用', '其他費用', 'EXPENSE', '9270', NULL, false),
    (521, 'Income tax', '所得税', '所得稅', 'EXPENSE', '9990', NULL, false)) q
$fn$;

-- the group a code belongs to; a code of the farm lines counts as income below 9660 and as expense from there on
CREATE FUNCTION public.tfai_chart_group(p_gifi text, p_type text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE public.tfai_tax_side(p_gifi, p_type) WHEN 'ASSET' THEN 'ASSET' WHEN 'LIABILITY' THEN 'LIABILITY' WHEN 'EQUITY' THEN 'EQUITY' WHEN 'REVENUE' THEN 'INCOME' WHEN 'EXPENSE' THEN 'EXPENSE' WHEN 'TAX' THEN 'EXPENSE'
                                               WHEN 'FARMING' THEN CASE WHEN p_gifi::int < 9660 THEN 'INCOME' ELSE 'EXPENSE' END END
$fn$;

-- the list that is ready at the start; what the company has already stays as it is, by its name and by its place
CREATE FUNCTION public.tfai_chart_open(p_company uuid, p_user bigint) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  n int;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  INSERT INTO public.tfai_chart_account (company_id, name, names, grp, gifi_code, gifi_version, currency, special, origin, changed_by_id, changed_at)
  SELECT p_company, s.name, jsonb_build_object('zh-Hans', s.zh_hans, 'zh-Hant', s.zh_hant), s.grp, s.gifi_code, CASE WHEN s.gifi_code IS NOT NULL THEN public.tfai_gifi_version() END, 'CAD', s.special, 'STANDARD', p_user, public.tfai_clock()
    FROM public.tfai_chart_standard() s
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND lower(a.name) = lower(s.name))
     AND NOT (coalesce(s.special, '') IN ('CLARIFY', 'RETAINED') AND EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.special = s.special))
   ORDER BY s.ord;
  GET DIAGNOSTICS n = ROW_COUNT;
  -- every bank account and card that is known gets an account of its own; a foreign account has no code until a person gives it one
  INSERT INTO public.tfai_chart_account (company_id, name, grp, gifi_code, gifi_version, currency, special, bank_account_id, origin, changed_by_id, changed_at)
  SELECT p_company, left(q.name, 100) || CASE WHEN q.nth > 1 OR q.taken THEN ' ' || right(q.id::text, 6) ELSE '' END, q.grp, q.code, CASE WHEN q.code IS NOT NULL THEN public.tfai_gifi_version() END, q.currency, q.kind, q.id, 'STANDARD', p_user, public.tfai_clock()
    FROM (SELECT b.id, btrim(b.display_name) AS name, b.currency, b.kind, CASE b.kind WHEN 'BANK' THEN 'ASSET' ELSE 'LIABILITY' END AS grp, CASE WHEN b.currency = 'CAD' THEN CASE b.kind WHEN 'BANK' THEN '1002' ELSE '2707' END END AS code,
                 row_number() OVER (PARTITION BY lower(btrim(b.display_name)) ORDER BY b.id) AS nth,
                 EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND lower(a.name) = lower(btrim(b.display_name))) AS taken
            FROM public.tfai_account b WHERE b.company_id = p_company AND b.kind IN ('BANK', 'CARD')
             AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.bank_account_id = b.id)) q;
  RETURN n;
END
$fn$;

-- the accounts of the outside ledger, from its newest chart: a name gets its account once, and a new code or name of the ledger makes a new version of it. What a person decided stays.
-- An account whose group the chart does not tell stays out and is shown as a name without an account.
CREATE FUNCTION public.tfai_chart_from_ledger(p_company uuid) RETURNS integer
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  q record;
  a public.tfai_chart_account;
  v_name text;
  n int := 0;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  FOR q IN SELECT DISTINCT ON (lower(btrim(m.account_code))) btrim(m.account_code) AS code, coalesce(nullif(btrim(m.account_name), ''), btrim(m.account_code)) AS name, m.active, m.gifi_code AS gifi,
                  public.tfai_chart_group(m.gifi_code, concat_ws(' ', m.account_type, CASE WHEN coalesce(btrim(m.account_type), '') = '' THEN m.account_name END)) AS grp,
                  CASE r.role WHEN 'BANK' THEN 'BANK' WHEN 'RECEIVABLE' THEN 'RECEIVABLE' WHEN 'PAYABLE' THEN 'PAYABLE' WHEN 'TAX' THEN 'TAX' WHEN 'SHAREHOLDER' THEN 'PERSON'
                       ELSE CASE WHEN m.gifi_code IN ('3600', '3660', '3849') OR m.account_name ~* '\mretained earnings\M' THEN 'RETAINED' END END AS special
             FROM public.tfai_coa_map(p_company) m LEFT JOIN public.tfai_invoice_roles(p_company) r ON r.account = m.account_code
            WHERE btrim(coalesce(m.account_code, '')) <> '' ORDER BY lower(btrim(m.account_code)), m.line_no LOOP
    CONTINUE WHEN q.grp IS NULL;
    SELECT x.* INTO a FROM public.tfai_account_match t JOIN public.tfai_chart_account x ON x.company_id = t.company_id AND x.id = t.account_id
     WHERE t.company_id = p_company AND t.source_key = lower(q.code) ORDER BY t.version_no DESC LIMIT 1;
    IF a.id IS NULL THEN  -- an account of that name and group is the same account
      SELECT x.* INTO a FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND x.grp = q.grp AND lower(x.name) = lower(left(q.name, 120));
      IF a.id IS NULL THEN
        v_name := left(q.name, 120);
        IF EXISTS (SELECT 1 FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND lower(x.name) = lower(v_name)) THEN v_name := left(q.name, 100) || ' (' || lower(q.grp) || ')'; END IF;
        CONTINUE WHEN EXISTS (SELECT 1 FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND lower(x.name) = lower(v_name));
        INSERT INTO public.tfai_chart_account (company_id, name, grp, gifi_code, gifi_version, currency, special, origin, changed_at)
        VALUES (p_company, v_name, q.grp, q.gifi, CASE WHEN q.gifi IS NOT NULL THEN public.tfai_gifi_version() END, 'CAD',
                CASE WHEN q.special = 'RETAINED' AND EXISTS (SELECT 1 FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND x.special = 'RETAINED') THEN NULL ELSE q.special END,
                'LEDGER', public.tfai_clock()) RETURNING * INTO a;
        n := n + 1;
      END IF;
      INSERT INTO public.tfai_account_match (company_id, source_key, version_no, source_name, account_id, basis, set_at) VALUES (p_company, lower(q.code), 1, q.code, a.id, 'LEDGER', public.tfai_clock());
    ELSIF a.origin = 'LEDGER' AND a.changed_by_id IS NULL AND a.gifi_code IS DISTINCT FROM q.gifi AND (a.grp = q.grp OR NOT EXISTS (SELECT 1 FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.account_id = a.id)) THEN
      UPDATE public.tfai_chart_account SET gifi_code = q.gifi, gifi_version = CASE WHEN q.gifi IS NOT NULL THEN public.tfai_gifi_version() END, grp = q.grp, version_no = a.version_no + 1,
             reason = 'Chart of accounts of the ledger', changed_at = public.tfai_clock() WHERE company_id = p_company AND id = a.id;
      n := n + 1;
    END IF;
  END LOOP;
  RETURN n;
END
$fn$;
CREATE FUNCTION public.tfai_chart_follow() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE c uuid;
BEGIN
  FOR c IN SELECT DISTINCT n.company_id FROM new_rows n LOOP PERFORM public.tfai_chart_from_ledger(c); END LOOP;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_chart_account_json(a public.tfai_chart_account) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('account_id', a.id, 'name', a.name, 'names', nullif(a.names, '{}'::jsonb), 'group', a.grp, 'gifi_code', a.gifi_code, 'gifi_version', a.gifi_version, 'parent_id', a.parent_id,
    'currency', a.currency, 'special', a.special, 'bank_account_id', a.bank_account_id, 'state', a.state, 'origin', a.origin, 'version_no', a.version_no, 'reason', a.reason, 'changed_by_id', a.changed_by_id, 'changed_at', a.changed_at,
    'ledger_accounts', (SELECT jsonb_agg(m.source_name ORDER BY m.source_name) FROM public.tfai_account_match m WHERE m.company_id = a.company_id AND m.account_id = a.id
                           AND NOT EXISTS (SELECT 1 FROM public.tfai_account_match n WHERE n.company_id = m.company_id AND n.source_key = m.source_key AND n.version_no > m.version_no)),
    'used', EXISTS (SELECT 1 FROM public.tfai_entry_line l WHERE l.company_id = a.company_id AND l.account_id = a.id)))
$fn$;
CREATE FUNCTION public.tfai_chart_account_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(p ->> 'account_id');
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'account_id' THEN
    IF NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = v_id) THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "account_id"}'; END IF;
    RETURN jsonb_build_object('account', (SELECT public.tfai_chart_account_json(a) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = v_id),
      'versions', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', v.version_no, 'content', v.content, 'reason', v.reason, 'changed_by_id', v.changed_by_id, 'changed_at', v.changed_at)) ORDER BY v.version_no DESC)
                     FROM public.tfai_chart_account_version v WHERE v.company_id = p_company AND v.account_id = v_id));
  END IF;
  RETURN jsonb_build_object('gifi_version', public.tfai_gifi_version(),
    'accounts', (SELECT coalesce(jsonb_agg(public.tfai_chart_account_json(a) ORDER BY array_position(ARRAY['ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE'], a.grp), a.gifi_code NULLS LAST, lower(a.name)), '[]'::jsonb)
                   FROM public.tfai_chart_account a WHERE a.company_id = p_company),
    -- the accounts a paper of the CPA cannot place yet
    'without_code', (SELECT coalesce(jsonb_agg(jsonb_build_object('account_id', a.id, 'name', a.name) ORDER BY lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a
                      WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.gifi_code IS NULL AND a.special IS DISTINCT FROM 'CLARIFY'),
    'without_account', (SELECT coalesce(jsonb_agg(q.name ORDER BY lower(q.name)), '[]'::jsonb) FROM (
                          SELECT DISTINCT ON (lower(btrim(m.account_code))) btrim(m.account_code) AS name FROM public.tfai_coa_map(p_company) m
                           WHERE btrim(coalesce(m.account_code, '')) <> '' AND NOT EXISTS (SELECT 1 FROM public.tfai_account_match x WHERE x.company_id = p_company AND x.source_key = lower(btrim(m.account_code)))) q));
END
$fn$;
CREATE FUNCTION public.tfai_tool_chart_account_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_chart_account_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- one account: a new one (below another it takes over the group and the code), a change, out of use, in use again, or the account a name of the ledger belongs to
CREATE FUNCTION public.tfai_chart_account_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a public.tfai_chart_account;
  u public.tfai_chart_account;
  o public.tfai_chart_account;
  v_action text := coalesce(p ->> 'action', 'SAVE');
  v_reason text := public.tfai_note_text(p, 'reason', 400);
  v_ledger text := public.tfai_note_text(p, 'ledger_account', 120, true);
  v_new boolean := NOT p ? 'account_id';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3}'); END IF;
  IF v_action NOT IN ('SAVE', 'ARCHIVE', 'RESTORE') OR (v_new AND v_action <> 'SAVE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT v_new THEN
    SELECT * INTO o FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'account_id') FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "account_id"}'; END IF;
    IF o.version_no IS DISTINCT FROM (p ->> 'version_no')::int THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('version_no', o.version_no)::text; END IF;
  END IF;
  a := o;
  IF v_action = 'ARCHIVE' THEN
    IF o.special IN ('CLARIFY', 'RETAINED') THEN PERFORM public.tfai_refuse('E-ACCOUNT-USED', '{"reason": "NEEDED"}'); END IF;
    a.state := 'ARCHIVED';
  ELSIF v_action = 'RESTORE' THEN a.state := 'ACTIVE';
  ELSE
    IF v_new OR p ? 'name' THEN a.name := public.tfai_note_text(p, 'name', 120); END IF;
    IF p ? 'names' THEN
      IF jsonb_typeof(p -> 'names') <> 'object' OR (p -> 'names') - ARRAY['zh-Hans', 'zh-Hant'] <> '{}'::jsonb OR EXISTS (SELECT 1 FROM jsonb_each(p -> 'names') z WHERE jsonb_typeof(z.value) <> 'string' OR length(z.value #>> '{}') NOT BETWEEN 1 AND 120) THEN
        PERFORM public.tfai_refuse('E-INPUT', '{"field": "names"}');
      END IF;
      a.names := p -> 'names';
    END IF;
    IF p ? 'parent_id' THEN a.parent_id := public.tfai_uuid(p ->> 'parent_id'); END IF;
    IF a.parent_id IS NOT NULL THEN
      SELECT * INTO u FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.id = a.parent_id;
      IF NOT FOUND THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "parent_id"}'); END IF;
      a.grp := u.grp; a.gifi_code := u.gifi_code;
    ELSE
      IF p ? 'group' OR v_new THEN a.grp := p ->> 'group'; END IF;
      IF coalesce(a.grp, '') NOT IN ('ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "group"}'); END IF;
      IF p ? 'gifi_code' THEN a.gifi_code := nullif(btrim(p ->> 'gifi_code'), ''); END IF;
      IF a.gifi_code IS NOT NULL AND (a.gifi_code !~ '^[0-9]{4}$' OR public.tfai_chart_group(a.gifi_code, NULL) IS DISTINCT FROM a.grp) THEN
        PERFORM public.tfai_refuse('E-INPUT', '{"field": "gifi_code", "rule": "GROUP"}');  -- a code of another group would put the account on the wrong side of the return
      END IF;
    END IF;
  END IF;
  IF coalesce(a.state, 'ACTIVE') = 'ACTIVE' AND EXISTS (SELECT 1 FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND lower(x.name) = lower(a.name) AND x.id IS DISTINCT FROM o.id) THEN
    PERFORM public.tfai_refuse('E-ACCOUNT-NAME', '{"field": "name"}');
  END IF;
  IF v_new THEN
    INSERT INTO public.tfai_chart_account (company_id, name, names, grp, gifi_code, gifi_version, parent_id, currency, origin, reason, changed_by_id, changed_at)
    VALUES (p_company, a.name, coalesce(a.names, '{}'), a.grp, a.gifi_code, CASE WHEN a.gifi_code IS NOT NULL THEN public.tfai_gifi_version() END, a.parent_id, 'CAD', 'PERSON', v_reason, p_user, public.tfai_clock()) RETURNING * INTO a;
  ELSIF (a.name, a.names, a.grp, a.gifi_code, a.parent_id, a.state) IS DISTINCT FROM (o.name, o.names, o.grp, o.gifi_code, o.parent_id, o.state) THEN
    UPDATE public.tfai_chart_account SET name = a.name, names = a.names, grp = a.grp, gifi_code = a.gifi_code, gifi_version = CASE WHEN a.gifi_code IS NOT NULL THEN public.tfai_gifi_version() END, parent_id = a.parent_id,
           state = a.state, version_no = o.version_no + 1, reason = v_reason, changed_by_id = p_user, changed_at = public.tfai_clock() WHERE company_id = p_company AND id = o.id RETURNING * INTO a;
  ELSIF v_ledger IS NULL THEN RETURN public.tfai_chart_account_json(o) || '{"outcome": "UNCHANGED"}'; END IF;
  IF v_ledger IS NOT NULL THEN
    IF a.state <> 'ACTIVE' THEN PERFORM public.tfai_refuse('E-ACCOUNT-ARCHIVED', '{"field": "ledger_account"}'); END IF;
    INSERT INTO public.tfai_account_match (company_id, source_key, version_no, source_name, account_id, basis, reason, set_by_id, set_at)
    SELECT p_company, lower(v_ledger), coalesce(max(m.version_no), 0) + 1, v_ledger, a.id, 'PERSON', v_reason, p_user, public.tfai_clock() FROM public.tfai_account_match m WHERE m.company_id = p_company AND m.source_key = lower(v_ledger);
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'CHART_ACCOUNT_SET', 'chart_account:' || a.id, jsonb_build_object('action', CASE WHEN v_new THEN 'ADD' ELSE v_action END, 'version_no', a.version_no, 'gifi_code', a.gifi_code, 'previous', o.gifi_code));
  RETURN public.tfai_chart_account_json(a) || '{"outcome": "RECORDED"}';
END
$fn$;
CREATE FUNCTION public.tfai_decision_subject_chart_account(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('account', p ->> 'account_id', 'name', p ->> 'name', 'version', (SELECT a.version_no FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = public.tfai_uuid(p ->> 'account_id')),
    'ledger_account', (SELECT max(m.version_no) FROM public.tfai_account_match m WHERE m.company_id = p_company AND m.source_key = lower(btrim(p ->> 'ledger_account'))))
$fn$;
CREATE FUNCTION public.tfai_tool_chart_account_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('chart_account_set', p);
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_chart_account_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- the charts that are there already
DO $do$
DECLARE c uuid;
BEGIN
  FOR c IN SELECT DISTINCT l.company_id FROM public.tfai_coa_line l LOOP PERFORM public.tfai_chart_from_ledger(c); END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_chart_follow() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_chart_follow() TO tfai_migrator;
RESET ROLE;
CREATE TRIGGER tfai_chart_follow AFTER INSERT ON public.tfai_coa_line REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.tfai_chart_follow();
CREATE TRIGGER tfai_chart_follow AFTER INSERT ON public.tfai_coa_gifi REFERENCING NEW TABLE AS new_rows FOR EACH STATEMENT EXECUTE FUNCTION public.tfai_chart_follow();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_chart_follow() FROM tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
