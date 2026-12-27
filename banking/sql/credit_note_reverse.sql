-- Reverse of credit_note_out.sql: refused while a credit note is registered.
SET LOCAL ROLE tfai_svc;
DO $do$ BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_supplier_document WHERE total_minor < 0) OR EXISTS (SELECT 1 FROM public.tfai_customer_invoice WHERE total_minor < 0) THEN
    RAISE EXCEPTION 'E-CREDIT-NOTE-HISTORY: a credit note is registered; this step is not taken back';
  END IF;
END $do$;
RESET ROLE;
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$v_tax IS NOT NULL AND abs(v_tax) > abs(v_total) THEN$a$,
$a$v_tax IS NOT NULL AND v_tax > v_total THEN$a$],
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$      IF sign(v_amt) = -sign(v_total) THEN PERFORM$a$,
$a$      IF v_amt < 0 THEN PERFORM$a$],
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$  IF sign(v_sub) = -sign(v_total) OR sign(v_tax) = -sign(v_total) THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN sign(v_sub) = -sign(v_total) THEN 'subtotal' ELSE 'tax_amount' END));$a$,
$a$  IF v_sub < 0 OR v_tax < 0 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN v_sub < 0 THEN 'subtotal' ELSE 'tax_amount' END));$a$],
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$  IF v_total = 0 THEN$a$,
$a$  IF v_total <= 0 THEN$a$],
    ['public.tfai_customer_invoice_register(uuid,bigint,uuid)',
$a$    IF v ? k AND sign(public.tfai_reading_minor(v ->> k, r.currency)) = -sign(public.tfai_reading_minor(v ->> 'total', r.currency)) THEN$a$,
$a$    IF v ? k AND public.tfai_reading_minor(v ->> k, r.currency) < 0 THEN$a$],
    ['public.tfai_customer_invoice_register(uuid,bigint,uuid)',
$a$  IF public.tfai_reading_minor(v ->> 'total', r.currency) = 0 THEN$a$,
$a$  IF public.tfai_reading_minor(v ->> 'total', r.currency) <= 0 THEN$a$],
    ['public.tfai_supdoc_propose_plan_do(uuid,bigint,jsonb)',
$a$  IF d.total_minor < 0 THEN PERFORM public.tfai_refuse('E-KIND-UNSUPPORTED', jsonb_build_object('field', 'document_id')); END IF;  -- a credit note is no expense of its own
  IF d.totals_state = 'MISMATCH' THEN$a$,
$a$  IF d.totals_state = 'MISMATCH' THEN$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$    IF p_side = 'EXPENSE' AND v_tax <> 0 AND coalesce(g.registered$a$,
$a$    IF p_side = 'EXPENSE' AND v_tax > 0 AND coalesce(g.registered$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$d.issue_date >= g.since);
      IF v_tax <> 0 THEN
$a$,
$a$d.issue_date >= g.since);
      IF v_tax > 0 THEN
$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$AND sign(o.total_minor) = sign(d.total_minor) AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256)
$a$,
$a$AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256)
$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$         AND sign(o.total_minor) = sign(d.total_minor) AND (o.source_sha256 = d.source_sha256 OR (o.supplier_key = d.party_key AND$a$,
$a$         AND (o.source_sha256 = d.source_sha256 OR (o.supplier_key = d.party_key AND$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$    IF abs(v_tax) > round(abs(v_sub) * v_rates[cardinality(v_rates)] / 100) + 1 + jsonb_array_length(d.lines) THEN$a$,
$a$    IF v_tax > round(v_sub * v_rates[cardinality(v_rates)] / 100) + 1 + jsonb_array_length(d.lines) THEN$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$ON l.cur = d.cur AND l.amt > 0 AND l.amt < d.total AND l.date$a$,
$a$ON l.cur = d.cur AND l.amt < d.total AND l.date$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$WHERE NOT dup AND NOT owner_paid AND total > 0 AND NOT m ? id::text)$a$,
$a$WHERE NOT dup AND NOT owner_paid AND NOT m ? id::text)$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$l.cur = r.cur AND l.amt > 0 AND l.amt < r.total AND l.date$a$,
$a$l.cur = r.cur AND l.amt < r.total AND l.date$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$            WHERE NOT d.dup AND NOT d.owner_paid AND d.total > 0 ORDER BY d.issue, d.id LOOP
    CONTINUE WHEN m ? r.id::text;$a$,
$a$            WHERE NOT d.dup AND NOT d.owner_paid ORDER BY d.issue, d.id LOOP
    CONTINUE WHEN m ? r.id::text;$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$                    AND (d.total < r.amt OR EXISTS (SELECT 1 FROM jsonb_to_recordset(p_docs) k (pkey text, cur text, total bigint) WHERE k.pkey = d.pkey AND k.cur = d.cur AND k.total < 0)) AND public.tfai_party_in(d.party, r.descr, true))  -- a credit note makes the payment smaller than its invoice$a$,
$a$                    AND d.total < r.amt AND public.tfai_party_in(d.party, r.descr, true))$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$abs(l.val - d.total * d.fx) <= abs(d.total * d.fx) * 0.03$a$,
$a$abs(l.val - d.total * d.fx) <= d.total * d.fx * 0.03$a$],
    ['public.tfai_invoice_match_ledger(jsonb,jsonb,jsonb)',
$a$LEFT JOIN eq ON eq.id = d.id AND eq.key = u.key WHERE sign(coalesce(u.gross, u.net)) <> -sign(d.gross[1])
$a$,
$a$LEFT JOIN eq ON eq.id = d.id AND eq.key = u.key
$a$],
    ['public.tfai_invoice_match_ledger(jsonb,jsonb,jsonb)',
$a$SELECT d.id, u.key, CASE WHEN eq.id IS NOT NULL THEN 3 WHEN d.gross_all IS NOT NULL AND u.gross = d.gross_all[1] THEN 7 WHEN public.tfai_party_in(d.party, u.descr) THEN 4$a$,
$a$SELECT d.id, u.key, CASE WHEN eq.id IS NOT NULL THEN 3 WHEN public.tfai_party_in(d.party, u.descr) THEN 4$a$],
    ['public.tfai_invoice_ledger_state(text,jsonb,jsonb,jsonb,boolean,date,date)',
$a$  ELSIF (CASE WHEN l ->> 'how' = 'PARTS' THEN EXISTS (SELECT 1 FROM jsonb_array_elements_text(u -> 'days') x WHERE abs(x::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? x)
             ELSE abs((u ->> 'date')::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? (u ->> 'date') AND u ->> 'date' IS DISTINCT FROM d ->> 'entry' END) THEN$a$,
$a$  ELSIF abs((u ->> 'date')::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? (u ->> 'date') AND u ->> 'date' IS DISTINCT FROM d ->> 'entry' THEN$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$THEN 'PAID_NO_LINE' ELSE 'NOT_CHECKED' END
      WHEN (d ->> 'total')::bigint < 0 THEN 'CREDIT'
      WHEN v_end >= v_today THEN 'UNPAID'$a$,
$a$THEN 'PAID_NO_LINE' ELSE 'NOT_CHECKED' END
      WHEN v_end >= v_today THEN 'UNPAID'$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  lm := public.tfai_invoice_match_ledger(docs, v_units, v_ans);
  j := public.tfai_invoice_join_parts(docs, v_units, v_ans, lm, per.start_date, per.end_date);  -- an invoice booked payment by payment
  v_units := j -> 'units';
  lm := j -> 'match';
$a$,
$a$  lm := public.tfai_invoice_match_ledger(docs, v_units, v_ans);
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_all) x WHERE (x ->> 'total')::bigint < 0) THEN  -- a credit note can come back as money: the lines of the other direction, with a minus sign
    v_lines := v_lines || (SELECT coalesce(jsonb_agg(x || jsonb_build_object('amt', -(x ->> 'amt')::bigint, 'famt', -(x ->> 'famt')::bigint, 'val', -(x ->> 'val')::bigint)), '[]'::jsonb)
      FROM public.tfai_invoice_lines(p_company, CASE p_side WHEN 'EXPENSE' THEN 'INCOME' ELSE 'EXPENSE' END, v_since - 5, per.end_date + 270) x);
  END IF;
  pm := public.tfai_invoice_match_bank(p_side, v_all, v_lines, v_ans);
$a$,
$a$  pm := public.tfai_invoice_match_bank(p_side, v_all, v_lines, v_ans);
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  lm jsonb;
  j jsonb;
$a$,
$a$  lm jsonb;
$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$  IF v_value < 0 THEN  -- a credit note
    SELECT jsonb_agg(x || jsonb_build_object('debit_minor', -(x ->> 'credit_minor')::bigint, 'credit_minor', -(x ->> 'debit_minor')::bigint) ORDER BY n) INTO v_lines FROM jsonb_array_elements(v_lines) WITH ORDINALITY q (x, n);
  END IF;
  v_reason := left(CASE WHEN v_value < 0 THEN 'Credit note ' WHEN d ->> 'kind' = 'RENT' THEN 'Rent ' WHEN d ->> 'kind' = 'ALLOWANCE' THEN 'Allowance ' ELSE 'Invoice ' END$a$,
$a$  v_reason := left(CASE d ->> 'kind' WHEN 'RENT' THEN 'Rent ' WHEN 'ALLOWANCE' THEN 'Allowance ' ELSE 'Invoice ' END$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$      IF v_own <> 0 THEN v_lines$a$,
$a$      IF v_own > 0 THEN v_lines$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$      v_lines := '[]'::jsonb;
    END IF;
    IF v_itc <> 0 THEN$a$,
$a$      v_lines := '[]'::jsonb;
    END IF;
    IF v_itc > 0 THEN$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$    IF v_own <> v_value THEN
$a$,
$a$    IF v_own < v_value THEN
$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$'credit_minor', v_value - v_itc));
    IF v_itc <> 0 THEN$a$,
$a$'credit_minor', v_value - v_itc));
    IF v_itc > 0 THEN$a$],
    ['public.tfai_gst_credits(uuid,date,date,text)',
$a$   WHERE (d ->> 'itc')::bigint <> 0 AND$a$,
$a$   WHERE (d ->> 'itc')::bigint > 0 AND$a$],
    ['public.tfai_gst_rate_of(bigint,bigint,date)',
$a$   WHERE p_tax <> 0 AND sign(p_value) = sign(p_tax) AND abs(p_value) > abs(p_tax) ORDER BY$a$,
$a$   WHERE p_tax > 0 AND p_value > p_tax ORDER BY$a$],
    ['public.tfai_gst_compute(uuid,date,date,text)',
$a$d WHERE (d ->> 'tax_value')::bigint <> 0;$a$,
$a$d WHERE (d ->> 'tax_value')::bigint > 0;$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;
DROP FUNCTION public.tfai_invoice_join_parts(jsonb, jsonb, jsonb, jsonb, date, date);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
UPDATE public.tfai_tool SET description = replace(description, ' A credit note has the kind of the document it takes back (BILL, RECEIPT or INVOICE); give its subtotal, taxes, total and lines with a minus sign.', '') WHERE name = 'extraction_submit';
ALTER TABLE public.tfai_supplier_document DROP CONSTRAINT tfai_supplier_document_subtotal_minor_check, DROP CONSTRAINT tfai_supplier_document_tax_minor_check, DROP CONSTRAINT tfai_supplier_document_total_minor_check, DROP CONSTRAINT tfai_supplier_document_sign_check,
  ADD CONSTRAINT tfai_supplier_document_subtotal_minor_check CHECK (subtotal_minor BETWEEN 0 AND 1000000000000000), ADD CONSTRAINT tfai_supplier_document_tax_minor_check CHECK (tax_minor BETWEEN 0 AND 1000000000000000),
  ADD CONSTRAINT tfai_supplier_document_total_minor_check CHECK (total_minor BETWEEN 1 AND 1000000000000000);
ALTER TABLE public.tfai_customer_invoice DROP CONSTRAINT tfai_customer_invoice_subtotal_minor_check, DROP CONSTRAINT tfai_customer_invoice_tax_minor_check, DROP CONSTRAINT tfai_customer_invoice_total_minor_check, DROP CONSTRAINT tfai_customer_invoice_sign_check,
  ADD CONSTRAINT tfai_customer_invoice_subtotal_minor_check CHECK (subtotal_minor BETWEEN 0 AND 1000000000000000), ADD CONSTRAINT tfai_customer_invoice_tax_minor_check CHECK (tax_minor BETWEEN 0 AND 1000000000000000),
  ADD CONSTRAINT tfai_customer_invoice_total_minor_check CHECK (total_minor BETWEEN 1 AND 1000000000000000);

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 75;
UPDATE public.tfai_instance SET schema_head = 75;
