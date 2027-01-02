-- Step 7, block 7.2 (TFAI-DEC-NEXT-007, OD-186 to OD-188): what happens to quotes, invoices, credit notes and plans. Issuing is one step: number, row, entry and paper are stored together, or nothing is.
-- Nothing here is sent or paid: the person writes the mail in their own mailbox and marks the day.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- the rhythm of a plan
-- The next days on which a plan makes a draft: counted from its first day, so that the 31st becomes the last day of a shorter month and the 31st again after it. Days before the start and during a
-- pause are left out; a day that was used is never used again, also when its draft was deleted. Without p_to: only the next one.
CREATE FUNCTION public.tfai_sale_plan_days(p_company uuid, p_plan uuid, p_content jsonb, p_to date, p_max int) RETURNS SETOF date LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_first date := (p_content ->> 'first')::date; v_every int := (p_content ->> 'every')::int; v_unit text := p_content ->> 'unit'; v_floor date; v_used int; v_to date; k_from int; k_to int;
  v_short int := CASE v_unit WHEN 'DAY' THEN 1 WHEN 'WEEK' THEN 7 WHEN 'MONTH' THEN 28 ELSE 365 END; v_long int := CASE v_unit WHEN 'DAY' THEN 1 WHEN 'WEEK' THEN 7 WHEN 'MONTH' THEN 31 ELSE 366 END;
BEGIN
  IF v_first IS NULL OR v_every IS NULL OR v_unit IS NULL THEN RETURN; END IF;
  SELECT greatest(max(d.plan_day), v_first - 1, (SELECT max(e.day) - 1 FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.document_id = p_plan AND e.event IN ('STARTED', 'RESUMED'))), count(*) INTO v_floor, v_used
    FROM public.tfai_sale_document d WHERE d.company_id = p_company AND d.from_id = p_plan AND d.plan_day IS NOT NULL;
  v_to := least(coalesce(p_to, v_floor + v_every * v_long + 1), CASE WHEN p_content ->> 'end_kind' = 'DAY' THEN (p_content ->> 'end_day')::date END);
  k_from := greatest(0, (v_floor - v_first) / (v_every * v_long) - 1); k_to := (v_to - v_first) / (v_every * v_short) + 1;
  RETURN QUERY SELECT q.d FROM (SELECT CASE v_unit WHEN 'DAY' THEN v_first + n * v_every WHEN 'WEEK' THEN v_first + n * v_every * 7 ELSE (v_first + make_interval(months => n * v_every * CASE v_unit WHEN 'YEAR' THEN 12 ELSE 1 END))::date END AS d FROM generate_series(k_from, k_to) n) q
    WHERE q.d > v_floor AND q.d <= v_to ORDER BY q.d LIMIT least(CASE WHEN p_to IS NULL THEN 1 ELSE p_max END, CASE WHEN p_content ->> 'end_kind' = 'COUNT' THEN greatest(0, (p_content ->> 'end_count')::int - v_used) END);
END $fn$;

