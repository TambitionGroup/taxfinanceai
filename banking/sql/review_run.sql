-- Section 2: functions of the review. The rule in one line: the AI looks first, the fixed checks run beside it, a person decides, and only then the invoice counts and gets its number.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the state of an invoice: only ACCEPTED counts
CREATE FUNCTION public.tfai_invoice_state(p_company uuid, p_source uuid) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT m.mark FROM public.tfai_invoice_mark m WHERE m.company_id = p_company AND m.source_id = p_source), 'WAITING')
$fn$;

-- the invoice as it was taken in from a reading
CREATE FUNCTION public.tfai_invoice_taken(p_company uuid, p_record uuid) RETURNS TABLE (side text, id uuid, party text, number text, issue date, currency text, total bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT 'EXPENSE', d.id, d.supplier, d.document_number, d.issue_date, d.currency, d.total_minor FROM public.tfai_supplier_document d WHERE d.company_id = p_company AND d.record_id = p_record
  UNION ALL SELECT 'INCOME', i.id, i.customer, i.document_number, i.issue_date, i.currency, i.total_minor FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.record_id = p_record
$fn$;

-- the one reading of a file that is in force; no other counts, is shown or is decided. Of an accepted invoice it is the reading that the person accepted (accepted before the review was
-- introduced: the one that was registered first), before that the newest. A state belongs to the file, so without this rule a second reading would count beside the first.
CREATE FUNCTION public.tfai_invoice_reading(p_company uuid, p_source uuid) RETURNS public.tfai_extraction_record LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT public.tfai_invoice_state(p_company, p_source) = 'ACCEPTED' AS taken,
                    (SELECT w.record_id FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source AND w.actor = 'PERSON' AND w.result = 'ACCEPTED' ORDER BY w.seq DESC LIMIT 1) AS record_id)
  SELECT r.* FROM public.tfai_extraction_record r CROSS JOIN s WHERE r.company_id = p_company AND r.source_id = p_source AND r.state = 'ACTIVE' AND r.kind IN ('INVOICE', 'BILL', 'RECEIPT')
   ORDER BY s.taken AND r.id IS NOT DISTINCT FROM s.record_id DESC, s.taken AND EXISTS (SELECT 1 FROM public.tfai_invoice_taken(p_company, r.id)) DESC, CASE WHEN s.taken THEN r.seq END, r.seq DESC LIMIT 1
$fn$;

