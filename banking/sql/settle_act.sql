-- Step 7, blocks 7.3 and 7.4 (TFAI-DEC-NEXT-007, R-258 to R-262): the actions, lists and papers of payments, credits, refunds, write-offs and statements of account, for customers (side INCOME) and suppliers (side EXPENSE).
-- Every act of a person and its entry are one step under the lock of the ledger. Receipts and statements are papers: they take only the lock of the outputs.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_settle_rows(p_company uuid, p_side text, p_party uuid, p_id uuid) RETURNS TABLE (id uuid, no int, side text, kind text, state text, version_no int, party_id uuid, customer text, day date, account_id uuid, account text, currency text, amount_minor bigint, content jsonb, figures jsonb, entry_no bigint, origin text, reason text, set_by_id bigint, set_at timestamptz,
    line_id uuid, line_day date, line_says text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS MATERIALIZED (SELECT x.* FROM public.tfai_settle_now(p_company) x WHERE (p_side IS NULL OR x.side = p_side) AND (p_party IS NULL OR x.party_id = p_party) AND (p_id IS NULL OR x.id = p_id))
  SELECT s.id, s.no, s.side, s.kind, s.state, s.version_no, s.party_id, c.name, s.day, s.account_id, a.name, s.currency, s.amount_minor, s.content, s.figures, s.entry_no, s.origin, s.reason, s.set_by_id::bigint, s.set_at, l.id, l.posted_on, CASE WHEN l.id IS NOT NULL THEN public.tfai_bank_says(l.description) END
    FROM s LEFT JOIN public.tfai_trade_now(p_company, NULL) c ON c.id = s.party_id LEFT JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = s.account_id
    LEFT JOIN LATERAL (SELECT t.id, t.posted_on, t.description FROM public.tfai_entry_source e JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = public.tfai_uuid(e.source_id) WHERE s.state = 'POSTED' AND e.company_id = p_company AND e.entry_no = s.entry_no AND e.source_kind = 'STATEMENT_LINE' LIMIT 1) l ON true
$fn$;
-- the figures as the page shows them
CREATE FUNCTION public.tfai_settle_shown(f jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('currency', f ->> 'currency', 'amount', public.tfai_sale_money((f ->> 'amount')::numeric, f ->> 'currency'), 'cad', CASE WHEN f ->> 'currency' <> 'CAD' THEN public.tfai_sale_money((f ->> 'cad')::numeric, 'CAD') END, 'rate', trim_scale((f #>> '{value,rate,rate}')::numeric)::text,
    'rest', public.tfai_sale_money((f ->> 'rest')::numeric, f ->> 'currency'), 'fee', public.tfai_sale_money((f ->> 'fee')::numeric, f ->> 'currency'), 'exchange', public.tfai_sale_money((f ->> 'exchange')::numeric, 'CAD'), 'over', public.tfai_sale_money((f ->> 'over')::numeric, f ->> 'currency'),
    'hst', public.tfai_sale_money((f ->> 'hst')::numeric, 'CAD'), 'hst_day', f ->> 'hst_day', 'possible', public.tfai_sale_money((f ->> 'possible')::numeric, 'CAD'), 'cost', public.tfai_sale_money((f ->> 'cost')::numeric, 'CAD'), 'gst_method', f ->> 'method',
    'free', public.tfai_sale_money((f ->> 'free')::numeric, coalesce(f ->> 'credit_currency', f ->> 'currency')), 'credit', public.tfai_sale_money((f ->> 'credit')::numeric, f ->> 'credit_currency'), 'credit_currency', f ->> 'credit_currency', 'ask', f ->> 'ask', 'number', f ->> 'number', 'invoice', f ->> 'invoice', 'credit_note', f ->> 'credit_note',
    'share_currency', f ->> 'share_currency', 'shares', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('invoice', s.value -> 'invoice', 'number', s.value -> 'number', 'amount', public.tfai_sale_money((s.value ->> 'minor')::numeric, f ->> 'share_currency'), 'back', s.value -> 'back')) ORDER BY s.n) FROM jsonb_array_elements(f -> 'shares') WITH ORDINALITY s (value, n))))
$fn$;
CREATE FUNCTION public.tfai_settle_json(p_company uuid, r record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_strip_nulls(jsonb_build_object('id', r.id, 'no', r.no, 'side', r.side, 'kind', r.kind, 'state', r.state, 'version_no', r.version_no, 'customer', r.customer, 'customer_id', r.party_id, 'day', r.day, 'account', r.account, 'account_id', r.account_id, 'method', r.content ->> 'method', 'note', r.content ->> 'note', 'why', r.content ->> 'why',
    'proved', CASE WHEN r.kind IN ('PAYMENT', 'REFUND') AND r.state = 'POSTED' THEN r.line_id IS NOT NULL END, 'line', CASE WHEN r.line_id IS NOT NULL THEN jsonb_build_object('id', r.line_id, 'day', r.line_day, 'says', r.line_says) END, 'entry_no', r.entry_no, 'origin', r.origin, 'reason', r.reason, 'by', public.tfai_person_name(r.set_by_id), 'at', r.set_at))
    || public.tfai_settle_shown(r.figures);
END $fn$;
-- what stands beside an invoice or a credit note: its payments, write-off and refunds, and the credit the customer has
CREATE FUNCTION public.tfai_settle_of(p_company uuid, r record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_strip_nulls(jsonb_build_object(
    'rows', (SELECT coalesce(jsonb_agg(public.tfai_settle_json(p_company, x) || jsonb_strip_nulls(jsonb_build_object('share', (SELECT public.tfai_sale_money(sum((s.value ->> 'minor')::numeric), r.currency) FROM jsonb_array_elements(x.figures -> 'shares') s WHERE s.value ->> 'invoice' = r.id::text))) ORDER BY x.day, x.no), '[]'::jsonb)
               FROM public.tfai_settle_rows(p_company, NULL, r.customer_id, NULL) x WHERE x.state = 'POSTED' AND CASE WHEN r.kind IN ('CREDIT_NOTE', 'CREDIT') THEN x.content ->> 'credit_note' = r.id::text ELSE x.figures -> 'shares' @> jsonb_build_array(jsonb_build_object('invoice', r.id)) OR (x.kind = 'WRITE_OFF' AND x.figures ->> 'invoice' = r.id::text) END),
    'credit', (SELECT public.tfai_sale_money(c.minor, c.currency) FROM public.tfai_settle_credit(p_company, r.customer_id) c WHERE c.currency = r.currency AND c.minor > 0), 'currency', r.currency));
END $fn$;
-- the statement lines that are payments and refunds: the invoice check does not look for a second use of them
CREATE FUNCTION public.tfai_settle_lines(p_company uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_uuid(e.source_id) FROM public.tfai_settle_now(p_company) s JOIN public.tfai_entry_source e ON e.company_id = p_company AND e.entry_no = s.entry_no AND e.source_kind = 'STATEMENT_LINE' WHERE s.state = 'POSTED'
$fn$;
-- A line that a person named as the payment of an invoice belongs to that invoice. Once the invoice is a bill of the own books, the ledger says what paid it, and the line is free until its payment is recorded.
CREATE FUNCTION public.tfai_bill_holds(p_company uuid, p_line uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_supplier_doc_class d WHERE d.company_id = p_company AND d.line_id = p_line AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_doc_class n WHERE n.company_id = p_company AND n.document_id = d.document_id AND n.version_no > d.version_no)
                    AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_document s JOIN public.tfai_bill b ON b.company_id = s.company_id AND b.source_id = s.source_id AND b.state = 'POSTED' WHERE s.company_id = p_company AND s.id = d.document_id
                                       AND NOT EXISTS (SELECT 1 FROM public.tfai_bill z WHERE z.company_id = b.company_id AND z.id = b.id AND z.version_no > b.version_no)))
$fn$;
-- Confirmed bank lines that nothing else has used, with their class. They are the only ones that can become a payment or a refund.
CREATE FUNCTION public.tfai_settle_waits(p_company uuid) RETURNS TABLE (line_id uuid, account_id uuid, account text, day date, says text, incoming boolean, currency text, minor bigint, entry_no bigint, entry_state text, class text, card boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT l.line_id, l.account_id, l.account, l.day, public.tfai_bank_says(l.says), l.incoming, l.currency, l.minor, l.entry_no, l.entry_state, i.class, a.kind = 'CARD'
    FROM public.tfai_bank_lines(p_company, NULL) l JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = l.line_id JOIN public.tfai_account a ON a.company_id = p_company AND a.id = l.bank_id
    JOIN public.tfai_line_confirmation_item i ON i.company_id = p_company AND i.line_id = l.line_id AND i.line_version = t.version_no
   WHERE l.counts AND t.match_state = 'UNMATCHED' AND t.economic_event_id IS NULL
     AND NOT EXISTS (SELECT 1 FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.line_id = l.line_id AND y.withdrawn_at IS NULL)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_event g WHERE g.company_id = p_company AND g.line_id = l.line_id AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_event v WHERE v.company_id = p_company AND v.void_id = g.id))
     AND NOT public.tfai_bill_holds(p_company, l.line_id)
$fn$;
-- the waiting lines that could be this payment: same account, direction and amount, within ten days
CREATE FUNCTION public.tfai_settle_fits(p_company uuid, p_account uuid, p_incoming boolean, p_minor bigint, p_day date) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('line', q.line_id, 'day', q.day, 'says', q.says, 'amount', public.tfai_sale_money(q.minor, q.currency)) ORDER BY q.near, q.day), '[]'::jsonb)
    FROM (SELECT w.*, abs(w.day - p_day) AS near FROM public.tfai_settle_waits(p_company) w WHERE w.account_id = p_account AND w.incoming = p_incoming AND w.minor = p_minor AND w.day BETWEEN p_day - 10 AND p_day + 10 ORDER BY abs(w.day - p_day), w.day LIMIT 5) q
$fn$;
CREATE FUNCTION public.tfai_settle_line_ok(p_company uuid, p_line uuid, p_incoming boolean) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; v text;
BEGIN
  SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[p_line]) x;
  IF NOT FOUND THEN v := CASE WHEN coalesce(public.tfai_line_used(p_company, p_line), 'EXCHANGE_RATE') <> 'EXCHANGE_RATE' THEN 'USED' ELSE 'GONE' END;
  ELSIF NOT l.counts THEN PERFORM public.tfai_refuse('E-LINE-UNCONFIRMED', '{"field": "line"}');
  ELSIF coalesce(public.tfai_line_used(p_company, p_line), 'EXCHANGE_RATE') <> 'EXCHANGE_RATE' THEN v := 'USED';
  ELSIF l.incoming <> p_incoming THEN v := 'OTHER_SIDE'; END IF;
  IF v IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', v, 'line', p_line)); END IF;
END $fn$;

-- Which invoices a sum of money pays, as a proposal that a person can change: the invoice they came from or that the bank text names, then the one of exactly this amount, then the oldest.
-- p_how: LINE for a bank line (several of the same amount are for a person to decide), HAND for a payment by hand, CREDIT for a credit; BILL_LINE and BILL for payments to suppliers, where what is missing is no fee of a bank.
CREATE FUNCTION public.tfai_settle_proposal(p_invoices jsonb, p_currency text, p_day date, p_minor bigint, p_says text, p_first uuid, p_how text, OUT shares jsonb, OUT ask text) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb; x record; v_left bigint := p_minor; v_named int; v_exact int; v_count int; v_part bigint;
BEGIN
  shares := '[]';
  SELECT coalesce(jsonb_agg(to_jsonb(q)), '[]'::jsonb) INTO v FROM (SELECT i.id, i.no, i.doc_date, i.left_minor, i.back, i.left_minor = p_minor AS exact, coalesce(i.id = p_first, false) OR coalesce(public.tfai_number_in(upper(regexp_replace(i.number, '[^0-9A-Za-z]', '', 'g')), i.customer, p_says), false) AS named
      FROM jsonb_to_recordset(p_invoices) i (id uuid, no int, number text, customer text, doc_date date, currency text, left_minor bigint, back boolean) WHERE i.currency = p_currency AND i.doc_date <= p_day) q;
  -- an invoice that was written off only when it is named, or when nothing else is open
  IF jsonb_path_exists(v, '$[*] ? (@.back == false)') THEN v := (SELECT jsonb_agg(z.value) FROM jsonb_array_elements(v) z WHERE (z.value ->> 'named')::boolean OR NOT (z.value ->> 'back')::boolean); END IF;
  SELECT count(*), count(*) FILTER (WHERE (z.value ->> 'named')::boolean), count(*) FILTER (WHERE (z.value ->> 'exact')::boolean) INTO v_count, v_named, v_exact FROM jsonb_array_elements(v) z;
  IF p_how IN ('LINE', 'BILL_LINE') AND v_named = 0 AND v_exact > 1 THEN ask := 'WHICH'; RETURN; END IF;
  IF v_count = 0 THEN  -- the money came in another currency than the invoice
    SELECT count(*), max(i.id::text) INTO v_count, ask FROM jsonb_to_recordset(p_invoices) i (id uuid, doc_date date, currency text, back boolean) WHERE i.currency <> p_currency AND i.doc_date <= p_day AND (i.id = p_first OR p_first IS NULL AND NOT i.back);
    IF v_count = 1 AND p_how <> 'CREDIT' THEN SELECT jsonb_build_array(jsonb_build_object('invoice', i.id, 'amount', public.tfai_minor_decimal(i.left_minor, i.currency))) INTO shares FROM jsonb_to_recordset(p_invoices) i (id uuid, currency text, left_minor bigint) WHERE i.id::text = ask; END IF;
    ask := NULL; RETURN;
  END IF;
  FOR x IN SELECT z.* FROM jsonb_to_recordset(v) z (id uuid, no int, doc_date date, left_minor bigint, back boolean, exact boolean, named boolean) ORDER BY z.named DESC, z.exact DESC, z.back, z.doc_date, z.no LIMIT 90 LOOP
    EXIT WHEN v_left <= 0;
    v_part := least(v_left, x.left_minor);
    -- a little less than the invoice came in: the page asks whether the bank took a fee or a part is still open
    IF p_how IN ('LINE', 'HAND') AND v_left = p_minor AND (v_count = 1 OR v_named = 1) AND x.left_minor > p_minor AND x.left_minor - p_minor <= greatest(50 * 10::numeric ^ (SELECT c.exponent FROM public.tfai_currency c WHERE c.code = p_currency), p_minor / 20.0) THEN v_part := x.left_minor; END IF;
    shares := shares || jsonb_build_array(jsonb_build_object('invoice', x.id, 'amount', public.tfai_minor_decimal(v_part, p_currency)));
    v_left := v_left - v_part;
  END LOOP;
