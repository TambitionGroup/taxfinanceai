-- Reverse of store_base.sql, store_run.sql and store_out.sql. A connected Drive, a file or a setting is history: with one row of it the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_platform_drive) OR EXISTS (SELECT 1 FROM public.tfai_store) OR EXISTS (SELECT 1 FROM public.tfai_account_limit) OR EXISTS (SELECT 1 FROM public.tfai_platform_setting s WHERE s.set_at IS NOT NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_store_trash) THEN
    RAISE EXCEPTION 'E-STORE-HISTORY: the Drive of the platform, a file, a limit or a setting is recorded; the migration of the store is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name = ANY ('{platform_settings,platform_settings_set,account_limit_set,platform_drive_set,platform_drive_end,upload_begin,upload_finish,document_open,result_release}');
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
DROP FUNCTION tfai_bk.store_step(jsonb, text, jsonb);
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
                                  'platform_settings', 'platform_settings_set', 'account_limit_set', 'platform_drive_set', 'platform_drive_end', 'upload_begin', 'upload_finish', 'document_open', 'result_release') THEN$a$,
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
    ['public.tfai_client_share_due(uuid[])',
$a$WHERE c.company_id = ANY (p_ok) AND NOT public.tfai_is_store(c.company_id) AND$a$,
$a$WHERE c.company_id = ANY (p_ok) AND$a$],
    ['public.tfai_company_facts(bigint)',
$a$THEN true END, 'store', public.tfai_store_state(c.id), 'test_company',$a$,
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
      ('DENY_RESET', 'EVENT', false, $a$,
$a$      ('DENY_RESET', 'EVENT', false, $a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id) LOOP$a$,
$a$FOR r IN SELECT * FROM public.tfai_drive_root d WHERE d.valid_to IS NULL LOOP$a$],
    ['public.tfai_op_root_register(jsonb)',
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL AND NOT public.tfai_is_store(d.company_id)) THEN$a$,
$a$FROM public.tfai_drive_root d WHERE d.valid_to IS NULL) THEN$a$],
    ['public.tfai_output_json(tfai_output)',
$a$'closed_at', o.closed_at,
    'released', CASE WHEN public.tfai_is_store(o.company_id) THEN EXISTS (SELECT 1 FROM public.tfai_release_result r WHERE r.company_id = o.company_id AND r.output_id = o.id) END,
    'totals', CASE WHEN NOT public.tfai_output_held(o) THEN o.totals END, 'files', CASE WHEN public.tfai_output_held(o) THEN '[]'::jsonb ELSE o.files END))$a$,
$a$'closed_at', o.closed_at, 'totals', o.totals,
    'files', o.files))$a$],
    ['public.tfai_refusal_detail(text)',
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference', 'name']) k$a$,
$a$'allowed', 'min', 'max', 'number', 'next', 'use', 'difference']) k$a$],
    ['public.tfai_reset_effect(text, text)',
$a$'tfai_platform_access', 'tfai_platform_view', 'tfai_store') AND p_action = 'RESET'$a$,
$a$'tfai_platform_access', 'tfai_platform_view') AND p_action = 'RESET'$a$]];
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
RESET ROLE;
DROP TRIGGER tfai_store_file_gone ON public.tfai_store_file;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION
  public.tfai_tool_result_release(jsonb),
  public.tfai_tool_document_open(jsonb),
  public.tfai_tool_upload_finish(jsonb),
  public.tfai_tool_upload_begin(jsonb),
  public.tfai_tool_platform_drive_end(jsonb),
  public.tfai_tool_platform_drive_set(jsonb),
  public.tfai_tool_account_limit_set(jsonb),
  public.tfai_tool_platform_settings_set(jsonb),
  public.tfai_tool_platform_settings(jsonb),
  public.tfai_store_step(jsonb, text, jsonb),
  public.tfai_store_received(public.tfai_upload, jsonb),
  public.tfai_store_meta_fault(public.tfai_store_file, jsonb),
  public.tfai_store_next(jsonb),
  public.tfai_store_file_json(public.tfai_store_file),
  public.tfai_store_desk_folders(uuid[]),
  public.tfai_store_place(uuid),
  public.tfai_output_held(public.tfai_output),
  public.tfai_result_release_do(uuid, bigint, jsonb),
  public.tfai_document_open_do(uuid, bigint, jsonb),
  public.tfai_upload_finish_do(uuid, bigint, jsonb),
  public.tfai_upload_begin_do(uuid, bigint, jsonb),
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
  public.tfai_is_store(uuid),
  public.tfai_store_file_gone();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_release_result,tfai_store_copy,tfai_store_trash,tfai_store_ticket,tfai_upload,tfai_store_file,tfai_store_folder,tfai_store,tfai_platform_drive,tfai_account_limit,tfai_platform_setting}');
DROP TABLE public.tfai_release_result, public.tfai_store_copy, public.tfai_store_trash, public.tfai_store_ticket, public.tfai_upload, public.tfai_store_file, public.tfai_store_folder, public.tfai_store, public.tfai_platform_drive, public.tfai_account_limit, public.tfai_platform_setting;
REVOKE INSERT (label, backup_authority) ON public.tfai_agent FROM tfai_svc;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 79;
UPDATE public.tfai_instance SET schema_head = 79;
