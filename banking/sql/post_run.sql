-- TFAI-DEC-NEXT-007, block 7.4 (R-263 to R-265): all transactions of the books in one list, and the entries that a person makes without an invoice: money in, money out, moved between own accounts,
-- paid by a person for the company, and journals. An entry of this kind can come from a bank line or be written by hand and find its bank line later; it can be split into parts, changed, taken out and copied,
-- and many at once can get a purpose. It never replaces an invoice: when the paper comes later, the entry gives way to the bill and its payment.
-- Every entry goes through tfai_entry_write, like all others. A person decides; an AI can only propose the purpose of a waiting bank line.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- small parts
-- the words of a bank line without its numbers and dates: two lines of the same shop have the same key
CREATE FUNCTION public.tfai_booking_key(p_text text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT nullif(btrim(left(btrim(regexp_replace(upper(coalesce(p_text, '')), '[^[:alpha:]]+', ' ', 'g')), 60)), '')
$fn$;
-- which entry a bank line stands in, when a person made that entry
CREATE FUNCTION public.tfai_booking_lines(p_company uuid) RETURNS TABLE (line_id uuid, id uuid, kind text, side int, own boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (z.value ->> 'line')::uuid, b.id, b.kind, (z.value ->> 'side')::int, coalesce((z.value ->> 'own')::boolean, false) FROM public.tfai_booking_now(p_company) b CROSS JOIN LATERAL jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) z WHERE b.state = 'POSTED'
$fn$;
-- the one entry of money in or out that holds these lines; NULL when there is none or more than one
CREATE FUNCTION public.tfai_booking_of(p_company uuid, p_lines uuid[]) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT min(z.id::text)::uuid FROM public.tfai_booking_lines(p_company) z WHERE z.line_id = ANY (p_lines) AND z.kind IN ('IN', 'OUT') HAVING count(DISTINCT z.id) = 1
$fn$;
-- the account of the company towards a person who paid something for it
CREATE FUNCTION public.tfai_booking_person(p_company uuid, p_key text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_key LIKE 'EMPLOYEE:%' THEN 'STAFF' ELSE coalesce((SELECT z.account_id::text FROM public.tfai_register_now(p_company, 'SHAREHOLDER') s JOIN public.tfai_book_accounts(p_company) z ON lower(btrim(s.content ->> 'account')) IN (lower(z.account), lower(z.name))
    JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = z.account_id AND c.state = 'ACTIVE' AND c.special = 'PERSON' WHERE p_key = 'SHAREHOLDER:' || s.item_id ORDER BY z.account_id LIMIT 1), 'OWNER') END
$fn$;
-- what the earlier books left on "To be clarified" (R-269): then, and only then, a journal may use that account to clear the amount
CREATE FUNCTION public.tfai_clarify_opening(p_company uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_entry e JOIN public.tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id JOIN public.tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id AND a.special = 'CLARIFY'
    WHERE e.company_id = p_company AND e.kind = 'OPENING' AND e.state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = e.company_id AND n.entry_no = e.entry_no AND n.version_no > e.version_no))
$fn$;
-- An account that a person chose. MONEY: where the money went in or out. PART: what it was for. JOURNAL: a line of a journal.
CREATE FUNCTION public.tfai_booking_account(p_company uuid, p_field text, p_rule text, p_use text, p_value jsonb, OUT a public.tfai_chart_account, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t text;
BEGIN
  IF jsonb_typeof(p_value) = 'string' THEN
    SELECT c.* INTO a FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(p_value #>> '{}') AND c.state = 'ACTIVE' AND (p_use <> 'MONEY' OR c.special IN ('BANK', 'CARD', 'CASH'));
  END IF;
  IF a.id IS NULL THEN t := CASE p_use WHEN 'MONEY' THEN 'Choose the account of the money.' ELSE 'Choose an account.' END;
  ELSIF p_use <> 'MONEY' THEN
    IF a.special IN ('RECEIVABLE', 'PAYABLE') OR a.purpose IN ('SUPPLIER_CREDIT', 'DEPOSIT') OR a.id IN (SELECT public.tfai_book_deposits(p_company)) OR a.id IN (SELECT public.tfai_book_ahead(p_company)) THEN t := 'This account is kept by the invoices and bills. Record a payment instead.';
    ELSIF a.special = 'CLARIFY' AND NOT (p_use = 'JOURNAL' AND public.tfai_clarify_opening(p_company)) THEN t := 'Choose the account that the money is for.';
    ELSIF p_use = 'PART' AND a.special IN ('BANK', 'CARD', 'CASH') THEN t := 'Use "Moved between accounts" for money between own accounts.';
    ELSIF p_use = 'PART' AND a.special = 'RETAINED' THEN t := 'Choose another account. The retained earnings follow from the years before.'; END IF;
  END IF;
  faults := CASE WHEN t IS NOT NULL THEN public.tfai_trade_fault(p_field, p_rule, t) ELSE '[]'::jsonb END;
END $fn$;
-- the files that a person adds to an entry, at most 20 (R-263)
CREATE FUNCTION public.tfai_booking_files(p_company uuid, p_value jsonb, OUT v jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  faults := '[]';
  IF jsonb_typeof(p_value) <> 'array' OR jsonb_array_length(p_value) > 100 THEN faults := public.tfai_trade_fault('files', 'F-501', 'A list is expected.'); RETURN; END IF;
  SELECT jsonb_agg(z.id ORDER BY z.n) INTO v FROM (SELECT lower(x.value) AS id, min(x.n) AS n FROM jsonb_array_elements_text(p_value) WITH ORDINALITY x (value, n) WHERE coalesce(x.value, '') <> '' GROUP BY 1) z;
  IF jsonb_array_length(v) > 20 THEN faults := public.tfai_trade_fault('files', 'F-501', 'At most 20 files.'); v := NULL;
  ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v) z WHERE NOT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(z.value))) THEN faults := public.tfai_trade_fault('files', 'F-501', 'Choose a file of the list.'); v := NULL; END IF;
END $fn$;

-- ---- the parts of an amount
-- Each part has its account, its amount with the tax in it, and may have a tax, a tag, a note, the months of a cost, and what the register of assets needs. One part may stay without an amount and takes the rest.
CREATE FUNCTION public.tfai_booking_parts(p_company uuid, p_kind text, p_parts jsonb, p_currency text, p_want numeric, p_line boolean, OUT parts jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l jsonb; o jsonb; f record; c record; r record; v jsonb; x jsonb; a public.tfai_chart_account; t text; b text; n int := 0; v_dec int; v_sum numeric := 0; v_rest int; q numeric; g numeric; v_in boolean := p_kind = 'IN';
BEGIN
  parts := '[]'; faults := '[]';
  SELECT k.exponent INTO v_dec FROM public.tfai_currency k WHERE k.code = p_currency; v_dec := coalesce(v_dec, 2);
  IF p_parts IS NULL OR jsonb_typeof(p_parts) <> 'array' THEN faults := public.tfai_trade_fault('parts', 'F-505', 'A list is expected.'); RETURN; END IF;
  IF jsonb_array_length(p_parts) = 0 THEN faults := public.tfai_trade_fault('parts', 'F-505', 'Add at least one part.'); RETURN; END IF;
  IF jsonb_array_length(p_parts) > 50 THEN faults := public.tfai_trade_fault('parts', 'F-505', 'At most 50 parts.'); RETURN; END IF;
  FOR l IN SELECT z.value FROM jsonb_array_elements(p_parts) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    n := n + 1; b := 'parts_' || n || '_'; o := '{}';
    IF jsonb_typeof(l) <> 'object' THEN faults := faults || public.tfai_trade_fault(b || 'account', 'F-505', 'A list is expected.'); parts := parts || jsonb_build_array(o); CONTINUE; END IF;
    SELECT * INTO c FROM public.tfai_booking_account(p_company, b || 'account', 'F-505', 'PART', l -> 'account');
    a := c.a; faults := faults || c.faults;
    IF a.id IS NOT NULL THEN o := jsonb_build_object('account', a.id); END IF;
    FOR f IN SELECT * FROM (VALUES (1, 'tax', CASE WHEN v_in THEN 'CHOICE:0,5,13,14,15,AMOUNT' ELSE 'CHOICE:5,13,14,15,AMOUNT' END, 'F-501'), (2, 'tag', 'LINE:60', 'F-506'), (3, 'note', 'NOTE:300', 'F-505'), (4, 'from', 'DATE', 'F-520'), (5, 'to', 'DATE', 'F-520'), (6, 'category', 'CHOICE:COMPUTER,EQUIPMENT,FURNITURE,VEHICLE,SOFTWARE,LEASEHOLD,OTHER', 'F-520'),
        (7, 'class', 'LINE:6', 'F-520'), (8, 'in_service', 'DATE', 'F-520'), (9, 'name', 'LINE:120', 'F-520')) z (k, field, spec, rule) ORDER BY z.k LOOP
      CONTINUE WHEN NOT l ? f.field;
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, b || f.field, f.spec, f.rule, l -> f.field) z;
      faults := faults || x;
      IF v IS NOT NULL AND v #>> '{}' <> '' THEN o := o || jsonb_build_object(f.field, v); END IF;
    END LOOP;
    t := public.tfai_clean_line(l ->> 'amount');
    IF coalesce(t, '') = '' THEN
      IF v_rest IS NOT NULL THEN faults := faults || public.tfai_trade_fault(b || 'amount', 'F-505', 'Enter the amount. Only one part can take the rest.'); ELSE v_rest := n; END IF;
    ELSE
      q := public.tfai_sale_number(regexp_replace(t, '^[-−] ?', ''), v_dec);
      IF q IS NULL THEN faults := faults || public.tfai_trade_fault(b || 'amount', 'F-505', CASE v_dec WHEN 0 THEN 'Enter an amount without decimals, for example 120.' ELSE 'Enter an amount, for example 120.00.' END);
      ELSIF q = 0 THEN faults := faults || public.tfai_trade_fault(b || 'amount', 'F-505', 'A part cannot be 0.00.');
      ELSE
        q := round(CASE WHEN t ~ '^[-−]' THEN -q ELSE q END * 10::numeric ^ v_dec); v_sum := v_sum + q;
        o := o || jsonb_build_object('amount', public.tfai_minor_decimal(q::bigint, p_currency));
      END IF;
    END IF;
    IF o ? 'from' <> o ? 'to' AND NOT faults::text LIKE '%"' || b || 'from"%' AND NOT faults::text LIKE '%"' || b || 'to"%' THEN faults := faults || public.tfai_trade_fault(b || CASE WHEN o ? 'from' THEN 'to' ELSE 'from' END, 'F-520', 'Enter the first and the last day.');
    ELSIF o ? 'from' AND o ? 'to' THEN
      IF o ->> 'to' < o ->> 'from' THEN faults := faults || public.tfai_trade_fault(b || 'to', 'F-520', 'The last day is before the first day.');
      ELSIF (o ->> 'to')::date > (o ->> 'from')::date + 3660 THEN faults := faults || public.tfai_trade_fault(b || 'to', 'F-520', 'At most ten years.');
      ELSIF a.id IS NOT NULL AND a.grp <> (CASE WHEN v_in THEN 'INCOME' ELSE 'EXPENSE' END) THEN faults := faults || public.tfai_trade_fault(b || 'from', 'F-520', CASE WHEN v_in THEN 'Only income can be spread over months.' ELSE 'Only a cost can be spread over months.' END);
      ELSIF o ->> 'amount' ~ '^-' THEN faults := faults || public.tfai_trade_fault(b || 'from', 'F-520', 'Only an amount above 0.00 can be spread over months.'); END IF;
    END IF;
    IF o ? 'class' AND o ->> 'class' !~ '^[0-9]{1,2}(\.[0-9])?$' THEN faults := faults || public.tfai_trade_fault(b || 'class', 'F-520', 'Enter the class as a number, for example 50 or 14.1.'); END IF;
    IF a.id IS NULL OR v_in OR public.tfai_bill_asks(a) IS NULL THEN o := o - '{category,class,in_service,name}'::text[]; END IF;
    parts := parts || jsonb_build_array(o);
  END LOOP;

  IF p_want IS NOT NULL AND NOT faults::text ~ '"parts_[0-9]+_amount"' THEN
    IF v_rest IS NOT NULL THEN
      IF p_want - v_sum = 0 THEN faults := faults || public.tfai_trade_fault('parts_' || v_rest || '_amount', 'F-505', 'Nothing is left for this part.');
      ELSIF p_want - v_sum < 0 THEN faults := faults || public.tfai_trade_fault('parts_' || v_rest || '_amount', 'F-505', 'The other parts are ' || public.tfai_bill_money(v_sum - p_want, p_currency) || ' above the amount.');
      ELSE parts := jsonb_set(parts, ARRAY[(v_rest - 1)::text, 'amount'], to_jsonb(public.tfai_minor_decimal((p_want - v_sum)::bigint, p_currency))); END IF;
    ELSIF v_sum <> p_want THEN
      faults := faults || public.tfai_trade_fault('parts', 'F-505', 'The parts add up to ' || public.tfai_bill_money(v_sum, p_currency) || ', the ' || CASE WHEN p_line THEN 'line' ELSE 'amount' END || ' is ' || public.tfai_bill_money(p_want, p_currency) || '.');
    END IF;
  END IF;

  -- a tax that was typed, and a thing that is used for years
  FOR r IN SELECT z.value AS l, z.n FROM jsonb_array_elements(parts) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    b := 'parts_' || r.n || '_'; q := (r.l ->> 'amount')::numeric * 10::numeric ^ v_dec;
    IF r.l ->> 'tax' = 'AMOUNT' THEN
      g := round(public.tfai_sale_number(regexp_replace(public.tfai_clean_line(p_parts -> (r.n - 1)::int ->> 'gst'), '^[-−] ?', ''), v_dec) * 10::numeric ^ v_dec);
      IF coalesce(g, 0) <= 0 THEN faults := faults || public.tfai_trade_fault(b || 'gst', 'F-501', 'Enter the amount of the GST/HST.');
      ELSIF g >= abs(q) THEN faults := faults || public.tfai_trade_fault(b || 'gst', 'F-501', 'The GST/HST is part of the amount and must be lower.');
      ELSIF q IS NOT NULL THEN parts := jsonb_set(parts, ARRAY[(r.n - 1)::text, 'gst'], to_jsonb(public.tfai_minor_decimal((sign(q) * g)::bigint, p_currency))); END IF;
    END IF;
    IF NOT v_in AND coalesce(q, 1) > 0 THEN
      SELECT public.tfai_bill_asks(k) INTO x FROM public.tfai_chart_account k WHERE k.company_id = p_company AND k.id = public.tfai_uuid(r.l ->> 'account');
      IF x IS NOT NULL AND NOT r.l ? 'in_service' AND NOT faults::text LIKE '%"' || b || 'in_service"%' THEN faults := faults || public.tfai_trade_fault(b || 'in_service', 'F-520', 'Enter the first day of use.'); END IF;
      IF (x ->> 'needs_class')::boolean AND NOT r.l ? 'class' AND NOT faults::text LIKE '%"' || b || 'class"%' THEN faults := faults || public.tfai_trade_fault(b || 'class', 'F-520', 'Enter the class, for example 50 for computers.'); END IF;
    END IF;
  END LOOP;
END $fn$;

-- ---- the lines of a journal
-- Each line has one account and one side in Canadian dollars. A foreign amount stands there only with its currency, its rate and where the rate comes from, and the two must agree.
CREATE FUNCTION public.tfai_booking_journal(p_company uuid, p_lines jsonb, OUT lines jsonb, OUT entry jsonb, OUT sides jsonb, OUT total bigint, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l jsonb; o jsonb; e jsonb; f record; c record; v jsonb; x jsonb; a public.tfai_chart_account; t text; b text; n int := 0; q numeric; v_dec int; v_debit numeric := 0; v_credit numeric := 0; v_cad numeric; v_foreign numeric; v_rate numeric; v_calc numeric; v_cur text;
BEGIN
  lines := '[]'; entry := '[]'; sides := '[]'; faults := '[]'; total := 0;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' THEN faults := public.tfai_trade_fault('lines', 'F-503', 'A list is expected.'); RETURN; END IF;
  IF jsonb_array_length(p_lines) < 2 THEN faults := public.tfai_trade_fault('lines', 'F-503', 'Enter at least two lines.'); RETURN; END IF;
  IF jsonb_array_length(p_lines) > 200 THEN faults := public.tfai_trade_fault('lines', 'F-503', 'At most 200 lines.'); RETURN; END IF;
  FOR l IN SELECT z.value FROM jsonb_array_elements(p_lines) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    n := n + 1; b := 'lines_' || n || '_'; o := '{}'; v_cad := NULL; v_foreign := NULL; v_rate := NULL;
    IF jsonb_typeof(l) <> 'object' THEN faults := faults || public.tfai_trade_fault(b || 'account', 'F-503', 'A list is expected.'); lines := lines || jsonb_build_array(o); CONTINUE; END IF;
    SELECT * INTO c FROM public.tfai_booking_account(p_company, b || 'account', 'F-503', 'JOURNAL', l -> 'account');
    a := c.a; faults := faults || c.faults;
    IF a.id IS NOT NULL THEN o := jsonb_build_object('account', a.id); END IF;
    FOR f IN SELECT * FROM (VALUES (1, 'party', 'LINE:120', 'F-503'), (2, 'tag', 'LINE:60', 'F-506'), (3, 'note', 'NOTE:300', 'F-503'), (4, 'currency', 'CUR', 'F-504'), (5, 'source', 'CHOICE:OWN,STATEMENT,BANK_OF_CANADA', 'F-504')) z (k, field, spec, rule) ORDER BY z.k LOOP
      CONTINUE WHEN NOT l ? f.field;
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, b || f.field, f.spec, f.rule, l -> f.field) z;
      faults := faults || x;
      IF v IS NOT NULL AND v #>> '{}' <> '' THEN o := o || jsonb_build_object(f.field, v); END IF;
    END LOOP;
    FOR f IN SELECT * FROM (VALUES (1, 'debit'), (2, 'credit')) z (k, field) ORDER BY z.k LOOP
      t := public.tfai_clean_line(l ->> f.field);
      CONTINUE WHEN coalesce(t, '') = '';
      q := public.tfai_sale_number(t, 2);
      IF q IS NULL THEN faults := faults || public.tfai_trade_fault(b || f.field, 'F-503', 'Enter an amount, for example 120.00.');
      ELSIF q > 0 THEN
        IF o ? 'debit' THEN faults := faults || public.tfai_trade_fault(b || 'credit', 'F-503', 'Enter a debit or a credit, not both.'); CONTINUE; END IF;
        v_cad := round(q * 100); o := o || jsonb_build_object(f.field, public.tfai_minor_decimal(v_cad::bigint, 'CAD'));
        IF f.field = 'debit' THEN v_debit := v_debit + v_cad; ELSE v_credit := v_credit + v_cad; END IF;
      END IF;
    END LOOP;
    IF v_cad IS NULL AND NOT faults::text LIKE '%"' || b || 'debit"%' AND NOT faults::text LIKE '%"' || b || 'credit"%' THEN faults := faults || public.tfai_trade_fault(b || 'debit', 'F-503', 'Enter a debit or a credit.'); END IF;
    -- the foreign amount
    v_cur := CASE WHEN o ->> 'currency' <> 'CAD' THEN o ->> 'currency' END;
    IF a.special IN ('BANK', 'CARD', 'CASH') AND coalesce(a.currency, 'CAD') = 'CAD' AND v_cur IS NOT NULL THEN faults := faults || public.tfai_trade_fault(b || 'currency', 'F-504', 'This account is kept in Canadian dollars.');
    ELSIF a.currency <> 'CAD' AND v_cur IS DISTINCT FROM a.currency THEN faults := faults || public.tfai_trade_fault(b || 'currency', 'F-504', 'This account is kept in ' || a.currency || '. Enter the amount in ' || a.currency || ' with its rate.');
    ELSIF v_cur IS NOT NULL THEN
      SELECT k.exponent INTO v_dec FROM public.tfai_currency k WHERE k.code = v_cur;
      v_foreign := public.tfai_sale_number(l ->> 'foreign', v_dec); v_rate := public.tfai_sale_number(l ->> 'rate', 8);
      IF coalesce(v_foreign, 0) <= 0 THEN faults := faults || public.tfai_trade_fault(b || 'foreign', 'F-504', 'Enter the amount in ' || v_cur || '.'); v_foreign := NULL; END IF;
      IF coalesce(v_rate, 0) <= 0 OR NOT o ? 'source' THEN faults := faults || public.tfai_trade_fault(b || CASE WHEN coalesce(v_rate, 0) <= 0 THEN 'rate' ELSE 'source' END, 'F-504', 'Enter the rate and where it comes from.'); v_rate := NULL; END IF;
      IF v_foreign IS NOT NULL AND v_rate IS NOT NULL THEN
        o := o || jsonb_build_object('foreign', public.tfai_minor_decimal(round(v_foreign * 10::numeric ^ v_dec)::bigint, v_cur), 'rate', trim_scale(v_rate)::text);
        v_calc := round(v_foreign * v_rate * 100);
        IF v_cad IS NOT NULL AND abs(v_calc - v_cad) > greatest(1, round(v_calc * 0.001)) THEN faults := faults || public.tfai_trade_fault(b || CASE WHEN o ? 'debit' THEN 'debit' ELSE 'credit' END, 'F-504', 'At this rate it is ' || public.tfai_bill_money(v_calc, 'CAD') || ' in Canadian dollars.'); END IF;
      END IF;
    ELSIF coalesce(public.tfai_clean_line(l ->> 'foreign'), '') <> '' THEN faults := faults || public.tfai_trade_fault(b || 'currency', 'F-504', 'Choose the currency of this amount.'); END IF;
    IF v_cur IS NULL THEN o := o - '{currency,source}'::text[]; END IF;
    lines := lines || jsonb_build_array(o);
    IF a.id IS NOT NULL AND v_cad IS NOT NULL THEN
      e := jsonb_strip_nulls(jsonb_build_object('party', public.tfai_note_mask(o ->> 'party'), 'tag', o -> 'tag'));
      entry := entry || public.tfai_settle_line(a.id::text, CASE WHEN o ? 'debit' THEN 'debit_minor' ELSE 'credit_minor' END, v_cad, CASE WHEN v_foreign IS NOT NULL THEN round(v_foreign * 10::numeric ^ v_dec) END, CASE WHEN v_foreign IS NOT NULL AND v_rate IS NOT NULL THEN jsonb_build_object('currency', v_cur, 'rate', trim_scale(v_rate)::text, 'rate_source', o -> 'source') ELSE '{}'::jsonb END, e);
      IF a.bank_account_id IS NOT NULL THEN sides := sides || jsonb_build_array(jsonb_build_object('account', a.id, 'incoming', o ? 'debit', 'minor', coalesce(round(v_foreign * 10::numeric ^ v_dec), v_cad)::bigint, 'currency', coalesce(v_cur, 'CAD'))); END IF;
    END IF;
  END LOOP;
  IF faults = '[]'::jsonb AND v_debit <> v_credit THEN
    faults := public.tfai_trade_fault('lines', 'F-503', CASE WHEN v_debit > v_credit THEN 'Debit is ' || public.tfai_bill_money(v_debit - v_credit, 'CAD') || ' higher than credit.' ELSE 'Credit is ' || public.tfai_bill_money(v_credit - v_debit, 'CAD') || ' higher than debit.' END);
  END IF;
  total := greatest(v_debit, v_credit)::bigint;
END $fn$;

-- ---- the plan of an entry
CREATE FUNCTION public.tfai_booking_fields() RETURNS TABLE (n int, field text, kinds text[], spec text, rule text, says text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES (1, 'day', '{IN,OUT,MOVE,PRIVATE,JOURNAL}'::text[], 'DATE', 'F-501', 'Enter the day.'), (2, 'what', '{IN,OUT,MOVE,PRIVATE,JOURNAL}', 'LINE:200', 'F-501', NULL), (3, 'currency', '{PRIVATE}', 'CUR', 'F-504', NULL),
    (4, 'person', '{PRIVATE}', 'LINE:80', 'F-501', 'Choose who paid.'), (5, 'party', '{IN,OUT,PRIVATE}', 'LINE:40', 'F-501', NULL), (6, 'no_paper', '{IN,OUT,PRIVATE,JOURNAL}', 'YESNO', 'F-501', NULL), (7, 'note', '{IN,OUT,MOVE,PRIVATE,JOURNAL}', 'NOTE:1000', 'F-501', NULL)
$fn$;
-- an amount that a person typed, in the smallest unit of its currency
CREATE FUNCTION public.tfai_booking_amount(p_field text, p_value jsonb, p_currency text, OUT minor bigint, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t text := public.tfai_clean_line(p_value #>> '{}'); q numeric := public.tfai_sale_number(t, 8); v_dec int;
BEGIN
  faults := '[]';
  SELECT k.exponent INTO v_dec FROM public.tfai_currency k WHERE k.code = p_currency; v_dec := coalesce(v_dec, 2);
  IF coalesce(t, '') = '' OR q = 0 THEN faults := public.tfai_trade_fault(p_field, 'F-501', 'Enter an amount above 0.00.');
  ELSIF q IS NULL OR q > 999999999.99 THEN faults := public.tfai_trade_fault(p_field, 'F-501', 'Enter an amount from 0.00 to 999,999,999.99.');
  ELSIF q <> round(q, v_dec) THEN faults := public.tfai_trade_fault(p_field, 'F-501', 'An amount in ' || p_currency || ' has at most ' || v_dec || ' decimals.');
  ELSE minor := round(q * 10::numeric ^ v_dec)::bigint; END IF;
END $fn$;
-- What bank statements show of an entry stays as they show it: day, account and amount of these lines take the place of what the form says.
CREATE FUNCTION public.tfai_booking_fixed(b public.tfai_booking) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_object_agg(q.k, q.v), '{}'::jsonb) FROM (
    SELECT 'day' AS k, to_jsonb(b.day) AS v WHERE b.origin = 'BANK'
    UNION ALL SELECT 'line', p.value -> 'line' FROM jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) p WHERE (p.value ->> 'own')::boolean
    UNION ALL SELECT f.k, f.v FROM jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) p CROSS JOIN LATERAL (SELECT b.figures -> 'sides' -> ((p.value ->> 'side')::int - 1) AS s) x
      CROSS JOIN LATERAL (VALUES (CASE WHEN b.kind = 'MOVE' AND (x.s ->> 'incoming')::boolean THEN 'to' ELSE 'account' END, x.s -> 'account'), (CASE WHEN b.kind = 'MOVE' AND (x.s ->> 'incoming')::boolean THEN 'to_amount' ELSE 'amount' END, to_jsonb(public.tfai_minor_decimal((x.s ->> 'minor')::bigint, x.s ->> 'currency')))) f (k, v)
     WHERE b.kind IN ('IN', 'OUT', 'MOVE')) q
$fn$;
-- the proofs of the version before, on the money lines of the new one; NULL when a line that a statement shows would change
CREATE FUNCTION public.tfai_booking_keep(p_sides jsonb, p_old jsonb) RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; v_n int; v_used int[] := '{}'; v jsonb := '[]';
BEGIN
  FOR r IN SELECT z.value AS p, p_old -> 'sides' -> ((z.value ->> 'side')::int - 1) AS s FROM jsonb_array_elements(coalesce(p_old -> 'proofs', '[]')) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    SELECT min(q.n) INTO v_n FROM jsonb_array_elements(p_sides) WITH ORDINALITY q (value, n) WHERE q.value = r.s AND q.n <> ALL (v_used);
    IF v_n IS NULL THEN RETURN NULL; END IF;
    v_used := v_used || v_n; v := v || jsonb_build_array(r.p || jsonb_build_object('side', v_n));
  END LOOP;
  RETURN v;
END $fn$;

-- The whole check of an entry: values, figures, every fault, and the lines of the entry. It stores nothing. p_old is the version that is changed; p_fixed holds what bank lines say: day, account, amount (to, to_amount), says, and the lines themselves.
CREATE FUNCTION public.tfai_booking_plan(p_company uuid, p_kind text, p_given jsonb, p_fixed jsonb, p_old public.tfai_booking, OUT head jsonb, OUT content jsonb, OUT figures jsonb, OUT faults jsonb, OUT entry jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f record; r record; x jsonb; v jsonb; g jsonb := coalesce(p_given, '{}') || coalesce(p_fixed, '{}'); c record; w record; a public.tfai_chart_account; a2 public.tfai_chart_account; v_day date; v_cur text; v_cur2 text; v_minor bigint; v_minor2 bigint; v_parts jsonb; v_value jsonb; v_rate2 jsonb := '{}'; v_cad bigint; v_party record; v_who text; v_person jsonb;
  v_reg boolean; v_in boolean := p_kind = 'IN'; v_nums numeric[] := '{}'; v_raw numeric[]; v_tax numeric; v_p numeric; v_hst numeric := 0; v_cost_hst numeric := 0; v_lines jsonb := '[]'; v_sides jsonb := '[]'; v_accounts uuid[] := '{}'; v_name text; v_text text; v_more jsonb; v_dec int; v_dec2 int; v_proofs jsonb; v_no_paper boolean; v_same boolean;
BEGIN
  content := '{}'; figures := '{}'; faults := '[]'; entry := '[]';
  SELECT NULL::uuid AS id, NULL::text AS kind, NULL::text AS name INTO v_party;
  FOR f IN SELECT * FROM public.tfai_booking_fields() z WHERE p_kind = ANY (z.kinds) ORDER BY z.n LOOP
    x := '[]';
    IF g ? f.field THEN SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, f.field, f.spec, f.rule, g -> f.field) z; faults := faults || x; ELSE v := p_old.content -> f.field; END IF;
    IF v IS NOT NULL AND v #>> '{}' <> '' THEN content := content || jsonb_build_object(f.field, v);
    ELSIF f.says IS NOT NULL AND x = '[]'::jsonb THEN faults := faults || public.tfai_trade_fault(f.field, f.rule, f.says); END IF;
  END LOOP;
  IF g ? 'files' THEN SELECT z.v, z.faults INTO v, x FROM public.tfai_booking_files(p_company, g -> 'files') z; faults := faults || x; ELSE v := p_old.content -> 'files'; END IF;
  IF v IS NOT NULL THEN content := content || jsonb_build_object('files', v); END IF;
  IF content ->> 'no_paper' = 'NO' THEN content := content - 'no_paper'; END IF;
  v_no_paper := content ? 'no_paper';
  IF p_kind = 'JOURNAL' AND NOT content ? 'what' AND NOT faults::text LIKE '%"what"%' THEN faults := faults || public.tfai_trade_fault('what', 'F-501', 'Enter what the entry is for.'); END IF;
  v_day := (content ->> 'day')::date;
  IF v_day IS NOT NULL THEN
    v_text := public.tfai_sale_day_fault(p_company, v_day, public.tfai_today());
    IF v_text IS NOT NULL THEN faults := faults || public.tfai_trade_fault('day', 'F-501', v_text); END IF;
  END IF;
  IF content ? 'party' THEN
    SELECT z.id, z.kind, z.name INTO v_party FROM public.tfai_trade_now(p_company, NULL) z WHERE z.id = public.tfai_uuid(tfai_booking_plan.content ->> 'party') AND z.kind IN ('SUPPLIER', 'CUSTOMER') AND (z.state = 'ACTIVE' OR z.id = p_old.party_id);
    IF v_party.id IS NULL THEN faults := faults || public.tfai_trade_fault('party', 'F-501', 'Choose a supplier or customer of the list.'); content := content - 'party';
    ELSE v_who := public.tfai_settle_name(CASE v_party.kind WHEN 'SUPPLIER' THEN 'EXPENSE' ELSE 'INCOME' END, v_party.name); END IF;
  END IF;
  IF content ? 'person' THEN
    SELECT z.value INTO v_person FROM jsonb_array_elements(public.tfai_press_persons(p_company)) z WHERE z.value ->> 'key' = content ->> 'person';
    IF v_person IS NULL THEN faults := faults || public.tfai_trade_fault('person', 'F-501', 'Choose the person who paid.'); content := content - 'person'; END IF;
  END IF;

  -- the accounts of the money and the amounts
  IF p_kind IN ('IN', 'OUT', 'MOVE') THEN
    SELECT * INTO c FROM public.tfai_booking_account(p_company, 'account', 'F-501', 'MONEY', coalesce(g -> 'account', p_old.content -> 'account')); a := c.a; faults := faults || c.faults;
    IF a.id IS NOT NULL THEN content := content || jsonb_build_object('account', a.id); v_cur := coalesce(a.currency, 'CAD'); END IF;
  ELSIF p_kind = 'PRIVATE' THEN v_cur := coalesce(content ->> 'currency', 'CAD'); content := content || jsonb_build_object('currency', v_cur); END IF;
  IF p_kind = 'MOVE' THEN
    SELECT * INTO c FROM public.tfai_booking_account(p_company, 'to', 'F-502', 'MONEY', coalesce(g -> 'to', p_old.content -> 'to')); a2 := c.a; faults := faults || c.faults;
    IF a2.id IS NOT NULL THEN content := content || jsonb_build_object('to', a2.id); v_cur2 := coalesce(a2.currency, 'CAD'); END IF;
    IF a.id = a2.id THEN faults := faults || public.tfai_trade_fault('to', 'F-502', 'Choose two different accounts.'); END IF;
    v_same := v_cur = v_cur2;
    IF v_same AND p_fixed ? 'to_amount' AND NOT p_fixed ? 'amount' THEN g := g || jsonb_build_object('amount', p_fixed -> 'to_amount'); END IF;
    IF v_same AND p_fixed ? 'amount' AND p_fixed ? 'to_amount' AND p_fixed ->> 'amount' <> p_fixed ->> 'to_amount' THEN faults := faults || public.tfai_trade_fault('to_amount', 'F-502', 'The two bank lines have different amounts.'); END IF;
  END IF;
  IF v_cur IS NOT NULL AND p_kind <> 'JOURNAL' THEN
    SELECT z.minor, z.faults INTO v_minor, x FROM public.tfai_booking_amount('amount', coalesce(g -> 'amount', p_old.content -> 'amount'), v_cur) z; faults := faults || x;
    IF v_minor IS NOT NULL THEN content := content || jsonb_build_object('amount', public.tfai_minor_decimal(v_minor, v_cur)); END IF;
  END IF;
  IF v_same = false THEN
    v := coalesce(g -> 'to_amount', p_old.content -> 'to_amount');
    IF coalesce(public.tfai_clean_line(v #>> '{}'), '') = '' THEN faults := faults || public.tfai_trade_fault('to_amount', 'F-504', 'Enter the amount that arrived, in ' || v_cur2 || '.');
    ELSE
      SELECT z.minor, z.faults INTO v_minor2, x FROM public.tfai_booking_amount('to_amount', v, v_cur2) z; faults := faults || x;
      IF v_minor2 IS NOT NULL THEN content := content || jsonb_build_object('to_amount', public.tfai_minor_decimal(v_minor2, v_cur2)); END IF;
    END IF;
  ELSE v_minor2 := v_minor; END IF;

  -- the parts
  IF p_kind IN ('IN', 'OUT', 'PRIVATE') THEN
    v_parts := coalesce(g -> 'parts', p_old.content -> 'parts');
    IF NOT g ? 'parts' AND jsonb_array_length(v_parts) = 1 THEN v_parts := jsonb_build_array((v_parts -> 0) - 'amount'); END IF;
    SELECT z.parts, z.faults INTO v_parts, x FROM public.tfai_booking_parts(p_company, p_kind, v_parts, coalesce(v_cur, 'CAD'), v_minor, coalesce(p_fixed ? 'line', false)) z; faults := faults || x;
    content := content || jsonb_build_object('parts', v_parts);
    IF v_day IS NOT NULL THEN
      SELECT z.registered AND (z.since IS NULL OR v_day >= z.since) INTO v_reg FROM public.tfai_gst_registration(p_company) z; v_reg := coalesce(v_reg, false);
      FOR r IN SELECT z.value AS l, z.n, k.grp FROM jsonb_array_elements(v_parts) WITH ORDINALITY z (value, n) LEFT JOIN public.tfai_chart_account k ON k.company_id = p_company AND k.id = public.tfai_uuid(z.value ->> 'account') WHERE z.value ? 'tax' ORDER BY z.n LOOP
        IF r.grp NOT IN ('ASSET', (CASE WHEN v_in THEN 'INCOME' ELSE 'EXPENSE' END)) THEN
          faults := faults || public.tfai_trade_fault('parts_' || r.n || '_tax', 'F-501', CASE WHEN v_in THEN 'GST/HST on money received belongs to a sale. For a refund from a supplier record the credit note.' ELSE 'GST/HST on money paid belongs to a cost. For a refund to a customer issue a credit note.' END);
        ELSIF r.l ->> 'tax' = '0' THEN CONTINUE;
        ELSIF v_in AND NOT v_reg THEN faults := faults || public.tfai_trade_fault('parts_' || r.n || '_tax', 'F-501', 'The company is not registered for GST/HST on this day.');
        ELSIF NOT v_in AND v_no_paper THEN faults := faults || public.tfai_trade_fault('parts_' || r.n || '_tax', 'F-501', 'Without an invoice the GST/HST is part of the cost. Choose "No GST/HST".'); END IF;
      END LOOP;
      IF NOT v_in THEN v_reg := v_reg AND coalesce((public.tfai_gst_method_on(p_company, v_day)).method, 'REGULAR') = 'REGULAR'; END IF;
    END IF;
  ELSIF p_kind = 'JOURNAL' THEN
    SELECT * INTO w FROM public.tfai_booking_journal(p_company, coalesce(g -> 'lines', p_old.content -> 'lines')); faults := faults || w.faults;
    content := content || jsonb_build_object('lines', w.lines); v_cur := 'CAD'; v_minor := w.total; v_sides := w.sides; v_lines := w.entry;
    v_accounts := ARRAY(SELECT (z.value ->> 'account')::uuid FROM jsonb_array_elements(w.lines) z WHERE z.value ? 'account');
  END IF;

  -- the value in Canadian dollars
  IF faults = '[]'::jsonb AND p_kind <> 'JOURNAL' THEN
    SELECT k.exponent INTO v_dec FROM public.tfai_currency k WHERE k.code = v_cur; SELECT k.exponent INTO v_dec2 FROM public.tfai_currency k WHERE k.code = v_cur2;
    IF p_old.id IS NOT NULL AND p_old.figures ? 'value' AND (p_old.currency, p_old.amount_minor, p_old.day) = (v_cur, v_minor, v_day) AND p_old.content -> 'to_amount' IS NOT DISTINCT FROM content -> 'to_amount' AND p_old.content -> 'to' IS NOT DISTINCT FROM content -> 'to' THEN
      v_value := p_old.figures -> 'value'; v_rate2 := coalesce(p_old.figures #> '{to,rate}', '{}');
    ELSIF p_kind = 'MOVE' AND NOT v_same THEN  -- the two amounts say the rate between the accounts; no exchange difference comes from it
      v_text := CASE WHEN p_fixed ? 'line' THEN 'STATEMENT' ELSE 'OWN' END;
      IF v_cur = 'CAD' THEN v_value := jsonb_build_object('cad', v_minor, 'rate', '{}'::jsonb);
      ELSIF v_cur2 = 'CAD' THEN v_value := jsonb_build_object('cad', v_minor2, 'rate', jsonb_build_object('currency', v_cur, 'rate', trim_scale(round(v_minor2 / 100.0 / (v_minor / 10::numeric ^ v_dec), 8))::text, 'rate_source', v_text));
      ELSE  -- both are foreign: what left the first account says the value, so the entry is the same from whichever of the two bank lines it is written; only without a rate for it the line that arrived does
        v_value := public.tfai_settle_value(p_company, public.tfai_uuid(CASE WHEN (p_fixed ->> 'incoming')::boolean THEN p_fixed ->> 'other' ELSE p_fixed ->> 'line' END), v_cur, v_day, v_minor);
        IF v_value IS NULL AND (p_fixed ->> 'incoming')::boolean THEN
          x := public.tfai_settle_value(p_company, public.tfai_uuid(p_fixed ->> 'line'), v_cur2, v_day, v_minor2);
          IF x IS NOT NULL THEN v_value := jsonb_build_object('cad', x -> 'cad', 'rate', jsonb_build_object('currency', v_cur, 'rate', trim_scale(round((x ->> 'cad')::numeric / 100.0 / (v_minor / 10::numeric ^ v_dec), 8))::text, 'rate_source', v_text)); END IF;
        END IF;
      END IF;
      IF v_cur2 <> 'CAD' AND v_value IS NOT NULL THEN v_rate2 := jsonb_build_object('currency', v_cur2, 'rate', trim_scale(round((v_value ->> 'cad')::numeric / 100.0 / (v_minor2 / 10::numeric ^ v_dec2), 8))::text, 'rate_source', v_text); END IF;
      IF (v_value #>> '{rate,rate}')::numeric = 0 OR (v_rate2 ->> 'rate')::numeric = 0 THEN faults := faults || public.tfai_trade_fault('to_amount', 'F-504', 'These two amounts give no rate. Check them.'); END IF;
    ELSE v_value := public.tfai_settle_value(p_company, public.tfai_uuid(p_fixed ->> 'line'), v_cur, v_day, v_minor); v_rate2 := coalesce(v_value -> 'rate', '{}'); END IF;
    IF v_value IS NULL THEN faults := faults || public.tfai_trade_fault('day', 'F-504', 'There is no rate for this day. Enter one with its source.'); END IF;
  END IF;
  v_cad := (v_value ->> 'cad')::bigint;

  -- the lines of the entry: first the money, then what it was for, then the GST/HST
  IF faults = '[]'::jsonb AND p_kind IN ('IN', 'OUT', 'PRIVATE') THEN
    FOR r IN SELECT z.value AS l FROM jsonb_array_elements(v_parts) WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
      v_p := round((r.l ->> 'amount')::numeric * 10::numeric ^ v_dec);
      v_tax := CASE coalesce(r.l ->> 'tax', '0') WHEN '0' THEN 0 WHEN 'AMOUNT' THEN round((r.l ->> 'gst')::numeric * 10::numeric ^ v_dec) ELSE round(v_p * (r.l ->> 'tax')::numeric / (100 + (r.l ->> 'tax')::numeric)) END;
      IF NOT v_in AND NOT v_reg THEN v_cost_hst := v_cost_hst + v_tax; v_tax := 0; END IF;
      v_nums := v_nums || (v_p - v_tax) || v_tax;
    END LOOP;
    v_raw := v_nums; v_nums := public.tfai_sale_spread(v_nums, v_cad);
    v_more := jsonb_strip_nulls(jsonb_build_object('party', v_who));
    entry := public.tfai_settle_line(CASE WHEN p_kind = 'PRIVATE' THEN public.tfai_booking_person(p_company, content ->> 'person') ELSE a.id::text END, CASE WHEN v_in THEN 'debit_minor' ELSE 'credit_minor' END, v_cad, v_minor, CASE WHEN p_kind = 'PRIVATE' THEN '{}'::jsonb ELSE v_value -> 'rate' END,
      CASE WHEN p_kind = 'PRIVATE' THEN jsonb_build_object('party', public.tfai_settle_name('INCOME', v_person ->> 'name')) ELSE v_more END);
    v_parts := '[]';
    FOR r IN SELECT z.value AS l, z.n::int AS n FROM jsonb_array_elements(content -> 'parts') WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
      v_p := v_nums[2 * r.n - 1]; v_tax := v_nums[2 * r.n]; v_hst := v_hst + v_tax; v_accounts := v_accounts || (r.l ->> 'account')::uuid;
      entry := entry || public.tfai_settle_line(r.l ->> 'account', CASE WHEN v_in = (v_p > 0) THEN 'credit_minor' ELSE 'debit_minor' END, abs(v_p), NULL, '{}', v_more || jsonb_strip_nulls(jsonb_build_object('tag', r.l -> 'tag')));
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('account', r.l -> 'account', 'cad', v_p, 'tax', v_tax, 'net', v_raw[2 * r.n - 1]));
    END LOOP;
    entry := entry || public.tfai_settle_line('HST', CASE WHEN v_in = (v_hst > 0) THEN 'credit_minor' ELSE 'debit_minor' END, abs(v_hst), NULL, '{}', jsonb_build_object('tax_code', CASE WHEN v_in THEN 'HST' ELSE 'ITC_WAITS' END));
    IF a.bank_account_id IS NOT NULL THEN v_sides := jsonb_build_array(jsonb_build_object('account', a.id, 'incoming', v_in, 'minor', v_minor, 'currency', v_cur)); END IF;
    IF jsonb_array_length(entry) < 2 THEN faults := faults || public.tfai_trade_fault('amount', 'F-501', 'This amount is too small for the books.'); END IF;
  ELSIF faults = '[]'::jsonb AND p_kind = 'MOVE' THEN
    entry := public.tfai_settle_line(a.id::text, 'credit_minor', v_cad, v_minor, v_value -> 'rate', '{}') || public.tfai_settle_line(a2.id::text, 'debit_minor', v_cad, v_minor2, v_rate2, '{}');
    IF a.bank_account_id IS NOT NULL THEN v_sides := v_sides || jsonb_build_array(jsonb_build_object('account', a.id, 'incoming', false, 'minor', v_minor, 'currency', v_cur)); END IF;
    IF a2.bank_account_id IS NOT NULL THEN v_sides := v_sides || jsonb_build_array(jsonb_build_object('account', a2.id, 'incoming', true, 'minor', v_minor2, 'currency', v_cur2)); END IF;
  ELSIF p_kind = 'JOURNAL' THEN entry := v_lines; v_lines := '[]'; END IF;

  -- the bank lines behind it
  IF p_old.id IS NOT NULL THEN
    v_proofs := public.tfai_booking_keep(v_sides, p_old.figures);
    IF v_proofs IS NULL AND faults = '[]'::jsonb THEN faults := faults || public.tfai_trade_fault(CASE p_kind WHEN 'JOURNAL' THEN 'lines' ELSE 'account' END, 'F-501', 'A line that a bank statement shows cannot be changed.'); END IF;
  ELSE
    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line', z.line, 'side', s.n, 'own', CASE WHEN z.k = 1 THEN true END, 'was', z.was)) ORDER BY z.k) INTO v_proofs
      FROM (VALUES (1, p_fixed -> 'line', (p_fixed ->> 'incoming')::boolean, NULL::jsonb), (2, p_fixed -> 'other', NOT (p_fixed ->> 'incoming')::boolean, p_fixed -> 'was')) z (k, line, incoming, was) JOIN jsonb_array_elements(v_sides) WITH ORDINALITY s (value, n) ON (s.value ->> 'incoming')::boolean = z.incoming WHERE z.line IS NOT NULL;
  END IF;

  v_name := CASE p_kind WHEN 'IN' THEN 'Money received' WHEN 'OUT' THEN 'Money paid out' WHEN 'MOVE' THEN 'Moved from ' || a.name || ' to ' || a2.name WHEN 'PRIVATE' THEN 'Paid by ' || public.tfai_settle_name('INCOME', v_person ->> 'name') ELSE 'Journal' END;
  v_text := coalesce(p_fixed ->> 'says', p_old.figures ->> 'says');
  head := jsonb_strip_nulls(jsonb_build_object('kind', p_kind, 'day', v_day, 'account', CASE WHEN p_kind <> 'JOURNAL' THEN a.id END, 'currency', v_cur, 'amount', v_minor, 'party', v_party.id, 'name', coalesce(v_who, CASE WHEN p_kind IN ('IN', 'OUT', 'PRIVATE') THEN left(public.tfai_bank_says(coalesce(content ->> 'what', v_text, v_name)), 120) END),
    'description', left(CASE WHEN content ? 'what' THEN public.tfai_bank_says(content ->> 'what') ELSE coalesce(v_text, v_who, v_name) END, 400)));
  figures := jsonb_strip_nulls(jsonb_build_object('value', v_value, 'currency', v_cur, 'amount', v_minor, 'to', CASE WHEN p_kind = 'MOVE' AND v_minor2 IS NOT NULL THEN jsonb_build_object('minor', v_minor2, 'currency', v_cur2, 'rate', v_rate2) END, 'sides', v_sides, 'proofs', nullif(v_proofs, '[]'::jsonb), 'lines', nullif(v_lines, '[]'::jsonb),
    'hst', nullif(v_hst, 0), 'cost_hst', nullif(v_cost_hst, 0), 'says', v_text, 'owed', p_fixed -> 'owed', 'key', CASE WHEN p_kind IN ('IN', 'OUT') THEN coalesce(public.tfai_booking_key(v_text), p_old.figures ->> 'key') END,
    'paper', CASE WHEN p_kind = 'MOVE' OR NOT EXISTS (SELECT 1 FROM public.tfai_chart_account k JOIN public.tfai_invoice_roles(p_company) i ON lower(k.name) IN (lower(i.name), lower(i.account)) WHERE k.company_id = p_company AND k.id = ANY (v_accounts) AND i.role IN ('COST', 'ASSET', 'INCOME')) THEN 'NOT_NEEDED' WHEN v_no_paper THEN 'NONE' WHEN content ? 'files' AND v_hst = 0 AND v_cost_hst = 0 THEN 'ADDED' ELSE 'MISSING' END));
END $fn$;

-- ---- writing
CREATE FUNCTION public.tfai_booking_next(p_company uuid, p_user bigint, b public.tfai_booking, p_more jsonb, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE n public.tfai_booking; f jsonb := coalesce(p_more -> 'figures', b.figures);
BEGIN
  IF p_more ->> 'state' IS DISTINCT FROM 'VOID' THEN f := public.tfai_owed_mark(p_company, b.kind, b.content, f, b.day, b.currency, b.amount_minor, b.figures -> 'owed'); END IF;
  INSERT INTO public.tfai_booking SELECT (z.r).* FROM (SELECT jsonb_populate_record(b, p_more || jsonb_build_object('figures', f, 'version_no', b.version_no + 1, 'reason', p_reason, 'set_by_id', p_user, 'set_at', public.tfai_clock())) AS r) z RETURNING * INTO n;
  PERFORM public.tfai_owed_follow(p_company, p_user, b, n);
  RETURN n;
END $fn$;
-- Writes what tfai_booking_plan worked out (c): registers, entry and record. p_line is the bank line it comes from, p_entry_no the entry under which that line waited. The caller holds tfai_bill_locks and the lock of the books.
CREATE FUNCTION public.tfai_booking_write(p_company uuid, p_user bigint, p_kind text, p_id uuid, p_old public.tfai_booking, c record, p_reason text, p_origin text, p_line uuid, p_entry_no bigint) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking; e jsonb; v_items jsonb := '[]'; v_no bigint := coalesce(p_old.entry_no, p_entry_no); v_num int; v_cur text := c.head ->> 'currency';
BEGIN
  v_num := coalesce(p_old.no, (SELECT coalesce(max(x.no), 0) + 1 FROM public.tfai_booking x WHERE x.company_id = p_company));
  IF p_kind IN ('IN', 'OUT', 'PRIVATE') THEN  -- things used for years and costs of several months stand in the registers, as they do for a bill
    v_items := public.tfai_bill_items(p_company, p_user, CASE p_kind WHEN 'IN' THEN 'INCOME' ELSE 'EXPENSE' END, v_num, jsonb_populate_record(NULL::public.tfai_bill, jsonb_build_object('figures', coalesce(p_old.figures, '{}'))), c.head || jsonb_build_object('kind', 'BILL', 'says', 'Transaction ' || public.tfai_booking_number(v_num)),
      jsonb_strip_nulls(jsonb_build_object('payer', CASE p_kind WHEN 'PRIVATE' THEN '{"what": "PERSON"}'::jsonb END, 'lines', (SELECT jsonb_agg(z.value || jsonb_build_object('amount', public.tfai_minor_decimal((c.figures #>> ARRAY['lines', (z.n - 1)::text, 'net'])::numeric::bigint, v_cur)) ORDER BY z.n) FROM jsonb_array_elements(c.content -> 'parts') WITH ORDINALITY z (value, n)))),
      c.figures, NULL, p_reason);
  END IF;
  e := jsonb_strip_nulls(jsonb_build_object('kind', CASE p_kind WHEN 'IN' THEN 'INCOME' WHEN 'MOVE' THEN 'TRANSFER' WHEN 'JOURNAL' THEN 'JOURNAL' ELSE 'COST' END, 'date', c.head -> 'day', 'description', c.head -> 'description', 'origin', 'PERSON',
    'lines', (SELECT jsonb_agg((q.value - 'account') || jsonb_build_object('account_id', coalesce(public.tfai_uuid(q.value ->> 'account'), public.tfai_book_account(p_company, p_user, q.value ->> 'account'))) ORDER BY q.n) FROM jsonb_array_elements(c.entry) WITH ORDINALITY q (value, n)),
    'sources', CASE WHEN p_line IS NOT NULL THEN jsonb_build_array(jsonb_build_object('kind', 'STATEMENT_LINE', 'id', p_line)) END))
    || CASE WHEN v_no IS NOT NULL THEN jsonb_build_object('entry_no', v_no, 'version_no', (SELECT max(x.version_no) FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = v_no), 'reason', coalesce(p_reason, 'The purpose of the bank line is known.')) ELSE '{}'::jsonb END;
  e := public.tfai_entry_write(p_company, p_user, e);
  INSERT INTO public.tfai_booking (company_id, id, version_no, no, kind, state, party_id, day, account_id, currency, amount_minor, content, figures, entry_no, origin, reason, set_by_id, set_at)
  VALUES (p_company, coalesce(p_old.id, p_id), coalesce(p_old.version_no, 0) + 1, v_num, p_kind, 'POSTED', (c.head ->> 'party')::uuid, (c.head ->> 'day')::date, (c.head ->> 'account')::uuid, v_cur, (c.head ->> 'amount')::bigint, c.content, public.tfai_owed_mark(p_company, p_kind, c.content, c.figures, (c.head ->> 'day')::date, v_cur, (c.head ->> 'amount')::bigint, p_old.figures -> 'owed') || CASE WHEN v_items <> '[]'::jsonb THEN jsonb_build_object('items', v_items) ELSE '{}'::jsonb END,
          (e ->> 'entry_no')::bigint, coalesce(p_old.origin, p_origin), CASE WHEN p_old.id IS NOT NULL THEN coalesce(p_reason, 'The entry was changed.') END, p_user, public.tfai_clock()) RETURNING * INTO b;
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN p_old.id IS NULL THEN 'BOOKING_RECORDED' ELSE 'BOOKING_CHANGED' END, 'booking:' || b.id, jsonb_build_object('kind', b.kind, 'number', public.tfai_booking_number(b.no), 'version_no', b.version_no, 'entry_no', b.entry_no, 'origin', b.origin));
  PERFORM public.tfai_owed_follow(p_company, p_user, p_old, b);
  RETURN b;
END $fn$;
-- takes an entry out. p_entry: its entry leaves the books too; not when the bank line behind it waits again under the same number
CREATE FUNCTION public.tfai_booking_void(p_company uuid, p_user bigint, b public.tfai_booking, p_reason text, p_entry boolean) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE n public.tfai_booking;
BEGIN
  IF jsonb_array_length(b.figures -> 'items') > 0 THEN
    PERFORM public.tfai_bill_register(p_company, p_user, (SELECT jsonb_agg(jsonb_build_object('kind', z.value -> 'kind', 'item_id', z.value -> 'item_id', 'reason', p_reason, 'withdraw', true) ORDER BY z.n) FROM jsonb_array_elements(b.figures -> 'items') WITH ORDINALITY z (value, n)));
  END IF;
  IF p_entry THEN PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', b.entry_no, 'version_no', (SELECT max(x.version_no) FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = b.entry_no), 'void', true, 'reason', p_reason)); END IF;
  n := public.tfai_booking_next(p_company, p_user, b, '{"state": "VOID"}', p_reason);
  PERFORM public.tfai_audit(p_company, p_user, 'BOOKING_TAKEN_OUT', 'booking:' || b.id, jsonb_build_object('kind', b.kind, 'number', public.tfai_booking_number(b.no), 'entry_no', b.entry_no));
  RETURN n;
END $fn$;

-- ---- bank lines and entries
CREATE FUNCTION public.tfai_line_source(p_company uuid, p_line uuid, p_entry_no bigint) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_entry uuid := (SELECT x.id FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = p_entry_no ORDER BY x.version_no DESC LIMIT 1);
BEGIN
  UPDATE public.tfai_entry_source s SET entry_no = p_entry_no, line_no = NULL, linked_at = public.tfai_clock(), first_entry_id = v_entry WHERE s.company_id = p_company AND s.event = 'BANK' AND s.source_kind = 'STATEMENT_LINE' AND s.source_id = p_line::text;
  IF NOT FOUND THEN INSERT INTO public.tfai_entry_source (company_id, event, source_kind, source_id, entry_no, first_entry_id, line_no, linked_at) VALUES (p_company, 'BANK', 'STATEMENT_LINE', p_line::text, p_entry_no, v_entry, NULL, public.tfai_clock()); END IF;
END $fn$;
-- The bank line becomes the proof of an entry that is there already. The entry under which it waited leaves the books; its number is the answer, so that the line can go back to it.
CREATE FUNCTION public.tfai_line_point(p_company uuid, p_user bigint, p_line uuid, p_entry_no bigint, p_why text) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_was bigint; e record;
BEGIN
  SELECT s.entry_no INTO v_was FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.event = 'BANK' AND s.source_kind = 'STATEMENT_LINE' AND s.source_id = p_line::text;
  IF v_was = p_entry_no THEN RETURN NULL; END IF;
  SELECT x.version_no, x.state INTO e FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = v_was ORDER BY x.version_no DESC LIMIT 1;
  IF e.state = 'POSTED' THEN PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', v_was, 'version_no', e.version_no, 'void', true, 'reason', p_why)); END IF;
  PERFORM public.tfai_line_source(p_company, p_line, p_entry_no);
  RETURN v_was;
END $fn$;
-- The bank line waits again as "To be clarified", under the entry it had before (p_target) or a new one.
CREATE FUNCTION public.tfai_line_apart(p_company uuid, p_user bigint, p_line uuid, p_target bigint, p_reason text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; e jsonb; v_value jsonb;
BEGIN
  SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[p_line], true) x;
  IF l.line_id IS NULL OR NOT l.counts THEN PERFORM public.tfai_refuse('E-LINE-UNCONFIRMED', '{"field": "line"}'); END IF;
  v_value := public.tfai_settle_value(p_company, l.line_id, l.currency, l.day, l.minor);
  IF v_value IS NULL THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('day', 'F-504', 'There is no rate for this day. Enter one with its source.'))); END IF;
  e := public.tfai_bank_waits(p_company, p_user, l, v_value) - 'sources';
  IF p_target IS NOT NULL THEN e := e || jsonb_build_object('entry_no', p_target, 'version_no', (SELECT max(x.version_no) FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = p_target), 'reason', p_reason); END IF;
  e := public.tfai_entry_write(p_company, p_user, e);
  IF l.entry_no IS DISTINCT FROM (e ->> 'entry_no')::bigint THEN PERFORM public.tfai_line_source(p_company, p_line, (e ->> 'entry_no')::bigint); END IF;
END $fn$;
-- which line may get a purpose: a confirmed one that waits, or one that "No invoice" put on an account
CREATE FUNCTION public.tfai_booking_line_ok(p_company uuid, p_line uuid, p_incoming boolean) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record;
BEGIN
  PERFORM public.tfai_booking_open(p_company, ARRAY(SELECT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = p_line));
  SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[p_line], true) x;
  IF l.counts AND public.tfai_line_used(p_company, p_line) = 'BOOKED' AND NOT EXISTS (SELECT 1 FROM public.tfai_booking_lines(p_company) z WHERE z.line_id = p_line)
     AND EXISTS (SELECT 1 FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = l.entry_no AND x.version_no = l.entry_version AND x.kind IN ('COST', 'INCOME', 'TRANSFER') AND x.origin = 'PROGRAM') THEN
    IF l.incoming <> p_incoming THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'OTHER_SIDE', 'line', p_line)); END IF;
    RETURN;
  END IF;
  PERFORM public.tfai_settle_line_ok(p_company, p_line, p_incoming);
END $fn$;
-- what a bank line says of an entry that is made from it
CREATE FUNCTION public.tfai_booking_from(p_kind text, l record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v text := public.tfai_minor_decimal(l.minor, l.currency);
BEGIN
  RETURN jsonb_build_object('day', l.day, 'line', l.line_id, 'incoming', l.incoming) || CASE WHEN p_kind = 'MOVE' AND l.incoming THEN jsonb_build_object('to', l.account_id, 'to_amount', v) ELSE jsonb_build_object('account', l.account_id, 'amount', v) END
    || CASE WHEN p_kind = 'MOVE' THEN '{}'::jsonb ELSE jsonb_build_object('says', public.tfai_bank_says(l.says)) END;
END $fn$;
-- a bank line as the ledger knows it, with its account in the chart
CREATE FUNCTION public.tfai_booking_line(p_company uuid, p_user bigint, p_line uuid, p_all boolean, OUT line_id uuid, OUT account_id uuid, OUT day date, OUT says text, OUT incoming boolean, OUT currency text, OUT minor bigint, OUT entry_no bigint) LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_bank_lines(p_company, ARRAY[p_line], p_all) x WHERE x.account_id IS NULL) THEN PERFORM public.tfai_chart_open(p_company, p_user); END IF;
  SELECT x.line_id, x.account_id, x.day, x.says, x.incoming, x.currency, x.minor, x.entry_no INTO line_id, account_id, day, says, incoming, currency, minor, entry_no FROM public.tfai_bank_lines(p_company, ARRAY[p_line], p_all) x;
END $fn$;

-- The entry that a person made by hand is the bank line: one entry with two proofs. The entry keeps its day, its value and its number.
CREATE FUNCTION public.tfai_booking_prove(p_company uuid, p_user bigint, p_id uuid, p_line uuid, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking; l record; v_side int; v_was bigint;
BEGIN
  SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = p_id;
  IF b.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
  IF b.state <> 'POSTED' THEN PERFORM public.tfai_refuse('E-BOOKING-STATE', jsonb_build_object('number', public.tfai_booking_number(b.no), 'state', b.state)); END IF;
  SELECT * INTO l FROM public.tfai_booking_line(p_company, p_user, p_line, false);
  PERFORM public.tfai_settle_line_ok(p_company, p_line, l.incoming);
  SELECT min(s.side) INTO v_side FROM public.tfai_booking_sides(p_company) s WHERE s.id = b.id AND s.account_id = l.account_id AND s.incoming = l.incoming AND s.minor = l.minor AND s.currency = l.currency;
  IF v_side IS NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'OTHER_LINE', 'line', p_line)); END IF;
  v_was := public.tfai_line_point(p_company, p_user, p_line, b.entry_no, 'The bank line is transaction ' || public.tfai_booking_number(b.no) || '.');
  b := public.tfai_booking_next(p_company, p_user, b, jsonb_build_object('figures', b.figures || jsonb_strip_nulls(jsonb_build_object('proofs', coalesce(b.figures -> 'proofs', '[]') || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('line', p_line, 'side', v_side, 'was', v_was))),
    'key', CASE WHEN b.kind IN ('IN', 'OUT') THEN public.tfai_booking_key(public.tfai_bank_says(l.says)) END))), coalesce(p_reason, 'Found on the bank statement.'));
  PERFORM public.tfai_audit(p_company, p_user, 'BOOKING_PROVED', 'booking:' || b.id, jsonb_build_object('kind', b.kind, 'number', public.tfai_booking_number(b.no), 'version_no', b.version_no, 'entry_no', b.entry_no));
  RETURN b;
END $fn$;
-- Two bank lines are the two halves of one transfer: one entry with two proofs, on the day the money left. It keeps the number of the line that went out.
CREATE FUNCTION public.tfai_booking_pair(p_company uuid, p_user bigint, p_line uuid, p_other uuid) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE a record; o record; x record; c record; b public.tfai_booking; v_old public.tfai_booking; v_reason text;
BEGIN
  SELECT * INTO a FROM public.tfai_booking_line(p_company, p_user, p_line, false); SELECT * INTO o FROM public.tfai_booking_line(p_company, p_user, p_other, false);
  IF a.line_id IS NULL OR o.line_id IS NULL OR NOT public.tfai_booking_pairs(p_company, p_line, p_other) THEN
    PERFORM public.tfai_settle_line_ok(p_company, p_line, a.incoming); PERFORM public.tfai_settle_line_ok(p_company, p_other, o.incoming);
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_bank_lines(p_company, ARRAY[p_line, p_other]) z WHERE NOT z.counts) THEN PERFORM public.tfai_refuse('E-LINE-UNCONFIRMED', '{"field": "line"}'); END IF;
  v_reason := CASE WHEN a.incoming = o.incoming THEN 'OTHER_SIDE' WHEN a.account_id = o.account_id THEN 'SAME_ACCOUNT' WHEN a.currency = o.currency AND a.minor <> o.minor THEN 'AMOUNT' WHEN abs(a.day - o.day) > 31 THEN 'DAYS' END;
  IF v_reason IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', v_reason, 'line', p_other)); END IF;
  IF a.incoming THEN x := a; a := o; o := x; END IF;  -- a: the money that left
  SELECT * INTO c FROM public.tfai_booking_plan(p_company, 'MOVE', '{}', jsonb_strip_nulls(public.tfai_booking_from('MOVE', a) || jsonb_build_object('to', o.account_id, 'to_amount', public.tfai_minor_decimal(o.minor, o.currency), 'other', o.line_id, 'was', o.entry_no)), v_old);
  IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
  b := public.tfai_booking_write(p_company, p_user, 'MOVE', gen_random_uuid(), v_old, c, NULL, 'BANK', a.line_id, a.entry_no);
  PERFORM public.tfai_line_point(p_company, p_user, o.line_id, b.entry_no, 'The bank line is transaction ' || public.tfai_booking_number(b.no) || '.');
  RETURN b;
END $fn$;
-- The bank lines of an entry wait again. An entry that came from a bank line ends with that; one that a person wrote by hand stays as it was before a line was found for it.
CREATE FUNCTION public.tfai_booking_back(p_company uuid, p_user bigint, b public.tfai_booking, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; n public.tfai_booking; v_lines uuid[];
BEGIN
  v_lines := ARRAY(SELECT (z.value ->> 'line')::uuid FROM jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) z);
  IF b.origin = 'BANK' THEN n := public.tfai_booking_void(p_company, p_user, b, p_reason, false);
  ELSE
    n := public.tfai_booking_next(p_company, p_user, b, jsonb_build_object('figures', b.figures - '{proofs,key}'::text[]), p_reason);
    PERFORM public.tfai_audit(p_company, p_user, 'BOOKING_APART', 'booking:' || b.id, jsonb_build_object('kind', b.kind, 'number', public.tfai_booking_number(b.no), 'version_no', n.version_no, 'entry_no', b.entry_no));
  END IF;
  FOR r IN SELECT (z.value ->> 'line')::uuid AS line, (z.value ->> 'was')::bigint AS was, coalesce((z.value ->> 'own')::boolean, false) AS own FROM jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) z ORDER BY 3 LOOP
    PERFORM public.tfai_line_apart(p_company, p_user, r.line, CASE WHEN r.own THEN b.entry_no ELSE r.was END, p_reason);
  END LOOP;
  PERFORM public.tfai_line_costs(p_company, p_user, v_lines);  -- a line that was marked "No invoice" before goes back to its account
  PERFORM public.tfai_invest_book(p_company, p_user);  -- and one that bought or sold a security to its entry
  RETURN n;
END $fn$;
-- The same payment stands on two statements whose periods overlap. Only a person can say so: two payments of the same amount are two payments.
CREATE FUNCTION public.tfai_line_double(p_company uuid, p_user bigint, p_line uuid, p_other uuid) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE a record; o record; v_reason text; e record;
BEGIN
  SELECT t.*, s.period_start, s.period_end INTO a FROM public.tfai_txn_line t JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id WHERE t.company_id = p_company AND t.id = p_line AND t.duplicate_of_id IS NULL;
  SELECT t.*, s.period_start, s.period_end INTO o FROM public.tfai_txn_line t JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id WHERE t.company_id = p_company AND t.id = p_other AND t.duplicate_of_id IS NULL;
  IF p_line = p_other THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'OTHER_LINE', 'line', p_other)); END IF;
  IF a.id IS NULL OR o.id IS NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'GONE', 'line', CASE WHEN a.id IS NULL THEN p_line ELSE p_other END)); END IF;
  IF (SELECT count(*) FROM public.tfai_bank_lines(p_company, ARRAY[p_line, p_other], true) z WHERE z.counts) < 2 THEN PERFORM public.tfai_refuse('E-LINE-UNCONFIRMED', '{"field": "line"}'); END IF;
  v_reason := CASE WHEN a.account_id <> o.account_id OR a.effect <> o.effect OR a.currency <> o.currency OR a.amount_minor <> o.amount_minor THEN 'OTHER_LINE' WHEN abs(a.posted_on - o.posted_on) > 10 THEN 'DAYS' WHEN a.statement_id = o.statement_id OR a.period_start > o.period_end OR o.period_start > a.period_end THEN 'STATEMENT'
    WHEN coalesce(public.tfai_line_used(p_company, p_other), 'EXCHANGE_RATE') <> 'EXCHANGE_RATE' AND NOT public.tfai_line_trade(p_company, p_other) THEN 'USED' END;
  IF v_reason IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', v_reason, 'line', p_other)); END IF;
  SELECT z.entry_no, z.entry_version, z.entry_state INTO e FROM public.tfai_bank_lines(p_company, ARRAY[p_other], public.tfai_line_trade(p_company, p_other)) z;
  IF e.entry_state = 'POSTED' THEN PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', e.entry_no, 'version_no', e.entry_version, 'void', true, 'reason', 'This line stands twice on the statements.')); END IF;
  UPDATE public.tfai_txn_line t SET duplicate_of_id = p_line WHERE t.company_id = p_company AND (t.id = p_other OR t.duplicate_of_id = p_other);
  PERFORM public.tfai_invest_book(p_company, p_user);
  PERFORM public.tfai_audit(p_company, p_user, 'LINE_DOUBLE', 'line:' || p_other, jsonb_build_object('day', o.posted_on, 'number', e.entry_no));
