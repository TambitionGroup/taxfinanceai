-- WP-17 (FU-54): the workpapers of home and vehicle, the places the costs hook into, and the tools.
-- ---------------------------------------------------------------------------- 1. the workpapers (FU-54, OFC-007, OFC-008, OFC-011, OFC-012, OFC-015, VEH-009, VEH-017)
CREATE FUNCTION public.tfai_cost_label(p_use text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_use WHEN 'RENT' THEN 'Rent' WHEN 'ELECTRICITY' THEN 'Electricity' WHEN 'GAS' THEN 'Gas and heating' WHEN 'WATER' THEN 'Water and waste water' WHEN 'INTERNET' THEN 'Internet'
    WHEN 'HOME_INSURANCE' THEN 'Home insurance' WHEN 'OTHER_UTILITY' THEN 'Other home cost' WHEN 'ALLOWANCE' THEN 'Allowance for each kilometre' WHEN 'TOLL' THEN 'Tolls' WHEN 'PARKING' THEN 'Parking'
    WHEN 'VEHICLE_COST' THEN 'Vehicle cost' ELSE p_use END
$fn$;

-- the documents of some uses as rows of a workpaper, with the setting behind the share
CREATE FUNCTION public.tfai_cost_rows(p_company uuid, p_result jsonb, p_uses text[]) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT d || jsonb_build_object('month', left(d ->> 'issue', 7), 'label', public.tfai_cost_label(d ->> 'use'), 'own', q.own, 'private', (d ->> 'value')::bigint - q.own,
      'source', coalesce((SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id::text = d ->> 'source_id'), CASE WHEN d ->> 'use' = 'RENT' THEN 'Lease as confirmed in the settings' ELSE '' END),
      'service', CASE WHEN d ->> 'service_from' IS NOT NULL THEN concat_ws(' to ', d ->> 'service_from', d ->> 'service_to') ELSE '' END,
      'tax_state', CASE WHEN d ->> 'use' IN ('TOLL', 'RENT') AND (d ->> 'tax_value')::bigint = 0 THEN 'Exempt' WHEN (d ->> 'tax_value')::bigint = 0 THEN 'No GST/HST shown' WHEN (d ->> 'itc')::bigint > 0 THEN 'Supported' ELSE 'Not supported by this document' END,
      'base', CASE WHEN d ->> 'share_basis' IS NULL THEN CASE WHEN (d ->> 'share')::numeric = 100 THEN 'Company cost' ELSE 'Your answer for this document' END WHEN o.c #> ARRAY['kinds', d ->> 'use'] IS NOT NULL THEN 'Share set for this kind of cost'
                   WHEN o.c ->> 'stated' IS NOT NULL THEN 'Share you stated' ELSE 'Area' END,
      'area_own', (SELECT trim_scale(round(sum((a ->> 'size')::numeric * (a ->> 'percent')::numeric / 100), 2))::text FROM jsonb_array_elements(o.c -> 'areas') a), 'area_all', (SELECT trim_scale(sum((a ->> 'size')::numeric))::text FROM jsonb_array_elements(o.c -> 'areas') a),
      'unit', o.c -> 'unit', 'account', public.tfai_cost_account(p_company, d ->> 'use', NULL, false),
      'entry', coalesce(concat_ws(' ', d #>> '{posting,date}', d #>> '{posting,descr}'), ''), 'state', concat_ws(', ', d ->> 'ledger', d ->> 'payment'))
    FROM jsonb_array_elements(p_result -> 'documents') WITH ORDINALITY x (d, n)
    CROSS JOIN LATERAL (SELECT round((d ->> 'value')::bigint * (d ->> 'share')::numeric / 100)::bigint AS own) q
    LEFT JOIN LATERAL (SELECT public.tfai_cost_setting_on(p_company, 'OFFICE', coalesce(d ->> 'service_to', d ->> 'issue')::date) AS c WHERE d ->> 'use' = ANY (public.tfai_cost_uses('HOME'))) o ON true
   WHERE d ->> 'use' = ANY (p_uses) AND d ->> 'ledger' <> 'NOT_NEEDED' ORDER BY d ->> 'issue', n
$fn$;

CREATE FUNCTION public.tfai_cost_sheet(p_name text, p_columns text, p_rows jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$  -- p_columns: "Title:TYPE" or "Title:TYPE+" (with a sum), separated by |
  SELECT jsonb_build_object('name', p_name, 'rows', p_rows, 'columns', (SELECT jsonb_agg(jsonb_build_object('title', split_part(c, ':', 1), 'type', rtrim(split_part(c, ':', 2), '+')) || CASE WHEN c LIKE '%+' THEN '{"sum": true}'::jsonb ELSE '{}' END ORDER BY n)
                                                                         FROM regexp_split_to_table(p_columns, '\|') WITH ORDINALITY q (c, n)))
$fn$;

-- the allocation basis: every version of the home setting that touches the year
CREATE FUNCTION public.tfai_office_basis(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH v AS (SELECT s.effective_from, s.content AS c, s.reason, row_number() OVER (PARTITION BY s.effective_from ORDER BY s.id DESC) AS last,
                    s.effective_from >= per.start_date OR s.effective_from = (SELECT max(z.effective_from) FROM public.tfai_cost_setting z WHERE z.company_id = p_company AND z.kind = 'OFFICE' AND z.effective_from <= per.start_date) AS used
               FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'OFFICE' AND s.effective_from <= per.end_date)
  SELECT public.tfai_cost_sheet('Allocation basis', 'From:DATE|Line:TEXT|Area:DECIMAL|Unit:TEXT|Use:TEXT|Business %:DECIMAL', coalesce(jsonb_agg(q.row ORDER BY q.effective_from, q.a, q.n), '[]'::jsonb)) FROM (
    SELECT effective_from, 1 AS a, n, jsonb_build_array(effective_from, x ->> 'name', x -> 'size', c -> 'unit', x -> 'use', x -> 'percent') AS row FROM v, jsonb_array_elements(c -> 'areas') WITH ORDINALITY w (x, n) WHERE last = 1 AND used
    UNION ALL SELECT effective_from, 2, 0, jsonb_build_array(effective_from, 'Share by area', NULL, '', '', c -> 'area_share') FROM v WHERE last = 1 AND used AND c ? 'area_share'
    UNION ALL SELECT effective_from, 3, 0, jsonb_build_array(effective_from, 'Share you stated', NULL, '', '', c -> 'stated') FROM v WHERE last = 1 AND used AND c ? 'stated'
    UNION ALL SELECT effective_from, 4, 0, jsonb_build_array(effective_from, 'Share in use. ' || reason, NULL, '', '', c -> 'share') FROM v WHERE last = 1 AND used
    UNION ALL SELECT effective_from, 5, 0, jsonb_build_array(effective_from, 'Share for ' || public.tfai_cost_label(k.key), NULL, '', '', k.value) FROM v, jsonb_each(c -> 'kinds') k WHERE last = 1 AND used) q
$fn$;

CREATE FUNCTION public.tfai_report_costs(p_company uuid, per public.tfai_fiscal_period, p_kind text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_invoice_run := public.tfai_invoice_latest(p_company, 'EXPENSE', per.id);
  v_uses text[] := CASE p_kind WHEN 'RENT' THEN '{RENT}'::text[] WHEN 'UTILITY' THEN array_remove(public.tfai_cost_uses('HOME'), 'RENT') ELSE public.tfai_cost_uses('VEHICLE') END;
  v_rows jsonb;
  v_months jsonb := '[]'::jsonb;
  v_sheets jsonb;
  v_notes text[];
BEGIN
  IF r.id IS NULL THEN RETURN NULL; END IF;
  v_rows := (SELECT coalesce(jsonb_agg(x), '[]'::jsonb) FROM public.tfai_cost_rows(p_company, r.result, v_uses) x);
  IF p_kind = 'VEHICLE' THEN v_months := (SELECT coalesce(jsonb_agg(m), '[]'::jsonb) FROM public.tfai_vehicle_months(p_company, per.start_date, per.end_date) m); END IF;
  IF v_rows = '[]'::jsonb AND v_months = '[]'::jsonb THEN RETURN NULL; END IF;
  v_sheets := jsonb_build_array(
    public.tfai_cost_sheet('By month', 'Month:TEXT|Cost:TEXT|Documents:INT|Amount:MONEY+|GST/HST:MONEY+|Supported tax:MONEY+|Business:MONEY+|Personal:MONEY+',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(q.m, q.l, q.n, q.v, q.t, q.i, q.o, q.p) ORDER BY q.m, q.l), '[]'::jsonb) FROM (
        SELECT x ->> 'month' AS m, x ->> 'label' AS l, count(*) AS n, sum((x ->> 'value')::bigint) AS v, sum((x ->> 'tax_value')::bigint) AS t, sum((x ->> 'itc')::bigint) AS i, sum((x ->> 'own')::bigint) AS o, sum((x ->> 'private')::bigint) AS p
          FROM jsonb_array_elements(v_rows) x GROUP BY 1, 2) q)),
    public.tfai_cost_sheet('By cost', 'Cost:TEXT|Documents:INT|Amount:MONEY+|GST/HST:MONEY+|Supported tax:MONEY+|Business:MONEY+|Personal:MONEY+',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(q.l, q.n, q.v, q.t, q.i, q.o, q.p) ORDER BY q.l), '[]'::jsonb) FROM (
        SELECT x ->> 'label' AS l, count(*) AS n, sum((x ->> 'value')::bigint) AS v, sum((x ->> 'tax_value')::bigint) AS t, sum((x ->> 'itc')::bigint) AS i, sum((x ->> 'own')::bigint) AS o, sum((x ->> 'private')::bigint) AS p
          FROM jsonb_array_elements(v_rows) x GROUP BY 1) q)),
    public.tfai_cost_sheet('Documents', 'Month:TEXT|Cost:TEXT|Supplier:TEXT|Number:TEXT|Date:DATE|Service period:TEXT|Currency:TEXT|Original amount:DECIMAL|Amount in CAD:MONEY+|GST/HST:MONEY+|Tax status:TEXT|Source:TEXT',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'month', x -> 'label', x -> 'party', coalesce(x ->> 'number', ''), x -> 'issue', x -> 'service', x -> 'cur', public.tfai_minor_decimal((x ->> 'total')::bigint, x ->> 'cur'), x -> 'value', x -> 'tax_value', x -> 'tax_state', x -> 'source') ORDER BY n), '[]'::jsonb)
         FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (x, n))),
    public.tfai_cost_sheet('Allocation', 'Month:TEXT|Cost:TEXT|Supplier:TEXT|Basis:TEXT|Business area:DECIMAL|Total area:DECIMAL|Unit:TEXT|Business %:DECIMAL|Business:MONEY+|Personal:MONEY+|Ledger account:TEXT|Ledger entry:TEXT|Reference:TEXT|Status:TEXT',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'month', x -> 'label', x -> 'party', x -> 'base', x -> 'area_own', x -> 'area_all', coalesce(x ->> 'unit', ''), trim_scale((x ->> 'share')::numeric)::text, x -> 'own', x -> 'private', coalesce(x ->> 'account', ''), x -> 'entry',
                coalesce(x ->> 'token', ''), x -> 'state') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (x, n))));
  IF p_kind = 'VEHICLE' THEN
    v_sheets := v_sheets || jsonb_build_array(
      public.tfai_cost_sheet('Kilometres', 'Month:TEXT|Business trips:INT|Business km:DECIMAL|Personal km:DECIMAL|Open km:DECIMAL|Business km of the year before:DECIMAL|Cents up to 5,000 km:DECIMAL|Cents after:DECIMAL|Allowance:MONEY+|Status:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(m -> 'month', m -> 'trips', m -> 'km', m -> 'private_km', m -> 'open_km', m -> 'before', m -> 'first', m -> 'after', m -> 'amount', m -> 'state') ORDER BY m ->> 'month', m ->> 'from'), '[]'::jsonb) FROM jsonb_array_elements(v_months) m)),
      public.tfai_cost_sheet('Trips', 'Date:TEXT|From:TEXT|To:TEXT|Activity:TEXT|Purpose:TEXT|Distance in the report:TEXT|Unit:TEXT|Kilometres:DECIMAL|Class:TEXT|Vehicle:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(t.day, coalesce(t.place_from, ''), coalesce(t.place_to, ''), t.activity, t.purpose, coalesce(t.dist, ''), coalesce(t.unit, ''), trim_scale(t.km)::text, t.class, coalesce(t.vehicle, '')) ORDER BY t.day, t.report_id, t.key), '[]'::jsonb)
           FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t WHERE t.day BETWEEN per.start_date AND per.end_date)),
      public.tfai_cost_sheet('Mileage reports', 'File:TEXT|From:DATE|To:DATE|Trips:INT|Status:TEXT|Findings:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(s.original_filename, q.from_date, q.to_date, jsonb_array_length(q.trips), q.state, coalesce((SELECT string_agg(f ->> 'code', ', ') FROM jsonb_array_elements(q.findings) f), '')) ORDER BY q.from_date, q.id), '[]'::jsonb)
           FROM public.tfai_mileage_reports(p_company) q JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = q.source_id WHERE q.from_date IS NULL OR daterange(q.from_date, q.to_date, '[]') && daterange(per.start_date, per.end_date, '[]'))));
    v_notes := ARRAY['The rate and the step at 5,000 km follow the calendar year; the cost belongs to the fiscal year of each month.',
      'For the CPA: tolls and parking are paid beside the allowance for each kilometre, which was set without them. Please confirm that the allowance stays a reasonable one (Income Tax Act 6(1)(b)(x) and (xi)).',
      'For the CPA: free parking at the regular place of work can be a taxable benefit.'];
  ELSE
    v_sheets := v_sheets || jsonb_build_array(public.tfai_office_basis(p_company, per));
    v_notes := ARRAY['For the CPA: the company bears a part of the cost of a home that the owner rents. The arrangement between the owner and the company should be in writing; a part above the real business use is a benefit to the shareholder (Income Tax Act 15(1)).'];
  END IF;
  RETURN jsonb_build_object('title', CASE p_kind WHEN 'RENT' THEN 'Office rent' WHEN 'UTILITY' THEN 'Utilities' ELSE 'Vehicle, parking and tolls' END,
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Fiscal year ' || per.start_date || ' to ' || per.end_date || ', values in ' || (r.result ->> 'currency')),
    'notes', to_jsonb(v_notes), 'sheets', v_sheets,
    'trace', CASE p_kind WHEN 'VEHICLE' THEN '[{"figure": "Kilometres", "sources": "The mileage reports in Inbox folder 28", "rule": "Functional design R1b, FU-52: one mile is 1.609344 km; the original distance is kept"},
        {"figure": "Allowance", "sources": "Department of Finance Canada, automobile deduction limits of each year; Income Tax Regulation 7306", "rule": "Business kilometres of the calendar year up to 5,000 at the first rate, the rest at the second"}]'::jsonb ELSE '[]'::jsonb END
      || '[{"figure": "Amounts", "sources": "The confirmed readings of the bills in Inbox folder 28, and the lease in the settings", "rule": "Functional design R1b, FU-53: each bill once"},
          {"figure": "Business share", "sources": "The settings Office and vehicle, with the day they start", "rule": "Share of the days of the service period; your answer for one document wins"},
          {"figure": "Status", "sources": "The newest general ledger export and the statements", "rule": "Functional design R1b, FU-49"}]'::jsonb);
