-- Step 6 of the next version, the platform (TFAI-DEC-NEXT-006): how the platform's Drive fits into what was there. An own Drive is served by its agent as before; a company of the
-- platform is never handed to that agent, and its files are never shared.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE FUNCTION public.tfai_tool_platform_settings(p jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_platform_settings_get_do(public.tfai_ctx_user_id())
$fn$;
CREATE FUNCTION public.tfai_tool_platform_settings_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_platform_settings_set_do(public.tfai_ctx_user_id(), p)
$fn$;
CREATE FUNCTION public.tfai_tool_account_limit_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_account_limit_set_do(public.tfai_ctx_user_id(), p)
$fn$;
CREATE FUNCTION public.tfai_tool_platform_drive_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_platform_drive_set_do(public.tfai_ctx_user_id(), p)
$fn$;
CREATE FUNCTION public.tfai_tool_platform_drive_end(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_platform_drive_end_do(public.tfai_ctx_user_id(), p)
$fn$;
CREATE FUNCTION public.tfai_tool_upload_begin(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_upload_begin_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_upload_finish(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_upload_finish_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_document_open(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_document_open_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_result_release(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_result_release_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;
CREATE FUNCTION public.tfai_tool_terms_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_terms_set_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_message_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_message_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_message_add(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_message_add_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_message_draft(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_message_draft_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_message_approve(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_message_approve_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_message_seen(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_message_seen_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_leave_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_leave_get_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_leave_begin(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_leave_begin_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_leave_confirm(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_leave_confirm_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_cpa_change_get(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_cpa_change_get_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_cpa_change(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_cpa_change_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_cpa_change_end(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_cpa_change_end_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()); END $fn$;
CREATE FUNCTION public.tfai_tool_work_overview(p jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_work_overview_do(public.tfai_ctx_user_id()) $fn$;
CREATE FUNCTION public.tfai_tool_ai_costs(p jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_costs_do(public.tfai_ctx_user_id()) $fn$;
CREATE FUNCTION public.tfai_tool_ai_key_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_key_set_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_ai_key_end(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_key_end_do(public.tfai_ctx_user_id()) $fn$;
CREATE FUNCTION public.tfai_tool_ai_ask(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_ask_do(public.tfai_ctx_user_id()) $fn$;
CREATE FUNCTION public.tfai_tool_ai_allowance_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_allowance_set_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_ai_price_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_price_set_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_ai_bill_set(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_bill_set_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_ai_call_settle(p jsonb) RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$ SELECT public.tfai_ai_call_settle_do(public.tfai_ctx_user_id(), p) $fn$;
CREATE FUNCTION public.tfai_tool_area_banking(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_area_banking_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_letter_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_letter_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_area_files(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_area_files_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_company_document_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_company_document_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_agent_bind_do(uuid, bigint, text)',
$a$  IF p_agent IS NULL THEN  -- the installation's only active agent
    SELECT CASE WHEN count(*) = 1 THEN min(id::text)::uuid END INTO v_agent FROM public.tfai_agent WHERE status = 'ACTIVE';$a$,
$a$  IF public.tfai_is_store(p_company) THEN RAISE EXCEPTION 'E-STORE-PLATFORM' USING ERRCODE = 'TFA01'; END IF;  -- its files lie in the platform's Drive
  IF p_agent IS NULL THEN  -- the installation's only active agent
    SELECT CASE WHEN count(*) = 1 THEN min(id::text)::uuid END INTO v_agent FROM public.tfai_agent WHERE status = 'ACTIVE' AND label <> 'Platform store';$a$],
    ['public.tfai_agent_bind_do(uuid, bigint, text)',
$a$WHERE id = v_agent AND status = 'ACTIVE' FOR SHARE;$a$,
$a$WHERE id = v_agent AND status = 'ACTIVE' AND label <> 'Platform store' FOR SHARE;$a$],
    ['public.tfai_agent_roots(uuid, jsonb)',
$a$FROM public.tfai_drive_root d
                            WHERE d.valid_to IS NULL), '[]'::jsonb),$a$,
$a$FROM public.tfai_drive_root d
                            WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id)), '[]'::jsonb),$a$],
    ['public.tfai_agent_roots(uuid, jsonb)',
$a$d.chain ->> 0 <> 'SHARED_WITH_ME'
               GROUP$a$,
$a$d.chain ->> 0 <> 'SHARED_WITH_ME' AND NOT public.tfai_is_store(d.company_id)
               GROUP$a$],
    ['public.tfai_agent_unbind_do(uuid, bigint)',
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
$a$,
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_is_store(p_company) THEN RAISE EXCEPTION 'E-STORE-PLATFORM' USING ERRCODE = 'TFA01'; END IF;
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'platform_access_end', 'platform_access_list') THEN$a$,
$a$'platform_access_end', 'platform_access_list',
                                  'platform_settings', 'platform_settings_set', 'account_limit_set', 'platform_drive_set', 'platform_drive_end', 'upload_begin', 'upload_finish', 'document_open', 'result_release',
                                  'terms_set', 'message_list', 'message_add', 'message_draft', 'message_approve', 'message_seen', 'leave_get', 'leave_begin', 'leave_confirm', 'cpa_change_get', 'cpa_change', 'cpa_change_end', 'ai_costs', 'ai_key_set', 'ai_key_end', 'ai_ask', 'ai_allowance_set', 'ai_price_set', 'ai_bill_set', 'ai_call_settle', 'area_banking', 'area_files', 'company_document_set', 'work_overview', 'letter_list') THEN$a$],
    ['public.tfai_client_copies(uuid)',
$a$WHERE d.company_id = p_company AND NOT public.tfai_client_inbox_held(p_company)$a$,
$a$WHERE d.company_id = p_company AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_client_inbox_held(p_company)$a$],
    ['public.tfai_client_job_due()',
$a$FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE')$a$,
$a$FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE' AND NOT public.tfai_is_store(b.company_id))$a$],
    ['public.tfai_client_mail_due(uuid[])',
$a$m.company_id = ANY (p_ok) AND$a$,
$a$m.company_id = ANY (p_ok) AND NOT public.tfai_is_store(m.company_id) AND$a$],
    ['public.tfai_client_mail_queue(uuid)',
$a$c.state = 'ACTIVE' AND c.gmail IS NOT NULL$a$,
$a$c.state = 'ACTIVE' AND c.gmail IS NOT NULL AND NOT public.tfai_is_store(p_company)  -- no mailbox writes for it (R-142)$a$],
    ['public.tfai_client_share_due(uuid[])',
$a$WHERE c.company_id = ANY (p_ok) AND$a$,
$a$WHERE c.company_id = ANY (p_ok) AND NOT public.tfai_is_store(c.company_id) AND$a$],
    ['public.tfai_company_facts(bigint)',
$a$THEN true END, 'test_company',$a$,
$a$THEN true END, 'store', public.tfai_store_state(c.id), 'unread', nullif(public.tfai_message_unread(c.id, p_user), 0), 'test_company',$a$],
    ['public.tfai_company_opened(uuid, text)',
$a$  RETURN (SELECT jsonb_build_object('company_id', c.id,$a$,
$a$  IF public.tfai_store_wanted(p_company) AND (public.tfai_store_drive('FILES')).id IS NOT NULL THEN PERFORM public.tfai_store_open(p_company); END IF;
  RETURN (SELECT jsonb_build_object('company_id', c.id,$a$],
    ['public.tfai_desk_home(uuid)',
$a$AND d.chain ->> 0 <> 'SHARED_WITH_ME' AND d.chain ->> 1 IS DISTINCT FROM main)$a$,
$a$AND d.chain ->> 0 <> 'SHARED_WITH_ME' AND d.chain ->> 1 IS DISTINCT FROM main AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_is_store(d.company_id))$a$],
    ['public.tfai_desk_home(uuid)',
$a$WHERE d.role = 'PROCESSED' AND d.valid_to IS NULL AND d.chain ->> 1 IS DISTINCT FROM main
$a$,
$a$WHERE d.role = 'PROCESSED' AND d.valid_to IS NULL AND d.chain ->> 1 IS DISTINCT FROM main AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_is_store(d.company_id)
$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$WHERE o.state = 'REQUESTED' AND (o.requested_at$a$,
$a$WHERE o.state = 'REQUESTED' AND NOT public.tfai_is_store(o.company_id) AND (o.requested_at$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$WHERE o.state = 'REQUESTED') OR$a$,
$a$WHERE o.state = 'REQUESTED' AND NOT public.tfai_is_store(o.company_id)) OR$a$],
    ['public.tfai_desk_wake(jsonb, text)',
$a$WHERE m.state = 'QUEUED' AND m.created_at$a$,
$a$WHERE m.state = 'QUEUED' AND NOT public.tfai_is_store(m.company_id) AND m.created_at$a$],
    ['public.tfai_drive_root_request_do(uuid, bigint, jsonb)',
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
$a$,
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_is_store(p_company) THEN RAISE EXCEPTION 'E-STORE-PLATFORM' USING ERRCODE = 'TFA01'; END IF;
$a$],
    ['public.tfai_gate_compliance()',
$a$  IF TG_TABLE_NAME IN ('tfai_verification_receipt', 'tfai_custody_observation', 'tfai_custody_binding', 'tfai_drive_root')
     AND session_user = 'tfai_backup' THEN$a$,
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
     AND session_user = 'tfai_backup' THEN$a$],
    ['public.tfai_intake_request_do(uuid, bigint, jsonb)',
$a$  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN$a$,
$a$  IF public.tfai_is_store(p_company) THEN RETURN jsonb_build_object('state', 'DONE', 'scope', v_scope, 'coalesced', true); END IF;  -- an uploaded file is taken in at once: there is no folder to look through
  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('DENY_RESET', 'EVENT', false, $a$,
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
      ('DENY_RESET', 'EVENT', false, $a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL) THEN$a$,
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id)) THEN$a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL LOOP$a$,
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id) LOOP$a$],
    ['public.tfai_source_folder(uuid,uuid)',
$a$RETURN (SELECT (SELECT jsonb_build_object$a$,
$a$RETURN coalesce((SELECT (SELECT jsonb_build_object$a$],
    ['public.tfai_source_folder(uuid,uuid)',
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1);$a$,
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1),
    (SELECT jsonb_build_object('path', w.at) || public.tfai_folder_hint(w.at) FROM (SELECT public.tfai_store_source_folder(p_company, p_source) AS at) w WHERE w.at IS NOT NULL));$a$],
    ['public.tfai_source_folder_kind(uuid,uuid)',
$a$  SELECT public.tfai_folder_hint(public.tfai_item_folder$a$,
$a$  SELECT coalesce((SELECT public.tfai_folder_hint(public.tfai_item_folder$a$],
    ['public.tfai_source_folder_kind(uuid,uuid)',
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1$a$,
$a$ORDER BY i.updated_at DESC, i.request_id LIMIT 1),
    (SELECT public.tfai_folder_hint(w.at) ->> 'kind' FROM (SELECT p_source AS id, 0 AS n
       UNION ALL SELECT x.id, 1 FROM public.tfai_derivation d CROSS JOIN LATERAL (VALUES (d.parent_source_id), (d.container_source_id)) x (id) WHERE d.company_id = p_company AND d.source_id = p_source) q
      CROSS JOIN LATERAL (SELECT public.tfai_store_source_folder(p_company, q.id) AS at) w WHERE w.at IS NOT NULL ORDER BY q.n LIMIT 1))$a$],
    ['public.tfai_ledger_files_open(uuid,date,date)',
$a$(p_to IS NULL OR EXISTS (SELECT 1 FROM public.tfai_intake_item i$a$,
$a$(p_to IS NULL OR public.tfai_folder_hint(public.tfai_store_source_folder(p_company, x.id)) ->> 'year' IN (extract(year FROM p_to)::text, extract(year FROM p_from)::text)
          OR EXISTS (SELECT 1 FROM public.tfai_intake_item i$a$],
    ['public.tfai_output_json(tfai_output)',
$a$'closed_at', o.closed_at, 'totals', o.totals,
    'files', o.files))$a$,
$a$'closed_at', o.closed_at,
    'released', CASE WHEN public.tfai_is_store(o.company_id) OR public.tfai_store_wanted(o.company_id) THEN EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = o.company_id AND r.output_id = o.id) END,
    'totals', CASE WHEN NOT public.tfai_output_held(o) THEN o.totals END, 'files', CASE WHEN public.tfai_output_held(o) THEN '[]'::jsonb ELSE o.files END))$a$],
    ['public.tfai_inbox_list_do(uuid, bigint, jsonb)',
$a$'mail', public.tfai_mail_json(p_company),$a$,
$a$'mail', public.tfai_mail_json(p_company), 'uploads', public.tfai_uploads_open(p_company),$a$],
    ['public.tfai_inbox_list_do(uuid, bigint, jsonb)',
$a$jsonb_agg(public.tfai_inbox_json(f) ORDER BY$a$,
$a$jsonb_agg(public.tfai_inbox_json(f) || coalesce((SELECT jsonb_strip_nulls(jsonb_build_object('by', public.tfai_person_name(s.made_by_id), 'sent_at', s.made_at, 'away', s.missing_at)) FROM public.tfai_store_file s WHERE s.company_id = p_company AND s.id = f.file_id AND s.made_by_id IS NOT NULL), '{}'::jsonb) ORDER BY$a$],
    ['public.tfai_refusal_detail(text)',
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference']) k$a$,
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference', 'name']) k$a$],
    ['public.tfai_reset_effect(text, text)',
$a$'tfai_platform_access', 'tfai_platform_view') AND p_action = 'RESET'$a$,
$a$'tfai_platform_access', 'tfai_platform_view', 'tfai_store') AND p_action = 'RESET'$a$],
    ['public.tfai_administrator_only(bigint, boolean)',
$a$RAISE EXCEPTION 'E-ADMIN-ONLY' USING ERRCODE = 'TFA01'; END IF;$a$,
$a$RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;  -- nobody else learns that there is such a thing$a$],
    ['public.tfai_call_entry_check(jsonb)',
$a$    RETURN 'E-WEB-SESSION';
  END IF;
$a$,
$a$    RETURN 'E-WEB-SESSION';
  END IF;
  -- a call of the platform's AI holds as long as its run is open and the account that pays is still the holder
  IF e->>'client_id' LIKE 'platform-ai:%' AND NOT EXISTS (SELECT 1 FROM public.tfai_ai_run r WHERE 'platform-ai:' || r.id = e->>'client_id' AND r.state = 'OPEN' AND r.ends_at > public.tfai_clock()
                                                             AND public.tfai_holder(r.of_company) = r.payer_id) THEN
    RETURN 'E-AI-ENDED';
  END IF;
$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$NOT IN ('en', 'zh') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "language", "allowed": ["en", "zh"]}'); END IF;$a$,
$a$NOT IN ('en', 'zh', 'zht') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "language", "allowed": ["en", "zh", "zht"]}'); END IF;$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$    IF nullif(btrim(coalesce(p ->> 'month_limit', '')), '') IS NULL THEN n.month_limit := NULL;
    ELSIF (p ->> 'month_limit') !~$a$,
$a$    IF coalesce(p ->> 'month_limit', '') !~$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$  IF p ? 'active' THEN$a$,
$a$  IF o.gmail_key IS NULL AND n.gmail_key IS NOT NULL AND n.month_limit IS NULL THEN PERFORM public.tfai_refuse('E-CLIENT-HOURS', '{"field": "month_limit"}'); END IF;  -- a new client never comes without hours; 0 means none
  IF p ? 'active' THEN$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$  IF o.company_id IS NULL THEN
    INSERT INTO public.tfai_client (company_id, gmail, gmail_key, language, state, month_limit, set_by_id, created_at, updated_at)
    VALUES (p_company, n.gmail, n.gmail_key, coalesce(n.language, 'en'), coalesce(n.state, 'ACTIVE'), n.month_limit, p_user, v_now, v_now);$a$,
$a$  IF p ? 'ask_days' THEN
    IF coalesce(p ->> 'ask_days', '') !~ '^[0-9]{1,2}$' OR (p ->> 'ask_days')::int > 90 THEN PERFORM public.tfai_refuse('E-CLIENT-ASK', '{"field": "ask_days"}'); END IF;
    n.ask_days := (p ->> 'ask_days')::int;
  END IF;
  IF o.company_id IS NULL THEN
    INSERT INTO public.tfai_client (company_id, gmail, gmail_key, language, state, month_limit, ask_days, set_by_id, created_at, updated_at)
    VALUES (p_company, n.gmail, n.gmail_key, coalesce(n.language, 'en'), coalesce(n.state, 'ACTIVE'), n.month_limit, n.ask_days, p_user, v_now, v_now);$a$],
    ['public.tfai_client_set_do(uuid, bigint, jsonb)',
$a$month_limit = n.month_limit, user_id$a$,
$a$month_limit = n.month_limit, ask_days = n.ask_days, user_id$a$],
    ['public.tfai_client_json(uuid)',
$a$'limit', k.month_limit, $a$,
$a$'limit', k.month_limit, 'ask_days', coalesce(k.ask_days, CASE WHEN public.tfai_is_store(c.id) THEN 7 ELSE 0 END), $a$],
    ['public.tfai_calendar_step(jsonb, text, jsonb)',
$a$    PERFORM public.tfai_client_todo_due();
$a$,
$a$    PERFORM public.tfai_client_todo_due();
    PERFORM public.tfai_paper_ask();
$a$],
    ['public.tfai_cpa_admit_do(bigint, jsonb)',
$a$  RETURN jsonb_build_object('cpa', public.tfai_cpa_json(v_id));$a$,
$a$  IF v_on THEN PERFORM public.tfai_cpa_wanted_joined(v_id); END IF;
  RETURN jsonb_build_object('cpa', public.tfai_cpa_json(v_id));$a$],
    ['public.tfai_holder_offer_end_do(bigint, jsonb)',
$a$  v_state := CASE WHEN o.offered_by_id = p_user THEN 'WITHDRAWN' ELSE 'DECLINED' END;$a$,
$a$  IF o.offered_by_id = p_user AND o.asked_by_id IS NOT NULL THEN PERFORM public.tfai_refuse('E-HOLDER-ASKED', '{"field": "offer_id"}'); END IF;  -- the client asked for it: the present CPA does not end it
  v_state := CASE WHEN o.offered_by_id = p_user THEN 'WITHDRAWN' ELSE 'DECLINED' END;$a$],
    ['public.tfai_holder_offer_list_do(bigint)',
$a$'from', public.tfai_person_name(o.offered_by_id), 'to', public.tfai_person_name(o.user_id))$a$,
$a$'from', public.tfai_person_name(o.offered_by_id), 'to', public.tfai_person_name(o.user_id), 'asked', o.asked_by_id IS NOT NULL,
        'years', (SELECT coalesce(jsonb_agg(f.year_name ORDER BY f.start_date), '[]'::jsonb) FROM public.tfai_fiscal_period f WHERE f.company_id = o.company_id AND f.status <> 'WITHDRAWN'),
        'away', (SELECT coalesce(jsonb_agg(DISTINCT s.name), '[]'::jsonb) FROM public.tfai_store_file s WHERE s.company_id = o.company_id AND s.state = 'READY' AND s.missing_at IS NOT NULL))$a$],
    ['public.tfai_push_news(bigint)',
$a$AND a.state = 'WAITING' WHERE mine.role <> 'CLIENT') x (at)$a$,
$a$AND a.state = 'WAITING' WHERE mine.role <> 'CLIENT'
    UNION ALL
    SELECT max(m.made_at) FROM mine JOIN public.tfai_message m ON m.company_id = mine.company_id AND m.state = 'SENT' AND m.from_id <> p_user
    UNION ALL
    SELECT max(n.made_at) FROM public.tfai_ai_notice n WHERE n.closed_at IS NULL AND CASE n.kind WHEN 'ASKED' THEN public.tfai_is_administrator(p_user) ELSE n.user_id = p_user OR public.tfai_is_administrator(p_user) END) x (at)$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$public.tfai_iso_date(p ->> 'day')) b ORDER BY 1 LIMIT 500) z));$a$,
$a$public.tfai_iso_date(p ->> 'day')) b WHERE b.origin <> 'CPA' OR NOT public.tfai_held(p_company, p_user) ORDER BY 1 LIMIT 500) z));$a$],
    ['public.tfai_tool_check_list(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');$a$,
$a$public.tfai_require('IMPORT_SOURCES');
  IF coalesce(p ->> 'what', '') NOT IN ('INVOICES', 'PAYROLL') AND public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$],
    ['public.tfai_tool_figure_trace(jsonb)',
$a$  RETURN public.tfai_figure_trace_do(v_cid, p);$a$,
$a$  IF public.tfai_held(v_cid, public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(v_cid, '{}'::jsonb); END IF;  -- the working papers of the CPA
  RETURN public.tfai_figure_trace_do(v_cid, p);$a$],
    ['public.tfai_tool_gst_list(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');$a$,
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$],
    ['public.tfai_tool_paper_list(jsonb)',
$a$  RETURN public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);$a$,
$a$  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN
    RETURN public.tfai_held_papers(public.tfai_ctx_company_id(), p, public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p));  -- by name, with what was released
  END IF;
  RETURN public.tfai_paper_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);$a$],
    ['public.tfai_tool_reconcile_list(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');$a$,
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$],
    ['public.tfai_tool_right(text, uuid, bigint)',
$a$THEN 'E-ADMIN-ONLY' END$a$,
$a$THEN 'E-NOT-FOUND' END$a$],
    ['public.tfai_tool_tax_compare(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');$a$,
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$],
    ['public.tfai_tool_tax_worksheets(jsonb)',
$a$public.tfai_require('IMPORT_SOURCES');$a$,
$a$public.tfai_require('IMPORT_SOURCES');
  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN public.tfai_held_year(public.tfai_ctx_company_id(), p); END IF;$a$],
    ['public.tfai_tool_workpaper_get(jsonb)',
$a$  RETURN v;
END$a$,
$a$  IF public.tfai_held(public.tfai_ctx_company_id(), public.tfai_ctx_user_id()) THEN RETURN '{"held": true}'::jsonb; END IF;
  RETURN v;
END$a$],
    ['public.tfai_web_page(jsonb, text, jsonb)',
$a$  IF v_company IS NULL AND p -> 'or_first' = 'true'::jsonb THEN$a$,
$a$  IF v_company IS NULL AND p ->> 'company' IS NOT NULL THEN v_company := public.tfai_page_opened(p ->> 'company', public.tfai_ctx_user_id()); END IF;  -- step 6: open to the administrator for a time
  IF v_company IS NULL AND p -> 'or_first' = 'true'::jsonb THEN$a$],
    ['public.tfai_op_recovery_config()',
$a$jsonb_build_object('company_id', c.id,$a$,
$a$jsonb_build_object('company_id', c.id, 'store', public.tfai_is_store(c.id),$a$],
    ['public.tfai_web_session_open(jsonb, text, text, text, text)',
$a$    IF v_code IS NULL THEN v_code := public.tfai_cpa_link(p_subject_sha256, p_email); END IF;$a$,
$a$    IF v_code IS NULL THEN v_code := public.tfai_cpa_link(p_subject_sha256, p_email); END IF;
    IF v_code IS NULL THEN v_code := public.tfai_self_link(p_subject_sha256, p_email); END IF;$a$],
    ['public.tfai_web_session_open(jsonb, text, text, text, text)',
$a$  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;$a$,
$a$  IF s ->> 'code' = 'E-SIGNIN-UNBOUND' THEN  -- nobody the platform knows: a person may register alone while the administrator allows it
    v_code := public.tfai_registration_begin(p_subject_sha256, p_token_sha256, p_email);
    IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  END IF;
  IF NOT (s->>'ok')::boolean THEN RETURN s; END IF;$a$]];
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

REVOKE ALL ON FUNCTION
  public.tfai_store_unchecked(), public.tfai_store_back(), public.tfai_store_seen(uuid, text, text, text), public.tfai_store_swept(uuid, uuid), public.tfai_op_restore_release(jsonb),
  public.tfai_is_store(uuid), public.tfai_store_source_folder(uuid, uuid),
  public.tfai_store_drive(text),
  public.tfai_store_wanted(uuid),
  public.tfai_store_state(uuid),
  public.tfai_store_agent(),
  public.tfai_store_open(uuid),
  public.tfai_store_open_all(),
  public.tfai_platform_settings(),
  public.tfai_storage_used(bigint),
  public.tfai_storage_limit_mb(bigint),
  public.tfai_platform_settings_get_do(bigint),
  public.tfai_platform_settings_set_do(bigint, jsonb),
  public.tfai_account_limit_set_do(bigint, jsonb),
  public.tfai_platform_drive_set_do(bigint, jsonb),
  public.tfai_platform_drive_end_do(bigint, jsonb),
  public.tfai_upload_kinds(),
  public.tfai_upload_same(uuid, text),
  public.tfai_uploads_open(uuid),
  public.tfai_upload_type(text),
  public.tfai_upload_begin_do(uuid, bigint, jsonb),
  public.tfai_upload_finish_do(uuid, bigint, jsonb),
  public.tfai_document_open_do(uuid, bigint, jsonb),
  public.tfai_result_release_do(uuid, bigint, jsonb),
  public.tfai_held(uuid, bigint),
  public.tfai_output_held(public.tfai_output),
  public.tfai_store_place(uuid),
  public.tfai_store_desk_folders(uuid[]),
  public.tfai_store_file_json(public.tfai_store_file),
  public.tfai_store_next(jsonb),
  public.tfai_store_meta_fault(public.tfai_store_file, jsonb),
  public.tfai_store_received(public.tfai_upload, jsonb),
  public.tfai_store_step(jsonb, text, jsonb),
  public.tfai_tool_platform_settings(jsonb),
  public.tfai_tool_platform_settings_set(jsonb),
  public.tfai_tool_account_limit_set(jsonb),
  public.tfai_tool_platform_drive_set(jsonb),
  public.tfai_tool_platform_drive_end(jsonb),
  public.tfai_tool_upload_begin(jsonb),
  public.tfai_tool_upload_finish(jsonb),
  public.tfai_tool_document_open(jsonb),
  public.tfai_tool_result_release(jsonb),
  public.tfai_terms_now(),
  public.tfai_registered_today(),
  public.tfai_gmail_known(text),
  public.tfai_self_link(text, text),
  public.tfai_registration_begin(text, text, text),
  public.tfai_web_register_form(jsonb, text),
  public.tfai_page_opened(text, bigint),
  public.tfai_web_terms(jsonb),
  public.tfai_web_register(jsonb, text, text, text, jsonb),
  public.tfai_terms_set_do(bigint, jsonb),
  public.tfai_message_side(uuid, bigint),
  public.tfai_message_unread(uuid, bigint),
  public.tfai_message_list_do(uuid, bigint),
  public.tfai_message_add_do(uuid, bigint, jsonb),
  public.tfai_message_question(uuid, jsonb),
  public.tfai_message_draft_do(uuid, bigint, jsonb),
  public.tfai_message_approve_do(uuid, bigint, jsonb),
  public.tfai_message_seen_do(uuid, bigint),
  public.tfai_leave_files(uuid, bigint),
  public.tfai_leave_may(uuid, bigint),
  public.tfai_leave_get_do(uuid, bigint),
  public.tfai_leave_begin_do(uuid, bigint),
  public.tfai_leave_confirm_do(uuid, bigint, jsonb),
  public.tfai_leave_records(uuid),
  public.tfai_leave_step(text, jsonb),
  public.tfai_cpa_change_offer(uuid, integer, integer),
  public.tfai_cpa_change_get_do(uuid, bigint),
  public.tfai_cpa_change_do(uuid, bigint, jsonb),
  public.tfai_cpa_change_end_do(uuid, bigint),
  public.tfai_paper_missing(uuid), public.tfai_paper_ask(),
  public.tfai_cpa_wanted_joined(integer),
  public.tfai_ai_month(),
  public.tfai_ai_next_month(),
  public.tfai_ai_price_now(text),
  public.tfai_ai_used(bigint, text, text),
  public.tfai_ai_key_now(bigint),
  public.tfai_ai_source(bigint),
  public.tfai_ai_limit(bigint, text),
  public.tfai_ai_again(bigint),
  public.tfai_ai_tell(bigint, text),
  public.tfai_ai_tools(text),
  public.tfai_ai_left(uuid, text, text, text),
  public.tfai_ai_run_open(jsonb),
  public.tfai_call_entry_ai(jsonb, jsonb, text),
  public.tfai_ai_call_tool(jsonb, jsonb, text, jsonb),
  public.tfai_ai_step(jsonb, text, jsonb),
  public.tfai_work_overview_do(bigint),
  public.tfai_ai_costs_do(bigint),
  public.tfai_ai_overview(),
  public.tfai_ai_allowance_set_do(bigint, jsonb),
  public.tfai_ai_usd(jsonb, text, boolean),
  public.tfai_ai_price_set_do(bigint, jsonb),
  public.tfai_ai_bill_set_do(bigint, jsonb),
  public.tfai_ai_call_settle_do(bigint, jsonb),
  public.tfai_ai_key_set_do(bigint, jsonb),
  public.tfai_ai_key_end_do(bigint),
  public.tfai_ai_ask_do(bigint),
  public.tfai_held_year(uuid, jsonb),
  public.tfai_held_papers(uuid, jsonb, jsonb),
  public.tfai_area_banking_do(uuid, bigint, jsonb),
  public.tfai_area_rows(uuid, text[], public.tfai_fiscal_period),
  public.tfai_area_files_do(uuid, bigint, jsonb), public.tfai_letter_list_do(uuid, bigint, jsonb),
  public.tfai_company_document_set_do(uuid, bigint, jsonb),
  public.tfai_tool_terms_set(jsonb),
  public.tfai_tool_message_list(jsonb),
  public.tfai_tool_message_add(jsonb),
  public.tfai_tool_message_draft(jsonb),
  public.tfai_tool_message_approve(jsonb),
  public.tfai_tool_message_seen(jsonb),
  public.tfai_tool_leave_get(jsonb),
  public.tfai_tool_leave_begin(jsonb),
  public.tfai_tool_leave_confirm(jsonb),
  public.tfai_tool_cpa_change_get(jsonb),
  public.tfai_tool_cpa_change(jsonb),
  public.tfai_tool_cpa_change_end(jsonb),
  public.tfai_tool_work_overview(jsonb),
  public.tfai_tool_ai_costs(jsonb),
  public.tfai_tool_ai_key_set(jsonb),
  public.tfai_tool_ai_key_end(jsonb),
  public.tfai_tool_ai_ask(jsonb),
  public.tfai_tool_ai_allowance_set(jsonb),
  public.tfai_tool_ai_price_set(jsonb),
  public.tfai_tool_ai_bill_set(jsonb),
  public.tfai_tool_ai_call_settle(jsonb),
  public.tfai_tool_area_banking(jsonb),
  public.tfai_tool_area_files(jsonb), public.tfai_tool_letter_list(jsonb),
  public.tfai_tool_company_document_set(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_platform_settings_get_do(bigint),
  public.tfai_platform_settings_set_do(bigint, jsonb),
  public.tfai_account_limit_set_do(bigint, jsonb),
  public.tfai_platform_drive_set_do(bigint, jsonb),
  public.tfai_platform_drive_end_do(bigint, jsonb),
  public.tfai_upload_begin_do(uuid, bigint, jsonb),
  public.tfai_upload_finish_do(uuid, bigint, jsonb),
  public.tfai_document_open_do(uuid, bigint, jsonb),
  public.tfai_result_release_do(uuid, bigint, jsonb),
  public.tfai_tool_platform_settings(jsonb),
  public.tfai_tool_platform_settings_set(jsonb),
  public.tfai_tool_account_limit_set(jsonb),
  public.tfai_tool_platform_drive_set(jsonb),
  public.tfai_tool_platform_drive_end(jsonb),
  public.tfai_tool_upload_begin(jsonb),
  public.tfai_tool_upload_finish(jsonb),
  public.tfai_tool_document_open(jsonb),
  public.tfai_tool_result_release(jsonb),
  public.tfai_held(uuid, bigint),
  public.tfai_web_register_form(jsonb, text),
  public.tfai_page_opened(text, bigint),
  public.tfai_web_terms(jsonb),
  public.tfai_web_register(jsonb, text, text, text, jsonb),
  public.tfai_call_entry_ai(jsonb, jsonb, text),
  public.tfai_ai_call_tool(jsonb, jsonb, text, jsonb),
  public.tfai_held_year(uuid, jsonb),
  public.tfai_held_papers(uuid, jsonb, jsonb),
  public.tfai_terms_set_do(bigint, jsonb),
  public.tfai_message_list_do(uuid, bigint),
  public.tfai_message_add_do(uuid, bigint, jsonb),
  public.tfai_message_draft_do(uuid, bigint, jsonb),
  public.tfai_message_approve_do(uuid, bigint, jsonb),
  public.tfai_message_seen_do(uuid, bigint),
  public.tfai_leave_get_do(uuid, bigint),
  public.tfai_leave_begin_do(uuid, bigint),
  public.tfai_leave_confirm_do(uuid, bigint, jsonb),
  public.tfai_cpa_change_get_do(uuid, bigint),
  public.tfai_cpa_change_do(uuid, bigint, jsonb),
  public.tfai_cpa_change_end_do(uuid, bigint),
  public.tfai_work_overview_do(bigint),
  public.tfai_ai_costs_do(bigint),
  public.tfai_ai_key_set_do(bigint, jsonb),
  public.tfai_ai_key_end_do(bigint),
  public.tfai_ai_ask_do(bigint),
  public.tfai_ai_allowance_set_do(bigint, jsonb),
  public.tfai_ai_price_set_do(bigint, jsonb),
  public.tfai_ai_bill_set_do(bigint, jsonb),
  public.tfai_ai_call_settle_do(bigint, jsonb),
  public.tfai_area_banking_do(uuid, bigint, jsonb),
  public.tfai_area_files_do(uuid, bigint, jsonb), public.tfai_letter_list_do(uuid, bigint, jsonb),
  public.tfai_company_document_set_do(uuid, bigint, jsonb),
  public.tfai_tool_terms_set(jsonb),
  public.tfai_tool_message_list(jsonb),
  public.tfai_tool_message_add(jsonb),
  public.tfai_tool_message_draft(jsonb),
  public.tfai_tool_message_approve(jsonb),
  public.tfai_tool_message_seen(jsonb),
  public.tfai_tool_leave_get(jsonb),
  public.tfai_tool_leave_begin(jsonb),
  public.tfai_tool_leave_confirm(jsonb),
  public.tfai_tool_cpa_change_get(jsonb),
  public.tfai_tool_cpa_change(jsonb),
  public.tfai_tool_cpa_change_end(jsonb),
  public.tfai_tool_work_overview(jsonb),
  public.tfai_tool_ai_costs(jsonb),
  public.tfai_tool_ai_key_set(jsonb),
  public.tfai_tool_ai_key_end(jsonb),
  public.tfai_tool_ai_ask(jsonb),
  public.tfai_tool_ai_allowance_set(jsonb),
  public.tfai_tool_ai_price_set(jsonb),
  public.tfai_tool_ai_bill_set(jsonb),
  public.tfai_tool_ai_call_settle(jsonb),
  public.tfai_tool_area_banking(jsonb),
  public.tfai_tool_area_files(jsonb), public.tfai_tool_letter_list(jsonb),
  public.tfai_tool_company_document_set(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_store_step(jsonb, text, jsonb), public.tfai_ai_step(jsonb, text, jsonb) TO tfai_bk_owner;
GRANT EXECUTE ON FUNCTION public.tfai_op_restore_release(jsonb) TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- the work on the Drive has no user: it comes on the login of the Worker's own module (tfai_backup), as the rates do
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
CREATE FUNCTION tfai_bk.store_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_store_step(p_binding, p_step, p)
$fn$;
CREATE FUNCTION tfai_bk.ai_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_ai_step(p_binding, p_step, p)
$fn$;
REVOKE ALL ON FUNCTION tfai_bk.store_step(jsonb, text, jsonb), tfai_bk.ai_step(jsonb, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.store_step(jsonb, text, jsonb), tfai_bk.ai_step(jsonb, text, jsonb) TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('platform_settings', 'tfai_tool_platform_settings', false, 'DENY_PLATFORM_SETTINGS', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ADMINISTRATOR',
        'The settings of the platform for its administrator: registration, the AI of the platform, storage, the connected Drives, the number of files and copies, and the storage each account uses. No content of a company.'),
       ('platform_settings_set', 'tfai_tool_platform_settings_set', false, 'DENY_PLATFORM_SETTINGS_SET', NULL, NULL, false, NULL, false, false, '{self_registration,registrations_per_day,platform_ai,ai_month_cents,ai_model,storage_mb,upload_way}',
        '{"self_registration": {"type": "boolean"}, "registrations_per_day": {"type": "integer"}, "platform_ai": {"type": "boolean"}, "ai_month_cents": {"type": "integer"}, "storage_mb": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Change the settings of the platform, by its administrator in the web app only.'),
       ('account_limit_set', 'tfai_tool_account_limit_set', false, 'DENY_ACCOUNT_LIMIT_SET', NULL, NULL, false, NULL, false, false, '{user_id,storage_mb}', '{"user_id": {"type": "integer"}, "storage_mb": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Set the storage of one account in the Drive of the platform, by its administrator in the web app only: user_id and storage_mb.'),
       ('platform_drive_set', 'tfai_tool_platform_drive_set', false, 'DENY_PLATFORM_DRIVE_SET', NULL, NULL, false, NULL, false, true, '{purpose,sealed,key_mark,account,root_id}', '{}', 'NO', 'ADMINISTRATOR',
        'Record the connection to the Drive of the platform (purpose FILES) or to the account of the copies (BACKUP), handed over encrypted by the server after the administrator signed in at Google. In the web app only.'),
       ('platform_drive_end', 'tfai_tool_platform_drive_end', false, 'DENY_PLATFORM_DRIVE_END', NULL, NULL, false, NULL, false, true, '{purpose}', '{}', 'NO', 'ADMINISTRATOR',
        'End the connection to the Drive of the platform or to the account of the copies, by the administrator in the web app only. Files stay; uploading and opening them stop.'),
       ('upload_begin', 'tfai_tool_upload_begin', true, 'DENY_UPLOAD', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{year,kind,name,size,sha256}', '{"year": {"type": "integer"}, "size": {"type": "integer"}}', 'WRITE', 'ANY',
        'Announce a document that a person uploads in the web app: fiscal year, kind of document, name, size and SHA-256. Type, size, storage and a document that is there already are checked before any of its content is taken.'),
       ('upload_finish', 'tfai_tool_upload_finish', true, 'DENY_UPLOAD', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{upload_id}', '{}', 'WRITE', 'ANY',
        'What became of an upload of the web app: received, refused with its reason, or still open.'),
       ('document_open', 'tfai_tool_document_open', true, 'DENY_FILE_OPEN', NULL, NULL, false, 'IMPORT_SOURCES', false, true, '{file_id,source_id}', '{}', 'WRITE', 'ANY',
        'Open one document of the company by its file_id or source_id, in the storage of the platform. A document of another company and a number that does not exist get the same answer.'),
       ('result_release', 'tfai_tool_result_release', true, 'DENY_RESULT_RELEASE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{output_ids}', '{"output_ids": {"type": "array"}}', 'NO', 'HOLDER',
        'Release papers, letters and drafts for the client of the company, in the web app only: output_ids. The client sees and downloads exactly these versions; a later version is released again.'),
       ('terms_set', 'tfai_tool_terms_set', false, 'DENY_TERMS_SET', NULL, NULL, false, NULL, false, false, '{body}', '{}', 'NO', 'ADMINISTRATOR',
        'Publish a new version of the terms and the privacy notice of the platform, by its administrator in the web app only. Everybody who registers accepts the version that is valid that day.'),
       ('message_list', 'tfai_tool_message_list', true, 'DENY_MESSAGE', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{}', '{}', 'READ', 'ANY',
        'The messages and questions of the company, the newest 100, with the number that this person has not read. An answer that is still a draft is seen by the CPA only.'),
       ('message_add', 'tfai_tool_message_add', true, 'DENY_MESSAGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{body,question}', '{"question": {"type": "boolean"}}', 'WRITE', 'ANY',
        'Write a message to the other people of the company, in the web app only. With question the CPA is asked for an answer.'),
       ('message_draft', 'tfai_tool_message_draft', true, 'DENY_MESSAGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{message_id,body}', '{}', 'NO', 'ANY',
        'Draft the answer to a question of the client: message_id of the question and body. The client sees it only after the CPA approved it in the web app.'),
       ('message_approve', 'tfai_tool_message_approve', true, 'DENY_MESSAGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{message_id,body}', '{}', 'NO', 'ANY',
        'Approve the answer to a question of the client, by the CPA in the web app only: message_id of the question and the final body.'),
       ('message_seen', 'tfai_tool_message_seen', true, 'DENY_MESSAGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{}', '{}', 'WRITE', 'ANY',
        'Mark the messages of the company as read by this person, in the web app only.'),
       ('leave_get', 'tfai_tool_leave_get', true, 'DENY_LEAVE', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{}', '{}', 'READ', 'ANY',
        'What this person takes along when leaving the company: number and size of the documents, and the archives that were prepared and downloaded.'),
       ('leave_begin', 'tfai_tool_leave_begin', true, 'DENY_LEAVE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{}', '{}', 'WRITE', 'ANY',
        'Prepare the archives with every document of the company for this person, in the web app only.'),
       ('leave_confirm', 'tfai_tool_leave_confirm', true, 'DENY_LEAVE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{leave_id}', '{}', 'WRITE', 'ANY',
        'End the access of a client who downloaded every archive, by the client in the web app only: leave_id.'),
       ('cpa_change_get', 'tfai_tool_cpa_change_get', true, 'DENY_CPA_CHANGE', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{}', '{}', 'READ', 'ANY',
        'The CPA of the company, an open request for another CPA, and the earlier ones.'),
       ('cpa_change', 'tfai_tool_cpa_change', true, 'DENY_CPA_CHANGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{gmail,name}', '{}', 'WRITE', 'ANY',
        'Ask for another CPA, by the client in the web app only: name and Google address of the new CPA, who takes the company over with an own confirmation.'),
       ('cpa_change_end', 'tfai_tool_cpa_change_end', true, 'DENY_CPA_CHANGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{}', '{}', 'WRITE', 'ANY',
        'Take back the request for another CPA, by the client in the web app only.'),
       ('ai_costs', 'tfai_tool_ai_costs', false, 'DENY_AI_COSTS', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ANY',
        'The cost of the AI that the platform calls for this account in the current month: allowance, own key, use, and the share of each company, in millionths of a US dollar.'),
       ('ai_key_set', 'tfai_tool_ai_key_set', false, 'DENY_AI_KEY', NULL, NULL, false, NULL, false, false, '{sealed,key_mark,month_cents}', '{"month_cents": {"type": "integer"}}', 'NO', 'ANY',
        'Record the own key of an account for the AI service, handed over encrypted by the server, and its monthly amount. In the web app only; the key is never shown again.'),
       ('ai_key_end', 'tfai_tool_ai_key_end', false, 'DENY_AI_KEY', NULL, NULL, false, NULL, false, false, '{}', '{}', 'NO', 'ANY',
        'End the use of the own key of this account, in the web app only.'),
       ('ai_ask', 'tfai_tool_ai_ask', false, 'DENY_AI_ASK', NULL, NULL, false, NULL, false, false, '{}', '{}', 'NO', 'ANY',
        'Ask the administrator of the platform for a higher AI allowance, in the web app only.'),
       ('ai_allowance_set', 'tfai_tool_ai_allowance_set', false, 'DENY_AI_ALLOWANCE_SET', NULL, NULL, false, NULL, false, false, '{user_id,month_cents}', '{"user_id": {"type": "integer"}, "month_cents": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Set the monthly AI allowance of one account in US cents, by the administrator of the platform in the web app only; 0 means none.'),
       ('ai_price_set', 'tfai_tool_ai_price_set', false, 'DENY_AI_PRICE_SET', NULL, NULL, false, NULL, false, false, '{model,first_day,input_usd,output_usd,cache_read_usd,cache_write_usd,source}', '{}', 'NO', 'ADMINISTRATOR',
        'Enter the price of an AI model from a day on, in US dollars for a million tokens, with its source, by the administrator of the platform in the web app only.'),
       ('ai_bill_set', 'tfai_tool_ai_bill_set', false, 'DENY_AI_BILL_SET', NULL, NULL, false, NULL, false, false, '{month,cents}', '{"cents": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Enter the amount that the AI service billed for a month that is over, to compare it with the recorded cost, by the administrator of the platform in the web app only.'),
       ('ai_call_settle', 'tfai_tool_ai_call_settle', false, 'DENY_AI_CALL_SETTLE', NULL, NULL, false, NULL, false, false, '{call_id,usd}', '{"call_id": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Settle an AI call that got no clear answer with the amount in the records of the AI service, by the administrator of the platform in the web app only.'),
       ('work_overview', 'tfai_tool_work_overview', false, 'DENY_WORK_OVERVIEW', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ANY',
        'Every company this person keeps the books of, in the order of the next year-end: missing statements, files and answers that wait, open exceptions and questions, the oldest open year, the next date of the CRA and the AI cost of the month.'),
       ('area_banking', 'tfai_tool_area_banking', true, 'DENY_AREA', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'READ', 'ANY',
        'The bank, card and investment accounts of the company with their statements, the days without a statement and the lines that wait for a confirmation; for one fiscal year or all.'),
       ('letter_list', 'tfai_tool_letter_list', true, 'DENY_AREA', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'NO', 'ANY',
        'The letters of the CPA to the company for one fiscal year, each in its newest version as text, with the address of the user of the company. The CPA mails them from their own mailbox; the system does not.'),
       ('area_files', 'tfai_tool_area_files', true, 'DENY_AREA', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{area,fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'READ', 'ANY',
        'The documents of one area with their state: CRA (letters and notices), SLIPS (tax slips received, with what was entered from them), COMPANY (company documents) or CPA (papers of an earlier year).'),
       ('company_document_set', 'tfai_tool_company_document_set', true, 'DENY_COMPANY_DOCUMENT', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{source_id,kind,title,day,valid_to}', '{}', 'NO', 'ANY',
        'Say what a company document is, in the web app only: source_id, kind, title, day and until when it is valid. The document itself stays as it is.');
UPDATE public.tfai_tool SET params = params || '{ask_days}'::text[], description = replace(description, ' (empty: no limit)', ' (0 to 744, needed with an address)') || ' ask_days: a missing paper is asked for again after so many days, 0 to 90; 0 = never.' WHERE name = 'client_set';
UPDATE public.tfai_tool SET while_suspended = true WHERE name IN ('document_open', 'leave_begin', 'leave_confirm', 'cpa_change', 'cpa_change_end');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 81;
UPDATE public.tfai_instance SET schema_head = 81;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
