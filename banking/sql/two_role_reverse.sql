-- Reverse of two_role_base.sql, two_role_inbox.sql, two_role_run.sql, two_role_ledger.sql, two_role_check.sql, two_role_push.sql and two_role_out.sql: the other functions as they were at schema head 61.
-- The client table, the decisions of the CPA and the to-dos are history of the companies: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_client) OR EXISTS (SELECT 1 FROM public.tfai_client_todo) OR EXISTS (SELECT 1 FROM public.tfai_invoice_mark) OR EXISTS (SELECT 1 FROM public.tfai_client_delivery) OR EXISTS (SELECT 1 FROM public.tfai_year_check) OR EXISTS (SELECT 1 FROM public.tfai_ledger_mark)
     OR EXISTS (SELECT 1 FROM public.tfai_inbox_file f WHERE f.decided_at IS NOT NULL) OR EXISTS (SELECT 1 FROM public.auth_user u WHERE u.username LIKE 'client:%')
     OR EXISTS (SELECT 1 FROM public.tfai_user_decision d JOIN public.tfai_user_decision_tool k ON k.tool = d.tool WHERE k.delivered_by = 'TWO-ROLE') THEN
    RAISE EXCEPTION 'E-CLIENT-HISTORY: clients, to-dos or decisions on files and invoices exist; the migration of the two kinds of users is not reversed';
  END IF;
END
$guard$;
UPDATE public.tfai_intake_item SET state = 'FAILED', error_code = 'E-INTAKE-NOT-ACCEPTED' WHERE state = 'HELD';
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'TWO-ROLE';
DELETE FROM public.tfai_tool WHERE name = ANY ('{client_list,device_set,client_set,inbox_list,inbox_decide,inbox_recheck,processed_list,todo_list,todo_answer,todo_add,todo_close,invoice_documents,invoice_mark,office_area_set,year_files,year_check,check_list,ledger_papers,ledger_mark}'::text[]);
DROP TRIGGER tfai_client_gone ON public.tfai_client;

DROP FUNCTION tfai_bk.push_step(jsonb, jsonb);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_agent_native_source_register(uuid, jsonb)',
$a$  PERFORM public.tfai_intake_not_private(v_cid, v_req, b -> 'native' ->> 'file_id');
  PERFORM public.tfai_inbox_require(v_cid, b -> 'native' ->> 'file_id', 'version:' || (b -> 'native' ->> 'version'));
