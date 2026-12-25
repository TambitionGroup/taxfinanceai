-- Invoices accepted, rejected or sent back by the CPA; the two office areas, entered by the client and confirmed by the CPA; the reports for the client; and what the automation agent does
-- for the client: share the Processed folder read-only, copy the reports into the client's Inbox, send the reminder by e-mail.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. invoices
CREATE FUNCTION public.tfai_invoice_out(p_company uuid, p_source uuid) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT EXISTS (SELECT 1 FROM public.tfai_invoice_mark m WHERE m.company_id = p_company AND m.source_id = p_source AND m.mark IN ('REJECTED', 'REPLACE')) $fn$;

CREATE FUNCTION public.tfai_invoice_documents_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_side text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_side := public.tfai_invoice_side(p, true);
  IF p ? 'fiscal_year' THEN per := public.tfai_output_period(p_company, p - 'side'); END IF;
  RETURN jsonb_build_object('documents', (SELECT coalesce(jsonb_agg(to_jsonb(q) - 'seq' ORDER BY q.issue DESC, q.seq DESC), '[]'::jsonb) FROM (
      SELECT z.*, s.original_filename AS name, s.copy_file_id,
             coalesce(m.mark, CASE WHEN f.state = 'ACCEPTED' THEN 'ACCEPTED' END) AS mark, coalesce(m.note, f.reason) AS note, coalesce(m.marked_at, f.decided_at) AS marked_at FROM (
        SELECT 'EXPENSE' AS side, d.source_id, d.seq, d.issue_date AS issue, d.supplier AS party, d.document_number AS number, d.currency, d.subtotal_minor, d.tax_minor, d.total_minor
          FROM public.tfai_supplier_document d JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = d.record_id AND r.state = 'ACTIVE' WHERE d.company_id = p_company AND coalesce(v_side, 'EXPENSE') = 'EXPENSE'
        UNION ALL
        SELECT 'INCOME', i.source_id, i.seq, i.issue_date, i.customer, i.document_number, i.currency, i.subtotal_minor, i.tax_minor, i.total_minor
          FROM public.tfai_customer_invoice i JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = i.record_id AND r.state = 'ACTIVE' WHERE i.company_id = p_company AND coalesce(v_side, 'INCOME') = 'INCOME') z
        JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = z.source_id
        LEFT JOIN public.tfai_invoice_mark m ON m.company_id = p_company AND m.source_id = z.source_id
        LEFT JOIN public.tfai_inbox_file f ON f.company_id = p_company AND f.file_id = s.inbox_file_id AND f.state = 'ACCEPTED' AND f.decided_at IS NOT NULL  -- accepted in the Inbox: not asked again
       WHERE per.id IS NULL OR z.issue BETWEEN per.start_date AND per.end_date ORDER BY z.issue DESC, z.seq DESC LIMIT 2000) q),
    'fiscal_year', extract(year FROM per.end_date)::int,
    'years', (SELECT coalesce(jsonb_agg(DISTINCT extract(year FROM f.end_date)::int), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'));
END
$fn$;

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

CREATE FUNCTION public.tfai_decision_subject_invoice_mark(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('mark', (SELECT to_jsonb(m) FROM public.tfai_invoice_mark m WHERE m.company_id = p_company AND m.source_id::text = p ->> 'source_id')) $fn$;

-- ---------------------------------------------------------------------------- 2. the office: two areas, the share is worked out. The client
-- enters them, the CPA confirms, changes or rejects them; only confirmed areas are used, and a record of them goes to the Processed folder.
CREATE FUNCTION public.tfai_office_area_json(a public.tfai_office_area) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('area_id', a.id, 'fiscal_year', a.fiscal_year, 'from', a.valid_from, 'to', a.valid_to, 'business_area', trim_scale(a.business_area)::text,
    'total_area', trim_scale(a.total_area)::text, 'unit', a.unit, 'share', trim_scale(round(a.business_area * 100 / a.total_area, 4))::text, 'state', a.state, 'note', a.note, 'cpa_note', a.cpa_note,
    'entered', a.entered, 'entered_at', a.entered_at, 'decided_at', a.decided_at))
$fn$;

CREATE FUNCTION public.tfai_office_area_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN jsonb_build_object('areas', (SELECT coalesce(jsonb_agg(public.tfai_office_area_json(a) ORDER BY a.valid_from DESC, a.id DESC), '[]'::jsonb) FROM public.tfai_office_area a
    WHERE a.company_id = p_company AND a.state <> 'REPLACED' AND (nullif(p ->> 'fiscal_year', '') IS NULL OR a.fiscal_year::text = p ->> 'fiscal_year')));
END
$fn$;

-- the two figures and their unit out of a call
CREATE FUNCTION public.tfai_office_area_figures(p jsonb, OUT own numeric, OUT whole numeric, OUT unit text)
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE k text;
BEGIN
  FOREACH k IN ARRAY '{business_area,total_area}'::text[] LOOP
    IF coalesce(p ->> k, '') !~ '^[0-9]{1,6}(\.[0-9]{1,2})?$' OR (p ->> k)::numeric <= 0 THEN PERFORM public.tfai_refuse('E-INPUT-NUMBER', jsonb_build_object('field', k)); END IF;
  END LOOP;
  own := (p ->> 'business_area')::numeric;
  whole := (p ->> 'total_area')::numeric;
  unit := coalesce(p ->> 'unit', '');
  IF own > whole THEN PERFORM public.tfai_refuse('E-OFFICE-AREA', '{"field": "business_area"}'); END IF;
  IF unit NOT IN ('SQFT', 'SQM') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "unit", "allowed": ["SQFT", "SQM"]}'); END IF;
END
$fn$;

-- the record of confirmed areas that is written to the Processed folder
CREATE FUNCTION public.tfai_office_area_spec(a public.tfai_office_area) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('layout', 'SLIP', 'title', 'Office areas',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = a.company_id), 'Fiscal year ' || a.fiscal_year || ', ' || a.valid_from || ' to ' || a.valid_to,
      'Confirmed by the CPA on ' || (a.decided_at AT TIME ZONE 'America/Toronto')::date),
    'notes', to_jsonb(array_remove(ARRAY['Note of the client: ' || a.note, 'Note of the CPA: ' || a.cpa_note,
      'Entered by the client: ' || (a.entered ->> 'business_area') || ' of ' || (a.entered ->> 'total_area') || CASE a.entered ->> 'unit' WHEN 'SQM' THEN ' square metres.' ELSE ' square feet.' END], NULL)),
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Areas', 'columns', '[{"title": "Figure", "type": "TEXT"}, {"title": "Value", "type": "DECIMAL"}, {"title": "Unit", "type": "TEXT"}]'::jsonb,
      'rows', jsonb_build_array(jsonb_build_array('Area of the office', trim_scale(a.business_area)::text, u.t), jsonb_build_array('Total area of the home', trim_scale(a.total_area)::text, u.t),
        jsonb_build_array('Business share', trim_scale(round(a.business_area * 100 / a.total_area, 4))::text, 'percent')))),
    'trace', '[{"figure": "Areas", "sources": "Entered in the web app and confirmed by the CPA", "rule": "As entered"},
               {"figure": "Business share", "sources": "The two areas above", "rule": "Area of the office divided by the total area, times 100, rounded to four decimals"}]'::jsonb)
    FROM (SELECT CASE a.unit WHEN 'SQM' THEN 'square metres' ELSE 'square feet' END) u (t)