-- a person accepted the invoice, now or before the review was introduced: an AI does not replace it and does not put a reading beside it
CREATE FUNCTION public.tfai_invoice_kept(p_company uuid, p_source uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce((SELECT w.result FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source AND w.actor = 'PERSON' ORDER BY w.seq DESC LIMIT 1) = 'ACCEPTED', false)
      OR EXISTS (SELECT 1 FROM public.tfai_invoice_mark m WHERE m.company_id = p_company AND m.source_id = p_source AND m.mark = 'ACCEPTED' AND m.carried IS NOT NULL)
$fn$;

-- a reading that was looked at is taken in; it still waits and counts nowhere until a person accepts it. What is missing comes back as code and field.
CREATE FUNCTION public.tfai_invoice_take_in(p_company uuid, p_user bigint, r public.tfai_extraction_record) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_detail text;
BEGIN
  IF r.kind = 'INVOICE' THEN PERFORM public.tfai_customer_invoice_register(p_company, p_user, r.id);
  ELSE PERFORM public.tfai_supdoc_register_do(p_company, p_user, jsonb_build_object('record_id', r.id)); END IF;
  RETURN NULL;
EXCEPTION WHEN SQLSTATE 'TFA01' THEN
  GET STACKED DIAGNOSTICS v_detail = PG_EXCEPTION_DETAIL;
  RETURN jsonb_strip_nulls(jsonb_build_object('code', 'INCOMPLETE', 'detail', SQLERRM, 'field', CASE WHEN v_detail LIKE '{%' THEN v_detail::jsonb ->> 'field' END));
END
$fn$;

-- the fixed checks of one invoice, those of the year included
CREATE FUNCTION public.tfai_invoice_checks(p_company uuid, p_record uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  t record;
  x jsonb;
  f jsonb;
  per public.tfai_fiscal_period;
  v_year text;
BEGIN
  SELECT * INTO t FROM public.tfai_invoice_taken(p_company, p_record);
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT z INTO x FROM public.tfai_invoice_documents(p_company, t.side, t.issue, t.issue) z WHERE z ->> 'record_id' = p_record::text;
  f := coalesce(x -> 'findings', '[]'::jsonb);
  SELECT * INTO per FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.status <> 'WITHDRAWN' AND t.issue BETWEEN z.start_date AND z.end_date;
  IF per.id IS NULL THEN f := f || jsonb_build_object('code', 'NO_YEAR', 'detail', t.issue);
  ELSE
    v_year := public.tfai_source_folder(p_company, (SELECT r.source_id FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.id = p_record)) ->> 'year';
    IF v_year <> public.tfai_fiscal_year_no(per)::text THEN f := f || jsonb_build_object('code', 'WRONG_YEAR', 'detail', v_year); END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_extraction_record a JOIN public.tfai_extraction_record o ON o.company_id = a.company_id AND o.source_id = a.source_id AND o.id <> a.id AND o.state = 'ACTIVE' AND o.kind IN ('INVOICE', 'BILL', 'RECEIPT')
              WHERE a.company_id = p_company AND a.id = p_record) THEN f := f || '{"code": "OTHER_READING"}'; END IF;  -- the person sees it before the press ends the other reading
  RETURN jsonb_build_object('document', x - ARRAY['findings', 'nkey', 'pkey'], 'findings', f, 'fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date);
END
$fn$;

-- lines, tax and total: by how much they do not agree
CREATE FUNCTION public.tfai_invoice_difference(p_company uuid, p_record uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH v AS (SELECT v.key, v.value::numeric AS n FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = p_record AND v.present AND public.tfai_extract_key_type(v.key) = 'AMOUNT' AND btrim(v.value) ~ '^-?[0-9]{1,15}(\.[0-9]{1,4})?$'),
  s AS (SELECT max(n) FILTER (WHERE key = 'total') AS total, max(n) FILTER (WHERE key = 'subtotal') AS subtotal, coalesce(sum(n) FILTER (WHERE key IN ('tax_amount', 'other_tax_amount', 'tip_amount')), 0) AS rest, sum(n) FILTER (WHERE key LIKE 'line.%.amount') AS lines FROM v)
  SELECT jsonb_strip_nulls(jsonb_build_object('total', nullif(s.total - coalesce(s.subtotal, s.lines) - s.rest, 0)::text, 'lines', nullif(coalesce(s.subtotal, s.total - s.rest) - s.lines, 0)::text)) FROM s
$fn$;

-- what a finding asks of the person: HARD is never accepted, REASON is accepted with a reason, the others are shown
CREATE FUNCTION public.tfai_invoice_finding_weight(p_code text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_code IN ('BAD_ARITHMETIC', 'RATE_MISSING', 'RATE_FETCHING', 'NO_YEAR', 'INCOMPLETE') THEN 'HARD'
              WHEN p_code IN ('DUPLICATE', 'WRONG_FOLDER', 'WRONG_YEAR', 'OTHER_BUYER', 'WRONG_RATE', 'NO_AI_REVIEW', 'AI_REJECTED') THEN 'REASON' ELSE 'NOTE' END
$fn$;

-- the beginning of a series: the one that was set, else the first letter (expense) or the first three letters (income) of the name
CREATE FUNCTION public.tfai_invoice_prefix(p_company uuid, p_side text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT DISTINCT ON (x.side) x.side, x.prefix FROM public.tfai_invoice_series x WHERE x.company_id = p_company ORDER BY x.side, x.version_no DESC),
  n AS (SELECT regexp_replace(c.legal_name, '[^A-Za-z]', '', 'g') AS name FROM public.tfai_company c WHERE c.id = p_company),
  o AS (SELECT lower(coalesce((SELECT s.prefix FROM s WHERE s.side <> p_side), CASE p_side WHEN 'INCOME' THEN coalesce(nullif(left(n.name, 1), ''), 'E') ELSE '' END)) AS other FROM n),
  k (nth, prefix) AS (
    SELECT 1, upper(left(n.name, 1)) FROM n WHERE p_side = 'EXPENSE' UNION ALL SELECT 2, upper(left(n.name, 2)) FROM n WHERE p_side = 'EXPENSE' UNION ALL SELECT 3, 'E' WHERE p_side = 'EXPENSE' UNION ALL SELECT 4, 'EX' WHERE p_side = 'EXPENSE'
    UNION ALL SELECT i, upper(left(n.name, 1)) || lower(substr(n.name, 2, i + 1)) FROM n, generate_series(1, 4) i WHERE p_side = 'INCOME' UNION ALL SELECT 5, 'I' WHERE p_side = 'INCOME' UNION ALL SELECT 6, 'IN' WHERE p_side = 'INCOME')
  SELECT coalesce((SELECT s.prefix FROM s WHERE s.side = p_side), (SELECT k.prefix FROM k, o WHERE k.prefix <> '' AND lower(k.prefix) <> o.other ORDER BY k.nth LIMIT 1))
$fn$;

CREATE FUNCTION public.tfai_invoice_series_json(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_object_agg(x.side, jsonb_build_object('prefix', public.tfai_invoice_prefix(p_company, x.side), 'used', EXISTS (SELECT 1 FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.side = x.side))) FROM (VALUES ('EXPENSE'), ('INCOME')) x (side)
$fn$;

-- the new name of the copy in the Processed folder; the Drive agent sets it. The name of the file as it came in stays on its record.
CREATE FUNCTION public.tfai_copy_name_ask(p_company uuid, p_source uuid, p_number text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  s public.tfai_source_record;
  v_name text;
BEGIN
  SELECT * INTO s FROM public.tfai_source_record x WHERE x.company_id = p_company AND x.id = p_source;
  IF s.copy_file_id IS NULL OR EXISTS (SELECT 1 FROM public.tfai_source_record x WHERE x.company_id = p_company AND x.copy_file_id = s.copy_file_id AND x.id <> s.id) THEN RETURN; END IF;  -- a page of a larger file has no copy of its own
  v_name := CASE WHEN p_number IS NOT NULL THEN p_number || coalesce(substring(s.original_filename FROM '\.[A-Za-z0-9]{1,8}$'), '')
    ELSE coalesce(public.tfai_inbox_copy_name(p_company, s.original_filename, coalesce(public.tfai_source_folder(p_company, s.id) ->> 'path', '')), s.original_filename) END;
  IF coalesce(v_name, '') = '' OR (p_number IS NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_copy_name x WHERE x.company_id = p_company AND x.source_id = s.id)) THEN RETURN; END IF;
  INSERT INTO public.tfai_copy_name AS t (company_id, source_id, name, asked_at) VALUES (p_company, s.id, left(v_name, 300), public.tfai_clock())
  ON CONFLICT (company_id, source_id) DO UPDATE SET name = excluded.name, asked_at = excluded.asked_at, tries = 0, tried_at = NULL, code = NULL, named_at = NULL WHERE t.name <> excluded.name OR t.named_at IS NULL;
END
$fn$;

CREATE FUNCTION public.tfai_copy_name_due(p_ok uuid[]) RETURNS SETOF public.tfai_copy_name LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT n.* FROM public.tfai_copy_name n WHERE n.company_id = ANY (p_ok) AND n.named_at IS NULL AND (n.tried_at IS NULL OR n.tried_at < public.tfai_clock() - CASE WHEN n.tries < 5 THEN interval '10 minutes' ELSE interval '12 hours' END)
$fn$;

-- a number once given is never given again; a void one stays with its reason
CREATE FUNCTION public.tfai_invoice_number_void(p_company uuid, p_user bigint, p_source uuid, p_reason text) RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v text;
BEGIN
  UPDATE public.tfai_invoice_number SET state = 'VOID', void_reason = left(p_reason, 400), voided_by_id = p_user, voided_at = public.tfai_clock()
   WHERE company_id = p_company AND source_id = p_source AND state = 'GIVEN' RETURNING number INTO v;
  IF v IS NOT NULL THEN PERFORM public.tfai_audit(p_company, p_user, 'INVOICE_NUMBER_VOID', 'source:' || p_source, jsonb_build_object('number', v, 'reason', left(p_reason, 200))); END IF;
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_invoice_number_give(p_company uuid, p_user bigint, p_source uuid, p_side text, per public.tfai_fiscal_period, p_currency text, p_printed text, p_next boolean) RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  g public.tfai_invoice_number;
  v_label int := public.tfai_fiscal_year_no(per);
  v_prefix text := public.tfai_invoice_prefix(p_company, p_side);
  v_no int;
  v_number text;
  m text[];
  v_printed boolean := false;
BEGIN
  SELECT * INTO g FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.source_id = p_source AND n.state = 'GIVEN';
  IF g.id IS NOT NULL THEN
    IF g.side = p_side AND g.currency = p_currency AND (g.label = v_label OR g.period_id = per.id) THEN  -- the dates of a year may have been corrected since: the number stays
      IF g.period_id <> per.id THEN UPDATE public.tfai_invoice_number SET period_id = per.id WHERE company_id = p_company AND id = g.id; END IF;
      RETURN g.number;
    END IF;
    PERFORM public.tfai_invoice_number_void(p_company, p_user, p_source, CASE WHEN g.side <> p_side THEN 'The invoice belongs to the other series' WHEN g.currency <> p_currency THEN 'The currency of the invoice was corrected' ELSE 'The invoice belongs to another fiscal year' END);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_invoice_series s WHERE s.company_id = p_company AND s.side = p_side) THEN  -- from now on this beginning is fixed
    INSERT INTO public.tfai_invoice_series (company_id, side, version_no, prefix, set_by_id, set_at) VALUES (p_company, p_side, 1, v_prefix, p_user, public.tfai_clock());
  END IF;
  SELECT coalesce(max(n.no), 0) + 1 INTO v_no FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.side = p_side AND n.label = v_label;
  v_number := v_prefix || '-Y' || lpad((v_label % 100)::text, 2, '0') || '-' || lpad(v_no::text, greatest(4, length(v_no::text)), '0') || CASE WHEN p_currency <> 'CAD' THEN '-' || p_currency ELSE '' END;
  IF p_side = 'INCOME' AND NOT p_next THEN  -- the printed number is one of the series already: it is kept, not doubled
    m := regexp_match(btrim(coalesce(p_printed, '')), '^' || v_prefix || '-Y([0-9]{2})-([0-9]{4,6})(?:-([A-Z]{3}))?$', 'i');
    IF m IS NOT NULL THEN
      IF m[1]::int <> v_label % 100 OR m[2]::int < 1 OR EXISTS (SELECT 1 FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND (upper(n.number) = upper(btrim(p_printed)) OR (n.side = p_side AND n.label = v_label AND n.no = m[2]::int))) THEN
        PERFORM public.tfai_refuse('E-NUMBER-TAKEN', jsonb_build_object('field', 'next_number', 'number', btrim(p_printed), 'next', v_number));
      END IF;
      v_no := m[2]::int; v_number := btrim(p_printed); v_printed := true;
    END IF;
  END IF;
  INSERT INTO public.tfai_invoice_number (company_id, side, label, no, number, currency, source_id, period_id, printed, given_by_id, given_at)
  VALUES (p_company, p_side, v_label, v_no, v_number, p_currency, p_source, per.id, v_printed, p_user, public.tfai_clock());
  RETURN v_number;
END
$fn$;

CREATE FUNCTION public.tfai_invoice_series_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_side text;
  v jsonb := '{}'::jsonb;
  v_was jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  v_was := public.tfai_invoice_series_json(p_company);
  FOREACH v_side IN ARRAY ARRAY['EXPENSE', 'INCOME'] LOOP
    v := v || jsonb_build_object(v_side, coalesce(btrim(p ->> lower(v_side)), v_was #>> ARRAY[v_side, 'prefix']));
    IF v ->> v_side !~ '^[A-Za-z][A-Za-z0-9]{0,5}$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', lower(v_side), 'rule', 'SERIES')); END IF;
    IF v ->> v_side <> v_was #>> ARRAY[v_side, 'prefix'] AND (v_was #>> ARRAY[v_side, 'used'])::boolean THEN
      PERFORM public.tfai_refuse('E-SERIES-USED', jsonb_build_object('field', lower(v_side), 'number', (SELECT n.number FROM public.tfai_invoice_number n WHERE n.company_id = p_company AND n.side = v_side ORDER BY n.given_at, n.no LIMIT 1)));
    END IF;
  END LOOP;
  IF lower(v ->> 'EXPENSE') = lower(v ->> 'INCOME') THEN PERFORM public.tfai_refuse('E-SERIES-SAME', '{"field": "income"}'); END IF;
  IF v ->> 'EXPENSE' = v_was #>> '{EXPENSE,prefix}' AND v ->> 'INCOME' = v_was #>> '{INCOME,prefix}' THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'series', v_was); END IF;
  INSERT INTO public.tfai_invoice_series (company_id, side, version_no, prefix, set_by_id, set_at)
  SELECT p_company, x.key, coalesce((SELECT max(s.version_no) FROM public.tfai_invoice_series s WHERE s.company_id = p_company AND s.side = x.key), 0) + 1, x.value, p_user, public.tfai_clock() FROM jsonb_each_text(v) x
   WHERE x.value IS DISTINCT FROM (SELECT s.prefix FROM public.tfai_invoice_series s WHERE s.company_id = p_company AND s.side = x.key ORDER BY s.version_no DESC LIMIT 1);
  PERFORM public.tfai_audit(p_company, p_user, 'INVOICE_SERIES_SET', 'company:' || p_company, v);
  RETURN jsonb_build_object('outcome', 'RECORDED', 'series', public.tfai_invoice_series_json(p_company));
END
$fn$;

-- an account that a review names must be one of the ledger, as soon as the ledger is known
CREATE FUNCTION public.tfai_invoice_review_account(p_company uuid, p jsonb) RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v text := public.tfai_note_text(p, 'account', 200, true);
BEGIN
  IF v IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_invoice_roles(p_company)) AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_roles(p_company) r WHERE r.account = v) THEN
    PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account', 'account', left(v, 120)));
  END IF;
  RETURN v;
END
$fn$;

-- the review by the AI. It never changes what a person decided, and it never overrules a fixed check.
CREATE FUNCTION public.tfai_invoice_review_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_extraction_record;
  w public.tfai_invoice_review;
  v_result text := coalesce(p ->> 'result', '');
  v_points jsonb := '[]'::jsonb;
  x jsonb;
  v_kind text := p ->> 'document_kind';
  v_account text;
  v_private boolean := coalesce((p -> 'private_cost') = 'true'::jsonb, false);
  v_gap jsonb;
  c jsonb;
  f jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF v_result NOT IN ('OK', 'QUESTION', 'NOT_INVOICE', 'REJECT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "result", "allowed": ["OK", "QUESTION", "NOT_INVOICE", "REJECT"]}'); END IF;
  SELECT * INTO r FROM public.tfai_extraction_record z WHERE z.company_id = p_company AND z.id = public.tfai_uuid(p ->> 'record_id') AND z.kind IN ('INVOICE', 'BILL', 'RECEIPT');
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "record_id"}'); END IF;
  IF r.state <> 'ACTIVE' OR r.id <> (public.tfai_invoice_reading(p_company, r.source_id)).id THEN PERFORM public.tfai_refuse('E-EXTRACT-SUPERSEDED', '{"field": "record_id"}'); END IF;
  IF p ? 'points' THEN
    IF jsonb_typeof(p -> 'points') <> 'array' OR jsonb_array_length(p -> 'points') > 30 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "points"}'); END IF;
    FOR x IN SELECT z FROM jsonb_array_elements(p -> 'points') z LOOP
      IF jsonb_typeof(x) <> 'object' OR coalesce(x ->> 'field', '') !~ '^[a-z][a-z0-9_.]{0,59}$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "points"}'); END IF;
      v_points := v_points || jsonb_build_object('field', x ->> 'field', 'reason', public.tfai_note_text(x, 'reason', 300));
    END LOOP;
  END IF;
  IF v_result <> 'OK' AND v_points = '[]' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "points"}'); END IF;
  IF v_result = 'NOT_INVOICE' AND coalesce(v_kind, '') NOT IN ('BANKING', 'INVESTMENT', 'LEDGER_REPORT', 'TIMESHEET_PAYROLL', 'CORPORATION', 'CRA_REPORT', 'TAX_SLIP', 'OTHER') OR (v_result <> 'NOT_INVOICE' AND v_kind IS NOT NULL) THEN
    PERFORM public.tfai_refuse('E-INPUT', '{"field": "document_kind", "allowed": ["BANKING", "INVESTMENT", "LEDGER_REPORT", "TIMESHEET_PAYROLL", "CORPORATION", "CRA_REPORT", "TAX_SLIP", "OTHER"]}');
  END IF;
  v_account := public.tfai_invoice_review_account(p_company, p);
  INSERT INTO public.tfai_invoice_review (company_id, source_id, record_id, actor, result, points, account, private_cost, document_kind, reviewed_by_id, reviewed_at, host)
  VALUES (p_company, r.source_id, r.id, 'AI', v_result, v_points, v_account, v_private, v_kind, p_user, public.tfai_clock(), r.processor) RETURNING * INTO w;
  v_gap := public.tfai_invoice_take_in(p_company, p_user, r);
  c := public.tfai_invoice_checks(p_company, r.id);
  f := coalesce(c -> 'findings', '[]'::jsonb) || CASE WHEN v_gap IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(v_gap) END;
  IF v_result = 'OK' AND EXISTS (SELECT 1 FROM jsonb_array_elements(f) z WHERE NOT z ? 'accepted') THEN v_result := 'QUESTION'; END IF;
  UPDATE public.tfai_invoice_review SET result = v_result, said = nullif(w.result, v_result), findings = f WHERE company_id = p_company AND id = w.id;
  PERFORM public.tfai_audit(p_company, p_user, 'INVOICE_REVIEWED', 'source:' || r.source_id, jsonb_build_object('result', v_result, 'findings', (SELECT coalesce(jsonb_agg(z -> 'code'), '[]'::jsonb) FROM jsonb_array_elements(f) z)));
  RETURN jsonb_strip_nulls(jsonb_build_object('source_id', r.source_id, 'record_id', r.id, 'result', v_result, 'said', nullif(w.result, v_result), 'findings', f, 'state', public.tfai_invoice_state(p_company, r.source_id), 'waits_for', CASE WHEN public.tfai_invoice_state(p_company, r.source_id) = 'WAITING' THEN 'PERSON' END));
