-- The Inbox: the CPA accepts, rejects or sends back every file, and only an accepted file is copied to the Processed folder and read. The files of the
-- client are never changed. A file that changes after a decision waits for a new one. This file: the gate, the two lists, the to-dos.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. the to-dos of the client and their reminders
-- one reminder waits per company; ten minutes, so that a row of new to-dos makes one message
CREATE FUNCTION public.tfai_client_mail_queue(p_company uuid) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  INSERT INTO public.tfai_client_mail (company_id, not_before, created_at)
  SELECT p_company, public.tfai_clock() + interval '10 minutes', public.tfai_clock() FROM public.tfai_client c
   WHERE c.company_id = p_company AND c.state = 'ACTIVE' AND c.gmail IS NOT NULL
  ON CONFLICT (company_id) WHERE state = 'QUEUED' DO NOTHING
$fn$;

CREATE FUNCTION public.tfai_client_todo_put(p_company uuid, p_user bigint, p_kind text, p_ref text, p_title text, p_detail text) RETURNS bigint
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id bigint;
BEGIN
  INSERT INTO public.tfai_client_todo AS t (company_id, kind, ref, title, detail, created_at, created_by_id, asked_at)
  VALUES (p_company, p_kind, p_ref, left(p_title, 300), left(coalesce(p_detail, ''), 1000), public.tfai_clock(), p_user, public.tfai_clock())
  ON CONFLICT (company_id, kind, ref) WHERE state <> 'CLOSED' AND ref <> ''
  DO UPDATE SET title = excluded.title, detail = excluded.detail, state = 'OPEN', answer = NULL, later_on = NULL, asked_at = excluded.asked_at RETURNING t.id INTO v_id;
  PERFORM public.tfai_audit(p_company, p_user, 'CLIENT_TODO_ADDED', 'client_todo:' || v_id, jsonb_build_object('title', left(p_title, 120)));
  PERFORM public.tfai_client_mail_queue(p_company);
  RETURN v_id;
END
$fn$;

-- what the to-do was about is settled (the file or the invoice was accepted after all)
CREATE FUNCTION public.tfai_client_todo_settle(p_company uuid, p_user bigint, p_kind text, p_ref text) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  UPDATE public.tfai_client_todo SET state = 'CLOSED', later_on = NULL, closed_at = public.tfai_clock(), closed_by_id = p_user
   WHERE company_id = p_company AND kind = p_kind AND ref = p_ref AND state <> 'CLOSED'
$fn$;

-- once a day: a postponed to-do is open again on its day, with a reminder
CREATE FUNCTION public.tfai_client_todo_due() RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE t public.tfai_client_todo;
BEGIN
  FOR t IN SELECT * FROM public.tfai_client_todo x WHERE x.state = 'POSTPONED' AND x.later_on <= public.tfai_today() AND public.tfai_company_write_block(x.company_id) IS NULL ORDER BY x.id FOR UPDATE LOOP
    UPDATE public.tfai_client_todo SET state = 'OPEN', answer = NULL, later_on = NULL, asked_at = public.tfai_clock() WHERE id = t.id;
    PERFORM public.tfai_client_mail_queue(t.company_id);
  END LOOP;
END
$fn$;

CREATE FUNCTION public.tfai_client_todo_json(t public.tfai_client_todo) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('todo_id', t.id, 'kind', t.kind, 'title', t.title, 'detail', nullif(t.detail, ''), 'state', t.state, 'answer', t.answer, 'note', t.note, 'later_on', t.later_on,
    'answered_at', t.answered_at, 'back_note', t.back_note, 'created_at', t.created_at, 'closed_at', t.closed_at, 'file_id', CASE WHEN t.kind = 'INBOX' THEN t.ref END,
    'copy_file_id', CASE WHEN t.kind = 'INVOICE' THEN (SELECT s.copy_file_id FROM public.tfai_source_record s WHERE s.company_id = t.company_id AND s.id::text = t.ref) END))
$fn$;