$a$,
$a$  PERFORM public.tfai_intake_not_private(v_cid, v_req, b -> 'native' ->> 'file_id');
$a$],
    ['public.tfai_audit_to_log()',
$a$  IF NEW.actor_user_id IS NOT NULL AND NEW.action NOT LIKE 'CLIENT\_SIGNED%' AND public.tfai_is_client(NEW.actor_user_id) THEN v_line := v_line || ' By the client.'; END IF;
  IF NEW.action LIKE 'RESET\_%' OR$a$,
$a$  IF NEW.action LIKE 'RESET\_%' OR$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('CLIENT_SET', 'EVENT', false, 'Client table: code ' || coalesce(d ->> 'code', '') || coalesce(', address ' || (d ->> 'gmail'), '') || coalesce(', sign-in ' || CASE d ->> 'state' WHEN 'ACTIVE' THEN 'open' WHEN 'DISABLED' THEN 'closed' END, '') || ', limit ' || coalesce(d ->> 'limit', 'none') || '.'),
      ('CLIENT_LINKED', 'EVENT', false, 'The client signed in with this Google account for the first time.'),
      ('CLIENT_SIGNED_IN', 'EVENT', false, 'The client signed in (' || coalesce(d ->> 'used', '') || coalesce(' of ' || (d ->> 'limit'), '') || ' this month).'),
      ('CLIENT_LIMIT_REACHED', 'EVENT', false, 'The client reached the limit of the month (' || coalesce(d ->> 'limit', '') || ') and cannot sign in.'),
      ('CLIENT_TODO_ADDED', 'EVENT', false, 'New to-do for the client: ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_TODO_ANSWERED', 'EVENT', false, 'To-do answered ' || CASE d ->> 'answer' WHEN 'DONE' THEN 'as done' ELSE 'as not done' END || ': ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_TODO_SENT_BACK', 'EVENT', false, 'The CPA sent a to-do back to the client: ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_TODO_CLOSED', 'EVENT', false, 'To-do closed: ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_MAIL_SENT', 'EVENT', false, 'A reminder was sent to the client by e-mail.'),
      ('CLIENT_SHARE_ADDED', 'EVENT', false, 'The Processed folder is shared with the client, read-only.'),
      ('CLIENT_SHARE_REMOVED', 'EVENT', false, 'The share of the Processed folder with the client was taken back.'),
      ('CLIENT_COPY_MADE', 'EVENT', false, 'Report copied into the Inbox of the client: ' || coalesce(d ->> 'name', '') || '.'),
      ('INBOX_ACCEPTED', 'EVENT', false, 'The CPA accepted ' || coalesce(d ->> 'files', '0') || ' file(s) of the Inbox: ' || coalesce(d ->> 'names', '') || '.'),
      ('INBOX_REJECTED', 'EVENT', false, 'The CPA rejected ' || coalesce(d ->> 'files', '0') || ' file(s) of the Inbox: ' || coalesce(d ->> 'names', '') || '. Reason: ' || coalesce(d ->> 'reason', '')),
      ('INBOX_FILE_CHANGED', 'EVENT', false, 'A file of the Inbox changed after its decision and waits again: ' || coalesce(d ->> 'name', '') || '.'),
      ('INBOX_RECHECK', 'EVENT', false, 'A new look was asked for at a rejected file: ' || coalesce(d ->> 'name', '') || '.'),
      ('INVOICE_MARKED', 'EVENT', true, 'The CPA ' || CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'accepted' WHEN 'REJECTED' THEN 'rejected' ELSE 'asks for a corrected copy of' END || ' the invoice ' || coalesce(d ->> 'title', '') || '.' || coalesce(' Reason: ' || (d ->> 'reason'), '')),
      ('LEDGER_REPORT_MARKED', 'EVENT', true, 'The CPA ' || CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'accepted' ELSE 'asks for a correction of' END || ' the ledger report ' || coalesce(d ->> 'kind', '') || ' of ' || coalesce(d ->> 'as_of', '') || '.' || coalesce(' Reason: ' || (d ->> 'reason'), '')),
      ('YEAR_CHECKED', 'EVENT', true, 'Check of the fiscal year ' || coalesce(d ->> 'year', '') || ', ' || CASE d ->> 'what' WHEN 'INVOICES' THEN 'invoices' WHEN 'LEDGER' THEN 'ledger reports' WHEN 'PAYROLL' THEN 'payroll' ELSE 'letters of the CRA' END || ': ' || coalesce(d ->> 'compared', '0') || ' compared, ' || coalesce(d ->> 'open', '0') || ' do not agree, ' || coalesce(d ->> 'not_compared', '0') || ' could not be compared.'),
      ('YEAR_FILES_ORDERED', 'EVENT', true, CASE d ->> 'part' WHEN 'TAX' THEN 'The tax forms' ELSE 'The company reports' END || ' of the fiscal year ' || coalesce(d ->> 'year', '') || ' were ordered; ' || coalesce(d ->> 'refused', '0') || ' could not be made.'),
      ('OUTPUT_REQUESTED', 'EVENT', false, 'Report ordered: ' || coalesce(d ->> 'name', '') || '.'),
      ('WORKPAPER_CREATED', 'EVENT', false, 'Working paper started.'),
      ('PROPOSAL_CREATED', 'EVENT', false, 'Entry proposal started.'),
      ('PROPOSAL_SUBMITTED', 'EVENT', false, 'Entry proposal submitted for a decision.'),
      ('PROPOSAL_WITHDRAWN', 'EVENT', false, 'Entry proposal withdrawn.'),
      ('LINES_CLASSIFIED', 'EVENT', false, 'Bank lines sorted: ' || coalesce(d ->> 'changed', '0') || ' of ' || coalesce(d ->> 'lines', '0') || ' changed.'),
      ('LINE_CLASS_CONFIRMED', 'EVENT', true, 'The kind of a bank line was confirmed: ' || coalesce(d ->> 'class', '') || '.'),
      ('MATCH_CREATED', 'EVENT', true, 'A bank line was matched with its evidence.'),
      ('MANUAL_RECORD_CREATED', 'EVENT', true, 'A record was entered by hand.'),
      ('ACCOUNT_REGISTERED', 'EVENT', false, 'Account registered: ' || coalesce(d ->> 'kind', '') || '.'),
      ('SETTINGS_CHANGE_PROPOSED', 'EVENT', false, 'A change of the settings was entered and waits for confirmation.'),
      ('SETTINGS_CHANGE_DECLINED', 'EVENT', false, 'A change of the settings was not confirmed.'),
      ('DRIVE_ROOT_REQUESTED', 'EVENT', false, 'Drive folder named: ' || coalesce(d ->> 'role', '') || '.'),
      ('COMPANY_SETUP_REQUESTED', 'EVENT', false, 'Set-up of the company folders started.'),
      ('INTAKE_CANCELLED', 'EVENT', false, 'Reading of the Inbox stopped by the user.'),
      ('WORK_TASK_CREATED', 'EVENT', false, 'Work task ' || coalesce(d ->> 'task_no', '') || ' started: ' || coalesce(d ->> 'skill', '') || '.'),
      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_home_waits(uuid)',
$a$         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0),
    'inbox', (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING'),
    'todos', (SELECT jsonb_build_object('open', count(*) FILTER (WHERE t.state = 'OPEN'), 'answered', count(*) FILTER (WHERE t.state = 'ANSWERED')) FROM public.tfai_client_todo t WHERE t.company_id = p_company AND t.state <> 'CLOSED'))$a$,
