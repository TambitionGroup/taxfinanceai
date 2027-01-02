-- Step 7, blocks 7.3 and 7.4 (TFAI-DEC-NEXT-007, R-258 to R-265): what customers pay, their credit, refunds, write-offs, what suppliers are paid, and the bank lines that prove them.
-- Both sides are one calculation. It is written for customers; for suppliers (side EXPENSE) the entry has the same lines with debit and credit exchanged, and the names "customer" and "invoice" in a form mean the supplier and the bill.
-- A payment and its entry are one step under the lock of the ledger. The shares of the invoices stand in the links of the entry; open amounts are counted from there.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_settle_now(p_company uuid) RETURNS SETOF public.tfai_payment LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (x.id) x.* FROM public.tfai_payment x WHERE x.company_id = p_company ORDER BY x.id, x.version_no DESC
$fn$;
CREATE FUNCTION public.tfai_settle_in(p_side text, p_kind text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT (p_kind = 'PAYMENT') = (p_side = 'INCOME') $fn$;  -- money comes in
CREATE FUNCTION public.tfai_settle_who(p_side text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT CASE p_side WHEN 'EXPENSE' THEN 'SUPPLIER' ELSE 'CUSTOMER' END $fn$;
-- the name as an entry may carry it: one that holds a number of a person stays out of the ledger
CREATE FUNCTION public.tfai_settle_name(p_side text, p_name text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN coalesce(p_name, '') = '' OR public.tfai_text_has_sin(p_name) THEN CASE p_side WHEN 'EXPENSE' THEN 'Supplier' ELSE 'Customer' END ELSE left(public.tfai_note_mask(p_name), 200) END
$fn$;
CREATE FUNCTION public.tfai_bill_now(p_company uuid) RETURNS SETOF public.tfai_bill LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (x.id) x.* FROM public.tfai_bill x WHERE x.company_id = p_company ORDER BY x.id, x.version_no DESC
$fn$;
CREATE FUNCTION public.tfai_bill_number(p_no int, p_number text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT coalesce(nullif(p_number, ''), 'B-' || CASE WHEN p_no < 10000 THEN lpad(p_no::text, 4, '0') ELSE p_no::text END) $fn$;
-- The bills and the invoices that came as files, with what was settled on each, as tfai_sale_rows gives it for the invoices made here. One that a person or the cash box paid is not open.
CREATE FUNCTION public.tfai_bill_rows(p_company uuid, p_side text, p_party uuid, p_id uuid) RETURNS TABLE (id uuid, side text, kind text, no int, number text, customer_id uuid, customer text, doc_date date, end_date date, currency text, total_minor bigint, entry_no bigint, version_no int, source_id uuid, origin text, content jsonb, figures jsonb, reason text,
    set_by_id bigint, set_at timestamptz, paid_minor bigint, credited_minor bigint, written_minor bigint, open_minor bigint, paid_on date, state text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH b AS MATERIALIZED (SELECT x.* FROM public.tfai_bill_now(p_company) x WHERE (p_side IS NULL OR x.side = p_side) AND (p_party IS NULL OR x.party_id = p_party) AND (p_id IS NULL OR x.id = p_id)),
  k AS MATERIALIZED (SELECT x.target_no, sum(x.minor) AS closed, coalesce(sum(x.minor) FILTER (WHERE x.kind = 'PAYMENT'), 0) AS paid, coalesce(sum(x.minor) FILTER (WHERE x.kind = 'CREDIT_NOTE'), 0) AS credited, coalesce(sum(x.minor) FILTER (WHERE x.kind = 'WRITE_OFF'), 0) AS written,
      max(x.day) FILTER (WHERE x.kind = 'PAYMENT') AS paid_on, max(x.entry_no) FILTER (WHERE x.kind = 'WRITE_OFF') AS off_no FROM public.tfai_book_links(p_company, NULL) x GROUP BY 1),
  q AS (SELECT b.*, coalesce(k.paid, 0) + coalesce(w.closed, 0) AS paid, coalesce(k.credited, 0) AS credited, coalesce(k.written, 0) - coalesce(w.closed, 0) AS written, greatest(k.paid_on, w.paid_on) AS last_on,
               CASE WHEN b.state = 'VOID' OR b.kind = 'CREDIT' OR b.content ? 'payer' THEN 0 ELSE b.total_minor - coalesce(k.closed, 0) END AS open
          FROM b LEFT JOIN k ON k.target_no = b.entry_no LEFT JOIN k w ON w.target_no = k.off_no)
  SELECT q.id, q.side, q.kind, q.no, public.tfai_bill_number(q.no, q.number), q.party_id, n.name, q.day, q.due, q.currency, q.total_minor, q.entry_no, q.version_no, q.source_id, q.origin, q.content, q.figures, q.reason, q.set_by_id::bigint, q.set_at, q.paid::bigint, q.credited::bigint, q.written::bigint, q.open::bigint,
         CASE WHEN q.open <= 0 THEN CASE WHEN q.content ? 'payer' THEN q.day ELSE q.last_on END END,
         CASE WHEN q.state = 'VOID' THEN 'VOID' WHEN q.kind = 'CREDIT' THEN 'CREDIT' WHEN q.content ? 'payer' THEN 'PAID' WHEN q.credited >= q.total_minor THEN 'CREDITED' WHEN q.open <= 0 THEN CASE WHEN q.written > 0 THEN 'WRITTEN_OFF' ELSE 'PAID' END
              WHEN q.due < public.tfai_today() THEN 'OVERDUE' WHEN q.paid > 0 THEN 'PARTLY_PAID' ELSE 'OPEN' END
    FROM q LEFT JOIN public.tfai_trade_now(p_company, NULL) n ON n.id = q.party_id
$fn$;
-- What was paid ahead or stands as a credit, movement by movement: the lines on the accounts for it, of the payments and credit notes of this customer or supplier. Above zero the credit grows.
CREATE FUNCTION public.tfai_settle_moves(p_company uuid, p_party uuid) RETURNS TABLE (party_id uuid, day date, entry_no bigint, currency text, minor bigint, cad bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH n AS MATERIALIZED (SELECT s.entry_no, s.party_id FROM public.tfai_settle_now(p_company) s WHERE s.state = 'POSTED' AND (p_party IS NULL OR s.party_id = p_party)
    UNION SELECT b.entry_no, b.party_id FROM public.tfai_bill_now(p_company) b WHERE b.state = 'POSTED' AND b.kind = 'CREDIT' AND (p_party IS NULL OR b.party_id = p_party)
    UNION SELECT (e.data ->> 'entry_no')::bigint, v.customer_id FROM public.tfai_sale_document d JOIN public.tfai_sale_event e ON e.company_id = d.company_id AND e.document_id = d.id AND e.event = 'ISSUED'
        CROSS JOIN LATERAL (SELECT z.customer_id FROM public.tfai_sale_version z WHERE z.company_id = d.company_id AND z.document_id = d.id ORDER BY z.version_no DESC LIMIT 1) v
       WHERE d.company_id = p_company AND d.kind = 'CREDIT_NOTE' AND (p_party IS NULL OR v.customer_id = p_party)),
  a AS MATERIALIZED (SELECT x AS id, 1 AS s FROM public.tfai_book_deposits(p_company) x UNION ALL SELECT x, -1 FROM public.tfai_book_ahead(p_company) x)
  SELECT n.party_id, e.entry_date, e.entry_no, coalesce(l.currency, 'CAD'), a.s * CASE WHEN l.credit_minor > 0 THEN coalesce(l.foreign_minor, l.credit_minor) ELSE -coalesce(l.foreign_minor, l.debit_minor) END, a.s * (l.credit_minor - l.debit_minor)
    FROM n JOIN public.tfai_entry e ON e.company_id = p_company AND e.entry_no = n.entry_no AND e.state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM public.tfai_entry x WHERE x.company_id = e.company_id AND x.entry_no = e.entry_no AND x.version_no > e.version_no)
    JOIN public.tfai_entry_line l ON l.company_id = e.company_id AND l.entry_id = e.id JOIN a ON a.id = l.account_id
$fn$;
CREATE FUNCTION public.tfai_settle_credit(p_company uuid, p_party uuid) RETURNS TABLE (party_id uuid, currency text, minor bigint, cad bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT m.party_id, m.currency, sum(m.minor)::bigint, sum(m.cad)::bigint FROM public.tfai_settle_moves(p_company, p_party) m GROUP BY 1, 2 HAVING sum(m.minor) <> 0
$fn$;
-- What can be taken from the credit on a day, so that it is not below zero on that day or on any later one; beside it all of the credit and its value in the ledger
CREATE FUNCTION public.tfai_settle_free(p_company uuid, p_party uuid, p_currency text, p_day date, p_except bigint) RETURNS TABLE (minor bigint, total bigint, cad bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH m AS MATERIALIZED (SELECT x.day, sum(x.minor) AS minor, sum(x.cad) AS cad FROM public.tfai_settle_moves(p_company, p_party) x WHERE x.currency = p_currency AND x.entry_no IS DISTINCT FROM p_except GROUP BY x.day),
  r AS (SELECT m.day, sum(m.minor) OVER (ORDER BY m.day) AS balance FROM m)
  SELECT greatest(0, least((SELECT coalesce(sum(m.minor), 0) FROM m WHERE m.day <= p_day), (SELECT min(r.balance) FROM r WHERE r.day > p_day)))::bigint, (SELECT coalesce(sum(m.minor), 0) FROM m)::bigint, (SELECT coalesce(sum(m.cad), 0) FROM m)::bigint
$fn$;
-- After every write: a credit that was used cannot be taken away again.
CREATE FUNCTION public.tfai_settle_credit_ok(p_company uuid, p_party uuid) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record;
BEGIN
  SELECT q.* INTO r FROM (SELECT z.day, z.currency, sum(z.minor) OVER (PARTITION BY z.currency ORDER BY z.day) AS balance FROM (SELECT m.day, m.currency, sum(m.minor) AS minor FROM public.tfai_settle_moves(p_company, p_party) m GROUP BY 1, 2) z) q WHERE q.balance < 0 ORDER BY q.day LIMIT 1;
  IF FOUND THEN PERFORM public.tfai_refuse('E-SETTLE-CREDIT', jsonb_build_object('day', r.day, 'left', r.currency || ' ' || public.tfai_sale_money(-r.balance, r.currency))); END IF;
END $fn$;

-- The invoices or bills a payment can go to, with what is open in their own currency and in the ledger. An invoice that was written off is open again for what comes in after all; its target is then the write-off.
-- p_except is the entry that is being changed: its own shares count as open. paper: it came as a file, or it is a bill; money can be older than such a paper.
CREATE FUNCTION public.tfai_settle_open(p_company uuid, p_side text, p_party uuid, p_except bigint) RETURNS TABLE (id uuid, no int, number text, customer_id uuid, customer text, doc_date date, end_date date, currency text, total_minor bigint, entry_no bigint, figures jsonb, left_minor bigint, left_cad bigint, target_no bigint, back boolean, paper boolean)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH r AS MATERIALIZED (
    SELECT x.id, x.no, x.number, x.customer_id, x.customer, x.doc_date, x.end_date, x.currency, x.total_minor, x.entry_no, x.figures, x.written_minor, x.open_minor, false AS paper FROM public.tfai_sale_rows(p_company, '{INVOICE}', NULL) x WHERE p_side = 'INCOME' AND x.number IS NOT NULL AND (p_party IS NULL OR x.customer_id = p_party)
    UNION ALL SELECT x.id, x.no, x.number, x.customer_id, x.customer, x.doc_date, x.end_date, x.currency, x.total_minor, x.entry_no, x.figures, x.written_minor, x.open_minor, true FROM public.tfai_bill_rows(p_company, p_side, p_party, NULL) x WHERE x.kind = 'BILL' AND x.state <> 'VOID' AND NOT x.content ? 'payer'),
  k AS MATERIALIZED (SELECT x.* FROM public.tfai_book_links(p_company, NULL) x WHERE x.kind = 'WRITE_OFF' OR x.entry_no = p_except),
  w AS (SELECT r.*, o.entry_no AS off_no FROM r LEFT JOIN LATERAL (SELECT k.entry_no FROM k WHERE k.kind = 'WRITE_OFF' AND k.target_no = r.entry_no LIMIT 1) o ON true),
  t AS (SELECT w.*, coalesce(w.off_no, w.entry_no) AS target, coalesce(own.minor, 0) AS own, coalesce(own.cad, 0) AS own_cad FROM w LEFT JOIN LATERAL (SELECT sum(k.minor) AS minor, sum(k.cad) AS cad FROM k WHERE k.entry_no = p_except AND k.target_no = coalesce(w.off_no, w.entry_no)) own ON true
         WHERE w.open_minor > 0 OR w.off_no IS NOT NULL OR own.minor > 0)
  SELECT t.id, t.no, t.number, t.customer_id, t.customer, t.doc_date, t.end_date, t.currency, t.total_minor, t.entry_no, t.figures, (CASE WHEN t.off_no IS NULL THEN t.open_minor ELSE t.written_minor END + t.own)::bigint,
         (greatest(0, coalesce(public.tfai_entry_open(p_company, t.target, '9999-12-31'), 0)) + t.own_cad)::bigint, t.target, t.off_no IS NOT NULL, t.paper
    FROM t WHERE CASE WHEN t.off_no IS NULL THEN t.open_minor ELSE t.written_minor END + t.own > 0
$fn$;
-- the rate of an invoice as its lines of the ledger carry it; an empty object for a Canadian one
CREATE FUNCTION public.tfai_settle_own_rate(f jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN f ? 'cad' THEN jsonb_build_object('currency', f ->> 'currency', 'rate', f #>> '{cad,rate}', 'rate_source', CASE f #>> '{cad,from}' WHEN 'OWN' THEN 'OWN' ELSE 'BANK_OF_CANADA' END) ELSE '{}'::jsonb END
$fn$;
-- The value of money in Canadian cents: for a bank line as the statement or the evidence says it, otherwise at the rate of the day. NULL when there is no rate yet.
CREATE FUNCTION public.tfai_settle_value(p_company uuid, p_line uuid, p_currency text, p_day date, p_minor bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE x jsonb; v_cad bigint; v_rate text; v_from text;
BEGIN
  IF p_currency = 'CAD' THEN RETURN jsonb_build_object('cad', p_minor, 'rate', '{}'::jsonb); END IF;
  IF p_line IS NOT NULL THEN
    x := public.tfai_recon_fx(p_company, p_line, 'CAD', '[]');
    v_cad := (x ->> 'value_minor')::bigint; v_rate := x ->> 'rate'; v_from := CASE WHEN v_rate IS NULL THEN 'STATEMENT' WHEN x ->> 'from' = 'OWN' THEN 'OWN' ELSE 'BANK_OF_CANADA' END;
    IF v_rate IS NULL AND v_cad > 0 THEN SELECT round(v_cad / 100.0 / (p_minor / 10::numeric ^ c.exponent), 8)::text INTO v_rate FROM public.tfai_currency c WHERE c.code = p_currency; END IF;
  ELSE
    x := public.tfai_invoice_rate(p_company, p_currency, p_day);
    v_rate := x ->> 'rate'; v_from := CASE x ->> 'from' WHEN 'OWN' THEN 'OWN' ELSE 'BANK_OF_CANADA' END;
    IF v_rate IS NOT NULL THEN v_cad := public.tfai_fx_value(p_minor, v_rate, p_currency, 'CAD'); END IF;
  END IF;
  IF v_cad IS NULL OR v_cad < 1 OR coalesce(v_rate::numeric, 0) <= 0 THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('cad', v_cad, 'rate', jsonb_build_object('currency', p_currency, 'rate', v_rate, 'rate_source', v_from));
END $fn$;
-- one line of the entry as a list of one, or an empty list when there is nothing to book
CREATE FUNCTION public.tfai_settle_line(p_account text, p_side text, p_cad numeric, p_minor numeric, p_rate jsonb, p_more jsonb) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN coalesce(p_cad, 0) <= 0 THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('account', p_account, p_side, p_cad::bigint)
    || CASE WHEN p_rate ? 'currency' AND p_minor > 0 THEN p_rate || jsonb_build_object('foreign_minor', p_minor::bigint) ELSE '{}'::jsonb END || coalesce(p_more, '{}'::jsonb))) END
$fn$;
-- the day on which a change of the GST/HST counts: that day, or the first one after the returns that were filed
CREATE FUNCTION public.tfai_settle_gst_day(p_company uuid, p_day date) RETURNS date LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_end date;
BEGIN
  LOOP
    SELECT max(f.to_date) INTO v_end FROM public.tfai_gst_filed(p_company) f WHERE p_day BETWEEN f.from_date AND f.to_date;
    IF v_end IS NULL THEN RETURN p_day; END IF;
    p_day := v_end + 1;
  END LOOP;
END $fn$;
-- the GST/HST that write-offs take back (OFF) and that later payments of such invoices bring again (BACK), by the day on which it counts
CREATE FUNCTION public.tfai_settle_gst(p_company uuid, p_from date, p_to date) RETURNS TABLE (id uuid, no int, what text, number text, day date, cad bigint, entry_no bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT s.id, s.no, CASE s.kind WHEN 'WRITE_OFF' THEN 'OFF' ELSE 'BACK' END, CASE s.kind WHEN 'WRITE_OFF' THEN s.figures ->> 'number' ELSE (SELECT string_agg(z.value ->> 'number', ', ' ORDER BY z.value ->> 'number') FROM jsonb_array_elements(s.figures -> 'shares') z WHERE z.value ? 'hst') END,
         (s.figures ->> 'hst_day')::date, (s.figures ->> 'hst')::bigint, s.entry_no
    FROM public.tfai_settle_now(p_company) s WHERE s.state = 'POSTED' AND s.kind IN ('WRITE_OFF', 'PAYMENT') AND (s.figures ->> 'hst')::bigint > 0 AND (s.figures ->> 'hst_day')::date BETWEEN p_from AND p_to
$fn$;

CREATE FUNCTION public.tfai_settle_fields() RETURNS TABLE (n int, field text, kinds text[], spec text, rule text, says text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES (1, 'customer', '{PAYMENT,CREDIT_USE,REFUND}'::text[], 'CUSTOMER', 'F-479', 'Choose a customer.'), (2, 'invoice', '{WRITE_OFF}', 'LINE:40', 'F-499', 'Choose the invoice.'), (3, 'credit_note', '{REFUND}', 'LINE:40', 'F-497', NULL),
    (4, 'day', '{PAYMENT,CREDIT_USE,REFUND,WRITE_OFF}', 'DATE', 'F-496', 'Enter the day.'), (5, 'account', '{PAYMENT,REFUND}', 'LINE:40', 'F-498', 'Choose the account of the money.'), (6, 'amount', '{PAYMENT,REFUND}', 'AMOUNT', 'F-497', 'Enter an amount above 0.00.'),
    (7, 'currency', '{CREDIT_USE,REFUND}', 'CUR', 'F-497', NULL), (8, 'credit', '{REFUND}', 'AMOUNT', 'F-497', NULL), (9, 'method', '{PAYMENT,REFUND}', 'CHOICE:ETRANSFER,TRANSFER,CHEQUE,CASH,CARD,OTHER', 'F-498', NULL), (10, 'shares', '{PAYMENT,CREDIT_USE}', 'SHARES', 'F-497', NULL),
    (11, 'difference', '{PAYMENT}', 'CHOICE:FEE,OPEN', 'F-497', NULL), (12, 'deposit', '{PAYMENT}', 'YESNO', 'F-497', NULL), (13, 'note', '{PAYMENT,CREDIT_USE,REFUND}', 'NOTE:400', 'F-498', NULL), (14, 'reported', '{WRITE_OFF}', 'YESNO', 'F-499', NULL),
    (15, 'arms_length', '{WRITE_OFF}', 'YESNO', 'F-499', NULL), (16, 'uncollectable', '{WRITE_OFF}', 'YESNO', 'F-499', NULL), (17, 'why', '{WRITE_OFF}', 'NOTE:400', 'F-499', 'Enter the reason, at least 3 characters.')
$fn$;

-- The whole check of a payment, a use of credit, a refund or a write-off: values, figures, every fault, and the lines and links of the entry. It stores nothing. p_old is the version that is changed, p_line the bank line that proves it.
CREATE FUNCTION public.tfai_settle_check(p_company uuid, p_side text, p_kind text, p_given jsonb, p_old public.tfai_payment, p_line uuid, OUT content jsonb, OUT figures jsonb, OUT faults jsonb, OUT entry jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f record; z record; g record; c record; v jsonb; x jsonb; v_inv jsonb := '{}'; v_shares jsonb := '[]'; v_done jsonb := '[]'; v_lines jsonb := '[]'; v_links jsonb := '[]'; v_rate jsonb := '{}'; v_own jsonb; v_old public.tfai_payment; t text;
  v_today date := public.tfai_today(); v_day date; v_party uuid; v_note uuid; v_name text; v_cur text; v_icur text; v_dec int := 2; v_idec int := 2; v_minor bigint; v_cad bigint; v_sum bigint := 0; v_sum_cad bigint := 0; v_fee bigint := 0; v_fee_cad bigint := 0;
  v_rest bigint := 0; v_rest_cad bigint := 0; v_over bigint; v_amount numeric; v_share bigint; v_share_cad bigint; v_hst bigint; v_hst_all bigint := 0; v_differs bigint; v_credit bigint; v_carry bigint; v_more jsonb; v_tax numeric; v_total numeric; v_count int; v_out boolean := p_side = 'EXPENSE';
BEGIN
  faults := '[]'; content := '{}'; figures := '{}'; entry := '{}';
  FOR f IN SELECT q.* FROM public.tfai_settle_fields() q WHERE p_kind = ANY (q.kinds) AND q.spec <> 'SHARES' ORDER BY q.n LOOP
    IF p_given ? f.field THEN SELECT q.v, q.faults INTO v, x FROM public.tfai_sale_value(p_company, f.field, f.spec, f.rule, p_given -> f.field) q; faults := faults || x;
    ELSE v := p_old.content -> f.field; x := '[]'; END IF;
    IF v IS NOT NULL THEN content := content || jsonb_build_object(f.field, v);
    ELSIF f.says IS NOT NULL AND x = '[]'::jsonb THEN faults := faults || public.tfai_trade_fault(f.field, f.rule, f.says); END IF;
  END LOOP;
  IF v_out THEN faults := replace(faults::text, 'Choose a customer.', 'Choose a supplier.')::jsonb; END IF;
  IF length(content ->> 'why') < 3 THEN faults := faults || public.tfai_trade_fault('why', 'F-499', 'Enter the reason, at least 3 characters.'); END IF;
  v_day := (content ->> 'day')::date;
  IF v_day > v_today THEN faults := faults || public.tfai_trade_fault('day', 'F-496', CASE p_kind WHEN 'WRITE_OFF' THEN 'A write-off cannot be in the future.' ELSE 'A payment cannot be in the future.' END);
  ELSIF v_day IS NOT NULL THEN
    t := public.tfai_sale_day_fault(p_company, v_day, v_today);
    IF t IS NOT NULL THEN faults := faults || public.tfai_trade_fault('day', 'F-496', t); END IF;
  END IF;
  IF p_kind <> 'WRITE_OFF' AND content ? 'customer' THEN
    v_party := (content ->> 'customer')::uuid;
    SELECT q.name INTO v_name FROM public.tfai_trade_now(p_company, public.tfai_settle_who(p_side)) q WHERE q.id = v_party;
    IF v_name IS NULL THEN faults := faults || public.tfai_trade_fault('customer', 'F-479', CASE WHEN v_out THEN 'Choose a supplier.' ELSE 'Choose a customer.' END); v_party := NULL; END IF;
    v_name := public.tfai_settle_name(p_side, v_name);
  END IF;
  -- the account of the money and the amount in its currency
  IF p_kind IN ('PAYMENT', 'REFUND') AND content ? 'account' THEN
    SELECT a.id, a.currency, k.exponent INTO z FROM public.tfai_chart_account a JOIN public.tfai_currency k ON k.code = a.currency WHERE a.company_id = p_company AND a.id = public.tfai_uuid(content ->> 'account') AND a.special IN ('BANK', 'CARD', 'CASH') AND (a.state = 'ACTIVE' OR a.id = p_old.account_id);
    IF NOT FOUND THEN faults := faults || public.tfai_trade_fault('account', 'F-498', CASE WHEN public.tfai_settle_in(p_side, p_kind) THEN 'Choose the account that received the money.' ELSE 'Choose the account that the money left.' END);
    ELSE
      v_cur := z.currency; v_dec := z.exponent;
      IF content ? 'amount' THEN
        v_amount := (content ->> 'amount')::numeric * 10::numeric ^ v_dec;
        IF v_amount <> trunc(v_amount) THEN faults := faults || public.tfai_trade_fault('amount', 'F-497', 'An amount in ' || v_cur || ' has at most ' || v_dec || ' decimals.');
        ELSIF v_amount <= 0 THEN faults := faults || public.tfai_trade_fault('amount', 'F-497', 'Enter an amount above 0.00.');
        ELSE v_minor := v_amount::bigint; content := content || jsonb_build_object('amount', public.tfai_minor_decimal(v_minor, v_cur)); END IF;
      END IF;
    END IF;
    IF v_minor IS NOT NULL AND v_day IS NOT NULL THEN
      x := CASE WHEN p_old.id IS NOT NULL AND (p_old.currency, p_old.amount_minor, p_old.day) = (v_cur, v_minor, v_day) THEN p_old.figures -> 'value' ELSE public.tfai_settle_value(p_company, p_line, v_cur, v_day, v_minor) END;
      IF x IS NULL THEN faults := faults || public.tfai_trade_fault('day', 'F-496', 'There is no rate for this day. Enter one with its source.'); ELSE v_cad := (x ->> 'cad')::bigint; v_rate := x -> 'rate'; END IF;
      figures := figures || jsonb_strip_nulls(jsonb_build_object('value', x));
    END IF;
    figures := figures || jsonb_strip_nulls(jsonb_build_object('currency', v_cur, 'amount', v_minor));
  END IF;

  IF p_kind IN ('PAYMENT', 'CREDIT_USE') THEN
    IF v_party IS NOT NULL THEN SELECT coalesce(jsonb_object_agg(q.id, to_jsonb(q)), '{}'::jsonb) INTO v_inv FROM public.tfai_settle_open(p_company, p_side, v_party, p_old.entry_no) q WHERE p_kind = 'PAYMENT' OR NOT q.back; END IF;
    v := CASE WHEN p_given ? 'shares' THEN p_given -> 'shares' ELSE p_old.content -> 'shares' END;
    IF v IS NOT NULL AND (jsonb_typeof(v) <> 'array' OR jsonb_array_length(v) > 1000 OR EXISTS (SELECT 1 FROM jsonb_array_elements(v) q WHERE jsonb_typeof(q.value) <> 'object')) THEN faults := faults || public.tfai_trade_fault('shares', 'F-497', 'A list is expected.'); v := NULL; END IF;
    FOR z IN SELECT lower(q.value ->> 'invoice') AS id, public.tfai_clean_line(q.value ->> 'amount') AS says FROM jsonb_array_elements(coalesce(v, '[]'::jsonb)) WITH ORDINALITY q (value, n) ORDER BY q.n LOOP
      CONTINUE WHEN coalesce(z.says, '') ~ '^[0.,]*$';
      x := v_inv -> z.id;
      IF x IS NULL THEN faults := faults || public.tfai_trade_fault('shares', 'F-497', CASE WHEN v_out THEN 'A bill of the list is no longer open. Open this page again.' ELSE 'An invoice of the list is no longer open. Open this page again.' END); CONTINUE; END IF;
      IF v_shares @> jsonb_build_array(jsonb_build_object('id', z.id)) THEN faults := faults || public.tfai_trade_fault('share.' || z.id, 'F-497', CASE WHEN v_out THEN 'This bill stands twice in the list.' ELSE 'This invoice stands twice in the list.' END); CONTINUE; END IF;
      IF v_icur IS NULL THEN v_icur := x ->> 'currency'; SELECT k.exponent INTO v_idec FROM public.tfai_currency k WHERE k.code = v_icur; END IF;
      v_amount := public.tfai_sale_number(z.says, v_idec) * 10::numeric ^ v_idec;
      IF v_icur <> x ->> 'currency' THEN faults := faults || public.tfai_trade_fault('share.' || z.id, 'F-497', CASE WHEN v_out THEN 'One payment goes to bills of one currency.' ELSE 'One payment goes to invoices of one currency.' END);
      ELSIF v_amount IS NULL OR v_amount <= 0 THEN faults := faults || public.tfai_trade_fault('share.' || z.id, 'F-497', 'Enter an amount above 0.00.');
      ELSIF v_amount > (x ->> 'left_minor')::bigint THEN faults := faults || public.tfai_trade_fault('share.' || z.id, 'F-497', 'Only ' || public.tfai_sale_money((x ->> 'left_minor')::bigint, v_icur) || ' is open.');
      ELSIF NOT (x ->> 'paper')::boolean AND v_day < (x ->> 'doc_date')::date THEN faults := faults || public.tfai_trade_fault('share.' || z.id, 'F-497', 'This invoice is of ' || (x ->> 'doc_date') || ', after the day of the payment.');
      ELSE v_shares := v_shares || jsonb_build_array((x - 'figures') || jsonb_build_object('share', v_amount::bigint, 'own', public.tfai_settle_own_rate(x -> 'figures'))); v_sum := v_sum + v_amount::bigint; END IF;
    END LOOP;
    IF jsonb_array_length(v_shares) > 90 THEN faults := faults || public.tfai_trade_fault('shares', 'F-497', CASE WHEN v_out THEN 'One payment goes to at most 90 bills.' ELSE 'One payment goes to at most 90 invoices.' END); END IF;
    IF p_kind = 'CREDIT_USE' THEN
      v_cur := coalesce(content ->> 'currency', v_icur, (SELECT min(q.currency) FROM public.tfai_settle_credit(p_company, v_party) q WHERE q.minor > 0), 'CAD'); content := content || jsonb_build_object('currency', v_cur); v_minor := v_sum;
      SELECT k.exponent INTO v_dec FROM public.tfai_currency k WHERE k.code = v_cur;
      IF v_icur <> v_cur THEN faults := faults || public.tfai_trade_fault('currency', 'F-497', 'The credit is in ' || v_cur || CASE WHEN v_out THEN ', the bills are in ' ELSE ', the invoices are in ' END || v_icur || '.');
      ELSIF v_sum = 0 AND faults = '[]'::jsonb THEN faults := faults || public.tfai_trade_fault('shares', 'F-497', CASE WHEN v_out THEN 'Enter how much of the credit goes to which bill.' ELSE 'Enter how much of the credit goes to which invoice.' END); END IF;
      IF v_party IS NOT NULL AND v_day IS NOT NULL THEN
        SELECT * INTO g FROM public.tfai_settle_free(p_company, v_party, v_cur, v_day, p_old.entry_no);
        IF v_sum > g.minor THEN faults := faults || public.tfai_trade_fault('shares', 'F-497', 'On this day only ' || public.tfai_sale_money(g.minor, v_cur) || ' of the credit is there.'); END IF;
        v_carry := CASE WHEN v_sum = g.total THEN g.cad WHEN g.total > 0 THEN round(g.cad * v_sum::numeric / g.total) END;
        v_rate := CASE WHEN v_cur = 'CAD' OR coalesce(v_sum, 0) = 0 THEN '{}'::jsonb ELSE jsonb_build_object('currency', v_cur, 'rate', round(v_carry / 100.0 / (v_sum / 10::numeric ^ v_dec), 8)::text, 'rate_source', 'OWN') END;  -- the average of what the credit came in with
      END IF;
      figures := jsonb_strip_nulls(jsonb_build_object('currency', v_cur, 'amount', v_sum, 'free', g.minor));
    ELSIF v_minor IS NOT NULL AND v_party IS NOT NULL THEN
      IF v_icur IS NULL OR v_icur = v_cur THEN
        v_over := v_sum - v_minor;
        IF v_over > 0 THEN
          figures := figures || jsonb_build_object('ask', 'DIFFERENCE', 'over', v_over);
          IF content ->> 'difference' = 'FEE' AND NOT v_out THEN
            IF v_over > greatest(100 * 10::numeric ^ v_dec, v_minor / 10.0) THEN faults := faults || public.tfai_trade_fault('difference', 'F-497', 'A bank fee of ' || public.tfai_sale_money(v_over, v_cur) || ' is too high for this payment. Lower a share.'); ELSE v_fee := v_over; END IF;
          ELSIF content ->> 'difference' = 'OPEN' THEN  -- the last invoice of the list stays open in part
            WHILE v_over > 0 LOOP
              v_count := jsonb_array_length(v_shares) - 1; v_share := (v_shares #>> ARRAY[v_count::text, 'share'])::bigint;
              IF v_share > v_over THEN v_shares := jsonb_set(v_shares, ARRAY[v_count::text, 'share'], to_jsonb(v_share - v_over)); v_over := 0; ELSE v_shares := v_shares - v_count; v_over := v_over - v_share; END IF;
            END LOOP;
            v_sum := v_minor;
          ELSE faults := faults || public.tfai_trade_fault('difference', 'F-497', 'The shares add up to ' || public.tfai_sale_money(v_sum, v_cur) || ', the payment is ' || public.tfai_sale_money(v_minor, v_cur) || '.'); END IF;
        ELSE
          v_rest := -v_over;
          IF v_out AND v_rest > 0 AND v_sum > 0 THEN  -- more went out than the bills: a fee of the bank on top, or money paid ahead
            figures := figures || jsonb_build_object('ask', 'REST');
            IF content ->> 'difference' = 'FEE' THEN
              IF v_rest > greatest(100 * 10::numeric ^ v_dec, v_minor / 10.0) THEN faults := faults || public.tfai_trade_fault('difference', 'F-497', 'A bank fee of ' || public.tfai_sale_money(v_rest, v_cur) || ' is too high for this payment. Raise a share.'); ELSE v_fee := v_rest; v_rest := 0; END IF;
            ELSE content := content - 'difference'; END IF;
          ELSE content := content - 'difference'; END IF;
          IF v_sum = 0 AND content ->> 'deposit' IS DISTINCT FROM 'YES' AND v_inv <> '{}'::jsonb AND faults = '[]'::jsonb THEN
            faults := faults || public.tfai_trade_fault('shares', 'F-497', CASE WHEN v_out THEN 'Enter which bills are paid, or mark the money as paid ahead.' ELSE 'Enter which invoices are paid, or mark the money as paid ahead.' END); figures := figures || '{"ask": "SHARES"}'::jsonb;
          END IF;
        END IF;
      ELSE content := content - 'difference'; END IF;
      IF v_sum > 0 THEN content := content - 'deposit'; END IF;
    END IF;
    content := content || jsonb_build_object('shares', (SELECT coalesce(jsonb_agg(jsonb_build_object('invoice', q.value -> 'id', 'amount', public.tfai_minor_decimal((q.value ->> 'share')::bigint, v_icur)) ORDER BY q.n), '[]'::jsonb) FROM jsonb_array_elements(v_shares) WITH ORDINALITY q (value, n)));
    v_cad := coalesce(v_cad, v_carry);
    -- the entry: the money or the credit on one side, the shares at the rate of their invoice on the other
    FOR z IN SELECT q.value AS s FROM jsonb_array_elements(v_shares) WITH ORDINALITY q (value, n) ORDER BY q.n LOOP
      v_share := (z.s ->> 'share')::bigint; v_hst := 0;
      v_share_cad := greatest(1, CASE WHEN v_share = (z.s ->> 'left_minor')::bigint THEN (z.s ->> 'left_cad')::bigint ELSE least((z.s ->> 'left_cad')::bigint, round((z.s ->> 'left_cad')::numeric * v_share / (z.s ->> 'left_minor')::bigint)) END);
      v_more := jsonb_build_object('party', v_name, 'note', z.s ->> 'number');
      IF (z.s ->> 'back')::boolean THEN  -- paid after it was written off: the cost and the GST/HST that were taken back come again in proportion, the last payment takes what is left
        SELECT q.* INTO v_old FROM public.tfai_settle_now(p_company) q WHERE q.kind = 'WRITE_OFF' AND q.state = 'POSTED' AND q.entry_no = (z.s ->> 'target_no')::bigint;
        v_hst := coalesce((v_old.figures ->> 'hst')::bigint, 0);
        IF v_hst > 0 THEN
          v_differs := v_hst - (SELECT coalesce(sum((s.value ->> 'hst')::bigint), 0) FROM public.tfai_settle_now(p_company) q CROSS JOIN LATERAL jsonb_array_elements(q.figures -> 'shares') s WHERE q.kind = 'PAYMENT' AND q.state = 'POSTED' AND q.entry_no IS DISTINCT FROM p_old.entry_no AND s.value -> 'target_no' = z.s -> 'target_no');
          v_hst := CASE WHEN v_share = (z.s ->> 'left_minor')::bigint THEN v_differs ELSE least(v_differs, round(v_hst * v_share_cad::numeric / (v_old.figures ->> 'cad')::bigint)) END;
        END IF;
        v_hst_all := v_hst_all + v_hst;
        v_lines := v_lines || public.tfai_settle_line('BAD_DEBT', 'credit_minor', v_share_cad - v_hst, NULL, '{}', v_more) || public.tfai_settle_line('HST', 'credit_minor', v_hst, NULL, '{}', v_more || '{"tax_code": "BAD_DEBT"}'::jsonb);
      ELSE v_lines := v_lines || public.tfai_settle_line('RECEIVABLE', 'credit_minor', v_share_cad, v_share, z.s -> 'own', v_more); END IF;
      v_links := v_links || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('entry_no', z.s -> 'target_no', 'amount_minor', v_share_cad, 'foreign_minor', CASE WHEN v_icur <> 'CAD' THEN v_share END, 'date', greatest(v_day, (z.s ->> 'doc_date')::date))));  -- a bill can be paid before its day
      v_done := v_done || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('invoice', z.s -> 'id', 'number', z.s -> 'number', 'target_no', z.s -> 'target_no', 'minor', v_share, 'cad', v_share_cad, 'back', CASE WHEN (z.s ->> 'back')::boolean THEN true END, 'hst', nullif(v_hst, 0))));
      v_sum_cad := v_sum_cad + v_share_cad;
    END LOOP;
    figures := figures || jsonb_strip_nulls(jsonb_build_object('shares', v_done, 'share_currency', v_icur));
    IF v_cad IS NOT NULL AND v_minor > 0 THEN
      v_more := jsonb_build_object('party', v_name);
      IF v_rest > 0 THEN v_rest_cad := greatest(1, round(v_cad * v_rest::numeric / v_minor)); END IF;
      IF v_fee > 0 THEN v_fee_cad := greatest(1, round(v_cad * v_fee::numeric / v_minor)); END IF;
      v_differs := v_cad + CASE WHEN v_out THEN -v_fee_cad ELSE v_fee_cad END - v_sum_cad - v_rest_cad;  -- the rate of the invoice and that of the payment are two rates
      IF p_kind = 'PAYMENT' AND v_icur <> v_cur THEN
        SELECT sum((public.tfai_settle_value(p_company, NULL, v_icur, v_day, (q.value ->> 'minor')::bigint) ->> 'cad')::bigint) INTO v_count FROM jsonb_array_elements(v_done) q;
        IF abs(v_cad - v_count) > v_count / 10.0 THEN faults := faults || public.tfai_trade_fault('amount', 'F-497', 'The payment is worth ' || public.tfai_sale_money(v_cad, 'CAD') || ' CAD, the shares ' || public.tfai_sale_money(v_count, 'CAD') || ' CAD on this day. Change a share or the amount.'); END IF;
      END IF;
      v_lines := CASE p_kind WHEN 'PAYMENT' THEN public.tfai_settle_line(content ->> 'account', 'debit_minor', v_cad, v_minor, v_rate, v_more) || public.tfai_settle_line('BANK_FEE', CASE WHEN v_out THEN 'credit_minor' ELSE 'debit_minor' END, v_fee_cad, v_fee, v_rate, v_more)
                              ELSE public.tfai_settle_line('DEPOSIT', 'debit_minor', v_cad, v_minor, v_rate, v_more) END || v_lines || public.tfai_settle_line('DEPOSIT', 'credit_minor', v_rest_cad, v_rest, v_rate, v_more)
        || public.tfai_settle_line('EXCHANGE', CASE WHEN v_differs > 0 THEN 'credit_minor' ELSE 'debit_minor' END, abs(v_differs), NULL, '{}', v_more);
      figures := figures || jsonb_strip_nulls(jsonb_build_object('cad', v_cad, 'rest', nullif(v_rest, 0), 'rest_cad', nullif(v_rest_cad, 0), 'fee', nullif(v_fee, 0), 'fee_cad', nullif(v_fee_cad, 0), 'exchange', nullif(CASE WHEN v_out THEN -v_differs ELSE v_differs END, 0), 'hst', nullif(v_hst_all, 0), 'hst_day', CASE WHEN v_hst_all > 0 THEN public.tfai_settle_gst_day(p_company, v_day) END));
    END IF;
    t := CASE WHEN p_kind = 'CREDIT_USE' THEN CASE WHEN v_out THEN 'Credit with ' ELSE 'Credit of ' END || v_name || ' used' WHEN v_out THEN 'Payment to ' || v_name ELSE 'Payment from ' || v_name END;

  ELSIF p_kind = 'REFUND' AND v_party IS NOT NULL THEN
    IF content ? 'credit_note' THEN
      v_note := public.tfai_uuid(content ->> 'credit_note');
      SELECT q.* INTO c FROM (SELECT x.id, x.currency, x.number, x.entry_no FROM public.tfai_sale_rows(p_company, '{CREDIT_NOTE}', v_note) x WHERE NOT v_out AND x.id = v_note AND x.number IS NOT NULL AND x.customer_id = v_party
        UNION ALL SELECT x.id, x.currency, x.number, x.entry_no FROM public.tfai_bill_rows(p_company, p_side, v_party, v_note) x WHERE x.id = v_note AND x.kind = 'CREDIT' AND x.state <> 'VOID') q;
      IF NOT FOUND THEN faults := faults || public.tfai_trade_fault('credit_note', 'F-497', CASE WHEN v_out THEN 'This credit note does not belong to the supplier.' ELSE 'This credit note does not belong to the customer.' END); END IF;
    ELSE SELECT NULL::uuid AS id, NULL::text AS currency, NULL::text AS number, NULL::bigint AS entry_no INTO c; END IF;
    v_icur := coalesce(content ->> 'currency', c.currency, (SELECT q.currency FROM public.tfai_settle_credit(p_company, v_party) q WHERE q.minor > 0 ORDER BY q.currency IS DISTINCT FROM v_cur, q.currency LIMIT 1), v_cur);
    IF v_icur IS NOT NULL THEN content := content || jsonb_build_object('currency', v_icur); SELECT k.exponent INTO v_idec FROM public.tfai_currency k WHERE k.code = v_icur; END IF;
    IF v_icur = v_cur THEN v_credit := v_minor; content := content - 'credit';
    ELSIF content ? 'credit' THEN
      v_amount := (content ->> 'credit')::numeric * 10::numeric ^ v_idec;
      IF v_amount <> trunc(v_amount) OR v_amount <= 0 THEN faults := faults || public.tfai_trade_fault('credit', 'F-497', 'Enter an amount above 0.00.'); ELSE v_credit := v_amount::bigint; content := content || jsonb_build_object('credit', public.tfai_minor_decimal(v_credit, v_icur)); END IF;
    ELSIF v_cur IS NOT NULL THEN faults := faults || public.tfai_trade_fault('credit', 'F-497', 'Enter how much of the credit in ' || v_icur || ' was paid back.'); figures := figures || '{"ask": "CREDIT"}'::jsonb; END IF;
    IF v_day IS NOT NULL AND v_icur IS NOT NULL THEN
      SELECT * INTO g FROM public.tfai_settle_free(p_company, v_party, v_icur, v_day, p_old.entry_no);
      IF v_credit > g.minor THEN faults := faults || public.tfai_trade_fault(CASE WHEN v_icur = v_cur THEN 'amount' ELSE 'credit' END, 'F-497', 'On this day only ' || public.tfai_sale_money(g.minor, v_icur) || ' of the credit is there.'); END IF;
      figures := figures || jsonb_strip_nulls(jsonb_build_object('free', g.minor, 'credit', v_credit, 'credit_currency', v_icur));
      v_carry := CASE WHEN v_credit = g.total THEN g.cad WHEN g.total > 0 THEN round(g.cad * v_credit::numeric / g.total) END;
    END IF;
    IF v_carry > 0 AND v_cad IS NOT NULL AND faults = '[]'::jsonb THEN
      v_differs := v_cad - v_carry; v_more := jsonb_strip_nulls(jsonb_build_object('party', v_name, 'note', c.number));
      v_own := CASE WHEN v_icur = 'CAD' THEN '{}'::jsonb ELSE jsonb_build_object('currency', v_icur, 'rate', round(v_carry / 100.0 / (v_credit / 10::numeric ^ v_idec), 8)::text, 'rate_source', 'OWN') END;
      v_lines := public.tfai_settle_line('DEPOSIT', 'debit_minor', v_carry, v_credit, v_own, v_more) || public.tfai_settle_line(content ->> 'account', 'credit_minor', v_cad, v_minor, v_rate, v_more) || public.tfai_settle_line('EXCHANGE', CASE WHEN v_differs > 0 THEN 'debit_minor' ELSE 'credit_minor' END, abs(v_differs), NULL, '{}', v_more);
      IF c.id IS NOT NULL THEN  -- what of the credit note was not paid back before
        SELECT coalesce(sum(q.minor), 0) - coalesce((SELECT sum(k.minor) FROM public.tfai_book_links(p_company, ARRAY[c.entry_no]) k WHERE k.entry_no IS DISTINCT FROM p_old.entry_no), 0), coalesce(sum(q.cad), 0) - coalesce((SELECT sum(k.cad) FROM public.tfai_book_links(p_company, ARRAY[c.entry_no]) k WHERE k.entry_no IS DISTINCT FROM p_old.entry_no), 0)
          INTO v_rest, v_rest_cad FROM public.tfai_settle_moves(p_company, v_party) q WHERE q.entry_no = c.entry_no;
        v_share := least(v_credit, v_rest); v_share_cad := CASE WHEN v_share = v_rest THEN v_rest_cad WHEN v_rest > 0 THEN round(v_rest_cad * v_share::numeric / v_rest) END; v_share_cad := least(v_share_cad, greatest(v_cad, v_carry));
        IF v_share > 0 AND v_share_cad > 0 THEN v_links := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('entry_no', c.entry_no, 'amount_minor', v_share_cad, 'foreign_minor', CASE WHEN v_icur <> 'CAD' THEN v_share END, 'date', v_day))); END IF;
      END IF;
      figures := figures || jsonb_strip_nulls(jsonb_build_object('cad', v_cad, 'exchange', nullif(CASE WHEN v_out THEN v_differs ELSE -v_differs END, 0), 'credit_note', c.number));
    END IF;
    t := CASE WHEN v_out THEN 'Refund from ' ELSE 'Refund to ' END || v_name;

  ELSIF p_kind = 'WRITE_OFF' AND content ? 'invoice' THEN
    SELECT * INTO z FROM public.tfai_settle_open(p_company, 'INCOME', NULL, NULL) q WHERE q.id = public.tfai_uuid(content ->> 'invoice') AND NOT q.back;
    IF NOT FOUND THEN faults := faults || public.tfai_trade_fault('invoice', 'F-499', 'This invoice is not open.');
    ELSE
      v_party := z.customer_id; v_name := z.customer; v_cur := z.currency; v_minor := z.left_minor; v_cad := z.left_cad;
      IF v_day < z.doc_date THEN faults := faults || public.tfai_trade_fault('day', 'F-496', 'The invoice is of ' || z.doc_date || '.'); END IF;
      -- GST/HST taken back = tax of the sale x what is not paid / the sale with its taxes (CRA, line 107); credit notes lower tax and sale
      SELECT coalesce(sum(public.tfai_sale_in_cad(q.figures, (q.figures ->> 'gst')::numeric)), 0) AS tax, coalesce(sum(public.tfai_sale_in_cad(q.figures, q.total_minor)), 0) AS total INTO c
        FROM (SELECT x.figures, x.total_minor FROM public.tfai_sale_rows(p_company, '{CREDIT_NOTE}', NULL) x WHERE x.from_id = z.id AND x.number IS NOT NULL
              UNION ALL SELECT x.figures, x.total_minor FROM public.tfai_bill_now(p_company) x WHERE x.side = 'INCOME' AND x.kind = 'CREDIT' AND x.state = 'POSTED' AND x.content ->> 'from' = z.id::text) q;
      v_tax := public.tfai_sale_in_cad(z.figures, (z.figures ->> 'gst')::numeric) - c.tax; v_total := public.tfai_sale_in_cad(z.figures, z.total_minor) - c.total;
      figures := jsonb_build_object('currency', v_cur, 'amount', v_minor, 'cad', v_cad, 'invoice', z.id, 'number', z.number, 'method', coalesce((public.tfai_gst_method_on(p_company, coalesce(v_day, v_today))).method, 'REGULAR'));
      IF v_tax > 0 AND v_total > 0 AND figures ->> 'method' = 'REGULAR' THEN
        v_hst := least(round(v_tax * v_cad / v_total), v_cad); figures := figures || jsonb_build_object('ask', 'QUESTIONS', 'possible', v_hst);
        IF NOT content ?& '{reported,arms_length,uncollectable}' THEN faults := faults || public.tfai_trade_fault('reported', 'F-499', 'Answer the three questions first.'); END IF;
        IF (content ->> 'reported', content ->> 'arms_length', content ->> 'uncollectable') IS DISTINCT FROM ('YES', 'YES', 'YES') THEN v_hst := 0; END IF;
      ELSE v_hst := 0; content := content - '{reported,arms_length,uncollectable}'::text[]; END IF;
      figures := figures || jsonb_strip_nulls(jsonb_build_object('hst', nullif(v_hst, 0), 'hst_day', CASE WHEN v_hst > 0 THEN public.tfai_settle_gst_day(p_company, v_day) END, 'cost', v_cad - v_hst));
      v_more := jsonb_build_object('party', v_name, 'note', z.number);
      v_lines := public.tfai_settle_line('BAD_DEBT', 'debit_minor', v_cad - v_hst, NULL, '{}', v_more) || public.tfai_settle_line('HST', 'debit_minor', v_hst, NULL, '{}', v_more || '{"tax_code": "BAD_DEBT"}'::jsonb) || public.tfai_settle_line('RECEIVABLE', 'credit_minor', v_cad, v_minor, public.tfai_settle_own_rate(z.figures), v_more);
      v_links := jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('entry_no', z.entry_no, 'amount_minor', v_cad, 'foreign_minor', CASE WHEN v_cur <> 'CAD' THEN v_minor END, 'date', v_day)));
      t := 'Write-off of ' || z.number;
    END IF;
  END IF;
  IF faults = '[]'::jsonb THEN
    IF v_out THEN  -- the same lines with debit and credit exchanged, on the accounts for suppliers
      SELECT jsonb_agg((q.value - '{debit_minor,credit_minor,account}'::text[]) || jsonb_strip_nulls(jsonb_build_object('debit_minor', q.value -> 'credit_minor', 'credit_minor', q.value -> 'debit_minor',
               'account', CASE q.value ->> 'account' WHEN 'RECEIVABLE' THEN 'PAYABLE' WHEN 'DEPOSIT' THEN 'SUPPLIER_CREDIT' ELSE q.value ->> 'account' END)) ORDER BY q.value ? 'debit_minor', q.n) INTO v_lines FROM jsonb_array_elements(v_lines) WITH ORDINALITY q (value, n);
    END IF;
    entry := jsonb_build_object('kind', CASE p_kind WHEN 'CREDIT_USE' THEN 'PAYMENT' ELSE p_kind END, 'date', v_day, 'description', t, 'lines', v_lines, 'links', v_links, 'party', v_party, 'currency', v_cur, 'amount', v_minor);
  END IF;
END $fn$;

-- Writes what was checked: the entry, and the payment beside it. p_entry is the entry of the bank line that becomes this payment.
CREATE FUNCTION public.tfai_settle_write(p_company uuid, p_user bigint, p_side text, p_kind text, p_id uuid, p_old public.tfai_payment, p_content jsonb, p_figures jsonb, p_entry jsonb, p_reason text, p_origin text, p_line uuid, p_entry_no bigint) RETURNS public.tfai_payment LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE y public.tfai_payment; e jsonb; v_no bigint := coalesce(p_old.entry_no, p_entry_no);
BEGIN
  e := jsonb_strip_nulls(jsonb_build_object('kind', p_entry -> 'kind', 'date', p_entry -> 'date', 'description', left(p_entry ->> 'description', 400), 'links', p_entry -> 'links', 'origin', CASE p_origin WHEN 'BANK' THEN 'PROGRAM' ELSE 'PERSON' END,
    'lines', (SELECT jsonb_agg((q.value - 'account') || jsonb_build_object('account_id', coalesce(public.tfai_uuid(q.value ->> 'account'), public.tfai_book_account(p_company, p_user, q.value ->> 'account'))) ORDER BY q.n) FROM jsonb_array_elements(p_entry -> 'lines') WITH ORDINALITY q (value, n)),
    'sources', CASE WHEN p_line IS NOT NULL THEN jsonb_build_array(jsonb_build_object('kind', 'STATEMENT_LINE', 'id', p_line)) END))
    || CASE WHEN v_no IS NOT NULL THEN jsonb_build_object('entry_no', v_no, 'version_no', (SELECT max(x.version_no) FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = v_no), 'reason', coalesce(p_reason, 'The bank line is this payment.')) ELSE '{}'::jsonb END;
  e := public.tfai_entry_write(p_company, p_user, e);
  INSERT INTO public.tfai_payment (company_id, id, version_no, no, side, kind, state, party_id, day, account_id, currency, amount_minor, content, figures, entry_no, origin, reason, set_by_id, set_at)
  VALUES (p_company, coalesce(p_old.id, p_id), coalesce(p_old.version_no, 0) + 1, coalesce(p_old.no, (SELECT coalesce(max(x.no), 0) + 1 FROM public.tfai_payment x WHERE x.company_id = p_company)), p_side, p_kind, 'POSTED', (p_entry ->> 'party')::uuid, (p_entry ->> 'date')::date, public.tfai_uuid(p_content ->> 'account'),
          p_entry ->> 'currency', (p_entry ->> 'amount')::bigint, p_content, p_figures, (e ->> 'entry_no')::bigint, coalesce(p_old.origin, p_origin), CASE WHEN p_old.id IS NOT NULL THEN p_reason END, p_user, public.tfai_clock()) RETURNING * INTO y;
  PERFORM public.tfai_settle_credit_ok(p_company, y.party_id);
  IF p_old.party_id <> y.party_id THEN PERFORM public.tfai_settle_credit_ok(p_company, p_old.party_id); END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'SETTLED', 'settlement:' || y.id, jsonb_strip_nulls(jsonb_build_object('kind', y.kind, 'side', CASE WHEN y.side <> 'INCOME' THEN y.side END, 'no', y.no, 'version_no', y.version_no, 'entry_no', y.entry_no, 'origin', y.origin)));
  RETURN y;
END $fn$;

-- The bank lines that wait in the ledger: in an open year of the own books, not yet booked or booked as "To be clarified"; with p_all the ones that are booked too. counts: a person confirmed the line and its statement ties.
CREATE FUNCTION public.tfai_bank_lines(p_company uuid, p_lines uuid[], p_all boolean DEFAULT false) RETURNS TABLE (line_id uuid, statement_id uuid, line_no int, bank_id uuid, account_id uuid, account text, day date, says text, incoming boolean, currency text, minor bigint, counts boolean, entry_no bigint, entry_version int, entry_state text)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH y AS MATERIALIZED (SELECT b.start_date, b.end_date FROM public.tfai_book_years(p_company) b WHERE public.tfai_year_locked(p_company, b.end_date) IS NULL)
  SELECT t.id, t.statement_id, t.line_no, a.id, c.id, coalesce(c.name, a.display_name), t.posted_on, t.description, NOT public.tfai_line_out(a.kind, t.effect), t.currency, t.amount_minor, s.balance_state = 'BALANCED' AND i.line_id IS NOT NULL, e.entry_no, e.version_no, e.state
    FROM public.tfai_txn_line t JOIN y ON t.posted_on BETWEEN y.start_date AND y.end_date JOIN public.tfai_account a ON a.company_id = t.company_id AND a.id = t.account_id
    JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id
    LEFT JOIN public.tfai_chart_account c ON c.company_id = t.company_id AND c.bank_account_id = a.id AND c.state = 'ACTIVE'
    LEFT JOIN public.tfai_line_confirmation_item i ON i.company_id = t.company_id AND i.line_id = t.id AND i.line_version = t.version_no
    LEFT JOIN public.tfai_entry_source q ON q.company_id = t.company_id AND q.event = 'BANK' AND q.source_kind = 'STATEMENT_LINE' AND q.source_id = t.id::text
    LEFT JOIN LATERAL (SELECT x.entry_no, x.version_no, x.state, x.kind FROM public.tfai_entry x WHERE x.company_id = q.company_id AND x.entry_no = q.entry_no ORDER BY x.version_no DESC LIMIT 1) e ON true
   WHERE t.company_id = p_company AND t.duplicate_of_id IS NULL AND (p_lines IS NULL OR t.id = ANY (p_lines)) AND (p_all OR e.entry_no IS NULL OR e.state = 'VOID' OR e.kind = 'CLARIFY')
$fn$;
-- The entries that persons make without an invoice, newest version, and the money accounts of such an entry that no statement has shown yet: one for money in or out, two for money moved, for a journal each line on a bank or card account.
CREATE FUNCTION public.tfai_booking_now(p_company uuid) RETURNS SETOF public.tfai_booking LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (x.id) x.* FROM public.tfai_booking x WHERE x.company_id = p_company ORDER BY x.id, x.version_no DESC
$fn$;
CREATE FUNCTION public.tfai_booking_number(p_no int) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT 'T-' || CASE WHEN p_no > 9999 THEN p_no::text ELSE lpad(p_no::text, 4, '0') END $fn$;
-- the bank lines of entries that need no invoice: money moved, journals, purchases and sales of securities, and what is neither a cost nor an income
CREATE FUNCTION public.tfai_booking_moves(p_company uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (z.value ->> 'line')::uuid FROM public.tfai_booking_now(p_company) b CROSS JOIN LATERAL jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) z WHERE b.state = 'POSTED' AND (b.kind IN ('MOVE', 'JOURNAL') OR b.figures ->> 'paper' = 'NOT_NEEDED')
  UNION SELECT t.line_id FROM public.tfai_security_trade t WHERE t.company_id = p_company AND t.line_id IS NOT NULL
$fn$;
-- two lines that may be the two halves of one transfer: free, or named as a pair before
CREATE FUNCTION public.tfai_booking_pairs(p_company uuid, p_one uuid, p_other uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_txn_line a JOIN public.tfai_txn_line b ON b.company_id = a.company_id AND b.id = p_other AND b.economic_event_id = a.economic_event_id WHERE a.company_id = p_company AND a.id = p_one)
      OR coalesce(public.tfai_line_used(p_company, p_one), 'EXCHANGE_RATE') = 'EXCHANGE_RATE' AND coalesce(public.tfai_line_used(p_company, p_other), 'EXCHANGE_RATE') = 'EXCHANGE_RATE'
$fn$;
CREATE FUNCTION public.tfai_booking_sides(p_company uuid) RETURNS TABLE (id uuid, no int, kind text, entry_no bigint, side int, account_id uuid, incoming boolean, minor bigint, currency text, day date, party_id uuid, says text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT b.id, b.no, b.kind, b.entry_no, s.n::int, (s.v ->> 'account')::uuid, (s.v ->> 'incoming')::boolean, (s.v ->> 'minor')::bigint, s.v ->> 'currency', b.day, b.party_id, b.content ->> 'what'
    FROM public.tfai_booking_now(p_company) b CROSS JOIN LATERAL jsonb_array_elements(coalesce(b.figures -> 'sides', '[]')) WITH ORDINALITY s (v, n)
   WHERE b.state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(b.figures -> 'proofs', '[]')) z WHERE (z.value ->> 'side')::int = s.n)
$fn$;
-- the entry of an act of the program's own pages: an approved pay run, a filed return (table tfai_book_act)
CREATE FUNCTION public.tfai_act_entry(p_company uuid, p_act text, p_key text) RETURNS public.tfai_entry LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT e.* FROM public.tfai_book_act a JOIN public.tfai_entry e ON e.company_id = a.company_id AND e.entry_no = a.entry_no WHERE a.company_id = p_company AND a.act = p_act AND a.key = p_key ORDER BY e.version_no DESC LIMIT 1
$fn$;
-- ---- what the company owes to its employees and to the CRA
-- The account of such a debt as it stands in the chart now; tfai_book_account finds it by the same rule and would make it.
CREATE FUNCTION public.tfai_owed_account(p_company uuid, p_purpose text) RETURNS uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT a.id FROM public.tfai_book_purposes() p JOIN public.tfai_chart_standard() s ON s.name = p.name JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.state = 'ACTIVE' AND a.grp = s.grp
          AND (a.purpose = p_purpose OR (a.purpose IS NULL AND (lower(a.name) = lower(p.name) OR (p_purpose IN ('RECEIVABLE', 'PAYABLE', 'CLARIFY') AND a.special = p_purpose))))
   WHERE p.purpose = p_purpose ORDER BY a.purpose IS NOT NULL DESC, lower(a.name) = lower(p.name) DESC, a.changed_at, a.id LIMIT 1
$fn$;
-- What is open there and how a bank line would pay it. W: the net pay of an approved pay run that stands in the books, each amount as often as it is not paid yet, and all of them in one payment; R: the payroll deductions of a period that the CRA gets; G: a GST/HST return that was filed or assessed, to pay or to be refunded; D: the share of one person in a declared dividend.
-- lo and hi bound the day of the bank line, says is a pattern its text has to meet, n counts how many lines of this amount are open. Nothing is worked out for a company without pay runs, returns and dividends.
CREATE FUNCTION public.tfai_owed(p_company uuid) RETURNS TABLE (code text, kind text, key text, no int, label text, day date, lo date, hi date, incoming boolean, minor bigint, n int, purpose text, says text) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_from int; v_to int;
BEGIN
  SELECT extract(year FROM min(y.start_date))::int - 1, extract(year FROM max(y.end_date))::int INTO v_from, v_to FROM public.tfai_book_years(p_company) y;
  IF v_from IS NULL THEN RETURN; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_book_act a WHERE a.company_id = p_company AND a.act = 'PAYROLL') THEN
    RETURN QUERY
    WITH b AS MATERIALIZED (SELECT k.figures #>> '{owed,key}' AS key, k.amount_minor AS minor FROM public.tfai_booking_now(p_company) k WHERE k.state = 'POSTED' AND k.figures #>> '{owed,what}' = 'WAGES'),
    r AS MATERIALIZED (SELECT a.entry_no, a.key, t.id, t.start_date, t.end_date, t.pay_date, (e.owed - coalesce((SELECT sum(b.minor) FROM b WHERE b.key = a.key), 0))::bigint AS open
        FROM public.tfai_book_act a JOIN public.tfai_pay_period t ON t.company_id = a.company_id AND t.id = a.key::uuid
        CROSS JOIN LATERAL (SELECT (SELECT coalesce(sum(l.credit_minor - l.debit_minor), 0) FROM public.tfai_entry_line l JOIN public.tfai_chart_account c ON c.company_id = l.company_id AND c.id = l.account_id
                    WHERE l.company_id = p_company AND l.entry_id = x.id AND (c.purpose = 'WAGES_OWED' OR (c.purpose IS NULL AND lower(c.name) = 'wages owed'))) AS owed, x.state FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = a.entry_no ORDER BY x.version_no DESC LIMIT 1) e
       WHERE a.company_id = p_company AND a.act = 'PAYROLL' AND e.state = 'POSTED'),
    m AS MATERIALIZED (SELECT r.key, (l.result ->> 'net')::bigint AS net, count(*) AS n FROM r JOIN public.tfai_pay_line l ON l.company_id = p_company AND l.period_id = r.id AND l.state = 'FINAL' WHERE r.open > 0 GROUP BY 1, 2)
    SELECT 'W' || r.entry_no, 'WAGES', r.key, r.entry_no::int, r.start_date || ' – ' || r.end_date, r.pay_date, r.pay_date - 10, r.pay_date + 10, false, q.net, q.n::int, 'WAGES_OWED', NULL::text
      FROM r JOIN LATERAL (SELECT m.net, m.n - (SELECT count(*) FROM b WHERE b.key = r.key AND b.minor = m.net) AS n FROM m WHERE m.key = r.key AND m.net <= r.open
          UNION ALL SELECT r.open, 1 WHERE NOT EXISTS (SELECT 1 FROM m WHERE m.key = r.key AND m.net = r.open)) q ON q.n > 0 AND q.net > 0
     WHERE r.open > 0;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.state = 'FINAL') THEN
    RETURN QUERY SELECT 'R' || to_char(m.period_from, 'YYYYMMDD'), 'REMITTANCE', m.period_from::text, to_char(m.period_from, 'YYYYMMDD')::int, m.period_from || ' – ' || m.period_to, m.due, m.period_from, m.due + 60, false, m.total - m.paid, 1, 'PAYROLL', NULL::text
      FROM generate_series(v_from, v_to) g (y) CROSS JOIN LATERAL public.tfai_payroll_remit(p_company, g.y) m WHERE m.total > m.paid AND m.open_lines = 0;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_gst_event g WHERE g.company_id = p_company AND g.kind = 'FILED') THEN
    RETURN QUERY
    WITH e AS MATERIALIZED (SELECT * FROM public.tfai_gst_events(p_company)),
    f AS (SELECT DISTINCT ON (e.to_date) e.from_date, e.to_date, e.day, e.amount_minor + coalesce((e.detail ->> 'interest_minor')::bigint, 0) + coalesce((e.detail ->> 'penalty_minor')::bigint, 0) AS v FROM e WHERE e.kind IN ('FILED', 'ASSESSED') ORDER BY e.to_date, e.kind = 'ASSESSED' DESC, e.id DESC),
    o AS (SELECT f.*, (f.v + coalesce((SELECT sum(CASE e.kind WHEN 'REFUND' THEN e.amount_minor ELSE -e.amount_minor END) FROM e WHERE e.to_date = f.to_date AND e.kind IN ('PAID', 'INSTALMENT', 'REFUND')), 0))::bigint AS open FROM f)
    SELECT 'G' || to_char(o.to_date, 'YYYYMMDD'), 'GST', o.to_date::text, to_char(o.to_date, 'YYYYMMDD')::int, o.from_date || ' – ' || o.to_date, o.day, o.to_date, o.to_date + 540, o.open < 0, abs(o.open), 1, 'HST', '\m(receiver general|canada revenue|revenue canada|cra|canada|gst|hst|tps|tvh)(34)?\M'
      FROM o WHERE o.open <> 0;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_book_act a WHERE a.company_id = p_company AND a.act = 'DIVIDEND') THEN
    RETURN QUERY SELECT 'D' || (s.no * 100 + s.n), 'DIVIDEND', s.plan_id || '|' || s.n, s.no, s.name, s.pay_day, greatest(s.declared_on, s.pay_day - 10), s.pay_day + 60, false, s.minor, 1, 'DIVIDEND_OWED', NULL::text FROM public.tfai_dividend_shares(p_company) s WHERE s.booking_id IS NULL;
  END IF;
