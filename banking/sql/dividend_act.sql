-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the way of a dividend from the plan to the payment (R-130, R-183, R-273).
-- OFFERED is a plan that the program or an AI worked out. PROPOSED: the holder of the company accepted it, and the draft of the resolution is written. DECLARED: a person entered the signed resolution with its day; only now the register of dividends and the books change. Payable, paid and verified are never typed in: they follow from the day of payment, the bank lines and the names on them.
-- The program never pays. A limit that is passed on the day of the resolution or of the payment is a warning with its figures; what is signed is a fact, and a person decides.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- the form of a plan
-- who can receive a dividend, with the number of shares that the register of shareholders says: the number at the beginning of "Shares" when everybody has one, else the percentage when everybody has one
-- p_old: the content of a plan; the numbers that were entered there stand, and `none` names who gets nothing
CREATE FUNCTION public.tfai_dividend_people(p_company uuid, p_old jsonb DEFAULT '{}') RETURNS TABLE (n int, item_id uuid, name text, number text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH e AS (SELECT row_number() OVER (ORDER BY x.id)::int AS n, x.item_id, btrim(x.content ->> 'name') AS name, trim_scale(public.tfai_sale_number(substring(x.content ->> 'shares' FROM '^\s*([0-9][0-9,]*(?:\.[0-9]{1,4})?)(?:\s|$)'), 4)) AS shares, trim_scale((x.content ->> 'percent')::numeric) AS percent
               FROM public.tfai_register_now(p_company, 'SHAREHOLDER') x WHERE coalesce(x.content ->> 'relation', 'SHAREHOLDER') = 'SHAREHOLDER' OR x.content ? 'shares' OR x.content ? 'percent')
  SELECT e.n, e.item_id, e.name, coalesce(CASE WHEN p_old -> 'none' ? e.item_id::text THEN '0' END, (SELECT z.value ->> 'number' FROM jsonb_array_elements(p_old -> 'shares') z WHERE z.value ->> 'item' = e.item_id::text LIMIT 1),
           CASE WHEN bool_and(e.shares > 0) OVER () AND count(e.shares) OVER () = count(*) OVER () THEN e.shares::text WHEN bool_and(e.percent > 0) OVER () AND count(e.percent) OVER () = count(*) OVER () THEN e.percent::text END) FROM e ORDER BY e.n
$fn$;
-- Reads the form of a plan. p_given: what was entered now, p_old: the values of the plan it changes; what is entered wins. p_accept: a person accepts it, so nothing may be missing.
-- figures: the three limits of today. amount and pay_day stand beside the content because they are columns of the plan.
CREATE FUNCTION public.tfai_dividend_read(p_company uuid, p_given jsonb, p_old jsonb, p_accept boolean, OUT content jsonb, OUT figures jsonb, OUT faults jsonb, OUT amount bigint, OUT pay_day date) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  g jsonb := coalesce(p_given, '{}'); o jsonb := coalesce(p_old, '{}'); c jsonb := '{}'; v_today date := public.tfai_today();
  f record; r record; v jsonb; x jsonb; k text; n int := 0; v_months int; v_value bigint; v_most bigint; v_grip bigint; v_number numeric; v_text text;
  v_people int; w numeric[] := '{}'; v_parts numeric[]; v_list jsonb := '[]'; v_bad boolean := false;
BEGIN
  faults := '[]';
  IF jsonb_typeof(g) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  SELECT z INTO k FROM jsonb_object_keys(g) z WHERE z <> ALL ('{amount,class,designation,pay_day,months,value,sure,shares}'::text[]) LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', '["amount", "class", "designation", "pay_day", "months", "value", "sure", "shares"]'::jsonb)); END IF;
  IF jsonb_typeof(g -> 'months') = 'number' THEN g := jsonb_set(g, '{months}', to_jsonb(g ->> 'months')); END IF;
  FOR f IN SELECT * FROM (VALUES (1, 'months', 'LINE:10', 'F-514'), (2, 'value', 'AMOUNT', 'F-514'), (3, 'amount', 'AMOUNT', 'F-514'), (4, 'class', 'LINE:60', 'F-522'), (5, 'designation', 'CHOICE:ELIGIBLE,NOT_ELIGIBLE', 'F-523'), (6, 'pay_day', 'DATE', 'F-524'), (7, 'sure', 'YESNO', 'F-527')) z (n, field, spec, rule) ORDER BY z.n LOOP
    IF g ? f.field THEN SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, f.field, f.spec, f.rule, g -> f.field) z; faults := faults || x; ELSE v := o -> f.field; x := '[]'; END IF;
    IF coalesce(v #>> '{}', '') <> '' THEN c := c || jsonb_build_object(f.field, v); ELSIF x <> '[]'::jsonb AND f.field IN ('amount', 'value') THEN v_bad := true; END IF;
  END LOOP;

  -- the limits of today, with the months ahead and the lower value of the assets that were entered
  v_text := coalesce(c ->> 'months', '3');
  IF v_text !~ '^[0-9]{1,2}$' OR v_text::numeric NOT BETWEEN 1 AND 12 THEN faults := faults || public.tfai_trade_fault('months', 'F-514', 'Enter 1 to 12 months.'); v_text := '3'; END IF;
  v_months := v_text::int;
  IF c ? 'value' AND (c ->> 'value')::numeric <> round((c ->> 'value')::numeric, 2) THEN faults := faults || public.tfai_trade_fault('value', 'F-514', 'Enter an amount with at most 2 decimals.'); c := c - 'value'; END IF;
  v_value := round((c ->> 'value')::numeric * 100)::bigint;
  figures := public.tfai_dividend_limits(p_company, v_today, v_months, v_value, 0);
  IF v_value > (figures ->> 'assets')::bigint THEN
    IF g ? 'value' THEN faults := faults || public.tfai_trade_fault('value', 'F-514', 'The value is above the assets in the books, ' || public.tfai_sale_money((figures ->> 'assets')::numeric, 'CAD') || '. Enter a lower value or nothing.'); END IF;
    c := c - 'value';
  END IF;
  v_most := (figures ->> 'possible')::bigint;
  content := jsonb_build_object('months', v_months) || CASE WHEN c ? 'value' THEN jsonb_build_object('value', public.tfai_minor_decimal(v_value, 'CAD')) ELSE '{}' END || CASE WHEN c ->> 'sure' = 'YES' THEN '{"sure": "YES"}'::jsonb ELSE '{}' END;

  -- the amount
  IF v_most = 0 THEN faults := faults || public.tfai_trade_fault('amount', 'F-514', 'No dividend is possible today.');
  ELSIF c ? 'amount' THEN
    IF (c ->> 'amount')::numeric <> round((c ->> 'amount')::numeric, 2) THEN faults := faults || public.tfai_trade_fault('amount', 'F-514', 'Enter an amount with at most 2 decimals.');
    ELSE
      amount := round((c ->> 'amount')::numeric * 100)::bigint;
      IF amount = 0 THEN faults := faults || public.tfai_trade_fault('amount', 'F-514', 'Enter an amount above 0.00.'); amount := NULL;
      ELSIF amount > v_most THEN faults := faults || public.tfai_trade_fault('amount', 'F-514', 'At most ' || public.tfai_sale_money(v_most, 'CAD') || ' is possible today.'); END IF;
    END IF;
  ELSIF NOT v_bad THEN
    IF p_accept THEN faults := faults || public.tfai_trade_fault('amount', 'F-514', 'Enter an amount above 0.00.'); ELSE amount := v_most; END IF;
  END IF;
  IF p_accept AND NOT content ? 'sure' AND NOT faults @> '[{"field": "sure"}]'::jsonb THEN faults := faults || public.tfai_trade_fault('sure', 'F-527', 'Confirm that the assets could be sold for at least this value.'); END IF;

  -- class of shares, kind of dividend, day of payment
  content := content || jsonb_build_object('class', coalesce(c ->> 'class', 'Common shares'), 'designation', coalesce(c ->> 'designation', 'NOT_ELIGIBLE'));
  IF content ->> 'designation' = 'ELIGIBLE' THEN
    v_grip := public.tfai_dividend_grip(p_company, v_today);
    IF v_grip IS NULL THEN faults := faults || public.tfai_trade_fault('designation', 'F-523', 'The CPA has entered no balance of the general rate income pool (GRIP). Choose: not eligible.');
    ELSIF amount > v_grip THEN faults := faults || public.tfai_trade_fault('designation', 'F-523', 'At most ' || public.tfai_sale_money(greatest(v_grip, 0), 'CAD') || ' can be an eligible dividend, the balance of the general rate income pool (GRIP).'); END IF;
  END IF;
  pay_day := (c ->> 'pay_day')::date;
  IF pay_day IS NULL THEN
    IF NOT p_accept THEN pay_day := v_today + 14; ELSIF NOT coalesce(g ? 'pay_day' AND faults @> '[{"field": "pay_day"}]'::jsonb, false) THEN faults := faults || public.tfai_trade_fault('pay_day', 'F-524', 'Enter the day of payment.'); END IF;
  ELSIF pay_day < v_today THEN faults := faults || public.tfai_trade_fault('pay_day', 'F-524', 'The day of payment cannot lie in the past.');
  ELSIF pay_day > public.tfai_months_after(v_today, 12) THEN faults := faults || public.tfai_trade_fault('pay_day', 'F-524', 'This day is too far ahead. Choose a day up to ' || public.tfai_months_after(v_today, 12) || '.'); END IF;

  -- the persons and their shares; the amount is divided by the number of shares, cents in the order of the list, so that the parts add up to it
  IF g ? 'shares' AND (jsonb_typeof(g -> 'shares') <> 'array' OR jsonb_array_length(g -> 'shares') > 99) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "shares", "max": 99}'); END IF;
  SELECT z.n INTO n FROM jsonb_array_elements(g -> 'shares') WITH ORDINALITY z (value, n) WHERE jsonb_typeof(z.value) <> 'object' OR NOT EXISTS (SELECT 1 FROM public.tfai_dividend_people(p_company) q WHERE q.item_id = public.tfai_uuid(z.value ->> 'item')) ORDER BY z.n LIMIT 1;
  IF n IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'shares', 'row', n)); END IF;
  SELECT count(*) INTO v_people FROM public.tfai_dividend_people(p_company);
  IF v_people = 0 THEN faults := faults || public.tfai_trade_fault('shares', 'F-525', 'No shareholder stands in the registers. Enter the shareholders there first.');
  ELSIF v_people > 99 THEN faults := faults || public.tfai_trade_fault('shares', 'F-525', 'At most 99 persons can receive one dividend.'); RETURN; END IF;
  v_bad := false;
  FOR r IN SELECT q.n, q.item_id, q.name, CASE WHEN g ? 'shares' THEN (SELECT z.value ->> 'number' FROM jsonb_array_elements(g -> 'shares') z WHERE public.tfai_uuid(z.value ->> 'item') = q.item_id LIMIT 1)
             ELSE q.number END AS number FROM public.tfai_dividend_people(p_company, o) q ORDER BY q.n LOOP
    v_text := public.tfai_clean_line(coalesce(r.number, '')); v_number := public.tfai_sale_number(v_text, 4);
    IF v_text = '' AND v_people = 1 THEN w := w || 1::numeric; v_list := v_list || jsonb_build_array(jsonb_build_object('item', r.item_id, 'name', r.name)); CONTINUE; END IF;
    IF v_number IS NULL THEN
      faults := faults || public.tfai_trade_fault('shares_' || r.n || '_number', 'F-525', CASE WHEN v_text = '' THEN 'Enter the number of shares, or 0.' ELSE 'Enter a number with at most 4 decimals.' END); v_bad := true;
      v_list := v_list || jsonb_build_array(jsonb_build_object('item', r.item_id, 'name', r.name)); w := w || 0::numeric; CONTINUE;
    END IF;
    w := w || v_number; v_list := v_list || jsonb_build_array(jsonb_build_object('item', r.item_id, 'name', r.name, 'number', trim_scale(v_number)::text));
  END LOOP;
  IF v_people > 0 AND NOT v_bad AND (SELECT sum(z) FROM unnest(w) z) = 0 THEN faults := faults || public.tfai_trade_fault('shares_1_number', 'F-525', 'Enter the number of shares of at least one person.'); v_bad := true; END IF;
  IF v_people > 0 AND NOT v_bad AND amount IS NOT NULL THEN
    v_parts := public.tfai_sale_spread(w, amount);
    IF EXISTS (SELECT 1 FROM unnest(w, v_parts) z (a, b) WHERE z.a > 0 AND z.b = 0) THEN faults := faults || public.tfai_trade_fault('amount', 'F-514', 'The amount is too small to be divided by these shares.'); END IF;
    IF EXISTS (SELECT 1 FROM unnest(w) z WHERE z = 0) THEN content := content || jsonb_build_object('none', (SELECT jsonb_agg(z.value -> 'item' ORDER BY z.n) FROM jsonb_array_elements(v_list) WITH ORDINALITY z (value, n) WHERE w[z.n::int] = 0)); END IF;
    SELECT jsonb_agg(z.value || jsonb_build_object('minor', v_parts[z.n::int]::bigint) ORDER BY z.n) INTO v_list FROM jsonb_array_elements(v_list) WITH ORDINALITY z (value, n) WHERE w[z.n::int] > 0;
  END IF;
  content := content || jsonb_build_object('shares', v_list);
