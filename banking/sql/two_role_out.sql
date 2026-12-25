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
                                  'invoice_documents', 'invoice_mark', 'office_area_set', 'office_area_list', 'office_area_decide', 'year_lock_list', 'year_lock_set', 'year_files', 'year_check', 'check_list', 'ledger_papers', 'ledger_mark', 'company_create', 'drive_root_request', 'log_list') THEN$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
$a$,
$a$  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  IF public.tfai_is_client(s.user_id) AND NOT public.tfai_client_count(s.user_id) THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CLIENT-LIMIT'); END IF;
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
    IF b ? 'folders' AND r.scope = 'INBOX' THEN PERFORM public.tfai_inbox_folders(v_cid, b -> 'folders'); END IF;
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
$a$60-Daily-Logs/Event Log [0-9]{4}( [A-Za-z0-9 -]{1,60})?)$'$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$ARRAY['company_id', 'request_id', 'items', 'run_state']$a$,
$a$ARRAY['company_id', 'request_id', 'items', 'run_state', 'folders']$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$jsonb_array_length(b -> 'items') <= 500))
$a$,
$a$jsonb_array_length(b -> 'items') <= 500))
       AND (NOT b ? 'folders' OR (jsonb_typeof(b -> 'folders') = 'array' AND jsonb_array_length(b -> 'folders') <= 500
            AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'folders') x WHERE jsonb_typeof(x) <> 'string' OR length(x #>> '{}') > 2000)))
$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$ARRAY['folders', 'notes', 'output'] END;$a$,
$a$ARRAY['folders', 'notes', 'output', 'job']
    WHEN 'agent_mail' THEN ARRAY['company_id', 'request_id', 'step', 'ids', 'code', 'message'] END;$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found']
    ELSE ARRAY[]::text[] END;$a$,
$a$    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found']
    WHEN 'agent_mail' THEN ARRAY['company_id', 'request_id', 'step']
    ELSE ARRAY[]::text[] END;$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$  ELSIF p_method = 'agent_desk_ack' THEN
$a$,
$a$  ELSIF p_method = 'agent_mail' THEN
    RETURN public.tfai_mail_args_ok(b);
  ELSIF p_method = 'agent_desk_ack' THEN
$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$'agent_setup', 'agent_desk_next', 'agent_desk_ack')
$a$,
$a$'agent_setup', 'agent_desk_next', 'agent_desk_ack', 'agent_mail')
$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$public.tfai_agent_desk_ack(v_agent, b) END;$a$,
$a$public.tfai_agent_desk_ack(v_agent, b)
      WHEN 'agent_mail' THEN public.tfai_agent_mail(v_agent, b) END;$a$],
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
    ['public.tfai_tool_intake_status(jsonb)',
$a$  RETURN public.tfai_intake_status_json(public.tfai_ctx_company_id());
$a$,
$a$  RETURN public.tfai_intake_status_json(public.tfai_ctx_company_id()) - CASE WHEN public.tfai_is_client(public.tfai_ctx_user_id()) THEN '{setup}'::text[] ELSE '{}'::text[] END;
$a$],
    ['public.tfai_drive_root_request_do(uuid, bigint, jsonb)',
$a$    RETURN jsonb_build_object('state', 'ALREADY_REGISTERED', 'role', v_role);
$a$,
$a$    IF v_role = 'INBOX' THEN UPDATE public.tfai_client SET former_at = NULL WHERE company_id = p_company AND former_at IS NOT NULL; END IF;
    RETURN jsonb_build_object('state', 'ALREADY_REGISTERED', 'role', v_role);
$a$],
    ['public.tfai_register_account_gaps(uuid, public.tfai_fiscal_period)',
$a$FROM d, public.tfai_register_now(p_company, 'INVESTMENT') e$a$,
$a$FROM d, public.tfai_register_at(p_company, 'INVESTMENT', d.z) e$a$],
    ['public.tfai_register_account_gaps(uuid, public.tfai_fiscal_period)',
$a$FROM d, public.tfai_register_now(p_company, 'LOAN') e$a$,
$a$FROM d, public.tfai_register_at(p_company, 'LOAN', d.z) e$a$],
    ['public.tfai_report_investments(uuid, integer, public.tfai_fiscal_period)',
$a$FROM public.tfai_register_now(p_company, 'INVESTMENT') e$a$,
$a$FROM public.tfai_register_at(p_company, 'INVESTMENT', per.end_date) e$a$],
    ['public.tfai_report_loans(uuid, integer, public.tfai_fiscal_period)',
$a$'b0', public.tfai_register_loan_balance(c, per.start_date - 1),$a$,
$a$'b0', public.tfai_register_loan_balance(coalesce((SELECT o.content FROM public.tfai_register_at(p_company, 'LOAN', per.start_date - 1) o WHERE o.item_id = e.item_id), c), per.start_date - 1),$a$],
    ['public.tfai_report_loans(uuid, integer, public.tfai_fiscal_period)',
$a$FROM public.tfai_register_now(p_company, 'LOAN') e$a$,
$a$FROM public.tfai_register_at(p_company, 'LOAN', per.end_date) e$a$],
    ['public.tfai_tax_gains(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_register_now(p_company, 'INVESTMENT') e$a$,
$a$FROM public.tfai_register_at(p_company, 'INVESTMENT', per.end_date) e$a$],
    ['public.tfai_invoice_store(uuid, bigint, text, public.tfai_fiscal_period)',
$a$  IF r.result_sha256 IS DISTINCT FROM v_sha THEN
$a$,
$a$  IF r.result_sha256 IS DISTINCT FROM v_sha AND (r.id IS NULL OR public.tfai_year_locked(p_company, per.end_date) IS NULL) THEN  -- a locked year keeps its figures
$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$      OR (r.id IS NOT NULL AND encode($a$,
$a$      OR (r.id IS NOT NULL AND public.tfai_year_locked(p_company, per.end_date) IS NULL AND encode($a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$  r := public.tfai_invoice_latest(p_company, v_side, per.id);
$a$,
$a$  IF public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', 'fiscal_year', 'fiscal_year', extract(year FROM per.end_date)::int, 'period_end', per.end_date)); END IF;
  r := public.tfai_invoice_latest(p_company, v_side, per.id);
$a$],
    ['public.tfai_output_kinds()',
$a$('PAYSLIP', '', 'Pay slip', '50-Corp-Reports/YYYY/Payroll', '{PDF}', 'EVENT', ''),$a$,
$a$('PAYSLIP', '', 'Pay slip', '30-Processed/YYYY/Payroll', '{PDF}', 'EVENT', ''),
    ('OFFICE_AREAS', '', 'Office areas', '30-Processed/YYYY/Office', '{PDF}', 'EVENT', ''),$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$    IF w.up IS NULL THEN
$a$,
$a$    CONTINUE WHEN w.path = '30-Processed';  -- the registered folder: it is there already
    IF w.up IS NULL THEN
$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$    ELSE
      SELECT x.folder_id INTO v_parent$a$,
$a$    ELSIF w.up = '30-Processed' THEN
      v_parent := (SELECT d.folder_id FROM public.tfai_drive_root d WHERE d.company_id = w.cid AND d.role = 'PROCESSED' AND d.valid_to IS NULL);
    ELSE
      SELECT x.folder_id INTO v_parent$a$],
    ['public.tfai_agent_setup(uuid, jsonb)',
$a$public.tfai_setup_name((public.tfai_settings_accepted(v_cid)).content -> 'profile' ->> 'F-012')$a$,
$a$public.tfai_setup_name(public.tfai_company_code(v_cid))$a$],
    ['public.tfai_tool_company_list(jsonb)',
$a$'legal_name', c.legal_name,$a$,
$a$'legal_name', c.legal_name, 'code', (SELECT public.tfai_company_codes(public.tfai_ctx_user_id())) ->> c.id::text,$a$],
    ['public.tfai_text_has_sin(text)',
$a$BEGIN
$a$,
$a$BEGIN
  -- a complete id or digest is no number of a person, whatever digits stand in it
  p := regexp_replace(p, '(?<![0-9A-Za-z-])([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{64})(?![0-9A-Za-z-])', '#', 'g');
$a$],
    ['public.tfai_reset_confirm_do(jsonb)',
$a$  IF p ->> 'typed_name' IS DISTINCT FROM r.legal_name THEN$a$,
$a$  -- a deletion is confirmed with the code of the company when it has one, everything else with its legal name
  IF p ->> 'typed_name' IS DISTINCT FROM coalesce(CASE WHEN r.action = 'DELETE' THEN public.tfai_company_code(r.subject_company) END, r.legal_name) THEN$a$],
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
    ['public.tfai_calendar_step(jsonb, text, jsonb)',
$a$  IF p_step = 'TICK' THEN
$a$,
$a$  IF p_step = 'TICK' THEN
    PERFORM public.tfai_client_todo_due();
$a$],
    ['public.tfai_home_waits(uuid)',
$a$         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0))$a$,
$a$         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0),
    'inbox', (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING'),
    'areas', (SELECT count(*) FROM public.tfai_office_area a WHERE a.company_id = p_company AND a.state = 'WAITING'),
    'todos', (SELECT jsonb_build_object('open', count(*) FILTER (WHERE t.state = 'OPEN'), 'answered', count(*) FILTER (WHERE t.state = 'ANSWERED')) FROM public.tfai_client_todo t WHERE t.company_id = p_company AND t.state <> 'CLOSED'))$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INVOICES_ANSWERED', 'EVENT', true,$a$,
$a$      ('CLIENT_SET', 'EVENT', false, 'Client table: company ' || coalesce(d ->> 'code', '') || coalesce(', address ' || (d ->> 'gmail'), '') || coalesce(', sign-in ' || CASE d ->> 'state' WHEN 'ACTIVE' THEN 'open' WHEN 'DISABLED' THEN 'closed' END, '') || ', hours per month ' || coalesce(d ->> 'limit', 'without a limit') || '.'),
      ('COMPANY_CODE_SET', 'EVENT', false, 'Company code set: ' || coalesce(d ->> 'code', '') || '.'),
      ('MAIL_SAVED', 'EVENT', false, 'An e-mail with the label of the company was saved in the Inbox: ' || coalesce(d ->> 'files', '0') || ' file(s)' || CASE WHEN coalesce(d ->> 'skipped', '0') <> '0' THEN ', ' || (d ->> 'skipped') || ' attachment(s) not accepted' ELSE '' END || '.'),
      ('CLIENT_LINKED', 'EVENT', false, 'The client signed in with this Google account for the first time.'),
      ('CLIENT_SIGNED_IN', 'EVENT', false, 'The client signed in (' || coalesce(d ->> 'used', '') || coalesce(' of ' || (d ->> 'limit'), '') || ' hours used this month).'),
      ('CLIENT_LIMIT_REACHED', 'EVENT', false, 'The client used the hours of the month (' || coalesce(d ->> 'limit', '') || ') and is signed out until the limit is raised or the next month begins.'),
      ('CLIENT_TODO_ADDED', 'EVENT', false, 'New to-do for the client: ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_TODO_ANSWERED', 'EVENT', false, 'To-do ' || CASE d ->> 'answer' WHEN 'DONE' THEN 'answered as done' WHEN 'DECLINED' THEN 'declined' ELSE 'postponed to ' || coalesce(d ->> 'later_on', '') END || ': ' || coalesce(d ->> 'title', '') || '.' || coalesce(' Note: ' || (d ->> 'reason'), '')),
      ('CLIENT_TODO_SENT_BACK', 'EVENT', false, 'The CPA sent a to-do back to the client: ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_TODO_CLOSED', 'EVENT', false, 'To-do closed: ' || coalesce(d ->> 'title', '') || '.'),
      ('CLIENT_MAIL_SENT', 'EVENT', false, 'A reminder was sent to the client by e-mail.'),
      ('CLIENT_SHARE_ADDED', 'EVENT', false, 'The Processed folder is shared with the client, read-only.'),
      ('CLIENT_SHARE_REMOVED', 'EVENT', false, 'The share of the Processed folder with the client was taken back.'),
      ('CLIENT_COPY_MADE', 'EVENT', false, 'Report copied into the Inbox of the client: ' || coalesce(d ->> 'name', '') || '.'),
      ('INBOX_ACCEPTED', 'EVENT', false, 'The CPA accepted ' || coalesce(d ->> 'files', '0') || ' file(s) of the Inbox: ' || coalesce(d ->> 'names', '') || '.' || coalesce(' Note: ' || (d ->> 'reason'), '')),
      ('INBOX_SENT_BACK', 'EVENT', false, 'The CPA asks for a correction of ' || coalesce(d ->> 'files', '0') || ' file(s) of the Inbox: ' || coalesce(d ->> 'names', '') || '. Reason: ' || coalesce(d ->> 'reason', '')),
      ('INBOX_REJECTED', 'EVENT', false, 'The CPA rejected ' || coalesce(d ->> 'files', '0') || ' file(s) of the Inbox: ' || coalesce(d ->> 'names', '') || '. Reason: ' || coalesce(d ->> 'reason', '')),
      ('INBOX_FILE_CHANGED', 'EVENT', false, 'A file of the Inbox changed after its decision and waits again: ' || coalesce(d ->> 'name', '') || '.'),
      ('INBOX_RECHECK', 'EVENT', false, 'A new look was asked for at a rejected file: ' || coalesce(d ->> 'name', '') || '.'),
      ('INVOICE_MARKED', 'EVENT', true, 'The CPA ' || CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'accepted' WHEN 'REJECTED' THEN 'rejected' ELSE 'asks for a corrected copy of' END || ' the invoice ' || coalesce(d ->> 'title', '') || '.' || coalesce(' Reason: ' || (d ->> 'reason'), '')),
      ('LEDGER_REPORT_MARKED', 'EVENT', true, 'The CPA ' || CASE d ->> 'mark' WHEN 'ACCEPTED' THEN 'accepted' ELSE 'asks for a correction of' END || ' the ledger report ' || coalesce(d ->> 'kind', '') || ' of ' || coalesce(d ->> 'as_of', '') || '.' || coalesce(' Reason: ' || (d ->> 'reason'), '')),
      ('YEAR_CHECKED', 'EVENT', true, 'Check of the fiscal year ' || coalesce(d ->> 'year', '') || ', ' || CASE d ->> 'what' WHEN 'INVOICES' THEN 'invoices' WHEN 'LEDGER' THEN 'ledger reports' WHEN 'PAYROLL' THEN 'payroll' ELSE 'letters of the CRA' END || ': ' || coalesce(d ->> 'compared', '0') || ' compared, ' || coalesce(d ->> 'open', '0') || ' do not agree, ' || coalesce(d ->> 'not_compared', '0') || ' could not be compared.'),
      ('OFFICE_AREAS_ENTERED', 'EVENT', true, 'The office areas of the fiscal year ' || coalesce(d ->> 'year', '') || ' were entered and wait for the CPA.'),
      ('OFFICE_AREAS_CONFIRMED', 'EVENT', true, 'The CPA confirmed the office areas of the fiscal year ' || coalesce(d ->> 'year', '') || '.' || coalesce(' Note: ' || (d ->> 'reason'), '')),
      ('OFFICE_AREAS_CHANGED', 'EVENT', true, 'The CPA corrected and confirmed the office areas of the fiscal year ' || coalesce(d ->> 'year', '') || '.' || coalesce(' Note: ' || (d ->> 'reason'), '')),
      ('OFFICE_AREAS_REJECTED', 'EVENT', true, 'The CPA rejected the office areas of the fiscal year ' || coalesce(d ->> 'year', '') || '. Reason: ' || coalesce(d ->> 'reason', '')),
      ('YEAR_LOCKED', 'EVENT', true, 'The fiscal year ' || coalesce(d ->> 'year', '') || ' was locked: the return is filed and the notice of the CRA is reviewed.' || coalesce(' Note: ' || (d ->> 'reason'), '')),
      ('YEAR_UNLOCKED', 'EVENT', true, 'The fiscal year ' || coalesce(d ->> 'year', '') || ' was unlocked. Reason: ' || coalesce(d ->> 'reason', '')),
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

CREATE FUNCTION public.tfai_tool_office_area_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_office_area_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_office_area_decide(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('office_area_decide', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_office_area_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_year_lock_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_year_lock_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_year_lock_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('year_lock_set', p);  -- the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_year_lock_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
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
  public.tfai_company_code(uuid),
  public.tfai_company_codes(bigint),
  public.tfai_client_month(),
  public.tfai_client_close_account(bigint),
  public.tfai_client_gone(),
  public.tfai_client_link(text, text),
  public.tfai_client_same_quarter(timestamptz),
  public.tfai_client_refuse(public.tfai_client, public.tfai_client_use),
  public.tfai_client_admit(bigint),
  public.tfai_client_count(bigint),
  public.tfai_web_session_open(jsonb, text, text, text, text),
  public.tfai_client_inbox_held(uuid),
  public.tfai_client_json(uuid),
  public.tfai_client_list_do(bigint),
  public.tfai_company_code_set(uuid, bigint, text),
  public.tfai_client_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_client(uuid, jsonb),
  public.tfai_client_mail_queue(uuid),
  public.tfai_client_todo_put(uuid, bigint, text, text, text, text),
  public.tfai_client_todo_settle(uuid, bigint, text, text),
  public.tfai_client_todo_due(),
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
  public.tfai_inbox_folders(uuid, jsonb),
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
  public.tfai_office_area_json(public.tfai_office_area),
  public.tfai_office_area_list_do(uuid, bigint, jsonb),
  public.tfai_office_area_figures(jsonb),
  public.tfai_office_area_spec(public.tfai_office_area),
  public.tfai_office_area_use(public.tfai_office_area, bigint),
  public.tfai_office_area_set_do(uuid, bigint, jsonb),
  public.tfai_office_area_decide_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_office_area(uuid, jsonb),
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
  public.tfai_year_locked(uuid, date),
  public.tfai_register_at(uuid, text, date),
  public.tfai_year_lock_row(),
  public.tfai_year_lock_json(uuid, public.tfai_fiscal_period),
  public.tfai_year_lock_list_do(uuid, bigint, jsonb),
  public.tfai_year_lock_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_year_lock(uuid, jsonb),
  public.tfai_mail_label(uuid),
  public.tfai_mail_folders(uuid),
  public.tfai_mail_args_ok(jsonb),
  public.tfai_mail_box_put(uuid, text),
  public.tfai_agent_mail(uuid, jsonb),
  public.tfai_clean_line(text),
  public.tfai_mail_json(uuid),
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
  public.tfai_tool_office_area_list(jsonb),
  public.tfai_tool_office_area_decide(jsonb),
  public.tfai_tool_year_lock_list(jsonb),
  public.tfai_tool_year_lock_set(jsonb),
  public.tfai_tool_year_files(jsonb),
  public.tfai_tool_year_check(jsonb),
  public.tfai_tool_check_list(jsonb),
  public.tfai_tool_ledger_papers(jsonb),
  public.tfai_tool_ledger_mark(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_is_client(bigint),
  public.tfai_is_client_subject(text, text),
  public.tfai_company_codes(bigint),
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
  public.tfai_office_area_list_do(uuid, bigint, jsonb),
  public.tfai_office_area_set_do(uuid, bigint, jsonb),
  public.tfai_office_area_decide_do(uuid, bigint, jsonb),
  public.tfai_year_files_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_list_do(uuid, bigint, jsonb),
  public.tfai_ledger_paper_mark_do(uuid, bigint, jsonb),
  public.tfai_year_check_do(uuid, bigint, jsonb),
  public.tfai_check_list_do(uuid, bigint, jsonb),
  public.tfai_push_set_do(bigint, jsonb),
  public.tfai_year_lock_list_do(uuid, bigint, jsonb),
  public.tfai_year_lock_set_do(uuid, bigint, jsonb),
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
  public.tfai_tool_office_area_list(jsonb),
  public.tfai_tool_office_area_decide(jsonb),
  public.tfai_tool_year_lock_list(jsonb),
  public.tfai_tool_year_lock_set(jsonb),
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
        'Client table: the Gmail address of the client of a company, the language of the reminders, the hours of use per month (empty: no limit) and active true or false. code: only for a company without settings; after that it is the short name in the settings. One client per company; the client sees this company only and has no AI.'),
       ('inbox_list', 'tfai_tool_inbox_list', true, 'DENY_INBOX_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{year,folder,state,kind}', 'READ',
        'The files of the Inbox as the automation agent saw them last, by year and folder: WAITING, ACCEPTED, REJECTED or CORRECTION, with the note, and every folder, the empty ones too. Only accepted files are copied and read.'),
       ('inbox_decide', 'tfai_tool_inbox_decide', true, 'DENY_INBOX_DECIDE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{decision,files,all,year,folder,reason}', 'NO',
        'Accept, reject or ask for a correction of files of the Inbox: decision ACCEPT, REJECT or CORRECT, files [{file_id, revision}], or with ACCEPT all true with a year and a folder; reason is the note. The last two need the note and give the client a to-do.'),
       ('inbox_recheck', 'tfai_tool_inbox_recheck', true, 'DENY_INBOX_RECHECK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{file_id,note}', 'WRITE',
        'Ask for a new look at the Inbox, or at one rejected document that was replaced.'),
       ('processed_list', 'tfai_tool_processed_list', true, 'DENY_PROCESSED_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{year,folder}', 'READ',
        'The files in the Processed folder, by year and folder. Every report is made from these.'),
       ('todo_list', 'tfai_tool_todo_list', true, 'DENY_TODO_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{state}', 'READ',
        'The to-dos of the client: open, answered and closed.'),
       ('todo_answer', 'tfai_tool_todo_answer', true, 'DENY_TODO_ANSWER', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{todo_id,answer,note,later_on}', 'WRITE',
        'Answer a to-do: DONE, DECLINED with the reason in note, or LATER with the day later_on (YYYY-MM-DD). It is closed only when the CPA confirms it.'),
       ('todo_add', 'tfai_tool_todo_add', true, 'DENY_TODO_ADD', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{title,detail}', 'NO',
        'Give the client a to-do. The client gets a reminder by e-mail.'),
       ('todo_close', 'tfai_tool_todo_close', true, 'DENY_TODO_CLOSE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{todo_id,decision,note}', 'NO',
        'Close a to-do (decision CLOSE), or give it back to the client with a note (BACK).'),
       ('invoice_documents', 'tfai_tool_invoice_documents', true, 'DENY_INVOICE_DOCUMENTS', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{side,fiscal_year,period_end}', 'READ',
        'The invoices of one fiscal year, or all of them, with the CPA''s word on each: accepted, rejected or to be replaced.'),
       ('invoice_mark', 'tfai_tool_invoice_mark', true, 'DENY_INVOICE_MARK', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{source_id,mark,note}', 'NO',
        'Accept an invoice, reject it (it does not count), or ask for a corrected one (REPLACE; the old one does not count). The last two need a note and give the client a to-do.'),
       ('office_area_set', 'tfai_tool_office_area_set', true, 'DENY_OFFICE_AREA_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{business_area,total_area,unit,note,fiscal_year,period_end}', 'WRITE',
        'Enter the area of the home office and of the whole home for a fiscal year; the business share is worked out. An entry of the client counts after the CPA confirmed it.'),
       ('office_area_list', 'tfai_tool_office_area_list', true, 'DENY_OFFICE_AREA_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', 'READ',
        'The office areas that were entered, by fiscal year, with the CPA''s word on each: waiting, confirmed or rejected.'),
       ('office_area_decide', 'tfai_tool_office_area_decide', true, 'DENY_OFFICE_AREA_DECIDE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{area_id,decision,business_area,total_area,unit,note}', 'NO',
        'Decide on the office areas a client entered: CONFIRM, REJECT with a note, or CORRECT with the right figures. Confirmed areas are used in the reports and written to the Processed folder.'),
       ('year_lock_list', 'tfai_tool_year_lock_list', true, 'DENY_YEAR_LOCK_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', 'READ',
        'The lock of each fiscal year: whether the return is recorded as filed, whether the notice of the CRA is recorded and reviewed, and every lock and unlock with its reason.'),
       ('year_lock_set', 'tfai_tool_year_lock_set', true, 'DENY_YEAR_LOCK_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{act,fiscal_year,period_end,note}', 'NO',
        'Lock a fiscal year (act LOCK) after its return is filed and the notice of the CRA is reviewed: no record of that year is added or changed any more. act UNLOCK needs the reason in note.'),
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
       ('office_area_decide', 'tfai_decision_subject_office_area', 'TWO-ROLE'),
       ('year_lock_set', 'tfai_decision_subject_year_lock', 'TWO-ROLE'),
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
