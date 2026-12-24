-- WP-11, part 2: what the user does with the calendar, the daily run, and the Todoist sync (FU-62 and FU-63; TAX-028). The Worker
-- reads and writes Todoist; which task belongs to which deadline and what is to be done is decided here.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 5. the page and the tools (FU-62)
CREATE FUNCTION public.tfai_calendar_deadline_json(d public.tfai_deadline, p_full boolean) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('id', d.id, 'key', 'TFAI-DL-' || d.id, 'rule', d.rule_id, 'rule_version', d.rule_version, 'title', public.tfai_calendar_title(d.rule_id, d.period_key, d.from_date, d.to_date),
      'from', d.from_date, 'to', d.to_date, 'state', d.state, 'why', d.why, 'due', d.due, 'days', CASE WHEN d.state = 'OPEN' THEN d.due - public.tfai_today() END,
      'received_by', CASE WHEN d.due IS NOT NULL AND public.tfai_cra_due(d.due) <> d.due THEN public.tfai_cra_due(d.due) END, 'note', d.note, 'version_no', d.version_no, 'done_on', d.done_on, 'done_by', d.done_by,
      'todoist', (SELECT CASE WHEN l.state = 'LINKED' AND l.synced_version < d.version_no THEN 'WAITING' ELSE l.state END FROM public.tfai_todo_link l WHERE l.company_id = d.company_id AND l.deadline_id = d.id)))
    || CASE WHEN p_full THEN jsonb_build_object('changes', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('at', c.changed_at, 'old_due', c.old_due, 'new_due', c.new_due, 'old_state', c.old_state, 'new_state', c.new_state, 'reason', c.reason, 'origin', c.origin,
        'rule_version', c.rule_version, 'settings_version', c.settings_version_no)) ORDER BY c.version_no DESC), '[]'::jsonb) FROM public.tfai_deadline_change c WHERE c.company_id = d.company_id AND c.deadline_id = d.id)) ELSE '{}'::jsonb END
$fn$;

CREATE FUNCTION public.tfai_calendar_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c record;
  t public.tfai_todo_state;
  s public.tfai_settings_version;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  c := public.tfai_calendar_setting_now(p_company);
  s := public.tfai_settings_accepted(p_company);
  SELECT * INTO t FROM public.tfai_todo_state x WHERE x.id = 1;
  RETURN jsonb_build_object('today', public.tfai_today(), 'settings_version', s.version_no,
    'deadlines', (SELECT coalesce(jsonb_agg(public.tfai_calendar_deadline_json(d, coalesce(p ->> 'details', '') = 'true') ORDER BY coalesce(d.due, d.to_date), d.id), '[]'::jsonb) FROM public.tfai_deadline d
                   WHERE d.company_id = p_company AND (coalesce(p ->> 'all', '') = 'true' OR d.state = 'OPEN' OR coalesce(d.due, d.to_date) >= public.tfai_today() - 120) AND (d.why IS DISTINCT FROM 'REPLACED' OR coalesce(p ->> 'all', '') = 'true')),
    -- what the settings give now and the stored calendar does not say yet
    'pending', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', x.deadline_id, 'move', x.move, 'rule', x.e_rule, 'from', coalesce(x.e_from, d.from_date), 'to', coalesce(x.e_to, d.to_date), 'title', public.tfai_calendar_title(x.e_rule, x.e_key, coalesce(x.e_from, d.from_date), coalesce(x.e_to, d.to_date)),
                    'old_due', d.due, 'new_due', x.e_due, 'state', x.e_state)) ORDER BY coalesce(x.e_due, x.e_to)), '[]'::jsonb)
                  FROM public.tfai_calendar_diff(p_company) x LEFT JOIN public.tfai_deadline d ON d.company_id = p_company AND d.id = x.deadline_id WHERE x.move <> 'NOTE'),
    'gaps', public.tfai_calendar_gaps(p_company),
    'remittances', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', r.period_from, 'to', r.period_to, 'due', r.due, 'open', r.open_minor, 'days', r.due - public.tfai_today()) ORDER BY r.due), '[]'::jsonb) FROM public.tfai_calendar_remittances(p_company) r),
    'settings', jsonb_build_object('remind_days', to_jsonb(c.remind_days), 'todoist', c.todoist),
    'rules', (SELECT jsonb_agg(jsonb_build_object('rule', q.rule_id, 'version', r.version, 'title', r.title, 'source', r.source, 'modified_on', r.modified_on, 'read_on', r.read_on, 'reason', r.reason) ORDER BY q.rule_id)
                FROM (SELECT DISTINCT z.rule_id FROM public.tfai_calendar_rules() z) q CROSS JOIN LATERAL public.tfai_calendar_rule(q.rule_id) r),
    'sync', jsonb_strip_nulls(jsonb_build_object('running', coalesce(t.leased_until > public.tfai_clock(), false), 'started_at', t.started_at, 'ended_at', t.ended_at, 'state', t.ended_state, 'reason', t.ended_reason, 'ok_at', t.ok_at, 'daily_at', t.daily_at,
      'section', (SELECT z.name FROM public.tfai_todo_section z WHERE z.company_id = p_company))),
    'odd_tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('kind', o.kind, 'key', 'TFAI-DL-' || o.deadline_id, 'found_at', o.found_at) ORDER BY o.found_at), '[]'::jsonb) FROM public.tfai_todo_odd o WHERE o.company_id = p_company AND o.gone_at IS NULL));
