-- Reverse of pay_base.sql, pay_run.sql and pay_out.sql: the other direction of the same pairs, then the functions and tables.
-- Timesheets, answers and costs that were entered are history: with one row of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_timesheet_paper) OR EXISTS (SELECT 1 FROM public.tfai_wage_outside) OR EXISTS (SELECT 1 FROM public.tfai_cost_item) THEN
    RAISE EXCEPTION 'E-PAY-HISTORY: timesheets, answers or costs were entered; the migration of the pay runs is not reversed';
  END IF;
END
$guard$;
RESET ROLE;

DELETE FROM public.tfai_user_decision_tool WHERE tool = ANY ('{cost_item_enter,cost_item_review,payroll_approve,timesheet_decide,timesheet_submit,wage_outside_set}');
DELETE FROM public.tfai_tool WHERE name = ANY ('{cost_item_enter,cost_item_review,payroll_approve,timesheet_decide,timesheet_submit,wage_outside_set}');

UPDATE public.tfai_tool SET description = replace(description, 'as drafts, with a summary in Google Drive. The payslips follow the approval of the run.', 'as drafts, with a payslip for each employee and a summary in Google Drive.') WHERE name = 'payroll_calculate';
SET LOCAL ROLE tfai_svc;
UPDATE public.tfai_output SET folder = '30-Processed/' || year_name || '/Payroll' WHERE report = 'PAYSLIP' AND state = 'REQUESTED' AND folder LIKE 'Inbox/%';
SET LOCAL ROLE tfai_bk_owner;
DELETE FROM public.tfai_system_file;
DELETE FROM public.tfai_output WHERE report IN ('PAYSLIP_ZIP', 'PAYMENT_NOTICE', 'TIMESHEET_EMPTY');
DELETE FROM public.tfai_drive_folder WHERE path = 'Inbox' OR path LIKE 'Inbox/%';
RESET ROLE;


GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('PAYSLIP', '', 'Pay slip', 'Inbox/YYYY/26-Timesheet-Payroll/Pay-Slips', '{PDF}', 'EVENT', ''),
    ('PAYSLIP_ZIP', '', 'Pay slips', '50-Corp-Reports/YYYY/Payroll', '{ZIP}', 'EVENT', ''),
    ('PAYMENT_NOTICE', '', 'Payment notice', '50-Corp-Reports/YYYY/Payroll', '{PDF}', 'EVENT', ''),
    ('TIMESHEET_EMPTY', '', 'Timesheet form', '50-Corp-Reports/YYYY/Payroll', '{XLSX}', 'EVENT', ''),
