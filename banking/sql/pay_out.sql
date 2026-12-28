-- Section 3: a pay run is final when a person approved it; the pay slips then lie in the Inbox folder of the timesheets and are never read as papers of the company.
-- Confirmed timesheets of every form reach the pay periods, and accepted office and vehicle costs reach the check of the expenses.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('PAYSLIP', '', 'Pay slip', '30-Processed/YYYY/Payroll', '{PDF}', 'EVENT', ''),
$a$,
$a$    ('PAYSLIP', '', 'Pay slip', 'Inbox/YYYY/26-Timesheet-Payroll/Pay-Slips', '{PDF}', 'EVENT', ''),
    ('PAYSLIP_ZIP', '', 'Pay slips', '50-Corp-Reports/YYYY/Payroll', '{ZIP}', 'EVENT', ''),
    ('PAYMENT_NOTICE', '', 'Payment notice', '50-Corp-Reports/YYYY/Payroll', '{PDF}', 'EVENT', ''),
    ('TIMESHEET_EMPTY', '', 'Timesheet form', '50-Corp-Reports/YYYY/Payroll', '{XLSX}', 'EVENT', ''),
$a$],
    ['public.tfai_payroll_calculate_do(uuid,bigint,jsonb)',
$a$    PERFORM public.tfai_output_order(p_company, p_user, 'PAYSLIP', public.tfai_payroll_fiscal_year(p_company, t.pay_date), e.code || ' ' || t.start_date || ' to ' || t.end_date, public.tfai_payslip_spec(l, t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
$a$,
$a$    -- the pay slip is written when a person approved the pay run
$a$],
    ['public.tfai_payroll_settle(uuid,uuid,integer,bigint)',
$a$SET state = 'FINAL', final_at = public.tfai_clock() WHERE company_id = p_company AND id = r.id;
$a$,
$a$SET state = 'FINAL', final_at = public.tfai_clock() WHERE company_id = p_company AND id = r.id;
    PERFORM public.tfai_payroll_slip(p_company, r.id, p_user);
$a$],
    ['public.tfai_payslip_spec(public.tfai_pay_line,public.tfai_pay_period)',
$a$Final when this pay slip is back in the folder Timesheet-Payroll.$a$,
$a$Final since the approval of the pay run.$a$],
    ['public.tfai_payroll_period_open_do(uuid,bigint,jsonb)',
$a$  IF v_n > 0 THEN
    PERFORM public.tfai_audit($a$,
$a$  IF v_n > 0 THEN
    PERFORM public.tfai_output_order(p_company, p_user, 'TIMESHEET_EMPTY', public.tfai_payroll_fiscal_year(p_company, t.pay_date), '', public.tfai_timesheet_empty_spec(p_company), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
    FOR e IN SELECT DISTINCT x.employee_id FROM public.tfai_timesheet_paper x WHERE x.company_id = p_company AND x.state = 'CONFIRMED' AND x.from_date <= t.end_date AND x.to_date >= t.start_date LOOP
      PERFORM public.tfai_timesheet_spread(p_company, p_user, e.employee_id, t.start_date, t.end_date);  -- timesheets confirmed before the period was opened
    END LOOP;
    PERFORM public.tfai_audit($a$],
    ['public.tfai_payroll_entry_plan_do(uuid,bigint,jsonb)',
$a$AND g.source_id IS NOT NULL) x;$a$,
$a$AND g.source_id IS NOT NULL
    UNION SELECT d.source_id::text FROM public.tfai_timesheet s CROSS JOIN LATERAL public.tfai_timesheet_days(p_company, s.employee_id, t.start_date, t.end_date) d WHERE s.company_id = p_company AND s.period_id = t.id) x WHERE x.s IS NOT NULL;$a$],
    ['public.tfai_payroll_entry_plan_do(uuid,bigint,jsonb)',
$a$'lines', v_lines, 'source_ids', v_src)$a$,
$a$'lines', v_lines, 'source_ids', coalesce(v_src, '[]'::jsonb))$a$],
    ['public.tfai_proposal_problems(uuid)',
$a$AND jsonb_array_length(v.content->'source_ids') = 0 THEN$a$,
$a$AND jsonb_array_length(v.content->'source_ids') = 0
     AND NOT EXISTS (SELECT 1 FROM public.tfai_payroll_proposal k WHERE k.company_id = pr.company_id AND k.proposal_id = pr.id) THEN  -- the approved pay run is its evidence$a$],
    ['public.tfai_payroll_status_do(uuid,bigint,jsonb)',
$a$    'periods', v_periods, 'remittances', v_remit, 'open', m)
$a$,
$a$    'periods', public.tfai_pay_runs(p_company, v_periods, v_one), 'remittances', v_remit) || public.tfai_payroll_more(p_company, v_one, v_from, v_to, v_today, m)
$a$],
    ['public.tfai_payroll_status_do(uuid,bigint,jsonb)',
$a$AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = r.id)
$a$,
$a$AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = r.id)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_paper g WHERE g.company_id = p_company AND g.source_id = r.id)
$a$],
    ['public.tfai_desk_folders(uuid[],text)',
$a$    CONTINUE WHEN w.path = '30-Processed';  -- the registered folder: it is there already$a$,
$a$    CONTINUE WHEN w.path IN ('30-Processed', 'Inbox');  -- the registered folders: they are there already$a$],
    ['public.tfai_desk_folders(uuid[],text)',
$a$    ELSIF w.up = '30-Processed' THEN
$a$,
$a$    ELSIF w.up = 'Inbox' THEN
      v_parent := (SELECT d.folder_id FROM public.tfai_drive_root d WHERE d.company_id = w.cid AND d.role = 'INBOX' AND d.valid_to IS NULL);
    ELSIF w.up = '30-Processed' THEN
$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  PERFORM public.tfai_cpa_step(v_ok);  -- WP-16: papers, then the index, then the ZIP files$a$,
$a$  PERFORM public.tfai_cpa_step(v_ok);  -- WP-16: papers, then the index, then the ZIP files
  PERFORM public.tfai_payslip_zips(v_ok);  -- the pay slips of an approved run in one ZIP file$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$AND o.folder NOT LIKE '90-Archive%' THEN jsonb_build_object('output_id', v_old.id,$a$,
$a$AND o.folder NOT LIKE '90-Archive%' AND o.folder NOT LIKE 'Inbox/%' THEN jsonb_build_object('output_id', v_old.id,$a$],
    ['public.tfai_agent_desk_ack(uuid,jsonb)',
$a$CASE WHEN o.year_name = '' OR o.folder LIKE '90-Archive%' THEN 'KEPT'$a$,
$a$CASE WHEN o.year_name = '' OR o.folder LIKE '90-Archive%' OR o.folder LIKE 'Inbox/%' THEN 'KEPT'$a$],
    ['public.tfai_agent_intake_progress(uuid,jsonb)',
$a$'folder', 'step', 'state', 'error_code')) THEN$a$,
$a$'folder', 'step', 'state', 'error_code', 'sha256'))
       OR (it ? 'sha256' AND coalesce(it ->> 'sha256', '') !~ '^[0-9a-f]{64}$') THEN$a$],
    ['public.tfai_agent_intake_progress(uuid,jsonb)',
$a$      AND NOT public.tfai_inbox_see(v_cid, v_file, v_rev, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, v_done);$a$,
$a$      AND CASE WHEN NOT v_done AND public.tfai_system_seen(v_cid, v_file, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, it ->> 'sha256') THEN true  -- a pay slip of the system: never read, never copied
               ELSE NOT public.tfai_inbox_see(v_cid, v_file, v_rev, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, v_done) END;$a$],
    ['public.tfai_inbox_list_do(uuid,bigint,jsonb)',
$a$    'mail', public.tfai_mail_json(p_company),$a$,
$a$    'mail', public.tfai_mail_json(p_company), 'system', public.tfai_system_files(p_company, p),$a$],
    ['public.tfai_cost_documents(uuid,jsonb,date,date)',
$a$  END LOOP;
END
$a$,
$a$  END LOOP;
  RETURN QUERY SELECT * FROM public.tfai_cost_item_documents(p_company, p_docs, p_from, p_to);
END
$a$],
    ['public.tfai_cost_list_do(uuid,bigint,jsonb)',
$a$'documents', v_docs, 'originals', public.tfai_originals(p_company, v_docs) ||$a$,
$a$'documents', v_docs, 'items', v_items, 'totals', public.tfai_cost_totals(p_company, per, r.result), 'receipts', public.tfai_cost_sources(p_company), 'originals', public.tfai_originals(p_company, v_docs || v_items) ||$a$],
    ['public.tfai_cost_list_do(uuid,bigint,jsonb)',
$a$WHERE d ->> 'use' IS NOT NULL);
$a$,
$a$WHERE d ->> 'use' IS NOT NULL);
  v_items := public.tfai_cost_items(p_company, per);