END
$fn$;

-- a correction by a person is a new reading beside the old one: what the person changed is said, the rest is as it was read, and all of it is confirmed
CREATE FUNCTION public.tfai_invoice_reread(p_company uuid, p_user bigint, r public.tfai_extraction_record, p_side text, p_currency text, p_new jsonb) RETURNS public.tfai_extraction_record LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_id uuid := gen_random_uuid();
  v_now timestamptz := public.tfai_clock();
  v_kind text := CASE WHEN p_side = 'INCOME' THEN 'INVOICE' WHEN r.kind = 'INVOICE' THEN 'BILL' ELSE r.kind END;
  v_vals jsonb;
  v_valid jsonb;
  k text;
  v text;
  n public.tfai_extraction_record;
BEGIN
  FOR k, v IN SELECT * FROM jsonb_each_text(p_new) LOOP
    CONTINUE WHEN v = '';
    CASE public.tfai_extract_key_type(k)
      WHEN 'DATE' THEN IF public.tfai_iso_date(v) IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', k)); END IF;
      WHEN 'AMOUNT' THEN IF NOT public.tfai_field_valid('F-070', to_jsonb(v)) THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', jsonb_build_object('field', k)); END IF;
      ELSE IF length(v) > 200 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', jsonb_build_object('field', k, 'max', 200)); END IF;
    END CASE;
    IF NOT (CASE public.tfai_extract_field_rule(k) WHEN 'F-074' THEN v ~ '^[A-Za-z0-9/.#-]{1,40}$' WHEN 'F-076' THEN v ~ '^[0-9]{9}RT[0-9]{4}$' ELSE true END) THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', public.tfai_extract_field_rule(k), 'field', k));
    END IF;
  END LOOP;
  SELECT x.key INTO k FROM public.tfai_extracted_value x WHERE x.company_id = p_company AND x.record_id = r.id AND x.state = 'REJECTED' AND NOT p_new ? x.key ORDER BY x.ord LIMIT 1;
  IF FOUND THEN PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', k)); END IF;
  -- a value that was read keeps its place in the document; the party changes its name with the side
  WITH o AS (SELECT x.ord, CASE WHEN v_kind = 'INVOICE' AND x.key = 'supplier' THEN 'customer' WHEN v_kind <> 'INVOICE' AND x.key = 'customer' THEN 'supplier' ELSE x.key END AS key, x.field_rule, x.present, x.value, x.locator, x.confidence, x.confidence_reason
               FROM public.tfai_extracted_value x WHERE x.company_id = p_company AND x.record_id = r.id
                AND NOT (x.key IN ('supplier', 'customer') AND x.key <> CASE v_kind WHEN 'INVOICE' THEN 'customer' ELSE 'supplier' END AND EXISTS (SELECT 1 FROM public.tfai_extracted_value y WHERE y.company_id = p_company AND y.record_id = r.id AND y.key = CASE v_kind WHEN 'INVOICE' THEN 'customer' ELSE 'supplier' END))),
  a AS (SELECT o.ord, o.key, o.field_rule, CASE WHEN p_new ? o.key THEN p_new ->> o.key <> '' ELSE o.present END AS present, coalesce(p_new ->> o.key, o.value) AS value, o.locator, CASE WHEN NOT p_new ? o.key THEN o.confidence END AS confidence,
               CASE WHEN p_new ? o.key THEN 'Corrected by a person' ELSE o.confidence_reason END AS reason FROM o
        UNION ALL SELECT 100000 + row_number() OVER (ORDER BY e.key), e.key, public.tfai_extract_field_rule(e.key), true, e.value, '{}'::jsonb, NULL, 'Corrected by a person' FROM jsonb_each_text(p_new) e WHERE e.value <> '' AND NOT EXISTS (SELECT 1 FROM o WHERE o.key = e.key))
  SELECT jsonb_agg(jsonb_build_object('ord', q.n, 'key', q.key, 'rule', q.field_rule, 'present', q.present, 'value', CASE WHEN q.field_rule IS NULL AND q.present THEN public.tfai_mask_digits(q.value) ELSE q.value END, 'locator', q.locator, 'confidence', q.confidence,
           'reason', CASE WHEN q.confidence IS NULL THEN q.reason END) ORDER BY q.n) INTO v_vals FROM (SELECT a.*, row_number() OVER (ORDER BY a.ord) AS n FROM a) q;
  v_valid := public.tfai_extract_validate(v_kind, p_currency, v_vals);
  UPDATE public.tfai_extraction_record SET state = 'SUPERSEDED', superseded_at = v_now WHERE company_id = p_company AND id = r.id;
  UPDATE public.tfai_extracted_value SET state = 'SUPERSEDED' WHERE company_id = p_company AND record_id = r.id AND state IN ('EXTRACTED', 'VALIDATED', 'CONFIRMED');
  INSERT INTO public.tfai_extraction_record (company_id, id, source_id, kind, classification, copy_file_id, copy_revision, observed_sha256, observed_md5, observed_revision, binding, binding_reason, method, method_version, processor, currency, account_last4,
         limitations, validation, values_sha256, state, supersedes_id, created_by_task, created_by_id, created_at)
  VALUES (p_company, v_id, r.source_id, v_kind, r.classification || jsonb_build_object('kind', v_kind), r.copy_file_id, r.copy_revision, r.observed_sha256, r.observed_md5, r.observed_revision, r.binding, r.binding_reason, r.method, r.method_version, r.processor, p_currency,
          r.account_last4, r.limitations, v_valid, v_valid ->> 'values_sha256', 'ACTIVE', r.id, r.created_by_task, p_user, v_now) RETURNING * INTO n;
  INSERT INTO public.tfai_extracted_value (company_id, id, record_id, ord, key, field_rule, present, value, value_sha256, locator, confidence, confidence_reason, validation, state)
  SELECT p_company, gen_random_uuid(), v_id, (y ->> 'ord')::int, y ->> 'key', y ->> 'rule', (y ->> 'present')::boolean, y ->> 'value', encode(sha256(convert_to(y ->> 'value', 'UTF8')), 'hex'), y -> 'locator', (y ->> 'confidence')::numeric, y ->> 'reason',
         jsonb_build_object('check_set', v_valid ->> 'check_set', 'values_sha256', v_valid ->> 'values_sha256', 'failed', to_jsonb(ARRAY(SELECT f ->> 'check' FROM jsonb_array_elements(v_valid -> 'failed') f WHERE (f -> 'keys') ? (y ->> 'key')))), 'EXTRACTED'
    FROM jsonb_array_elements(v_vals) y;
  RETURN n;
