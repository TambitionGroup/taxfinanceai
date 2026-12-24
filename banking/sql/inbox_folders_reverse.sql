-- Reverse of inbox_folders.sql: the functions as they were at schema head 45. The folder names kept with the listings go
-- with the column; the sources and their copies do not depend on them.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_source_json(public.tfai_source_record)',
$a$'inbox_file_id', r.inbox_file_id,
           'inbox_folder', public.tfai_source_folder(r.company_id, r.id),$a$,
$a$'inbox_file_id', r.inbox_file_id,$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$                         'folders', public.tfai_intake_folders(p_company, o.id),
                         'capabilities', jsonb$a$,
$a$                         'capabilities', jsonb$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$'name', i.name, 'folder', i.folder, 'kind', i.kind,$a$,
$a$'name', i.name, 'kind', i.kind,$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$error_code = EXCLUDED.error_code,
           folder = CASE WHEN it ? 'folder' THEN EXCLUDED.folder ELSE tfai_intake_item.folder END,
           attempts$a$,
$a$error_code = EXCLUDED.error_code,
           attempts$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$CASE WHEN v_done THEN NULL WHEN v_state = 'FAILED' THEN v_code END, v_folder, v_now)$a$,
$a$CASE WHEN v_done THEN NULL WHEN v_state = 'FAILED' THEN v_code END, v_now)$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$(company_id, request_id, file_id, revision, name, kind, step, state, error_code,
                                         folder, updated_at)$a$,
$a$(company_id, request_id, file_id, revision, name, kind, step, state, error_code,
                                         updated_at)$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$       OR (it ? 'folder' AND (jsonb_typeof(it -> 'folder') <> 'string' OR length(it ->> 'folder') > 2000))
       OR EXISTS (SELECT 1 FROM jsonb_object_keys(it) k
                   WHERE k NOT IN ('file_id', 'revision', 'kind', 'name', 'folder', 'step', 'state', 'error_code')) THEN$a$,
$a$       OR EXISTS (SELECT 1 FROM jsonb_object_keys(it) k
                   WHERE k NOT IN ('file_id', 'revision', 'kind', 'name', 'step', 'state', 'error_code')) THEN$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$v_code := it ->> 'error_code';
    v_folder := CASE WHEN public.tfai_intake_gated(v_cid) THEN '' ELSE public.tfai_intake_folder(it ->> 'folder') END;
$a$,
$a$v_code := it ->> 'error_code';
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$  v_done boolean;
  v_folder text;
  v_items jsonb$a$,
$a$  v_done boolean;
  v_items jsonb$a$]];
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

DROP FUNCTION public.tfai_source_folder(uuid, uuid), public.tfai_intake_folders(uuid, uuid), public.tfai_folder_hint(text),
  public.tfai_intake_folder(text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DROP INDEX public.tfai_intake_item_source;
ALTER TABLE public.tfai_intake_item DROP COLUMN folder;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 45;
UPDATE public.tfai_instance SET schema_head = 45;