$fn$;

-- confirmed: the areas hold for the whole fiscal year, so each setting inside that year gets them
CREATE FUNCTION public.tfai_office_area_use(a public.tfai_office_area, p_user bigint) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d date;
  v_share text := trim_scale(round(a.business_area * 100 / a.total_area, 4))::text;
  v_new jsonb;
BEGIN
  v_new := jsonb_build_object('areas', jsonb_build_array(jsonb_build_object('name', 'Office', 'size', trim_scale(a.business_area)::text, 'use', 'BUSINESS', 'percent', '100'))
    || CASE WHEN a.total_area > a.business_area THEN jsonb_build_array(jsonb_build_object('name', 'Rest of the home', 'size', trim_scale(a.total_area - a.business_area)::text, 'use', 'PERSONAL', 'percent', '0')) ELSE '[]'::jsonb END,
    'unit', a.unit, 'area_share', v_share, 'share', v_share);
  FOR d IN SELECT a.valid_from UNION SELECT s.effective_from FROM public.tfai_cost_setting s WHERE s.company_id = a.company_id AND s.kind = 'OFFICE' AND s.effective_from BETWEEN a.valid_from AND a.valid_to ORDER BY 1 LOOP
    PERFORM public.tfai_cost_setting_put(a.company_id, p_user, 'OFFICE', d, (coalesce(public.tfai_cost_setting_on(a.company_id, 'OFFICE', d), '{"kinds": {}, "payer": "OWNER", "names": [], "accounts": {}}'::jsonb) - 'stated') || v_new,
      'Areas confirmed by the CPA.');
  END LOOP;
  PERFORM public.tfai_output_order(a.company_id, p_user, 'OFFICE_AREAS', a.fiscal_year, a.valid_from || ' to ' || a.valid_to, public.tfai_office_area_spec(a));
  PERFORM public.tfai_client_todo_settle(a.company_id, p_user, 'OFFICE', a.valid_from::text);
