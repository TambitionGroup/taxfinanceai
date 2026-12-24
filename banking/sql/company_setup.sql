-- One-step set-up of a company (OD-080; FSD 1.0 Part B FU-1, FU-2): one press binds the automation agent, finds the
-- company's Inbox and Processed folders in the folder TaxFinanceAI of My Drive, makes the ones that are missing, and registers
-- both with the R0 rules. A set-up is an intake request with the scope SETUP: it is woken, continued and closed like any other.
ALTER TABLE public.tfai_intake_request ADD COLUMN setup jsonb;
ALTER TABLE public.tfai_intake_request DROP CONSTRAINT tfai_intake_request_scope_check;
ALTER TABLE public.tfai_intake_request ADD CONSTRAINT tfai_intake_request_scope_check
  CHECK (scope ~ '^(INBOX|INSTALLATION_UNASSIGNED|YEARLY:[0-9]{4}|SETUP)$');
ALTER TABLE public.tfai_intake_request ADD CONSTRAINT tfai_intake_request_setup_check CHECK ((setup IS NULL) OR scope = 'SETUP');

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- What K4 found: at most 300 folders directly in the folder TaxFinanceAI, each with the Inbox and Processed folders in it
CREATE FUNCTION public.tfai_setup_found_ok(f jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF jsonb_typeof(f) IS DISTINCT FROM 'array' OR jsonb_array_length(f) > 300 THEN RETURN false; END IF;
  RETURN NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(f) c
     WHERE jsonb_typeof(c) <> 'object' OR coalesce(c ->> 'folder_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
        OR jsonb_typeof(c -> 'name') IS DISTINCT FROM 'string' OR length(c ->> 'name') > 1000
        OR jsonb_typeof(c -> 'roles') IS DISTINCT FROM 'array'
        OR (SELECT count(*) FROM jsonb_object_keys(c)) <> 3
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof(c -> 'roles') = 'array' THEN c -> 'roles' ELSE '[]' END) r
                    WHERE jsonb_typeof(r) <> 'object' OR coalesce(r ->> 'role', '') NOT IN ('INBOX', 'PROCESSED')
                       OR coalesce(r ->> 'folder_id', '') !~ '^[A-Za-z0-9_-]{1,200}$'
                       OR jsonb_typeof(r -> 'name') IS DISTINCT FROM 'string' OR length(r ->> 'name') > 1000));
END
$fn$;

