-- The two kinds of users in the functions that were there before (the gate of every call is in two_role_call.sql): the sign-in, the agent, the invoices, the reset, the log. Then
-- the tools, what of them a client may use, and the schema head.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- Each piece replaces one place of the function as it is at schema head 61; a place that is not there exactly once stops the migration.
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_call_entry_take(text, jsonb)',
$a$(txid, user_id, connection_id, kind, started_at)$a$,
$a$(txid, user_id, connection_id, kind, tool, started_at)$a$],
    ['public.tfai_call_entry_take(text, jsonb)',
$a$(e.txid, e.user_id, e.connection_id, e.kind, transaction_timestamp())$a$,
$a$(e.txid, e.user_id, e.connection_id, e.kind, e.tool, transaction_timestamp())$a$],
    ['public.tfai_call_entry_take(text, jsonb)',
$a$kind = EXCLUDED.kind,
$a$,
$a$kind = EXCLUDED.kind, tool = EXCLUDED.tool,
$a$],
    ['public.tfai_call_entry_mcp(jsonb, text, jsonb, jsonb)',
$a$  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
$a$,
$a$  IF v_uid IS NULL THEN RETURN jsonb_build_object('ok', false, 'code', 'E-AUTH-REQUIRED'); END IF;
  IF public.tfai_is_client(v_uid) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CLIENT-NO-AI'); END IF;  -- an AI works for the CPA only
$a$],
    ['public.tfai_api_signin_bound(jsonb, text, text, text)',
$a$BEGIN
  IF v_code IS NOT NULL$a$,
$a$BEGIN
  -- the sign-in of an AI host: a client has none
  IF public.tfai_is_client_subject(p_provider, p_subject_sha256) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-CLIENT-NO-AI');
  END IF;
  IF v_code IS NOT NULL$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'skill_template_list', 'instructions_get') THEN$a$,
$a$'skill_template_list', 'instructions_get',
                                  'client_list', 'device_set', 'client_set', 'inbox_list', 'inbox_decide', 'inbox_recheck', 'processed_list', 'todo_list', 'todo_answer', 'todo_add', 'todo_close',
                                  'invoice_documents', 'invoice_mark', 'office_area_set', 'year_files', 'year_check', 'check_list', 'ledger_papers', 'ledger_mark', 'company_create', 'drive_root_request', 'log_list') THEN$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
$a$,
$a$  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  IF public.tfai_is_client(s.user_id) THEN PERFORM public.tfai_client_count(s.user_id); END IF;
$a$],
    ['public.tfai_folder_hint(text)',
$a$('form tax', 'TAX_SLIP'), ('slip tax', 'TAX_SLIP')) k(name, kind)$a$,
$a$('form tax', 'TAX_SLIP'), ('slip tax', 'TAX_SLIP'),
             ('ledger', 'LEDGER_REPORT'), ('report wave', 'LEDGER_REPORT'), ('wave', 'LEDGER_REPORT'), ('cra', 'CRA_REPORT'), ('cra letter', 'CRA_REPORT')) k(name, kind)$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$  v_done boolean;
$a$,
$a$  v_done boolean;
  v_held boolean;
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$    INSERT INTO public.tfai_intake_item (company_id,$a$,
$a$    -- a file waits until the CPA accepted it at this revision; the list itself is always read
    v_held := v_rev <> 'folder' AND NOT public.tfai_intake_gated(v_cid)
      AND NOT public.tfai_inbox_see(v_cid, v_file, v_rev, CASE WHEN it ? 'name' THEN public.tfai_clean_filename(it ->> 'name') END, v_folder, v_done);
    INSERT INTO public.tfai_intake_item (company_id,$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$            CASE WHEN v_done THEN 'REGISTERED' ELSE v_step END,
            CASE WHEN v_done THEN 'SKIPPED_REGISTERED' ELSE v_state END,
            CASE WHEN v_done THEN NULL WHEN v_state$a$,
$a$            CASE WHEN v_done THEN 'REGISTERED' WHEN v_held THEN 'LISTED' ELSE v_step END,
            CASE WHEN v_done THEN 'SKIPPED_REGISTERED' WHEN v_held THEN 'HELD' ELSE v_state END,
            CASE WHEN v_done OR v_held THEN NULL WHEN v_state$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$                   AND i.revision = v_rev));