END
$fn$;

-- the decision of a person on one invoice. There is no call for several: each one is looked at.
CREATE FUNCTION public.tfai_invoice_decide_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  c_marks constant text[] := ARRAY['ACCEPTED', 'REPLACE', 'REJECTED', 'NOT_INVOICE'];
  v_mark text := coalesce(p ->> 'mark', '');
  v_source uuid := public.tfai_uuid(p ->> 'source_id');
  r public.tfai_extraction_record;
  n public.tfai_extraction_record;
  ai public.tfai_invoice_review;
  w public.tfai_invoice_review;
  t record;
  old record;
  k record;
  per public.tfai_fiscal_period;
  v_was text;
  v_side text;
  v_side0 text;
  v_reason text;
  v_new jsonb := '{}'::jsonb;
  v_change jsonb := '{}'::jsonb;
  v_value text;
  v_cur text;
  v_account text;
  v_cost text := p ->> 'cost';
  v_cost0 text;
  v_kind text := p ->> 'document_kind';
  v_gap jsonb;
  c jsonb;
  f jsonb;
  v_hard jsonb;
  v_ask jsonb;
  v_number text;
  v_title text;
  v_other date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  -- an AI not even as a proposal: the press is the review
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF v_mark <> ALL (c_marks) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'mark', 'allowed', to_jsonb(c_marks))); END IF;
  IF v_source IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "source_id", "rule": "ONE"}'); END IF;
  r := public.tfai_invoice_reading(p_company, v_source);
  IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  v_was := public.tfai_invoice_state(p_company, v_source);
  SELECT * INTO ai FROM public.tfai_invoice_review z WHERE z.company_id = p_company AND z.source_id = v_source AND z.actor = 'AI' ORDER BY z.seq DESC LIMIT 1;
  SELECT * INTO w FROM public.tfai_invoice_review z WHERE z.company_id = p_company AND z.source_id = v_source AND z.actor = 'PERSON' ORDER BY z.seq DESC LIMIT 1;
  v_reason := CASE WHEN p ? 'reason_code' THEN public.tfai_change_reason(p) ELSE coalesce(public.tfai_note_text(p, 'reason', 400, true), public.tfai_note_text(p, 'note', 400, true)) END;
  v_side0 := CASE r.kind WHEN 'INVOICE' THEN 'INCOME' ELSE 'EXPENSE' END;
  SELECT * INTO old FROM public.tfai_invoice_taken(p_company, r.id);
  IF v_mark <> 'ACCEPTED' THEN
    IF p ? 'values' OR p ? 'side' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
    IF v_reason IS NULL AND v_mark <> 'NOT_INVOICE' THEN PERFORM public.tfai_note_text(p, 'note', 400); END IF;
    IF v_mark = 'NOT_INVOICE' AND coalesce(v_kind, '') NOT IN ('BANKING', 'INVESTMENT', 'LEDGER_REPORT', 'TIMESHEET_PAYROLL', 'CORPORATION', 'CRA_REPORT', 'TAX_SLIP', 'OTHER') THEN
      PERFORM public.tfai_refuse('E-INPUT', '{"field": "document_kind", "allowed": ["BANKING", "INVESTMENT", "LEDGER_REPORT", "TIMESHEET_PAYROLL", "CORPORATION", "CRA_REPORT", "TAX_SLIP", "OTHER"]}');
    END IF;
    IF w.id IS NOT NULL AND w.result <> v_mark AND v_reason IS NULL THEN PERFORM public.tfai_reason_needed('{}'); END IF;
    v_change := CASE WHEN v_was <> 'WAITING' AND v_was <> v_mark THEN jsonb_build_object('result', jsonb_build_object('old', v_was, 'new', v_mark)) ELSE '{}'::jsonb END;
    v_title := (SELECT concat_ws(' ', coalesce(old.party, v.x ->> 'supplier', v.x ->> 'customer'), v.x ->> 'document_number', v.x ->> 'issue_date') FROM (SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) AS x FROM public.tfai_extracted_value e WHERE e.company_id = p_company AND e.record_id = r.id AND e.present) v);
    n := r;
  ELSE
    -- what the person corrected: only what differs from the reading
    v_side := coalesce(public.tfai_invoice_side(p, true), v_side0);
    v_cur := r.currency;
    IF p ? 'values' THEN
      IF jsonb_typeof(p -> 'values') <> 'object' OR (SELECT count(*) FROM jsonb_object_keys(p -> 'values')) > 200 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
      FOR k IN SELECT x.key, btrim(coalesce(x.value #>> '{}', '')) AS value, jsonb_typeof(x.value) AS type FROM jsonb_each(p -> 'values') x LOOP
        IF k.type NOT IN ('string', 'null') OR k.key !~ '^(party|document_number|issue_date|due_date|currency|subtotal|tax_amount|other_tax_amount|tip_amount|total|supplier_gst_hst_number|buyer|description|line\.[0-9]{1,4}\.(amount|description))$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k.key, 60))); END IF;
        IF k.key = 'currency' THEN
          v_cur := upper(k.value);
          IF NOT EXISTS (SELECT 1 FROM public.tfai_currency x WHERE x.code = v_cur) THEN PERFORM public.tfai_refuse('E-CURRENCY', '{"field": "currency"}'); END IF;
          IF v_cur <> r.currency THEN v_change := v_change || jsonb_build_object('currency', jsonb_build_object('old', r.currency, 'new', v_cur)); END IF;
          CONTINUE;
        END IF;
        SELECT x.value INTO v_value FROM public.tfai_extracted_value x WHERE x.company_id = p_company AND x.record_id = r.id AND x.present AND (x.key = k.key OR (k.key = 'party' AND x.key IN ('supplier', 'customer')))
         ORDER BY x.key = CASE v_side0 WHEN 'INCOME' THEN 'customer' ELSE 'supplier' END DESC LIMIT 1;
        IF btrim(coalesce(v_value, '')) <> k.value AND NOT (public.tfai_extract_key_type(k.key) = 'AMOUNT' AND v_value ~ '^-?[0-9]+(\.[0-9]+)?$' AND k.value ~ '^-?[0-9]+(\.[0-9]+)?$' AND v_value::numeric = k.value::numeric) THEN
          v_new := v_new || jsonb_build_object(CASE WHEN k.key = 'party' THEN CASE v_side WHEN 'INCOME' THEN 'customer' ELSE 'supplier' END ELSE k.key END, k.value);
          v_change := v_change || jsonb_build_object(k.key, jsonb_build_object('old', coalesce(v_value, ''), 'new', k.value));
        END IF;
      END LOOP;
    END IF;
    IF v_side <> v_side0 THEN v_change := v_change || jsonb_build_object('side', jsonb_build_object('old', v_side0, 'new', v_side)); END IF;
    IF v_cost IS NOT NULL AND (v_cost NOT IN ('COMPANY', 'PERSONAL') OR v_side <> 'EXPENSE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "cost", "allowed": ["COMPANY", "PERSONAL"]}'); END IF;
    v_account := CASE WHEN p ? 'account' THEN public.tfai_invoice_review_account(p_company, p) ELSE coalesce(w.account, ai.account) END;
    IF w.id IS NOT NULL AND v_account IS DISTINCT FROM w.account THEN v_change := v_change || jsonb_build_object('account', jsonb_build_object('old', coalesce(w.account, ''), 'new', coalesce(v_account, ''))); END IF;
    SELECT a.answer INTO v_cost0 FROM public.tfai_invoice_answers(p_company, 'EXPENSE') a WHERE a.subject = 'DOC:' || old.id AND a.question = 'COST';
    IF v_cost <> coalesce(v_cost0, CASE WHEN w.id IS NOT NULL THEN 'COMPANY' END) THEN v_change := v_change || jsonb_build_object('cost', jsonb_build_object('old', coalesce(v_cost0, 'COMPANY'), 'new', v_cost)); END IF;
    IF v_was NOT IN ('WAITING', 'ACCEPTED') THEN v_change := v_change || jsonb_build_object('result', jsonb_build_object('old', v_was, 'new', v_mark)); END IF;
    IF v_was = 'ACCEPTED' AND v_change = '{}' AND w.result = 'ACCEPTED' THEN
      RETURN jsonb_build_object('outcome', 'UNCHANGED', 'source_id', v_source, 'mark', v_was, 'number', (SELECT x.number FROM public.tfai_invoice_number x WHERE x.company_id = p_company AND x.source_id = v_source AND x.state = 'GIVEN'));
    END IF;
    IF w.id IS NOT NULL AND v_change <> '{}' AND v_reason IS NULL THEN PERFORM public.tfai_reason_needed('{}'); END IF;
    n := r;
    IF v_new <> '{}' OR v_side <> v_side0 OR v_cur <> r.currency THEN n := public.tfai_invoice_reread(p_company, p_user, r, v_side, v_cur, v_new); END IF;
    -- what is accepted is this reading: every other one of the same file ends here, so that the file counts once
    WITH o AS (UPDATE public.tfai_extraction_record x SET state = 'SUPERSEDED', superseded_at = public.tfai_clock()
                WHERE x.company_id = p_company AND x.source_id = v_source AND x.id <> n.id AND x.state = 'ACTIVE' AND x.kind IN ('INVOICE', 'BILL', 'RECEIPT') RETURNING x.id)
    UPDATE public.tfai_extracted_value e SET state = 'SUPERSEDED' FROM o WHERE e.company_id = p_company AND e.record_id = o.id AND e.state IN ('EXTRACTED', 'VALIDATED', 'CONFIRMED');
    IF EXISTS (SELECT 1 FROM public.tfai_extracted_value x WHERE x.company_id = p_company AND x.record_id = n.id AND x.state = 'REJECTED') THEN
      PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', (SELECT x.key FROM public.tfai_extracted_value x WHERE x.company_id = p_company AND x.record_id = n.id AND x.state = 'REJECTED' ORDER BY x.ord LIMIT 1)));
    END IF;
    UPDATE public.tfai_extracted_value SET state = 'CONFIRMED', confirmed_by_id = p_user, confirmed_at = public.tfai_clock(), confirmed_sha256 = value_sha256, confirmed_record_sha256 = n.values_sha256
     WHERE company_id = p_company AND record_id = n.id AND present AND state IN ('EXTRACTED', 'VALIDATED');
    v_gap := public.tfai_invoice_take_in(p_company, p_user, n);
    SELECT * INTO t FROM public.tfai_invoice_taken(p_company, n.id);
    IF v_gap IS NULL AND n.id <> r.id AND old.id IS NOT NULL AND v_side = v_side0 THEN  -- what was said about the invoice goes with it; a finding is looked at anew
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
      SELECT p_company, v_side, 'DOC:' || t.id, a.question, a.target, a.answer, a.value, a.reason, p_user, public.tfai_clock() FROM public.tfai_invoice_answers(p_company, v_side) a WHERE a.subject = 'DOC:' || old.id AND a.question <> 'FINDING' ORDER BY a.question, a.target;
      IF v_side = 'EXPENSE' THEN
        PERFORM public.tfai_supdoc_class_write(p_company, t.id, jsonb_build_object('class', q.class, 'payer', q.payer, 'basis', q.basis, 'line_id', q.line_id, 'reason', q.reason), p_user) FROM public.tfai_supdoc_class(p_company, old.id) q WHERE q.basis = 'CONFIRMATION';
      END IF;
    END IF;
    IF v_gap IS NULL AND v_side = 'EXPENSE' AND v_cost IS DISTINCT FROM v_cost0 AND NOT (v_cost = 'COMPANY' AND v_cost0 IS NULL AND NOT coalesce(ai.private_cost, false)) AND v_cost IS NOT NULL THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, reason, answered_by_id, answered_at)
      VALUES (p_company, 'EXPENSE', 'DOC:' || t.id, 'COST', '', v_cost, coalesce(CASE WHEN length(v_reason) >= 3 THEN v_reason END, 'Decided in the review of the invoice'), p_user, public.tfai_clock());
    END IF;
    c := public.tfai_invoice_checks(p_company, n.id);
    f := coalesce(c -> 'findings', '[]'::jsonb) || CASE WHEN v_gap IS NULL THEN '[]'::jsonb ELSE jsonb_build_array(v_gap) END;
    SELECT jsonb_agg(z) INTO v_hard FROM jsonb_array_elements(f) z WHERE NOT z ? 'accepted' AND public.tfai_invoice_finding_weight(z ->> 'code') = 'HARD';
    IF v_hard IS NOT NULL THEN  -- the difference is shown and nothing of the press stays
      PERFORM public.tfai_refuse('E-INVOICE-CHECK', jsonb_strip_nulls(jsonb_build_object('field', 'mark', 'items', v_hard, 'difference', nullif(public.tfai_invoice_difference(p_company, n.id), '{}'::jsonb))));
    END IF;
    f := f || CASE WHEN ai.id IS NULL THEN '[{"code": "NO_AI_REVIEW"}]'::jsonb WHEN ai.result IN ('REJECT', 'NOT_INVOICE') AND w.id IS NULL THEN jsonb_build_array(jsonb_build_object('code', 'AI_REJECTED', 'detail', ai.result)) ELSE '[]'::jsonb END;
    SELECT jsonb_agg(z) INTO v_ask FROM jsonb_array_elements(f) z WHERE NOT z ? 'accepted' AND public.tfai_invoice_finding_weight(z ->> 'code') = 'REASON' 
       AND NOT (z ->> 'code' IN ('NO_AI_REVIEW', 'AI_REJECTED', 'WRONG_YEAR') AND coalesce(w.result = 'ACCEPTED' AND w.findings @> jsonb_build_array(jsonb_build_object('code', z -> 'code')), false));
    IF v_ask IS NOT NULL THEN
      IF v_reason IS NULL OR length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INVOICE-REASON', jsonb_build_object('field', 'reason', 'items', v_ask)); END IF;
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, reason, answered_by_id, answered_at)
      SELECT p_company, v_side, 'DOC:' || t.id, 'FINDING', z ->> 'code', 'ACCEPT', v_reason, p_user, public.tfai_clock() FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' NOT IN ('NO_AI_REVIEW', 'AI_REJECTED', 'WRONG_YEAR');
      -- "no duplicate" holds for both of them
      FOR k IN SELECT z ->> 'other' AS id FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' = 'DUPLICATE' AND z ? 'other' LOOP
        SELECT q.d INTO v_other FROM (SELECT d.issue_date AS d FROM public.tfai_supplier_document d WHERE d.company_id = p_company AND d.id::text = k.id UNION ALL SELECT i.issue_date FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.id::text = k.id) q;
        IF public.tfai_year_locked(p_company, v_other) IS NULL THEN
          INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, reason, answered_by_id, answered_at) VALUES (p_company, v_side, 'DOC:' || k.id, 'FINDING', 'DUPLICATE', 'ACCEPT', v_reason, p_user, public.tfai_clock());
        END IF;
      END LOOP;
    END IF;
    v_title := concat_ws(' ', t.party, t.number, t.issue);
  END IF;
  INSERT INTO public.tfai_invoice_mark (company_id, source_id, mark, note, marked_by_id, marked_at) VALUES (p_company, v_source, v_mark, CASE WHEN v_mark = 'NOT_INVOICE' THEN coalesce(v_reason, 'Not an invoice') ELSE v_reason END, p_user, public.tfai_clock())
  ON CONFLICT (company_id, source_id) DO UPDATE SET mark = excluded.mark, note = excluded.note, marked_by_id = excluded.marked_by_id, marked_at = excluded.marked_at, carried = NULL;
  IF v_mark = 'ACCEPTED' THEN
    SELECT * INTO per FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.status <> 'WITHDRAWN' AND t.issue BETWEEN z.start_date AND z.end_date;
    v_number := public.tfai_invoice_number_give(p_company, p_user, v_source, v_side, per, t.currency, t.number, coalesce((p -> 'next_number') = 'true'::jsonb, false));
    PERFORM public.tfai_copy_name_ask(p_company, v_source, v_number);
  ELSIF public.tfai_invoice_number_void(p_company, p_user, v_source, coalesce(v_reason, 'Not an invoice')) IS NOT NULL THEN
    PERFORM public.tfai_copy_name_ask(p_company, v_source, NULL);
  END IF;
  INSERT INTO public.tfai_invoice_review (company_id, source_id, record_id, actor, result, findings, account, private_cost, document_kind, reason, change, number, reviewed_by_id, reviewed_at)
  VALUES (p_company, v_source, n.id, 'PERSON', v_mark, coalesce(f, '[]'::jsonb), CASE WHEN v_mark = 'ACCEPTED' THEN v_account ELSE w.account END, coalesce(v_cost, v_cost0) = 'PERSONAL' IS TRUE, CASE WHEN v_mark = 'NOT_INVOICE' THEN v_kind END, v_reason, v_change, v_number, p_user, public.tfai_clock());
  IF v_mark IN ('ACCEPTED', 'NOT_INVOICE') THEN PERFORM public.tfai_client_todo_settle(p_company, p_user, 'INVOICE', v_source::text);
  ELSE PERFORM public.tfai_client_todo_put(p_company, p_user, 'INVOICE', v_source::text, CASE v_mark WHEN 'REPLACE' THEN 'Send a corrected invoice: ' ELSE 'Invoice rejected: ' END || v_title, v_reason); END IF;
  -- the reports read the last check of a year: every check that can hold this invoice, or the payment it leaves free, is made again
  FOR k IN SELECT DISTINCT d.side, f0.id, f0.end_date FROM (SELECT 'EXPENSE' AS side, issue_date FROM public.tfai_supplier_document WHERE company_id = p_company AND source_id = v_source
             UNION SELECT 'INCOME', issue_date FROM public.tfai_customer_invoice WHERE company_id = p_company AND source_id = v_source) d
      JOIN public.tfai_fiscal_period f0 ON f0.company_id = p_company AND f0.status <> 'WITHDRAWN' AND d.issue_date BETWEEN f0.start_date - 180 AND f0.end_date + 90
     WHERE (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'INVOICE_MARKED', 'source:' || v_source, jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'title', left(v_title, 120), 'reason', v_reason, 'number', v_number, 'fields', CASE WHEN v_change <> '{}' THEN (SELECT jsonb_agg(x ORDER BY x) FROM jsonb_object_keys(v_change) x) END)));
  RETURN jsonb_strip_nulls(jsonb_build_object('outcome', 'RECORDED', 'source_id', v_source, 'mark', v_mark, 'note', v_reason, 'number', v_number, 'change', v_change, 'fiscal_year', public.tfai_fiscal_year_no(per)));
