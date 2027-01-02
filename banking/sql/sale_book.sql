-- Step 7 (TFAI-DEC-NEXT-007): what the program itself books. Every account that it needs has a purpose, so that a person may give the account another name; the standard list gets the accounts that
-- invoices, payments and pay runs need; and the one door to the ledger is split, because the user of a CPA issues invoices but writes no entry by hand.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_chart_standard()', $a$'ASSET', NULL, 'CLARIFY', false),$a$, $a$'ASSET', NULL, 'CLARIFY', false),
    (121, 'Supplier credits and money paid ahead', '供应商余额和预付款', '供應商餘額和預付款', 'ASSET', '1484', NULL, true),
    (122, 'Accrued income', '应计收入', '應計收入', 'ASSET', '1060', NULL, true),$a$],
    ['public.tfai_chart_standard()', $a$'LIABILITY', '3140', NULL, false),$a$, $a$'LIABILITY', '3140', NULL, false),
    (209, 'Customer deposits and credits', '客户预付款和余额', '客戶預付款和餘額', 'LIABILITY', '2961', NULL, true),
    (210, 'Wages owed', '应付工资', '應付薪資', 'LIABILITY', '2624', NULL, true),
    (211, 'HST', 'HST', 'HST', 'LIABILITY', '2680', 'TAX', true),
    (212, 'Payroll deductions owed', '应付工资代扣款', '應付薪資代扣款', 'LIABILITY', '2680', NULL, true),
    (213, 'Income tax owed', '应付所得税', '應付所得稅', 'LIABILITY', '2680', NULL, true),
    (214, 'Other taxes on sales owed', '其他应付销售税', '其他應付銷售稅', 'LIABILITY', '2680', NULL, true),
    (215, 'Company owes employees', '公司欠员工', '公司欠員工', 'LIABILITY', '2620', NULL, true),
    (216, 'Vacation pay owed', '应付休假工资', '應付休假薪資', 'LIABILITY', '2624', NULL, true),
    (217, 'Accrued costs', '应计费用', '應計費用', 'LIABILITY', '2620', NULL, true),$a$],
    ['public.tfai_chart_standard()', $a$'匯兌差額', 'INCOME', '8231', NULL, true),$a$, $a$'匯兌差額', 'INCOME', '8231', NULL, true),
    (408, 'Discounts given', '给予的折扣', '給予的折扣', 'INCOME', '8000', NULL, true),
    (409, 'Gains and losses on investments', '投资买卖损益', '投資買賣損益', 'INCOME', '8211', NULL, false),$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

