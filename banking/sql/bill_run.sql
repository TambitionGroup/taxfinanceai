-- Step 7, block 7.4 (TFAI-DEC-NEXT-007, R-262): the bills of suppliers and the invoices that came as files in the own ledger.
-- A bill is booked from the invoice that a person accepted; one whose paper will follow is entered by hand and joined with it later. Invoice, bill, entry and register are one step.
-- Everything is worked out once, by tfai_bill_plan. It is written for a bill of a supplier; a credit note, and an invoice of a customer, has the same lines with debit and credit exchanged.
-- Locks: a new supplier or asset takes the lock of the records and of the registers, so tfai_bill_locks stands before the lock of the invoice check; the lock of the ledger is the last one.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_bill_locks(p_company uuid) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF NOT public.tfai_sale_own_books(p_company) THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-register:' || p_company, 0));
END $fn$;

-- the invoice behind a file as the invoice check sees it, from the reading that counts; NULL when there is none
CREATE FUNCTION public.tfai_bill_doc(p_company uuid, p_source uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_record uuid := (public.tfai_invoice_reading(p_company, p_source)).id; v_side text; v_day date; v jsonb;
BEGIN
  SELECT q.side, q.day INTO v_side, v_day FROM (SELECT 'EXPENSE' AS side, x.issue_date AS day, x.seq FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.source_id = p_source AND x.record_id = v_record
    UNION ALL SELECT 'INCOME', x.issue_date, x.seq FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.source_id = p_source AND x.record_id = v_record AND x.made_id IS NULL) q ORDER BY q.seq DESC LIMIT 1;
  IF v_side IS NULL THEN RETURN NULL; END IF;
  SELECT d INTO v FROM public.tfai_invoice_documents(p_company, v_side, v_day, v_day) d WHERE d ->> 'source_id' = p_source::text;
  RETURN v || jsonb_build_object('side', v_side);
END $fn$;
CREATE FUNCTION public.tfai_bill_of(p_company uuid, p_source uuid) RETURNS SETOF public.tfai_bill LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x.* FROM public.tfai_bill_now(p_company) x WHERE x.source_id = p_source ORDER BY x.state = 'POSTED' DESC, x.no DESC LIMIT 1
$fn$;
-- An account for things that are used for years asks for the class and the first day of use. The class is a proposal; the CPA decides it. Land (1600) has none.
CREATE FUNCTION public.tfai_bill_asks(a public.tfai_chart_account) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN a.grp = 'ASSET' AND a.special IS NULL AND (a.gifi_code BETWEEN '1600' AND '1922' OR a.gifi_code BETWEEN '2010' AND '2078') AND a.name !~* '(depreciation|amorti[sz]ation|accumulated)'
    THEN jsonb_strip_nulls(jsonb_build_object('category', coalesce(q.category, 'OTHER'), 'class', q.class, 'needs_class', a.gifi_code <> '1600')) END
    FROM (SELECT 1) o LEFT JOIN (VALUES ('1774', 'COMPUTER', '50'), ('1787', 'FURNITURE', '8'), ('1740', 'EQUIPMENT', '8'), ('1742', 'VEHICLE', '10'), ('1918', 'LEASEHOLD', '13')) q (code, category, class) ON q.code = a.gifi_code
$fn$;
CREATE FUNCTION public.tfai_bill_money(p_minor numeric, p_currency text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_sale_money(p_minor, p_currency) $fn$;

-- ---- the lines of a bill
-- Amounts stand before the GST/HST; one line may leave its amount open and takes the rest. p_want is what the lines add up to; NULL while it is not known. p_auto: the program made the line, so an account of the program is allowed.
CREATE FUNCTION public.tfai_bill_lines(p_company uuid, p_side text, p_lines jsonb, p_currency text, p_want numeric, p_auto boolean, OUT lines jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l jsonb; o jsonb; v jsonb; x jsonb; f record; a public.tfai_chart_account; n int := 0; b text; t text; q numeric; v_dec int; v_sum numeric := 0; v_rest int;
BEGIN
  lines := '[]'; faults := '[]';
  SELECT c.exponent INTO v_dec FROM public.tfai_currency c WHERE c.code = p_currency;
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' THEN faults := public.tfai_trade_fault('lines', 'F-519', 'A list is expected.'); RETURN; END IF;
  IF jsonb_array_length(p_lines) = 0 THEN faults := public.tfai_trade_fault('lines', 'F-519', 'Add at least one line.'); RETURN; END IF;
  IF jsonb_array_length(p_lines) > 200 THEN faults := public.tfai_trade_fault('lines', 'F-519', 'At most 200 lines.'); RETURN; END IF;
  FOR l IN SELECT z.value FROM jsonb_array_elements(p_lines) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    n := n + 1; b := 'lines_' || n || '_'; o := '{}'; a := NULL;
    IF jsonb_typeof(l) <> 'object' THEN faults := faults || public.tfai_trade_fault(b || 'account', 'F-519', 'A list is expected.'); CONTINUE; END IF;
    IF p_auto AND l ->> 'account' IN ('CLARIFY', 'SALES') THEN o := jsonb_build_object('account', l -> 'account');
    ELSE
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, b || 'account', CASE p_side WHEN 'EXPENSE' THEN 'ACCOUNT:EXPENSE,ASSET' ELSE 'ACCOUNT:INCOME,LIABILITY' END, 'F-519', l -> 'account') z;
      IF p_side = 'INCOME' THEN x := replace(x::text, 'Choose a cost or asset account of the list.', 'Choose an income or liability account of the list.')::jsonb; END IF;
      IF v IS NULL AND x = '[]'::jsonb THEN x := public.tfai_trade_fault(b || 'account', 'F-519', 'Choose an account.'); END IF;
      faults := faults || x;
      IF v IS NOT NULL THEN o := jsonb_build_object('account', v); SELECT * INTO a FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(v #>> '{}'); END IF;
    END IF;
    FOR f IN SELECT * FROM (VALUES (1, 'hst', 'YESNO', 'F-519'), (2, 'tag', 'LINE:60', 'F-506'), (3, 'note', 'NOTE:300', 'F-519'), (4, 'from', 'DATE', 'F-520'), (5, 'to', 'DATE', 'F-520'), (6, 'category', 'CHOICE:COMPUTER,EQUIPMENT,FURNITURE,VEHICLE,SOFTWARE,LEASEHOLD,OTHER', 'F-520'), (7, 'class', 'LINE:6', 'F-520'), (8, 'in_service', 'DATE', 'F-520'), (9, 'name', 'LINE:120', 'F-520')) z (k, field, spec, rule) ORDER BY z.k LOOP
      CONTINUE WHEN NOT l ? f.field;
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, b || f.field, f.spec, f.rule, l -> f.field) z;
      faults := faults || x;
      IF v IS NOT NULL AND v #>> '{}' <> '' THEN o := o || jsonb_build_object(f.field, v); END IF;
    END LOOP;
    t := public.tfai_clean_line(l ->> 'amount');
    IF coalesce(t, '') = '' THEN
      IF v_rest IS NOT NULL THEN faults := faults || public.tfai_trade_fault(b || 'amount', 'F-519', 'Enter the amount. Only one line can take the rest.'); ELSE v_rest := n; END IF;
    ELSE
      q := public.tfai_sale_number(regexp_replace(t, '^[-−] ?', ''), v_dec);
      IF q IS NULL THEN faults := faults || public.tfai_trade_fault(b || 'amount', 'F-519', CASE v_dec WHEN 0 THEN 'Enter an amount without decimals, for example 120.' ELSE 'Enter an amount, for example 120.00.' END);
      ELSE
        q := CASE WHEN t ~ '^[-−]' THEN -q ELSE q END * 10::numeric ^ v_dec; v_sum := v_sum + round(q);
        o := o || jsonb_build_object('amount', public.tfai_minor_decimal(round(q)::bigint, p_currency));
      END IF;
    END IF;
    -- a cost for several months, and a thing that is used for years
    IF o ? 'from' <> o ? 'to' AND NOT faults::text LIKE '%"' || b || 'from"%' AND NOT faults::text LIKE '%"' || b || 'to"%' THEN faults := faults || public.tfai_trade_fault(b || CASE WHEN o ? 'from' THEN 'to' ELSE 'from' END, 'F-520', 'Enter the first and the last day.');
    ELSIF o ? 'from' AND o ? 'to' THEN
      IF o ->> 'to' < o ->> 'from' THEN faults := faults || public.tfai_trade_fault(b || 'to', 'F-520', 'The last day is before the first day.');
      ELSIF (o ->> 'to')::date > (o ->> 'from')::date + 3660 THEN faults := faults || public.tfai_trade_fault(b || 'to', 'F-520', 'At most ten years.');
      ELSIF a.id IS NOT NULL AND a.grp NOT IN ('EXPENSE', 'INCOME') THEN faults := faults || public.tfai_trade_fault(b || 'from', 'F-520', CASE p_side WHEN 'EXPENSE' THEN 'Only a cost can be spread over months.' ELSE 'Only income can be spread over months.' END);
      ELSIF o ->> 'amount' ~ '^-' THEN faults := faults || public.tfai_trade_fault(b || 'from', 'F-520', 'Only an amount above 0.00 can be spread over months.'); END IF;
    END IF;
    IF o ? 'class' AND o ->> 'class' !~ '^[0-9]{1,2}(\.[0-9])?$' THEN faults := faults || public.tfai_trade_fault(b || 'class', 'F-520', 'Enter the class as a number, for example 50 or 14.1.'); END IF;
    IF a.id IS NULL OR p_side <> 'EXPENSE' OR public.tfai_bill_asks(a) IS NULL THEN o := o - '{category,class,in_service,name}'::text[]; END IF;
    lines := lines || jsonb_build_array(o);
  END LOOP;
  IF p_want IS NULL OR faults::text ~ '"lines_[0-9]+_amount"' THEN RETURN; END IF;
  IF v_rest IS NOT NULL THEN
    IF p_want - v_sum = 0 AND n > 1 THEN faults := faults || public.tfai_trade_fault('lines_' || v_rest || '_amount', 'F-519', 'Nothing is left for this line.');
    ELSIF p_want - v_sum < 0 THEN faults := faults || public.tfai_trade_fault('lines_' || v_rest || '_amount', 'F-519', 'The other lines are ' || public.tfai_bill_money(v_sum - p_want, p_currency) || ' above the bill.');
    ELSE lines := jsonb_set(lines, ARRAY[(v_rest - 1)::text, 'amount'], to_jsonb(public.tfai_minor_decimal((p_want - v_sum)::bigint, p_currency))); END IF;
  ELSIF v_sum <> p_want THEN
    faults := faults || public.tfai_trade_fault('lines', 'F-519', 'The lines add up to ' || public.tfai_bill_money(v_sum, p_currency) || ', the bill without GST/HST is ' || public.tfai_bill_money(p_want, p_currency) || '. The difference is ' || public.tfai_bill_money(abs(p_want - v_sum), p_currency) || '.');
  END IF;
END $fn$;

-- ---- the whole calculation
-- p_doc: the accepted invoice; NULL for a bill entered by hand. p_given: what a person says (the fields of a bill by hand, lines, payer, asset, from). p_old: the version that is replaced. It stores nothing.
-- state BOOK: ready. WAIT: something is missing, why = YEAR, RATE or ASSET (asks names the lines). OUT: it does not belong in the ledger. FAULT: a field is wrong.
CREATE FUNCTION public.tfai_bill_plan(p_company uuid, p_side text, p_doc jsonb, p_given jsonb, p_old public.tfai_bill, OUT state text, OUT why text, OUT head jsonb, OUT content jsonb, OUT figures jsonb, OUT entry jsonb, OUT asks jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f record; r record; a public.tfai_chart_account; v jsonb; x jsonb; l jsonb; t text; n int; v_today date := public.tfai_today(); v_out boolean := p_side = 'EXPENSE'; v_who text := public.tfai_settle_who(p_side);
  v_day date; v_due date; v_cur text; v_dec int; v_total numeric; v_tax numeric := 0; v_other numeric := 0; v_kind text := 'BILL'; v_party uuid; v_name text; v_says text; v_number text; v_key text; v_usual text; v_record jsonb; v_rate jsonb; v_old_rate boolean;
  v_share numeric := 100; v_claim numeric := 1; v_waits boolean := false; v_payer jsonb; v_set boolean := false; v_hand jsonb := '{}'; v_lines jsonb; v_auto boolean; v_account text; v_link record; v_more jsonb; v_dr text; v_cr text; v_own_rate jsonb;
  v_value numeric; v_tax_cad numeric; v_other_cad numeric; v_hst numeric; v_mine numeric; v_part numeric; v_cost numeric; v_marked numeric; v_weights numeric[] := '{}'; v_cads numeric[]; v_entry jsonb := '[]'; v_links jsonb := '[]'; v_linked numeric := 0; v_pay text;
BEGIN
  faults := '[]'; content := '{}'; figures := '{}'; head := '{}'; asks := '[]'; state := 'BOOK'; p_given := coalesce(p_given, '{}');

  -- 1. what the paper or the person says
  IF p_doc IS NULL THEN
    FOR f IN SELECT * FROM (VALUES (1, 'supplier', 'CUSTOMER', 'F-500', 'Choose a supplier.'), (2, 'number', 'LINE:120', 'F-500', NULL), (3, 'day', 'DATE', 'F-500', 'Enter the day of the bill.'), (4, 'due', 'DATE', 'F-500', NULL), (5, 'amount', 'AMOUNT', 'F-500', 'Enter the amount of the bill.'),
        (6, 'currency', 'CUR', 'F-500', NULL), (7, 'tax', 'AMOUNT', 'F-500', NULL), (8, 'note', 'NOTE:400', 'F-500', NULL)) z (k, field, spec, rule, says) ORDER BY z.k LOOP
      IF p_given ? f.field THEN SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, f.field, f.spec, f.rule, p_given -> f.field) z; faults := faults || replace(x::text, 'Choose a customer.', 'Choose a supplier.')::jsonb;
      ELSE v := p_old.content -> f.field; x := '[]'; END IF;
      IF v IS NOT NULL AND v #>> '{}' <> '' THEN v_hand := v_hand || jsonb_build_object(f.field, v);
      ELSIF f.says IS NOT NULL AND x = '[]'::jsonb THEN faults := faults || public.tfai_trade_fault(f.field, f.rule, f.says); END IF;
    END LOOP;
    v_party := public.tfai_uuid(v_hand ->> 'supplier');
    SELECT z.name, z.content INTO v_name, v_record FROM public.tfai_trade_now(p_company, v_who) z WHERE z.id = v_party;
    IF v_party IS NOT NULL AND v_name IS NULL THEN faults := faults || public.tfai_trade_fault('supplier', 'F-500', 'Choose a supplier.'); v_party := NULL; END IF;
    v_cur := coalesce(v_hand ->> 'currency', v_record ->> 'currency', 'CAD'); v_hand := v_hand || jsonb_build_object('currency', v_cur);
    SELECT c.exponent INTO v_dec FROM public.tfai_currency c WHERE c.code = v_cur;
    v_number := v_hand ->> 'number'; v_day := (v_hand ->> 'day')::date; v_due := (v_hand ->> 'due')::date;
    IF v_day IS NOT NULL THEN
      t := public.tfai_sale_day_fault(p_company, v_day, v_today);
      IF t IS NOT NULL THEN faults := faults || public.tfai_trade_fault('day', 'F-500', t); END IF;
      IF v_due < v_day THEN faults := faults || public.tfai_trade_fault('due', 'F-500', 'The due date is before the day of the bill.');
      ELSIF v_due > v_day + 3660 THEN faults := faults || public.tfai_trade_fault('due', 'F-500', 'The due date is at most ten years later.'); END IF;
      v_due := coalesce(v_due, v_day + (v_record ->> 'terms')::int);
    END IF;
    FOR f IN SELECT * FROM (VALUES ('amount'), ('tax')) z (field) LOOP
      CONTINUE WHEN NOT v_hand ? f.field;
      v_value := (v_hand ->> f.field)::numeric * 10::numeric ^ v_dec;
      IF v_value <> trunc(v_value) THEN faults := faults || public.tfai_trade_fault(f.field, 'F-500', 'An amount in ' || v_cur || ' has at most ' || v_dec || ' decimals.');
      ELSIF f.field = 'amount' AND v_value <= 0 THEN faults := faults || public.tfai_trade_fault('amount', 'F-500', 'Enter the amount of the bill.');
      ELSE v_hand := v_hand || jsonb_build_object(f.field, public.tfai_minor_decimal(v_value::bigint, v_cur)); IF f.field = 'amount' THEN v_total := round(v_value); ELSE v_tax := round(v_value); END IF; END IF;
    END LOOP;
    IF v_tax = 0 THEN v_hand := v_hand - 'tax'; ELSIF v_tax >= v_total THEN faults := faults || public.tfai_trade_fault('tax', 'F-500', 'The GST/HST is part of the amount and below it.'); END IF;
    IF v_party IS NOT NULL AND v_number IS NOT NULL THEN
      SELECT public.tfai_bill_number(z.no, NULL) INTO t FROM public.tfai_bill_now(p_company) z WHERE z.side = p_side AND z.state = 'POSTED' AND z.kind = 'BILL' AND z.party_id = v_party AND z.id IS DISTINCT FROM p_old.id AND regexp_replace(upper(z.number), '[^0-9A-Z]', '', 'g') = regexp_replace(upper(v_number), '[^0-9A-Z]', '', 'g') LIMIT 1;
      IF FOUND THEN faults := faults || public.tfai_trade_fault('number', 'F-500', 'This supplier has a bill with this number already: ' || t || '.'); END IF;
    END IF;
    -- the GST/HST of a bill without its paper stands on the account and is claimed only when the paper is there
    SELECT z.registered AND (z.since IS NULL OR v_day >= z.since) INTO v_waits FROM public.tfai_gst_registration(p_company) z;
    v_waits := v_tax > 0 AND coalesce(v_waits, false) AND coalesce((public.tfai_gst_method_on(p_company, v_day)).method, 'REGULAR') = 'REGULAR';
    v_claim := CASE WHEN v_waits THEN 1 ELSE 0 END;
    content := v_hand;
  ELSE
    v_day := (p_doc ->> 'issue')::date; v_cur := p_doc ->> 'cur'; v_total := (p_doc ->> 'total')::numeric; v_kind := CASE WHEN v_total < 0 THEN 'CREDIT' ELSE 'BILL' END;
    IF p_doc ->> 'review' IS DISTINCT FROM 'ACCEPTED' THEN state := 'OUT'; why := 'REVIEW'; RETURN; END IF;
    IF coalesce((p_doc ->> 'dup')::boolean, false) THEN state := 'OUT'; why := 'DOUBLE'; RETURN; END IF;
    IF coalesce((p_doc ->> 'no_entry')::boolean, false) OR v_total = 0 THEN state := 'OUT'; why := 'NOTHING'; RETURN; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE v_day BETWEEN y.start_date AND y.end_date) THEN state := 'OUT'; why := 'BOOKS'; RETURN; END IF;
    v_tax := greatest(0, sign(v_total) * coalesce((p_doc ->> 'tax')::numeric, 0)); v_other := CASE WHEN v_out THEN 0 ELSE greatest(0, sign(v_total) * coalesce((p_doc ->> 'other_tax')::numeric, 0)) END; v_total := abs(v_total);
    v_number := left(p_doc ->> 'number', 120); v_name := p_doc ->> 'party'; v_key := p_doc ->> 'pkey'; v_due := (p_doc ->> 'due')::date;
    -- the supplier: the record of this name; a record that was renamed is known from its last bill; a bill that is joined keeps its own
    IF p_old.id IS NOT NULL AND (p_old.source_id IS NULL OR p_old.content ->> 'key' = v_key) THEN v_party := p_old.party_id;
    ELSE
      SELECT z.id INTO v_party FROM public.tfai_trade_now(p_company, v_who) z WHERE z.name_key = v_key ORDER BY z.state = 'ACTIVE' DESC, z.no LIMIT 1;
      IF v_party IS NULL THEN SELECT z.party_id INTO v_party FROM public.tfai_bill_now(p_company) z WHERE z.side = p_side AND z.content ->> 'key' = v_key ORDER BY z.no DESC LIMIT 1; END IF;
    END IF;
    IF v_party IS NOT NULL THEN SELECT z.name, z.content INTO v_name, v_record FROM public.tfai_trade_now(p_company, v_who) z WHERE z.id = v_party; END IF;
    v_due := coalesce(v_due, v_day + (v_record ->> 'terms')::int);
    v_share := CASE WHEN v_out THEN coalesce((p_doc ->> 'share')::numeric, 100) ELSE 100 END;
    v_claim := CASE WHEN NOT v_out THEN 1 WHEN p_doc ->> 'cost_kind' = 'ASSET' OR coalesce((public.tfai_gst_method_on(p_company, v_day)).method, 'REGULAR') = 'REGULAR' THEN coalesce((p_doc ->> 'itc_share')::numeric, 0) ELSE 0 END;
    content := jsonb_strip_nulls(jsonb_build_object('key', v_key));
    IF p_old.id IS NOT NULL AND p_old.source_id IS NULL THEN content := content || jsonb_build_object('hand', p_old.content); ELSIF p_old.content ? 'hand' THEN content := content || jsonb_build_object('hand', p_old.content -> 'hand'); END IF;
    IF p_given ? 'note' THEN SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, 'note', 'NOTE:400', 'F-519', p_given -> 'note') z; faults := faults || x; ELSE v := p_old.content -> 'note'; END IF;
    IF v IS NOT NULL AND v #>> '{}' <> '' THEN content := content || jsonb_build_object('note', v); END IF;
  END IF;

  -- 2. who paid it when it was not the company
  v_payer := CASE WHEN p_doc ? 'person' THEN jsonb_strip_nulls(jsonb_build_object('what', 'PERSON', 'person', p_doc #> '{person,person}', 'name', p_doc #> '{person,name}')) WHEN p_doc ? 'cash' THEN '{"what": "CASH"}'::jsonb
    WHEN coalesce((p_doc ->> 'owner_paid')::boolean, false) OR coalesce((p_doc ->> 'owner_pays')::boolean, false) THEN '{"what": "PERSON", "person": "OWNER", "name": "The owner"}'::jsonb END;
  IF p_given ? 'payer' THEN
    IF p_given #>> '{payer,what}' = 'PERSON' THEN
      SELECT z.value INTO x FROM jsonb_array_elements(public.tfai_press_persons(p_company)) z WHERE z.value ->> 'key' = p_given #>> '{payer,person}';
      IF x IS NULL THEN faults := faults || public.tfai_trade_fault('payer', 'F-519', 'Choose the person who paid.'); ELSE v := jsonb_build_object('what', 'PERSON', 'person', x -> 'key', 'name', x -> 'name'); END IF;
    ELSIF p_given #>> '{payer,what}' = 'CASH' THEN v := '{"what": "CASH"}';
    ELSIF p_given #>> '{payer,what}' = 'OPEN' THEN v := NULL;
    ELSE faults := faults || public.tfai_trade_fault('payer', 'F-519', 'Choose who paid.'); v := NULL; END IF;
    v_set := v ->> 'what' IS DISTINCT FROM v_payer ->> 'what' OR v ->> 'person' IS DISTINCT FROM v_payer ->> 'person'; v_payer := v;
  ELSIF p_old.content ? 'payer_set' THEN v_payer := p_old.content -> 'payer'; v_set := true; END IF;
  content := content || jsonb_strip_nulls(jsonb_build_object('payer', v_payer, 'payer_set', CASE WHEN v_set THEN 'PERSON' END));
  v_pay := v_payer ->> 'what';
  IF v_share = 0 AND v_pay = 'PERSON' THEN state := 'OUT'; why := 'PERSONAL'; RETURN; END IF;

  -- 3. the lines: those of the person, those that stood there while they still fit, or one line on the account of the review
  v_auto := NOT p_given ? 'lines' OR coalesce(p_given ->> 'auto', '') = 'true'; v_lines := NULL;
  IF NOT v_auto THEN
    SELECT z.lines, z.faults INTO v_lines, x FROM public.tfai_bill_lines(p_company, p_side, p_given -> 'lines', v_cur, v_total - v_tax - v_other, false) z; faults := faults || x;
  ELSIF p_old.content ->> 'lines_by' = 'PERSON' AND NOT p_given ?| '{account,lines}' AND coalesce(p_given ->> 'auto', '') <> 'true' THEN
    SELECT z.lines, z.faults INTO v_lines, x FROM public.tfai_bill_lines(p_company, p_side, CASE WHEN jsonb_array_length(p_old.content -> 'lines') = 1 THEN jsonb_build_array((p_old.content #> '{lines,0}') - 'amount') ELSE p_old.content -> 'lines' END, v_cur, v_total - v_tax - v_other, false) z;
    IF x = '[]'::jsonb THEN v_auto := false; ELSE v_lines := NULL; END IF;
  END IF;
  IF v_auto THEN
    l := coalesce(p_given #> '{lines,0}', CASE WHEN p_old.content ->> 'lines_by' IS DISTINCT FROM 'PERSON' THEN p_old.content #> '{lines,0}' END, '{}');
    IF p_doc IS NOT NULL THEN
      SELECT z.account_id::text INTO v_account FROM (SELECT y.account, y.seq FROM public.tfai_invoice_review y WHERE y.company_id = p_company AND y.source_id = (p_doc ->> 'source_id')::uuid AND y.actor = 'PERSON' AND y.result = 'ACCEPTED' ORDER BY y.seq DESC LIMIT 1) q
        JOIN public.tfai_book_accounts(p_company) z ON lower(btrim(q.account)) IN (lower(z.account), lower(z.name)) JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = z.account_id AND c.state = 'ACTIVE' AND c.special IS NULL AND c.grp = ANY (CASE WHEN v_out THEN '{EXPENSE,ASSET}'::text[] ELSE '{INCOME,LIABILITY}' END)
       ORDER BY lower(btrim(q.account)) = lower(z.name) DESC, z.account_id LIMIT 1;
    ELSIF p_given ? 'account' THEN v_account := p_given ->> 'account'; END IF;
    v_usual := (SELECT c.id::text FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(v_record ->> 'account') AND c.state = 'ACTIVE' AND c.special IS NULL AND c.grp = ANY (CASE WHEN v_out THEN '{EXPENSE,ASSET}'::text[] ELSE '{INCOME,LIABILITY}' END));
    v_account := coalesce(nullif(v_account, ''), (SELECT c.id::text FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(l ->> 'account') AND c.state = 'ACTIVE'), v_usual, CASE WHEN p_doc IS NOT NULL THEN CASE WHEN v_out THEN 'CLARIFY' ELSE 'SALES' END END);
    l := jsonb_strip_nulls((l - '{amount,from,to}'::text[]) || jsonb_build_object('account', v_account)) || coalesce(p_given -> 'asset', '{}');
    SELECT z.lines, z.faults INTO v_lines, x FROM public.tfai_bill_lines(p_company, p_side, jsonb_build_array(l), v_cur, v_total - v_tax - v_other, true) z;
    IF p_doc IS NULL THEN x := replace(x::text, '"lines_1_', '"')::jsonb; END IF;
    faults := faults || x;
  ELSIF p_given ? 'asset' AND p_doc IS NOT NULL THEN  -- the answer for a thing that is used for years, on every line that asks
    SELECT jsonb_agg(CASE WHEN (SELECT public.tfai_bill_asks(c) FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(z.value ->> 'account')) IS NOT NULL THEN (p_given -> 'asset') || z.value ELSE z.value END ORDER BY z.n) INTO v_lines FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (value, n);
    SELECT z.lines, z.faults INTO v_lines, x FROM public.tfai_bill_lines(p_company, p_side, v_lines, v_cur, v_total - v_tax - v_other, false) z; faults := faults || x;
  END IF;
  content := content || jsonb_strip_nulls(jsonb_build_object('lines', v_lines, 'lines_by', CASE WHEN NOT v_auto AND (p_doc IS NOT NULL OR jsonb_array_length(v_lines) > 1 OR v_lines -> 0 ? 'from') THEN 'PERSON' END));
  v_says := public.tfai_settle_name(p_side, v_name);
  head := jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'party', v_party, 'name', v_name, 'number', v_number, 'day', v_day, 'due', v_due, 'currency', v_cur, 'total', v_total));
  figures := jsonb_strip_nulls(jsonb_build_object('currency', v_cur, 'total', v_total, 'gst', v_tax, 'tax', v_tax, 'net', v_total - v_tax - v_other));
  IF faults <> '[]'::jsonb THEN state := 'FAULT'; RETURN; END IF;

  -- 4. the value in Canadian dollars. A bill that is booked keeps its rate until a person books it again
  IF v_cur <> 'CAD' THEN
    v_old_rate := p_old.id IS NOT NULL AND p_old.state = 'POSTED' AND (p_old.day, p_old.currency) = (v_day, v_cur) AND p_old.figures ? 'cad' AND NOT p_given ? 'fresh';
    v_rate := CASE WHEN v_old_rate THEN p_old.figures -> 'cad' WHEN p_doc IS NOT NULL THEN p_doc -> 'rate' ELSE public.tfai_invoice_rate(p_company, v_cur, v_day) END;
    IF v_rate ->> 'rate' IS NULL THEN
      IF p_doc IS NULL THEN faults := public.tfai_trade_fault('day', 'F-500', 'There is no rate for this day. Enter one with its source.'); state := 'FAULT'; ELSE state := 'WAIT'; why := 'RATE'; END IF;
      RETURN;
    END IF;
    v_value := public.tfai_fx_value(v_total::bigint, v_rate ->> 'rate', v_cur, 'CAD');
  ELSE v_value := v_total; END IF;
  IF p_doc IS NOT NULL AND p_old.state IS DISTINCT FROM 'POSTED' AND public.tfai_year_locked(p_company, v_day) IS NOT NULL THEN state := 'WAIT'; why := 'YEAR'; RETURN; END IF;
  FOR r IN SELECT z.value AS l, z.n FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    SELECT * INTO a FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(r.l ->> 'account');
    x := CASE WHEN v_out AND v_kind = 'BILL' AND (r.l ->> 'amount')::numeric > 0 AND a.id IS NOT NULL THEN public.tfai_bill_asks(a) END;
    IF x IS NOT NULL AND (NOT r.l ? 'in_service' OR ((x ->> 'needs_class')::boolean AND NOT r.l ? 'class')) THEN
      asks := asks || jsonb_build_array(x || jsonb_strip_nulls(jsonb_build_object('line', r.n, 'account', a.name, 'account_id', a.id, 'amount', public.tfai_bill_money((r.l ->> 'amount')::numeric * 10::numeric ^ (SELECT c.exponent FROM public.tfai_currency c WHERE c.code = v_cur), v_cur), 'currency', v_cur, 'given', nullif(jsonb_strip_nulls(jsonb_build_object('class', r.l -> 'class', 'in_service', r.l -> 'in_service', 'category', r.l -> 'category', 'name', r.l -> 'name')), '{}'))));
    END IF;
  END LOOP;

  -- 5. the parts: what the company claims back, what a person owes, and the lines before any of it is rounded
  v_tax_cad := round(v_value * v_tax / v_total); v_other_cad := round(v_value * v_other / v_total); v_hst := round(v_tax_cad * v_claim); v_part := round(v_value * v_share / 100); v_mine := v_value - v_part; v_cost := v_part - v_hst - v_other_cad;
  SELECT coalesce(sum((z.value ->> 'amount')::numeric) FILTER (WHERE coalesce(z.value ->> 'hst', 'YES') = 'YES'), 0) INTO v_marked FROM jsonb_array_elements(v_lines) z;
  SELECT array_agg(v_share / 100 * (q.amount + q.tax) - v_claim * q.tax ORDER BY q.n) INTO v_weights
    FROM (SELECT z.n, (z.value ->> 'amount')::numeric AS amount, CASE WHEN v_tax = 0 THEN 0 WHEN v_marked <= 0 THEN v_tax * (z.value ->> 'amount')::numeric / (v_total - v_tax - v_other) WHEN coalesce(z.value ->> 'hst', 'YES') = 'YES' THEN v_tax * (z.value ->> 'amount')::numeric / v_marked ELSE 0 END / 10::numeric ^ (SELECT c.exponent FROM public.tfai_currency c WHERE c.code = v_cur) AS tax
            FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (value, n)) q;
  v_cads := public.tfai_sale_spread(v_weights, v_cost);
  IF (SELECT coalesce(sum(z), 0) FROM unnest(v_cads) z) <> v_cost THEN v_cads[1] := v_cads[1] + v_cost - (SELECT coalesce(sum(z), 0) FROM unnest(v_cads) z); END IF;
  figures := figures || jsonb_strip_nulls(jsonb_build_object('value', v_value, 'hst', nullif(v_hst, 0), 'hst_waits', CASE WHEN v_waits THEN true END, 'other', nullif(v_other_cad, 0), 'owner', nullif(v_mine, 0), 'lines', (SELECT jsonb_agg(jsonb_build_object('account', z.value -> 'account', 'cad', v_cads[z.n]) ORDER BY z.n) FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (value, n)),
    'cad', CASE WHEN v_cur <> 'CAD' THEN (v_rate - '{state,total,tax}'::text[]) || jsonb_build_object('total', v_value, 'tax', v_tax_cad) END));

  -- 6. the entry. Debit is the side of a bill of a supplier
  v_dr := CASE WHEN v_out = (v_kind = 'BILL') THEN 'debit_minor' ELSE 'credit_minor' END; v_cr := CASE v_dr WHEN 'debit_minor' THEN 'credit_minor' ELSE 'debit_minor' END;
  v_more := jsonb_build_object('party', v_says); v_own_rate := public.tfai_settle_own_rate(figures);
  FOR r IN SELECT q.account, q.tag, sum(q.cad) AS cad, min(q.n) AS n FROM (SELECT z.n, z.value ->> 'account' AS account, z.value ->> 'tag' AS tag, v_cads[z.n] AS cad FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (value, n)) q GROUP BY 1, 2 HAVING sum(q.cad) <> 0 ORDER BY 4 LOOP
    v_entry := v_entry || public.tfai_settle_line(r.account, CASE WHEN r.cad > 0 THEN v_dr ELSE v_cr END, abs(r.cad), NULL, '{}', v_more || CASE WHEN r.tag IS NOT NULL THEN jsonb_build_object('tag', r.tag) ELSE '{}'::jsonb END);
  END LOOP;
  IF jsonb_array_length(v_entry) > 195 THEN faults := public.tfai_trade_fault('lines', 'F-519', 'At most 195 different accounts and tags.'); state := 'FAULT'; RETURN; END IF;
  v_entry := v_entry || public.tfai_settle_line('HST', v_dr, v_hst, NULL, '{}', v_more || jsonb_build_object('tax_code', CASE WHEN NOT v_out THEN 'HST' WHEN v_waits THEN 'ITC_WAITS' ELSE 'ITC' END)) || public.tfai_settle_line('OTHER_TAX', v_dr, v_other_cad, NULL, '{}', v_more);
  IF v_pay = 'PERSON' THEN  -- the part that is not a cost of the company stays with the person who paid
    v_account := CASE WHEN v_payer ->> 'person' LIKE 'EMPLOYEE:%' THEN 'STAFF' ELSE coalesce((SELECT z.account_id::text FROM public.tfai_register_now(p_company, 'SHAREHOLDER') s JOIN public.tfai_book_accounts(p_company) z ON lower(btrim(s.content ->> 'account')) IN (lower(z.account), lower(z.name))
        JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = z.account_id AND c.state = 'ACTIVE' AND c.special = 'PERSON' WHERE v_payer ->> 'person' = 'SHAREHOLDER:' || s.item_id ORDER BY z.account_id LIMIT 1), 'OWNER') END;
    v_entry := v_entry || public.tfai_settle_line(v_account, v_cr, v_part, NULL, '{}', jsonb_build_object('party', public.tfai_settle_name('INCOME', v_payer ->> 'name')));
  ELSE
    v_entry := v_entry || public.tfai_settle_line('OWNER', v_dr, v_mine, NULL, '{}', v_more);
    IF v_pay = 'CASH' THEN v_entry := v_entry || public.tfai_settle_line('CASH', v_cr, v_value, NULL, '{}', v_more);
    ELSIF v_kind = 'BILL' THEN v_entry := v_entry || public.tfai_settle_line(CASE WHEN v_out THEN 'PAYABLE' ELSE 'RECEIVABLE' END, v_cr, v_value, v_total, v_own_rate, v_more);
    ELSE  -- a credit note lowers the bill that it names, or the only open one; the rest stands as credit
      IF v_cur = 'CAD' AND v_party IS NOT NULL THEN
        IF p_given ? 'from' THEN t := nullif(p_given ->> 'from', ''); IF t IS NOT NULL THEN t := coalesce(public.tfai_uuid(t)::text, '-'); END IF;
        ELSIF p_old.id IS NOT NULL THEN t := p_old.content ->> 'from';
        ELSE SELECT CASE WHEN count(*) = 1 AND min(o.left_minor) >= v_total THEN min(o.id::text) END INTO t FROM public.tfai_settle_open(p_company, p_side, v_party, NULL) o WHERE o.currency = 'CAD' AND NOT o.back; END IF;
        IF t IS NOT NULL THEN
          SELECT o.id, o.left_minor, o.target_no INTO v_link FROM public.tfai_settle_open(p_company, p_side, v_party, p_old.entry_no) o WHERE o.id::text = t AND o.currency = 'CAD' AND NOT o.back;
          IF v_link.id IS NULL THEN IF p_given ? 'from' THEN faults := public.tfai_trade_fault('from', 'F-519', 'Choose an open bill of the list.'); state := 'FAULT'; RETURN; END IF;
          ELSE v_linked := least(v_total, v_link.left_minor); content := content || jsonb_build_object('from', t); v_links := jsonb_build_array(jsonb_build_object('entry_no', v_link.target_no, 'amount_minor', v_linked::bigint)); END IF;
        END IF;
      END IF;
      v_entry := v_entry || public.tfai_settle_line(CASE WHEN v_out THEN 'PAYABLE' ELSE 'RECEIVABLE' END, v_cr, v_linked, NULL, '{}', v_more) || public.tfai_settle_line(CASE WHEN v_out THEN 'SUPPLIER_CREDIT' ELSE 'DEPOSIT' END, v_cr, v_value - v_linked, v_total, v_own_rate, v_more);
      figures := figures || jsonb_strip_nulls(jsonb_build_object('linked', nullif(v_linked, 0)));
    END IF;
  END IF;
  t := CASE WHEN v_number IS NOT NULL AND NOT public.tfai_text_has_sin(v_number) THEN ' ' || public.tfai_note_mask(v_number) ELSE '' END;
  entry := jsonb_build_object('kind', CASE WHEN v_kind = 'CREDIT' THEN 'CREDIT_NOTE' WHEN v_out THEN 'BILL' ELSE 'INVOICE' END, 'date', v_day, 'description', left(CASE WHEN v_kind = 'CREDIT' THEN 'Credit note' WHEN v_out THEN 'Bill' ELSE 'Invoice' END || t || CASE WHEN v_out THEN ' of ' ELSE ' to ' END || v_says, 400), 'lines', v_entry, 'links', v_links);
  IF asks <> '[]'::jsonb THEN state := 'WAIT'; why := 'ASSET'; END IF;
END $fn$;

-- ---- the registers: a thing that is used for years, and a cost for several months, get their entry in the same step
CREATE FUNCTION public.tfai_bill_register(p_company uuid, p_user bigint, p_entries jsonb) RETURNS uuid[] LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE n int := coalesce(jsonb_array_length(p_entries), 0); i int := 0; r jsonb; v uuid[] := '{}';
BEGIN
  WHILE i < n LOOP  -- the registers take 100 at once
    r := public.tfai_register_set_do(p_company, p_user, jsonb_build_object('entries', (SELECT jsonb_agg(z.value ORDER BY z.n) FROM jsonb_array_elements(p_entries) WITH ORDINALITY z (value, n) WHERE z.n > i AND z.n <= i + 100)));
    v := v || ARRAY(SELECT (z.value ->> 'item_id')::uuid FROM jsonb_array_elements(r -> 'entries') WITH ORDINALITY z (value, n) ORDER BY z.n);
    i := i + 100;
  END LOOP;
  RETURN v;
END $fn$;
-- The entries of the registers that belong to a bill: those it had are changed, new ones added, the rest withdrawn. What a person added there, for example the day of a sale, stays.
CREATE FUNCTION public.tfai_bill_items(p_company uuid, p_user bigint, p_side text, p_no int, p_old public.tfai_bill, p_head jsonb, p_content jsonb, p_figures jsonb, p_source uuid, p_reason text) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r record; a public.tfai_chart_account; o record; g jsonb; v jsonb; v_old jsonb; v_used uuid[] := '{}'; v_give jsonb := '[]'; v_keys jsonb := '[]'; v_kind text; v_cad numeric; v_item uuid; v_account text; v_name text; v_ids uuid[]; v_day date; v_who text; v_says text; v_reason text;
BEGIN
  v_old := coalesce(p_old.figures -> 'items', '[]'); v_day := least((p_head ->> 'day')::date, public.tfai_today()); v_says := coalesce(p_head ->> 'says', CASE p_side WHEN 'EXPENSE' THEN 'Bill ' ELSE 'Invoice ' END || public.tfai_bill_number(p_no, NULL));  -- an entry by hand uses this too and says its own name
  v_who := left(public.tfai_settle_name(p_side, p_head ->> 'name'), 120); v_reason := coalesce(p_reason, v_says || '.');
  IF p_head ->> 'kind' = 'BILL' THEN
    FOR r IN SELECT z.value AS l, z.n FROM jsonb_array_elements(p_content -> 'lines') WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
      v_cad := (p_figures #>> ARRAY['lines', (r.n - 1)::text, 'cad'])::numeric;
      SELECT * INTO a FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(r.l ->> 'account');
      CONTINUE WHEN a.id IS NULL OR coalesce(v_cad, 0) <= 0;
      g := CASE WHEN p_side = 'EXPENSE' THEN public.tfai_bill_asks(a) END;
      v_kind := CASE WHEN g IS NOT NULL THEN 'ASSET' WHEN r.l ? 'from' AND r.l ? 'to' THEN 'DEFERRAL' END;
      CONTINUE WHEN v_kind IS NULL;
      SELECT z.account INTO v_account FROM public.tfai_book_accounts(p_company) z WHERE z.account_id = a.id;
      -- the entry this line had: same account and amount, else the same line, else the next one; then one that a person entered for this paper before
      SELECT q.item_id, q.content INTO o FROM (
        SELECT e.item_id, e.content, 1 AS k, e.content ->> 'account' = v_account AND (e.content ->> CASE v_kind WHEN 'ASSET' THEN 'cost' ELSE 'amount' END)::numeric = v_cad AS same, (z.value ->> 'line')::int = r.n AS at_line, z.n FROM jsonb_array_elements(v_old) WITH ORDINALITY z (value, n)
          CROSS JOIN LATERAL (SELECT x.item_id, x.content FROM public.tfai_register_entry x WHERE x.company_id = p_company AND x.item_id = (z.value ->> 'item_id')::uuid ORDER BY x.version_no DESC LIMIT 1) e WHERE z.value ->> 'kind' = v_kind
        UNION ALL SELECT e.item_id, e.content, 2, true, true, e.id FROM public.tfai_register_now(p_company, v_kind) e WHERE v_kind = 'ASSET' AND p_source IS NOT NULL AND e.source_id = p_source AND (e.content ->> 'cost')::numeric = v_cad
          AND NOT EXISTS (SELECT 1 FROM (SELECT b.figures FROM public.tfai_bill_now(p_company) b UNION ALL SELECT b.figures FROM public.tfai_booking_now(p_company) b) b CROSS JOIN LATERAL jsonb_array_elements(coalesce(b.figures -> 'items', '[]'::jsonb)) i WHERE i.value ->> 'item_id' = e.item_id::text)) q
       WHERE q.item_id <> ALL (v_used) ORDER BY q.k, q.same DESC, q.at_line DESC, q.n LIMIT 1;
      v_item := o.item_id;
      IF v_item IS NOT NULL THEN v_used := v_used || v_item; END IF;
      v_name := nullif(r.l ->> 'name', '');
      IF v_name IS NULL AND (v_item IS NULL OR o.content ->> 'account' IS DISTINCT FROM v_account) THEN v_name := a.name; END IF;
      IF public.tfai_text_has_sin(v_name) THEN v_name := 'Asset'; END IF;
      v := CASE v_kind WHEN 'ASSET' THEN jsonb_strip_nulls(jsonb_build_object('name', left(v_name, 120), 'how', CASE WHEN p_content #>> '{payer,what}' = 'PERSON' THEN 'OWNER_PAID' ELSE 'PURCHASE' END)) || jsonb_build_object('category', coalesce(r.l ->> 'category', g ->> 'category'), 'acquired', least(v_day, (r.l ->> 'in_service')::date),
              'cost', public.tfai_minor_decimal(v_cad::bigint, 'CAD'), 'supplier', v_who, 'currency', CASE WHEN p_head ->> 'currency' <> 'CAD' THEN p_head ->> 'currency' ELSE '' END, 'original', CASE WHEN p_head ->> 'currency' <> 'CAD' THEN r.l ->> 'amount' ELSE '' END, 'in_service', coalesce(r.l ->> 'in_service', ''),
              'account', v_account, 'tax_class', coalesce(r.l ->> 'class', ''), 'note', v_says || ', line ' || r.n)
            ELSE jsonb_build_object('type', CASE p_side WHEN 'EXPENSE' THEN 'PREPAID' ELSE 'DEFERRED_INCOME' END, 'party', v_who, 'amount', public.tfai_minor_decimal(v_cad::bigint, 'CAD'), 'from', r.l -> 'from', 'to', r.l -> 'to', 'split', 'MONTHS', 'booked', v_day, 'account', v_account, 'note', v_says || ', line ' || r.n) END;
      v_give := v_give || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'item_id', v_item, 'values', v, 'source_id', p_source, 'reason', v_reason)));
      v_keys := v_keys || jsonb_build_array(jsonb_build_object('line', r.n, 'kind', v_kind));
    END LOOP;
  END IF;
  v_give := v_give || coalesce((SELECT jsonb_agg(jsonb_build_object('kind', z.value -> 'kind', 'item_id', z.value -> 'item_id', 'reason', v_reason, 'withdraw', true) ORDER BY z.n) FROM jsonb_array_elements(v_old) WITH ORDINALITY z (value, n) WHERE (z.value ->> 'item_id')::uuid <> ALL (v_used)), '[]');
  v_ids := public.tfai_bill_register(p_company, p_user, v_give);
  RETURN (SELECT coalesce(jsonb_agg(z.value || jsonb_build_object('item_id', v_ids[z.n]) ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements(v_keys) WITH ORDINALITY z (value, n));
END $fn$;

-- ---- writing
-- What was settled on a bill stays right: while payments or credits belong to it, supplier, currency and kind stay, and the amount does not go below what is settled. p_head NULL: the bill is taken out.
CREATE FUNCTION public.tfai_bill_free(p_company uuid, b public.tfai_bill, p_head jsonb, p_content jsonb, p_figures jsonb) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_minor numeric; v_off boolean; v_entries bigint[]; v_total numeric := (p_head ->> 'total')::numeric;
BEGIN
  IF b.id IS NULL OR b.state <> 'POSTED' THEN RETURN; END IF;
  SELECT sum(k.minor), bool_or(k.kind = 'WRITE_OFF'), array_agg(k.entry_no) INTO v_minor, v_off, v_entries FROM public.tfai_book_links(p_company, ARRAY[b.entry_no]) k;
  IF v_entries IS NULL THEN RETURN; END IF;
  IF p_head IS NOT NULL AND p_head ->> 'kind' = b.kind AND p_head ->> 'party' = b.party_id::text AND p_head ->> 'currency' = b.currency AND NOT p_content ? 'payer' AND v_total >= v_minor
     AND (b.currency = 'CAD' OR (v_total = b.total_minor AND (p_figures #>> '{cad,total}')::numeric = (b.figures #>> '{cad,total}')::numeric))
     AND (NOT v_off OR (v_total = b.total_minor AND coalesce((p_figures ->> 'gst')::numeric, 0) = coalesce((b.figures ->> 'gst')::numeric, 0))) THEN RETURN; END IF;
  PERFORM public.tfai_refuse('E-BILL-PAID', jsonb_build_object('number', public.tfai_bill_number(b.no, b.number), 'id', b.id, 'items', (SELECT coalesce(jsonb_agg(q.item ORDER BY q.day, q.no), '[]'::jsonb) FROM (
    SELECT s.day, s.no, jsonb_build_object('kind', s.kind, 'no', s.no, 'day', s.day, 'id', s.id, 'side', s.side) AS item FROM public.tfai_settle_now(p_company) s WHERE s.state = 'POSTED' AND s.entry_no = ANY (v_entries)
    UNION ALL SELECT c.day, c.no, jsonb_build_object('kind', 'CREDIT', 'no', public.tfai_bill_number(c.no, c.number), 'day', c.day, 'id', c.id, 'side', c.side) FROM public.tfai_bill_now(p_company) c WHERE c.state = 'POSTED' AND c.entry_no = ANY (v_entries)) q)));
END $fn$;
-- the record of the supplier or customer, a new one when nobody knows the name yet
CREATE FUNCTION public.tfai_bill_who(p_company uuid, p_user bigint, p_side text, p_head jsonb) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid := public.tfai_uuid(p_head ->> 'party'); v_who text := public.tfai_settle_who(p_side); v_name text;
BEGIN
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  v_name := coalesce(nullif(btrim(left(public.tfai_clean_line(p_head ->> 'name'), 120)), ''), CASE p_side WHEN 'EXPENSE' THEN 'Supplier not named' ELSE 'Customer not named' END);
  SELECT z.id INTO v_id FROM public.tfai_trade_now(p_company, v_who) z WHERE z.name_key = coalesce(public.tfai_supplier_key(v_name), 'X') ORDER BY z.state = 'ACTIVE' DESC, z.no LIMIT 1;
  RETURN coalesce(v_id, public.tfai_trade_write(p_company, p_user, v_who, NULL, 'ACTIVE', jsonb_build_object('name', v_name, 'currency', p_head ->> 'currency'), 'INVOICES', NULL));
END $fn$;
-- Writes what tfai_bill_plan worked out: supplier, registers, entry and bill. p_old is the version that is replaced; a bill that was taken out comes back under its number and its entry.
CREATE FUNCTION public.tfai_bill_write(p_company uuid, p_user bigint, p_side text, p_old public.tfai_bill, p_id uuid, p_head jsonb, p_content jsonb, p_figures jsonb, p_entry jsonb, p_source uuid, p_reason text, p_origin text) RETURNS public.tfai_bill LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_bill; e jsonb; v_head jsonb; v_items jsonb; v_no int; v_reason text;
BEGIN
  v_head := p_head || jsonb_build_object('party', public.tfai_bill_who(p_company, p_user, p_side, p_head));
  PERFORM public.tfai_bill_free(p_company, p_old, v_head, p_content, p_figures);
  v_no := coalesce(p_old.no, (SELECT coalesce(max(x.no), 0) + 1 FROM public.tfai_bill x WHERE x.company_id = p_company)); v_reason := CASE WHEN p_old.id IS NOT NULL THEN coalesce(p_reason, 'The invoice was changed.') END;
  v_items := public.tfai_bill_items(p_company, p_user, p_side, v_no, p_old, v_head, p_content, p_figures, p_source, p_reason);
  e := jsonb_strip_nulls(jsonb_build_object('kind', p_entry -> 'kind', 'date', p_entry -> 'date', 'description', p_entry -> 'description', 'links', p_entry -> 'links', 'origin', CASE p_origin WHEN 'PAPER' THEN 'PROGRAM' ELSE 'PERSON' END,
    'lines', (SELECT jsonb_agg((q.value - 'account') || jsonb_build_object('account_id', coalesce(public.tfai_uuid(q.value ->> 'account'), public.tfai_book_account(p_company, p_user, q.value ->> 'account'))) ORDER BY q.n) FROM jsonb_array_elements(p_entry -> 'lines') WITH ORDINALITY q (value, n)),
    'sources', CASE WHEN p_source IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.event = p_entry ->> 'kind' AND s.source_kind = 'SOURCE_FILE' AND s.source_id = p_source::text AND s.entry_no IS DISTINCT FROM p_old.entry_no)
      THEN jsonb_build_array(jsonb_build_object('kind', 'SOURCE_FILE', 'id', p_source)) END))
    || CASE WHEN p_old.id IS NOT NULL THEN jsonb_build_object('entry_no', p_old.entry_no, 'version_no', (SELECT max(x.version_no) FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = p_old.entry_no), 'reason', v_reason) ELSE '{}'::jsonb END;
  e := public.tfai_entry_write(p_company, p_user, e);
  INSERT INTO public.tfai_bill (company_id, id, version_no, no, side, kind, state, source_id, party_id, number, day, due, currency, total_minor, content, figures, entry_no, origin, reason, set_by_id, set_at)
  VALUES (p_company, coalesce(p_old.id, p_id), coalesce(p_old.version_no, 0) + 1, v_no, p_side, v_head ->> 'kind', 'POSTED', p_source, (v_head ->> 'party')::uuid, left(v_head ->> 'number', 120), (v_head ->> 'day')::date, (v_head ->> 'due')::date, v_head ->> 'currency', (v_head ->> 'total')::bigint, p_content,
          p_figures || CASE WHEN v_items <> '[]'::jsonb THEN jsonb_build_object('items', v_items) ELSE '{}'::jsonb END, (e ->> 'entry_no')::bigint, coalesce(p_old.origin, p_origin), v_reason, p_user, public.tfai_clock()) RETURNING * INTO b;
  PERFORM public.tfai_settle_credit_ok(p_company, b.party_id);
  IF p_old.party_id <> b.party_id THEN PERFORM public.tfai_settle_credit_ok(p_company, p_old.party_id); END IF;
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN p_old.source_id IS NULL AND p_source IS NOT NULL AND p_old.id IS NOT NULL THEN 'BILL_JOINED' ELSE 'BILL_BOOKED' END, 'bill:' || b.id,
    jsonb_strip_nulls(jsonb_build_object('no', b.no, 'number', public.tfai_bill_number(b.no, NULL), 'kind', b.kind, 'side', b.side, 'version_no', b.version_no, 'entry_no', b.entry_no, 'origin', b.origin)));
  RETURN b;
END $fn$;
CREATE FUNCTION public.tfai_bill_void(p_company uuid, p_user bigint, b public.tfai_bill, p_reason text) RETURNS public.tfai_bill LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE n public.tfai_bill;
BEGIN
  PERFORM public.tfai_bill_free(p_company, b, NULL, NULL, NULL);
  PERFORM public.tfai_bill_register(p_company, p_user, (SELECT jsonb_agg(jsonb_build_object('kind', z.value -> 'kind', 'item_id', z.value -> 'item_id', 'reason', p_reason, 'withdraw', true) ORDER BY z.n) FROM jsonb_array_elements(coalesce(b.figures -> 'items', '[]'::jsonb)) WITH ORDINALITY z (value, n)));
  PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', b.entry_no, 'version_no', (SELECT max(x.version_no) FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = b.entry_no), 'void', true, 'reason', p_reason));
  INSERT INTO public.tfai_bill SELECT (z.r).* FROM (SELECT jsonb_populate_record(b, jsonb_build_object('version_no', b.version_no + 1, 'state', 'VOID', 'reason', p_reason, 'set_by_id', p_user, 'set_at', public.tfai_clock())) AS r) z RETURNING * INTO n;
  PERFORM public.tfai_settle_credit_ok(p_company, b.party_id);
  PERFORM public.tfai_audit(p_company, p_user, 'BILL_TAKEN_OUT', 'bill:' || b.id, jsonb_build_object('no', b.no, 'number', public.tfai_bill_number(b.no, NULL), 'kind', b.kind, 'side', b.side, 'entry_no', b.entry_no));
  RETURN n;
END $fn$;
-- A bill entered by hand that lost its paper again stands as it was entered; every other one is taken out.
CREATE FUNCTION public.tfai_bill_back(p_company uuid, p_user bigint, b public.tfai_bill, p_reason text) RETURNS public.tfai_bill LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c record;
BEGIN
  IF NOT b.content ? 'hand' THEN RETURN public.tfai_bill_void(p_company, p_user, b, p_reason); END IF;
  SELECT * INTO c FROM public.tfai_bill_plan(p_company, b.side, NULL, '{"number": "", "due": "", "tax": "", "note": ""}'::jsonb || (b.content -> 'hand') || '{"payer": {"what": "OPEN"}}'::jsonb || CASE WHEN b.content #>> '{hand,lines_by}' = 'PERSON' THEN '{}'::jsonb ELSE '{"auto": "true"}'::jsonb END, b);
  IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
  RETURN public.tfai_bill_write(p_company, p_user, b.side, b, b.id, c.head, c.content, c.figures, c.entry, NULL, p_reason, 'PERSON');
END $fn$;

-- ---- the paper of a bill that was entered by hand
-- Bills entered by hand that a paper could belong to. sure: the only one, with the same supplier and the same amount. Two numbers that differ are two bills; without one of them the days are at most 31 apart.
CREATE FUNCTION public.tfai_bill_twins(p_company uuid, p_side text, p_head jsonb) RETURNS TABLE (id uuid, sure boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT q.id, q.same AND q.equal AND count(*) OVER () = 1 FROM (
    SELECT x.id, coalesce(x.party_id::text = p_head ->> 'party', false) AS same, x.total_minor = (p_head ->> 'total')::numeric AND x.currency = p_head ->> 'currency' AS equal, t.name
      FROM public.tfai_bill_now(p_company) x LEFT JOIN public.tfai_trade_now(p_company, public.tfai_settle_who(p_side)) t ON t.id = x.party_id
     WHERE x.source_id IS NULL AND NOT x.content ? 'opening' AND x.state = 'POSTED' AND x.side = p_side AND x.kind = p_head ->> 'kind'
       AND CASE WHEN x.number IS NOT NULL AND p_head ->> 'number' IS NOT NULL THEN regexp_replace(upper(x.number), '[^0-9A-Z]', '', 'g') = regexp_replace(upper(p_head ->> 'number'), '[^0-9A-Z]', '', 'g') ELSE abs(x.day - (p_head ->> 'day')::date) <= 31 END) q
   WHERE q.same OR (q.equal AND (public.tfai_party_in(q.name, p_head ->> 'name') OR public.tfai_party_in(p_head ->> 'name', q.name)))
$fn$;
-- The plan of a paper together with what it belongs to: a bill by hand (prior: the version that the plan replaces), or an entry without an invoice, which gives way to the bill (yields).
-- p_free: the paper has no bill of its own yet, so one may be found. p_booking: a person named the entry. p_bank: a person named other bank lines, so an entry with a bank line of its own is not meant.
CREATE FUNCTION public.tfai_bill_case(p_company uuid, p_side text, p_doc jsonb, p_given jsonb, p_old public.tfai_bill, p_free boolean, p_booking uuid, p_bank boolean, OUT prior public.tfai_bill, OUT yields uuid, OUT twins jsonb, OUT state text, OUT why text, OUT head jsonb, OUT content jsonb, OUT figures jsonb, OUT entry jsonb, OUT asks jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid; v_yield uuid; v jsonb;
BEGIN
  prior := p_old;
  SELECT z.state, z.why, z.head, z.content, z.figures, z.entry, z.asks, z.faults INTO state, why, head, content, figures, entry, asks, faults FROM public.tfai_bill_plan(p_company, p_side, p_doc, p_given, prior) z;
  IF state = 'OUT' OR (p_booking IS NULL AND (NOT p_free OR p_old.state = 'POSTED')) THEN RETURN; END IF;
  yields := p_booking;
  IF yields IS NULL THEN
    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', t.id, 'booking', t.booking))), CASE WHEN count(*) FILTER (WHERE t.sure) = 1 AND NOT bool_or(NOT t.sure AND t.booking IS NULL) THEN (array_agg(t.id) FILTER (WHERE t.sure))[1] END INTO twins, v_id
      FROM (SELECT x.id, x.sure, NULL::boolean AS booking FROM public.tfai_bill_twins(p_company, p_side, head) x UNION ALL SELECT x.id, x.sure, true FROM public.tfai_booking_twins(p_company, p_side, head, p_bank) x) t;
    SELECT x.id INTO v_yield FROM public.tfai_booking_now(p_company) x WHERE x.id = v_id;
    IF v_yield IS NOT NULL THEN yields := v_yield; v_id := NULL; END IF;
  END IF;
  IF yields IS NOT NULL THEN  -- what a person said about the entry goes on with the bill, as far as it fits
    twins := NULL;
    IF p_old.state = 'POSTED' THEN RETURN; END IF;
    SELECT public.tfai_booking_given(x) INTO v FROM public.tfai_booking_now(p_company) x WHERE x.id = yields;
    IF p_given ? 'auto' THEN v := v - 'lines'; END IF;
    IF v <> '{}'::jsonb THEN
      v := v || coalesce(p_given, '{}');
      SELECT z.state, z.why, z.head, z.content, z.figures, z.entry, z.asks, z.faults INTO state, why, head, content, figures, entry, asks, faults FROM public.tfai_bill_plan(p_company, p_side, p_doc, v, prior) z;
      IF state = 'FAULT' THEN SELECT z.state, z.why, z.head, z.content, z.figures, z.entry, z.asks, z.faults INTO state, why, head, content, figures, entry, asks, faults FROM public.tfai_bill_plan(p_company, p_side, p_doc, v - 'lines' || jsonb_strip_nulls(jsonb_build_object('lines', p_given -> 'lines')), prior) z; END IF;
    END IF;
  ELSIF v_id IS NOT NULL THEN
    SELECT x.* INTO prior FROM public.tfai_bill_now(p_company) x WHERE x.id = v_id;
    SELECT z.state, z.why, z.head, z.content, z.figures, z.entry, z.asks, z.faults INTO state, why, head, content, figures, entry, asks, faults FROM public.tfai_bill_plan(p_company, p_side, p_doc, p_given, prior) z;
  ELSIF twins IS NOT NULL THEN state := 'WAIT'; why := 'JOIN'; END IF;
END $fn$;
-- what a thing that is used for years still needs, as faults of the form
CREATE FUNCTION public.tfai_bill_asked(p_asks jsonb, p_one boolean) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(q.x ORDER BY q.n, q.k), '[]'::jsonb) FROM (
    SELECT z.n, 1 AS k, y.value AS x FROM jsonb_array_elements(p_asks) WITH ORDINALITY z (value, n) CROSS JOIN LATERAL jsonb_array_elements(public.tfai_trade_fault(CASE WHEN p_one THEN '' ELSE 'lines_' || (z.value ->> 'line') || '_' END || 'in_service', 'F-520', 'Enter the first day of use.')) y WHERE NOT coalesce(z.value -> 'given', '{}'::jsonb) ? 'in_service'
    UNION ALL SELECT z.n, 2, y.value FROM jsonb_array_elements(p_asks) WITH ORDINALITY z (value, n) CROSS JOIN LATERAL jsonb_array_elements(public.tfai_trade_fault(CASE WHEN p_one THEN '' ELSE 'lines_' || (z.value ->> 'line') || '_' END || 'class', 'F-520', 'Enter the class, for example 50 for computers.')) y
      WHERE (z.value ->> 'needs_class')::boolean AND NOT coalesce(z.value -> 'given', '{}'::jsonb) ? 'class') q
$fn$;

-- Brings the bill of a file in line with what was decided about its invoice: books it, joins it with a bill by hand, changes it or takes it back. NULL: the company keeps its books elsewhere.
-- p_more: lines, auto, payer, asset, from, note, fresh (what a person says about the bill), join (the bill by hand, or the entry without an invoice), bank (a person named the bank lines), apart (it is a bill of its own), reason, form (the faults go to the form of the bill).
-- p_strict: a person decides this one paper, so what is missing is refused; otherwise it waits. The caller holds tfai_bill_locks.
CREATE FUNCTION public.tfai_bill_book(p_company uuid, p_user bigint, p_source uuid, p_more jsonb, p_strict boolean) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE d jsonb; b public.tfai_bill; o public.tfai_bill; n public.tfai_bill; k public.tfai_booking; c record; v_reason text; v_join uuid; v_side text; v_kind text; v_own boolean; v_was text;
BEGIN
  IF NOT public.tfai_sale_own_books(p_company) THEN RETURN NULL; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  p_more := coalesce(p_more, '{}');
  IF p_more ? 'asset' AND (jsonb_typeof(p_more -> 'asset') <> 'object' OR EXISTS (SELECT 1 FROM jsonb_object_keys(CASE jsonb_typeof(p_more -> 'asset') WHEN 'object' THEN p_more -> 'asset' ELSE '{}' END) z WHERE z <> ALL ('{class,in_service,category,name}'))) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "asset", "allowed": ["class", "in_service", "category", "name"]}'); END IF;
  v_reason := CASE WHEN length(btrim(p_more ->> 'reason')) BETWEEN 3 AND 400 THEN btrim(p_more ->> 'reason') END;
  d := public.tfai_bill_doc(p_company, p_source); v_side := d ->> 'side'; v_kind := CASE WHEN (d ->> 'total')::numeric < 0 THEN 'CREDIT' ELSE 'BILL' END;
  SELECT * INTO b FROM public.tfai_bill_of(p_company, p_source);
  IF d ->> 'review' = 'ACCEPTED' THEN
    IF p_more ? 'apart' AND b.state = 'POSTED' AND b.content ? 'hand' THEN
      PERFORM public.tfai_bill_back(p_company, p_user, b, coalesce(v_reason, 'The paper belongs to another bill.'));
      SELECT * INTO b FROM public.tfai_bill_of(p_company, p_source);
    END IF;
    IF b.id IS NOT NULL AND (b.side, b.kind) IS DISTINCT FROM (v_side, v_kind) THEN  -- an invoice that became a credit note, or changed its side, is another bill
      IF b.state = 'POSTED' THEN PERFORM public.tfai_bill_back(p_company, p_user, b, coalesce(v_reason, 'The invoice was changed.')); END IF;
      b := NULL;
    END IF;
    IF p_more ? 'join' THEN SELECT x.* INTO k FROM public.tfai_booking_now(p_company) x WHERE x.id = public.tfai_uuid(p_more ->> 'join'); END IF;
    IF k.id IS NOT NULL THEN
      IF k.state <> 'POSTED' OR v_kind <> 'BILL' OR k.kind <> ALL (CASE v_side WHEN 'EXPENSE' THEN '{OUT,PRIVATE}' ELSE '{IN}' END::text[]) OR k.amount_minor <> (d ->> 'total')::numeric OR k.currency <> d ->> 'cur' THEN
        PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_booking_number(k.no), 'state', k.state, 'reason', 'JOIN'));
      END IF;
    ELSIF p_more ? 'join' THEN
      SELECT x.* INTO o FROM public.tfai_bill_now(p_company) x WHERE x.id = public.tfai_uuid(p_more ->> 'join');
      IF o.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "join"}'); END IF;
      IF o.source_id IS DISTINCT FROM p_source THEN
        IF o.state <> 'POSTED' OR o.source_id IS NOT NULL OR o.content ? 'opening' OR (o.side, o.kind) IS DISTINCT FROM (v_side, v_kind) THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_bill_number(o.no, o.number), 'state', o.state, 'reason', 'JOIN')); END IF;
        IF b.state = 'POSTED' THEN PERFORM public.tfai_bill_back(p_company, p_user, b, coalesce(v_reason, 'The paper belongs to another bill.')); END IF;
        b := o; v_join := o.id;
      END IF;
    END IF;
  END IF;
  v_own := b.state = 'POSTED' AND b.source_id = p_source;
  IF d IS NULL THEN SELECT 'OUT' AS state, 'REVIEW' AS why INTO c;
  ELSE
    SELECT * INTO c FROM public.tfai_bill_case(p_company, v_side, d, p_more - '{reason,join,bank,apart,form}'::text[], b, v_join IS NULL AND NOT p_more ? 'apart', k.id, p_more ? 'bank');
    b := c.prior;
    IF v_join IS NULL AND b.id IS NOT NULL AND b.source_id IS NULL THEN v_join := b.id; END IF;
  END IF;

  IF c.state = 'OUT' THEN
    IF coalesce(v_own, false) THEN
      n := public.tfai_bill_back(p_company, p_user, b, coalesce(v_reason, CASE c.why WHEN 'DOUBLE' THEN 'The invoice is a double.' WHEN 'NOTHING' THEN 'The invoice needs no entry.' WHEN 'PERSONAL' THEN 'The cost is private.' WHEN 'BOOKS' THEN 'The books of this day are not kept here.' ELSE 'The invoice is no longer accepted.' END));
      RETURN jsonb_build_object('outcome', 'RECORDED', 'back', true, 'why', c.why, 'id', n.id, 'no', n.no, 'number', public.tfai_bill_number(n.no, n.number));
    END IF;
    RETURN jsonb_build_object('outcome', 'OUT', 'why', c.why);
  END IF;
  IF c.state = 'FAULT' THEN
    IF p_strict THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
    RETURN jsonb_build_object('outcome', 'WAIT', 'why', 'FIELDS', 'faults', c.faults);
  END IF;
  IF c.state = 'WAIT' THEN
    IF p_strict AND c.why = 'ASSET' THEN
      IF p_more ? 'form' THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_bill_asked(c.asks, false))); END IF;
      PERFORM public.tfai_refuse('E-BILL-ASSET', jsonb_strip_nulls(jsonb_build_object('number', c.head ->> 'number', 'account', c.asks #>> '{0,account}', 'lines', c.asks)));
    ELSIF p_strict AND c.why = 'RATE' AND coalesce(v_own, false) THEN PERFORM public.tfai_refuse('E-INVOICE-RATE', '{"field": "currency"}'); END IF;
    RETURN jsonb_strip_nulls(jsonb_build_object('outcome', 'WAIT', 'why', c.why, 'asks', nullif(c.asks, '[]'::jsonb), 'candidates', CASE WHEN c.why = 'JOIN' THEN c.twins END));
  END IF;
  IF coalesce(v_own, false) AND c.content = b.content AND c.figures = b.figures - 'items' AND (c.head ->> 'party', left(c.head ->> 'number', 120), c.head ->> 'day', c.head ->> 'due') IS NOT DISTINCT FROM (b.party_id::text, b.number, b.day::text, b.due::text) THEN
    IF c.yields IS NOT NULL THEN PERFORM public.tfai_booking_yield(p_company, p_user, c.yields, b.id, v_reason); RETURN jsonb_build_object('outcome', 'RECORDED', 'id', b.id, 'no', b.no, 'number', public.tfai_bill_number(b.no, b.number), 'kind', b.kind, 'entry_no', b.entry_no, 'joined', true); END IF;
    RETURN jsonb_build_object('outcome', 'UNCHANGED', 'id', b.id, 'no', b.no, 'number', public.tfai_bill_number(b.no, b.number), 'kind', b.kind, 'entry_no', b.entry_no);
  END IF;
  v_was := b.state;
  BEGIN
    n := public.tfai_bill_write(p_company, p_user, v_side, b, gen_random_uuid(), c.head, c.content, c.figures, c.entry, p_source, coalesce(v_reason, CASE WHEN v_join IS NOT NULL THEN 'The paper arrived.' WHEN v_was = 'VOID' THEN 'The invoice was accepted again.' END), 'PAPER');
    IF c.yields IS NOT NULL THEN PERFORM public.tfai_booking_yield(p_company, p_user, c.yields, n.id, v_reason); END IF;
  EXCEPTION WHEN SQLSTATE 'TFA01' THEN  -- the entry could not give way, for example in a closed year: a person decides
    IF p_strict OR c.yields IS NULL THEN RAISE; END IF;
    RETURN jsonb_build_object('outcome', 'WAIT', 'why', 'JOIN', 'candidates', jsonb_build_array(jsonb_build_object('id', c.yields, 'booking', true)));
  END;
  RETURN jsonb_strip_nulls(jsonb_build_object('outcome', 'RECORDED', 'id', n.id, 'no', n.no, 'number', public.tfai_bill_number(n.no, n.number), 'kind', n.kind, 'entry_no', n.entry_no, 'joined', CASE WHEN v_join IS NOT NULL OR c.yields IS NOT NULL THEN true END));
END $fn$;

-- ---- papers that wait
-- Accepted papers of the own books that have no bill yet, and why. READY: the next press or the next day books it.
CREATE FUNCTION public.tfai_bill_waiting(p_company uuid, p_sources uuid[]) RETURNS TABLE (source_id uuid, side text, doc jsonb, state text, why text, head jsonb, asks jsonb, faults jsonb, twins jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE z record; d record; b public.tfai_bill; c record;
BEGIN
  IF NOT public.tfai_sale_own_books(p_company) THEN RETURN; END IF;
  FOR z IN WITH y AS MATERIALIZED (SELECT q.start_date, q.end_date FROM public.tfai_book_years(p_company) q), t AS MATERIALIZED (SELECT x.source_id FROM public.tfai_bill_now(p_company) x WHERE x.state = 'POSTED' AND x.source_id IS NOT NULL),
      s AS (SELECT 'EXPENSE' AS side, x.source_id, x.issue_date FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND (p_sources IS NULL OR x.source_id = ANY (p_sources))
        UNION SELECT 'INCOME', x.source_id, x.issue_date FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.made_id IS NULL AND x.source_id IS NOT NULL AND (p_sources IS NULL OR x.source_id = ANY (p_sources))),
      w AS MATERIALIZED (SELECT s.* FROM s WHERE EXISTS (SELECT 1 FROM y WHERE s.issue_date BETWEEN y.start_date AND y.end_date) AND NOT EXISTS (SELECT 1 FROM t WHERE t.source_id = s.source_id))
    SELECT w.side, array_agg(DISTINCT w.source_id) AS ids, min(w.issue_date) AS d1, max(w.issue_date) AS d2 FROM w WHERE public.tfai_invoice_state(p_company, w.source_id) = 'ACCEPTED' GROUP BY w.side ORDER BY w.side LOOP
    FOR d IN SELECT q.x FROM public.tfai_invoice_documents(p_company, z.side, z.d1, z.d2) q (x) WHERE (q.x ->> 'source_id')::uuid = ANY (z.ids) ORDER BY q.x ->> 'issue', q.x ->> 'id' LOOP
      SELECT x.* INTO b FROM public.tfai_bill_of(p_company, (d.x ->> 'source_id')::uuid) x;
      IF (b.side, b.kind) IS DISTINCT FROM (z.side, CASE WHEN (d.x ->> 'total')::numeric < 0 THEN 'CREDIT' ELSE 'BILL' END) THEN b := NULL; END IF;
      SELECT * INTO c FROM public.tfai_bill_case(p_company, z.side, d.x, '{}', b, true, NULL, false);
      CONTINUE WHEN c.state = 'OUT';
      source_id := (d.x ->> 'source_id')::uuid; side := z.side; doc := d.x; head := c.head; asks := c.asks; faults := c.faults; twins := c.twins;
      state := CASE c.state WHEN 'BOOK' THEN 'READY' ELSE 'WAIT' END; why := CASE c.state WHEN 'FAULT' THEN 'FIELDS' ELSE c.why END;
      RETURN NEXT;
    END LOOP;
  END LOOP;
END $fn$;
-- Books what is ready. p_user NULL: in the name of the person who accepted the invoice, for the daily run.
CREATE FUNCTION public.tfai_bill_sync(p_company uuid, p_user bigint, p_sources uuid[]) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; v jsonb; v_user bigint; n int := 0;
BEGIN
  FOR r IN SELECT w.source_id FROM public.tfai_bill_waiting(p_company, p_sources) w WHERE w.state = 'READY' LOOP
    v_user := coalesce(p_user, (SELECT y.reviewed_by_id FROM public.tfai_invoice_review y WHERE y.company_id = p_company AND y.source_id = r.source_id AND y.actor = 'PERSON' AND y.result = 'ACCEPTED' ORDER BY y.seq DESC LIMIT 1), public.tfai_holder(p_company));
    CONTINUE WHEN v_user IS NULL;
    BEGIN
      v := public.tfai_bill_book(p_company, v_user, r.source_id, '{}', false);
      IF v ->> 'outcome' = 'RECORDED' THEN n := n + 1; END IF;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN NULL;  -- it goes on waiting and stands in the list with its reason
    END;
  END LOOP;
  RETURN n;
END $fn$;
CREATE FUNCTION public.tfai_bill_due() RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c uuid;
BEGIN
  FOR c IN SELECT DISTINCT b.company_id FROM public.tfai_book b JOIN public.tfai_company k ON k.id = b.company_id WHERE b.source = 'OWN' AND NOT public.tfai_change_fresh(b.company_id) ORDER BY 1 LOOP
    BEGIN
      IF EXISTS (SELECT 1 FROM public.tfai_bill_waiting(c, NULL) w WHERE w.state = 'READY') THEN
        PERFORM public.tfai_bill_locks(c);
        PERFORM public.tfai_bill_sync(c, NULL, NULL);
      END IF;
    EXCEPTION WHEN OTHERS THEN
      PERFORM public.tfai_log_put(c, 'FAULT', 'E-CALENDAR', 'SYSTEM', false, 'The daily run could not book the accepted invoices (' || SQLSTATE || ').', 'calendar', NULL, NULL);
    END;
  END LOOP;
END $fn$;
-- An answer about a cost changes its bill: private share, kind, use, a finding accepted or opened again, who paid, the number of a supplier. In the own books that is a person's act.
CREATE FUNCTION public.tfai_bill_answered(p_company uuid, p_user bigint, p_side text, p_answers jsonb) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_ids uuid[]; v_id uuid; v_from date; v_to date;
BEGIN
  IF NOT public.tfai_sale_own_books(p_company) THEN RETURN; END IF;
  SELECT min(y.start_date), max(y.end_date) INTO v_from, v_to FROM public.tfai_book_years(p_company) y WHERE public.tfai_year_locked(p_company, y.end_date) IS NULL;
  IF v_from IS NULL THEN RETURN; END IF;
  SELECT array_agg(DISTINCT (d.x ->> 'source_id')::uuid) INTO v_ids FROM public.tfai_invoice_documents(p_company, p_side, v_from, v_to) d (x) JOIN jsonb_array_elements(p_answers) a (y) ON (a.y ->> 'question' = ANY ('{COST,KIND,FINDING,USE,PAYMENT}') AND a.y ->> 'subject' = 'DOC:' || (d.x ->> 'id')) OR (a.y ->> 'question' = 'REGISTRY' AND a.y ->> 'subject' = 'SUPPLIER:' || (d.x #>> '{registry,number}'))
   WHERE d.x ->> 'review' = 'ACCEPTED' AND NOT d.x ? 'made' AND public.tfai_year_locked(p_company, (d.x ->> 'issue')::date) IS NULL AND EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE (d.x ->> 'issue')::date BETWEEN y.start_date AND y.end_date);
  IF v_ids IS NULL THEN RETURN; END IF;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  FOREACH v_id IN ARRAY v_ids LOOP PERFORM public.tfai_bill_book(p_company, p_user, v_id, '{}', false); END LOOP;
END $fn$;

-- ---- payments that "Match invoices" found
-- One bank line settles bills of one supplier or customer: one payment with a share for each. A line that is not confirmed, or has no account in the ledger, is left alone.
CREATE FUNCTION public.tfai_bill_pay(p_company uuid, p_user bigint, p_line uuid, p_bills uuid[]) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; g record; r record; c record; y public.tfai_payment; v_shares jsonb := '[]'; v_left bigint; v_give bigint; v_kind text; v_given jsonb; v_code text;
BEGIN
  PERFORM public.tfai_booking_free(p_company, p_user, p_line, 'The bank line pays an invoice.');  -- the purpose that a person gave the line before ends
  SELECT * INTO l FROM public.tfai_bank_lines(p_company, ARRAY[p_line]) x;
  IF l.line_id IS NULL OR NOT l.counts THEN RETURN; END IF;
  IF l.account_id IS NULL THEN PERFORM public.tfai_chart_open(p_company, p_user); SELECT * INTO l FROM public.tfai_bank_lines(p_company, ARRAY[p_line]) x; END IF;
  SELECT count(*) AS n, count(DISTINCT concat_ws(' ', q.side, q.customer_id, q.currency)) AS parties, min(q.side) AS side, min(q.kind) AS kind, min(q.currency) AS currency, min(q.customer_id::text)::uuid AS party, min(q.id::text) AS id INTO g FROM public.tfai_bill_rows(p_company, NULL, NULL, NULL) q
   WHERE q.id = ANY (p_bills) AND q.state <> 'VOID' AND NOT q.content ? 'payer' AND (q.kind = 'CREDIT') = NOT EXISTS (SELECT 1 FROM public.tfai_bill_rows(p_company, NULL, NULL, NULL) z WHERE z.id = ANY (p_bills) AND z.kind = 'BILL' AND z.open_minor > 0) AND (q.kind = 'CREDIT' OR q.open_minor > 0);
  IF g.n = 0 THEN  -- a payment recorded by hand may be the one that this line shows
    SELECT o.code INTO v_code FROM public.tfai_settle_offers(p_company) o WHERE o.line_id = p_line AND o.code LIKE 'P%' AND o.customer_id IN (SELECT q.customer_id FROM public.tfai_bill_rows(p_company, NULL, NULL, NULL) q WHERE q.id = ANY (p_bills)) LIMIT 1;
    IF v_code IS NULL THEN PERFORM public.tfai_refuse('E-PRESS-CHANGED', '{"field": "payment"}'); END IF;
    PERFORM public.tfai_bank_book(p_company, p_user, ARRAY[p_line], jsonb_build_object(p_line, v_code), true);
    RETURN;
  END IF;
  v_kind := CASE g.kind WHEN 'CREDIT' THEN 'REFUND' ELSE 'PAYMENT' END;
  IF g.parties > 1 OR (v_kind = 'REFUND' AND g.n > 1) THEN PERFORM public.tfai_refuse('E-PRESS-TOGETHER', '{"field": "payment"}'); END IF;
  IF public.tfai_settle_in(g.side, v_kind) <> l.incoming THEN PERFORM public.tfai_refuse('E-PRESS-LINE', '{"field": "payment"}'); END IF;
  v_given := jsonb_build_object('customer', g.party, 'day', l.day, 'account', l.account_id, 'amount', public.tfai_minor_decimal(l.minor, l.currency));
  IF v_kind = 'REFUND' THEN
    SELECT q.total_minor INTO v_left FROM public.tfai_bill_rows(p_company, NULL, NULL, g.id::uuid) q;
    v_given := v_given || jsonb_build_object('credit_note', g.id, 'currency', g.currency) || CASE WHEN g.currency <> l.currency THEN jsonb_build_object('credit', public.tfai_minor_decimal(v_left, g.currency)) ELSE '{}'::jsonb END;
  ELSE
    v_left := l.minor;
    FOR r IN SELECT q.id, q.open_minor FROM public.tfai_bill_rows(p_company, NULL, NULL, NULL) q WHERE q.id = ANY (p_bills) AND q.kind = 'BILL' AND q.open_minor > 0 ORDER BY q.doc_date, q.no LOOP
      v_give := CASE WHEN g.currency = l.currency THEN least(r.open_minor, v_left) ELSE r.open_minor END;
      CONTINUE WHEN v_give <= 0;
      v_left := v_left - v_give; v_shares := v_shares || jsonb_build_array(jsonb_build_object('invoice', r.id, 'amount', public.tfai_minor_decimal(v_give, g.currency)));
    END LOOP;
    IF g.currency = l.currency AND v_left > 0 THEN PERFORM public.tfai_refuse('E-PRESS-AMOUNT', jsonb_build_object('field', 'payment', 'difference', public.tfai_minor_decimal(v_left, l.currency))); END IF;
    v_given := v_given || jsonb_build_object('shares', v_shares);
  END IF;
  SELECT * INTO c FROM public.tfai_settle_check(p_company, g.side, v_kind, v_given, y, p_line);
  IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
  PERFORM public.tfai_settle_write(p_company, p_user, g.side, v_kind, gen_random_uuid(), y, c.content, c.figures, c.entry, NULL, 'BANK', p_line, l.entry_no);
END $fn$;
-- the rows that "Match invoices" wrote together: p_rows with their lines and the way they were paid, p_docs with the invoices behind them
CREATE FUNCTION public.tfai_bill_press(p_company uuid, p_user bigint, p_rows jsonb, p_docs jsonb, p_lines uuid[]) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record;
BEGIN
  IF NOT public.tfai_sale_own_books(p_company) THEN RETURN; END IF;
  PERFORM public.tfai_line_costs(p_company, p_user, p_lines);  -- a purchase without an invoice whose paper came waits again before it becomes the payment
  FOR r IN SELECT q.line, array_agg(DISTINCT q.bill) AS bills FROM (
      SELECT (t.value #>> '{}')::uuid AS line, b.id AS bill FROM jsonb_array_elements(p_rows) w JOIN jsonb_array_elements(p_docs) d ON d.value ->> 'key' = w.value ->> 'key' CROSS JOIN LATERAL jsonb_array_elements(w.value -> 'lines') t
        JOIN public.tfai_bill_now(p_company) b ON b.state = 'POSTED' AND NOT b.content ? 'payer' AND b.source_id IN (SELECT y.source_id FROM public.tfai_supplier_document y WHERE y.company_id = p_company AND y.id::text = d.value ->> 'id' UNION ALL SELECT y.source_id FROM public.tfai_customer_invoice y WHERE y.company_id = p_company AND y.id::text = d.value ->> 'id') WHERE w.value ->> 'payment' = 'BANK') q
      JOIN public.tfai_txn_line x ON x.company_id = p_company AND x.id = q.line GROUP BY q.line, x.posted_on, x.line_no ORDER BY x.posted_on, x.line_no, q.line LOOP
    PERFORM public.tfai_bill_pay(p_company, p_user, r.line, r.bills);
  END LOOP;
END $fn$;

-- ---- bank lines for which a person said "no invoice"
CREATE FUNCTION public.tfai_line_costs_account(p_company uuid, p_account text) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT c.id FROM public.tfai_book_accounts(p_company) z JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = z.account_id AND c.state = 'ACTIVE' AND (c.special IS NULL OR c.special IN ('PERSON', 'TAX'))
   WHERE lower(btrim(p_account)) IN (lower(z.account), lower(z.name)) ORDER BY lower(z.name) = lower(btrim(p_account)) DESC, c.id LIMIT 1
$fn$;
-- The mark says what the money was for: the line leaves "To be clarified" and stands on that account, without GST/HST. When the mark ends the line waits again. What a person entered afterwards by hand stays.
CREATE FUNCTION public.tfai_line_costs(p_company uuid, p_user bigint, p_lines uuid[]) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; v_account uuid; v_note text; v_lines jsonb; v_in boolean; n int := 0;
BEGIN
  FOR r IN SELECT m.state, m.account, m.note, m.set_by_id, e.entry_no, e.version_no, e.kind, e.entry_date, e.description, e.id AS entry_id, e.line_count, to_jsonb(b) AS bank, b.debit_minor, b.credit_minor, w.account_id AS was, w.note AS was_note
      FROM (SELECT DISTINCT ON (x.line_id) x.* FROM public.tfai_line_no_invoice x WHERE x.company_id = p_company AND (p_lines IS NULL OR x.line_id = ANY (p_lines)) ORDER BY x.line_id, x.version_no DESC) m
      JOIN public.tfai_entry_source q ON q.company_id = p_company AND q.event = 'BANK' AND q.source_kind = 'STATEMENT_LINE' AND q.source_id = m.line_id::text
      CROSS JOIN LATERAL (SELECT x.* FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = q.entry_no ORDER BY x.version_no DESC LIMIT 1) e
      JOIN public.tfai_entry_line b ON b.company_id = p_company AND b.entry_id = e.id AND b.line_no = 1 JOIN public.tfai_entry_line w ON w.company_id = p_company AND w.entry_id = e.id AND w.line_no = 2
     WHERE e.state = 'POSTED' AND ((m.state = 'MARKED' AND e.kind = 'CLARIFY') OR (e.kind IN ('COST', 'INCOME') AND (e.recorded_at < m.set_at OR (e.origin = 'PROGRAM' AND e.recorded_at <= m.set_at))) OR (m.state = 'MARKED' AND e.kind IN ('COST', 'INCOME') AND e.origin = 'PROGRAM'))
       AND public.tfai_year_locked(p_company, e.entry_date) IS NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_booking_now(p_company) k WHERE k.entry_no = e.entry_no AND k.state = 'POSTED') ORDER BY e.entry_no LOOP
    v_in := r.debit_minor > 0;
    IF r.state = 'MARKED' THEN
      v_account := public.tfai_line_costs_account(p_company, r.account); v_note := CASE WHEN r.note IS NOT NULL AND NOT public.tfai_text_has_sin(r.note) THEN public.tfai_note_mask(r.note) END;
      CONTINUE WHEN v_account IS NULL OR (r.kind <> 'CLARIFY' AND r.line_count = 2 AND r.was = v_account AND r.was_note IS NOT DISTINCT FROM v_note);
    ELSE v_account := public.tfai_book_account(p_company, coalesce(p_user, r.set_by_id), 'CLARIFY'); v_note := NULL; END IF;
    v_lines := jsonb_build_array(jsonb_strip_nulls(r.bank - ARRAY['company_id', 'entry_id', 'line_no', 'debit_minor', 'credit_minor'] || CASE WHEN v_in THEN jsonb_build_object('debit_minor', r.debit_minor) ELSE jsonb_build_object('credit_minor', r.credit_minor) END),
      jsonb_strip_nulls(jsonb_build_object('account_id', v_account, CASE WHEN v_in THEN 'credit_minor' ELSE 'debit_minor' END, CASE WHEN v_in THEN r.debit_minor ELSE r.credit_minor END, 'note', v_note)));
    PERFORM public.tfai_entry_write(p_company, coalesce(p_user, r.set_by_id), jsonb_build_object('entry_no', r.entry_no, 'version_no', r.version_no, 'reason', CASE r.state WHEN 'MARKED' THEN 'No invoice: the purpose is known.' ELSE 'The mark No invoice ended.' END,
      'kind', CASE WHEN r.state <> 'MARKED' THEN 'CLARIFY' WHEN v_in THEN 'INCOME' ELSE 'COST' END, 'date', r.entry_date, 'description', r.description, 'origin', 'PROGRAM', 'lines', v_lines));
    n := n + 1;
  END LOOP;
  RETURN n;
END $fn$;

-- ---- what the pages show
CREATE FUNCTION public.tfai_bill_shown(f jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('currency', f -> 'currency', 'total', public.tfai_sale_money((f ->> 'total')::numeric, f ->> 'currency'), 'net', public.tfai_sale_money((f ->> 'net')::numeric, f ->> 'currency'), 'gst', public.tfai_sale_money(nullif((f ->> 'gst')::numeric, 0), f ->> 'currency'),
    'hst', public.tfai_sale_money((f ->> 'hst')::numeric, 'CAD'), 'hst_waits', f -> 'hst_waits', 'other', public.tfai_sale_money((f ->> 'other')::numeric, 'CAD'), 'owner', public.tfai_sale_money((f ->> 'owner')::numeric, 'CAD'),
    'cad', CASE WHEN f ? 'cad' THEN public.tfai_sale_money((f ->> 'value')::numeric, 'CAD') END, 'rate', f #> '{cad,rate}', 'rate_date', f #> '{cad,rate_date}', 'source', f #> '{cad,source}'))
$fn$;
-- the lines with the names of their accounts, their part in Canadian dollars and what is still asked
CREATE FUNCTION public.tfai_bill_lines_shown(p_company uuid, p_lines jsonb, p_figures jsonb, p_asks jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(z.value || jsonb_strip_nulls(jsonb_build_object('n', z.n, 'account_name', a.name, 'account_names', a.names, 'money', public.tfai_sale_money(((p_figures #>> ARRAY['lines', (z.n - 1)::text, 'cad']))::numeric, 'CAD'), 'asks', (SELECT q.value - 'given' FROM jsonb_array_elements(p_asks) q WHERE (q.value ->> 'line')::int = z.n))) ORDER BY z.n), '[]'::jsonb)
    FROM jsonb_array_elements(p_lines) WITH ORDINALITY z (value, n) LEFT JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = public.tfai_uuid(z.value ->> 'account')
$fn$;
CREATE FUNCTION public.tfai_bill_json(p_company uuid, r record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_strip_nulls(jsonb_build_object('id', r.id, 'side', r.side, 'kind', r.kind, 'no', r.no, 'ref', public.tfai_bill_number(r.no, NULL), 'number', r.number, 'state', r.state, 'version_no', r.version_no, 'customer', r.customer, 'customer_id', r.customer_id, 'date', r.doc_date, 'end', r.end_date,
    'open', CASE WHEN r.kind = 'BILL' AND r.state <> 'VOID' AND NOT r.content ? 'payer' THEN public.tfai_sale_money(r.open_minor, r.currency) END, 'paid', CASE WHEN r.paid_minor > 0 THEN public.tfai_sale_money(r.paid_minor, r.currency) END, 'credited', CASE WHEN r.credited_minor > 0 THEN public.tfai_sale_money(r.credited_minor, r.currency) END,
    'written_off', CASE WHEN r.written_minor > 0 THEN public.tfai_sale_money(r.written_minor, r.currency) END, 'paid_on', r.paid_on, 'source_id', coalesce(r.source_id::text, r.content #>> '{opening,source_id}'), 'opening', r.content #> '{opening,first}', 'missing', CASE WHEN r.source_id IS NULL AND NOT r.content ? 'opening' AND r.state <> 'VOID' THEN true END, 'joined', CASE WHEN r.content ? 'hand' THEN true END, 'payer', r.content -> 'payer', 'note', r.content -> 'note',
    'account', (SELECT jsonb_build_object('name', a.name, 'names', a.names) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = public.tfai_uuid(r.content #>> '{lines,0,account}')), 'lines_all', jsonb_array_length(r.content -> 'lines'),
    'entry_no', r.entry_no, 'origin', r.origin, 'reason', r.reason, 'by', public.tfai_person_name(r.set_by_id), 'at', r.set_at) || public.tfai_bill_shown(r.figures));
END $fn$;
-- the page of one supplier: what is owed, overdue, paid in the last year and paid ahead, with the bills and the payments
CREATE FUNCTION public.tfai_bill_party(p_company uuid, p_party uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c record; v_today date := public.tfai_today();
BEGIN
  SELECT x.id, x.name, x.state, x.content INTO c FROM public.tfai_trade_now(p_company, 'SUPPLIER') x WHERE x.id = p_party;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "customer"}'); END IF;
  RETURN (WITH b AS MATERIALIZED (SELECT x.* FROM public.tfai_bill_rows(p_company, 'EXPENSE', c.id, NULL) x WHERE x.state <> 'VOID'), y AS MATERIALIZED (SELECT x.* FROM public.tfai_settle_rows(p_company, 'EXPENSE', c.id, NULL) x WHERE x.state = 'POSTED')
    SELECT jsonb_build_object('customer', jsonb_strip_nulls(jsonb_build_object('id', c.id, 'name', c.name, 'state', c.state, 'email', c.content ->> 'email', 'phone', c.content ->> 'phone', 'contact', c.content ->> 'contact')),
      'sums', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('currency', k.code, 'open', public.tfai_sale_money(k.open, k.code), 'overdue', CASE WHEN k.late > 0 THEN public.tfai_sale_money(k.late, k.code) END, 'paid', public.tfai_sale_money(k.paid, k.code), 'credit', CASE WHEN k.credit > 0 THEN public.tfai_sale_money(k.credit, k.code) END)) ORDER BY k.code <> 'CAD', k.code), '[]'::jsonb)
                 FROM (SELECT z.code, coalesce((SELECT sum(b.open_minor) FROM b WHERE b.currency = z.code AND b.open_minor > 0), 0) AS open, coalesce((SELECT sum(b.open_minor) FROM b WHERE b.currency = z.code AND b.state = 'OVERDUE'), 0) AS late,
                              coalesce((SELECT sum(y.amount_minor) FROM y WHERE y.kind = 'PAYMENT' AND y.currency = z.code AND y.day > v_today - 365), 0) AS paid, coalesce((SELECT q.minor FROM public.tfai_settle_credit(p_company, c.id) q WHERE q.currency = z.code), 0) AS credit
                         FROM (SELECT b.currency AS code FROM b UNION SELECT y.currency FROM y UNION SELECT coalesce(c.content ->> 'currency', 'CAD')) z) k),
      'papers', (SELECT coalesce(jsonb_agg(public.tfai_bill_json(p_company, z) ORDER BY z.k), '[]'::jsonb) FROM (SELECT b.*, row_number() OVER (ORDER BY b.doc_date DESC, b.no DESC) AS k FROM b) z WHERE z.k <= 50), 'papers_all', (SELECT count(*) FROM b),
      'rows', (SELECT coalesce(jsonb_agg(public.tfai_settle_json(p_company, z) ORDER BY z.k), '[]'::jsonb) FROM (SELECT y.*, row_number() OVER (ORDER BY y.day DESC, y.no DESC) AS k FROM y) z WHERE z.k <= 50), 'rows_all', (SELECT count(*) FROM y)));
END $fn$;
CREATE FUNCTION public.tfai_bill_candidates(p_company uuid, p_twins jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'booking', x.booking, 'ref', x.ref, 'number', x.number, 'day', x.day, 'currency', x.currency, 'total', public.tfai_sale_money(x.minor, x.currency), 'customer', coalesce(t.name, x.says))) ORDER BY x.day, x.ref), '[]'::jsonb)
    FROM jsonb_array_elements(p_twins) q JOIN (SELECT b.id, NULL::boolean AS booking, public.tfai_bill_number(b.no, NULL) AS ref, b.number, b.day, b.currency, b.total_minor AS minor, b.party_id, NULL::text AS says FROM public.tfai_bill_now(p_company) b
        UNION ALL SELECT b.id, true, public.tfai_booking_number(b.no), NULL, b.day, b.currency, b.amount_minor, b.party_id, public.tfai_bank_says(coalesce(b.content ->> 'what', b.figures ->> 'says')) FROM public.tfai_booking_now(p_company) b) x ON x.id::text = q.value ->> 'id' LEFT JOIN public.tfai_trade_now(p_company, NULL) t ON t.id = x.party_id
$fn$;
CREATE FUNCTION public.tfai_bill_wait_json(p_company uuid, w record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_strip_nulls(jsonb_build_object('source_id', w.source_id, 'record_id', w.doc -> 'record_id', 'side', w.side, 'kind', CASE WHEN (w.doc ->> 'total')::numeric < 0 THEN 'CREDIT' ELSE 'BILL' END, 'state', w.state, 'why', w.why, 'customer', coalesce(w.head ->> 'name', w.doc ->> 'party'), 'number', w.doc -> 'number', 'date', w.doc -> 'issue', 'end', coalesce(w.head -> 'due', w.doc -> 'due'),
    'currency', w.doc -> 'cur', 'total', public.tfai_sale_money(abs((w.doc ->> 'total')::numeric), w.doc ->> 'cur'), 'asks', nullif(w.asks, '[]'::jsonb), 'faults', nullif(w.faults, '[]'::jsonb), 'candidates', CASE WHEN w.twins IS NOT NULL THEN public.tfai_bill_candidates(p_company, w.twins) END));
END $fn$;

-- what a person typed about a bill: for one by hand its fields, for a paper only what the paper does not say
CREATE FUNCTION public.tfai_bill_given(p jsonb, p_paper boolean) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := coalesce(p -> 'values', '{}'::jsonb); k text; v_keys text[] := CASE WHEN p_paper THEN '{lines,auto,payer,note,from,fresh}'::text[] ELSE '{supplier,number,day,due,amount,currency,tax,note,account,lines,fresh}' END;
BEGIN
  IF jsonb_typeof(v) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  SELECT z INTO k FROM jsonb_object_keys(v) z WHERE z <> ALL (v_keys) ORDER BY 1 LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', to_jsonb(v_keys))); END IF;
  IF v ->> 'fresh' IS DISTINCT FROM 'YES' THEN v := v - 'fresh'; END IF;
  IF v ->> 'auto' = 'YES' THEN v := v || '{"auto": "true"}'; ELSE v := v - 'auto'; END IF;
  IF v ? 'payer' THEN v := v || jsonb_build_object('payer', CASE WHEN coalesce(v ->> 'payer', '') IN ('', 'OPEN') THEN '{"what": "OPEN"}'::jsonb WHEN v ->> 'payer' = 'CASH' THEN '{"what": "CASH"}' ELSE jsonb_build_object('what', 'PERSON', 'person', v ->> 'payer') END); END IF;
  RETURN v;
END $fn$;
-- The form of a bill, worked out and not stored: a new one by hand, one that is booked (id), or a paper that waits (source).
CREATE FUNCTION public.tfai_bill_form(p_company uuid, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_bill; d jsonb; c record; v_side text := 'EXPENSE'; v_source uuid := public.tfai_uuid(p ->> 'source'); v_given jsonb; v_paper boolean; v_values jsonb; v_lines jsonb; v_net numeric; v_dec int; v_read jsonb; v_out boolean; v_payer jsonb; v_id uuid;
BEGIN
  IF p ? 'id' THEN
    SELECT x.* INTO b FROM public.tfai_bill_now(p_company) x WHERE x.id = public.tfai_uuid(p ->> 'id');
    IF b.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    v_source := b.source_id;
  END IF;
  v_paper := v_source IS NOT NULL;
  IF v_paper THEN
    d := public.tfai_bill_doc(p_company, v_source);
    IF d IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source"}'); END IF;
    v_side := d ->> 'side';
    IF b.id IS NULL THEN SELECT x.* INTO b FROM public.tfai_bill_of(p_company, v_source) x; END IF;
    IF (b.side, b.kind) IS DISTINCT FROM (v_side, CASE WHEN (d ->> 'total')::numeric < 0 THEN 'CREDIT' ELSE 'BILL' END) THEN b := NULL; END IF;
  ELSIF p ? 'source' THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source"}'); END IF;
  IF b.id IS NOT NULL THEN v_side := b.side; END IF;
  v_given := public.tfai_bill_given(p, v_paper); v_out := v_side = 'EXPENSE';
  SELECT * INTO c FROM public.tfai_bill_case(p_company, v_side, d, v_given, b, v_paper, NULL, false);
  v_id := (c.prior).id;
  SELECT x.exponent INTO v_dec FROM public.tfai_currency x WHERE x.code = coalesce(c.figures ->> 'currency', d ->> 'cur', 'CAD');
  v_lines := coalesce(CASE WHEN p #> '{values,lines}' IS NOT NULL AND c.content -> 'lines' IS NULL THEN p #> '{values,lines}' END, c.content -> 'lines', (c.prior).content -> 'lines', '[{}]');
  IF jsonb_typeof(v_lines) <> 'array' THEN v_lines := '[{}]'; END IF;
  v_payer := CASE WHEN c.content <> '{}'::jsonb THEN c.content -> 'payer' ELSE (c.prior).content -> 'payer' END;
  v_values := CASE WHEN v_paper THEN jsonb_strip_nulls(jsonb_build_object('note', c.content -> 'note', 'from', c.content -> 'from', 'payer', CASE v_payer ->> 'what' WHEN 'PERSON' THEN v_payer ->> 'person' WHEN 'CASH' THEN 'CASH' ELSE 'OPEN' END, 'auto', CASE WHEN c.content ->> 'lines_by' IS DISTINCT FROM 'PERSON' THEN 'YES' END))
    ELSE coalesce(b.content, '{}') - '{lines,lines_by,payer,payer_set}'::text[] || (c.content - '{lines,lines_by,payer,payer_set}'::text[]) || (coalesce(p -> 'values', '{}') - 'lines') END;
  -- what the paper says line by line, when its lines add up to the amount before tax
  IF v_paper AND v_out THEN
    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('note', left(public.tfai_note_mask(z.value ->> 'description'), 300), 'amount', public.tfai_minor_decimal((z.value ->> 'amount_minor')::bigint, x.currency))) ORDER BY z.n) INTO v_read FROM public.tfai_supplier_document x CROSS JOIN LATERAL jsonb_array_elements(coalesce(x.lines, '[]'::jsonb)) WITH ORDINALITY z (value, n)
     WHERE x.company_id = p_company AND x.id = (d ->> 'id')::uuid AND z.value ->> 'amount_minor' IS NOT NULL HAVING count(*) BETWEEN 2 AND 200 AND sum(abs((z.value ->> 'amount_minor')::numeric)) = (c.figures ->> 'net')::numeric AND sum(abs((z.value ->> 'amount_minor')::numeric)) = abs(sum((z.value ->> 'amount_minor')::numeric));
    IF (d ->> 'total')::numeric < 0 AND v_read IS NOT NULL THEN SELECT jsonb_agg(z.value || jsonb_build_object('amount', ltrim(z.value ->> 'amount', '-')) ORDER BY z.n) INTO v_read FROM jsonb_array_elements(v_read) WITH ORDINALITY z (value, n); END IF;
  END IF;
  v_net := (c.figures ->> 'net')::numeric - (SELECT coalesce(sum(CASE WHEN z.value ->> 'amount' ~ '^-?[0-9]{1,13}(\.[0-9]{1,4})?$' THEN (z.value ->> 'amount')::numeric END), 0) FROM jsonb_array_elements(v_lines) z WHERE jsonb_typeof(z.value) = 'object') * 10::numeric ^ v_dec;
  RETURN jsonb_strip_nulls(jsonb_build_object('side', v_side, 'paper', v_paper, 'id', v_id, 'source_id', v_source, 'doc', CASE WHEN v_paper THEN jsonb_build_object('source_id', v_source, 'record_id', d -> 'record_id') END, 'ref', CASE WHEN v_id IS NOT NULL THEN public.tfai_bill_number((c.prior).no, NULL) END, 'booked', CASE WHEN b.state = 'POSTED' THEN true END,
      'version_no', CASE WHEN b.state = 'POSTED' THEN b.version_no END, 'kind', coalesce(c.head ->> 'kind', b.kind, CASE WHEN (d ->> 'total')::numeric < 0 THEN 'CREDIT' ELSE 'BILL' END), 'state', c.state, 'why', c.why, 'number', coalesce(c.head ->> 'number', d ->> 'number'), 'customer', coalesce(c.head ->> 'name', d ->> 'party'),
      'customer_id', c.head -> 'party', 'date', coalesce(c.head ->> 'day', d ->> 'issue'), 'end', coalesce(c.head ->> 'due', d ->> 'due'), 'candidates', CASE WHEN c.why = 'JOIN' THEN public.tfai_bill_candidates(p_company, c.twins) END, 'joins', CASE WHEN v_id IS NOT NULL AND v_id IS DISTINCT FROM b.id THEN true END, 'takes', CASE WHEN c.yields IS NOT NULL THEN public.tfai_bill_candidates(p_company, jsonb_build_array(jsonb_build_object('id', c.yields))) -> 0 END,
      'left', CASE WHEN v_net IS NOT NULL THEN public.tfai_sale_money(round(v_net), c.figures ->> 'currency') END, 'paper_lines', v_read))
    || jsonb_build_object('values', v_values, 'lines', public.tfai_bill_lines_shown(p_company, v_lines, c.figures, coalesce(c.asks, '[]'::jsonb)), 'figures', public.tfai_bill_shown(c.figures))
    || CASE WHEN p ? 'values' THEN jsonb_build_object('faults', coalesce(c.faults, '[]'::jsonb) || CASE WHEN c.why = 'ASSET' THEN public.tfai_bill_asked(c.asks, false) ELSE '[]'::jsonb END) ELSE '{}'::jsonb END
    || jsonb_build_object('choices', jsonb_build_object(
      'suppliers', CASE WHEN NOT v_paper THEN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'name', x.name, 'account', x.account, 'currency', x.currency)) ORDER BY lower(x.name)), '[]'::jsonb) FROM (SELECT t.id, t.name, t.content ->> 'account' AS account, t.content ->> 'currency' AS currency FROM public.tfai_trade_now(p_company, 'SUPPLIER') t
                                                WHERE t.state = 'ACTIVE' OR t.id::text = v_values ->> 'supplier' ORDER BY lower(t.name) LIMIT 2000) x) END,
      'currencies', CASE WHEN NOT v_paper THEN (SELECT jsonb_agg(x.code ORDER BY x.code <> 'CAD', x.code <> 'USD', x.code) FROM public.tfai_currency x) END,
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names, 'group', a.grp, 'asset', CASE WHEN v_out THEN public.tfai_bill_asks(a) END)) ORDER BY array_position('{EXPENSE,INCOME,ASSET,LIABILITY}'::text[], a.grp), lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a
                    WHERE a.company_id = p_company AND a.special IS NULL AND a.grp = ANY (CASE WHEN v_out THEN '{EXPENSE,ASSET}'::text[] ELSE '{INCOME,LIABILITY}' END) AND (a.state = 'ACTIVE' OR a.id::text IN (SELECT z.value ->> 'account' FROM jsonb_array_elements(v_lines) z))),
      'persons', CASE WHEN v_paper THEN public.tfai_press_persons(p_company) END,
      'bills', CASE WHEN v_paper AND (d ->> 'total')::numeric < 0 AND c.head ? 'party' THEN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'number', x.number, 'day', x.doc_date, 'currency', x.currency, 'open', public.tfai_sale_money(x.open_minor, x.currency))) ORDER BY x.doc_date DESC, x.no DESC), '[]'::jsonb)
                    FROM public.tfai_bill_rows(p_company, v_side, (c.head ->> 'party')::uuid, NULL) x WHERE x.kind = 'BILL' AND x.state <> 'VOID' AND (x.open_minor > 0 OR x.id::text = c.content ->> 'from')) END));
