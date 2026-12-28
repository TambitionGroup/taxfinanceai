-- R-091 (design section 11.10): an invoice paid in parts, and one with a credit note, agree by their sums. A credit note is a document of its side with minus
-- amounts: it takes its amount off the payment, comes back as money, or waits as a credit; its tax is taken back on both sides.
ALTER TABLE public.tfai_supplier_document DROP CONSTRAINT tfai_supplier_document_subtotal_minor_check, DROP CONSTRAINT tfai_supplier_document_tax_minor_check, DROP CONSTRAINT tfai_supplier_document_total_minor_check,
  ADD CONSTRAINT tfai_supplier_document_subtotal_minor_check CHECK (abs(subtotal_minor) <= 1000000000000000), ADD CONSTRAINT tfai_supplier_document_tax_minor_check CHECK (abs(tax_minor) <= 1000000000000000),
  ADD CONSTRAINT tfai_supplier_document_total_minor_check CHECK (total_minor <> 0 AND abs(total_minor) <= 1000000000000000),
  ADD CONSTRAINT tfai_supplier_document_sign_check CHECK (sign(coalesce(subtotal_minor, 0)) <> -sign(total_minor) AND sign(coalesce(tax_minor, 0)) <> -sign(total_minor));
ALTER TABLE public.tfai_customer_invoice DROP CONSTRAINT tfai_customer_invoice_subtotal_minor_check, DROP CONSTRAINT tfai_customer_invoice_tax_minor_check, DROP CONSTRAINT tfai_customer_invoice_total_minor_check,
  ADD CONSTRAINT tfai_customer_invoice_subtotal_minor_check CHECK (abs(subtotal_minor) <= 1000000000000000), ADD CONSTRAINT tfai_customer_invoice_tax_minor_check CHECK (abs(tax_minor) <= 1000000000000000),
  ADD CONSTRAINT tfai_customer_invoice_total_minor_check CHECK (total_minor <> 0 AND abs(total_minor) <= 1000000000000000),
  ADD CONSTRAINT tfai_customer_invoice_sign_check CHECK (sign(coalesce(subtotal_minor, 0)) <> -sign(total_minor) AND sign(coalesce(tax_minor, 0)) <> -sign(total_minor));
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- An invoice that the ledger holds payment by payment: for a document whose amount no posting shows, the postings of the same party that follow each
-- other and give its amount together count as one. Postings of the year and of another year are never put together, so the classes still add up to the ledger.
CREATE FUNCTION public.tfai_invoice_join_parts(p_docs jsonb, p_units jsonb, p_ans jsonb, p_match jsonb, p_from date, p_to date) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  m jsonb := p_match;
  v_units jsonb := p_units;
  v_held text[];
  d record;
  v_keys text[];
  u jsonb;
