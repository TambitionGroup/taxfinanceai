-- Reverse of store_base.sql, people_base.sql, ai_base.sql, store_run.sql, people_run.sql, ai_run.sql, area_run.sql, store_out.sql and company_restore.sql. A connected Drive, a file, a setting, a message, a
-- cost of the AI, a registration or the third language of a client is history: with one row of it the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_platform_drive)
     OR EXISTS (SELECT 1 FROM public.tfai_store)
     OR EXISTS (SELECT 1 FROM public.tfai_account_limit)
     OR EXISTS (SELECT 1 FROM public.tfai_platform_setting s WHERE s.set_at IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_store_trash)
     OR EXISTS (SELECT 1 FROM public.tfai_company_quarantine q WHERE q.state = 'RELEASED' AND q.release_snapshot_id IS NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_terms)
     OR EXISTS (SELECT 1 FROM public.tfai_terms_acceptance)
     OR EXISTS (SELECT 1 FROM public.tfai_account_self)
     OR EXISTS (SELECT 1 FROM public.tfai_message)
     OR EXISTS (SELECT 1 FROM public.tfai_message_seen)
     OR EXISTS (SELECT 1 FROM public.tfai_leave)
     OR EXISTS (SELECT 1 FROM public.tfai_cpa_wanted)
     OR EXISTS (SELECT 1 FROM public.tfai_company_document)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_price)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_allowance)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_key)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_run)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_call)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_notice)
     OR EXISTS (SELECT 1 FROM public.tfai_ai_bill)
     OR EXISTS (SELECT 1 FROM public.tfai_holder_offer o WHERE o.asked_by_id IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_client k WHERE k.language = 'zht' OR k.ask_days IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_client_todo d WHERE d.kind = 'PAPER') THEN
    RAISE EXCEPTION 'E-STORE-HISTORY: the Drive of the platform, a file, a limit, a setting, a person, a message or a cost of the AI is recorded; the migration of the platform is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DROP FUNCTION tfai_bk.company_restore_finish(jsonb, uuid, jsonb, jsonb), tfai_bk.company_restore_load(uuid, text, jsonb), tfai_bk.company_restore_begin(jsonb, uuid, boolean),
  tfai_bk.company_restore_keeps(text);
DELETE FROM public.tfai_tool WHERE name = ANY ('{platform_settings,platform_settings_set,account_limit_set,platform_drive_set,platform_drive_end,upload_begin,upload_finish,document_open,result_release,terms_set,message_list,message_add,message_draft,message_approve,message_seen,leave_get,leave_begin,leave_confirm,cpa_change_get,cpa_change,cpa_change_end,ai_costs,ai_key_set,ai_key_end,ai_ask,ai_allowance_set,ai_price_set,ai_bill_set,ai_call_settle,area_banking,area_files,company_document_set,work_overview,letter_list}');
UPDATE public.tfai_tool SET params = array_remove(params, 'ask_days'), description = replace(replace(description, ' ask_days: a missing paper is asked for again after so many days, 0 to 90; 0 = never.', ''), ' (0 to 744, needed with an address)', ' (empty: no limit)') WHERE name = 'client_set';
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
DROP FUNCTION tfai_bk.store_step(jsonb, text, jsonb), tfai_bk.ai_step(jsonb, text, jsonb), tfai_bk.others_digest(uuid);
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_agent_bind_do(uuid, bigint, text)',
$a$WHERE id = v_agent AND status = 'ACTIVE' AND label <> 'Platform store' FOR SHARE;$a$,
$a$WHERE id = v_agent AND status = 'ACTIVE' FOR SHARE;$a$],
    ['public.tfai_agent_bind_do(uuid, bigint, text)',
$a$  IF public.tfai_is_store(p_company) THEN RAISE EXCEPTION 'E-STORE-PLATFORM' USING ERRCODE = 'TFA01'; END IF;  -- its files lie in the platform's Drive
  IF p_agent IS NULL THEN  -- the installation's only active agent
    SELECT CASE WHEN count(*) = 1 THEN min(id::text)::uuid END INTO v_agent FROM public.tfai_agent WHERE status = 'ACTIVE' AND label <> 'Platform store';$a$,
$a$  IF p_agent IS NULL THEN  -- the installation's only active agent
    SELECT CASE WHEN count(*) = 1 THEN min(id::text)::uuid END INTO v_agent FROM public.tfai_agent WHERE status = 'ACTIVE';$a$],
    ['public.tfai_agent_roots(uuid, jsonb)',
$a$d.chain ->> 0 <> 'SHARED_WITH_ME' AND NOT public.tfai_is_store(d.company_id)
               GROUP$a$,
$a$d.chain ->> 0 <> 'SHARED_WITH_ME'
               GROUP$a$],
    ['public.tfai_agent_roots(uuid, jsonb)',
$a$FROM public.tfai_drive_root d
                            WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id)), '[]'::jsonb),$a$,