END $fn$;

-- The list of the bills, those to pay, the papers that wait, one bill with everything that belongs to it, and the form.
CREATE FUNCTION public.tfai_bill_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_view text := coalesce(p ->> 'view', 'LIST'); v_state text := coalesce(p ->> 'state', 'ALL'); v_side text := coalesce(p ->> 'side', 'EXPENSE'); v_offset int := 0; v_q text := coalesce(lower(public.tfai_clean_line(p ->> 'q')), ''); v_party uuid := public.tfai_uuid(p ->> 'customer'); v_today date := public.tfai_today(); v_out jsonb; v jsonb; r record; v_entry bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_side NOT IN ('EXPENSE', 'INCOME') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "side", "allowed": ["EXPENSE", "INCOME"]}'); END IF;
  IF v_view NOT IN ('LIST', 'TOPAY', 'WAITS', 'FORM') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["LIST", "TOPAY", "WAITS", "FORM"]}'); END IF;
  IF v_state NOT IN ('ALL', 'OPEN', 'OVERDUE', 'PAID', 'CREDIT', 'MISSING', 'VOID') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state", "allowed": ["ALL", "OPEN", "OVERDUE", "PAID", "CREDIT", "MISSING", "VOID"]}'); END IF;
  IF p ? 'offset' THEN v_offset := public.tfai_int_field(p, 'offset', 0, 1000000); END IF;
  IF length(v_q) > 120 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "q", "max": 120}'); END IF;
  v_out := jsonb_build_object('view', v_view, 'side', v_side, 'today', v_today, 'may', public.tfai_line_confirm_right(p_company, p_user), 'own_books', public.tfai_sale_own_books(p_company));
  IF v_view = 'FORM' THEN
    v := v_out || public.tfai_bill_form(p_company, p);
    RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));
  END IF;

  IF p ? 'id' THEN
    SELECT x.* INTO r FROM public.tfai_bill_rows(p_company, NULL, NULL, coalesce(public.tfai_uuid(p ->> 'id'), '00000000-0000-0000-0000-000000000000')) x;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    v_out := v_out || jsonb_build_object('side', r.side, 'record', public.tfai_bill_json(p_company, r) || jsonb_strip_nulls(jsonb_build_object('lines', public.tfai_bill_lines_shown(p_company, r.content -> 'lines', r.figures, '[]'), 'lines_by', r.content -> 'lines_by', 'record_id', (public.tfai_invoice_reading(p_company, r.source_id)).id)),
      'settled', public.tfai_settle_of(p_company, r),
      'credits', (SELECT coalesce(jsonb_agg(public.tfai_bill_json(p_company, x) || jsonb_build_object('used', public.tfai_sale_money(k.minor, x.currency)) ORDER BY x.doc_date, x.no), '[]'::jsonb) FROM public.tfai_book_links(p_company, ARRAY[r.entry_no]) k JOIN public.tfai_bill_rows(p_company, r.side, NULL, NULL) x ON x.entry_no = k.entry_no WHERE k.kind = 'CREDIT_NOTE' AND r.kind = 'BILL'),
      'of', (SELECT jsonb_build_object('id', x.id, 'number', x.number) FROM public.tfai_bill_rows(p_company, r.side, NULL, public.tfai_uuid(r.content ->> 'from')) x WHERE r.content ? 'from' AND r.content ->> 'from' <> ''),
      'items', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line', i.value -> 'line', 'kind', i.value -> 'kind', 'item_id', i.value -> 'item_id', 'name', coalesce(e.content ->> 'name', e.content ->> 'party'), 'class', e.content -> 'tax_class', 'in_service', e.content -> 'in_service', 'from', e.content -> 'from', 'to', e.content -> 'to')) ORDER BY i.n), '[]'::jsonb)
                  FROM jsonb_array_elements(coalesce(r.figures -> 'items', '[]'::jsonb)) WITH ORDINALITY i (value, n) JOIN LATERAL (SELECT x.content, x.state FROM public.tfai_register_entry x WHERE x.company_id = p_company AND x.item_id = (i.value ->> 'item_id')::uuid ORDER BY x.version_no DESC LIMIT 1) e ON e.state = 'ACTIVE'),
      'entry', (SELECT jsonb_build_object('no', y.entry_no, 'day', y.entry_date, 'lines', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', a.name, 'names', a.names, 'debit', CASE WHEN l.debit_minor > 0 THEN public.tfai_sale_money(l.debit_minor, 'CAD') END, 'credit', CASE WHEN l.credit_minor > 0 THEN public.tfai_sale_money(l.credit_minor, 'CAD') END)) ORDER BY l.line_no)
                  FROM public.tfai_entry_line l JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = l.account_id WHERE l.company_id = p_company AND l.entry_id = y.id)) FROM public.tfai_entry y WHERE y.company_id = p_company AND y.entry_no = r.entry_no ORDER BY y.version_no DESC LIMIT 1),
      'history', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', x.version_no, 'state', x.state, 'day', x.day, 'end', x.due, 'number', x.number, 'source_id', x.source_id, 'reason', x.reason, 'by', public.tfai_person_name(x.set_by_id), 'at', x.set_at) || public.tfai_bill_shown(x.figures)) ORDER BY x.version_no DESC) FROM (SELECT z.* FROM public.tfai_bill z WHERE z.company_id = p_company AND z.id = r.id ORDER BY z.version_no DESC LIMIT 50) x));
    IF r.source_id IS NULL AND NOT r.content ? 'opening' AND r.state <> 'VOID' THEN
      v_out := v_out || jsonb_build_object('candidates', (SELECT coalesce(jsonb_agg(public.tfai_bill_wait_json(p_company, w) - 'candidates' ORDER BY w.doc ->> 'issue'), '[]'::jsonb) FROM public.tfai_bill_waiting(p_company, NULL) w WHERE w.twins @> jsonb_build_array(jsonb_build_object('id', r.id))));
    END IF;
    RETURN jsonb_strip_nulls(v_out) || jsonb_build_object('originals', public.tfai_originals(p_company, v_out));
  END IF;

  IF v_view = 'WAITS' THEN
    v := v_out || (WITH w AS MATERIALIZED (SELECT x.*, row_number() OVER (ORDER BY x.state = 'READY', x.doc ->> 'issue', x.source_id) AS k FROM public.tfai_bill_waiting(p_company, NULL) x WHERE x.side = v_side)
      SELECT jsonb_build_object('offset', v_offset, 'count', (SELECT count(*) FROM w), 'all', (SELECT count(*) FROM w), 'ready', (SELECT count(*) FROM w WHERE w.state = 'READY'), 'rows', coalesce(jsonb_agg(public.tfai_bill_wait_json(p_company, w) ORDER BY w.k), '[]'::jsonb)) FROM w WHERE w.k > v_offset AND w.k <= v_offset + 50);
    RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));
  END IF;

  IF v_view = 'TOPAY' THEN
    RETURN v_out || (WITH b AS MATERIALIZED (SELECT x.*, coalesce(x.end_date, x.doc_date) AS by_day, public.tfai_sale_in_cad(x.figures, x.open_minor) AS cad FROM public.tfai_bill_rows(p_company, v_side, NULL, NULL) x WHERE x.kind = 'BILL' AND x.open_minor > 0),
        t AS (SELECT b.*, CASE WHEN b.by_day < v_today THEN NULL ELSE date_trunc('week', b.by_day)::date END AS week, row_number() OVER (ORDER BY b.by_day, b.no) AS k FROM b)
      SELECT jsonb_build_object('offset', v_offset, 'count', (SELECT count(*) FROM b), 'all', (SELECT count(*) FROM b), 'sum', public.tfai_sale_money((SELECT coalesce(sum(b.cad), 0) FROM b), 'CAD'),
        'weeks', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('from', q.week, 'to', q.week + 6, 'late', CASE WHEN q.week IS NULL THEN true END, 'count', q.n, 'sum', public.tfai_sale_money(q.cad, 'CAD'))) ORDER BY q.week NULLS FIRST), '[]'::jsonb) FROM (SELECT t.week, count(*) AS n, sum(t.cad) AS cad FROM t GROUP BY t.week) q),
        'balances', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', a.name, 'names', a.names, 'special', a.special, 'balance', public.tfai_sale_money(q.balance, 'CAD'), 'minor', q.balance)) ORDER BY array_position('{BANK,CASH,CARD}'::text[], a.special), lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a CROSS JOIN LATERAL public.tfai_book_at(p_company, a.name, v_today) q
                       WHERE a.company_id = p_company AND a.special IN ('BANK', 'CARD', 'CASH') AND a.state = 'ACTIVE'),
        'recorded', (SELECT jsonb_build_object('count', count(*), 'sum', public.tfai_sale_money(coalesce(sum((s.figures ->> 'cad')::numeric), 0), 'CAD')) FROM public.tfai_settle_rows(p_company, v_side, NULL, NULL) s WHERE s.state = 'POSTED' AND s.kind = 'PAYMENT' AND s.line_id IS NULL),
        'rows', (SELECT coalesce(jsonb_agg(public.tfai_bill_json(p_company, t) || jsonb_strip_nulls(jsonb_build_object('week', t.week, 'by_day', t.by_day)) ORDER BY t.k), '[]'::jsonb) FROM t WHERE t.k > v_offset AND t.k <= v_offset + 50)));
  END IF;

  v := v_out || (WITH a AS MATERIALIZED (SELECT x.* FROM public.tfai_bill_rows(p_company, v_side, v_party, NULL) x),
      h AS MATERIALIZED (SELECT a.* FROM a WHERE CASE v_state WHEN 'ALL' THEN a.state <> 'VOID' WHEN 'OPEN' THEN a.open_minor > 0 WHEN 'PAID' THEN a.state IN ('PAID', 'CREDITED', 'WRITTEN_OFF') WHEN 'MISSING' THEN a.source_id IS NULL AND NOT a.content ? 'opening' AND a.state <> 'VOID' ELSE a.state = v_state END
              AND (v_q = '' OR position(v_q IN lower(concat_ws(' ', a.customer, a.number, public.tfai_bill_number(a.no, NULL), a.content ->> 'note', (SELECT string_agg(concat_ws(' ', l.value ->> 'note', l.value ->> 'tag', c.name), ' ') FROM jsonb_array_elements(a.content -> 'lines') l LEFT JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = public.tfai_uuid(l.value ->> 'account')),
                     public.tfai_sale_money(a.total_minor, a.currency), public.tfai_minor_decimal(a.total_minor, a.currency)))) > 0)),
      t AS (SELECT h.*, row_number() OVER (ORDER BY h.doc_date DESC, h.no DESC) AS k FROM h)
    SELECT jsonb_build_object('state', v_state, 'q', nullif(v_q, ''), 'offset', v_offset, 'customer', (SELECT jsonb_build_object('id', x.id, 'name', x.name) FROM public.tfai_trade_now(p_company, public.tfai_settle_who(v_side)) x WHERE x.id = v_party), 'count', (SELECT count(*) FROM h), 'all', (SELECT count(*) FROM a),
      'states', (SELECT jsonb_strip_nulls(jsonb_build_object('OPEN', nullif(count(*) FILTER (WHERE a.open_minor > 0), 0), 'OVERDUE', nullif(count(*) FILTER (WHERE a.state = 'OVERDUE'), 0), 'PAID', nullif(count(*) FILTER (WHERE a.state IN ('PAID', 'CREDITED', 'WRITTEN_OFF')), 0), 'CREDIT', nullif(count(*) FILTER (WHERE a.state = 'CREDIT'), 0),
                  'MISSING', nullif(count(*) FILTER (WHERE a.source_id IS NULL AND NOT a.content ? 'opening' AND a.state <> 'VOID'), 0), 'VOID', nullif(count(*) FILTER (WHERE a.state = 'VOID'), 0))) FROM a),
      'sums', (SELECT jsonb_build_object('open', public.tfai_sale_money(coalesce(sum(public.tfai_sale_in_cad(a.figures, a.open_minor)) FILTER (WHERE a.open_minor > 0), 0), 'CAD'), 'overdue', public.tfai_sale_money(coalesce(sum(public.tfai_sale_in_cad(a.figures, a.open_minor)) FILTER (WHERE a.state = 'OVERDUE'), 0), 'CAD'),
                  'soon', public.tfai_sale_money(coalesce(sum(public.tfai_sale_in_cad(a.figures, a.open_minor)) FILTER (WHERE a.open_minor > 0 AND coalesce(a.end_date, a.doc_date) BETWEEN v_today AND v_today + 7), 0), 'CAD'), 'missing', count(*) FILTER (WHERE a.source_id IS NULL AND NOT a.content ? 'opening' AND a.state <> 'VOID'), 'waits', (SELECT count(*) FROM public.tfai_bill_waiting(p_company, NULL) w WHERE w.side = v_side)) FROM a),
      'rows', coalesce(jsonb_agg(public.tfai_bill_json(p_company, t) ORDER BY t.k), '[]'::jsonb)) FROM t WHERE t.k > v_offset AND t.k <= v_offset + 50);
  RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));