END $fn$;
CREATE FUNCTION public.tfai_settle_side(p jsonb) RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF coalesce(p ->> 'side', 'INCOME') NOT IN ('INCOME', 'EXPENSE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "side", "allowed": ["INCOME", "EXPENSE"]}'); END IF;
  RETURN coalesce(p ->> 'side', 'INCOME');
END $fn$;
CREATE FUNCTION public.tfai_settle_given(p jsonb, p_kind text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := coalesce(p -> 'values', '{}'::jsonb); k text;
BEGIN
  IF jsonb_typeof(v) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  SELECT z INTO k FROM jsonb_object_keys(v) z WHERE NOT EXISTS (SELECT 1 FROM public.tfai_settle_fields() f WHERE p_kind = ANY (f.kinds) AND f.field = z) ORDER BY 1 LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', (SELECT jsonb_agg(f.field ORDER BY f.n) FROM public.tfai_settle_fields() f WHERE p_kind = ANY (f.kinds)))); END IF;
  RETURN v;
END $fn$;

-- The form of a payment, a use of credit, a refund or a write-off: what is known before a person types, the proposal, the figures and every fault. It stores nothing.
CREATE FUNCTION public.tfai_settle_form(p_company uuid, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text; y public.tfai_payment; r record; l record; n record; c record; f record; k record; v_given jsonb; v_start jsonb := '{}'; v_values jsonb; v_inv jsonb := '[]'; v_first uuid := public.tfai_uuid(p ->> 'invoice'); v_note uuid := public.tfai_uuid(p ->> 'credit_note'); v_line uuid := public.tfai_uuid(p ->> 'line'); v_party uuid := public.tfai_uuid(p ->> 'customer');
  v_today date := public.tfai_today(); v_day date; v_want text; v_cur text; v_dec int; v_minor bigint; v_says text; v_ids uuid[]; v_ask text; v_proposed boolean := false; v_offers jsonb; v_fits jsonb; v_side text := public.tfai_settle_side(p); v_in boolean;
BEGIN
  IF p ? 'id' THEN
    SELECT x.* INTO y FROM public.tfai_settle_now(p_company) x WHERE x.id = public.tfai_uuid(p ->> 'id');
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF y.state = 'VOID' OR y.kind = 'WRITE_OFF' THEN PERFORM public.tfai_refuse('E-SETTLE-STATE', jsonb_build_object('state', y.state, 'number', y.no)); END IF;
    v_kind := y.kind; v_side := y.side; v_line := NULL;
  ELSE v_kind := public.tfai_sale_kind(p, CASE v_side WHEN 'EXPENSE' THEN '{PAYMENT,CREDIT_USE,REFUND}' ELSE '{PAYMENT,CREDIT_USE,REFUND,WRITE_OFF}' END::text[]); END IF;
  v_in := public.tfai_settle_in(v_side, v_kind);
  v_given := public.tfai_settle_given(p, v_kind);
  SELECT x.* INTO r FROM public.tfai_settle_rows(p_company, NULL, NULL, coalesce(y.id, '00000000-0000-0000-0000-000000000000')) x;  -- for a new one an empty row
  SELECT q.* INTO n FROM (SELECT x.id, x.customer_id, x.currency, x.written_minor, x.open_minor FROM public.tfai_sale_rows(p_company, '{INVOICE}', v_first) x WHERE v_first IS NOT NULL AND v_side = 'INCOME' AND x.number IS NOT NULL
    UNION ALL SELECT x.id, x.customer_id, x.currency, x.written_minor, x.open_minor FROM public.tfai_bill_rows(p_company, v_side, NULL, v_first) x WHERE v_first IS NOT NULL AND x.kind = 'BILL' AND x.state <> 'VOID') q;
  IF v_first IS NOT NULL THEN
    IF n.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "invoice"}'); END IF;
    v_party := n.customer_id;
  END IF;
  SELECT q.* INTO c FROM (SELECT x.id, x.customer_id, x.currency, x.total_minor FROM public.tfai_sale_rows(p_company, '{CREDIT_NOTE}', v_note) x WHERE v_note IS NOT NULL AND v_side = 'INCOME' AND x.number IS NOT NULL
    UNION ALL SELECT x.id, x.customer_id, x.currency, x.total_minor FROM public.tfai_bill_rows(p_company, v_side, NULL, v_note) x WHERE v_note IS NOT NULL AND x.kind = 'CREDIT' AND x.state <> 'VOID') q;
  IF v_note IS NOT NULL THEN
    IF c.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "credit_note"}'); END IF;
    v_party := c.customer_id;
  END IF;
  IF v_line IS NOT NULL AND v_kind IN ('PAYMENT', 'REFUND') THEN
    PERFORM public.tfai_settle_line_ok(p_company, v_line, v_in);
  ELSE v_line := NULL; END IF;
  SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line]) x;
  v_says := l.says;
  IF y.id IS NULL THEN  -- what is known before a person types
    v_day := coalesce(l.day, v_today); v_want := coalesce(n.currency, c.currency, 'CAD');
    IF v_line IS NOT NULL THEN
      SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', o.id, 'no', o.no, 'kind', o.kind, 'customer', o.customer, 'day', o.day)) ORDER BY o.day, o.no) FILTER (WHERE o.kind IN ('PAYMENT', 'REFUND')), array_agg(DISTINCT o.customer_id) FILTER (WHERE o.kind IN ('INVOICE', 'BILL', 'PAYMENT', 'REFUND')), max(o.id::text) FILTER (WHERE o.kind IN ('INVOICE', 'BILL')) INTO v_offers, v_ids, v_ask FROM public.tfai_settle_offers(p_company) o WHERE o.line_id = v_line;
      IF v_party IS NULL AND v_kind = 'PAYMENT' THEN
        IF cardinality(v_ids) = 1 THEN v_party := v_ids[1]; v_first := coalesce(v_first, v_ask::uuid);
        ELSE
          SELECT array_agg(DISTINCT q.customer_id) INTO v_ids FROM public.tfai_settle_open(p_company, v_side, NULL, NULL) q WHERE public.tfai_number_in(upper(regexp_replace(q.number, '[^0-9A-Za-z]', '', 'g')), q.customer, v_says);
          IF v_ids IS NULL THEN SELECT array_agg(q.id) INTO v_ids FROM public.tfai_trade_now(p_company, public.tfai_settle_who(v_side)) q WHERE q.state = 'ACTIVE' AND public.tfai_party_in(q.name, v_says); END IF;
          IF cardinality(v_ids) = 1 THEN v_party := v_ids[1]; END IF;
        END IF;
      END IF;
      v_ask := NULL; v_start := jsonb_build_object('account', l.account_id, 'amount', public.tfai_minor_decimal(l.minor, l.currency));
    ELSIF v_kind IN ('PAYMENT', 'REFUND') THEN
      SELECT a.id, a.currency INTO k FROM public.tfai_chart_account a LEFT JOIN LATERAL (SELECT max(x.set_at) AS at FROM public.tfai_payment x WHERE x.company_id = p_company AND x.account_id = a.id AND x.side = v_side) u ON true
       WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND (a.special IN ('BANK', 'CASH') OR (a.special = 'CARD' AND u.at IS NOT NULL)) ORDER BY a.currency = v_want DESC, u.at DESC NULLS LAST, a.special = 'BANK' DESC, lower(a.name) LIMIT 1;
      v_start := jsonb_build_object('account', k.id);
      IF v_kind = 'PAYMENT' AND n.id IS NOT NULL AND k.currency = n.currency THEN v_start := v_start || jsonb_build_object('amount', public.tfai_minor_decimal(CASE WHEN n.written_minor > 0 THEN n.written_minor ELSE greatest(n.open_minor, 0) END, n.currency)); END IF;
      IF v_kind = 'REFUND' AND v_party IS NOT NULL THEN
        SELECT q.currency, CASE WHEN c.id IS NOT NULL THEN least(q.minor, c.total_minor) ELSE q.minor END AS minor INTO f FROM public.tfai_settle_credit(p_company, v_party) q WHERE q.minor > 0 AND (c.id IS NULL OR q.currency = c.currency) ORDER BY q.currency = k.currency DESC, q.currency LIMIT 1;
        IF FOUND THEN v_start := v_start || jsonb_build_object('currency', f.currency, CASE WHEN f.currency = k.currency THEN 'amount' ELSE 'credit' END, public.tfai_minor_decimal(f.minor, f.currency)); END IF;
      END IF;
    ELSIF v_kind = 'CREDIT_USE' AND v_party IS NOT NULL THEN
      v_start := jsonb_build_object('currency', (SELECT q.currency FROM public.tfai_settle_credit(p_company, v_party) q WHERE q.minor > 0 ORDER BY q.currency IS NOT DISTINCT FROM n.currency DESC, q.currency LIMIT 1));
    END IF;
    v_start := v_start || jsonb_build_object('day', v_day, 'customer', v_party, 'invoice', v_first, 'credit_note', v_note);
    SELECT coalesce(jsonb_object_agg(z.key, z.value), '{}'::jsonb) INTO v_start FROM jsonb_each(jsonb_strip_nulls(v_start)) z JOIN public.tfai_settle_fields() q ON q.field = z.key AND v_kind = ANY (q.kinds);
    IF v_line IS NOT NULL THEN v_given := v_given - '{day,account,amount}'::text[]; END IF;
  ELSE
    v_start := y.content;
    IF r.line_id IS NOT NULL THEN v_given := v_given - '{day,account,amount}'::text[]; END IF;
  END IF;
  v_values := v_start || v_given;
  v_party := public.tfai_uuid(v_values ->> 'customer'); v_day := coalesce(public.tfai_iso_date(v_values ->> 'day'), v_today);
  IF v_kind IN ('PAYMENT', 'CREDIT_USE') AND v_party IS NOT NULL THEN
    SELECT coalesce(jsonb_agg(to_jsonb(q) - 'figures' ORDER BY q.doc_date, q.no), '[]'::jsonb) INTO v_inv FROM public.tfai_settle_open(p_company, v_side, v_party, y.entry_no) q WHERE v_kind = 'PAYMENT' OR NOT q.back;
    -- another customer was chosen meanwhile: the shares of the first one's invoices are not kept
    IF jsonb_typeof(v_values -> 'shares') = 'array' THEN v_values := v_values || jsonb_build_object('shares', (SELECT coalesce(jsonb_agg(s.value ORDER BY s.n), '[]'::jsonb) FROM jsonb_array_elements(v_values -> 'shares') WITH ORDINALITY s (value, n) WHERE v_inv @> jsonb_build_array(jsonb_build_object('id', lower(s.value ->> 'invoice'))))); END IF;
    IF v_kind = 'PAYMENT' THEN
      SELECT a.currency, q.exponent INTO v_cur, v_dec FROM public.tfai_chart_account a JOIN public.tfai_currency q ON q.code = a.currency WHERE a.company_id = p_company AND a.id = public.tfai_uuid(v_values ->> 'account');
      SELECT CASE WHEN z.v = trunc(z.v) AND z.v > 0 THEN z.v::bigint END INTO v_minor FROM (SELECT public.tfai_sale_number(v_values ->> 'amount', v_dec) * 10::numeric ^ v_dec AS v) z;
    ELSE
      v_cur := coalesce(nullif(v_values ->> 'currency', ''), 'CAD'); SELECT nullif(q.minor, 0) INTO v_minor FROM public.tfai_settle_free(p_company, v_party, v_cur, v_day, y.entry_no) q;
    END IF;
    IF v_minor IS NOT NULL AND v_cur IS NOT NULL AND v_values ->> 'deposit' IS DISTINCT FROM 'YES' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(v_values -> 'shares') = 'array' THEN v_values -> 'shares' ELSE '[]'::jsonb END) s WHERE coalesce(public.tfai_clean_line(s.value ->> 'amount'), '') !~ '^[0.,]*$') THEN
      SELECT q.shares, q.ask INTO k FROM public.tfai_settle_proposal(v_inv, v_cur, CASE v_side WHEN 'EXPENSE' THEN '9999-12-31' ELSE v_day END, v_minor, v_says, v_first, CASE WHEN v_kind = 'CREDIT_USE' THEN 'CREDIT' WHEN v_side = 'EXPENSE' THEN CASE WHEN v_line IS NOT NULL THEN 'BILL_LINE' ELSE 'BILL' END WHEN v_line IS NOT NULL THEN 'LINE' ELSE 'HAND' END) q;
      v_ask := k.ask; v_proposed := k.shares <> '[]'::jsonb; v_values := v_values || jsonb_build_object('shares', k.shares);
    END IF;
  END IF;
  SELECT q.* INTO f FROM public.tfai_settle_check(p_company, v_side, v_kind, v_values, y, coalesce(v_line, r.line_id)) q;
  IF v_kind IN ('PAYMENT', 'REFUND') AND v_line IS NULL AND r.line_id IS NULL AND f.figures ? 'amount' AND f.content ?& '{day,account}' THEN
    v_fits := public.tfai_settle_fits(p_company, (f.content ->> 'account')::uuid, v_in, (f.figures ->> 'amount')::bigint, (f.content ->> 'day')::date);
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('side', v_side, 'kind', v_kind, 'id', y.id, 'version_no', y.version_no, 'proved', CASE WHEN y.id IS NOT NULL THEN r.line_id IS NOT NULL END, 'line', CASE WHEN v_line IS NOT NULL THEN jsonb_build_object('id', l.line_id, 'day', l.day, 'says', public.tfai_bank_says(l.says), 'account', l.account, 'amount', public.tfai_sale_money(l.minor, l.currency), 'currency', l.currency, 'incoming', l.incoming) END,
      'values', (v_values - 'shares') || (f.content - 'shares'), 'figures', public.tfai_settle_shown(f.figures), 'faults', f.faults, 'proposed', v_proposed, 'ask', coalesce(v_ask, f.figures ->> 'ask'), 'offers', v_offers, 'fits', nullif(v_fits, '[]'::jsonb), 'record', CASE WHEN y.id IS NOT NULL THEN public.tfai_settle_json(p_company, r) END,
      'credits', (SELECT jsonb_agg(jsonb_build_object('currency', q.currency, 'amount', public.tfai_sale_money(q.minor, q.currency)) ORDER BY q.currency) FROM public.tfai_settle_credit(p_company, v_party) q WHERE v_party IS NOT NULL AND q.minor > 0)))
    || jsonb_build_object('invoices', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', i.value -> 'id', 'number', i.value -> 'number', 'date', i.value -> 'doc_date', 'due', i.value -> 'end_date', 'currency', i.value -> 'currency', 'total', public.tfai_sale_money((i.value ->> 'total_minor')::numeric, i.value ->> 'currency'),
         'left', public.tfai_sale_money((i.value ->> 'left_minor')::numeric, i.value ->> 'currency'), 'back', CASE WHEN (i.value ->> 'back')::boolean THEN true END, 'share', (SELECT s.value ->> 'amount' FROM jsonb_array_elements(CASE WHEN f.faults = '[]'::jsonb AND NOT f.figures ? 'over' THEN f.content -> 'shares' WHEN jsonb_typeof(v_values -> 'shares') = 'array' THEN v_values -> 'shares' END) s WHERE lower(s.value ->> 'invoice') = i.value ->> 'id' LIMIT 1))) ORDER BY i.n), '[]'::jsonb)
         FROM jsonb_array_elements(v_inv) WITH ORDINALITY i (value, n)));
