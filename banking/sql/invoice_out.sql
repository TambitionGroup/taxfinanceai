-- WP-13 (FU-50): the two invoice registers, the places the invoices hook into, and the tools.
-- the words of a problem in a report
CREATE FUNCTION public.tfai_invoice_code_text(p_code text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT t FROM (VALUES
    ('NO_TAX_STATEMENT', 'GST/HST number shown, but neither the tax nor that it is included'), ('NO_SUPPLIER_NUMBER', 'No GST/HST number of the supplier'), ('NO_BUYER', 'No buyer named'),
    ('NO_DESCRIPTION', 'No description of what was bought'), ('NO_TERMS', 'No terms of payment'), ('OTHER_BUYER', 'Made out to another name'), ('BAD_ARITHMETIC', 'The parts do not add up to the total'),
    ('WRONG_RATE', 'GST/HST not at a rate in force'), ('DUPLICATE', 'Duplicate of another document'), ('ASSET_OR_EXPENSE', 'Asset or expense?'), ('SUPPLIER_NOT_REGISTERED', 'Supplier not registered for GST/HST'),
    ('RATE_MISSING', 'No exchange rate'), ('WRONG_FOLDER', 'In the folder of the other side'), ('NO_OWN_NUMBER', 'The company''s GST/HST number is missing'), ('WRONG_OWN_NUMBER', 'Another GST/HST number than the company''s'),
    ('NO_TAX_CHARGED', 'No GST/HST charged'), ('TAX_NOT_REGISTERED', 'GST/HST charged without registration'), ('NUMBER_GAP', 'Invoice number missing in the series'),
    ('LEDGER_MISSING', 'Not in the ledger'), ('LEDGER_PROPOSED', 'Probable ledger entry, to be accepted'), ('LEDGER_DIFFERENCE', 'Ledger entry differs'), ('LEDGER_ONLY', 'Ledger entry without an invoice'),
    ('PAYMENT_PROPOSED', 'Probable bank line, to be accepted'), ('OVERDUE', 'Overdue'), ('PARTLY_PAID', 'Paid in part, overdue'), ('PAID_NO_LINE', 'Marked paid, no bank line'),
    ('AGEING_PAID', 'Open in the ageing, but settled'), ('AGEING_MISSING', 'Open, but not in the ageing'), ('AGEING_NO_INVOICE', 'In the ageing, no such invoice'), ('AGEING_AMOUNT', 'Another amount in the ageing'),
    ('NOT_REGISTERED', 'The reading cannot be used'), ('CHECK_REGISTRY', 'Check the supplier''s number in the CRA registry')) v (c, t) WHERE c = p_code), p_code)
$fn$;

