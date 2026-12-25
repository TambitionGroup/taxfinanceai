-- WP-15 (TFAI-DEC-R1B-002; FU-65 to FU-71): what is worked out from the registers, the ledger export, the statements and the invoices.
-- Everything here is read only and says where a figure comes from.

-- ---------------------------------------------------------------------------- 1. days and the ledger
-- the end of the fiscal year that holds a day; before the first recorded year whole years are counted back
CREATE FUNCTION public.tfai_register_year_end(p_company uuid, p_day date) RETURNS date
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v date;
  f date;
BEGIN
  SELECT x.end_date INTO v FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN' AND p_day BETWEEN x.start_date AND x.end_date LIMIT 1;
  IF v IS NOT NULL THEN RETURN v; END IF;
  SELECT min(x.start_date) INTO f FROM public.tfai_fiscal_period x WHERE x.company_id = p_company AND x.status <> 'WITHDRAWN';
  IF f IS NULL THEN RETURN make_date(extract(year FROM p_day)::int, 12, 31); END IF;
  IF p_day < f THEN RETURN (SELECT max(e) FROM (SELECT (f - make_interval(months => 12 * k))::date - 1 AS e FROM generate_series(0, 60) k) q WHERE e >= p_day AND e < p_day + interval '12 months'); END IF;
  SELECT min(y.b) INTO v FROM public.tfai_calendar_years(p_company, p_day, p_day) y WHERE y.b >= p_day;
  RETURN coalesce(v, make_date(extract(year FROM p_day)::int, 12, 31));
END
$fn$;

-- calendar months from the month of a to the month of b, both counted
CREATE FUNCTION public.tfai_register_months(a date, b date) RETURNS int
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT greatest((extract(year FROM b)::int - extract(year FROM a)::int) * 12 + extract(month FROM b)::int - extract(month FROM a)::int + 1, 0) $fn$;