BEGIN
  -- what is fixed: the posting of a sure pair whose amount agrees or that a person accepted, and what a person answered about a posting
  SELECT coalesce(array_agg(x.key), '{}') INTO v_held FROM (
    SELECT e.value ->> 'key' AS key FROM jsonb_each(m) e JOIN jsonb_array_elements(p_docs) o (d) ON o.d ->> 'id' = e.key JOIN jsonb_array_elements(p_units) z (u) ON z.u ->> 'key' = e.value ->> 'key'
     WHERE (e.value ->> 'sure')::boolean AND (e.value ->> 'how' IN ('ACCEPTED', 'REFERENCE', 'TOGETHER') OR o.d -> 'gross' @> jsonb_build_array(z.u -> 'gross') OR (z.u ->> 'gross' IS NULL AND o.d -> 'net' || (o.d -> 'gross') @> jsonb_build_array(z.u -> 'net')))
    UNION SELECT substr(a.subject, 9) FROM jsonb_to_recordset(p_ans) a (subject text, question text, answer text) WHERE a.subject LIKE 'POSTING:%' AND a.question = 'NO_INVOICE' AND a.answer = 'YES') x;
  FOR d IN SELECT * FROM jsonb_to_recordset(p_docs) q (id uuid, party text, nkey text, issue date, due date, gross bigint[], total bigint, waits boolean, dup boolean, no_entry boolean, share numeric)
            WHERE NOT q.dup AND NOT q.no_entry AND NOT q.waits AND q.total > 0 AND q.share > 0 AND NOT coalesce(m #>> ARRAY[q.id::text, 'key'] = ANY (v_held), false) ORDER BY q.issue, q.id LOOP
    v_keys := NULL;
    SELECT z.keys INTO v_keys FROM (
      WITH o AS (SELECT x ->> 'key' AS key, x ->> 'date' BETWEEN p_from::text AND p_to::text AS inside, (x ->> 'gross')::bigint AS gross,
                        row_number() OVER (PARTITION BY x ->> 'date' BETWEEN p_from::text AND p_to::text ORDER BY x ->> 'date', x ->> 'key') AS n
                   FROM jsonb_array_elements(v_units) x
                  WHERE (x ->> 'needs')::boolean AND (x ->> 'gross')::bigint > 0 AND (x ->> 'gross')::bigint < (SELECT max(g) FROM unnest(d.gross) g) AND NOT x ->> 'key' = ANY (v_held)
                    AND (x ->> 'date')::date BETWEEN d.issue - 5 AND coalesce(d.due, d.issue) + 180
                    AND (public.tfai_party_in(d.party, x ->> 'descr', true) OR public.tfai_number_in(d.nkey, d.party, x ->> 'descr'))
                    AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.question = 'LEDGER' AND a.target = x ->> 'key' AND (a.answer = 'ACCEPT' OR a.subject = 'DOC:' || d.id)))
      SELECT a.inside, a.n, array_agg(b.key) OVER w AS keys, sum(b.gross) OVER w AS total FROM o a JOIN o b ON b.inside = a.inside AND b.n BETWEEN a.n AND a.n + 11 WINDOW w AS (PARTITION BY a.key ORDER BY b.n)) z
     WHERE cardinality(z.keys) > 1 AND z.total = ANY (d.gross) ORDER BY z.inside DESC, z.n, cardinality(z.keys) LIMIT 1;
    CONTINUE WHEN v_keys IS NULL;
    SELECT jsonb_build_object('key', left(encode(sha256(convert_to(string_agg(x ->> 'key', '|' ORDER BY x ->> 'date', x ->> 'key'), 'UTF8')), 'hex'), 24), 'date', min(x ->> 'date'), 'days', jsonb_agg(DISTINCT x ->> 'date'),
             'descr', left(string_agg(DISTINCT x ->> 'descr', '; '), 400), 'net', sum((x ->> 'net')::bigint), 'tax', CASE WHEN bool_and(x ->> 'tax' IS NOT NULL) THEN sum((x ->> 'tax')::bigint) END, 'gross', sum((x ->> 'gross')::bigint),
             'needs', bool_or((x ->> 'needs')::boolean), 'asset', bool_or((x ->> 'asset')::boolean), 'parts', count(*), 'rows', jsonb_path_query_array(jsonb_agg(x -> 'rows' ORDER BY x ->> 'date', x ->> 'key'), '$[*][*]'))
      INTO u FROM jsonb_array_elements(v_units) x WHERE x ->> 'key' = ANY (v_keys);
    SELECT jsonb_agg(x ORDER BY n) || jsonb_build_array(u) INTO v_units FROM jsonb_array_elements(v_units) WITH ORDINALITY q (x, n) WHERE NOT x ->> 'key' = ANY (v_keys);
    v_units := coalesce(v_units, jsonb_build_array(u));
    SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) INTO m FROM jsonb_each(m) e WHERE NOT e.value ->> 'key' = ANY (v_keys);  -- what only looked like one of them is free again
    m := m || jsonb_build_object(d.id::text, jsonb_build_object('key', u ->> 'key', 'sure', true, 'how', 'PARTS'));
    v_held := v_held || (u ->> 'key');
  END LOOP;
  RETURN jsonb_build_object('units', v_units, 'match', m);