$a$,
$a$                   AND i.revision = v_rev))
      || coalesce((SELECT jsonb_build_object('copy_name', n) FROM public.tfai_inbox_copy_name(v_cid, public.tfai_clean_filename(it ->> 'name'), v_folder) n WHERE it ? 'name' AND NOT v_done AND NOT v_held AND n IS NOT NULL), '{}'::jsonb));
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$    v_items := v_items || jsonb_build_object('file_id', v_file,$a$,
$a$    v_items := v_items || (jsonb_build_object('file_id', v_file,$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$  ELSIF b ->> 'run_state' = 'DONE' THEN
$a$,
$a$  ELSIF b ->> 'run_state' = 'DONE' THEN
    PERFORM public.tfai_inbox_end(r.id);
    PERFORM public.tfai_inbox_order_reading(v_cid);
$a$],
    ['public.tfai_agent_source_register(uuid, jsonb)',
$a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || v_file, 0));
$a$,
$a$  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-file:' || v_cid || ':' || v_file, 0));
  PERFORM public.tfai_inbox_require(v_cid, v_file, v_rev);
$a$],
    ['public.tfai_op_root_register(jsonb)',
$a$     OR coalesce(p->>'parent_count', '') <> '1' THEN$a$,
$a$     -- the Inbox of a client is a folder of the client, shared with the Owner: Drive shows no folder above it
     OR (coalesce(p->>'parent_count', '') <> '1' AND NOT (v_role = 'INBOX' AND p->>'parent_count' = '0' AND v_chain = ARRAY['SHARED_WITH_ME'])) THEN$a$],
    ['public.tfai_agent_roots(uuid, jsonb)',
$a$               WHERE d.valid_to IS NULL AND d.role = 'INBOX'
$a$,
$a$               WHERE d.valid_to IS NULL AND d.role = 'INBOX' AND d.chain ->> 0 <> 'SHARED_WITH_ME'
$a$],
    ['public.tfai_desk_home(uuid)',
$a$  SELECT d.chain ->> 0 INTO v_done FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL;
$a$,
$a$  SELECT d.chain ->> 0 INTO v_done FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL;
  IF home = 'SHARED_WITH_ME' THEN  -- the Inbox lies in the client's Drive: the company folder is the one that holds Processed
    SELECT d.chain ->> 0, d.chain ->> 1 INTO home, main FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL;
  END IF;
$a$],
    ['public.tfai_desk_home(uuid)',
$a$                             WHERE d.role = 'INBOX' AND d.valid_to IS NULL AND d.chain$a$,
$a$                             WHERE d.role = 'INBOX' AND d.valid_to IS NULL AND d.chain ->> 0 <> 'SHARED_WITH_ME' AND d.chain$a$],
    ['public.tfai_desk_home(uuid)',
$a$ IS DISTINCT FROM main) THEN 'E-OUTPUT-LAYOUT' END;$a$,
$a$ IS DISTINCT FROM main)
                 OR EXISTS (SELECT 1 FROM public.tfai_drive_root d JOIN public.tfai_agent_binding b ON b.company_id = d.company_id AND b.status = 'ACTIVE'
                             WHERE d.role = 'PROCESSED' AND d.valid_to IS NULL AND d.chain ->> 1 IS DISTINCT FROM main
                               AND EXISTS (SELECT 1 FROM public.tfai_drive_root i WHERE i.company_id = d.company_id AND i.role = 'INBOX' AND i.valid_to IS NULL AND i.chain ->> 0 = 'SHARED_WITH_ME')) THEN 'E-OUTPUT-LAYOUT' END;$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  RETURN jsonb_build_object('folders', v_folders, 'notes', v_notes, 'output', v_output, 'blocked', NULL);$a$,