END $fn$;
-- What a waiting line could be. P: a payment or refund a person recorded by hand, T: an entry a person made by hand, same account, direction and amount, within ten days. I: an open invoice of exactly that amount, B: an open bill, or an invoice of a customer that came as a file; the number or the name in the text decides between several.
-- W, R, G, D: what the company owes to its employees, to the CRA and to its shareholders (tfai_owed), of two that fit the one whose day is nearer; a dividend whose person the bank line names comes first.
-- T also names the other half of money that moved: a line of another own account, the same amount the other way, within five days, that waits in the books already. An invoice always comes before it.
-- code is there only when the pair is the only one on both sides; several that fit are for a person to decide.
CREATE FUNCTION public.tfai_settle_offers(p_company uuid) RETURNS TABLE (line_id uuid, code text, kind text, id uuid, no int, number text, customer_id uuid, customer text, day date) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH l AS MATERIALIZED (SELECT x.* FROM public.tfai_bank_lines(p_company, NULL) x WHERE NOT EXISTS (SELECT 1 FROM public.tfai_security_trade t WHERE t.company_id = p_company AND t.line_id = x.line_id)),
  h AS MATERIALIZED (SELECT 'P' || s.no AS code, s.kind, s.id, s.no, 0 AS side, NULL::text AS number, s.party_id, s.day, s.account_id, s.amount_minor AS minor, public.tfai_settle_in(s.side, s.kind) AS incoming FROM public.tfai_settle_now(p_company) s
      WHERE s.state = 'POSTED' AND s.kind IN ('PAYMENT', 'REFUND') AND NOT EXISTS (SELECT 1 FROM public.tfai_entry_source q WHERE q.company_id = p_company AND q.entry_no = s.entry_no AND q.source_kind = 'STATEMENT_LINE')
    UNION ALL SELECT 'T' || b.entry_no, 'BOOKING', b.id, b.no, b.side, left(b.says, 120), b.party_id, b.day, b.account_id, b.minor, b.incoming FROM public.tfai_booking_sides(p_company) b),
  p AS MATERIALIZED (SELECT l.line_id, h.code, h.id, h.no, h.kind, h.number, h.party_id, h.day, count(*) OVER (PARTITION BY l.line_id) AS nl, count(*) OVER (PARTITION BY h.id, h.side) AS nh FROM l JOIN h ON h.account_id = l.account_id AND h.minor = l.minor AND h.incoming = l.incoming AND l.day BETWEEN h.day - 10 AND h.day + 10),
  v AS MATERIALIZED (SELECT r.id, r.no, r.number, r.customer_id, r.customer, r.doc_date, r.currency, r.open_minor, 'I' AS mark, 'INVOICE' AS kind, true AS incoming FROM public.tfai_sale_rows(p_company, '{INVOICE}', NULL) r WHERE r.open_minor > 0
    UNION ALL SELECT r.id, r.no, r.number, r.customer_id, r.customer, r.doc_date, r.currency, r.open_minor, 'B', CASE r.side WHEN 'INCOME' THEN 'INVOICE' ELSE 'BILL' END, r.side = 'INCOME' FROM public.tfai_bill_rows(p_company, NULL, NULL, NULL) r WHERE r.kind = 'BILL' AND r.open_minor > 0),
  i AS MATERIALIZED (SELECT l.line_id, v.*, CASE WHEN public.tfai_number_in(upper(regexp_replace(v.number, '[^0-9A-Za-z]', '', 'g')), v.customer, l.says) THEN 2 ELSE 0 END + CASE WHEN public.tfai_party_in(v.customer, l.says) THEN 1 ELSE 0 END AS score
      FROM l JOIN v ON v.incoming = l.incoming AND v.currency = l.currency AND v.open_minor = l.minor AND v.doc_date <= l.day + CASE v.mark WHEN 'I' THEN 0 ELSE 10 END WHERE NOT EXISTS (SELECT 1 FROM p WHERE p.line_id = l.line_id) AND coalesce(public.tfai_line_used(p_company, l.line_id), 'EXCHANGE_RATE') = 'EXCHANGE_RATE'),
  b AS (SELECT i.*, rank() OVER (PARTITION BY i.line_id ORDER BY i.score DESC) AS rl, rank() OVER (PARTITION BY i.id ORDER BY i.score DESC) AS ri FROM i),
  u AS (SELECT b.*, count(*) OVER (PARTITION BY b.line_id) AS nl, count(*) OVER (PARTITION BY b.id) AS ni FROM b WHERE b.rl = 1 AND b.ri = 1),
  d AS MATERIALIZED (SELECT * FROM public.tfai_owed(p_company)),
  q AS MATERIALIZED (SELECT l.line_id, d.*, rank() OVER (PARTITION BY l.line_id ORDER BY d.kind = 'DIVIDEND' AND coalesce(public.tfai_party_in(d.label, l.says), false) DESC, abs(l.day - d.day)) AS near FROM l JOIN d ON d.incoming = l.incoming AND d.minor = l.minor AND l.day BETWEEN d.lo AND d.hi AND (d.says IS NULL OR l.says ~* d.says) JOIN public.tfai_account a ON a.company_id = p_company AND a.id = l.bank_id AND a.kind = 'BANK'
      WHERE l.currency = 'CAD' AND NOT EXISTS (SELECT 1 FROM p WHERE p.line_id = l.line_id) AND NOT EXISTS (SELECT 1 FROM i WHERE i.line_id = l.line_id) AND coalesce(public.tfai_line_used(p_company, l.line_id), 'EXCHANGE_RATE') = 'EXCHANGE_RATE'),
  k AS (SELECT q.*, count(*) OVER (PARTITION BY q.line_id) AS nl, count(*) OVER (PARTITION BY q.kind, q.key, q.minor) AS nk FROM q WHERE q.near = 1),
  w AS MATERIALIZED (SELECT l.* FROM l WHERE l.account_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM p WHERE p.line_id = l.line_id) AND NOT EXISTS (SELECT 1 FROM i WHERE i.line_id = l.line_id) AND NOT EXISTS (SELECT 1 FROM q WHERE q.line_id = l.line_id)),
  m AS MATERIALIZED (SELECT x.line_id, o.line_id AS id, o.entry_no, o.entry_state, o.account, o.day, count(*) OVER (PARTITION BY x.line_id) AS nl, count(*) OVER (PARTITION BY o.line_id) AS nh
      FROM w x JOIN w o ON o.currency = x.currency AND o.minor = x.minor AND o.incoming <> x.incoming AND o.account_id <> x.account_id AND o.day BETWEEN x.day - 5 AND x.day + 5 WHERE public.tfai_booking_pairs(p_company, x.line_id, o.line_id))
  SELECT p.line_id, CASE WHEN p.nl = 1 AND p.nh = 1 THEN p.code END, p.kind, p.id, p.no, p.number, p.party_id, c.name, p.day FROM p LEFT JOIN public.tfai_trade_now(p_company, NULL) c ON c.id = p.party_id
  UNION ALL SELECT u.line_id, u.mark || u.no, u.kind, u.id, u.no, u.number, u.customer_id, u.customer, u.doc_date FROM u WHERE u.nl = 1 AND u.ni = 1
  UNION ALL SELECT k.line_id, CASE WHEN k.nl = 1 AND k.nk <= k.n THEN k.code END, k.kind, CASE k.kind WHEN 'WAGES' THEN k.key::uuid WHEN 'DIVIDEND' THEN split_part(k.key, '|', 1)::uuid END, k.no, k.label, NULL, NULL, k.day FROM k
  UNION ALL SELECT m.line_id, 'T' || m.entry_no, 'TRANSFER', m.id, m.entry_no::int, NULL, NULL, m.account, m.day FROM m WHERE m.nl = 1 AND m.nh = 1 AND m.entry_state = 'POSTED'
