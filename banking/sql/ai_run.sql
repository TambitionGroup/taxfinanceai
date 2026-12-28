-- Step 6 of the next version, the AI that the platform calls itself (TFAI-DEC-NEXT-006; R-053 to R-058, R-217, R-218). Executed by tfai_migrator; functions owned by tfai_svc.
-- The AI works through the same tools as the own AI of a person, with the rights of the holder of the company, inside one company and with the few tools of its step.
-- What only a person may do stays closed to it. All amounts here are millionths of a US dollar; the limits are typed in as cents.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_ai_month() RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT to_char(public.tfai_clock() AT TIME ZONE 'UTC', 'YYYY-MM') $fn$;
CREATE FUNCTION public.tfai_ai_next_month() RETURNS timestamptz LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT (date_trunc('month', public.tfai_clock() AT TIME ZONE 'UTC') + interval '1 month') AT TIME ZONE 'UTC'
$fn$;
CREATE FUNCTION public.tfai_ai_price_now(p_model text) RETURNS public.tfai_ai_price LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT r FROM public.tfai_ai_price r WHERE r.model = p_model AND r.first_day <= (public.tfai_clock() AT TIME ZONE 'UTC')::date ORDER BY r.first_day DESC LIMIT 1
$fn$;
-- an open or unclear call counts with the amount that was reserved for it
CREATE FUNCTION public.tfai_ai_used(p_user bigint, p_source text, p_month text) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(sum(coalesce(k.spent, k.reserved)), 0)::bigint FROM public.tfai_ai_call k WHERE k.month = p_month AND k.source = p_source AND (p_user IS NULL OR k.payer_id = p_user)
$fn$;
CREATE FUNCTION public.tfai_ai_key_now(p_user bigint) RETURNS public.tfai_ai_key LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT k FROM public.tfai_ai_key k WHERE k.user_id = p_user AND k.ended_at IS NULL
$fn$;
-- who pays for an account now: its own key, the platform within its allowance, or nobody
CREATE FUNCTION public.tfai_ai_source(p_user bigint) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN (public.tfai_ai_key_now(p_user)).month_cents > 0 THEN 'KEY'
              WHEN (public.tfai_ai_key_now(p_user)).id IS NULL AND EXISTS (SELECT 1 FROM public.tfai_platform_setting s WHERE s.id = 1 AND s.platform_ai AND s.ai_month_cents > 0)
                AND EXISTS (SELECT 1 FROM public.tfai_ai_allowance a WHERE a.user_id = p_user AND a.month_cents > 0) THEN 'PLATFORM' END