-- What the program books to: the purpose, the name in the standard list, and the account above it. The CRA has one line (2680) for all that is owed to it, the books keep the kinds apart.
CREATE FUNCTION public.tfai_book_purposes() RETURNS TABLE (purpose text, name text, parent text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES ('RECEIVABLE', 'Customers owe us', NULL), ('PAYABLE', 'We owe suppliers', NULL), ('SALES', 'Sales and services', NULL), ('DISCOUNT', 'Discounts given', NULL),
    ('HST', 'HST', 'HST and payroll deductions owed'), ('PAYROLL', 'Payroll deductions owed', 'HST and payroll deductions owed'), ('INCOME_TAX_OWED', 'Income tax owed', 'HST and payroll deductions owed'),
    ('OTHER_TAX', 'Other taxes on sales owed', 'HST and payroll deductions owed'), ('DEPOSIT', 'Customer deposits and credits', NULL), ('WAGES_OWED', 'Wages owed', NULL), ('VACATION', 'Vacation pay owed', NULL), ('WAGES', 'Wages', NULL),
    ('BENEFITS', 'Benefits', NULL), ('BAD_DEBT', 'Bad debts', NULL), ('EXCHANGE', 'Exchange differences', NULL), ('OTHER_INCOME', 'Other income', NULL), ('DIVIDEND', 'Dividends', NULL),
    ('DIVIDEND_OWED', 'Dividends declared, not yet paid', NULL), ('OWNER', 'Company owes the owner', NULL), ('CLARIFY', 'To be clarified', NULL), ('INCOME_TAX', 'Income tax', NULL),
    ('BANK_FEE', 'Bank fees and interest', NULL), ('CASH', 'Cash', NULL), ('SUPPLIER_CREDIT', 'Supplier credits and money paid ahead', NULL), ('STAFF', 'Company owes employees', NULL),
    ('INVESTMENT', 'Investments', NULL), ('INVEST_GAIN', 'Gains and losses on investments', NULL), ('INTEREST', 'Interest and investment income', NULL),
    ('PREPAID', 'Prepaid expenses', NULL), ('DEFERRED_INCOME', 'Income received in advance', NULL), ('ACCRUED_COST', 'Accrued costs', NULL), ('ACCRUED_INCOME', 'Accrued income', NULL)
$fn$;

-- The account for a purpose: the one that has it, else the one with the standard name, else (customers, suppliers, to be clarified) the one with that place in the books, else a new one.
CREATE FUNCTION public.tfai_book_account(p_company uuid, p_user bigint, p_purpose text) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid; q record;
BEGIN
  SELECT p.name, p.parent, s.zh_hans, s.zh_hant, s.grp, s.gifi_code, s.special INTO q FROM public.tfai_book_purposes() p JOIN public.tfai_chart_standard() s ON s.name = p.name WHERE p.purpose = p_purpose;
  IF q.name IS NULL THEN RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "purpose"}'; END IF;
  SELECT a.id INTO v_id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.grp = q.grp
     AND (a.purpose = p_purpose OR (a.purpose IS NULL AND (lower(a.name) = lower(q.name) OR (p_purpose IN ('RECEIVABLE', 'PAYABLE', 'CLARIFY') AND a.special = p_purpose))))
   ORDER BY a.purpose IS NOT NULL DESC, lower(a.name) = lower(q.name) DESC, a.changed_at, a.id LIMIT 1;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  INSERT INTO public.tfai_chart_account (company_id, name, names, grp, gifi_code, gifi_version, parent_id, currency, special, origin, purpose, changed_by_id, changed_at)
  VALUES (p_company, q.name || CASE WHEN EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND lower(a.name) = lower(q.name)) THEN ' (invoices)' ELSE '' END,
          jsonb_build_object('zh-Hans', q.zh_hans, 'zh-Hant', q.zh_hant), q.grp, q.gifi_code, CASE WHEN q.gifi_code IS NOT NULL THEN public.tfai_gifi_version() END,
          (SELECT a.id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.grp = q.grp AND lower(a.name) = lower(q.parent) LIMIT 1), 'CAD', q.special, 'STANDARD', p_purpose, p_user, public.tfai_clock())
  RETURNING id INTO v_id;
  RETURN v_id;
END $fn$;