$a$         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0))$a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$WHERE x.state = 'OPEN' AND (x.company_id = p_company OR (x.company_id IS NULL AND NOT public.tfai_is_client(p_user))) GROUP$a$,
$a$WHERE x.state = 'OPEN' AND (x.company_id = p_company OR x.company_id IS NULL) GROUP$a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$     WHERE (x.company_id = p_company OR (x.company_id IS NULL AND NOT public.tfai_is_client(p_user)))
$a$,
$a$     WHERE (x.company_id = p_company OR x.company_id IS NULL)
$a$],
    ['public.tfai_exc_view(uuid, uuid)',
$a$WHERE m.company_id = e.company_id AND m.status = 'ACTIVE' AND m.role = 'OWNER'
$a$,
$a$WHERE m.company_id = e.company_id AND m.status = 'ACTIVE'
$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$WHERE m.user_id <> p_user_id AND m.status = 'ACTIVE' AND m.role = 'OWNER')) THEN$a$,
$a$WHERE m.user_id <> p_user_id AND m.status = 'ACTIVE')) THEN$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$WHERE u.id <> p_user_id AND u.is_active AND u.username NOT LIKE 'client:%')
$a$,
$a$WHERE u.id <> p_user_id AND u.is_active)
$a$],
    ['public.tfai_reset_effect(text, text)',
$a$    WHEN p_table IN ('tfai_membership', 'tfai_client', 'tfai_client_use', 'tfai_client_share') AND p_action = 'RESET' THEN 'KEPT'$a$,
$a$    WHEN p_table = 'tfai_membership' AND p_action = 'RESET' THEN 'KEPT'$a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$  -- a deletion is confirmed with the code of the company when it has one, everything else with its legal name
  IF p ->> 'typed_name' IS DISTINCT FROM coalesce((SELECT c.code FROM public.tfai_client c WHERE r.action = 'DELETE' AND c.company_id = r.subject_company), r.legal_name) THEN$a$,
$a$  IF p ->> 'typed_name' IS DISTINCT FROM r.legal_name THEN$a$],
    ['public.tfai_cpa_documents(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$,
$a$FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to$a$],
    ['public.tfai_cpa_documents(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$,
$a$FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to$a$],
    ['public.tfai_supdoc_duplicates(uuid, public.tfai_supplier_document)',
$a$           WHERE o.company_id = p_company AND o.seq < d.seq AND o.source_id <> d.source_id AND v.basis IS NOT NULL AND NOT public.tfai_invoice_out(p_company, o.source_id)) b;$a$,
$a$           WHERE o.company_id = p_company AND o.seq < d.seq AND o.source_id <> d.source_id AND v.basis IS NOT NULL) b;$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND o.seq < d.seq AND NOT public.tfai_invoice_out(p_company, o.source_id) AND ($a$,
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND o.seq < d.seq AND ($a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND (o.issue_date, o.seq) < (d.issue_date, d.seq) AND NOT public.tfai_invoice_out(p_company, o.source_id)
$a$,
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND (o.issue_date, o.seq) < (d.issue_date, d.seq)
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE'
     WHERE NOT public.tfai_invoice_out(p_company, x.source_id)  -- rejected by the CPA, or to be sent again
     ORDER BY x.issue_date, x.seq
$a$,
$a$      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE'
     ORDER BY x.issue_date, x.seq
$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$                OR EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.state = 'REQUESTED') OR public.tfai_client_job_due()))
       OR EXISTS (SELECT 1 FROM public.tfai_client_mail m WHERE m.state = 'QUEUED' AND m.created_at > coalesce(g.desk_wake_at, '-infinity'))) THEN$a$,