END $fn$;

-- ---- papers: the receipt of a payment and the statement of account of a customer
CREATE FUNCTION public.tfai_settle_head(p_company uuid, p_party uuid, p_currency text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (public.tfai_sale_paper(p_company, 'INVOICE', jsonb_build_object('customer', p_party, 'language', coalesce((SELECT x.content ->> 'language' FROM public.tfai_trade_now(p_company, 'CUSTOMER') x WHERE x.id = p_party), 'EN')),
    jsonb_build_object('currency', p_currency, 'subtotal', 0, 'total', 0, 'taxes', '[]'::jsonb, 'lines', '[]'::jsonb), NULL, NULL) -> 'sale') - '{title,lines,sums,columns,ship,hide,subheading}'::text[]
$fn$;
-- the invoices of a payment with what was still open on that day; for the customer an invoice that was written off is still owed
CREATE FUNCTION public.tfai_settle_shares(p_company uuid, p_figures jsonb, p_day date) RETURNS TABLE (n bigint, number text, doc_date date, total_minor bigint, minor bigint, left_minor bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT s.n, i.number, i.doc_date, i.total_minor, (s.value ->> 'minor')::bigint,
         (i.total_minor - coalesce((SELECT sum(k.minor) FROM public.tfai_book_links(p_company, ARRAY[i.entry_no]) k WHERE k.kind IN ('PAYMENT', 'CREDIT_NOTE') AND k.day <= p_day), 0)
            - coalesce((SELECT sum(q.minor) FROM public.tfai_book_links(p_company, ARRAY(SELECT k.entry_no FROM public.tfai_book_links(p_company, ARRAY[i.entry_no]) k WHERE k.kind = 'WRITE_OFF')) q WHERE q.day <= p_day), 0))::bigint
    FROM jsonb_array_elements(p_figures -> 'shares') WITH ORDINALITY s (value, n) CROSS JOIN LATERAL (SELECT x.number, x.doc_date, x.total_minor, x.entry_no FROM public.tfai_sale_rows(p_company, '{INVOICE}', (s.value ->> 'invoice')::uuid) x
      UNION ALL SELECT x.number, x.doc_date, x.total_minor, x.entry_no FROM public.tfai_bill_rows(p_company, 'INCOME', NULL, (s.value ->> 'invoice')::uuid) x) i
$fn$;
CREATE FUNCTION public.tfai_settle_number(p_no int) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT CASE WHEN p_no < 10000 THEN lpad(p_no::text, 4, '0') ELSE p_no::text END $fn$;
CREATE FUNCTION public.tfai_settle_receipt(p_company uuid, r record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_head jsonb := public.tfai_settle_head(p_company, r.party_id, r.currency); v_no text := public.tfai_settle_number(r.no); v_cur text := r.figures ->> 'share_currency'; v_code text; v_table jsonb; v_rows jsonb;
BEGIN
  v_code := CASE WHEN v_cur <> r.currency THEN v_cur || ' ' ELSE '' END;
  SELECT coalesce(jsonb_agg(jsonb_build_array(q.number, q.doc_date, v_code || public.tfai_sale_money(q.total_minor, v_cur), v_code || public.tfai_sale_money(q.minor, v_cur), v_code || public.tfai_sale_money(q.left_minor, v_cur)) ORDER BY q.n), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_array(q.number, q.doc_date, q.total_minor, q.minor, q.left_minor) ORDER BY q.n), '[]'::jsonb) INTO v_table, v_rows FROM public.tfai_settle_shares(p_company, r.figures, r.day) q;
  RETURN jsonb_build_object('layout', 'SALE', 'title', 'Receipt ' || v_no, 'lines', '[]'::jsonb, 'notes', '[]'::jsonb,
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Invoices', 'columns', '[{"title": "Invoice", "type": "TEXT"}, {"title": "Date", "type": "DATE"}, {"title": "Total", "type": "MONEY"}, {"title": "Paid", "type": "MONEY", "sum": true}, {"title": "Still open", "type": "MONEY"}]'::jsonb, 'rows', v_rows)),
    'trace', jsonb_build_array(jsonb_build_object('figure', 'Paid and still open', 'sources', 'The payment as a person recorded or confirmed it, and its invoices', 'rule', 'Still open: the invoice less its credit notes and all payments up to the day of this payment')),
    'sale', v_head || jsonb_strip_nulls(jsonb_build_object('kind', 'RECEIPT', 'number', v_no, 'date', public.tfai_sale_day(r.day, v_head ->> 'language'), 'method', r.content ->> 'method',
      'table', CASE WHEN v_table <> '[]'::jsonb THEN jsonb_build_object('columns', '[{"key": "invoice"}, {"key": "date"}, {"key": "TOTAL", "right": true}, {"key": "paid", "right": true}, {"key": "left", "right": true}]'::jsonb, 'rows', v_table) ELSE '{"columns": [], "rows": []}'::jsonb END,
      'sums', jsonb_build_array(jsonb_build_object('key', 'RECEIVED', 'value', public.tfai_sale_money(r.amount_minor, r.currency)))
        || CASE WHEN r.figures ? 'fee' THEN jsonb_build_array(jsonb_build_object('key', 'FEE', 'value', public.tfai_sale_money((r.figures ->> 'fee')::numeric, r.currency))) ELSE '[]'::jsonb END
        || CASE WHEN r.figures ? 'rest' THEN jsonb_build_array(jsonb_build_object('key', 'REST', 'value', public.tfai_sale_money((r.figures ->> 'rest')::numeric, r.currency))) ELSE '[]'::jsonb END)));
END $fn$;
-- Every movement of the account of a customer. Above zero the customer owes more. A credit that is used moves nothing, because it was there before.
CREATE FUNCTION public.tfai_settle_account(p_company uuid, p_party uuid) RETURNS TABLE (day date, ord int, no int, kind text, id uuid, number text, currency text, minor bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS MATERIALIZED (SELECT x.*, coalesce((SELECT sum((z.value ->> 'minor')::bigint) FROM jsonb_array_elements(x.figures -> 'shares') z), 0) AS given, coalesce((SELECT sum((z.value ->> 'minor')::bigint) FROM jsonb_array_elements(x.figures -> 'shares') z WHERE z.value ? 'back'), 0) AS again,
      (SELECT string_agg(z.value ->> 'number', ', ' ORDER BY z.n) FROM jsonb_array_elements(x.figures -> 'shares') WITH ORDINALITY z (value, n) WHERE z.value ? 'back') AS numbers FROM public.tfai_settle_now(p_company) x WHERE x.state = 'POSTED' AND x.side = 'INCOME' AND x.party_id = p_party)
  SELECT q.* FROM (
    SELECT r.doc_date, CASE r.kind WHEN 'INVOICE' THEN 1 ELSE 2 END AS ord, r.no, r.kind, r.id, r.number, r.currency, CASE r.kind WHEN 'INVOICE' THEN r.total_minor ELSE -r.total_minor END AS minor FROM public.tfai_sale_rows(p_company, '{INVOICE,CREDIT_NOTE}', NULL) r WHERE r.number IS NOT NULL AND r.customer_id = p_party
    UNION ALL SELECT r.doc_date, CASE r.kind WHEN 'BILL' THEN 1 ELSE 2 END, r.no, CASE r.kind WHEN 'BILL' THEN 'INVOICE' ELSE 'CREDIT_NOTE' END, r.id, r.number, r.currency, CASE r.kind WHEN 'BILL' THEN r.total_minor ELSE -r.total_minor END FROM public.tfai_bill_rows(p_company, 'INCOME', p_party, NULL) r WHERE r.state <> 'VOID' AND NOT r.content ? 'payer'
    UNION ALL SELECT s.day, 3, s.no, 'WRITTEN_OFF', s.id, s.figures ->> 'number', s.currency, -s.amount_minor FROM s WHERE s.kind = 'WRITE_OFF'
    UNION ALL SELECT s.day, 4, s.no, 'BACK', s.id, s.numbers, s.figures ->> 'share_currency', s.again::bigint FROM s WHERE s.kind = 'PAYMENT' AND s.again > 0
    UNION ALL SELECT s.day, 5, s.no, 'RECEIVED', s.id, public.tfai_settle_number(s.no), s.figures ->> 'share_currency', -(s.given + CASE WHEN s.figures ->> 'share_currency' = s.currency THEN coalesce((s.figures ->> 'rest')::bigint, 0) ELSE 0 END)::bigint FROM s WHERE s.kind = 'PAYMENT' AND s.given > 0
    UNION ALL SELECT s.day, 5, s.no, 'RECEIVED', s.id, public.tfai_settle_number(s.no), s.currency, -(s.figures ->> 'rest')::bigint FROM s WHERE s.kind = 'PAYMENT' AND s.figures ? 'rest' AND (s.given = 0 OR s.figures ->> 'share_currency' <> s.currency)
    UNION ALL SELECT s.day, 6, s.no, 'REFUND', s.id, public.tfai_settle_number(s.no), s.figures ->> 'credit_currency', (s.figures ->> 'credit')::bigint FROM s WHERE s.kind = 'REFUND') q
$fn$;
-- The statement of account: all open invoices with their age, or every movement from day to day. The closing balance up to today is what is open less the credit.
CREATE FUNCTION public.tfai_settle_statement(p_company uuid, p_party uuid, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_view text := coalesce(p ->> 'view', 'OPEN'); v_today date := public.tfai_today(); v_from date; v_to date; v_cur text := nullif(p ->> 'currency', ''); v_curs jsonb; c record; v_lang text; v_faults jsonb := '[]'; v_head jsonb; v_rows jsonb; v_table jsonb; v_raw jsonb; v_sums jsonb; v_ages jsonb; v_open bigint; v_credit bigint; v_opening bigint; v_closing bigint; v_count int; v_columns jsonb; v_sheet jsonb;
BEGIN
  IF v_view NOT IN ('OPEN', 'PERIOD') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["OPEN", "PERIOD"]}'); END IF;
  SELECT x.id, x.no, x.name, x.content INTO c FROM public.tfai_trade_now(p_company, 'CUSTOMER') x WHERE x.id = p_party;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "customer"}'); END IF;
  IF v_cur IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_currency x WHERE x.code = v_cur) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "currency"}'); END IF;
  v_lang := coalesce(c.content ->> 'language', 'EN');
  v_from := CASE WHEN coalesce(btrim(p ->> 'from'), '') = '' THEN coalesce((public.tfai_fiscal_period_at(p_company, v_today)).start_date, date_trunc('year', v_today)::date) ELSE public.tfai_iso_date(p ->> 'from') END;
  v_to := CASE WHEN coalesce(btrim(p ->> 'to'), '') = '' OR v_view = 'OPEN' THEN v_today ELSE public.tfai_iso_date(p ->> 'to') END;
  IF v_view = 'PERIOD' THEN
    IF v_from IS NULL THEN v_faults := v_faults || public.tfai_trade_fault('from', 'F-496', 'Enter a day in the form 2026-07-15.'); END IF;
    IF v_to IS NULL THEN v_faults := v_faults || public.tfai_trade_fault('to', 'F-496', 'Enter a day in the form 2026-07-15.');
    ELSIF v_to > v_today THEN v_faults := v_faults || public.tfai_trade_fault('to', 'F-496', 'A statement cannot end in the future.');
    ELSIF v_from > v_to THEN v_faults := v_faults || public.tfai_trade_fault('from', 'F-496', 'The first day is after the last day.'); END IF;
  END IF;
  SELECT jsonb_agg(q.currency ORDER BY q.currency <> 'CAD', q.currency) INTO v_curs FROM (SELECT DISTINCT m.currency FROM public.tfai_settle_account(p_company, p_party) m) q;
  v_cur := coalesce(v_cur, v_curs ->> 0, c.content ->> 'currency', 'CAD');
  SELECT coalesce(sum(q.minor), 0) INTO v_credit FROM public.tfai_settle_credit(p_company, p_party) q WHERE q.currency = v_cur;
  IF v_view = 'PERIOD' AND v_faults = '[]'::jsonb THEN
    SELECT count(*) INTO v_count FROM public.tfai_settle_account(p_company, p_party) m WHERE m.currency = v_cur AND m.day BETWEEN v_from AND v_to;
    IF v_count > 2000 THEN v_faults := public.tfai_trade_fault('from', 'F-496', 'A statement has at most 2,000 lines. Choose fewer days.'); END IF;
  END IF;
  IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
  v_head := public.tfai_settle_head(p_company, p_party, v_cur);
  IF v_view = 'OPEN' THEN
    WITH i AS MATERIALIZED (SELECT r.*, greatest(0, v_today - coalesce(r.end_date, r.doc_date)) AS late FROM (SELECT x.id, x.no, x.number, x.customer_id, x.currency, x.doc_date, x.end_date, x.total_minor, x.open_minor FROM public.tfai_sale_rows(p_company, '{INVOICE}', NULL) x WHERE x.number IS NOT NULL
             UNION ALL SELECT x.id, x.no, x.number, x.customer_id, x.currency, x.doc_date, x.end_date, x.total_minor, x.open_minor FROM public.tfai_bill_rows(p_company, 'INCOME', p_party, NULL) x WHERE x.kind = 'BILL') r WHERE r.customer_id = p_party AND r.currency = v_cur AND r.open_minor > 0 AND r.doc_date <= v_today),
    a AS (SELECT i.*, CASE WHEN i.late = 0 THEN 'NOT_DUE' WHEN i.late <= 30 THEN 'D30' WHEN i.late <= 60 THEN 'D60' WHEN i.late <= 90 THEN 'D90' ELSE 'OLDER' END AS age FROM i)
    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'number', a.number, 'date', a.doc_date, 'due', a.end_date, 'late', nullif(a.late, 0), 'total', public.tfai_sale_money(a.total_minor, v_cur), 'open', public.tfai_sale_money(a.open_minor, v_cur))) ORDER BY a.doc_date, a.no), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_array(a.number, a.doc_date, coalesce(a.end_date::text, ''), public.tfai_sale_money(a.total_minor, v_cur), public.tfai_sale_money(a.open_minor, v_cur)) ORDER BY a.doc_date, a.no), '[]'::jsonb), coalesce(jsonb_agg(jsonb_build_array(a.number, a.doc_date, a.end_date, a.total_minor, a.open_minor) ORDER BY a.doc_date, a.no), '[]'::jsonb),
           coalesce(sum(a.open_minor), 0), (SELECT coalesce(jsonb_agg(jsonb_build_object('key', z.k, 'value', public.tfai_sale_money(z.s, v_cur)) ORDER BY z.o), '[]'::jsonb) FROM (SELECT k.k, k.o, (SELECT sum(b.open_minor) FROM a b WHERE b.age = k.k) AS s FROM unnest('{NOT_DUE,D30,D60,D90,OLDER}'::text[]) WITH ORDINALITY k (k, o)) z WHERE z.s > 0)
      INTO v_rows, v_table, v_raw, v_open, v_ages FROM a;
    v_closing := v_open - v_credit;
    v_sums := v_ages || CASE WHEN v_credit > 0 THEN jsonb_build_array(jsonb_build_object('key', 'CREDIT', 'value', public.tfai_sale_money(-v_credit, v_cur))) ELSE '[]'::jsonb END;
    v_columns := '[{"key": "invoice"}, {"key": "date"}, {"key": "due"}, {"key": "TOTAL", "right": true}, {"key": "left", "right": true}]';
    v_sheet := '{"name": "Open invoices", "columns": [{"title": "Invoice", "type": "TEXT"}, {"title": "Date", "type": "DATE"}, {"title": "Due", "type": "DATE"}, {"title": "Total", "type": "MONEY"}, {"title": "Still open", "type": "MONEY", "sum": true}]}';
  ELSE
    SELECT coalesce(sum(m.minor) FILTER (WHERE m.day < v_from), 0), coalesce(sum(m.minor), 0) INTO v_opening, v_closing FROM public.tfai_settle_account(p_company, p_party) m WHERE m.currency = v_cur AND m.day <= v_to;
    WITH m AS (SELECT x.*, v_opening + sum(x.minor) OVER w AS balance, row_number() OVER w AS n FROM public.tfai_settle_account(p_company, p_party) x WHERE x.currency = v_cur AND x.day BETWEEN v_from AND v_to WINDOW w AS (ORDER BY x.day, x.ord, x.no, x.kind))
    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('day', m.day, 'kind', m.kind, 'id', m.id, 'number', m.number, 'amount', public.tfai_sale_money(m.minor, v_cur), 'balance', public.tfai_sale_money(m.balance, v_cur))) ORDER BY m.n), '[]'::jsonb),
           coalesce(jsonb_agg(jsonb_build_array(m.day, jsonb_build_object('key', m.kind, 'text', m.number), public.tfai_sale_money(m.minor, v_cur), public.tfai_sale_money(m.balance, v_cur)) ORDER BY m.n), '[]'::jsonb), coalesce(jsonb_agg(jsonb_build_array(m.day, replace(initcap(m.kind), '_', ' '), m.number, m.minor, m.balance) ORDER BY m.n), '[]'::jsonb)
      INTO v_rows, v_table, v_raw FROM m;
    v_table := jsonb_build_array(jsonb_build_array(v_from, '{"key": "OPENING"}'::jsonb, '', public.tfai_sale_money(v_opening, v_cur))) || v_table; v_sums := '[]';
    v_columns := '[{"key": "date"}, {"key": "what"}, {"key": "amount", "right": true}, {"key": "balance", "right": true}]';
    v_sheet := '{"name": "Movements", "columns": [{"title": "Date", "type": "DATE"}, {"title": "What", "type": "TEXT"}, {"title": "Number", "type": "TEXT"}, {"title": "Amount", "type": "MONEY", "sum": true}, {"title": "Balance", "type": "MONEY"}]}';
  END IF;
  v_sums := v_sums || jsonb_build_array(jsonb_build_object('key', CASE v_view WHEN 'OPEN' THEN 'BALANCE' ELSE 'CLOSING' END, 'value', public.tfai_sale_money(v_closing, v_cur)));
  RETURN jsonb_strip_nulls(jsonb_build_object('customer', jsonb_build_object('id', c.id, 'name', c.name), 'view', v_view, 'currency', v_cur, 'currencies', coalesce(v_curs, jsonb_build_array(v_cur)), 'from', v_from, 'to', v_to, 'opening', public.tfai_sale_money(v_opening, v_cur), 'closing', public.tfai_sale_money(v_closing, v_cur),
      'open', public.tfai_sale_money(v_open, v_cur), 'credit', CASE WHEN v_credit > 0 THEN public.tfai_sale_money(v_credit, v_cur) END, 'ages', v_ages, 'language', v_lang, 'says', public.tfai_sale_day(v_to, v_lang), 'base', concat_ws('-', 'Statement', c.no, CASE v_view WHEN 'PERIOD' THEN v_from END, v_to, v_cur)))
    || jsonb_build_object('rows', v_rows, 'files', (SELECT coalesce(jsonb_agg(DISTINCT b.id), '[]'::jsonb) FROM public.tfai_bill b WHERE b.company_id = p_company AND b.id IN (SELECT (z.value ->> 'id')::uuid FROM jsonb_array_elements(v_rows) z)),  -- which of them came as a file: they have another page
      'spec', jsonb_build_object('layout', 'SALE', 'title', 'Statement of account', 'lines', '[]'::jsonb, 'notes', '[]'::jsonb, 'sheets', jsonb_build_array(v_sheet || jsonb_build_object('rows', v_raw)),
      'trace', jsonb_build_array(jsonb_build_object('figure', 'Balance', 'sources', 'Invoices, credit notes, payments, refunds and write-offs of this customer', 'rule', 'What is open on the invoices less the credit that the customer has')),
      'sale', v_head || jsonb_strip_nulls(jsonb_build_object('kind', 'STATEMENT', 'date', CASE v_view WHEN 'OPEN' THEN public.tfai_sale_day(v_to, v_lang) END, 'period', CASE v_view WHEN 'PERIOD' THEN public.tfai_sale_day(v_from, v_lang) || ' - ' || public.tfai_sale_day(v_to, v_lang) END,
        'table', jsonb_build_object('columns', v_columns, 'rows', v_table), 'sums', v_sums))));