END
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$  IF v_total <= 0 THEN$a$,
$a$  IF v_total = 0 THEN$a$],
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$  IF v_sub < 0 OR v_tax < 0 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN v_sub < 0 THEN 'subtotal' ELSE 'tax_amount' END));$a$,
$a$  IF sign(v_sub) = -sign(v_total) OR sign(v_tax) = -sign(v_total) THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN sign(v_sub) = -sign(v_total) THEN 'subtotal' ELSE 'tax_amount' END));$a$],
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$      IF v_amt < 0 THEN PERFORM$a$,
$a$      IF sign(v_amt) = -sign(v_total) THEN PERFORM$a$],
    ['public.tfai_supdoc_register_do(uuid,bigint,jsonb)',
$a$v_tax IS NOT NULL AND v_tax > v_total THEN$a$,
$a$v_tax IS NOT NULL AND abs(v_tax) > abs(v_total) THEN$a$],
    ['public.tfai_customer_invoice_register(uuid,bigint,uuid)',
$a$  IF public.tfai_reading_minor(v ->> 'total', r.currency) <= 0 THEN$a$,
$a$  IF public.tfai_reading_minor(v ->> 'total', r.currency) = 0 THEN$a$],
    ['public.tfai_customer_invoice_register(uuid,bigint,uuid)',
$a$    IF v ? k AND public.tfai_reading_minor(v ->> k, r.currency) < 0 THEN$a$,
$a$    IF v ? k AND sign(public.tfai_reading_minor(v ->> k, r.currency)) = -sign(public.tfai_reading_minor(v ->> 'total', r.currency)) THEN$a$],
    ['public.tfai_supdoc_propose_plan_do(uuid,bigint,jsonb)',
$a$  IF d.totals_state = 'MISMATCH' THEN$a$,
$a$  IF d.total_minor < 0 THEN PERFORM public.tfai_refuse('E-KIND-UNSUPPORTED', jsonb_build_object('field', 'document_id')); END IF;  -- a credit note is no expense of its own
  IF d.totals_state = 'MISMATCH' THEN$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$    IF v_tax > round(v_sub * v_rates[cardinality(v_rates)] / 100) + 1 + jsonb_array_length(d.lines) THEN$a$,
$a$    IF abs(v_tax) > round(abs(v_sub) * v_rates[cardinality(v_rates)] / 100) + 1 + jsonb_array_length(d.lines) THEN$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$         AND (o.source_sha256 = d.source_sha256 OR (o.supplier_key = d.party_key AND$a$,
$a$         AND sign(o.total_minor) = sign(d.total_minor) AND (o.source_sha256 = d.source_sha256 OR (o.supplier_key = d.party_key AND$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256)
$a$,
$a$AND sign(o.total_minor) = sign(d.total_minor) AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256)
$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$d.issue_date >= g.since);
      IF v_tax > 0 THEN
$a$,
$a$d.issue_date >= g.since);
      IF v_tax <> 0 THEN
$a$],
    ['public.tfai_invoice_documents(uuid,text,date,date)',
$a$    IF p_side = 'EXPENSE' AND v_tax > 0 AND coalesce(g.registered$a$,
$a$    IF p_side = 'EXPENSE' AND v_tax <> 0 AND coalesce(g.registered$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$abs(l.val - d.total * d.fx) <= d.total * d.fx * 0.03$a$,
$a$abs(l.val - d.total * d.fx) <= abs(d.total * d.fx) * 0.03$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$                    AND d.total < r.amt AND public.tfai_party_in(d.party, r.descr, true))$a$,
$a$                    AND (d.total < r.amt OR EXISTS (SELECT 1 FROM jsonb_to_recordset(p_docs) k (pkey text, cur text, total bigint) WHERE k.pkey = d.pkey AND k.cur = d.cur AND k.total < 0)) AND public.tfai_party_in(d.party, r.descr, true))  -- a credit note makes the payment smaller than its invoice$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$            WHERE NOT d.dup AND NOT d.owner_paid ORDER BY d.issue, d.id LOOP
    CONTINUE WHEN m ? r.id::text;$a$,
$a$            WHERE NOT d.dup AND NOT d.owner_paid AND d.total > 0 ORDER BY d.issue, d.id LOOP
    CONTINUE WHEN m ? r.id::text;$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$l.cur = r.cur AND l.amt < r.total AND l.date$a$,
$a$l.cur = r.cur AND l.amt > 0 AND l.amt < r.total AND l.date$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$WHERE NOT dup AND NOT owner_paid AND NOT m ? id::text)$a$,
$a$WHERE NOT dup AND NOT owner_paid AND total > 0 AND NOT m ? id::text)$a$],
    ['public.tfai_invoice_match_bank(text,jsonb,jsonb,jsonb)',
$a$ON l.cur = d.cur AND l.amt < d.total AND l.date$a$,
$a$ON l.cur = d.cur AND l.amt > 0 AND l.amt < d.total AND l.date$a$],
    ['public.tfai_invoice_match_ledger(jsonb,jsonb,jsonb)',
$a$SELECT d.id, u.key, CASE WHEN eq.id IS NOT NULL THEN 3 WHEN public.tfai_party_in(d.party, u.descr) THEN 4$a$,
$a$SELECT d.id, u.key, CASE WHEN eq.id IS NOT NULL THEN 3 WHEN d.gross_all IS NOT NULL AND u.gross = d.gross_all[1] THEN 7 WHEN public.tfai_party_in(d.party, u.descr) THEN 4$a$],
    ['public.tfai_invoice_match_ledger(jsonb,jsonb,jsonb)',
$a$LEFT JOIN eq ON eq.id = d.id AND eq.key = u.key
$a$,
$a$LEFT JOIN eq ON eq.id = d.id AND eq.key = u.key WHERE sign(coalesce(u.gross, u.net)) <> -sign(d.gross[1])
$a$],
    ['public.tfai_invoice_ledger_state(text,jsonb,jsonb,jsonb,boolean,date,date)',
$a$  ELSIF abs((u ->> 'date')::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? (u ->> 'date') AND u ->> 'date' IS DISTINCT FROM d ->> 'entry' THEN$a$,
$a$  ELSIF (CASE WHEN l ->> 'how' = 'PARTS' THEN EXISTS (SELECT 1 FROM jsonb_array_elements_text(u -> 'days') x WHERE abs(x::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? x)
             ELSE abs((u ->> 'date')::date - (d ->> 'issue')::date) > 7 AND NOT d -> 'paid_on' ? (u ->> 'date') AND u ->> 'date' IS DISTINCT FROM d ->> 'entry' END) THEN$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  lm jsonb;
$a$,
$a$  lm jsonb;
  j jsonb;
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  pm := public.tfai_invoice_match_bank(p_side, v_all, v_lines, v_ans);
$a$,
$a$  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_all) x WHERE (x ->> 'total')::bigint < 0) THEN  -- a credit note can come back as money: the lines of the other direction, with a minus sign
    v_lines := v_lines || (SELECT coalesce(jsonb_agg(x || jsonb_build_object('amt', -(x ->> 'amt')::bigint, 'famt', -(x ->> 'famt')::bigint, 'val', -(x ->> 'val')::bigint)), '[]'::jsonb)
      FROM public.tfai_invoice_lines(p_company, CASE p_side WHEN 'EXPENSE' THEN 'INCOME' ELSE 'EXPENSE' END, v_since - 5, per.end_date + 270) x);
  END IF;
  pm := public.tfai_invoice_match_bank(p_side, v_all, v_lines, v_ans);
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  lm := public.tfai_invoice_match_ledger(docs, v_units, v_ans);
$a$,
$a$  lm := public.tfai_invoice_match_ledger(docs, v_units, v_ans);
  j := public.tfai_invoice_join_parts(docs, v_units, v_ans, lm, per.start_date, per.end_date);  -- an invoice booked payment by payment
  v_units := j -> 'units';
  lm := j -> 'match';
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$THEN 'PAID_NO_LINE' ELSE 'NOT_CHECKED' END
      WHEN v_end >= v_today THEN 'UNPAID'$a$,
$a$THEN 'PAID_NO_LINE' ELSE 'NOT_CHECKED' END
      WHEN (d ->> 'total')::bigint < 0 THEN 'CREDIT'
      WHEN v_end >= v_today THEN 'UNPAID'$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$'credit_minor', v_value - v_itc));
    IF v_itc > 0 THEN$a$,