-- A company name as a folder name is compared: capital letters, spaces and punctuation do not matter, all else does
CREATE FUNCTION public.tfai_setup_name(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT regexp_replace(lower(coalesce(p, '')), '[[:space:][:punct:]]', '', 'g') $fn$;

-- The open request of a company that is due a wake-up: never woken, or no activity for five minutes, at most three attempts
CREATE FUNCTION public.tfai_intake_wake_due(p_company uuid) RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT o.id FROM public.tfai_intake_request o
   WHERE o.company_id = p_company AND o.closed_at IS NULL AND o.wake_attempts < 3
     AND coalesce(greatest(o.last_wake_at, o.last_progress_at), '-infinity') <= public.tfai_clock() - interval '5 minutes'
   ORDER BY (o.scope = 'SETUP') DESC, o.seq DESC LIMIT 1
$fn$;

-- agent_setup: K4 reports what lies in the folder TaxFinanceAI, K3 decides the next step: CREATE (make these folders and
-- report again), REGISTER (the root requests are recorded; register them as any other, then report again) or END. K4 decides
-- nothing. A name counts only when it is the company's legal name or short code; the Owner's choice of a folder replaces it.
CREATE FUNCTION public.tfai_agent_setup(p_agent uuid, b jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := (b ->> 'company_id')::uuid;
  r public.tfai_intake_request;
  v_ask jsonb;
  v_legal text;
  v_names text[];
  v_hits jsonb;
  c jsonb;
  v_state text;
  v_code text;
  v_choices jsonb := '[]'::jsonb;
  v_folders jsonb := '[]'::jsonb;
  v_create jsonb := '[]'::jsonb;
  v_made jsonb;
  v_role text;
  v_n int;
  v_fid text;
  v_name text;
  v_home text;
  d public.tfai_drive_root;
  q public.tfai_drive_root_request;
  v_wait boolean := false;
BEGIN
  PERFORM public.tfai_intake_bound(p_agent, v_cid);
  r := public.tfai_intake_open_request(v_cid, b ->> 'request_id');
  IF r.scope <> 'SETUP' THEN RAISE EXCEPTION 'E-INTAKE-REQUEST' USING ERRCODE = 'TFA01'; END IF;
  v_ask := coalesce(r.setup -> 'ask', '{}'::jsonb);
  v_made := coalesce(r.setup -> 'created', '[]'::jsonb);
  SELECT legal_name INTO v_legal FROM public.tfai_company WHERE id = v_cid;
  v_names := ARRAY(SELECT n FROM unnest(ARRAY[public.tfai_setup_name(v_legal),
    public.tfai_setup_name((public.tfai_settings_accepted(v_cid)).content -> 'profile' ->> 'F-012')]) n WHERE n <> '');

  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_hits FROM jsonb_array_elements(b -> 'found') x
   WHERE CASE WHEN v_ask ? 'folder_id' THEN x ->> 'folder_id' = v_ask ->> 'folder_id'
              ELSE public.tfai_setup_name(x ->> 'name') = ANY (v_names) END;
  -- folders a person may choose from: they hold an Inbox or a Processed folder that belongs to no other company
  SELECT coalesce(jsonb_agg(jsonb_build_object('folder_id', x ->> 'folder_id', 'name', public.tfai_clean_filename(replace(x ->> 'name', '/', '_'))) ORDER BY x ->> 'name'), '[]'::jsonb)
    INTO v_choices FROM (SELECT x FROM jsonb_array_elements(CASE WHEN jsonb_array_length(v_hits) > 1 THEN v_hits ELSE b -> 'found' END) x
     WHERE jsonb_array_length(x -> 'roles') > 0
       AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(x -> 'roles') y JOIN public.tfai_drive_root o
                         ON o.folder_id = y ->> 'folder_id' AND o.valid_to IS NULL AND o.company_id <> v_cid)
     LIMIT 50) s;

  IF (b ->> 'tops')::int <> 1 THEN
    v_state := CASE WHEN (b ->> 'tops')::int = 0 THEN 'NO_TOP_FOLDER' ELSE 'SEVERAL_TOP_FOLDERS' END;
    v_choices := '[]'::jsonb;
  ELSIF jsonb_array_length(v_hits) > 1 THEN
    v_state := 'CHOOSE';
  ELSIF jsonb_array_length(v_hits) = 0 AND v_ask ? 'folder_id' THEN
    v_state := 'FOLDER_GONE';
  ELSIF jsonb_array_length(v_hits) = 0 AND NOT coalesce((v_ask ->> 'new_folders')::boolean, false)
        AND (jsonb_array_length(v_choices) > 0 OR EXISTS (SELECT 1 FROM jsonb_array_elements(b -> 'found') x
               WHERE x ->> 'name' ~* '^\s*([0-9]+[^A-Za-z0-9]*)?(inbox|processed)\s*$')) THEN
    -- nothing carries the company's name, and there are folders that may be its own, or an Inbox common to several companies
    v_state := 'CHOOSE';
  END IF;

  IF v_state IS NULL THEN
    c := v_hits -> 0;
    v_home := public.tfai_clean_filename(replace(coalesce(c ->> 'name', v_legal), '/', '_'));
    FOREACH v_role IN ARRAY ARRAY['INBOX', 'PROCESSED'] LOOP
      SELECT * INTO d FROM public.tfai_drive_root x WHERE x.company_id = v_cid AND x.role = v_role AND x.valid_to IS NULL;
      SELECT count(*), min(y ->> 'folder_id'), min(y ->> 'name') INTO v_n, v_fid, v_name
        FROM jsonb_array_elements(coalesce(c -> 'roles', '[]'::jsonb)) y WHERE y ->> 'role' = v_role;
      IF d.id IS NOT NULL THEN  -- a registered folder stays; set-up never replaces it
        v_folders := v_folders || jsonb_build_object('role', v_role, 'how', CASE WHEN v_made ? v_role THEN 'CREATED'
          WHEN EXISTS (SELECT 1 FROM public.tfai_drive_root_request x WHERE x.root_id = d.id
                                                           AND x.requested_at >= r.requested_at) THEN 'FOUND' ELSE 'BEFORE' END,
          'path', CASE WHEN d.folder_id = v_fid THEN v_home || '/' || public.tfai_clean_filename(replace(v_name, '/', '_')) END);
      ELSIF v_n > 1 THEN
        v_state := 'SEVERAL';
        v_folders := v_folders || (SELECT jsonb_agg(jsonb_build_object('role', v_role, 'how', 'SEVERAL',
                       'path', v_home || '/' || public.tfai_clean_filename(replace(y ->> 'name', '/', '_'))) ORDER BY y ->> 'name')
                       FROM jsonb_array_elements(c -> 'roles') y WHERE y ->> 'role' = v_role);
      ELSIF v_n = 0 THEN
        v_create := v_create || jsonb_build_object('role', v_role, 'name', CASE v_role WHEN 'INBOX' THEN '20-Inbox' ELSE '30-Processed' END);
      ELSIF EXISTS (SELECT 1 FROM public.tfai_drive_root x WHERE x.folder_id = v_fid AND x.valid_to IS NULL AND x.company_id <> v_cid) THEN
        v_state := 'OTHER_COMPANY';
      ELSE
        SELECT * INTO q FROM public.tfai_drive_root_request x WHERE x.company_id = v_cid AND x.role = v_role AND x.folder_id = v_fid
           AND x.requested_at >= r.requested_at AND x.state IN ('PENDING', 'REFUSED') ORDER BY x.seq DESC LIMIT 1;
        IF q.state = 'REFUSED' THEN
          v_state := 'REFUSED';
          v_code := q.refusal_code;
        ELSE
          v_wait := true;
          v_folders := v_folders || jsonb_build_object('role', v_role, 'how', 'REGISTERING', 'folder_id', v_fid, 'new', q.id IS NULL,
                         'path', v_home || '/' || public.tfai_clean_filename(replace(v_name, '/', '_')));
        END IF;
      END IF;
    END LOOP;
  END IF;

  -- nothing is created or registered unless the whole step is clear
  IF v_state IS NULL AND jsonb_array_length(v_create) > 0 THEN
    v_made := v_made || (SELECT coalesce(jsonb_agg(e -> 'role'), '[]'::jsonb) FROM jsonb_array_elements(v_create) e WHERE NOT v_made ? (e ->> 'role'));
    UPDATE public.tfai_intake_request SET setup = jsonb_build_object('ask', v_ask, 'state', 'CREATING', 'created', v_made), last_progress_at = public.tfai_clock()
     WHERE id = r.id;
    RETURN jsonb_build_object('next', 'CREATE', 'home', jsonb_build_object('folder_id', c ->> 'folder_id', 'name', v_home), 'create', v_create,
      'years', coalesce((SELECT jsonb_agg(y.y ORDER BY y.y) FROM (SELECT DISTINCT extract(year FROM f.end_date)::int AS y FROM public.tfai_fiscal_period f
                           WHERE f.company_id = v_cid AND f.status <> 'WITHDRAWN' ORDER BY 1 DESC LIMIT 3) y), '[]'::jsonb),
      'kinds', jsonb_build_array('banking', 'investment', 'invoice-income', 'invoice-expense', 'Ledger-Report', 'Timesheet-payroll',
                                 'Corporation', 'CPA-report', 'CRA-report'));
  END IF;
  IF v_state IS NULL AND v_wait THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-root-request:' || v_cid, 0));
    FOR c IN SELECT e FROM jsonb_array_elements(v_folders) e WHERE e ->> 'how' = 'REGISTERING' AND (e ->> 'new')::boolean LOOP
      UPDATE public.tfai_drive_root_request SET state = 'SUPERSEDED', decided_at = public.tfai_clock()
       WHERE company_id = v_cid AND role = c ->> 'role' AND state = 'PENDING';
      INSERT INTO public.tfai_drive_root_request (id, company_id, role, folder_id, state, requested_by_id, requested_at)
      VALUES (gen_random_uuid(), v_cid, c ->> 'role', c ->> 'folder_id', 'PENDING', r.requested_by_id, public.tfai_clock());
    END LOOP;
    v_state := 'REGISTERING';
  END IF;
  v_state := coalesce(v_state, 'READY');
  SELECT coalesce(jsonb_agg(e - 'folder_id' - 'new' ORDER BY n), '[]'::jsonb) INTO v_folders FROM jsonb_array_elements(v_folders) WITH ORDINALITY z(e, n);
  UPDATE public.tfai_intake_request SET last_progress_at = public.tfai_clock(),
         setup = jsonb_strip_nulls(jsonb_build_object('ask', v_ask, 'state', v_state, 'code', v_code, 'created', v_made, 'folders', v_folders,
                   'choices', CASE WHEN v_state = 'CHOOSE' THEN v_choices END))
   WHERE id = r.id;
  RETURN jsonb_build_object('next', CASE v_state WHEN 'REGISTERING' THEN 'REGISTER' ELSE 'END' END, 'state', v_state);
END
$fn$;

-- One press: the installation's agent is bound, the set-up is asked for and the agent is woken (OD-080). folder_id: the
-- Owner's choice among the folders shown; new_folders: none of them, make new ones.
CREATE FUNCTION public.tfai_company_setup_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_fid text := nullif(btrim(coalesce(p ->> 'folder_id', '')), '');
  v_new text := coalesce(p ->> 'new_folders', 'false');
  r public.tfai_intake_request;
  v_id uuid := gen_random_uuid();
  v_ask jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_fid IS NOT NULL AND v_fid !~ '^[A-Za-z0-9_-]{1,200}$' THEN RAISE EXCEPTION 'E-INPUT-FOLDER' USING ERRCODE = 'TFA01'; END IF;
  IF v_new NOT IN ('true', 'false') OR (v_new = 'true' AND v_fid IS NOT NULL) THEN
    RAISE EXCEPTION 'E-INPUT-FOLDER' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-intake-request:' || p_company, 0));
  IF NOT EXISTS (SELECT 1 FROM public.tfai_agent_binding WHERE company_id = p_company AND status = 'ACTIVE') THEN
    PERFORM public.tfai_agent_bind_do(p_company, p_user, NULL);
  END IF;
  IF (SELECT count(DISTINCT role) FROM public.tfai_drive_root WHERE company_id = p_company AND valid_to IS NULL
         AND role IN ('INBOX', 'PROCESSED')) = 2 THEN
    RETURN jsonb_build_object('state', 'READY', 'coalesced', false);
  END IF;
  v_ask := jsonb_strip_nulls(jsonb_build_object('folder_id', v_fid, 'new_folders', CASE WHEN v_new = 'true' THEN true END));
  SELECT * INTO r FROM public.tfai_intake_request WHERE company_id = p_company AND scope = 'SETUP' AND closed_at IS NULL FOR UPDATE;
  IF FOUND THEN
    IF v_ask <> '{}'::jsonb THEN
      UPDATE public.tfai_intake_request SET setup = coalesce(setup, '{}'::jsonb) || jsonb_build_object('ask', v_ask) WHERE id = r.id;
    END IF;
    RETURN jsonb_build_object('request_id', r.id, 'state', r.state, 'coalesced', true);
  END IF;
  INSERT INTO public.tfai_intake_request (id, company_id, scope, scope_hash, entry_point, state, requested_by_id, requested_at, setup)
  VALUES (v_id, p_company, 'SETUP', encode(sha256(convert_to('SETUP', 'UTF8')), 'hex'), 'AI_CHAT', 'REQUESTED', p_user, public.tfai_clock(),
          jsonb_build_object('ask', v_ask));
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'COMPANY_SETUP_REQUESTED', 'intake_request:' || v_id, v_ask);
  RETURN jsonb_build_object('request_id', v_id, 'state', 'REQUESTED', 'coalesced', false);