END $fn$;

-- ---- what is shown of a plan
CREATE FUNCTION public.tfai_dividend_number(p_no int) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT 'Dividend ' || p_no $fn$;
-- Where a plan stands. After DECLARED the facts say it: PAYABLE, the day of payment has come; PAID, every share has its bank line; VERIFIED, amount, day and person agree everywhere.
CREATE FUNCTION public.tfai_dividend_stage(p_company uuid, d public.tfai_dividend_plan) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN d.state <> 'DECLARED' THEN d.state ELSE (SELECT CASE WHEN count(s.line_id) < count(*) THEN CASE WHEN d.pay_day <= public.tfai_today() THEN 'PAYABLE' ELSE 'DECLARED' END WHEN bool_and(coalesce(s.agrees, false)) THEN 'VERIFIED' ELSE 'PAID' END FROM public.tfai_dividend_shares(p_company, d.id) s) END
$fn$;
-- p_whole: with its shares, limits, draft and history. `now`: the limits counted again today; for a declared dividend as long as a part of it is not paid, with that part
CREATE FUNCTION public.tfai_dividend_json(p_company uuid, d public.tfai_dividend_plan, p_whole boolean) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_stage text := public.tfai_dividend_stage(p_company, d); v_open bigint; v_shares jsonb; v_now jsonb; o public.tfai_output;
  v jsonb := jsonb_strip_nulls(jsonb_build_object('id', d.id, 'no', d.no, 'version_no', d.version_no, 'stage', v_stage, 'minor', d.amount_minor, 'pay_day', d.pay_day, 'declared_on', d.declared_on, 'entry_no', d.entry_no, 'by', public.tfai_person_name(d.set_by_id), 'at', d.set_at, 'reason', d.reason));