$a$  RETURN jsonb_build_object('folders', v_folders, 'notes', v_notes, 'output', v_output, 'job', CASE WHEN v_output IS NULL THEN public.tfai_client_job_next(v_ok) END,
    'later', (SELECT greatest(ceil(extract(epoch FROM min(m.not_before) - public.tfai_clock())), 60)::int FROM public.tfai_client_mail m
               WHERE m.state = 'QUEUED' AND m.tries = 0 AND m.not_before > public.tfai_clock() AND m.company_id = ANY (v_ok)), 'blocked', NULL);$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$  FOR x IN SELECT e FROM jsonb_array_elements(coalesce(b -> 'folders'$a$,
$a$  IF b ? 'job' THEN RETURN public.tfai_client_job_ack(p_agent, b -> 'job'); END IF;
  FOR x IN SELECT e FROM jsonb_array_elements(coalesce(b -> 'folders'$a$],
    ['public.tfai_desk_ack_ok(jsonb)',
$a$  IF b ? 'folders' THEN
$a$,
$a$  IF b ? 'job' THEN RETURN public.tfai_client_job_ok(b -> 'job'); END IF;
  IF b ? 'folders' THEN
$a$],
    ['public.tfai_desk_ack_ok(jsonb)',
$a$60-Daily-Logs/Event Log [0-9]{4})$'$a$,
$a$60-Daily-Logs/Event Log [0-9]{4}( [A-Za-z0-9 ]{1,60})?)$'$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$ARRAY['folders', 'notes', 'output'] END;$a$,
$a$ARRAY['folders', 'notes', 'output', 'job'] END;$a$],
    ['public.tfai_desk_notes()',
$a$'Event Log ' || to_char(e.event_at AT TIME ZONE 'America/Toronto', 'YYYY')$a$,
$a$public.tfai_log_document(e.company_id, e.event_at)$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$                OR EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.state = 'REQUESTED')))) THEN$a$,
$a$                OR EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.state = 'REQUESTED') OR public.tfai_client_job_due()))
       OR EXISTS (SELECT 1 FROM public.tfai_client_mail m WHERE m.state = 'QUEUED' AND m.created_at > coalesce(g.desk_wake_at, '-infinity'))) THEN$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE'
     ORDER BY x.issue_date, x.seq