END $fn$;

-- What a person does with a bill: record one whose paper will follow, change it, take it out, join it with its paper or part them again, and book a paper that waited.
CREATE FUNCTION public.tfai_bill_act_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_action text := p ->> 'action'; v_new uuid := public.tfai_uuid(p ->> 'new_id'); v_source uuid := public.tfai_uuid(p ->> 'source'); v_reason text; b public.tfai_bill; c record; v_given jsonb; v_faults jsonb; v jsonb := '{}'; v_id uuid; n int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF v_action IS NULL OR v_action NOT IN ('RECORD', 'CHANGE', 'VOID', 'JOIN', 'APART', 'BOOK') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["RECORD", "CHANGE", "VOID", "JOIN", "APART", "BOOK"]}'); END IF;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  IF (p ? 'source' AND v_source IS NULL) OR (v_action = 'JOIN' AND v_source IS NULL) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "source"}'); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, true);
  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));

  IF v_action = 'BOOK' THEN
    IF v_source IS NULL THEN
      n := public.tfai_bill_sync(p_company, p_user, NULL);
      RETURN jsonb_build_object('outcome', CASE WHEN n > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'action', v_action, 'count', n);
    END IF;
    v := public.tfai_bill_book(p_company, p_user, v_source, public.tfai_bill_given(p, true) || jsonb_strip_nulls(jsonb_build_object('form', true, 'reason', v_reason, 'apart', CASE WHEN p ->> 'apart' = 'true' THEN true END)), true);
    IF v ->> 'outcome' = 'OUT' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('reason', v ->> 'why')); END IF;
    v_id := public.tfai_uuid(v ->> 'id');
    IF v ? 'candidates' THEN v := v || jsonb_build_object('candidates', public.tfai_bill_candidates(p_company, v -> 'candidates')); END IF;

  ELSIF v_action = 'RECORD' THEN
    IF v_new IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_bill_now(p_company) x WHERE x.id = v_new) THEN v_id := v_new; v := '{"outcome": "UNCHANGED"}';  -- the button was pressed twice
    ELSE
      SELECT * INTO c FROM public.tfai_bill_plan(p_company, 'EXPENSE', NULL, public.tfai_bill_given(p, false), b);
      v_faults := c.faults || CASE WHEN c.why = 'ASSET' THEN public.tfai_bill_asked(c.asks, false) ELSE '[]'::jsonb END;
      v_faults := v_faults || public.tfai_booking_year(p_company, p_user, ARRAY[(c.head ->> 'day')::date], v_reason, false);
      IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
      PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[(c.head ->> 'day')::date], v_reason, true);
      b := public.tfai_bill_write(p_company, p_user, 'EXPENSE', b, v_new, c.head, c.content, c.figures, c.entry, NULL, NULL, 'PERSON');
      v_id := b.id; v := '{"outcome": "RECORDED"}';
      PERFORM public.tfai_bill_sync(p_company, p_user, NULL);  -- its paper may be waiting already
    END IF;

  ELSIF v_action = 'JOIN' AND EXISTS (SELECT 1 FROM public.tfai_booking_now(p_company) x WHERE x.id = public.tfai_uuid(p ->> 'id')) THEN  -- the paper of an entry without an invoice: the bill takes its place
    SELECT x.* INTO b FROM public.tfai_bill_of(p_company, v_source) x;
    IF b.state = 'POSTED' AND EXISTS (SELECT 1 FROM public.tfai_booking_now(p_company) x WHERE x.id = public.tfai_uuid(p ->> 'id') AND x.state = 'VOID') THEN v_id := b.id; v := '{"outcome": "UNCHANGED"}';
    ELSE
      v := public.tfai_bill_book(p_company, p_user, v_source, jsonb_strip_nulls(jsonb_build_object('join', p ->> 'id', 'reason', v_reason, 'form', true)), true); v_id := public.tfai_uuid(v ->> 'id');
      IF v ->> 'outcome' = 'OUT' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('reason', v ->> 'why')); END IF;
    END IF;

  ELSE
    SELECT x.* INTO b FROM public.tfai_bill_now(p_company) x WHERE x.id = public.tfai_uuid(p ->> 'id');
    IF b.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    v_id := b.id;
    IF v_action = 'VOID' AND b.state = 'VOID' THEN v := '{"outcome": "UNCHANGED"}';
    ELSIF v_action = 'JOIN' AND b.source_id = v_source THEN v := '{"outcome": "UNCHANGED"}';
    ELSE
      IF b.state = 'VOID' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_bill_number(b.no, b.number), 'state', b.state)); END IF;
      IF b.content ? 'opening' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_bill_number(b.no, b.number), 'state', b.state, 'reason', 'OPENING')); END IF;
      IF p ? 'version_no' AND public.tfai_int_field(p, 'version_no', 1, 1000000) IS DISTINCT FROM b.version_no THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', b.version_no)); END IF;
      IF v_action = 'JOIN' THEN
        IF b.source_id IS NOT NULL THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_bill_number(b.no, b.number), 'state', b.state, 'reason', 'JOIN')); END IF;
        v := public.tfai_bill_book(p_company, p_user, v_source, jsonb_strip_nulls(jsonb_build_object('join', b.id, 'reason', v_reason, 'form', true)), true);
        IF v ->> 'outcome' = 'OUT' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('reason', v ->> 'why')); END IF;
      ELSIF v_action IN ('VOID', 'APART') THEN
        IF v_action = 'VOID' AND b.source_id IS NOT NULL OR v_action = 'APART' AND NOT b.content ? 'hand' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_bill_number(b.no, b.number), 'state', b.state, 'reason', v_action)); END IF;
        IF length(coalesce(v_reason, '')) < 3 THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'))); END IF;
        PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[b.day], v_reason, true);
        IF v_action = 'VOID' THEN b := public.tfai_bill_void(p_company, p_user, b, v_reason); v := '{"outcome": "RECORDED"}';
        ELSE v := public.tfai_bill_book(p_company, p_user, b.source_id, jsonb_build_object('apart', true, 'reason', v_reason, 'form', true), true) - 'id'; END IF;
      ELSE  -- CHANGE
        v_given := public.tfai_bill_given(p, b.source_id IS NOT NULL);
        SELECT * INTO c FROM public.tfai_bill_plan(p_company, b.side, CASE WHEN b.source_id IS NOT NULL THEN public.tfai_bill_doc(p_company, b.source_id) END, v_given, b);
        IF c.state = 'OUT' THEN PERFORM public.tfai_refuse('E-BILL-STATE', jsonb_build_object('number', public.tfai_bill_number(b.no, b.number), 'reason', c.why)); END IF;
        v_faults := c.faults || CASE WHEN c.why = 'ASSET' THEN public.tfai_bill_asked(c.asks, false) ELSE '[]'::jsonb END;
        IF v_faults = '[]'::jsonb AND c.content = b.content AND c.figures = b.figures - 'items' AND (c.head ->> 'due') IS NOT DISTINCT FROM b.due::text THEN v := '{"outcome": "UNCHANGED"}';
        ELSE
          IF length(coalesce(v_reason, '')) < 3 THEN v_faults := v_faults || public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'); END IF;
          IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
          PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[b.day, (c.head ->> 'day')::date], v_reason, true);
          IF b.source_id IS NOT NULL THEN v := public.tfai_bill_book(p_company, p_user, b.source_id, v_given || jsonb_build_object('reason', v_reason, 'form', true), true);
          ELSE b := public.tfai_bill_write(p_company, p_user, b.side, b, b.id, c.head, c.content, c.figures, c.entry, NULL, v_reason, 'PERSON'); v := '{"outcome": "RECORDED"}'; PERFORM public.tfai_bill_sync(p_company, p_user, NULL); END IF;
        END IF;
      END IF;
    END IF;
  END IF;
  RETURN (v - '{id,no,number,kind,entry_no}'::text[]) || jsonb_strip_nulls(jsonb_build_object('action', v_action, 'record', (SELECT public.tfai_bill_json(p_company, x) FROM public.tfai_bill_rows(p_company, NULL, NULL, v_id) x WHERE v_id IS NOT NULL)));