END
$fn$;

-- one invoice with everything its reviewer needs: the values with their place in the original, the checks, both results, the number
CREATE FUNCTION public.tfai_invoice_review_json(p_company uuid, p_source uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_extraction_record := public.tfai_invoice_reading(p_company, p_source);
  t record;
  c jsonb;
  f jsonb;
  v_gap jsonb;
  v_reviews jsonb;
BEGIN
  IF r.id IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO t FROM public.tfai_invoice_taken(p_company, r.id);
  c := public.tfai_invoice_checks(p_company, r.id);
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('actor', w.actor, 'result', w.result, 'said', w.said, 'points', w.points, 'findings', w.findings, 'account', w.account, 'private_cost', w.private_cost, 'document_kind', w.document_kind, 'reason', w.reason,
           'change', nullif(w.change, '{}'::jsonb), 'number', w.number, 'at', w.reviewed_at, 'by', CASE WHEN w.actor = 'PERSON' THEN (SELECT coalesce(nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''), u.username) FROM public.auth_user u WHERE u.id = w.reviewed_by_id) END,
           'current', w.record_id = r.id)) ORDER BY w.seq DESC), '[]'::jsonb) INTO v_reviews FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = p_source;
  f := c -> 'findings';
  IF f IS NULL THEN  -- not taken in: what the last review said about it
    f := coalesce((SELECT w -> 'findings' FROM jsonb_array_elements(v_reviews) WITH ORDINALITY q (w, n) ORDER BY n LIMIT 1), '[]'::jsonb);
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('source_id', p_source, 'record_id', r.id, 'side', CASE r.kind WHEN 'INVOICE' THEN 'INCOME' ELSE 'EXPENSE' END, 'kind', r.kind, 'state', public.tfai_invoice_state(p_company, p_source), 'currency', r.currency,
    'note', (SELECT m.note FROM public.tfai_invoice_mark m WHERE m.company_id = p_company AND m.source_id = p_source),
    'carried', (SELECT jsonb_build_object('from', m.carried, 'by', (SELECT coalesce(nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''), u.username) FROM public.auth_user u WHERE u.id = m.marked_by_id), 'at', m.marked_at)
                  FROM public.tfai_invoice_mark m WHERE m.company_id = p_company AND m.source_id = p_source AND m.mark = 'ACCEPTED' AND m.carried IS NOT NULL), 'name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_source), 'copy_file_id', r.copy_file_id,
    'values', (SELECT jsonb_object_agg(e.key, jsonb_strip_nulls(jsonb_build_object('value', e.value, 'page', e.locator -> 'page', 'confidence', e.confidence, 'corrected', CASE WHEN e.confidence_reason = 'Corrected by a person' THEN true END))) FROM public.tfai_extracted_value e WHERE e.company_id = p_company AND e.record_id = r.id AND e.present),
    'findings', (SELECT coalesce(jsonb_agg(z || jsonb_strip_nulls(jsonb_build_object('weight', public.tfai_invoice_finding_weight(z ->> 'code'), 'twin', CASE WHEN z ? 'other' THEN (
                    SELECT jsonb_build_object('source_id', q.source_id, 'party', q.party, 'number', q.number, 'issue', q.issue, 'total', public.tfai_minor_decimal(q.total, q.cur), 'currency', q.cur, 'state', public.tfai_invoice_state(p_company, q.source_id)) FROM (
                      SELECT d.source_id, d.supplier AS party, d.document_number AS number, d.issue_date AS issue, d.total_minor AS total, d.currency AS cur FROM public.tfai_supplier_document d WHERE d.company_id = p_company AND d.id::text = z ->> 'other'
                      UNION ALL SELECT i.source_id, i.customer, i.document_number, i.issue_date, i.total_minor, i.currency FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.id::text = z ->> 'other') q) END)) ORDER BY n), '[]'::jsonb)
                    FROM jsonb_array_elements(f) WITH ORDINALITY q (z, n)),
    'difference', nullif(public.tfai_invoice_difference(p_company, r.id), '{}'::jsonb), 'cost', c #> '{document,cost}', 'rate', c #> '{document,rate}', 'document_id', t.id,
    'fiscal_year', c -> 'fiscal_year', 'period_end', c -> 'period_end', 'locked', CASE WHEN public.tfai_year_locked(p_company, t.issue) IS NOT NULL THEN true END, 'reviews', v_reviews,
    'numbers', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('number', x.number, 'state', x.state, 'printed', x.printed, 'given_at', x.given_at, 'reason', x.void_reason, 'voided_at', x.voided_at)) ORDER BY x.given_at DESC, x.no DESC) FROM public.tfai_invoice_number x WHERE x.company_id = p_company AND x.source_id = p_source)));