CREATE FUNCTION public.tfai_report_invoices(p_company uuid, p_year int, per public.tfai_fiscal_period, p_side text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_invoice_run := public.tfai_invoice_latest(p_company, p_side, per.id);
  x jsonb := r.result;
  v_exp boolean := p_side = 'EXPENSE';
  v_cur text := r.result ->> 'currency';
BEGIN
  IF r.id IS NULL OR (jsonb_array_length(x -> 'documents') = 0 AND jsonb_array_length(x -> 'postings') = 0 AND jsonb_array_length(x -> 'problems') = 0) THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('title', CASE WHEN v_exp THEN 'Expense invoice register' ELSE 'Income invoice register' END,
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Fiscal year ' || per.start_date || ' to ' || per.end_date || ', by invoice date, values in ' || v_cur),
    'notes', to_jsonb(array_remove(ARRAY[
      CASE WHEN (x #>> '{counts,unconfirmed}')::int > 0 THEN (x #>> '{counts,unconfirmed}') || ' readings wait for your confirmation and are not in this register.' END,
      'NOT_CHECKED: the ledger export or the statements of that time are not in the system.',
      CASE WHEN v_exp THEN 'Supported tax: the GST/HST this document can support as an input tax credit. It is a check of the document, not the claim of a return.' END], NULL)),
    'sheets', jsonb_build_array(
      jsonb_build_object('name', 'Summary', 'columns', '[{"title": "Line", "type": "TEXT"}, {"title": "Number", "type": "INT"}, {"title": "Amount", "type": "MONEY"}]'::jsonb, 'rows',
        (SELECT coalesce(jsonb_agg(z.row ORDER BY z.a, z.b), '[]'::jsonb) FROM (
          SELECT 1 AS a, '' AS b, jsonb_build_array('Invoices of the year', x #> '{counts,documents}', (SELECT coalesce(sum((d ->> 'value')::bigint), 0) FROM jsonb_array_elements(x -> 'documents') d)) AS row
          UNION ALL SELECT 2, q.k, jsonb_build_array('Ledger entries: ' || q.k, q.n, q.net) FROM (SELECT u ->> 'class' AS k, count(*) AS n, sum((u ->> 'net')::bigint) AS net FROM jsonb_array_elements(x -> 'postings') u GROUP BY 1) q
          UNION ALL SELECT 3, '', jsonb_build_array(CASE WHEN v_exp THEN 'Cost and assets in the ledger (control)' ELSE 'Income in the ledger (control)' END, jsonb_array_length(x -> 'postings'), x #> '{tie,ledger}')
          UNION ALL SELECT 4, e.key, jsonb_build_array('Problem: ' || public.tfai_invoice_code_text(e.key), e.value, NULL) FROM jsonb_each(x #> '{counts,by_code}') e) z)),
      jsonb_build_object('name', 'Invoices', 'columns', '[{"title": "Date", "type": "DATE"}]'::jsonb || jsonb_build_array(jsonb_build_object('title', CASE WHEN v_exp THEN 'Supplier' ELSE 'Customer' END, 'type', 'TEXT'))
          || '[{"title": "Number", "type": "TEXT"}, {"title": "Due", "type": "DATE"}, {"title": "Currency", "type": "TEXT"}, {"title": "Total", "type": "DECIMAL"}, {"title": "Value", "type": "MONEY", "sum": true}, {"title": "GST/HST", "type": "MONEY", "sum": true}]'::jsonb
          || CASE WHEN v_exp THEN '[{"title": "Supported tax", "type": "MONEY", "sum": true}, {"title": "Cost of", "type": "TEXT"}, {"title": "Kind", "type": "TEXT"}]'::jsonb ELSE '[]' END
          || '[{"title": "Ledger", "type": "TEXT"}, {"title": "Payment", "type": "TEXT"}, {"title": "Paid on", "type": "TEXT"}, {"title": "Status", "type": "TEXT"}, {"title": "Findings", "type": "TEXT"}]'::jsonb, 'rows',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(d -> 'issue', d -> 'party', coalesce(d ->> 'number', ''), d -> 'due', d -> 'cur', public.tfai_minor_decimal((d ->> 'total')::bigint, d ->> 'cur'), d -> 'value', d -> 'tax_value')
             || CASE WHEN v_exp THEN jsonb_build_array(d -> 'itc', CASE WHEN d ->> 'cost' = 'MIXED' THEN 'MIXED ' || (d ->> 'share') || '%' ELSE d ->> 'cost' END, d -> 'cost_kind') ELSE '[]'::jsonb END
             || jsonb_build_array(concat_ws(': ', d ->> 'ledger', (SELECT string_agg(e, ', ') FROM jsonb_array_elements_text(d -> 'diffs') e)), d -> 'payment', coalesce((SELECT string_agg(e ->> 'date', ', ') FROM jsonb_array_elements(d -> 'paid') e), ''),
                  coalesce(d ->> 'status', ''), coalesce((SELECT string_agg(public.tfai_invoice_code_text(e ->> 'code') || CASE WHEN e ? 'accepted' THEN ' (accepted: ' || (e ->> 'accepted') || ')' ELSE '' END, '; ') FROM jsonb_array_elements(d -> 'findings') e), '')) ORDER BY n), '[]'::jsonb)
           FROM jsonb_array_elements(x -> 'documents') WITH ORDINALITY q (d, n))),
      jsonb_build_object('name', 'Problems', 'columns', '[{"title": "Problem", "type": "TEXT"}, {"title": "Party", "type": "TEXT"}, {"title": "Number", "type": "TEXT"}, {"title": "Date", "type": "DATE"}, {"title": "Currency", "type": "TEXT"},
          {"title": "Amount", "type": "DECIMAL"}, {"title": "Detail", "type": "TEXT"}]'::jsonb, 'rows',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_invoice_code_text(e ->> 'code'), coalesce(e ->> 'party', ''), coalesce(e ->> 'number', ''), e -> 'date', coalesce(e ->> 'cur', ''),
                  CASE WHEN e ? 'amount' THEN public.tfai_minor_decimal((e ->> 'amount')::bigint, e ->> 'cur') END,
                  concat_ws('; ', (SELECT string_agg(z, ', ') FROM jsonb_array_elements_text(e -> 'diffs') z), e ->> 'detail', e ->> 'field', CASE WHEN e ->> 'code' LIKE 'LEDGER_%' AND e ->> 'code' <> 'LEDGER_ONLY' THEN (e #>> '{posting,date}') || ' ' || (e #>> '{posting,descr}') END)) ORDER BY n), '[]'::jsonb)
           FROM jsonb_array_elements(x -> 'problems') WITH ORDINALITY q (e, n))),
      jsonb_build_object('name', 'Ledger entries', 'columns', '[{"title": "Date", "type": "DATE"}, {"title": "Description", "type": "TEXT"}, {"title": "Account", "type": "TEXT"}, {"title": "Net", "type": "MONEY", "sum": true}, {"title": "GST/HST", "type": "MONEY"},
          {"title": "Result", "type": "TEXT"}]'::jsonb, 'rows',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(u -> 'date', u -> 'descr', coalesce(u ->> 'accounts', ''), u -> 'net', u -> 'tax', u -> 'class') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(x -> 'postings') WITH ORDINALITY q (u, n)))),
    'trace', '[{"figure": "Invoices", "sources": "The confirmed readings of the documents in Inbox folders 27 and 28", "rule": "Value: the settled amount of the statement line, else the amount at the confirmed rate of the invoice date"},
               {"figure": "Findings", "sources": "CRA: Input tax credit information requirements ($100 and $500 levels), GST/HST rates by province; read 2026-12-23", "rule": "Functional design R1b, FU-48"},
               {"figure": "Ledger", "sources": "The newest general ledger export for each day and account", "rule": "Each invoice and each entry is used once: accepted, reference, number, name and amount, day of the bank line, then proposals"},
               {"figure": "Payment", "sources": "The imported bank and card statement lines", "rule": "Number or name with the amount, one line for several invoices, several lines for one"},
               {"figure": "Control", "sources": "The cost or income accounts of the same ledger export, added on their own", "rule": "The classes of the ledger entries together equal it, or the run is refused"}]'::jsonb);
END
$fn$;
CREATE FUNCTION public.tfai_report_income_invoices(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_report_invoices(p_company, p_year, per, 'INCOME') $fn$;
CREATE FUNCTION public.tfai_report_expense_invoices(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_report_invoices(p_company, p_year, per, 'EXPENSE') $fn$;

-- ---------------------------------------------------------------------------- the places it hooks into

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('PAY_PERIOD_SUMMARY', '', 'Pay period summary', '50-Corp-Reports/YYYY/Payroll', '{PDF,XLSX}', 'EVENT', '')$a$,
$a$    ('PAY_PERIOD_SUMMARY', '', 'Pay period summary', '50-Corp-Reports/YYYY/Payroll', '{PDF,XLSX}', 'EVENT', ''),
    ('INCOME_INVOICES', '08', 'Income invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_income_invoices'),
    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$,
$a$      ('INVOICE_SETTINGS_SET', 'EVENT', true, 'Invoice settings confirmed, version ' || coalesce(d ->> 'version', '') || '.'),
      ('INVOICES_RECONCILED', 'EVENT', false, CASE d ->> 'side' WHEN 'EXPENSE' THEN 'Expense' ELSE 'Income' END || ' invoices checked and reconciled, fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'documents', '0') || ' invoices, ' || coalesce(d ->> 'problems', '0') || ' problems.'),
      ('INVOICES_ANSWERED', 'EVENT', true, CASE d ->> 'side' WHEN 'EXPENSE' THEN 'Expense' ELSE 'Income' END || ' invoices, fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'answers', '0') || ' answers recorded.'),
      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$  v_agree boolean := true;$a$,
$a$  v_agree boolean := true;
  v_rest bigint := 0;  -- QST or PST, and a tip: part of the total beside subtotal and GST/HST (WP-13)$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$  IF v_sub IS NOT NULL AND v_sub + coalesce(v_tax, 0) <> v_total THEN v_agree := false; END IF;$a$,
$a$  FOREACH v_text IN ARRAY ARRAY['other_tax_amount', 'tip_amount'] LOOP
    IF v_vals ? v_text AND btrim(v_vals ->> v_text) <> '' THEN
      v_amt := public.tfai_reading_minor(v_vals ->> v_text, v_cur);
      IF v_amt < 0 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', v_text)); END IF;
      v_rest := v_rest + v_amt;
    END IF;
  END LOOP;
  IF v_sub IS NOT NULL AND v_sub + coalesce(v_tax, 0) + v_rest <> v_total THEN v_agree := false; END IF;$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$v_sum <> coalesce(v_sub, v_total - coalesce(v_tax, 0))$a$,
$a$v_sum <> coalesce(v_sub, v_total - coalesce(v_tax, 0) - v_rest)$a$],
    ['public.tfai_extract_key_type(text)',
$a$total|subtotal|tax_amount|balance$a$,
$a$total|subtotal|tax_amount|other_tax_amount|tip_amount|balance$a$],
    ['public.tfai_extract_key_type(text)',
$a$issue_date|due_date)$'$a$,
$a$issue_date|due_date|service_from|service_to)$'$a$],
    ['public.tfai_extract_validate(text, text, jsonb)',
$a$      IF abs((vals ->> 'subtotal')::numeric + (vals ->> 'tax_amount')::numeric - (vals ->> 'total')::numeric) <= 0.01 THEN$a$,
$a$      -- QST or PST and a tip are part of the total beside subtotal and GST/HST (WP-13); FORMAT above has checked every *_amount
      IF abs((vals ->> 'subtotal')::numeric + (vals ->> 'tax_amount')::numeric + coalesce(vals ->> 'other_tax_amount', '0')::numeric + coalesce(vals ->> 'tip_amount', '0')::numeric
             - (vals ->> 'total')::numeric) <= 0.01 THEN$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'payroll_reopen', 'payroll_remittance_match', 'payroll_entry_propose', 'payroll_status') THEN$a$,
$a$'payroll_reopen', 'payroll_remittance_match', 'payroll_entry_propose', 'payroll_status',
                                  'invoice_settings_set', 'invoice_reconcile', 'invoice_list', 'invoice_answer', 'invoice_correct') THEN$a$]];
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

-- ---------------------------------------------------------------------------- tools
CREATE FUNCTION public.tfai_tool_invoice_settings_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('invoice_settings_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_invoice_settings_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_invoice_reconcile(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_invoice_reconcile_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_invoice_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_invoice_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_invoice_answer(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('invoice_answer', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_invoice_answer_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

CREATE FUNCTION public.tfai_tool_invoice_correct(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('invoice_correct', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_invoice_correct_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

REVOKE ALL ON FUNCTION
  public.tfai_sales_tax_rates(), public.tfai_gst_registration(uuid), public.tfai_invoice_setting_current(uuid), public.tfai_invoice_roles(uuid),
  public.tfai_invoice_settings_set_do(uuid, bigint, jsonb), public.tfai_customer_invoice_register(uuid, bigint, uuid),
  public.tfai_invoice_register_all(uuid, bigint, text), public.tfai_invoice_answers(uuid, text), public.tfai_invoice_rate(uuid, text, date),
  public.tfai_party_in(text, text, boolean), public.tfai_number_in(text, text, text), public.tfai_invoice_documents(uuid, text, date, date),
  public.tfai_invoice_gl(uuid, date, date), public.tfai_invoice_postings(uuid, text, date, date), public.tfai_invoice_lines(uuid, text, date, date),
  public.tfai_invoice_bank_covers(uuid, date, date), public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb), public.tfai_invoice_match_ledger(jsonb, jsonb, jsonb),
  public.tfai_invoice_ledger_covers(uuid, text, date), public.tfai_invoice_ledger_state(text, jsonb, jsonb, jsonb, boolean, date, date),
  public.tfai_invoice_ageing(uuid, text, date, date, jsonb, date), public.tfai_invoice_compute(uuid, text, public.tfai_fiscal_period, jsonb),
  public.tfai_invoice_latest(uuid, text, uuid), public.tfai_invoice_store(uuid, bigint, text, public.tfai_fiscal_period),
  public.tfai_invoice_run_json(public.tfai_invoice_run, boolean), public.tfai_invoice_side(jsonb, boolean), public.tfai_invoice_reconcile_do(uuid, bigint, jsonb),
  public.tfai_invoice_list_do(uuid, bigint, jsonb), public.tfai_invoice_answer_do(uuid, bigint, jsonb), public.tfai_decision_subject_invoice(uuid, jsonb),
  public.tfai_invoice_account(uuid, text, text, text), public.tfai_invoice_correct_do(uuid, bigint, jsonb), public.tfai_invoice_code_text(text),
  public.tfai_report_invoices(uuid, int, public.tfai_fiscal_period, text), public.tfai_report_income_invoices(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_expense_invoices(uuid, int, public.tfai_fiscal_period), public.tfai_tool_invoice_settings_set(jsonb), public.tfai_tool_invoice_reconcile(jsonb),
  public.tfai_tool_invoice_list(jsonb), public.tfai_tool_invoice_answer(jsonb), public.tfai_tool_invoice_correct(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_invoice_settings_set_do(uuid, bigint, jsonb), public.tfai_invoice_reconcile_do(uuid, bigint, jsonb), public.tfai_invoice_list_do(uuid, bigint, jsonb),
  public.tfai_invoice_answer_do(uuid, bigint, jsonb), public.tfai_invoice_correct_do(uuid, bigint, jsonb), public.tfai_tool_invoice_settings_set(jsonb),
  public.tfai_tool_invoice_reconcile(jsonb), public.tfai_tool_invoice_list(jsonb), public.tfai_tool_invoice_answer(jsonb), public.tfai_tool_invoice_correct(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('invoice_settings_set', 'tfai_tool_invoice_settings_set', 'DENY_INVOICE_SETTINGS_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{kinds,names,reason}',
   'Set how the invoice check reads the ledger accounts: kinds is an object from the ledger account to COST, INCOME, ASSET, TAX, RECEIVABLE, PAYABLE, BANK, SHAREHOLDER, NO_INVOICE, OTHER or AUTO (back to the rule); names lists the other names the company buys under; reason. Accounts left out stay as they are. Over MCP the user confirms it in the web app.'),
  ('invoice_reconcile', 'tfai_tool_invoice_reconcile', 'DENY_INVOICE_RECONCILE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,side}',
   'Check and reconcile the invoices of a fiscal year in one step: register every confirmed reading, check each invoice against the CRA requirements, match it with the ledger export and with the bank and card lines, and write the register report. side EXPENSE or INCOME, both when left out. It returns the counts, the control total and one list of the real problems: show that list as a whole, do not ask invoice by invoice.'),
  ('invoice_list', 'tfai_tool_invoice_list', 'DENY_INVOICE_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,side,details}',
   'The latest invoice result of a fiscal year: counts, control total, problems and tasks; state STALE when something changed since. details true adds every invoice, every ledger entry of the year, the accounts with their kinds and the years.'),
  ('invoice_answer', 'tfai_tool_invoice_answer', 'DENY_INVOICE_ANSWER', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,side,answers,reason}',
   'Record the answers of the user to the invoice problems, many in one call. answers: a list of {subject, question, target, answer, percent, reason} with subject and code as invoice_list gives them. LEDGER or BANK_LINE with target (the ledger entry key or line id): ACCEPT or REJECT. COST: COMPANY, PERSONAL or MIXED with percent (the business share). KIND: EXPENSE, ASSET or MEALS. REGISTRY: REGISTERED or NOT_REGISTERED. NO_INVOICE: YES or NO for a ledger entry. STATUS: DISPUTED, WRITTEN_OFF or NORMAL. FINDING with target (the problem code): ACCEPT with a reason, or REOPEN. Over MCP the user confirms the list once in the web app.'),
  ('invoice_correct', 'tfai_tool_invoice_correct', 'DENY_INVOICE_CORRECT', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,side,document_id,account,tax_account,other_account,shareholder_account}',
   'Draft the correct ledger entry for an invoice that is missing in the ledger or was entered differently: date, balanced lines, the entry it replaces and a reference for its memo. The user enters it in the ledger; the next ledger export with that reference closes the point. account is the cost or income account; the other accounts are needed only when the refusal asks for one. Over MCP the user confirms it in the web app.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
  SELECT x, 'tfai_decision_subject_invoice', 'WP-13' FROM unnest('{invoice_settings_set,invoice_answer,invoice_correct}'::text[]) x;
-- one set of keys for every AI host that reads a bill, a receipt or an invoice
UPDATE public.tfai_tool SET description = description || ' A bill, receipt or invoice uses these keys, each only when the document shows it: supplier (kind INVOICE, the company''s own invoice: customer), document_number, issue_date, due_date, terms, service_from, service_to, buyer, description, line.1.description, line.1.amount and so on, subtotal, tax_amount (GST or HST only), tax_rate, tax_included (YES when the document says the tax is included), other_tax_amount (QST or PST), tip_amount, total, supplier_gst_hst_number (of whoever issued the document), customer_place (two-letter province code, or the country). Subtotal, GST or HST, other tax and tip together are the total.' WHERE name = 'extraction_submit';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 51;
UPDATE public.tfai_instance SET schema_head = 51;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