$a$                OR EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.state = 'REQUESTED')))) THEN$a$],
    ['public.tfai_desk_notes()',
$a$public.tfai_log_document(e.company_id, e.event_at)$a$,
$a$'Event Log ' || to_char(e.event_at AT TIME ZONE 'America/Toronto', 'YYYY')$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$ARRAY['folders', 'notes', 'output', 'job'] END;$a$,
$a$ARRAY['folders', 'notes', 'output'] END;$a$],
    ['public.tfai_desk_ack_ok(jsonb)',
$a$60-Daily-Logs/Event Log [0-9]{4}( [A-Za-z0-9 ]{1,60})?)$'$a$,
$a$60-Daily-Logs/Event Log [0-9]{4})$'$a$],
    ['public.tfai_desk_ack_ok(jsonb)',
$a$  IF b ? 'job' THEN RETURN public.tfai_client_job_ok(b -> 'job'); END IF;
  IF b ? 'folders' THEN
$a$,
$a$  IF b ? 'folders' THEN
$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$  IF b ? 'job' THEN RETURN public.tfai_client_job_ack(p_agent, b -> 'job'); END IF;
  FOR x IN SELECT e FROM jsonb_array_elements(coalesce(b -> 'folders'$a$,
$a$  FOR x IN SELECT e FROM jsonb_array_elements(coalesce(b -> 'folders'$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  RETURN jsonb_build_object('folders', v_folders, 'notes', v_notes, 'output', v_output, 'job', CASE WHEN v_output IS NULL THEN public.tfai_client_job_next(v_ok) END,
    'later', (SELECT greatest(ceil(extract(epoch FROM min(m.not_before) - public.tfai_clock())), 60)::int FROM public.tfai_client_mail m
               WHERE m.state = 'QUEUED' AND m.tries = 0 AND m.not_before > public.tfai_clock() AND m.company_id = ANY (v_ok)), 'blocked', NULL);$a$,
$a$  RETURN jsonb_build_object('folders', v_folders, 'notes', v_notes, 'output', v_output, 'blocked', NULL);$a$],
    ['public.tfai_desk_home(uuid)',
$a$ IS DISTINCT FROM main)
                 OR EXISTS (SELECT 1 FROM public.tfai_drive_root d JOIN public.tfai_agent_binding b ON b.company_id = d.company_id AND b.status = 'ACTIVE'
                             WHERE d.role = 'PROCESSED' AND d.valid_to IS NULL AND d.chain ->> 1 IS DISTINCT FROM main
                               AND EXISTS (SELECT 1 FROM public.tfai_drive_root i WHERE i.company_id = d.company_id AND i.role = 'INBOX' AND i.valid_to IS NULL AND i.chain ->> 0 = 'SHARED_WITH_ME')) THEN 'E-OUTPUT-LAYOUT' END;$a$,
$a$ IS DISTINCT FROM main) THEN 'E-OUTPUT-LAYOUT' END;$a$],
    ['public.tfai_desk_home(uuid)',
$a$                             WHERE d.role = 'INBOX' AND d.valid_to IS NULL AND d.chain ->> 0 <> 'SHARED_WITH_ME' AND d.chain$a$,
$a$                             WHERE d.role = 'INBOX' AND d.valid_to IS NULL AND d.chain$a$],
    ['public.tfai_desk_home(uuid)',
$a$  SELECT d.chain ->> 0 INTO v_done FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL;
  IF home = 'SHARED_WITH_ME' THEN  -- the Inbox lies in the client's Drive: the company folder is the one that holds Processed
    SELECT d.chain ->> 0, d.chain ->> 1 INTO home, main FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL;
  END IF;
$a$,
$a$  SELECT d.chain ->> 0 INTO v_done FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL;
$a$],
    ['public.tfai_agent_roots(uuid, jsonb)',
$a$               WHERE d.valid_to IS NULL AND d.role = 'INBOX' AND d.chain ->> 0 <> 'SHARED_WITH_ME'
$a$,
$a$               WHERE d.valid_to IS NULL AND d.role = 'INBOX'
$a$],
    ['public.tfai_op_root_register(jsonb)',
$a$     -- the Inbox of a client is a folder of the client, shared with the Owner: Drive shows no folder above it
     OR (coalesce(p->>'parent_count', '') <> '1' AND NOT (v_role = 'INBOX' AND p->>'parent_count' = '0' AND v_chain = ARRAY['SHARED_WITH_ME'])) THEN$a$,
$a$     OR coalesce(p->>'parent_count', '') <> '1' THEN$a$],
    ['public.tfai_agent_source_register(uuid, jsonb)',
$a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || v_file, 0));
  PERFORM public.tfai_inbox_require(v_cid, v_file, v_rev);
$a$,
$a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || v_file, 0));
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$  ELSIF b ->> 'run_state' = 'DONE' THEN
    PERFORM public.tfai_inbox_end(r.id);
    PERFORM public.tfai_inbox_order_reading(v_cid);