END
$fn$;

CREATE FUNCTION public.tfai_office_area_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  g record;
  a public.tfai_office_area;
  per public.tfai_fiscal_period;
  v_now timestamptz := public.tfai_clock();
  v_cpa boolean := NOT public.tfai_is_client(p_user);
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  SELECT * INTO g FROM public.tfai_office_area_figures(p);
  v_note := public.tfai_note_text(p, 'note', 400, true);
  -- the fiscal year of the page, else the present one
  IF p ? 'fiscal_year' THEN per := public.tfai_output_period(p_company, p);
  ELSE SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND public.tfai_today() BETWEEN f.start_date AND f.end_date ORDER BY f.end_date DESC LIMIT 1;
  END IF;
  a.valid_from := coalesce(per.start_date, date_trunc('year', public.tfai_today())::date);
  a.valid_to := coalesce(per.end_date, (date_trunc('year', public.tfai_today()) + interval '1 year - 1 day')::date);
  UPDATE public.tfai_office_area SET state = 'REPLACED' WHERE company_id = p_company AND valid_from = a.valid_from AND state = 'WAITING';
  INSERT INTO public.tfai_office_area (company_id, fiscal_year, valid_from, valid_to, business_area, total_area, unit, note, state, cpa_note, entered_by_id, entered_at, decided_by_id, decided_at)
  VALUES (p_company, extract(year FROM a.valid_to)::int, a.valid_from, a.valid_to, g.own, g.whole, g.unit, CASE WHEN NOT v_cpa THEN v_note END, CASE WHEN v_cpa THEN 'CONFIRMED' ELSE 'WAITING' END,
          CASE WHEN v_cpa THEN v_note END, p_user, v_now, CASE WHEN v_cpa THEN p_user END, CASE WHEN v_cpa THEN v_now END) RETURNING * INTO a;
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN v_cpa THEN 'OFFICE_AREAS_CONFIRMED' ELSE 'OFFICE_AREAS_ENTERED' END, 'office_area:' || a.id, jsonb_build_object('year', a.fiscal_year));
  IF v_cpa THEN PERFORM public.tfai_office_area_use(a, p_user);  -- the CPA's own entry needs no second word
  ELSE PERFORM public.tfai_client_todo_settle(p_company, p_user, 'OFFICE', a.valid_from::text); END IF;
  RETURN public.tfai_office_area_json(a);
END
$fn$;