END
$fn$;

-- the invoices and readings of a year in the order of their dates, with the state of their review: the list beside the page
CREATE FUNCTION public.tfai_invoice_review_rows(p_company uuid, p_side text, per public.tfai_fiscal_period) RETURNS TABLE (source_id uuid, record_id uuid, seq bigint, side text, party text, number text, issue date, currency text, total text, state text, ai text, question boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH r AS MATERIALIZED (SELECT x.* FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.state = 'ACTIVE' AND x.kind IN ('INVOICE', 'BILL', 'RECEIPT') AND (p_side IS NULL OR (x.kind = 'INVOICE') = (p_side = 'INCOME')) AND x.id = (public.tfai_invoice_reading(p_company, x.source_id)).id),
  v AS (SELECT r.source_id, coalesce(jsonb_object_agg(e.key, btrim(e.value)) FILTER (WHERE e.present), '{}'::jsonb) AS x FROM r JOIN public.tfai_extracted_value e ON e.company_id = p_company AND e.record_id = r.id AND e.key IN ('supplier', 'customer', 'document_number', 'issue_date', 'total') GROUP BY 1)
  SELECT r.source_id, r.id, r.seq, CASE r.kind WHEN 'INVOICE' THEN 'INCOME' ELSE 'EXPENSE' END, coalesce(CASE r.kind WHEN 'INVOICE' THEN v.x ->> 'customer' ELSE v.x ->> 'supplier' END, v.x ->> 'supplier', v.x ->> 'customer'), v.x ->> 'document_number',
         public.tfai_iso_date(v.x ->> 'issue_date'), r.currency, v.x ->> 'total', coalesce(m.mark, 'WAITING'), a.result, a.result IS DISTINCT FROM 'OK'
    FROM r LEFT JOIN v ON v.source_id = r.source_id LEFT JOIN public.tfai_invoice_mark m ON m.company_id = p_company AND m.source_id = r.source_id
    LEFT JOIN LATERAL (SELECT w.result FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.record_id = r.id AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1) a ON true
   WHERE per.id IS NULL OR public.tfai_iso_date(v.x ->> 'issue_date') BETWEEN per.start_date AND per.end_date
      OR (coalesce(m.mark, 'WAITING') = 'WAITING' AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND public.tfai_iso_date(v.x ->> 'issue_date') BETWEEN f.start_date AND f.end_date))  -- no year has its date: it is shown in every year until it is decided