END $fn$;
-- The line counts again. A line that the import itself knew as a repetition of the same file stays out.
CREATE FUNCTION public.tfai_line_single(p_company uuid, p_user bigint, p_line uuid) RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t record;
BEGIN
  SELECT x.id, x.posted_on, x.duplicate_of_id, k.source_id = x.source_id AND k.source_row = x.source_row AS same INTO t FROM public.tfai_txn_line x JOIN public.tfai_txn_line k ON k.company_id = x.company_id AND k.id = x.duplicate_of_id WHERE x.company_id = p_company AND x.id = p_line;
  IF t.id IS NULL OR t.same THEN RETURN false; END IF;
  UPDATE public.tfai_txn_line x SET duplicate_of_id = NULL WHERE x.company_id = p_company AND x.id = p_line;
  PERFORM public.tfai_bank_book(p_company, p_user, ARRAY[p_line], '{}', false);
  PERFORM public.tfai_audit(p_company, p_user, 'LINE_SINGLE', 'line:' || p_line, jsonb_build_object('day', t.posted_on));
  RETURN true;
END $fn$;

-- ---- an entry and the paper that comes later
-- Entries without an invoice that an invoice could belong to: the same amount within 31 days, and the same party or name; without any party the amount alone makes a candidate. sure: the only one of that name, at most ten days apart, because the same amount can come every month.
CREATE FUNCTION public.tfai_booking_twins(p_company uuid, p_side text, p_head jsonb, p_bank boolean) RETURNS TABLE (id uuid, sure boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT q.id, coalesce(q.same, false) AND q.near AND count(*) FILTER (WHERE q.same) OVER () = 1 FROM (
    SELECT b.id, b.party_id, abs(b.day - (p_head ->> 'day')::date) <= 10 AS near, b.party_id::text = p_head ->> 'party' OR public.tfai_party_in(t.name, p_head ->> 'name') OR public.tfai_party_in(p_head ->> 'name', concat_ws(' ', t.name, b.content ->> 'what', b.figures ->> 'says')) AS same
      FROM public.tfai_booking_now(p_company) b LEFT JOIN public.tfai_trade_now(p_company, NULL) t ON t.id = b.party_id
     WHERE b.state = 'POSTED' AND b.kind = ANY (CASE p_side WHEN 'EXPENSE' THEN '{OUT,PRIVATE}' ELSE '{IN}' END::text[]) AND b.figures ->> 'paper' IN ('MISSING', 'NONE', 'ADDED') AND p_head ->> 'kind' = 'BILL' AND b.amount_minor = (p_head ->> 'total')::numeric AND b.currency = p_head ->> 'currency'
       AND abs(b.day - (p_head ->> 'day')::date) <= 31 AND NOT (coalesce(p_bank, false) AND b.figures ? 'proofs')) q
   WHERE q.same OR (q.same IS NOT TRUE AND q.party_id IS NULL)
$fn$;
-- What a person said about an entry, as lines and payer of the bill that takes its place. With one part the account of the acceptance counts; more parts are carried over with their amounts before tax.
CREATE FUNCTION public.tfai_booking_given(b public.tfai_booking) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN b.kind = 'PRIVATE' THEN jsonb_build_object('payer', jsonb_build_object('what', 'PERSON', 'person', b.content -> 'person')) ELSE '{}'::jsonb END
    || CASE WHEN jsonb_array_length(b.content -> 'parts') > 1 THEN jsonb_build_object('lines', (SELECT jsonb_agg((z.value - '{tax,gst,amount}'::text[]) || CASE WHEN z.n < jsonb_array_length(b.content -> 'parts') THEN jsonb_build_object('amount', public.tfai_minor_decimal((b.figures #>> ARRAY['lines', (z.n - 1)::text, 'net'])::numeric::bigint, b.currency)) ELSE '{}'::jsonb END
        || CASE WHEN coalesce(z.value ->> 'tax', '0') = '0' THEN '{"hst": "NO"}'::jsonb ELSE '{}'::jsonb END ORDER BY z.n) FROM jsonb_array_elements(b.content -> 'parts') WITH ORDINALITY z (value, n))) ELSE '{}'::jsonb END
$fn$;
-- The bill takes the place of the entry: its bank line pays the bill; without one, the entry becomes a payment by hand of the same day and account.
CREATE FUNCTION public.tfai_booking_yield(p_company uuid, p_user bigint, p_booking uuid, p_bill uuid, p_reason text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking; r record; c record; y public.tfai_payment; v_line uuid; v_reason text := coalesce(p_reason, 'The invoice arrived.'); v_side text;
BEGIN
  SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = p_booking;
  IF b.id IS NULL OR b.state <> 'POSTED' THEN RETURN; END IF;
  SELECT x.* INTO r FROM public.tfai_bill_rows(p_company, NULL, NULL, p_bill) x;
  v_line := (b.figures #>> '{proofs,0,line}')::uuid;
  IF v_line IS NOT NULL THEN b := public.tfai_booking_back(p_company, p_user, b, v_reason); END IF;
  IF b.state = 'POSTED' THEN b := public.tfai_booking_void(p_company, p_user, b, v_reason, true); END IF;
  IF r.content ? 'payer' THEN RETURN; END IF;
  IF v_line IS NOT NULL THEN PERFORM public.tfai_bill_pay(p_company, p_user, v_line, ARRAY[p_bill]); RETURN; END IF;
  v_side := CASE b.kind WHEN 'IN' THEN 'INCOME' ELSE 'EXPENSE' END;
  SELECT * INTO c FROM public.tfai_settle_check(p_company, v_side, 'PAYMENT', jsonb_build_object('customer', r.customer_id, 'day', b.day, 'account', b.account_id, 'amount', public.tfai_minor_decimal(b.amount_minor, b.currency), 'shares', jsonb_build_array(jsonb_build_object('invoice', p_bill, 'amount', public.tfai_minor_decimal(least(r.open_minor, b.amount_minor), b.currency)))), y, NULL);
  IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
  PERFORM public.tfai_settle_write(p_company, p_user, v_side, 'PAYMENT', gen_random_uuid(), y, c.content, c.figures, c.entry, NULL, 'PERSON', NULL, NULL);
END $fn$;
-- "Match invoices" gave these lines to this invoice: the entry on them gives way to its bill when it has the same amount; else it only frees its line, and no other entry with a bank line is taken for it
CREATE FUNCTION public.tfai_booking_press(p_company uuid, p_source uuid, p_lines jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid; b public.tfai_booking; d jsonb;
BEGIN
  v_id := public.tfai_booking_of(p_company, ARRAY(SELECT public.tfai_uuid(z.value) FROM jsonb_array_elements_text(coalesce(p_lines, '[]')) z));
  IF v_id IS NULL THEN RETURN '{"bank": true}'; END IF;
  SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = v_id; d := public.tfai_bill_doc(p_company, p_source);
  RETURN CASE WHEN b.amount_minor = (d ->> 'total')::numeric AND b.currency = d ->> 'cur' AND (b.kind = 'IN') = (d ->> 'side' = 'INCOME') THEN jsonb_build_object('join', v_id) ELSE '{"bank": true}'::jsonb END;
END $fn$;
-- the entry on a bank line gives its line free, because a person said what the line pays
CREATE FUNCTION public.tfai_booking_free(p_company uuid, p_user bigint, p_line uuid, p_reason text) RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking;
BEGIN
  SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = public.tfai_booking_of(p_company, ARRAY[p_line]);
  IF b.id IS NULL THEN RETURN false; END IF;
  b := public.tfai_booking_back(p_company, p_user, b, p_reason);
  IF b.state = 'POSTED' THEN PERFORM public.tfai_booking_void(p_company, p_user, b, p_reason, true); END IF;
  RETURN true;
END $fn$;
-- "No invoice" for a bank line that a person booked already: the entry carries the mark, and a tax that was typed becomes part of the cost. false: no entry holds the line.
CREATE FUNCTION public.tfai_booking_mark(p_company uuid, p_user bigint, p_line uuid, p_on boolean, p_account text, p_reason text) RETURNS boolean LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking; c record; v jsonb; v_account uuid;
BEGIN
  SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = public.tfai_booking_of(p_company, ARRAY[p_line]);
  IF b.id IS NULL THEN RETURN false; END IF;
  v := b.content -> 'parts';
  IF p_on AND b.kind = 'OUT' THEN SELECT jsonb_agg(z.value - '{tax,gst}'::text[] ORDER BY z.n) INTO v FROM jsonb_array_elements(v) WITH ORDINALITY z (value, n); END IF;
  IF p_on AND jsonb_array_length(v) = 1 THEN v_account := public.tfai_line_costs_account(p_company, p_account); IF v_account IS NOT NULL THEN v := jsonb_build_array((v -> 0) || jsonb_build_object('account', v_account)); END IF; END IF;
  SELECT * INTO c FROM public.tfai_booking_plan(p_company, b.kind, jsonb_build_object('no_paper', CASE WHEN p_on THEN 'YES' ELSE 'NO' END, 'parts', v), public.tfai_booking_fixed(b), b);
  IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
  PERFORM public.tfai_booking_write(p_company, p_user, b.kind, b.id, b, c, coalesce(p_reason, CASE WHEN p_on THEN 'There is no invoice.' ELSE 'The mark No invoice ended.' END), NULL, NULL, NULL);
  RETURN true;
END $fn$;
-- GST/HST of money received without an invoice of its own: the sales that the return adds to the invoices, one row for each tax of an entry. A zero-rated sale counts too; money without a GST/HST choice does not.
CREATE FUNCTION public.tfai_booking_sales(p_company uuid, p_from date, p_to date) RETURNS SETOF jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('id', 'BOOKING:' || b.id || ':' || q.tax, 'key', 'BOOKING:' || b.id, 'booking', b.id, 'entry_no', b.entry_no, 'issue', b.day, 'party', coalesce(t.name, b.content ->> 'what', b.figures ->> 'says'), 'number', public.tfai_booking_number(b.no), 'value', q.cad + q.gst, 'tax_value', q.gst))
    FROM public.tfai_booking_now(p_company) b LEFT JOIN public.tfai_trade_now(p_company, NULL) t ON t.id = b.party_id
    CROSS JOIN LATERAL (SELECT z.value ->> 'tax' AS tax, sum((f.value ->> 'cad')::numeric)::bigint AS cad, sum((f.value ->> 'tax')::numeric)::bigint AS gst FROM jsonb_array_elements(b.content -> 'parts') WITH ORDINALITY z (value, n) JOIN jsonb_array_elements(b.figures -> 'lines') WITH ORDINALITY f (value, n) ON f.n = z.n WHERE z.value ? 'tax' GROUP BY 1) q
   WHERE b.state = 'POSTED' AND b.kind = 'IN' AND b.day BETWEEN p_from AND p_to
$fn$;

-- ---- a year that a person marked as reviewed, or whose return was filed
-- A change needs a reason there; a year whose books are kept elsewhere takes no entry, so nothing is asked for it. With p_go the mark "reviewed" ends before the change is written; without it only the fault is told.
CREATE FUNCTION public.tfai_booking_year(p_company uuid, p_user bigint, p_days date[], p_reason text, p_go boolean) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period; v_stage text; v_label text;
BEGIN
  FOR per IN SELECT f.* FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.id IN (SELECT y.period_id FROM public.tfai_book_years(p_company) y) AND public.tfai_year_locked(p_company, f.end_date) IS NULL AND EXISTS (SELECT 1 FROM unnest(p_days) d WHERE d BETWEEN f.start_date AND f.end_date) ORDER BY f.start_date LOOP
    CONTINUE WHEN (public.tfai_year_review_last(p_company, per.id)).act IS DISTINCT FROM 'REVIEWED' AND NOT public.tfai_year_filed(p_company, per);
    v_stage := public.tfai_year_stage(p_company, per); v_label := public.tfai_fiscal_year_no(per)::text;
    CONTINUE WHEN v_stage NOT IN ('REVIEWED', 'FILED');
    IF length(coalesce(p_reason, '')) < 3 THEN
      RETURN public.tfai_trade_fault('reason', 'F-507', CASE v_stage WHEN 'FILED' THEN 'The return of ' || v_label || ' was filed. Enter the reason for the change, at least 3 characters.' ELSE 'The year ' || v_label || ' is marked as reviewed. Enter the reason for the change, at least 3 characters.' END);
    END IF;
    IF p_go AND v_stage = 'REVIEWED' THEN PERFORM public.tfai_year_review_set_do(p_company, p_user, jsonb_build_object('act', 'WITHDRAWN', 'note', p_reason, 'period_end', per.end_date)); END IF;
  END LOOP;
  RETURN '[]';
END $fn$;

-- ---- what a page and a call may send
CREATE FUNCTION public.tfai_booking_vals(p_kind text, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := coalesce(p -> 'values', '{}'); k text; v_list text := CASE p_kind WHEN 'JOURNAL' THEN 'lines' ELSE 'parts' END; v_keys text[]; v_items text[];
BEGIN
  IF jsonb_typeof(v) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  v_keys := ARRAY(SELECT f.field FROM public.tfai_booking_fields() f WHERE p_kind = ANY (f.kinds) ORDER BY f.n) || 'files'::text || CASE p_kind WHEN 'MOVE' THEN '{account,to,amount,to_amount}' WHEN 'PRIVATE' THEN '{amount,parts}' WHEN 'JOURNAL' THEN '{lines}' ELSE '{account,amount,parts}' END::text[];
  SELECT z INTO k FROM jsonb_object_keys(v) z WHERE z <> ALL (v_keys) ORDER BY 1 LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', to_jsonb(v_keys))); END IF;
  IF jsonb_typeof(v -> v_list) = 'array' THEN
    v_items := CASE p_kind WHEN 'JOURNAL' THEN '{account,debit,credit,currency,foreign,rate,source,party,tag,note}' ELSE '{account,amount,tax,gst,tag,note,from,to,category,class,in_service,name}' END::text[];
    SELECT q.k INTO k FROM jsonb_array_elements(v -> v_list) z CROSS JOIN LATERAL jsonb_object_keys(CASE WHEN jsonb_typeof(z.value) = 'object' THEN z.value ELSE '{}' END) q (k) WHERE q.k <> ALL (v_items) ORDER BY 1 LIMIT 1;
    IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', v_list || '.' || left(k, 40), 'allowed', to_jsonb(v_items))); END IF;
  END IF;
  RETURN v;
END $fn$;
-- the accounts that a list offers; the same rule as tfai_booking_account
CREATE FUNCTION public.tfai_booking_choices(p_company uuid, p_use text, p_keep uuid[]) RETURNS SETOF public.tfai_chart_account LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.* FROM public.tfai_chart_account a WHERE a.company_id = p_company AND (a.state = 'ACTIVE' OR a.id = ANY (p_keep)) AND CASE p_use WHEN 'MONEY' THEN coalesce(a.special IN ('BANK', 'CARD', 'CASH'), false)
    ELSE coalesce(a.special, '') <> ALL ('{RECEIVABLE,PAYABLE}'::text[]) AND (a.special IS DISTINCT FROM 'CLARIFY' OR p_use = 'JOURNAL' AND public.tfai_clarify_opening(p_company)) AND (p_use = 'JOURNAL' OR coalesce(a.special, '') <> ALL ('{BANK,CARD,CASH,RETAINED}'::text[])) AND coalesce(a.purpose, '') <> ALL ('{SUPPLIER_CREDIT,DEPOSIT}'::text[])
      AND a.id NOT IN (SELECT public.tfai_book_deposits(p_company)) AND a.id NOT IN (SELECT public.tfai_book_ahead(p_company)) END
$fn$;

-- ---- the transactions as rows
-- Every entry of the ledger in its newest version, with what the list filters and adds up: the money that came in or went out over all bank, card and cash accounts, the party, the tags, the accounts, and whether its paper is there.
-- p_account: the debit and credit of that account. p_nos: only these entries.
CREATE FUNCTION public.tfai_entry_rows(p_company uuid, p_from date, p_to date, p_account uuid, p_nos bigint[]) RETURNS TABLE (entry_no bigint, entry_id uuid, version_no int, kind text, state text, origin text, day date, says text, reason text, by_id bigint, at timestamptz, total bigint,
    party text, tags text[], accounts uuid[], net bigint, money boolean, foreign_minor bigint, currency text, debit bigint, credit bigint, number text, paper text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH n AS MATERIALIZED (SELECT DISTINCT ON (x.entry_no) x.* FROM public.tfai_entry x WHERE x.company_id = p_company AND (p_nos IS NULL OR x.entry_no = ANY (p_nos)) ORDER BY x.entry_no, x.version_no DESC),
  k AS MATERIALIZED (SELECT c.id, coalesce(c.special IN ('BANK', 'CARD', 'CASH'), false) AS money FROM public.tfai_chart_account c WHERE c.company_id = p_company),
  l AS MATERIALIZED (SELECT q.entry_id, min(q.party) AS party, array_agg(DISTINCT q.tag) FILTER (WHERE q.tag IS NOT NULL) AS tags, array_agg(DISTINCT q.account_id) AS accounts, sum(q.debit_minor - q.credit_minor) FILTER (WHERE k.money) AS net, bool_or(k.money) AS money,
      (array_agg(q.foreign_minor ORDER BY q.line_no) FILTER (WHERE q.foreign_minor IS NOT NULL))[1] AS foreign_minor, (array_agg(q.currency ORDER BY q.line_no) FILTER (WHERE q.foreign_minor IS NOT NULL))[1] AS currency,
      sum(q.debit_minor) FILTER (WHERE q.account_id = p_account) AS debit, sum(q.credit_minor) FILTER (WHERE q.account_id = p_account) AS credit
      FROM n JOIN public.tfai_entry_line q ON q.company_id = p_company AND q.entry_id = n.id JOIN k ON k.id = q.account_id WHERE (p_from IS NULL OR n.entry_date >= p_from) AND (p_to IS NULL OR n.entry_date <= p_to) GROUP BY q.entry_id),
  b AS MATERIALIZED (SELECT x.entry_no, public.tfai_booking_number(x.no) AS number, x.figures ->> 'paper' AS paper FROM public.tfai_booking_now(p_company) x WHERE x.state = 'POSTED'),
  i AS MATERIALIZED (SELECT x.entry_no, public.tfai_bill_number(x.no, x.number) AS number, CASE WHEN x.source_id IS NULL THEN 'MISSING' ELSE 'THERE' END AS paper FROM public.tfai_bill_now(p_company) x WHERE x.state = 'POSTED')
  SELECT n.entry_no, n.id, n.version_no, n.kind, n.state, n.origin, n.entry_date, n.description, n.reason, n.recorded_by_id::bigint, n.recorded_at, n.total_minor, l.party, l.tags, l.accounts, l.net::bigint, l.money, l.foreign_minor, l.currency, l.debit::bigint, l.credit::bigint, coalesce(b.number, i.number),
         CASE WHEN n.state = 'VOID' OR n.kind = 'CLARIFY' THEN NULL ELSE coalesce(b.paper, i.paper, CASE WHEN n.kind IN ('INVOICE', 'CREDIT_NOTE') THEN 'THERE' WHEN n.kind IN ('COST', 'INCOME') AND n.origin = 'PROGRAM' THEN 'NONE' ELSE 'NOT_NEEDED' END) END
    FROM n JOIN l ON l.entry_id = n.id LEFT JOIN b ON b.entry_no = n.entry_no LEFT JOIN i ON i.entry_no = n.entry_no
$fn$;
-- What an entry belongs to: a payment, a bill or invoice that came as a paper, an invoice made here, an entry of a person, or an act of the company such as a pay run. The one in force comes first when two had the same number.
CREATE FUNCTION public.tfai_entry_owner(p_company uuid, p_nos bigint[]) RETURNS TABLE (entry_no bigint, owner text, side text, kind text, id uuid, number text, live boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (q.entry_no) q.* FROM (
    SELECT y.entry_no, 'PAYMENT' AS owner, y.side, y.kind, y.id, y.no::text AS number, y.state = 'POSTED' AS live FROM public.tfai_settle_now(p_company) y
    UNION ALL SELECT b.entry_no, 'BILL', b.side, b.kind, b.id, public.tfai_bill_number(b.no, b.number), b.state = 'POSTED' FROM public.tfai_bill_now(p_company) b
    UNION ALL SELECT k.entry_no, 'BOOKING', NULL, k.kind, k.id, public.tfai_booking_number(k.no), k.state = 'POSTED' FROM public.tfai_booking_now(p_company) k
    UNION ALL SELECT s.entry_no, 'SALE', 'INCOME', d.kind, d.id, NULL, true FROM public.tfai_entry_source s JOIN public.tfai_sale_document d ON d.company_id = s.company_id AND d.id = public.tfai_uuid(s.source_id) WHERE s.company_id = p_company AND s.entry_no = ANY (p_nos) AND s.source_kind = 'CUSTOMER_INVOICE'
    UNION ALL SELECT t.entry_no, 'ACT', NULL, t.act, NULL, t.key, true FROM public.tfai_book_act t WHERE t.company_id = p_company AND t.entry_no = ANY (p_nos)) q
   WHERE q.entry_no = ANY (p_nos) ORDER BY q.entry_no, q.live DESC
$fn$;
-- the accounts to name for an entry: what it was for; the tax, the open invoices and the money itself only when there is nothing else
CREATE FUNCTION public.tfai_entry_accounts(p_company uuid, p_accounts uuid[]) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'names', q.names) ORDER BY q.k) FROM (
    SELECT z.*, row_number() OVER (ORDER BY z.grp, lower(z.name)) AS k FROM (SELECT a.id, a.name, a.names, a.grp, dense_rank() OVER (ORDER BY CASE WHEN a.special IN ('BANK', 'CARD', 'CASH') THEN 3 WHEN a.special IN ('TAX', 'RECEIVABLE', 'PAYABLE') THEN 2 ELSE 1 END) AS r
      FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = ANY (p_accounts)) z WHERE z.r = 1) q WHERE q.k <= 4
$fn$;
CREATE FUNCTION public.tfai_entry_lines_shown(p_company uuid, p_entry uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', a.name, 'names', a.names, 'debit', CASE WHEN l.debit_minor > 0 THEN public.tfai_sale_money(l.debit_minor, 'CAD') END, 'credit', CASE WHEN l.credit_minor > 0 THEN public.tfai_sale_money(l.credit_minor, 'CAD') END,
      'foreign', CASE WHEN l.foreign_minor IS NOT NULL THEN public.tfai_sale_money(l.foreign_minor, l.currency) END, 'currency', l.currency, 'rate', trim_scale(l.rate)::text, 'source', l.rate_source, 'party', l.party, 'tag', l.tag)) ORDER BY l.line_no), '[]'::jsonb)
    FROM public.tfai_entry_line l JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = l.account_id WHERE l.company_id = p_company AND l.entry_id = p_entry
$fn$;
-- What a waiting bank line is probably for. LAST: what a person chose the last time for the same words. AI: what an AI proposed. PARTY: the usual account of the only supplier whose name stands in the line. A person takes it or not.
CREATE FUNCTION public.tfai_booking_proposals(p_company uuid, p_lines uuid[]) RETURNS TABLE (line_id uuid, account_id uuid, tax text, party_id uuid, what text, by text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH l AS MATERIALIZED (SELECT x.line_id, x.incoming, x.says, public.tfai_booking_key(public.tfai_bank_says(x.says)) AS key FROM public.tfai_bank_lines(p_company, p_lines, true) x),
  c AS MATERIALIZED (SELECT a.id FROM public.tfai_booking_choices(p_company, 'PART', NULL) a),
  b AS MATERIALIZED (SELECT DISTINCT ON (x.kind, x.figures ->> 'key') x.kind = 'IN' AS incoming, x.figures ->> 'key' AS key, (x.content #>> '{parts,0,account}')::uuid AS account_id, x.content #>> '{parts,0,tax}' AS tax, x.party_id FROM public.tfai_booking_now(p_company) x
      WHERE x.state = 'POSTED' AND x.kind IN ('IN', 'OUT') AND jsonb_array_length(x.content -> 'parts') = 1 AND x.figures ? 'key' ORDER BY x.kind, x.figures ->> 'key', x.set_at DESC, x.no DESC),
  a AS MATERIALIZED (SELECT DISTINCT ON (z.line_id) z.* FROM public.tfai_booking_proposal z WHERE z.company_id = p_company AND z.line_id = ANY (p_lines) ORDER BY z.line_id, z.version_no DESC),
  t AS MATERIALIZED (SELECT l.line_id, min(y.id::text)::uuid AS party_id, public.tfai_uuid(min(y.content ->> 'account')) AS account_id FROM l JOIN public.tfai_trade_now(p_company, 'SUPPLIER') y ON NOT l.incoming AND y.state = 'ACTIVE' AND public.tfai_party_in(y.name, l.says) GROUP BY l.line_id HAVING count(*) = 1),
  q AS (SELECT 1 AS k, l.line_id, b.account_id, b.tax, b.party_id, NULL::text AS what, 'LAST' AS by FROM l JOIN b ON b.incoming = l.incoming AND b.key = l.key
    UNION ALL SELECT 2, a.line_id, a.account_id, a.content ->> 'tax', public.tfai_uuid(a.content ->> 'party'), a.content ->> 'what', 'AI' FROM a
    UNION ALL SELECT 3, t.line_id, t.account_id, NULL, t.party_id, NULL, 'PARTY' FROM t)
  SELECT DISTINCT ON (q.line_id) q.line_id, q.account_id, q.tax, q.party_id, q.what, q.by FROM q WHERE q.account_id IN (SELECT c.id FROM c) ORDER BY q.line_id, q.k
$fn$;

-- ---- one entry of a person, as a page shows it
CREATE FUNCTION public.tfai_booking_parts_shown(p_company uuid, p_parts jsonb, p_figures jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(z.value || jsonb_strip_nulls(jsonb_build_object('n', z.n, 'account_name', a.name, 'account_names', a.names, 'net', public.tfai_sale_money((p_figures #>> ARRAY['lines', (z.n - 1)::text, 'cad'])::numeric, 'CAD'), 'hst', public.tfai_sale_money(nullif((p_figures #>> ARRAY['lines', (z.n - 1)::text, 'tax'])::numeric, 0), 'CAD'),
      'asks', public.tfai_bill_asks(a))) ORDER BY z.n), '[]'::jsonb)
    FROM jsonb_array_elements(p_parts) WITH ORDINALITY z (value, n) LEFT JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = public.tfai_uuid(z.value ->> 'account') WHERE jsonb_typeof(z.value) = 'object'
$fn$;
CREATE FUNCTION public.tfai_booking_shown(f jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('currency', f -> 'currency', 'amount', public.tfai_sale_money((f ->> 'amount')::numeric, f ->> 'currency'), 'cad', CASE WHEN f ->> 'currency' <> 'CAD' THEN public.tfai_sale_money((f #>> '{value,cad}')::numeric, 'CAD') END, 'rate', f #> '{value,rate,rate}', 'source', f #> '{value,rate,rate_source}',
    'to_amount', public.tfai_sale_money((f #>> '{to,minor}')::numeric, f #>> '{to,currency}'), 'to_currency', f #> '{to,currency}', 'hst', public.tfai_sale_money(abs((f ->> 'hst')::numeric), 'CAD'), 'cost_hst', public.tfai_sale_money(abs((f ->> 'cost_hst')::numeric), f ->> 'currency'), 'paper', f -> 'paper'))
$fn$;
CREATE FUNCTION public.tfai_booking_files_shown(p_company uuid, p_files jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_agg(jsonb_build_object('source_id', s.id, 'name', s.original_filename) ORDER BY z.n) FROM jsonb_array_elements_text(coalesce(p_files, '[]')) WITH ORDINALITY z (value, n) JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = public.tfai_uuid(z.value)
$fn$;
CREATE FUNCTION public.tfai_booking_json(p_company uuid, b public.tfai_booking) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('id', b.id, 'no', b.entry_no, 'number', public.tfai_booking_number(b.no), 'kind', b.kind, 'state', b.state, 'version_no', b.version_no, 'day', b.day, 'what', b.content -> 'what', 'note', b.content -> 'note', 'no_paper', b.content -> 'no_paper', 'origin', b.origin, 'proved', CASE WHEN b.figures ? 'proofs' THEN true END,
      'account', (SELECT jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = b.account_id), 'to', (SELECT jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = public.tfai_uuid(b.content ->> 'to')),
      'party', (SELECT jsonb_build_object('id', t.id, 'name', t.name, 'kind', t.kind) FROM public.tfai_trade_now(p_company, NULL) t WHERE t.id = b.party_id), 'person', (SELECT z.value -> 'name' FROM jsonb_array_elements(public.tfai_press_persons(p_company)) z WHERE z.value ->> 'key' = b.content ->> 'person'),
      'parts', CASE WHEN b.content ? 'parts' THEN public.tfai_booking_parts_shown(p_company, b.content -> 'parts', b.figures) END, 'files', public.tfai_booking_files_shown(p_company, b.content -> 'files'), 'reason', b.reason, 'by', public.tfai_person_name(b.set_by_id), 'at', b.set_at))
    || public.tfai_booking_shown(b.figures)
$fn$;
-- the bank lines behind an entry, with the statement they stand on
CREATE FUNCTION public.tfai_entry_proofs(p_company uuid, p_lines uuid[]) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line', t.id, 'day', t.posted_on, 'says', public.tfai_bank_says(t.description), 'incoming', NOT public.tfai_line_out(a.kind, t.effect), 'amount', public.tfai_sale_money(t.amount_minor, t.currency), 'currency', t.currency, 'account', a.display_name, 'statement_id', t.statement_id, 'from', s.period_start, 'to', s.period_end, 'source_id', t.source_id,
      'double_of', t.duplicate_of_id, 'again', CASE WHEN t.duplicate_of_id IS NOT NULL THEN (SELECT (k.source_id, k.source_row) IS DISTINCT FROM (t.source_id, t.source_row) FROM public.tfai_txn_line k WHERE k.company_id = p_company AND k.id = t.duplicate_of_id) END)) ORDER BY t.posted_on, t.id)
    FROM public.tfai_txn_line t JOIN public.tfai_account a ON a.company_id = t.company_id AND a.id = t.account_id JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id WHERE t.company_id = p_company AND t.id = ANY (p_lines)
$fn$;
-- What a waiting line could be together with another one. HALF: the other half of money that moved between own accounts. DOUBLE: the same payment on two statements whose periods overlap; the other line is the one that counts.
CREATE FUNCTION public.tfai_booking_near(p_company uuid, p_line uuid) RETURNS TABLE (what text, line_id uuid, account text, day date, says text, incoming boolean, amount text, currency text, entry_no bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH l AS MATERIALIZED (SELECT x.* FROM public.tfai_bank_lines(p_company, ARRAY[p_line]) x WHERE x.counts),
  h AS (SELECT o.*, abs(o.day - l.day) AS far, o.currency <> l.currency AS other FROM l JOIN public.tfai_settle_waits(p_company) o ON o.incoming <> l.incoming AND o.account_id <> l.account_id AND (o.currency = l.currency AND o.minor = l.minor AND abs(o.day - l.day) <= 31 OR o.currency <> l.currency AND abs(o.day - l.day) <= 5) ORDER BY o.currency <> l.currency, abs(o.day - l.day), o.day LIMIT 8),
  s AS (SELECT t.id, s.period_start, s.period_end, t.statement_id, t.account_id, t.effect, t.amount_minor, t.currency, t.posted_on FROM l JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = l.line_id JOIN public.tfai_statement s ON s.company_id = p_company AND s.id = t.statement_id),
  d AS (SELECT o.id, abs(o.posted_on - s.posted_on) AS far FROM s JOIN public.tfai_txn_line o ON o.company_id = p_company AND o.account_id = s.account_id AND o.statement_id <> s.statement_id AND o.effect = s.effect AND o.amount_minor = s.amount_minor AND o.currency = s.currency AND abs(o.posted_on - s.posted_on) <= 10 AND o.duplicate_of_id IS NULL
      JOIN public.tfai_statement z ON z.company_id = p_company AND z.id = o.statement_id AND z.period_start <= s.period_end AND z.period_end >= s.period_start)
  SELECT 'HALF', h.line_id, h.account, h.day, h.says, h.incoming, public.tfai_sale_money(h.minor, h.currency), h.currency, h.entry_no FROM h
  UNION ALL SELECT 'DOUBLE', x.line_id, x.account, x.day, public.tfai_bank_says(x.says), x.incoming, public.tfai_sale_money(x.minor, x.currency), x.currency, x.entry_no FROM public.tfai_bank_lines(p_company, ARRAY(SELECT d.id FROM d), true) x WHERE x.counts
$fn$;

-- ---- one entry with everything that belongs to it
CREATE FUNCTION public.tfai_entry_number(p_company uuid, p_value text) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_value ~ '^[0-9]{1,15}$' THEN p_value::bigint ELSE coalesce((SELECT b.entry_no FROM public.tfai_booking_now(p_company) b WHERE b.id = public.tfai_uuid(p_value)), (SELECT s.entry_no FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.source_kind = 'STATEMENT_LINE' AND s.source_id = public.tfai_uuid(p_value)::text)) END
$fn$;
-- the entry of a person under a number of the ledger; a number can have had one before that was taken back, so the one in force comes first
CREATE FUNCTION public.tfai_booking_at(p_company uuid, p_no bigint) RETURNS public.tfai_booking LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT b.* FROM public.tfai_booking_now(p_company) b WHERE b.entry_no = p_no ORDER BY b.state = 'POSTED' DESC, b.set_at DESC, b.no DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_entry_state(p_state text, p_kind text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT CASE WHEN p_state = 'VOID' THEN 'VOID' WHEN p_kind = 'CLARIFY' THEN 'CLARIFY' ELSE 'POSTED' END $fn$;
CREATE FUNCTION public.tfai_entry_record(p_company uuid, p_no bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; o record; b public.tfai_booking; v jsonb; v_lines uuid[]; v_waits uuid; v_open boolean;
BEGIN
  SELECT x.* INTO r FROM public.tfai_entry_rows(p_company, NULL, NULL, NULL, ARRAY[p_no]) x;
  IF r.entry_no IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
  SELECT x.* INTO o FROM public.tfai_entry_owner(p_company, ARRAY[p_no]) x;
  IF o.owner = 'BOOKING' THEN SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = o.id; END IF;
  v_lines := ARRAY(SELECT public.tfai_uuid(s.source_id) FROM public.tfai_entry_source s WHERE s.company_id = p_company AND s.entry_no = p_no AND s.source_kind = 'STATEMENT_LINE');
  v_open := public.tfai_year_locked(p_company, r.day) IS NULL;
  v := jsonb_strip_nulls(jsonb_build_object('no', r.entry_no, 'kind', r.kind, 'state', public.tfai_entry_state(r.state, r.kind), 'version_no', r.version_no, 'day', r.day, 'says', r.says, 'party', r.party, 'total', public.tfai_sale_money(r.total, 'CAD'), 'paper', r.paper, 'origin', r.origin, 'reason', r.reason, 'by', public.tfai_person_name(r.by_id), 'at', r.at, 'closed', CASE WHEN NOT v_open THEN true END,
      'owner', CASE WHEN o.owner IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('what', o.owner, 'side', o.side, 'kind', o.kind, 'id', o.id, 'number', o.number, 'live', o.live)) END,
      'paper_source', CASE o.owner WHEN 'BILL' THEN (SELECT jsonb_build_object('source_id', x.source_id) FROM public.tfai_bill_now(p_company) x WHERE x.id = o.id AND x.source_id IS NOT NULL)
        WHEN 'ACT' THEN (SELECT jsonb_build_object('source_id', x.source_id) FROM public.tfai_dividend_plan x WHERE o.kind = 'DIVIDEND' AND x.company_id = p_company AND x.id = public.tfai_uuid(o.number) AND x.source_id IS NOT NULL ORDER BY x.version_no DESC LIMIT 1) END))
    || jsonb_build_object('lines', public.tfai_entry_lines_shown(p_company, r.entry_id), 'proofs', coalesce(public.tfai_entry_proofs(p_company, v_lines), '[]'::jsonb),
      'doubles', coalesce(public.tfai_entry_proofs(p_company, ARRAY(SELECT t.id FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.duplicate_of_id = ANY (v_lines))), '[]'::jsonb),
      'links', (SELECT coalesce(jsonb_agg(jsonb_build_object('no', q.entry_no, 'kind', q.kind, 'day', q.entry_date, 'says', q.description, 'amount', public.tfai_sale_money(q.cad, 'CAD')) ORDER BY q.entry_date, q.entry_no), '[]'::jsonb) FROM (
          SELECT e.entry_no, e.kind, e.entry_date, e.description, z.cad FROM (SELECT k.entry_no AS other, k.cad FROM public.tfai_book_links(p_company, ARRAY[p_no]) k UNION ALL SELECT k.target_no, k.amount_minor FROM public.tfai_payment_link k WHERE k.company_id = p_company AND k.entry_id = r.entry_id AND r.state = 'POSTED') z
            CROSS JOIN LATERAL (SELECT x.* FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = z.other ORDER BY x.version_no DESC LIMIT 1) e ORDER BY e.entry_date, e.entry_no LIMIT 50) q),
      'history', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', x.version_no, 'state', public.tfai_entry_state(x.state, x.kind), 'kind', x.kind, 'day', x.entry_date, 'says', x.description, 'total', public.tfai_sale_money(x.total_minor, 'CAD'), 'reason', x.reason, 'by', public.tfai_person_name(x.recorded_by_id), 'origin', x.origin, 'at', x.recorded_at, 'lines', public.tfai_entry_lines_shown(p_company, x.id))) ORDER BY x.version_no DESC)
                    FROM (SELECT z.* FROM public.tfai_entry z WHERE z.company_id = p_company AND z.entry_no = p_no ORDER BY z.version_no DESC LIMIT 50) x));
  IF b.id IS NOT NULL THEN
    v := v || jsonb_build_object('booking', public.tfai_booking_json(p_company, b), 'items', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line', i.value -> 'line', 'kind', i.value -> 'kind', 'item_id', i.value -> 'item_id', 'name', coalesce(e.content ->> 'name', e.content ->> 'party'), 'class', e.content -> 'tax_class', 'in_service', e.content -> 'in_service', 'from', e.content -> 'from', 'to', e.content -> 'to')) ORDER BY i.n), '[]'::jsonb)
        FROM jsonb_array_elements(coalesce(b.figures -> 'items', '[]'::jsonb)) WITH ORDINALITY i (value, n) JOIN LATERAL (SELECT x.content, x.state FROM public.tfai_register_entry x WHERE x.company_id = p_company AND x.item_id = (i.value ->> 'item_id')::uuid ORDER BY x.version_no DESC LIMIT 1) e ON e.state = 'ACTIVE'));
    IF b.state = 'POSTED' THEN v := v || jsonb_build_object('fits', (SELECT coalesce(jsonb_agg(f.value || jsonb_build_object('account', a.name) ORDER BY s.side, f.n), '[]'::jsonb) FROM public.tfai_booking_sides(p_company) s JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = s.account_id CROSS JOIN LATERAL jsonb_array_elements(public.tfai_settle_fits(p_company, s.account_id, s.incoming, s.minor, s.day)) WITH ORDINALITY f (value, n) WHERE s.id = b.id)); END IF;
  END IF;
  v_waits := CASE WHEN r.state = 'POSTED' AND r.kind = 'CLARIFY' THEN v_lines[1] END;
  IF v_waits IS NOT NULL THEN
    v := v || jsonb_build_object('line', v_waits, 'offers', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', q.code, 'kind', q.kind, 'id', q.id, 'no', q.no, 'number', q.number, 'customer', q.customer, 'day', q.day)) ORDER BY q.day, q.no), '[]'::jsonb) FROM public.tfai_settle_offers(p_company) q WHERE q.line_id = v_waits),
      'proposal', (SELECT jsonb_strip_nulls(jsonb_build_object('account', jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names), 'tax', q.tax, 'party', (SELECT t.name FROM public.tfai_trade_now(p_company, NULL) t WHERE t.id = q.party_id), 'what', q.what, 'by', q.by)) FROM public.tfai_booking_proposals(p_company, ARRAY[v_waits]) q JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = q.account_id),
      'near', (SELECT coalesce(jsonb_agg(jsonb_build_object('what', q.what, 'line', q.line_id, 'account', q.account, 'day', q.day, 'says', q.says, 'incoming', q.incoming, 'amount', q.amount, 'currency', q.currency, 'no', q.entry_no) ORDER BY q.what, q.day), '[]'::jsonb) FROM public.tfai_booking_near(p_company, v_waits) q));
  ELSIF r.state = 'POSTED' AND r.origin = 'PROGRAM' AND r.kind IN ('COST', 'INCOME') AND o.owner IS NULL AND cardinality(v_lines) = 1 THEN v := v || jsonb_build_object('line', v_lines[1], 'marked', true);
  ELSIF cardinality(v_lines) = 1 AND public.tfai_line_trade(p_company, v_lines[1]) THEN
    v := v || (SELECT jsonb_build_object('line', v_lines[1], 'trade', jsonb_build_object('action', t.action, 'security', t.security, 'units', public.tfai_units_text(t.units))) FROM public.tfai_security_trade t WHERE t.company_id = p_company AND t.line_id = v_lines[1]);
  END IF;
  RETURN v;
END $fn$;

-- ---- the form: it works out what a person would record and stores nothing
CREATE FUNCTION public.tfai_booking_defaults(p_company uuid, p_kind text, p_line uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_kind NOT IN ('IN', 'OUT') THEN '{}'::jsonb ELSE coalesce(
    (SELECT jsonb_strip_nulls(jsonb_build_object('no_paper', 'YES', 'parts', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('account', public.tfai_line_costs_account(p_company, z.account)))))) FROM (SELECT m.* FROM public.tfai_line_no_invoice m WHERE m.company_id = p_company AND m.line_id = p_line ORDER BY m.version_no DESC LIMIT 1) z WHERE z.state = 'MARKED'),
    (SELECT jsonb_strip_nulls(jsonb_build_object('party', q.party_id, 'what', q.what, 'proposed', q.by, 'parts', jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('account', q.account_id, 'tax', CASE WHEN q.tax <> 'AMOUNT' AND (p_kind = 'IN' OR q.tax <> '0') THEN q.tax END))))) FROM public.tfai_booking_proposals(p_company, ARRAY[p_line]) q), '{}'::jsonb) END
$fn$;
CREATE FUNCTION public.tfai_booking_form(p_company uuid, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking; s public.tfai_booking; l record; c record; v_kind text; v_line uuid := public.tfai_uuid(p ->> 'line'); v_base jsonb := '{}'; v_fixed jsonb := '{}'; v_typed jsonb; v_given jsonb; v_values jsonb; v_list text; v_items jsonb; v_keep uuid[]; v_day date; v_by text; v_money boolean; v_debit numeric; v_credit numeric; v_reg record;
BEGIN
  IF p ? 'line' AND v_line IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
  IF p ? 'id' THEN
    SELECT x.* INTO b FROM public.tfai_booking_at(p_company, public.tfai_entry_number(p_company, p ->> 'id')) x;
    IF b.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF b.state <> 'POSTED' THEN PERFORM public.tfai_refuse('E-BOOKING-STATE', jsonb_build_object('number', public.tfai_booking_number(b.no), 'state', b.state)); END IF;
    v_kind := b.kind; v_fixed := public.tfai_booking_fixed(b);
  ELSIF p ? 'copy' THEN
    SELECT x.* INTO s FROM public.tfai_booking_at(p_company, public.tfai_entry_number(p_company, p ->> 'copy')) x;
    IF s.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "copy"}'); END IF;
    v_kind := s.kind; v_base := s.content - '{files,no_paper}'::text[] || jsonb_build_object('day', public.tfai_today());
  ELSIF v_line IS NOT NULL THEN
    SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line], true) x;
    v_kind := CASE WHEN p ? 'kind' THEN public.tfai_sale_kind(p, '{IN,OUT,MOVE}') WHEN l.incoming THEN 'IN' ELSE 'OUT' END;
    PERFORM public.tfai_booking_line_ok(p_company, v_line, CASE v_kind WHEN 'IN' THEN true WHEN 'OUT' THEN false ELSE l.incoming END);
    v_fixed := public.tfai_booking_from(v_kind, l); v_base := public.tfai_booking_defaults(p_company, v_kind, v_line); v_by := v_base ->> 'proposed'; v_base := v_base - 'proposed';
  ELSE
    v_kind := CASE WHEN p ? 'kind' THEN public.tfai_sale_kind(p, '{IN,OUT,MOVE,PRIVATE,JOURNAL}') ELSE 'OUT' END;
    v_base := jsonb_build_object('day', public.tfai_today());
  END IF;
  v_typed := public.tfai_booking_vals(v_kind, p); v_given := CASE WHEN p ? 'values' THEN v_typed ELSE v_base END;
  SELECT * INTO c FROM public.tfai_booking_plan(p_company, v_kind, v_given, v_fixed, b);
  v_list := CASE v_kind WHEN 'JOURNAL' THEN 'lines' ELSE 'parts' END;
  v_values := (coalesce(b.content, '{}') || v_base || c.content || v_typed || (v_fixed - '{line,incoming,says,other,was}'::text[])) - v_list;
  v_items := CASE WHEN v_kind = 'MOVE' THEN '[]'::jsonb WHEN jsonb_typeof(v_given -> v_list) = 'array' THEN v_given -> v_list WHEN jsonb_array_length(c.content -> v_list) > 0 THEN c.content -> v_list ELSE '[{}]'::jsonb END;
  IF v_kind = 'JOURNAL' AND jsonb_array_length(v_items) < 2 THEN v_items := v_items || '[{}]'::jsonb; END IF;
  v_keep := ARRAY(SELECT public.tfai_uuid(z.value ->> 'account') FROM jsonb_array_elements(v_items) z WHERE jsonb_typeof(z.value) = 'object') || public.tfai_uuid(v_values ->> 'account') || public.tfai_uuid(v_values ->> 'to');
  v_day := (c.head ->> 'day')::date; v_money := v_kind IN ('IN', 'OUT', 'MOVE');
  SELECT sum((z.value ->> 'debit')::numeric), sum((z.value ->> 'credit')::numeric) INTO v_debit, v_credit FROM jsonb_array_elements(CASE WHEN v_kind = 'JOURNAL' THEN c.content -> 'lines' ELSE '[]'::jsonb END) z;
  SELECT * INTO v_reg FROM public.tfai_gst_registration(p_company);
  RETURN jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'id', b.id, 'no', b.entry_no, 'ref', CASE WHEN b.id IS NOT NULL THEN public.tfai_booking_number(b.no) END, 'version_no', b.version_no, 'copy', CASE WHEN s.id IS NOT NULL THEN public.tfai_booking_number(s.no) END, 'proposed', v_by, 'proved', CASE WHEN b.figures ? 'proofs' THEN true END,
      'line', CASE WHEN b.id IS NULL THEN public.tfai_entry_proofs(p_company, ARRAY[v_line]) -> 0 END, 'fixed', (SELECT jsonb_agg(k ORDER BY k) FROM jsonb_object_keys(v_fixed) k WHERE k <> ALL ('{line,incoming,says,other,was}'::text[])),
      'debit', public.tfai_sale_money(v_debit * 100, 'CAD'), 'credit', public.tfai_sale_money(v_credit * 100, 'CAD'), 'difference', CASE WHEN v_kind = 'JOURNAL' THEN public.tfai_sale_money(abs(coalesce(v_debit, 0) - coalesce(v_credit, 0)) * 100, 'CAD') END, 'higher', CASE WHEN v_debit > coalesce(v_credit, 0) THEN 'DEBIT' WHEN v_credit > coalesce(v_debit, 0) THEN 'CREDIT' END,
      'gst', jsonb_build_object('registered', coalesce(v_reg.registered AND (v_reg.since IS NULL OR v_day IS NULL OR v_day >= v_reg.since), false), 'since', v_reg.since, 'method', CASE WHEN v_day IS NOT NULL THEN coalesce((public.tfai_gst_method_on(p_company, v_day)).method, 'REGULAR') END),
      -- a bank line that shows this already, and an open invoice of exactly this amount
      'fits', CASE WHEN b.id IS NULL AND v_line IS NULL AND c.faults = '[]'::jsonb THEN (SELECT jsonb_agg(f.value || jsonb_build_object('account', a.name) ORDER BY q.n, f.n) FROM jsonb_array_elements(c.figures -> 'sides') WITH ORDINALITY q (value, n) JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = (q.value ->> 'account')::uuid
                 CROSS JOIN LATERAL jsonb_array_elements(public.tfai_settle_fits(p_company, a.id, (q.value ->> 'incoming')::boolean, (q.value ->> 'minor')::bigint, v_day)) WITH ORDINALITY f (value, n)) END,
      'bills', CASE WHEN b.id IS NULL AND v_kind IN ('IN', 'OUT') AND c.content ? 'amount' AND c.head ? 'currency' THEN (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', q.id, 'number', q.number, 'customer', q.customer, 'customer_id', q.customer_id, 'day', q.doc_date, 'paper', CASE WHEN q.paper THEN true END)) ORDER BY q.doc_date, q.no) FROM (SELECT x.* FROM public.tfai_settle_open(p_company, CASE v_kind WHEN 'IN' THEN 'INCOME' ELSE 'EXPENSE' END, NULL, NULL) x
                 WHERE NOT x.back AND x.currency = c.head ->> 'currency' AND x.left_minor = (c.head ->> 'amount')::bigint ORDER BY x.doc_date, x.no LIMIT 5) q) END))
    || jsonb_build_object('values', v_values, 'items', CASE WHEN v_kind IN ('IN', 'OUT', 'PRIVATE') THEN (SELECT coalesce(jsonb_agg(z.value || jsonb_strip_nulls(jsonb_build_object('gross', c.content #> ARRAY['parts', (z.n - 1)::text, 'amount'])) ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements(public.tfai_booking_parts_shown(p_company, v_items, c.figures)) WITH ORDINALITY z (value, n)) ELSE v_items END, 'figures', public.tfai_booking_shown(c.figures))
    || CASE WHEN p ? 'values' THEN jsonb_build_object('faults', c.faults) ELSE '{}'::jsonb END
    || jsonb_build_object('choices', jsonb_strip_nulls(jsonb_build_object(
      'money', CASE WHEN v_money THEN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names, 'currency', coalesce(a.currency, 'CAD'), 'special', a.special)) ORDER BY array_position('{BANK,CASH,CARD}'::text[], a.special), lower(a.name)), '[]'::jsonb) FROM public.tfai_booking_choices(p_company, 'MONEY', v_keep) a) END,
      'accounts', CASE WHEN v_kind <> 'MOVE' THEN (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names, 'group', a.grp, 'currency', CASE WHEN a.currency <> 'CAD' THEN a.currency END, 'asset', CASE WHEN v_kind IN ('OUT', 'PRIVATE') THEN public.tfai_bill_asks(a) END))
                  ORDER BY array_position(CASE v_kind WHEN 'IN' THEN '{INCOME,LIABILITY,ASSET,EQUITY,EXPENSE}' WHEN 'JOURNAL' THEN '{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}' ELSE '{EXPENSE,ASSET,LIABILITY,EQUITY,INCOME}' END::text[], a.grp), lower(a.name)), '[]'::jsonb) FROM public.tfai_booking_choices(p_company, CASE v_kind WHEN 'JOURNAL' THEN 'JOURNAL' ELSE 'PART' END, v_keep) a) END,
      'persons', CASE WHEN v_kind = 'PRIVATE' THEN public.tfai_press_persons(p_company) END,
      'parties', CASE WHEN v_kind IN ('IN', 'OUT', 'PRIVATE') THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'kind', q.kind) ORDER BY q.kind = CASE v_kind WHEN 'IN' THEN 'SUPPLIER' ELSE 'CUSTOMER' END, lower(q.name)), '[]'::jsonb) FROM (SELECT t.id, t.name, t.kind FROM public.tfai_trade_now(p_company, NULL) t WHERE t.kind IN ('SUPPLIER', 'CUSTOMER') AND (t.state = 'ACTIVE' OR t.id::text = v_values ->> 'party') ORDER BY lower(t.name) LIMIT 4000) q) END,
      'currencies', CASE WHEN v_kind IN ('PRIVATE', 'JOURNAL') THEN (SELECT jsonb_agg(x.code ORDER BY x.code <> 'CAD', x.code <> 'USD', x.code) FROM public.tfai_currency x) END,
      'tags', (SELECT jsonb_agg(q.tag ORDER BY lower(q.tag)) FROM (SELECT x.tag FROM public.tfai_entry_line x WHERE x.company_id = p_company AND x.tag IS NOT NULL GROUP BY x.tag ORDER BY lower(x.tag) LIMIT 200) q),
      'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.original_filename) ORDER BY q.k, q.uploaded_at DESC), '[]'::jsonb) FROM (SELECT x.id, x.original_filename, x.uploaded_at, CASE WHEN coalesce(v_values -> 'files', '[]') ? x.id::text THEN 0 ELSE 1 END AS k FROM public.tfai_source_record x WHERE x.company_id = p_company ORDER BY 4, x.uploaded_at DESC LIMIT 120) q))));
