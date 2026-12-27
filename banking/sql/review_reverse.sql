-- Reverse of review_base.sql, review_run.sql and review_out.sql: the other direction of the same pairs, then the functions and tables.
-- What a person decided on an invoice, and a number that was given, are history: with one row of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.actor = 'PERSON') OR EXISTS (SELECT 1 FROM public.tfai_invoice_number) OR EXISTS (SELECT 1 FROM public.tfai_invoice_series) THEN
    RAISE EXCEPTION 'E-REVIEW-HISTORY: invoices were reviewed; the migration of the review is not reversed';
  END IF;
END
$guard$;
RESET ROLE;

DELETE FROM public.tfai_user_decision_tool WHERE tool = ANY ('{invoice_review,invoice_series_set}');
DELETE FROM public.tfai_tool WHERE name = ANY ('{invoice_review,invoice_series_set}');

UPDATE public.tfai_tool SET params = '{side,fiscal_year,period_end}', description = 'The invoices of one fiscal year, or all of them, with the CPA''s word on each: accepted, rejected or to be replaced.' WHERE name = 'invoice_documents';
UPDATE public.tfai_tool SET params = '{source_id,mark,note}', types = '{}',
  description = 'Accept an invoice, reject it (it does not count), or ask for a corrected one (REPLACE; the old one does not count). The last two need a note and give the client a to-do.' WHERE name = 'invoice_mark';


GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    RETURN NEXT jsonb_build_object('id', d.id, 'review', v_state, 'record_id', d.record_id, 'source_id', d.source_id,$a$,
$a$    RETURN NEXT jsonb_build_object('id', d.id, 'record_id', d.record_id, 'source_id', d.source_id,$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$AND o.source_id <> d.source_id AND NOT public.tfai_invoice_out(p_company, o.source_id) AND o.record_id = (public.tfai_invoice_reading(p_company, o.source_id)).id AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256)
         AND CASE WHEN o.seq < d.seq THEN v_state <> 'ACCEPTED' OR public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' ELSE v_state <> 'ACCEPTED' AND public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' END ORDER BY o.seq LIMIT 1;$a$,
$a$AND o.source_id <> d.source_id AND o.seq < d.seq AND NOT public.tfai_invoice_out(p_company, o.source_id) AND (o.number_key = d.number_key OR o.source_sha256 = d.source_sha256) ORDER BY o.seq LIMIT 1;$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$AND abs(d.issue_date - o.issue_date) <= 3 AND (o.number_key IS NULL OR d.number_key IS NULL)))))
         AND CASE WHEN (o.issue_date, o.seq) < (d.issue_date, d.seq) THEN v_state <> 'ACCEPTED' OR public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' ELSE v_state <> 'ACCEPTED' AND public.tfai_invoice_state(p_company, o.source_id) = 'ACCEPTED' END  -- of two accepted ones the later is the double; one that waits is held against the accepted one
$a$,
$a$AND d.issue_date - o.issue_date <= 3 AND (o.number_key IS NULL OR d.number_key IS NULL)))))
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$AND o.source_id <> d.source_id AND NOT public.tfai_invoice_out(p_company, o.source_id) AND o.record_id = (public.tfai_invoice_reading(p_company, o.source_id)).id
$a$,
$a$AND o.source_id <> d.source_id AND (o.issue_date, o.seq) < (d.issue_date, d.seq) AND NOT public.tfai_invoice_out(p_company, o.source_id)
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    f := '[]'::jsonb;
    v_state := public.tfai_invoice_state(p_company, d.source_id);
    v_task := NULL;
$a$,
$a$    f := '[]'::jsonb;
    v_task := NULL;
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$  v_no boolean;
  v_state text;  -- what a person said about it, WAITING before that
$a$,
$a$  v_no boolean;
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$     WHERE NOT public.tfai_invoice_out(p_company, x.source_id)  -- rejected by the CPA, or to be sent again
       AND x.record_id = (public.tfai_invoice_reading(p_company, x.source_id)).id  -- one file, one reading: a second one beside it never counts