CREATE FUNCTION public.tfai_todo_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN jsonb_build_object(
    'open', (SELECT coalesce(jsonb_agg(public.tfai_client_todo_json(t) ORDER BY array_position('{OPEN,POSTPONED,ANSWERED}', t.state), t.id), '[]'::jsonb) FROM public.tfai_client_todo t WHERE t.company_id = p_company AND t.state <> 'CLOSED'),
    'closed', (SELECT coalesce(jsonb_agg(public.tfai_client_todo_json(t) ORDER BY t.closed_at DESC, t.id DESC), '[]'::jsonb)
                 FROM (SELECT * FROM public.tfai_client_todo q WHERE q.company_id = p_company AND q.state = 'CLOSED' ORDER BY q.closed_at DESC, q.id DESC LIMIT 100) t),
    'client', EXISTS (SELECT 1 FROM public.tfai_client c WHERE c.company_id = p_company AND c.gmail IS NOT NULL AND c.state = 'ACTIVE'),
    'inbox', (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING'),
    'areas', (SELECT count(*) FROM public.tfai_office_area a WHERE a.company_id = p_company AND a.state = 'WAITING'),
    'mail', (SELECT jsonb_strip_nulls(jsonb_build_object('state', m.state, 'at', coalesce(m.sent_at, m.not_before), 'code', m.code)) FROM public.tfai_client_mail m WHERE m.company_id = p_company ORDER BY m.id DESC LIMIT 1));
END
$fn$;

CREATE FUNCTION public.tfai_client_todo_get(p_company uuid, p jsonb) RETURNS public.tfai_client_todo
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE t public.tfai_client_todo;
BEGIN
  IF coalesce(p ->> 'todo_id', '') ~ '^[1-9][0-9]{0,14}$' THEN
    SELECT * INTO t FROM public.tfai_client_todo x WHERE x.company_id = p_company AND x.id = (p ->> 'todo_id')::bigint FOR UPDATE;
  END IF;
  IF t.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "todo_id"}'); END IF;
  IF t.state = 'CLOSED' THEN PERFORM public.tfai_refuse('E-TODO-CLOSED', '{"field": "todo_id"}'); END IF;
  RETURN t;
END
$fn$;

CREATE FUNCTION public.tfai_todo_answer_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_client_todo;
  v_note text;
  v_on date;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_client_todo_get(p_company, p);
  IF coalesce(p ->> 'answer', '') NOT IN ('DONE', 'DECLINED', 'LATER') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "answer", "allowed": ["DONE", "DECLINED", "LATER"]}'); END IF;
  v_note := public.tfai_note_text(p, 'note', 1000, true);
  IF p ->> 'answer' = 'DECLINED' AND v_note IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "note"}'); END IF;
  IF p ->> 'answer' = 'LATER' THEN  -- it stays with the client and comes back on this day
    v_on := public.tfai_intake_run_date(p, 'later_on');
    IF v_on IS NULL OR v_on <= public.tfai_today() OR v_on > public.tfai_today() + 366 THEN PERFORM public.tfai_refuse('E-TODO-DATE', '{"field": "later_on"}'); END IF;
  END IF;
  UPDATE public.tfai_client_todo SET state = CASE WHEN v_on IS NULL THEN 'ANSWERED' ELSE 'POSTPONED' END, answer = p ->> 'answer', note = v_note, later_on = v_on, answered_at = public.tfai_clock(), answered_by_id = p_user, back_note = NULL
   WHERE id = t.id RETURNING * INTO t;
  PERFORM public.tfai_audit(p_company, p_user, 'CLIENT_TODO_ANSWERED', 'client_todo:' || t.id, jsonb_strip_nulls(jsonb_build_object('title', left(t.title, 120), 'answer', t.answer, 'later_on', t.later_on, 'reason', left(v_note, 300))));
  RETURN public.tfai_client_todo_json(t);
END
$fn$;