END
$fn$;

-- for the Home page (FU-62): deadlines and payroll remittances that are late or due within 30 days, and the problems of the last invoice checks
CREATE FUNCTION public.tfai_home_waits(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'deadlines', (SELECT coalesce(jsonb_agg(q.j ORDER BY q.due, q.o), '[]'::jsonb) FROM (
        SELECT d.due, d.id AS o, jsonb_build_object('rule', d.rule_id, 'from', d.from_date, 'to', d.to_date, 'state', d.state, 'due', d.due, 'days', d.due - public.tfai_today()) AS j
          FROM public.tfai_deadline d WHERE d.company_id = p_company AND d.state = 'OPEN' AND d.due <= public.tfai_today() + 30
        UNION ALL SELECT r.due, 0, jsonb_build_object('rule', 'REMITTANCE', 'from', r.period_from, 'to', r.period_to, 'due', r.due, 'days', r.due - public.tfai_today())
          FROM public.tfai_calendar_remittances(p_company) r WHERE r.due <= public.tfai_today() + 30) q),
    'invoices', (SELECT coalesce(jsonb_agg(jsonb_build_object('side', x.side, 'fiscal_year', x.y, 'problems', x.n) ORDER BY x.y, x.side), '[]'::jsonb) FROM (
        SELECT DISTINCT ON (i.side, i.period_id) i.side, extract(year FROM f.end_date)::int AS y, (i.result #>> '{counts,problems}')::int AS n
          FROM public.tfai_invoice_run i JOIN public.tfai_fiscal_period f ON f.company_id = i.company_id AND f.id = i.period_id AND f.status <> 'WITHDRAWN'
         WHERE i.company_id = p_company ORDER BY i.side, i.period_id, i.seq DESC) x WHERE x.n > 0))
$fn$;

CREATE FUNCTION public.tfai_calendar_update_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF (public.tfai_settings_accepted(p_company)).version_no IS NULL THEN PERFORM public.tfai_refuse('E-SETTINGS-NOT-ACCEPTED', '{"field": "settings"}'); END IF;
  v := public.tfai_calendar_refresh(p_company, p_user, 'USER');
  PERFORM public.tfai_calendar_remind(p_company);
  RETURN v || jsonb_build_object('gaps', public.tfai_calendar_gaps(p_company));
END
$fn$;

CREATE FUNCTION public.tfai_calendar_mark_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d public.tfai_deadline;
  v_day date := coalesce(public.tfai_iso_date(p ->> 'day'), CASE WHEN nullif(p ->> 'day', '') IS NULL THEN public.tfai_today() END);
  v_done boolean := (p ->> 'done') = 'true';
  v_reason text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_reason := public.tfai_note_text(jsonb_build_object('reason', coalesce(p ->> 'reason', '')), 'reason', 300, true);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-calendar:' || p_company, 0));
  IF coalesce(p ->> 'done', '') NOT IN ('true', 'false') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "done"}'); END IF;
  IF public.tfai_intake_int(p -> 'deadline_id', 1, 2000000000) THEN SELECT * INTO d FROM public.tfai_deadline x WHERE x.company_id = p_company AND x.id = (p ->> 'deadline_id')::bigint; END IF;
  IF d.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "deadline_id"}'); END IF;
  IF v_done THEN
    IF d.state <> 'OPEN' THEN PERFORM public.tfai_refuse('E-CALENDAR-STATE', '{"field": "deadline_id"}'); END IF;
    IF v_day IS NULL OR v_day NOT BETWEEN d.from_date AND public.tfai_today() THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "day"}'); END IF;
    PERFORM public.tfai_deadline_move(p_company, d.id, p_user, 'USER', coalesce(nullif(v_reason, ''), 'Marked as done by the user.'), 'DONE', NULL, d.due, d.rule_version, d.settings_version_no, v_day, 'USER');
  ELSE
    -- a return that is recorded as filed is reopened by taking back that record
    IF d.state <> 'DONE' OR d.done_by = 'RECORD' THEN PERFORM public.tfai_refuse('E-CALENDAR-STATE', '{"field": "deadline_id"}'); END IF;
    PERFORM public.tfai_deadline_move(p_company, d.id, p_user, 'USER', coalesce(nullif(v_reason, ''), 'Opened again by the user.'), 'OPEN', NULL, d.due, d.rule_version, d.settings_version_no, NULL, NULL);
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'CALENDAR_MARKED', 'deadline:' || d.id, jsonb_build_object('done', v_done, 'day', v_day, 'title', public.tfai_calendar_title(d.rule_id, d.period_key, d.from_date, d.to_date)));
  PERFORM public.tfai_calendar_remind(p_company);
  SELECT * INTO d FROM public.tfai_deadline x WHERE x.company_id = p_company AND x.id = d.id;
  RETURN jsonb_build_object('deadline', public.tfai_calendar_deadline_json(d, true));