END $fn$;

-- ---- reading: the list, one entry, the form
CREATE FUNCTION public.tfai_entry_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_view text := coalesce(p ->> 'view', CASE WHEN p ? 'id' THEN 'RECORD' ELSE 'LIST' END); v_state text := coalesce(p ->> 'state', 'ACTIVE'); v_kind text := p ->> 'kind'; v_paper text := p ->> 'paper'; v_offset int := 0; v_q text := coalesce(lower(public.tfai_clean_line(p ->> 'q')), ''); v_party text := coalesce(lower(public.tfai_clean_line(p ->> 'party')), '');
  v_tag text := coalesce(lower(public.tfai_clean_line(p ->> 'tag')), ''); v_account uuid := public.tfai_uuid(p ->> 'account'); v_from date := public.tfai_iso_date(p ->> 'from'); v_to date := public.tfai_iso_date(p ->> 'to'); v_since date := public.tfai_iso_date(p ->> 'since'); v_out jsonb; v jsonb; per public.tfai_fiscal_period; f text; v_num text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_view NOT IN ('LIST', 'RECORD', 'FORM') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["LIST", "RECORD", "FORM"]}'); END IF;
  v_out := jsonb_build_object('view', v_view, 'today', public.tfai_today(), 'may', public.tfai_line_confirm_right(p_company, p_user), 'own_books', public.tfai_sale_own_books(p_company));
  IF v_view = 'FORM' THEN
    v := v_out || public.tfai_booking_form(p_company, p);
    RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));
  ELSIF v_view = 'RECORD' THEN
    v := v_out || jsonb_build_object('record', public.tfai_entry_record(p_company, public.tfai_entry_number(p_company, p ->> 'id')));
    RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));
  END IF;

  IF v_state NOT IN ('ACTIVE', 'POSTED', 'CLARIFY', 'VOID', 'ALL') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state", "allowed": ["ACTIVE", "POSTED", "CLARIFY", "VOID", "ALL"]}'); END IF;
  IF p ? 'kind' AND v_kind NOT IN ('INVOICE', 'BILL', 'PAYMENT', 'CREDIT_NOTE', 'REFUND', 'WRITE_OFF', 'EXCHANGE', 'CLARIFY', 'PAYROLL', 'COST', 'INCOME', 'TRANSFER', 'OPENING', 'JOURNAL') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "kind"}'); END IF;
  IF p ? 'paper' AND v_paper NOT IN ('THERE', 'ADDED', 'MISSING', 'NONE', 'NOT_NEEDED') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "paper", "allowed": ["THERE", "ADDED", "MISSING", "NONE", "NOT_NEEDED"]}'); END IF;
  FOREACH f IN ARRAY '{from,to,since}'::text[] LOOP IF p ? f AND public.tfai_iso_date(p ->> f) IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', f)); END IF; END LOOP;
  FOREACH f IN ARRAY '{q,party,tag}'::text[] LOOP IF length(p ->> f) > 120 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', f, 'max', 120)); END IF; END LOOP;
  IF p ? 'account' AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = v_account) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "account"}'); END IF;
  IF p ? 'offset' THEN v_offset := public.tfai_int_field(p, 'offset', 0, 1000000); END IF;
  IF p ? 'fiscal_year' OR p ? 'period_end' THEN per := public.tfai_output_period(p_company, p); v_from := greatest(per.start_date, v_from); v_to := least(per.end_date, v_to); END IF;
  v_num := CASE WHEN v_q ~ '^[0-9][0-9,]*(\.[0-9]*)?$' THEN replace(v_q, ',', '') END;

  v := v_out || (WITH a AS MATERIALIZED (SELECT x.* FROM public.tfai_entry_rows(p_company, v_from, v_to, v_account, NULL) x),
      h AS MATERIALIZED (SELECT a.* FROM a WHERE CASE v_state WHEN 'ALL' THEN true WHEN 'ACTIVE' THEN a.state = 'POSTED' WHEN 'VOID' THEN a.state = 'VOID' WHEN 'CLARIFY' THEN a.state = 'POSTED' AND a.kind = 'CLARIFY' ELSE a.state = 'POSTED' AND a.kind <> 'CLARIFY' END
              AND (v_kind IS NULL OR a.kind = v_kind) AND (v_paper IS NULL OR a.paper = v_paper) AND (v_account IS NULL OR v_account = ANY (a.accounts)) AND (v_party = '' OR position(v_party IN lower(a.party)) > 0) AND (v_tag = '' OR EXISTS (SELECT 1 FROM unnest(a.tags) t WHERE lower(t) = v_tag)) AND (v_since IS NULL OR (a.at AT TIME ZONE 'America/Toronto')::date >= v_since)
              AND (v_q = '' OR position(v_q IN lower(concat_ws(' ', a.says, a.party, a.number, array_to_string(a.tags, ' ')))) > 0 OR a.entry_no::text = v_q
                OR v_num IS NOT NULL AND (position(v_num IN public.tfai_minor_decimal(abs(coalesce(nullif(a.net, 0), a.total)), 'CAD')) = 1 OR position(v_num IN public.tfai_minor_decimal(a.total, 'CAD')) = 1 OR position(v_num IN public.tfai_minor_decimal(a.foreign_minor, a.currency)) = 1))),
      t AS MATERIALIZED (SELECT z.* FROM (SELECT h.*, row_number() OVER (ORDER BY h.day DESC, h.entry_no DESC) AS k FROM h) z WHERE z.k > v_offset AND z.k <= v_offset + 50),
      o AS MATERIALIZED (SELECT x.* FROM public.tfai_entry_owner(p_company, ARRAY(SELECT t.entry_no FROM t)) x),
      w AS MATERIALIZED (SELECT t.entry_no, (min(s.source_id))::uuid AS line_id FROM t JOIN public.tfai_entry_source s ON s.company_id = p_company AND s.entry_no = t.entry_no AND s.source_kind = 'STATEMENT_LINE' WHERE t.state = 'POSTED' AND (t.kind = 'CLARIFY' OR t.origin = 'PROGRAM' AND t.kind IN ('COST', 'INCOME')) GROUP BY t.entry_no),
      b AS MATERIALIZED (SELECT x.id, x.entry_no FROM public.tfai_booking_now(p_company) x WHERE x.state = 'POSTED' AND x.kind IN ('IN', 'OUT', 'PRIVATE') AND x.entry_no IN (SELECT t.entry_no FROM t)),
      g AS MATERIALIZED (SELECT q.*, a.name, a.names, y.name AS party FROM public.tfai_booking_proposals(p_company, ARRAY(SELECT w.line_id FROM w JOIN t ON t.entry_no = w.entry_no WHERE t.kind = 'CLARIFY')) q JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = q.account_id LEFT JOIN public.tfai_trade_now(p_company, NULL) y ON y.id = q.party_id)
    SELECT jsonb_strip_nulls(jsonb_build_object('state', v_state, 'kind', v_kind, 'paper', v_paper, 'q', nullif(v_q, ''), 'party', nullif(v_party, ''), 'tag', nullif(v_tag, ''), 'from', v_from, 'to', v_to, 'since', v_since, 'account', (SELECT jsonb_build_object('id', x.id, 'name', x.name, 'names', x.names) FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.id = v_account)))
      || jsonb_build_object('offset', v_offset, 'count', (SELECT count(*) FROM h), 'all', (SELECT count(*) FROM a), 'clarify', (SELECT count(*) FROM a WHERE a.state = 'POSTED' AND a.kind = 'CLARIFY'), 'missing', (SELECT count(*) FROM a WHERE a.paper = 'MISSING'),
        'sums', (SELECT CASE WHEN v_account IS NULL THEN jsonb_build_object('in', public.tfai_sale_money(coalesce(sum(h.net) FILTER (WHERE h.net > 0), 0), 'CAD'), 'out', public.tfai_sale_money(coalesce(-sum(h.net) FILTER (WHERE h.net < 0), 0), 'CAD')) ELSE jsonb_build_object('debit', public.tfai_sale_money(coalesce(sum(h.debit), 0), 'CAD'), 'credit', public.tfai_sale_money(coalesce(sum(h.credit), 0), 'CAD')) END FROM h WHERE h.state = 'POSTED'),
        'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'names', x.names, 'group', x.grp) ORDER BY array_position('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[], x.grp), lower(x.name)), '[]'::jsonb) FROM public.tfai_chart_account x WHERE x.company_id = p_company),
        'tags', (SELECT coalesce(jsonb_agg(q.tag ORDER BY lower(q.tag)), '[]'::jsonb) FROM (SELECT DISTINCT u.tag FROM a CROSS JOIN LATERAL unnest(a.tags) u (tag) ORDER BY 1 LIMIT 200) q),
        'rows', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('no', t.entry_no, 'kind', t.kind, 'state', public.tfai_entry_state(t.state, t.kind), 'day', t.day, 'says', t.says, 'party', t.party, 'tags', t.tags, 'in', CASE WHEN t.net > 0 THEN public.tfai_sale_money(t.net, 'CAD') END, 'out', CASE WHEN t.net < 0 THEN public.tfai_sale_money(-t.net, 'CAD') END,
              'amount', CASE WHEN coalesce(t.net, 0) = 0 THEN public.tfai_sale_money(t.total, 'CAD') END, 'moved', CASE WHEN t.money AND t.net = 0 THEN true END, 'foreign', public.tfai_sale_money(t.foreign_minor, t.currency), 'currency', t.currency, 'debit', CASE WHEN t.debit > 0 THEN public.tfai_sale_money(t.debit, 'CAD') END, 'credit', CASE WHEN t.credit > 0 THEN public.tfai_sale_money(t.credit, 'CAD') END,
              'accounts', public.tfai_entry_accounts(p_company, t.accounts), 'paper', t.paper, 'number', coalesce(o.number, t.number), 'owner', CASE WHEN o.owner IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('what', o.owner, 'side', o.side, 'kind', o.kind, 'id', o.id)) END, 'line', CASE WHEN t.kind = 'CLARIFY' THEN w.line_id END, 'pick', coalesce('ID:' || b.id, 'LINE:' || w.line_id),
              'proposal', CASE WHEN g.line_id IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('account', g.account_id, 'name', g.name, 'names', g.names, 'tax', g.tax, 'party', g.party, 'party_id', g.party_id, 'what', g.what, 'by', g.by)) END, 'by', public.tfai_person_name(t.by_id), 'at', t.at)) ORDER BY t.k), '[]'::jsonb)
            FROM t LEFT JOIN o ON o.entry_no = t.entry_no LEFT JOIN w ON w.entry_no = t.entry_no LEFT JOIN b ON b.entry_no = t.entry_no LEFT JOIN g ON g.line_id = w.line_id)));
  RETURN v;