END $fn$;
-- The PDF of a paper that can change with later payments: the same paper is not made twice, another one gets the next name.
CREATE FUNCTION public.tfai_settle_seal(p_spec jsonb) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT encode(sha256(convert_to((replace(p_spec::text, '{{SIN:', '{ {SIN:')::jsonb)::text, 'UTF8')), 'hex')
$fn$;
CREATE FUNCTION public.tfai_settle_output_now(p_company uuid, p_report text, p_base text) RETURNS public.tfai_output LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT o FROM public.tfai_output o WHERE o.company_id = p_company AND o.report = p_report AND (o.variant = p_base OR o.variant ~ ('^' || p_base || '-v[0-9]{1,6}$')) ORDER BY coalesce(substring(o.variant FROM '-v([0-9]{1,6})$')::int, 1) DESC, o.version_no DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_settle_output(p_company uuid, p_user bigint, p_report text, p_base text, p_spec jsonb, p_day date) RETURNS public.tfai_output LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE o public.tfai_output; per public.tfai_fiscal_period; v_name text := p_base;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-output:' || p_company, 0));
  o := public.tfai_settle_output_now(p_company, p_report, p_base);
  IF o.id IS NOT NULL THEN
    IF o.spec_sha256 = public.tfai_settle_seal(p_spec) AND o.state IN ('REQUESTED', 'WRITTEN') THEN RETURN o; END IF;
    v_name := CASE WHEN o.state = 'FAILED' OR (o.state = 'REQUESTED' AND o.tries = 0) THEN o.variant ELSE p_base || '-v' || (coalesce(substring(o.variant FROM '-v([0-9]{1,6})$')::int, 1) + 1) END;
  END IF;
  per := public.tfai_fiscal_period_at(p_company, p_day);
  RETURN public.tfai_output_order(p_company, p_user, p_report, extract(year FROM p_day)::int, v_name, p_spec, per.id);
END $fn$;
-- the state of the PDF of exactly this paper, or nothing when the paper is another one by now
CREATE FUNCTION public.tfai_settle_pdf(p_company uuid, p_report text, p_base text, p_spec jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('state', o.state, 'code', o.code, 'files', o.files)) FROM public.tfai_settle_output_now(p_company, p_report, p_base) o WHERE o.id IS NOT NULL AND o.spec_sha256 = public.tfai_settle_seal(p_spec)
$fn$;