END
$fn$;

CREATE FUNCTION public.tfai_calendar_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c record;
  v_days int[];
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  c := public.tfai_calendar_setting_now(p_company);
  v_days := c.remind_days;
  IF p ? 'remind_days' THEN
    IF jsonb_typeof(p -> 'remind_days') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'remind_days') NOT BETWEEN 1 AND 6
       OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'remind_days') x WHERE NOT public.tfai_intake_int(x, 0, 120)) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "remind_days"}'); END IF;
    SELECT array_agg(DISTINCT x::int ORDER BY x::int DESC) INTO v_days FROM jsonb_array_elements_text(p -> 'remind_days') x;
  END IF;
  IF p ? 'todoist' AND coalesce(p ->> 'todoist', '') NOT IN ('true', 'false') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "todoist"}'); END IF;
  INSERT INTO public.tfai_calendar_setting (company_id, remind_days, todoist, set_by_id, set_at) VALUES (p_company, v_days, coalesce((p ->> 'todoist')::boolean, c.todoist), p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'CALENDAR_SET', 'company:' || p_company, jsonb_build_object('days', array_to_string(v_days, ', '), 'todoist', coalesce((p ->> 'todoist')::boolean, c.todoist)));
  RETURN jsonb_build_object('settings', jsonb_build_object('remind_days', to_jsonb(v_days), 'todoist', coalesce((p ->> 'todoist')::boolean, c.todoist)));
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_calendar(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('setting', CASE WHEN NOT p ? 'deadline_id' THEN (SELECT max(s.id) FROM public.tfai_calendar_setting s WHERE s.company_id = p_company) END,
    'version', (SELECT d.version_no FROM public.tfai_deadline d WHERE d.company_id = p_company AND d.id::text = p ->> 'deadline_id')))
$fn$;

-- ---------------------------------------------------------------------------- 6. the daily run and the Todoist sync (FU-61, FU-63, TAX-028)
CREATE FUNCTION public.tfai_todo_companies(p_todoist boolean) RETURNS SETOF uuid
LANGUAGE sql VOLATILE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT c.id FROM public.tfai_company c WHERE c.purpose = 'ORDINARY' AND c.workspace_state = 'ACTIVE' AND (public.tfai_settings_accepted(c.id)).version_no IS NOT NULL
     AND (NOT p_todoist OR (public.tfai_calendar_setting_now(c.id)).todoist) AND NOT public.tfai_company_frozen(c.id) ORDER BY c.id
$fn$;