END $fn$;
CREATE FUNCTION public.tfai_tool_bill_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_bill_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_bill_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_bill_act_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- ---- functions that were there before
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  -- the reason of a change is read before the entry is written: inside the statement it was asked of a new entry as well, because the planner works out a call with constant arguments first
  ['public.tfai_entry_write(uuid,bigint,jsonb)', $a$  o public.tfai_entry;$a$, $a$  o public.tfai_entry;
  v_reason text;$a$],
  ['public.tfai_entry_write(uuid,bigint,jsonb)', $a$  INSERT INTO public.tfai_entry (company_id, entry_no,$a$, $a$  IF o.id IS NOT NULL THEN v_reason := public.tfai_note_text(p, 'reason', 400); END IF;
  INSERT INTO public.tfai_entry (company_id, entry_no,$a$],
  ['public.tfai_entry_write(uuid,bigint,jsonb)', $a$CASE WHEN o.id IS NOT NULL THEN public.tfai_note_text(p, 'reason', 400) END,$a$, $a$v_reason,$a$],
  -- the decision on an invoice and its entry are one step
  ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)', $a$  v_other date;
BEGIN$a$, $a$  v_other date;
  v_bill jsonb;
BEGIN$a$],
  ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$],
  ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)', $a$  -- the reports read the last check of a year: every check that can hold this invoice, or the payment it leaves free, is made again$a$, $a$  IF NOT p ? 'later' THEN v_bill := public.tfai_bill_book(p_company, p_user, v_source, jsonb_strip_nulls(jsonb_build_object('asset', p -> 'asset', 'reason', v_reason)), NOT p ? 'in_list'); END IF;
  -- the reports read the last check of a year: every check that can hold this invoice, or the payment it leaves free, is made again$a$],
  ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)', $a$'number', v_number, 'change', v_change, 'fiscal_year', public.tfai_fiscal_year_no(per)));$a$, $a$'number', v_number, 'change', v_change, 'fiscal_year', public.tfai_fiscal_year_no(per), 'bill', v_bill - '{asks,faults,candidates}'::text[]));$a$],
  ['public.tfai_tool_invoice_mark(jsonb)', $a$p - ARRAY['in_list', 'finding']$a$, $a$p - ARRAY['in_list', 'finding', 'later']$a$],
  ['public.tfai_invoice_accept_list_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$],
  -- an answer about a cost changes its bill
  ['public.tfai_invoice_answer_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$],
  ['public.tfai_invoice_answer_do(uuid,bigint,jsonb)', $a$  PERFORM public.tfai_audit(p_company, p_user, 'INVOICES_ANSWERED',$a$, $a$  PERFORM public.tfai_bill_answered(p_company, p_user, v_side, p -> 'answers');
  PERFORM public.tfai_audit(p_company, p_user, 'INVOICES_ANSWERED',$a$],
  ['public.tfai_supdoc_classify_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtext('tfai_supplier_document:' || d.id));$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtext('tfai_supplier_document:' || d.id));$a$],
  ['public.tfai_supdoc_classify_do(uuid,bigint,jsonb)', $a$  RETURN public.tfai_supdoc_json(p_company, d.id);$a$, $a$  PERFORM public.tfai_bill_book(p_company, p_user, d.source_id, jsonb_build_object('reason', coalesce(nullif(v_reason, ''), 'The use of the bill was worked out again.')), false);
  RETURN public.tfai_supdoc_json(p_company, d.id);$a$],
  -- "Match invoices": the bill, then its payment
  ['public.tfai_invoice_press_confirm_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));$a$],
  ['public.tfai_invoice_press_confirm_do(uuid,bigint,jsonb)', $a$'source_id', v_id, 'in_list', true, 'account', r -> 'account'$a$, $a$'source_id', v_id, 'in_list', true, 'later', true, 'account', r -> 'account'$a$],
  ['public.tfai_invoice_press_confirm_do(uuid,bigint,jsonb)', $a$        t_docs := t_docs || jsonb_build_array(jsonb_build_object('key', r -> 'key',$a$, $a$        IF d ? 'source_id' THEN PERFORM public.tfai_bill_book(p_company, p_user, (d ->> 'source_id')::uuid, jsonb_strip_nulls(jsonb_build_object('reason', r -> 'reason')) || CASE WHEN r ->> 'payment' = 'BANK' THEN public.tfai_booking_press(p_company, (d ->> 'source_id')::uuid, r -> 'lines') ELSE '{}'::jsonb END, true); END IF;
        t_docs := t_docs || jsonb_build_array(jsonb_build_object('key', r -> 'key',$a$],
  ['public.tfai_invoice_press_confirm_do(uuid,bigint,jsonb)', $a$      IF v_new <> '{}' THEN PERFORM public.tfai_line_confirm_write(p_company, p_user, 'PERSON', v_new); END IF;$a$, $a$      IF v_new <> '{}' THEN PERFORM public.tfai_line_confirm_write(p_company, p_user, 'PERSON', v_new); END IF;
      PERFORM public.tfai_bill_press(p_company, p_user, k.rows, t_docs, t_lines);$a$],
  -- the invoice check knows which papers the ledger here holds
  ['public.tfai_invoice_documents(uuid,text,date,date)', $a$  u record;  -- what the bill is for, WP-17$a$, $a$  u record;  -- what the bill is for, WP-17
  v_booked uuid[] := '{}';
  v_things uuid[] := '{}';  -- of these, the bills that were entered as something the company uses for years$a$],
  ['public.tfai_invoice_documents(uuid,text,date,date)', $a$  g := public.tfai_gst_registration(p_company);$a$, $a$  g := public.tfai_gst_registration(p_company);
  IF public.tfai_sale_own_books(p_company) THEN v_booked := ARRAY(SELECT x.source_id FROM public.tfai_bill_now(p_company) x WHERE x.side = p_side AND x.state = 'POSTED' AND x.source_id IS NOT NULL);
    v_things := ARRAY(SELECT x.source_id FROM public.tfai_bill_now(p_company) x WHERE x.source_id = ANY (v_booked) AND x.figures -> 'items' @> '[{"kind": "ASSET"}]'); END IF;$a$],
  ['public.tfai_invoice_documents(uuid,text,date,date)', $a$CASE WHEN d.class = 'ASSET_ACQUISITION' THEN 'ASSET'$a$, $a$CASE WHEN d.class = 'ASSET_ACQUISITION' OR d.source_id = ANY (v_things) THEN 'ASSET'$a$],
  ['public.tfai_invoice_documents(uuid,text,date,date)', $a$CASE WHEN d.made THEN '{"made": true}'::jsonb ELSE '{}'::jsonb END;$a$, $a$CASE WHEN d.made THEN '{"made": true}'::jsonb ELSE '{}'::jsonb END || CASE WHEN d.source_id = ANY (v_booked) THEN '{"booked": true}'::jsonb ELSE '{}'::jsonb END;$a$],
  -- a file that is taken out or gets another kind takes its bill along
  ['public.tfai_inbox_change_do(uuid,bigint,jsonb)', $a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$, $a$  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$],
  ['public.tfai_inbox_change_do(uuid,bigint,jsonb)', $a$  -- the last check of every year that could hold these invoices or payments is made again$a$, $a$  FOREACH v_sid IN ARRAY v_src LOOP PERFORM public.tfai_bill_book(p_company, p_user, v_sid, jsonb_strip_nulls(jsonb_build_object('reason', v_reason)), true); END LOOP;
  -- the last check of every year that could hold these invoices or payments is made again$a$],
  -- a record that a bill or a payment names is not deleted
  ['public.tfai_trade_use(uuid,uuid)', $a$UNION SELECT s.id FROM s WHERE s.customer_id = p_id UNION$a$, $a$UNION SELECT coalesce(b.source_id, b.id) FROM public.tfai_bill b WHERE b.company_id = p_company AND b.party_id = p_id UNION SELECT k.id FROM public.tfai_booking k WHERE k.company_id = p_company AND k.party_id = p_id UNION SELECT s.id FROM s WHERE s.customer_id = p_id UNION$a$],
  ['public.tfai_trade_use(uuid,uuid)', $a$(SELECT count(DISTINCT i.source_id) FROM public.tfai_supplier_document i WHERE i.company_id = p_company AND i.supplier_key IN (SELECT k.name_key FROM k) AND public.tfai_invoice_state(p_company, i.source_id) = 'ACCEPTED')$a$, $a$(SELECT count(*) FROM (SELECT i.source_id FROM public.tfai_supplier_document i WHERE i.company_id = p_company AND i.supplier_key IN (SELECT k.name_key FROM k) AND public.tfai_invoice_state(p_company, i.source_id) = 'ACCEPTED'
                                                UNION SELECT coalesce(b.source_id, b.id) FROM public.tfai_bill b WHERE b.company_id = p_company AND b.party_id = p_id UNION SELECT y.id FROM public.tfai_payment y WHERE y.company_id = p_company AND y.party_id = p_id UNION SELECT b.id FROM public.tfai_booking b WHERE b.company_id = p_company AND b.party_id = p_id) q)$a$],
  ['public.tfai_home_waits(uuid)', $a$'sale_reminders', (SELECT count(*) FROM public.tfai_sale_reminders(p_company))$a$, $a$'sale_reminders', (SELECT count(*) FROM public.tfai_sale_reminders(p_company)), 'bills_wait', (SELECT count(*) FROM public.tfai_bill_waiting(p_company, NULL))$a$],
  ['public.tfai_calendar_step(jsonb,text,jsonb)', $a$    PERFORM public.tfai_sale_due();$a$, $a$    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || b.company_id, 0)) FROM (SELECT DISTINCT y.company_id FROM public.tfai_book y WHERE y.source = 'OWN' ORDER BY 1) b;  -- the bills need it below, and it comes before the locks of the sales and the calendars
    PERFORM public.tfai_sale_due();$a$],
  ['public.tfai_calendar_step(jsonb,text,jsonb)', $a$    PERFORM public.tfai_bank_due();$a$, $a$    PERFORM public.tfai_bill_due();
    PERFORM public.tfai_bank_due();$a$],
  ['public.tfai_call_entry_app(jsonb,text,text)', $a$'customer_statement'$a$, $a$'customer_statement', 'bill_list', 'bill_do'$a$],
  ['public.tfai_log_rule(text,jsonb)', $a$      ('SETTLED', 'EVENT', false,$a$, $a$      ('BILL_BOOKED', 'EVENT', false, CASE d ->> 'kind' WHEN 'CREDIT' THEN 'Credit note ' WHEN 'BILL' THEN CASE d ->> 'side' WHEN 'INCOME' THEN 'Invoice ' ELSE 'Bill ' END ELSE '' END || coalesce(d ->> 'number', '') || CASE WHEN d ->> 'version_no' = '1' THEN ' entered in the ledger.' ELSE ' changed in the ledger.' END),
      ('BILL_JOINED', 'EVENT', false, 'The paper of bill ' || coalesce(d ->> 'number', '') || ' arrived and was joined with it.'),
      ('BILL_TAKEN_OUT', 'EVENT', false, CASE d ->> 'kind' WHEN 'CREDIT' THEN 'Credit note ' WHEN 'BILL' THEN CASE d ->> 'side' WHEN 'INCOME' THEN 'Invoice ' ELSE 'Bill ' END ELSE '' END || coalesce(d ->> 'number', '') || ' taken out of the ledger.'),
      ('SETTLED', 'EVENT', false,$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(bill_|tool_bill_|line_costs)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_bill_|bill_(list|act)_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET params = params || '{asset}'::text[], types = types || '{"asset": {"type": "object"}}', description = description || ' In a company that keeps its books here the invoice is entered in the ledger in the same step; asset holds class and in_service (the first day of use) when its account is for things that are used for years.' WHERE name = 'invoice_mark';
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('bill_list', 'tfai_tool_bill_list', true, 'DENY_BILL_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{side,view,state,q,offset,customer,id,source,values}', '{"offset": {"type": "integer"}, "values": {"type": "object"}}', 'READ', 'ANY',
   'The bills in the ledger of the company: side EXPENSE those of suppliers (default), side INCOME invoices to customers that came as files. view LIST (state ALL, OPEN, OVERDUE, PAID, CREDIT, MISSING for bills whose paper is still to come, VOID; q; customer), TOPAY (what is open by week, beside the balances of the bank accounts), WAITS (accepted papers that are not in the ledger yet, and why), FORM (counts what a person would record and stores nothing; id, source or a new bill). With id: one bill with its lines, payments, credit notes, assets, entry and history.'),
  ('bill_do', 'tfai_tool_bill_do', true, 'DENY_BILL_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,id,version_no,new_id,source,values,reason,apart}', '{"version_no": {"type": "integer"}, "values": {"type": "object"}, "apart": {"type": "boolean"}}', 'NO', 'ANY',
   'Only for a person in the web app: record a bill of a supplier whose paper will follow (RECORD), change the lines, account or person of a bill (CHANGE), take one out (VOID), join it with its paper (JOIN) or part them again (APART), and enter an accepted paper that waited in the ledger (BOOK).');