$fn$;
-- the words of a bank line as an entry may carry them
CREATE FUNCTION public.tfai_bank_says(p_text text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN coalesce(q.s, '') = '' OR public.tfai_text_has_sin(q.s) THEN 'Bank line' ELSE left(public.tfai_note_mask(q.s), 400) END FROM (SELECT left(public.tfai_clean_line(p_text), 400) AS s) q
$fn$;
-- the two lines of an entry that waits: the bank, and "To be clarified" against it
CREATE FUNCTION public.tfai_bank_waits(p_company uuid, p_user bigint, l record, p_value jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_build_object('kind', 'CLARIFY', 'date', l.day, 'description', public.tfai_bank_says(l.says), 'origin', 'PROGRAM', 'sources', jsonb_build_array(jsonb_build_object('kind', 'STATEMENT_LINE', 'id', l.line_id)), 'lines', jsonb_build_array(
    jsonb_strip_nulls(jsonb_build_object('account_id', l.account_id, CASE WHEN l.incoming THEN 'debit_minor' ELSE 'credit_minor' END, p_value -> 'cad') || CASE WHEN l.currency <> 'CAD' THEN (p_value -> 'rate') || jsonb_build_object('foreign_minor', l.minor) ELSE '{}'::jsonb END),
    jsonb_build_object('account_id', public.tfai_book_account(p_company, p_user, 'CLARIFY'), CASE WHEN l.incoming THEN 'credit_minor' ELSE 'debit_minor' END, p_value -> 'cad')));
END $fn$;

-- The payment a person recorded by hand is the bank line: one entry with two proofs. A line that waited under its own entry keeps that entry, and the payment moves into it.
CREATE FUNCTION public.tfai_settle_prove(p_company uuid, p_user bigint, y public.tfai_payment, p_line uuid) RETURNS public.tfai_payment LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; e public.tfai_entry; v_lines jsonb; v_links jsonb; v jsonb;
BEGIN
  SELECT * INTO l FROM public.tfai_bank_lines(p_company, ARRAY[p_line]) x;
  IF NOT FOUND OR (l.account_id, l.minor, l.incoming) IS DISTINCT FROM (y.account_id, y.amount_minor, public.tfai_settle_in(y.side, y.kind)) THEN PERFORM public.tfai_refuse('E-SETTLE-LINE', jsonb_build_object('reason', 'OTHER_LINE', 'line', p_line)); END IF;
  IF NOT l.counts THEN PERFORM public.tfai_refuse('E-LINE-UNCONFIRMED', '{"field": "line"}'); END IF;
  SELECT x.* INTO e FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = y.entry_no ORDER BY x.version_no DESC LIMIT 1;
  IF l.entry_no IS NULL THEN
    INSERT INTO public.tfai_entry_source (company_id, event, source_kind, source_id, entry_no, first_entry_id, line_no, linked_at) VALUES (p_company, 'BANK', 'STATEMENT_LINE', p_line::text, e.entry_no, e.id, NULL, public.tfai_clock());
  ELSE
    SELECT jsonb_agg(jsonb_strip_nulls(to_jsonb(q) - ARRAY['company_id', 'entry_id', 'line_no', 'debit_minor', 'credit_minor'] || CASE WHEN q.debit_minor > 0 THEN jsonb_build_object('debit_minor', q.debit_minor) ELSE jsonb_build_object('credit_minor', q.credit_minor) END) ORDER BY q.line_no) INTO v_lines FROM public.tfai_entry_line q WHERE q.company_id = p_company AND q.entry_id = e.id;
    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('entry_no', q.target_no, 'amount_minor', q.amount_minor, 'foreign_minor', q.foreign_minor, 'date', q.link_date)) ORDER BY q.link_no) INTO v_links FROM public.tfai_payment_link q WHERE q.company_id = p_company AND q.entry_id = e.id;
    PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', e.entry_no, 'version_no', e.version_no, 'void', true, 'reason', 'The bank line has an entry of its own; the payment stands there.'));
    v := public.tfai_entry_write(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('entry_no', l.entry_no, 'version_no', l.entry_version, 'reason', 'The bank line is payment ' || y.no || '.', 'kind', e.kind, 'date', e.entry_date, 'description', e.description, 'origin', e.origin, 'lines', v_lines, 'links', v_links)));
    INSERT INTO public.tfai_payment SELECT (z.r).* FROM (SELECT jsonb_populate_record(y, jsonb_build_object('version_no', y.version_no + 1, 'entry_no', l.entry_no, 'reason', 'Found on the bank statement.', 'set_by_id', p_user, 'set_at', public.tfai_clock())) AS r) z RETURNING * INTO y;
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'SETTLE_PROVED', 'settlement:' || y.id, jsonb_build_object('no', y.no, 'entry_no', y.entry_no, 'line', p_line));
  RETURN y;