-- What another act stands on cannot be changed: a payment of an invoice that was written off later, a write-off that was paid after all, GST/HST in a return that was filed.
CREATE FUNCTION public.tfai_settle_later(p_company uuid, y public.tfai_payment) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v text; v_day date;
BEGIN
  IF y.kind = 'WRITE_OFF' THEN SELECT y.figures ->> 'number' INTO v FROM public.tfai_book_links(p_company, ARRAY[y.entry_no]) k WHERE k.kind = 'PAYMENT' LIMIT 1;
  ELSE SELECT s.value ->> 'number' INTO v FROM jsonb_array_elements(y.figures -> 'shares') s CROSS JOIN LATERAL public.tfai_book_links(p_company, ARRAY[(s.value ->> 'target_no')::bigint]) k WHERE NOT s.value ? 'back' AND k.kind = 'WRITE_OFF' LIMIT 1; END IF;
  IF v IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LATER', jsonb_build_object('number', v)); END IF;
  IF (y.figures ->> 'hst')::bigint > 0 THEN
    SELECT f.to_date INTO v_day FROM public.tfai_gst_filed(p_company) f WHERE (y.figures ->> 'hst_day')::date BETWEEN f.from_date AND f.to_date LIMIT 1;
    IF v_day IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-FILED', jsonb_build_object('day', v_day)); END IF;
  END IF;
END $fn$;

-- What a person does. new_id makes a second press of the same button do nothing.
CREATE FUNCTION public.tfai_settle_act_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_action text := coalesce(p ->> 'action', ''); v_id uuid := public.tfai_uuid(p ->> 'id'); v_new uuid := public.tfai_uuid(p ->> 'new_id'); v_line uuid := public.tfai_uuid(p ->> 'line'); v_apart boolean := coalesce(p ->> 'separate' = 'YES', false);
  v_kind text; v_reason text; v_given jsonb; v_value jsonb; v_items jsonb; v_faults jsonb; v_no bigint; v_says text; v_side text; v_in boolean; y public.tfai_payment; o public.tfai_output; r record; l record; c record; s jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  v_side := public.tfai_settle_side(p);
  IF v_action <> ALL ('{RECORD,CHANGE,VOID,BACK,PROVE,ASIDE,PAPER,STATEMENT}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["RECORD", "CHANGE", "VOID", "BACK", "PROVE", "ASIDE", "PAPER", "STATEMENT"]}'); END IF;
  IF p ? 'new_id' AND v_new IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
  IF p ? 'line' AND v_line IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
  IF v_action = 'STATEMENT' THEN
    s := public.tfai_settle_statement(p_company, public.tfai_uuid(p ->> 'customer'), p);
    o := public.tfai_settle_output(p_company, p_user, 'SALE_STATEMENT', s ->> 'base', s -> 'spec', (s ->> 'to')::date);
    RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action, 'state', o.state);
  ELSIF v_action = 'PAPER' THEN
    SELECT x.* INTO r FROM public.tfai_settle_rows(p_company, 'INCOME', NULL, coalesce(v_id, '00000000-0000-0000-0000-000000000000')) x WHERE x.kind = 'PAYMENT' AND x.state = 'POSTED';
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    o := public.tfai_settle_output(p_company, p_user, 'SALE_RECEIPT', 'Receipt-' || public.tfai_settle_number(r.no), public.tfai_settle_receipt(p_company, r), r.day);
    RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action, 'state', o.state, 'record', public.tfai_settle_json(p_company, r));
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, true);
  IF v_action IN ('CHANGE', 'VOID', 'BACK', 'PROVE') THEN
    SELECT x.* INTO y FROM public.tfai_settle_now(p_company) x WHERE x.id = v_id;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    SELECT x.* INTO r FROM public.tfai_settle_rows(p_company, NULL, y.party_id, y.id) x;
    v_kind := y.kind; v_side := y.side;
  ELSIF v_action = 'RECORD' THEN v_kind := public.tfai_sale_kind(p, CASE v_side WHEN 'EXPENSE' THEN '{PAYMENT,CREDIT_USE,REFUND}' ELSE '{PAYMENT,CREDIT_USE,REFUND,WRITE_OFF}' END::text[]); END IF;
  v_in := public.tfai_settle_in(v_side, v_kind);
  IF (v_kind IN ('REFUND', 'WRITE_OFF') OR v_side = 'EXPENSE') AND NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;

  IF v_action = 'RECORD' THEN
    IF v_new IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_payment x WHERE x.id = v_new) THEN
      SELECT x.* INTO r FROM public.tfai_settle_rows(p_company, v_side, NULL, v_new) x WHERE x.kind = v_kind;
      IF NOT FOUND THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
      RETURN jsonb_strip_nulls(jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_settle_json(p_company, r), 'by', public.tfai_person_name(r.set_by_id), 'at', r.set_at));
    END IF;
    v_given := public.tfai_settle_given(p, v_kind);
    IF v_line IS NOT NULL THEN
      IF v_kind NOT IN ('PAYMENT', 'REFUND') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
      PERFORM public.tfai_settle_line_ok(p_company, v_line, v_in);
      SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line]) x;
      IF l.account_id IS NULL THEN PERFORM public.tfai_chart_open(p_company, p_user); SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line]) x; END IF;
      IF NOT v_apart THEN
        SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', q.id, 'no', q.no, 'customer', q.customer, 'day', q.day)) ORDER BY q.day, q.no) INTO v_items FROM public.tfai_settle_offers(p_company) q WHERE q.line_id = v_line AND q.kind IN ('PAYMENT', 'REFUND');
        IF v_items IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'RECORDED', 'line', v_line, 'items', v_items)); END IF;
      END IF;
      v_given := v_given || jsonb_build_object('day', l.day, 'account', l.account_id, 'amount', public.tfai_minor_decimal(l.minor, l.currency)); v_no := l.entry_no;
    END IF;
    SELECT q.* INTO c FROM public.tfai_settle_check(p_company, v_side, v_kind, v_given, y, v_line) q;
    v_faults := c.faults || public.tfai_booking_year(p_company, p_user, ARRAY[(c.content ->> 'day')::date], v_reason, false);
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
    IF v_line IS NULL AND NOT v_apart AND v_kind IN ('PAYMENT', 'REFUND') THEN  -- the bank shows it already: one entry, not two
      v_items := public.tfai_settle_fits(p_company, (c.content ->> 'account')::uuid, v_in, (c.figures ->> 'amount')::bigint, (c.content ->> 'day')::date);
      IF v_items <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'FITS', 'items', v_items)); END IF;
    END IF;
    IF v_kind = 'WRITE_OFF' THEN
      v_says := (c.figures ->> 'currency') || ' ' || public.tfai_sale_money((c.figures ->> 'amount')::numeric, c.figures ->> 'currency');
      IF p ->> 'seen' IS DISTINCT FROM v_says THEN PERFORM public.tfai_refuse('E-SALE-CHANGED', jsonb_build_object('next', v_says)); END IF;
    END IF;
    PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[(c.content ->> 'day')::date], v_reason, true);
    y := public.tfai_settle_write(p_company, p_user, v_side, v_kind, v_new, y, c.content, c.figures, c.entry, NULL, 'PERSON', v_line, v_no);

  ELSIF v_action = 'CHANGE' THEN
    IF y.state = 'VOID' OR y.kind = 'WRITE_OFF' THEN PERFORM public.tfai_refuse('E-SETTLE-STATE', jsonb_build_object('state', y.state, 'number', y.no)); END IF;
    IF public.tfai_int_field(p, 'version_no', 1, 1000000) IS DISTINCT FROM y.version_no THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', y.version_no)); END IF;
    PERFORM public.tfai_settle_later(p_company, y);
    v_given := public.tfai_settle_given(p, v_kind);
    IF r.line_id IS NOT NULL THEN v_given := v_given - '{day,account,amount}'::text[]; END IF;  -- the bank says these
    SELECT q.* INTO c FROM public.tfai_settle_check(p_company, v_side, v_kind, v_given, y, r.line_id) q;
    v_faults := c.faults;
    IF v_faults = '[]'::jsonb AND c.content = y.content THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_settle_json(p_company, r)); END IF;
    IF length(coalesce(v_reason, '')) < 3 THEN v_faults := v_faults || public.tfai_trade_fault('reason', 'F-497', 'Enter the reason, at least 3 characters.'); END IF;
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
    PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[y.day, (c.content ->> 'day')::date], v_reason, true);
    y := public.tfai_settle_write(p_company, p_user, v_side, v_kind, y.id, y, c.content, c.figures, c.entry, v_reason, 'PERSON', NULL, NULL);

  ELSIF v_action IN ('VOID', 'BACK') THEN
    IF y.state = 'VOID' THEN RETURN jsonb_strip_nulls(jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_settle_json(p_company, r), 'by', public.tfai_person_name(r.set_by_id), 'at', r.set_at)); END IF;
    IF p ? 'version_no' AND public.tfai_int_field(p, 'version_no', 1, 1000000) IS DISTINCT FROM y.version_no THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', y.version_no)); END IF;
    IF v_action = 'VOID' AND r.line_id IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-PROVED', jsonb_build_object('number', y.no, 'line', r.line_id)); END IF;
    IF v_action = 'BACK' AND r.line_id IS NULL THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', '{"reason": "GONE"}'); END IF;
    PERFORM public.tfai_settle_later(p_company, y);
    IF length(coalesce(v_reason, '')) < 3 THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('reason', 'F-497', 'Enter the reason, at least 3 characters.'))); END IF;
    PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[y.day], v_reason, true);
    SELECT max(x.version_no) INTO v_no FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = y.entry_no;
    IF v_action = 'VOID' THEN PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', y.entry_no, 'version_no', v_no, 'void', true, 'reason', v_reason));
    ELSE  -- the line of the bank stays in the books and waits again
      SELECT t.id AS line_id, t.posted_on AS day, t.description AS says, y.account_id AS account_id, v_in AS incoming, t.currency, t.amount_minor AS minor INTO l FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = r.line_id;
      v_value := coalesce(public.tfai_settle_value(p_company, l.line_id, l.currency, l.day, l.minor), y.figures -> 'value');
      PERFORM public.tfai_entry_write(p_company, p_user, public.tfai_bank_waits(p_company, p_user, l, v_value) || jsonb_build_object('entry_no', y.entry_no, 'version_no', v_no, 'reason', v_reason));
    END IF;
    INSERT INTO public.tfai_payment SELECT (z.r).* FROM (SELECT jsonb_populate_record(y, jsonb_build_object('version_no', y.version_no + 1, 'state', 'VOID', 'reason', v_reason, 'set_by_id', p_user, 'set_at', public.tfai_clock())) AS r) z;
    PERFORM public.tfai_settle_credit_ok(p_company, y.party_id);
    PERFORM public.tfai_audit(p_company, p_user, 'SETTLE_TAKEN_OUT', 'settlement:' || y.id, jsonb_build_object('kind', y.kind, 'no', y.no, 'action', v_action, 'entry_no', y.entry_no));

  ELSIF v_action = 'PROVE' THEN
    IF v_line IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
    IF y.state = 'VOID' OR y.kind NOT IN ('PAYMENT', 'REFUND') THEN PERFORM public.tfai_refuse('E-SETTLE-STATE', jsonb_build_object('state', y.state, 'number', y.no)); END IF;
    IF r.line_id = v_line THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'record', public.tfai_settle_json(p_company, r)); END IF;
    IF r.line_id IS NOT NULL THEN PERFORM public.tfai_refuse('E-SETTLE-PROVED', jsonb_build_object('number', y.no, 'line', r.line_id)); END IF;
    PERFORM public.tfai_settle_line_ok(p_company, v_line, v_in);
    y := public.tfai_settle_prove(p_company, p_user, y, v_line);

  ELSE  -- ASIDE: the line is neither that payment nor another one
    IF v_line IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "line"}'); END IF;
    PERFORM public.tfai_settle_line_ok(p_company, v_line, NULL);
    SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line]) x;
    IF l.entry_state = 'POSTED' THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action); END IF;
    IF l.account_id IS NULL THEN PERFORM public.tfai_chart_open(p_company, p_user); SELECT x.* INTO l FROM public.tfai_bank_lines(p_company, ARRAY[v_line]) x; END IF;
    v_value := public.tfai_settle_value(p_company, v_line, l.currency, l.day, l.minor);
    IF v_value IS NULL THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('day', 'F-496', 'There is no rate for this day. Enter one with its source.'))); END IF;
    PERFORM public.tfai_entry_write(p_company, p_user, public.tfai_bank_waits(p_company, p_user, l, v_value) || CASE WHEN l.entry_no IS NOT NULL THEN jsonb_build_object('entry_no', l.entry_no, 'version_no', l.entry_version, 'reason', 'The bank line was confirmed again.') ELSE '{}'::jsonb END);
    RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action);
  END IF;
  SELECT x.* INTO r FROM public.tfai_settle_rows(p_company, NULL, NULL, y.id) x;
  RETURN jsonb_build_object('outcome', 'RECORDED', 'action', v_action, 'record', public.tfai_settle_json(p_company, r));
END $fn$;