$a$,
$a$      JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = x.record_id AND r.state = 'ACTIVE'
     WHERE NOT public.tfai_invoice_out(p_company, x.source_id)  -- rejected by the CPA, or to be sent again
     ORDER BY x.issue_date, x.seq
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND (o.issue_date, o.seq) < (d.issue_date, d.seq)
$a$,
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND (o.issue_date, o.seq) < (d.issue_date, d.seq) AND NOT public.tfai_invoice_out(p_company, o.source_id)
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND o.seq < d.seq AND ($a$,
$a$       WHERE o.company_id = p_company AND o.source_id <> d.source_id AND o.seq < d.seq AND NOT public.tfai_invoice_out(p_company, o.source_id) AND ($a$],
    ['public.tfai_supdoc_duplicates(uuid, public.tfai_supplier_document)',
$a$           WHERE o.company_id = p_company AND o.seq < d.seq AND o.source_id <> d.source_id AND v.basis IS NOT NULL) b;$a$,
$a$           WHERE o.company_id = p_company AND o.seq < d.seq AND o.source_id <> d.source_id AND v.basis IS NOT NULL AND NOT public.tfai_invoice_out(p_company, o.source_id)) b;$a$],
    ['public.tfai_cpa_documents(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to$a$,
$a$FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$],
    ['public.tfai_cpa_documents(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to$a$,
$a$FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to AND NOT public.tfai_invoice_out(p_company, x.source_id)$a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$  IF p ->> 'typed_name' IS DISTINCT FROM r.legal_name THEN$a$,
$a$  -- a deletion is confirmed with the code of the company when it has one, everything else with its legal name
  IF p ->> 'typed_name' IS DISTINCT FROM coalesce((SELECT c.code FROM public.tfai_client c WHERE r.action = 'DELETE' AND c.company_id = r.subject_company), r.legal_name) THEN$a$],
    ['public.tfai_reset_effect(text, text)',
$a$    WHEN p_table = 'tfai_membership' AND p_action = 'RESET' THEN 'KEPT'$a$,
$a$    WHEN p_table IN ('tfai_membership', 'tfai_client', 'tfai_client_use', 'tfai_client_share') AND p_action = 'RESET' THEN 'KEPT'$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$WHERE u.id <> p_user_id AND u.is_active)
$a$,
$a$WHERE u.id <> p_user_id AND u.is_active AND u.username NOT LIKE 'client:%')
$a$],
    ['public.tfai_op_set_account_active(bigint, boolean)',
$a$WHERE m.user_id <> p_user_id AND m.status = 'ACTIVE')) THEN$a$,
$a$WHERE m.user_id <> p_user_id AND m.status = 'ACTIVE' AND m.role = 'OWNER')) THEN$a$],
    ['public.tfai_exc_view(uuid, uuid)',
$a$WHERE m.company_id = e.company_id AND m.status = 'ACTIVE'
$a$,
$a$WHERE m.company_id = e.company_id AND m.status = 'ACTIVE' AND m.role = 'OWNER'
$a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$     WHERE (x.company_id = p_company OR x.company_id IS NULL)
$a$,
$a$     WHERE (x.company_id = p_company OR (x.company_id IS NULL AND NOT public.tfai_is_client(p_user)))
$a$],
    ['public.tfai_log_list_do(uuid, bigint, jsonb)',
$a$WHERE x.state = 'OPEN' AND (x.company_id = p_company OR x.company_id IS NULL) GROUP$a$,
$a$WHERE x.state = 'OPEN' AND (x.company_id = p_company OR (x.company_id IS NULL AND NOT public.tfai_is_client(p_user))) GROUP$a$],
    ['public.tfai_home_waits(uuid)',
$a$         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0))$a$,
$a$         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0),
    'inbox', (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING'),
    'todos', (SELECT jsonb_build_object('open', count(*) FILTER (WHERE t.state = 'OPEN'), 'answered', count(*) FILTER (WHERE t.state = 'ANSWERED')) FROM public.tfai_client_todo t WHERE t.company_id = p_company AND t.state <> 'CLOSED'))$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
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
      ('INVOICES_ANSWERED', 'EVENT', true,$a$],
    ['public.tfai_audit_to_log()',
$a$  IF NEW.action LIKE 'RESET\_%' OR$a$,
$a$  IF NEW.actor_user_id IS NOT NULL AND NEW.action NOT LIKE 'CLIENT\_SIGNED%' AND public.tfai_is_client(NEW.actor_user_id) THEN v_line := v_line || ' By the client.'; END IF;
  IF NEW.action LIKE 'RESET\_%' OR$a$],
    ['public.tfai_agent_native_source_register(uuid, jsonb)',
$a$  PERFORM public.tfai_intake_not_private(v_cid, v_req, b -> 'native' ->> 'file_id');
$a$,
$a$  PERFORM public.tfai_intake_not_private(v_cid, v_req, b -> 'native' ->> 'file_id');
  PERFORM public.tfai_inbox_require(v_cid, b -> 'native' ->> 'file_id', 'version:' || (b -> 'native' ->> 'version'));
$a$]];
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