$a$,
$a$    ('PAYSLIP', '', 'Pay slip', '30-Processed/YYYY/Payroll', '{PDF}', 'EVENT', ''),
$a$],
    ['public.tfai_payroll_calculate_do(uuid,bigint,jsonb)',
$a$    -- the pay slip is written when a person approved the pay run
$a$,
$a$    PERFORM public.tfai_output_order(p_company, p_user, 'PAYSLIP', public.tfai_payroll_fiscal_year(p_company, t.pay_date), e.code || ' ' || t.start_date || ' to ' || t.end_date, public.tfai_payslip_spec(l, t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
$a$],
    ['public.tfai_payroll_settle(uuid,uuid,integer,bigint)',
$a$SET state = 'FINAL', final_at = public.tfai_clock() WHERE company_id = p_company AND id = r.id;
    PERFORM public.tfai_payroll_slip(p_company, r.id, p_user);
$a$,
$a$SET state = 'FINAL', final_at = public.tfai_clock() WHERE company_id = p_company AND id = r.id;
$a$],
    ['public.tfai_payslip_spec(public.tfai_pay_line,public.tfai_pay_period)',
$a$Final since the approval of the pay run.$a$,
$a$Final when this pay slip is back in the folder Timesheet-Payroll.$a$],
    ['public.tfai_payroll_period_open_do(uuid,bigint,jsonb)',
$a$  IF v_n > 0 THEN
    PERFORM public.tfai_output_order(p_company, p_user, 'TIMESHEET_EMPTY', public.tfai_payroll_fiscal_year(p_company, t.pay_date), '', public.tfai_timesheet_empty_spec(p_company), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
    FOR e IN SELECT DISTINCT x.employee_id FROM public.tfai_timesheet_paper x WHERE x.company_id = p_company AND x.state = 'CONFIRMED' AND x.from_date <= t.end_date AND x.to_date >= t.start_date LOOP
      PERFORM public.tfai_timesheet_spread(p_company, p_user, e.employee_id, t.start_date, t.end_date);  -- timesheets confirmed before the period was opened
    END LOOP;
    PERFORM public.tfai_audit($a$,
$a$  IF v_n > 0 THEN
    PERFORM public.tfai_audit($a$],
    ['public.tfai_payroll_entry_plan_do(uuid,bigint,jsonb)',
$a$'lines', v_lines, 'source_ids', coalesce(v_src, '[]'::jsonb))$a$,
$a$'lines', v_lines, 'source_ids', v_src)$a$],
    ['public.tfai_payroll_entry_plan_do(uuid,bigint,jsonb)',
$a$AND g.source_id IS NOT NULL
    UNION SELECT d.source_id::text FROM public.tfai_timesheet s CROSS JOIN LATERAL public.tfai_timesheet_days(p_company, s.employee_id, t.start_date, t.end_date) d WHERE s.company_id = p_company AND s.period_id = t.id) x WHERE x.s IS NOT NULL;$a$,
$a$AND g.source_id IS NOT NULL) x;$a$],
    ['public.tfai_proposal_problems(uuid)',
$a$AND jsonb_array_length(v.content->'source_ids') = 0
     AND NOT EXISTS (SELECT 1 FROM public.tfai_payroll_proposal k WHERE k.company_id = pr.company_id AND k.proposal_id = pr.id) THEN  -- the approved pay run is its evidence$a$,
$a$AND jsonb_array_length(v.content->'source_ids') = 0 THEN$a$],
    ['public.tfai_payroll_status_do(uuid,bigint,jsonb)',
$a$AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = r.id)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_paper g WHERE g.company_id = p_company AND g.source_id = r.id)
$a$,
$a$AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = r.id)
$a$],
    ['public.tfai_payroll_status_do(uuid,bigint,jsonb)',
$a$    'periods', public.tfai_pay_runs(p_company, v_periods, v_one), 'remittances', v_remit) || public.tfai_payroll_more(p_company, v_one, v_from, v_to, v_today, m)
$a$,
$a$    'periods', v_periods, 'remittances', v_remit, 'open', m)
$a$],
    ['public.tfai_desk_folders(uuid[],text)',
$a$    ELSIF w.up = 'Inbox' THEN
      v_parent := (SELECT d.folder_id FROM public.tfai_drive_root d WHERE d.company_id = w.cid AND d.role = 'INBOX' AND d.valid_to IS NULL);
    ELSIF w.up = '30-Processed' THEN
$a$,
$a$    ELSIF w.up = '30-Processed' THEN
$a$],
    ['public.tfai_desk_folders(uuid[],text)',
$a$    CONTINUE WHEN w.path IN ('30-Processed', 'Inbox');  -- the registered folders: they are there already$a$,
$a$    CONTINUE WHEN w.path = '30-Processed';  -- the registered folder: it is there already$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$AND o.folder NOT LIKE '90-Archive%' AND o.folder NOT LIKE 'Inbox/%' THEN jsonb_build_object('output_id', v_old.id,$a$,
$a$AND o.folder NOT LIKE '90-Archive%' THEN jsonb_build_object('output_id', v_old.id,$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  PERFORM public.tfai_cpa_step(v_ok);  -- WP-16: papers, then the index, then the ZIP files
  PERFORM public.tfai_payslip_zips(v_ok);  -- the pay slips of an approved run in one ZIP file$a$,
$a$  PERFORM public.tfai_cpa_step(v_ok);  -- WP-16: papers, then the index, then the ZIP files$a$],
    ['public.tfai_agent_desk_ack(uuid,jsonb)',
$a$CASE WHEN o.year_name = '' OR o.folder LIKE '90-Archive%' OR o.folder LIKE 'Inbox/%' THEN 'KEPT'$a$,
$a$CASE WHEN o.year_name = '' OR o.folder LIKE '90-Archive%' THEN 'KEPT'$a$],
    ['public.tfai_agent_intake_progress(uuid,jsonb)',
$a$      AND CASE WHEN NOT v_done AND public.tfai_system_seen(v_cid, v_file, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, it ->> 'sha256') THEN true  -- a pay slip of the system: never read, never copied
               ELSE NOT public.tfai_inbox_see(v_cid, v_file, v_rev, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, v_done) END;$a$,
$a$      AND NOT public.tfai_inbox_see(v_cid, v_file, v_rev, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, v_done);$a$],
    ['public.tfai_agent_intake_progress(uuid,jsonb)',
$a$'folder', 'step', 'state', 'error_code', 'sha256'))
       OR (it ? 'sha256' AND coalesce(it ->> 'sha256', '') !~ '^[0-9a-f]{64}$') THEN$a$,
$a$'folder', 'step', 'state', 'error_code')) THEN$a$],
    ['public.tfai_inbox_list_do(uuid,bigint,jsonb)',
$a$    'mail', public.tfai_mail_json(p_company), 'system', public.tfai_system_files(p_company, p),$a$,
$a$    'mail', public.tfai_mail_json(p_company),$a$],
    ['public.tfai_cost_documents(uuid,jsonb,date,date)',
$a$  END LOOP;
  RETURN QUERY SELECT * FROM public.tfai_cost_item_documents(p_company, p_docs, p_from, p_to);
END
$a$,
$a$  END LOOP;
END
$a$],
    ['public.tfai_cost_list_do(uuid,bigint,jsonb)',
$a$  v_docs jsonb;
  v_items jsonb;
$a$,
$a$  v_docs jsonb;
$a$],
    ['public.tfai_cost_list_do(uuid,bigint,jsonb)',
$a$WHERE d ->> 'use' IS NOT NULL);
  v_items := public.tfai_cost_items(p_company, per);