CREATE FUNCTION public.tfai_office_area_decide_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  g record;
  a public.tfai_office_area;
  v_what text := coalesce(p ->> 'decision', '');
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF v_what NOT IN ('CONFIRM', 'REJECT', 'CORRECT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "decision", "allowed": ["CONFIRM", "REJECT", "CORRECT"]}'); END IF;
  IF coalesce(p ->> 'area_id', '') ~ '^[1-9][0-9]{0,14}$' THEN
    SELECT * INTO a FROM public.tfai_office_area x WHERE x.company_id = p_company AND x.id = (p ->> 'area_id')::bigint AND x.state = 'WAITING' FOR UPDATE;
  END IF;
  IF a.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "area_id"}'); END IF;
  v_note := public.tfai_note_text(p, 'note', 400, v_what <> 'REJECT');
  IF v_what = 'CORRECT' THEN
    SELECT * INTO g FROM public.tfai_office_area_figures(p);
    a.entered := jsonb_build_object('business_area', trim_scale(a.business_area)::text, 'total_area', trim_scale(a.total_area)::text, 'unit', a.unit);
    a.business_area := g.own;
    a.total_area := g.whole;
    a.unit := g.unit;
  END IF;
  UPDATE public.tfai_office_area SET state = CASE v_what WHEN 'REJECT' THEN 'REJECTED' ELSE 'CONFIRMED' END, business_area = a.business_area, total_area = a.total_area, unit = a.unit, entered = a.entered,
         cpa_note = v_note, decided_by_id = p_user, decided_at = public.tfai_clock() WHERE id = a.id RETURNING * INTO a;
  IF v_what = 'REJECT' THEN PERFORM public.tfai_client_todo_put(p_company, p_user, 'OFFICE', a.valid_from::text, 'Enter the office areas again: fiscal year ' || a.fiscal_year, v_note);
  ELSE PERFORM public.tfai_office_area_use(a, p_user); END IF;
  PERFORM public.tfai_audit(p_company, p_user, CASE v_what WHEN 'REJECT' THEN 'OFFICE_AREAS_REJECTED' WHEN 'CORRECT' THEN 'OFFICE_AREAS_CHANGED' ELSE 'OFFICE_AREAS_CONFIRMED' END, 'office_area:' || a.id,
    jsonb_strip_nulls(jsonb_build_object('year', a.fiscal_year, 'reason', v_note)));
  RETURN public.tfai_office_area_json(a);
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_office_area(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('area', (SELECT to_jsonb(a) FROM public.tfai_office_area a WHERE a.company_id = p_company AND a.id::text = p ->> 'area_id')) $fn$;

-- ---------------------------------------------------------------------------- 3. the reports of a fiscal year, two buttons: REPORTS the
-- company's own reports (not for the tax return), TAX the T2 draft with its working papers. A new version leaves the old one in 90-Archive.
CREATE FUNCTION public.tfai_year_files_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_part text := coalesce(p ->> 'part', '');
  v_ask jsonb;
  k record;
  r jsonb;
  v_code text;
  v_side text;
  v_out jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_part NOT IN ('REPORTS', 'TAX') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "part", "allowed": ["REPORTS", "TAX"]}'); END IF;
  per := public.tfai_output_period(p_company, p - 'part');
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_wrong(p_company, per.id)) THEN PERFORM public.tfai_refuse('E-LEDGER-CORRECTION', '{"field": "fiscal_year"}'); END IF;  -- a report of the ledger waits for its correction
  v_ask := jsonb_build_object('fiscal_year', extract(year FROM per.end_date)::int);
  -- the invoices as they are now, not as they were at the last check
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  FOREACH v_side IN ARRAY '{EXPENSE,INCOME}'::text[] LOOP
    BEGIN
      PERFORM public.tfai_invoice_store(p_company, p_user, v_side, per);
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT;
      v_out := v_out || jsonb_build_object('report', 'INVOICE_CHECK', 'title', 'Check of the invoices', 'state', 'REFUSED', 'code', v_code);
    END;
  END LOOP;
  FOR k IN SELECT x.report, x.title FROM public.tfai_output_kinds() x WHERE x.basis = 'FISCAL' AND x.folder LIKE CASE v_part WHEN 'REPORTS' THEN '50-Corp-Reports%' ELSE '40-CPA-Worksheets%' END ORDER BY x.no LOOP
    BEGIN
      r := public.tfai_output_request_do(p_company, p_user, v_ask || CASE WHEN p ? 'period_end' THEN jsonb_build_object('period_end', p -> 'period_end') ELSE '{}'::jsonb END || jsonb_build_object('report', k.report));
      v_out := v_out || jsonb_build_object('report', k.report, 'title', k.title, 'state', r ->> 'state');
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      GET STACKED DIAGNOSTICS v_code = MESSAGE_TEXT;
      v_out := v_out || jsonb_build_object('report', k.report, 'title', k.title, 'state', 'REFUSED', 'code', v_code);
    END;
  END LOOP;
  INSERT INTO public.tfai_client_delivery (company_id, fiscal_year, ordered_at, ordered_by_id) VALUES (p_company, (v_ask ->> 'fiscal_year')::int, public.tfai_clock(), p_user)
  ON CONFLICT (company_id, fiscal_year) DO UPDATE SET ordered_at = excluded.ordered_at, ordered_by_id = excluded.ordered_by_id;
  PERFORM public.tfai_audit(p_company, p_user, 'YEAR_FILES_ORDERED', 'fiscal_period:' || per.id, jsonb_build_object('part', v_part, 'year', v_ask -> 'fiscal_year', 'refused', (SELECT count(*) FROM jsonb_array_elements(v_out) q WHERE q ->> 'state' = 'REFUSED')));
  RETURN v_ask || jsonb_build_object('part', v_part, 'reports', v_out, 'blocked', (public.tfai_desk_home(p_company)).code);
