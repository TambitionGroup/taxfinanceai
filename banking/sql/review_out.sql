-- Section 3: the review connected to what exists. An invoice counts only when a person accepted it; the check, the papers of the CPA, the proposals and the waiting list follow that one rule.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$  v_no boolean;
$a$,
$a$  v_no boolean;
  v_state text;  -- what a person said about it, WAITING before that
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    f := '[]'::jsonb;
    v_task := NULL;
$a$,
$a$    f := '[]'::jsonb;
    v_state := public.tfai_invoice_state(p_company, d.source_id);
    v_task := NULL;
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$AND o.source_id <> d.source_id AND (o.issue_date, o.seq) < (d.issue_date, d.seq) AND NOT public.tfai_invoice_out(p_company, o.source_id)
$a$,
$a$AND o.source_id <> d.source_id AND NOT public.tfai_invoice_out(p_company, o.source_id) AND o.record_id = (public.tfai_invoice_reading(p_company, o.source_id)).id
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$AND d.issue_date - o.issue_date <= 3 AND (o.number_key IS NULL OR d.number_key IS NULL)))))
$a$,
$a$AND abs(d.issue_date - o.issue_date) <= 3 AND (o.number_key IS NULL OR d.number_key IS NULL)))))
         AND CASE WHEN (o.issue_date, o.seq) < (d.issue_date, d.seq) THEN v_state <> 'ACCEPTED' OR public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' ELSE v_state <> 'ACCEPTED' AND public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' END  -- of two accepted ones the later is the double; one that waits is held against the accepted one
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$AND o.source_id <> d.source_id AND o.seq < d.seq AND NOT public.tfai_invoice_out(p_company, o.source_id) AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256) ORDER BY o.seq LIMIT 1;$a$,
$a$AND o.source_id <> d.source_id AND NOT public.tfai_invoice_out(p_company, o.source_id) AND o.record_id = (public.tfai_invoice_reading(p_company, o.source_id)).id AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256)
         AND CASE WHEN o.seq < d.seq THEN v_state <> 'ACCEPTED' OR public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' ELSE v_state <> 'ACCEPTED' AND public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' END ORDER BY o.seq LIMIT 1;$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    RETURN NEXT jsonb_build_object('id', d.id, 'record_id', d.record_id, 'source_id', d.source_id,$a$,
$a$    RETURN NEXT jsonb_build_object('id', d.id, 'review', v_state, 'record_id', d.record_id, 'source_id', d.source_id,$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$     WHERE NOT public.tfai_invoice_out(p_company, x.source_id)  -- rejected by the CPA, or to be sent again
$a$,
$a$     WHERE NOT public.tfai_invoice_out(p_company, x.source_id)  -- rejected by the CPA, or to be sent again
       AND x.record_id = (public.tfai_invoice_reading(p_company, x.source_id)).id  -- one file, one reading: a second one beside it never counts
$a$],
    ['public.tfai_invoice_out(uuid, uuid)',
$a$m.mark IN ('REJECTED', 'REPLACE'))$a$,
$a$m.mark IN ('REJECTED', 'REPLACE', 'NOT_INVOICE'))$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  v_all jsonb;
$a$,
$a$  v_all jsonb;
  v_waits bigint;
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_all FROM public.tfai_invoice_documents(p_company, p_side, v_since, per.end_date + 90) x;
$a$,
$a$  -- only what a person accepted counts; what waits is said as a number
  SELECT coalesce(jsonb_agg(x - 'review') FILTER (WHERE x ->> 'review' = 'ACCEPTED'), '[]'::jsonb), count(*) FILTER (WHERE x ->> 'review' = 'WAITING' AND (x ->> 'issue')::date BETWEEN per.start_date AND per.end_date)
    INTO v_all, v_waits FROM public.tfai_invoice_documents(p_company, p_side, v_since, per.end_date + 90) x;
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$    'counts', jsonb_build_object('documents',$a$,
$a$    'counts', CASE WHEN v_waits > 0 THEN jsonb_build_object('review', v_waits) ELSE '{}'::jsonb END || jsonb_build_object('documents',$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$per := public.tfai_output_period(p_company, p - 'side'); END IF;
$a$,
$a$per := public.tfai_output_period(p_company, p - ARRAY['side', 'view', 'source_id', 'after', 'filter']); END IF;
  IF p ->> 'view' = 'REVIEW' AND NOT public.tfai_is_client(p_user) THEN  -- the page of the review reads the list and the invoice in hand at once
    RETURN jsonb_build_object('documents', '[]'::jsonb, 'fiscal_year', public.tfai_fiscal_year_no(per), 'review', public.tfai_invoice_review_page(p_company, p_user, v_side, per, p),
      'years', (SELECT coalesce(jsonb_agg(DISTINCT public.tfai_fiscal_year_no(f)), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'));
  END IF;
$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$             coalesce(m.mark, CASE WHEN f.state = 'ACCEPTED' THEN 'ACCEPTED' END) AS mark, coalesce(m.note, f.reason) AS note, coalesce(m.marked_at, f.decided_at) AS marked_at FROM ($a$,
$a$             coalesce(m.mark, 'WAITING') AS mark, CASE WHEN m.mark <> 'WAITING' THEN m.note END AS note, m.marked_at, CASE WHEN m.mark = 'ACCEPTED' THEN m.carried END AS carried, (SELECT n.number FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.source_id = z.source_id AND n.state = 'GIVEN') AS given,
             CASE WHEN NOT public.tfai_is_client(p_user) THEN public.tfai_invoice_changed(p_company, p_user, z.source_id) END AS changed FROM ($a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$WHERE d.company_id = p_company AND coalesce(v_side, 'EXPENSE') = 'EXPENSE'$a$,
$a$WHERE d.company_id = p_company AND r.id = (public.tfai_invoice_reading(p_company, d.source_id)).id AND coalesce(v_side, 'EXPENSE') = 'EXPENSE'$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$WHERE i.company_id = p_company AND coalesce(v_side, 'INCOME') = 'INCOME'$a$,
$a$WHERE i.company_id = p_company AND r.id = (public.tfai_invoice_reading(p_company, i.source_id)).id AND coalesce(v_side, 'INCOME') = 'INCOME'$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$
        LEFT JOIN public.tfai_inbox_file f ON f.company_id = p_company AND f.file_id = s.inbox_file_id AND f.state = 'ACCEPTED' AND f.decided_at IS NOT NULL  -- accepted in the Inbox: not asked again
       WHERE per.id IS NULL OR z.issue$a$,
$a$
       WHERE per.id IS NULL OR z.issue$a$],
    ['public.tfai_tool_invoice_mark(jsonb)',
$a$DECLARE v jsonb;
BEGIN$a$,
$a$BEGIN$a$],
    ['public.tfai_tool_invoice_mark(jsonb)',
$a$  v := public.tfai_user_act('invoice_mark', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_invoice_mark_do($a$,
$a$  RETURN public.tfai_invoice_decide_do($a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$  IF v_bad IS NOT NULL THEN  -- every value read must be confirmed (or validated by a bound parser) first
$a$,
$a$  IF v_bad IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.record_id = r.id) THEN  -- confirmed (or validated by a bound parser) first, unless its review takes it in to wait for a person
$a$],
    ['public.tfai_extraction_submit_do(uuid, bigint, jsonb)',
$a$    IF old.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
$a$,
$a$    IF old.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
    IF old.kind IN ('INVOICE', 'BILL', 'RECEIPT') THEN  -- an AI never replaces what a person accepted
      IF public.tfai_invoice_kept(p_company, old.source_id) THEN PERFORM public.tfai_refuse('E-INVOICE-REVIEWED', '{"field": "supersedes_id"}'); END IF;
      UPDATE public.tfai_invoice_mark SET mark = 'WAITING', note = 'Read again', marked_at = public.tfai_clock() WHERE company_id = p_company AND source_id = old.source_id AND mark = 'ACCEPTED';
    END IF;
$a$],
    ['public.tfai_extraction_submit_do(uuid, bigint, jsonb)',
$a$  -- the correction: the old record and its open and confirmed values end SUPERSEDED (REJECTED values stay REJECTED)
$a$,
$a$  IF v_old IS NULL AND v_kind IN ('INVOICE', 'BILL', 'RECEIPT') AND public.tfai_invoice_kept(p_company, src.id)  -- nor puts a second reading beside it; a bound one beside a bound one is answered as before: unchanged, or a conflict
     AND NOT (v_bind ->> 'binding' = 'BOUND' AND EXISTS (SELECT 1 FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.source_id = src.id AND x.state = 'ACTIVE' AND x.method <> 'PARSER' AND x.binding = 'BOUND')) THEN
    PERFORM public.tfai_refuse('E-INVOICE-REVIEWED', '{"field": "source_id"}');
  END IF;
  -- the correction: the old record and its open and confirmed values end SUPERSEDED (REJECTED values stay REJECTED)
$a$],
    ['public.tfai_customer_invoice_register(uuid, bigint, uuid)',
$a$  IF v_bad IS NOT NULL THEN PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED'$a$,
$a$  IF v_bad IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.record_id = r.id) THEN PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED'$a$],
    ['public.tfai_cpa_documents(uuid,public.tfai_fiscal_period)',
$a$x.issue_date, concat_ws(' ', x.supplier, x.document_number) FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$,
$a$x.issue_date, concat_ws(' ', x.supplier, x.document_number) FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND public.tfai_invoice_state(p_company, x.source_id) = 'ACCEPTED'$a$],
    ['public.tfai_cpa_documents(uuid,public.tfai_fiscal_period)',
$a$x.issue_date, concat_ws(' ', x.customer, x.document_number) FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$,
$a$x.issue_date, concat_ws(' ', x.customer, x.document_number) FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND public.tfai_invoice_state(p_company, x.source_id) = 'ACCEPTED'$a$],
    ['public.tfai_supdoc_propose_plan_do(uuid,bigint,jsonb)',
$a$  IF d.totals_state = 'MISMATCH' THEN  -- AP-001$a$,
$a$  IF public.tfai_invoice_state(p_company, d.source_id) <> 'ACCEPTED' OR d.record_id IS DISTINCT FROM (public.tfai_invoice_reading(p_company, d.source_id)).id THEN PERFORM public.tfai_refuse('E-INVOICE-NOT-REVIEWED', jsonb_build_object('field', 'document_id')); END IF;
  IF d.totals_state = 'MISMATCH' THEN  -- AP-001$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$  v_main := nullif(btrim(coalesce(p ->> 'account', '')), '');
$a$,
$a$  v_main := coalesce(nullif(btrim(coalesce(p ->> 'account', '')), ''), (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id::text = d ->> 'source_id' AND w.actor = 'PERSON' ORDER BY w.seq DESC LIMIT 1));  -- else the account of the review
$a$],
    ['public.tfai_year_waiting(uuid,boolean)',
$a$           AND NOT public.tfai_value_usable(v.id))
$a$,
$a$           AND NOT public.tfai_value_usable(v.id)) AND NOT (r.kind IN ('INVOICE', 'BILL', 'RECEIPT') AND public.tfai_invoice_state(p_company, r.source_id) <> 'WAITING')
    UNION ALL SELECT x.day FROM (SELECT d.source_id, d.record_id, d.issue_date AS day FROM public.tfai_supplier_document d WHERE NOT p_client AND d.company_id = p_company
           UNION ALL SELECT i.source_id, i.record_id, i.issue_date FROM public.tfai_customer_invoice i WHERE NOT p_client AND i.company_id = p_company) x  -- an invoice that no person reviewed
      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE' WHERE public.tfai_invoice_state(p_company, x.source_id) = 'WAITING'
       AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id))
$a$],
    ['public.tfai_processed_list_do(uuid, bigint, jsonb)',
$a$s.integrity_state AS state,$a$,
$a$s.integrity_state AS state, (SELECT n.number FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.source_id = s.id AND n.state = 'GIVEN') AS number,$a$],
    ['public.tfai_refusal_detail(text)',
$a$'allowed', 'min', 'max']) k$a$,
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference']) k$a$],
    ['public.tfai_client_job_due()',
$a$unnest(ok.ids) c (id), public.tfai_client_copies(c.id))$a$,
$a$unnest(ok.ids) c (id), public.tfai_client_copies(c.id))
      OR EXISTS (SELECT 1 FROM ok, public.tfai_copy_name_due(ok.ids))$a$],
    ['public.tfai_client_job_next(uuid[])',
$a$  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok)$a$,
$a$  SELECT z.*, sr.copy_file_id INTO q FROM public.tfai_copy_name_due(p_ok) z JOIN public.tfai_source_record sr ON sr.company_id = z.company_id AND sr.id = z.source_id ORDER BY z.asked_at, z.source_id LIMIT 1;
  IF q.source_id IS NOT NULL THEN  -- the copy of an invoice gets the name of its number
    UPDATE public.tfai_copy_name SET tries = tries + 1, tried_at = v_now WHERE company_id = q.company_id AND source_id = q.source_id;
    RETURN jsonb_build_object('kind', 'NAME', 'id', q.copy_file_id, 'company_id', q.company_id, 'name', q.name);
  END IF;
  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok)$a$],
    ['public.tfai_client_job_ack(uuid,jsonb)',
$a$    v_what := 'A report was not copied into the Inbox of the client';
$a$,
$a$    v_what := 'A report was not copied into the Inbox of the client';
  ELSIF v_kind = 'NAME' THEN
    UPDATE public.tfai_copy_name n SET code = v_code, named_at = CASE WHEN v_code IS NULL THEN v_now END FROM public.tfai_source_record s
     WHERE s.company_id = n.company_id AND s.id = n.source_id AND s.copy_file_id = v_id AND n.named_at IS NULL AND n.tries > 0 RETURNING n.company_id, n.tries INTO v_cid, v_tries;
    v_what := 'The copy of an invoice did not get the name of its number';
$a$],
    ['public.tfai_client_job_ack(uuid,jsonb)',
$a$WHEN 'COPY' THEN 'CLIENT_COPY_MADE' ELSE$a$,
$a$WHEN 'COPY' THEN 'CLIENT_COPY_MADE' WHEN 'NAME' THEN 'COPY_NAMED' ELSE$a$],
    ['public.tfai_client_job_ok(jsonb)',
$a$IN ('SHARE', 'UNSHARE', 'COPY', 'MAIL')$a$,
$a$IN ('SHARE', 'UNSHARE', 'COPY', 'NAME', 'MAIL')$a$],
    ['public.tfai_client_job_ok(jsonb)',
$a$CASE WHEN x ->> 'kind' = 'COPY' THEN$a$,
$a$CASE WHEN x ->> 'kind' IN ('COPY', 'NAME') THEN$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$'The CPA ' || CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'accepted' WHEN 'REJECTED' THEN 'rejected' ELSE 'asks for a corrected copy of' END || ' the invoice ' || coalesce(d ->> 'title', '') || '.' ||$a$,
$a$CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'Invoice accepted: ' WHEN 'REJECTED' THEN 'Invoice rejected: ' WHEN 'NOT_INVOICE' THEN 'Paper found not to be an invoice: ' ELSE 'Corrected invoice requested: ' END || coalesce(d ->> 'title', '') || coalesce(', number ' || (d ->> 'number'), '') || '.' ||$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('INVOICE_REVIEWED', 'EVENT', false, 'Invoice reviewed by the AI: ' || CASE d ->> 'result' WHEN 'OK' THEN 'no question' WHEN 'QUESTION' THEN 'with a question' WHEN 'NOT_INVOICE' THEN 'not an invoice' ELSE 'to be rejected' END || '.'),
      ('INVOICE_SERIES_SET', 'EVENT', true, 'Beginnings of the invoice numbers set: expense ' || coalesce(d ->> 'EXPENSE', '') || ', income ' || coalesce(d ->> 'INCOME', '') || '.'),
      ('INVOICE_NUMBER_VOID', 'EVENT', true, 'Invoice number void: ' || coalesce(d ->> 'number', '') || '. Reason: ' || coalesce(d ->> 'reason', '') || '.'),
      ('LINES_CONFIRMED', 'EVENT', true, $a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'fx_rate_set', 'fx_rate_list', $a$,
$a$'fx_rate_set', 'fx_rate_list', 'invoice_review', 'invoice_series_set', $a$]];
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
CREATE FUNCTION public.tfai_tool_invoice_review(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_invoice_review_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_invoice_series_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_invoice_series_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, description)
VALUES ('invoice_review', 'tfai_tool_invoice_review', true, 'DENY_INVOICE_REVIEW', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{record_id,result,points,account,private_cost,document_kind}', '{"points": {"type": "array"}, "private_cost": {"type": "boolean"}}', 'NO',
        'The first review of an invoice, by the AI, after it was read (extraction_submit): for record_id say OK, QUESTION, REJECT or NOT_INVOICE. Check that it is an invoice, that it is made out to this company, seller, number, date, amounts, sales tax and its number, currency, the account to use and whether it is a private cost. points names each doubtful field with the reason: [{"field": "total", "reason": "..."}]; it is needed for every result except OK. NOT_INVOICE needs document_kind. The fixed checks run beside it; a person decides in the web app, and nothing counts before that.'),
       ('invoice_series_set', 'tfai_tool_invoice_series_set', true, 'DENY_INVOICE_SERIES_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{expense,income}', '{}', 'NO',
        'The beginnings of the two series of invoice numbers, for expense and for income; they must differ. A beginning that was used stays. Only a person in the web app sets them.');