END
$fn$;

CREATE FUNCTION public.tfai_tool_company_setup_request(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('MANAGE_SETTINGS');
  RETURN public.tfai_company_setup_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_intake_args_ok(text, text)',
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome', 'code', 'reason', 'members', 'skipped',
      'macro_present'] END;$a$,
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome', 'code', 'reason', 'members', 'skipped',
      'macro_present']
    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found'] END;$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome']
$a$,
$a$    WHEN 'agent_container_close' THEN ARRAY['company_id', 'source_id', 'outcome']
    WHEN 'agent_setup' THEN ARRAY['company_id', 'request_id', 'tops', 'found']
$a$],
    ['public.tfai_intake_args_ok(text, text)',
$a$  ELSIF p_method = 'agent_parse_source' THEN$a$,
$a$  ELSIF p_method = 'agent_setup' THEN
    RETURN public.tfai_intake_int(b -> 'tops', 0, 1000) AND public.tfai_setup_found_ok(b -> 'found');
  ELSIF p_method = 'agent_parse_source' THEN$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$'agent_parse_source', 'agent_derived_register', 'agent_container_close')$a$,
$a$'agent_parse_source', 'agent_derived_register', 'agent_container_close', 'agent_setup')$a$],
    ['public.tfai_agent_call(text, jsonb, jsonb, text)',
$a$      WHEN 'agent_container_close' THEN public.tfai_agent_container_close(v_agent, b) END;$a$,
$a$      WHEN 'agent_container_close' THEN public.tfai_agent_container_close(v_agent, b)
      WHEN 'agent_setup' THEN public.tfai_agent_setup(v_agent, b) END;$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$FROM public.tfai_intake_request r WHERE r.company_id = p_company
$a$,
$a$FROM public.tfai_intake_request r WHERE r.company_id = p_company AND r.scope <> 'SETUP'
$a$],
    ['public.tfai_intake_status_json(uuid)',
$a$    'wake_due', EXISTS (SELECT 1 FROM o WHERE o.closed_at IS NULL AND o.wake_attempts < 3
                          AND coalesce(greatest(o.last_wake_at, o.last_progress_at), '-infinity')
                              <= public.tfai_clock() - interval '5 minutes')));$a$,