END $fn$;

-- ---- a person's act and its entry are one step
-- a day in a closed year stays as it is
CREATE FUNCTION public.tfai_booking_open(p_company uuid, p_days date[]) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_end date := (SELECT min(public.tfai_year_locked(p_company, d)) FROM unnest(p_days) d);
BEGIN
  IF v_end IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('period_end', v_end)); END IF;
END $fn$;
-- A waiting bank line, or one that stands on an account because there is no invoice, gets what it was for. p_items: what a person recorded by hand that this line could be; it comes first unless the person says it is something else.
CREATE FUNCTION public.tfai_booking_use(p_company uuid, p_user bigint, p_kind text, p_id uuid, p_line uuid, p_vals jsonb, p_items jsonb, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; c record; v_old public.tfai_booking; v_faults jsonb;
BEGIN
  PERFORM public.tfai_booking_open(p_company, ARRAY(SELECT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = p_line));
  SELECT * INTO l FROM public.tfai_booking_line(p_company, p_user, p_line, true);
  PERFORM public.tfai_booking_line_ok(p_company, p_line, CASE p_kind WHEN 'IN' THEN true WHEN 'OUT' THEN false ELSE l.incoming END);
  IF p_items IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'RECORDED', 'line', p_line, 'items', p_items)); END IF;
  SELECT * INTO c FROM public.tfai_booking_plan(p_company, p_kind, CASE WHEN p_vals ? 'no_paper' THEN p_vals ELSE jsonb_strip_nulls(jsonb_build_object('no_paper', public.tfai_booking_defaults(p_company, p_kind, p_line) -> 'no_paper')) || p_vals END, public.tfai_booking_from(p_kind, l), v_old);
  v_faults := c.faults || public.tfai_booking_year(p_company, p_user, ARRAY[l.day], p_reason, false);
  IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
  PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[l.day], p_reason, true);
  RETURN public.tfai_booking_write(p_company, p_user, p_kind, p_id, v_old, c, p_reason, 'BANK', p_line, l.entry_no);