$a$,
$a$     WHERE NOT public.tfai_invoice_out(p_company, x.source_id)  -- rejected by the CPA, or to be sent again
$a$],
    ['public.tfai_invoice_out(uuid, uuid)',
$a$m.mark IN ('REJECTED', 'REPLACE', 'NOT_INVOICE'))$a$,
$a$m.mark IN ('REJECTED', 'REPLACE'))$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$    'counts', CASE WHEN v_waits > 0 THEN jsonb_build_object('review', v_waits) ELSE '{}'::jsonb END || jsonb_build_object('documents',$a$,
$a$    'counts', jsonb_build_object('documents',$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  -- only what a person accepted counts; what waits is said as a number
  SELECT coalesce(jsonb_agg(x - 'review') FILTER (WHERE x ->> 'review' = 'ACCEPTED'), '[]'::jsonb), count(*) FILTER (WHERE x ->> 'review' = 'WAITING' AND (x ->> 'issue')::date BETWEEN per.start_date AND per.end_date)
    INTO v_all, v_waits FROM public.tfai_invoice_documents(p_company, p_side, v_since, per.end_date + 90) x;
$a$,
$a$  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_all FROM public.tfai_invoice_documents(p_company, p_side, v_since, per.end_date + 90) x;
$a$],
    ['public.tfai_invoice_compute(uuid,text,public.tfai_fiscal_period,jsonb)',
$a$  v_all jsonb;
  v_waits bigint;
$a$,
$a$  v_all jsonb;
$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$
       WHERE per.id IS NULL OR z.issue$a$,
$a$
        LEFT JOIN public.tfai_inbox_file f ON f.company_id = p_company AND f.file_id = s.inbox_file_id AND f.state = 'ACCEPTED' AND f.decided_at IS NOT NULL  -- accepted in the Inbox: not asked again
       WHERE per.id IS NULL OR z.issue$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$             coalesce(m.mark, 'WAITING') AS mark, CASE WHEN m.mark <> 'WAITING' THEN m.note END AS note, m.marked_at, CASE WHEN m.mark = 'ACCEPTED' THEN m.carried END AS carried, (SELECT n.number FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.source_id = z.source_id AND n.state = 'GIVEN') AS given,
             CASE WHEN NOT public.tfai_is_client(p_user) THEN public.tfai_invoice_changed(p_company, p_user, z.source_id) END AS changed FROM ($a$,
$a$             coalesce(m.mark, CASE WHEN f.state = 'ACCEPTED' THEN 'ACCEPTED' END) AS mark, coalesce(m.note, f.reason) AS note, coalesce(m.marked_at, f.decided_at) AS marked_at FROM ($a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$per := public.tfai_output_period(p_company, p - ARRAY['side', 'view', 'source_id', 'after', 'filter']); END IF;
  IF p ->> 'view' = 'REVIEW' AND NOT public.tfai_is_client(p_user) THEN  -- the page of the review reads the list and the invoice in hand at once
    RETURN jsonb_build_object('documents', '[]'::jsonb, 'fiscal_year', public.tfai_fiscal_year_no(per), 'review', public.tfai_invoice_review_page(p_company, p_user, v_side, per, p),
      'years', (SELECT coalesce(jsonb_agg(DISTINCT public.tfai_fiscal_year_no(f)), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'));
  END IF;
$a$,
$a$per := public.tfai_output_period(p_company, p - 'side'); END IF;
$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$WHERE d.company_id = p_company AND r.id = (public.tfai_invoice_reading(p_company, d.source_id)).id AND coalesce(v_side, 'EXPENSE') = 'EXPENSE'$a$,
$a$WHERE d.company_id = p_company AND coalesce(v_side, 'EXPENSE') = 'EXPENSE'$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$WHERE i.company_id = p_company AND r.id = (public.tfai_invoice_reading(p_company, i.source_id)).id AND coalesce(v_side, 'INCOME') = 'INCOME'$a$,
$a$WHERE i.company_id = p_company AND coalesce(v_side, 'INCOME') = 'INCOME'$a$],
    ['public.tfai_tool_invoice_mark(jsonb)',
$a$  RETURN public.tfai_invoice_decide_do($a$,
$a$  v := public.tfai_user_act('invoice_mark', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_invoice_mark_do($a$],
    ['public.tfai_tool_invoice_mark(jsonb)',
$a$BEGIN$a$,
$a$DECLARE v jsonb;
BEGIN$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$  IF v_bad IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.record_id = r.id) THEN  -- confirmed (or validated by a bound parser) first, unless its review takes it in to wait for a person
$a$,
$a$  IF v_bad IS NOT NULL THEN  -- every value read must be confirmed (or validated by a bound parser) first
$a$],
    ['public.tfai_extraction_submit_do(uuid, bigint, jsonb)',
$a$    IF old.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
    IF old.kind IN ('INVOICE', 'BILL', 'RECEIPT') THEN  -- an AI never replaces what a person accepted
      IF public.tfai_invoice_kept(p_company, old.source_id) THEN PERFORM public.tfai_refuse('E-INVOICE-REVIEWED', '{"field": "supersedes_id"}'); END IF;
      UPDATE public.tfai_invoice_mark SET mark = 'WAITING', note = 'Read again', marked_at = public.tfai_clock() WHERE company_id = p_company AND source_id = old.source_id AND mark = 'ACCEPTED';
    END IF;
$a$,
$a$    IF old.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-EXTRACT-SUPERSEDED' USING ERRCODE = 'TFA01'; END IF;
$a$],
    ['public.tfai_extraction_submit_do(uuid, bigint, jsonb)',
$a$  IF v_old IS NULL AND v_kind IN ('INVOICE', 'BILL', 'RECEIPT') AND public.tfai_invoice_kept(p_company, src.id)  -- nor puts a second reading beside it; a bound one beside a bound one is answered as before: unchanged, or a conflict
     AND NOT (v_bind ->> 'binding' = 'BOUND' AND EXISTS (SELECT 1 FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.source_id = src.id AND x.state = 'ACTIVE' AND x.method <> 'PARSER' AND x.binding = 'BOUND')) THEN
    PERFORM public.tfai_refuse('E-INVOICE-REVIEWED', '{"field": "source_id"}');
  END IF;
  -- the correction: the old record and its open and confirmed values end SUPERSEDED (REJECTED values stay REJECTED)
$a$,
$a$  -- the correction: the old record and its open and confirmed values end SUPERSEDED (REJECTED values stay REJECTED)
$a$],
    ['public.tfai_customer_invoice_register(uuid, bigint, uuid)',
$a$  IF v_bad IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.record_id = r.id) THEN PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED'$a$,
$a$  IF v_bad IS NOT NULL THEN PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED'$a$],
    ['public.tfai_cpa_documents(uuid,public.tfai_fiscal_period)',
$a$x.issue_date, concat_ws(' ', x.customer, x.document_number) FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND public.tfai_invoice_state(p_company, x.source_id) = 'ACCEPTED'$a$,
$a$x.issue_date, concat_ws(' ', x.customer, x.document_number) FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$],
    ['public.tfai_cpa_documents(uuid,public.tfai_fiscal_period)',
$a$x.issue_date, concat_ws(' ', x.supplier, x.document_number) FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND public.tfai_invoice_state(p_company, x.source_id) = 'ACCEPTED'$a$,
$a$x.issue_date, concat_ws(' ', x.supplier, x.document_number) FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$],
    ['public.tfai_supdoc_propose_plan_do(uuid,bigint,jsonb)',
$a$  IF public.tfai_invoice_state(p_company, d.source_id) <> 'ACCEPTED' OR d.record_id IS DISTINCT FROM (public.tfai_invoice_reading(p_company, d.source_id)).id THEN PERFORM public.tfai_refuse('E-INVOICE-NOT-REVIEWED', jsonb_build_object('field', 'document_id')); END IF;
  IF d.totals_state = 'MISMATCH' THEN  -- AP-001$a$,
$a$  IF d.totals_state = 'MISMATCH' THEN  -- AP-001$a$],
    ['public.tfai_invoice_correct_do(uuid,bigint,jsonb)',
$a$  v_main := coalesce(nullif(btrim(coalesce(p ->> 'account', '')), ''), (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id::text = d ->> 'source_id' AND w.actor = 'PERSON' ORDER BY w.seq DESC LIMIT 1));  -- else the account of the review
$a$,
$a$  v_main := nullif(btrim(coalesce(p ->> 'account', '')), '');
$a$],
    ['public.tfai_year_waiting(uuid,boolean)',
$a$           AND NOT public.tfai_value_usable(v.id)) AND NOT (r.kind IN ('INVOICE', 'BILL', 'RECEIPT') AND public.tfai_invoice_state(p_company, r.source_id) <> 'WAITING')
    UNION ALL SELECT x.day FROM (SELECT d.source_id, d.record_id, d.issue_date AS day FROM public.tfai_supplier_document d WHERE NOT p_client AND d.company_id = p_company
           UNION ALL SELECT i.source_id, i.record_id, i.issue_date FROM public.tfai_customer_invoice i WHERE NOT p_client AND i.company_id = p_company) x  -- an invoice that no person reviewed
      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE' WHERE public.tfai_invoice_state(p_company, x.source_id) = 'WAITING'
       AND NOT EXISTS (SELECT 1 FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id AND v.present AND v.state IN ('EXTRACTED', 'VALIDATED') AND NOT public.tfai_value_usable(v.id))
$a$,
$a$           AND NOT public.tfai_value_usable(v.id))
$a$],
    ['public.tfai_processed_list_do(uuid, bigint, jsonb)',
$a$s.integrity_state AS state, (SELECT n.number FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.source_id = s.id AND n.state = 'GIVEN') AS number,$a$,
$a$s.integrity_state AS state,$a$],
    ['public.tfai_refusal_detail(text)',
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference']) k$a$,
$a$'allowed', 'min', 'max']) k$a$],
    ['public.tfai_client_job_due()',
$a$unnest(ok.ids) c (id), public.tfai_client_copies(c.id))
      OR EXISTS (SELECT 1 FROM ok, public.tfai_copy_name_due(ok.ids))$a$,
$a$unnest(ok.ids) c (id), public.tfai_client_copies(c.id))$a$],
    ['public.tfai_client_job_next(uuid[])',
$a$  SELECT z.*, sr.copy_file_id INTO q FROM public.tfai_copy_name_due(p_ok) z JOIN public.tfai_source_record sr ON sr.company_id = z.company_id AND sr.id = z.source_id ORDER BY z.asked_at, z.source_id LIMIT 1;
  IF q.source_id IS NOT NULL THEN  -- the copy of an invoice gets the name of its number
    UPDATE public.tfai_copy_name SET tries = tries + 1, tried_at = v_now WHERE company_id = q.company_id AND source_id = q.source_id;
    RETURN jsonb_build_object('kind', 'NAME', 'id', q.copy_file_id, 'company_id', q.company_id, 'name', q.name);
  END IF;
  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok)$a$,
$a$  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok)$a$],
    ['public.tfai_client_job_ack(uuid,jsonb)',
$a$WHEN 'COPY' THEN 'CLIENT_COPY_MADE' WHEN 'NAME' THEN 'COPY_NAMED' ELSE$a$,
$a$WHEN 'COPY' THEN 'CLIENT_COPY_MADE' ELSE$a$],
    ['public.tfai_client_job_ack(uuid,jsonb)',
$a$    v_what := 'A report was not copied into the Inbox of the client';
  ELSIF v_kind = 'NAME' THEN
    UPDATE public.tfai_copy_name n SET code = v_code, named_at = CASE WHEN v_code IS NULL THEN v_now END FROM public.tfai_source_record s
     WHERE s.company_id = n.company_id AND s.id = n.source_id AND s.copy_file_id = v_id AND n.named_at IS NULL AND n.tries > 0 RETURNING n.company_id, n.tries INTO v_cid, v_tries;
    v_what := 'The copy of an invoice did not get the name of its number';
$a$,
$a$    v_what := 'A report was not copied into the Inbox of the client';
$a$],
    ['public.tfai_client_job_ok(jsonb)',
$a$CASE WHEN x ->> 'kind' IN ('COPY', 'NAME') THEN$a$,
$a$CASE WHEN x ->> 'kind' = 'COPY' THEN$a$],
    ['public.tfai_client_job_ok(jsonb)',
$a$IN ('SHARE', 'UNSHARE', 'COPY', 'NAME', 'MAIL')$a$,
$a$IN ('SHARE', 'UNSHARE', 'COPY', 'MAIL')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICE_REVIEWED', 'EVENT', false, 'Invoice reviewed by the AI: ' || CASE d ->> 'result' WHEN 'OK' THEN 'no question' WHEN 'QUESTION' THEN 'with a question' WHEN 'NOT_INVOICE' THEN 'not an invoice' ELSE 'to be rejected' END || '.'),
      ('INVOICE_SERIES_SET', 'EVENT', true, 'Beginnings of the invoice numbers set: expense ' || coalesce(d ->> 'EXPENSE', '') || ', income ' || coalesce(d ->> 'INCOME', '') || '.'),
      ('INVOICE_NUMBER_VOID', 'EVENT', true, 'Invoice number void: ' || coalesce(d ->> 'number', '') || '. Reason: ' || coalesce(d ->> 'reason', '') || '.'),
      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'Invoice accepted: ' WHEN 'REJECTED' THEN 'Invoice rejected: ' WHEN 'NOT_INVOICE' THEN 'Paper found not to be an invoice: ' ELSE 'Corrected invoice requested: ' END || coalesce(d ->> 'title', '') || coalesce(', number ' || (d ->> 'number'), '') || '.' ||$a$,
$a$'The CPA ' || CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'accepted' WHEN 'REJECTED' THEN 'rejected' ELSE 'asks for a corrected copy of' END || ' the invoice ' || coalesce(d ->> 'title', '') || '.' ||$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'fx_rate_set', 'fx_rate_list', 'invoice_review', 'invoice_series_set', $a$,
$a$'fx_rate_set', 'fx_rate_list', $a$]];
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

