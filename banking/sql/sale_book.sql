-- Step 7 (TFAI-DEC-NEXT-007): what the program itself books. Every account that it needs has a purpose, so that a person may give the account another name; the standard list gets the accounts that
-- invoices, payments and pay runs need; and the one door to the ledger is split, because the user of a CPA issues invoices but writes no entry by hand.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_chart_standard()', $a$'LIABILITY', '3140', NULL, false),$a$, $a$'LIABILITY', '3140', NULL, false),
    (209, 'Customer deposits and credits', '客户预付款和余额', '客戶預付款和餘額', 'LIABILITY', '2961', NULL, true),
    (210, 'Wages owed', '应付工资', '應付薪資', 'LIABILITY', '2624', NULL, true),
    (211, 'HST', 'HST', 'HST', 'LIABILITY', '2680', 'TAX', true),
    (212, 'Payroll deductions owed', '应付工资代扣款', '應付薪資代扣款', 'LIABILITY', '2680', NULL, true),
    (213, 'Income tax owed', '应付所得税', '應付所得稅', 'LIABILITY', '2680', NULL, true),
    (214, 'Other taxes on sales owed', '其他应付销售税', '其他應付銷售稅', 'LIABILITY', '2680', NULL, true),$a$],
    ['public.tfai_chart_standard()', $a$'匯兌差額', 'INCOME', '8231', NULL, true),$a$, $a$'匯兌差額', 'INCOME', '8231', NULL, true),
    (408, 'Discounts given', '给予的折扣', '給予的折扣', 'INCOME', '8000', NULL, true),$a$]];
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
    ('OTHER_TAX', 'Other taxes on sales owed', 'HST and payroll deductions owed'), ('DEPOSIT', 'Customer deposits and credits', NULL), ('WAGES_OWED', 'Wages owed', NULL), ('WAGES', 'Wages', NULL),
    ('BENEFITS', 'Benefits', NULL), ('BAD_DEBT', 'Bad debts', NULL), ('EXCHANGE', 'Exchange differences', NULL), ('OTHER_INCOME', 'Other income', NULL), ('DIVIDEND', 'Dividends', NULL),
    ('DIVIDEND_OWED', 'Dividends declared, not yet paid', NULL), ('OWNER', 'Company owes the owner', NULL), ('CLARIFY', 'To be clarified', NULL), ('INCOME_TAX', 'Income tax', NULL)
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
BEGIN$a$]];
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
$a$, '']] LOOP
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
  RETURN public.tfai_entry_write(p_company, p_user, p);
END $fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(book_purposes|book_account|entry_write)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