$a$,
$a$  ELSIF b ->> 'run_state' = 'DONE' THEN
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$    v_items := v_items || (jsonb_build_object('file_id', v_file,$a$,
$a$    v_items := v_items || jsonb_build_object('file_id', v_file,$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$                   AND i.revision = v_rev))
      || coalesce((SELECT jsonb_build_object('copy_name', n) FROM public.tfai_inbox_copy_name(v_cid, public.tfai_clean_filename(it ->> 'name'), v_folder) n WHERE it ? 'name' AND NOT v_done AND NOT v_held AND n IS NOT NULL), '{}'::jsonb));
$a$,
$a$                   AND i.revision = v_rev));
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$            CASE WHEN v_done THEN 'REGISTERED' WHEN v_held THEN 'LISTED' ELSE v_step END,
            CASE WHEN v_done THEN 'SKIPPED_REGISTERED' WHEN v_held THEN 'HELD' ELSE v_state END,
            CASE WHEN v_done OR v_held THEN NULL WHEN v_state$a$,
$a$            CASE WHEN v_done THEN 'REGISTERED' ELSE v_step END,
            CASE WHEN v_done THEN 'SKIPPED_REGISTERED' ELSE v_state END,
            CASE WHEN v_done THEN NULL WHEN v_state$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$    -- a file waits until the CPA accepted it at this revision; the list itself is always read
    v_held := v_rev <> 'folder' AND NOT public.tfai_intake_gated(v_cid)
      AND NOT public.tfai_inbox_see(v_cid, v_file, v_rev, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, v_done);
    INSERT INTO public.tfai_intake_item (company_id,$a$,
$a$    INSERT INTO public.tfai_intake_item (company_id,$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$  v_done boolean;
  v_held boolean;
$a$,
$a$  v_done boolean;
$a$],
    ['public.tfai_folder_hint(text)',
$a$('form tax', 'TAX_SLIP'), ('slip tax', 'TAX_SLIP'),
             ('ledger', 'LEDGER_REPORT'), ('report wave', 'LEDGER_REPORT'), ('wave', 'LEDGER_REPORT'), ('cra', 'CRA_REPORT'), ('cra letter', 'CRA_REPORT')) k(name, kind)$a$,
$a$('form tax', 'TAX_SLIP'), ('slip tax', 'TAX_SLIP')) k(name, kind)$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  IF public.tfai_is_client(s.user_id) THEN PERFORM public.tfai_client_count(s.user_id); END IF;
$a$,
$a$  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'skill_template_list', 'instructions_get',
                                  'client_list', 'device_set', 'client_set', 'inbox_list', 'inbox_decide', 'inbox_recheck', 'processed_list', 'todo_list', 'todo_answer', 'todo_add', 'todo_close',
                                  'invoice_documents', 'invoice_mark', 'office_area_set', 'year_files', 'year_check', 'check_list', 'ledger_papers', 'ledger_mark', 'company_create', 'drive_root_request', 'log_list') THEN$a$,