CREATE FUNCTION public.tfai_decision_subject_year_files(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('delivery', (SELECT to_jsonb(d) FROM public.tfai_client_delivery d WHERE d.company_id = p_company AND d.fiscal_year::text = p ->> 'fiscal_year')) $fn$;

-- the client table: every company of the Owner, without a company selected
CREATE FUNCTION public.tfai_tool_client_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_client_list_do(public.tfai_ctx_user_id()) $fn$;

-- the user's own device, without a company
CREATE FUNCTION public.tfai_tool_device_set(p jsonb) RETURNS jsonb
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_push_set_do(public.tfai_ctx_user_id(), p) $fn$;

CREATE FUNCTION public.tfai_tool_client_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  v := public.tfai_user_act('client_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_client_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_inbox_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_inbox_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_inbox_decide(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('inbox_decide', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_inbox_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_inbox_recheck(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_inbox_recheck_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_processed_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_processed_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_todo_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_todo_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_todo_answer(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_todo_answer_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_todo_add(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('todo_add', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_todo_add_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_todo_close(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('todo_close', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_todo_close_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_invoice_documents(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_invoice_documents_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_invoice_mark(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('invoice_mark', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_invoice_mark_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_office_area_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_office_area_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_year_files(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  v := public.tfai_user_act('year_files', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_year_files_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_year_check(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_year_check_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_check_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_check_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_papers(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_ledger_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_mark(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('ledger_mark', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_ledger_paper_mark_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

REVOKE ALL ON FUNCTION
  public.tfai_is_client(bigint),
  public.tfai_is_client_subject(text, text),
  public.tfai_gmail_key(text),
  public.tfai_client_month(),
  public.tfai_client_close_account(bigint),
  public.tfai_client_gone(),
  public.tfai_client_link(text, text),
  public.tfai_client_admit(bigint),
  public.tfai_client_count(bigint),
  public.tfai_web_session_open(jsonb, text, text, text, text),
  public.tfai_client_json(uuid),
  public.tfai_client_list_do(bigint),
  public.tfai_client_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_client(uuid, jsonb),
  public.tfai_client_mail_queue(uuid),
  public.tfai_client_todo_put(uuid, bigint, text, text, text, text),
  public.tfai_client_todo_settle(uuid, bigint, text, text),
  public.tfai_client_todo_json(public.tfai_client_todo),
  public.tfai_todo_list_do(uuid, bigint, jsonb),
  public.tfai_client_todo_get(uuid, jsonb),
  public.tfai_todo_answer_do(uuid, bigint, jsonb),
  public.tfai_todo_add_do(uuid, bigint, jsonb),
  public.tfai_todo_close_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_todo(uuid, jsonb),
  public.tfai_inbox_see(uuid, text, text, text, text, boolean),
  public.tfai_inbox_receipt(uuid, text, text),
  public.tfai_inbox_require(uuid, text, text),
  public.tfai_inbox_end(uuid),
  public.tfai_inbox_order_reading(uuid),
  public.tfai_inbox_copy_name(uuid, text, text),
  public.tfai_inbox_json(public.tfai_inbox_file),
  public.tfai_inbox_pick(uuid, jsonb),
  public.tfai_inbox_list_do(uuid, bigint, jsonb),
  public.tfai_processed_list_do(uuid, bigint, jsonb),
  public.tfai_inbox_decide_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_inbox(uuid, jsonb),
  public.tfai_inbox_recheck_do(uuid, bigint, jsonb),
  public.tfai_invoice_out(uuid, uuid),
  public.tfai_invoice_documents_do(uuid, bigint, jsonb),
  public.tfai_invoice_mark_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_invoice_mark(uuid, jsonb),
  public.tfai_office_area_set_do(uuid, bigint, jsonb),
  public.tfai_year_files_do(uuid, bigint, jsonb),
  public.tfai_client_copies(uuid),
  public.tfai_client_unshare(),
  public.tfai_client_share_due(uuid[]),
  public.tfai_client_mail_due(uuid[]),
  public.tfai_client_job_due(),
  public.tfai_client_job_next(uuid[]),
  public.tfai_client_job_ack(uuid, jsonb),
  public.tfai_client_job_ok(jsonb),
  public.tfai_log_document(uuid, timestamptz),
  public.tfai_ledger_papers(uuid),
  public.tfai_ledger_files_open(uuid, date, date),
  public.tfai_ledger_wrong(uuid, uuid),
  public.tfai_ledger_paper_list_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_mark_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_ledger_mark(uuid, jsonb),
  public.tfai_check_invoice_items(public.tfai_invoice_run, boolean),
  public.tfai_check_ledger(uuid, bigint, public.tfai_fiscal_period),
  public.tfai_check_payroll(uuid, public.tfai_fiscal_period),
  public.tfai_check_cra_unread(uuid),
  public.tfai_check_cra(uuid, bigint, public.tfai_fiscal_period),
  public.tfai_year_check_json(public.tfai_year_check, boolean),
  public.tfai_year_check_do(uuid, bigint, jsonb),
  public.tfai_check_list_do(uuid, bigint, jsonb),
  public.tfai_push_address_ok(text),
  public.tfai_push_set_do(bigint, jsonb),
  public.tfai_push_news(bigint),
  public.tfai_push_step(jsonb, jsonb),
  public.tfai_decision_subject_year_files(uuid, jsonb),
  public.tfai_tool_client_list(jsonb),
  public.tfai_tool_device_set(jsonb),
  public.tfai_tool_client_set(jsonb),
  public.tfai_tool_inbox_list(jsonb),
  public.tfai_tool_inbox_decide(jsonb),
  public.tfai_tool_inbox_recheck(jsonb),
  public.tfai_tool_processed_list(jsonb),
  public.tfai_tool_todo_list(jsonb),
  public.tfai_tool_todo_answer(jsonb),
  public.tfai_tool_todo_add(jsonb),
  public.tfai_tool_todo_close(jsonb),
  public.tfai_tool_invoice_documents(jsonb),
  public.tfai_tool_invoice_mark(jsonb),
  public.tfai_tool_office_area_set(jsonb),
  public.tfai_tool_year_files(jsonb),
  public.tfai_tool_year_check(jsonb),
  public.tfai_tool_check_list(jsonb),
  public.tfai_tool_ledger_papers(jsonb),
  public.tfai_tool_ledger_mark(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_is_client(bigint),
  public.tfai_is_client_subject(text, text),
  public.tfai_web_session_open(jsonb, text, text, text, text),
  public.tfai_client_list_do(bigint),
  public.tfai_client_set_do(uuid, bigint, jsonb),
  public.tfai_todo_list_do(uuid, bigint, jsonb),
  public.tfai_todo_answer_do(uuid, bigint, jsonb),
  public.tfai_todo_add_do(uuid, bigint, jsonb),
  public.tfai_todo_close_do(uuid, bigint, jsonb),
  public.tfai_inbox_list_do(uuid, bigint, jsonb),
  public.tfai_processed_list_do(uuid, bigint, jsonb),
  public.tfai_inbox_decide_do(uuid, bigint, jsonb),
  public.tfai_inbox_recheck_do(uuid, bigint, jsonb),
  public.tfai_invoice_documents_do(uuid, bigint, jsonb),
  public.tfai_invoice_mark_do(uuid, bigint, jsonb),
  public.tfai_office_area_set_do(uuid, bigint, jsonb),
  public.tfai_year_files_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_list_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_mark_do(uuid, bigint, jsonb),
  public.tfai_year_check_do(uuid, bigint, jsonb),
  public.tfai_check_list_do(uuid, bigint, jsonb),
  public.tfai_push_set_do(bigint, jsonb),
  public.tfai_tool_client_list(jsonb),
  public.tfai_tool_device_set(jsonb),
  public.tfai_tool_client_set(jsonb),
  public.tfai_tool_inbox_list(jsonb),
  public.tfai_tool_inbox_decide(jsonb),
  public.tfai_tool_inbox_recheck(jsonb),
  public.tfai_tool_processed_list(jsonb),
  public.tfai_tool_todo_list(jsonb),
  public.tfai_tool_todo_answer(jsonb),
  public.tfai_tool_todo_add(jsonb),
  public.tfai_tool_todo_close(jsonb),
  public.tfai_tool_invoice_documents(jsonb),
  public.tfai_tool_invoice_mark(jsonb),
  public.tfai_tool_office_area_set(jsonb),
  public.tfai_tool_year_files(jsonb),
  public.tfai_tool_year_check(jsonb),
  public.tfai_tool_check_list(jsonb),
  public.tfai_tool_ledger_papers(jsonb),
  public.tfai_tool_ledger_mark(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, client_use, description)
VALUES ('client_list', 'tfai_tool_client_list', false, 'DENY_CLIENT_LIST', NULL, NULL, true, NULL, false, false, '{}', 'NO',
        'The client table: code, company name, Gmail address and state of the client of every company, and what was used of the monthly limit.'),
       ('device_set', 'tfai_tool_device_set', false, 'DENY_DEVICE_SET', NULL, NULL, false, NULL, false, false, '{endpoint,on}', 'WRITE',
        'Switch the notifications of this device on or off: the address the browser gives for it, and on true or false.'),
       ('client_set', 'tfai_tool_client_set', true, 'DENY_CLIENT_SET', NULL, NULL, false, 'MANAGE_SETTINGS', false, false, '{code,gmail,language,month_limit,active}', 'NO',
        'Client table: the short code of the company, the Gmail address of its client, the language of the reminders, the sign-ins per month (empty: no limit) and active true or false. One client per company; the client sees this company only and has no AI.'),
       ('inbox_list', 'tfai_tool_inbox_list', true, 'DENY_INBOX_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{year,folder,state}', 'READ',
        'The files of the Inbox as the automation agent saw them last, by year and folder: WAITING, ACCEPTED or REJECTED with the reason. Only accepted files are copied and read.'),
       ('inbox_decide', 'tfai_tool_inbox_decide', true, 'DENY_INBOX_DECIDE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{decision,files,all,year,folder,reason}', 'NO',
        'Accept or reject files of the Inbox: decision ACCEPT or REJECT, files [{file_id, revision}] or all true with a year and a folder. A rejection needs the reason and gives the client a to-do.'),
       ('inbox_recheck', 'tfai_tool_inbox_recheck', true, 'DENY_INBOX_RECHECK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{file_id,note}', 'WRITE',
        'Ask for a new look at the Inbox, or at one rejected document that was replaced.'),
       ('processed_list', 'tfai_tool_processed_list', true, 'DENY_PROCESSED_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{year,folder}', 'READ',
        'The files in the Processed folder, by year and folder. Every report is made from these.'),
       ('todo_list', 'tfai_tool_todo_list', true, 'DENY_TODO_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{state}', 'READ',
        'The to-dos of the client: open, answered and closed.'),
       ('todo_answer', 'tfai_tool_todo_answer', true, 'DENY_TODO_ANSWER', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{todo_id,answer,note}', 'WRITE',
        'Answer a to-do: DONE or NOT_DONE, with a note. It is closed only when the CPA confirms it.'),
       ('todo_add', 'tfai_tool_todo_add', true, 'DENY_TODO_ADD', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{title,detail}', 'NO',
        'Give the client a to-do. The client gets a reminder by e-mail.'),
       ('todo_close', 'tfai_tool_todo_close', true, 'DENY_TODO_CLOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{todo_id,decision,note}', 'NO',
        'Close a to-do (decision CLOSE), or give it back to the client with a note (BACK).'),
       ('invoice_documents', 'tfai_tool_invoice_documents', true, 'DENY_INVOICE_DOCUMENTS', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{side,fiscal_year,period_end}', 'READ',
        'The invoices of one fiscal year, or all of them, with the CPA''s word on each: accepted, rejected or to be replaced.'),
       ('invoice_mark', 'tfai_tool_invoice_mark', true, 'DENY_INVOICE_MARK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{source_id,mark,note}', 'NO',
        'Accept an invoice, reject it (it does not count), or ask for a corrected one (REPLACE; the old one does not count). The last two need a note and give the client a to-do.'),
       ('office_area_set', 'tfai_tool_office_area_set', true, 'DENY_OFFICE_AREA_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{business_area,total_area,unit,fiscal_year,period_end}', 'WRITE',
        'The area of the home office and of the whole home; the business share is worked out.'),
       ('year_files', 'tfai_tool_year_files', true, 'DENY_YEAR_FILES', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{part,fiscal_year,period_end}', 'NO',
        'Make the reports of a fiscal year and copy them into the folder 99-From-CPA of the client''s Inbox. part REPORTS: the company''s own reports, not for the tax return. part TAX: the T2 draft with its working papers. Drafts; nothing is filed.'),
       ('year_check', 'tfai_tool_year_check', true, 'DENY_YEAR_CHECK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{what,fiscal_year,period_end}', 'NO',
        'Check one kind of record for a whole fiscal year and keep the result with its day; it lists only what does not agree. what INVOICES: against bank and card lines and the ledger. LEDGER: the ledger export against the statements month by month and against the invoices. PAYROLL: each amount worked out again from the timesheets. CRA: assessed amounts against the figures here; letters that nobody read are ordered as a task for the AI.'),
       ('check_list', 'tfai_tool_check_list', true, 'DENY_CHECK_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{what,fiscal_year,check_id}', 'READ',
        'The last result of a check (what, fiscal_year) with every point that does not agree and what could not be compared, and the days of the checks before.'),
       ('ledger_papers', 'tfai_tool_ledger_papers', true, 'DENY_LEDGER_PAPERS', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,report_id,after_line}', 'READ',
        'The exports of the ledger as they were imported, of one fiscal year or all, with the CPA''s word on each; with report_id the lines of one export, 500 at a time (after_line).'),
       ('ledger_mark', 'tfai_tool_ledger_mark', true, 'DENY_LEDGER_MARK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{report_id,mark,note}', 'NO',
        'Accept an export of the ledger, or mark it to be corrected (CORRECT, with a note): it is made again in the ledger and comes through the Inbox. Until the new one is here the reports of its fiscal year are not made.');

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by)
VALUES ('client_set', 'tfai_decision_subject_client', 'TWO-ROLE'),
       ('inbox_decide', 'tfai_decision_subject_inbox', 'TWO-ROLE'),
       ('todo_add', 'tfai_decision_subject_todo', 'TWO-ROLE'),
       ('todo_close', 'tfai_decision_subject_todo', 'TWO-ROLE'),
       ('invoice_mark', 'tfai_decision_subject_invoice_mark', 'TWO-ROLE'),
       ('year_files', 'tfai_decision_subject_year_files', 'TWO-ROLE'),
       ('ledger_mark', 'tfai_decision_subject_ledger_mark', 'TWO-ROLE');

-- What a client reads of the tools that were there before. Everything not named here, or above, stays closed to a client.
UPDATE public.tfai_tool SET client_use = 'READ' WHERE name = ANY ('{company_list,settings_get,settings_change_list,workpaper_template_list,intake_status,extraction_get,exception_list,decision_list,proposal_list,proposal_get,worklist,output_list,payroll_status,invoice_list,cost_list,gst_list,calendar_list,register_list,tax_worksheets,workpaper_list,workpaper_get,figure_trace,log_list}'::text[]);

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 62;
UPDATE public.tfai_instance SET schema_head = 62;
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF;
END
$cls$;