END $fn$;
-- Changes an entry; the same version comes back when nothing is different. What a bank statement shows of it stays.
CREATE FUNCTION public.tfai_booking_change(p_company uuid, p_user bigint, b public.tfai_booking, p_vals jsonb, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c record; v_faults jsonb; v_days date[];
BEGIN
  PERFORM public.tfai_booking_open(p_company, ARRAY[b.day]);
  SELECT * INTO c FROM public.tfai_booking_plan(p_company, b.kind, p_vals, public.tfai_booking_fixed(b), b);
  v_faults := c.faults; v_days := ARRAY[b.day, coalesce((c.head ->> 'day')::date, b.day)];
  IF v_faults = '[]'::jsonb AND c.content = b.content AND c.figures - '{items,owed}'::text[] = b.figures - '{items,owed}'::text[] THEN RETURN b; END IF;
  IF length(coalesce(p_reason, '')) < 3 THEN v_faults := v_faults || public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'); END IF;
  IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
  PERFORM public.tfai_booking_year(p_company, p_user, v_days, p_reason, true);
  RETURN public.tfai_booking_write(p_company, p_user, b.kind, b.id, b, c, p_reason, NULL, NULL, NULL);
END $fn$;
-- the same account, tax, party or tag for one entry of many; what is not named stays
CREATE FUNCTION public.tfai_booking_set(p_company uuid, p_user bigint, b public.tfai_booking, p_set jsonb, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_part jsonb := p_set - '{party,account,tax}'::text[]; v_parts jsonb;
BEGIN
  IF b.kind NOT IN ('IN', 'OUT', 'PRIVATE') THEN PERFORM public.tfai_refuse('E-BOOKING-KIND', jsonb_build_object('number', public.tfai_booking_number(b.no))); END IF;
  IF p_set ?| '{account,tax}'::text[] THEN
    IF jsonb_array_length(b.content -> 'parts') > 1 THEN PERFORM public.tfai_refuse('E-BOOKING-KIND', jsonb_build_object('number', public.tfai_booking_number(b.no), 'reason', 'PARTS')); END IF;
    v_part := p_set - 'party';
  END IF;
  SELECT jsonb_agg((z.value - CASE WHEN p_set ? 'tax' THEN 'gst' ELSE '' END) || v_part ORDER BY z.n) INTO v_parts FROM jsonb_array_elements(b.content -> 'parts') WITH ORDINALITY z (value, n);
  RETURN public.tfai_booking_change(p_company, p_user, b, jsonb_build_object('parts', v_parts) || CASE WHEN p_set ? 'party' THEN jsonb_build_object('party', p_set -> 'party') ELSE '{}'::jsonb END, p_reason);
END $fn$;
-- Up to 200 at once with one reason: each line or entry is done or named with the reason why not; one that cannot be done does not stop the others.
CREATE FUNCTION public.tfai_booking_many(p_company uuid, p_user bigint, p jsonb, p_reason text) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; k text; b public.tfai_booking; n public.tfai_booking; l record; v_all jsonb := coalesce(p -> 'values', '{}'); v_set jsonb; v_offers jsonb; v_left jsonb := '[]'; v_done int := 0; v_same int := 0; v_code text; v_detail text; v_line uuid; v_id uuid; v_apart boolean := coalesce(p ->> 'separate' = 'YES', false);
BEGIN
  IF jsonb_typeof(p -> 'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'rows') NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "rows", "min": 1, "max": 200}'); END IF;
  IF jsonb_typeof(v_all) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  SELECT z.k INTO k FROM (SELECT jsonb_object_keys(v_all) AS k) z WHERE z.k <> ALL ('{account,tax,party,tag}'::text[]) LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', '["account", "tax", "party", "tag"]'::jsonb)); END IF;
  FOR r IN SELECT z.value AS v, z.n FROM jsonb_array_elements(p -> 'rows') WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    IF jsonb_typeof(r.v) <> 'object' OR num_nonnulls(public.tfai_uuid(r.v ->> 'line'), public.tfai_uuid(r.v ->> 'id')) <> 1 OR EXISTS (SELECT 1 FROM jsonb_object_keys(r.v) z WHERE z <> ALL ('{line,id,account,tax,party,tag}'::text[])) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rows', 'row', r.n)); END IF;
    IF v_all || (r.v - '{line,id}'::text[]) = '{}'::jsonb THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'values', 'row', r.n)); END IF;
  END LOOP;
  IF NOT v_apart THEN
    SELECT jsonb_object_agg(q.line_id, q.items) INTO v_offers FROM (SELECT o.line_id, jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', o.id, 'no', o.no, 'kind', o.kind, 'number', o.number, 'customer', o.customer, 'day', o.day)) ORDER BY o.day, o.no) AS items FROM public.tfai_settle_offers(p_company) o WHERE o.kind IN ('PAYMENT', 'REFUND', 'BOOKING') GROUP BY o.line_id) q;
  END IF;
  FOR r IN SELECT z.value AS v, z.n FROM jsonb_array_elements(p -> 'rows') WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    v_line := public.tfai_uuid(r.v ->> 'line'); v_id := public.tfai_uuid(r.v ->> 'id'); v_set := v_all || (r.v - '{line,id}'::text[]); b := NULL; SELECT NULL::date AS day, NULL::text AS says, NULL::boolean AS incoming INTO l;
    BEGIN
      IF v_line IS NOT NULL THEN
        SELECT t.posted_on AS day, public.tfai_bank_says(t.description) AS says, NOT public.tfai_line_out(a.kind, t.effect) AS incoming INTO l FROM public.tfai_txn_line t JOIN public.tfai_account a ON a.company_id = t.company_id AND a.id = t.account_id WHERE t.company_id = p_company AND t.id = v_line;
        SELECT z.id INTO v_id FROM public.tfai_booking_lines(p_company) z WHERE z.line_id = v_line LIMIT 1;
      END IF;
      IF v_id IS NOT NULL THEN
        SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = v_id;
        IF b.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
        IF b.state <> 'POSTED' THEN PERFORM public.tfai_refuse('E-BOOKING-STATE', jsonb_build_object('number', public.tfai_booking_number(b.no), 'state', b.state)); END IF;
        n := public.tfai_booking_set(p_company, p_user, b, v_set, p_reason);
        IF n.version_no = b.version_no THEN v_same := v_same + 1; ELSE v_done := v_done + 1; END IF;
      ELSE
        n := public.tfai_booking_use(p_company, p_user, CASE WHEN l.incoming THEN 'IN' ELSE 'OUT' END, gen_random_uuid(), v_line, jsonb_build_object('parts', jsonb_build_array(jsonb_strip_nulls(v_set - 'party'))) || CASE WHEN v_set ? 'party' THEN jsonb_build_object('party', v_set -> 'party') ELSE '{}'::jsonb END, v_offers -> v_line::text, p_reason);
        v_done := v_done + 1;
      END IF;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT, v_detail = PG_EXCEPTION_DETAIL;
      IF v_code = 'E-FIELDS' AND v_detail::jsonb -> 'faults' @> '[{"field": "reason"}]' THEN RAISE; END IF;  -- the reason is one for all: nothing is stored without it
      v_left := v_left || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('line', v_line, 'id', CASE WHEN v_line IS NULL THEN v_id END, 'no', b.entry_no, 'number', CASE WHEN b.id IS NOT NULL THEN public.tfai_booking_number(b.no) END, 'day', coalesce(l.day, b.day), 'says', coalesce(l.says, b.content ->> 'what', b.figures ->> 'says'), 'code', v_code, 'detail', CASE WHEN v_detail LIKE '{%' THEN v_detail::jsonb END)));
    END;
  END LOOP;
  RETURN jsonb_build_object('outcome', CASE WHEN v_done > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'action', 'MANY', 'done', v_done, 'same', v_same, 'left', v_left);
