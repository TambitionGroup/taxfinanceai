-- Reverse of invoice_base.sql, invoice_match.sql, invoice_run.sql and invoice_out.sql: the functions as they were at schema head 51.
-- A registered customer invoice and an answer of the user are records of the company: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_customer_invoice) OR EXISTS (SELECT 1 FROM public.tfai_invoice_answer)
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'WP-13') THEN
    RAISE EXCEPTION 'E-INVOICE-HISTORY: customer invoices, answers or decisions of the user exist; the WP-13 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'WP-13';
DELETE FROM public.tfai_tool WHERE name = ANY ('{invoice_settings_set,invoice_reconcile,invoice_list,invoice_answer,invoice_correct}'::text[]);
UPDATE public.tfai_tool SET description = replace(description, ' A bill, receipt or invoice uses these keys, each only when the document shows it: supplier (kind INVOICE, the company''s own invoice: customer), document_number, issue_date, due_date, terms, service_from, service_to, buyer, description, line.1.description, line.1.amount and so on, subtotal, tax_amount (GST or HST only), tax_rate, tax_included (YES when the document says the tax is included), other_tax_amount (QST or PST), tip_amount, total, supplier_gst_hst_number (of whoever issued the document), customer_place (two-letter province code, or the country). Subtotal, GST or HST, other tax and tip together are the total.', '') WHERE name = 'extraction_submit';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('PAY_PERIOD_SUMMARY', '', 'Pay period summary', '50-Corp-Reports/YYYY/Payroll', '{PDF,XLSX}', 'EVENT', ''),
    ('INCOME_INVOICES', '08', 'Income invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_income_invoices'),
    ('EXPENSE_INVOICES', '09', 'Expense invoice register', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_expense_invoices')$a$,
$a$    ('PAY_PERIOD_SUMMARY', '', 'Pay period summary', '50-Corp-Reports/YYYY/Payroll', '{PDF,XLSX}', 'EVENT', '')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICE_SETTINGS_SET', 'EVENT', true, 'Invoice settings confirmed, version ' || coalesce(d ->> 'version', '') || '.'),
      ('INVOICES_RECONCILED', 'EVENT', false, CASE d ->> 'side' WHEN 'EXPENSE' THEN 'Expense' ELSE 'Income' END || ' invoices checked and reconciled, fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'documents', '0') || ' invoices, ' || coalesce(d ->> 'problems', '0') || ' problems.'),
      ('INVOICES_ANSWERED', 'EVENT', true, CASE d ->> 'side' WHEN 'EXPENSE' THEN 'Expense' ELSE 'Income' END || ' invoices, fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'answers', '0') || ' answers recorded.'),
      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$,
$a$      ('OUTPUT_WRITTEN', 'EVENT', false, 'Report written: ' || coalesce(d ->> 'name', '') || '.'),$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$  v_agree boolean := true;
  v_rest bigint := 0;  -- QST or PST, and a tip: part of the total beside subtotal and GST/HST (WP-13)$a$,
$a$  v_agree boolean := true;$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$  FOREACH v_text IN ARRAY ARRAY['other_tax_amount', 'tip_amount'] LOOP
    IF v_vals ? v_text AND btrim(v_vals ->> v_text) <> '' THEN
      v_amt := public.tfai_reading_minor(v_vals ->> v_text, v_cur);
      IF v_amt < 0 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', v_text)); END IF;
      v_rest := v_rest + v_amt;
    END IF;
  END LOOP;
  IF v_sub IS NOT NULL AND v_sub + coalesce(v_tax, 0) + v_rest <> v_total THEN v_agree := false; END IF;$a$,
$a$  IF v_sub IS NOT NULL AND v_sub + coalesce(v_tax, 0) <> v_total THEN v_agree := false; END IF;$a$],
    ['public.tfai_supdoc_register_do(uuid, bigint, jsonb)',
$a$v_sum <> coalesce(v_sub, v_total - coalesce(v_tax, 0) - v_rest)$a$,
$a$v_sum <> coalesce(v_sub, v_total - coalesce(v_tax, 0))$a$],
    ['public.tfai_extract_key_type(text)',
$a$total|subtotal|tax_amount|other_tax_amount|tip_amount|balance$a$,
$a$total|subtotal|tax_amount|balance$a$],
    ['public.tfai_extract_key_type(text)',
$a$issue_date|due_date|service_from|service_to)$'$a$,
$a$issue_date|due_date)$'$a$],
    ['public.tfai_extract_validate(text, text, jsonb)',
$a$      -- QST or PST and a tip are part of the total beside subtotal and GST/HST (WP-13); FORMAT above has checked every *_amount
      IF abs((vals ->> 'subtotal')::numeric + (vals ->> 'tax_amount')::numeric + coalesce(vals ->> 'other_tax_amount', '0')::numeric + coalesce(vals ->> 'tip_amount', '0')::numeric
             - (vals ->> 'total')::numeric) <= 0.01 THEN$a$,
$a$      IF abs((vals ->> 'subtotal')::numeric + (vals ->> 'tax_amount')::numeric - (vals ->> 'total')::numeric) <= 0.01 THEN$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'payroll_reopen', 'payroll_remittance_match', 'payroll_entry_propose', 'payroll_status',
                                  'invoice_settings_set', 'invoice_reconcile', 'invoice_list', 'invoice_answer', 'invoice_correct') THEN$a$,
$a$'payroll_reopen', 'payroll_remittance_match', 'payroll_entry_propose', 'payroll_status') THEN$a$]];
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
  public.tfai_tool_invoice_list(jsonb), public.tfai_tool_invoice_answer(jsonb), public.tfai_tool_invoice_correct(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_customer_invoice,tfai_invoice_setting,tfai_invoice_answer,tfai_invoice_run}'::text[]);
DROP TABLE public.tfai_invoice_run, public.tfai_invoice_answer, public.tfai_invoice_setting, public.tfai_customer_invoice;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 51;
UPDATE public.tfai_instance SET schema_head = 51;