END
$fn$;

-- the files of the delivered years that are in the CPA's folders and not yet in the client's; the ZIP holds the same files again
CREATE FUNCTION public.tfai_client_copies(p_company uuid) RETURNS TABLE (output_id uuid, fiscal_year int, file_id text, name text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT o.id, o.fiscal_year, f ->> 'file_id', f ->> 'name' FROM public.tfai_client_delivery d
    JOIN public.tfai_output o ON o.company_id = d.company_id AND o.fiscal_year = d.fiscal_year AND o.state = 'WRITTEN' AND o.report <> 'CPA_ZIP' AND (o.folder LIKE '40-CPA-Worksheets/%' OR o.folder LIKE '50-Corp-Reports/%')
    CROSS JOIN LATERAL jsonb_array_elements(o.files) f LEFT JOIN public.tfai_client_copy c ON c.company_id = d.company_id AND c.file_id = f ->> 'file_id'
   WHERE d.company_id = p_company AND NOT public.tfai_client_inbox_held(p_company) AND NOT EXISTS (SELECT 1 FROM public.tfai_client k WHERE k.company_id = p_company AND k.state = 'DISABLED')  -- a closed client gets no more reports
     AND c.copied_at IS NULL AND coalesce(c.tries, 0) < 3 AND coalesce(c.tried_at, '-infinity') <= public.tfai_clock() - interval '10 minutes'
$fn$;

-- ---------------------------------------------------------------------------- 4. what the agent does for the client, one order at a time
-- shares that should not be there any more: another address, a client switched off, another folder, a company that was archived
CREATE FUNCTION public.tfai_client_unshare() RETURNS SETOF public.tfai_client_share
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  -- ADDING too: Drive may have made the share although its answer never came back; after five failed tries it goes on once a day
  SELECT s.* FROM public.tfai_client_share s WHERE s.state IN ('ADDING', 'SHARED', 'REMOVING')
     AND coalesce(s.tried_at, '-infinity') <= public.tfai_clock() - CASE WHEN s.state = 'REMOVING' AND s.tries >= 5 THEN interval '1 day' ELSE interval '10 minutes' END
     AND coalesce(public.tfai_company_write_block(s.company_id), 'E-COMPANY-ARCHIVED') = 'E-COMPANY-ARCHIVED'
     AND (public.tfai_company_write_block(s.company_id) IS NOT NULL
          OR NOT EXISTS (SELECT 1 FROM public.tfai_client c JOIN public.tfai_drive_root d ON d.company_id = c.company_id AND d.role = 'PROCESSED' AND d.valid_to IS NULL
                          WHERE c.company_id = s.company_id AND c.state = 'ACTIVE' AND c.gmail = s.gmail AND d.folder_id = s.folder_id))
$fn$;

CREATE FUNCTION public.tfai_client_share_due(p_ok uuid[]) RETURNS TABLE (company_id uuid, gmail text, folder_id text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT c.company_id, c.gmail, d.folder_id FROM public.tfai_client c JOIN public.tfai_drive_root d ON d.company_id = c.company_id AND d.role = 'PROCESSED' AND d.valid_to IS NULL
    LEFT JOIN public.tfai_client_share s ON s.company_id = c.company_id AND s.gmail = c.gmail AND s.folder_id = d.folder_id
   WHERE c.company_id = ANY (p_ok) AND c.state = 'ACTIVE' AND c.gmail IS NOT NULL AND public.tfai_company_write_block(c.company_id) IS NULL
     AND s.state IS DISTINCT FROM 'SHARED' AND (s.state IS DISTINCT FROM 'ADDING' OR (s.tries < 5 AND s.tried_at <= public.tfai_clock() - interval '10 minutes'))
$fn$;

CREATE FUNCTION public.tfai_client_mail_due(p_ok uuid[]) RETURNS SETOF public.tfai_client_mail
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT m.* FROM public.tfai_client_mail m WHERE m.state = 'QUEUED' AND m.company_id = ANY (p_ok) AND m.not_before <= public.tfai_clock()
     AND coalesce(m.tried_at, '-infinity') <= public.tfai_clock() - interval '10 minutes' AND public.tfai_company_write_block(m.company_id) IS NULL
$fn$;

CREATE FUNCTION public.tfai_client_job_due() RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH ok AS (SELECT coalesce(array_agg(DISTINCT b.company_id), '{}') AS ids FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE')
  SELECT EXISTS (SELECT 1 FROM ok, public.tfai_client_mail_due(ok.ids)) OR EXISTS (SELECT 1 FROM ok, public.tfai_client_share_due(ok.ids)) OR EXISTS (SELECT 1 FROM public.tfai_client_unshare())
      OR EXISTS (SELECT 1 FROM ok, unnest(ok.ids) c (id), public.tfai_client_copies(c.id))
$fn$;

CREATE FUNCTION public.tfai_client_job_next(p_ok uuid[]) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_client_share;
  q record;
  m public.tfai_client_mail;
  c public.tfai_client;
  v_now timestamptz := public.tfai_clock();
  v_id bigint;
  v_n int;
  v_name text;
BEGIN
  SELECT * INTO s FROM public.tfai_client_unshare() ORDER BY id LIMIT 1;
  IF s.id IS NOT NULL THEN
    UPDATE public.tfai_client_share SET state = 'REMOVING', tries = CASE state WHEN 'REMOVING' THEN tries + 1 ELSE 1 END, tried_at = v_now, updated_at = v_now WHERE id = s.id;
    RETURN jsonb_build_object('kind', 'UNSHARE', 'id', s.id::text, 'company_id', s.company_id, 'folder_id', s.folder_id, 'permission_id', s.permission_id, 'email', s.gmail);
  END IF;
  SELECT * INTO q FROM public.tfai_client_share_due(p_ok) ORDER BY company_id LIMIT 1;
  IF q.company_id IS NOT NULL THEN
    INSERT INTO public.tfai_client_share AS t (company_id, gmail, folder_id, state, tries, tried_at, updated_at) VALUES (q.company_id, q.gmail, q.folder_id, 'ADDING', 1, v_now, v_now)
    ON CONFLICT (company_id, gmail, folder_id) DO UPDATE SET state = 'ADDING', permission_id = NULL, tries = CASE t.state WHEN 'ADDING' THEN t.tries + 1 ELSE 1 END, tried_at = v_now, updated_at = v_now RETURNING t.id INTO v_id;
    RETURN jsonb_build_object('kind', 'SHARE', 'id', v_id::text, 'company_id', q.company_id, 'folder_id', q.folder_id, 'email', q.gmail);
  END IF;
  SELECT x.*, k.id AS cid, d.folder_id AS inbox INTO q FROM unnest(p_ok) k (id) JOIN public.tfai_drive_root d ON d.company_id = k.id AND d.role = 'INBOX' AND d.valid_to IS NULL
    CROSS JOIN LATERAL public.tfai_client_copies(k.id) x ORDER BY k.id, x.fiscal_year, x.name, x.file_id LIMIT 1;
  IF q.cid IS NOT NULL THEN
    INSERT INTO public.tfai_client_copy AS t (company_id, file_id, output_id, fiscal_year, name, tries, tried_at) VALUES (q.cid, q.file_id, q.output_id, q.fiscal_year, q.name, 1, v_now)
    ON CONFLICT (company_id, file_id) DO UPDATE SET tries = t.tries + 1, tried_at = v_now;
    RETURN jsonb_build_object('kind', 'COPY', 'id', q.file_id, 'company_id', q.cid, 'folder_id', q.inbox, 'path', jsonb_build_array('99-From-CPA', q.fiscal_year::text), 'name', q.name);
  END IF;
  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok) ORDER BY id LOOP
    SELECT * INTO c FROM public.tfai_client WHERE company_id = m.company_id;
    SELECT count(*) INTO v_n FROM public.tfai_client_todo t WHERE t.company_id = m.company_id AND t.state = 'OPEN';
    IF v_n = 0 OR c.gmail IS NULL OR c.state <> 'ACTIVE' THEN  -- nothing to remind of any more
      UPDATE public.tfai_client_mail SET state = 'DROPPED' WHERE id = m.id;
      CONTINUE;
    END IF;
    UPDATE public.tfai_client_mail SET tries = tries + 1, tried_at = v_now WHERE id = m.id;
    SELECT legal_name INTO v_name FROM public.tfai_company WHERE id = m.company_id;
    -- the Worker writes the text in the language of the client (backup.js): no figure, no name of a file or a party
    RETURN jsonb_build_object('kind', 'MAIL', 'id', m.id::text, 'company_id', m.company_id, 'email', c.gmail, 'language', c.language, 'todos', v_n, 'company', v_name,
      'sender', (SELECT u.username FROM public.auth_user u WHERE u.id = public.tfai_intake_owner(m.company_id)));
  END LOOP;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_client_job_ack(p_agent uuid, x jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_kind text := x ->> 'kind';
  v_id text := x ->> 'id';
  v_code text := x ->> 'code';
  v_now timestamptz := public.tfai_clock();
  v_cid uuid;
  v_tries int;
  v_what text;
BEGIN
  IF v_kind IN ('SHARE', 'UNSHARE') THEN
    UPDATE public.tfai_client_share SET code = v_code, updated_at = v_now, state = CASE WHEN v_code IS NOT NULL THEN state WHEN v_kind = 'SHARE' THEN 'SHARED' ELSE 'REMOVED' END,
           permission_id = CASE WHEN v_code IS NULL AND v_kind = 'SHARE' THEN x ->> 'result_id' ELSE permission_id END, tries = CASE WHEN v_code IS NULL THEN 0 ELSE tries END, tried_at = CASE WHEN v_code IS NULL THEN NULL ELSE tried_at END
     WHERE id = v_id::bigint AND state = CASE v_kind WHEN 'SHARE' THEN 'ADDING' ELSE 'REMOVING' END RETURNING company_id, tries INTO v_cid, v_tries;
    v_what := CASE v_kind WHEN 'SHARE' THEN 'The Processed folder was not shared with the client' ELSE 'The share of the Processed folder was not taken back' END;
  ELSIF v_kind = 'COPY' THEN
    UPDATE public.tfai_client_copy SET code = v_code, copy_file_id = CASE WHEN v_code IS NULL THEN x ->> 'result_id' END, copied_at = CASE WHEN v_code IS NULL THEN v_now END
     WHERE file_id = v_id AND copied_at IS NULL AND tries > 0 RETURNING company_id, tries INTO v_cid, v_tries;
    v_what := 'A report was not copied into the Inbox of the client';
  ELSE
    UPDATE public.tfai_client_mail SET code = v_code, state = CASE WHEN v_code IS NULL THEN 'SENT' WHEN tries >= 3 THEN 'FAILED' ELSE 'QUEUED' END, sent_at = CASE WHEN v_code IS NULL THEN v_now END
     WHERE id = v_id::bigint AND state = 'QUEUED' AND tries > 0 RETURNING company_id, tries INTO v_cid, v_tries;
    v_what := 'The reminder was not sent to the client';
  END IF;
  IF v_cid IS NULL THEN RETURN jsonb_build_object('kind', v_kind, 'id', v_id, 'state', 'UNKNOWN'); END IF;  -- the answer was lost and came again
  IF v_code IS NULL THEN
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (v_cid, NULL, 'SYSTEM', CASE v_kind WHEN 'SHARE' THEN 'CLIENT_SHARE_ADDED' WHEN 'UNSHARE' THEN 'CLIENT_SHARE_REMOVED' WHEN 'COPY' THEN 'CLIENT_COPY_MADE' ELSE 'CLIENT_MAIL_SENT' END,
            left('client_job:' || v_id, 200), jsonb_strip_nulls(jsonb_build_object('agent_id', p_agent, 'name', (SELECT c.name FROM public.tfai_client_copy c WHERE v_kind = 'COPY' AND c.company_id = v_cid AND c.file_id = v_id))));
    PERFORM public.tfai_log_fault_over(v_cid, 'client:' || v_kind);
  ELSE
    PERFORM public.tfai_log_put(v_cid, 'FAULT', v_code, 'SYSTEM', false, v_what || ': ' || v_code || '.', 'client:' || v_kind, NULL, NULL);
  END IF;
  RETURN jsonb_build_object('kind', v_kind, 'id', v_id, 'state', CASE WHEN v_code IS NULL THEN 'DONE' ELSE 'FAILED' END);
END
$fn$;

CREATE FUNCTION public.tfai_client_job_ok(x jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_typeof(x) = 'object' AND coalesce(x ->> 'kind', '') IN ('SHARE', 'UNSHARE', 'COPY', 'MAIL')
     AND coalesce(x ->> 'id', '') ~ CASE WHEN x ->> 'kind' = 'COPY' THEN '^[A-Za-z0-9_-]{1,200}$' ELSE '^[1-9][0-9]{0,14}$' END
     AND CASE WHEN x ? 'code' THEN (x ->> 'code') ~ '^E-[A-Z0-9-]{1,60}$' ELSE x ->> 'kind' NOT IN ('SHARE', 'COPY') OR coalesce(x ->> 'result_id', '') ~ '^[A-Za-z0-9_-]{1,200}$' END, false)
$fn$;

-- the document of the Daily Log of a company in a year: each company has its own
CREATE FUNCTION public.tfai_log_document(p_company uuid, p_at timestamptz) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT 'Event Log ' || to_char(p_at AT TIME ZONE 'America/Toronto', 'YYYY') || coalesce((SELECT ' ' || coalesce(public.tfai_company_code(c.id),
      btrim(btrim(left(regexp_replace(c.legal_name, '[^A-Za-z0-9]+', ' ', 'g'), 50)) || ' ' || left(c.id::text, 4))) FROM public.tfai_company c WHERE c.id = p_company), '')
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