$a$FROM public.tfai_drive_root d
                            WHERE d.valid_to IS NULL), '[]'::jsonb),$a$],
    ['public.tfai_agent_unbind_do(uuid, bigint)',
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_is_store(p_company) THEN RAISE EXCEPTION 'E-STORE-PLATFORM' USING ERRCODE = 'TFA01'; END IF;
$a$,
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'platform_access_end', 'platform_access_list',
                                  'platform_settings', 'platform_settings_set', 'account_limit_set', 'platform_drive_set', 'platform_drive_end', 'upload_begin', 'upload_finish', 'document_open', 'result_release',
                                  'terms_set', 'message_list', 'message_add', 'message_draft', 'message_approve', 'message_seen', 'leave_get', 'leave_begin', 'leave_confirm', 'cpa_change_get', 'cpa_change', 'cpa_change_end', 'ai_costs', 'ai_key_set', 'ai_key_end', 'ai_ask', 'ai_allowance_set', 'ai_price_set', 'ai_bill_set', 'ai_call_settle', 'area_banking', 'area_files', 'company_document_set', 'work_overview', 'letter_list') THEN$a$,
$a$'platform_access_end', 'platform_access_list') THEN$a$],
    ['public.tfai_client_copies(uuid)',
$a$WHERE d.company_id = p_company AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_client_inbox_held(p_company)$a$,
$a$WHERE d.company_id = p_company AND NOT public.tfai_client_inbox_held(p_company)$a$],
    ['public.tfai_client_job_due()',
$a$FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE' AND NOT public.tfai_is_store(b.company_id))$a$,
$a$FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE')$a$],
    ['public.tfai_client_mail_due(uuid[])',
$a$m.company_id = ANY (p_ok) AND NOT public.tfai_is_store(m.company_id) AND$a$,
$a$m.company_id = ANY (p_ok) AND$a$],
    ['public.tfai_client_mail_queue(uuid)',
$a$c.state = 'ACTIVE' AND c.gmail IS NOT NULL AND NOT public.tfai_is_store(p_company)  -- no mailbox writes for it (R-142)$a$,
$a$c.state = 'ACTIVE' AND c.gmail IS NOT NULL$a$],
    ['public.tfai_client_share_due(uuid[])',
$a$WHERE c.company_id = ANY (p_ok) AND NOT public.tfai_is_store(c.company_id) AND$a$,
$a$WHERE c.company_id = ANY (p_ok) AND$a$],
    ['public.tfai_company_facts(bigint)',
$a$THEN true END, 'store', public.tfai_store_state(c.id), 'unread', nullif(public.tfai_message_unread(c.id, p_user), 0), 'test_company',$a$,
$a$THEN true END, 'test_company',$a$],
    ['public.tfai_company_opened(uuid, text)',
$a$  IF public.tfai_store_wanted(p_company) AND (public.tfai_store_drive('FILES')).id IS NOT NULL THEN PERFORM public.tfai_store_open(p_company); END IF;
  RETURN (SELECT jsonb_build_object('company_id', c.id,$a$,
$a$  RETURN (SELECT jsonb_build_object('company_id', c.id,$a$],
    ['public.tfai_desk_home(uuid)',
$a$WHERE d.role = 'PROCESSED' AND d.valid_to IS NULL AND d.chain ->> 1 IS DISTINCT FROM main AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_is_store(d.company_id)
$a$,
$a$WHERE d.role = 'PROCESSED' AND d.valid_to IS NULL AND d.chain ->> 1 IS DISTINCT FROM main
$a$],
    ['public.tfai_desk_home(uuid)',
$a$AND d.chain ->> 0 <> 'SHARED_WITH_ME' AND d.chain ->> 1 IS DISTINCT FROM main AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_is_store(d.company_id))$a$,
$a$AND d.chain ->> 0 <> 'SHARED_WITH_ME' AND d.chain ->> 1 IS DISTINCT FROM main)$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$WHERE m.state = 'QUEUED' AND NOT public.tfai_is_store(m.company_id) AND m.created_at$a$,
$a$WHERE m.state = 'QUEUED' AND m.created_at$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$WHERE o.state = 'REQUESTED' AND NOT public.tfai_is_store(o.company_id)) OR$a$,
$a$WHERE o.state = 'REQUESTED') OR$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$WHERE o.state = 'REQUESTED' AND NOT public.tfai_is_store(o.company_id) AND (o.requested_at$a$,
$a$WHERE o.state = 'REQUESTED' AND (o.requested_at$a$],
    ['public.tfai_drive_root_request_do(uuid, bigint, jsonb)',
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_is_store(p_company) THEN RAISE EXCEPTION 'E-STORE-PLATFORM' USING ERRCODE = 'TFA01'; END IF;
$a$,
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
$a$],
    ['public.tfai_gate_compliance()',
$a$  IF TG_TABLE_NAME = 'tfai_drive_root' AND EXISTS (SELECT 1 FROM public.tfai_store s WHERE s.company_id = v_cid
       AND to_jsonb(NEW)->>'folder_id' = CASE to_jsonb(NEW)->>'role' WHEN 'INBOX' THEN 'pi_' WHEN 'PROCESSED' THEN 'pp_' END || s.key) THEN
    PERFORM public.tfai_compliance_require('AGENT_INTAKE', v_cid);  -- a folder of the platform's own storage: it is opened with the company, not by an agent
    RETURN NEW;
  END IF;
  IF TG_TABLE_NAME = 'tfai_sweep_run' AND session_user = 'tfai_backup' AND to_jsonb(NEW)->>'mode' = 'RESTORE' AND public.tfai_is_store(v_cid) THEN
    PERFORM public.tfai_compliance_require('AGENT_INTAKE', v_cid);  -- the platform looks at its own files after a restore
    RETURN NEW;
  END IF;
  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_custody_binding', 'tfai_drive_root')
     AND session_user = 'tfai_backup' THEN$a$,
$a$  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_custody_binding', 'tfai_drive_root')
     AND session_user = 'tfai_backup' THEN$a$],
    ['public.tfai_intake_request_do(uuid, bigint, jsonb)',
$a$  IF public.tfai_is_store(p_company) THEN RETURN jsonb_build_object('state', 'DONE', 'scope', v_scope, 'coalesced', true); END IF;  -- an uploaded file is taken in at once: there is no folder to look through
  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN$a$,
$a$  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('PLATFORM_SETTINGS_SET', 'EVENT', false, 'The settings of the platform were changed.'),
      ('ACCOUNT_LIMIT_SET', 'EVENT', false, 'The storage of ' || coalesce(d ->> 'name', '') || ' is now ' || coalesce(d ->> 'storage_mb', '0') || ' MB.'),
      ('PLATFORM_DRIVE_CONNECTED', 'EVENT', false, CASE d ->> 'purpose' WHEN 'BACKUP' THEN 'The account for the copies was connected.' ELSE 'The Drive of the platform was connected.' END),
      ('PLATFORM_DRIVE_ENDED', 'EVENT', false, CASE d ->> 'purpose' WHEN 'BACKUP' THEN 'The account for the copies is no longer connected.' ELSE 'The Drive of the platform is no longer connected.' END),
      ('FILE_UPLOADED', 'EVENT', true, 'File uploaded: ' || coalesce(d ->> 'name', '') || coalesce(', into ' || (d ->> 'folder'), '') || '.'),
      ('FILE_UPLOAD_REFUSED', 'EVENT', true, 'Upload not accepted: ' || coalesce(d ->> 'name', '') || ', ' || coalesce(d ->> 'code', '') || '.'),
      ('FILE_OPENED', 'EVENT', true, 'File opened: ' || coalesce(d ->> 'name', '') || '.'),
      ('FILE_BACK', 'EVENT', true, 'The original is available again: ' || coalesce(d ->> 'name', '') || '.'),
      ('RESULT_RELEASED', 'EVENT', true, 'Released for the client: ' || coalesce(d ->> 'name', '') || '.'),
      ('ACCOUNT_REGISTERED', 'EVENT', false, 'A person registered: ' || coalesce(d ->> 'name', '') || '.'),
      ('TERMS_PUBLISHED', 'EVENT', false, 'Version ' || coalesce(d ->> 'version', '') || ' of the terms was published.'),
      ('MESSAGE_WRITTEN', 'EVENT', false, CASE d ->> 'kind' WHEN 'QUESTION' THEN 'A question was asked.' ELSE 'A message was written.' END),
      ('ANSWER_DRAFTED', 'EVENT', false, 'The answer to a question was drafted.'),
      ('ANSWER_APPROVED', 'EVENT', false, 'The answer to a question was approved.'),
      ('COMPANY_RESTORED', 'EVENT', false, 'The company was restored from the backup of ' || coalesce(left(d ->> 'set_created_at', 10), '') || '. What was entered after it must be entered again.'),
      ('LEAVE_STARTED', 'EVENT', false, 'The archives with all documents were prepared: ' || coalesce(d ->> 'files', '0') || ' files in ' || coalesce(d ->> 'parts', '0') || CASE d ->> 'parts' WHEN '1' THEN ' part.' ELSE ' parts.' END),
      ('CLIENT_LEFT', 'EVENT', false, 'The client left with ' || coalesce(d ->> 'files', '0') || ' files; the access has ended.'),
      ('CPA_CHANGE_ASKED', 'EVENT', false, 'Another CPA was asked for: ' || coalesce(d ->> 'name', '') || '.'),
      ('CPA_CHANGE_ENDED', 'EVENT', false, 'The request for another CPA was taken back.'),
      ('AI_LIMIT_NEAR', 'EVENT', false, '80 percent of the AI allowance of ' || coalesce(d ->> 'month', 'the month') || ' are used.'),
      ('AI_LIMIT_REACHED', 'EVENT', false, 'The AI allowance of ' || coalesce(d ->> 'month', 'the month') || ' is used up.'),
      ('AI_WORK_ENDED', 'EVENT', false, 'The AI worked on ' || coalesce(lower(replace(d ->> 'step', '_', ' ')), 'the company') || CASE d ->> 'state' WHEN 'DONE' THEN ': finished.' WHEN 'WAITING' THEN ': it goes on later.' ELSE ': not finished' || coalesce(', ' || (d ->> 'code'), '') || '.' END),
      ('AI_ALLOWANCE_SET', 'EVENT', false, 'An AI allowance was changed.'),
      ('AI_PRICE_SET', 'EVENT', false, 'The price of an AI model was entered: ' || coalesce(d ->> 'model', '') || ', from ' || coalesce(d ->> 'first_day', '') || '.'),
      ('AI_BILL_SET', 'EVENT', false, 'The bill of the AI service was entered.'),
      ('AI_CALL_SETTLED', 'EVENT', false, 'An AI call without an answer was settled.'),
      ('AI_KEY_SET', 'EVENT', false, CASE d ->> 'new_key' WHEN 'true' THEN 'An own AI key was entered.' ELSE 'The monthly amount of the own AI key was changed.' END),
      ('AI_KEY_ENDED', 'EVENT', false, 'The own AI key is no longer used.'),
      ('AI_MORE_ASKED', 'EVENT', false, 'A higher AI allowance was asked for.'),
      ('COMPANY_DOCUMENT_SET', 'EVENT', false, 'Company document described: ' || coalesce(d ->> 'name', '') || '.'),
      ('DENY_RESET', 'EVENT', false, $a$,
$a$      ('DENY_RESET', 'EVENT', false, $a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id) LOOP$a$,
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL LOOP$a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id)) THEN$a$,
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL) THEN$a$],
    ['public.tfai_source_folder(uuid,uuid)',
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1),
    (SELECT jsonb_build_object('path', w.at) || public.tfai_folder_hint(w.at) FROM (SELECT public.tfai_store_source_folder(p_company, p_source) AS at) w WHERE w.at IS NOT NULL));$a$,
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1);$a$],
    ['public.tfai_source_folder(uuid,uuid)',
$a$RETURN coalesce((SELECT (SELECT jsonb_build_object$a$,
$a$RETURN (SELECT (SELECT jsonb_build_object$a$],
    ['public.tfai_source_folder_kind(uuid,uuid)',
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1),
    (SELECT public.tfai_folder_hint(w.at) ->> 'kind' FROM (SELECT p_source AS id, 0 AS n
       UNION ALL SELECT x.id, 1 FROM public.tfai_derivation d CROSS JOIN LATERAL (VALUES (d.parent_source_id), (d.container_source_id)) x (id) WHERE d.company_id = p_company AND d.source_id = p_source) q
      CROSS JOIN LATERAL (SELECT public.tfai_store_source_folder(p_company, q.id) AS at) w WHERE w.at IS NOT NULL ORDER BY q.n LIMIT 1))$a$,
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1$a$],
    ['public.tfai_source_folder_kind(uuid,uuid)',
$a$  SELECT coalesce((SELECT public.tfai_folder_hint(public.tfai_item_folder$a$,
$a$  SELECT public.tfai_folder_hint(public.tfai_item_folder$a$],
    ['public.tfai_ledger_files_open(uuid,date,date)',
$a$(p_to IS NULL OR public.tfai_folder_hint(public.tfai_store_source_folder(p_company, x.id)) ->> 'year' IN (extract(year FROM p_to)::text, extract(year FROM p_from)::text)
          OR EXISTS (SELECT 1 FROM public.tfai_intake_item i$a$,
$a$(p_to IS NULL OR EXISTS (SELECT 1 FROM public.tfai_intake_item i$a$],
    ['public.tfai_output_json(tfai_output)',
$a$'closed_at', o.closed_at,
    'released', CASE WHEN public.tfai_is_store(o.company_id) OR public.tfai_store_wanted(o.company_id) THEN EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = o.company_id AND r.output_id = o.id) END,
    'totals', CASE WHEN NOT public.tfai_output_held(o) THEN o.totals END, 'files', CASE WHEN public.tfai_output_held(o) THEN '[]'::jsonb ELSE o.files END))$a$,
$a$'closed_at', o.closed_at, 'totals', o.totals,
    'files', o.files))$a$],
    ['public.tfai_inbox_list_do(uuid, bigint, jsonb)',
$a$jsonb_agg(public.tfai_inbox_json(f) || coalesce((SELECT jsonb_strip_nulls(jsonb_build_object('by', public.tfai_person_name(s.made_by_id), 'sent_at', s.made_at, 'away', s.missing_at)) FROM public.tfai_store_file s WHERE s.company_id = p_company AND s.id = f.file_id AND s.made_by_id IS NOT NULL), '{}'::jsonb) ORDER BY$a$,
$a$jsonb_agg(public.tfai_inbox_json(f) ORDER BY$a$],
    ['public.tfai_inbox_list_do(uuid, bigint, jsonb)',
$a$'mail', public.tfai_mail_json(p_company), 'uploads', public.tfai_uploads_open(p_company),$a$,
$a$'mail', public.tfai_mail_json(p_company),$a$],
    ['public.tfai_refusal_detail(text)',
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference', 'name']) k$a$,
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference']) k$a$],
    ['public.tfai_reset_effect(text, text)',
$a$'tfai_platform_access', 'tfai_platform_view', 'tfai_store') AND p_action = 'RESET'$a$,
$a$'tfai_platform_access', 'tfai_platform_view') AND p_action = 'RESET'$a$],
    ['public.tfai_administrator_only(bigint, boolean)',
$a$RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;  -- nobody else learns that there is such a thing$a$,
$a$RAISE EXCEPTION 'E-ADMIN-ONLY' USING ERRCODE = 'TFA01'; END IF;$a$],
    ['public.tfai_call_entry_check(jsonb)',
$a$    RETURN 'E-WEB-SESSION';
  END IF;
  -- a call of the platform's AI holds as long as its run is open and the account that pays is still the holder
  IF e->>'client_id' LIKE 'platform-ai:%' AND NOT EXISTS (SELECT 1 FROM public.tfai_ai_run r WHERE 'platform-ai:' || r.id = e->>'client_id' AND r.state = 'OPEN' AND r.ends_at > public.tfai_clock()
                                                             AND public.tfai_holder(r.of_company) = r.payer_id) THEN
    RETURN 'E-AI-ENDED';
  END IF;
$a$,
$a$    RETURN 'E-WEB-SESSION';
  END IF;
$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$month_limit = n.month_limit, ask_days = n.ask_days, user_id$a$,
$a$month_limit = n.month_limit, user_id$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$  IF p ? 'ask_days' THEN
    IF coalesce(p ->> 'ask_days', '') !~ '^[0-9]{1,2}$' OR (p ->> 'ask_days')::int > 90 THEN PERFORM public.tfai_refuse('E-CLIENT-ASK', '{"field": "ask_days"}'); END IF;
    n.ask_days := (p ->> 'ask_days')::int;
  END IF;
  IF o.company_id IS NULL THEN
    INSERT INTO public.tfai_client (company_id, gmail, gmail_key, language, state, month_limit, ask_days, set_by_id, created_at, updated_at)
    VALUES (p_company, n.gmail, n.gmail_key, coalesce(n.language, 'en'), coalesce(n.state, 'ACTIVE'), n.month_limit, n.ask_days, p_user, v_now, v_now);$a$,
$a$  IF o.company_id IS NULL THEN
    INSERT INTO public.tfai_client (company_id, gmail, gmail_key, language, state, month_limit, set_by_id, created_at, updated_at)
    VALUES (p_company, n.gmail, n.gmail_key, coalesce(n.language, 'en'), coalesce(n.state, 'ACTIVE'), n.month_limit, p_user, v_now, v_now);$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$  IF o.gmail_key IS NULL AND n.gmail_key IS NOT NULL AND n.month_limit IS NULL THEN PERFORM public.tfai_refuse('E-CLIENT-HOURS', '{"field": "month_limit"}'); END IF;  -- a new client never comes without hours; 0 means none
  IF p ? 'active' THEN$a$,
$a$  IF p ? 'active' THEN$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$    IF coalesce(p ->> 'month_limit', '') !~$a$,
$a$    IF nullif(btrim(coalesce(p ->> 'month_limit', '')), '') IS NULL THEN n.month_limit := NULL;
    ELSIF (p ->> 'month_limit') !~$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$NOT IN ('en', 'zh', 'zht') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "language", "allowed": ["en", "zh", "zht"]}'); END IF;$a$,
$a$NOT IN ('en', 'zh') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "language", "allowed": ["en", "zh"]}'); END IF;$a$],
    ['public.tfai_client_json(uuid)',
$a$'limit', k.month_limit, 'ask_days', coalesce(k.ask_days, CASE WHEN public.tfai_is_store(c.id) THEN 7 ELSE 0 END), $a$,
$a$'limit', k.month_limit, $a$],
    ['public.tfai_calendar_step(jsonb, text, jsonb)',
$a$    PERFORM public.tfai_client_todo_due();
    PERFORM public.tfai_paper_ask();
$a$,
$a$    PERFORM public.tfai_client_todo_due();
$a$],
    ['public.tfai_cpa_admit_do(bigint, jsonb)',
$a$  IF v_on THEN PERFORM public.tfai_cpa_wanted_joined(v_id); END IF;
  RETURN jsonb_build_object('cpa', public.tfai_cpa_json(v_id));$a$,
$a$  RETURN jsonb_build_object('cpa', public.tfai_cpa_json(v_id));$a$],
    ['public.tfai_holder_offer_end_do(bigint, jsonb)',
$a$  IF o.offered_by_id = p_user AND o.asked_by_id IS NOT NULL THEN PERFORM public.tfai_refuse('E-HOLDER-ASKED', '{"field": "offer_id"}'); END IF;  -- the client asked for it: the present CPA does not end it
  v_state := CASE WHEN o.offered_by_id = p_user THEN 'WITHDRAWN' ELSE 'DECLINED' END;$a$,
$a$  v_state := CASE WHEN o.offered_by_id = p_user THEN 'WITHDRAWN' ELSE 'DECLINED' END;$a$],
    ['public.tfai_holder_offer_list_do(bigint)',
$a$'from', public.tfai_person_name(o.offered_by_id), 'to', public.tfai_person_name(o.user_id), 'asked', o.asked_by_id IS NOT NULL,
        'years', (SELECT coalesce(jsonb_agg(f.year_name ORDER BY f.start_date), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = o.company_id AND f.status <> 'WITHDRAWN'),
        'away', (SELECT coalesce(jsonb_agg(DISTINCT s.name), '[]'::jsonb) FROM public.tfai_store_file s WHERE s.company_id = o.company_id AND s.state = 'READY' AND s.missing_at IS NOT NULL))$a$,
$a$'from', public.tfai_person_name(o.offered_by_id), 'to', public.tfai_person_name(o.user_id))$a$],
    ['public.tfai_push_news(bigint)',
$a$AND a.state = 'WAITING' WHERE mine.role <> 'CLIENT'
    UNION ALL
    SELECT max(m.made_at) FROM mine JOIN public.tfai_message m ON m.company_id = mine.company_id AND m.state = 'SENT' AND m.from_id <> p_user
    UNION ALL
    SELECT max(n.made_at) FROM public.tfai_ai_notice n WHERE n.closed_at IS NULL AND CASE n.kind WHEN 'ASKED' THEN public.tfai_is_administrator(p_user) ELSE n.user_id = p_user OR public.tfai_is_administrator(p_user) END) x (at)$a$,
$a$AND a.state = 'WAITING' WHERE mine.role <> 'CLIENT') x (at)$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$public.tfai_iso_date(p ->> 'day')) b WHERE b.origin <> 'CPA' OR NOT public.tfai_held(p_company, p_user) ORDER BY 1 LIMIT 500) z));$a$,
$a$public.tfai_iso_date(p ->> 'day')) b ORDER BY 1 LIMIT 500) z));$a$],
    ['public.tfai_tool_check_list(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');
  IF coalesce(p ->> 'what', '') NOT IN ('INVOICES', 'PAYROLL') AND public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$,