BEGIN
  IF d.state = 'DECLARED' THEN
    SELECT coalesce(sum(s.minor) FILTER (WHERE s.line_id IS NULL), 0)::bigint, jsonb_agg(jsonb_strip_nulls(jsonb_build_object('n', s.n, 'name', s.name, 'number', d.content #>> ARRAY['shares', (s.n - 1)::text, 'number'], 'minor', s.minor, 'line', s.line_id, 'bank_says', CASE WHEN s.line_id IS NOT NULL THEN public.tfai_bank_says(s.bank_says) END, 'paid_on', s.paid_on,
             'paid_entry_no', s.entry_no, 'names', s.names, 'in_time', s.in_time, 'agrees', s.agrees, 'checked', CASE WHEN s.checked IS NOT NULL THEN jsonb_build_object('by', public.tfai_person_name((s.checked ->> 'by')::bigint), 'at', s.checked -> 'at') END,
             'register', CASE WHEN NOT EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE e.item_id = s.item_id AND (e.content ->> 'amount')::bigint = s.minor AND (e.content ->> 'declared')::date = d.declared_on AND e.content ->> 'recipient' = s.name) THEN 'CHANGED' END)) ORDER BY s.n)
      INTO v_open, v_shares FROM public.tfai_dividend_shares(p_company, d.id) s;
    v := v || jsonb_build_object('open', v_open);
  ELSE SELECT jsonb_agg(jsonb_build_object('n', z.n) || (z.value - 'item' - 'checked' - 'item_id') ORDER BY z.n) INTO v_shares FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n); END IF;
  v := v || jsonb_build_object('shares', v_shares);
  IF NOT p_whole THEN RETURN v; END IF;
  v := v || jsonb_build_object('content', d.content - 'shares' - 'none', 'items', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('item', z.value -> 'item', 'number', z.value -> 'number')) ORDER BY z.n) FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n)), 'limits', d.figures);
  IF (v_open > 0 OR d.state IN ('OFFERED', 'PROPOSED')) AND public.tfai_sale_own_books(p_company) AND public.tfai_sale_day_fault(p_company, public.tfai_today(), public.tfai_today()) IS NULL THEN
    v_now := public.tfai_dividend_limits(p_company, public.tfai_today(), (d.content ->> 'months')::int, round((d.content ->> 'value')::numeric * 100)::bigint, coalesce(v_open, 0));
    v := v || jsonb_build_object('now', v_now || jsonb_build_object('enough', (v_now ->> 'possible')::bigint >= coalesce(v_open, d.amount_minor)));
  END IF;
  IF d.source_id IS NOT NULL THEN v := v || jsonb_build_object('source', (SELECT jsonb_build_object('source_id', s.id, 'name', s.original_filename) FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = d.source_id)); END IF;
  SELECT x.* INTO o FROM public.tfai_output x WHERE x.company_id = p_company AND x.report = 'DIVIDEND_RESOLUTION' AND x.variant = 'plan ' || d.no ORDER BY x.version_no DESC LIMIT 1;
  IF o.id IS NOT NULL THEN v := v || jsonb_build_object('paper', public.tfai_output_json(o)); END IF;
  RETURN v || jsonb_build_object('history', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', x.version_no, 'state', x.state, 'minor', x.amount_minor, 'pay_day', x.pay_day, 'declared_on', x.declared_on, 'reason', x.reason, 'by', public.tfai_person_name(x.set_by_id), 'at', x.set_at)) ORDER BY x.version_no DESC) FROM public.tfai_dividend_plan x WHERE x.company_id = p_company AND x.id = d.id));
END $fn$;
-- The page "Dividends". Without id: what is possible today with its parts, the form of a plan, and all dividends. With id: one dividend.
-- stop: why no plan can be made, when the books of today are not kept here. others: dividends of the register that come from no plan
CREATE FUNCTION public.tfai_dividend_get_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE d public.tfai_dividend_plan; c record; v jsonb := jsonb_build_object('today', public.tfai_today()); v_stop text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_held(p_company, p_user) THEN RETURN v || '{"held": true}'::jsonb; END IF;
  v := v || jsonb_build_object('holder', public.tfai_holder(p_company) = p_user);
  IF p ? 'id' THEN
    SELECT x.* INTO d FROM public.tfai_dividend_now(p_company) x WHERE x.id = public.tfai_uuid(p ->> 'id');
    IF d.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    v := v || jsonb_build_object('record', public.tfai_dividend_json(p_company, d, true), 'grip', public.tfai_dividend_grip(p_company, public.tfai_today()));
    IF d.state IN ('OFFERED', 'PROPOSED') THEN v := v || jsonb_build_object('people', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('item', q.item_id, 'name', q.name, 'number', q.number)) ORDER BY q.n), '[]') FROM public.tfai_dividend_people(p_company, d.content) q)); END IF;
    IF d.state = 'PROPOSED' THEN v := v || jsonb_build_object('documents', public.tfai_register_documents(p_company)); END IF;
    RETURN v || jsonb_strip_nulls(jsonb_build_object('originals', public.tfai_originals(p_company, v #> '{record,source}'), 'desk', (SELECT y.code FROM public.tfai_desk_home(p_company) y)));
  END IF;
  v_stop := CASE WHEN NOT public.tfai_sale_own_books(p_company) THEN 'The books of this company are not kept here. A plan needs them.' ELSE public.tfai_sale_day_fault(p_company, public.tfai_today(), public.tfai_today()) END;
  IF v_stop IS NOT NULL THEN v := v || jsonb_build_object('stop', v_stop);
  ELSE
    SELECT * INTO c FROM public.tfai_dividend_read(p_company, (SELECT coalesce(jsonb_object_agg(z.key, z.value), '{}'::jsonb) FROM jsonb_each(p) z WHERE z.key IN ('months', 'value')), '{}', false);
    v := v || jsonb_build_object('limits', c.figures, 'grip', public.tfai_dividend_grip(p_company, public.tfai_today()), 'faults', (SELECT coalesce(jsonb_agg(z.value), '[]') FROM jsonb_array_elements(c.faults) z WHERE z.value ->> 'field' IN ('months', 'value')),
      'form', jsonb_strip_nulls(jsonb_build_object('amount', public.tfai_minor_decimal(c.amount, 'CAD'), 'pay_day', c.pay_day)) || (c.content - 'shares') , 'people', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('item', q.item_id, 'name', q.name, 'number', q.number)) ORDER BY q.n), '[]') FROM public.tfai_dividend_people(p_company) q));
  END IF;
  RETURN v || jsonb_build_object('plans', (SELECT coalesce(jsonb_agg(public.tfai_dividend_json(p_company, x, false) ORDER BY x.no DESC), '[]') FROM public.tfai_dividend_now(p_company) x),
    'others', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', e.content -> 'recipient', 'minor', e.content -> 'amount', 'declared_on', e.content -> 'declared', 'paid_on', e.content -> 'paid')) ORDER BY e.content ->> 'declared' DESC, e.id), '[]') FROM public.tfai_register_now(p_company, 'DIVIDEND') e
                WHERE NOT EXISTS (SELECT 1 FROM public.tfai_dividend_now(p_company) x CROSS JOIN LATERAL jsonb_array_elements(x.content -> 'shares') z WHERE z.value ->> 'item_id' = e.item_id::text)));