$a$    'setup', (SELECT jsonb_build_object('request_id', s.id, 'state', s.state, 'requested_at', s.requested_at,
                       'closed_at', s.closed_at, 'last_error', s.last_error,
                       'process_now', s.closed_at IS NULL AND s.wake_attempts >= 3, 'result', s.setup - 'ask')
                FROM public.tfai_intake_request s WHERE s.company_id = p_company AND s.scope = 'SETUP'
               ORDER BY s.seq DESC LIMIT 1),
    -- the open request that is due a wake-up, the set-up of the company first
    'wake_request_id', public.tfai_intake_wake_due(p_company),
    'wake_due', public.tfai_intake_wake_due(p_company) IS NOT NULL));$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'agent_bind',$a$,
$a$'agent_bind', 'company_setup_request',$a$]];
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

REVOKE ALL ON FUNCTION public.tfai_setup_found_ok(jsonb), public.tfai_setup_name(text), public.tfai_intake_wake_due(uuid),
  public.tfai_agent_setup(uuid, jsonb), public.tfai_company_setup_do(uuid, bigint, jsonb), public.tfai_tool_company_setup_request(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_company_setup_do(uuid, bigint, jsonb), public.tfai_tool_company_setup_request(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('company_setup_request', 'tfai_tool_company_setup_request', 'DENY_COMPANY_SETUP', NULL, NULL, false, 'MANAGE_SETTINGS', false,
   false, '{folder_id,new_folders}',
   'Set up the selected company in one step, after the user said yes: connect the automation agent, find the company''s Inbox and '
   || 'Processed folders in the Google Drive folder TaxFinanceAI, make the missing ones and register both. Call it without '
   || 'arguments; intake_status shows the result under setup. When its state is CHOOSE, ask the user, then call again with the '
   || 'folder_id chosen, or with new_folders true. No document is registered by this step.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 47;
UPDATE public.tfai_instance SET schema_head = 47;