$a$'skill_template_list', 'instructions_get') THEN$a$],
    ['public.tfai_api_signin_bound(jsonb, text, text, text)',
$a$BEGIN
  -- the sign-in of an AI host: a client has none
  IF public.tfai_is_client_subject(p_provider, p_subject_sha256) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CLIENT-NO-AI');
  END IF;
  IF v_code IS NOT NULL$a$,
$a$BEGIN
  IF v_code IS NOT NULL$a$],
    ['public.tfai_call_entry_mcp(jsonb, text, jsonb, jsonb)',
$a$  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
  IF public.tfai_is_client(v_uid) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CLIENT-NO-AI'); END IF;  -- an AI works for the CPA only
$a$,
$a$  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
$a$],
    ['public.tfai_call_entry_take(text, jsonb)',
$a$kind = EXCLUDED.kind, tool = EXCLUDED.tool,
$a$,
$a$kind = EXCLUDED.kind,
$a$],
    ['public.tfai_call_entry_take(text, jsonb)',
$a$(e.txid, e.user_id, e.connection_id, e.kind, e.tool, transaction_timestamp())$a$,
$a$(e.txid, e.user_id, e.connection_id, e.kind, transaction_timestamp())$a$],
    ['public.tfai_call_entry_take(text, jsonb)',
$a$(txid, user_id, connection_id, kind, tool, started_at)$a$,
$a$(txid, user_id, connection_id, kind, started_at)$a$]];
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
DROP FUNCTION public.tfai_web_session_open(jsonb, text, text, text, text);
CREATE FUNCTION public.tfai_web_session_open(p_binding jsonb, p_subject_sha256 text, p_token_sha256 text, p_csrf_sha256 text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  s jsonb;
  v_code text := public.tfai_bound_write_open(p_binding);
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  s := public.tfai_api_signin('GOOGLE', p_subject_sha256, '');
  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;
  IF coalesce(p_token_sha256, '') !~ '^[0-9a-f]{64}$' OR coalesce(p_csrf_sha256, '') !~ '^[0-9a-f]{64}$' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT');
  END IF;
  INSERT INTO public.tfai_web_session (token_sha256, user_id, connection_id, csrf_sha256, deploy_epoch, expires_at)
  VALUES (p_token_sha256, (s->>'user_id')::int, (s->>'connection_id')::uuid, p_csrf_sha256,
          (SELECT deploy_epoch FROM public.tfai_instance WHERE id = 1), clock_timestamp() + interval '8 hours');
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, (s->>'user_id')::int, 'USER', 'WEB_SESSION_OPENED', 'connection:' || (s->>'connection_id'),
          jsonb_build_object('channel', 'APP'));
  RETURN jsonb_build_object('ok', true, 'user_id', s->>'user_id');
