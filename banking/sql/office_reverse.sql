-- Reverse of office_base.sql, office_mileage.sql, office_run.sql and office_out.sql: the functions as they were at schema head 51.
-- A setting, a mileage report and an answer of the user are records of the company: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_cost_setting) OR EXISTS (SELECT 1 FROM public.tfai_mileage_report)
     OR EXISTS (SELECT 1 FROM public.tfai_invoice_answer WHERE question IN ('USE', 'TRIP') OR subject LIKE 'COST:%' OR subject LIKE 'TRIPS:%')
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'WP-17') THEN
    RAISE EXCEPTION 'E-COST-HISTORY: home or vehicle settings, mileage reports, answers or decisions of the user exist; the WP-17 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'WP-17';
DELETE FROM public.tfai_tool WHERE name = ANY ('{office_set,vehicle_set,vehicle_rate_set,mileage_record,cost_entry,cost_list}'::text[]);
UPDATE public.tfai_tool SET description = replace(description, ' USE for a bill: RENT, ELECTRICITY, GAS, WATER, INTERNET, HOME_INSURANCE, OTHER_UTILITY, TOLL, PARKING, VEHICLE_COST or NONE (an ordinary cost). TRIP for a TRIPS subject: BUSINESS (the reason is the purpose of the trips) or PERSONAL.', '') WHERE name = 'invoice_answer';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices'),
    ('OFFICE_RENT', '21', 'Office rent', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_office_rent'),
    ('UTILITIES', '22', 'Utilities', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_utilities'),
    ('VEHICLE_COSTS', '23', 'Vehicle parking and tolls', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_vehicle')$a$,
$a$    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('COST_SETTING_SET', 'EVENT', true, CASE d ->> 'kind' WHEN 'OFFICE' THEN 'Home office setting' WHEN 'VEHICLE' THEN 'Vehicle setting' ELSE 'Kilometre rate' END || ' confirmed, in force from ' || coalesce(d ->> 'from', '') || '.'),
      ('MILEAGE_READ', CASE d ->> 'state' WHEN 'READY' THEN 'EVENT' ELSE 'REMINDER' END, false, 'Mileage report ' || CASE d ->> 'state' WHEN 'READY' THEN 'read' ELSE 'not read completely, a question is in the list of problems' END || coalesce(': ' || (d ->> 'from') || ' to ' || (d ->> 'to'), '') || ', ' || coalesce(d ->> 'trips', '0') || ' trips.'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_format_text_store(uuid, uuid, text, text)',
$a$  PERFORM public.tfai_timesheet_read(p_company, p_source, p_text);
  PERFORM public.tfai_mileage_read(p_company, p_source, p_text);$a$,
$a$  PERFORM public.tfai_timesheet_read(p_company, p_source, p_text);$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'invoice_settings_set', 'invoice_reconcile', 'invoice_list', 'invoice_answer', 'invoice_correct',
                                  'office_set', 'vehicle_set', 'vehicle_rate_set', 'mileage_record', 'cost_entry', 'cost_list') THEN$a$,
$a$'invoice_settings_set', 'invoice_reconcile', 'invoice_list', 'invoice_answer', 'invoice_correct') THEN$a$],
    ['public.tfai_invoice_code_text(text)',
$a$    ('OFFICE_SHARE_MISSING', 'No business share of the home for these days'), ('OFFICE_NOT_SET', 'Home or office costs, and no home office setting'), ('INCLUDED_IN_RENT', 'The rent already includes this'),
    ('IN_ALLOWANCE', 'The allowance for each kilometre already covers this'), ('NO_TRIP', 'No business trip on these days'), ('MILEAGE_MISSING', 'No mileage report for these months'), ('MILEAGE_NOT_READ', 'A mileage report is not read completely'),
    ('MILEAGE_CHECK', 'Look at the distances of this mileage report'), ('KM_BEFORE_UNKNOWN', 'Business kilometres of the year before the first report are unknown'), ('VEHICLE_RATE_MISSING', 'No kilometre rate for this year'),
    ('VEHICLE_NOT_SET', 'A mileage report, and no vehicle setting'), ('TRIPS_UNRESOLVED', 'Business or personal trips?'), ('TRIPS_NO_PURPOSE', 'Business trips without a purpose'), ('PARKING_TAX_UNKNOWN', 'Parking without a word about GST/HST'),
    ('COST_DOCUMENT_GAP', 'A bill seems to be missing'),
    ('NOT_REGISTERED', 'The reading cannot be used'),$a$,
$a$    ('NOT_REGISTERED', 'The reading cannot be used'),$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$  v_included boolean;
  u record;  -- what the bill is for, WP-17
BEGIN$a$,
$a$  v_included boolean;
BEGIN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$    v_itc := 0;
    SELECT * INTO u FROM public.tfai_cost_check(p_company, CASE WHEN p_side = 'EXPENSE' THEN v_text END, v_ans #>> '{USE:,answer}', v ->> 'buyer', d.issue_date, public.tfai_iso_date(v ->> 'service_from'), public.tfai_iso_date(v ->> 'service_to'));
    f := f || (SELECT coalesce(jsonb_agg(x), '[]'::jsonb) FROM jsonb_array_elements(u.findings) x WHERE x ->> 'code' = 'NO_TRIP' OR NOT v_ans ? 'COST:');  -- the user's word on whose cost it is settles the others
    IF p_side$a$,
$a$    v_itc := 0;
    IF p_side$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$      IF NOT v_ans ? 'COST:' AND u.share IS NOT NULL THEN v_share := u.share; v_cost := CASE v_share WHEN 100 THEN 'COMPANY' WHEN 0 THEN 'PERSONAL' ELSE 'MIXED' END; END IF;
      v_kind := coalesce(v_ans #>> '{KIND:,answer}',$a$,
$a$      v_kind := coalesce(v_ans #>> '{KIND:,answer}',$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$IF v ? 'supplier_gst_hst_number' AND d.tax_minor IS NULL AND NOT v_included AND coalesce(u.use, '') NOT IN ('TOLL', 'RENT') THEN$a$,
$a$IF v ? 'supplier_gst_hst_number' AND d.tax_minor IS NULL AND NOT v_included THEN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$        IF NOT u.known_buyer AND NOT EXISTS (SELECT 1 FROM unnest(v_names) n$a$,
$a$        IF NOT EXISTS (SELECT 1 FROM unnest(v_names) n$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$x ->> 'code' IN ('DUPLICATE', 'INCLUDED_IN_RENT', 'IN_ALLOWANCE', 'OFFICE_SHARE_MISSING') AND NOT x ? 'accepted') THEN$a$,
$a$x ->> 'code' = 'DUPLICATE' AND NOT x ? 'accepted') THEN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$x ->> 'code' IN ('DUPLICATE', 'INCLUDED_IN_RENT', 'IN_ALLOWANCE') AND NOT x ? 'accepted'), 'status'$a$,
$a$x ->> 'code' = 'DUPLICATE' AND NOT x ? 'accepted'), 'status'$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$'token', v_ans #>> '{INSTRUCTION:,value,token}', 'findings', f, 'use', u.use,
      'service_from', public.tfai_iso_date(v ->> 'service_from'), 'service_to', public.tfai_iso_date(v ->> 'service_to'), 'share_basis', CASE WHEN u.share IS NOT NULL AND NOT v_ans ? 'COST:' THEN 'OFFICE' END,
      'owner_pays', u.owner_pays AND coalesce(d.payer, '') <> 'COMPANY' AND coalesce(d.payer_marking, '') <> 'COMPANY');$a$,
$a$'token', v_ans #>> '{INSTRUCTION:,value,token}', 'findings', f);$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$  IF p_side = 'EXPENSE' THEN v_all := v_all || (SELECT coalesce(jsonb_agg(x), '[]'::jsonb) FROM public.tfai_cost_documents(p_company, v_all, v_since, per.end_date + 90) x); END IF;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_lines FROM$a$,
$a$  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_lines FROM$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$    p := pm -> (d ->> 'id');
    IF (d ->> 'owner_pays')::boolean AND NOT coalesce((p ->> 'sure')::boolean, false) THEN  -- the owner pays bills of this use, and no line of the company settled it
      d := d || '{"owner_paid": true}';
      pm := pm - (d ->> 'id');
      p := NULL;
    END IF;
    v_value :=$a$,
$a$    p := pm -> (d ->> 'id');
    v_value :=$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$      'entry', (SELECT c.entry_date FROM public.tfai_ledger_change_request c WHERE c.company_id = p_company AND c.id = v_req AND v_state <> 'CANCELLED'),
      'together', CASE WHEN d ->> 'token' IS NOT NULL THEN d -> 'token' WHEN$a$,
$a$      'together', CASE WHEN$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$'gross_all', jsonb_build_array(sum((z ->> 'value')::bigint), sum(round((z ->> 'value')::bigint * (z ->> 'share')::numeric / 100))),$a$,
$a$'gross_all', jsonb_build_array(sum((z ->> 'value')::bigint)),$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$sum((z ->> 'value')::bigint - coalesce((z ->> 'itc')::bigint, 0)),
                      sum(round((z ->> 'value')::bigint * (z ->> 'share')::numeric / 100) - coalesce((z ->> 'itc')::bigint, 0))),$a$,
$a$sum((z ->> 'value')::bigint - coalesce((z ->> 'itc')::bigint, 0))),$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$  IF p_side = 'EXPENSE' THEN pr := pr || public.tfai_cost_problems(p_company, per, v_out); END IF;
  -- a problem the user accepted leaves the list$a$,