$a$public.tfai_require('IMPORT_SOURCES');$a$],
    ['public.tfai_tool_figure_trace(jsonb)',
$a$  IF public.tfai_held(v_cid, public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(v_cid, '{}'::jsonb); END IF;  -- the working papers of the CPA
  RETURN public.tfai_figure_trace_do(v_cid, p);$a$,
$a$  RETURN public.tfai_figure_trace_do(v_cid, p);$a$],
    ['public.tfai_tool_gst_list(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$,
$a$public.tfai_require('IMPORT_SOURCES');$a$],
    ['public.tfai_tool_paper_list(jsonb)',
$a$  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN
    RETURN public.tfai_held_papers(public.tfai_ctx_company_id(), p, public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p));  -- by name, with what was released
  END IF;
  RETURN public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);$a$,
$a$  RETURN public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);$a$],
    ['public.tfai_tool_reconcile_list(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$,
$a$public.tfai_require('IMPORT_SOURCES');$a$],
    ['public.tfai_tool_right(text, uuid, bigint)',
$a$THEN 'E-NOT-FOUND' END$a$,
$a$THEN 'E-ADMIN-ONLY' END$a$],
    ['public.tfai_tool_tax_compare(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$,
$a$public.tfai_require('IMPORT_SOURCES');$a$],
    ['public.tfai_tool_tax_worksheets(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$,
$a$public.tfai_require('IMPORT_SOURCES');$a$],
    ['public.tfai_tool_workpaper_get(jsonb)',
$a$  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN '{"held": true}'::jsonb; END IF;
  RETURN v;
END$a$,
$a$  RETURN v;
END$a$],
    ['public.tfai_web_page(jsonb, text, jsonb)',
$a$  IF v_company IS NULL AND p ->> 'company' IS NOT NULL THEN v_company := public.tfai_page_opened(p ->> 'company', public.tfai_ctx_user_id()); END IF;  -- step 6: open to the administrator for a time
  IF v_company IS NULL AND p -> 'or_first' = 'true'::jsonb THEN$a$,
$a$  IF v_company IS NULL AND p -> 'or_first' = 'true'::jsonb THEN$a$],
    ['public.tfai_op_recovery_config()',
$a$jsonb_build_object('company_id', c.id, 'store', public.tfai_is_store(c.id),$a$,
$a$jsonb_build_object('company_id', c.id,$a$],
    ['public.tfai_web_session_open(jsonb, text, text, text, text)',
$a$  IF s ->> 'code' = 'E-SIGNIN-UNBOUND' THEN  -- nobody the platform knows: a person may register alone while the administrator allows it
    v_code := public.tfai_registration_begin(p_subject_sha256, p_token_sha256, p_email);
    IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  END IF;
  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;$a$,
$a$  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;$a$],
    ['public.tfai_web_session_open(jsonb, text, text, text, text)',
$a$    IF v_code IS NULL THEN v_code := public.tfai_cpa_link(p_subject_sha256, p_email); END IF;
    IF v_code IS NULL THEN v_code := public.tfai_self_link(p_subject_sha256, p_email); END IF;$a$,
$a$    IF v_code IS NULL THEN v_code := public.tfai_cpa_link(p_subject_sha256, p_email); END IF;$a$]];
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
REVOKE EXECUTE ON FUNCTION public.tfai_validity_invalidate(uuid, text, text, text, bigint, text) FROM tfai_migrator;
RESET ROLE;
DROP TRIGGER tfai_store_file_gone ON public.tfai_store_file;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION
  public.tfai_tool_company_document_set(jsonb),
  public.tfai_tool_area_files(jsonb),
  public.tfai_tool_letter_list(jsonb),
  public.tfai_tool_area_banking(jsonb),
  public.tfai_tool_ai_call_settle(jsonb),
  public.tfai_tool_ai_bill_set(jsonb),
  public.tfai_tool_ai_price_set(jsonb),
  public.tfai_tool_ai_allowance_set(jsonb),
  public.tfai_tool_ai_ask(jsonb),
  public.tfai_tool_ai_key_end(jsonb),
  public.tfai_tool_ai_key_set(jsonb),
  public.tfai_tool_ai_costs(jsonb),
  public.tfai_tool_work_overview(jsonb),
  public.tfai_tool_cpa_change_end(jsonb),
  public.tfai_tool_cpa_change(jsonb),
  public.tfai_tool_cpa_change_get(jsonb),
  public.tfai_tool_leave_confirm(jsonb),
  public.tfai_tool_leave_begin(jsonb),
  public.tfai_tool_leave_get(jsonb),
  public.tfai_tool_message_seen(jsonb),
  public.tfai_tool_message_approve(jsonb),
  public.tfai_tool_message_draft(jsonb),
  public.tfai_tool_message_add(jsonb),
  public.tfai_tool_message_list(jsonb),
  public.tfai_tool_terms_set(jsonb),
  public.tfai_tool_result_release(jsonb),
  public.tfai_tool_document_open(jsonb),
  public.tfai_tool_upload_finish(jsonb),
  public.tfai_tool_upload_begin(jsonb),
  public.tfai_tool_platform_drive_end(jsonb),
  public.tfai_tool_platform_drive_set(jsonb),
  public.tfai_tool_account_limit_set(jsonb),
  public.tfai_tool_platform_settings_set(jsonb),
  public.tfai_tool_platform_settings(jsonb),
  public.tfai_work_overview_do(bigint),
  public.tfai_company_document_set_do(uuid, bigint, jsonb),
  public.tfai_area_files_do(uuid, bigint, jsonb),
  public.tfai_area_rows(uuid, text[], public.tfai_fiscal_period),
  public.tfai_area_banking_do(uuid, bigint, jsonb),
  public.tfai_letter_list_do(uuid, bigint, jsonb),
  public.tfai_held_papers(uuid, jsonb, jsonb),
  public.tfai_held_year(uuid, jsonb),
  public.tfai_ai_ask_do(bigint),
  public.tfai_ai_key_end_do(bigint),
  public.tfai_ai_key_set_do(bigint, jsonb),
  public.tfai_ai_call_settle_do(bigint, jsonb),
  public.tfai_ai_bill_set_do(bigint, jsonb),
  public.tfai_ai_price_set_do(bigint, jsonb),
  public.tfai_ai_usd(jsonb, text, boolean),
  public.tfai_ai_allowance_set_do(bigint, jsonb),
  public.tfai_ai_overview(),
  public.tfai_ai_costs_do(bigint),
  public.tfai_ai_step(jsonb, text, jsonb),
  public.tfai_ai_call_tool(jsonb, jsonb, text, jsonb),
  public.tfai_call_entry_ai(jsonb, jsonb, text),
  public.tfai_ai_run_open(jsonb),
  public.tfai_ai_left(uuid, text, text, text),
  public.tfai_ai_tools(text),
  public.tfai_ai_tell(bigint, text),
  public.tfai_ai_again(bigint),
  public.tfai_ai_limit(bigint, text),
  public.tfai_ai_source(bigint),
  public.tfai_ai_key_now(bigint),
  public.tfai_ai_used(bigint, text, text),
  public.tfai_ai_price_now(text),
  public.tfai_ai_next_month(),
  public.tfai_ai_month(),
  public.tfai_page_opened(text, bigint),
  public.tfai_cpa_wanted_joined(integer),
  public.tfai_paper_ask(),
  public.tfai_paper_missing(uuid),
  public.tfai_cpa_change_end_do(uuid, bigint),
  public.tfai_cpa_change_do(uuid, bigint, jsonb),
  public.tfai_cpa_change_get_do(uuid, bigint),
  public.tfai_cpa_change_offer(uuid, integer, integer),
  public.tfai_leave_step(text, jsonb),
  public.tfai_leave_records(uuid),
  public.tfai_leave_confirm_do(uuid, bigint, jsonb),
  public.tfai_leave_begin_do(uuid, bigint),
  public.tfai_leave_get_do(uuid, bigint),
  public.tfai_leave_may(uuid, bigint),
  public.tfai_leave_files(uuid, bigint),
  public.tfai_message_seen_do(uuid, bigint),
  public.tfai_message_approve_do(uuid, bigint, jsonb),
  public.tfai_message_draft_do(uuid, bigint, jsonb),
  public.tfai_message_question(uuid, jsonb),
  public.tfai_message_add_do(uuid, bigint, jsonb),
  public.tfai_message_list_do(uuid, bigint),
  public.tfai_message_unread(uuid, bigint),
  public.tfai_message_side(uuid, bigint),
  public.tfai_terms_set_do(bigint, jsonb),
  public.tfai_web_register(jsonb, text, text, text, jsonb),
  public.tfai_web_terms(jsonb),
  public.tfai_web_register_form(jsonb, text),
  public.tfai_registration_begin(text, text, text),
  public.tfai_self_link(text, text),
  public.tfai_gmail_known(text),
  public.tfai_registered_today(),
  public.tfai_terms_now(),
  public.tfai_store_step(jsonb, text, jsonb),
  public.tfai_store_received(public.tfai_upload, jsonb),
  public.tfai_store_meta_fault(public.tfai_store_file, jsonb),
  public.tfai_store_next(jsonb),
  public.tfai_op_restore_release(jsonb),
  public.tfai_store_swept(uuid, uuid),
  public.tfai_store_seen(uuid, text, text, text),
  public.tfai_store_back(),
  public.tfai_store_unchecked(),
  public.tfai_store_file_json(public.tfai_store_file),
  public.tfai_store_desk_folders(uuid[]),
  public.tfai_store_place(uuid),
  public.tfai_output_held(public.tfai_output),
  public.tfai_held(uuid, bigint),
  public.tfai_result_release_do(uuid, bigint, jsonb),
  public.tfai_document_open_do(uuid, bigint, jsonb),
  public.tfai_upload_finish_do(uuid, bigint, jsonb),
  public.tfai_upload_begin_do(uuid, bigint, jsonb),
  public.tfai_uploads_open(uuid),
  public.tfai_upload_same(uuid, text),
  public.tfai_upload_type(text),
  public.tfai_upload_kinds(),
  public.tfai_platform_drive_end_do(bigint, jsonb),
  public.tfai_platform_drive_set_do(bigint, jsonb),
  public.tfai_account_limit_set_do(bigint, jsonb),
  public.tfai_platform_settings_set_do(bigint, jsonb),
  public.tfai_platform_settings_get_do(bigint),
  public.tfai_storage_limit_mb(bigint),
  public.tfai_storage_used(bigint),
  public.tfai_platform_settings(),
  public.tfai_store_open_all(),
  public.tfai_store_open(uuid),
  public.tfai_store_agent(),
  public.tfai_store_state(uuid),
  public.tfai_store_wanted(uuid),
  public.tfai_store_drive(text),
  public.tfai_store_source_folder(uuid, uuid),
  public.tfai_is_store(uuid),
  public.tfai_store_file_gone();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_ai_look,tfai_ai_bill,tfai_ai_notice,tfai_ai_call,tfai_ai_run,tfai_ai_key,tfai_ai_allowance,tfai_ai_price,tfai_company_document,tfai_cpa_wanted,tfai_leave,tfai_message_seen,tfai_message,tfai_registration,tfai_account_self,tfai_terms_acceptance,tfai_terms,tfai_release_result,tfai_store_copy,tfai_store_trash,tfai_store_ticket,tfai_upload,tfai_store_file,tfai_store_folder,tfai_store,tfai_platform_drive,tfai_account_limit,tfai_platform_setting}');