END
$fn$;
CREATE FUNCTION public.tfai_report_office_rent(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_report_costs(p_company, per, 'RENT') $fn$;
CREATE FUNCTION public.tfai_report_utilities(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_report_costs(p_company, per, 'UTILITY') $fn$;
CREATE FUNCTION public.tfai_report_vehicle(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_report_costs(p_company, per, 'VEHICLE') $fn$;

-- ---------------------------------------------------------------------------- 2. the places it hooks into

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$,
$a$    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices'),
    ('OFFICE_RENT', '21', 'Office rent', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_office_rent'),
    ('UTILITIES', '22', 'Utilities', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_utilities'),
    ('VEHICLE_COSTS', '23', 'Vehicle parking and tolls', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_vehicle')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('COST_SETTING_SET', 'EVENT', true, CASE d ->> 'kind' WHEN 'OFFICE' THEN 'Home office setting' WHEN 'VEHICLE' THEN 'Vehicle setting' ELSE 'Kilometre rate' END || ' confirmed, in force from ' || coalesce(d ->> 'from', '') || '.'),
      ('MILEAGE_READ', CASE d ->> 'state' WHEN 'READY' THEN 'EVENT' ELSE 'REMINDER' END, false, 'Mileage report ' || CASE d ->> 'state' WHEN 'READY' THEN 'read' ELSE 'not read completely, a question is in the list of problems' END || coalesce(': ' || (d ->> 'from') || ' to ' || (d ->> 'to'), '') || ', ' || coalesce(d ->> 'trips', '0') || ' trips.'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$  PERFORM public.tfai_timesheet_read(p_company, p_source, p_text);$a$,
$a$  PERFORM public.tfai_timesheet_read(p_company, p_source, p_text);
  PERFORM public.tfai_mileage_read(p_company, p_source, p_text);$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'invoice_settings_set', 'invoice_reconcile', 'invoice_list', 'invoice_answer', 'invoice_correct') THEN$a$,
$a$'invoice_settings_set', 'invoice_reconcile', 'invoice_list', 'invoice_answer', 'invoice_correct',
                                  'office_set', 'vehicle_set', 'vehicle_rate_set', 'mileage_record', 'cost_entry', 'cost_list') THEN$a$],
    ['public.tfai_invoice_code_text(text)',
$a$    ('NOT_REGISTERED', 'The reading cannot be used'),$a$,
$a$    ('OFFICE_SHARE_MISSING', 'No business share of the home for these days'), ('OFFICE_NOT_SET', 'Home or office costs, and no home office setting'), ('INCLUDED_IN_RENT', 'The rent already includes this'),
    ('IN_ALLOWANCE', 'The allowance for each kilometre already covers this'), ('NO_TRIP', 'No business trip on these days'), ('MILEAGE_MISSING', 'No mileage report for these months'), ('MILEAGE_NOT_READ', 'A mileage report is not read completely'),
    ('MILEAGE_CHECK', 'Look at the distances of this mileage report'), ('KM_BEFORE_UNKNOWN', 'Business kilometres of the year before the first report are unknown'), ('VEHICLE_RATE_MISSING', 'No kilometre rate for this year'),
    ('VEHICLE_NOT_SET', 'A mileage report, and no vehicle setting'), ('TRIPS_UNRESOLVED', 'Business or personal trips?'), ('TRIPS_NO_PURPOSE', 'Business trips without a purpose'), ('PARKING_TAX_UNKNOWN', 'Parking without a word about GST/HST'),
    ('COST_DOCUMENT_GAP', 'A bill seems to be missing'),
    ('NOT_REGISTERED', 'The reading cannot be used'),$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$  v_included boolean;
BEGIN$a$,
$a$  v_included boolean;
  u record;  -- what the bill is for, WP-17
BEGIN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    v_itc := 0;
    IF p_side$a$,
$a$    v_itc := 0;
    SELECT * INTO u FROM public.tfai_cost_check(p_company, CASE WHEN p_side = 'EXPENSE' THEN v_text END, v_ans #>> '{USE:,answer}', v ->> 'buyer', d.issue_date, public.tfai_iso_date(v ->> 'service_from'), public.tfai_iso_date(v ->> 'service_to'));
    f := f || (SELECT coalesce(jsonb_agg(x), '[]'::jsonb) FROM jsonb_array_elements(u.findings) x WHERE x ->> 'code' = 'NO_TRIP' OR NOT v_ans ? 'COST:');  -- the user's word on whose cost it is settles the others
    IF p_side$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$      v_kind := coalesce(v_ans #>> '{KIND:,answer}',$a$,
$a$      IF NOT v_ans ? 'COST:' AND u.share IS NOT NULL THEN v_share := u.share; v_cost := CASE v_share WHEN 100 THEN 'COMPANY' WHEN 0 THEN 'PERSONAL' ELSE 'MIXED' END; END IF;
      v_kind := coalesce(v_ans #>> '{KIND:,answer}',$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$IF v ? 'supplier_gst_hst_number' AND d.tax_minor IS NULL AND NOT v_included THEN$a$,
$a$IF v ? 'supplier_gst_hst_number' AND d.tax_minor IS NULL AND NOT v_included AND coalesce(u.use, '') NOT IN ('TOLL', 'RENT') THEN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$        IF NOT EXISTS (SELECT 1 FROM unnest(v_names) n$a$,
$a$        IF NOT u.known_buyer AND NOT EXISTS (SELECT 1 FROM unnest(v_names) n$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$x ->> 'code' = 'DUPLICATE' AND NOT x ? 'accepted') THEN$a$,
$a$x ->> 'code' IN ('DUPLICATE', 'INCLUDED_IN_RENT', 'IN_ALLOWANCE', 'OFFICE_SHARE_MISSING') AND NOT x ? 'accepted') THEN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$x ->> 'code' = 'DUPLICATE' AND NOT x ? 'accepted'), 'status'$a$,
$a$x ->> 'code' IN ('DUPLICATE', 'INCLUDED_IN_RENT', 'IN_ALLOWANCE') AND NOT x ? 'accepted'), 'status'$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$'token', v_ans #>> '{INSTRUCTION:,value,token}', 'findings', f);$a$,
$a$'token', v_ans #>> '{INSTRUCTION:,value,token}', 'findings', f, 'use', u.use,
      'service_from', public.tfai_iso_date(v ->> 'service_from'), 'service_to', public.tfai_iso_date(v ->> 'service_to'), 'share_basis', CASE WHEN u.share IS NOT NULL AND NOT v_ans ? 'COST:' THEN 'OFFICE' END,
      'owner_pays', u.owner_pays AND coalesce(d.payer, '') <> 'COMPANY' AND coalesce(d.payer_marking, '') <> 'COMPANY');$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_lines FROM$a$,
$a$  IF p_side = 'EXPENSE' THEN v_all := v_all || (SELECT coalesce(jsonb_agg(x), '[]'::jsonb) FROM public.tfai_cost_documents(p_company, v_all, v_since, per.end_date + 90) x); END IF;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_lines FROM$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$    p := pm -> (d ->> 'id');
    v_value :=$a$,
$a$    p := pm -> (d ->> 'id');
    IF (d ->> 'owner_pays')::boolean AND NOT coalesce((p ->> 'sure')::boolean, false) THEN  -- the owner pays bills of this use, and no line of the company settled it
      d := d || '{"owner_paid": true}';
      pm := pm - (d ->> 'id');
      p := NULL;
    END IF;
    v_value :=$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$      'together', CASE WHEN$a$,
$a$      'entry', (SELECT c.entry_date FROM public.tfai_ledger_change_request c WHERE c.company_id = p_company AND c.id = v_req AND v_state <> 'CANCELLED'),
      'together', CASE WHEN d ->> 'token' IS NOT NULL THEN d -> 'token' WHEN$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$'gross_all', jsonb_build_array(sum((z ->> 'value')::bigint)),$a$,
$a$'gross_all', jsonb_build_array(sum((z ->> 'value')::bigint), sum(round((z ->> 'value')::bigint * (z ->> 'share')::numeric / 100))),$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$sum((z ->> 'value')::bigint - coalesce((z ->> 'itc')::bigint, 0))),$a$,
$a$sum((z ->> 'value')::bigint - coalesce((z ->> 'itc')::bigint, 0)),
                      sum(round((z ->> 'value')::bigint * (z ->> 'share')::numeric / 100) - coalesce((z ->> 'itc')::bigint, 0))),$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$  -- a problem the user accepted leaves the list$a$,
$a$  IF p_side = 'EXPENSE' THEN pr := pr || public.tfai_cost_problems(p_company, per, v_out); END IF;
  -- a problem the user accepted leaves the list$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$'together', 'gross_all', 'net_all', 'taxes_all'] ORDER BY n)$a$,
$a$'together', 'gross_all', 'net_all', 'taxes_all', 'members', 'entry', 'owner_pays'] ORDER BY n)$a$],
    ['public.tfai_invoice_match_ledger(jsonb, jsonb, jsonb)',
$a$ON u.gross = d.gross_all[1] AND$a$,
$a$ON d.token IS NULL AND u.gross = d.gross_all[1] AND$a$],
    ['public.tfai_invoice_match_ledger(jsonb, jsonb, jsonb)',
$a$CASE WHEN c.pass = 7 THEN d.members ELSE$a$,
$a$CASE WHEN c.pass = 7 OR (c.pass = 2 AND d.members IS NOT NULL) THEN d.members ELSE$a$],
    ['public.tfai_invoice_ledger_state(text, jsonb, jsonb, jsonb, boolean, date, date)',
$a$IF l ->> 'how' = 'TOGETHER' THEN$a$,
$a$IF l ->> 'how' = 'TOGETHER' OR (l ->> 'how' = 'REFERENCE' AND jsonb_array_length(d -> 'members') > 1) THEN$a$],
    ['public.tfai_invoice_ledger_state(text, jsonb, jsonb, jsonb, boolean, date, date)',
$a$AND NOT d -> 'paid_on' ? (u ->> 'date') THEN$a$,
$a$AND NOT d -> 'paid_on' ? (u ->> 'date') AND u ->> 'date' IS DISTINCT FROM d ->> 'entry' THEN$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$      WHEN 'STATUS' THEN v_ans IN$a$,
$a$      WHEN 'USE' THEN v_side = 'EXPENSE' AND v_ans = ANY (array_remove(public.tfai_cost_uses('HOME') || public.tfai_cost_uses('VEHICLE') || 'NONE'::text, 'ALLOWANCE')) WHEN 'TRIP' THEN v_ans IN ('BUSINESS', 'PERSONAL') AND v_side = 'EXPENSE'
      WHEN 'STATUS' THEN v_ans IN$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS') THEN$a$,
$a$q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS', 'USE') THEN$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$      WHEN q = 'NO_INVOICE' THEN EXISTS$a$,
$a$      WHEN q = 'TRIP' THEN EXISTS (SELECT 1 FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t WHERE t.subject = v_sub)
      WHEN q = 'NO_INVOICE' THEN EXISTS$a$],
    ['public.tfai_invoice_correct_do(uuid, bigint, jsonb)',
$a$      v_main := public.tfai_invoice_account(p_company, CASE WHEN$a$,
$a$      IF v_main IS NULL AND d ->> 'use' IS NOT NULL THEN v_main := public.tfai_cost_account(p_company, d ->> 'use', NULL, false); END IF;
      v_main := public.tfai_invoice_account(p_company, CASE WHEN$a$],
    ['public.tfai_invoice_correct_do(uuid, bigint, jsonb)',
$a$  v_reason := left('Invoice ' ||$a$,
$a$  v_reason := left(CASE d ->> 'kind' WHEN 'RENT' THEN 'Rent ' WHEN 'ALLOWANCE' THEN 'Allowance ' ELSE 'Invoice ' END ||$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$    v_out := v_out || jsonb_build_array(public.tfai_invoice_run_json(r, false)$a$,
$a$    IF s = 'EXPENSE' THEN  -- the workpapers of home and vehicle rest on the same result (WP-17)
      FOR v_kind, v_spec IN SELECT k.n, public.tfai_report_costs(p_company, per, k.r) FROM (VALUES ('OFFICE_RENT', 'RENT'), ('UTILITIES', 'UTILITY'), ('VEHICLE_COSTS', 'VEHICLE')) k (n, r) LOOP
        IF v_spec IS NOT NULL THEN PERFORM public.tfai_output_order(p_company, p_user, v_kind, r.fiscal_year, '', v_spec); END IF;
      END LOOP;
    END IF;
    v_out := v_out || jsonb_build_array(public.tfai_invoice_run_json(r, false)$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$  s text;
  v_out$a$,
$a$  s text;
  v_kind text;
  v_out$a$]];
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

-- ---------------------------------------------------------------------------- 3. tools
CREATE FUNCTION public.tfai_tool_office_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('office_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_office_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_vehicle_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('vehicle_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_vehicle_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_vehicle_rate_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('vehicle_rate_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_vehicle_rate_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_mileage_record(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('mileage_record', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_mileage_record_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_cost_entry(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('cost_entry', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_cost_entry_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_cost_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_cost_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

REVOKE ALL ON FUNCTION
  public.tfai_cost_use(text), public.tfai_cost_uses(text), public.tfai_cost_setting_on(uuid, text, date), public.tfai_office_share(uuid, text, date, date),
  public.tfai_cost_names(jsonb), public.tfai_cost_accounts(uuid, jsonb, text), public.tfai_cost_percent(text, text), public.tfai_cost_start(jsonb),
  public.tfai_cost_setting_put(uuid, bigint, text, date, jsonb, text), public.tfai_office_set_do(uuid, bigint, jsonb), public.tfai_vehicle_set_do(uuid, bigint, jsonb),
  public.tfai_vehicle_rates(), public.tfai_vehicle_rate(uuid, int), public.tfai_vehicle_rate_set_do(uuid, bigint, jsonb), public.tfai_trip_date(text, text),
  public.tfai_trip_column(text), public.tfai_mileage_parse(text, jsonb, date), public.tfai_mileage_store(uuid, uuid, jsonb, bigint, text),
  public.tfai_mileage_read(uuid, uuid, text), public.tfai_mileage_record_do(uuid, bigint, jsonb), public.tfai_mileage_reports(uuid),
  public.tfai_mileage_trips(uuid, date, date), public.tfai_vehicle_months(uuid, date, date), public.tfai_cost_documents(uuid, jsonb, date, date),
  public.tfai_cost_check(uuid, text, text, text, date, date, date), public.tfai_cost_problems(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_cost_account(uuid, text, text, boolean), public.tfai_cost_waiting(jsonb), public.tfai_cost_entry_do(uuid, bigint, jsonb),
  public.tfai_cost_list_do(uuid, bigint, jsonb), public.tfai_decision_subject_cost(uuid, jsonb), public.tfai_cost_label(text),
  public.tfai_cost_rows(uuid, jsonb, text[]), public.tfai_cost_sheet(text, text, jsonb), public.tfai_office_basis(uuid, public.tfai_fiscal_period),
  public.tfai_report_costs(uuid, public.tfai_fiscal_period, text), public.tfai_report_office_rent(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_utilities(uuid, int, public.tfai_fiscal_period), public.tfai_report_vehicle(uuid, int, public.tfai_fiscal_period),
  public.tfai_tool_office_set(jsonb), public.tfai_tool_vehicle_set(jsonb), public.tfai_tool_vehicle_rate_set(jsonb), public.tfai_tool_mileage_record(jsonb),
  public.tfai_tool_cost_entry(jsonb), public.tfai_tool_cost_list(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_office_set_do(uuid, bigint, jsonb), public.tfai_vehicle_set_do(uuid, bigint, jsonb), public.tfai_vehicle_rate_set_do(uuid, bigint, jsonb),
  public.tfai_mileage_record_do(uuid, bigint, jsonb), public.tfai_cost_entry_do(uuid, bigint, jsonb), public.tfai_cost_list_do(uuid, bigint, jsonb),
  public.tfai_tool_office_set(jsonb), public.tfai_tool_vehicle_set(jsonb), public.tfai_tool_vehicle_rate_set(jsonb), public.tfai_tool_mileage_record(jsonb),
  public.tfai_tool_cost_entry(jsonb), public.tfai_tool_cost_list(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('office_set', 'tfai_tool_office_set', 'DENY_OFFICE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{effective_from,unit,areas,stated_percent,kinds,payer,rent,names,accounts,reason}',
   'Set the business part of the rented home from a day on. areas: a list of {name, size, use, percent} in one unit SQFT or SQM, use BUSINESS, PERSONAL or SHARED (percent = its business part); stated_percent when the user states another share; kinds: another share for one cost, such as INTERNET. payer COMPANY or OWNER of the home bills; rent {amount, day, landlord, payer, includes, source_id}; names on the bills; accounts: cost to ledger account. Over MCP the user confirms it in the web app.'),
  ('vehicle_set', 'tfai_tool_vehicle_set', 'DENY_VEHICLE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{effective_from,owner,description,payer,ontario_90,opening_km,names,accounts,reason}',
   'Set whose vehicle is used from a day on: owner OWNER (an allowance for each business kilometre; tolls and parking beside it), COMPANY or NONE; payer COMPANY or OWNER of tolls and parking; ontario_90 true when at least 90% of the business driving is in Ontario; opening_km {year: business km of that year before the first mileage report}; names on the bills; accounts: ALLOWANCE, TOLL, PARKING to ledger account. Over MCP the user confirms it in the web app.'),
  ('vehicle_rate_set', 'tfai_tool_vehicle_rate_set', 'DENY_VEHICLE_RATE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{year,first_cents,after_cents,source_url,read_on,reason}',
   'Record the kilometre allowance limits of a calendar year that this system does not hold yet, in cents: up to 5,000 km, and after. Read them on the page of the Government of Canada and give its address and the day. Over MCP the user confirms it in the web app.'),
  ('mileage_record', 'tfai_tool_mileage_record', 'DENY_MILEAGE_RECORD', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{source_id,from_date,to_date,unit,date_format,columns,rows,reason}',
   'Complete a mileage report the system could not read alone, or record one that is a PDF. For a CSV give only what is open: unit KM or MI, date_format MDY or DMY, from_date and to_date (the days it covers), columns {date, distance, from, to, act, purpose: column title}. For a PDF give the days, the unit and rows: {date, distance, from, to, activity, purpose, vehicle} exactly as printed; no row means no trip in these days. Over MCP the user confirms it in the web app. A readable CSV in folder 28 is read by the system itself.'),
  ('cost_entry', 'tfai_tool_cost_entry', 'DENY_COST_ENTRY', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,months,accounts,tax_account,other_account}',
   'Draft one ledger entry for each month for the home, vehicle, toll and parking costs that the owner paid and the ledger does not hold: balanced lines and a reference for the memo. A cost with an open question is held back. The user enters it in the ledger; the next ledger export with that reference closes it. months: a list of YYYY-MM, all when left out. Over MCP the user confirms it in the web app.'),
  ('cost_list', 'tfai_tool_cost_list', 'DENY_COST_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,trips}',
   'Home office, vehicle, tolls and parking of a fiscal year: the settings with their start, the kilometre rates with their source, the mileage reports, each month with kilometres and allowance, the documents, what waits for a ledger entry. trips true adds every trip with its class. The open questions are in the one list of invoice_list.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
  SELECT x, 'tfai_decision_subject_cost', 'WP-17' FROM unnest('{office_set,vehicle_set,vehicle_rate_set,mileage_record,cost_entry}'::text[]) x;
UPDATE public.tfai_tool SET description = description || ' USE for a bill: RENT, ELECTRICITY, GAS, WATER, INTERNET, HOME_INSURANCE, OTHER_UTILITY, TOLL, PARKING, VEHICLE_COST or NONE (an ordinary cost). TRIP for a TRIPS subject: BUSINESS (the reason is the purpose of the trips) or PERSONAL.' WHERE name = 'invoice_answer';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 53;
UPDATE public.tfai_instance SET schema_head = 53;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