$a$  -- a problem the user accepted leaves the list$a$],
    ['public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb)',
$a$'together', 'gross_all', 'net_all', 'taxes_all', 'members', 'entry', 'owner_pays'] ORDER BY n)$a$,
$a$'together', 'gross_all', 'net_all', 'taxes_all'] ORDER BY n)$a$],
    ['public.tfai_invoice_match_ledger(jsonb, jsonb, jsonb)',
$a$ON d.token IS NULL AND u.gross = d.gross_all[1] AND$a$,
$a$ON u.gross = d.gross_all[1] AND$a$],
    ['public.tfai_invoice_match_ledger(jsonb, jsonb, jsonb)',
$a$CASE WHEN c.pass = 7 OR (c.pass = 2 AND d.members IS NOT NULL) THEN d.members ELSE$a$,
$a$CASE WHEN c.pass = 7 THEN d.members ELSE$a$],
    ['public.tfai_invoice_ledger_state(text, jsonb, jsonb, jsonb, boolean, date, date)',
$a$IF l ->> 'how' = 'TOGETHER' OR (l ->> 'how' = 'REFERENCE' AND jsonb_array_length(d -> 'members') > 1) THEN$a$,
$a$IF l ->> 'how' = 'TOGETHER' THEN$a$],
    ['public.tfai_invoice_ledger_state(text, jsonb, jsonb, jsonb, boolean, date, date)',
$a$AND NOT d -> 'paid_on' ? (u ->> 'date') AND u ->> 'date' IS DISTINCT FROM d ->> 'entry' THEN$a$,
$a$AND NOT d -> 'paid_on' ? (u ->> 'date') THEN$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$      WHEN 'USE' THEN v_side = 'EXPENSE' AND v_ans = ANY (array_remove(public.tfai_cost_uses('HOME') || public.tfai_cost_uses('VEHICLE') || 'NONE'::text, 'ALLOWANCE')) WHEN 'TRIP' THEN v_ans IN ('BUSINESS', 'PERSONAL') AND v_side = 'EXPENSE'
      WHEN 'STATUS' THEN v_ans IN$a$,
$a$      WHEN 'STATUS' THEN v_ans IN$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS', 'USE') THEN$a$,
$a$q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS') THEN$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$      WHEN q = 'TRIP' THEN EXISTS (SELECT 1 FROM public.tfai_mileage_trips(p_company, per.start_date, per.end_date) t WHERE t.subject = v_sub)
      WHEN q = 'NO_INVOICE' THEN EXISTS$a$,
$a$      WHEN q = 'NO_INVOICE' THEN EXISTS$a$],
    ['public.tfai_invoice_correct_do(uuid, bigint, jsonb)',
$a$      IF v_main IS NULL AND d ->> 'use' IS NOT NULL THEN v_main := public.tfai_cost_account(p_company, d ->> 'use', NULL, false); END IF;
      v_main := public.tfai_invoice_account(p_company, CASE WHEN$a$,
$a$      v_main := public.tfai_invoice_account(p_company, CASE WHEN$a$],
    ['public.tfai_invoice_correct_do(uuid, bigint, jsonb)',
$a$  v_reason := left(CASE d ->> 'kind' WHEN 'RENT' THEN 'Rent ' WHEN 'ALLOWANCE' THEN 'Allowance ' ELSE 'Invoice ' END ||$a$,
$a$  v_reason := left('Invoice ' ||$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$    IF s = 'EXPENSE' THEN  -- the workpapers of home and vehicle rest on the same result (WP-17)
      FOR v_kind, v_spec IN SELECT k.n, public.tfai_report_costs(p_company, per, k.r) FROM (VALUES ('OFFICE_RENT', 'RENT'), ('UTILITIES', 'UTILITY'), ('VEHICLE_COSTS', 'VEHICLE')) k (n, r) LOOP
        IF v_spec IS NOT NULL THEN PERFORM public.tfai_output_order(p_company, p_user, v_kind, r.fiscal_year, '', v_spec); END IF;
      END LOOP;
    END IF;
    v_out := v_out || jsonb_build_array(public.tfai_invoice_run_json(r, false)$a$,
$a$    v_out := v_out || jsonb_build_array(public.tfai_invoice_run_json(r, false)$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$  s text;
  v_kind text;
  v_out$a$,
$a$  s text;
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

DROP FUNCTION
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
  public.tfai_tool_cost_entry(jsonb), public.tfai_tool_cost_list(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_cost_setting,tfai_mileage_report}'::text[]);
DROP TABLE public.tfai_mileage_report, public.tfai_cost_setting;
ALTER TABLE public.tfai_invoice_answer DROP CONSTRAINT tfai_invoice_answer_subject_check, DROP CONSTRAINT tfai_invoice_answer_question_check;
ALTER TABLE public.tfai_invoice_answer
  ADD CONSTRAINT tfai_invoice_answer_subject_check CHECK (subject ~ '^(DOC|POSTING|NUMBER|SUPPLIER|AGEING):.{1,120}$'),
  ADD CONSTRAINT tfai_invoice_answer_question_check CHECK (question IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'REGISTRY', 'NO_INVOICE', 'STATUS', 'FINDING', 'INSTRUCTION'));

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 51;
UPDATE public.tfai_instance SET schema_head = 51;