CREATE FUNCTION public.tfai_todo_add_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_id := public.tfai_client_todo_put(p_company, p_user, 'MANUAL', '', public.tfai_note_text(p, 'title', 300), public.tfai_note_text(p, 'detail', 1000, true));
  RETURN (SELECT public.tfai_client_todo_json(t) FROM public.tfai_client_todo t WHERE t.id = v_id);
END
$fn$;

-- only this step closes a to-do; the other way it goes back to the client with a word of the CPA
CREATE FUNCTION public.tfai_todo_close_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_client_todo;
  v_back boolean := p ->> 'decision' = 'BACK';
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_client_todo_get(p_company, p);
  IF coalesce(p ->> 'decision', '') NOT IN ('CLOSE', 'BACK') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "decision", "allowed": ["CLOSE", "BACK"]}'); END IF;
  v_note := public.tfai_note_text(p, 'note', 400, NOT v_back);
  IF v_back THEN
    UPDATE public.tfai_client_todo SET state = 'OPEN', answer = NULL, later_on = NULL, back_note = v_note, asked_at = public.tfai_clock() WHERE id = t.id RETURNING * INTO t;
    PERFORM public.tfai_client_mail_queue(p_company);
  ELSE
    UPDATE public.tfai_client_todo SET state = 'CLOSED', later_on = NULL, closed_at = public.tfai_clock(), closed_by_id = p_user, back_note = v_note WHERE id = t.id RETURNING * INTO t;
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, CASE WHEN v_back THEN 'CLIENT_TODO_SENT_BACK' ELSE 'CLIENT_TODO_CLOSED' END, 'client_todo:' || t.id, jsonb_build_object('title', left(t.title, 120)));
  RETURN public.tfai_client_todo_json(t);
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_todo(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT jsonb_build_object('todo', (SELECT to_jsonb(t) FROM public.tfai_client_todo t WHERE t.company_id = p_company AND t.id::text = p ->> 'todo_id')) $fn$;

-- ---------------------------------------------------------------------------- 2. the files of the Inbox
-- the agent saw this file (without a name: a step of its work on a listed one); true when this revision may be copied and read
CREATE FUNCTION public.tfai_inbox_see(p_company uuid, p_file text, p_revision text, p_name text, p_folder text, p_done boolean) RETURNS boolean
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f public.tfai_inbox_file;
  v_now timestamptz := public.tfai_clock();
BEGIN
  SELECT * INTO f FROM public.tfai_inbox_file WHERE company_id = p_company AND file_id = p_file FOR UPDATE;
  IF f.file_id IS NULL THEN
    INSERT INTO public.tfai_inbox_file (company_id, file_id, revision, name, folder, state, first_seen, last_seen)
    VALUES (p_company, p_file, p_revision, coalesce(p_name, ''), coalesce(p_folder, ''), CASE WHEN p_done THEN 'ACCEPTED' ELSE 'WAITING' END, v_now, v_now);
    RETURN p_done;
  END IF;
  IF f.revision <> p_revision AND f.state <> 'WAITING' AND NOT p_done THEN
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (p_company, NULL, 'SYSTEM', 'INBOX_FILE_CHANGED', left('inbox_file:' || p_file, 200), jsonb_build_object('name', left(coalesce(p_name, f.name), 120)));
  END IF;
  UPDATE public.tfai_inbox_file SET revision = p_revision, name = coalesce(p_name, name), folder = CASE WHEN p_name IS NULL THEN folder ELSE coalesce(p_folder, '') END, last_seen = v_now, gone_at = NULL,
         state = CASE WHEN p_done THEN 'ACCEPTED' WHEN f.revision <> p_revision THEN 'WAITING' ELSE f.state END,
         changed = NOT p_done AND (f.changed OR (f.revision <> p_revision AND f.state <> 'WAITING'))
   WHERE company_id = p_company AND file_id = p_file RETURNING * INTO f;
  RETURN f.state = 'ACCEPTED';
END
$fn$;

CREATE FUNCTION public.tfai_inbox_receipt(p_company uuid, p_file text, p_revision text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_intake_receipt r WHERE r.company_id = p_company AND r.inbox_file_id = p_file AND (p_revision IS NULL OR r.inbox_revision = p_revision)
                    AND r.outcome IN ('REGISTERED', 'DUPLICATE'))
$fn$;

-- the second lock: whatever the agent sends, nothing of a file is recorded that was not accepted as it is now
CREATE FUNCTION public.tfai_inbox_require(p_company uuid, p_file text, p_revision text) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = p_file AND f.revision = p_revision AND f.state = 'ACCEPTED')
     AND NOT public.tfai_inbox_receipt(p_company, p_file, p_revision) THEN
    RAISE EXCEPTION 'E-INTAKE-NOT-ACCEPTED' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