ALTER TABLE public.tfai_holder_offer DROP COLUMN asked_by_id;
ALTER TABLE public.tfai_client DROP CONSTRAINT tfai_client_language_check;
ALTER TABLE public.tfai_client ADD CONSTRAINT tfai_client_language_check CHECK (language IN ('en', 'zh'));
ALTER TABLE public.tfai_client DROP COLUMN ask_days;
ALTER TABLE public.tfai_client_todo DROP CONSTRAINT tfai_client_todo_kind_check;
ALTER TABLE public.tfai_client_todo ADD CONSTRAINT tfai_client_todo_kind_check CHECK (kind IN ('INBOX', 'INVOICE', 'OFFICE', 'MANUAL'));
DROP TABLE public.tfai_ai_look, public.tfai_ai_bill, public.tfai_ai_notice, public.tfai_ai_call, public.tfai_ai_run, public.tfai_ai_key, public.tfai_ai_allowance, public.tfai_ai_price, public.tfai_company_document, public.tfai_cpa_wanted, public.tfai_leave, public.tfai_message_seen, public.tfai_message, public.tfai_registration, public.tfai_account_self, public.tfai_terms_acceptance, public.tfai_terms, public.tfai_release_result, public.tfai_store_copy, public.tfai_store_trash, public.tfai_store_ticket, public.tfai_upload, public.tfai_store_file, public.tfai_store_folder, public.tfai_store, public.tfai_platform_drive, public.tfai_account_limit, public.tfai_platform_setting;
REVOKE INSERT (label, backup_authority) ON public.tfai_agent FROM tfai_svc;
DROP POLICY tfai_company_quarantine_svc_update ON public.tfai_company_quarantine;
DROP POLICY tfai_release_check_svc_select ON public.tfai_release_check;
REVOKE UPDATE (state, released_at) ON public.tfai_company_quarantine FROM tfai_svc;
REVOKE SELECT ON public.tfai_release_check FROM tfai_svc;
ALTER TABLE public.tfai_company_quarantine DROP CONSTRAINT tfai_company_quarantine_check;
ALTER TABLE public.tfai_company_quarantine ADD CONSTRAINT tfai_company_quarantine_check CHECK ((state = 'RELEASED') = (released_by IS NOT NULL) AND (released_by IS NULL) = (released_at IS NULL)
  AND (released_by IS NULL) = (release_snapshot_id IS NULL));
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 80;
UPDATE public.tfai_instance SET schema_head = 80;