$a$'credit_minor', v_value - v_itc));
    IF v_itc <> 0 THEN$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$    IF v_own < v_value THEN
$a$,
$a$    IF v_own <> v_value THEN
$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$      v_lines := '[]'::jsonb;
    END IF;
    IF v_itc > 0 THEN$a$,
$a$      v_lines := '[]'::jsonb;
    END IF;
    IF v_itc <> 0 THEN$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$      IF v_own > 0 THEN v_lines$a$,
$a$      IF v_own <> 0 THEN v_lines$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$  v_reason := left(CASE d ->> 'kind' WHEN 'RENT' THEN 'Rent ' WHEN 'ALLOWANCE' THEN 'Allowance ' ELSE 'Invoice ' END$a$,
$a$  IF v_value < 0 THEN  -- a credit note
    SELECT jsonb_agg(x || jsonb_build_object('debit_minor', -(x ->> 'credit_minor')::bigint, 'credit_minor', -(x ->> 'debit_minor')::bigint) ORDER BY n) INTO v_lines FROM jsonb_array_elements(v_lines) WITH ORDINALITY q (x, n);
  END IF;
  v_reason := left(CASE WHEN v_value < 0 THEN 'Credit note ' WHEN d ->> 'kind' = 'RENT' THEN 'Rent ' WHEN d ->> 'kind' = 'ALLOWANCE' THEN 'Allowance ' ELSE 'Invoice ' END$a$],
    ['public.tfai_gst_credits(uuid,date,date,text)',
$a$   WHERE (d ->> 'itc')::bigint > 0 AND$a$,
$a$   WHERE (d ->> 'itc')::bigint <> 0 AND$a$],
    ['public.tfai_gst_rate_of(bigint,bigint,date)',
$a$   WHERE p_tax > 0 AND p_value > p_tax ORDER BY$a$,
$a$   WHERE p_tax <> 0 AND sign(p_value) = sign(p_tax) AND abs(p_value) > abs(p_tax) ORDER BY$a$],
    ['public.tfai_gst_compute(uuid,date,date,text)',
$a$d WHERE (d ->> 'tax_value')::bigint > 0;$a$,
$a$d WHERE (d ->> 'tax_value')::bigint <> 0;$a$]];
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
REVOKE ALL ON FUNCTION public.tfai_invoice_join_parts(jsonb, jsonb, jsonb, jsonb, date, date) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
UPDATE public.tfai_tool SET description = description || ' A credit note has the kind of the document it takes back (BILL, RECEIPT or INVOICE); give its subtotal, taxes, total and lines with a minus sign.' WHERE name = 'extraction_submit';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 76;
UPDATE public.tfai_instance SET schema_head = 76;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