-- the lines that a person looks at for the payments of a side: money that came in and is no transfer, or money that went out for a cost
CREATE FUNCTION public.tfai_settle_lists(p_side text, p_incoming boolean, p_card boolean, p_class text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE p_side WHEN 'INCOME' THEN p_incoming AND NOT p_card AND p_class IN ('REVENUE_RECEIPT', 'UNRESOLVED') ELSE NOT p_incoming AND p_class IN ('OPERATING_EXPENSE', 'CAPITAL_EXPENDITURE', 'UNRESOLVED') END
$fn$;
-- The list of the payments, the bank lines that wait, one payment with its history, the form, and the page of a customer or a supplier.
CREATE FUNCTION public.tfai_settle_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_view text := coalesce(p ->> 'view', 'LIST'); v_state text := coalesce(p ->> 'state', 'ALL'); v_offset int := 0; v_q text := coalesce(lower(public.tfai_clean_line(p ->> 'q')), ''); v_id uuid := public.tfai_uuid(p ->> 'id'); v_party uuid := public.tfai_uuid(p ->> 'customer'); v_today date := public.tfai_today();
  v_right boolean; v_out jsonb; v_form jsonb; v_spec jsonb; v_lang text; v_marks jsonb; v_side text; v_who text; r record; c record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_settle_side(p); v_who := public.tfai_settle_who(v_side);
  IF v_view NOT IN ('LIST', 'LINES', 'FORM', 'CUSTOMER') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["LIST", "LINES", "FORM", "CUSTOMER"]}'); END IF;
  IF v_state NOT IN ('ALL', 'PAYMENT', 'CREDIT_USE', 'REFUND', 'WRITE_OFF', 'UNPROVED', 'VOID') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state"}'); END IF;
  IF p ? 'offset' THEN v_offset := public.tfai_int_field(p, 'offset', 0, 1000000); END IF;
  IF length(v_q) > 120 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "q", "max": 120}'); END IF;
  v_right := public.tfai_line_confirm_right(p_company, p_user);
  v_out := jsonb_build_object('view', v_view, 'side', v_side, 'today', v_today, 'may', v_right, 'own_books', public.tfai_sale_own_books(p_company));
  IF v_view = 'FORM' THEN
    v_form := public.tfai_settle_form(p_company, p); v_who := public.tfai_settle_who(v_form ->> 'side');
    RETURN v_out || v_form || jsonb_build_object('choices', jsonb_build_object(
      'customers', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) ORDER BY lower(x.name)), '[]'::jsonb) FROM (SELECT t.id, t.name FROM public.tfai_trade_now(p_company, v_who) t WHERE t.state = 'ACTIVE' OR t.id::text = v_form #>> '{values,customer}' ORDER BY lower(t.name) LIMIT 2000) x),
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names, 'currency', a.currency, 'special', a.special)) ORDER BY array_position('{BANK,CASH,CARD}'::text[], a.special), lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.special IN ('BANK', 'CARD', 'CASH') AND (a.state = 'ACTIVE' OR a.id::text = v_form #>> '{values,account}'))));
  END IF;
  IF p ? 'id' THEN
    SELECT x.* INTO r FROM public.tfai_settle_rows(p_company, NULL, NULL, coalesce(v_id, '00000000-0000-0000-0000-000000000000')) x;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    v_out := v_out || jsonb_build_object('side', r.side, 'record', public.tfai_settle_json(p_company, r), 'history', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', x.version_no, 'state', x.state, 'day', x.day, 'account', (SELECT a.name FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.id = x.account_id), 'reason', x.reason, 'by', public.tfai_person_name(x.set_by_id), 'at', x.set_at)
        || public.tfai_settle_shown(x.figures)) ORDER BY x.version_no DESC) FROM (SELECT z.* FROM public.tfai_payment z WHERE z.company_id = p_company AND z.id = r.id ORDER BY z.version_no DESC LIMIT 50) x));
    IF r.side = 'INCOME' THEN  -- the invoices among them that came as a file
      v_out := v_out || jsonb_build_object('files', (SELECT jsonb_agg(DISTINCT b.id) FROM public.tfai_bill b WHERE b.company_id = p_company AND (b.id::text = r.figures ->> 'invoice' OR r.figures -> 'shares' @> jsonb_build_array(jsonb_build_object('invoice', b.id)))));
    END IF;
    IF r.state = 'POSTED' AND r.kind IN ('PAYMENT', 'REFUND') AND r.line_id IS NULL THEN v_out := v_out || jsonb_build_object('fits', public.tfai_settle_fits(p_company, r.account_id, public.tfai_settle_in(r.side, r.kind), r.amount_minor, r.day)); END IF;
    IF r.state = 'POSTED' AND r.kind = 'PAYMENT' AND r.side = 'INCOME' THEN
      v_spec := public.tfai_settle_receipt(p_company, r);
      v_out := v_out || jsonb_build_object('output', public.tfai_settle_pdf(p_company, 'SALE_RECEIPT', 'Receipt-' || public.tfai_settle_number(r.no), v_spec), 'desk', (SELECT d.code FROM public.tfai_desk_home(p_company) d));
      IF v_right AND jsonb_array_length(coalesce(r.figures -> 'shares', '[]'::jsonb)) > 0 THEN
        v_lang := v_spec #>> '{sale,language}';
        SELECT jsonb_build_object('number', string_agg(q.number, ', ' ORDER BY q.n), 'date', public.tfai_sale_day(r.day, v_lang), 'paid', r.currency || ' ' || public.tfai_sale_money(r.amount_minor, r.currency), 'open', (r.figures ->> 'share_currency') || ' ' || public.tfai_sale_money(sum(q.left_minor), r.figures ->> 'share_currency'),
                 'total', (r.figures ->> 'share_currency') || ' ' || public.tfai_sale_money(sum(q.total_minor), r.figures ->> 'share_currency')) INTO v_marks FROM public.tfai_settle_shares(p_company, r.figures, r.day) q;
        v_out := v_out || jsonb_build_object('mail', public.tfai_sale_text(p_company, 'RECEIPT', v_lang, r.party_id, r.customer, v_marks));
      END IF;
    END IF;
    RETURN jsonb_strip_nulls(v_out);
  END IF;
  IF v_view = 'CUSTOMER' AND v_side = 'EXPENSE' THEN RETURN v_out || public.tfai_bill_party(p_company, v_party); END IF;
  IF v_view = 'CUSTOMER' THEN
    SELECT x.id, x.name, x.state, x.content INTO c FROM public.tfai_trade_now(p_company, 'CUSTOMER') x WHERE x.id = v_party;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "customer"}'); END IF;
    RETURN v_out || (WITH s AS MATERIALIZED (SELECT x.* FROM public.tfai_sale_rows(p_company, '{QUOTE,INVOICE,CREDIT_NOTE}', NULL) x WHERE x.customer_id = c.id), y AS MATERIALIZED (SELECT x.* FROM public.tfai_settle_rows(p_company, 'INCOME', c.id, NULL) x),
        b AS MATERIALIZED (SELECT x.* FROM public.tfai_bill_rows(p_company, 'INCOME', c.id, NULL) x WHERE x.state <> 'VOID'), i AS (SELECT s.currency, s.open_minor, s.end_date FROM s WHERE s.kind = 'INVOICE' AND s.number IS NOT NULL UNION ALL SELECT b.currency, b.open_minor, b.end_date FROM b WHERE b.kind = 'BILL')
      SELECT jsonb_build_object('customer', jsonb_strip_nulls(jsonb_build_object('id', c.id, 'name', c.name, 'state', c.state, 'email', c.content ->> 'email', 'phone', c.content ->> 'phone', 'contact', c.content ->> 'contact')),
        'sums', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('currency', k.code, 'open', public.tfai_sale_money(k.open, k.code), 'overdue', CASE WHEN k.late > 0 THEN public.tfai_sale_money(k.late, k.code) END, 'paid', public.tfai_sale_money(k.paid, k.code), 'credit', CASE WHEN k.credit > 0 THEN public.tfai_sale_money(k.credit, k.code) END)) ORDER BY k.code <> 'CAD', k.code), '[]'::jsonb)
                   FROM (SELECT z.code, coalesce((SELECT sum(i.open_minor) FROM i WHERE i.currency = z.code AND i.open_minor > 0), 0) AS open, coalesce((SELECT sum(i.open_minor) FROM i WHERE i.currency = z.code AND i.open_minor > 0 AND i.end_date < v_today), 0) AS late,
                                coalesce((SELECT sum(y.amount_minor) FROM y WHERE y.kind = 'PAYMENT' AND y.state = 'POSTED' AND y.currency = z.code AND y.day > v_today - 365), 0) AS paid, coalesce((SELECT q.minor FROM public.tfai_settle_credit(p_company, c.id) q WHERE q.currency = z.code), 0) AS credit
                           FROM (SELECT i.currency AS code FROM i UNION SELECT y.currency FROM y WHERE y.state = 'POSTED' UNION SELECT coalesce(c.content ->> 'currency', 'CAD')) z) k),
        'papers', (SELECT coalesce(jsonb_agg(public.tfai_sale_json(p_company, z) ORDER BY z.k), '[]'::jsonb) FROM (SELECT s.*, row_number() OVER (ORDER BY coalesce(s.doc_date, s.created_at::date) DESC, s.created_at DESC) AS k FROM s) z WHERE z.k <= 50), 'papers_all', (SELECT count(*) FROM s),
        'files', (SELECT coalesce(jsonb_agg(public.tfai_bill_json(p_company, z) ORDER BY z.k), '[]'::jsonb) FROM (SELECT b.*, row_number() OVER (ORDER BY b.doc_date DESC, b.no DESC) AS k FROM b) z WHERE z.k <= 50), 'files_all', (SELECT count(*) FROM b),
        'rows', (SELECT coalesce(jsonb_agg(public.tfai_settle_json(p_company, z) ORDER BY z.k), '[]'::jsonb) FROM (SELECT y.*, row_number() OVER (ORDER BY y.day DESC, y.no DESC) AS k FROM y WHERE y.state = 'POSTED') z WHERE z.k <= 50), 'rows_all', (SELECT count(*) FROM y WHERE y.state = 'POSTED')));
  END IF;
  IF v_view = 'LINES' THEN
    RETURN v_out || (WITH o AS MATERIALIZED (SELECT x.line_id, count(*) AS n, max(x.code) AS code, (jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', x.code, 'kind', x.kind, 'id', x.id, 'no', x.no, 'number', x.number, 'customer', x.customer, 'day', x.day)) ORDER BY x.day, x.no)) AS list FROM public.tfai_settle_offers(p_company) x WHERE x.kind IN ('INVOICE', 'BILL', 'PAYMENT', 'REFUND') GROUP BY x.line_id),
        w AS MATERIALIZED (SELECT x.*, o.n, o.code, o.list FROM public.tfai_settle_waits(p_company) x LEFT JOIN o ON o.line_id = x.line_id WHERE x.incoming = (v_side = 'INCOME') AND (o.line_id IS NOT NULL OR public.tfai_settle_lists(v_side, x.incoming, x.card, x.class))),
        h AS (SELECT w.*, row_number() OVER (ORDER BY w.list IS NULL, w.day DESC, w.line_id) AS k FROM w WHERE v_q = '' OR position(v_q IN lower(concat_ws(' ', w.says, w.account, public.tfai_sale_money(w.minor, w.currency), public.tfai_minor_decimal(w.minor, w.currency)))) > 0)
      SELECT jsonb_build_object('q', nullif(v_q, ''), 'offset', v_offset, 'count', (SELECT count(*) FROM h), 'all', (SELECT count(*) FROM w),
        'rows', coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', h.line_id, 'day', h.day, 'account', h.account, 'says', h.says, 'amount', public.tfai_sale_money(h.minor, h.currency), 'currency', h.currency, 'incoming', h.incoming, 'booked', CASE WHEN h.entry_state = 'POSTED' THEN h.entry_no END,
          'offer', CASE WHEN h.n = 1 AND h.code IS NOT NULL THEN h.list -> 0 END, 'several', CASE WHEN h.n > 1 OR h.n = 1 AND h.code IS NULL THEN jsonb_path_query_array(h.list, '$[0 to 4]') END)) ORDER BY h.k), '[]'::jsonb)) FROM h WHERE h.k > v_offset AND h.k <= v_offset + 50);
  END IF;
  RETURN v_out || (WITH a AS MATERIALIZED (SELECT x.* FROM public.tfai_settle_rows(p_company, v_side, v_party, NULL) x),
      h AS (SELECT a.* FROM a WHERE CASE v_state WHEN 'ALL' THEN a.state = 'POSTED' WHEN 'VOID' THEN a.state = 'VOID' WHEN 'UNPROVED' THEN a.state = 'POSTED' AND a.kind IN ('PAYMENT', 'REFUND') AND a.line_id IS NULL ELSE a.state = 'POSTED' AND a.kind = v_state END
              AND (v_q = '' OR position(v_q IN lower(concat_ws(' ', a.customer, a.content ->> 'note', a.line_says, a.account, public.tfai_settle_number(a.no), a.figures ->> 'number', (SELECT string_agg(s.value ->> 'number', ' ') FROM jsonb_array_elements(a.figures -> 'shares') s), public.tfai_sale_money(a.amount_minor, a.currency), public.tfai_minor_decimal(a.amount_minor, a.currency)))) > 0)),
      t AS (SELECT h.*, row_number() OVER (ORDER BY h.day DESC, h.no DESC) AS k FROM h)
    SELECT jsonb_build_object('state', v_state, 'q', nullif(v_q, ''), 'offset', v_offset, 'customer', (SELECT jsonb_build_object('id', x.id, 'name', x.name) FROM public.tfai_trade_now(p_company, v_who) x WHERE x.id = v_party), 'count', (SELECT count(*) FROM h), 'all', (SELECT count(*) FROM a),
      'states', (SELECT jsonb_strip_nulls(jsonb_build_object('PAYMENT', nullif(count(*) FILTER (WHERE a.state = 'POSTED' AND a.kind = 'PAYMENT'), 0), 'CREDIT_USE', nullif(count(*) FILTER (WHERE a.state = 'POSTED' AND a.kind = 'CREDIT_USE'), 0), 'REFUND', nullif(count(*) FILTER (WHERE a.state = 'POSTED' AND a.kind = 'REFUND'), 0),
                  'WRITE_OFF', nullif(count(*) FILTER (WHERE a.state = 'POSTED' AND a.kind = 'WRITE_OFF'), 0), 'UNPROVED', nullif(count(*) FILTER (WHERE a.state = 'POSTED' AND a.kind IN ('PAYMENT', 'REFUND') AND a.line_id IS NULL), 0), 'VOID', nullif(count(*) FILTER (WHERE a.state = 'VOID'), 0))) FROM a),
      'sums', jsonb_build_object('received', public.tfai_sale_money((SELECT coalesce(sum((a.figures ->> 'cad')::numeric), 0) FROM a WHERE a.state = 'POSTED' AND a.kind = 'PAYMENT' AND a.day > v_today - 30), 'CAD'), 'credit', public.tfai_sale_money((SELECT coalesce(sum(x.cad), 0) FROM public.tfai_settle_credit(p_company, v_party) x JOIN public.tfai_trade_record w ON w.company_id = p_company AND w.id = x.party_id AND w.kind = v_who WHERE x.minor > 0), 'CAD'),
        'unproved', (SELECT count(*) FROM a WHERE a.state = 'POSTED' AND a.kind IN ('PAYMENT', 'REFUND') AND a.line_id IS NULL), 'lines', (SELECT count(*) FROM public.tfai_settle_waits(p_company) x WHERE public.tfai_settle_lists(v_side, x.incoming, x.card, x.class))),
      'rows', coalesce(jsonb_agg(public.tfai_settle_json(p_company, t) ORDER BY t.k), '[]'::jsonb)) FROM t WHERE t.k > v_offset AND t.k <= v_offset + 50);