-- ---- the papers as they stand now. The state is never stored: it follows from what happened, from the days and from the amounts.
CREATE FUNCTION public.tfai_sale_rows(p_company uuid, p_kinds text[], p_id uuid) RETURNS TABLE (id uuid, kind text, no int, from_id uuid, plan_day date, origin text, created_by_id bigint, created_at timestamptz, version_no int, content jsonb, figures jsonb, customer_id uuid,
    customer text, doc_date date, end_date date, currency text, total_minor bigint, set_origin text, set_by_id bigint, set_at timestamptz, number text, papers int, paper_event int, entry_no bigint, issued_by_id bigint, issued_at timestamptz, sent_on date, reminded_on date, answer text, answered_on date, act text, act_day date,
    credited_minor bigint, paid_minor bigint, written_minor bigint, open_minor bigint, paid_on date, made_id uuid, next_day date, state text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH d AS MATERIALIZED (SELECT x.* FROM public.tfai_sale_document x WHERE x.company_id = p_company AND x.kind = ANY (p_kinds) AND (p_id IS NULL OR x.id = p_id)
        AND NOT EXISTS (SELECT 1 FROM public.tfai_sale_event z WHERE z.company_id = p_company AND z.document_id = x.id AND z.event = 'DELETED')),
  v AS MATERIALIZED (SELECT DISTINCT ON (z.document_id) z.* FROM public.tfai_sale_version z JOIN d ON d.id = z.document_id WHERE z.company_id = p_company ORDER BY z.document_id, z.version_no DESC),
  e AS MATERIALIZED (SELECT z.document_id, max(z.number) FILTER (WHERE z.event IN ('OPENED', 'ISSUED')) AS number, count(z.number)::int AS papers, max(z.event_no) FILTER (WHERE z.number IS NOT NULL) AS paper_event, max((z.data ->> 'entry_no')::bigint) FILTER (WHERE z.event = 'ISSUED') AS entry_no,
               max(z.by_id) FILTER (WHERE z.event IN ('OPENED', 'ISSUED')) AS by_id, max(z.at) FILTER (WHERE z.event IN ('OPENED', 'ISSUED')) AS at, max(z.day) FILTER (WHERE z.event = 'SENT') AS sent_on, max(z.day) FILTER (WHERE z.event = 'REMINDED') AS reminded_on,
               max(z.event_no) FILTER (WHERE z.event IN ('ACCEPTED', 'DECLINED')) AS answer_event, max(z.event_no) FILTER (WHERE z.event IN ('STARTED', 'PAUSED', 'RESUMED', 'ENDED')) AS act_event FROM public.tfai_sale_event z JOIN d ON d.id = z.document_id WHERE z.company_id = p_company GROUP BY z.document_id),
  k AS MATERIALIZED (SELECT x.* FROM public.tfai_book_links(p_company, ARRAY(SELECT e.entry_no FROM e WHERE e.entry_no IS NOT NULL)) x),
  b AS MATERIALIZED (SELECT x.target_no, sum(x.minor) AS back, max(x.day) AS day FROM public.tfai_book_links(p_company, ARRAY(SELECT k.entry_no FROM k WHERE k.kind = 'WRITE_OFF')) x GROUP BY x.target_no),  -- paid after it was written off
  w AS MATERIALIZED (SELECT k.target_no, sum(k.minor) AS closed, coalesce(sum(k.minor) FILTER (WHERE k.kind = 'PAYMENT'), 0) + coalesce(sum(b.back), 0) AS paid, coalesce(sum(k.minor) FILTER (WHERE k.kind = 'WRITE_OFF'), 0) - coalesce(sum(b.back), 0) AS written,
               greatest(max(k.day) FILTER (WHERE k.kind = 'PAYMENT'), max(b.day)) AS paid_on FROM k LEFT JOIN b ON b.target_no = k.entry_no AND k.kind = 'WRITE_OFF' GROUP BY k.target_no),
  m AS MATERIALIZED (SELECT c.from_id, sum(w.total_minor)::bigint AS credited, (array_agg(c.id ORDER BY c.no DESC) FILTER (WHERE c.kind = 'INVOICE' AND c.plan_day IS NULL))[1] AS made_id FROM public.tfai_sale_document c
               LEFT JOIN public.tfai_sale_version w ON w.company_id = p_company AND w.document_id = c.id AND w.version_no = 1 AND c.kind = 'CREDIT_NOTE'
              WHERE c.company_id = p_company AND c.from_id IN (SELECT d.id FROM d) AND NOT EXISTS (SELECT 1 FROM public.tfai_sale_event z WHERE z.company_id = p_company AND z.document_id = c.id AND z.event = 'DELETED') GROUP BY c.from_id),
  c AS MATERIALIZED (SELECT x.id, x.name FROM public.tfai_trade_now(p_company, 'CUSTOMER') x),
  q AS (SELECT d.id, d.kind, d.no, d.from_id, d.plan_day, d.origin, d.created_by_id, d.created_at, v.version_no, v.content, v.figures, v.customer_id, coalesce(p.data #>> '{paper,sale,customer,name}', c.name) AS customer, v.doc_date, v.end_date, v.currency, v.total_minor, v.origin AS set_origin, v.set_by_id, v.set_at,
               e.number, coalesce(e.papers, 0) AS papers, e.paper_event, e.entry_no, e.by_id AS issued_by_id, e.at AS issued_at, e.sent_on, e.reminded_on, a.event AS answer, a.day AS answered_on, s.event AS act, s.day AS act_day, coalesce(m.credited, 0) AS credited_minor,
               CASE WHEN d.kind = 'INVOICE' THEN coalesce(w.paid, 0) ELSE 0 END::bigint AS paid_minor, CASE WHEN d.kind = 'INVOICE' THEN coalesce(w.written, 0) ELSE 0 END::bigint AS written_minor,
               CASE WHEN d.kind = 'INVOICE' AND e.number IS NOT NULL THEN v.total_minor - coalesce(w.closed, 0) ELSE 0 END::bigint AS open_minor, CASE WHEN d.kind = 'INVOICE' AND v.total_minor <= w.closed THEN w.paid_on END AS paid_on, m.made_id,
               CASE WHEN d.kind = 'PLAN' AND s.event IS DISTINCT FROM 'ENDED' THEN (SELECT z.z FROM public.tfai_sale_plan_days(p_company, d.id, v.content, NULL, 1) z (z)) END AS next_day
          FROM d JOIN v ON v.document_id = d.id LEFT JOIN e ON e.document_id = d.id LEFT JOIN m ON m.from_id = d.id LEFT JOIN c ON c.id = v.customer_id LEFT JOIN w ON w.target_no = e.entry_no
          LEFT JOIN public.tfai_sale_event p ON p.company_id = p_company AND p.document_id = d.id AND p.event_no = e.paper_event
          LEFT JOIN public.tfai_sale_event a ON a.company_id = p_company AND a.document_id = d.id AND a.event_no = e.answer_event AND a.version_no = v.version_no  -- an answer counts for the version that the customer saw
          LEFT JOIN public.tfai_sale_event s ON s.company_id = p_company AND s.document_id = d.id AND s.event_no = e.act_event)
  SELECT q.*, CASE WHEN q.kind = 'PLAN' THEN CASE WHEN q.act IS NULL THEN 'DRAFT' WHEN q.act = 'ENDED' OR q.next_day IS NULL THEN 'ENDED' WHEN q.act = 'PAUSED' THEN 'PAUSED' ELSE 'ACTIVE' END
                   WHEN q.number IS NULL THEN 'DRAFT' WHEN q.kind = 'CREDIT_NOTE' THEN 'ISSUED'
                   WHEN q.kind = 'QUOTE' THEN CASE WHEN q.made_id IS NOT NULL THEN 'CONVERTED' WHEN q.answer IS NOT NULL THEN q.answer WHEN q.end_date < public.tfai_today() THEN 'EXPIRED' ELSE 'OPEN' END
                   WHEN q.credited_minor >= q.total_minor THEN 'CREDITED' WHEN q.open_minor <= 0 THEN CASE WHEN q.written_minor > 0 THEN 'WRITTEN_OFF' ELSE 'PAID' END
                   WHEN q.end_date < public.tfai_today() THEN 'OVERDUE' WHEN q.paid_minor > 0 THEN 'PARTLY_PAID' ELSE 'ISSUED' END FROM q
$fn$;

-- ---- storing
CREATE FUNCTION public.tfai_sale_write(p_company uuid, p_user bigint, p_kind text, p_id uuid, p_new uuid, p_from uuid, p_plan_day date, p_content jsonb, p_figures jsonb, p_origin text) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid := p_id; n int;
BEGIN
  IF v_id IS NULL THEN
    v_id := coalesce(p_new, gen_random_uuid());
    SELECT coalesce(max(x.no), 0) + 1 INTO n FROM public.tfai_sale_document x WHERE x.company_id = p_company AND x.kind = p_kind;
    INSERT INTO public.tfai_sale_document (company_id, id, kind, no, from_id, plan_day, origin, created_by_id, created_at) VALUES (p_company, v_id, p_kind, n, p_from, p_plan_day, p_origin, p_user, public.tfai_clock());
  END IF;
  INSERT INTO public.tfai_sale_version (company_id, document_id, version_no, content, figures, customer_id, doc_date, end_date, currency, total_minor, origin, set_by_id, set_at)
  VALUES (p_company, v_id, (SELECT coalesce(max(x.version_no), 0) + 1 FROM public.tfai_sale_version x WHERE x.company_id = p_company AND x.document_id = v_id), p_content, p_figures, (p_content ->> 'customer')::uuid, coalesce(p_content ->> 'date', p_content ->> 'first')::date,
    coalesce(p_content ->> 'until', p_content ->> 'due', p_content ->> 'end_day')::date, p_figures ->> 'currency', (p_figures ->> 'total')::bigint, p_origin, p_user, public.tfai_clock());
  RETURN v_id;
END $fn$;
CREATE FUNCTION public.tfai_sale_event_put(p_company uuid, p_user bigint, p_id uuid, p_event text, p_number text, p_day date, p_data jsonb) RETURNS void LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  INSERT INTO public.tfai_sale_event (company_id, document_id, event_no, event, version_no, number, day, data, by_id, at)
  VALUES (p_company, p_id, (SELECT coalesce(max(x.event_no), 0) + 1 FROM public.tfai_sale_event x WHERE x.company_id = p_company AND x.document_id = p_id), p_event, (SELECT max(x.version_no) FROM public.tfai_sale_version x WHERE x.company_id = p_company AND x.document_id = p_id), p_number, p_day, coalesce(p_data, '{}'::jsonb), p_user, public.tfai_clock())
$fn$;
CREATE FUNCTION public.tfai_sale_lock(p_company uuid) RETURNS void LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT pg_advisory_xact_lock(hashtextextended('tfai-sale:' || p_company, 0)) $fn$;

-- The PDF is made from the paper that was fixed with the number, by the agent or the store, and never a second time once it is there. Without an answer of the PDF service the invoice stands all the same.
CREATE FUNCTION public.tfai_sale_output(p_company uuid, p_user bigint, p_id uuid) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; e public.tfai_sale_event; per public.tfai_fiscal_period; v_name text;
BEGIN
  SELECT * INTO r FROM public.tfai_sale_rows(p_company, '{QUOTE,INVOICE,CREDIT_NOTE}', p_id) x;
  SELECT * INTO e FROM public.tfai_sale_event x WHERE x.company_id = p_company AND x.document_id = p_id AND x.event_no = r.paper_event;
  IF e.event_no IS NULL THEN RETURN; END IF;
  per := public.tfai_fiscal_period_at(p_company, r.doc_date);
  v_name := r.number || CASE WHEN r.papers > 1 THEN '-v' || r.papers ELSE '' END;
  PERFORM public.tfai_output_order(p_company, p_user, CASE r.kind WHEN 'QUOTE' THEN 'SALE_QUOTE' WHEN 'INVOICE' THEN 'SALE_INVOICE' ELSE 'SALE_CREDIT' END, extract(year FROM r.doc_date)::int, v_name, e.data -> 'paper', per.id);
END $fn$;
CREATE FUNCTION public.tfai_sale_output_now(p_company uuid, p_number text, p_papers int, p_kind text) RETURNS public.tfai_output LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT o FROM public.tfai_output o WHERE o.company_id = p_company AND o.report = CASE p_kind WHEN 'QUOTE' THEN 'SALE_QUOTE' WHEN 'INVOICE' THEN 'SALE_INVOICE' ELSE 'SALE_CREDIT' END AND o.variant = p_number || CASE WHEN p_papers > 1 THEN '-v' || p_papers ELSE '' END ORDER BY o.version_no DESC, o.requested_at DESC LIMIT 1
$fn$;

-- The entry of an invoice or a credit note: what the customer owes, the income of each account, the discount and each tax apart. In another currency every line carries its amount and the rate.
CREATE FUNCTION public.tfai_sale_entry(p_company uuid, p_user bigint, p_id uuid, p_kind text, p_number text, p_customer text, p_day date, p_figures jsonb, p_of uuid) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_cad jsonb := CASE WHEN p_figures ? 'cad' THEN p_figures -> 'cad' ELSE p_figures END; v_foreign boolean := p_figures ? 'cad'; v_total bigint := (v_cad ->> 'total')::bigint; v_left bigint; v_whole numeric := (p_figures ->> 'total')::numeric; v_part numeric; v_rest bigint := 0; v_open bigint; v_differs bigint := 0; v_target bigint; r record; v_exchange uuid; v_lines jsonb; v_owed uuid; v_deposit uuid; v_sales uuid; v_less uuid; v_hst uuid; v_other uuid; v_rate jsonb := '{}';
  v_entry jsonb; v_debit text := CASE p_kind WHEN 'INVOICE' THEN 'debit_minor' ELSE 'credit_minor' END; v_credit text := CASE p_kind WHEN 'INVOICE' THEN 'credit_minor' ELSE 'debit_minor' END;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  v_owed := public.tfai_book_account(p_company, p_user, 'RECEIVABLE'); v_sales := public.tfai_book_account(p_company, p_user, 'SALES');
  IF (p_figures ->> 'discount')::numeric > 0 THEN v_less := public.tfai_book_account(p_company, p_user, 'DISCOUNT'); END IF;
  IF (p_figures ->> 'gst')::numeric > 0 THEN v_hst := public.tfai_book_account(p_company, p_user, 'HST'); END IF;
  IF (p_figures ->> 'tax')::numeric > (p_figures ->> 'gst')::numeric THEN v_other := public.tfai_book_account(p_company, p_user, 'OTHER_TAX'); END IF;
  v_left := v_total; v_part := v_whole;
  IF p_of IS NOT NULL THEN  -- read under the lock of the ledger, so that a payment of this moment counts. What is more than the customer still owes stays with the customer as a credit
    SELECT x.entry_no, x.open_minor, x.written_minor, x.number INTO r FROM public.tfai_sale_rows(p_company, '{INVOICE}', p_of) x;
    IF r.written_minor > 0 THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', 'WRITTEN_OFF', 'number', r.number)); END IF;
    v_target := r.entry_no; v_part := least(v_whole, greatest(0, r.open_minor));
    v_open := greatest(0, coalesce(public.tfai_entry_open(p_company, v_target, '9999-12-31'), 0));
    v_left := CASE WHEN v_part = r.open_minor THEN v_open ELSE least(v_open, round(v_total * v_part / v_whole)) END;
    IF v_part < v_whole THEN v_rest := round(v_total * (v_whole - v_part) / v_whole); v_deposit := public.tfai_book_account(p_company, p_user, 'DEPOSIT'); END IF;
    v_differs := v_total - v_left - v_rest;  -- a cent of the conversion, never one of the invoice
    IF v_differs <> 0 THEN v_exchange := public.tfai_book_account(p_company, p_user, 'EXCHANGE'); END IF;
  END IF;
  IF v_foreign THEN v_rate := jsonb_build_object('currency', p_figures ->> 'currency', 'rate', v_cad ->> 'rate', 'rate_source', CASE v_cad ->> 'from' WHEN 'OWN' THEN 'OWN' ELSE 'BANK_OF_CANADA' END); END IF;
  WITH l AS (
    SELECT 1 AS k, 0::bigint AS n, v_owed AS account, v_debit AS side, v_left AS amount, CASE WHEN v_foreign THEN v_part END AS other, NULL::text AS code, NULL::text AS tag
    UNION ALL SELECT 2, 0, v_deposit, v_debit, v_rest, CASE WHEN v_foreign THEN v_whole - v_part END, NULL, NULL WHERE v_rest > 0
    UNION ALL SELECT 6, 0, v_exchange, CASE WHEN v_differs > 0 THEN v_debit ELSE v_credit END, abs(v_differs), NULL, NULL, NULL WHERE v_differs <> 0
    UNION ALL SELECT 3, z.n, coalesce(public.tfai_uuid(z.value ->> 'account'), v_sales), v_credit, (z.value ->> 'gross')::bigint, CASE WHEN v_foreign THEN (p_figures #>> ARRAY['parts', (z.n - 1)::text, 'gross'])::numeric END, NULL, z.value ->> 'tag' FROM jsonb_array_elements(v_cad -> 'parts') WITH ORDINALITY z (value, n)
    UNION ALL SELECT 4, min(z.n), v_less, v_debit, sum((z.value ->> 'discount')::numeric)::bigint, CASE WHEN v_foreign THEN sum((p_figures #>> ARRAY['parts', (z.n - 1)::text, 'discount'])::numeric) END, NULL, z.value ->> 'tag' FROM jsonb_array_elements(v_cad -> 'parts') WITH ORDINALITY z (value, n) GROUP BY z.value ->> 'tag'
    UNION ALL SELECT 5, z.n, CASE WHEN z.value ->> 'code' ~ '^(GST|HST)' THEN v_hst ELSE v_other END, v_credit, (z.value ->> 'tax')::bigint, CASE WHEN v_foreign THEN (p_figures #>> ARRAY['taxes', (z.n - 1)::text, 'tax'])::numeric END, z.value ->> 'code', NULL FROM jsonb_array_elements(v_cad -> 'taxes') WITH ORDINALITY z (value, n))
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account_id', l.account, l.side, l.amount, 'tax_code', l.code, 'tag', l.tag, 'party', left(p_customer, 200)) || CASE WHEN v_foreign AND l.other > 0 THEN v_rate || jsonb_build_object('foreign_minor', l.other::bigint) ELSE '{}'::jsonb END) ORDER BY l.k, l.n) INTO v_lines FROM l WHERE l.amount > 0;
  v_entry := public.tfai_entry_write(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('kind', p_kind, 'date', p_day, 'description', CASE p_kind WHEN 'INVOICE' THEN 'Invoice ' ELSE 'Credit note ' END || p_number, 'lines', v_lines,
    'sources', jsonb_build_array(jsonb_build_object('kind', 'CUSTOMER_INVOICE', 'id', p_id)), 'links', CASE WHEN v_target IS NOT NULL AND v_left > 0 AND v_part > 0 THEN jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('entry_no', v_target, 'amount_minor', v_left, 'foreign_minor', CASE WHEN v_foreign THEN v_part::bigint END, 'date', p_day))) END)));
  RETURN (v_entry ->> 'entry_no')::bigint;
END $fn$;

-- Number, row among the customer invoices, entry and paper: one step for an invoice and for a credit note.
CREATE FUNCTION public.tfai_sale_book(p_company uuid, p_user bigint, p_id uuid, p_kind text, p_content jsonb, p_figures jsonb, p_of jsonb, p_of_id uuid) RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_day date := (p_content ->> 'date')::date; per public.tfai_fiscal_period; v_number text; v_name text; v_paper jsonb; v_sha text; v_sign int := CASE p_kind WHEN 'INVOICE' THEN 1 ELSE -1 END; v_entry bigint;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-output:' || p_company, 0));  -- the PDF is ordered last, its lock comes before that of the ledger (docs/design/TFAI_Lock_Order.json)
  per := public.tfai_fiscal_period_at(p_company, v_day);
  v_number := public.tfai_invoice_number_give(p_company, p_user, p_id, 'INCOME', per, p_figures ->> 'currency', NULL, true);
  v_paper := public.tfai_sale_paper(p_company, p_kind, p_content, p_figures, v_number, p_of);
  v_name := v_paper #>> '{sale,customer,name}';
  v_sha := encode(sha256(convert_to(v_paper::text, 'UTF8')), 'hex');
  INSERT INTO public.tfai_customer_invoice (company_id, id, source_id, made_id, customer, customer_key, document_number, number_key, issue_date, due_date, currency, subtotal_minor, tax_minor, total_minor, lines, source_sha256, values_sha256, value_refs, registered_by_id, registered_at)
  VALUES (p_company, p_id, p_id, p_id, v_name, public.tfai_supplier_key(v_name), v_number, public.tfai_supplier_key(v_number), v_day, (p_content ->> 'due')::date, p_figures ->> 'currency', v_sign * ((p_figures ->> 'subtotal')::bigint - (p_figures ->> 'discount')::bigint), v_sign * (p_figures ->> 'gst')::bigint,
    v_sign * (p_figures ->> 'total')::bigint, (SELECT coalesce(jsonb_agg(jsonb_build_object('line', z.n::text, 'description', left(concat_ws(': ', z.value ->> 'name', z.value ->> 'description'), 500),
      'amount_minor', v_sign * ((p_figures #>> ARRAY['lines', (z.n - 1)::text, 'amount'])::bigint - (p_figures #>> ARRAY['lines', (z.n - 1)::text, 'discount'])::bigint)) ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements(p_content -> 'lines') WITH ORDINALITY z (value, n)), v_sha, v_sha, '{}', p_user, public.tfai_clock());
  INSERT INTO public.tfai_invoice_mark (company_id, source_id, mark, marked_by_id, marked_at) VALUES (p_company, p_id, 'ACCEPTED', p_user, public.tfai_clock());
  v_entry := public.tfai_sale_entry(p_company, p_user, p_id, p_kind, v_number, v_name, v_day, p_figures, p_of_id);
  PERFORM public.tfai_sale_event_put(p_company, p_user, p_id, 'ISSUED', v_number, v_day, jsonb_build_object('paper', v_paper, 'entry_no', v_entry));
  PERFORM public.tfai_sale_output(p_company, p_user, p_id);
  RETURN v_number;
END $fn$;

-- ---- credit notes
-- p_amount is spread over what is left in proportion, so that the parts always add up to it and never exceed what is left.
CREATE FUNCTION public.tfai_sale_spread(p_left numeric[], p_amount numeric) RETURNS numeric[] LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT coalesce(sum(x), 0) AS r FROM unnest(p_left) x), z AS (SELECT u.n, u.x, sum(u.x) OVER (ORDER BY u.n) AS run FROM unnest(p_left) WITH ORDINALITY u (x, n))
  SELECT array_agg(CASE WHEN s.r = 0 THEN 0 ELSE round(p_amount * z.run / s.r) - round(p_amount * (z.run - z.x) / s.r) END ORDER BY z.n) FROM z CROSS JOIN s
$fn$;
-- The figures of a credit over p_amount (all taxes included) of an invoice, at the rate of the invoice. The first credit over the whole invoice is its mirror, line by line.
CREATE FUNCTION public.tfai_sale_credit_figures(p_company uuid, r record, p_amount numeric) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE f jsonb := r.figures; b jsonb; g jsonb; nt int := jsonb_array_length(r.figures -> 'taxes'); np int := jsonb_array_length(r.figures -> 'parts'); v_left numeric[]; v_got numeric[]; v_taxes jsonb; v_parts jsonb; v_net numeric; v_gst numeric; v_tax numeric; v_total numeric := p_amount; k int; v_out jsonb;
BEGIN
  IF r.credited_minor = 0 AND p_amount = r.total_minor THEN RETURN f; END IF;
  FOREACH k IN ARRAY CASE WHEN f ? 'cad' THEN ARRAY[1, 2] ELSE ARRAY[1] END LOOP
    b := CASE k WHEN 1 THEN f ELSE f -> 'cad' END;
    SELECT array_agg(q.x ORDER BY q.k, q.n) INTO v_left FROM (
      SELECT 1 AS k, z.n, (z.value ->> 'tax')::numeric - coalesce((SELECT sum((y.value ->> 'tax')::numeric) FROM public.tfai_sale_document d JOIN public.tfai_sale_version v ON v.company_id = d.company_id AND v.document_id = d.id
                CROSS JOIN LATERAL jsonb_array_elements(CASE k WHEN 1 THEN v.figures -> 'taxes' ELSE v.figures #> '{cad,taxes}' END) y WHERE d.company_id = p_company AND d.from_id = r.id AND d.kind = 'CREDIT_NOTE' AND y.value ->> 'code' = z.value ->> 'code'), 0) AS x
        FROM jsonb_array_elements(b -> 'taxes') WITH ORDINALITY z (value, n)
      UNION ALL SELECT 2, z.n, (z.value ->> 'gross')::numeric - (z.value ->> 'discount')::numeric - coalesce((SELECT sum((y.value ->> 'gross')::numeric - (y.value ->> 'discount')::numeric) FROM public.tfai_sale_document d JOIN public.tfai_sale_version v ON v.company_id = d.company_id AND v.document_id = d.id
                CROSS JOIN LATERAL jsonb_array_elements(CASE k WHEN 1 THEN v.figures -> 'parts' ELSE v.figures #> '{cad,parts}' END) y
               WHERE d.company_id = p_company AND d.from_id = r.id AND d.kind = 'CREDIT_NOTE' AND y.value ->> 'account' IS NOT DISTINCT FROM z.value ->> 'account' AND y.value ->> 'tag' IS NOT DISTINCT FROM z.value ->> 'tag'), 0)
        FROM jsonb_array_elements(b -> 'parts') WITH ORDINALITY z (value, n)) q;
    IF k = 2 THEN  -- the last credit takes every cent that is left; one before it the amount at the rate of the invoice
      v_total := CASE WHEN p_amount = r.total_minor - r.credited_minor THEN (SELECT sum(x) FROM unnest(v_left) x) ELSE least((SELECT sum(x) FROM unnest(v_left) x), round(p_amount * (b ->> 'total')::numeric / r.total_minor)) END;
    END IF;
    v_got := public.tfai_sale_spread(v_left, v_total);
    SELECT coalesce(jsonb_agg(z.value || jsonb_build_object('tax', v_got[z.n]) || CASE k WHEN 1 THEN jsonb_build_object('base', round((z.value ->> 'base')::numeric * p_amount / r.total_minor)) ELSE '{}'::jsonb END ORDER BY z.n), '[]'::jsonb), coalesce(sum(v_got[z.n]), 0), coalesce(sum(v_got[z.n]) FILTER (WHERE z.value ->> 'code' ~ '^(GST|HST)'), 0)
      INTO v_taxes, v_tax, v_gst FROM jsonb_array_elements(b -> 'taxes') WITH ORDINALITY z (value, n);
    SELECT coalesce(jsonb_agg(z.value || jsonb_build_object('gross', v_got[nt + z.n], 'discount', 0) ORDER BY z.n), '[]'::jsonb), coalesce(sum(v_got[nt + z.n]), 0) INTO v_parts, v_net FROM jsonb_array_elements(b -> 'parts') WITH ORDINALITY z (value, n);
    IF k = 1 THEN v_out := (f - ARRAY['deposit', 'cad']) || jsonb_build_object('lines', jsonb_build_array(jsonb_build_object('amount', v_net, 'discount', 0)), 'subtotal', v_net, 'discount', 0, 'taxes', v_taxes, 'tax', v_tax, 'gst', v_gst, 'total', v_total, 'parts', v_parts);
    ELSE v_out := v_out || jsonb_build_object('cad', b || jsonb_build_object('taxes', v_taxes, 'tax', v_tax, 'total', v_total, 'parts', v_parts)); END IF;
  END LOOP;
  RETURN v_out;
END $fn$;
CREATE FUNCTION public.tfai_sale_credit(p_company uuid, p_user bigint, r record, p_amount numeric, p_day date, p_reason text, p_new uuid) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_figures jsonb := public.tfai_sale_credit_figures(p_company, r, p_amount); v_content jsonb; v_id uuid; v_whole boolean := r.credited_minor = 0 AND p_amount = r.total_minor; v_lang text := r.content ->> 'language'; v_unit numeric;
BEGIN
  SELECT 10::numeric ^ c.exponent INTO v_unit FROM public.tfai_currency c WHERE c.code = r.currency;
  v_content := jsonb_strip_nulls(jsonb_build_object('customer', r.content -> 'customer', 'date', p_day, 'currency', r.currency, 'language', v_lang, 'reference', r.content -> 'reference', 'invoice', r.id, 'reason', p_reason, 'footer', r.content -> 'footer',
    'discount_kind', CASE WHEN v_whole THEN r.content -> 'discount_kind' END, 'discount', CASE WHEN v_whole THEN r.content -> 'discount' END,
    'lines', CASE WHEN v_whole THEN r.content -> 'lines' ELSE jsonb_build_array(jsonb_build_object('description', CASE v_lang WHEN 'ZH' THEN '冲减发票 ' || r.number WHEN 'ZHT' THEN '沖減發票 ' || r.number ELSE 'Credit on invoice ' || r.number END, 'quantity', '1',
      'price', trim_scale((v_figures ->> 'subtotal')::numeric / v_unit)::text, 'taxes', (SELECT jsonb_agg(z.value -> 'code' ORDER BY z.n) FROM jsonb_array_elements(v_figures -> 'taxes') WITH ORDINALITY z (value, n)))) END));
  v_figures := v_figures || jsonb_build_object('day', p_day);
  v_id := public.tfai_sale_write(p_company, p_user, 'CREDIT_NOTE', NULL, p_new, r.id, NULL, v_content, v_figures, 'PERSON');
  PERFORM public.tfai_sale_book(p_company, p_user, v_id, 'CREDIT_NOTE', v_content, v_figures, jsonb_build_object('number', r.number, 'date', public.tfai_sale_day(r.doc_date, v_lang)), r.id);
  RETURN v_id;
END $fn$;

-- A new draft from another paper: the invoice of a quote, the corrected invoice, a copy, the draft of a plan. What is wrong in it is said when it is opened.
CREATE FUNCTION public.tfai_sale_draft(p_company uuid, p_user bigint, r record, p_kind text, p_new uuid, p_linked boolean, p_day date, p_plan_day date) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := r.content - ARRAY['date', 'until', 'due', 'deposit', 'files', 'invoice', 'reason']; v_terms int; v_origin text := CASE WHEN p_plan_day IS NULL THEN 'PERSON' ELSE 'PLAN' END;
BEGIN
  IF p_kind <> 'PLAN' THEN v := v - ARRAY['every', 'unit', 'first', 'end_kind', 'end_day', 'end_count']; END IF;
  IF p_kind = 'PLAN' THEN v := v || jsonb_build_object('first', greatest((r.content ->> 'first')::date, p_day)); ELSE v := v || jsonb_build_object('date', p_day); END IF;
  IF p_kind = 'PLAN' AND (v ->> 'end_day')::date < (v ->> 'first')::date THEN v := (v - 'end_day') || '{"end_kind": "NEVER"}'; END IF;
  IF p_kind = 'QUOTE' THEN v := v || jsonb_build_object('until', p_day + greatest(0, coalesce(r.end_date - r.doc_date, 30)));
    IF r.content ? 'deposit' THEN v := v || jsonb_build_object('deposit', r.content -> 'deposit'); END IF;
  ELSIF p_kind = 'INVOICE' THEN
    v_terms := coalesce((v ->> 'terms')::int, CASE WHEN r.kind = 'INVOICE' THEN r.end_date - r.doc_date END, (SELECT (c.content ->> 'terms')::int FROM public.tfai_trade_now(p_company, 'CUSTOMER') c WHERE c.id = r.customer_id), 30);
    v := v || jsonb_build_object('terms', v_terms, 'due', p_day + v_terms);
  END IF;
  RETURN public.tfai_sale_write(p_company, p_user, p_kind, NULL, p_new, CASE WHEN p_linked THEN r.id END, p_plan_day, v, public.tfai_sale_figures(p_company, v, p_day), v_origin);
END $fn$;
-- Every day of a plan that has come gets its own draft, also after a standstill; the unique index allows only one for each day.
CREATE FUNCTION public.tfai_sale_plan_run(p_company uuid, p_user bigint, p_plan uuid) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE r record; d date; n int := 0;
BEGIN
  SELECT * INTO r FROM public.tfai_sale_rows(p_company, '{PLAN}', p_plan) x;
  IF r.state IS DISTINCT FROM 'ACTIVE' THEN RETURN 0; END IF;
  FOR d IN SELECT * FROM public.tfai_sale_plan_days(p_company, p_plan, r.content, public.tfai_today(), 400) LOOP
    PERFORM public.tfai_sale_draft(p_company, coalesce(p_user, r.created_by_id), r, 'INVOICE', NULL, true, d, d);
    n := n + 1;
  END LOOP;
  IF n > 0 THEN PERFORM public.tfai_audit(p_company, coalesce(p_user, r.created_by_id), 'SALE_PLAN_RUN', 'sale:' || p_plan, jsonb_build_object('no', r.no, 'drafts', n)); END IF;
  RETURN n;
END $fn$;
-- once a day, from the calendar: the drafts of all plans, and papers whose PDF failed are asked for again
CREATE FUNCTION public.tfai_sale_due() RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c uuid; x record;
BEGIN
  FOR c IN SELECT DISTINCT d.company_id FROM public.tfai_sale_document d JOIN public.tfai_company k ON k.id = d.company_id ORDER BY 1 LOOP
    BEGIN
      PERFORM public.tfai_sale_lock(c);
      FOR x IN SELECT r.id, r.kind, r.state, r.number, r.papers, r.issued_by_id FROM public.tfai_sale_rows(c, '{PLAN,INVOICE,CREDIT_NOTE,QUOTE}', NULL) r WHERE (r.kind = 'PLAN' AND r.state = 'ACTIVE') OR r.number IS NOT NULL LOOP
        IF x.kind = 'PLAN' THEN PERFORM public.tfai_sale_plan_run(c, NULL, x.id);
        ELSIF (public.tfai_sale_output_now(c, x.number, x.papers, x.kind)).state = 'FAILED' THEN PERFORM public.tfai_sale_output(c, x.issued_by_id, x.id); END IF;
      END LOOP;
    EXCEPTION WHEN OTHERS THEN PERFORM public.tfai_log_put(c, 'FAULT', 'E-CALENDAR', 'SYSTEM', false, 'The daily run could not make the drafts of the recurring invoices (' || SQLSTATE || ').', 'calendar', NULL, NULL);
    END;
  END LOOP;
END $fn$;

-- ---- open invoices whose reminder is due: the newest of the days that were set in Look and texts, until the person marks the reminder as written
CREATE FUNCTION public.tfai_sale_reminders(p_company uuid) RETURNS TABLE (id uuid, number text, customer text, due date, step int, since date) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT r.id, r.number, r.customer, r.end_date, z.step, r.end_date + z.step FROM public.tfai_sale_rows(p_company, '{INVOICE}', NULL) r
    CROSS JOIN LATERAL (SELECT max(k.value::int) AS step FROM public.tfai_trade_now(p_company, 'LOOK') l CROSS JOIN LATERAL jsonb_array_elements_text(coalesce(l.content -> 'remind', '[]'::jsonb)) k WHERE r.end_date + k.value::int <= public.tfai_today()) z
   WHERE r.open_minor > 0 AND z.step IS NOT NULL AND (r.reminded_on IS NULL OR r.reminded_on < r.end_date + z.step)
$fn$;

-- ---- what the pages and the AI see
CREATE FUNCTION public.tfai_sale_shown(f jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('currency', f ->> 'currency', 'lines', (SELECT coalesce(jsonb_agg(public.tfai_sale_money((z.value ->> 'amount')::numeric, f ->> 'currency') ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements(f -> 'lines') WITH ORDINALITY z (value, n)),
    'subtotal', public.tfai_sale_money((f ->> 'subtotal')::numeric, f ->> 'currency'), 'discount', CASE WHEN (f ->> 'discount')::numeric > 0 THEN public.tfai_sale_money((f ->> 'discount')::numeric, f ->> 'currency') END,
    'taxes', (SELECT coalesce(jsonb_agg(jsonb_build_object('code', z.value ->> 'code', 'short', z.value ->> 'short', 'rate', z.value ->> 'rate', 'base', public.tfai_sale_money((z.value ->> 'base')::numeric, f ->> 'currency'), 'tax', public.tfai_sale_money((z.value ->> 'tax')::numeric, f ->> 'currency')) ORDER BY z.n), '[]'::jsonb)
                FROM jsonb_array_elements(f -> 'taxes') WITH ORDINALITY z (value, n)),
    'tax', public.tfai_sale_money((f ->> 'tax')::numeric, f ->> 'currency'), 'total', public.tfai_sale_money((f ->> 'total')::numeric, f ->> 'currency'), 'deposit', CASE WHEN f ? 'deposit' THEN public.tfai_sale_money((f ->> 'deposit')::numeric, f ->> 'currency') END,
    'cad', CASE WHEN f ? 'cad' THEN jsonb_strip_nulls(jsonb_build_object('state', f #>> '{cad,state}', 'rate', f #>> '{cad,rate}', 'rate_date', f #>> '{cad,rate_date}', 'source', f #>> '{cad,source}',
      'total', public.tfai_sale_money((f #>> '{cad,total}')::numeric, 'CAD'), 'tax', public.tfai_sale_money((f #>> '{cad,tax}')::numeric, 'CAD'))) END))
$fn$;
-- how much of an amount in the currency of the invoice is in Canadian cents, at the rate of the invoice
CREATE FUNCTION public.tfai_sale_in_cad(f jsonb, p_minor numeric) RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN NOT f ? 'cad' THEN p_minor WHEN (f ->> 'total')::numeric > 0 THEN round(p_minor * (f #>> '{cad,total}')::numeric / (f ->> 'total')::numeric) END
$fn$;
CREATE FUNCTION public.tfai_sale_json(p_company uuid, r record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_strip_nulls(jsonb_build_object('id', r.id, 'kind', r.kind, 'no', r.no, 'number', r.number, 'state', r.state, 'version_no', r.version_no, 'customer', r.customer, 'customer_id', r.customer_id, 'title', r.content ->> 'title', 'reference', r.content ->> 'reference', 'date', r.doc_date, 'end', r.end_date,
    'currency', r.currency, 'total', public.tfai_sale_money(r.total_minor, r.currency), 'open', CASE WHEN r.kind = 'INVOICE' AND r.number IS NOT NULL THEN public.tfai_sale_money(r.open_minor, r.currency) END, 'credited', CASE WHEN r.credited_minor > 0 THEN public.tfai_sale_money(r.credited_minor, r.currency) END,
    'paid', CASE WHEN r.paid_minor > 0 THEN public.tfai_sale_money(r.paid_minor, r.currency) END, 'written_off', CASE WHEN r.written_minor > 0 THEN public.tfai_sale_money(r.written_minor, r.currency) END, 'paid_on', r.paid_on,
    'origin', r.origin, 'plan_day', r.plan_day, 'from_id', r.from_id, 'made_id', r.made_id, 'sent_on', r.sent_on, 'next_day', r.next_day, 'every', r.content -> 'every', 'unit', r.content ->> 'unit'));
END $fn$;
-- the text of a mail that a person sends from the own mailbox: the text of the company, else that of the program, with the marks filled in
CREATE FUNCTION public.tfai_sale_text(p_company uuid, p_paper text, p_lang text, p_customer uuid, p_name text, p_marks jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE c jsonb; k jsonb; v_subject text; v_body text; x record;
BEGIN
  SELECT z.content INTO c FROM public.tfai_trade_now(p_company, 'CUSTOMER') z WHERE z.id = p_customer;
  IF p_paper = 'CREDIT_NOTE' THEN  -- the customer gets it with a short text of the program
    v_subject := CASE p_lang WHEN 'ZH' THEN '{company} 贷项通知单 {number}' WHEN 'ZHT' THEN '{company} 貸項通知單 {number}' ELSE 'Credit note {number} from {company}' END;
    v_body := CASE p_lang WHEN 'ZH' THEN E'{customer}：\n\n您好！附上我们 {date} 的贷项通知单 {number}，总额 {total}。\n\n此致\n{company}' WHEN 'ZHT' THEN E'{customer}：\n\n您好！附上我們 {date} 的貸項通知單 {number}，總額 {total}。\n\n此致\n{company}'
      ELSE E'Dear {customer},\n\nPlease find attached our credit note {number} of {date} over {total}.\n\nKind regards,\n{company}' END;
  ELSE
    SELECT z.content -> 'mail' -> (p_paper || '_' || p_lang) INTO k FROM public.tfai_trade_now(p_company, 'LOOK') z;
    SELECT coalesce(k ->> 'subject', m.subject), coalesce(k ->> 'body', m.body) INTO v_subject, v_body FROM public.tfai_trade_mail() m WHERE m.paper = p_paper AND m.lang = p_lang;
  END IF;
  FOR x IN SELECT '{' || z.key || '}' AS mark, z.value AS says FROM jsonb_each_text('{"number": "", "date": "", "due": "", "total": "", "open": "", "paid": ""}'::jsonb || jsonb_strip_nulls(p_marks) || jsonb_build_object('company', public.tfai_sale_company(p_company) ->> 'name', 'customer', coalesce(c ->> 'contact', p_name))) z LOOP
    v_subject := replace(v_subject, x.mark, coalesce(x.says, '')); v_body := replace(v_body, x.mark, coalesce(x.says, ''));
  END LOOP;
  RETURN jsonb_strip_nulls(jsonb_build_object('to', c ->> 'email', 'subject', v_subject, 'body', v_body));
END $fn$;
CREATE FUNCTION public.tfai_sale_mail(p_company uuid, r record, p_paper text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_lang text := coalesce(r.content ->> 'language', 'EN');
BEGIN
  RETURN public.tfai_sale_text(p_company, p_paper, v_lang, r.customer_id, r.customer, jsonb_build_object('number', r.number, 'date', public.tfai_sale_day(r.doc_date, v_lang), 'due', public.tfai_sale_day(r.end_date, v_lang), 'total', r.currency || ' ' || public.tfai_sale_money(r.total_minor, r.currency),
    'open', r.currency || ' ' || public.tfai_sale_money(r.open_minor, r.currency), 'paid', r.currency || ' ' || public.tfai_sale_money(r.paid_minor, r.currency)));
END $fn$;
CREATE FUNCTION public.tfai_sale_kind(p jsonb, p_allowed text[]) RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF NOT coalesce(p ->> 'kind' = ANY (p_allowed), false) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'allowed', to_jsonb(p_allowed))); END IF;
  RETURN p ->> 'kind';
END $fn$;
CREATE FUNCTION public.tfai_sale_given(p jsonb, p_kind text) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := coalesce(p -> 'values', '{}'::jsonb); k text;
BEGIN
  IF jsonb_typeof(v) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  SELECT z INTO k FROM jsonb_object_keys(v) z WHERE NOT EXISTS (SELECT 1 FROM public.tfai_sale_fields() f WHERE p_kind = ANY (f.kinds) AND f.field = z) ORDER BY 1 LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', (SELECT jsonb_agg(f.field ORDER BY f.n) FROM public.tfai_sale_fields() f WHERE p_kind = ANY (f.kinds)))); END IF;
  RETURN v;
END $fn$;

-- The form while it is filled in: the figures, the days and the paper as they would be, and what is still wrong. It stores nothing.
CREATE FUNCTION public.tfai_sale_count_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_kind text; v_given jsonb; r record; c record; v_ready jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_sale_kind(p, '{QUOTE,INVOICE,PLAN}');
  v_given := public.tfai_sale_given(p, v_kind);
  IF p ? 'id' THEN
    SELECT * INTO r FROM public.tfai_sale_rows(p_company, ARRAY[v_kind], public.tfai_uuid(p ->> 'id')) x WHERE x.id = public.tfai_uuid(p ->> 'id');
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    SELECT * INTO c FROM public.tfai_sale_check(p_company, v_kind, r.content, v_given, false);
  ELSE SELECT * INTO c FROM public.tfai_sale_check(p_company, v_kind, NULL, v_given, false); END IF;
  v_ready := public.tfai_sale_ready(p_company, v_kind, c.content, c.figures);
  RETURN jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'values', c.content, 'at', c.at, 'figures', public.tfai_sale_shown(c.figures), 'faults', c.faults, 'missing', v_ready, 'paper', public.tfai_sale_paper(p_company, v_kind, c.content || CASE WHEN v_kind = 'PLAN' THEN jsonb_build_object('date', c.content -> 'first') ELSE '{}'::jsonb END, c.figures, NULL, NULL),
    'days', CASE WHEN v_kind = 'PLAN' AND c.content ?& '{first,every,unit}' THEN (SELECT jsonb_agg(z.z ORDER BY z.z) FROM public.tfai_sale_plan_days(p_company, gen_random_uuid(), c.content, ((c.content ->> 'first')::date + make_interval(years => least(100, 4 * (c.content ->> 'every')::int)))::date, 4) z (z)) END));
END $fn$;

-- A draft, a plan, or a new version of a quote that is open. An issued invoice is never changed: it is corrected by a credit note.
CREATE FUNCTION public.tfai_sale_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text; v_given jsonb; v_origin text := CASE WHEN session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN 'AI' ELSE 'PERSON' END;
  v_id uuid := public.tfai_uuid(coalesce(p ->> 'id', p ->> 'new_id')); r record; c record; v_old jsonb; v_number text; v_was jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_sale_kind(p, '{QUOTE,INVOICE,PLAN}');
  v_given := public.tfai_sale_given(p, v_kind);
  IF p ? 'new_id' AND v_id IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
  PERFORM public.tfai_sale_lock(p_company);
  SELECT * INTO r FROM public.tfai_sale_rows(p_company, ARRAY[v_kind], v_id) x WHERE x.id = v_id;
  IF NOT FOUND AND (p ? 'id' OR EXISTS (SELECT 1 FROM public.tfai_sale_document d WHERE d.id = v_id)) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
  IF r.id IS NOT NULL THEN
    v_old := r.content; v_was := r.figures; v_number := r.number;
    IF v_kind = 'INVOICE' AND r.state <> 'DRAFT' OR r.state IN ('CONVERTED', 'ENDED') THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state, 'number', r.number)); END IF;
    IF r.state <> 'DRAFT' THEN PERFORM public.tfai_web_only(); END IF;
  END IF;
  SELECT * INTO c FROM public.tfai_sale_check(p_company, v_kind, v_old, v_given, false);
  IF v_kind = 'PLAN' AND r.act IS NOT NULL AND c.content -> 'first' IS DISTINCT FROM v_old -> 'first' THEN c.faults := c.faults || public.tfai_trade_fault('first', 'F-493', 'The first day of a plan that was started stays as it is.'); END IF;
  IF c.faults = '[]'::jsonb AND r.id IS NOT NULL AND r.state <> 'DRAFT' THEN c.faults := public.tfai_sale_ready(p_company, v_kind, c.content, c.figures); END IF;
  IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
  IF r.id IS NOT NULL AND c.content = v_old AND (c.figures = v_was OR r.state <> 'DRAFT') THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'record', public.tfai_sale_json(p_company, r)); END IF;
  IF r.id IS NOT NULL AND r.version_no::text IS DISTINCT FROM p ->> 'version_no' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', r.version_no)); END IF;
  v_id := public.tfai_sale_write(p_company, p_user, v_kind, r.id, v_id, NULL, NULL, c.content, c.figures, v_origin);
  IF v_kind = 'QUOTE' AND v_number IS NOT NULL THEN
    PERFORM public.tfai_sale_event_put(p_company, p_user, v_id, 'REVISED', v_number, (c.content ->> 'date')::date, jsonb_build_object('paper', public.tfai_sale_paper(p_company, 'QUOTE', c.content, c.figures, v_number, NULL)));
    PERFORM public.tfai_sale_output(p_company, p_user, v_id);
  END IF;
  SELECT * INTO r FROM public.tfai_sale_rows(p_company, ARRAY[v_kind], v_id) x;
  PERFORM public.tfai_audit(p_company, p_user, 'SALE_SET', 'sale:' || v_id, jsonb_strip_nulls(jsonb_build_object('kind', v_kind, 'no', r.no, 'number', r.number, 'version_no', r.version_no, 'origin', v_origin,
    'fields', (SELECT jsonb_agg(z ORDER BY z) FROM (SELECT jsonb_object_keys(coalesce(v_old, '{}'::jsonb) || r.content) AS z) q WHERE v_old -> z IS DISTINCT FROM r.content -> z))));
  RETURN jsonb_build_object('outcome', 'RECORDED', 'record', public.tfai_sale_json(p_company, r));
END $fn$;

-- What a person does with a paper. Only in the web app; whatever is pressed twice is done once, and the second press is told what stands.
CREATE FUNCTION public.tfai_sale_act_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_action text := coalesce(p ->> 'action', ''); v_id uuid := public.tfai_uuid(p ->> 'id'); v_new uuid := public.tfai_uuid(p ->> 'new_id'); v_today date := public.tfai_today(); v_day date; r record; n record; c record; v_ready jsonb; v_number text; v_reason text; v_amount numeric; v_unit numeric; v_dec int; v_left numeric;
  v_done text := 'RECORDED'; v_result uuid; v_prefix text; v_label int; v_says text; v_file uuid; v_last date;
  v_kinds jsonb := '{"ISSUE": ["INVOICE"], "OPEN": ["QUOTE"], "SENT": ["QUOTE", "INVOICE", "CREDIT_NOTE"], "ACCEPT": ["QUOTE"], "DECLINE": ["QUOTE"], "CONVERT": ["QUOTE"], "DELETE": ["QUOTE", "INVOICE", "PLAN"], "COPY": ["QUOTE", "INVOICE", "PLAN"], "CREDIT": ["INVOICE"], "CORRECT": ["INVOICE"],
    "START": ["PLAN"], "PAUSE": ["PLAN"], "RESUME": ["PLAN"], "END": ["PLAN"], "PAPER": ["QUOTE", "INVOICE", "CREDIT_NOTE"], "REMIND": ["INVOICE"]}';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF NOT v_kinds ? v_action THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'action', 'allowed', (SELECT jsonb_agg(k ORDER BY k) FROM jsonb_object_keys(v_kinds) k))); END IF;
  IF p ? 'new_id' AND v_new IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
  PERFORM public.tfai_sale_lock(p_company);
  SELECT * INTO r FROM public.tfai_sale_rows(p_company, ARRAY(SELECT jsonb_array_elements_text(v_kinds -> v_action)), v_id) x WHERE x.id = v_id;
  IF NOT FOUND THEN
    IF v_action = 'DELETE' AND EXISTS (SELECT 1 FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.document_id = v_id AND e.event = 'DELETED') THEN RETURN jsonb_build_object('outcome', 'UNCHANGED'); END IF;
    PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}');
  END IF;
  -- a new paper that this very press made already
  IF v_new IS NOT NULL AND v_action IN ('COPY', 'CREDIT') AND EXISTS (SELECT 1 FROM public.tfai_sale_document d WHERE d.id = v_new) THEN
    SELECT * INTO n FROM public.tfai_sale_rows(p_company, '{QUOTE,INVOICE,CREDIT_NOTE,PLAN}', v_new) x WHERE x.id = v_new;
    IF NOT FOUND THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
    RETURN jsonb_build_object('outcome', 'UNCHANGED', 'record', public.tfai_sale_json(p_company, n));
  END IF;
  v_day := v_today;
  IF p ? 'day' AND btrim(p ->> 'day') <> '' THEN
    v_day := public.tfai_iso_date(btrim(p ->> 'day'));
    IF v_day IS NULL THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('day', 'F-480', 'Enter a day in the form 2026-07-15.'))); END IF;
  END IF;
  IF v_action IN ('SENT', 'ACCEPT', 'DECLINE', 'REMIND') AND (v_day > v_today OR v_day < r.issued_at::date - 366) THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('day', 'F-480', 'The day is today or earlier.'))); END IF;

  IF v_action IN ('ISSUE', 'OPEN', 'START') THEN
    IF r.number IS NOT NULL OR r.act IS NOT NULL THEN v_done := 'UNCHANGED'; v_result := r.id;
    ELSE
      IF r.version_no::text IS DISTINCT FROM p ->> 'version_no' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', r.version_no)); END IF;
      IF v_action = 'START' AND NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
      SELECT * INTO c FROM public.tfai_sale_check(p_company, r.kind, r.content, '{}', true);
      v_ready := c.faults || public.tfai_sale_ready(p_company, r.kind, c.content, c.figures);
      IF v_ready <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_ready)); END IF;
      IF public.tfai_sale_seal(c.content, c.figures) IS DISTINCT FROM p ->> 'seal' THEN PERFORM public.tfai_refuse('E-SALE-CHANGED', jsonb_build_object('next', (r.currency || ' ' || public.tfai_sale_money((c.figures ->> 'total')::numeric, r.currency)))); END IF;
      IF c.content <> r.content OR c.figures <> r.figures THEN PERFORM public.tfai_sale_write(p_company, p_user, r.kind, r.id, NULL, NULL, NULL, c.content, c.figures, 'PERSON'); END IF;
      IF v_action = 'ISSUE' THEN v_number := public.tfai_sale_book(p_company, p_user, r.id, 'INVOICE', c.content, c.figures, NULL, NULL);
      ELSIF v_action = 'OPEN' THEN
        v_label := coalesce(public.tfai_fiscal_year_no(public.tfai_fiscal_period_at(p_company, (c.content ->> 'date')::date)), extract(year FROM (c.content ->> 'date')::date)::int);
        v_prefix := CASE WHEN public.tfai_invoice_prefix(p_company, 'INCOME') = 'Q' OR public.tfai_invoice_prefix(p_company, 'EXPENSE') = 'Q' THEN 'QT' ELSE 'Q' END || '-Y' || lpad((v_label % 100)::text, 2, '0') || '-';
        SELECT v_prefix || lpad((coalesce(max(substr(e.number, length(v_prefix) + 1)::int), 0) + 1)::text, 4, '0') INTO v_number FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.event = 'OPENED' AND left(e.number, length(v_prefix)) = v_prefix AND substr(e.number, length(v_prefix) + 1) ~ '^[0-9]{4,9}$';
        PERFORM public.tfai_sale_event_put(p_company, p_user, r.id, 'OPENED', v_number, (c.content ->> 'date')::date, jsonb_build_object('paper', public.tfai_sale_paper(p_company, 'QUOTE', c.content, c.figures, v_number, NULL)));
        PERFORM public.tfai_sale_output(p_company, p_user, r.id);
      ELSE
        PERFORM public.tfai_sale_event_put(p_company, p_user, r.id, 'STARTED', NULL, v_today, NULL);
        PERFORM public.tfai_sale_plan_run(p_company, p_user, r.id);
      END IF;
    END IF;
  ELSIF v_action = 'DELETE' THEN
    IF r.state <> 'DRAFT' THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state, 'number', r.number)); END IF;
    PERFORM public.tfai_sale_event_put(p_company, p_user, r.id, 'DELETED', NULL, NULL, NULL);
    v_done := 'DELETED';
  ELSIF v_action = 'COPY' THEN v_result := public.tfai_sale_draft(p_company, p_user, r, r.kind, v_new, false, v_today, NULL);
  ELSIF v_action IN ('PAUSE', 'RESUME', 'END') THEN
    IF r.state = (CASE v_action WHEN 'PAUSE' THEN 'PAUSED' WHEN 'RESUME' THEN 'ACTIVE' ELSE 'ENDED' END) THEN v_done := 'UNCHANGED';
    ELSIF r.state <> ALL (CASE v_action WHEN 'PAUSE' THEN '{ACTIVE}' WHEN 'RESUME' THEN '{PAUSED}' ELSE '{ACTIVE,PAUSED}' END::text[]) THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state));
    ELSE
      IF v_action <> 'RESUME' THEN PERFORM public.tfai_sale_plan_run(p_company, p_user, r.id); END IF;  -- the days until today still count
      PERFORM public.tfai_sale_event_put(p_company, p_user, r.id, CASE v_action WHEN 'PAUSE' THEN 'PAUSED' WHEN 'RESUME' THEN 'RESUMED' ELSE 'ENDED' END, NULL, v_today, NULL);
      IF v_action = 'RESUME' THEN PERFORM public.tfai_sale_plan_run(p_company, p_user, r.id); END IF;
    END IF;
  ELSE
    IF r.number IS NULL THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state)); END IF;
    IF v_action IN ('ACCEPT', 'DECLINE') THEN
      IF r.state = 'CONVERTED' THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state, 'number', r.number)); END IF;
      v_reason := public.tfai_note_text(p, 'note', 400, true);
      IF coalesce(p ->> 'file', '') <> '' THEN
        SELECT s.id INTO v_file FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(p ->> 'file');
        IF v_file IS NULL THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('file', 'F-518', 'Choose a file of the list.'))); END IF;
      END IF;
      IF v_day < r.doc_date THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('day', 'F-480', 'The day is before the day of the quote.'))); END IF;
      v_says := CASE v_action WHEN 'ACCEPT' THEN 'ACCEPTED' ELSE 'DECLINED' END;
      IF r.answer = v_says AND v_file IS NULL AND v_reason IS NULL AND r.answered_on = v_day THEN v_done := 'UNCHANGED';
      ELSE PERFORM public.tfai_sale_event_put(p_company, p_user, r.id, v_says, NULL, v_day, jsonb_strip_nulls(jsonb_build_object('file', v_file, 'note', v_reason))); END IF;
    ELSIF v_action IN ('SENT', 'REMIND') THEN
      IF v_action = 'REMIND' AND r.open_minor <= 0 THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state, 'number', r.number)); END IF;
      IF (CASE v_action WHEN 'SENT' THEN r.sent_on ELSE r.reminded_on END) = v_day THEN v_done := 'UNCHANGED'; ELSE PERFORM public.tfai_sale_event_put(p_company, p_user, r.id, CASE v_action WHEN 'SENT' THEN 'SENT' ELSE 'REMINDED' END, NULL, v_day, NULL); END IF;
    ELSIF v_action = 'CONVERT' THEN
      IF r.made_id IS NOT NULL THEN v_done := 'UNCHANGED'; v_result := r.made_id;
      ELSIF r.state = 'DECLINED' THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state, 'number', r.number));
      ELSE v_result := public.tfai_sale_draft(p_company, p_user, r, 'INVOICE', NULL, true, v_today, NULL); END IF;
    ELSIF v_action = 'PAPER' THEN
      IF coalesce((public.tfai_sale_output_now(p_company, r.number, r.papers, r.kind)).state, 'FAILED') = 'FAILED' THEN PERFORM public.tfai_sale_output(p_company, p_user, r.id); ELSE v_done := 'UNCHANGED'; END IF;
    ELSE  -- CREDIT, CORRECT
      IF v_action = 'CORRECT' AND r.made_id IS NOT NULL THEN v_done := 'UNCHANGED'; v_result := r.made_id;
      ELSE
        v_left := r.total_minor - r.credited_minor;
        IF v_left <= 0 OR r.written_minor > 0 THEN PERFORM public.tfai_refuse('E-SALE-STATE', jsonb_build_object('state', r.state, 'number', r.number)); END IF;
        SELECT 10::numeric ^ x.exponent, x.exponent INTO v_unit, v_dec FROM public.tfai_currency x WHERE x.code = r.currency;
        v_ready := '[]'; v_amount := v_left;
        IF v_action = 'CREDIT' AND btrim(coalesce(p ->> 'amount', '')) <> '' THEN
          v_amount := round(public.tfai_sale_number(p ->> 'amount', v_dec) * v_unit);
          IF v_amount IS NULL OR v_amount = 0 THEN v_ready := v_ready || public.tfai_trade_fault('amount', 'F-492', 'Enter an amount above 0.00.');
          ELSIF v_amount > v_left THEN v_ready := v_ready || public.tfai_trade_fault('amount', 'F-492', 'Only ' || public.tfai_sale_money(v_left, r.currency) || ' of this invoice can still be credited.'); END IF;
        END IF;
        v_last := greatest(v_today, r.doc_date);
        IF NOT (p ? 'day' AND btrim(p ->> 'day') <> '') THEN v_day := v_last; END IF;
        v_says := CASE WHEN v_day < r.doc_date THEN 'The day is before the day of the invoice, ' || r.doc_date || '.' WHEN v_day > v_last THEN 'The day is today or earlier.' ELSE public.tfai_sale_day_fault(p_company, v_day, v_last) END;
        IF v_says IS NOT NULL THEN v_ready := v_ready || public.tfai_trade_fault('day', 'F-480', v_says); END IF;
        v_reason := public.tfai_note_text(p, 'reason', 400, true);
        IF coalesce(length(v_reason), 0) < 3 THEN v_ready := v_ready || public.tfai_trade_fault('reason', 'F-492', 'Give a reason. It stands on the credit note.'); END IF;
        IF v_ready <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_ready)); END IF;
        v_result := public.tfai_sale_credit(p_company, p_user, r, v_amount, v_day, v_reason, CASE WHEN v_action = 'CREDIT' THEN v_new END);
        IF v_action = 'CORRECT' THEN v_result := public.tfai_sale_draft(p_company, p_user, r, 'INVOICE', NULL, true, v_today, NULL); END IF;
      END IF;
    END IF;
  END IF;
  IF v_done <> 'UNCHANGED' THEN
    PERFORM public.tfai_audit(p_company, p_user, 'SALE_DONE', 'sale:' || r.id, jsonb_strip_nulls(jsonb_build_object('action', v_action, 'kind', r.kind, 'no', r.no, 'number', coalesce(v_number, r.number), 'made', CASE WHEN v_result <> r.id THEN v_result END, 'made_number', (SELECT x.number FROM public.tfai_sale_rows(p_company, '{CREDIT_NOTE}', v_result) x WHERE x.id = v_result), 'day', CASE WHEN v_action IN ('SENT', 'ACCEPT', 'DECLINE', 'REMIND', 'CREDIT', 'CORRECT') THEN v_day END)));
  END IF;
  IF v_done = 'DELETED' THEN RETURN jsonb_build_object('outcome', v_done); END IF;
  SELECT * INTO n FROM public.tfai_sale_rows(p_company, '{QUOTE,INVOICE,CREDIT_NOTE,PLAN}', coalesce(v_result, r.id)) x;
  RETURN jsonb_strip_nulls(jsonb_build_object('outcome', v_done, 'action', v_action, 'record', public.tfai_sale_json(p_company, n), 'by', CASE WHEN v_done = 'UNCHANGED' AND n.issued_by_id IS NOT NULL THEN public.tfai_person_name(n.issued_by_id) END, 'at', CASE WHEN v_done = 'UNCHANGED' THEN n.issued_at END));