$fn$;
CREATE FUNCTION public.tfai_ai_limit(p_user bigint, p_source text) RETURNS bigint LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT 10000 * coalesce(CASE p_source WHEN 'KEY' THEN (public.tfai_ai_key_now(p_user)).month_cents ELSE (SELECT a.month_cents FROM public.tfai_ai_allowance a WHERE a.user_id = p_user) END, 0)::bigint
$fn$;
-- the companies of an account, or all of them, are looked at again at the next run
CREATE FUNCTION public.tfai_ai_again(p_user bigint) RETURNS void LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  UPDATE public.tfai_ai_look l SET next_at = public.tfai_clock() WHERE l.next_at > public.tfai_clock() AND (p_user IS NULL OR EXISTS (SELECT 1 FROM public.tfai_company_holder h WHERE h.company_id = l.of_company AND h.valid_until IS NULL AND h.user_id = p_user))
$fn$;
-- one notice of a kind in a month; it stands on the pages of the account and of the administrator
CREATE FUNCTION public.tfai_ai_tell(p_user bigint, p_kind text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  INSERT INTO public.tfai_ai_notice AS n (user_id, month, kind, made_at) VALUES (p_user, public.tfai_ai_month(), p_kind, public.tfai_clock())
  ON CONFLICT (user_id, month, kind) DO UPDATE SET made_at = excluded.made_at, closed_at = NULL WHERE n.closed_at IS NOT NULL;
  IF FOUND THEN
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (NULL, NULL, 'SYSTEM', CASE p_kind WHEN 'NEAR' THEN 'AI_LIMIT_NEAR' ELSE 'AI_LIMIT_REACHED' END, 'user:' || p_user, jsonb_build_object('month', public.tfai_ai_month()));
  END IF;
END
$fn$;

-- what one step may use ------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_ai_tools(p_step text) RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE p_step
    WHEN 'INBOX' THEN '{document_open,inbox_list,inbox_check,settings_get}'
    WHEN 'STATEMENTS' THEN '{document_open,source_get,settings_get,account_list,extraction_submit,extraction_get,extraction_verify,statement_import,statement_get}'
    WHEN 'INVOICES' THEN '{document_open,source_get,settings_get,chart_account_list,extraction_submit,extraction_get,invoice_review,invoice_list}'
    WHEN 'TIMESHEETS' THEN '{document_open,source_get,settings_get,payroll_status,timesheet_submit}'
    WHEN 'LEDGER' THEN '{document_open,source_get,settings_get,ledger_papers,extraction_submit,extraction_get,ledger_report_import}'
    WHEN 'PAPERS' THEN '{document_open,source_get,settings_get,extraction_submit,extraction_get,reference_register,reference_list,cra_notice_list}'
    WHEN 'DIFFERENCES' THEN '{document_open,source_get,settings_get,exception_list,extraction_get,reconcile_year,reconcile_list,difference_propose,ledger_papers,transaction_list,invoice_list}'
    WHEN 'PAPER_LIST' THEN '{settings_get,paper_list,paper_propose,register_list}'
    WHEN 'PAPER_MAKE' THEN '{paper_list,paper_make}'
    WHEN 'MESSAGE' THEN '{settings_get,message_list,message_draft,calendar_list,output_list,invoice_list,cost_list,gst_list,ledger_papers,paper_list,exception_list}'
    ELSE '{ai_steps,instructions_get}' END::text[]
$fn$;
-- a paper that two attempts of a day did not finish, or four in all, is left to a person
CREATE FUNCTION public.tfai_ai_left(p_company uuid, p_step text, p_what text, p_item text) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT count(*) FILTER (WHERE r.made_at > public.tfai_clock() - interval '1 day') >= 2 OR (count(*) >= 4 AND p_step NOT IN ('DIFFERENCES', 'PAPER_LIST', 'PAPER_MAKE'))
    FROM public.tfai_ai_run r WHERE r.of_company = p_company AND r.step = p_step AND r.what = p_what AND r.item = p_item AND r.state IN ('DONE', 'FAILED')
$fn$;
CREATE FUNCTION public.tfai_ai_run_open(p jsonb) RETURNS public.tfai_ai_run LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT r FROM public.tfai_ai_run r WHERE r.id = public.tfai_uuid(p ->> 'run_id') AND r.token_sha256 = encode(sha256(convert_to(coalesce(p ->> 'token', ''), 'UTF8')), 'hex') AND r.state = 'OPEN' AND r.ends_at > public.tfai_clock()
$fn$;

-- the entry of a tool call that the platform's AI makes: nothing in it is taken from the AI but the tool and its arguments
CREATE FUNCTION public.tfai_call_entry_ai(p_binding jsonb, p_run jsonb, p_tool text) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r public.tfai_ai_run;
  v_con uuid;
  v_ro boolean;
BEGIN
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF NOT public.tfai_binding_ok(p_binding) THEN RETURN '{"ok": false, "code": "E-BINDING-MISMATCH"}'; END IF;
  r := public.tfai_ai_run_open(p_run);
  IF r.id IS NULL OR public.tfai_holder(r.of_company) IS DISTINCT FROM r.payer_id THEN RETURN '{"ok": false, "code": "E-AI-ENDED"}'; END IF;
  IF NOT coalesce(p_tool = ANY (public.tfai_ai_tools(r.step)), false) THEN RETURN '{"ok": false, "code": "E-AI-TOOL"}'; END IF;
  SELECT t.read_only INTO v_ro FROM public.tfai_tool t WHERE t.name = p_tool;
  IF NOT FOUND THEN RETURN '{"ok": false, "code": "E-UNKNOWN-TOOL"}'; END IF;
  IF NOT v_ro AND (SELECT i.mode FROM public.tfai_instance i WHERE i.id = 1) = 'MAINTENANCE' THEN RETURN '{"ok": false, "code": "E-MAINTENANCE"}'; END IF;
  SELECT c.id INTO v_con FROM public.tfai_connection c JOIN public.auth_user u ON u.id = c.user_id AND u.is_active WHERE c.user_id = r.payer_id AND c.revoked_at IS NULL ORDER BY c.created_at DESC, c.id LIMIT 1;
  IF v_con IS NULL OR public.tfai_is_client(r.payer_id) THEN RETURN '{"ok": false, "code": "E-AUTH-REQUIRED"}'; END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  -- for every rule of a tool this is an AI like the one a person connects; the log names the run
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'MCP', p_tool, r.payer_id, v_con, 'platform-ai:' || r.id, p_binding, NULL) ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN '{"ok": false, "code": "E-CHANNEL"}'; END IF;
  RETURN jsonb_build_object('ok', true, 'company_id', r.of_company, 'cred', jsonb_build_object('user_id', r.payer_id::text, 'connection_id', v_con));