END $fn$;

-- ---- the draft of the resolution
-- It has the form of a letter. The words on solvency follow section 38(3) of the Business Corporations Act (Ontario); a CPA or a lawyer checks the whole text before it is signed, and the draft says so.
CREATE FUNCTION public.tfai_dividend_paper(p_company uuid, p_user bigint, d public.tfai_dividend_plan) RETURNS public.tfai_output LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_name text := (SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company); per public.tfai_fiscal_period := public.tfai_fiscal_period_at(p_company, (d.figures ->> 'day')::date); v_text text[]; v_marks text[]; v_day text := public.tfai_letter_day((d.figures ->> 'day')::date); v_spec jsonb;
BEGIN
  v_text := ARRAY['Resolution of the directors of ' || v_name, 'The directors resolve as follows:',
    '1. A dividend of ' || public.tfai_letter_money(d.amount_minor) || ' in total is declared on the shares of the class: ' || (d.content ->> 'class') || '. It is payable on ' || public.tfai_letter_day(d.pay_day) || ' to the shareholders named below, each in proportion to the number of their shares.',
    CASE d.content ->> 'designation' WHEN 'ELIGIBLE' THEN '2. The dividend is designated as an eligible dividend for the purposes of the Income Tax Act (Canada). The company gives each shareholder written notice of this.' ELSE '2. The dividend is not designated as an eligible dividend for the purposes of the Income Tax Act (Canada).' END,
    '3. There are no reasonable grounds for believing that the company is, or after the payment would be, unable to pay its liabilities as they become due, or that the realizable value of its assets would thereby be less than the total of its liabilities and its stated capital of all classes.',
    'Figures behind point 3, as of ' || v_day]
    || ARRAY(SELECT CASE z.value ->> 'key' WHEN 'EARNED' THEN 'Earnings that can be given out, after estimated income tax: ' WHEN 'SOLVENT' THEN 'Assets less debts and share capital: ' ELSE 'Cash that is free, after the payments of the next ' || (d.figures ->> 'months') || CASE d.figures ->> 'months' WHEN '1' THEN ' month: ' ELSE ' months: ' END END || public.tfai_letter_money((z.value ->> 'minor')::bigint) FROM jsonb_array_elements(d.figures -> 'tests') WITH ORDINALITY z (value, n) ORDER BY z.n)
    || CASE WHEN d.content ? 'value' THEN ARRAY['The value of the assets was entered by a person: ' || public.tfai_letter_money(round((d.content ->> 'value')::numeric * 100)::bigint)] ELSE '{}'::text[] END;
  v_marks := ARRAY(SELECT CASE WHEN z.n IN (1, 6) THEN 'H' ELSE '' END FROM unnest(v_text) WITH ORDINALITY z (t, n) ORDER BY z.n);
  v_spec := jsonb_build_object('layout', 'LETTER', 'draft', 'Draft. It has no effect before it is signed.', 'title', 'Dividend resolution draft', 'lines', jsonb_build_array(v_name), 'notes', '[]'::jsonb, 'head', jsonb_build_object('firm', 'Dividend resolution', 'company', v_name),
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Resolution', 'text', true, 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'marks', to_jsonb(v_marks), 'rows', (SELECT jsonb_agg(jsonb_build_array(z.t) ORDER BY z.n) FROM unnest(v_text) WITH ORDINALITY z (t, n))),
      jsonb_build_object('name', 'Shareholders', 'columns', '[{"title": "Shareholder", "type": "TEXT"}, {"title": "Number of shares", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "sum": true}]'::jsonb, 'rows', (SELECT jsonb_agg(jsonb_build_array(z.value -> 'name', coalesce(z.value ->> 'number', ''), z.value -> 'minor') ORDER BY z.n) FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n))),
      jsonb_build_object('name', 'Signature', 'text', true, 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'marks', '["", "", "", "", "", "H", ""]'::jsonb, 'rows', jsonb_build_array(jsonb_build_array(''), jsonb_build_array('Day of the resolution: ______________________________'), jsonb_build_array(''), jsonb_build_array('Name of the director: ______________________________     Signature: ______________________________'), jsonb_build_array(''), jsonb_build_array('Before it is signed'),
        jsonb_build_array('This draft was prepared by TaxFinanceAI from the books of the company. Have a CPA or a lawyer check it. The personal income tax of the shareholders is not part of it.')))),
    'trace', jsonb_build_array(jsonb_build_object('figure', 'Amount and shares', 'sources', 'Plan ' || d.no || ' of a dividend, version ' || d.version_no || '; register of shareholders', 'rule', 'The amount is divided by the number of shares; cents follow the order of the list, so that the parts add up to the amount.'),
      jsonb_build_object('figure', 'The three figures behind point 3', 'sources', 'The books of the company up to ' || (d.figures ->> 'day'), 'rule', 'The amount of a dividend is at most the lowest of them.')));
  RETURN public.tfai_output_order(p_company, p_user, 'DIVIDEND_RESOLUTION', public.tfai_fiscal_year_no(per), 'plan ' || d.no, v_spec, per.id);