END $fn$;

CREATE FUNCTION public.tfai_entry_act_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_action text := coalesce(p ->> 'action', ''); v_id uuid := public.tfai_uuid(p ->> 'id'); v_new uuid := public.tfai_uuid(p ->> 'new_id'); v_line uuid := public.tfai_uuid(p ->> 'line'); v_other uuid := public.tfai_uuid(p ->> 'other'); v_apart boolean := coalesce(p ->> 'separate' = 'YES', false);
  v_kind text; v_reason text; v_vals jsonb; v_items jsonb; v_faults jsonb; v_days date[]; b public.tfai_booking; n public.tfai_booking; c record; f text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF v_action <> ALL ('{RECORD,CHANGE,VOID,PROVE,TRANSFER,OWED,DOUBLE,BACK,MANY}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["RECORD", "CHANGE", "VOID", "PROVE", "TRANSFER", "OWED", "DOUBLE", "BACK", "MANY"]}'); END IF;
  FOREACH f IN ARRAY '{id,new_id,line,other}'::text[] LOOP IF p ? f AND public.tfai_uuid(p ->> f) IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', f)); END IF; END LOOP;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  PERFORM public.tfai_bill_locks(p_company);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  v_reason := nullif(public.tfai_note_text(p, 'reason', 400, true), '');
  IF v_action = 'MANY' THEN RETURN public.tfai_booking_many(p_company, p_user, p, v_reason); END IF;

  IF v_action IN ('CHANGE', 'VOID', 'PROVE') OR v_action = 'BACK' AND p ? 'id' THEN
    SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = v_id;
    IF b.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF v_action IN ('VOID', 'BACK') AND b.state = 'VOID' THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_booking_json(p_company, b)); END IF;
    IF b.state <> 'POSTED' THEN PERFORM public.tfai_refuse('E-BOOKING-STATE', jsonb_build_object('number', public.tfai_booking_number(b.no), 'state', b.state)); END IF;
    IF (v_action = 'CHANGE' OR p ? 'version_no') AND public.tfai_int_field(p, 'version_no', 1, 1000000) IS DISTINCT FROM b.version_no THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', b.version_no)); END IF;
  END IF;
  IF v_action IN ('PROVE', 'TRANSFER', 'OWED', 'DOUBLE') AND v_line IS NULL OR v_action = 'BACK' AND b.id IS NULL AND v_line IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
  IF v_action IN ('TRANSFER', 'DOUBLE') AND v_other IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "other"}'); END IF;
  IF v_action = 'OWED' AND coalesce(p ->> 'owed', '') !~ '^[WRGD][0-9]{1,9}$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "owed"}'); END IF;

  IF v_action = 'RECORD' THEN
    IF v_new IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
    SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.id = v_new;
    IF b.id IS NOT NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_booking_json(p_company, b)); END IF;
    v_kind := public.tfai_sale_kind(p, '{IN,OUT,MOVE,PRIVATE,JOURNAL}'); v_vals := public.tfai_booking_vals(v_kind, p);
    IF v_line IS NOT NULL THEN
      IF v_kind IN ('PRIVATE', 'JOURNAL') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
      IF NOT v_apart THEN
        SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', q.id, 'no', q.no, 'kind', q.kind, 'number', q.number, 'customer', q.customer, 'day', q.day)) ORDER BY q.day, q.no) INTO v_items FROM public.tfai_settle_offers(p_company) q WHERE q.line_id = v_line AND q.kind IN ('PAYMENT', 'REFUND', 'BOOKING');
      END IF;
      n := public.tfai_booking_use(p_company, p_user, v_kind, v_new, v_line, v_vals, v_items, v_reason);
    ELSE
      SELECT * INTO c FROM public.tfai_booking_plan(p_company, v_kind, v_vals, '{}', b);
      v_days := ARRAY[(c.head ->> 'day')::date];
      v_faults := c.faults || public.tfai_booking_year(p_company, p_user, v_days, v_reason, false);
      IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
      IF NOT v_apart THEN  -- the bank shows it already: one entry, not two
        SELECT jsonb_agg(q.value) INTO v_items FROM jsonb_array_elements(c.figures -> 'sides') s CROSS JOIN LATERAL jsonb_array_elements(public.tfai_settle_fits(p_company, (s.value ->> 'account')::uuid, (s.value ->> 'incoming')::boolean, (s.value ->> 'minor')::bigint, v_days[1])) q;
        IF v_items IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'FITS', 'items', v_items)); END IF;
      END IF;
      PERFORM public.tfai_booking_year(p_company, p_user, v_days, v_reason, true);
      n := public.tfai_booking_write(p_company, p_user, v_kind, v_new, b, c, NULL, 'PERSON', NULL, NULL);
    END IF;

  ELSIF v_action = 'CHANGE' THEN
    n := public.tfai_booking_change(p_company, p_user, b, public.tfai_booking_vals(b.kind, p), v_reason);
    IF n.version_no = b.version_no THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_booking_json(p_company, b)); END IF;

  ELSIF v_action = 'VOID' THEN  -- only an entry that no bank statement shows; a bank line stays and waits again with BACK
    IF b.figures ? 'proofs' THEN PERFORM public.tfai_refuse('E-BOOKING-PROVED', jsonb_build_object('number', public.tfai_booking_number(b.no), 'line', b.figures #> '{proofs,0,line}')); END IF;
    PERFORM public.tfai_booking_open(p_company, ARRAY[b.day]);
    IF length(coalesce(v_reason, '')) < 3 THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'))); END IF;
    PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[b.day], v_reason, true);
    n := public.tfai_booking_void(p_company, p_user, b, v_reason, true);

  ELSE  -- lines and entries that belong together, or not
    SELECT array_agg(t.posted_on) INTO v_days FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id IN (v_line, v_other);
    v_days := v_days || b.day;
    IF v_action = 'PROVE' AND b.figures -> 'proofs' @> jsonb_build_array(jsonb_build_object('line', v_line)) THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_booking_json(p_company, b)); END IF;
    IF v_action = 'TRANSFER' THEN
      SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.state = 'POSTED' AND x.figures -> 'proofs' @> jsonb_build_array(jsonb_build_object('line', v_line), jsonb_build_object('line', v_other)) LIMIT 1;
      IF b.id IS NOT NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_booking_json(p_company, b)); END IF;
    END IF;
    IF v_action = 'OWED' THEN
      SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.state = 'POSTED' AND x.figures #>> '{owed,line}' = v_line::text LIMIT 1;
      IF b.id IS NOT NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_booking_json(p_company, b)); END IF;
    END IF;
    IF v_action = 'DOUBLE' AND EXISTS (SELECT 1 FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = v_other AND t.duplicate_of_id = v_line) THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action); END IF;
    PERFORM public.tfai_booking_open(p_company, v_days);
    IF v_action = 'PROVE' THEN  -- the books stay as they are, only their proof is new
      RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action, 'record', public.tfai_booking_json(p_company, public.tfai_booking_prove(p_company, p_user, b.id, v_line, v_reason)));
    END IF;
    v_faults := public.tfai_booking_year(p_company, p_user, v_days, v_reason, false);
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
    PERFORM public.tfai_booking_year(p_company, p_user, v_days, v_reason, true);
    IF v_action = 'TRANSFER' THEN n := public.tfai_booking_pair(p_company, p_user, v_line, v_other);
    ELSIF v_action = 'OWED' THEN
      n := public.tfai_owed_take(p_company, p_user, v_line, p ->> 'owed', v_reason);
      IF n.id IS NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'GONE', 'line', v_line)); END IF;
    ELSIF v_action = 'DOUBLE' THEN PERFORM public.tfai_line_double(p_company, p_user, v_line, v_other); RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action);
    ELSIF b.id IS NULL THEN RETURN jsonb_build_object('outcome', CASE WHEN public.tfai_line_single(p_company, p_user, v_line) THEN 'RECORDED' ELSE 'UNCHANGED' END, 'action', v_action);
    ELSE
      IF NOT b.figures ? 'proofs' THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', '{"reason": "GONE"}'); END IF;
      n := public.tfai_booking_back(p_company, p_user, b, coalesce(CASE WHEN length(v_reason) >= 3 THEN v_reason END, 'The step was undone.'));
    END IF;
  END IF;
  RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action, 'record', public.tfai_booking_json(p_company, n));