END $fn$;
CREATE FUNCTION public.tfai_settle_statement_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE s jsonb; v_right boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_right := public.tfai_line_confirm_right(p_company, p_user);
  s := public.tfai_settle_statement(p_company, public.tfai_uuid(p ->> 'customer'), p);
  RETURN (s - '{spec,base,says,language}'::text[]) || jsonb_strip_nulls(jsonb_build_object('today', public.tfai_today(), 'may', v_right, 'own_books', public.tfai_sale_own_books(p_company), 'output', public.tfai_settle_pdf(p_company, 'SALE_STATEMENT', s ->> 'base', s -> 'spec'), 'desk', (SELECT d.code FROM public.tfai_desk_home(p_company) d),
    'mail', CASE WHEN v_right THEN public.tfai_sale_text(p_company, 'STATEMENT', s ->> 'language', (s #>> '{customer,id}')::uuid, s #>> '{customer,name}', jsonb_build_object('date', s ->> 'says', 'open', (s ->> 'currency') || ' ' || (s ->> 'closing'))) END));
END $fn$;

CREATE FUNCTION public.tfai_tool_settle_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_settle_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_settle_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_settle_act_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_customer_statement(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_settle_statement_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- ---- what other parts of the program ask
-- the offers beside the lines of the confirmation list
CREATE FUNCTION public.tfai_settle_offered(p_company uuid, p_lines jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF NOT public.tfai_sale_own_books(p_company) THEN RETURN '{}'; END IF;
  RETURN (SELECT coalesce(jsonb_object_agg(q.line_id, CASE WHEN q.n = 1 AND q.code IS NOT NULL THEN q.one ELSE jsonb_strip_nulls(jsonb_build_object('several', q.n, 'owed', CASE WHEN q.owed THEN true END)) END), '{}'::jsonb)
            FROM (SELECT o.line_id, count(*) AS n, max(o.code) AS code, bool_and(o.kind IN ('WAGES', 'REMITTANCE', 'GST', 'DIVIDEND')) AS owed, jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', o.code, 'kind', o.kind, 'id', o.id, 'no', o.no, 'number', o.number, 'customer', o.customer, 'day', o.day))) -> 0 AS one
                    FROM public.tfai_settle_offers(p_company) o WHERE o.line_id::text IN (SELECT l.value ->> 'line_id' FROM jsonb_array_elements(p_lines) l) GROUP BY o.line_id) q);
END $fn$;
-- How far an invoice made here, a bill or an invoice that came as a file is paid, by its file, for the invoice check: the ledger knows it, so no bank line is searched for it.
CREATE FUNCTION public.tfai_settle_states(p_company uuid, p_side text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS MATERIALIZED (SELECT x.* FROM public.tfai_settle_rows(p_company, p_side, NULL, NULL) x WHERE x.state = 'POSTED' AND x.kind IN ('PAYMENT', 'CREDIT_USE')),
  t AS MATERIALIZED (SELECT s.*, (SELECT sum((z.value ->> 'cad')::numeric) FROM jsonb_array_elements(s.figures -> 'shares') z) AS all_cad FROM s),
  r AS MATERIALIZED (SELECT x.id::text AS key, x.id, x.kind, x.number, x.entry_no, x.total_minor, x.open_minor, x.written_minor, x.end_date, x.doc_date, NULL::text AS payer, 0::bigint AS value FROM public.tfai_sale_rows(p_company, '{INVOICE,CREDIT_NOTE}', NULL) x WHERE p_side = 'INCOME' AND x.number IS NOT NULL
    UNION ALL SELECT x.source_id::text, x.id, CASE x.kind WHEN 'BILL' THEN 'INVOICE' ELSE 'CREDIT_NOTE' END, x.number, x.entry_no, x.total_minor, x.open_minor, x.written_minor, coalesce(x.end_date, x.doc_date + 30), x.doc_date, x.content #>> '{payer,what}', (x.figures ->> 'value')::bigint FROM public.tfai_bill_rows(p_company, p_side, NULL, NULL) x WHERE x.state <> 'VOID'),
  q AS (SELECT z.value ->> 'invoice' AS invoice, t.line_id, t.day, t.no::bigint AS no, coalesce(t.line_says, CASE t.kind WHEN 'PAYMENT' THEN 'Payment ' ELSE 'Credit used ' END || public.tfai_settle_number(t.no)) AS says, t.account, t.account_id,
               round((z.value ->> 'cad')::numeric + CASE p_side WHEN 'EXPENSE' THEN -1 ELSE 1 END * coalesce((t.figures ->> 'exchange')::numeric, 0) * (z.value ->> 'cad')::numeric / nullif(t.all_cad, 0))::bigint AS cad FROM t CROSS JOIN LATERAL jsonb_array_elements(t.figures -> 'shares') z
        UNION ALL SELECT r.id::text, NULL, k.day, k.entry_no, CASE k.kind WHEN 'WRITE_OFF' THEN 'Written off' ELSE concat_ws(' ', 'Credit note', n.number) END, NULL, NULL, k.cad FROM r JOIN public.tfai_book_links(p_company, NULL) k ON k.target_no = r.entry_no AND k.kind IN ('CREDIT_NOTE', 'WRITE_OFF') LEFT JOIN r n ON n.entry_no = k.entry_no AND n.kind = 'CREDIT_NOTE' WHERE r.kind = 'INVOICE'
        UNION ALL SELECT r.id::text, NULL, r.doc_date, 0, 'Paid in cash', NULL, NULL, r.value FROM r WHERE r.kind = 'INVOICE' AND r.payer = 'CASH'),
  p AS MATERIALIZED (SELECT q.invoice, jsonb_agg(jsonb_strip_nulls(jsonb_build_object('line', q.line_id, 'date', q.day, 'text', q.says, 'amount', q.cad, 'cur', 'CAD', 'cad', q.cad, 'account', q.account, 'account_id', q.account_id)) ORDER BY q.day, q.no) AS rows FROM q GROUP BY 1)
  SELECT coalesce(jsonb_object_agg(r.key, jsonb_strip_nulls(jsonb_build_object('payment', CASE WHEN r.payer <> 'CASH' THEN 'OWNER_PAID' WHEN r.kind = 'CREDIT_NOTE' OR r.open_minor <= 0 THEN 'PAID' WHEN r.open_minor < r.total_minor THEN 'PARTLY_PAID' WHEN r.end_date < public.tfai_today() THEN 'OVERDUE' ELSE 'UNPAID' END,
           'paid', coalesce(p.rows, '[]'::jsonb), 'settled', CASE WHEN r.kind = 'INVOICE' AND r.open_minor < r.total_minor AND coalesce(r.payer, 'CASH') = 'CASH' THEN r.total_minor - r.open_minor END, 'status', CASE WHEN r.written_minor > 0 THEN 'WRITTEN_OFF' END))) FILTER (WHERE r.key IS NOT NULL), '{}'::jsonb)
    FROM r LEFT JOIN p ON p.invoice = r.id::text
$fn$;
-- An open bill of the ledger can still find its payment: for "Match invoices" it stands there with what is open. One that is settled stays out.
CREATE FUNCTION public.tfai_bill_matching(p_company uuid, p_side text, p_docs jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH r AS MATERIALIZED (SELECT x.source_id::text AS source, x.open_minor FROM public.tfai_bill_rows(p_company, p_side, NULL, NULL) x WHERE x.open_minor > 0 AND x.source_id IS NOT NULL)
  SELECT coalesce(jsonb_agg(CASE WHEN d.x ? 'booked' AND r.source IS NOT NULL THEN d.x - 'booked' || jsonb_build_object('bill', true, 'total', r.open_minor) ELSE d.x END ORDER BY d.n), '[]'::jsonb) FROM jsonb_array_elements(p_docs) WITH ORDINALITY d (x, n) LEFT JOIN r ON r.source = d.x ->> 'source_id'
$fn$;

-- ---- functions that were there before
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  -- the confirmation list shows the offers, and a mark with an offer takes it
  ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)', $a$  v := v || public.tfai_line_extras(p_company, v_from, v_to, v_account, v);$a$, $a$  v := v || public.tfai_line_extras(p_company, v_from, v_to, v_account, v);
  v := v || jsonb_build_object('offers', public.tfai_settle_offered(p_company, v -> 'lines'));$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$  v_id uuid;
BEGIN$a$, $a$  v_id uuid;
  v_take jsonb;
BEGIN$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$'^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}( [0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9})*$'$a$, $a$'^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}(\.[IPBTWRGD][0-9]{1,9})?( [0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}(\.[IPBTWRGD][0-9]{1,9})?)*$'$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$split_part(k, '.', 3)::int AS c$a$, $a$split_part(k, '.', 3)::int AS c, nullif(split_part(k, '.', 4), '') AS o$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$  r AS MATERIALIZED (SELECT * FROM public.tfai_line_confirm_rows(p_company, NULL, NULL, NULL, NULL) x WHERE x.statement_id = ANY (v_ids)),$a$, $a$  r AS MATERIALIZED (SELECT * FROM public.tfai_line_confirm_rows(p_company, NULL, NULL, NULL, NULL) x WHERE x.statement_id = ANY (v_ids)),
  f AS MATERIALIZED (SELECT * FROM public.tfai_settle_offers(p_company) WHERE EXISTS (SELECT 1 FROM m WHERE m.o IS NOT NULL)),$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$(r.version_no, r.class_version) = (m.v, m.c) AS same FROM m$a$, $a$(r.version_no, r.class_version) = (m.v, m.c) AND (m.o IS NULL OR EXISTS (SELECT 1 FROM f WHERE f.line_id = r.line_id AND f.code = m.o)) AS same, m.o FROM m$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$ FILTER (WHERE NOT j.same) INTO v_n, v_all, v_new, v_bad FROM j;$a$, $a$ FILTER (WHERE NOT j.same), coalesce(jsonb_object_agg(j.line_id, j.o) FILTER (WHERE j.o IS NOT NULL AND j.same), '{}'::jsonb) INTO v_n, v_all, v_new, v_bad, v_take FROM j;$a$],
  ['public.tfai_line_confirm_do(uuid,bigint,jsonb)', $a$  PERFORM public.tfai_lines_recheck(p_company, p_user, v_new);$a$, $a$  PERFORM public.tfai_lines_recheck(p_company, p_user, v_new);
  PERFORM public.tfai_bank_book(p_company, p_user, v_new, v_take, true);$a$],
  ['public.tfai_line_classify_do(uuid,bigint,jsonb)', $a$    PERFORM public.tfai_line_confirm_by_class(p_company, p_user, v_line);$a$, $a$    PERFORM public.tfai_line_confirm_by_class(p_company, p_user, v_line);
    IF NOT p ? 'later' THEN PERFORM public.tfai_bank_book(p_company, p_user, ARRAY[v_line], '{}', false); END IF;$a$],
  ['public.tfai_line_answer_do(uuid,bigint,jsonb)', $a$'Said in the list of the bank lines')));$a$, $a$'Said in the list of the bank lines'), 'later', true));$a$],
  ['public.tfai_line_answer_do(uuid,bigint,jsonb)', $a$  IF v_before > 0 THEN PERFORM public.tfai_lines_recheck(p_company, p_user, v_ids); END IF;$a$, $a$  IF v_before > 0 THEN PERFORM public.tfai_lines_recheck(p_company, p_user, v_ids); END IF;
  PERFORM public.tfai_bank_book(p_company, p_user, v_ids, '{}', false);$a$],
  -- a corrected line counts nowhere until it is confirmed again
  ['public.tfai_line_correct_do(uuid,bigint,jsonb)', $a$  PERFORM public.tfai_lines_recheck(p_company, p_user, v_ids);$a$, $a$  PERFORM public.tfai_lines_recheck(p_company, p_user, v_ids);
  PERFORM public.tfai_bank_unbook(p_company, p_user, v_ids);$a$],
  ['public.tfai_invoice_press_confirm_do(uuid,bigint,jsonb)', $a$  PERFORM public.tfai_audit(p_company, p_user, 'PRESS_CONFIRMED', 'invoice_press:' || v_press, v_counts || jsonb_build_object('rows', jsonb_array_length(v_kept)));$a$, $a$  PERFORM public.tfai_audit(p_company, p_user, 'PRESS_CONFIRMED', 'invoice_press:' || v_press, v_counts || jsonb_build_object('rows', jsonb_array_length(v_kept)));
  PERFORM public.tfai_bank_book(p_company, p_user, coalesce(v_did, '{}'), '{}', false);$a$],
  -- after the calendars: the lock of the ledger is the last one (docs/design/TFAI_Lock_Order.json)
  ['public.tfai_calendar_step(jsonb,text,jsonb)', $a$    UPDATE public.tfai_todo_state SET daily_at = v_now WHERE id = 1;$a$, $a$    PERFORM public.tfai_bank_due();
    UPDATE public.tfai_todo_state SET daily_at = v_now WHERE id = 1;$a$],
  -- a line that a person named for a bill is free until the payment of that bill is in the ledger
  ['public.tfai_line_used(uuid,uuid)', $a$WHEN EXISTS (SELECT 1 FROM public.tfai_supplier_doc_class d WHERE d.company_id = p_company AND d.line_id = p_line
                              AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_doc_class n WHERE n.company_id = d.company_id AND n.document_id = d.document_id AND n.version_no > d.version_no)) THEN$a$, $a$WHEN public.tfai_bill_holds(p_company, p_line) THEN$a$],
  -- a line that is the payment of an invoice made here belongs to no other paper
  ['public.tfai_invoice_lines(uuid,text,date,date)', $a$AND public.tfai_line_counts(p_company, l.id)$a$, $a$AND public.tfai_line_counts(p_company, l.id) AND l.id NOT IN (SELECT public.tfai_settle_lines(p_company))$a$],
  ['public.tfai_press_lines(uuid,text,date,date)', $a$   WHERE (l.ok OR l.fine)$a$, $a$   WHERE (l.ok OR l.fine) AND l.id NOT IN (SELECT public.tfai_settle_lines(p_company)) AND l.id NOT IN (SELECT public.tfai_booking_moves(p_company)) AND l.id NOT IN (SELECT o.line_id FROM public.tfai_settle_offers(p_company) o WHERE o.kind <> 'TRANSFER' AND coalesce(o.code, '') !~ '^B')$a$],
  ['public.tfai_invoice_match_all(text,jsonb,jsonb,jsonb)', $a$WITH ORDINALITY d (x, n)) q$a$, $a$WITH ORDINALITY d (x, n) WHERE NOT d.x ?| '{made,booked}') q$a$],
  -- a bill of the ledger that is still open looks for its payment; nothing is settled by a line alone
  ['public.tfai_press_side(uuid,text,tfai_fiscal_period)', $a$  IF p_side = 'EXPENSE' THEN  -- rent and entered costs$a$, $a$  v_docs := public.tfai_bill_matching(p_company, p_side, v_docs); v_taken := public.tfai_bill_matching(p_company, p_side, v_taken);
  IF p_side = 'EXPENSE' THEN  -- rent and entered costs$a$],
  ['public.tfai_press_side(uuid,text,tfai_fiscal_period)', $a$ INTO v_held FROM jsonb_each(v_held) e WHERE (e.value ->> 'sure')::boolean;$a$, $a$ INTO v_held FROM jsonb_each(v_held) e WHERE (e.value ->> 'sure')::boolean AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_taken) t WHERE t ->> 'id' = e.key AND t ? 'bill');$a$],
  ['public.tfai_invoice_compute(uuid,text,tfai_fiscal_period,jsonb)', $a$  pm jsonb;$a$, $a$  pm jsonb;
  v_made jsonb;$a$],
  ['public.tfai_invoice_compute(uuid,text,tfai_fiscal_period,jsonb)', $a$'pay_how', p -> 'how', 'settled', p -> 'settled');$a$, $a$'pay_how', p -> 'how', 'settled', p -> 'settled');
    IF d ?| '{made,booked}' THEN  -- the ledger here knows how far it is paid
      v_made := coalesce(v_made, public.tfai_settle_states(p_company, p_side));
      IF v_made ? (d ->> 'source_id') THEN
        d := (d - '{pay_how,settled}'::text[] - CASE WHEN d ->> 'status' = 'WRITTEN_OFF' THEN 'status' ELSE '' END) || (v_made -> (d ->> 'source_id')); v_pay := d ->> 'payment';
      END IF;
    END IF;$a$],
  -- the GST/HST part of a write-off on line 107, and of what is paid after all on line 104
  ['public.tfai_gst_compute(uuid,date,date,text)', $a$  l101 bigint := 0;$a$, $a$  l101 bigint := 0;
  v_bad jsonb;$a$],
  ['public.tfai_gst_compute(uuid,date,date,text)', $a$         coalesce(sum(e.amount_minor) FILTER (WHERE e.kind = 'INSTALMENT'), 0) INTO l104, l107, l110 FROM public.tfai_gst_events(p_company) e WHERE e.to_date = p_to;$a$, $a$         coalesce(sum(e.amount_minor) FILTER (WHERE e.kind = 'INSTALMENT'), 0) INTO l104, l107, l110 FROM public.tfai_gst_events(p_company) e WHERE e.to_date = p_to;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'no', q.no, 'what', q.what, 'number', q.number, 'day', q.day, 'tax', q.cad, 'entry_no', q.entry_no) ORDER BY q.day, q.no), '[]'::jsonb), l104 + coalesce(sum(q.cad) FILTER (WHERE q.what = 'BACK'), 0), l107 + coalesce(sum(q.cad) FILTER (WHERE q.what = 'OFF' AND v_method = 'REGULAR'), 0)
    INTO v_bad, l104, l107 FROM public.tfai_settle_gst(p_company, p_from, p_to) q;$a$],
  ['public.tfai_gst_compute(uuid,date,date,text)', $a$    'sales', v_sales, 'credits', v_credits)$a$, $a$    'sales', v_sales, 'credits', v_credits)
    || CASE WHEN v_bad <> '[]'::jsonb THEN jsonb_build_object('bad_debts', v_bad) ELSE '{}'::jsonb END$a$],
  ['public.tfai_gst_checks(uuid,date,date,jsonb)', $a$d ->> 'status' = 'WRITTEN_OFF' AND p_result ->> 'method' = 'REGULAR') q;$a$, $a$d ->> 'status' = 'WRITTEN_OFF' AND p_result ->> 'method' = 'REGULAR' AND NOT d ?| '{made,booked}') q;$a$],
  ['public.tfai_gst_checks(uuid,date,date,jsonb)', $a$  WITH gl AS (SELECT * FROM public.tfai_invoice_gl(p_company, p_from, p_to)),$a$, $a$  WITH bad AS MATERIALIZED (SELECT DISTINCT e.entry_date, e.description FROM public.tfai_settle_now(p_company) s JOIN LATERAL (SELECT y.entry_date, y.description FROM public.tfai_entry y WHERE y.company_id = p_company AND y.entry_no = s.entry_no ORDER BY y.version_no DESC LIMIT 1) e ON true WHERE s.state = 'POSTED' AND s.figures ? 'hst' AND e.entry_date BETWEEN p_from AND p_to),
  gl AS (SELECT g.* FROM public.tfai_invoice_gl(p_company, p_from, p_to) g WHERE NOT EXISTS (SELECT 1 FROM bad b WHERE b.entry_date = g.entry_date AND right(g.description, length(b.description)) = b.description)),$a$],
  ['public.tfai_output_kinds()', $a$    ('SALE_QUOTE', '', 'Quote', '50-Corp-Reports/YYYY/Quotes', '{PDF}', 'EVENT', '')$a$, $a$    ('SALE_QUOTE', '', 'Quote', '50-Corp-Reports/YYYY/Quotes', '{PDF}', 'EVENT', ''),
    ('SALE_RECEIPT', '', 'Receipt', '50-Corp-Reports/YYYY/Receipts', '{PDF}', 'EVENT', ''),
    ('SALE_STATEMENT', '', 'Statement of account', '50-Corp-Reports/YYYY/Statements', '{PDF}', 'EVENT', '')$a$],
  ['public.tfai_call_entry_app(jsonb,text,text)', $a$'sale_list', 'sale_count', 'sale_set', 'sale_do'$a$, $a$'sale_list', 'sale_count', 'sale_set', 'sale_do', 'settle_list', 'settle_do', 'customer_statement'$a$],
  ['public.tfai_log_rule(text,jsonb)', $a$      ('PRESS_CONFIRMED', 'EVENT', true,$a$, $a$      ('SETTLED', 'EVENT', false, CASE d ->> 'kind' WHEN 'PAYMENT' THEN 'Payment ' WHEN 'CREDIT_USE' THEN 'Use of credit ' WHEN 'REFUND' THEN 'Refund ' ELSE 'Write-off ' END || coalesce(d ->> 'no', '') || CASE WHEN d ->> 'version_no' = '1' THEN ' recorded' ELSE ' changed' END || CASE WHEN d ->> 'origin' = 'BANK' THEN ' from the bank line.' ELSE '.' END),
      ('SETTLE_PROVED', 'EVENT', false, 'The bank line of payment ' || coalesce(d ->> 'no', '') || ' was found.'),
      ('SETTLE_TAKEN_OUT', 'EVENT', false, CASE d ->> 'kind' WHEN 'PAYMENT' THEN 'Payment ' WHEN 'CREDIT_USE' THEN 'Use of credit ' WHEN 'REFUND' THEN 'Refund ' ELSE 'Write-off ' END || coalesce(d ->> 'no', '') || ' taken out.'),
      ('BANK_LINES_BOOKED', 'EVENT', false, coalesce(d ->> 'lines', '0') || ' bank lines entered in the ledger.'),
      ('PRESS_CONFIRMED', 'EVENT', true,$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(settle_|bill_|tool_settle_|tool_customer_statement|bank_(lines|says|waits|book|unbook|due)$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_settle_|tool_customer_statement|settle_(list|act|statement)_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('settle_list', 'tfai_tool_settle_list', true, 'DENY_SETTLE_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{side,kind,id,view,state,q,offset,customer,line,invoice,credit_note,values}', '{"offset": {"type": "integer"}, "values": {"type": "object"}}', 'READ', 'ANY',
   'What customers settled (side INCOME) and what the company settled with its suppliers (side EXPENSE): money received or given, credit used, refunds and write-offs, with the invoices they belong to and whether the bank shows them. view LIST (state, q, customer), LINES (bank lines that wait for a decision), FORM (counts what a person would record and stores nothing; kind as in the list), CUSTOMER (one customer or supplier: open, overdue, settled, credit, all papers). With id: one of them with its history and its receipt.'),
  ('settle_do', 'tfai_tool_settle_do', true, 'DENY_SETTLE_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,side,kind,id,version_no,new_id,values,line,reason,separate,seen,customer,view,currency,from,to}', '{"version_no": {"type": "integer"}, "values": {"type": "object"}}', 'WRITE', 'ANY',
   'Only for a person in the web app: record what a customer settled, or with side EXPENSE what the company settled with a supplier, change it or take it out with a reason, join it with its line of the bank statement, write an invoice off, and make the PDF of a receipt or a statement of account.'),
  ('customer_statement', 'tfai_tool_customer_statement', true, 'DENY_CUSTOMER_STATEMENT', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{customer,view,currency,from,to}', '{}', 'READ', 'ANY',
   'The statement of account of one customer. view OPEN: all open invoices with their age and the credit; view PERIOD: every movement from one day to another with the opening and the closing balance.');