END
$function$
;
REVOKE ALL ON FUNCTION public.tfai_web_session_open(jsonb, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_web_session_open(jsonb, text, text, text) TO tfai_app;
DROP FUNCTION
  public.tfai_tool_ledger_mark(jsonb),
  public.tfai_tool_ledger_papers(jsonb),
  public.tfai_tool_check_list(jsonb),
  public.tfai_tool_year_check(jsonb),
  public.tfai_tool_year_files(jsonb),
  public.tfai_tool_office_area_set(jsonb),
  public.tfai_tool_invoice_mark(jsonb),
  public.tfai_tool_invoice_documents(jsonb),
  public.tfai_tool_todo_close(jsonb),
  public.tfai_tool_todo_add(jsonb),
  public.tfai_tool_todo_answer(jsonb),
  public.tfai_tool_todo_list(jsonb),
  public.tfai_tool_processed_list(jsonb),
  public.tfai_tool_inbox_recheck(jsonb),
  public.tfai_tool_inbox_decide(jsonb),
  public.tfai_tool_inbox_list(jsonb),
  public.tfai_tool_client_set(jsonb),
  public.tfai_tool_device_set(jsonb),
  public.tfai_tool_client_list(jsonb),
  public.tfai_decision_subject_year_files(uuid, jsonb),
  public.tfai_push_step(jsonb, jsonb),
  public.tfai_push_news(bigint),
  public.tfai_push_set_do(bigint, jsonb),
  public.tfai_push_address_ok(text),
  public.tfai_check_list_do(uuid, bigint, jsonb),
  public.tfai_year_check_do(uuid, bigint, jsonb),
  public.tfai_year_check_json(public.tfai_year_check, boolean),
  public.tfai_check_cra(uuid, bigint, public.tfai_fiscal_period),
  public.tfai_check_cra_unread(uuid),
  public.tfai_check_payroll(uuid, public.tfai_fiscal_period),
  public.tfai_check_ledger(uuid, bigint, public.tfai_fiscal_period),
  public.tfai_check_invoice_items(public.tfai_invoice_run, boolean),
  public.tfai_decision_subject_ledger_mark(uuid, jsonb),
  public.tfai_ledger_paper_mark_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_list_do(uuid, bigint, jsonb),
  public.tfai_ledger_wrong(uuid, uuid),
  public.tfai_ledger_files_open(uuid, date, date),
  public.tfai_ledger_papers(uuid),
  public.tfai_log_document(uuid, timestamptz),
  public.tfai_client_job_ok(jsonb),
  public.tfai_client_job_ack(uuid, jsonb),
  public.tfai_client_job_next(uuid[]),
  public.tfai_client_job_due(),
  public.tfai_client_mail_due(uuid[]),
  public.tfai_client_share_due(uuid[]),
  public.tfai_client_unshare(),
  public.tfai_client_copies(uuid),
  public.tfai_year_files_do(uuid, bigint, jsonb),
  public.tfai_office_area_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_invoice_mark(uuid, jsonb),
  public.tfai_invoice_mark_do(uuid, bigint, jsonb),
  public.tfai_invoice_documents_do(uuid, bigint, jsonb),
  public.tfai_invoice_out(uuid, uuid),
  public.tfai_inbox_recheck_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_inbox(uuid, jsonb),
  public.tfai_inbox_decide_do(uuid, bigint, jsonb),
  public.tfai_processed_list_do(uuid, bigint, jsonb),
  public.tfai_inbox_list_do(uuid, bigint, jsonb),
  public.tfai_inbox_pick(uuid, jsonb),
  public.tfai_inbox_json(public.tfai_inbox_file),
  public.tfai_inbox_copy_name(uuid, text, text),
  public.tfai_inbox_order_reading(uuid),
  public.tfai_inbox_end(uuid),
  public.tfai_inbox_require(uuid, text, text),
  public.tfai_inbox_receipt(uuid, text, text),
  public.tfai_inbox_see(uuid, text, text, text, text, boolean),
  public.tfai_decision_subject_todo(uuid, jsonb),
  public.tfai_todo_close_do(uuid, bigint, jsonb),
  public.tfai_todo_add_do(uuid, bigint, jsonb),
  public.tfai_todo_answer_do(uuid, bigint, jsonb),
  public.tfai_client_todo_get(uuid, jsonb),
  public.tfai_todo_list_do(uuid, bigint, jsonb),
  public.tfai_client_todo_json(public.tfai_client_todo),
  public.tfai_client_todo_settle(uuid, bigint, text, text),
  public.tfai_client_todo_put(uuid, bigint, text, text, text, text),
  public.tfai_client_mail_queue(uuid),
  public.tfai_decision_subject_client(uuid, jsonb),
  public.tfai_client_set_do(uuid, bigint, jsonb),
  public.tfai_client_list_do(bigint),
  public.tfai_client_json(uuid),
  public.tfai_client_count(bigint),
  public.tfai_client_admit(bigint),
  public.tfai_client_link(text, text),
  public.tfai_client_gone(),
  public.tfai_client_close_account(bigint),
  public.tfai_client_month(),
  public.tfai_gmail_key(text),
  public.tfai_is_client_subject(text, text),
  public.tfai_is_client(bigint);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_push_device,tfai_year_check,tfai_ledger_mark,tfai_client_mail,tfai_client_share,tfai_client_delivery,tfai_client_copy,tfai_client_todo,tfai_invoice_mark,tfai_inbox_file,tfai_client_use,tfai_client}'::text[]);
DROP TABLE public.tfai_push_device, public.tfai_year_check, public.tfai_ledger_mark, public.tfai_client_mail, public.tfai_client_share, public.tfai_client_delivery, public.tfai_client_copy, public.tfai_client_todo, public.tfai_invoice_mark, public.tfai_inbox_file, public.tfai_client_use, public.tfai_client;
ALTER TABLE public.tfai_tool DROP COLUMN client_use;
ALTER TABLE public.tfai_call_verified DROP COLUMN tool;
ALTER TABLE public.tfai_intake_item DROP CONSTRAINT tfai_intake_item_state_check;
ALTER TABLE public.tfai_intake_item ADD CONSTRAINT tfai_intake_item_state_check CHECK (state IN ('PENDING', 'DONE', 'FAILED', 'SKIPPED_REGISTERED'));
REVOKE INSERT (username, email, password, first_name, last_name, is_active, is_staff, is_superuser, date_joined) ON public.auth_user FROM tfai_svc;
REVOKE UPDATE (revoked_at) ON public.tfai_web_session FROM tfai_svc;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 61;
UPDATE public.tfai_instance SET schema_head = 61;