-- the balance of a ledger account, debit less credit, on a day or on the last day an export reaches; null when no export says it
CREATE FUNCTION public.tfai_register_ledger(p_company uuid, p_account text, p_day date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH g AS (
    SELECT r.id, r.seq, least(p_day, coalesce(r.coverage_to, r.as_of)) AS day, coalesce((r.openings ->> k.key)::bigint, CASE WHEN r.balance_side = 'CREDIT' THEN -r.opening_minor ELSE r.opening_minor END) AS opening
      FROM public.tfai_ledger_report r LEFT JOIN LATERAL (SELECT o.key FROM jsonb_object_keys(r.openings) o (key) WHERE lower(btrim(o.key)) = lower(btrim(p_account)) LIMIT 1) k ON true
     WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND coalesce(r.coverage_from, r.coverage_to, r.as_of) <= p_day AND (r.openings ->> k.key IS NOT NULL OR (lower(btrim(r.account_code)) = lower(btrim(p_account)) AND r.opening_minor IS NOT NULL))),
  t AS (
    SELECT r.as_of AS day, r.seq, sum(l.debit_minor - l.credit_minor)::bigint AS balance
      FROM public.tfai_ledger_report r JOIN public.tfai_ledger_report_line l ON l.company_id = p_company AND l.report_id = r.id
     WHERE r.company_id = p_company AND r.kind = 'TRIAL_BALANCE' AND r.as_of <= p_day AND lower(btrim(l.account_code)) = lower(btrim(p_account)) GROUP BY r.id, r.as_of, r.seq),
  u AS (
    SELECT q.day, q.balance, q.o, q.seq, q.basis FROM (
      SELECT g.day, (g.opening + coalesce((SELECT sum(l.debit_minor - l.credit_minor) FROM public.tfai_ledger_detail_line l WHERE l.company_id = p_company AND l.report_id = g.id AND lower(btrim(l.account_code)) = lower(btrim(p_account)) AND l.entry_date <= g.day), 0))::bigint AS balance, 1 AS o, g.seq, 'GENERAL_LEDGER' AS basis FROM g
      UNION ALL SELECT t.day, t.balance, 0, t.seq, 'TRIAL_BALANCE' FROM t) q)
  SELECT jsonb_build_object('balance', u.balance, 'day', u.day, 'basis', u.basis) FROM u ORDER BY u.day DESC, u.o DESC, u.seq DESC LIMIT 1
$fn$;

-- ---------------------------------------------------------------------------- 2. fixed assets, prepaid and accrued amounts (FU-65)
-- book depreciation from the start to a day, cumulative
CREATE FUNCTION public.tfai_register_taken(p_company uuid, c jsonb, p_to date) RETURNS bigint
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s date := coalesce((c ->> 'in_service')::date, (c ->> 'acquired')::date);
  v_out date := (c ->> 'disposed')::date;
  v_last date := p_to;
  v_cost bigint := (c ->> 'cost')::bigint;
  v_rest bigint := coalesce((c ->> 'residual')::bigint, 0);
  v_taken bigint := (c ->> 'taken')::bigint;
  v_day date := (c ->> 'taken_day')::date;
  v_life int := (c ->> 'life_months')::int;
  v_nbv numeric;
  d date;
  z date;
  m int;
BEGIN
  IF v_out <= p_to THEN v_last := date_trunc('month', v_out)::date - 1; END IF;  -- none in the month of the disposal
  IF v_taken IS NOT NULL AND v_last <= v_day THEN RETURN least(round(v_taken::numeric * public.tfai_register_months(s, v_last) / greatest(public.tfai_register_months(s, v_day), 1)), v_taken); END IF;
  IF c ->> 'method' = 'STRAIGHT_LINE' THEN
    m := public.tfai_register_months(s, v_last);
    IF v_taken IS NULL THEN RETURN round((v_cost - v_rest)::numeric * least(m, v_life) / v_life); END IF;
    v_life := v_life - public.tfai_register_months(s, v_day);
    IF v_life <= 0 THEN RETURN v_taken; END IF;
    RETURN v_taken + round((v_cost - v_rest - v_taken)::numeric * least(m - public.tfai_register_months(s, v_day), v_life) / v_life);
  ELSIF c ->> 'method' = 'DECLINING' THEN
    v_nbv := v_cost - coalesce(v_taken, 0);
    d := greatest(s, coalesce((date_trunc('month', v_day) + interval '1 month')::date, s));
    WHILE d <= v_last LOOP
      z := least(public.tfai_register_year_end(p_company, d), v_last);
      v_nbv := greatest(v_nbv - round(v_nbv * (c ->> 'rate')::numeric / 100 * least(public.tfai_register_months(d, z), 12) / 12), v_rest);
      d := (date_trunc('month', z) + interval '1 month')::date;
    END LOOP;
    RETURN v_cost - v_nbv;
  END IF;
  RETURN coalesce(v_taken, 0);
END
$fn$;

-- one asset in one fiscal year
CREATE FUNCTION public.tfai_register_asset_year(p_company uuid, c jsonb, p_from date, p_to date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('cost_open', CASE WHEN q.before THEN q.cost ELSE 0 END, 'added', CASE WHEN q.inside THEN q.cost ELSE 0 END, 'cost_out', CASE WHEN q.gone THEN q.cost ELSE 0 END, 'cost_close', CASE WHEN q.gone THEN 0 ELSE q.cost END,
           'taken_open', q.t0, 'taken_year', q.t1 - q.t0, 'taken_out', CASE WHEN q.gone THEN q.t1 ELSE 0 END, 'taken_close', CASE WHEN q.gone THEN 0 ELSE q.t1 END, 'book_close', CASE WHEN q.gone THEN 0 ELSE q.cost - q.t1 END,
           'proceeds', CASE WHEN q.gone THEN q.proceeds END, 'result', CASE WHEN q.gone THEN q.proceeds - (q.cost - q.t1) END)
    FROM (SELECT (c ->> 'cost')::bigint AS cost, (c ->> 'acquired')::date < p_from AS before, (c ->> 'acquired')::date BETWEEN p_from AND p_to AS inside, coalesce((c ->> 'disposed')::date <= p_to, false) AS gone, coalesce((c ->> 'proceeds')::bigint, 0) AS proceeds,
                 CASE WHEN (c ->> 'acquired')::date < p_from THEN public.tfai_register_taken(p_company, c, p_from - 1) ELSE 0 END AS t0, public.tfai_register_taken(p_company, c, p_to) AS t1) q
   WHERE (c ->> 'acquired')::date <= p_to AND NOT coalesce((c ->> 'disposed')::date < p_from, false)
$fn$;

-- purchases that the invoice check calls an asset, or that the ledger holds on an asset account, and that no entry of the register names
CREATE FUNCTION public.tfai_register_asset_gaps(p_company uuid, p_period uuid) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('party', d -> 'party', 'number', d -> 'number', 'day', d -> 'issue', 'amount', (d ->> 'value')::bigint - coalesce((d ->> 'itc')::bigint, 0), 'source_id', d -> 'source_id')
    FROM jsonb_array_elements((public.tfai_invoice_latest(p_company, 'EXPENSE', p_period)).result -> 'documents') d
   WHERE (d ->> 'cost_kind' = 'ASSET' OR d #>> '{posting,asset}' = 'true') AND d ->> 'payment' <> 'NOT_NEEDED' AND d ->> 'value' IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.source_id::text = d ->> 'source_id'
                        OR (public.tfai_supplier_key(e.content ->> 'supplier') = public.tfai_supplier_key(d ->> 'party') AND abs((e.content ->> 'acquired')::date - (d ->> 'issue')::date) <= 10))
   ORDER BY d ->> 'issue', d ->> 'party'
$fn$;

-- the part of a deferral that belongs to the days up to a day, cumulative
CREATE FUNCTION public.tfai_register_deferred(c jsonb, p_to date) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT round((c ->> 'amount')::numeric * greatest(least(p_to, (c ->> 'to')::date) - (c ->> 'from')::date + 1, 0) / ((c ->> 'to')::date - (c ->> 'from')::date + 1))::bigint $fn$;

-- ---------------------------------------------------------------------------- 3. investments and slips (FU-66)
-- interest by days since the last interest day, simple, for the CPA
CREATE FUNCTION public.tfai_register_accrued(c jsonb, p_day date) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('since', q.a, 'days', q.b - q.a, 'amount', round((c ->> 'cost')::numeric * (c ->> 'rate')::numeric / 100 * (q.b - q.a) / 365)::bigint)
    FROM (SELECT CASE c ->> 'interest' WHEN 'AT_MATURITY' THEN (c ->> 'bought')::date
                   ELSE (SELECT max(d) FROM (SELECT ((c ->> 'bought')::date + make_interval(months => k * CASE c ->> 'interest' WHEN 'YEARLY' THEN 12 WHEN 'HALF_YEARLY' THEN 6 ELSE 1 END))::date AS d FROM generate_series(0, 600) k) z WHERE d <= p_day) END AS a,
                 least(p_day, coalesce((c ->> 'matures')::date, p_day)) AS b) q
   WHERE c ->> 'type' IN ('GIC', 'TERM_DEPOSIT', 'BOND', 'SAVINGS') AND c ->> 'rate' IS NOT NULL AND coalesce(c ->> 'interest', 'NONE') <> 'NONE' AND NOT coalesce((c ->> 'sold')::date <= p_day, false) AND q.b > q.a
$fn$;

-- the ledger accounts on which investment income stands
CREATE FUNCTION public.tfai_register_income_accounts(p_company uuid) RETURNS TABLE (account text, name text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT o.account, o.name FROM public.tfai_invoice_roles(p_company) o LEFT JOIN LATERAL (SELECT m.account_type FROM public.tfai_coa_map(p_company) m WHERE m.account_code = o.account LIMIT 1) t ON true
   WHERE concat_ws(' ', o.account, o.name) ~* '\m(interest|dividends?|investments?|distributions?|gains?)\M'
     AND (t.account_type ~* '\m(income|revenues?|gains?)\M' OR (coalesce(t.account_type, '') = '' AND concat_ws(' ', o.account, o.name) ~* '\m(income|earned|revenues?)\M'))
$fn$;

-- three sources of investment income of a calendar year side by side: slips, ledger, bank
CREATE FUNCTION public.tfai_register_income(p_company uuid, p_year int) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT make_date(p_year, 1, 1) AS a, make_date(p_year, 12, 31) AS b),
  s AS (SELECT e.item_id, e.content AS c, (SELECT coalesce(sum((v #>> '{}')::bigint), 0) FROM jsonb_each(e.content -> 'boxes') z (k, v) JOIN public.tfai_register_boxes() x ON x.slip = e.content ->> 'type' AND x.box = z.k AND x.role = 'INCOME') AS income
          FROM public.tfai_register_now(p_company, 'SLIP') e WHERE (e.content ->> 'tax_year')::int = p_year),
  l AS (SELECT a.account, a.name, sum(g.credit - g.debit)::bigint AS amount FROM d, public.tfai_invoice_gl(p_company, d.a, d.b) g JOIN public.tfai_register_income_accounts(p_company) a ON a.account = g.account GROUP BY 1, 2),
  k AS (SELECT x, coalesce((SELECT i.issuer FROM (SELECT s.c ->> 'issuer' AS issuer FROM s UNION SELECT e.content ->> 'institution' FROM public.tfai_register_now(p_company, 'INVESTMENT') e) i
                             WHERE public.tfai_party_in(i.issuer, x ->> 'descr', true) OR public.tfai_party_in(i.issuer, a.institution, true) ORDER BY public.tfai_party_in(i.issuer, x ->> 'descr', true) DESC, 1 LIMIT 1), a.institution) AS issuer
          FROM d, public.tfai_invoice_lines(p_company, 'INCOME', d.a, d.b) x JOIN public.tfai_account a ON a.company_id = p_company AND a.id = (x ->> 'account_id')::uuid
         WHERE x ->> 'descr' ~* '\m(interest|dividends?|div|coupon|distribution)\M' AND x ->> 'val' IS NOT NULL)
  SELECT jsonb_build_object('year', p_year,
      'slips', (SELECT coalesce(jsonb_agg(jsonb_build_object('item_id', s.item_id, 'type', s.c -> 'type', 'issuer', s.c -> 'issuer', 'currency', s.c -> 'currency', 'income', s.income) ORDER BY s.c ->> 'issuer', s.item_id), '[]'::jsonb) FROM s),
      'slip_total', (SELECT coalesce(sum(s.income), 0) FROM s WHERE s.c ->> 'currency' = 'CAD'), 'slip_foreign', (SELECT count(*) FROM s WHERE s.c ->> 'currency' <> 'CAD'),
      'ledger', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', l.account, 'name', l.name, 'amount', l.amount) ORDER BY l.account), '[]'::jsonb) FROM l), 'ledger_total', (SELECT coalesce(sum(l.amount), 0) FROM l),
      'ledger_state', CASE WHEN NOT EXISTS (SELECT 1 FROM public.tfai_register_income_accounts(p_company)) THEN 'NO_ACCOUNT' WHEN public.tfai_invoice_ledger_covers(p_company, 'INCOME', (SELECT d.a FROM d)) AND public.tfai_invoice_ledger_covers(p_company, 'INCOME', (SELECT least(d.b, public.tfai_today()) FROM d)) THEN 'WHOLE' ELSE 'PART' END,
      'bank', (SELECT coalesce(jsonb_agg(jsonb_build_object('issuer', q.issuer, 'amount', q.amount, 'lines', q.n) ORDER BY q.issuer), '[]'::jsonb) FROM (SELECT k.issuer, sum((k.x ->> 'val')::bigint) AS amount, count(*) AS n FROM k GROUP BY 1) q),
      'bank_total', (SELECT coalesce(sum((k.x ->> 'val')::bigint), 0) FROM k))
$fn$;

-- ---------------------------------------------------------------------------- 4. loans and leases (FU-67)
CREATE FUNCTION public.tfai_register_schedule(c jsonb, p_to date) RETURNS TABLE (n int, day date, payment bigint, interest bigint, principal bigint, balance bigint)
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_step int := CASE c ->> 'every' WHEN 'MONTH' THEN 1 WHEN 'QUARTER' THEN 3 ELSE 12 END;
  v_first date := (c ->> 'first_payment')::date;
  v_pay bigint := (c ->> 'payment')::bigint;
  v_set date := (c ->> 'balance_day')::date;
  v_bal bigint := (c ->> 'principal')::bigint;
  v_done boolean := false;
  v_bare boolean := c ->> 'type' = 'LEASE' AND NOT c ? 'rate';  -- a lease without a rate: its payments, and no split of them
BEGIN
  IF v_first IS NULL OR v_pay IS NULL OR c ->> 'type' = 'CREDIT_LINE' THEN RETURN; END IF;
  FOR k IN 0 .. coalesce((c ->> 'payments')::int, 600) - 1 LOOP
    n := k + 1;
    day := (v_first + make_interval(months => k * v_step))::date;
    EXIT WHEN day > p_to;
    IF v_bare THEN  -- without the number of payments it goes on until the lender's balance is stated as zero
      EXIT WHEN v_set < day AND c ->> 'balance' = '0';
      payment := v_pay; RETURN NEXT; CONTINUE;
    END IF;
    IF NOT v_done AND v_set < day THEN v_bal := (c ->> 'balance')::bigint; v_done := true; END IF;  -- the lender's own balance counts from its day on
    IF v_bal <= 0 THEN EXIT WHEN v_done OR v_set IS NULL; CONTINUE; END IF;
    interest := round(v_bal::numeric * coalesce((c ->> 'rate')::numeric, 0) / 100 * v_step / 12);
    payment := least(v_pay, v_bal + interest);
    principal := payment - interest;
    v_bal := v_bal - principal;
    balance := v_bal;
    RETURN NEXT;
  END LOOP;
END
$fn$;

CREATE FUNCTION public.tfai_register_loan_balance(c jsonb, p_day date) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN (c ->> 'start')::date > p_day THEN 0
              WHEN (c ->> 'balance_day')::date <= p_day AND (r.day IS NULL OR r.day <= (c ->> 'balance_day')::date) THEN (c ->> 'balance')::bigint
              WHEN c ->> 'type' = 'CREDIT_LINE' THEN NULL WHEN r.day IS NOT NULL THEN r.balance ELSE (c ->> 'principal')::bigint END
    FROM (SELECT 1) o LEFT JOIN LATERAL (SELECT s.day, s.balance FROM public.tfai_register_schedule(c, p_day) s ORDER BY s.n DESC LIMIT 1) r ON true
$fn$;

-- ---------------------------------------------------------------------------- 5. shareholders (FU-68, SHL-001 to SHL-004 and SHL-011)
-- what the company owed the person when the movements start; a minus: the person owed the company
CREATE FUNCTION public.tfai_register_opening(p_company uuid, c jsonb, OUT amount bigint, OUT day date, OUT basis text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.a, q.d, q.b FROM (
    SELECT (c ->> 'opening')::bigint AS a, (c ->> 'opening_day')::date AS d, 'STATED' AS b, 0 AS o WHERE c ? 'opening'
    UNION ALL (SELECT -coalesce((r.openings ->> k.key)::bigint, CASE WHEN r.balance_side = 'CREDIT' THEN -r.opening_minor ELSE r.opening_minor END), r.coverage_from - 1, 'LEDGER', 1
                 FROM public.tfai_ledger_report r LEFT JOIN LATERAL (SELECT o.key FROM jsonb_object_keys(r.openings) o (key) WHERE lower(btrim(o.key)) = lower(btrim(c ->> 'account')) LIMIT 1) k ON true
                WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.coverage_from IS NOT NULL AND (r.openings ->> k.key IS NOT NULL OR (lower(btrim(r.account_code)) = lower(btrim(c ->> 'account')) AND r.opening_minor IS NOT NULL))
                ORDER BY r.coverage_from, r.seq DESC LIMIT 1)
    UNION ALL SELECT 0, NULL, 'UNKNOWN', 2) q ORDER BY q.o LIMIT 1
$fn$;

-- the postings on the accounts of the persons, a plus is what the company owes more; key names one posting for an answer of the user
CREATE FUNCTION public.tfai_register_movements(p_company uuid, p_to date)
RETURNS TABLE (item_id uuid, name text, account text, day date, descr text, amount bigint, key text, balance bigint, class text, hint text, ord bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH p AS MATERIALIZED (SELECT e.item_id, e.content AS c, o.amount AS opening, coalesce(o.day, date '1980-01-01') AS since FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e CROSS JOIN LATERAL public.tfai_register_opening(p_company, e.content) o),
  g AS (SELECT x.*, x.credit - x.debit AS amt FROM public.tfai_invoice_gl(p_company, date '1980-01-01', p_to) x WHERE lower(x.account) IN (SELECT lower(p.c ->> 'account') FROM p) AND x.credit <> x.debit),
  k AS (SELECT g.*, left(encode(sha256(convert_to(concat_ws('|', lower(g.account), g.entry_date, g.description, g.amt, row_number() OVER (PARTITION BY lower(g.account), g.entry_date, g.description, g.amt ORDER BY g.ord)), 'UTF8')), 'hex'), 24) AS key FROM g),
  a AS (SELECT e.content ->> 'key' AS key, e.content ->> 'class' AS class FROM public.tfai_register_now(p_company, 'MOVEMENT') e)
  SELECT p.item_id, p.c ->> 'name', k.account, k.entry_date, k.description, k.amt, k.key, (p.opening + sum(k.amt) OVER (PARTITION BY p.item_id ORDER BY k.entry_date, k.ord))::bigint, coalesce(a.class, 'UNRESOLVED'),
         CASE WHEN k.description ~* '\m(payroll|salar(y|ies)|wages?)\M' THEN 'SALARY' WHEN k.description ~* '\mdividends?\M' THEN 'DIVIDEND' WHEN k.description ~* '\mcapital\M' AND k.amt > 0 THEN 'CAPITAL_CONTRIBUTION'
              WHEN k.description ~* '\m(reimburs\w*)\M' AND k.amt < 0 THEN 'EXPENSE_REIMBURSEMENT' WHEN k.description ~* '\m(expenses?|receipts?|paid by)\M' AND k.amt > 0 THEN 'EXPENSE_PAID_BY_OWNER'
              WHEN k.description ~* '\m(repay\w*|repaid|return of loan)\M' AND k.amt > 0 THEN 'LOAN_REPAYMENT' WHEN k.description ~* '\m(loan|advance|draw\w*|withdrawal)\M' AND k.amt < 0 THEN 'LOAN_ADVANCE' END, k.ord
    FROM p JOIN k ON lower(k.account) = lower(p.c ->> 'account') AND k.entry_date > p.since LEFT JOIN a ON a.key = k.key
$fn$;

-- the amounts a person owes, one for each day on which the debt grew; a credit repays the oldest first. The day to repay is one year after
-- the end of the company's tax year of the advance (SHL-011; Income Tax Act 15(2.6)). The CPA confirms the order and the exceptions.
CREATE FUNCTION public.tfai_register_lots(p_company uuid, p_item uuid, p_to date) RETURNS TABLE (advanced date, amount bigint, open_minor bigint, repaid_on date, due date, from_opening boolean, after_repayment date)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c jsonb := (SELECT e.content FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e WHERE e.item_id = p_item);
  o record;
  m record;
  v_bal bigint;
  v_day date[] := '{}';
  v_amt bigint[] := '{}';
  v_open bigint[] := '{}';
  v_back date[] := '{}';
  v_after date[] := '{}';
  v_first boolean := false;
  r_day date;    -- the last repayment and its size
  r_amt bigint := 0;
  v_more bigint;
  v_part bigint;
  i int;
BEGIN
  IF c IS NULL THEN RETURN; END IF;
  SELECT * INTO o FROM public.tfai_register_opening(p_company, c);
  v_bal := o.amount;
  IF v_bal < 0 THEN v_day := ARRAY[coalesce(o.day, p_to)]; v_amt := ARRAY[-v_bal]; v_open := ARRAY[-v_bal]; v_back := ARRAY[NULL::date]; v_after := ARRAY[NULL::date]; v_first := true; END IF;
  FOR m IN SELECT x.day, sum(x.amount)::bigint AS net FROM public.tfai_register_movements(p_company, p_to) x WHERE x.item_id = p_item GROUP BY x.day ORDER BY x.day LOOP
    v_more := greatest(-(v_bal + m.net), 0) - greatest(-v_bal, 0);
    v_bal := v_bal + m.net;
    IF v_more > 0 THEN
      v_day := v_day || m.day; v_amt := v_amt || v_more; v_open := v_open || v_more; v_back := v_back || NULL::date;
      v_after := v_after || CASE WHEN r_day >= m.day - coalesce((c ->> 'window')::int, 30) AND v_more * 2 >= r_amt THEN r_day END;
    ELSIF v_more < 0 THEN
      r_day := m.day; r_amt := -v_more; v_more := -v_more; i := 1;
      WHILE v_more > 0 AND i <= cardinality(v_open) LOOP
        v_part := least(v_open[i], v_more);
        IF v_part > 0 THEN v_open[i] := v_open[i] - v_part; v_more := v_more - v_part; v_back[i] := m.day; END IF;
        i := i + 1;
      END LOOP;
    END IF;
  END LOOP;
  FOR i IN 1 .. cardinality(v_day) LOOP
    advanced := v_day[i]; amount := v_amt[i]; open_minor := v_open[i]; repaid_on := CASE WHEN v_open[i] = 0 THEN v_back[i] END; from_opening := v_first AND i = 1; after_repayment := v_after[i];
    due := public.tfai_months_after(public.tfai_register_year_end(p_company, v_day[i]), 12);
    RETURN NEXT;
  END LOOP;
END
$fn$;

-- for the calendar: the open amounts, and those that were repaid after a deadline was made
CREATE FUNCTION public.tfai_register_loan_days(p_company uuid, p_from date, p_to date) RETURNS TABLE (period_key text, advanced date, year_end date, due date, open boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.k, q.advanced, q.y, q.due, q.open_minor > 0 FROM (
    SELECT left(e.item_id::text, 8) || '/' || l.advanced AS k, l.advanced, public.tfai_register_year_end(p_company, l.advanced) AS y, l.due, l.open_minor
      FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e CROSS JOIN LATERAL public.tfai_register_lots(p_company, e.item_id, public.tfai_today()) l) q
   WHERE q.due BETWEEN p_from AND p_to AND (q.open_minor > 0 OR EXISTS (SELECT 1 FROM public.tfai_deadline d WHERE d.company_id = p_company AND d.rule_id = 'SHAREHOLDER-LOAN' AND d.period_key = q.k))
$fn$;

-- what a dividend lacks before it is final (SHL-005, SHL-009)
CREATE FUNCTION public.tfai_register_dividend_gaps(e public.tfai_register_entry) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT array_remove(ARRAY[CASE WHEN e.source_id IS NULL THEN 'RESOLUTION' END, CASE WHEN NOT e.content ? 'shares' THEN 'CLASS' END, CASE WHEN coalesce(e.content ->> 'designation', 'OPEN') = 'OPEN' THEN 'DESIGNATION' END], NULL) $fn$;

-- ---------------------------------------------------------------------------- 6. customers, suppliers and recurring payments (FU-69)
CREATE FUNCTION public.tfai_register_parties(p_company uuid, p_side text, p_period uuid) RETURNS TABLE (party text, documents int, net bigint, tax bigint, total bigint, open_minor bigint, share numeric)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT x ->> 'party' AS party, public.tfai_supplier_key(x ->> 'party') AS k, (x ->> 'value')::bigint AS v, coalesce((x ->> 'tax_value')::bigint, 0) AS t, x ->> 'issue' AS day,
                    CASE WHEN x ->> 'status' = 'WRITTEN_OFF' OR x ->> 'payment' IN ('PAID', 'OWNER_PAID', 'PAID_NO_LINE') THEN 0 WHEN x ->> 'payment' = 'PARTLY_PAID' THEN round((x ->> 'value')::numeric * (1 - (x ->> 'settled')::numeric / nullif((x ->> 'total')::numeric, 0))) ELSE (x ->> 'value')::bigint END AS o
               FROM jsonb_array_elements((public.tfai_invoice_latest(p_company, p_side, p_period)).result -> 'documents') x WHERE x ->> 'payment' <> 'NOT_NEEDED' AND x ->> 'value' IS NOT NULL)
  SELECT (array_agg(d.party ORDER BY d.day DESC))[1], count(*)::int, sum(d.v - d.t)::bigint, sum(d.t)::bigint, sum(d.v)::bigint, sum(d.o)::bigint, round(100 * sum(d.v - d.t) / nullif(sum(sum(d.v - d.t)) OVER (), 0), 1)
    FROM d GROUP BY d.k ORDER BY sum(d.v - d.t) DESC, 1
$fn$;

-- what each payment of an invoice was worth in the company's currency; a payment in the currency of the invoice counts for its part of it
CREATE FUNCTION public.tfai_register_paid(x jsonb, p_func text) RETURNS TABLE (day date, amount numeric)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (y ->> 'date')::date, CASE WHEN x ->> 'pay_how' = 'TOGETHER' OR y ->> 'cur' = p_func THEN (y ->> 'cad')::numeric
           WHEN y ->> 'cur' = x ->> 'cur' THEN (x ->> 'value')::numeric * (y ->> 'amount')::numeric / nullif(greatest((x ->> 'total')::numeric, sum((y ->> 'amount')::numeric) FILTER (WHERE y ->> 'cur' = x ->> 'cur') OVER ()), 0)
           ELSE (x ->> 'value')::numeric / count(*) OVER () END
    FROM jsonb_array_elements(x -> 'paid') y
$fn$;

-- suppliers paid more than $500 in a calendar year, without tax (CRA, T4A box 048; pages modified 2026-04-14 and 2026-06-25, read 2026-12-24)
CREATE FUNCTION public.tfai_register_payees(p_company uuid, p_year int) RETURNS TABLE (party text, paid bigint, documents int, answer text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT DISTINCT ON (x ->> 'id') x FROM public.tfai_fiscal_period f CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(p_company, 'EXPENSE', f.id)).result -> 'documents') x
              WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date >= make_date(p_year - 1, 1, 1) AND f.start_date <= make_date(p_year, 12, 31) AND x ->> 'value' IS NOT NULL AND (x ->> 'total')::bigint > 0),
  p AS (SELECT x ->> 'party' AS party, public.tfai_supplier_key(x ->> 'party') AS k, x ->> 'id' AS id, CASE WHEN x #>> '{posting,asset}' = 'true' THEN 'ASSET' ELSE coalesce(x ->> 'cost_kind', '') END AS cost_kind,
               round(q.amount * (1 - coalesce((x ->> 'tax')::numeric, 0) / (x ->> 'total')::numeric)) AS net
          FROM d CROSS JOIN LATERAL (SELECT y.amount FROM public.tfai_register_paid(x, coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD')) y WHERE x ->> 'payment' IN ('PAID', 'PARTLY_PAID') AND extract(year FROM y.day) = p_year
                 UNION ALL SELECT (x ->> 'value')::numeric WHERE x ->> 'payment' = 'PAID_NO_LINE' AND extract(year FROM (x ->> 'issue')::date) = p_year) q)
  SELECT min(p.party), sum(p.net)::bigint, count(DISTINCT p.id)::int, (SELECT e.content ->> 't4a' FROM public.tfai_register_now(p_company, 'PAYEE') e WHERE public.tfai_supplier_key(e.content ->> 'name') = p.k LIMIT 1)
    FROM p GROUP BY p.k HAVING sum(p.net) > 50000 AND NOT bool_and(p.cost_kind IN ('ASSET', 'MEALS')) ORDER BY 2 DESC, 1
$fn$;

-- the interval of a series of gaps in days; null when it is not steady: the middle gap and three of four gaps in the same band
CREATE FUNCTION public.tfai_register_rhythm(p_gaps int[]) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT b.name FROM (VALUES ('WEEK', 6, 8, 2), ('TWO_WEEKS', 13, 15, 2), ('MONTH', 27, 33, 2), ('QUARTER', 85, 97, 2), ('YEAR', 355, 375, 1)) b (name, lo, hi, n)
   WHERE cardinality(p_gaps) >= b.n AND (SELECT percentile_disc(0.5) WITHIN GROUP (ORDER BY g) FROM unnest(p_gaps) g) BETWEEN b.lo AND b.hi AND (SELECT avg((g BETWEEN b.lo AND b.hi)::int) FROM unnest(p_gaps) g) >= 0.75
$fn$;

-- payments that come back at a steady interval; from the bank and card lines of about a year
CREATE FUNCTION public.tfai_register_recurring(p_company uuid, p_to date)
RETURNS TABLE (payee text, every text, times int, account text, account_kind text, last_day date, last_minor bigint, before_minor bigint, next_day date, stopped boolean, total bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS MATERIALIZED (
    SELECT (x ->> 'date')::date AS day, (x ->> 'val')::bigint AS amt, a.id AS aid, a.display_name AS account, a.kind, x ->> 'id' AS id,
           (SELECT string_agg(q.w, ' ' ORDER BY q.n) FROM (SELECT w, n FROM regexp_split_to_table(upper(x ->> 'descr'), '[^A-Z0-9]+') WITH ORDINALITY z (w, n) WHERE length(w) >= 3 AND w !~ '[0-9]'
               AND w NOT IN ('POS', 'PURCHASE', 'PAYMENT', 'PAY', 'BILL', 'DEBIT', 'CREDIT', 'CARD', 'VISA', 'MASTERCARD', 'INTERAC', 'ONLINE', 'BANKING', 'PREAUTHORIZED', 'PRE', 'AUTHORIZED', 'AUTHORISED', 'PAD', 'MISC', 'TRANSFER', 'RECURRING', 'CONTACTLESS',
                             'INC', 'LTD', 'THE', 'AND', 'WWW', 'COM', 'CAD', 'USD') ORDER BY n LIMIT 2) q) AS k
      FROM public.tfai_invoice_lines(p_company, 'EXPENSE', p_to - 400, p_to) x JOIN public.tfai_account a ON a.company_id = p_company AND a.id = (x ->> 'account_id')::uuid
     WHERE x ->> 'val' IS NOT NULL AND x ->> 'descr' !~* '\m(receiver general|canada revenue|revenue canada)\M'),
  -- first by payee; a payee with two different payments is then taken amount by amount
  g AS (SELECT l.*, l.k || '|' || l.aid AS a1, l.k || '|' || l.aid || '|' || l.amt AS a2 FROM l WHERE l.k IS NOT NULL),
  d1 AS (SELECT g.a1 AS key, g.day - lag(g.day) OVER (PARTITION BY g.a1 ORDER BY g.day, g.id) AS gap FROM g),
  s1 AS (SELECT key, public.tfai_register_rhythm(array_agg(gap) FILTER (WHERE gap IS NOT NULL)) AS every FROM d1 GROUP BY key),
  d2 AS (SELECT g.a2 AS key, g.day - lag(g.day) OVER (PARTITION BY g.a2 ORDER BY g.day, g.id) AS gap FROM g JOIN s1 ON s1.key = g.a1 WHERE s1.every IS NULL),
  s2 AS (SELECT key, public.tfai_register_rhythm(array_agg(gap) FILTER (WHERE gap IS NOT NULL)) AS every FROM d2 GROUP BY key),
  u AS (SELECT g.*, s1.every, s1.key FROM g JOIN s1 ON s1.key = g.a1 AND s1.every IS NOT NULL UNION ALL SELECT g.*, s2.every, s2.key FROM g JOIN s2 ON s2.key = g.a2 AND s2.every IS NOT NULL),
  t AS (SELECT u.key, min(u.k) AS payee, min(u.every) AS every, count(*)::int AS n, min(u.account) AS account, min(u.kind) AS kind, min(u.aid::text)::uuid AS aid, max(u.day) AS last_day, (array_agg(u.amt ORDER BY u.day DESC, u.id DESC))[1] AS last_minor, (array_agg(u.amt ORDER BY u.day DESC, u.id DESC))[2] AS before_minor, sum(u.amt)::bigint AS total FROM u GROUP BY u.key),
  z AS (SELECT t.*, (t.last_day + CASE t.every WHEN 'WEEK' THEN interval '7 days' WHEN 'TWO_WEEKS' THEN interval '14 days' WHEN 'MONTH' THEN interval '1 month' WHEN 'QUARTER' THEN interval '3 months' ELSE interval '12 months' END)::date AS next FROM t)
  SELECT z.payee, z.every, z.n, z.account, z.kind, z.last_day, z.last_minor, z.before_minor, z.next,
         coalesce(z.next + CASE z.every WHEN 'WEEK' THEN 5 WHEN 'TWO_WEEKS' THEN 8 WHEN 'MONTH' THEN 14 ELSE 30 END < (SELECT max(s.period_end) FROM public.tfai_recon_statements(p_company, z.aid) s), false), z.total
    FROM z ORDER BY z.payee, z.last_minor DESC
$fn$;

-- ---------------------------------------------------------------------------- 7. the accounts with the CRA (FU-70, TAX-004 and TAX-024)
-- a plus is owed to the CRA. A reassessment replaces the figure of its period. GST/HST is worked out in WP-18.
CREATE FUNCTION public.tfai_register_cra(p_company uuid, p_account text, p_to date) RETURNS TABLE (day date, what text, period_end date, amount bigint, balance bigint, stated bigint, item_id uuid, note text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH e AS (SELECT x.id, x.item_id, (x.content ->> 'day')::date AS day, x.content ->> 'what' AS what, (x.content ->> 'period_end')::date AS period_end, (x.content ->> 'amount')::bigint AS a, x.content ->> 'note' AS note
               FROM public.tfai_register_now(p_company, 'CRA') x WHERE x.content ->> 'account' = p_account AND (x.content ->> 'day')::date <= p_to),
  m AS (
    SELECT e.day, 1 AS o, e.id AS seq, e.what, e.period_end, CASE WHEN e.what IN ('ASSESSMENT', 'REASSESSMENT') THEN e.a - coalesce(lag(e.a) OVER (PARTITION BY e.period_end, e.what IN ('ASSESSMENT', 'REASSESSMENT') ORDER BY e.day, e.id), 0)
             WHEN e.what IN ('INSTALMENT', 'PAYMENT') THEN -e.a WHEN e.what = 'BALANCE' THEN 0 ELSE e.a END AS amount, CASE WHEN e.what = 'BALANCE' THEN e.a END AS stated, e.item_id, e.note FROM e
    UNION ALL
    SELECT r.day, 0, 0, 'REMITTANCE_OWED', r.period_to, r.total, NULL, NULL, r.remitter FROM (SELECT DISTINCT extract(year FROM t.pay_date)::int AS y FROM public.tfai_pay_period t WHERE t.company_id = p_company AND p_account = 'PAYROLL') y CROSS JOIN LATERAL public.tfai_payroll_remit(p_company, y.y) r WHERE r.total > 0 AND r.day <= p_to
    UNION ALL
    SELECT coalesce(l.posted_on, p.recorded_at::date), 0, p.id, 'REMITTED', p.period_to, -p.amount_minor, NULL, NULL, CASE WHEN p.line_id IS NOT NULL THEN 'On a bank statement' END
      FROM public.tfai_payroll_payment p LEFT JOIN public.tfai_txn_line l ON l.company_id = p_company AND l.id = p.line_id WHERE p_account = 'PAYROLL' AND p.company_id = p_company AND p.withdrawn_at IS NULL AND coalesce(l.posted_on, p.recorded_at::date) <= p_to)
  SELECT m.day, m.what, m.period_end, m.amount, sum(m.amount) OVER (ORDER BY m.day, m.o, m.stated IS NOT NULL, m.seq, m.period_end)::bigint, m.stated, m.item_id, m.note FROM m ORDER BY m.day, m.o, m.stated IS NOT NULL, m.seq, m.period_end
$fn$;

-- ---------------------------------------------------------------------------- 8. results by month (FU-71)
CREATE FUNCTION public.tfai_register_results(p_company uuid, p_from date, p_to date) RETURNS TABLE (month date, side text, account text, name text, amount bigint)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT o.account, o.name, CASE WHEN t.account_type ~* '\m(expenses?|cost of|costs?|loss(es)?)\M' THEN 'COST' WHEN t.account_type ~* '\m(income|revenues?|sales|gains?)\M' THEN 'INCOME'
                                            WHEN coalesce(t.account_type, '') = '' AND o.role IN ('INCOME', 'COST') THEN o.role END AS side
               FROM public.tfai_invoice_roles(p_company) o LEFT JOIN LATERAL (SELECT m.account_type FROM public.tfai_coa_map(p_company) m WHERE m.account_code = o.account OR lower(m.account_name) = lower(o.account) ORDER BY m.account_code = o.account DESC LIMIT 1) t ON true)
  SELECT date_trunc('month', g.entry_date)::date, r.side, r.account, r.name, sum(CASE r.side WHEN 'INCOME' THEN g.credit - g.debit ELSE g.debit - g.credit END)::bigint
    FROM public.tfai_invoice_gl(p_company, p_from, p_to) g JOIN r ON r.account = g.account WHERE r.side IS NOT NULL GROUP BY 1, 2, 3, 4
$fn$;

-- is the whole month in an export of the whole general ledger
CREATE FUNCTION public.tfai_register_month_known(p_company uuid, p_month date) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(range_agg(daterange(r.coverage_from, r.coverage_to, '[]')) @> daterange(p_month, (p_month + interval '1 month')::date), false)
    FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND r.account_code IS NULL AND r.coverage_from IS NOT NULL AND r.coverage_to IS NOT NULL
$fn$;

-- the balance of the bank accounts in CAD at the end of a month; null when a statement is missing
CREATE FUNCTION public.tfai_register_cash(p_company uuid, p_day date) RETURNS bigint
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN count(*) > 0 AND bool_and(q.b IS NOT NULL) THEN sum(q.b)::bigint END
    FROM (SELECT (SELECT s.closing_minor FROM public.tfai_recon_statements(p_company, a.id) s WHERE s.period_end = p_day LIMIT 1) AS b
            FROM public.tfai_account a WHERE a.company_id = p_company AND a.kind = 'BANK' AND a.currency = 'CAD' AND EXISTS (SELECT 1 FROM public.tfai_recon_statements(p_company, a.id) s WHERE s.period_start <= p_day)) q
$fn$;

-- ---------------------------------------------------------------------------- 9. the cash of the next 13 weeks (FU-71)
-- an estimate: what is known to come, on the day it is due. What is not known is an assumption with a name, never a figure.
CREATE FUNCTION public.tfai_register_forecast(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS (SELECT x.id, x.display_name AS account, x.kind, x.currency, s.period_end AS day, s.closing_minor AS balance FROM public.tfai_account x
          LEFT JOIN LATERAL (SELECT y.period_end, y.closing_minor FROM public.tfai_recon_statements(p_company, x.id) y ORDER BY y.period_end DESC LIMIT 1) s ON true WHERE x.company_id = p_company AND x.kind IN ('BANK', 'CARD') AND x.status = 'ACTIVE'),
  -- s: up to this day the statements hold every payment. An account whose statements stopped two months before the others does not count for it.
  t AS (SELECT q.d, q.d + 90 AS z, least(q.d - 1, coalesce((SELECT min(b.day) FROM a b WHERE b.kind = 'BANK' AND b.currency = 'CAD' AND b.day >= (SELECT max(c.day) FROM a c WHERE c.kind = 'BANK' AND c.currency = 'CAD') - 62), q.d - 1)) AS s FROM (SELECT public.tfai_today() AS d) q),
  -- the lines of the statements, to see which account a payment comes from and what was paid to a card since its last statement
  l AS MATERIALIZED (SELECT q.side, (x ->> 'date')::date AS day, x ->> 'descr' AS descr, (x ->> 'val')::bigint AS val, a.kind, a.day AS upto FROM t CROSS JOIN unnest('{EXPENSE,INCOME}'::text[]) q (side) CROSS JOIN LATERAL public.tfai_invoice_lines(p_company, q.side, t.d - 400, t.d) x JOIN a ON a.id = (x ->> 'account_id')::uuid WHERE a.currency = 'CAD'),
  card AS (SELECT a.account, a.balance, least(a.balance, coalesce((SELECT sum(l.val) FROM l WHERE l.side = 'EXPENSE' AND l.kind = 'BANK' AND l.day > a.day AND (l.val = a.balance
                   OR (l.val < a.balance AND l.descr ~* '\m(visa|master ?card|amex|american express|credit card)\M' AND l.descr !~* '\m(debit|purchase)\M' AND (SELECT count(*) FROM a o WHERE o.kind = 'CARD' AND o.currency = 'CAD' AND o.balance > 0) = 1))), 0))::bigint AS paid
             FROM a WHERE a.kind = 'CARD' AND a.currency = 'CAD' AND a.balance > 0),
  doc AS (SELECT DISTINCT ON (q.side, x ->> 'id') q.side, x, coalesce((x ->> 'due')::date, (x ->> 'issue')::date + 30) AS due,
                 round((x ->> 'value')::numeric * CASE WHEN x ->> 'payment' = 'PARTLY_PAID' THEN 1 - (x ->> 'settled')::numeric / nullif((x ->> 'total')::numeric, 0) ELSE 1 END)::bigint AS open
            FROM t CROSS JOIN public.tfai_fiscal_period f CROSS JOIN unnest('{EXPENSE,INCOME}'::text[]) q (side) CROSS JOIN LATERAL jsonb_array_elements((public.tfai_invoice_latest(p_company, q.side, f.id)).result -> 'documents') x
           WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date >= t.d - 400 AND coalesce(x ->> 'status', 'DISPUTED') = 'DISPUTED'),
  bill AS (SELECT * FROM doc WHERE x ->> 'payment' IN ('UNPAID', 'OVERDUE', 'PARTLY_PAID') AND open > 0 AND x ->> 'status' IS NULL),
  loan AS (SELECT l.content AS c, s.day, s.payment, coalesce((SELECT y.upto FROM l y WHERE y.side = CASE WHEN l.content ->> 'type' = 'LENT' THEN 'INCOME' ELSE 'EXPENSE' END AND y.kind = 'BANK' AND y.val = (l.content ->> 'payment')::bigint
                   ORDER BY public.tfai_party_in(l.content ->> 'party', y.descr, true) DESC, y.day DESC LIMIT 1), t.s) AS upto
             FROM t, public.tfai_register_now(p_company, 'LOAN') l CROSS JOIN LATERAL public.tfai_register_schedule(l.content, t.z) s WHERE l.content ->> 'currency' = 'CAD' AND s.day >= t.d - 400),
  -- a loan with a payment of about that size stands for the recurring payment to its party; the bank can show HST on top of the payment
  rec AS (SELECT r.*, row_number() OVER () AS no, coalesce((SELECT max(a.day) FROM a WHERE a.account = r.account AND a.kind = r.account_kind), t.s) AS upto,
                 CASE r.every WHEN 'WEEK' THEN interval '7 days' WHEN 'TWO_WEEKS' THEN interval '14 days' WHEN 'MONTH' THEN interval '1 month' WHEN 'QUARTER' THEN interval '3 months' ELSE interval '12 months' END AS step
            FROM t CROSS JOIN public.tfai_register_recurring(p_company, t.d) r WHERE NOT r.stopped AND r.last_day >= t.d - 400
             AND NOT EXISTS (SELECT 1 FROM loan WHERE loan.day >= r.last_day AND loan.c ->> 'type' <> 'LENT' AND public.tfai_party_in(loan.c ->> 'party', r.payee, true) AND r.last_minor BETWEEN loan.payment * 0.9 AND loan.payment * 1.2)),
  -- an open bill stands for one payment: the next one of the series of that supplier nearest in amount, when the two differ by less than half
  cover AS (SELECT q.no, count(*) AS n FROM t CROSS JOIN bill CROSS JOIN LATERAL (SELECT rec.no FROM rec WHERE public.tfai_party_in(bill.x ->> 'party', rec.payee, true) AND bill.due > rec.last_day AND bill.due <= t.z AND (bill.x ->> 'value')::bigint BETWEEN rec.last_minor * 0.5 AND rec.last_minor * 1.5 ORDER BY abs(rec.last_minor - (bill.x ->> 'value')::bigint), rec.no LIMIT 1) q WHERE bill.side = 'EXPENSE' GROUP BY q.no),
  come AS (SELECT r.no, r.payee, r.last_minor, g.day::date AS day, row_number() OVER (PARTITION BY r.no ORDER BY g.day) AS k FROM t, rec r CROSS JOIN LATERAL generate_series(r.last_day + r.step, t.z::timestamp, r.step) g (day) WHERE g.day > r.upto),
  i (day, late, side, kind, party, amount, since) AS (
    SELECT CASE WHEN b.due < t.d THEN t.d + 14 ELSE b.due END, b.due < t.d, 'IN', 'INVOICE', b.x ->> 'party', b.open, false FROM t, bill b WHERE b.side = 'INCOME'
    UNION ALL SELECT CASE WHEN b.due < t.d THEN t.d + 7 ELSE b.due END, b.due < t.d, 'OUT', 'BILL', b.x ->> 'party', b.open, false FROM t, bill b WHERE b.side = 'EXPENSE'
    UNION ALL SELECT t.d + 14, false, 'OUT', 'CARD', card.account, card.balance - card.paid, false FROM t, card WHERE card.balance > card.paid
    UNION ALL SELECT greatest(c.day, t.d), false, 'OUT', 'RECURRING', c.payee, c.last_minor, c.day < t.d FROM t, come c WHERE c.k > coalesce((SELECT cover.n FROM cover WHERE cover.no = c.no), 0)
    UNION ALL SELECT greatest(r.due, t.d), r.due < t.d, 'OUT', 'REMITTANCE', NULL, r.open_minor, false FROM t, public.tfai_calendar_remittances(p_company) r WHERE r.open_minor > 0
    UNION ALL SELECT CASE WHEN q.net < 0 THEN greatest(q.due, t.d) + 28 ELSE greatest(q.due, t.d) END, q.due < t.d, CASE WHEN q.net < 0 THEN 'IN' ELSE 'OUT' END, 'GST', q.to_date::text, abs(q.net), false
                FROM t, (SELECT p.due, p.to_date, coalesce((j.v ->> 'open')::bigint, (j.v #>> '{lines,109}')::bigint) AS net FROM t, public.tfai_gst_periods(p_company) p CROSS JOIN LATERAL (SELECT public.tfai_gst_period_json(p_company, p.from_date, p.to_date, p.due, false) AS v) j WHERE p.to_date BETWEEN t.d - 400 AND t.z) q WHERE q.net <> 0
    UNION ALL SELECT greatest(n.day, t.d), false, CASE WHEN n.c ->> 'type' = 'LENT' THEN 'IN' ELSE 'OUT' END, 'LOAN', n.c ->> 'party', n.payment, n.day < t.d FROM t, loan n WHERE n.day > n.upto
    UNION ALL SELECT greatest((e.content ->> 'paid')::date, t.d), false, 'OUT', 'DIVIDEND', e.content ->> 'recipient', (e.content ->> 'amount')::bigint, (e.content ->> 'paid')::date < t.d FROM t, public.tfai_register_now(p_company, 'DIVIDEND') e WHERE (e.content ->> 'paid')::date > coalesce((SELECT y.upto FROM l y WHERE y.side = 'EXPENSE' AND y.kind = 'BANK' AND y.val = (e.content ->> 'amount')::bigint AND y.day BETWEEN (e.content ->> 'paid')::date - 5 AND (e.content ->> 'paid')::date + 10 ORDER BY y.day DESC LIMIT 1), t.s)
    UNION ALL SELECT t.d + 7, false, 'OUT', 'INCOME_TAX', NULL, c.balance, false FROM t, (SELECT c.balance FROM t CROSS JOIN public.tfai_register_cra(p_company, 'INCOME_TAX', t.d) WITH ORDINALITY c (day, what, period_end, amount, balance, stated, item_id, note, n) ORDER BY c.n DESC LIMIT 1) c WHERE c.balance > 0),
  j AS (SELECT i.*, (i.day - t.d) / 7 + 1 AS week FROM t, i WHERE i.day BETWEEN t.d AND t.z),
  o AS (SELECT CASE WHEN bool_and(a.balance IS NOT NULL) THEN sum(a.balance) END::bigint AS b FROM a WHERE a.kind = 'BANK' AND a.currency = 'CAD'),
  w AS (SELECT n, t.d + 7 * (n - 1) AS a, t.d + 7 * n - 1 AS b, coalesce(sum(j.amount) FILTER (WHERE j.side = 'IN'), 0)::bigint AS inn, coalesce(sum(j.amount) FILTER (WHERE j.side = 'OUT'), 0)::bigint AS out FROM t CROSS JOIN generate_series(1, 13) n LEFT JOIN j ON j.week = n GROUP BY n, t.d)
  SELECT jsonb_build_object('from', t.d, 'to', t.z, 'start', (SELECT o.b FROM o),
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'day', a.day, 'balance', a.balance) ORDER BY a.account), '[]'::jsonb) FROM a WHERE a.kind = 'BANK' AND a.currency = 'CAD'),
      'weeks', (SELECT jsonb_agg(jsonb_build_object('week', q.n, 'from', q.a, 'to', q.b, 'in', q.inn, 'out', q.out, 'balance', q.bal) ORDER BY q.n) FROM (SELECT w.*, (SELECT o.b FROM o) + sum(w.inn - w.out) OVER (ORDER BY w.n) AS bal FROM w) q),
      'items', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('week', j.week, 'day', j.day, 'late', nullif(j.late, false), 'since', nullif(j.since, false), 'side', j.side, 'kind', j.kind, 'party', j.party, 'amount', j.amount)) ORDER BY j.day, j.side, j.kind, j.party, j.amount), '[]'::jsonb) FROM j),
      'assumptions', (SELECT coalesce(jsonb_agg(jsonb_build_object('code', q.code, 'n', q.n) ORDER BY q.o), '[]'::jsonb) FROM (VALUES
        (1, 'NO_BALANCE', (SELECT count(*) FROM a WHERE a.kind = 'BANK' AND a.currency = 'CAD' AND a.balance IS NULL) + (SELECT (count(*) = 0)::int FROM a WHERE a.kind = 'BANK' AND a.currency = 'CAD')),
        (2, 'OLD_BALANCE', (SELECT count(*) FROM a WHERE a.kind = 'BANK' AND a.currency = 'CAD' AND a.day < t.d - 35)), (3, 'LATE', (SELECT count(*) FROM j WHERE j.late)),
        (4, 'CARD_IN_TWO_WEEKS', (SELECT count(*) FROM j WHERE j.kind = 'CARD')), (5, 'NOT_CHECKED', (SELECT count(*) FROM doc WHERE x ->> 'status' IS NULL AND (x ->> 'payment' IN ('NOT_CHECKED', 'PROPOSED') OR (x ->> 'payment' IN ('UNPAID', 'OVERDUE', 'PARTLY_PAID') AND doc.open IS NULL)))),
        (11, 'DISPUTED', (SELECT count(*) FROM doc WHERE x ->> 'status' = 'DISPUTED' AND x ->> 'payment' NOT IN ('PAID', 'OWNER_PAID', 'NOT_NEEDED'))), (12, 'CARD_PAID', (SELECT count(*) FROM card WHERE card.paid > 0)),
        (6, 'FOREIGN_ACCOUNTS', (SELECT count(*) FROM a WHERE a.currency <> 'CAD')), (7, 'FOREIGN_LOANS', (SELECT count(*) FROM public.tfai_register_now(p_company, 'LOAN') l WHERE l.content ->> 'currency' <> 'CAD' AND l.content ? 'payment')),
        (8, 'MATURES', (SELECT count(*) FROM public.tfai_register_now(p_company, 'INVESTMENT') e WHERE (e.content ->> 'matures')::date BETWEEN t.d AND t.z AND NOT e.content ? 'sold')), (13, 'LEASE_NO_END', (SELECT count(*) FROM public.tfai_register_now(p_company, 'LOAN') l WHERE l.content ->> 'currency' = 'CAD' AND l.content ->> 'type' = 'LEASE' AND l.content ? 'payment' AND l.content ? 'first_payment' AND NOT l.content ? 'rate' AND NOT l.content ? 'payments' AND coalesce(l.content ->> 'balance', '') <> '0')),
        (9, 'SINCE', (SELECT count(*) FROM j WHERE j.since)), (10, 'TAX_DAY', (SELECT count(*) FROM j WHERE j.kind = 'INCOME_TAX'))) q (o, code, n) WHERE q.n > 0))
    FROM t
$fn$;

-- ---------------------------------------------------------------------------- 10. the open questions (FU-72)
CREATE FUNCTION public.tfai_register_account_gaps(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (kind text, account text, register bigint, ledger bigint, day date)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT least(per.end_date, public.tfai_today()) AS z),
  r AS (SELECT 'ASSET' AS kind, e.content ->> 'account' AS account, (e.content ->> 'cost')::bigint AS v FROM d, public.tfai_register_now(p_company, 'ASSET') e WHERE e.content ? 'account' AND (e.content ->> 'acquired')::date <= d.z AND NOT coalesce((e.content ->> 'disposed')::date <= d.z, false)
        UNION ALL SELECT 'INVESTMENT', e.content ->> 'account', CASE WHEN e.content ->> 'currency' = 'CAD' THEN (e.content ->> 'cost')::bigint ELSE (e.content ->> 'cost_cad')::bigint END
                    FROM d, public.tfai_register_now(p_company, 'INVESTMENT') e WHERE e.content ? 'account' AND (e.content ->> 'bought')::date <= d.z AND NOT coalesce((e.content ->> 'sold')::date <= d.z, false)
        UNION ALL SELECT 'LOAN', e.content ->> 'account', CASE WHEN e.content ->> 'type' = 'LENT' THEN 1 ELSE -1 END * public.tfai_register_loan_balance(e.content, d.z) FROM d, public.tfai_register_now(p_company, 'LOAN') e WHERE e.content ? 'account' AND e.content ->> 'currency' = 'CAD'),
  s AS (SELECT r.kind, min(r.account) AS account, CASE WHEN bool_and(r.v IS NOT NULL) THEN sum(r.v) END::bigint AS v FROM r GROUP BY r.kind, lower(r.account))
  SELECT s.kind, s.account, s.v, (l.j ->> 'balance')::bigint, (l.j ->> 'day')::date FROM d, s CROSS JOIN LATERAL (SELECT public.tfai_register_ledger(p_company, s.account, d.z) AS j) l
$fn$;

CREATE FUNCTION public.tfai_register_files(p_company uuid) RETURNS TABLE (source_id uuid, name text, folder text, uploaded date, used boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT s.id, s.original_filename, k.kind, s.uploaded_at::date, EXISTS (SELECT 1 FROM public.tfai_register_entry e WHERE e.company_id = p_company AND e.source_id = s.id AND e.state = 'ACTIVE' AND NOT EXISTS (SELECT 1 FROM public.tfai_register_entry n WHERE n.company_id = p_company AND n.item_id = e.item_id AND n.version_no > e.version_no))
           OR EXISTS (SELECT 1 FROM public.tfai_gst_event g WHERE g.company_id = p_company AND g.source_id = s.id) OR EXISTS (SELECT 1 FROM public.tfai_gst_method m WHERE m.company_id = p_company AND m.source_id = s.id)
    FROM public.tfai_source_record s CROSS JOIN LATERAL (SELECT CASE WHEN s.kind = 'CRA_REPORT' THEN 'CRA_REPORT' ELSE public.tfai_source_folder_kind(p_company, s.id) END AS kind) k
   WHERE s.company_id = p_company AND k.kind IN ('TAX_SLIP', 'CRA_REPORT') ORDER BY s.uploaded_at DESC, s.id LIMIT 200
$fn$;

-- every file an entry can name as its document, for the form of the page; the payroll folder is not offered
CREATE FUNCTION public.tfai_register_documents(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('source_id', q.id, 'name', q.name, 'folder', q.kind, 'day', q.day)) ORDER BY q.day DESC, q.id), '[]'::jsonb)
    FROM (SELECT s.id, s.original_filename AS name, s.uploaded_at::date AS day, CASE WHEN s.kind = 'CRA_REPORT' THEN 'CRA_REPORT' ELSE public.tfai_source_folder_kind(p_company, s.id) END AS kind
            FROM public.tfai_source_record s WHERE s.company_id = p_company ORDER BY s.uploaded_at DESC, s.id LIMIT 600) q WHERE coalesce(q.kind, '') <> 'TIMESHEET_PAYROLL'
$fn$;

CREATE FUNCTION public.tfai_register_problems(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d date := public.tfai_today();
  z date := least(per.end_date, public.tfai_today());
  y int;
  j jsonb;
BEGIN
  -- what a person owes the company, whatever the year shown
  RETURN QUERY SELECT jsonb_build_object('code', q.code, 'item_id', e.item_id, 'name', e.content ->> 'name', 'day', l.advanced, 'due', l.due, 'amount', l.open_minor, 'since', l.after_repayment)
    FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e CROSS JOIN LATERAL public.tfai_register_lots(p_company, e.item_id, d) l
    CROSS JOIN LATERAL (SELECT CASE WHEN l.due < d THEN 'LOAN_LATE' ELSE 'LOAN_DUE' END AS code WHERE l.open_minor > 0 UNION ALL SELECT 'LOAN_SERIES' WHERE l.after_repayment IS NOT NULL) q ORDER BY l.due, e.item_id, q.code;
  RETURN QUERY SELECT jsonb_build_object('code', 'DEEMED_INTEREST', 'item_id', e.item_id, 'name', e.content ->> 'name') FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e
    WHERE EXISTS (SELECT 1 FROM public.tfai_register_lots(p_company, e.item_id, z) l WHERE l.advanced <= z AND (l.repaid_on IS NULL OR l.repaid_on >= per.start_date));
  RETURN QUERY SELECT jsonb_build_object('code', CASE WHEN EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL') THEN 'OPENING_UNKNOWN' ELSE 'LEDGER_MISSING' END, 'item_id', e.item_id, 'name', e.content ->> 'name')
    FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e CROSS JOIN LATERAL public.tfai_register_opening(p_company, e.content) o WHERE o.basis = 'UNKNOWN';
  RETURN QUERY SELECT jsonb_build_object('code', 'MOVEMENT_OPEN', 'item_id', m.item_id, 'name', min(m.name), 'n', count(*)) FROM public.tfai_register_movements(p_company, z) m WHERE m.day >= per.start_date AND m.class = 'UNRESOLVED' GROUP BY m.item_id ORDER BY min(m.name);
  RETURN QUERY SELECT jsonb_build_object('code', 'DIVIDEND_' || g, 'item_id', e.item_id, 'name', e.content ->> 'recipient', 'day', e.content -> 'declared', 'amount', e.content -> 'amount')
    FROM public.tfai_register_now(p_company, 'DIVIDEND') e CROSS JOIN LATERAL unnest(public.tfai_register_dividend_gaps(e)) g WHERE (e.content ->> 'declared')::date <= per.end_date ORDER BY e.content ->> 'declared', e.item_id, g;
  -- files that no entry names
  RETURN QUERY SELECT jsonb_build_object('code', CASE f.folder WHEN 'TAX_SLIP' THEN 'SLIP_FILE' ELSE 'CRA_FILE' END, 'source_id', f.source_id, 'name', f.name, 'day', f.uploaded) FROM public.tfai_register_files(p_company) f WHERE NOT f.used;
  -- assets
  RETURN QUERY SELECT jsonb_build_object('code', 'ASSET_NOT_REGISTERED', 'name', g -> 'party') || (g - 'party') FROM public.tfai_register_asset_gaps(p_company, per.id) g;
  RETURN QUERY SELECT jsonb_build_object('code', q.code, 'item_id', e.item_id, 'name', e.content ->> 'name') FROM public.tfai_register_now(p_company, 'ASSET') e
    CROSS JOIN LATERAL (SELECT 'ASSET_NO_EVIDENCE' AS code WHERE e.source_id IS NULL UNION ALL SELECT 'ASSET_NO_METHOD' WHERE NOT e.content ? 'method') q WHERE (e.content ->> 'acquired')::date <= per.end_date AND NOT coalesce((e.content ->> 'disposed')::date < per.start_date, false) ORDER BY e.id, q.code;
  RETURN QUERY SELECT jsonb_build_object('code', 'ACCOUNT_DIFFERS', 'kind', g.kind, 'name', g.account, 'day', g.day, 'amount', g.register, 'other', g.ledger) FROM public.tfai_register_account_gaps(p_company, per) g WHERE g.register <> g.ledger ORDER BY g.kind, g.account;
  -- investments
  RETURN QUERY SELECT jsonb_build_object('code', q.code, 'item_id', e.item_id, 'name', public.tfai_register_name('INVESTMENT', e.content), 'day', q.day, 'amount', q.amount)
    FROM public.tfai_register_now(p_company, 'INVESTMENT') e CROSS JOIN LATERAL (SELECT e.content AS c) x CROSS JOIN LATERAL (
      SELECT 'INVESTMENT_NO_EVIDENCE' AS code, NULL::date AS day, NULL::bigint AS amount WHERE e.source_id IS NULL
      UNION ALL SELECT 'INVESTMENT_NO_CAD', NULL, NULL WHERE x.c ->> 'currency' <> 'CAD' AND NOT (x.c ? 'cost_cad' AND (x.c ? 'proceeds_cad' OR NOT x.c ? 'sold'))
      UNION ALL SELECT 'INVESTMENT_OLD_VALUE', (x.c ->> 'value_day')::date, NULL WHERE NOT x.c ? 'sold' AND (x.c ->> 'value_day')::date < date_trunc('month', z)::date - 1
      UNION ALL SELECT 'INVESTMENT_MATURES', (x.c ->> 'matures')::date, NULL WHERE NOT x.c ? 'sold' AND (x.c ->> 'matures')::date BETWEEN d AND d + 30
      UNION ALL SELECT 'INVESTMENT_MATURED', (x.c ->> 'matures')::date, NULL WHERE NOT x.c ? 'sold' AND (x.c ->> 'matures')::date < d
      UNION ALL SELECT 'INVESTMENT_ON_CASH', NULL, NULL WHERE x.c ->> 'type' <> 'SAVINGS' AND EXISTS (SELECT 1 FROM public.tfai_invoice_roles(p_company) o WHERE lower(o.account) = lower(x.c ->> 'account') AND o.role = 'BANK')
      UNION ALL SELECT 'INVESTMENT_ACCRUED', z, (public.tfai_register_accrued(x.c, z) ->> 'amount')::bigint WHERE public.tfai_register_accrued(x.c, z) IS NOT NULL) q
   WHERE (e.content ->> 'bought')::date <= per.end_date AND NOT coalesce((e.content ->> 'sold')::date < per.start_date, false) ORDER BY e.id, q.code;
  -- calendar years of the fiscal year: slips against receipts and ledger, and the question about the T4A
  FOR y IN extract(year FROM per.start_date)::int .. extract(year FROM z)::int LOOP
    IF y < extract(year FROM d) THEN
      j := public.tfai_register_income(p_company, y);
      RETURN QUERY SELECT jsonb_build_object('code', 'INCOME_NO_SLIP', 'name', b -> 'issuer', 'year', y, 'amount', b -> 'amount') FROM jsonb_array_elements(j -> 'bank') b
        WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j -> 'slips') s WHERE s ->> 'issuer' = b ->> 'issuer' OR public.tfai_party_in(s ->> 'issuer', b ->> 'issuer', true));
      RETURN QUERY SELECT jsonb_build_object('code', 'SLIP_NO_INCOME', 'item_id', s -> 'item_id', 'name', s -> 'issuer', 'year', y, 'amount', s -> 'income') FROM jsonb_array_elements(j -> 'slips') s
        WHERE (s ->> 'income')::bigint > 0 AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j -> 'bank') b WHERE s ->> 'issuer' = b ->> 'issuer' OR public.tfai_party_in(s ->> 'issuer', b ->> 'issuer', true));
      IF j ->> 'ledger_state' = 'WHOLE' AND j -> 'slip_total' <> j -> 'ledger_total' AND (j ->> 'slip_foreign')::int = 0 AND j -> 'slips' <> '[]'::jsonb THEN RETURN NEXT jsonb_build_object('code', 'INCOME_DIFFERS', 'year', y, 'amount', j -> 'slip_total', 'other', j -> 'ledger_total'); END IF;
    END IF;
    RETURN QUERY SELECT jsonb_build_object('code', 'PAYEE_OPEN', 'name', p.party, 'year', y, 'amount', p.paid) FROM public.tfai_register_payees(p_company, y) p WHERE p.answer IS NULL;
  END LOOP;
  RETURN QUERY SELECT jsonb_build_object('code', 'CRA_DIFFERS', 'kind', q.a, 'day', q.day, 'amount', q.balance, 'other', q.stated)
    FROM (SELECT DISTINCT ON (a) a, c.* FROM unnest('{INCOME_TAX,PAYROLL}'::text[]) a CROSS JOIN LATERAL public.tfai_register_cra(p_company, a, z) c WHERE c.stated IS NOT NULL ORDER BY a, c.day DESC) q WHERE q.stated <> q.balance;
END
$fn$;

-- ---------------------------------------------------------------------------- 11. the page and the read tool (FU-72)
CREATE FUNCTION public.tfai_register_json(p_company uuid, e public.tfai_register_entry, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('item_id', e.item_id, 'kind', e.kind, 'name', public.tfai_register_name(e.kind, e.content), 'version_no', e.version_no, 'values', e.content, 'source_id', e.source_id,
    'file', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = e.source_id), 'reason', e.reason, 'set_on', e.set_at::date,
    'worked', CASE e.kind
      WHEN 'ASSET' THEN public.tfai_register_asset_year(p_company, e.content, per.start_date, per.end_date)
      WHEN 'DEFERRAL' THEN jsonb_build_object('before', public.tfai_register_deferred(e.content, per.start_date - 1), 'year', public.tfai_register_deferred(e.content, per.end_date) - public.tfai_register_deferred(e.content, per.start_date - 1),
                                              'later', (e.content ->> 'amount')::bigint - public.tfai_register_deferred(e.content, per.end_date))
      WHEN 'INVESTMENT' THEN public.tfai_register_accrued(e.content, least(per.end_date, public.tfai_today()))
      WHEN 'LOAN' THEN jsonb_build_object('balance', public.tfai_register_loan_balance(e.content, least(per.end_date, public.tfai_today())))
      WHEN 'SHAREHOLDER' THEN (SELECT jsonb_build_object('opening', o.amount, 'opening_day', o.day, 'basis', o.basis, 'balance', o.amount + coalesce((SELECT sum(m.amount) FROM public.tfai_register_movements(p_company, least(per.end_date, public.tfai_today())) m WHERE m.item_id = e.item_id), 0),
             'owed', (SELECT coalesce(jsonb_agg(jsonb_build_object('advanced', l.advanced, 'amount', l.amount, 'open', l.open_minor, 'due', l.due, 'repaid', l.repaid_on) ORDER BY l.advanced), '[]'::jsonb) FROM public.tfai_register_lots(p_company, e.item_id, least(per.end_date, public.tfai_today())) l))
           FROM public.tfai_register_opening(p_company, e.content) o)
      WHEN 'DIVIDEND' THEN jsonb_build_object('gaps', to_jsonb(public.tfai_register_dividend_gaps(e))) END))