SET LOCAL ROLE tfai_svc;  -- the functions belong to it: only the owner takes rights away
REVOKE ALL ON FUNCTION
  public.tfai_invoice_state(uuid, uuid),
  public.tfai_invoice_reading(uuid, uuid),
  public.tfai_invoice_kept(uuid, uuid),
  public.tfai_invoice_taken(uuid, uuid),
  public.tfai_invoice_take_in(uuid, bigint, public.tfai_extraction_record),
  public.tfai_invoice_checks(uuid, uuid),
  public.tfai_invoice_difference(uuid, uuid),
  public.tfai_invoice_finding_weight(text),
  public.tfai_invoice_prefix(uuid, text),
  public.tfai_invoice_series_json(uuid),
  public.tfai_copy_name_ask(uuid, uuid, text),
  public.tfai_copy_name_due(uuid[]),
  public.tfai_invoice_number_void(uuid, bigint, uuid, text),
  public.tfai_invoice_number_give(uuid, bigint, uuid, text, public.tfai_fiscal_period, text, text, boolean),
  public.tfai_invoice_series_set_do(uuid, bigint, jsonb),
  public.tfai_invoice_review_account(uuid, jsonb),
  public.tfai_invoice_review_do(uuid, bigint, jsonb),
  public.tfai_invoice_reread(uuid, bigint, public.tfai_extraction_record, text, text, jsonb),
  public.tfai_invoice_decide_do(uuid, bigint, jsonb),
  public.tfai_invoice_review_json(uuid, uuid),
  public.tfai_invoice_review_rows(uuid, text, public.tfai_fiscal_period),
  public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb),
  public.tfai_invoice_changed(uuid, bigint, uuid),
  public.tfai_tool_invoice_review(jsonb),
  public.tfai_tool_invoice_series_set(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_invoice_series_set_do(uuid, bigint, jsonb),
  public.tfai_invoice_review_do(uuid, bigint, jsonb),
  public.tfai_tool_invoice_review(jsonb),
  public.tfai_tool_invoice_series_set(jsonb) TO tfai_app;
RESET ROLE;
UPDATE public.tfai_tool SET params = '{side,fiscal_year,period_end,view,source_id,after,filter}',
  description = 'The invoices of one fiscal year, or all of them, with the state of the review: waiting, accepted, rejected, to be replaced or not an invoice, and the number each one got. view REVIEW gives the invoices to review with one of them in full: the one of source_id, else the first that waits; after names the one before it, filter QUESTION leaves only those with a question.' WHERE name = 'invoice_documents';
UPDATE public.tfai_tool SET params = '{source_id,mark,note,side,values,account,cost,document_kind,reason,reason_code,next_number}', types = '{"values": {"type": "object"}, "next_number": {"type": "boolean"}}',
  description = 'The decision of a person on one invoice, in the web app only: ACCEPTED (it counts and gets its number; values holds the fields that were corrected), REPLACE (a corrected one is requested), REJECTED or NOT_INVOICE with document_kind. A change after a decision needs a reason.' WHERE name = 'invoice_mark';
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_invoice_mark_do(uuid, bigint, jsonb);
GRANT EXECUTE ON FUNCTION public.tfai_invoice_decide_do(uuid, bigint, jsonb) TO tfai_app;
RESET ROLE;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 68;
UPDATE public.tfai_instance SET schema_head = 68;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