CREATE FUNCTION public.tfai_invoice_mark_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_mark text := coalesce(p ->> 'mark', '');
  v_note text;
  v_ref uuid := public.tfai_uuid(p ->> 'source_id');
  v_title text;
  k record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF v_mark NOT IN ('ACCEPTED', 'REJECTED', 'REPLACE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "mark", "allowed": ["ACCEPTED", "REJECTED", "REPLACE"]}'); END IF;
  SELECT x.t INTO v_title FROM (
    SELECT concat_ws(' ', d.supplier, d.document_number, d.issue_date) AS t FROM public.tfai_supplier_document d WHERE d.company_id = p_company AND d.source_id = v_ref
    UNION ALL SELECT concat_ws(' ', i.customer, i.document_number, i.issue_date) FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.source_id = v_ref) x LIMIT 1;
  IF v_title IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  v_note := public.tfai_note_text(p, 'note', 400, v_mark = 'ACCEPTED');
  INSERT INTO public.tfai_invoice_mark (company_id, source_id, mark, note, marked_by_id, marked_at) VALUES (p_company, v_ref, v_mark, v_note, p_user, public.tfai_clock())
  ON CONFLICT (company_id, source_id) DO UPDATE SET mark = excluded.mark, note = excluded.note, marked_by_id = excluded.marked_by_id, marked_at = excluded.marked_at;
  IF v_mark = 'ACCEPTED' THEN PERFORM public.tfai_client_todo_settle(p_company, p_user, 'INVOICE', v_ref::text);
  ELSE PERFORM public.tfai_client_todo_put(p_company, p_user, 'INVOICE', v_ref::text, CASE v_mark WHEN 'REPLACE' THEN 'Send a corrected invoice: ' ELSE 'Invoice rejected: ' END || v_title, v_note); END IF;
  -- the reports read the last check of a year: every check that can hold this invoice, or the payment it leaves free, is made again
  FOR k IN SELECT d.side, f AS per FROM (SELECT 'EXPENSE' AS side, issue_date FROM public.tfai_supplier_document WHERE company_id = p_company AND source_id = v_ref
             UNION SELECT 'INCOME', issue_date FROM public.tfai_customer_invoice WHERE company_id = p_company AND source_id = v_ref) d
      JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.status <> 'WITHDRAWN' AND d.issue_date BETWEEN f.start_date - 180 AND f.end_date + 90
     WHERE (public.tfai_invoice_latest(p_company, d.side, f.id)).id IS NOT NULL ORDER BY d.side, f.end_date LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, k.per);
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'INVOICE_MARKED', 'source:' || v_ref, jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'title', left(v_title, 120), 'reason', v_note)));
  RETURN jsonb_build_object('source_id', v_ref, 'mark', v_mark, 'note', v_note);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_invoice_mark_do(uuid, bigint, jsonb) FROM PUBLIC;