CREATE FUNCTION public.tfai_todo_end(p_state text, p_reason text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  UPDATE public.tfai_todo_state SET leased_until = NULL, run_id = NULL, commands = '[]', ended_at = public.tfai_clock(), ended_state = p_state, ended_reason = p_reason, ok_at = CASE WHEN p_state = 'OK' THEN public.tfai_clock() ELSE ok_at END WHERE id = 1;
  IF p_state = 'SYNC_FAILED' THEN
    PERFORM public.tfai_log_put(NULL, 'FAULT', 'SYNC_FAILED', 'SYSTEM', false, 'The Todoist sync failed: ' || CASE p_reason WHEN 'AUTH' THEN 'Todoist refused the token. Replace the secret TODOIST_TOKEN.' WHEN 'NO_TOKEN' THEN 'the secret TODOIST_TOKEN is not set.'
      WHEN 'RATE_LIMIT' THEN 'too many requests; the next run goes on.' WHEN 'NETWORK' THEN 'Todoist was not reached; the next run goes on.' WHEN 'UNKNOWN_OUTCOME' THEN 'the answer to a change was lost; the next run reads back what became of it.'
      ELSE 'Todoist refused a change.' END || ' The deadlines here are not affected.', 'todoist', NULL, NULL);
  ELSIF p_state = 'OK' THEN
    PERFORM public.tfai_log_fault_over(NULL, 'todoist');
  END IF;
  RETURN jsonb_build_object('ok', true, 'end', p_state) || CASE WHEN p_reason IS NOT NULL THEN jsonb_build_object('reason', p_reason) ELSE '{}'::jsonb END;
END
$fn$;

-- the text of a task; the key stands in the description
CREATE FUNCTION public.tfai_todo_text(d public.tfai_deadline) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('content', public.tfai_calendar_title(d.rule_id, d.period_key, d.from_date, d.to_date), 'due', jsonb_build_object('date', d.due),
    'description', 'TFAI-DL-' || d.id || E'\n' || d.note || CASE WHEN public.tfai_cra_due(d.due) <> d.due THEN ' That day is a weekend day or a holiday: the CRA takes it as on time on ' || public.tfai_cra_due(d.due) || '.' ELSE '' END
      || E'\n' || 'Rule ' || d.rule_id || ' version ' || d.rule_version || ', read ' || r.read_on || ': ' || r.source || E'\n' || 'Mark it as done here or in TaxFinanceAI. The day itself is kept by TaxFinanceAI.')
    FROM public.tfai_calendar_rule(d.rule_id) r
$fn$;

-- one step of a run: TICK (the daily part inside the database), BEGIN, PLAN (what Todoist holds -> what to change), RESULT, FAILED
CREATE FUNCTION public.tfai_calendar_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_code text := public.tfai_bound_write_open(p_binding);
  v_now timestamptz := public.tfai_clock();
  s public.tfai_todo_state;
  c uuid;
  n int := 0;
  v_failed int := 0;
  d public.tfai_deadline;
  l public.tfai_todo_link;
  sec public.tfai_todo_section;
  v_name text;
  v_section text;
  v_project text;
  x record;
  t jsonb;
  t2 jsonb;
  v_mine jsonb;
  v_cmd jsonb := '[]'::jsonb;
  v_note jsonb := '[]'::jsonb;
  v_ids jsonb;
  v_uuid uuid;
  v_text jsonb;
  v_say text;
  v_more boolean := false;
  k int;
  r jsonb;
  v_ok boolean;
  v_bad boolean := false;
  v_max constant int := 60;                                                        -- Todoist takes 100 commands in one request
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  -- the lock tfai-todoist-sync: a run that finds it taken, or a run still going on, ends without writing
  IF p_step <> 'TICK' AND NOT pg_try_advisory_xact_lock(hashtextextended('tfai-todoist-sync', 0)) THEN RETURN jsonb_build_object('ok', false, 'code', 'BUSY'); END IF;
  INSERT INTO public.tfai_todo_state (id) VALUES (1) ON CONFLICT DO NOTHING;

  IF p_step = 'TICK' THEN
    FOR c IN SELECT * FROM public.tfai_todo_companies(false) LOOP
      BEGIN
        PERFORM public.tfai_calendar_refresh(c, NULL, 'DAILY');
        PERFORM public.tfai_calendar_remind(c);
        PERFORM public.tfai_log_fault_over(c, 'calendar');
        n := n + 1;
      EXCEPTION WHEN OTHERS THEN  -- one company does not stop the others
        PERFORM public.tfai_log_put(c, 'FAULT', 'E-CALENDAR', 'SYSTEM', false, 'The daily run could not work out the calendar of this company (' || SQLSTATE || ').', 'calendar', NULL, NULL);
        v_failed := v_failed + 1;
      END;
    END LOOP;
    UPDATE public.tfai_todo_state SET daily_at = v_now WHERE id = 1;
    RETURN jsonb_build_object('ok', true, 'companies', n, 'failed', v_failed);
  END IF;

  SELECT * INTO s FROM public.tfai_todo_state z WHERE z.id = 1 FOR UPDATE;
  IF p_step = 'BEGIN' THEN
    IF s.leased_until > v_now THEN RETURN jsonb_build_object('ok', false, 'code', 'BUSY'); END IF;
    -- a run that ended without a word: what it had handed out is unknown
    UPDATE public.tfai_todo_link SET state = 'UNKNOWN', updated_at = v_now WHERE state = 'PENDING_CREATE' AND run_id IS NOT NULL;
    IF NOT EXISTS (SELECT 1 FROM public.tfai_todo_companies(true)) THEN RETURN public.tfai_todo_end('OFF', NULL); END IF;
    UPDATE public.tfai_todo_state SET started_at = v_now, started_by = CASE WHEN p ->> 'by' = 'USER' THEN 'USER' ELSE 'DAILY' END WHERE id = 1;
    IF (p ->> 'token') IS DISTINCT FROM 'true' THEN RETURN public.tfai_todo_end('SYNC_FAILED', 'NO_TOKEN'); END IF;
    UPDATE public.tfai_todo_state SET run_id = gen_random_uuid(), leased_until = v_now + interval '5 minutes', commands = '[]' WHERE id = 1 RETURNING * INTO s;
    RETURN jsonb_build_object('ok', true, 'run', s.run_id, 'project_id', s.project_id, 'project_name', 'TaxFinanceAI',
      'tasks', (SELECT coalesce(jsonb_agg(z.task_id), '[]'::jsonb) FROM public.tfai_todo_link z WHERE z.task_id IS NOT NULL),
      -- completions are read from the last complete run on
      -- (and from the closing of a task whose deadline is open again, so that the same task is opened and not a second one made)
      'done_since', greatest(v_now - interval '15 months', least(coalesce(s.ok_at, (SELECT min(z.created_at) FROM public.tfai_deadline z), v_now),
        (SELECT min(z.updated_at) FROM public.tfai_todo_link z JOIN public.tfai_deadline y ON y.company_id = z.company_id AND y.id = z.deadline_id WHERE z.state = 'CLOSED' AND y.state = 'OPEN')) - interval '5 days'));
  END IF;

  IF s.run_id IS NULL OR s.run_id::text IS DISTINCT FROM p ->> 'run' OR s.leased_until <= v_now THEN RETURN jsonb_build_object('ok', false, 'code', 'BUSY'); END IF;

  IF p_step = 'FAILED' THEN
    v_code := p ->> 'reason';
    IF coalesce(v_code, '') NOT IN ('AUTH', 'RATE_LIMIT', 'NETWORK', 'UNKNOWN_OUTCOME', 'REFUSED') THEN v_code := 'NETWORK'; END IF;
    -- an answer that says "not carried out" leaves the command as it was; a lost answer leaves the outcome open
    UPDATE public.tfai_todo_link SET state = CASE WHEN state = 'PENDING_CREATE' AND v_code = 'UNKNOWN_OUTCOME' THEN 'UNKNOWN' ELSE state END, last_code = v_code, run_id = NULL, updated_at = v_now WHERE run_id = s.run_id;
    RETURN public.tfai_todo_end('SYNC_FAILED', v_code);
  END IF;

  IF p_step = 'RESULT' THEN
    FOR r IN SELECT z FROM jsonb_array_elements(s.commands) z LOOP
      v_ok := (p -> 'status' ->> (r ->> 'u')) = 'ok';
      IF NOT v_ok THEN v_bad := true; END IF;
      CASE r ->> 'k'
        WHEN 'PROJECT' THEN IF v_ok AND p -> 'ids' ->> 'project' ~ '^[A-Za-z0-9_-]{1,64}$' THEN UPDATE public.tfai_todo_state SET project_id = p -> 'ids' ->> 'project' WHERE id = 1 RETURNING * INTO s; END IF;
        WHEN 'SECTION' THEN
          IF v_ok AND p -> 'ids' ->> (r ->> 'tmp') ~ '^[A-Za-z0-9_-]{1,64}$' THEN
            INSERT INTO public.tfai_todo_section (company_id, project_id, section_id, name, updated_at) VALUES ((r ->> 'c')::uuid, s.project_id, p -> 'ids' ->> (r ->> 'tmp'), r ->> 'name', v_now)
            ON CONFLICT (company_id) DO UPDATE SET project_id = excluded.project_id, section_id = excluded.section_id, name = excluded.name, updated_at = excluded.updated_at;
          END IF;
        WHEN 'ADD' THEN
          IF v_ok AND p -> 'ids' ->> (r ->> 'tmp') ~ '^[A-Za-z0-9_-]{1,64}$' THEN
            UPDATE public.tfai_todo_link SET state = 'LINKED', task_id = p -> 'ids' ->> (r ->> 'tmp'), synced_version = attempt_version, last_code = NULL, run_id = NULL, updated_at = v_now WHERE company_id = (r ->> 'c')::uuid AND deadline_id = (r ->> 'd')::bigint;
          ELSE  -- carried out without an id: read back; refused: tried again
            UPDATE public.tfai_todo_link SET state = CASE WHEN v_ok THEN 'UNKNOWN' ELSE 'PENDING_CREATE' END, last_code = 'REFUSED', run_id = NULL, updated_at = v_now WHERE company_id = (r ->> 'c')::uuid AND deadline_id = (r ->> 'd')::bigint;
          END IF;
        WHEN 'CHANGE' THEN
          UPDATE public.tfai_todo_link SET state = CASE WHEN v_ok THEN r ->> 'to' ELSE state END, synced_version = CASE WHEN v_ok THEN attempt_version ELSE synced_version END, last_code = CASE WHEN v_ok THEN NULL ELSE 'REFUSED' END, run_id = NULL, updated_at = v_now
           WHERE company_id = (r ->> 'c')::uuid AND deadline_id = (r ->> 'd')::bigint;
        WHEN 'ODD' THEN IF v_ok THEN UPDATE public.tfai_todo_odd SET commented_at = v_now WHERE company_id = (r ->> 'c')::uuid AND task_id = r ->> 't'; END IF;
        ELSE NULL;  -- the comment beside a change
      END CASE;
    END LOOP;
    UPDATE public.tfai_todo_state SET commands = '[]' WHERE id = 1;
    IF v_bad THEN RETURN public.tfai_todo_end('SYNC_FAILED', 'REFUSED'); END IF;
    IF p ->> 'more' = 'true' THEN RETURN jsonb_build_object('ok', true, 'go_on', true); END IF;
    RETURN public.tfai_todo_end('OK', NULL);
  END IF;

  IF p_step <> 'PLAN' THEN RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT'); END IF;
  IF jsonb_typeof(p -> 'tasks') IS DISTINCT FROM 'array' OR jsonb_typeof(p -> 'sections') IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('ok', false, 'code', 'E-INPUT'); END IF;
  UPDATE public.tfai_todo_state SET leased_until = v_now + interval '5 minutes' WHERE id = 1;
  -- the project: the known one, the one found by its name, or a new one
  v_project := p ->> 'project_id';
  IF v_project IS NULL THEN
    v_uuid := gen_random_uuid();
    v_cmd := v_cmd || jsonb_build_object('type', 'project_add', 'uuid', v_uuid, 'temp_id', 'project', 'args', jsonb_build_object('name', 'TaxFinanceAI'));
    v_note := v_note || jsonb_build_object('u', v_uuid, 'k', 'PROJECT');
  ELSE
    UPDATE public.tfai_todo_state SET project_id = v_project WHERE id = 1;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-calendar:' || y, 0)) FROM public.tfai_todo_companies(true) y;
  -- the sections first: a task belongs to the company of its section
  FOR c IN SELECT * FROM public.tfai_todo_companies(true) LOOP
    SELECT * INTO sec FROM public.tfai_todo_section z WHERE z.company_id = c;
    CONTINUE WHEN sec.updated_at > v_now - interval '1 hour' OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'sections') z WHERE z ->> 'id' = sec.section_id);
    SELECT coalesce(nullif((public.tfai_settings_accepted(c)).content #>> '{profile,F-012}', ''), left(z.legal_name, 60)) INTO v_name FROM public.tfai_company z WHERE z.id = c;
    IF EXISTS (SELECT 1 FROM public.tfai_todo_section z WHERE z.company_id <> c AND z.name = v_name) THEN v_name := v_name || ' ' || left(c::text, 4); END IF;
    SELECT z ->> 'id' INTO v_section FROM jsonb_array_elements(p -> 'sections') z WHERE z ->> 'name' = v_name AND NOT EXISTS (SELECT 1 FROM public.tfai_todo_section y WHERE y.section_id = z ->> 'id' AND y.company_id <> c) LIMIT 1;
    IF v_section IS NOT NULL THEN
      INSERT INTO public.tfai_todo_section (company_id, project_id, section_id, name, updated_at) VALUES (c, v_project, v_section, v_name, v_now)
      ON CONFLICT (company_id) DO UPDATE SET project_id = excluded.project_id, section_id = excluded.section_id, name = excluded.name, updated_at = excluded.updated_at;
    ELSE
      v_uuid := gen_random_uuid();
      v_cmd := v_cmd || jsonb_build_object('type', 'section_add', 'uuid', v_uuid, 'temp_id', 'section-' || c, 'args', jsonb_build_object('name', v_name, 'project_id', coalesce(v_project, 'project')));
      v_note := v_note || jsonb_build_object('u', v_uuid, 'k', 'SECTION', 'c', c, 'tmp', 'section-' || c, 'name', v_name);
    END IF;
  END LOOP;

  -- the tasks that are not used: each is named once, none is changed or taken away
  UPDATE public.tfai_todo_odd o SET gone_at = v_now WHERE o.gone_at IS NULL AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'tasks') z WHERE z ->> 'id' = o.task_id);
  FOR x IN SELECT z.company_id AS holder, w.company_id AS owner, w.id AS deadline, y ->> 'id' AS task FROM jsonb_array_elements(p -> 'tasks') y JOIN public.tfai_todo_section z ON z.section_id = y ->> 'section' JOIN public.tfai_deadline w ON w.id::text = y ->> 'key'
            WHERE w.company_id <> z.company_id LOOP
    INSERT INTO public.tfai_todo_odd (company_id, task_id, kind, deadline_id, command_id, found_at) VALUES (x.holder, x.task, 'OTHER_COMPANY', x.deadline, gen_random_uuid(), v_now) ON CONFLICT (company_id, task_id) DO UPDATE SET gone_at = NULL;
  END LOOP;

  <<deadlines>>
  FOR d IN SELECT z.* FROM public.tfai_todo_companies(true) y JOIN public.tfai_deadline z ON z.company_id = y ORDER BY z.due NULLS LAST, z.id LOOP
    SELECT * INTO l FROM public.tfai_todo_link z WHERE z.company_id = d.company_id AND z.deadline_id = d.id;
    CONTINUE WHEN l.deadline_id IS NULL AND d.state <> 'OPEN';
    IF jsonb_array_length(v_cmd) >= v_max THEN v_more := true; EXIT deadlines; END IF;
    SELECT * INTO sec FROM public.tfai_todo_section z WHERE z.company_id = d.company_id AND (z.updated_at > v_now - interval '1 hour' OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'sections') q WHERE q ->> 'id' = z.section_id));
    -- the tasks with this key in the section of the company, the oldest first; the associated one also when it was moved elsewhere in the project
    SELECT coalesce(jsonb_agg(z ORDER BY (z ->> 'id' = l.task_id) IS TRUE DESC, z ->> 'added', z ->> 'id'), '[]'::jsonb) INTO v_mine FROM jsonb_array_elements(p -> 'tasks') z
     WHERE (z ->> 'key' = d.id::text AND z ->> 'section' = sec.section_id) OR (z ->> 'id' = l.task_id AND NOT EXISTS (SELECT 1 FROM public.tfai_todo_section q WHERE q.section_id = z ->> 'section' AND q.company_id <> d.company_id));
    t := v_mine -> 0;
    FOR k IN 1 .. least(jsonb_array_length(v_mine) - 1, 5) LOOP
      t2 := v_mine -> k;
      INSERT INTO public.tfai_todo_odd (company_id, task_id, kind, deadline_id, kept_task_id, command_id, found_at) VALUES (d.company_id, t2 ->> 'id', 'DUPLICATE', d.id, t ->> 'id', gen_random_uuid(), v_now)
      ON CONFLICT (company_id, task_id) DO UPDATE SET gone_at = NULL;
      SELECT o.command_id INTO v_uuid FROM public.tfai_todo_odd o WHERE o.company_id = d.company_id AND o.task_id = t2 ->> 'id' AND o.commented_at IS NULL;
      IF v_uuid IS NOT NULL THEN
        v_cmd := v_cmd || jsonb_build_object('type', 'note_add', 'uuid', v_uuid, 'temp_id', 'note-' || v_uuid, 'args', jsonb_build_object('item_id', t2 ->> 'id', 'content', 'duplicate of ' || (t ->> 'id') || '; not used'));
        v_note := v_note || jsonb_build_object('u', v_uuid, 'k', 'ODD', 'c', d.company_id, 't', t2 ->> 'id');
      END IF;
    END LOOP;
    -- found by its key: associated. A create without an answer is settled here.
    IF t IS NOT NULL AND (l.deadline_id IS NULL OR l.state IN ('PENDING_CREATE', 'UNKNOWN')) THEN
      INSERT INTO public.tfai_todo_link (company_id, deadline_id, task_id, state, synced_version, updated_at) VALUES (d.company_id, d.id, t ->> 'id', 'LINKED', coalesce(l.attempt_version, 0), v_now)
      ON CONFLICT (company_id, deadline_id) DO UPDATE SET task_id = excluded.task_id, state = 'LINKED', synced_version = excluded.synced_version, last_code = NULL, run_id = NULL, updated_at = excluded.updated_at RETURNING * INTO l;
    END IF;
    IF t IS NULL THEN
      CONTINUE WHEN d.state <> 'OPEN' OR (l.state = 'CLOSED' AND l.synced_version = d.version_no)
        -- the associated task sits in the section of another company, or was made a moment ago and is not listed yet
        OR (l.state = 'LINKED' AND (l.updated_at > v_now - interval '1 hour' OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'tasks') z WHERE z ->> 'id' = l.task_id)));
      INSERT INTO public.tfai_todo_link (company_id, deadline_id, state, command_id, attempt_version, attempt_at, run_id, updated_at) VALUES (d.company_id, d.id, 'PENDING_CREATE', gen_random_uuid(), d.version_no, v_now, s.run_id, v_now)
      ON CONFLICT (company_id, deadline_id) DO UPDATE SET state = 'PENDING_CREATE', task_id = NULL, command_id = CASE WHEN tfai_todo_link.state IN ('PENDING_CREATE', 'UNKNOWN') THEN tfai_todo_link.command_id ELSE excluded.command_id END,
        attempt_version = excluded.attempt_version, attempt_at = excluded.attempt_at, run_id = excluded.run_id, updated_at = excluded.updated_at RETURNING * INTO l;
      v_cmd := v_cmd || jsonb_build_object('type', 'item_add', 'uuid', l.command_id, 'temp_id', 'task-' || d.id, 'args', public.tfai_todo_text(d) || jsonb_build_object('project_id', coalesce(v_project, 'project'), 'section_id', coalesce(sec.section_id, 'section-' || d.company_id)));
      v_note := v_note || jsonb_build_object('u', l.command_id, 'k', 'ADD', 'c', d.company_id, 'd', d.id, 'tmp', 'task-' || d.id);
      CONTINUE;
    END IF;
    -- open at the last sync and completed now, or closed and open now: the user did that in Todoist
    IF d.state = 'OPEN' AND l.state = 'LINKED' AND t ->> 'done' IS NOT NULL THEN
      PERFORM public.tfai_deadline_move(d.company_id, d.id, NULL, 'TODOIST', 'Completed in Todoist.', 'DONE', NULL, d.due, d.rule_version, d.settings_version_no, least(((t ->> 'done')::timestamptz AT TIME ZONE 'America/Toronto')::date, public.tfai_today()), 'TODOIST');
      UPDATE public.tfai_todo_link SET state = 'CLOSED', synced_version = d.version_no + 1, last_code = NULL, updated_at = v_now WHERE company_id = d.company_id AND deadline_id = d.id;
      PERFORM public.tfai_log_put(d.company_id, 'EVENT', 'DEADLINE_DONE', 'SYSTEM', false, public.tfai_calendar_title(d.rule_id, d.period_key, d.from_date, d.to_date) || ': completed in Todoist.', 'deadline-done:' || d.id, NULL, NULL);
      CONTINUE;
    ELSIF d.state = 'DONE' AND d.done_by <> 'RECORD' AND l.state = 'CLOSED' AND l.synced_version = d.version_no AND t ->> 'done' IS NULL THEN
      PERFORM public.tfai_deadline_move(d.company_id, d.id, NULL, 'TODOIST', 'Opened again in Todoist.', 'OPEN', NULL, d.due, d.rule_version, d.settings_version_no, NULL, NULL);
      UPDATE public.tfai_todo_link SET state = 'LINKED', synced_version = d.version_no + 1, last_code = NULL, updated_at = v_now WHERE company_id = d.company_id AND deadline_id = d.id;
      CONTINUE;
    END IF;
    CONTINUE WHEN l.synced_version = d.version_no AND (d.state = 'OPEN') = (t ->> 'done' IS NULL) AND (d.state <> 'OPEN' OR t ->> 'due' IS NOT DISTINCT FROM d.due::text);
    -- compared with what Todoist holds before anything is said: a repeat after a lost answer says nothing new
    v_ids := '[]'::jsonb;
    IF d.state = 'OPEN' THEN
      IF t ->> 'done' IS NOT NULL THEN v_ids := v_ids || jsonb_build_object('type', 'item_uncomplete', 'args', jsonb_build_object('id', t ->> 'id')); END IF;
      IF t ->> 'due' IS DISTINCT FROM d.due::text THEN
        v_text := public.tfai_todo_text(d);
        SELECT z.reason INTO v_say FROM public.tfai_deadline_change z WHERE z.company_id = d.company_id AND z.deadline_id = d.id AND z.version_no = d.version_no;
        v_ids := v_ids || jsonb_build_object('type', 'item_update', 'args', v_text || jsonb_build_object('id', t ->> 'id'))
          || jsonb_build_object('type', 'note_add', 'args', jsonb_build_object('item_id', t ->> 'id', 'content', 'Due date changed from ' || coalesce(t ->> 'due', 'none') || ' to ' || d.due || '. ' || CASE WHEN l.synced_version = d.version_no THEN 'The day is kept by TaxFinanceAI.' ELSE v_say END
             || ' Source: ' || (public.tfai_calendar_rule(d.rule_id)).source));
      END IF;
    ELSIF t ->> 'done' IS NULL THEN
      SELECT z.reason INTO v_say FROM public.tfai_deadline_change z WHERE z.company_id = d.company_id AND z.deadline_id = d.id AND z.version_no = d.version_no;
      v_ids := v_ids || jsonb_build_object('type', 'note_add', 'args', jsonb_build_object('item_id', t ->> 'id', 'content', CASE d.state WHEN 'DONE' THEN 'Done on ' || d.done_on || '. ' ELSE 'No longer applicable. ' END || v_say))
        || jsonb_build_object('type', 'item_close', 'args', jsonb_build_object('id', t ->> 'id'));
    END IF;
    IF v_ids = '[]'::jsonb THEN
      UPDATE public.tfai_todo_link SET state = CASE WHEN d.state = 'OPEN' THEN 'LINKED' ELSE 'CLOSED' END, synced_version = d.version_no, last_code = NULL, run_id = NULL, updated_at = v_now WHERE company_id = d.company_id AND deadline_id = d.id;
      CONTINUE;
    END IF;
    UPDATE public.tfai_todo_link SET attempt_version = d.version_no, attempt_at = v_now, run_id = s.run_id WHERE company_id = d.company_id AND deadline_id = d.id;
    FOR k IN 0 .. jsonb_array_length(v_ids) - 1 LOOP
      v_uuid := gen_random_uuid();
      v_cmd := v_cmd || (v_ids -> k || jsonb_build_object('uuid', v_uuid) || CASE WHEN v_ids -> k ->> 'type' = 'note_add' THEN jsonb_build_object('temp_id', 'note-' || v_uuid) ELSE '{}'::jsonb END);
      -- the state of the association follows the last command that changes the task
      v_note := v_note || CASE WHEN v_ids -> k ->> 'type' <> 'note_add' AND NOT (v_ids -> k ->> 'type' = 'item_uncomplete' AND jsonb_array_length(v_ids) > 1)
        THEN jsonb_build_object('u', v_uuid, 'k', 'CHANGE', 'c', d.company_id, 'd', d.id, 'to', CASE WHEN d.state = 'OPEN' THEN 'LINKED' ELSE 'CLOSED' END) ELSE jsonb_build_object('u', v_uuid, 'k', 'BESIDE') END;
    END LOOP;
  END LOOP;

  IF v_cmd = '[]'::jsonb THEN RETURN public.tfai_todo_end('OK', NULL); END IF;
  UPDATE public.tfai_todo_state SET commands = v_note WHERE id = 1;
  RETURN jsonb_build_object('ok', true, 'commands', v_cmd, 'more', v_more);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