END
$fn$;
CREATE FUNCTION public.tfai_ai_call_tool(p_binding jsonb, p_run jsonb, p_tool text, p_input jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := public.tfai_call_entry_ai(p_binding, p_run, p_tool);
BEGIN
  IF NOT (v ->> 'ok')::boolean THEN RETURN v; END IF;
  IF jsonb_typeof(p_input) IS DISTINCT FROM 'object' THEN RETURN '{"ok": false, "code": "E-INPUT-JSON"}'; END IF;
  RETURN public.tfai_api_call(p_tool, v -> 'cred', p_input || jsonb_build_object('company_id', v ->> 'company_id'));
END
$fn$;

-- the steps of a run, for the server alone (tfai_bk.ai_step) ---------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_ai_step(p_binding jsonb, p_step text, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_code text := public.tfai_bound_write_open(p_binding);
  v_now timestamptz := public.tfai_clock();
  s public.tfai_platform_setting;
  r public.tfai_ai_run;
  k public.tfai_ai_call;
  w public.tfai_ai_price;
  c record;
  x record;
  v_token text;
  v_month text := public.tfai_ai_month();
  v_cost bigint;
  v_used bigint;
  v_limit bigint;
  v_id uuid;
  v_try integer := 1;
BEGIN
  IF v_code IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'code', v_code); END IF;
  IF p_step = 'WANTED' THEN  -- after a change in the web app: is there somebody the server's AI works for, and when is the next look due
    IF public.tfai_edition() <> 'PLATFORM' THEN RETURN '{"ok": true, "result": {"at": null}}'; END IF;
    v_id := public.tfai_uuid(p ->> 'company_id');
    UPDATE public.tfai_ai_look l SET next_at = v_now WHERE l.of_company = v_id AND l.next_at > v_now
       AND NOT EXISTS (SELECT 1 FROM public.tfai_ai_run z WHERE z.of_company = v_id AND z.id = (SELECT y.id FROM public.tfai_ai_run y WHERE y.of_company = v_id ORDER BY y.made_at DESC, y.id LIMIT 1) AND z.state = 'WAITING');
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('at', (SELECT min(greatest(coalesce(l.next_at, v_now), v_now))
      FROM public.tfai_store t JOIN public.tfai_company o ON o.id = t.company_id AND o.workspace_state = 'ACTIVE' AND o.archived_at IS NULL
      JOIN public.tfai_company_holder h ON h.company_id = t.company_id AND h.valid_until IS NULL LEFT JOIN public.tfai_ai_look l ON l.of_company = t.company_id WHERE public.tfai_ai_source(h.user_id) IS NOT NULL)));
  END IF;
  IF p_step = 'NEXT' THEN
    IF public.tfai_edition() <> 'PLATFORM' OR (public.tfai_store_drive('FILES')).id IS NULL THEN RETURN '{"ok": true, "result": null}'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-next', 0));
    UPDATE public.tfai_ai_run SET state = 'FAILED', code = 'E-AI-TIMEOUT', closed_at = v_now WHERE state = 'OPEN' AND ends_at <= v_now;
    UPDATE public.tfai_ai_call q SET state = 'UNCLEAR', code = 'E-AI-NO-ANSWER', closed_at = v_now WHERE q.state = 'OPEN' AND NOT EXISTS (SELECT 1 FROM public.tfai_ai_run z WHERE z.id = q.run_id AND z.state = 'OPEN');
    s := public.tfai_platform_settings();
    IF s.ai_model IS NULL OR (public.tfai_ai_price_now(s.ai_model)).model IS NULL THEN RETURN '{"ok": true, "result": null}'; END IF;
    SELECT t.company_id, h.user_id, public.tfai_ai_source(h.user_id) AS source INTO c
      FROM public.tfai_store t JOIN public.tfai_company o ON o.id = t.company_id AND o.workspace_state = 'ACTIVE' AND o.archived_at IS NULL
      JOIN public.tfai_company_holder h ON h.company_id = t.company_id AND h.valid_until IS NULL LEFT JOIN public.tfai_ai_look l ON l.of_company = t.company_id
     WHERE public.tfai_ai_source(h.user_id) IS NOT NULL AND NOT public.tfai_account_suspended(h.user_id) AND NOT public.tfai_company_frozen(t.company_id)
       AND EXISTS (SELECT 1 FROM public.tfai_connection n WHERE n.user_id = h.user_id AND n.revoked_at IS NULL)
       AND NOT EXISTS (SELECT 1 FROM public.tfai_ai_run z WHERE z.of_company = t.company_id AND z.state = 'OPEN')
       AND (l.of_company IS NULL OR l.next_at <= v_now
            OR (l.next_at <= v_now + interval '1 day' AND (EXISTS (SELECT 1 FROM public.tfai_store_file f WHERE f.company_id = t.company_id AND f.made_at > l.looked_at)
                                                           OR EXISTS (SELECT 1 FROM public.tfai_message m WHERE m.company_id = t.company_id AND m.kind = 'QUESTION' AND m.made_at > l.looked_at))))
     ORDER BY l.looked_at NULLS FIRST, t.opened_at, t.company_id LIMIT 1;
    IF NOT FOUND THEN RETURN '{"ok": true, "result": null}'; END IF;
    v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    INSERT INTO public.tfai_ai_run (of_company, payer_id, source, token_sha256, made_at, ends_at) VALUES (c.company_id, c.user_id, c.source, encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), v_now, v_now + interval '10 minutes') RETURNING id INTO v_id;
    INSERT INTO public.tfai_ai_look AS l (of_company, looked_at, next_at) VALUES (c.company_id, v_now, v_now + interval '1 hour') ON CONFLICT (of_company) DO UPDATE SET looked_at = excluded.looked_at, next_at = excluded.next_at;
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('run_id', v_id, 'token', v_token, 'model', s.ai_model,
      'company', (SELECT o.legal_name FROM public.tfai_company o WHERE o.id = c.company_id),
      'years', (SELECT coalesce(jsonb_agg(q.y ORDER BY q.y), '[]'::jsonb) FROM (SELECT public.tfai_fiscal_year_no(f) AS y FROM public.tfai_fiscal_period f WHERE f.company_id = c.company_id AND f.status <> 'WITHDRAWN' AND f.start_date <= public.tfai_today()
                   AND public.tfai_year_locked(c.company_id, f.end_date) IS NULL ORDER BY f.start_date DESC LIMIT 3) q),
      'questions', (SELECT coalesce(jsonb_agg(jsonb_build_object('step', 'MESSAGE', 'what', 'ANSWER', 'id', m.id::text, 'name', left(m.body, 80)) ORDER BY m.id), '[]'::jsonb) FROM public.tfai_message m
                     WHERE m.company_id = c.company_id AND m.kind = 'QUESTION' AND public.tfai_lead_role(c.company_id) = 'CPA' AND NOT EXISTS (SELECT 1 FROM public.tfai_message a WHERE a.company_id = c.company_id AND a.answer_to = m.id))));
  END IF;

  SELECT * INTO r FROM public.tfai_ai_run q WHERE q.id = (public.tfai_ai_run_open(p)).id FOR UPDATE;
  IF r.id IS NULL AND p_step IN ('PICK', 'RESERVE') THEN RETURN '{"ok": false, "code": "E-AI-ENDED"}'; END IF;
  IF p_step = 'PICK' THEN  -- of the open work the server read, the first piece in the order of the steps and of arrival that is not left to a person
    IF jsonb_typeof(p -> 'items') IS DISTINCT FROM 'array' OR r.step IS NOT NULL THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    SELECT i.* INTO x FROM (SELECT (j.value ->> 'year')::int AS year, j.value ->> 'step' AS step, j.value ->> 'what' AS what, j.value ->> 'id' AS id, j.value ->> 'name' AS name, j.ordinality AS n FROM jsonb_array_elements(p -> 'items') WITH ORDINALITY j) i
     WHERE i.step = ANY ('{MESSAGE,INBOX,STATEMENTS,INVOICES,TIMESHEETS,LEDGER,PAPERS,DIFFERENCES,PAPER_LIST,PAPER_MAKE}'::text[]) AND i.what ~ '^[A-Z_]{3,20}$' AND length(i.id) BETWEEN 1 AND 200 AND NOT public.tfai_ai_left(r.of_company, i.step, i.what, i.id)
     ORDER BY array_position('{MESSAGE,INBOX,STATEMENTS,INVOICES,TIMESHEETS,LEDGER,PAPERS,DIFFERENCES,PAPER_LIST,PAPER_MAKE}'::text[], i.step),
              coalesce((SELECT f.made_at FROM public.tfai_store_file f WHERE f.company_id = r.of_company AND f.id = i.id), (SELECT q.uploaded_at FROM public.tfai_source_record q WHERE q.company_id = r.of_company AND q.id = public.tfai_uuid(i.id))), i.n LIMIT 1;
    IF NOT FOUND THEN
      UPDATE public.tfai_ai_run SET state = 'NOTHING', closed_at = v_now WHERE id = r.id;
      UPDATE public.tfai_ai_look SET next_at = v_now + interval '1 day' WHERE of_company = r.of_company;  -- a change of the company brings it forward (WANTED)
      RETURN '{"ok": true, "result": null}';
    END IF;
    UPDATE public.tfai_ai_run SET year = x.year, step = x.step, what = x.what, item = x.id WHERE id = r.id;
    RETURN jsonb_build_object('ok', true, 'result', jsonb_strip_nulls(jsonb_build_object('year', x.year, 'step', x.step, 'what', x.what, 'id', x.id, 'name', x.name, 'tools', to_jsonb(public.tfai_ai_tools(x.step)))));
  ELSIF p_step = 'RESERVE' THEN
    -- the amount of the account and the amount of the platform are checked and taken in one step, one call after the other
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-cost', 0));
    s := public.tfai_platform_settings();
    IF NOT public.tfai_intake_int(p -> 'input_tokens', 1, 2000000) OR NOT public.tfai_intake_int(p -> 'output_tokens', 1, 200000) THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    IF p ? 'retry_of' THEN
      SELECT * INTO k FROM public.tfai_ai_call q WHERE q.id::text = p ->> 'retry_of' AND q.run_id = r.id AND q.state = 'UNCLEAR';
      IF k.id IS NULL OR k.attempt >= 3 THEN RETURN '{"ok": false, "code": "E-AI-NO-ANSWER"}'; END IF;
      v_try := k.attempt + 1;
    END IF;
    w := public.tfai_ai_price_now(s.ai_model);
    IF w.model IS NULL THEN RETURN '{"ok": false, "code": "E-AI-PRICE"}'; END IF;
    IF public.tfai_ai_source(r.payer_id) IS DISTINCT FROM r.source THEN RETURN '{"ok": false, "code": "E-AI-OFF"}'; END IF;
    v_cost := ceil((p ->> 'input_tokens')::numeric * greatest(w.input_usd, w.cache_write_usd, w.cache_read_usd) + (p ->> 'output_tokens')::numeric * w.output_usd)::bigint;
    v_used := public.tfai_ai_used(r.payer_id, r.source, v_month);
    v_limit := public.tfai_ai_limit(r.payer_id, r.source);
    v_code := CASE WHEN v_used + v_cost > v_limit THEN 'E-AI-ALLOWANCE' WHEN r.source = 'PLATFORM' AND public.tfai_ai_used(NULL, 'PLATFORM', v_month) + v_cost > 10000::bigint * s.ai_month_cents THEN 'E-AI-TOTAL' END;
    IF v_code IS NOT NULL THEN
      IF v_code = 'E-AI-ALLOWANCE' THEN PERFORM public.tfai_ai_tell(r.payer_id, 'REACHED'); END IF;
      UPDATE public.tfai_ai_look SET next_at = public.tfai_ai_next_month() WHERE of_company = r.of_company;
      UPDATE public.tfai_ai_run SET state = 'WAITING', code = v_code, closed_at = v_now WHERE id = r.id;
      RETURN jsonb_build_object('ok', false, 'code', v_code);
    END IF;
    INSERT INTO public.tfai_ai_call (run_id, of_company, payer_id, source, month, model, price_day, reserved, attempt, retry_of, made_at)
    VALUES (r.id, r.of_company, r.payer_id, r.source, v_month, w.model, w.first_day, v_cost, v_try, k.id, v_now) RETURNING * INTO k;
    UPDATE public.tfai_ai_run SET ends_at = v_now + interval '10 minutes' WHERE id = r.id;
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('call_id', k.id, 'model', w.model, 'key', CASE WHEN r.source = 'KEY' THEN (SELECT jsonb_build_object('user_id', q.user_id, 'sealed', q.sealed) FROM public.tfai_ai_key_now(r.payer_id) q) END));
  ELSIF p_step IN ('SPENT', 'UNCLEAR', 'REFUSED') THEN  -- also when the run is over meanwhile: what was spent counts
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-cost', 0));
    SELECT * INTO k FROM public.tfai_ai_call q WHERE q.id::text = p ->> 'call_id' AND q.run_id = public.tfai_uuid(p ->> 'run_id') AND q.state IN ('OPEN', 'UNCLEAR') FOR UPDATE;
    IF k.id IS NULL THEN RETURN '{"ok": false, "code": "E-NOT-FOUND"}'; END IF;
    IF p_step = 'UNCLEAR' THEN
      UPDATE public.tfai_ai_call SET state = 'UNCLEAR', code = 'E-AI-NO-ANSWER', closed_at = v_now WHERE id = k.id;
      RETURN '{"ok": true}';
    END IF;
    IF p_step = 'REFUSED' THEN  -- the service answered that it did not take the request: nothing was charged
      v_cost := 0;
    ELSE
      FOREACH v_token IN ARRAY '{input_tokens,output_tokens,cache_read_input_tokens,cache_creation_input_tokens}'::text[] LOOP
        IF NOT public.tfai_intake_int(p -> 'usage' -> v_token, 0, 100000000) THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
      END LOOP;
      SELECT * INTO w FROM public.tfai_ai_price q WHERE q.model = k.model AND q.first_day = k.price_day;
      v_cost := ceil((p -> 'usage' ->> 'input_tokens')::numeric * w.input_usd + (p -> 'usage' ->> 'output_tokens')::numeric * w.output_usd
                   + (p -> 'usage' ->> 'cache_read_input_tokens')::numeric * w.cache_read_usd + (p -> 'usage' ->> 'cache_creation_input_tokens')::numeric * w.cache_write_usd)::bigint;
    END IF;
    UPDATE public.tfai_ai_call SET state = 'DONE', spent = v_cost, usage = p -> 'usage', code = CASE WHEN p_step = 'REFUSED' THEN 'E-AI-REFUSED' END, closed_at = v_now WHERE id = k.id;
    IF public.tfai_ai_used(k.payer_id, k.source, k.month) * 100 >= public.tfai_ai_limit(k.payer_id, k.source) * 80 AND k.month = v_month THEN PERFORM public.tfai_ai_tell(k.payer_id, 'NEAR'); END IF;
    RETURN jsonb_build_object('ok', true, 'result', jsonb_build_object('spent', v_cost));
  ELSIF p_step = 'KEY_ENDED' THEN  -- the service does not take the own key any more: its owner sees it and enters another one
    UPDATE public.tfai_ai_key SET ended_at = v_now, end_code = 'E-AI-KEY' WHERE user_id = r.payer_id AND ended_at IS NULL AND r.source = 'KEY';
    RETURN '{"ok": true}';
  ELSIF p_step = 'CLOSE' THEN
    IF r.id IS NULL THEN RETURN '{"ok": true}'; END IF;
    IF coalesce(p ->> 'state', '') NOT IN ('DONE', 'FAILED', 'WAITING') OR (p ? 'code' AND coalesce(p ->> 'code', '') !~ '^E-[A-Z0-9-]{1,60}$') THEN RETURN '{"ok": false, "code": "E-INPUT"}'; END IF;
    UPDATE public.tfai_ai_run SET state = p ->> 'state', code = p ->> 'code', closed_at = v_now WHERE id = r.id;
    -- more may be waiting; when the service does not answer the work goes on a little later
    UPDATE public.tfai_ai_look SET next_at = CASE p ->> 'state' WHEN 'WAITING' THEN v_now + interval '15 minutes' ELSE v_now END WHERE of_company = r.of_company;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (r.of_company, NULL, 'SYSTEM', 'AI_WORK_ENDED', 'ai-run:' || r.id, jsonb_strip_nulls(jsonb_build_object('step', r.step, 'what', r.what, 'state', p ->> 'state', 'code', p ->> 'code')));
    RETURN '{"ok": true}';
  END IF;
  RETURN '{"ok": false, "code": "E-INPUT"}';