DROP FUNCTION
  public.tfai_tool_invoice_series_set(jsonb),
  public.tfai_tool_invoice_review(jsonb),
  public.tfai_invoice_changed(uuid, bigint, uuid),
  public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb),
  public.tfai_invoice_review_rows(uuid, text, public.tfai_fiscal_period),
  public.tfai_invoice_review_json(uuid, uuid),
  public.tfai_invoice_decide_do(uuid, bigint, jsonb),
  public.tfai_invoice_reread(uuid, bigint, public.tfai_extraction_record, text, text, jsonb),
  public.tfai_invoice_review_do(uuid, bigint, jsonb),
  public.tfai_invoice_review_account(uuid, jsonb),
  public.tfai_invoice_series_set_do(uuid, bigint, jsonb),
  public.tfai_invoice_number_give(uuid, bigint, uuid, text, public.tfai_fiscal_period, text, text, boolean),
  public.tfai_invoice_number_void(uuid, bigint, uuid, text),
  public.tfai_copy_name_due(uuid[]),
  public.tfai_copy_name_ask(uuid, uuid, text),
  public.tfai_invoice_series_json(uuid),
  public.tfai_invoice_prefix(uuid, text),
  public.tfai_invoice_finding_weight(text),
  public.tfai_invoice_difference(uuid, uuid),
  public.tfai_invoice_checks(uuid, uuid),
  public.tfai_invoice_take_in(uuid, bigint, public.tfai_extraction_record),
  public.tfai_invoice_taken(uuid, uuid),
  public.tfai_invoice_kept(uuid, uuid),
  public.tfai_invoice_reading(uuid, uuid),
  public.tfai_invoice_state(uuid, uuid);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_invoice_review,tfai_invoice_series,tfai_invoice_number,tfai_copy_name}');
DROP TABLE public.tfai_copy_name, public.tfai_invoice_number, public.tfai_invoice_series, public.tfai_invoice_review;
GRANT DELETE ON public.tfai_invoice_mark TO tfai_svc;  -- for the next step only

SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_invoice_mark_do(uuid, bigint, jsonb) TO tfai_app;
DELETE FROM public.tfai_invoice_mark WHERE carried IN ('INBOX', 'YEAR');  -- the older version reads them where they came from
UPDATE public.tfai_invoice_mark SET mark = 'ACCEPTED', note = NULL WHERE mark = 'WAITING';  -- it had been accepted and was read again since
RESET ROLE;
REVOKE DELETE ON public.tfai_invoice_mark FROM tfai_svc;
ALTER TABLE public.tfai_invoice_mark DROP COLUMN carried;
ALTER TABLE public.tfai_invoice_mark DROP CONSTRAINT tfai_invoice_mark_mark_check;
ALTER TABLE public.tfai_invoice_mark ADD CONSTRAINT tfai_invoice_mark_mark_check CHECK (mark IN ('ACCEPTED', 'REJECTED', 'REPLACE'));

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 67;
UPDATE public.tfai_instance SET schema_head = 67;