END $fn$;

-- ---- an AI proposes what waiting bank lines were for; it books nothing
CREATE FUNCTION public.tfai_entry_propose_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; c record; l record; v_line uuid; a public.tfai_chart_account; q public.tfai_booking_proposal; v jsonb; x jsonb; v_content jsonb; v_why text; v_left jsonb := '[]'; v_done int := 0; v_same int := 0; v_id uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF jsonb_typeof(p -> 'lines') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'lines') NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "lines", "min": 1, "max": 200}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  FOR r IN SELECT z.value AS v, z.n FROM jsonb_array_elements(p -> 'lines') WITH ORDINALITY z (value, n) ORDER BY z.n LOOP
    IF jsonb_typeof(r.v) <> 'object' OR EXISTS (SELECT 1 FROM jsonb_object_keys(r.v) k WHERE k <> ALL ('{line,account,tax,party,what}'::text[])) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'row', r.n, 'allowed', '["line", "account", "tax", "party", "what"]'::jsonb)); END IF;
    v_line := public.tfai_uuid(r.v ->> 'line'); v_why := NULL; v_content := '{}';
    SELECT b.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line]) b;
    IF l.line_id IS NULL THEN v_why := 'The line does not wait for a purpose.';
    ELSIF coalesce(public.tfai_line_used(p_company, v_line), 'EXCHANGE_RATE') <> 'EXCHANGE_RATE' THEN v_why := 'The line does not wait for a purpose.'; END IF;
    v_id := coalesce(public.tfai_uuid(r.v ->> 'account'), (SELECT k.id FROM public.tfai_chart_account k WHERE k.company_id = p_company AND k.state = 'ACTIVE' AND lower(k.name) = lower(public.tfai_clean_line(r.v ->> 'account')) ORDER BY k.id LIMIT 1));
    SELECT * INTO c FROM public.tfai_booking_account(p_company, 'account', 'F-505', 'PART', to_jsonb(v_id)); a := c.a;
    IF v_why IS NULL AND c.faults <> '[]'::jsonb THEN v_why := c.faults #>> '{0,says}'; END IF;
    IF v_why IS NULL AND r.v ? 'tax' THEN
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, 'tax', CASE WHEN l.incoming THEN 'CHOICE:0,5,13,14,15' ELSE 'CHOICE:5,13,14,15' END, 'F-501', r.v -> 'tax') z;
      IF x <> '[]'::jsonb THEN v_why := x #>> '{0,says}'; ELSIF v IS NOT NULL AND v #>> '{}' <> '' THEN v_content := v_content || jsonb_build_object('tax', v); END IF;
    END IF;
    IF v_why IS NULL AND r.v ? 'what' THEN
      SELECT z.v, z.faults INTO v, x FROM public.tfai_sale_value(p_company, 'what', 'LINE:200', 'F-501', r.v -> 'what') z;
      IF x <> '[]'::jsonb THEN v_why := x #>> '{0,says}'; ELSIF v IS NOT NULL AND v #>> '{}' <> '' THEN v_content := v_content || jsonb_build_object('what', v); END IF;
    END IF;
    IF v_why IS NULL AND r.v ? 'party' THEN
      SELECT t.id INTO v_id FROM public.tfai_trade_now(p_company, NULL) t WHERE t.id = public.tfai_uuid(r.v ->> 'party') AND t.kind IN ('SUPPLIER', 'CUSTOMER') AND t.state = 'ACTIVE';
      IF v_id IS NULL THEN v_why := 'Choose a supplier or customer of the list.'; ELSE v_content := v_content || jsonb_build_object('party', v_id); END IF;
    END IF;
    IF v_why IS NOT NULL THEN v_left := v_left || jsonb_build_array(jsonb_build_object('row', r.n, 'line', r.v -> 'line', 'says', v_why)); CONTINUE; END IF;
    SELECT z.* INTO q FROM public.tfai_booking_proposal z WHERE z.company_id = p_company AND z.line_id = v_line ORDER BY z.version_no DESC LIMIT 1;
    IF q.line_id IS NOT NULL AND q.account_id = a.id AND q.content = v_content THEN v_same := v_same + 1; CONTINUE; END IF;
    INSERT INTO public.tfai_booking_proposal (company_id, line_id, version_no, account_id, content, set_by_id, set_at) VALUES (p_company, v_line, coalesce(q.version_no, 0) + 1, a.id, v_content, p_user, public.tfai_clock());
    v_done := v_done + 1;
  END LOOP;
  IF v_done > 0 THEN PERFORM public.tfai_audit(p_company, p_user, 'BOOKING_PROPOSED', 'company:' || p_company, jsonb_build_object('count', v_done)); END IF;
  RETURN jsonb_build_object('outcome', CASE WHEN v_done > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'count', v_done, 'same', v_same, 'left', v_left);