END $fn$;

-- ---- the steps
-- writes the next version of a plan: p_more is what changes
CREATE FUNCTION public.tfai_dividend_next(p_company uuid, p_user bigint, d public.tfai_dividend_plan, p_more jsonb, p_reason text, p_act text) RETURNS public.tfai_dividend_plan LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE n public.tfai_dividend_plan;
BEGIN
  n := jsonb_populate_record(d, p_more);
  n.company_id := p_company; n.version_no := coalesce(d.version_no, 0) + 1; n.reason := nullif(btrim(p_reason), ''); n.set_by_id := p_user; n.set_at := public.tfai_clock();
  INSERT INTO public.tfai_dividend_plan SELECT n.*;
  PERFORM public.tfai_audit(p_company, p_user, p_act, 'dividend_plan:' || n.id, jsonb_build_object('number', public.tfai_dividend_number(n.no), 'version_no', n.version_no, 'state', n.state));
  RETURN n;
END $fn$;
-- A bank line was linked to a share of a declared dividend, or taken off again: the register of dividends gets the day of payment, from which the T5 slips of that calendar year are drafted.
CREATE FUNCTION public.tfai_dividend_paid(p_company uuid, p_user bigint, p_key text, p_day date, p_reason text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s record; e public.tfai_register_entry;
BEGIN
  SELECT x.* INTO s FROM public.tfai_dividend_shares(p_company, public.tfai_uuid(split_part(p_key, '|', 1))) x WHERE x.n = split_part(p_key, '|', 2)::int;
  SELECT r.* INTO e FROM public.tfai_register_now(p_company, 'DIVIDEND') r WHERE r.item_id = s.item_id;
  IF e.id IS NULL OR e.content ->> 'paid' IS NOT DISTINCT FROM p_day::text THEN RETURN; END IF;
  PERFORM public.tfai_bill_register(p_company, p_user, jsonb_build_array(jsonb_build_object('kind', 'DIVIDEND', 'item_id', e.item_id, 'values', jsonb_build_object('paid', coalesce(p_day::text, '')), 'reason', p_reason)));
END $fn$;
-- the signed resolution is entered: register, books, plan. The caller holds the locks and has checked everything. The entry names no paper of its own, because one signed resolution can declare two dividends; the plan holds the paper, and the entry leads to it
CREATE FUNCTION public.tfai_dividend_declare(p_company uuid, p_user bigint, d public.tfai_dividend_plan, p_declared date, p_pay date, p_source uuid, p_reason text) RETURNS public.tfai_dividend_plan LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_items uuid[]; v_entry bigint; v_count int := jsonb_array_length(d.content -> 'shares'); v_says text := public.tfai_dividend_number(d.no) || ' declared: ' || (d.content ->> 'class');
BEGIN
  PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[p_declared], p_reason, true);
  v_items := public.tfai_bill_register(p_company, p_user, (SELECT jsonb_agg(jsonb_build_object('kind', 'DIVIDEND', 'source_id', p_source, 'values', jsonb_build_object('declared', p_declared, 'recipient', z.value -> 'name', 'amount', public.tfai_minor_decimal((z.value ->> 'minor')::bigint, 'CAD'), 'shares', d.content -> 'class', 'designation', d.content -> 'designation',
      'note', public.tfai_dividend_number(d.no) || ', part ' || z.n || ' of ' || v_count)) ORDER BY z.n) FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n)));
  v_entry := public.tfai_act_book(p_company, p_user, 'DIVIDEND', d.id::text, 'JOURNAL', p_declared, v_says, jsonb_build_array(jsonb_build_object('account', 'DIVIDEND', 'debit_minor', d.amount_minor))
    || (SELECT jsonb_agg(jsonb_build_object('account', 'DIVIDEND_OWED', 'credit_minor', z.value -> 'minor', 'party', z.value -> 'name') ORDER BY z.n) FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n)), NULL, coalesce(p_reason, 'The signed resolution was entered.'));
  IF v_entry IS NULL THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  RETURN public.tfai_dividend_next(p_company, p_user, d, jsonb_build_object('state', 'DECLARED', 'declared_on', p_declared, 'pay_day', p_pay, 'source_id', p_source, 'entry_no', v_entry,
    'content', jsonb_set(d.content, '{shares}', (SELECT jsonb_agg(z.value || jsonb_build_object('item_id', v_items[z.n::int]) ORDER BY z.n) FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n)))), p_reason, 'DIVIDEND_DECLARED');