END $fn$;

-- The lists, one paper with everything that belongs to it, and the choices of the form.
CREATE FUNCTION public.tfai_sale_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text; v_view text := coalesce(p ->> 'view', 'LIST'); v_state text := coalesce(p ->> 'state', 'ALL'); v_offset int := 0; v_version int; v_q text := lower(public.tfai_clean_line(p ->> 'q')); v_id uuid := public.tfai_uuid(p ->> 'id');
  v_out jsonb; r record; c record; o public.tfai_output; v_day date := public.tfai_today(); v_right boolean; v_ready jsonb; v_kinds text[]; v_today date := public.tfai_today();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_sale_kind(p, '{QUOTE,INVOICE,CREDIT_NOTE,PLAN}');
  v_kinds := CASE v_kind WHEN 'INVOICE' THEN '{INVOICE,CREDIT_NOTE}'::text[] ELSE ARRAY[v_kind] END;
  IF v_view NOT IN ('LIST', 'FORM') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["LIST", "FORM"]}'); END IF;
  IF v_state NOT IN ('ALL', 'UNPAID', 'REMIND', 'CREDIT_NOTE', 'DRAFT', 'ISSUED', 'OVERDUE', 'PARTLY_PAID', 'PAID', 'CREDITED', 'WRITTEN_OFF', 'OPEN', 'ACCEPTED', 'DECLINED', 'EXPIRED', 'CONVERTED', 'ACTIVE', 'PAUSED', 'ENDED') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state"}'); END IF;
  IF p ? 'offset' THEN v_offset := public.tfai_int_field(p, 'offset', 0, 1000000); END IF;
  IF p ? 'version_no' THEN v_version := public.tfai_int_field(p, 'version_no', 1, 1000000); END IF;  -- the paper as the customer got it with an earlier version of a quote
  IF length(v_q) > 120 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "q", "max": 120}'); END IF;
  v_right := public.tfai_line_confirm_right(p_company, p_user);
  v_out := jsonb_build_object('kind', v_kind, 'view', v_view, 'today', v_today, 'may', v_right, 'own_books', public.tfai_sale_own_books(p_company));
  SELECT * INTO r FROM public.tfai_sale_rows(p_company, v_kinds, coalesce(v_id, '00000000-0000-0000-0000-000000000000')) x;  -- without an id an empty row
  IF p ? 'id' THEN
    IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    v_day := greatest(coalesce(r.doc_date, v_today), CASE WHEN r.kind = 'PLAN' THEN v_today ELSE r.doc_date END);
    v_out := v_out || jsonb_build_object('record', public.tfai_sale_json(p_company, r) || jsonb_build_object('values', r.content), 'figures', public.tfai_sale_shown(r.figures),
      'versions', (SELECT jsonb_agg(jsonb_build_object('version_no', v.version_no, 'total', public.tfai_sale_money(v.total_minor, v.currency), 'currency', v.currency, 'origin', v.origin, 'by', public.tfai_person_name(v.set_by_id), 'at', v.set_at, 'paper', EXISTS (SELECT 1 FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.document_id = r.id AND e.version_no = v.version_no AND e.number IS NOT NULL)) ORDER BY v.version_no DESC) FROM (SELECT z.* FROM public.tfai_sale_version z WHERE z.company_id = p_company AND z.document_id = r.id ORDER BY z.version_no DESC LIMIT 20) v),
      'events', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('event', e.event, 'number', e.number, 'day', e.day, 'version_no', e.version_no, 'note', e.data ->> 'note', 'file', e.data ->> 'file', 'file_name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = (e.data ->> 'file')::uuid), 'by', public.tfai_person_name(e.by_id), 'at', e.at)) ORDER BY e.event_no DESC), '[]'::jsonb)
                   FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.document_id = r.id),
      'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.original_filename) ORDER BY f.n), '[]'::jsonb) FROM jsonb_array_elements_text(coalesce(r.content -> 'files', '[]'::jsonb)) WITH ORDINALITY f (value, n) JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = f.value::uuid),
      'related', (SELECT coalesce(jsonb_agg(public.tfai_sale_json(p_company, x) ORDER BY x.created_at DESC), '[]'::jsonb) FROM (SELECT y.* FROM public.tfai_sale_document d CROSS JOIN LATERAL public.tfai_sale_rows(p_company, ARRAY[d.kind], d.id) y WHERE d.company_id = p_company AND (d.from_id = r.id OR d.id = r.from_id) ORDER BY d.created_at DESC LIMIT 30) x));
    IF r.number IS NULL AND r.act IS NULL THEN  -- still a draft: what is wrong or missing today, and the seal of what the person sees now
      SELECT * INTO c FROM public.tfai_sale_check(p_company, r.kind, r.content, '{}', true);
      v_ready := public.tfai_sale_ready(p_company, r.kind, c.content, c.figures);
      IF r.kind = 'PLAN' AND NOT public.tfai_sale_own_books(p_company) THEN v_ready := v_ready || public.tfai_trade_fault('first', 'F-493', 'The books of this company are not kept here.'); END IF;
      v_out := v_out || jsonb_build_object('figures', public.tfai_sale_shown(c.figures), 'faults', c.faults, 'missing', v_ready, 'at', c.at, 'seal', public.tfai_sale_seal(c.content, c.figures),
        'paper', public.tfai_sale_paper(p_company, r.kind, c.content || CASE WHEN r.kind = 'PLAN' THEN jsonb_build_object('date', c.content -> 'first') ELSE '{}'::jsonb END, c.figures, NULL, NULL));
    ELSIF r.kind = 'PLAN' THEN
      v_out := v_out || jsonb_build_object('paper', public.tfai_sale_paper(p_company, 'PLAN', r.content || jsonb_build_object('date', coalesce(r.next_day, r.doc_date)), r.figures, NULL, NULL));
    ELSE
      o := public.tfai_sale_output_now(p_company, r.number, r.papers, r.kind);
      v_out := v_out || jsonb_build_object('paper', (SELECT e.data -> 'paper' FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.document_id = r.id AND e.number IS NOT NULL AND CASE WHEN v_version IS NULL THEN e.event_no = r.paper_event ELSE e.version_no = v_version END ORDER BY e.event_no DESC LIMIT 1), 'output', CASE WHEN o.id IS NOT NULL THEN jsonb_build_object('state', o.state, 'code', o.code, 'files', o.files) END,
        'desk', (SELECT d.code FROM public.tfai_desk_home(p_company) d), 'entry_no', r.entry_no, 'left', CASE WHEN r.kind = 'INVOICE' AND r.written_minor = 0 THEN public.tfai_sale_money(r.total_minor - r.credited_minor, r.currency) END, 'settle', CASE WHEN r.kind IN ('INVOICE', 'CREDIT_NOTE') THEN public.tfai_settle_of(p_company, r) END,
        'mail', CASE WHEN v_right THEN public.tfai_sale_mail(p_company, r, r.kind) END, 'remind', CASE WHEN r.kind = 'INVOICE' AND r.open_minor > 0 THEN jsonb_strip_nulls(jsonb_build_object('due', (SELECT m.since FROM public.tfai_sale_reminders(p_company) m WHERE m.id = r.id), 'mail', CASE WHEN v_right THEN public.tfai_sale_mail(p_company, r, 'REMINDER') END)) END);
      IF jsonb_typeof(v_out -> 'paper') IS DISTINCT FROM 'object' THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "version_no"}'); END IF;
    END IF;
  END IF;
  IF v_view = 'FORM' AND (r.id IS NULL OR r.state = 'DRAFT' OR r.kind = 'QUOTE' AND r.state <> 'CONVERTED' OR r.kind = 'PLAN' AND r.state <> 'ENDED') THEN  -- a paper that can no longer be changed needs no choices
    IF p ? 'day' AND public.tfai_iso_date(p ->> 'day') IS NOT NULL THEN v_day := public.tfai_iso_date(p ->> 'day'); END IF;
    RETURN jsonb_strip_nulls(v_out) || jsonb_build_object('choices', jsonb_build_object(
      'customers', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'name', x.name, 'state', nullif(x.state, 'ACTIVE'), 'currency', x.content -> 'currency', 'terms', x.content -> 'terms', 'language', x.content -> 'language', 'taxes', x.content -> 'taxes', 'account', x.content -> 'account')) ORDER BY lower(x.name)), '[]'::jsonb)
                      FROM (SELECT t.* FROM public.tfai_trade_now(p_company, 'CUSTOMER') t WHERE t.state = 'ACTIVE' OR t.id = r.customer_id ORDER BY lower(t.name) LIMIT 2000) x),
      'products', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.id, 'name', x.name, 'state', nullif(x.state, 'ACTIVE'), 'description', x.content -> 'description', 'unit', x.content -> 'unit', 'price', x.content -> 'price', 'currency', x.content -> 'currency', 'taxes', x.content -> 'taxes', 'account', x.content -> 'income_account')) ORDER BY lower(x.name)), '[]'::jsonb)
                     FROM (SELECT t.* FROM public.tfai_trade_now(p_company, 'PRODUCT') t WHERE t.state = 'ACTIVE' OR r.content -> 'lines' @> jsonb_build_array(jsonb_build_object('product', t.id)) ORDER BY lower(t.name) LIMIT 2000) x),
      'currencies', (SELECT jsonb_agg(z.code ORDER BY z.code <> 'CAD', z.code <> 'USD', z.code) FROM public.tfai_currency z),
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names, 'main', CASE WHEN a.purpose = 'SALES' THEN true END)) ORDER BY a.purpose IS NOT DISTINCT FROM 'SALES' DESC, lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.special IS NULL AND a.grp = 'INCOME' AND a.purpose IS DISTINCT FROM 'DISCOUNT'),
      'taxes', (SELECT coalesce(jsonb_agg(to_jsonb(t) - 'record_id' ORDER BY t.origin, t.code <> 'HST_ON', t.code), '[]'::jsonb) FROM public.tfai_sale_taxes(p_company, v_day) t WHERE t.state = 'ACTIVE'),
      'notes', CASE WHEN r.id IS NULL THEN (SELECT x.content -> 'notes' FROM public.tfai_trade_now(p_company, 'LOOK') x) END, 'footer', CASE WHEN r.id IS NULL THEN (SELECT x.content -> 'footer' FROM public.tfai_trade_now(p_company, 'LOOK') x) END,
      'tags', (SELECT coalesce(jsonb_agg(z.tag ORDER BY lower(z.tag)), '[]'::jsonb) FROM (SELECT DISTINCT q.tag FROM (SELECT l.value ->> 'tag' AS tag FROM (SELECT v.content FROM public.tfai_sale_version v WHERE v.company_id = p_company ORDER BY v.set_at DESC LIMIT 300) v CROSS JOIN LATERAL jsonb_array_elements(coalesce(v.content -> 'lines', '[]'::jsonb)) l) q WHERE q.tag IS NOT NULL LIMIT 200) z),
      'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.original_filename) ORDER BY z.uploaded_at DESC), '[]'::jsonb) FROM (SELECT s.id, s.original_filename, s.uploaded_at FROM public.tfai_source_record s WHERE s.company_id = p_company ORDER BY s.uploaded_at DESC LIMIT 100) z)));
  END IF;
  IF p ? 'id' THEN RETURN jsonb_strip_nulls(v_out); END IF;
  RETURN v_out || (WITH a AS MATERIALIZED (SELECT x.* FROM public.tfai_sale_rows(p_company, v_kinds, NULL) x),
      h AS (SELECT a.* FROM a WHERE (v_state = 'ALL' OR (v_state = 'CREDIT_NOTE' AND a.kind = 'CREDIT_NOTE') OR (v_state = 'UNPAID' AND a.open_minor > 0) OR (v_state = 'REMIND' AND a.id IN (SELECT m.id FROM public.tfai_sale_reminders(p_company) m)) OR (a.state = v_state AND a.kind <> 'CREDIT_NOTE'))
              AND (v_q = '' OR position(v_q IN lower(concat_ws(' ', a.number, a.customer, a.content ->> 'title', a.content ->> 'reference', public.tfai_sale_money(a.total_minor, a.currency), public.tfai_minor_decimal(a.total_minor, a.currency)))) > 0)),
      t AS (SELECT h.*, row_number() OVER (ORDER BY h.state = 'DRAFT' DESC, coalesce(h.doc_date, h.created_at::date) DESC, h.created_at DESC, h.no DESC) AS k FROM h)
    SELECT jsonb_build_object('state', v_state, 'q', nullif(v_q, ''), 'offset', v_offset, 'count', (SELECT count(*) FROM h), 'all', (SELECT count(*) FROM a), 'states', (SELECT coalesce(jsonb_object_agg(z.s, z.n), '{}'::jsonb) FROM (SELECT CASE WHEN a.kind = 'CREDIT_NOTE' THEN 'CREDIT_NOTE' ELSE a.state END AS s, count(*) AS n FROM a GROUP BY 1 UNION ALL SELECT 'REMIND', count(*) FROM public.tfai_sale_reminders(p_company) WHERE v_kind = 'INVOICE') z WHERE z.n > 0),
      'sums', CASE WHEN v_kind = 'INVOICE' THEN (SELECT jsonb_build_object('unpaid', public.tfai_sale_money(coalesce(sum(public.tfai_sale_in_cad(a.figures, a.open_minor)), 0), 'CAD'), 'overdue', public.tfai_sale_money(coalesce(sum(public.tfai_sale_in_cad(a.figures, a.open_minor)) FILTER (WHERE a.end_date < v_today), 0), 'CAD'),
          'due_soon', public.tfai_sale_money(coalesce(sum(public.tfai_sale_in_cad(a.figures, a.open_minor)) FILTER (WHERE a.end_date BETWEEN v_today AND v_today + 30), 0), 'CAD'),
          'days', (SELECT round(avg(z.paid_on - z.doc_date)) FROM a z WHERE z.state = 'PAID' AND z.paid_on > v_today - 365),  -- days until paid, over the invoices paid in the last twelve months
          'gst', public.tfai_sale_money(coalesce(sum(round(public.tfai_sale_in_cad(a.figures, (a.figures ->> 'gst')::numeric) * a.open_minor / a.total_minor)), 0), 'CAD')) FROM a WHERE a.open_minor > 0) END,
      'rows', coalesce(jsonb_agg(public.tfai_sale_json(p_company, t) ORDER BY t.k), '[]'::jsonb)) FROM t WHERE t.k > v_offset AND t.k <= v_offset + 50);