END
$fn$;

-- the pages -------------------------------------------------------------------------------------------------------------------------------------------
CREATE FUNCTION public.tfai_ai_costs_do(p_user bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_month text := public.tfai_ai_month();
  v_key public.tfai_ai_key;
  v_source text;
  v_last public.tfai_ai_key;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  IF public.tfai_is_client(p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  v_key := public.tfai_ai_key_now(p_user);
  v_source := public.tfai_ai_source(p_user);
  SELECT * INTO v_last FROM public.tfai_ai_key k WHERE k.user_id = p_user ORDER BY k.id DESC LIMIT 1;
  RETURN jsonb_strip_nulls(jsonb_build_object('month', v_month, 'opens_again', public.tfai_ai_next_month(), 'source', v_source,
    'platform_on', coalesce((SELECT s.platform_ai AND s.ai_month_cents > 0 FROM public.tfai_platform_setting s WHERE s.id = 1), false),
    'allowance_cents', coalesce((SELECT a.month_cents FROM public.tfai_ai_allowance a WHERE a.user_id = p_user), 0),
    'used', public.tfai_ai_used(p_user, 'PLATFORM', v_month), 'used_key', public.tfai_ai_used(p_user, 'KEY', v_month),
    'key', CASE WHEN v_key.id IS NOT NULL THEN jsonb_build_object('set_at', v_key.set_at, 'month_cents', v_key.month_cents) END,
    'key_ended', CASE WHEN v_key.id IS NULL AND v_last.end_code IS NOT NULL THEN v_last.ended_at END,
    'notices', (SELECT coalesce(jsonb_object_agg(n.kind, n.made_at), '{}'::jsonb) FROM public.tfai_ai_notice n WHERE n.user_id = p_user AND n.month = v_month AND n.closed_at IS NULL),
    'companies', (SELECT coalesce(jsonb_agg(jsonb_build_object('company_id', q.of_company, 'name', q.legal_name, 'used', q.used, 'calls', q.calls) ORDER BY q.used DESC, q.legal_name), '[]'::jsonb)
                    FROM (SELECT k.of_company, o.legal_name, sum(coalesce(k.spent, k.reserved))::bigint AS used, count(*) AS calls FROM public.tfai_ai_call k JOIN public.tfai_company o ON o.id = k.of_company
                           WHERE k.payer_id = p_user AND k.month = v_month GROUP BY k.of_company, o.legal_name) q),
    'left', (SELECT coalesce(jsonb_agg(jsonb_build_object('company_id', q.of_company, 'step', q.step, 'papers', q.n) ORDER BY q.of_company, q.step), '[]'::jsonb)
               FROM (SELECT z.of_company, z.step, count(*) AS n FROM (SELECT DISTINCT r.of_company, r.step, r.what, r.item FROM public.tfai_ai_run r JOIN public.tfai_company_holder h ON h.company_id = r.of_company AND h.valid_until IS NULL AND h.user_id = p_user
                                                                        WHERE r.state = 'FAILED' AND r.made_at > public.tfai_clock() - interval '60 days') z
                      WHERE public.tfai_ai_left(z.of_company, z.step, z.what, z.item) GROUP BY z.of_company, z.step) q)));
END
$fn$;
-- for the page of the administrator: amounts and accounts, no content of a company
CREATE FUNCTION public.tfai_ai_overview() RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_object('month', public.tfai_ai_month(), 'used', public.tfai_ai_used(NULL, 'PLATFORM', public.tfai_ai_month()),
    'price', (SELECT to_jsonb(q) - '{set_by_id,set_at}'::text[] FROM public.tfai_platform_setting s CROSS JOIN LATERAL public.tfai_ai_price_now(s.ai_model) q WHERE s.id = 1 AND q.model IS NOT NULL),
    'prices', (SELECT coalesce(jsonb_agg(to_jsonb(q) - '{set_by_id,set_at}'::text[] ORDER BY q.model, q.first_day DESC), '[]'::jsonb) FROM public.tfai_ai_price q),
    'accounts', (SELECT coalesce(jsonb_object_agg(u.id, jsonb_build_object('allowance_cents', coalesce(a.month_cents, 0), 'used', public.tfai_ai_used(u.id, 'PLATFORM', public.tfai_ai_month()), 'own_key', (public.tfai_ai_key_now(u.id)).id IS NOT NULL,
                    'notices', (SELECT coalesce(jsonb_object_agg(n.kind, n.made_at), '{}'::jsonb) FROM public.tfai_ai_notice n WHERE n.user_id = u.id AND n.month = public.tfai_ai_month() AND n.closed_at IS NULL))), '{}'::jsonb)
                   FROM public.auth_user u LEFT JOIN public.tfai_ai_allowance a ON a.user_id = u.id WHERE a.user_id IS NOT NULL OR EXISTS (SELECT 1 FROM public.tfai_ai_notice n WHERE n.user_id = u.id) OR EXISTS (SELECT 1 FROM public.tfai_ai_call k WHERE k.payer_id = u.id)),
    'months', (SELECT coalesce(jsonb_agg(jsonb_build_object('month', q.month, 'used', public.tfai_ai_used(NULL, 'PLATFORM', q.month), 'bill_cents', b.cents, 'calls', (SELECT count(*) FROM public.tfai_ai_call k WHERE k.month = q.month AND k.source = 'PLATFORM')) ORDER BY q.month DESC), '[]'::jsonb)
                 FROM (SELECT month FROM (SELECT DISTINCT k.month FROM public.tfai_ai_call k WHERE k.source = 'PLATFORM' UNION SELECT b.month FROM public.tfai_ai_bill b) y ORDER BY month DESC LIMIT 12) q LEFT JOIN public.tfai_ai_bill b ON b.month = q.month),
    'unclear', (SELECT coalesce(jsonb_agg(jsonb_build_object('call_id', k.id, 'at', k.made_at, 'reserved', k.reserved, 'account', public.tfai_person_name(k.payer_id)) ORDER BY k.id DESC), '[]'::jsonb) FROM (SELECT * FROM public.tfai_ai_call z WHERE z.state = 'UNCLEAR' AND z.source = 'PLATFORM' ORDER BY z.id DESC LIMIT 50) k))
$fn$;
CREATE FUNCTION public.tfai_ai_allowance_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_id integer;
  v_cents integer;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  v_id := public.tfai_int_field(p, 'user_id', 1, 2147483647);
  v_cents := public.tfai_int_field(p, 'month_cents', 0, 10000000);
  IF NOT EXISTS (SELECT 1 FROM public.auth_user u WHERE u.id = v_id) OR public.tfai_is_client(v_id) OR NOT (public.tfai_is_cpa_account(v_id) OR EXISTS (SELECT 1 FROM public.tfai_account_self a WHERE a.user_id = v_id)) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "user_id"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-cost', 0));
  INSERT INTO public.tfai_ai_allowance (user_id, month_cents, set_by_id, set_at) VALUES (v_id, v_cents, p_user, public.tfai_clock())
  ON CONFLICT (user_id) DO UPDATE SET month_cents = excluded.month_cents, set_by_id = excluded.set_by_id, set_at = excluded.set_at;
  UPDATE public.tfai_ai_notice SET closed_at = public.tfai_clock() WHERE user_id = v_id AND closed_at IS NULL;  -- they spoke of the amount before
  PERFORM public.tfai_ai_again(v_id);
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_ALLOWANCE_SET', 'user:' || v_id, jsonb_build_object('month_cents', v_cents));
  RETURN jsonb_build_object('user_id', v_id, 'month_cents', v_cents);
END
$fn$;
CREATE FUNCTION public.tfai_ai_usd(p jsonb, p_key text, p_zero boolean) RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF jsonb_typeof(p -> p_key) IS DISTINCT FROM 'string' OR p ->> p_key !~ '^[0-9]{1,5}(\.[0-9]{1,6})?$' OR (p ->> p_key)::numeric > 10000 OR (NOT p_zero AND (p ->> p_key)::numeric = 0) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', p_key)); END IF;
  RETURN (p ->> p_key)::numeric;
END
$fn$;
CREATE FUNCTION public.tfai_ai_price_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_day date := public.tfai_iso_date(p ->> 'first_day');
  v_model text := p ->> 'model';
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  IF coalesce(v_model, '') !~ '^[A-Za-z0-9][A-Za-z0-9._:-]{2,79}$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "model"}'); END IF;
  IF v_day IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "first_day"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-cost', 0));
  -- the price of a day at which a call was made already stays as it is: earlier amounts are never worked out again
  IF EXISTS (SELECT 1 FROM public.tfai_ai_call k WHERE k.model = v_model AND (k.made_at AT TIME ZONE 'UTC')::date >= v_day) OR EXISTS (SELECT 1 FROM public.tfai_ai_price q WHERE q.model = v_model AND q.first_day = v_day) THEN PERFORM public.tfai_refuse('E-AI-PRICE-USED', '{"field": "first_day"}'); END IF;
  INSERT INTO public.tfai_ai_price (model, first_day, input_usd, output_usd, cache_read_usd, cache_write_usd, source, set_by_id, set_at)
  VALUES (v_model, v_day, public.tfai_ai_usd(p, 'input_usd', false), public.tfai_ai_usd(p, 'output_usd', false), public.tfai_ai_usd(p, 'cache_read_usd', true), public.tfai_ai_usd(p, 'cache_write_usd', true), public.tfai_note_text(p, 'source', 300), p_user, public.tfai_clock());
  PERFORM public.tfai_ai_again(NULL);
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_PRICE_SET', 'ai-price', jsonb_build_object('model', v_model, 'first_day', v_day));
  RETURN jsonb_build_object('model', v_model, 'first_day', v_day);
END
$fn$;
CREATE FUNCTION public.tfai_ai_bill_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_cents integer;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  IF coalesce(p ->> 'month', '') !~ '^20[0-9]{2}-(0[1-9]|1[0-2])$' OR p ->> 'month' >= public.tfai_ai_month() THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "month"}'); END IF;  -- a month that is over
  v_cents := public.tfai_int_field(p, 'cents', 0, 100000000);
  INSERT INTO public.tfai_ai_bill (month, cents, set_by_id, set_at) VALUES (p ->> 'month', v_cents, p_user, public.tfai_clock()) ON CONFLICT (month) DO UPDATE SET cents = excluded.cents, set_by_id = excluded.set_by_id, set_at = excluded.set_at;
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_BILL_SET', 'ai-bill:' || (p ->> 'month'), jsonb_build_object('cents', v_cents));
  RETURN jsonb_build_object('month', p ->> 'month', 'bill_cents', v_cents, 'used', public.tfai_ai_used(NULL, 'PLATFORM', p ->> 'month'));