-- the folders of the Inbox after a complete reading, the empty ones too
CREATE FUNCTION public.tfai_inbox_folders(p_company uuid, p_paths jsonb) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_now timestamptz := public.tfai_clock();
BEGIN
  INSERT INTO public.tfai_inbox_folder AS f (company_id, path, last_seen)
  SELECT DISTINCT p_company, public.tfai_intake_folder(x), v_now FROM jsonb_array_elements_text(p_paths) x WHERE coalesce(public.tfai_intake_folder(x), '') <> ''
  ON CONFLICT (company_id, path) DO UPDATE SET last_seen = v_now, gone_at = NULL;
  UPDATE public.tfai_inbox_folder SET gone_at = v_now WHERE company_id = p_company AND gone_at IS NULL AND last_seen < v_now;
END
$fn$;

-- after a complete reading of the whole Inbox: what was not seen is not there any more
CREATE FUNCTION public.tfai_inbox_end(p_request uuid) RETURNS void
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  UPDATE public.tfai_inbox_file f SET gone_at = public.tfai_clock() FROM public.tfai_intake_request r
   WHERE r.id = p_request AND r.scope = 'INBOX' AND f.company_id = r.company_id AND f.gone_at IS NULL AND f.last_seen < r.requested_at
     AND NOT EXISTS (SELECT 1 FROM public.tfai_intake_item i WHERE i.request_id = r.id AND (i.file_id = f.file_id OR (i.revision = 'folder' AND i.state = 'FAILED')))
$fn$;

-- one button does it all: what was copied and has nothing on record yet goes to the AI of the CPA as one task, so that it gets into the
-- database without another order. A file that the system reads itself, or that an open task names already, is not in it.
CREATE FUNCTION public.tfai_inbox_order_reading(p_company uuid) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k public.tfai_skill_version;
  t public.tfai_work_task;
  v_ids uuid[];
  v_user bigint := public.tfai_intake_owner(p_company);