END $fn$;
-- PROPOSE: a plan for the holder to look at, also by an AI. ACCEPT: the holder accepts it, changed or not, and the draft of the resolution is written. DECLARE: the signed resolution is entered. CHECK: a person confirms that a bank line that does not name the person paid this share. WITHDRAW: the plan is given up; a declared dividend only while nothing of it is paid. PAPER: the draft is written again.
CREATE FUNCTION public.tfai_dividend_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_action text := coalesce(p ->> 'action', ''); v_id uuid := public.tfai_uuid(p ->> 'id'); v_new uuid := public.tfai_uuid(p ->> 'new_id'); g jsonb := coalesce(p -> 'values', '{}');
  d public.tfai_dividend_plan; n public.tfai_dividend_plan; c record; s record; f record; v jsonb; x jsonb; k text; v_reason text; v_faults jsonb := '[]'; v_text text; v_limits jsonb; v_grip bigint; v_in jsonb := '{}'; v_state text; v_same boolean := false;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_action <> ALL ('{PROPOSE,ACCEPT,DECLARE,CHECK,WITHDRAW,PAPER}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["PROPOSE", "ACCEPT", "DECLARE", "CHECK", "WITHDRAW", "PAPER"]}'); END IF;
  IF v_action <> 'PROPOSE' THEN PERFORM public.tfai_web_only(); END IF;
  FOREACH k IN ARRAY '{id,new_id}'::text[] LOOP IF p ? k AND public.tfai_uuid(p ->> k) IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', k)); END IF; END LOOP;
  IF jsonb_typeof(g) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR v_action = 'ACCEPT' AND public.tfai_holder(p_company) IS DISTINCT FROM p_user THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-output:' || p_company, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  v_reason := nullif(public.tfai_note_text(p, 'reason', 400, true), '');
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'))); END IF;

  IF v_id IS NULL AND (v_action NOT IN ('PROPOSE', 'ACCEPT') OR v_new IS NULL) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN v_action IN ('PROPOSE', 'ACCEPT') THEN 'new_id' ELSE 'id' END)); END IF;
  SELECT y.* INTO d FROM public.tfai_dividend_now(p_company) y WHERE y.id = coalesce(v_id, v_new);
  IF v_id IS NULL AND d.id IS NOT NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_dividend_json(p_company, d, true)); END IF;
  IF v_id IS NOT NULL THEN
    IF d.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF v_action = 'WITHDRAW' AND d.state = 'WITHDRAWN' OR v_action = 'DECLARE' AND d.state = 'DECLARED' AND (d.declared_on::text, d.source_id) IS NOT DISTINCT FROM (g ->> 'declared', public.tfai_uuid(g ->> 'source')) THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_dividend_json(p_company, d, true)); END IF;
    IF d.state <> ALL (CASE v_action WHEN 'PROPOSE' THEN '{OFFERED}'::text[] WHEN 'ACCEPT' THEN '{OFFERED,PROPOSED}' WHEN 'DECLARE' THEN '{PROPOSED}' WHEN 'PAPER' THEN '{PROPOSED}' WHEN 'CHECK' THEN '{DECLARED}' ELSE '{OFFERED,PROPOSED,DECLARED}' END) THEN PERFORM public.tfai_refuse('E-DIVIDEND-STATE', jsonb_build_object('number', d.no::text, 'state', d.state)); END IF;
    IF v_action <> 'PAPER' AND public.tfai_int_field(p, 'version_no', 1, 1000000) IS DISTINCT FROM d.version_no THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', d.version_no)); END IF;
  END IF;

  IF v_action IN ('PROPOSE', 'ACCEPT') THEN
    v_text := public.tfai_sale_day_fault(p_company, public.tfai_today(), public.tfai_today());
    IF v_text IS NOT NULL THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('amount', 'F-514', v_text))); END IF;
    SELECT * INTO c FROM public.tfai_dividend_read(p_company, g, CASE WHEN d.id IS NOT NULL THEN d.content - 'sure' || jsonb_build_object('amount', public.tfai_minor_decimal(d.amount_minor, 'CAD'), 'pay_day', d.pay_day) END, v_action = 'ACCEPT');
    IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
    v_state := CASE v_action WHEN 'ACCEPT' THEN 'PROPOSED' ELSE 'OFFERED' END;
    v_same := d.id IS NOT NULL AND (d.state, d.content, d.amount_minor, d.pay_day, d.figures) IS NOT DISTINCT FROM (v_state, c.content, c.amount, c.pay_day, c.figures - 'items');
    IF v_same THEN n := d;
    ELSE
      n := public.tfai_dividend_next(p_company, p_user, d, jsonb_build_object('id', coalesce(d.id, v_new), 'no', coalesce(d.no, (SELECT coalesce(max(y.no), 0) + 1 FROM public.tfai_dividend_plan y WHERE y.company_id = p_company)), 'state', v_state, 'content', c.content, 'figures', c.figures - 'items', 'amount_minor', c.amount, 'pay_day', c.pay_day),
        v_reason, CASE v_action WHEN 'ACCEPT' THEN 'DIVIDEND_ACCEPTED' ELSE 'DIVIDEND_OFFERED' END);
    END IF;
    IF v_action = 'ACCEPT' THEN PERFORM public.tfai_dividend_paper(p_company, p_user, n); END IF;

  ELSIF v_action = 'DECLARE' THEN
    SELECT z INTO k FROM jsonb_object_keys(g) z WHERE z <> ALL ('{declared,source,pay_day,anyway}'::text[]) LIMIT 1;
    IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', '["declared", "source", "pay_day", "anyway"]'::jsonb)); END IF;
    FOR f IN SELECT * FROM (VALUES (1, 'declared', 'DATE', 'F-526'), (2, 'pay_day', 'DATE', 'F-524'), (3, 'anyway', 'YESNO', 'F-526')) z (n, field, spec, rule) ORDER BY z.n LOOP
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, f.field, f.spec, f.rule, g -> f.field) z;
      v_faults := v_faults || x; IF v IS NOT NULL THEN v_in := v_in || jsonb_build_object(f.field, v); END IF;
      IF f.field = 'declared' AND v IS NULL AND x = '[]'::jsonb THEN v_faults := v_faults || public.tfai_trade_fault('declared', 'F-526', 'Enter the day of the signed resolution.'); END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.tfai_register_documents(p_company)) z WHERE z.value ->> 'source_id' = public.tfai_uuid(g ->> 'source')::text) THEN v_faults := v_faults || public.tfai_trade_fault('source', 'F-526', 'Choose the file with the signed resolution.'); END IF;
    IF v_in ? 'declared' THEN
      IF (v_in ->> 'declared')::date > public.tfai_today() THEN v_faults := v_faults || public.tfai_trade_fault('declared', 'F-526', 'The day of the resolution cannot lie in the future.');
      ELSE
        v_text := public.tfai_sale_day_fault(p_company, (v_in ->> 'declared')::date, public.tfai_today());
        IF v_text IS NOT NULL THEN v_faults := v_faults || public.tfai_trade_fault('declared', 'F-526', v_text);
        ELSE
          IF coalesce((v_in ->> 'pay_day')::date, d.pay_day) < (v_in ->> 'declared')::date THEN v_faults := v_faults || public.tfai_trade_fault('pay_day', 'F-524', 'The day of payment cannot lie before the day of the resolution.'); END IF;
          v_limits := public.tfai_dividend_limits(p_company, (v_in ->> 'declared')::date, (d.content ->> 'months')::int, round((d.content ->> 'value')::numeric * 100)::bigint, 0);
          v_text := CASE WHEN (v_limits ->> 'possible')::bigint < d.amount_minor THEN 'On this day only ' || public.tfai_sale_money((v_limits ->> 'possible')::numeric, 'CAD') || ' was possible.' ELSE '' END;
          -- another eligible dividend may have been declared since this plan was accepted
          IF d.content ->> 'designation' = 'ELIGIBLE' THEN v_grip := greatest(coalesce(public.tfai_dividend_grip(p_company, (v_in ->> 'declared')::date), 0), 0); END IF;
          IF v_grip < d.amount_minor THEN v_text := v_text || CASE WHEN v_text <> '' THEN ' ' ELSE '' END || 'The general rate income pool (GRIP) covers only ' || public.tfai_sale_money(v_grip, 'CAD') || ' of this eligible dividend.'; END IF;
          IF v_text <> '' AND v_in ->> 'anyway' IS DISTINCT FROM 'YES' THEN v_faults := v_faults || public.tfai_trade_fault('anyway', 'F-526', v_text || ' Talk to the CPA, or confirm that the resolution is entered as it was signed.'); END IF;
        END IF;
      END IF;
      v_faults := v_faults || public.tfai_booking_year(p_company, p_user, ARRAY[(v_in ->> 'declared')::date], v_reason, false);
    END IF;
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
    n := public.tfai_dividend_declare(p_company, p_user, d, (v_in ->> 'declared')::date, coalesce((v_in ->> 'pay_day')::date, d.pay_day), public.tfai_uuid(g ->> 'source'), v_reason);

  ELSIF v_action = 'CHECK' THEN
    SELECT y.* INTO s FROM public.tfai_dividend_shares(p_company, d.id) y WHERE y.n = public.tfai_int_field(p, 'n', 1, 99);
    IF s.plan_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "n"}'); END IF;
    IF s.line_id IS NULL THEN PERFORM public.tfai_refuse('E-DIVIDEND-STATE', jsonb_build_object('number', d.no::text, 'state', 'DECLARED', 'name', s.name)); END IF;
    IF s.agrees THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_dividend_json(p_company, d, true)); END IF;
    n := public.tfai_dividend_next(p_company, p_user, d, jsonb_build_object('content', jsonb_set(d.content, ARRAY['shares', (s.n - 1)::text, 'checked'], jsonb_build_object('line', s.line_id, 'by', p_user, 'at', public.tfai_clock()))), v_reason, 'DIVIDEND_CHECKED');

  ELSIF v_action = 'WITHDRAW' THEN
    IF d.state = 'DECLARED' THEN
      SELECT y.* INTO s FROM public.tfai_dividend_shares(p_company, d.id) y WHERE y.booking_id IS NOT NULL ORDER BY y.n LIMIT 1;
      IF s.plan_id IS NOT NULL THEN PERFORM public.tfai_refuse('E-DIVIDEND-PAID', jsonb_build_object('number', d.no::text, 'name', s.name)); END IF;
      PERFORM public.tfai_booking_open(p_company, ARRAY[d.declared_on]);
    END IF;
    IF v_reason IS NULL AND d.state <> 'OFFERED' THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'))); END IF;
    v_reason := coalesce(v_reason, 'The plan was not taken.');
    IF d.state = 'DECLARED' THEN
      PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[d.declared_on], v_reason, true);
      PERFORM public.tfai_bill_register(p_company, p_user, (SELECT jsonb_agg(jsonb_build_object('kind', 'DIVIDEND', 'item_id', z.value -> 'item_id', 'withdraw', true, 'reason', v_reason) ORDER BY z.n) FROM jsonb_array_elements(d.content -> 'shares') WITH ORDINALITY z (value, n)));
      PERFORM public.tfai_act_book(p_company, p_user, 'DIVIDEND', d.id::text, 'JOURNAL', d.declared_on, NULL, NULL, NULL, v_reason);
    END IF;
    n := public.tfai_dividend_next(p_company, p_user, d, '{"state": "WITHDRAWN", "declared_on": null, "source_id": null, "entry_no": null}', v_reason, 'DIVIDEND_WITHDRAWN');

  ELSE n := d; PERFORM public.tfai_dividend_paper(p_company, p_user, d); END IF;
  RETURN jsonb_build_object('outcome', CASE WHEN v_same THEN 'UNCHANGED' ELSE 'RECORDED' END, 'action', v_action, 'record', public.tfai_dividend_json(p_company, n, true));