$a$,
$a$WHERE d ->> 'use' IS NOT NULL);
$a$],
    ['public.tfai_cost_list_do(uuid,bigint,jsonb)',
$a$'documents', v_docs, 'items', v_items, 'totals', public.tfai_cost_totals(p_company, per, r.result), 'receipts', public.tfai_cost_sources(p_company), 'originals', public.tfai_originals(p_company, v_docs || v_items) ||$a$,
$a$'documents', v_docs, 'originals', public.tfai_originals(p_company, v_docs) ||$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
  -- a cost that was entered with the same document counts with the invoice or by itself, never twice: its years are checked again as well
  PERFORM public.tfai_cost_recheck(p_company, p_user, ARRAY(SELECT i.issued_on FROM public.tfai_cost_item_now(p_company) i WHERE i.source_id = v_source AND i.state = 'ACCEPTED'));
$a$,
$a$    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
$a$],
    ['public.tfai_report_t4_drafts(uuid,integer,public.tfai_fiscal_period)',
$a$  v_open := v_open || coalesce((SELECT jsonb_agg(jsonb_build_array('Pay', g.code, CASE g.answer WHEN 'SOME' THEN 'Wages of the year were paid outside this system and are not in this draft: enter the opening figures'
    ELSE 'Was a wage of the year paid outside this system before ' || g.first_pay || '? The question is not answered, and such a wage is not in this draft' END) ORDER BY g.code) FROM public.tfai_wage_outside_gaps(p_company, p_year) g), '[]'::jsonb);
  SELECT coalesce(sum(r.paid), 0) INTO v_paid FROM public.tfai_payroll_remit(p_company, p_year) r;
$a$,
$a$  SELECT coalesce(sum(r.paid), 0) INTO v_paid FROM public.tfai_payroll_remit(p_company, p_year) r;
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'early_row_answer', 'line_answer', 'payroll_approve', 'timesheet_submit', 'timesheet_decide', 'wage_outside_set', 'cost_item_enter', 'cost_item_review', $a$,
$a$'early_row_answer', 'line_answer', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('PAY_RUN_APPROVED', 'EVENT', true, 'Pay run approved, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || ': ' || coalesce(d ->> 'pay_slips', '0') || ' pay slips.'),
    ('TIMESHEET_SUBMITTED', 'EVENT', false, 'Timesheet recorded for ' || coalesce(d ->> 'code', '') || ', ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
    ('TIMESHEET_PAPER_CONFIRMED', 'EVENT', true, 'Timesheet confirmed, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
    ('TIMESHEET_PAPER_REFUSED', 'EVENT', true, 'Timesheet refused, ' || coalesce(d ->> 'from', '') || ' to ' || coalesce(d ->> 'to', '') || '.'),
    ('WAGE_OUTSIDE_SET', 'EVENT', true, 'Wages paid outside this system: ' || CASE d ->> 'answer' WHEN 'SOME' THEN 'yes' ELSE 'none' END || '.'),
    ('COST_ITEM_ENTERED', 'EVENT', false, 'Office or vehicle cost entered: ' || lower(replace(coalesce(d ->> 'use', ''), '_', ' ')) || ', ' || coalesce(d ->> 'date', '') || '.'),
    ('COST_ITEM_ACCEPTED', 'EVENT', true, 'Office or vehicle cost accepted: ' || lower(replace(coalesce(d ->> 'use', ''), '_', ' ')) || ', ' || coalesce(d ->> 'date', '') || '.'),
    ('COST_ITEM_REJECTED', 'EVENT', true, 'Office or vehicle cost rejected: ' || lower(replace(coalesce(d ->> 'use', ''), '_', ' ')) || ', ' || coalesce(d ->> 'date', '') || '.'),
      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$]];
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
  public.tfai_tool_cost_item_review(jsonb),
  public.tfai_tool_cost_item_enter(jsonb),
  public.tfai_tool_wage_outside_set(jsonb),
  public.tfai_tool_timesheet_decide(jsonb),
  public.tfai_tool_timesheet_submit(jsonb),
  public.tfai_tool_payroll_approve(jsonb),
  public.tfai_cost_item_review_do(uuid, bigint, jsonb),
  public.tfai_cost_item_enter_do(uuid, bigint, jsonb),
  public.tfai_cost_item_open(uuid, text, date[]),
  public.tfai_cost_recheck(uuid, bigint, date[]),
  public.tfai_cost_item_documents(uuid, jsonb, date, date),
  public.tfai_cost_sources(uuid),
  public.tfai_cost_totals(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_cost_items(uuid, public.tfai_fiscal_period),
  public.tfai_cost_item_json(public.tfai_cost_item),
  public.tfai_cost_double(public.tfai_cost_item),
  public.tfai_cost_in_invoices(uuid, uuid),
  public.tfai_cost_item_now(uuid),
  public.tfai_payroll_more(uuid, uuid, date, date, date, jsonb),
  public.tfai_pay_runs(uuid, jsonb, uuid),
  public.tfai_pay_run_files(uuid, uuid),
  public.tfai_wage_outside_set_do(uuid, bigint, jsonb),
  public.tfai_wage_outside_gaps(uuid, integer),
  public.tfai_payroll_check(uuid, date, date, uuid),
  public.tfai_timesheet_decide_do(uuid, bigint, jsonb),
  public.tfai_timesheet_submit_do(uuid, bigint, jsonb),
  public.tfai_timesheet_paper_json(public.tfai_timesheet_paper),
  public.tfai_timesheet_paper_findings(public.tfai_timesheet_paper),
  public.tfai_timesheet_spread(uuid, bigint, uuid, date, date),
  public.tfai_timesheet_days(uuid, uuid, date, date),
  public.tfai_system_files(uuid, jsonb),
  public.tfai_system_seen(uuid, text, text, text, text),
  public.tfai_timesheet_empty_spec(uuid),
  public.tfai_payslip_zips(uuid[]),
  public.tfai_payroll_approve_do(uuid, bigint, jsonb),
  public.tfai_payment_notice_spec(public.tfai_pay_period),
  public.tfai_payment_facts(uuid, uuid),
  public.tfai_payroll_slip(uuid, uuid, bigint),
  public.tfai_pay_run_state(uuid, uuid);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_system_file,tfai_timesheet_paper,tfai_wage_outside,tfai_cost_item}');
DROP TABLE public.tfai_cost_item, public.tfai_wage_outside, public.tfai_timesheet_paper, public.tfai_system_file;

DROP POLICY tfai_payroll_proposal_app_select ON public.tfai_payroll_proposal;
REVOKE SELECT (company_id, proposal_id) ON public.tfai_payroll_proposal FROM tfai_app;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 70;
UPDATE public.tfai_instance SET schema_head = 70;