END $fn$;

-- Books the confirmed bank lines of the own books: a line that was offered an invoice or a payment and accepted (p_take) becomes that; every other one waits as "To be clarified".
-- A line that could be a payment or an entry made by hand is not booked twice: it stays out until a person answers. p_seen: the person saw the offers. Called after the confirmations, never with amounts of an AI.
CREATE FUNCTION public.tfai_bank_book(p_company uuid, p_user bigint, p_lines uuid[], p_take jsonb, p_seen boolean) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_user bigint := coalesce(p_user, public.tfai_holder(p_company)); r record; c record; y public.tfai_payment; v_ask uuid[]; v_rows jsonb; v_next bigint; n int := 0;
BEGIN
  IF v_user IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) THEN RETURN 0; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT EXISTS (SELECT 1 FROM public.tfai_bank_lines(p_company, p_lines) l WHERE l.counts AND l.entry_state IS DISTINCT FROM 'POSTED') THEN RETURN public.tfai_bank_follow(p_company, p_user, p_lines); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_bank_lines(p_company, p_lines) l WHERE l.counts AND l.account_id IS NULL) THEN PERFORM public.tfai_chart_open(p_company, v_user); END IF;
  IF p_take IS NOT NULL AND p_take <> '{}'::jsonb THEN
    FOR r IN SELECT o.line_id, o.kind, o.code, o.id, o.customer_id, l.account_id, l.day, l.currency, l.minor, l.entry_no FROM public.tfai_settle_offers(p_company) o JOIN public.tfai_bank_lines(p_company, p_lines) l ON l.line_id = o.line_id WHERE l.counts AND o.code = p_take ->> o.line_id::text LOOP
      IF r.kind IN ('PAYMENT', 'REFUND') THEN
        SELECT * INTO y FROM public.tfai_settle_now(p_company) x WHERE x.id = r.id;
        PERFORM public.tfai_settle_prove(p_company, v_user, y, r.line_id); n := n + 1;
      ELSIF r.kind = 'BOOKING' THEN
        PERFORM public.tfai_booking_prove(p_company, v_user, r.id, r.line_id, NULL); n := n + 1;
      ELSIF r.kind = 'TRANSFER' THEN
        PERFORM public.tfai_booking_pair(p_company, v_user, r.line_id, r.id); n := n + 1;
      ELSIF r.kind IN ('WAGES', 'REMITTANCE', 'GST', 'DIVIDEND') THEN
        n := n + ((public.tfai_owed_take(p_company, v_user, r.line_id, r.code, NULL)).id IS NOT NULL)::int;
      ELSE
        y := NULL;
        SELECT * INTO c FROM public.tfai_settle_check(p_company, CASE r.kind WHEN 'BILL' THEN 'EXPENSE' ELSE 'INCOME' END, 'PAYMENT', jsonb_build_object('customer', r.customer_id, 'day', r.day, 'account', r.account_id, 'amount', public.tfai_minor_decimal(r.minor, r.currency), 'shares', jsonb_build_array(jsonb_build_object('invoice', r.id, 'amount', public.tfai_minor_decimal(r.minor, r.currency)))), y, r.line_id);
        CONTINUE WHEN c.faults <> '[]'::jsonb;  -- it waits as "To be clarified", and the page says what is missing
        PERFORM public.tfai_settle_write(p_company, v_user, CASE r.kind WHEN 'BILL' THEN 'EXPENSE' ELSE 'INCOME' END, 'PAYMENT', gen_random_uuid(), y, c.content, c.figures, c.entry, NULL, 'BANK', r.line_id, r.entry_no); n := n + 1;
      END IF;
    END LOOP;
  END IF;
  v_ask := ARRAY(SELECT DISTINCT o.line_id FROM public.tfai_settle_offers(p_company) o WHERE o.kind IN ('PAYMENT', 'REFUND', 'BOOKING') AND NOT (p_seen AND o.code IS NOT NULL));
  FOR r IN SELECT l.*, public.tfai_settle_value(p_company, l.line_id, l.currency, l.day, l.minor) AS value FROM public.tfai_bank_lines(p_company, p_lines) l WHERE l.counts AND l.entry_state = 'VOID' AND l.account_id IS NOT NULL AND NOT l.line_id = ANY (v_ask) LOOP  -- a line that was corrected and confirmed again
    CONTINUE WHEN r.value IS NULL;
    PERFORM public.tfai_entry_write(p_company, v_user, public.tfai_bank_waits(p_company, v_user, r, r.value) || jsonb_build_object('entry_no', r.entry_no, 'version_no', r.entry_version, 'reason', 'The bank line was confirmed again.')); n := n + 1;
  END LOOP;
  SELECT coalesce(max(e.entry_no), 0) INTO v_next FROM public.tfai_entry e WHERE e.company_id = p_company;
  SELECT jsonb_agg(jsonb_build_object('id', gen_random_uuid(), 'entry_no', v_next + q.k, 'period_id', q.period_id, 'day', q.day, 'says', public.tfai_bank_says(q.says), 'line_id', q.line_id, 'account_id', q.account_id, 'incoming', q.incoming, 'cad', q.value -> 'cad', 'minor', CASE WHEN q.currency <> 'CAD' THEN q.minor END,
           'currency', q.value #> '{rate,currency}', 'rate', q.value #> '{rate,rate}', 'rate_source', q.value #> '{rate,rate_source}')) INTO v_rows
    FROM (SELECT z.*, row_number() OVER (ORDER BY z.day, z.statement_id, z.line_no) AS k FROM (SELECT l.*, b.period_id, public.tfai_settle_value(p_company, l.line_id, l.currency, l.day, l.minor) AS value FROM public.tfai_bank_lines(p_company, p_lines) l JOIN public.tfai_book_years(p_company) b ON l.day BETWEEN b.start_date AND b.end_date
             WHERE l.counts AND l.entry_no IS NULL AND l.account_id IS NOT NULL AND NOT l.line_id = ANY (v_ask)) z WHERE z.value IS NOT NULL) q;
  IF v_rows IS NOT NULL THEN  -- thousands of lines at once, so set by set
    INSERT INTO public.tfai_entry (company_id, id, entry_no, version_no, period_id, entry_date, kind, state, origin, description, line_count, total_minor, recorded_by_id, recorded_at)
    SELECT p_company, x.id, x.entry_no, 1, x.period_id, x.day, 'CLARIFY', 'POSTED', 'PROGRAM', x.says, 2, x.cad, v_user, public.tfai_clock() FROM jsonb_to_recordset(v_rows) x (id uuid, entry_no bigint, period_id uuid, day date, says text, cad bigint) ORDER BY x.entry_no;
    INSERT INTO public.tfai_entry_line (company_id, entry_id, line_no, account_id, debit_minor, credit_minor, foreign_minor, currency, rate, rate_source)
    SELECT p_company, x.id, 1, x.account_id, CASE WHEN x.incoming THEN x.cad ELSE 0 END, CASE WHEN x.incoming THEN 0 ELSE x.cad END, x.minor, x.currency, x.rate, x.rate_source FROM jsonb_to_recordset(v_rows) x (id uuid, account_id uuid, incoming boolean, cad bigint, minor bigint, currency text, rate numeric, rate_source text);
    INSERT INTO public.tfai_entry_line (company_id, entry_id, line_no, account_id, debit_minor, credit_minor)
    SELECT p_company, x.id, 2, w.id, CASE WHEN x.incoming THEN 0 ELSE x.cad END, CASE WHEN x.incoming THEN x.cad ELSE 0 END FROM jsonb_to_recordset(v_rows) x (id uuid, incoming boolean, cad bigint) CROSS JOIN (SELECT public.tfai_book_account(p_company, v_user, 'CLARIFY') AS id) w;
    INSERT INTO public.tfai_entry_source (company_id, event, source_kind, source_id, entry_no, first_entry_id, line_no, linked_at) SELECT p_company, 'BANK', 'STATEMENT_LINE', x.line_id, x.entry_no, x.id, 1, public.tfai_clock() FROM jsonb_to_recordset(v_rows) x (id uuid, entry_no bigint, line_id text);
    SET CONSTRAINTS public.tfai_entry_whole, public.tfai_entry_line_whole IMMEDIATE;
    SET CONSTRAINTS public.tfai_entry_whole, public.tfai_entry_line_whole DEFERRED;
    n := n + jsonb_array_length(v_rows);
    PERFORM public.tfai_audit(p_company, v_user, 'BANK_LINES_BOOKED', 'book', jsonb_build_object('lines', jsonb_array_length(v_rows), 'number', v_next + 1, 'until', v_next + jsonb_array_length(v_rows)));
  END IF;
  RETURN n + public.tfai_bank_follow(p_company, p_user, p_lines);
END $fn$;
-- what is known of booked lines already: a payment that was matched to what is owed, a line without an invoice and its account, a security that was bought or sold
CREATE FUNCTION public.tfai_bank_follow(p_company uuid, p_user bigint, p_lines uuid[]) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN public.tfai_owed_lines(p_company, p_user, p_lines) + public.tfai_line_costs(p_company, p_user, p_lines) + public.tfai_invest_book(p_company, p_user);
END $fn$;
-- a line that was corrected no longer counts: its waiting entry leaves the books until the line is confirmed again
CREATE FUNCTION public.tfai_bank_unbook(p_company uuid, p_user bigint, p_lines uuid[]) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  FOR r IN SELECT l.entry_no, l.entry_version FROM public.tfai_bank_lines(p_company, p_lines, true) l JOIN public.tfai_entry e ON e.company_id = p_company AND e.entry_no = l.entry_no AND e.version_no = l.entry_version
      WHERE l.entry_state = 'POSTED' AND NOT l.counts AND (e.kind = 'CLARIFY' OR public.tfai_line_trade(p_company, l.line_id)) LOOP
    PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', r.entry_no, 'version_no', r.entry_version, 'void', true, 'reason', 'The bank line was corrected.'));
  END LOOP;
  PERFORM public.tfai_invest_book(p_company, p_user);  -- the average cost of later sales follows
END $fn$;
-- the daily run: lines that waited for a rate, and lines confirmed in another way; and the year-end entries that are taken back on the first day of a year that was opened since
CREATE FUNCTION public.tfai_bank_due() RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c uuid;
BEGIN
  FOR c IN SELECT DISTINCT b.company_id FROM public.tfai_book b JOIN public.tfai_company k ON k.id = b.company_id WHERE b.source = 'OWN' AND NOT public.tfai_change_fresh(b.company_id) ORDER BY 1 LOOP
    BEGIN PERFORM public.tfai_bank_book(c, NULL, NULL, '{}', false);
    EXCEPTION WHEN OTHERS THEN PERFORM public.tfai_log_put(c, 'FAULT', 'E-CALENDAR', 'SYSTEM', false, 'The daily run could not book the confirmed bank lines (' || SQLSTATE || ').', 'calendar', NULL, NULL);
    END;
    BEGIN PERFORM public.tfai_year_end_due(c);
    EXCEPTION WHEN OTHERS THEN PERFORM public.tfai_log_put(c, 'FAULT', 'E-CALENDAR', 'SYSTEM', false, 'The daily run could not take the year-end entries back (' || SQLSTATE || ').', 'calendar', NULL, NULL);
    END;
  END LOOP;
END $fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