$a$],
    ['public.tfai_cost_list_do(uuid,bigint,jsonb)',
$a$  v_docs jsonb;
$a$,
$a$  v_docs jsonb;
  v_items jsonb;
$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
$a$,
$a$    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
  -- a cost that was entered with the same document counts with the invoice or by itself, never twice: its years are checked again as well
  PERFORM public.tfai_cost_recheck(p_company, p_user, ARRAY(SELECT i.issued_on FROM public.tfai_cost_item_now(p_company) i WHERE i.source_id = v_source AND i.state = 'ACCEPTED'));
$a$],
    ['public.tfai_report_t4_drafts(uuid,integer,public.tfai_fiscal_period)',
$a$  SELECT coalesce(sum(r.paid), 0) INTO v_paid FROM public.tfai_payroll_remit(p_company, p_year) r;
$a$,
$a$  v_open := v_open || coalesce((SELECT jsonb_agg(jsonb_build_array('Pay', g.code, CASE g.answer WHEN 'SOME' THEN 'Wages of the year were paid outside this system and are not in this draft: enter the opening figures'
    ELSE 'Was a wage of the year paid outside this system before ' || g.first_pay || '? The question is not answered, and such a wage is not in this draft' END) ORDER BY g.code) FROM public.tfai_wage_outside_gaps(p_company, p_year) g), '[]'::jsonb);
  SELECT coalesce(sum(r.paid), 0) INTO v_paid FROM public.tfai_payroll_remit(p_company, p_year) r;
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'early_row_answer', 'line_answer', $a$,
$a$'early_row_answer', 'line_answer', 'payroll_approve', 'timesheet_submit', 'timesheet_decide', 'wage_outside_set', 'cost_item_enter', 'cost_item_review', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('PAY_RUN_APPROVED', 'EVENT', true, 'Pay run approved, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || ': ' || coalesce(d ->> 'pay_slips', '0') || ' pay slips.'),
    ('TIMESHEET_SUBMITTED', 'EVENT', false, 'Timesheet recorded for ' || coalesce(d ->> 'code', '') || ', ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
    ('TIMESHEET_PAPER_CONFIRMED', 'EVENT', true, 'Timesheet confirmed, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
    ('TIMESHEET_PAPER_REFUSED', 'EVENT', true, 'Timesheet refused, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
    ('WAGE_OUTSIDE_SET', 'EVENT', true, 'Wages paid outside this system: ' || CASE d ->> 'answer' WHEN 'SOME' THEN 'yes' ELSE 'none' END || '.'),
    ('COST_ITEM_ENTERED', 'EVENT', false, 'Office or vehicle cost entered: ' || lower(replace(coalesce(d ->> 'use', ''), '_', ' ')) || ', ' || coalesce(d ->> 'date', '') || '.'),
    ('COST_ITEM_ACCEPTED', 'EVENT', true, 'Office or vehicle cost accepted: ' || lower(replace(coalesce(d ->> 'use', ''), '_', ' ')) || ', ' || coalesce(d ->> 'date', '') || '.'),
    ('COST_ITEM_REJECTED', 'EVENT', true, 'Office or vehicle cost rejected: ' || lower(replace(coalesce(d ->> 'use', ''), '_', ' ')) || ', ' || coalesce(d ->> 'date', '') || '.'),
      ('LINES_CONFIRMED', 'EVENT', true, $a$]];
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
CREATE FUNCTION public.tfai_tool_payroll_approve(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_payroll_approve_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_timesheet_submit(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_timesheet_submit_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_timesheet_decide(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_timesheet_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_wage_outside_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_wage_outside_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_cost_item_enter(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_cost_item_enter_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_cost_item_review(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_cost_item_review_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, description)
VALUES ('cost_item_enter', 'tfai_tool_cost_item_enter', true, 'DENY_COST_ITEM_ENTER', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{item_id,use,from_date,to_date,date,total,tax,payer,paid_by,party,source_id,note,reason,reason_code}', '{}', 'NO',
        'Enter an office or vehicle cost that is not among the invoices: use ELECTRICITY, GAS, WATER, INTERNET, HOME_INSURANCE, OTHER_UTILITY, TOLL, PARKING or VEHICLE_COST, the days it covers, date, total and tax as printed (text such as "339.00"), payer COMPANY or OWNER with paid_by, supplier (party) and the document (source_id). item_id corrects an entry. It counts only after its review.'),
       ('cost_item_review', 'tfai_tool_cost_item_review', true, 'DENY_COST_ITEM_REVIEW', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{item_id,version_no,decision,reason,reason_code}', '{"version_no": {"type": "integer"}}', 'NO',
        'Accept or reject an entered office or vehicle cost (decision ACCEPT or REJECT, version_no as shown). Only accepted costs reach the reports. Only the choice of the CPA or the owner in the web app counts.'),
       ('payroll_approve', 'tfai_tool_payroll_approve', true, 'DENY_PAYROLL_APPROVE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{period_id,content_sha256,reason}', '{}', 'NO',
        'Approve the calculated payroll run of one period (content_sha256 as payroll_status shows it). The payslips then become final and are written for each employee, with a notice of the net amounts and of the CRA amount. A payslip whose figures differed needs a reason. Only the choice of the CPA or the owner in the web app is the approval.'),
       ('timesheet_decide', 'tfai_tool_timesheet_decide', true, 'DENY_TIMESHEET_DECIDE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{paper_id,content_sha256,decision,reason}', '{}', 'NO',
        'Confirm or refuse a recorded timesheet (decision CONFIRM or REFUSE, content_sha256 as shown). A difference of the total, a missing approval or other hours on the same day need a reason. The days then reach the periods they belong to. Only the choice of the CPA or the owner in the web app counts.'),
       ('timesheet_submit', 'tfai_tool_timesheet_submit', true, 'DENY_TIMESHEET_SUBMIT', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{employee_id,employee_code,source_id,days,from_date,to_date,printed_total,approval,approved_by,medium,note}', '{"days": {"type": "array"}}', 'NO',
        'Record what a timesheet says that is not the workbook of this system: a weekly list, an own weekly form, a scan. days: one entry for each day with date (YYYY-MM-DD), regular, overtime, holiday, vacation, unpaid as text with at most two decimals, exactly as printed; printed_total as printed; approval APPROVED, NOT_APPROVED or NOT_STATED; approved_by and medium as shown. Never calculate or complete a figure. It counts only after a person confirmed it in the web app.'),
       ('wage_outside_set', 'tfai_tool_wage_outside_set', true, 'DENY_WAGE_OUTSIDE_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{year,answer,note}', '{"year": {"type": "integer"}}', 'NO',
        'Answer whether wages of a calendar year were given to employees outside this system: NONE or SOME. With SOME the opening figures of the employees are entered as well. Only the choice of the CPA or the owner in the web app counts.');

SET LOCAL ROLE tfai_svc;  -- the functions belong to it: only the owner takes rights away
REVOKE ALL ON FUNCTION
  public.tfai_pay_run_state(uuid, uuid),
  public.tfai_payroll_slip(uuid, uuid, bigint),
  public.tfai_payment_facts(uuid, uuid),
  public.tfai_payment_notice_spec(public.tfai_pay_period),
  public.tfai_payroll_approve_do(uuid, bigint, jsonb),
  public.tfai_payslip_zips(uuid[]),
  public.tfai_timesheet_empty_spec(uuid),
  public.tfai_system_seen(uuid, text, text, text, text),
  public.tfai_system_files(uuid, jsonb),
  public.tfai_timesheet_days(uuid, uuid, date, date),
  public.tfai_timesheet_spread(uuid, bigint, uuid, date, date),
  public.tfai_timesheet_paper_findings(public.tfai_timesheet_paper),
  public.tfai_timesheet_paper_json(public.tfai_timesheet_paper),
  public.tfai_timesheet_submit_do(uuid, bigint, jsonb),
  public.tfai_timesheet_decide_do(uuid, bigint, jsonb),
  public.tfai_payroll_check(uuid, date, date, uuid),
  public.tfai_wage_outside_gaps(uuid, integer),
  public.tfai_wage_outside_set_do(uuid, bigint, jsonb),
  public.tfai_pay_run_files(uuid, uuid),
  public.tfai_pay_runs(uuid, jsonb, uuid),
  public.tfai_payroll_more(uuid, uuid, date, date, date, jsonb),
  public.tfai_cost_item_now(uuid),
  public.tfai_cost_in_invoices(uuid, uuid),
  public.tfai_cost_double(public.tfai_cost_item),
  public.tfai_cost_item_json(public.tfai_cost_item),
  public.tfai_cost_items(uuid, public.tfai_fiscal_period),
  public.tfai_cost_totals(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_cost_sources(uuid),
  public.tfai_cost_item_documents(uuid, jsonb, date, date),
  public.tfai_cost_recheck(uuid, bigint, date[]),
  public.tfai_cost_item_open(uuid, text, date[]),
  public.tfai_cost_item_enter_do(uuid, bigint, jsonb),
  public.tfai_cost_item_review_do(uuid, bigint, jsonb),
  public.tfai_tool_payroll_approve(jsonb),
  public.tfai_tool_timesheet_submit(jsonb),
  public.tfai_tool_timesheet_decide(jsonb),
  public.tfai_tool_wage_outside_set(jsonb),
  public.tfai_tool_cost_item_enter(jsonb),
  public.tfai_tool_cost_item_review(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_payroll_approve_do(uuid, bigint, jsonb),
  public.tfai_timesheet_submit_do(uuid, bigint, jsonb),
  public.tfai_timesheet_decide_do(uuid, bigint, jsonb),
  public.tfai_wage_outside_set_do(uuid, bigint, jsonb),
  public.tfai_cost_item_enter_do(uuid, bigint, jsonb),
  public.tfai_cost_item_review_do(uuid, bigint, jsonb),
  public.tfai_tool_payroll_approve(jsonb),
  public.tfai_tool_timesheet_submit(jsonb),
  public.tfai_tool_timesheet_decide(jsonb),
  public.tfai_tool_wage_outside_set(jsonb),
  public.tfai_tool_cost_item_enter(jsonb),
  public.tfai_tool_cost_item_review(jsonb) TO tfai_app;
RESET ROLE;
UPDATE public.tfai_tool SET description = replace(description, 'as drafts, with a payslip for each employee and a summary in Google Drive.', 'as drafts, with a summary in Google Drive. The payslips follow the approval of the run.') WHERE name = 'payroll_calculate';
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 71;
UPDATE public.tfai_instance SET schema_head = 71;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