END $fn$;

CREATE FUNCTION public.tfai_tool_sale_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_sale_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_sale_count(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_sale_count_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_sale_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_sale_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_sale_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_sale_act_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- the logo of a paper travels beside its text, so that the seal of the paper stays short. An older paper brings the logo it was issued with.
CREATE FUNCTION public.tfai_sale_logo(o public.tfai_output) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT jsonb_build_object('logo', 'data:' || l.type || ';base64,' || translate(encode(l.bytes, 'base64'), E'\n', '')) FROM public.tfai_trade_logo l
                    WHERE o.report ~ '^SALE_' AND l.company_id = o.company_id AND l.version_no::text = o.spec #>> '{sale,logo,version_no}' AND l.bytes IS NOT NULL), '{}'::jsonb)
$fn$;
-- the rate an invoice was issued with, in the shape of tfai_invoice_rate
CREATE FUNCTION public.tfai_sale_rate(p_company uuid, p_id uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (v.figures -> 'cad') - ARRAY['total', 'tax', 'taxes', 'parts'] FROM public.tfai_sale_version v WHERE v.company_id = p_company AND v.document_id = p_id ORDER BY v.version_no DESC LIMIT 1
$fn$;

-- ---- the lists, papers and copies that already exist learn the invoices that are made here
DO $do$
DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_agent_desk_next(uuid)', $a$      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN$a$, $a$      v_output := v_output || public.tfai_sale_logo(o);
      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN$a$],
    ['public.tfai_calendar_step(jsonb, text, jsonb)', $a$    PERFORM public.tfai_paper_ask();$a$, $a$    PERFORM public.tfai_paper_ask();
    PERFORM public.tfai_sale_due();$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)', $a$'catalog_logo_set', 'catalog_logo')$a$, $a$'catalog_logo_set', 'catalog_logo', 'sale_list', 'sale_count', 'sale_set', 'sale_do')$a$],
    ['public.tfai_client_copies(uuid)', $a$o.report <> 'CPA_ZIP' AND$a$, $a$o.report <> 'CPA_ZIP' AND o.report !~ '^SALE_' AND$a$],
    ['public.tfai_cpa_documents(uuid, public.tfai_fiscal_period)', $a$ORDER BY z.binding_no DESC LIMIT 1) b ON true)
    -- a part of a file$a$, $a$ORDER BY z.binding_no DESC LIMIT 1) b ON true
          -- an invoice made here has no file that came in: its own PDF is packed
          UNION ALL SELECT u.*, w.value ->> 'name', w.value ->> 'file_id', w.value ->> 'sha256', (w.value ->> 'size_bytes')::bigint, false
            FROM u JOIN public.tfai_customer_invoice y ON y.company_id = p_company AND y.made_id = u.source_id
            LEFT JOIN LATERAL public.tfai_sale_output_now(p_company, y.document_number, 1, CASE WHEN y.total_minor < 0 THEN 'CREDIT_NOTE' ELSE 'INVOICE' END) o ON true
            LEFT JOIN LATERAL jsonb_array_elements(CASE WHEN o.state = 'WRITTEN' THEN o.files END) w ON true)
    -- a part of a file$a$],
    ['public.tfai_document_open_do(uuid, bigint, jsonb)', $a$WHERE r.company_id = p_company AND r.output_id::text = f.origin)) THEN$a$, $a$WHERE r.company_id = p_company AND r.output_id::text = f.origin)
      AND NOT EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.company_id = p_company AND o.id::text = f.origin AND o.report ~ '^SALE_')) THEN$a$],
    ['public.tfai_home_waits(uuid)', $a$WHERE t.company_id = p_company AND t.state <> 'CLOSED'))$a$, $a$WHERE t.company_id = p_company AND t.state <> 'CLOSED'),
    'sale_drafts', (SELECT count(*) FROM public.tfai_sale_rows(p_company, '{INVOICE}', NULL) t WHERE t.state = 'DRAFT' AND t.plan_day IS NOT NULL), 'sale_reminders', (SELECT count(*) FROM public.tfai_sale_reminders(p_company)))$a$],
    ['public.tfai_inbox_change_do(uuid, bigint, jsonb)', $a$o.period_id = ANY (v_periods) AND o.state = 'WRITTEN'$a$, $a$o.period_id = ANY (v_periods) AND o.state = 'WRITTEN' AND o.report !~ '^SALE_'$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$c.class, c.payer, c.basis AS class_basis
$a$, $a$c.class, c.payer, c.basis AS class_basis, false AS made
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$'NONE', 'UNKNOWN', i.source_sha256, '', '', ''
$a$, $a$'NONE', 'UNKNOWN', i.source_sha256, '', '', '', i.made_id IS NOT NULL
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE'
     WHERE NOT$a$, $a$      LEFT JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE'
     WHERE NOT$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$       AND x.record_id = (public.tfai_invoice_reading(p_company, x.source_id)).id  -- one file$a$, $a$       AND (x.made OR r.id = (public.tfai_invoice_reading(p_company, x.source_id)).id)  -- one file$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$    v_included := upper($a$, $a$    IF d.made THEN v_other := d.total_minor - d.subtotal_minor - d.tax_minor; END IF;  -- the taxes beside the GST/HST
    v_included := upper($a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$      v_rate := public.tfai_invoice_rate(p_company, d.currency, d.issue_date);$a$, $a$      v_rate := CASE WHEN d.made AND v_func = 'CAD' THEN public.tfai_sale_rate(p_company, d.source_id) ELSE public.tfai_invoice_rate(p_company, d.currency, d.issue_date) END;  -- an invoice made here keeps the rate it was issued with$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$FROM public.tfai_customer_invoice o JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = o.record_id AND r.state = 'ACTIVE'$a$, $a$FROM public.tfai_customer_invoice o LEFT JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = o.record_id AND r.state = 'ACTIVE'$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$AND o.record_id = (public.tfai_invoice_reading(p_company, o.source_id)).id AND sign(o.total_minor) = sign(d.total_minor) AND (o.number_key = d.number_key$a$, $a$AND (o.made_id IS NOT NULL OR r.id = (public.tfai_invoice_reading(p_company, o.source_id)).id) AND sign(o.total_minor) = sign(d.total_minor) AND (o.number_key = d.number_key$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$    IF v_dup IS NOT NULL THEN f := f || jsonb_build_object('code', 'DUPLICATE'$a$, $a$    IF d.made THEN f := '[]'::jsonb; v_dup := NULL; END IF;  -- checked before it was issued
    IF v_dup IS NOT NULL THEN f := f || jsonb_build_object('code', 'DUPLICATE'$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$THEN jsonb_build_object('person', v_ans #> '{PAYMENT:,value}') ELSE '{}'::jsonb END;$a$, $a$THEN jsonb_build_object('person', v_ans #> '{PAYMENT:,value}') ELSE '{}'::jsonb END || CASE WHEN d.made THEN '{"made": true}'::jsonb ELSE '{}'::jsonb END;$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)', $a$SELECT z.*, s.original_filename AS name, s.copy_file_id,$a$, $a$SELECT z.*, coalesce(s.original_filename, z.number || '.pdf') AS name, coalesce(s.copy_file_id, CASE WHEN z.made THEN (SELECT w.value ->> 'file_id' FROM public.tfai_sale_output_now(p_company, z.number, 1, CASE WHEN z.total_minor < 0 THEN 'CREDIT_NOTE' ELSE 'INVOICE' END) o CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN o.state = 'WRITTEN' THEN o.files END) w LIMIT 1) END) AS copy_file_id,$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)', $a$d.currency, d.subtotal_minor, d.tax_minor, d.total_minor
$a$, $a$d.currency, d.subtotal_minor, d.tax_minor, d.total_minor, false AS made
$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)', $a$i.currency, i.subtotal_minor, i.tax_minor, i.total_minor
          FROM public.tfai_customer_invoice i JOIN public.tfai_extraction_record r$a$, $a$i.currency, i.subtotal_minor, i.tax_minor, i.total_minor, i.made_id IS NOT NULL
          FROM public.tfai_customer_invoice i LEFT JOIN public.tfai_extraction_record r$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)', $a$WHERE i.company_id = p_company AND r.id = (public.tfai_invoice_reading(p_company, i.source_id)).id$a$, $a$WHERE i.company_id = p_company AND (i.made_id IS NOT NULL OR r.id = (public.tfai_invoice_reading(p_company, i.source_id)).id)$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)', $a$        JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = z.source_id$a$, $a$        LEFT JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = z.source_id$a$],
    ['public.tfai_log_rule(text, jsonb)', $a$      ('PRESS_CONFIRMED', 'EVENT', true,$a$, $a$      ('SALE_SET', 'EVENT', false, CASE d ->> 'kind' WHEN 'QUOTE' THEN 'Quote ' WHEN 'PLAN' THEN 'Recurring invoice ' ELSE 'Invoice ' END || coalesce(d ->> 'number', 'draft ' || coalesce(d ->> 'no', '')) || CASE d ->> 'version_no' WHEN '1' THEN ' prepared' ELSE ' changed' END
        || CASE WHEN d ->> 'origin' = 'AI' THEN ' by the AI assistant' ELSE '' END || '.'),
      ('SALE_DONE', 'EVENT', false, CASE d ->> 'kind' WHEN 'QUOTE' THEN 'Quote ' WHEN 'PLAN' THEN 'Recurring invoice ' WHEN 'CREDIT_NOTE' THEN 'Credit note ' ELSE 'Invoice ' END || coalesce(d ->> 'number', 'draft ' || coalesce(d ->> 'no', '')) || CASE d ->> 'action'
          WHEN 'ISSUE' THEN ' issued.' WHEN 'OPEN' THEN ' opened.' WHEN 'SENT' THEN ' marked as sent on ' || coalesce(d ->> 'day', '') || '.' WHEN 'ACCEPT' THEN ' accepted by the customer on ' || coalesce(d ->> 'day', '') || '.' WHEN 'DECLINE' THEN ' declined by the customer on ' || coalesce(d ->> 'day', '') || '.'
          WHEN 'CONVERT' THEN ' made into an invoice draft.' WHEN 'DELETE' THEN ' deleted.' WHEN 'COPY' THEN ' copied into a new draft.' WHEN 'CREDIT' THEN ' credited with credit note ' || coalesce(d ->> 'made_number', '') || '.' WHEN 'CORRECT' THEN ' credited in full, a corrected draft is ready.'
          WHEN 'START' THEN ' started.' WHEN 'PAUSE' THEN ' paused.' WHEN 'RESUME' THEN ' resumed.' WHEN 'END' THEN ' ended.' WHEN 'REMIND' THEN ': reminder written on ' || coalesce(d ->> 'day', '') || '.' ELSE ': the PDF was asked for again.' END),
      ('SALE_PLAN_RUN', 'EVENT', false, 'Recurring invoice draft ' || coalesce(d ->> 'no', '') || ': ' || coalesce(d ->> 'drafts', '0') || ' invoice drafts prepared.'),
      ('PRESS_CONFIRMED', 'EVENT', true,$a$],
    ['public.tfai_output_held(public.tfai_output)', $a$  SELECT public.tfai_held($a$, $a$  SELECT o.report !~ '^SALE_' AND public.tfai_held($a$],
    ['public.tfai_output_kinds()', $a$    ('FREE_PAPER', 'P40', 'Paper', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL)$a$, $a$    ('FREE_PAPER', 'P40', 'Paper', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('SALE_INVOICE', '', 'Invoice', '50-Corp-Reports/YYYY/Invoices', '{PDF}', 'EVENT', ''),
    ('SALE_CREDIT', '', 'Credit note', '50-Corp-Reports/YYYY/Invoices', '{PDF}', 'EVENT', ''),
    ('SALE_QUOTE', '', 'Quote', '50-Corp-Reports/YYYY/Quotes', '{PDF}', 'EVENT', '')$a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)', $a$AND (NOT p ? 'report' OR o.report = p ->> 'report')),$a$, $a$AND CASE WHEN p ? 'report' THEN o.report = p ->> 'report' ELSE o.report !~ '^SALE_' END),$a$],
    ['public.tfai_output_order(uuid, bigint, text, integer, text, jsonb, uuid)', $a$    v_name := concat_ws(' ', nullif(k.no, ''), k.title, CASE WHEN k.basis IN ('FISCAL', 'CALENDAR', 'PAPER') THEN v_year END, nullif(p_variant, ''), 'v' || v_no);$a$, $a$    v_name := CASE WHEN p_report ~ '^SALE_' THEN p_variant  -- the file of an invoice has the number as its name
      ELSE concat_ws(' ', nullif(k.no, ''), k.title, CASE WHEN k.basis IN ('FISCAL', 'CALENDAR', 'PAPER') THEN v_year END, nullif(p_variant, ''), 'v' || v_no) END;$a$],
    ['public.tfai_output_outdated(public.tfai_output)', $a$  SELECT o.period_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_fiscal_period f$a$, $a$  SELECT o.report !~ '^SALE_' AND (o.period_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_fiscal_period f$a$],
    ['public.tfai_output_outdated(public.tfai_output)', $a$AND c.changed_at > o.requested_at)
$a$, $a$AND c.changed_at > o.requested_at))
$a$],
    ['public.tfai_output_totals(jsonb)', $a$('FORM', 'SLIP', 'PAPER', 'LETTER')$a$, $a$('FORM', 'SLIP', 'PAPER', 'LETTER', 'SALE')$a$],
    ['public.tfai_store_next(jsonb)', $a$      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN$a$, $a$      v_out := v_out || public.tfai_sale_logo(o);
      IF o.report IN ('EMPLOYEE_LIST', 'T4_DRAFTS') AND strpos(o.spec::text, '{{SIN:') > 0 THEN$a$],
    ['public.tfai_trade_logo_set_do(uuid, bigint, jsonb)', $a$SET bytes = NULL WHERE company_id = p_company AND bytes IS NOT NULL;$a$, $a$SET bytes = NULL WHERE company_id = p_company AND bytes IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.data #>> '{paper,sale,logo,version_no}' = tfai_trade_logo.version_no::text);  -- a paper that was issued with it can be written again$a$],
    ['public.tfai_trade_use(uuid, uuid)', $a$  SELECT CASE (SELECT r.kind FROM r)
    WHEN 'CUSTOMER' THEN (SELECT count(DISTINCT i.source_id) FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.customer_key IN (SELECT k.name_key FROM k) AND public.tfai_invoice_state(p_company, i.source_id) = 'ACCEPTED')$a$, $a$, s AS (SELECT DISTINCT v.document_id AS id, v.customer_id, l.value AS line FROM public.tfai_sale_version v LEFT JOIN LATERAL jsonb_array_elements(v.content -> 'lines') l ON true WHERE v.company_id = p_company
            AND NOT EXISTS (SELECT 1 FROM public.tfai_sale_event e WHERE e.company_id = p_company AND e.document_id = v.document_id AND e.event = 'DELETED'))
  SELECT CASE (SELECT r.kind FROM r)
    WHEN 'CUSTOMER' THEN (SELECT count(*) FROM (SELECT i.source_id FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.customer_key IN (SELECT k.name_key FROM k) AND public.tfai_invoice_state(p_company, i.source_id) = 'ACCEPTED'
                                                UNION SELECT s.id FROM s WHERE s.customer_id = p_id UNION SELECT y.id FROM public.tfai_payment y WHERE y.company_id = p_company AND y.party_id = p_id) q)
    WHEN 'PRODUCT' THEN (SELECT count(DISTINCT s.id) FROM s WHERE s.line ->> 'product' = p_id::text)$a$],
    ['public.tfai_trade_use(uuid, uuid)', $a$x.content -> 'taxes' ? ('T' || (SELECT r.no FROM r))) ELSE 0$a$, $a$x.content -> 'taxes' ? ('T' || (SELECT r.no FROM r))) + (SELECT count(DISTINCT s.id) FROM s WHERE s.line -> 'taxes' ? ('T' || (SELECT r.no FROM r))) ELSE 0$a$],
    ['public.tfai_year_facts(uuid, public.tfai_fiscal_period)', $a$       JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = d.record_id WHERE d.issue_date$a$, $a$       LEFT JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = d.record_id WHERE d.issue_date$a$]];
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

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(sale_|tool_sale_)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_sale_|sale_(list|count|set|act)_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('sale_list', 'tfai_tool_sale_list', true, 'DENY_SALE_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{kind,id,version_no,view,state,q,offset,day}', '{"version_no": {"type": "integer"}, "offset": {"type": "integer"}}', 'READ', 'ANY',
        'Quotes, invoices, credit notes and recurring invoices made here (kind QUOTE, INVOICE, CREDIT_NOTE or PLAN): a list of 50 with search (q), state and offset, for invoices with what is unpaid, overdue and due within 30 days; with id one of them with its values, figures, versions, events, paper and what is still missing, with version_no the paper of an earlier version of a quote; view FORM adds the customers, products, taxes, accounts and tags to choose from on that day.'),
       ('sale_count', 'tfai_tool_sale_count', true, 'DENY_SALE_COUNT', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{kind,id,values}', '{"values": {"type": "object"}}', 'READ', 'ANY',
        'Count a quote, an invoice or a recurring invoice without recording it: values as in sale_set. The answer holds the amounts of the lines, discount, each tax, total, the value in CAD, the finished paper, every field with a fault and what is missing before it can be issued. Never calculate these amounts yourself.'),
       ('sale_set', 'tfai_tool_sale_set', true, 'DENY_SALE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{kind,id,new_id,version_no,values}', '{"version_no": {"type": "integer"}, "values": {"type": "object"}}', 'WRITE', 'ANY',
        'Prepare or change a draft of a quote, an invoice or a recurring invoice. values: customer (id from catalog_list), date, currency, language EN, ZH or ZHT, title, reference, terms or due, until (quote), discount_kind and discount, notes, footer, lines [{product, description, quantity, unit, price, taxes [codes], account, tag}]; for a recurring invoice every, unit, first, end_kind, end_day, end_count. To change one: id and version_no. E-FIELDS names every field with a fault. Only a person in the web app opens a quote or issues an invoice.'),
       ('sale_do', 'tfai_tool_sale_do', true, 'DENY_SALE_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{id,action,version_no,seal,new_id,day,amount,reason,note,file}', '{"version_no": {"type": "integer"}}', 'WRITE', 'ANY',
        'What a person does with a quote, an invoice or a recurring invoice: open, issue, mark as mailed, accept, decline, make an invoice of a quote, copy, credit, correct, start, pause, resume, end, ask for the PDF again. In the web app only.');