$fn$;

-- the page of the review: the list, the invoice in hand (the one asked for, else the first that waits after it) and the series
CREATE FUNCTION public.tfai_invoice_review_page(p_company uuid, p_user bigint, p_side text, per public.tfai_fiscal_period, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_rows jsonb;
  v_pick uuid := public.tfai_uuid(p ->> 'source_id');
  v_after int;
  v_only boolean := coalesce(p ->> 'filter', '') = 'QUESTION';
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(to_jsonb(q) - 'n') ORDER BY q.n), '[]'::jsonb) INTO v_rows FROM (
    SELECT row_number() OVER (ORDER BY x.issue NULLS FIRST, x.seq) AS n, x.source_id, x.record_id, x.side, x.party, x.number, x.issue, x.currency, x.total, x.state, x.ai, x.question,
           (SELECT z.number FROM public.tfai_invoice_number z WHERE z.company_id = p_company AND z.source_id = x.source_id AND z.state = 'GIVEN') AS given
      FROM public.tfai_invoice_review_rows(p_company, p_side, per) x) q;
  IF v_pick IS NULL OR p ? 'after' THEN
    v_after := coalesce((SELECT n FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (x, n) WHERE x ->> 'source_id' = p ->> 'after'), 0);
    SELECT (x ->> 'source_id')::uuid INTO v_pick FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (x, n) WHERE x ->> 'state' = 'WAITING' AND (NOT v_only OR (x ->> 'question')::boolean) ORDER BY n <= v_after, n LIMIT 1;
  END IF;
  RETURN jsonb_build_object('rows', v_rows, 'filter', CASE WHEN v_only THEN 'QUESTION' ELSE 'ALL' END, 'invoice', public.tfai_invoice_review_json(p_company, v_pick) || jsonb_strip_nulls(jsonb_build_object('changed', public.tfai_invoice_changed(p_company, p_user, v_pick))), 'series', public.tfai_invoice_series_json(p_company),
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name, 'role', a.role) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a WHERE a.role IN ('COST', 'ASSET', 'INCOME')),
    'void', (SELECT coalesce(jsonb_agg(jsonb_build_object('number', x.number, 'reason', x.void_reason, 'at', x.voided_at, 'source_id', x.source_id) ORDER BY x.side, x.label, x.no), '[]'::jsonb) FROM public.tfai_invoice_number x
               WHERE x.company_id = p_company AND x.state = 'VOID' AND (per.id IS NULL OR x.label = public.tfai_fiscal_year_no(per))),
    -- papers that a person called no invoice and that nobody read again as what they are
    'other_kinds', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', w.source_id, 'document_kind', w.document_kind, 'name', s.original_filename) ORDER BY w.seq), '[]'::jsonb) FROM public.tfai_invoice_review w JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = w.source_id
       WHERE w.company_id = p_company AND w.actor = 'PERSON' AND w.result = 'NOT_INVOICE' AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_review y WHERE y.company_id = p_company AND y.source_id = w.source_id AND y.actor = 'PERSON' AND y.seq > w.seq)
         AND EXISTS (SELECT 1 FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.id = w.record_id AND r.state = 'ACTIVE')));
END
$fn$;

-- the last decision of another person that changed what this user had decided
CREATE FUNCTION public.tfai_invoice_changed(p_company uuid, p_user bigint, p_source uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('by', (SELECT coalesce(nullif(btrim(concat_ws(' ', u.first_name, u.last_name)), ''), u.username) FROM public.auth_user u WHERE u.id = w.reviewed_by_id), 'at', w.reviewed_at, 'result', w.result, 'change', w.change, 'reason', w.reason))
    FROM (SELECT * FROM public.tfai_invoice_review z WHERE z.company_id = p_company AND z.source_id = p_source AND z.actor = 'PERSON' ORDER BY z.seq DESC LIMIT 1) w
   WHERE w.reviewed_by_id <> p_user AND w.change <> '{}' AND EXISTS (SELECT 1 FROM public.tfai_invoice_review y WHERE y.company_id = p_company AND y.source_id = p_source AND y.actor = 'PERSON' AND y.reviewed_by_id = p_user AND y.seq < w.seq)
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