-- The accounts that hold what customers paid ahead: the one with the purpose, and one of the same name that a person made before it had one.
CREATE FUNCTION public.tfai_book_deposits(p_company uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.grp = 'LIABILITY' AND (a.purpose = 'DEPOSIT' OR (a.purpose IS NULL AND lower(a.name) = 'customer deposits and credits'))
$fn$;
-- The same for suppliers: what the company paid ahead or has as a credit there.
CREATE FUNCTION public.tfai_book_ahead(p_company uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.grp = 'ASSET' AND (a.purpose = 'SUPPLIER_CREDIT' OR (a.purpose IS NULL AND lower(a.name) = 'supplier credits and money paid ahead'))
$fn$;

DO $do$
DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_chart_open(uuid, bigint)', $a$  INSERT INTO public.tfai_chart_account (company_id, name, names, grp, gifi_code, gifi_version, currency, special, origin, changed_by_id, changed_at)
  SELECT p_company, s.name, jsonb_build_object('zh-Hans', s.zh_hans, 'zh-Hant', s.zh_hant), s.grp, s.gifi_code, CASE WHEN s.gifi_code IS NOT NULL THEN public.tfai_gifi_version() END, 'CAD', s.special, 'STANDARD', p_user, public.tfai_clock()
    FROM public.tfai_chart_standard() s
   WHERE NOT EXISTS$a$, $a$  -- first the accounts that stand alone, then those that stand below one of them; an account with the same purpose under another name takes the place of the standard one
  FOR v_below IN 0..1 LOOP
  INSERT INTO public.tfai_chart_account (company_id, name, names, grp, gifi_code, gifi_version, parent_id, currency, special, origin, purpose, changed_by_id, changed_at)
  SELECT p_company, s.name, jsonb_build_object('zh-Hans', s.zh_hans, 'zh-Hant', s.zh_hant), s.grp, s.gifi_code, CASE WHEN s.gifi_code IS NOT NULL THEN public.tfai_gifi_version() END,
         (SELECT a.id FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.grp = s.grp AND lower(a.name) = lower(u.parent) LIMIT 1), 'CAD', s.special, 'STANDARD', u.purpose, p_user, public.tfai_clock()
    FROM public.tfai_chart_standard() s LEFT JOIN public.tfai_book_purposes() u ON u.name = s.name
   WHERE (u.parent IS NOT NULL) = (v_below = 1)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.purpose = u.purpose)
     AND NOT EXISTS$a$],
    ['public.tfai_chart_open(uuid, bigint)', $a$   ORDER BY s.ord;
  GET DIAGNOSTICS n = ROW_COUNT;$a$, $a$   ORDER BY s.ord;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  n := n + v_rows;
  END LOOP;$a$],
    ['public.tfai_chart_open(uuid, bigint)', $a$  n int;
BEGIN$a$, $a$  n int := 0;
  v_rows int;
BEGIN$a$],
    -- money paid ahead to a supplier is no purchase
    ['public.tfai_book_accounts(uuid)', $a$WHEN c.special IN ('CLARIFY', 'RETAINED') THEN 'OTHER'$a$, $a$WHEN c.special IN ('CLARIFY', 'RETAINED') OR c.purpose = 'SUPPLIER_CREDIT' THEN 'OTHER'$a$],
    -- what a bank line is for can be said again: the entry keeps its number and its line, and changes its kind
    ['public.tfai_entry_guard()', $a$o.kind NOT IN (NEW.kind, 'CLARIFY')$a$, $a$o.kind NOT IN (NEW.kind, 'CLARIFY') AND NOT (EXISTS (SELECT 1 FROM public.tfai_entry_source s WHERE s.company_id = NEW.company_id AND s.entry_no = NEW.entry_no AND s.source_kind = 'STATEMENT_LINE'))$a$],
    ['public.tfai_entry_json(public.tfai_entry)', $a$'amount_minor', k.amount_minor, 'date', k.link_date$a$, $a$'amount_minor', k.amount_minor, 'foreign_minor', k.foreign_minor, 'date', k.link_date$a$],
    -- of a credit note and of a payment the part is open that stands as a credit, not the whole entry
    ['public.tfai_entry_open(uuid, bigint, date)', $a$THEN 0 ELSE coalesce($a$, $a$THEN 0 ELSE coalesce(CASE WHEN e.kind IN ('CREDIT_NOTE', 'PAYMENT') THEN
           (SELECT nullif(abs(sum(l.debit_minor - l.credit_minor)), 0) FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.entry_id = e.id AND l.account_id IN (SELECT public.tfai_book_deposits(p_company) UNION ALL SELECT public.tfai_book_ahead(p_company))) END,$a$],
    -- an entry that only says "to be clarified" does not hold its line, and neither does one that was taken out
    ['public.tfai_line_used(uuid, uuid)', $a$AND s.source_kind = 'STATEMENT_LINE' AND s.source_id = p_line::text) THEN 'BOOKED'$a$, $a$AND s.source_kind = 'STATEMENT_LINE' AND s.source_id = p_line::text
                              AND EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = s.company_id AND e.entry_no = s.entry_no AND e.state = 'POSTED' AND e.kind <> 'CLARIFY'
                                             AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = e.company_id AND n.entry_no = e.entry_no AND n.version_no > e.version_no))) THEN 'BOOKED'$a$],
    -- a customer who pays an invoice after it was written off pays the write-off back
    ['public.tfai_payment_link_guard()', $a$WHEN 'PAYMENT' THEN v_to IN ('INVOICE', 'BILL')$a$, $a$WHEN 'PAYMENT' THEN v_to IN ('INVOICE', 'BILL', 'WRITE_OFF', 'OPENING')$a$],
    ['public.tfai_payment_link_guard()', $a$WHEN 'CREDIT_NOTE' THEN v_to IN ('INVOICE', 'BILL')$a$, $a$WHEN 'CREDIT_NOTE' THEN v_to IN ('INVOICE', 'BILL', 'OPENING')$a$],
    ['public.tfai_payment_link_guard()', $a$WHEN 'WRITE_OFF' THEN v_to IN ('INVOICE', 'BILL')$a$, $a$WHEN 'WRITE_OFF' THEN v_to IN ('INVOICE', 'BILL', 'OPENING')$a$],
    ['public.tfai_payment_link_guard()', $a$THEN v_to IN ('CREDIT_NOTE', 'PAYMENT')$a$, $a$THEN v_to IN ('CREDIT_NOTE', 'PAYMENT', 'OPENING')$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
  -- tfai_entry_write is the entry itself, for the functions of the program that checked the right of the person before; tfai_entry_post_do stays the door with its own check
  d := pg_get_functiondef('public.tfai_entry_post_do(uuid, bigint, jsonb)'::regprocedure);
  FOREACH x SLICE 1 IN ARRAY ARRAY[[$a$FUNCTION public.tfai_entry_post_do($a$, $a$FUNCTION public.tfai_entry_write($a$], [$a$ SECURITY DEFINER$a$, ''],
      [$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
$a$, ''],
      [$a$(company_id, entry_id, link_no, target_no, amount_minor, link_date)$a$, $a$(company_id, entry_id, link_no, target_no, amount_minor, foreign_minor, link_date)$a$],
      [$a$(k ->> 'amount_minor')::bigint, coalesce($a$, $a$(k ->> 'amount_minor')::bigint, (k ->> 'foreign_minor')::bigint, coalesce($a$]] LOOP
    IF (length(d) - length(replace(d, x[1], ''))) / length(x[1]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', 'tfai_entry_post_do', x[1]; END IF;
    d := replace(d, x[1], x[2]);
  END LOOP;
  EXECUTE d;
END
$do$;
CREATE OR REPLACE FUNCTION public.tfai_entry_post_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF p ? 'entry_no' AND EXISTS (SELECT 1 FROM public.tfai_entry_owner(p_company, ARRAY[(p ->> 'entry_no')::bigint]) o WHERE o.owner IN ('SALE', 'ACT')) THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', '{"field": "entry_no"}'); END IF;  -- it follows its invoice or the act that wrote it
  RETURN public.tfai_entry_write(p_company, p_user, p);
END $fn$;
-- What settles the entries p_targets (all of them when NULL): the links of the entries that stand now, with the amount in Canadian cents and in the currency of the invoice.
CREATE FUNCTION public.tfai_book_links(p_company uuid, p_targets bigint[]) RETURNS TABLE (target_no bigint, entry_no bigint, kind text, day date, cad bigint, minor bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT k.target_no, e.entry_no, e.kind, k.link_date, k.amount_minor, coalesce(k.foreign_minor, k.amount_minor) FROM public.tfai_payment_link k JOIN public.tfai_entry e ON e.company_id = k.company_id AND e.id = k.entry_id AND e.state = 'POSTED' AND e.kind <> 'EXCHANGE'
   WHERE k.company_id = p_company AND (p_targets IS NULL OR k.target_no = ANY (p_targets)) AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = e.company_id AND n.entry_no = e.entry_no AND n.version_no > e.version_no)
$fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(book_purposes|book_account|book_deposits|book_ahead|book_links|entry_write)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