BEGIN
  SELECT * INTO k FROM public.tfai_skill_version x WHERE x.company_id = p_company AND x.skill_key = 'DOCUMENT_INTAKE_V1' AND x.status = 'ACTIVE' AND public.tfai_skill_is_host(x.spec);
  IF k.id IS NULL OR v_user IS NULL THEN RETURN; END IF;
  SELECT array_agg(q.id) INTO v_ids FROM (SELECT s.id FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.copy_file_id IS NOT NULL AND public.tfai_work_source_ok(p_company, s.id, s.blob_sha256)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_statement x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_ledger_snapshot x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_reference_document x WHERE x.company_id = p_company AND x.source_id = s.id)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation x WHERE x.company_id = p_company AND s.id IN (x.parent_source_id, x.container_source_id))
     AND NOT EXISTS (SELECT 1 FROM public.tfai_work_task x WHERE x.company_id = p_company AND x.state NOT IN ('DONE', 'CANCELLED', 'TIMED_OUT') AND x.pins::text LIKE '%' || s.id || '%')
   ORDER BY s.uploaded_at, s.id LIMIT 200) q;
  IF v_ids IS NULL THEN RETURN; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-work-task:' || p_company, 0));
  INSERT INTO public.tfai_work_task (company_id, task_no, purpose, skill_version_id, state, minutes, pins, checkpoint_no, calls_max, retries_max, created_by_id, created_at)
  VALUES (p_company, coalesce((SELECT max(x.task_no) FROM public.tfai_work_task x WHERE x.company_id = p_company), 0) + 1, 'Read the new files of the Processed folder into the database.', k.id, 'OPEN',
          (k.spec #>> '{budget,minutes}')::int, public.tfai_work_pins(p_company, v_ids), 1, (k.spec #>> '{budget,calls}')::int, (k.spec #>> '{budget,retries}')::int, v_user, public.tfai_clock()) RETURNING * INTO t;
  PERFORM public.tfai_work_mark(t, v_user, 'CREATED', '{}'::jsonb);
  PERFORM public.tfai_audit(p_company, v_user, 'WORK_TASK_CREATED', 'task:' || t.id, jsonb_build_object('task_no', t.task_no, 'skill', k.skill_key, 'version_no', k.version_no, 'sources', cardinality(v_ids)));
END
$fn$;

-- the standard name of a copy: code of the company, year, folder, own name; a company without a code keeps the name of the file
CREATE FUNCTION public.tfai_inbox_copy_name(p_company uuid, p_name text, p_folder text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT left(concat_ws('_', c.code, public.tfai_folder_hint(p_folder) ->> 'year',
           (SELECT nullif(btrim(regexp_replace(x.part, '[\s_:*?"<>|\\]+', '-', 'g'), '-'), '') FROM unnest(string_to_array(p_folder, '/')) WITH ORDINALITY x (part, n)
             WHERE btrim(x.part) !~ '^((19|20)[0-9]{2})?$' ORDER BY x.n LIMIT 1)), 80) || '_' || right(p_name, 170)
    FROM (SELECT public.tfai_company_code(p_company) AS code) c WHERE c.code IS NOT NULL AND NOT starts_with(p_name, c.code || '_')
$fn$;

CREATE FUNCTION public.tfai_inbox_json(f public.tfai_inbox_file) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('file_id', f.file_id, 'revision', f.revision, 'name', f.name, 'folder', f.folder, 'year', public.tfai_folder_hint(f.folder) -> 'year',
    'kind', public.tfai_folder_hint(f.folder) -> 'kind', 'state', f.state, 'reason', f.reason, 'changed', nullif(f.changed, false), 'recheck_at', f.recheck_at, 'recheck_note', f.recheck_note,
    'decided_at', f.decided_at, 'last_seen', f.last_seen, 'gone', CASE WHEN f.gone_at IS NOT NULL THEN true END,
    'processed', nullif(public.tfai_inbox_receipt(f.company_id, f.file_id, f.revision), false),
    'processed_before', CASE WHEN f.changed AND public.tfai_inbox_receipt(f.company_id, f.file_id, NULL) THEN true END,
    'copy_name', public.tfai_inbox_copy_name(f.company_id, f.name, f.folder),
    'mail', (SELECT jsonb_build_object('sender', m.sender, 'subject', m.subject, 'at', m.received_at) FROM public.tfai_mail_message m WHERE m.company_id = f.company_id AND m.file_ids @> ARRAY[f.file_id] LIMIT 1)))
$fn$;

CREATE FUNCTION public.tfai_inbox_pick(p_company uuid, p jsonb) RETURNS SETOF public.tfai_inbox_file
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT f.* FROM public.tfai_inbox_file f WHERE f.company_id = p_company
     AND (nullif(p ->> 'year', '') IS NULL OR coalesce(public.tfai_folder_hint(f.folder) ->> 'year', 'none') = p ->> 'year')
     AND (nullif(p ->> 'kind', '') IS NULL OR starts_with(public.tfai_folder_hint(f.folder) ->> 'kind', p ->> 'kind'))  -- INVOICE: both kinds of invoices
     AND (nullif(p ->> 'folder', '') IS NULL OR f.folder = p ->> 'folder' OR f.folder LIKE replace(replace(replace(p ->> 'folder', '\', '\\'), '%', '\%'), '_', '\_') || '/%')
$fn$;

CREATE FUNCTION public.tfai_inbox_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  RETURN jsonb_build_object(
    'files', (SELECT coalesce(jsonb_agg(public.tfai_inbox_json(f) ORDER BY f.folder, f.name, f.file_id), '[]'::jsonb) FROM (SELECT * FROM public.tfai_inbox_pick(p_company, p) q
                WHERE q.gone_at IS NULL AND (nullif(p ->> 'state', '') IS NULL OR q.state = p ->> 'state') ORDER BY q.folder, q.name, q.file_id LIMIT 1000) f),
    'total', (SELECT count(*) FROM public.tfai_inbox_pick(p_company, p) q WHERE q.gone_at IS NULL AND (nullif(p ->> 'state', '') IS NULL OR q.state = p ->> 'state')),
    'gone', (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NOT NULL),
    'counts', (SELECT jsonb_build_object('WAITING', count(*) FILTER (WHERE f.state = 'WAITING'), 'REJECTED', count(*) FILTER (WHERE f.state = 'REJECTED'), 'CORRECTION', count(*) FILTER (WHERE f.state = 'CORRECTION'), 'ACCEPTED', count(*) FILTER (WHERE f.state = 'ACCEPTED'),
                 'TO_COPY', count(*) FILTER (WHERE f.state = 'ACCEPTED' AND NOT public.tfai_inbox_receipt(p_company, f.file_id, f.revision))) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL),
    'years', (SELECT coalesce(jsonb_agg(DISTINCT y ORDER BY y DESC), '[]'::jsonb) FROM (SELECT (public.tfai_folder_hint(f.folder) ->> 'year')::int AS y FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL
                UNION ALL SELECT (public.tfai_folder_hint(d.path) ->> 'year')::int FROM public.tfai_inbox_folder d WHERE d.company_id = p_company AND d.gone_at IS NULL) q WHERE y IS NOT NULL),
    'folders', (SELECT coalesce(jsonb_agg(d.path ORDER BY d.path), '[]'::jsonb) FROM public.tfai_inbox_folder d WHERE d.company_id = p_company AND d.gone_at IS NULL
                   AND (nullif(p ->> 'year', '') IS NULL OR coalesce(public.tfai_folder_hint(d.path) ->> 'year', 'none') = p ->> 'year')),
    'mail', public.tfai_mail_json(p_company),
    'folder_id', (SELECT d.folder_id FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'INBOX' AND d.valid_to IS NULL));
END
$fn$;

-- what of the Inbox is in the Processed folder: every report is made from these
CREATE FUNCTION public.tfai_processed_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.folder, q.name, q.source_id), '[]'::jsonb) INTO v FROM (
    SELECT s.id AS source_id, s.original_filename AS name, s.copy_file_id, s.inbox_file_id, s.integrity_state AS state, s.verified_at AS at, x.folder, public.tfai_folder_hint(x.folder) -> 'year' AS year,
           (SELECT f.state <> 'ACCEPTED' FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = s.inbox_file_id) AS original_changed,
           (SELECT f.reason FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = s.inbox_file_id AND f.state = 'ACCEPTED') AS note,
           (SELECT f.decided_at FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = s.inbox_file_id AND f.state = 'ACCEPTED') AS accepted_at
      FROM public.tfai_source_record s CROSS JOIN LATERAL (SELECT coalesce((SELECT f.folder FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.file_id = s.inbox_file_id),
             (SELECT i.folder FROM public.tfai_intake_item i WHERE i.company_id = p_company AND i.file_id = s.inbox_file_id ORDER BY i.updated_at DESC LIMIT 1), '') AS folder) x
     WHERE s.company_id = p_company AND s.copy_file_id IS NOT NULL AND s.integrity_state <> 'REJECTED' LIMIT 5000) q;
  RETURN jsonb_build_object('files', (SELECT coalesce(jsonb_agg(f ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v) WITH ORDINALITY z (f, n)
        WHERE (nullif(p ->> 'year', '') IS NULL OR coalesce(f ->> 'year', 'none') = p ->> 'year')
          AND (nullif(p ->> 'folder', '') IS NULL OR f ->> 'folder' = p ->> 'folder' OR starts_with(f ->> 'folder', (p ->> 'folder') || '/'))),
    'years', (SELECT coalesce(jsonb_agg(DISTINCT (f ->> 'year')::int ORDER BY (f ->> 'year')::int DESC), '[]'::jsonb) FROM jsonb_array_elements(v) f WHERE f ->> 'year' IS NOT NULL),
    -- what the system wrote there itself: the pay slips of accepted timesheets and the confirmed office areas
    'made', (SELECT coalesce(jsonb_agg(jsonb_build_object('name', o.name, 'copy_file_id', o.files -> 0 ->> 'file_id', 'folder', substr(o.folder, 14), 'year', o.fiscal_year, 'at', o.closed_at) ORDER BY o.folder, o.name), '[]'::jsonb)
               FROM public.tfai_output o WHERE o.company_id = p_company AND o.state = 'WRITTEN' AND o.folder LIKE '30-Processed/%' AND (nullif(p ->> 'year', '') IS NULL OR o.fiscal_year::text = p ->> 'year')
                AND (nullif(p ->> 'folder', '') IS NULL OR starts_with(substr(o.folder, 14) || '/', (p ->> 'folder') || '/'))),
    'to_copy', (SELECT count(*) FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'ACCEPTED' AND NOT public.tfai_inbox_receipt(p_company, f.file_id, f.revision)),
    'folder_id', (SELECT d.folder_id FROM public.tfai_drive_root d WHERE d.company_id = p_company AND d.role = 'PROCESSED' AND d.valid_to IS NULL),
    'share', public.tfai_client_json(p_company) -> 'share');
END
$fn$;

-- accept, reject or send back for a correction: named files at the revision that was looked at, or every waiting file of a year or folder
CREATE FUNCTION public.tfai_inbox_decide_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f public.tfai_inbox_file;
  v_what text := coalesce(p ->> 'decision', '');
  v_no boolean := v_what <> 'ACCEPT';
  v_reason text;
  v_all boolean := coalesce(p ->> 'all' = 'true', false);
  v_n int := 0;
  v_names text[] := '{}';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_what NOT IN ('ACCEPT', 'REJECT', 'CORRECT') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "decision", "allowed": ["ACCEPT", "REJECT", "CORRECT"]}'); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, NOT v_no);
  IF v_all AND v_no THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "all"}'); END IF;  -- a refusal names its files
  IF NOT v_all AND (jsonb_typeof(p -> 'files') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'files') NOT BETWEEN 1 AND 1000) THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "files"}'); END IF;
  FOR f IN SELECT x.* FROM public.tfai_inbox_file x WHERE x.company_id = p_company AND x.gone_at IS NULL AND CASE WHEN v_all THEN x.state = 'WAITING' AND x.file_id IN (SELECT q.file_id FROM public.tfai_inbox_pick(p_company, p) q)
        AND (jsonb_typeof(p -> 'files') IS DISTINCT FROM 'array' OR p -> 'files' @> jsonb_build_array(jsonb_build_object('file_id', x.file_id, 'revision', x.revision)))  -- those that the page showed
      ELSE x.file_id IN (SELECT e ->> 'file_id' FROM jsonb_array_elements(p -> 'files') e) END ORDER BY x.file_id FOR UPDATE LOOP
    IF NOT v_all AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'files') e WHERE e ->> 'file_id' = f.file_id AND e ->> 'revision' = f.revision) THEN
      PERFORM public.tfai_refuse('E-INBOX-CHANGED', jsonb_build_object('field', 'files', 'name', f.name));  -- not the file that was looked at
    END IF;
    IF public.tfai_inbox_receipt(p_company, f.file_id, f.revision) THEN
      CONTINUE WHEN v_all;
      PERFORM public.tfai_refuse('E-INBOX-PROCESSED', jsonb_build_object('field', 'files', 'name', f.name));
    END IF;
    IF NOT v_no AND public.tfai_inbox_receipt(p_company, f.file_id, NULL) THEN  -- an earlier state of this file is a source already: the new one comes as a new file
      CONTINUE WHEN v_all;
      PERFORM public.tfai_refuse('E-INBOX-FILE-CHANGED', jsonb_build_object('field', 'files', 'name', f.name));
    END IF;
    v_n := v_n + 1;
    v_names := v_names || left(f.name, 80);
    UPDATE public.tfai_inbox_file SET state = CASE v_what WHEN 'REJECT' THEN 'REJECTED' WHEN 'CORRECT' THEN 'CORRECTION' ELSE 'ACCEPTED' END, reason = v_reason, changed = false, recheck_at = NULL, recheck_note = NULL,
           decided_at = public.tfai_clock(), decided_by_id = p_user WHERE company_id = p_company AND file_id = f.file_id;
    IF v_no THEN PERFORM public.tfai_client_todo_put(p_company, p_user, 'INBOX', f.file_id, CASE v_what WHEN 'REJECT' THEN 'File rejected: ' ELSE 'Correct the file in the Inbox: ' END || f.name, v_reason);
    ELSE PERFORM public.tfai_client_todo_settle(p_company, p_user, 'INBOX', f.file_id); END IF;
  END LOOP;
  IF v_n = 0 THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "files"}'); END IF;
  PERFORM public.tfai_audit(p_company, p_user, CASE v_what WHEN 'REJECT' THEN 'INBOX_REJECTED' WHEN 'CORRECT' THEN 'INBOX_SENT_BACK' ELSE 'INBOX_ACCEPTED' END, 'inbox:' || v_n,
    jsonb_strip_nulls(jsonb_build_object('files', v_n, 'names', array_to_string(v_names[1:5], ', ') || CASE WHEN v_n > 5 THEN ' ...' ELSE '' END, 'reason', v_reason)));
  RETURN jsonb_build_object('decision', v_what, 'files', v_n);
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_inbox(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('files', (SELECT encode(sha256(convert_to(coalesce(string_agg(f.file_id || ' ' || f.revision || ' ' || f.state, E'\n' ORDER BY f.file_id), ''), 'UTF8')), 'hex')
    FROM public.tfai_inbox_pick(p_company, p) f WHERE f.gone_at IS NULL AND (p ->> 'all' = 'true' OR f.file_id IN (SELECT e ->> 'file_id' FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p -> 'files') = 'array' THEN p -> 'files' ELSE '[]' END) e))))
$fn$;

-- the client put a better file: look again. The agent reads the list of the Inbox; the decision stays with the CPA.
CREATE FUNCTION public.tfai_inbox_recheck_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f public.tfai_inbox_file;
  v_note text := public.tfai_note_text(p, 'note', 400, true);
  r jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'file_id' THEN
    UPDATE public.tfai_inbox_file SET recheck_at = public.tfai_clock(), recheck_note = v_note WHERE company_id = p_company AND file_id = p ->> 'file_id' AND state IN ('REJECTED', 'CORRECTION') RETURNING * INTO f;
    IF f.file_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "file_id"}'); END IF;
    PERFORM public.tfai_audit(p_company, p_user, 'INBOX_RECHECK', 'inbox_file:' || f.file_id, jsonb_build_object('name', left(f.name, 120)));
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_agent_binding b WHERE b.company_id = p_company AND b.status = 'ACTIVE') THEN
    r := public.tfai_intake_request_do(p_company, p_user, '{"scope": "INBOX"}');
  END IF;
  RETURN jsonb_build_object('requested', r IS NOT NULL, 'request_id', r -> 'request_id', 'wake_due', public.tfai_intake_status_json(p_company) -> 'wake_due');
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
