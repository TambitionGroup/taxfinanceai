-- WP-18 (FU-59): the draft of a GST/HST return with its working paper, the continuity of the account with the CRA, and the tools.
-- ---------------------------------------------------------------------------- 1. the working papers (FU-59, TAX-006, TAX-008, TAX-009)
CREATE FUNCTION public.tfai_gst_code_text(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p WHEN 'GST_OVERDUE' THEN 'The return is overdue' WHEN 'GST_DUE' THEN 'A return waits to be prepared and filed' WHEN 'GST_PAYMENT_OPEN' THEN 'Net tax not paid after the due date' WHEN 'GST_REFUND_WAITING' THEN 'A refund is not found on the bank statements'
    WHEN 'GST_CHANGED_AFTER_FILING' THEN 'Documents changed after the return was filed' WHEN 'GST_ASSESSED_DIFFERS' THEN 'The assessment differs from the return' WHEN 'GST_BANK_LINES' THEN 'Bank lines with the CRA that are not recorded'
    WHEN 'GST_BALANCE_DIFFERS' THEN 'The CRA states another balance' WHEN 'GST_METHOD_NO_LETTER' THEN 'Quick Method without the letter of the CRA' WHEN 'GST_QUICK_LIMIT' THEN 'Sales above the limit of the Quick Method'
    WHEN 'SALE_ADDED' THEN 'Sale not in the filed return' WHEN 'SALE_GONE' THEN 'Sale no longer in the documents' WHEN 'SALE_CHANGED' THEN 'Sale with other amounts' WHEN 'CREDIT_GONE' THEN 'Credit no longer supported' WHEN 'CREDIT_CHANGED' THEN 'Credit with another amount'
    WHEN 'WRITTEN_OFF' THEN 'Written off: ask the CPA about bad debt relief on line 107' ELSE public.tfai_invoice_code_text(p) END
$fn$;

CREATE FUNCTION public.tfai_gst_line_text(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p WHEN '101' THEN 'Sales and other revenue' WHEN '103' THEN 'GST/HST collected or collectible' WHEN '104' THEN 'Adjustments to be added to net tax' WHEN '105' THEN 'Total GST/HST and adjustments (103 + 104)'
    WHEN '106' THEN 'Input tax credits' WHEN '107' THEN 'Adjustments to be deducted from net tax' WHEN '108' THEN 'Total credits and adjustments (106 + 107)' WHEN '109' THEN 'Net tax (105 - 108)' WHEN '110' THEN 'Instalments of the period'
    WHEN '114' THEN 'Refund claimed' WHEN '115' THEN 'Amount owing' END
$fn$;

CREATE FUNCTION public.tfai_gst_return_spec(p_company uuid, r public.tfai_gst_return, p_due date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := r.result;
  c jsonb := r.result -> 'checks';
  q boolean := r.method = 'QUICK';
  g record := public.tfai_gst_registration(p_company);
  e public.tfai_gst_event;
  v_notes text[];
  v_sheets jsonb;
BEGIN
  SELECT * INTO e FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = r.to_date;
  v_notes := ARRAY['DRAFT - prepared for CPA review - not filed. You or the CPA file the return with the CRA; this system never files and never pays.',
    CASE WHEN q THEN 'Quick Method: line 101 holds the sales with GST/HST in whole dollars, without sales that carry no tax; line 103 is the remittance rate times those sales.' ELSE 'Regular method: line 101 holds the sales without GST/HST in whole dollars.' END,
    'A tax credit is counted only for a document that shows what the CRA asks for its amount. Documents that do not are on the sheet Held back, with the tax at stake.'];
  IF q THEN v_notes := v_notes || ('For the CPA: under the Quick Method the company keeps a part of the tax it collected (this period about ' || public.tfai_minor_decimal(greatest((c #>> '{compare,REGULAR}')::bigint - (c #>> '{compare,QUICK}')::bigint, 0), 'CAD') || ' against the regular method); it is income of the company.'); END IF;
  IF (c ->> 'unconfirmed')::int > 0 THEN v_notes := v_notes || ((c ->> 'unconfirmed') || ' document(s) of the fiscal year are not confirmed yet and are not in these figures.'); END IF;
  IF c #>> '{tie,state}' = 'NOT_CHECKED' THEN v_notes := v_notes || 'The general ledger export does not reach the end of this period, so the totals are not compared with the ledger yet.'::text; END IF;
  IF e.id IS NOT NULL THEN v_notes := v_notes || ('A return for this period was filed on ' || e.day || '. This draft shows what the documents say now; ask the CRA for the change, this system changes nothing that was filed.'); END IF;
  v_sheets := jsonb_build_array(
    public.tfai_cost_sheet('Figures of the return', 'Line:TEXT|What it is:TEXT|Amount:MONEY',
      (SELECT jsonb_agg(jsonb_build_array(k, public.tfai_gst_line_text(k), v -> 'lines' -> k) ORDER BY k) FROM unnest('{101,103,104,105,106,107,108,109,110,114,115}'::text[]) k)),
    public.tfai_cost_sheet('Sales', 'Date:DATE|Customer:TEXT|Number:TEXT|Total in CAD:MONEY+|GST/HST:MONEY+|Rate %:DECIMAL|Ledger:TEXT|Record:TEXT',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'issue', x -> 'party', coalesce(x ->> 'number', ''), x -> 'value', coalesce(x -> 'tax', '0'), trim_scale((x ->> 'rate')::numeric)::text, x -> 'ledger', coalesce(x ->> 'id', '')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v -> 'sales') WITH ORDINALITY z (x, n))),
    public.tfai_cost_sheet('Credits by supplier', 'Supplier:TEXT|Documents:INT|Credit:MONEY+',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(z.p, z.n, z.i) ORDER BY z.p), '[]'::jsonb) FROM (SELECT x ->> 'party' AS p, count(*) AS n, sum((x ->> 'itc')::bigint) AS i FROM jsonb_array_elements(v -> 'credits') x GROUP BY 1) z)),
    public.tfai_cost_sheet('Credits', 'Date:DATE|Supplier:TEXT|Number:TEXT|Total in CAD:MONEY+|GST/HST:MONEY+|Business %:DECIMAL|Credit:MONEY+|Kind:TEXT|Period of the document:DATE|File:TEXT|Ledger:TEXT|Record:TEXT',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'issue', x -> 'party', coalesce(x ->> 'number', ''), x -> 'value', x -> 'tax', trim_scale((x ->> 'share')::numeric)::text, x -> 'itc', CASE x ->> 'kind' WHEN 'ASSET' THEN 'Capital asset' WHEN 'MEALS' THEN 'Meals, half' ELSE 'Expense' END,
                x -> 'period', coalesce((SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(x ->> 'source_id')), ''), x -> 'ledger', coalesce(x ->> 'id', '')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v -> 'credits') WITH ORDINALITY z (x, n))),
    public.tfai_cost_sheet('Held back', 'Side:TEXT|Date:DATE|Party:TEXT|Number:TEXT|GST/HST at stake:MONEY+|Why:TEXT|Record:TEXT',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(CASE x ->> 'side' WHEN 'INCOME' THEN 'Sale' ELSE 'Purchase' END, x -> 'issue', x -> 'party', coalesce(x ->> 'number', ''), x -> 'stake',
                (SELECT string_agg(public.tfai_gst_code_text(y), '; ') FROM jsonb_array_elements_text(x -> 'codes') y), coalesce(x ->> 'id', '')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(c -> 'held') WITH ORDINALITY z (x, n))),
    public.tfai_cost_sheet('Checks', 'Check:TEXT|Documents or limit:MONEY|Ledger or figure:MONEY|Difference:MONEY|Result:TEXT', jsonb_build_array(
      jsonb_build_array('Tax on sales: documents and tax account', c #> '{tie,collected_documents}', c #> '{tie,collected_ledger}', (c #>> '{tie,collected_documents}')::bigint - (c #>> '{tie,collected_ledger}')::bigint,
        CASE WHEN c #>> '{tie,state}' = 'NOT_CHECKED' THEN 'Not checked, ledger export missing' WHEN c #> '{tie,collected_documents}' = c #> '{tie,collected_ledger}' THEN 'Agrees' ELSE 'Differs' END),
      jsonb_build_array('Tax credits: documents and tax account', c #> '{tie,input_documents}', c #> '{tie,input_ledger}', (c #>> '{tie,input_documents}')::bigint - (c #>> '{tie,input_ledger}')::bigint,
        CASE WHEN c #>> '{tie,state}' = 'NOT_CHECKED' THEN 'Not checked, ledger export missing' WHEN c #> '{tie,input_documents}' = c #> '{tie,input_ledger}' THEN 'Agrees' ELSE 'Differs' END),
      jsonb_build_array('Other entries of the tax account, such as payments', NULL, c #> '{tie,other_ledger}', NULL, 'For information'),
      jsonb_build_array('Net tax by the regular method and by the Quick Method', c #> '{compare,REGULAR}', c #> '{compare,QUICK}', (c #>> '{compare,REGULAR}')::bigint - (c #>> '{compare,QUICK}')::bigint, 'Method in force: ' || CASE WHEN q THEN 'Quick Method' ELSE 'Regular' END),
      jsonb_build_array('Quick Method limit: sales with tax of the first four of five quarters', c #> '{quick_test,limit}', c #> '{quick_test,first_four}', (c #>> '{quick_test,limit}')::bigint - (c #>> '{quick_test,first_four}')::bigint, CASE WHEN (c #>> '{quick_test,first_four}')::bigint <= (c #>> '{quick_test,limit}')::bigint THEN 'Within the limit' ELSE 'Above the limit' END),
      jsonb_build_array('Quick Method limit: sales with tax of the last four of five quarters', c #> '{quick_test,limit}', c #> '{quick_test,last_four}', (c #>> '{quick_test,limit}')::bigint - (c #>> '{quick_test,last_four}')::bigint, CASE WHEN (c #>> '{quick_test,last_four}')::bigint <= (c #>> '{quick_test,limit}')::bigint THEN 'Within the limit' ELSE 'Above the limit' END))));
  IF q THEN
    v_sheets := v_sheets || jsonb_build_array(public.tfai_cost_sheet('Quick Method', 'Tax charged %:DECIMAL|Sales with tax, whole dollars:MONEY+|Remittance rate %:DECIMAL|To remit:MONEY+|Credit rate %:DECIMAL|Credit:MONEY+',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(trim_scale((x ->> 'charged')::numeric)::text, x -> 'sales', trim_scale((x ->> 'rate')::numeric)::text, x -> 'remit', trim_scale((x ->> 'credit_rate')::numeric)::text, coalesce(x -> 'credit', '0')) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v -> 'rates') WITH ORDINALITY z (x, n))));
  END IF;
  RETURN jsonb_build_object('title', 'GST/HST return, draft', 'lines', jsonb_build_array((SELECT x.legal_name FROM public.tfai_company x WHERE x.id = p_company), 'GST/HST account ' || coalesce(g.number, ''),
      'Reporting period ' || r.from_date || ' to ' || r.to_date || ', due ' || p_due, 'DRAFT - prepared for CPA review - not filed'),
    'notes', to_jsonb(v_notes), 'sheets', v_sheets, 'trace', jsonb_build_array(
      jsonb_build_object('figure', 'Lines 101 and 103', 'sources', 'The confirmed readings of the invoices you issued, Inbox folder 27', 'rule', CASE WHEN q THEN 'CRA, RC4058 Quick Method of Accounting for GST/HST, date modified 2025-07-21, read 2026-12-24' ELSE 'CRA, RC4022 General Information for GST/HST Registrants, date modified 2026-01-07, read 2026-12-24' END),
      jsonb_build_object('figure', 'Line 106', 'sources', 'The confirmed readings of the bills in Inbox folder 28, sheet Credits', 'rule', 'Input Tax Credit Information (GST/HST) Regulations; each document once, within the time limit of four years (CRA, input tax credits, read 2026-12-24)'),
      jsonb_build_object('figure', 'Lines 104, 107 and 110', 'sources', 'What you recorded for this period', 'rule', CASE WHEN q THEN 'RC4058: 1% of the first $30,000 of a fiscal year on line 107' ELSE 'As recorded' END),
      jsonb_build_object('figure', 'Due date', 'sources', 'The reporting period in the settings', 'rule', 'CRA, reporting requirements and deadlines, date modified 2026-05-13, read 2026-12-24')));
END
$fn$;

-- one row for each period of the year, the movements of the account, and the instalments; null while nothing is there to show
CREATE FUNCTION public.tfai_report_gst_account(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_all jsonb;
  v_moves jsonb;
  v_inst jsonb;
BEGIN
  IF NOT coalesce((SELECT x.registered FROM public.tfai_gst_registration(p_company) x), false) THEN RETURN NULL; END IF;
  SELECT coalesce(jsonb_agg(public.tfai_gst_period_json(p_company, q.from_date, q.to_date, q.due, false) ORDER BY q.to_date), '[]'::jsonb) INTO v_all FROM public.tfai_gst_periods(p_company) q WHERE q.fiscal_id = per.id AND q.from_date <= public.tfai_today();
  SELECT coalesce(jsonb_agg(jsonb_build_object('day', a.day, 'kind', a.kind, 'to', a.to_date, 'amount', a.amount, 'balance', a.balance, 'line', e.line_id, 'reason', e.reason) ORDER BY a.day, a.event_id), '[]'::jsonb) INTO v_moves
    FROM public.tfai_gst_account(p_company) a JOIN public.tfai_gst_event e ON e.id = a.event_id WHERE a.day BETWEEN per.start_date AND per.end_date OR a.to_date BETWEEN per.start_date AND per.end_date;
  IF v_moves = '[]'::jsonb AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_all) x WHERE x ? 'return_id') THEN RETURN NULL; END IF;
  v_inst := public.tfai_gst_instalments(p_company, per.start_date, per.end_date);
  RETURN jsonb_build_object('title', 'HST continuity', 'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Fiscal year ' || per.start_date || ' to ' || per.end_date || ', values in CAD; a minus is owed to the company'),
    'notes', '["Drafts are figures of this system; a filed or assessed amount is what you recorded.", "A filed return is never changed here. What the documents say now is on the sheet Changes after filing."]'::jsonb,
    'sheets', jsonb_build_array(
      public.tfai_cost_sheet('By period', 'From:DATE|To:DATE|Due:DATE|Method:TEXT|Collected (105):MONEY+|Credits (108):MONEY+|Net tax of the draft:MONEY+|Filed on:DATE|Net tax filed:MONEY+|Net tax assessed:MONEY+|Interest and penalty:MONEY+|Open with the CRA:MONEY+|Status:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'from', x -> 'to', x -> 'due', CASE x ->> 'method' WHEN 'QUICK' THEN 'Quick Method' ELSE 'Regular' END, x #> '{lines,105}', x #> '{lines,108}', x #> '{lines,109}', x #> '{filed,day}', x #> '{filed,net}', x #> '{assessed,net}',
                  (x #>> '{assessed,interest}')::bigint + (x #>> '{assessed,penalty}')::bigint, x -> 'open', initcap(replace(x ->> 'state', '_', ' '))) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_all) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Account with the CRA', 'Day:DATE|What:TEXT|Period ending:DATE|Amount:MONEY|Balance:MONEY|On a statement:TEXT|Note:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'day', initcap(x ->> 'kind'), x -> 'to', x -> 'amount', x -> 'balance', CASE WHEN x ->> 'line' IS NOT NULL THEN 'Yes' WHEN x ->> 'kind' IN ('PAID', 'REFUND', 'INSTALMENT') THEN 'No' ELSE '' END, x -> 'reason') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_moves) WITH ORDINALITY z (x, n))),
      public.tfai_cost_sheet('Changes after filing', 'Period ending:DATE|What:TEXT|Party:TEXT|Number:TEXT|Date:DATE|Tax filed:MONEY+|Tax now:MONEY+',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(x -> 'to', public.tfai_gst_code_text(y ->> 'code'), y -> 'party', coalesce(y ->> 'number', ''), y -> 'issue', y -> 'was', y -> 'now') ORDER BY n, k), '[]'::jsonb) FROM jsonb_array_elements(v_all) WITH ORDINALITY z (x, n), jsonb_array_elements(x -> 'changes') WITH ORDINALITY w (y, k))))
      || CASE WHEN v_inst ->> 'state' = 'REQUIRED' THEN jsonb_build_array(public.tfai_cost_sheet('Instalments', 'Quarter end:DATE|Due:DATE|Amount:MONEY+|Recorded:MONEY+',
        (SELECT jsonb_agg(jsonb_build_array(x -> 'quarter_end', x -> 'due', x -> 'amount', x -> 'paid') ORDER BY n) FROM jsonb_array_elements(v_inst -> 'dates') WITH ORDINALITY z (x, n)))) ELSE '[]'::jsonb END,
    'trace', '[{"figure": "Drafts", "sources": "The working paper of each return in 40-CPA-Worksheets", "rule": "Functional design R1b, FU-56 and FU-57"},
               {"figure": "Filed, assessed, paid, refunded", "sources": "What you recorded, with the line of the bank statement where there is one", "rule": "Functional design R1b, FU-58"},
               {"figure": "Instalments", "sources": "Net tax of the year before", "rule": "CRA, instalments for annual filers, read 2026-12-24: a quarter within one month after each fiscal quarter when the net tax is $3,000 or more"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 2. the places it hooks into

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$,
$a$    ('GST_RETURN', '', 'GST-HST return', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'EVENT', ''),
    ('GST_ACCOUNT', '12', 'HST continuity', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_gst_account'),
    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('GST_METHOD_SET', 'EVENT', true, 'GST/HST method: ' || CASE d ->> 'method' WHEN 'QUICK' THEN 'Quick Method' ELSE 'regular method' END || ' from ' || coalesce(d ->> 'from', '') || ', confirmed.'),
      ('GST_RETURN_PREPARED', CASE WHEN d ->> 'running' = 'true' THEN 'EVENT' ELSE 'REMINDER' END, false, 'GST/HST return ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || CASE WHEN d ->> 'amend' = 'true' THEN ': the documents say something else than the filed return, a new draft is ready. Ask the CRA for the change.' WHEN d ->> 'running' = 'true' THEN ': preview of the running period prepared.' ELSE ': draft prepared. You or the CPA file it.' END),
      ('GST_RECORDED', 'EVENT', true, 'GST/HST: ' || CASE d ->> 'kind' WHEN 'FILED' THEN 'return filed' WHEN 'ASSESSED' THEN 'assessment recorded' WHEN 'PAID' THEN 'payment recorded' WHEN 'REFUND' THEN 'refund received' WHEN 'INSTALMENT' THEN 'instalment recorded' WHEN 'ADJUSTMENT' THEN 'adjustment recorded' WHEN 'BALANCE' THEN 'balance of the CRA recorded' ELSE 'a record was withdrawn' END || coalesce(', period to ' || (d ->> 'to'), '') || '.'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'mileage_record', 'cost_entry', 'cost_list') THEN$a$,
$a$'mileage_record', 'cost_entry', 'cost_list',
                                  'gst_method_set', 'gst_prepare', 'gst_record', 'gst_list') THEN$a$]];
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
CREATE FUNCTION public.tfai_tool_gst_method_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('gst_method_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_gst_method_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_gst_prepare(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_gst_prepare_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_gst_record(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('gst_record', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_gst_record_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_gst_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_gst_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

REVOKE ALL ON FUNCTION
  public.tfai_gst_quick_rates(), public.tfai_gst_method_on(uuid, date), public.tfai_gst_events(uuid), public.tfai_gst_basis(uuid), public.tfai_gst_periods(uuid),
  public.tfai_gst_ready(uuid), public.tfai_gst_method_json(public.tfai_gst_method), public.tfai_gst_money(text, text, int, boolean),
  public.tfai_gst_method_set_do(uuid, bigint, jsonb), public.tfai_gst_document_key(uuid, jsonb), public.tfai_gst_documents(uuid, text, date, date), public.tfai_gst_filed(uuid),
  public.tfai_gst_rate_of(bigint, bigint, date), public.tfai_gst_credits(uuid, date, date, text), public.tfai_gst_quick_test(uuid, date, bigint),
  public.tfai_gst_compute(uuid, date, date, text), public.tfai_gst_checks(uuid, date, date, jsonb), public.tfai_gst_changes(uuid, public.tfai_gst_event),
  public.tfai_gst_account(uuid), public.tfai_gst_lines(uuid, date, date), public.tfai_gst_instalments(uuid, date, date),
  public.tfai_gst_period_json(uuid, date, date, date, boolean), public.tfai_gst_prepare_do(uuid, bigint, jsonb), public.tfai_gst_record_do(uuid, bigint, jsonb),
  public.tfai_gst_problems(uuid, jsonb, jsonb), public.tfai_gst_list_do(uuid, bigint, jsonb), public.tfai_decision_subject_gst(uuid, jsonb),
  public.tfai_gst_code_text(text), public.tfai_gst_line_text(text), public.tfai_gst_return_spec(uuid, public.tfai_gst_return, date),
  public.tfai_report_gst_account(uuid, int, public.tfai_fiscal_period), public.tfai_tool_gst_method_set(jsonb), public.tfai_tool_gst_prepare(jsonb),
  public.tfai_tool_gst_record(jsonb), public.tfai_tool_gst_list(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_gst_method_set_do(uuid, bigint, jsonb), public.tfai_gst_prepare_do(uuid, bigint, jsonb), public.tfai_gst_record_do(uuid, bigint, jsonb),
  public.tfai_gst_list_do(uuid, bigint, jsonb), public.tfai_tool_gst_method_set(jsonb), public.tfai_tool_gst_prepare(jsonb), public.tfai_tool_gst_record(jsonb),
  public.tfai_tool_gst_list(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('gst_method_set', 'tfai_tool_gst_method_set', 'DENY_GST_METHOD_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{effective_from,method,category,not_excluded,associated_sales,source_id,reason}',
   'Set the GST/HST accounting method from the first day of a reporting period on: REGULAR or QUICK. For QUICK give category SERVICES or GOODS, not_excluded true when the business is none of the kinds the CRA guide RC4058 excludes, associated_sales (a year of taxable sales of associated companies) and source_id of the letter of the CRA. Set QUICK only after the CRA confirmed the election. Over MCP the user confirms it in the web app.'),
  ('gst_prepare', 'tfai_tool_gst_prepare', 'DENY_GST_PREPARE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_end,amend}',
   'Prepare the draft of a GST/HST return: refreshes the two invoice registers, works out every line under the method in force with the other method beside it, lists the documents held back with the tax at stake, compares with the ledger, and orders the working paper for 40-CPA-Worksheets and the report HST continuity. Without period_end it takes the oldest ended period that has no return yet, else the running one as a preview. A period that has a return needs amend true. Nothing goes to the CRA; the user or the CPA does that.'),
  ('gst_record', 'tfai_tool_gst_record', 'DENY_GST_RECORD', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{entries}',
   'Record what happened to GST/HST returns. entries: a list of {kind, period_end, day, amount, source_id, reason}. FILED: the return went to the CRA on day (amount = net tax, minus for a refund, from the draft when left out; lines {line: amount} when other figures were used; outside true when it was not prepared here). ASSESSED: net tax by the CRA, interest, penalty. PAID, REFUND, INSTALMENT: with line_id of the bank line, or day and amount. ADJUSTMENT: line 104 or 107 of a period that has no return yet. BALANCE: what the CRA says is owed on day. VOID with event_id takes a record back. Over MCP the user confirms it in the web app.'),
  ('gst_list', 'tfai_tool_gst_list', 'DENY_GST_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,details}',
   'GST/HST of a fiscal year: registration, methods with their start, each reporting period with its state, lines, due date and what changed after the return, records, the account with the CRA, bank lines that look like it, instalments, and the open problems. details true adds the documents behind each draft.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
  SELECT x, 'tfai_decision_subject_gst', 'WP-18' FROM unnest('{gst_method_set,gst_record}'::text[]) x;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 54;
UPDATE public.tfai_instance SET schema_head = 54;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