END
$fn$;
-- a call without an answer, settled by the records of the AI service
CREATE FUNCTION public.tfai_ai_call_settle_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  k public.tfai_ai_call;
  v_usd numeric;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  PERFORM public.tfai_administrator_only(p_user, true);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-cost', 0));
  SELECT * INTO k FROM public.tfai_ai_call q WHERE q.id = public.tfai_int_field(p, 'call_id', 1, 2147483647) AND q.source = 'PLATFORM' AND q.state = 'UNCLEAR' FOR UPDATE;
  IF k.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "call_id"}'); END IF;
  v_usd := public.tfai_ai_usd(p, 'usd', true);
  UPDATE public.tfai_ai_call SET state = 'SETTLED', spent = ceil(v_usd * 1000000)::bigint, settled_by_id = p_user, closed_at = public.tfai_clock() WHERE id = k.id;
  PERFORM public.tfai_ai_again(k.payer_id);
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_CALL_SETTLED', 'ai-call:' || k.id, jsonb_build_object('usd', v_usd::text));
  RETURN jsonb_build_object('call_id', k.id);
END
$fn$;
-- the own key: it comes encrypted from the server and leaves the database only for a call
CREATE FUNCTION public.tfai_ai_key_set_do(p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_cents integer;
  k public.tfai_ai_key;
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  IF public.tfai_is_client(p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF public.tfai_edition() <> 'PLATFORM' THEN PERFORM public.tfai_refuse('E-EDITION', '{"rule": "PLATFORM"}'); END IF;
  v_cents := public.tfai_int_field(p, 'month_cents', 0, 10000000);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-ai-cost', 0));
  k := public.tfai_ai_key_now(p_user);
  IF p ? 'sealed' THEN
    IF length(coalesce(p ->> 'sealed', '')) NOT BETWEEN 20 AND 4000 OR coalesce(p ->> 'key_mark', '') !~ '^[0-9a-f]{16}$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "sealed"}'); END IF;
    UPDATE public.tfai_ai_key SET ended_at = public.tfai_clock() WHERE id = k.id;
    INSERT INTO public.tfai_ai_key (user_id, sealed, key_mark, month_cents, set_at) VALUES (p_user, p ->> 'sealed', p ->> 'key_mark', v_cents, public.tfai_clock());
  ELSE  -- only the amount
    IF k.id IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "key"}'); END IF;
    UPDATE public.tfai_ai_key SET month_cents = v_cents WHERE id = k.id;
  END IF;
  UPDATE public.tfai_ai_notice SET closed_at = public.tfai_clock() WHERE user_id = p_user AND closed_at IS NULL;  -- they spoke of the amount before
  PERFORM public.tfai_ai_again(p_user);
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_KEY_SET', 'user:' || p_user, jsonb_build_object('new_key', p ? 'sealed', 'month_cents', v_cents));
  RETURN jsonb_build_object('month_cents', v_cents);
END
$fn$;
CREATE FUNCTION public.tfai_ai_key_end_do(p_user bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  UPDATE public.tfai_ai_key SET ended_at = public.tfai_clock() WHERE user_id = p_user AND ended_at IS NULL;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "key"}'); END IF;
  PERFORM public.tfai_ai_again(p_user);
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_KEY_ENDED', 'user:' || p_user, '{}'::jsonb);
  RETURN '{"ended": true}'::jsonb;
END
$fn$;
CREATE FUNCTION public.tfai_ai_ask_do(p_user bigint) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(NULL, p_user);
  PERFORM public.tfai_web_only();
  IF public.tfai_is_client(p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_ai_notice (user_id, month, kind, made_at) VALUES (p_user, public.tfai_ai_month(), 'ASKED', public.tfai_clock())
  ON CONFLICT (user_id, month, kind) DO UPDATE SET made_at = excluded.made_at, closed_at = NULL;
  PERFORM public.tfai_audit(NULL::uuid, p_user, 'AI_MORE_ASKED', 'user:' || p_user, '{}'::jsonb);
  RETURN '{"asked": true}'::jsonb;
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
