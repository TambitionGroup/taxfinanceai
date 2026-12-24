-- The folders of the Inbox (OD-079; FSD 1.0 Part B FU-2): K4 reads the Inbox at every level and names the folder of each
-- file; K3 keeps it with the listing of the intake request. A year and a kind of document are read from the folder names
-- as a hint only: the document itself decides its period and its type. One column, functions; no row changes.
ALTER TABLE public.tfai_intake_item ADD COLUMN folder text NOT NULL DEFAULT '' CHECK (length(folder) <= 255);
CREATE INDEX tfai_intake_item_source ON public.tfai_intake_item (company_id, source_id) WHERE source_id IS NOT NULL;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- A folder path below the Inbox as K4 names it ('2026/27-Invoices-Income'): each part cleaned like a file name
CREATE FUNCTION public.tfai_intake_folder(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT left(coalesce(string_agg(public.tfai_clean_filename(s.part), '/' ORDER BY s.n), ''), 255)
    FROM unnest(string_to_array(coalesce(p, ''), '/')) WITH ORDINALITY s(part, n) WHERE btrim(s.part) <> ''
$fn$;

-- The year and the kind in a folder path; capital letters, a number in front, plural forms and the order of the words do
-- not matter; any other name gives no kind (nothing is guessed). The deepest folder with a kind counts.
CREATE FUNCTION public.tfai_folder_hint(p_folder text) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH part AS (SELECT s.part, s.n FROM unnest(string_to_array(coalesce(p_folder, ''), '/')) WITH ORDINALITY s(part, n)),
  norm AS (SELECT part.n, (SELECT string_agg(regexp_replace(w, 's$', ''), ' ' ORDER BY regexp_replace(w, 's$', '') COLLATE "C")
                             FROM regexp_split_to_table(lower(part.part), '[^a-z]+') w WHERE w <> '') AS name FROM part),
  kind AS (SELECT norm.n, k.kind FROM norm JOIN (VALUES
             ('banking', 'BANKING'), ('investment', 'INVESTMENT'), ('income invoice', 'INVOICE_INCOME'),
             ('expense invoice', 'INVOICE_EXPENSE'), ('ledger report', 'LEDGER_REPORT'),
             ('payroll timesheet', 'TIMESHEET_PAYROLL'), ('corporation', 'CORPORATION'), ('cpa report', 'CPA_REPORT'),
             ('cra report', 'CRA_REPORT')) k(name, kind) ON k.name = norm.name)
  SELECT jsonb_build_object(
    'year', (SELECT btrim(part.part)::int FROM part WHERE btrim(part.part) ~ '^(19|20)[0-9]{2}$' ORDER BY part.n LIMIT 1),
    'kind', (SELECT kind.kind FROM kind ORDER BY kind.n DESC LIMIT 1))
$fn$;

-- The folders of one intake request with their counts, for a page a person reads
CREATE FUNCTION public.tfai_intake_folders(p_company uuid, p_request uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(public.tfai_folder_hint(q.folder) || jsonb_build_object('folder', q.folder, 'files', q.files,
                              'registered', q.registered, 'refused', q.refused, 'failed', q.failed)
                            ORDER BY q.folder COLLATE "C"), '[]'::jsonb)
    FROM (SELECT i.folder, count(*) AS files,
                 count(*) FILTER (WHERE i.state = 'SKIPPED_REGISTERED' OR i.outcome IN ('REGISTERED', 'DUPLICATE')) AS registered,
                 count(*) FILTER (WHERE i.outcome = 'REJECTED') AS refused,
                 count(*) FILTER (WHERE i.state = 'FAILED') AS failed
            FROM public.tfai_intake_item i WHERE i.company_id = p_company AND i.request_id = p_request GROUP BY i.folder) q
$fn$;

-- The folder a registered source was last listed in, with its hint; NULL without a listing that names the source
CREATE FUNCTION public.tfai_source_folder(p_company uuid, p_source uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN (SELECT jsonb_build_object('path', i.folder) || public.tfai_folder_hint(i.folder)
            FROM public.tfai_intake_item i WHERE i.company_id = p_company AND i.source_id = p_source AND i.folder <> ''
           ORDER BY i.updated_at DESC, i.request_id LIMIT 1);
END
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$  v_done boolean;
  v_items jsonb$a$,
$a$  v_done boolean;
  v_folder text;
  v_items jsonb$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$v_code := it ->> 'error_code';
$a$,
$a$v_code := it ->> 'error_code';
    v_folder := CASE WHEN public.tfai_intake_gated(v_cid) THEN '' ELSE public.tfai_intake_folder(it ->> 'folder') END;
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$       OR EXISTS (SELECT 1 FROM jsonb_object_keys(it) k
                   WHERE k NOT IN ('file_id', 'revision', 'kind', 'name', 'step', 'state', 'error_code')) THEN$a$,
$a$       OR (it ? 'folder' AND (jsonb_typeof(it -> 'folder') <> 'string' OR length(it ->> 'folder') > 2000))
       OR EXISTS (SELECT 1 FROM jsonb_object_keys(it) k
                   WHERE k NOT IN ('file_id', 'revision', 'kind', 'name', 'folder', 'step', 'state', 'error_code')) THEN$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$(company_id, request_id, file_id, revision, name, kind, step, state, error_code,
                                         updated_at)$a$,
$a$(company_id, request_id, file_id, revision, name, kind, step, state, error_code,
                                         folder, updated_at)$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$CASE WHEN v_done THEN NULL WHEN v_state = 'FAILED' THEN v_code END, v_now)$a$,
$a$CASE WHEN v_done THEN NULL WHEN v_state = 'FAILED' THEN v_code END, v_folder, v_now)$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)',
$a$error_code = EXCLUDED.error_code,
           attempts$a$,
$a$error_code = EXCLUDED.error_code,
           folder = CASE WHEN it ? 'folder' THEN EXCLUDED.folder ELSE tfai_intake_item.folder END,
           attempts$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$'name', i.name, 'kind', i.kind,$a$,
$a$'name', i.name, 'folder', i.folder, 'kind', i.kind,$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$                         'capabilities', jsonb$a$,
$a$                         'folders', public.tfai_intake_folders(p_company, o.id),
                         'capabilities', jsonb$a$],
    ['public.tfai_source_json(public.tfai_source_record)',
$a$'inbox_file_id', r.inbox_file_id,$a$,
$a$'inbox_file_id', r.inbox_file_id,
           'inbox_folder', public.tfai_source_folder(r.company_id, r.id),$a$]];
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

REVOKE ALL ON FUNCTION public.tfai_intake_folder(text), public.tfai_folder_hint(text), public.tfai_intake_folders(uuid, uuid),
  public.tfai_source_folder(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_source_folder(uuid, uuid) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 46;
UPDATE public.tfai_instance SET schema_head = 46;