END $fn$;

CREATE FUNCTION public.tfai_tool_entry_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_entry_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_entry_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_entry_act_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_entry_propose(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_entry_propose_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  -- the tax on a sale without an invoice of its own stands in the return
  ['public.tfai_gst_compute(uuid,date,date,text)', $a$FROM public.tfai_gst_documents(p_company, 'INCOME', p_from, p_to) d WHERE d ->> 'value' IS NOT NULL;$a$, $a$FROM (SELECT z FROM public.tfai_gst_documents(p_company, 'INCOME', p_from, p_to) z UNION ALL SELECT z FROM public.tfai_booking_sales(p_company, p_from, p_to) z) q (d) WHERE d ->> 'value' IS NOT NULL;$a$],
  ['public.tfai_gst_compute(uuid,date,date,text)', $a$FROM public.tfai_gst_documents(p_company, 'INCOME', greatest(f.start_date, g.since), p_from - 1) d WHERE$a$, $a$FROM (SELECT z FROM public.tfai_gst_documents(p_company, 'INCOME', greatest(f.start_date, g.since), p_from - 1) z UNION ALL SELECT z FROM public.tfai_booking_sales(p_company, greatest(f.start_date, g.since), p_from - 1) z) q (d) WHERE$a$],
  -- a bank line that is in the books needs no answer about its class
  ['public.tfai_year_open(uuid,public.tfai_fiscal_period)', $a$FROM l WHERE l.confirmation_id IS NOT NULL AND l.class = 'UNRESOLVED'$a$, $a$FROM l WHERE l.confirmation_id IS NOT NULL AND l.class = 'UNRESOLVED' AND public.tfai_line_used(p_company, l.line_id) IS DISTINCT FROM 'BOOKED'$a$],
  -- the paper of an entry is asked for once: by the entry, not also by its bank line
  ['public.tfai_paper_missing(uuid)', $a$AND NOT EXISTS (SELECT 1 FROM public.tfai_lines_no_invoice(p_company) z WHERE z.line_id = r.line_id)
   ORDER BY r.posted_on, r.line_id LIMIT 40;$a$, $a$AND NOT EXISTS (SELECT 1 FROM public.tfai_lines_no_invoice(p_company) z WHERE z.line_id = r.line_id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_booking_lines(p_company) z WHERE z.line_id = r.line_id)
   ORDER BY r.posted_on, r.line_id LIMIT 40;
  RETURN QUERY SELECT 'BOOKING:' || b.id, 'Invoice or receipt missing: ' || b.day || ', ' || public.tfai_minor_decimal(b.amount_minor, b.currency) || ' ' || b.currency, left(concat_ws(', ', t.name, coalesce(b.content ->> 'what', b.figures ->> 'says')), 1000), b.day
    FROM public.tfai_booking_now(p_company) b LEFT JOIN public.tfai_trade_now(p_company, NULL) t ON t.id = b.party_id
   WHERE b.state = 'POSTED' AND b.kind IN ('OUT', 'PRIVATE') AND b.figures ->> 'paper' = 'MISSING' AND b.day <= v_last AND b.day <@ ANY (v_years)
   ORDER BY b.day, b.no LIMIT 40;$a$],
  ['public.tfai_home_waits(uuid)', $a$'bills_wait', (SELECT count(*) FROM public.tfai_bill_waiting(p_company, NULL))$a$, $a$'bills_wait', (SELECT count(*) FROM public.tfai_bill_waiting(p_company, NULL)),
    'lines_clarify', (SELECT count(*) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.kind = 'CLARIFY' AND e.state = 'POSTED' AND public.tfai_year_locked(p_company, e.entry_date) IS NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no))$a$],
  ['public.tfai_call_entry_app(jsonb,text,text)', $a$'customer_statement', 'bill_list', 'bill_do'$a$, $a$'customer_statement', 'bill_list', 'bill_do', 'entry_list', 'entry_do'$a$],
  ['public.tfai_log_rule(text,jsonb)', $a$      ('SETTLED', 'EVENT', false,$a$, $a$      ('BOOKING_RECORDED', 'EVENT', false, 'Transaction ' || coalesce(d ->> 'number', '') || ' recorded' || CASE WHEN d ->> 'origin' = 'BANK' THEN ' from the bank line.' ELSE '.' END),
      ('BOOKING_CHANGED', 'EVENT', false, 'Transaction ' || coalesce(d ->> 'number', '') || ' changed.'),
      ('BOOKING_TAKEN_OUT', 'EVENT', false, 'Transaction ' || coalesce(d ->> 'number', '') || ' taken out.'),
      ('BOOKING_PROVED', 'EVENT', false, 'The bank line of transaction ' || coalesce(d ->> 'number', '') || ' was found.'),
      ('BOOKING_APART', 'EVENT', false, 'The bank line of transaction ' || coalesce(d ->> 'number', '') || ' was taken off again.'),
      ('BOOKING_PROPOSED', 'EVENT', false, 'Purposes proposed for ' || coalesce(d ->> 'count', '0') || ' bank lines.'),
      ('LINE_DOUBLE', 'EVENT', false, 'The bank line of ' || coalesce(d ->> 'day', '') || ' stands on two statements and counts once.'),
      ('LINE_SINGLE', 'EVENT', false, 'The bank line of ' || coalesce(d ->> 'day', '') || ' counts again.'),
      ('SETTLED', 'EVENT', false,$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(booking_|clarify_opening$|tool_entry_|entry_(list_do|act_do|propose_do|rows|owner|accounts|lines_shown|proofs|number|state|record)$|line_(source|point|apart|double|single)$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_entry_|entry_(list|act|propose)_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('entry_list', 'tfai_tool_entry_list', true, 'DENY_ENTRY_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{view,id,kind,account,state,party,paper,tag,from,to,fiscal_year,period_end,since,q,offset,line,copy,values}', '{"offset": {"type": "integer"}, "fiscal_year": {"type": "integer"}, "values": {"type": "object"}}', 'READ', 'ANY',
   'Every transaction in the ledger of the company, newest first. view LIST (state ACTIVE, POSTED, CLARIFY for bank lines whose purpose is not known yet, VOID, ALL; kind; account; party; paper THERE, ADDED, MISSING, NONE, NOT_NEEDED; tag; from, to or fiscal_year; since, the day of the last change; q for words, a number or an amount). With id, the number of the entry: its lines, bank lines, links, history, and for a waiting bank line what it could be. view FORM counts what a person would record (kind IN, OUT, PRIVATE for what a person paid, JOURNAL; line; copy) and stores nothing.'),
  ('entry_do', 'tfai_tool_entry_do', true, 'DENY_ENTRY_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,id,version_no,new_id,kind,line,other,owed,values,rows,reason,separate}', '{"version_no": {"type": "integer"}, "values": {"type": "object"}, "rows": {"type": "array"}}', 'NO', 'ANY',
   'Only for a person in the web app: say what a bank line was for or record a transaction by hand (RECORD), change it (CHANGE), take one out that no bank statement shows (VOID), join it with its bank line (PROVE), join the two halves of a transfer (TRANSFER), say that a bank line is the net wages of a payroll run, the payroll deductions for the CRA, a GST/HST return or the share of a declared dividend (OWED, with the code of the offer), mark a line that stands on two statements (DOUBLE), undo one of these (BACK), and give up to 200 transactions the same account, tax, party or tag (MANY).'),
  ('entry_propose', 'tfai_tool_entry_propose', true, 'DENY_ENTRY_PROPOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{lines}', '{"lines": {"type": "array"}}', 'NO', 'ANY',
   'Propose what bank lines were for that wait in the ledger without a purpose: lines is a list of up to 200 with line, account (the id or the exact name of an account of the chart), and if known tax (0, 5, 13, 14 or 15), party (the id of a supplier or customer) and what. A person decides in the web app; nothing is entered in the ledger.');