$fn$;

CREATE FUNCTION public.tfai_register_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  z date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT p ?| ARRAY['fiscal_year', 'period_end'] THEN  -- the present fiscal year, else the newest
    p := p || coalesce((SELECT jsonb_build_object('fiscal_year', extract(year FROM f.end_date)::int, 'period_end', f.end_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'
      ORDER BY public.tfai_today() BETWEEN f.start_date AND f.end_date DESC, f.end_date DESC LIMIT 1), '{}'::jsonb);
  END IF;
  per := public.tfai_output_period(p_company, p);
  z := least(per.end_date, public.tfai_today());
  RETURN jsonb_build_object('fiscal_year', extract(year FROM per.end_date)::int, 'from', per.start_date, 'to', per.end_date,
    'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'),
    'problems', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(x) ORDER BY n), '[]'::jsonb) FROM public.tfai_register_problems(p_company, per) WITH ORDINALITY q (x, n)),
    'entries', (SELECT coalesce(jsonb_agg(public.tfai_register_json(p_company, e, per) ORDER BY k.n, e.id), '[]'::jsonb) FROM unnest('{SHAREHOLDER,DIVIDEND,LOAN,ASSET,DEFERRAL,INVESTMENT,SLIP,CRA,PAYEE}'::text[]) WITH ORDINALITY k (kind, n) CROSS JOIN LATERAL public.tfai_register_now(p_company, k.kind) e),
    'movements', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', q.key, 'item_id', q.item_id, 'name', q.name, 'day', q.day, 'text', q.descr, 'amount', q.amount, 'balance', q.balance, 'class', q.class, 'hint', q.hint)) ORDER BY q.day, q.ord), '[]'::jsonb)
                    FROM (SELECT * FROM public.tfai_register_movements(p_company, z) m WHERE m.day >= per.start_date ORDER BY m.class = 'UNRESOLVED' DESC, m.day DESC LIMIT 500) q),
    'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', f.source_id, 'name', f.name, 'folder', f.folder, 'day', f.uploaded, 'used', f.used)), '[]'::jsonb) FROM public.tfai_register_files(p_company) f),
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a),
    'fields', (SELECT jsonb_object_agg(q.kind, q.f) FROM (SELECT f.kind, jsonb_agg(jsonb_build_object('field', f.field, 'spec', f.spec, 'required', f.required) ORDER BY f.n) AS f FROM public.tfai_register_fields() f GROUP BY f.kind) q),
    'boxes', (SELECT jsonb_agg(jsonb_build_object('slip', b.slip, 'box', b.box, 'title', b.title, 'role', b.role) ORDER BY b.slip, b.box) FROM public.tfai_register_boxes() b))
    || CASE WHEN p ->> 'documents' = 'true' THEN jsonb_build_object('documents', public.tfai_register_documents(p_company)) ELSE '{}'::jsonb END;
END
$fn$;
