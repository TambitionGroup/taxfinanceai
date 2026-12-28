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
                                  'platform_settings', 'platform_settings_set', 'account_limit_set', 'platform_drive_set', 'platform_drive_end', 'upload_begin', 'upload_finish', 'document_open', 'result_release') THEN$a$],
    ['public.tfai_client_copies(uuid)',
$a$WHERE d.company_id = p_company AND NOT public.tfai_client_inbox_held(p_company)$a$,
$a$WHERE d.company_id = p_company AND NOT public.tfai_is_store(p_company) AND NOT public.tfai_client_inbox_held(p_company)$a$],
    ['public.tfai_client_job_due()',
$a$FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE')$a$,
$a$FROM public.tfai_agent_binding b WHERE b.status = 'ACTIVE' AND NOT public.tfai_is_store(b.company_id))$a$],
    ['public.tfai_client_mail_due(uuid[])',
$a$m.company_id = ANY (p_ok) AND$a$,
$a$m.company_id = ANY (p_ok) AND NOT public.tfai_is_store(m.company_id) AND$a$],
    ['public.tfai_client_share_due(uuid[])',
$a$WHERE c.company_id = ANY (p_ok) AND$a$,
$a$WHERE c.company_id = ANY (p_ok) AND NOT public.tfai_is_store(c.company_id) AND$a$],
    ['public.tfai_company_facts(bigint)',
$a$THEN true END, 'test_company',$a$,
$a$THEN true END, 'store', public.tfai_store_state(c.id), 'test_company',$a$],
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
      ('DENY_RESET', 'EVENT', false, $a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL) THEN$a$,
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id)) THEN$a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL LOOP$a$,
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id) LOOP$a$],
    ['public.tfai_output_json(tfai_output)',
$a$'closed_at', o.closed_at, 'totals', o.totals,
    'files', o.files))$a$,
$a$'closed_at', o.closed_at,
    'released', CASE WHEN public.tfai_is_store(o.company_id) THEN EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = o.company_id AND r.output_id = o.id) END,
    'totals', CASE WHEN NOT public.tfai_output_held(o) THEN o.totals END, 'files', CASE WHEN public.tfai_output_held(o) THEN '[]'::jsonb ELSE o.files END))$a$],
    ['public.tfai_refusal_detail(text)',
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference']) k$a$,
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference', 'name']) k$a$],
    ['public.tfai_reset_effect(text, text)',
$a$'tfai_platform_access', 'tfai_platform_view') AND p_action = 'RESET'$a$,
$a$'tfai_platform_access', 'tfai_platform_view', 'tfai_store') AND p_action = 'RESET'$a$]];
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
  public.tfai_is_store(uuid),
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
  public.tfai_upload_type(text),
  public.tfai_upload_begin_do(uuid, bigint, jsonb),
  public.tfai_upload_finish_do(uuid, bigint, jsonb),
  public.tfai_document_open_do(uuid, bigint, jsonb),
  public.tfai_result_release_do(uuid, bigint, jsonb),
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
  public.tfai_tool_result_release(jsonb) FROM PUBLIC;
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
  public.tfai_tool_result_release(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_store_step(jsonb, text, jsonb) TO tfai_bk_owner;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- the work on the Drive has no user: it comes on the login of the Worker's own module (tfai_backup), as the rates do
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
CREATE FUNCTION tfai_bk.store_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_store_step(p_binding, p_step, p)
$fn$;
REVOKE ALL ON FUNCTION tfai_bk.store_step(jsonb, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.store_step(jsonb, text, jsonb) TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('platform_settings', 'tfai_tool_platform_settings', false, 'DENY_PLATFORM_SETTINGS', NULL, NULL, true, NULL, false, false, '{}', '{}', 'NO', 'ADMINISTRATOR',
        'The settings of the platform for its administrator: registration, the AI of the platform, storage, the connected Drives, the number of files and copies, and the storage each account uses. No content of a company.'),
       ('platform_settings_set', 'tfai_tool_platform_settings_set', false, 'DENY_PLATFORM_SETTINGS_SET', NULL, NULL, false, NULL, false, false, '{self_registration,registrations_per_day,platform_ai,ai_month_cents,storage_mb,upload_way}',
        '{"self_registration": {"type": "boolean"}, "registrations_per_day": {"type": "integer"}, "platform_ai": {"type": "boolean"}, "ai_month_cents": {"type": "integer"}, "storage_mb": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Change the settings of the platform, by its administrator in the web app only.'),
       ('account_limit_set', 'tfai_tool_account_limit_set', false, 'DENY_ACCOUNT_LIMIT_SET', NULL, NULL, false, NULL, false, false, '{user_id,storage_mb}', '{"user_id": {"type": "integer"}, "storage_mb": {"type": "integer"}}', 'NO', 'ADMINISTRATOR',
        'Set the storage of one account in the Drive of the platform, by its administrator in the web app only: user_id and storage_mb.'),
       ('platform_drive_set', 'tfai_tool_platform_drive_set', false, 'DENY_PLATFORM_DRIVE_SET', NULL, NULL, false, NULL, false, false, '{purpose,sealed,key_mark,account,root_id}', '{}', 'NO', 'ADMINISTRATOR',
        'Record the connection to the Drive of the platform (purpose FILES) or to the account of the copies (BACKUP), handed over encrypted by the server after the administrator signed in at Google. In the web app only.'),
       ('platform_drive_end', 'tfai_tool_platform_drive_end', false, 'DENY_PLATFORM_DRIVE_END', NULL, NULL, false, NULL, false, false, '{purpose}', '{}', 'NO', 'ADMINISTRATOR',
        'End the connection to the Drive of the platform or to the account of the copies, by the administrator in the web app only. Files stay; uploading and opening them stop.'),
       ('upload_begin', 'tfai_tool_upload_begin', true, 'DENY_UPLOAD', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{year,kind,name,size,sha256}', '{"year": {"type": "integer"}, "size": {"type": "integer"}}', 'WRITE', 'ANY',
        'Announce a document that a person uploads in the web app: fiscal year, kind of document, name, size and SHA-256. Type, size, storage and a document that is there already are checked before any of its content is taken.'),
       ('upload_finish', 'tfai_tool_upload_finish', true, 'DENY_UPLOAD', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{upload_id}', '{}', 'WRITE', 'ANY',
        'What became of an upload of the web app: received, refused with its reason, or still open.'),
       ('document_open', 'tfai_tool_document_open', true, 'DENY_FILE_OPEN', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{file_id}', '{}', 'WRITE', 'ANY',
        'Open one document of the company in the web app. A document of another company and a number that does not exist get the same answer.'),
       ('result_release', 'tfai_tool_result_release', true, 'DENY_RESULT_RELEASE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{output_ids}', '{"output_ids": {"type": "array"}}', 'NO', 'HOLDER',
        'Release papers, letters and drafts for the client of the company, in the web app only: output_ids. The client sees and downloads exactly these versions; a later version is released again.');
UPDATE public.tfai_tool SET while_suspended = true WHERE name IN ('document_open');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 80;
UPDATE public.tfai_instance SET schema_head = 80;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