END $fn$;
-- what the page "Overview" says about dividends: a share whose day of payment has come, a payment that nobody checked, and a plan that waits for the holder
CREATE FUNCTION public.tfai_dividend_waits(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('what', q.what, 'id', q.id, 'no', q.no, 'name', q.name, 'minor', q.minor, 'day', q.day)) ORDER BY q.day, q.no, q.n), '[]')
    FROM (SELECT CASE WHEN s.line_id IS NULL THEN 'PAYABLE' ELSE 'CHECK' END AS what, s.plan_id AS id, s.no, s.n, s.name, s.minor, s.pay_day AS day FROM public.tfai_dividend_shares(p_company) s WHERE s.pay_day <= public.tfai_today() AND s.line_id IS NULL OR s.line_id IS NOT NULL AND NOT coalesce(s.agrees, false)
          UNION ALL SELECT 'OFFERED', d.id, d.no, 0, NULL, d.amount_minor, d.pay_day FROM public.tfai_dividend_now(p_company) d WHERE d.state = 'OFFERED' ORDER BY 7, 3, 4 LIMIT 20) q
$fn$;

CREATE FUNCTION public.tfai_tool_dividend_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_dividend_get_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_dividend_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_dividend_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_output_kinds()', $a$    ('BOOK_GL_DETAIL', '', 'Account transactions', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', '')$a$, $a$    ('BOOK_GL_DETAIL', '', 'Account transactions', '50-Corp-Reports/YYYY', '{PDF,CSV}', 'EVENT', ''),
    ('DIVIDEND_RESOLUTION', '', 'Dividend resolution draft', '50-Corp-Reports/YYYY', '{PDF}', 'EVENT', '')$a$],
    ['public.tfai_call_entry_app(jsonb,text,text)', $a$'book_report_make'$a$, $a$'book_report_make', 'dividend_get', 'dividend_do'$a$],
    ['public.tfai_home_waits(uuid)', $a$    'lines_clarify', $a$, $a$    'dividends', public.tfai_dividend_waits(p_company),
    'lines_clarify', $a$],
    -- a share of a dividend that a person takes in the list changes the register, so its lock comes first, as for every other step that can reach it
    ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- nobody$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- nobody$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END $do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(dividend_(people|read|number|stage|json|get_do|paper|next|paid|declare|do|waits)|tool_dividend_(get|do))$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(dividend_(get_)?do|tool_dividend_(get|do))\(' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP; END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, while_suspended, description) VALUES
  ('dividend_get', 'tfai_tool_dividend_get', true, 'DENY_DIVIDEND_GET', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{id,months,value}', '{"months": {"type": "integer"}}', 'READ', 'ANY', false,
   'Dividends of a company that keeps its books here. Without id: the amount that is possible today, which is the lowest of three limits (earnings, assets less debts and share capital, free cash of the next months), each with its parts; the form of a plan; all dividends with their stage. months, 1 to 12, is how far ahead the free cash looks; value is a lower value of the assets. With id: one dividend with its shares, its draft and its history.'),
  ('dividend_do', 'tfai_tool_dividend_do', true, 'DENY_DIVIDEND_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,id,version_no,new_id,values,n,reason}', '{"version_no": {"type": "integer"}, "n": {"type": "integer"}, "values": {"type": "object"}}', 'NO', 'ANY', false,
   'One step of a dividend. PROPOSE makes a plan (new_id, a new UUID) for the holder of the company to look at; values: amount, class, designation ELIGIBLE or NOT_ELIGIBLE, pay_day, months, value, shares with item and number; what is left out is filled in. It changes neither register nor books. Only a person on the website can ACCEPT a plan, DECLARE the dividend with the signed resolution, CHECK a bank line or WITHDRAW it. The system itself never gives money out.');
